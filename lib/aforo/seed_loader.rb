module Aforo
  # Loads contract/seed/seed-v1.json with insert_all in file order, so seq keeps the creation order
  # (spec §3.3). Runs inside one IMMEDIATE transaction: a reset is atomic.
  module SeedLoader
    TABLES = %w[webhook_deliveries audit_entries invitations calendar_tokens idempotency_records refresh_tokens revoked_families
                bookings events venues memberships webhook_subscriptions organizations users].freeze

    module_function

    def t(s) = s && Timestamps.parse(s)

    def reset!(seed, password_hash, box)
      ActiveRecord::Base.transaction do
        conn = ActiveRecord::Base.connection
        TABLES.each { |table| conn.execute("DELETE FROM #{conn.quote_table_name(table)}") }
        clock = t(seed.fetch("clock"))
        insert(User, seed["users"].map do |u|
          { uid: u["id"], email: u["email"], email_lower: u["email"].downcase, display_name: u["displayName"],
            locale: u["locale"], password_hash: password_hash, created_at: clock }
        end)
        insert(Organization, seed["organizations"].map do |o|
          { uid: o["id"], name: o["name"], slug: o["slug"], locale: o["locale"], created_at: t(o["createdAt"]) }
        end)
        insert(Membership, seed["memberships"].map do |m|
          { org_id: m["orgId"], user_id: m["userId"], role: m["role"], version: 1, created_at: t(m["createdAt"]) }
        end)
        insert(Venue, seed["venues"].map do |v|
          { uid: v["id"], org_id: v["orgId"], name: v["name"], address: v["address"], timezone: v["timezone"], version: 1,
            created_at: t(v["createdAt"]), updated_at: t(v["updatedAt"]) }
        end)
        seated = Hash.new(0)
        waiting = Hash.new(0)
        seed["bookings"].each do |b|
          seated[b["eventId"]] += b["seats"] if Rules.seated?(b["status"])
          waiting[b["eventId"]] += b["seats"] if b["status"] == Rules::WAITLISTED
        end
        insert(Event, seed["events"].map do |e|
          { uid: e["id"], org_id: e["orgId"], venue_id: e["venueId"], title: e["title"], description: e["description"],
            start_at: t(e["start"]), end_at: t(e["end"]), capacity: e["capacity"], waitlist_enabled: e["waitlistEnabled"],
            cancellation_window_minutes: e["cancellationWindowMinutes"], status: e["status"],
            seats_taken: seated[e["id"]], waitlist_taken: waiting[e["id"]], version: 1,
            created_at: t(e["createdAt"]), updated_at: t(e["updatedAt"]) }
        end)
        insert(Booking, seed["bookings"].map do |b|
          { uid: b["id"], org_id: b["orgId"], event_id: b["eventId"], user_id: b["userId"], seats: b["seats"],
            status: b["status"], created_at: t(b["createdAt"]), updated_at: t(b["updatedAt"]),
            cancelled_at: t(b["cancelledAt"]), checked_in_at: t(b["checkedInAt"]) }
        end)
        insert(WebhookSubscription, seed["webhookSubscriptions"].map do |w|
          { uid: w["id"], org_id: w["orgId"], url: w["url"], events_json: JSON.generate(w["events"]),
            description: w["description"], sealed_secret: box.seal(w["secret"]), active: w["active"], version: 1,
            created_at: t(w["createdAt"]) }
        end)
      end
    end

    def insert(model, rows)
      rows.each_slice(500) { |batch| model.insert_all!(batch) } if rows.any?
    end
  end
end
