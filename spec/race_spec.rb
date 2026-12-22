require "rails_helper"
require "net/http"

# Sheet section 7: own race with 50 threads (Concurrent::Promises) against a real Puma. The server
# is bin/aforo in test mode on its own port and database; every booking is one BEGIN IMMEDIATE
# transaction, so the counts must be exact with no busy errors.
module RaceServer
  PORT = 20_889
end

RSpec.describe "Booking race against Puma" do
  let(:base) { "http://127.0.0.1:#{RaceServer::PORT}" }

  def http(base, method, path, token: nil, body: nil, headers: {})
    uri = URI("#{base}#{path}")
    req = Net::HTTP.const_get(method.capitalize).new(uri)
    req["Authorization"] = "Bearer #{token}" if token
    req["Content-Type"] = "application/json"
    headers.each { |k, v| req[k] = v }
    req.body = JSON.generate(body) if body
    res = Net::HTTP.start(uri.host, uri.port, read_timeout: 60) { |h| h.request(req) }
    [ res.code.to_i, res.body.to_s.start_with?("{") ? JSON.parse(res.body) : res.body ]
  end

  around do |example|
    db = Rails.root.join("tmp", "race-spec.sqlite3").to_s
    env = { "RAILS_ENV" => "production", "AFORO_TEST_MODE" => "true", "AFORO_PORT" => RaceServer::PORT.to_s, "AFORO_ADDR" => "127.0.0.1",
            "AFORO_DB_URL" => db, "AFORO_CLOCK_FIXED" => "2027-03-01T12:00:00Z", "RAILS_LOG_LEVEL" => "error" }
    log = Rails.root.join("tmp", "race-spec.log").to_s
    pid = Process.spawn(env, RbConfig.ruby, Rails.root.join("bin", "aforo").to_s, out: log, err: log)
    begin
      ready = false
      120.times do
        ready = (http("http://127.0.0.1:#{RaceServer::PORT}", "get", "/readyz").first == 200 rescue false)
        break if ready
        sleep 0.5
      end
      raise "server did not start: #{File.read(log).last(2000)}" unless ready
      example.run
    ensure
      Process.kill(:KILL, pid) rescue nil
      Process.wait(pid) rescue nil
    end
  end

  it "keeps 50 concurrent bookings on 20 seats exact (RN-03, RN-04)" do
    _, login = http(base, "post", "/api/v1/auth/login", body: { email: Seed::AVA, password: Seed::PASSWORD })
    owner = login["accessToken"]
    code, ev = http(base, "post", "#{Seed::ORG}/events", token: owner,
                    body: { venueId: Seed::NW_HALL, title: "Race", start: "2027-03-25T14:00:00Z", end: "2027-03-25T16:00:00Z", capacity: 20, waitlistEnabled: true })
    expect(code).to eq(201)
    expect(http(base, "post", "#{Seed::ORG}/events/#{ev['id']}/publish", token: owner).first).to eq(200)
    _, users = http(base, "post", "/__test__/users", body: { orgId: Seed::NORTHWIND, count: 50, emailPrefix: "race" })
    tokens = users["users"].map { |u| u["accessToken"] }

    promises = tokens.map do |token|
      Concurrent::Promises.future do
        http(base, "post", "#{Seed::ORG}/events/#{ev['id']}/bookings", token: token, body: { seats: 1 }, headers: { "Idempotency-Key" => SecureRandom.uuid })
      end
    end
    results = Concurrent::Promises.zip(*promises).value!
    statuses = results.map(&:first)
    expect(statuses).to all(satisfy { |s| [ 201, 409 ].include?(s) }) # no 5xx, no storage-busy
    outcome = results.select { |s, _| s == 201 }.map { |_, b| b["status"] }.tally
    expect(outcome).to eq("confirmed" => 20, "waitlisted" => 10)
    expect(statuses.count(409)).to eq(20)
    _, availability = http(base, "get", "#{Seed::ORG}/events/#{ev['id']}/availability", token: owner)
    expect(availability.values_at("seatsTaken", "waitlistTaken")).to eq([ 20, 10 ])
    _, metrics = http(base, "get", "/metrics")
    expect(metrics).to include("aforo_bookings_total")
    expect(metrics).to include("rails_requests_total{") # yabeda-rails installed under bin/aforo
    expect(metrics).to include("aforo_sqlite_busy_timeout_ms 5000.0")
  end
end
