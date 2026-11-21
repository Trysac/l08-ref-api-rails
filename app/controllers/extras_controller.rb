# Calendar feed tokens, webhooks, audit log and the operational endpoints.
class ExtrasController < ApplicationController
  AUDIT_TYPES = %w[organization membership venue event booking webhook calendar_token].freeze

  # ------------------------------------------------------------ calendar (RN-13)

  def create_calendar_token
    tx do
      _, me = member!
      require_role!(me, Aforo::App::OWNER_ROLE)
      t = CalendarToken.create!(uid: Aforo::App.new_id, org_id: me.org_id, created_at: now, revoked: false)
      # K tags the purpose: one HMAC key signs cursors and calendar tokens.
      token = app.signer.sign(JSON.generate({ "O" => me.org_id, "T" => t.uid, "K" => "calendar" }))
      rep = { "id" => t.uid, "orgId" => me.org_id, "createdAt" => Aforo::Timestamps.format(t.created_at) }
      audit(me.org_id, "calendar_token.create", "calendar_token", t.uid, Aforo::JsonPatch.creation(rep))
      reply(201, { "id" => t.uid, "token" => token, "url" => "#{Aforo::App::API_BASE}/orgs/#{me.org_id}/calendar.ics?token=#{token}",
                   "createdAt" => Aforo::Timestamps.format(t.created_at) }, "Cache-Control" => "no-store")
    end
  end

  def revoke_calendar_token
    tx do
      _, me = member!
      t = CalendarToken.find_by(uid: params_path(:tokenId))
      raise Aforo::Problem.not_found if t.nil? || t.org_id != me.org_id # looked up before the role check
      require_role!(me, Aforo::App::OWNER_ROLE)
      unless t.revoked # revoking twice is 204 (oracle issue #16)
        t.update_columns(revoked: true)
        audit(me.org_id, "calendar_token.revoke", "calendar_token", t.uid, [ { "op" => "add", "path" => "/revoked", "value" => true } ])
      end
      reply(204)
    end
  end

  # Public: any invalid, tampered, foreign or revoked token is 404.
  def calendar_feed
    org_id = params_path(:orgId)
    org = Organization.find_by(uid: org_id) or raise Aforo::Problem.not_found
    payload = app.signer.verify(request.query_parameters["token"].to_s)
    claims = payload && (JSON.parse(payload) rescue nil)
    raise Aforo::Problem.not_found unless claims.is_a?(Hash) && claims["K"] == "calendar" && claims["O"] == org_id
    t = CalendarToken.find_by(uid: claims["T"])
    raise Aforo::Problem.not_found if t.nil? || t.revoked || t.org_id != org_id
    events = Event.where(org_id: org_id, status: Aforo::Rules::PUBLISHED).order(:start_at, :seq).to_a
    venues = Venue.where(uid: events.map(&:venue_id)).index_by(&:uid)
    feed = events.map do |e|
      v = venues.fetch(e.venue_id)
      Aforo::Calendar::FeedEvent.new(e.uid, e.title, e.description, e.start_at, e.end_at, v.timezone, v.name, e.updated_at)
    end
    reply_raw(200, Aforo::Calendar.render(org.name, feed, now), "text/calendar; charset=utf-8", "Cache-Control" => "no-store")
  end

  # ------------------------------------------------------------ webhooks (spec §3.6)

  # SSRF guard: test mode allows loopback; otherwise https and every resolved address global.
  def self.url_allowed?(url) = Aforo::App.test_mode? || Aforo::Crypto.public_https?(url)

  def list_webhooks
    _, me = member!
    require_role!(me, Aforo::App::OWNER_ROLE)
    ws = WebhookSubscription.where(org_id: me.org_id).order(:created_at, :seq)
    reply(200, page("webhooks:#{me.org_id}", ws) { |xs| xs.map { |w| Aforo::Views.webhook(w) } })
  end

  def create_webhook
    # 404 → 403 → 422 and the DNS lookup of the SSRF guard run before the write transaction.
    _, me = member!
    require_role!(me, Aforo::App::OWNER_ROLE)
    data = validated("WebhookSubscriptionCreate")
    raise Aforo::Problem.invalid("/url", "url_private") unless self.class.url_allowed?(data["url"])
    tx do
      _, me = member!
      require_role!(me, Aforo::App::OWNER_ROLE)
      secret = "whsec_#{Aforo::Crypto.random_hex(32)}"
      w = WebhookSubscription.create!(uid: Aforo::App.new_id, org_id: me.org_id, url: data["url"], events_json: JSON.generate(data["events"]),
                                      description: data["description"], sealed_secret: app.box.seal(secret), active: true,
                                      version: 1, created_at: now)
      wire = Aforo::Views.webhook(w)
      audit(me.org_id, "webhook.create", "webhook", w.uid, Aforo::JsonPatch.creation(wire))
      reply(201, wire.merge("secret" => secret), "ETag" => Aforo::Views.etag(w.uid, w.version),
            "Location" => "#{Aforo::App::API_BASE}/orgs/#{me.org_id}/webhooks/#{w.uid}", "Cache-Control" => "no-store")
    end
  end

  def get_webhook
    _, me = member!
    w = find_webhook(me.org_id)
    require_role!(me, Aforo::App::OWNER_ROLE)
    reply(200, Aforo::Views.webhook(w), "ETag" => Aforo::Views.etag(w.uid, w.version))
  end

  def delete_webhook
    tx do
      _, me = member!
      w = find_webhook(me.org_id)
      require_role!(me, Aforo::App::OWNER_ROLE)
      if_match!(Aforo::Views.etag(w.uid, w.version))
      WebhookDelivery.where(webhook_id: w.uid).delete_all
      WebhookSubscription.where(seq: w.seq).delete_all
      audit(me.org_id, "webhook.delete", "webhook", w.uid, Aforo::JsonPatch.removal)
      reply(204)
    end
  end

  def list_deliveries
    _, me = member!
    w = find_webhook(me.org_id)
    require_role!(me, Aforo::App::OWNER_ROLE)
    rows = WebhookDelivery.where(webhook_id: w.uid).select(WebhookPumpJob::QUEUE_COLUMNS + %w[event_type payload_id attempts response_status last_attempt_at next_attempt_at created_at])
    reply(200, page("deliveries:#{w.uid}", rows.order(seq: :desc)) { |xs| xs.map { |d| Aforo::Views.delivery(d) } })
  end

  # One immediate attempt of the same delivery (spec §3.6): 202.
  def redeliver
    tx do
      _, me = member!
      w = find_webhook(me.org_id)
      d = WebhookDelivery.find_by(uid: params_path(:deliveryId))
      raise Aforo::Problem.not_found if d.nil? || d.webhook_id != w.uid
      require_role!(me, Aforo::App::OWNER_ROLE)
      now_ms = (Time.now.to_f * 1000).to_i
      if d.lease_until_unix_ms > now_ms
        d.update_columns(redeliver_requested: true) # an attempt is running: one more right after it
      else
        d.update_columns(status: "pending", next_attempt_at: now, due_unix_ms: now_ms)
      end
      @pump << [ w.uid, d.resource_id ]
      reply(202, Aforo::Views.delivery(d))
    end
  end

  def list_audit
    _, me = member!
    require_role!(me, Aforo::App::OWNER_ROLE)
    type = enum_param("resourceType", AUDIT_TYPES)
    id = uuid_param("resourceId")
    rows = AuditEntry.where(org_id: me.org_id)
    rows = rows.where(resource_type: type) if type
    rows = rows.where(resource_id: id) if id
    reply(200, page("audit:#{me.org_id}", rows.order(seq: :desc)) { |xs| xs.map { |a| Aforo::Views.audit(a) } })
  end

  # ------------------------------------------------------------ operations

  def healthz = reply(200, { "status" => "ok" })

  def readyz
    if app.draining?
      return reply(503, { "status" => "down", "checks" => { "shutdown" => "draining" } })
    end
    store = (ActiveRecord::Base.connection.select_value("SELECT 1") == 1 rescue false)
    queue = (SolidQueue::Job.connection.select_value("SELECT 1") == 1 rescue false)
    ok = store && queue
    reply(ok ? 200 : 503, { "status" => ok ? "ok" : "down",
                            "checks" => { "store" => store ? "ok" : "down", "outbox" => queue ? "ok" : "down", "version" => Aforo::VERSION } })
  end

  def metrics
    reply_raw(200, Aforo::Metrics.render, "text/plain; version=0.0.4; charset=utf-8")
  end

  def openapi = reply_raw(200, Aforo::Contract.openapi_json, "application/json")
  def jwks = reply(200, app.issuer.jwks)

  private

  def find_webhook(org_id)
    w = WebhookSubscription.find_by(uid: params_path(:webhookId))
    raise Aforo::Problem.not_found if w.nil? || w.org_id != org_id
    w
  end
end
