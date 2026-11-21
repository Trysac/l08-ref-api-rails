# Test-mode endpoints (spec §3.9); the route policy answers 404 outside test mode.
class TestingController < ApplicationController
  def reset
    app.reset!
    reply(204)
  end

  def fingerprint
    events = Event.all.to_a
    bookings = Booking.pluck(:status, :seats)
    by_event = events.group_by { |e| Aforo::Views.wire_status(e, now) }.sort.to_h.transform_values(&:count)
    by_booking = bookings.group_by(&:first).sort.to_h.transform_values(&:count)
    # Recomputed from the bookings (the source of truth), so drift of the stored counters shows.
    reply(200, {
      "seedVersion" => app.seed["version"],
      "counts" => {
        "organizations" => Organization.count, "users" => User.count, "memberships" => Membership.count,
        "venues" => Venue.count, "events" => events.length, "bookings" => bookings.length,
        "webhookSubscriptions" => WebhookSubscription.count
      },
      "checksums" => {
        "seatsTaken" => bookings.select { |s, _| Aforo::Rules.seated?(s) }.sum(&:last),
        "waitlistTaken" => bookings.select { |s, _| s == Aforo::Rules::WAITLISTED }.sum(&:last),
        "eventsByStatus" => by_event, "bookingsByStatus" => by_booking
      }
    })
  end

  def users
    data = validated("TestUsersRequest")
    org_id = data["orgId"].downcase
    tx do
      raise Aforo::Problem.not_found unless Organization.exists?(uid: org_id)
      role = data["role"] || "member"
      emails = (1..Integer(data["count"])).map { |n| format("%s-%03d@aforo.example", data["emailPrefix"], n) }
      raise Aforo::Problem.new("email-taken") if User.exists?(email_lower: emails)
      users = emails.map do |email|
        uid = Aforo::App.new_id
        { uid: uid, email: email, email_lower: email, display_name: email.split("@").first, locale: "en",
          password_hash: app.seed_hash, created_at: now }
      end
      User.insert_all!(users)
      Membership.insert_all!(users.map { |u| { org_id: org_id, user_id: u[:uid], role: role, version: 1, created_at: now } })
      reply(201, { "users" => users.map { |u| { "id" => u[:uid], "email" => u[:email], "accessToken" => app.issuer.issue(u[:uid], now) } } })
    end
  end
end
