require "rails_helper"

# The outbox pump against stubbed receivers (WebMock): order, signatures, back-off and failure paths.
RSpec.describe WebhookPumpJob, type: :request do
  let(:org) { Seed::ORG }

  def subscribe(owner, url, events = [ "booking.confirmed", "booking.cancelled" ])
    call(:post, "#{org}/webhooks", token: owner, json: { url: url, events: events })
    expect(response.status).to eq(201)
    body_json
  end

  def deliveries(hook) = WebhookDelivery.where(webhook_id: hook["id"]).order(:seq).to_a

  before do
    WebhookSubscription.where(uid: Seed::NW_WEBHOOK).update_all(active: false) # the seed receiver is not running here
  end

  it "delivers signed payloads in commit order and records success" do
    owner = login(Seed::AVA)
    member = login(Seed::EMMA)
    stub = stub_request(:post, "http://127.0.0.1:9101/ok").to_return(status: 204)
    hook = subscribe(owner, "http://127.0.0.1:9101/ok")
    call(:post, "#{org}/events/#{Seed::OPEN}/bookings", token: member, json: { seats: 1 }, headers: key)
    booking = body_json["id"]
    call(:post, "#{org}/bookings/#{booking}/cancel", token: member)
    perform_enqueued_jobs(only: described_class)
    expect(stub).to have_been_requested.twice
    types = []
    expect(a_request(:post, "http://127.0.0.1:9101/ok").with do |req|
      types << req.headers["Aforo-Event-Type"]
      sig = req.headers["Aforo-Signature"]
      t = sig[/t=(\d+)/, 1]
      sig == Aforo::Crypto.webhook_signature(hook["secret"], t.to_i, req.body)
    end).to have_been_made.twice
    expect(types).to eq(%w[booking.confirmed booking.cancelled])
    expect(deliveries(hook).map(&:status)).to eq(%w[succeeded succeeded])
    expect(deliveries(hook).map(&:attempts)).to eq([ 1, 1 ])
  end

  it "backs off after a failure, fails after seven attempts and honours redeliver" do
    owner = login(Seed::AVA)
    member = login(Seed::EMMA)
    stub_request(:post, "http://127.0.0.1:9101/fail").to_return(status: 500)
    hook = subscribe(owner, "http://127.0.0.1:9101/fail", [ "booking.confirmed" ])
    call(:post, "#{org}/events/#{Seed::OPEN}/bookings", token: member, json: { seats: 1 }, headers: key)
    perform_enqueued_jobs(only: described_class)
    d = deliveries(hook).first
    expect([ d.status, d.attempts, d.response_status ]).to eq([ "pending", 1, 500 ])
    expect(d.next_attempt_at).to eq(Aforo::App.now + 60) # business clock
    expect(enqueued_jobs.map { |j| j["job_class"] }).to include("WebhookPumpJob") # rescheduled for the back-off
    clear_enqueued_jobs

    d.update_columns(attempts: 6, due_unix_ms: 0)
    described_class.perform_now(d.webhook_id, d.resource_id)
    expect(d.reload.status).to eq("failed")

    call(:post, "#{org}/webhooks/#{hook['id']}/deliveries/#{d.uid}/redeliver", token: owner)
    expect(response.status).to eq(202)
    expect(d.reload.status).to eq("pending")
    d.update_columns(lease_until_unix_ms: described_class.now_ms + 60_000)
    call(:post, "#{org}/webhooks/#{hook['id']}/deliveries/#{d.uid}/redeliver", token: owner)
    expect(d.reload.redeliver_requested).to be(true)
  end

  it "counts transport errors and unreadable secrets as failed attempts" do
    owner = login(Seed::AVA)
    member = login(Seed::EMMA)
    stub_request(:post, "http://127.0.0.1:9101/down").to_raise(Errno::ECONNREFUSED)
    hook = subscribe(owner, "http://127.0.0.1:9101/down", [ "booking.confirmed" ])
    call(:post, "#{org}/events/#{Seed::OPEN}/bookings", token: member, json: { seats: 1 }, headers: key)
    perform_enqueued_jobs(only: described_class)
    expect(deliveries(hook).first.attempts).to eq(1)
    expect(deliveries(hook).first.response_status).to be_nil

    other = subscribe(owner, "http://127.0.0.1:9101/down", [ "booking.cancelled" ])
    WebhookSubscription.where(uid: other["id"]).update_all(sealed_secret: "garbage-garbage-garbage-garbage")
    call(:post, "#{org}/bookings/#{Booking.order(:seq).last.uid}/cancel", token: member)
    perform_enqueued_jobs(only: described_class)
    expect(deliveries(other).first.attempts).to eq(1)
  end

  it "fails deliveries of an inactive subscription and sweeps due queues" do
    owner = login(Seed::AVA)
    member = login(Seed::EMMA)
    hook = subscribe(owner, "http://127.0.0.1:9101/ok", [ "booking.confirmed" ])
    call(:post, "#{org}/events/#{Seed::OPEN}/bookings", token: member, json: { seats: 1 }, headers: key)
    clear_enqueued_jobs
    expect { OutboxSweepJob.perform_now }.to have_enqueued_job(described_class).with(hook["id"], Booking.order(:seq).last.uid)
    WebhookSubscription.where(uid: hook["id"]).update_all(active: false)
    perform_enqueued_jobs(only: described_class)
    expect(deliveries(hook).first.status).to eq("failed")
  end

  it "bounds an attempt: a slow receiver times out and a stale pump records nothing" do
    owner = login(Seed::AVA)
    member = login(Seed::EMMA)
    stub_request(:post, "http://127.0.0.1:9101/slow").to_raise(Timeout::Error)
    hook = subscribe(owner, "http://127.0.0.1:9101/slow", [ "booking.confirmed" ])
    call(:post, "#{org}/events/#{Seed::OPEN}/bookings", token: member, json: { seats: 1 }, headers: key)
    perform_enqueued_jobs(only: described_class)
    d = deliveries(hook).first
    expect([ d.attempts, d.response_status, d.lease_until_unix_ms ]).to eq([ 1, nil, 0 ])

    # A pump whose lease was taken over by another records nothing.
    job = described_class.new
    stale = described_class::Job.new(d, hook["url"], hook["secret"], 12_345)
    d.update_columns(lease_until_unix_ms: 99_999)
    job.send(:record, stale, 204)
    expect(d.reload.attempts).to eq(1)
  end

  it "drains at most 64 KiB of a response and still records the status" do
    owner = login(Seed::AVA)
    member = login(Seed::EMMA)
    stub_request(:post, "http://127.0.0.1:9101/big").to_return(status: 200, body: "x" * (512 * 1024))
    hook = subscribe(owner, "http://127.0.0.1:9101/big", [ "booking.confirmed" ])
    call(:post, "#{org}/events/#{Seed::OPEN}/bookings", token: member, json: { seats: 1 }, headers: key)
    perform_enqueued_jobs(only: described_class)
    expect(deliveries(hook).first.status).to eq("succeeded")
  end

  it "schedules one delayed wake-up per queue and due time" do
    described_class::WAKEUPS.clear
    due = described_class.now_ms + 60_000
    expect { 3.times { described_class.wake_at("w", "r", due) } }.to have_enqueued_job(described_class).exactly(:once)
  end

  it "purges expired idempotency records, refresh tokens and empty revoked families" do
    IdempotencyRecord.create!(user_id: "u", key: "k", body_hash: "h", status: 201, response_body: "{}", expires_at: Aforo::App.now - 1)
    RefreshToken.create!(token_hash: "t", user_id: "u", family_id: "f", expires_at: Aforo::App.now - 1)
    RevokedFamily.create!(family_id: "f")
    PurgeJob.perform_now
    expect([ IdempotencyRecord.count, RefreshToken.where(token_hash: "t").count, RevokedFamily.count ]).to eq([ 0, 0, 0 ])
  end
end
