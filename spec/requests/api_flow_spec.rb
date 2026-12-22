require "rails_helper"

# End-to-end flows through the real pipeline (routes, before_actions, IMMEDIATE transactions).
RSpec.describe "Aforo API flows", type: :request do
  let(:org) { Seed::ORG }

  it "answers /readyz 503 draining once shutdown has begun (SIGTERM, Aforo::Drain)" do
    allow(Aforo::App.instance).to receive(:draining?).and_return(true)
    expect(call(:get, "/readyz").status).to eq(503)
    expect(body_json).to eq({ "status" => "down", "checks" => { "shutdown" => "draining" } })
    expect(call(:get, "/healthz").status).to eq(200) # still serving everything else
  end

  it "serves operations endpoints and answers pipeline errors with problems" do
    expect(call(:get, "/healthz").status).to eq(200)
    expect(call(:get, "/readyz").status).to eq(200)
    expect(call(:get, "/openapi.json").status).to eq(200)
    expect(body_json["openapi"]).to start_with("3.1")
    call(:get, "/.well-known/jwks.json")
    expect(body_json["keys"].first).to include("kty" => "EC", "crv" => "P-256", "alg" => "ES256")
    call(:get, "/metrics")
    expect(response.status).to eq(200)
    expect(response.body).to include("aforo_bookings_total").or include("aforo_outbox_pending")

    expect(call(:delete, "/metrics").status).to eq(405)
    expect(response.headers["Allow"]).to eq("GET")
    expect(call(:delete, "/api/v1/me").status).to eq(405)
    expect(response.headers["Allow"]).to eq("GET")

    call(:get, "/nope")
    expect(response.status).to eq(404)
    expect(response.media_type).to eq("application/problem+json")
    expect(response.headers["X-Request-Id"]).to be_present
    expect(response.headers["X-Content-Type-Options"]).to eq("nosniff")
    expect(response.headers["Cross-Origin-Resource-Policy"]).to eq("same-origin")

    expect(call(:post, "/api/v1/auth/login", raw: "x" * (70 * 1024)).status).to eq(413)
    call(:get, "/api/v1/me")
    expect(response.status).to eq(401)
    expect(response.headers["WWW-Authenticate"]).to eq("Bearer")
    expect(call(:get, "/api/v1/me", token: "not-a-jwt").status).to eq(401)

    call(:get, "/nope", headers: { "Accept-Language" => "es-PE;q=0.9, en;q=0.1" })
    expect(response.headers["Content-Language"]).to eq("es")

    call(:get, "/healthz", headers: { "traceparent" => "00-0af7651916cd43dd8448eb211c80319c-b7ad6b7169203331-01", "X-Request-Id" => "my-request" })
    expect(response.headers["traceparent"]).to include("0af7651916cd43dd8448eb211c80319c")
    expect(response.headers["X-Request-Id"]).to eq("my-request")
    call(:get, "/healthz", headers: { "X-Request-Id" => "x" * 200 })
    expect(response.headers["X-Request-Id"]).to match(/\A\h{8}-/)
  end

  it "registers, logs in, rotates refresh tokens and revokes a reused family" do
    call(:post, "/api/v1/auth/register", json: { email: "New.Person@aforo.example", password: "a-long-password-1", displayName: "New", locale: "es" })
    expect(response.status).to eq(201)
    expect(response.headers["Cache-Control"]).to eq("no-store")
    expect(call(:post, "/api/v1/auth/register", json: { email: "new.person@aforo.example", password: "a-long-password-1", displayName: "X" }).status).to eq(409)
    call(:post, "/api/v1/auth/register", json: { email: "nope", password: "x" })
    expect(response.status).to eq(422)
    expect(body_json["errors"]).not_to be_empty
    expect(call(:post, "/api/v1/auth/login", raw: "{not json").status).to eq(400)

    expect(call(:post, "/api/v1/auth/login", json: { email: Seed::AVA, password: "wrong-password" }).status).to eq(401)
    expect(call(:post, "/api/v1/auth/login", json: { email: "ghost@aforo.example", password: "wrong-password" }).status).to eq(401)

    call(:post, "/api/v1/auth/login", json: { email: Seed::AVA, password: Seed::PASSWORD })
    expect(response.status).to eq(200)
    expect(response.headers["RateLimit"]).to be_present
    access = body_json["accessToken"]
    refresh = body_json["refreshToken"]
    call(:get, "/api/v1/me", token: access)
    expect(body_json["memberships"]).not_to be_empty

    call(:post, "/api/v1/auth/refresh", json: { refreshToken: refresh })
    expect(response.status).to eq(200)
    rotated = body_json["refreshToken"]
    call(:post, "/api/v1/auth/refresh", json: { refreshToken: refresh })
    expect(response.status).to eq(401)
    expect(response.body).to include("refresh-reused")
    expect(call(:post, "/api/v1/auth/refresh", json: { refreshToken: rotated }).status).to eq(401) # the family is revoked
    expect(call(:post, "/api/v1/auth/refresh", json: { refreshToken: "u" * 43 }).status).to eq(401)

    call(:post, "/api/v1/auth/login", json: { email: Seed::AVA, password: Seed::PASSWORD })
    second = body_json
    expect(call(:post, "/api/v1/auth/logout", token: second["accessToken"], json: { refreshToken: second["refreshToken"] }).status).to eq(204)
    expect(call(:post, "/api/v1/auth/refresh", json: { refreshToken: second["refreshToken"] }).status).to eq(401)
  end

  it "limits logins per IP" do
    statuses = Array.new(12) { call(:post, "/api/v1/auth/login", json: { email: "ghost@aforo.example", password: "wrong-password" }).status }
    expect(statuses).to include(429)
    expect(response.headers["Retry-After"]).to be_present
  end

  it "manages organizations, members and venues with ETags and roles" do
    owner = login(Seed::AVA)
    member = login(Seed::EMMA)
    outsider = login(Seed::LUCIA)

    expect(call(:get, "/api/v1/orgs", token: owner).status).to eq(200)
    expect(call(:post, "/api/v1/orgs", token: owner, json: { name: "Test Org", slug: "test-org" }).status).to eq(201)
    expect(call(:post, "/api/v1/orgs", token: owner, json: { name: "Test Org", slug: "test-org" }).status).to eq(409)
    expect(call(:get, org, token: owner).status).to eq(200)
    expect(call(:get, org, token: outsider).status).to eq(404)

    call(:get, "#{org}/members?limit=2", token: owner)
    nxt = body_json["nextCursor"]
    expect(nxt).to be_present
    expect(call(:get, "#{org}/members?limit=2&cursor=#{nxt}", token: owner).status).to eq(200)
    expect(call(:get, "#{org}/members?cursor=garbage", token: owner).status).to eq(400)
    expect(call(:get, "#{org}/members?limit=0", token: owner).status).to eq(400)
    expect(call(:get, "#{org}/members", token: member).status).to eq(403)

    expect(call(:post, "#{org}/members", token: member, json: { email: Seed::LUCIA, role: "member" }).status).to eq(403)
    expect(call(:post, "#{org}/members", token: owner, json: { email: "ghost@aforo.example", role: "member" }).status).to eq(202) # spec 2.0 (RN-15)
    call(:post, "#{org}/members", token: owner, json: { email: Seed::LUCIA, role: "member" })
    expect(response.status).to eq(202)
    call(:post, "/api/v1/me/invitations/#{body_json['id']}/accept", token: outsider)
    expect(response.status).to eq(201)
    lucia = body_json["userId"]
    expect(call(:post, "#{org}/members", token: owner, json: { email: Seed::LUCIA, role: "member" }).status).to eq(202)
    call(:get, "#{org}/members/#{lucia}", token: owner)
    etag = response.headers["ETag"]
    expect(call(:patch, "#{org}/members/#{lucia}", token: owner, json: { role: "staff" }).status).to eq(428)
    expect(call(:patch, "#{org}/members/#{lucia}", token: owner, json: { role: "staff" }, headers: if_match('"stale"')).status).to eq(412)
    call(:patch, "#{org}/members/#{lucia}", token: owner, json: { role: "staff" }, headers: if_match(etag))
    expect(response.status).to eq(200)
    expect(call(:delete, "#{org}/members/#{lucia}", token: owner, headers: if_match(response.headers["ETag"])).status).to eq(204)
    expect(call(:get, "#{org}/members/#{lucia}", token: owner).status).to eq(404)

    ava_id = User.find_by!(email_lower: Seed::AVA).uid
    call(:get, "#{org}/members/#{ava_id}", token: owner)
    expect(call(:patch, "#{org}/members/#{ava_id}", token: owner, json: { role: "member" }, headers: if_match(response.headers["ETag"])).status).to eq(409) # last owner

    expect(call(:get, "#{org}/venues", token: member).status).to eq(200)
    expect(call(:post, "#{org}/venues", token: owner, json: { name: "Bad", timezone: "Mars/Olympus" }).status).to eq(422)
    call(:post, "#{org}/venues", token: owner, json: { name: "Annex", timezone: "Europe/Madrid", address: "1 Calle" })
    expect(response.status).to eq(201)
    venue = body_json["id"]
    call(:get, "#{org}/venues/#{venue}", token: owner)
    expect(call(:patch, "#{org}/venues/#{venue}", token: owner, json: { name: "Annex 2", timezone: "UTC" }, headers: if_match(response.headers["ETag"])).status).to eq(200)
    expect(call(:post, "#{org}/venues", token: member, json: { name: "X", timezone: "UTC" }).status).to eq(403)
  end

  it "runs the event lifecycle" do
    owner = login(Seed::AVA)
    member = login(Seed::EMMA)
    expect(call(:get, "#{org}/events?limit=3&status=published&from=2027-03-01T00:00:00Z&to=2027-04-01T00:00:00Z&q=api", token: member).status).to eq(200)
    expect(call(:get, "#{org}/events?status=bogus", token: member).status).to eq(400)
    call(:get, "#{org}/events?status=finished&limit=100", token: member)
    expect(body_json["data"].map { |e| e["status"] }.uniq).to eq([ "finished" ])
    call(:get, "#{org}/events?q=API%20DESIGN%20%2311&limit=100", token: member)
    expect(body_json["data"].map { |e| e["title"] }).to all(include("API Design #11"))
    call(:get, "#{org}/events?venueId=#{Seed::NW_HALL}&status=cancelled", token: member)
    expect(body_json["data"]).to all(include("status" => "cancelled"))
    expect(call(:get, "#{org}/events?from=yesterday", token: member).status).to eq(400)

    payload = { venueId: Seed::NW_HALL, title: "Workshop", start: "2027-03-20T14:00:00Z", end: "2027-03-20T16:00:00Z",
                capacity: 2, waitlistEnabled: true, cancellationWindowMinutes: 0, description: "d" }
    call(:post, "#{org}/events", token: owner, json: payload)
    expect(response.status).to eq(201)
    id = body_json["id"]
    expect(call(:post, "#{org}/events", token: owner, json: payload.merge(start: "2027-03-20T17:00:00Z")).status).to eq(422)
    expect(call(:post, "#{org}/events", token: owner, json: payload.merge(venueId: SecureRandom.uuid)).status).to eq(422)
    expect(call(:post, "#{org}/events", token: member, json: payload).status).to eq(403)
    expect(call(:get, "#{org}/events/#{id}", token: member).status).to eq(404) # drafts are hidden from members

    call(:get, "#{org}/events/#{id}", token: owner)
    call(:patch, "#{org}/events/#{id}", token: owner, json: { title: "Workshop II", capacity: 3 }, headers: if_match(response.headers["ETag"]))
    expect(response.status).to eq(200)
    expect(call(:post, "#{org}/events/#{id}/publish", token: owner).status).to eq(200)
    expect(call(:post, "#{org}/events/#{id}/publish", token: owner).status).to eq(409)

    call(:post, "#{org}/events/#{id}/bookings", token: member, json: { seats: 1 }, headers: key)
    expect(response.status).to eq(201)
    booking = body_json["id"]
    call(:get, "#{org}/events/#{id}/availability", token: member)
    expect(body_json["seatsTaken"]).to eq(1)
    tag = response.headers["ETag"]
    expect(call(:get, "#{org}/events/#{id}/availability", token: member, headers: { "If-None-Match" => tag }).status).to eq(304)

    call(:get, "#{org}/events/#{id}", token: owner)
    expect(call(:patch, "#{org}/events/#{id}", token: owner, json: { capacity: 0 }, headers: if_match(response.headers["ETag"])).status).to eq(422)

    expect(call(:post, "#{org}/events/#{id}/cancel", token: owner).status).to eq(200)
    call(:get, "#{org}/bookings/#{booking}", token: member)
    expect(body_json["status"]).to eq("cancelled")
    expect(call(:post, "#{org}/events/#{id}/cancel", token: owner).status).to eq(409)
    call(:get, "#{org}/events/#{id}", token: owner)
    expect(call(:patch, "#{org}/events/#{id}", token: owner, json: { title: "Late" }, headers: if_match(response.headers["ETag"])).status).to eq(409)
  end

  # Spec 1.1 (#18, RN-05, RN-14): a replay keeps the recorded Content-Language.
  it "replays a recorded rejection in its recorded language" do
    member = login(Seed::EMMA)
    k = key
    call(:post, "#{org}/events/#{Seed::FINISHED}/bookings", token: member, json: { seats: 1 },
                                                            headers: k.merge("Accept-Language" => "en;q=0.2, es-PE;q=0.9"))
    expect(response.status).to eq(409)
    expect(response.headers["Content-Language"]).to eq("es")
    first = response.body
    call(:post, "#{org}/events/#{Seed::FINISHED}/bookings", token: member, json: { seats: 1 }, headers: k.merge("Accept-Language" => "en"))
    expect(response.headers["Idempotency-Replayed"]).to eq("true")
    expect(response.headers["Content-Language"]).to eq("es")
    expect(response.body).to eq(first)
  end

  # Spec 1.1 (#7, RN-09, RN-12): a PATCH that changes no field keeps version and ETag, no audit, no webhook.
  it "treats a PATCH that changes nothing as a no-op for events, venues and members" do
    owner = login(Seed::AVA)
    noop = lambda do |path, json|
      call(:get, path, token: owner)
      tag = response.headers["ETag"]
      version = body_json["version"]
      audits = AuditEntry.count
      deliveries = WebhookDelivery.count
      call(:patch, path, token: owner, json: json.call(body_json), headers: if_match(tag))
      expect(response.status).to eq(200)
      expect(response.headers["ETag"]).to eq(tag)
      expect(body_json["version"]).to eq(version) if version
      expect(AuditEntry.count).to eq(audits)
      expect(WebhookDelivery.count).to eq(deliveries)
      tag
    end

    tag = noop.call("#{org}/events/#{Seed::OPEN}", ->(e) { { title: e["title"], capacity: e["capacity"], start: e["start"] } })
    audits = AuditEntry.count
    call(:patch, "#{org}/events/#{Seed::OPEN}", token: owner, json: { title: "Changed" }, headers: if_match(tag))
    expect(response.status).to eq(200)
    expect(response.headers["ETag"]).not_to eq(tag)
    expect(AuditEntry.count).to eq(audits + 1)

    tag = noop.call("#{org}/venues/#{Seed::NW_HALL}", ->(v) { { name: v["name"], timezone: v["timezone"] } })
    call(:patch, "#{org}/venues/#{Seed::NW_HALL}", token: owner, json: { name: "Renamed" }, headers: if_match(tag))
    expect(response.headers["ETag"]).not_to eq(tag)

    noah = User.find_by!(email_lower: Seed::NOAH).uid
    tag = noop.call("#{org}/members/#{noah}", ->(m) { { role: m["role"] } })
    call(:patch, "#{org}/members/#{noah}", token: owner, json: { role: "member" }, headers: if_match(tag))
    expect(response.headers["ETag"]).not_to eq(tag)
  end

  it "books with idempotency, the waitlist, promotion, check-in and exports" do
    owner = login(Seed::AVA)
    staff = login(Seed::NOAH)
    member = login(Seed::EMMA)
    path = "#{org}/events/#{Seed::OPEN}/bookings"

    expect(call(:post, path, token: member, json: { seats: 1 }).status).to eq(400)
    k = key
    call(:post, path, token: member, json: { seats: 2 }, headers: k)
    expect(response.status).to eq(201)
    first = response.body
    call(:post, path, token: member, json: { seats: 2 }, headers: k)
    expect(response.status).to eq(201)
    expect(response.headers["Idempotency-Replayed"]).to eq("true")
    expect(response.body).to eq(first)
    expect(call(:post, path, token: member, json: { seats: 3 }, headers: k).status).to eq(422)
    expect(call(:post, path, token: member, json: { seats: 1 }, headers: key).status).to eq(409) # one active booking
    expect(call(:post, "#{org}/events/#{Seed::FULL}/bookings", token: member, json: { seats: 1 }, headers: key).status).to eq(409)
    expect(call(:post, "#{org}/events/#{Seed::FINISHED}/bookings", token: member, json: { seats: 1 }, headers: key).status).to eq(409)
    expect(call(:post, path, token: member, json: { seats: 9 }, headers: key).status).to eq(422)

    id = JSON.parse(first)["id"]
    expect(call(:get, "#{org}/bookings/#{id}", token: member).status).to eq(200)
    expect(call(:get, "#{org}/me/bookings?status=confirmed&limit=1", token: member).status).to eq(200)
    call(:get, "#{path}?limit=2", token: staff)
    page1 = body_json
    expect(page1["data"].length).to eq(2)
    call(:get, "#{path}?limit=2&cursor=#{page1['nextCursor']}", token: staff)
    expect(response.status).to eq(200)
    expect(body_json["data"].first["id"]).not_to eq(page1["data"].first["id"])
    expect(call(:get, "#{path}?limit=2&status=confirmed&cursor=#{page1['nextCursor']}", token: staff).status).to eq(400)
    expect(call(:get, path, token: member).status).to eq(403)
    call(:get, "#{path}.csv", token: staff)
    expect(response.status).to eq(200)
    expect(response.media_type).to eq("text/csv")
    expect(response.body).to include(id)

    expect(call(:post, "#{org}/bookings/#{id}/cancel", token: member).status).to eq(200)
    expect(call(:post, "#{org}/bookings/#{id}/cancel", token: member).status).to eq(409)

    # Freeing two seats on the full waitlisted event promotes the head of the queue (two seats).
    call(:get, "#{org}/events/#{Seed::WAITLIST}/availability", token: member)
    before = body_json["waitlistTaken"]
    expect(call(:post, "#{org}/bookings/#{Seed::EVE_TWO_SEATS_ON_WAITLIST}/cancel", token: owner).status).to eq(200)
    call(:get, "#{org}/events/#{Seed::WAITLIST}/availability", token: member)
    expect(body_json["waitlistTaken"]).to be < before
    call(:post, "/__test__/users", json: { orgId: Seed::NORTHWIND, count: 1, emailPrefix: "queue" })
    fresh = body_json["users"].first["accessToken"]
    call(:post, "#{org}/events/#{Seed::WAITLIST}/bookings", token: fresh, json: { seats: 1 }, headers: key)
    expect(body_json["status"]).to eq("waitlisted")
    expect(body_json["waitlistPosition"]).to be_a(Integer)

    # Check-in opens 30 minutes before the start.
    call(:post, "#{org}/events", token: owner, json: { venueId: Seed::NW_HALL, title: "Soon", start: "2027-03-01T12:20:00Z", end: "2027-03-01T14:00:00Z", capacity: 5 })
    ev = body_json["id"]
    call(:post, "#{org}/events/#{ev}/publish", token: owner)
    call(:post, "#{org}/events/#{ev}/bookings", token: member, json: { seats: 1 }, headers: key)
    soon = body_json["id"]
    expect(call(:post, "#{org}/bookings/#{soon}/cancel", token: member).status).to eq(409) # cancellation window closed
    expect(call(:post, "#{org}/bookings/#{soon}/check-in", token: member).status).to eq(403)
    expect(call(:post, "#{org}/bookings/#{soon}/check-in", token: staff).status).to eq(200)
    expect(call(:post, "#{org}/bookings/#{soon}/check-in", token: staff).status).to eq(409)
  end

  it "issues, serves and revokes calendar feed tokens" do
    owner = login(Seed::AVA)
    expect(call(:post, "#{org}/calendar-tokens", token: login(Seed::NOAH)).status).to eq(403)
    call(:post, "#{org}/calendar-tokens", token: owner)
    expect(response.status).to eq(201)
    created = body_json
    call(:get, created["url"])
    expect(response.status).to eq(200)
    expect(response.body).to include("BEGIN:VCALENDAR", "BEGIN:VEVENT")
    expect(response.body).to match(/\r\nDTSTART:\d{8}T\d{6}Z\r\n/).and match(/\r\nDTEND:\d{8}T\d{6}Z\r\n/) # spec 1.1 (#15)
    expect(response.body).not_to include("TZID", "VTIMEZONE")
    expect(call(:delete, "#{org}/calendar-tokens/#{created['id']}", token: owner).status).to eq(204)
    audits = AuditEntry.where(action: "calendar_token.revoke").count
    expect(call(:delete, "#{org}/calendar-tokens/#{created['id']}", token: owner).status).to eq(204) # spec 1.1 (#16)
    expect(AuditEntry.where(action: "calendar_token.revoke").count).to eq(audits)
    expect(call(:delete, "#{org}/calendar-tokens/#{SecureRandom.uuid}", token: owner).status).to eq(404)
    expect(call(:get, created["url"]).status).to eq(404)
    expect(call(:get, "#{org}/calendar.ics?token=#{'a' * 32}").status).to eq(404)
  end

  it "manages webhooks, the outbox and the audit log" do
    owner = login(Seed::AVA)
    member = login(Seed::EMMA)
    expect(call(:get, "#{org}/webhooks", token: member).status).to eq(403)
    expect(call(:post, "#{org}/webhooks", token: owner, json: { url: "not a url", events: [ "booking.confirmed" ] }).status).to eq(422)
    call(:post, "#{org}/webhooks", token: owner, json: { url: "http://127.0.0.1:9/hook", events: [ "booking.confirmed" ], description: "d" })
    expect(response.status).to eq(201)
    expect(body_json["secret"]).to start_with("whsec_")
    hook = body_json["id"]
    expect(call(:get, "#{org}/webhooks", token: owner).status).to eq(200)
    call(:get, "#{org}/webhooks/#{hook}", token: owner)
    tag = response.headers["ETag"]

    expect do
      call(:post, "#{org}/events/#{Seed::OPEN}/bookings", token: member, json: { seats: 1 }, headers: key)
    end.to have_enqueued_job(WebhookPumpJob).at_least(:once)
    call(:get, "#{org}/webhooks/#{hook}/deliveries", token: owner)
    delivery = body_json["data"].first
    expect(delivery["status"]).to eq("pending")
    expect(call(:post, "#{org}/webhooks/#{hook}/deliveries/#{delivery['id']}/redeliver", token: owner).status).to eq(202)
    expect(call(:post, "#{org}/webhooks/#{hook}/deliveries/#{SecureRandom.uuid}/redeliver", token: owner).status).to eq(404)

    expect(call(:delete, "#{org}/webhooks/#{hook}", token: owner).status).to eq(428)
    expect(call(:delete, "#{org}/webhooks/#{hook}", token: owner, headers: if_match(tag)).status).to eq(204)
    expect(call(:get, "#{org}/webhooks/#{hook}", token: owner).status).to eq(404)

    call(:get, "#{org}/audit?limit=2", token: owner)
    expect(body_json["data"].length).to eq(2)
    expect(call(:get, "#{org}/audit?limit=2&cursor=#{body_json['nextCursor']}", token: owner).status).to eq(200)
    expect(call(:get, "#{org}/audit?resourceType=webhook&resourceId=#{hook}", token: owner).status).to eq(200)
    expect(call(:get, "#{org}/audit?resourceType=nope", token: owner).status).to eq(400)
    expect(call(:get, "#{org}/audit", token: member).status).to eq(403)
  end

  it "serves the test-mode endpoints" do
    call(:get, "/__test__/fingerprint")
    expect(body_json.dig("counts", "events")).to eq(60)
    expect(body_json).to eq(Aforo::Contract.seed["fingerprint"].slice(*body_json.keys))
    call(:post, "/__test__/users", json: { orgId: Seed::NORTHWIND, count: 3, emailPrefix: "probe", role: "member" })
    expect(response.status).to eq(201)
    expect(body_json["users"].length).to eq(3)
    expect(call(:post, "/__test__/users", json: { orgId: Seed::NORTHWIND, count: 1, emailPrefix: "probe" }).status).to eq(409)
    expect(call(:post, "/__test__/users", json: { orgId: SecureRandom.uuid, count: 1, emailPrefix: "x" }).status).to eq(404)
    host! "attacker.example"
    expect(call(:get, "/healthz").status).to eq(400) # test mode answers loopback Host names only
    host! "127.0.0.1"
    process(:get, "/healthz", headers: { "REMOTE_ADDR" => "203.0.113.7" })
    expect(response.status).to eq(400) # and loopback peers only
  end

  it "treats the client behind a trusted proxy as the peer, and AFORO_TEST_BIND_ANY as the container opt-in" do
    settings = Aforo::App.settings
    allow(settings).to receive_messages(trusted_proxies: Set["127.0.0.1"], test_bind_any?: false)
    forwarded = { "REMOTE_ADDR" => "127.0.0.1", "HTTP_X_FORWARDED_FOR" => "127.0.0.1, 172.18.0.1" }
    process(:get, "/healthz", headers: forwarded)
    expect(response.status).to eq(400) # Thruster forwards from loopback; the real client is the gateway
    process(:get, "/healthz", headers: { "REMOTE_ADDR" => "127.0.0.1", "HTTP_X_FORWARDED_FOR" => "127.0.0.1" })
    expect(response.status).to eq(200)
    allow(settings).to receive_messages(trusted_proxies: Set["127.0.0.1"], test_bind_any?: true)
    process(:get, "/healthz", headers: forwarded)
    expect(response.status).to eq(200)
    host! "attacker.example"
    expect(call(:get, "/healthz").status).to eq(400) # the opt-in never lifts the Host guard
  end
end
