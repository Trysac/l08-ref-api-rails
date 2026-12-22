require "rails_helper"

RSpec.describe "Aforo core" do
  let(:now) { Time.utc(2027, 3, 1, 12) }

  def state_file(name)
    path = Rails.root.join("tmp", "state-spec-#{name}-#{Process.pid}.sqlite3").to_s
    Aforo::SharedState::SqliteStore.wipe(path)
    path
  end

  def settings(env) = Aforo::Settings.new(env)

  describe Aforo::Rules do
    it "decides confirmed, waitlisted or full at the boundaries" do
      expect(described_class.decide(10, false, 8, 0, 2)).to eq("confirmed")
      expect(described_class.decide(10, false, 9, 0, 2)).to be_nil
      expect(described_class.decide(10, true, 10, 3, 2)).to eq("waitlisted")
      expect(described_class.decide(10, true, 10, 4, 2)).to be_nil
      expect(described_class.waitlist_capacity(10, true)).to eq(5)
      expect(described_class.waitlist_capacity(10, false)).to eq(0)
    end

    it "promotes FIFO and skips what does not fit (RN-06)" do
      expect(described_class.select_promotions(3, [ [ "a", 2 ], [ "b", 1 ] ])).to eq(%w[a b])
      expect(described_class.select_promotions(1, [ [ "a", 2 ], [ "b", 1 ] ])).to eq(%w[b])
      expect(described_class.select_promotions(2, [ [ "a", 2 ], [ "b", 1 ] ])).to eq(%w[a])
      expect(described_class.select_promotions(0, [ [ "a", 1 ] ])).to eq([])
    end

    it "applies the time windows" do
      expect(described_class.wire_status("published", now, now)).to eq("finished")
      expect(described_class.wire_status("published", now + 60, now)).to eq("published")
      expect(described_class.bookable?("published", now, now)).to be(false)
      expect(described_class.member_cancellation_open?(now, now + 120 * 60, 120)).to be(false)
      expect(described_class.member_cancellation_open?(now, now + 121 * 60, 120)).to be(true)
      expect(described_class.check_in_open?(now, now + 30 * 60, now + 3600)).to be(true)
      expect(described_class.check_in_open?(now, now - 3600, now)).to be(true)
      expect(described_class.check_in_open?(now, now - 7200, now - 60)).to be(false)
      expect(described_class.active_for_uniqueness?("checked_in")).to be(true)
      expect(described_class.cancelled_with_event?("checked_in")).to be(false)
    end
  end

  describe Aforo::Timestamps do
    it "formats milliseconds only when present and parses strict RFC 3339" do
      expect(described_class.format(now)).to eq("2027-03-01T12:00:00Z")
      expect(described_class.format(now + 0.25)).to eq("2027-03-01T12:00:00.250Z")
      expect(described_class.parse?("2027-03-01T07:00:00-05:00")).to eq(now)
      expect(described_class.parse?("2027-02-30T12:00:00Z")).to be_nil
      expect(described_class.parse?("2027-03-01 12:00")).to be_nil
      expect(described_class.parse?(nil)).to be_nil
      expect { described_class.parse("nope") }.to raise_error(ArgumentError, /nope/)
    end
  end

  describe "formats" do
    it "diffs JSON with escaped pointers" do
      diff = Aforo::JsonPatch.diff({ "a~b" => 1, "c/d" => 2, "gone" => 1 }, { "a~b" => 3, "c/d" => 2, "new" => nil })
      expect(diff).to eq([ { "op" => "remove", "path" => "/gone" }, { "op" => "replace", "path" => "/a~0b", "value" => 3 },
                           { "op" => "add", "path" => "/new", "value" => nil } ])
      expect(Aforo::JsonPatch.diff({ "c/d" => 2 }, { "c/d" => 5 })).to eq([ { "op" => "replace", "path" => "/c~1d", "value" => 5 } ])
      expect(Aforo::JsonPatch.removal).to eq([ { "op" => "remove", "path" => "" } ])
    end

    it "renders CSV with injection escaping" do
      expect(Aforo::Csv.render([ [ "1", "=cmd", "a,b", "2", "confirmed", "t", "" ] ]))
        .to eq("bookingId,displayName,email,seats,status,createdAt,checkedInAt\r\n1,'=cmd,\"a,b\",2,confirmed,t,\r\n")
      expect(Aforo::Csv.quote_cell("line\nbreak")).to eq("\"line\nbreak\"")
      expect(Aforo::Csv.escape_cell("-1")).to eq("'-1")
    end

    it "renders an iCalendar feed in UTC with escapes and folding" do
      events = [
        Aforo::Calendar::FeedEvent.new("e1", "Toronto; talk", "line1\nline2", now + 86_400, now + 93_600, "Hall", now),
        Aforo::Calendar::FeedEvent.new("e2", "Madrid", nil, now + 172_800, now + 180_000, "Sala", now)
      ]
      ics = Aforo::Calendar.render("Org, Inc", events, now)
      # Spec 1.1 (#15, RN-13): DTSTART/DTEND in UTC, no TZID and no VTIMEZONE.
      expect(ics).to include("X-WR-CALNAME:Org\\, Inc\r\n", "\r\nDTSTART:20270302T120000Z\r\n", "\r\nDTEND:20270302T140000Z\r\n",
                             "\r\nDTSTART:20270303T120000Z\r\n", "SUMMARY:Toronto\\; talk", "DESCRIPTION:line1\\nline2")
      expect(ics).not_to include("TZID", "VTIMEZONE")
      folded = Aforo::Calendar.fold("SUMMARY:#{'é' * 40}")
      expect(folded.length).to be > 1
      expect(folded.all? { |l| l.bytesize <= 75 }).to be(true)
    end
  end

  describe Aforo::Validator do
    def errors(schema, body) = described_class.errors(schema, body).map { |e| "#{e.field}:#{e.key}" }

    it "maps keywords to the oracle's field errors" do
      expect(errors("BookingCreate", { "seats" => 2 })).to be_empty
      expect(errors("BookingCreate", { "seats" => 9 })).to include("/seats:range")
      expect(errors("BookingCreate", { "seats" => "2" })).to include("/seats:type")
      expect(errors("BookingCreate", { "seats" => 1.5 })).to include("/seats:type")
      expect(errors("BookingCreate", {})).to include("/seats:required")
      expect(errors("BookingCreate", { "seats" => 1, "x" => 1 })).to include("/x:unknown")
      expect(errors("BookingCreate", [])).to include(":type")
      expect(errors("OrganizationCreate", { "name" => "x", "slug" => "Bad Slug" })).to include("/slug:pattern")
      expect(errors("OrganizationCreate", { "name" => "x", "slug" => "ok\nBAD" })).to include("/slug:pattern") # anchors cover the string
      expect(errors("OrganizationCreate", { "name" => "", "slug" => "ok" })).to include("/name:length")
      expect(errors("RegisterRequest", { "email" => "nope", "password" => "long-enough-pw", "displayName" => "x" })).to include("/email:format")
      expect(errors("WebhookSubscriptionCreate", { "url" => "https://a.example", "events" => [] })).to include("/events:length")
      expect(errors("WebhookSubscriptionCreate", { "url" => "https://a.example", "events" => %w[event.updated event.updated] })).to include("/events:unique")
      expect(errors("WebhookSubscriptionCreate", { "url" => "https://a.example", "events" => [ "nope" ] })).to include("/events/0:enum")
      expect(errors("EventUpdate", {})).to include(":empty")
      expect(errors("EventUpdate", { "start" => "yesterday" })).to include("/start:format")
    end

    it "accepts RFC 3986 URIs only" do
      expect(described_class.uri?("https://example.com/a?b=c")).to be(true)
      expect(described_class.uri?("https://Ï")).to be(false)
      expect(described_class.uri?("https://ex ample.com")).to be(false)
      expect(described_class.uri?("https://example.com/%zz")).to be(false)
      expect(described_class.uri?("mailto:a@b.c")).to be(false)
    end
  end

  describe "security" do
    it "issues ES256 tokens checked on the business clock" do
      issuer = Aforo::TokenIssuer.new(nil)
      token = issuer.issue("user-1", now)
      expect(issuer.verify(token, now + 60)).to eq("user-1")
      expect(issuer.verify(token, now + 16 * 60)).to be_nil
      head, payload, sig = token.split(".")
      flipped = sig.dup
      flipped[10] = flipped[10] == "A" ? "B" : "A"
      expect(issuer.verify([ head, payload, flipped ].join("."), now)).to be_nil
      # The non-canonical twin: a 64-byte signature leaves 4 spare bits in its last character, so
      # flipping the lowest one decodes to the same bytes. It must still be refused.
      alphabet = [ *"A".."Z", *"a".."z", *"0".."9", "-", "_" ]
      twin = sig[0..-2] + alphabet[alphabet.index(sig[-1]) ^ 1]
      lenient = ->(s) { Base64.decode64(s.tr("-_", "+/")) } # what the JWT gem effectively accepts
      expect(lenient.call(twin)).to eq(lenient.call(sig))
      expect(issuer.verify([ head, payload, twin ].join("."), now)).to be_nil
      expect(issuer.verify("a.b.c", now)).to be_nil
      expect(Aforo::TokenIssuer.new(nil).verify(token, now)).to be_nil
      forged = JWT.encode({ "sub" => "x", "jti" => "j", "exp" => now.to_i + 60 }, nil, "none", { "kid" => issuer.kid })
      expect(issuer.verify(forged, now)).to be_nil
    end

    it "loads a key file and rejects a wrong curve" do
      path = Rails.root.join("tmp", "jwt-spec.pem")
      File.write(path, Aforo::TokenIssuer.new_key_pem)
      a = Aforo::TokenIssuer.new(path.to_s)
      b = Aforo::TokenIssuer.new(path.to_s)
      expect(a.kid).to eq(b.kid)
      File.write(path, OpenSSL::PKey::EC.generate("secp384r1").private_to_pem)
      expect { Aforo::TokenIssuer.new(path.to_s) }.to raise_error(/P-256/)
    ensure
      FileUtils.rm_f(path)
    end

    it "hashes passwords as argon2id PHC with the spec's exact parameters" do
      phc = Aforo::PasswordHasher.hash("correct horse battery")
      expect(phc).to start_with("$argon2id$v=19$m=19456,t=2,p=1$")
      expect(Aforo::PasswordHasher.verify(phc, "correct horse battery")).to be(true)
      expect(Aforo::PasswordHasher.verify(phc, "wrong")).to be(false)
      expect(Aforo::PasswordHasher.verify("$argon2id$garbage", "x")).to be(false)
      expect(Aforo::PasswordHasher.verify("plain", "x")).to be(false)
      # Interoperable: the gem's own verifier accepts the hash.
      expect(Argon2::Password.verify_password("correct horse battery", phc)).to be(true)
      # The slots are bounded: when none frees up in time the request is told to retry (429).
      stub_const("Aforo::PasswordHasher::WAIT_SECONDS", 0)
      sem = Aforo::PasswordHasher::SLOTS
      taken = sem.drain_permits
      expect { Aforo::PasswordHasher.hash("x") }.to raise_error(Aforo::Problem) { |e| expect(e.code).to eq("rate-limited") }
      sem.release(taken)
    end

    it "signs opaque strings strictly and seals secrets" do
      signer = Aforo::Signer.new("k" * 32)
      value = signer.sign("payload")
      expect(signer.verify(value)).to eq("payload")
      expect(signer.verify("#{value}x")).to be_nil
      expect(signer.verify(value.sub(".", "!"))).to be_nil
      expect(signer.verify(nil)).to be_nil
      expect(Aforo::Signer.new("j" * 32).verify(value)).to be_nil
      box = Aforo::SecretBox.new("a" * 40)
      sealed = box.seal("whsec_abc")
      expect(box.open(sealed)).to eq("whsec_abc")
      expect(Aforo::SecretBox.new("b" * 40).open(sealed)).to be_nil
      expect(box.open("short")).to be_nil
      expect(Aforo::Crypto.webhook_signature("whsec_k", 1_700_000_000, "{}")).to match(/\At=1700000000,v1=\h{64}\z/)
    end

    it "allows only global addresses" do
      { "8.8.8.8" => true, "2606:4700:4700::1111" => true, "127.0.0.1" => false, "10.1.2.3" => false, "172.16.0.1" => false,
        "192.168.1.1" => false, "169.254.169.254" => false, "100.64.0.1" => false, "0.0.0.0" => false, "::1" => false,
        "fc00::1" => false, "fe80::1" => false, "::ffff:127.0.0.1" => false, "224.0.0.1" => false, "nope" => false }.each do |ip, global|
        expect(Aforo::Crypto.global_ip?(ip)).to be(global), ip
      end
    end

    it "checks every resolved address of an https URL" do
      resolver = ->(host) { { "public.example" => [ "93.184.216.34" ], "mixed.example" => [ "93.184.216.34", "10.0.0.1" ], "none.example" => [] }.fetch(host) { raise Resolv::ResolvError } }
      expect(Aforo::Crypto.public_https?("https://public.example/hook", resolver)).to be(true)
      expect(Aforo::Crypto.public_https?("http://public.example/hook", resolver)).to be(false)
      expect(Aforo::Crypto.public_https?("https://mixed.example/hook", resolver)).to be(false)
      expect(Aforo::Crypto.public_https?("https://none.example/hook", resolver)).to be(false)
      expect(Aforo::Crypto.public_https?("https://unknown.example/hook", resolver)).to be(false)
      expect(Aforo::Crypto.public_https?("https://127.0.0.1/hook", resolver)).to be(false)
      expect(Aforo::Crypto.public_https?("https://8.8.8.8/hook", resolver)).to be(true)
      expect(Aforo::Crypto.public_https?("not a url", resolver)).to be(false)
    end
  end

  describe Aforo::Settings do
    it "hardens outside test mode" do
      expect { settings({}) }.to raise_error(ArgumentError, /AFORO_WEBHOOK_SECRET_KEY/)
      expect { settings("AFORO_WEBHOOK_SECRET_KEY" => "k" * 32) }.to raise_error(ArgumentError, /JWT/)
      expect { settings("AFORO_TEST_MODE" => "true", "AFORO_ADDR" => "0.0.0.0") }.to raise_error(ArgumentError, /loopback/)
      any = settings("AFORO_TEST_MODE" => "true", "AFORO_ADDR" => "0.0.0.0", "AFORO_TEST_BIND_ANY" => "true")
      expect(any.test_bind_any?).to be(true) # the container opt-in (docker phase D2)
      expect do
        expect(settings("AFORO_WEBHOOK_SECRET_KEY" => "k" * 32, "AFORO_JWT_PRIVATE_KEY_FILE" => "jwt.pem",
                        "AFORO_TEST_BIND_ANY" => "true").test_bind_any?).to be(false)
      end.to output(/ignored without AFORO_TEST_MODE/).to_stderr
      expect { settings("AFORO_TEST_MODE" => "true", "AFORO_DB_URL" => "postgres://x") }.to raise_error(ArgumentError, /SQLite/)
      expect { settings("AFORO_TEST_MODE" => "true", "AFORO_CLOCK_FIXED" => "soon") }.to raise_error(ArgumentError, /RFC 3339/)
      expect { settings("AFORO_TEST_MODE" => "1", "AFORO_TRUSTED_PROXIES" => "nope") }.to raise_error(ArgumentError, /not an IP/)
      prod = settings("AFORO_WEBHOOK_SECRET_KEY" => "k" * 32, "AFORO_JWT_PRIVATE_KEY_FILE" => "jwt.pem",
                      "AFORO_TRUSTED_PROXIES" => "::ffff:10.0.0.1, 10.0.0.2", "AFORO_DB_URL" => "sqlite://x.sqlite3")
      expect(prod.test_mode?).to be(false)
      expect(prod.trusted_proxies).to include("10.0.0.1", "10.0.0.2")
      expect(prod.client_address("10.0.0.2", "198.51.100.9, 10.0.0.1")).to eq("198.51.100.9")
      expect(prod.client_address("10.0.0.2", "not-an-ip")).to eq("10.0.0.2")
      expect(prod.client_address("10.0.0.2", "10.0.0.1")).to eq("10.0.0.2")
      expect(prod.client_address("203.0.113.7", "198.51.100.9")).to eq("203.0.113.7")
      expect(prod.signing_key).to be_present
      expect(prod.queue_db_path).to eq("x-queue.sqlite3")
      test = settings("AFORO_TEST_MODE" => "1", "AFORO_CLOCK_FIXED" => "2027-03-01T12:00:00Z")
      expect(test.now).to eq(now)
      expect(test.signing_key).to be_nil
    end

    it "limits per subject in fixed windows and groups IPv6 by /64" do
      limiter = Aforo::RateLimiter.new
      2.times { expect(limiter.hit("login", "ip", 2).allowed).to be(true) }
      third = limiter.hit("login", "ip", 2)
      expect(third.allowed).to be(false)
      expect(third.headers["Retry-After"]).to be_present
      expect(limiter.hit("login", "other", 2).allowed).to be(true)
      limiter.clear
      expect(limiter.size).to eq(0)
      expect(Aforo::RateLimiter.subject("2001:db8:1:2:aaaa::1")).to eq("2001:db8:1:2::/64")
      expect(Aforo::RateLimiter.subject("::ffff:10.0.0.5")).to eq("10.0.0.5")
      expect(Aforo::RateLimiter.subject("unknown")).to eq("unknown")
    end

    it "keeps a 600-second window through the once-a-minute sweep (spec 2.0, invite)" do
      [ Aforo::SharedState::MemoryStore.new, Aforo::SharedState::SqliteStore.new(state_file("invite")) ].each do |store|
        limiter = Aforo::RateLimiter.new(store)
        clock = 1000.0
        allow(limiter).to receive(:mono) { clock }
        expect(limiter.hit("invite", "u", 1, 600).allowed).to be(true)
        clock += 120 # the sweep runs; the invite window is still open
        expect(limiter.hit("invite", "u", 1, 600).allowed).to be(false)
        expect(limiter.hit("login", "u", 1).allowed).to be(true) # a 60 s window swept and started again
        clock += 600
        expect(limiter.hit("invite", "u", 1, 600).allowed).to be(true)
      end
    end
  end

  describe Aforo::SharedState do
    it "shares one window and one in-flight marker between workers (ADR 0006)" do
      path = state_file("share")
      worker_a = Aforo::RateLimiter.new(Aforo::SharedState::SqliteStore.new(path))
      worker_b = Aforo::RateLimiter.new(Aforo::SharedState::SqliteStore.new(path))
      first = worker_a.hit("user", "u1", 3)
      expect(first.headers["RateLimit"]).to match(/"user";r=2;t=\d+/)
      expect(worker_b.hit("user", "u1", 3).headers["RateLimit"]).to start_with("\"user\";r=1;")
      expect(worker_a.hit("user", "u1", 3).allowed).to be(true)
      refused = worker_b.hit("user", "u1", 3)
      expect(refused.allowed).to be(false)
      expect(refused.headers["RateLimit"]).to start_with("\"user\";r=0;")
      expect(refused.headers["Retry-After"]).to be_present
      expect(worker_a.hit("user", "u2", 3).allowed).to be(true)
      expect(worker_a.size).to eq(2)

      a = Aforo::SharedState::SqliteStore.new(path)
      b = Aforo::SharedState::SqliteStore.new(path)
      expect(a.claim("u1:k", 10.0)).to be(true)
      expect(b.claim("u1:k", 11.0)).to be(false)
      b.release("u1:k")
      expect(b.claim("u1:k", 12.0)).to be(true)
      expect(a.claim("u1:k", 12.0 + Aforo::SharedState::STALE_CLAIM_SECONDS)).to be(true) # a dead worker's marker expires
      a.clear
      expect(b.size).to eq(0)
      expect(b.claim("u1:k", 13.0)).to be(true)
      a.close
      expect(a.claim("u1:k", 14.0)).to be(false) # reopens on the next use
      [ a, b ].each(&:close)
    end

    it "counts exactly under concurrent hits from several connections" do
      path = state_file("race")
      stores = Array.new(4) { Aforo::SharedState::SqliteStore.new(path) }
      results = Array.new(8) { |i| Thread.new { Array.new(25) { stores[i % 4].hit("ip:x", 1.0, 120, 60).last } } }.flat_map(&:value)
      expect(results.sort).to eq((1..120).to_a + [ 121 ] * 80)
    end

    it "sums a counter over the per-process metric files that Puma workers write" do
      dir = Rails.root.join("tmp", "metrics-spec-#{Process.pid}").to_s
      FileUtils.rm_rf(dir)
      FileUtils.mkdir_p(dir)
      previous = Prometheus::Client.config.data_store
      Prometheus::Client.config.data_store = Prometheus::Client::DataStores::DirectFileStore.new(dir: dir)
      counter = Prometheus::Client::Counter.new(:spec_total, docstring: "spec", labels: [ :outcome ])
      2.times { counter.increment(labels: { outcome: "confirmed" }) }
      expect(counter.values).to eq({ { outcome: "confirmed" } => 2.0 }) # read back through CGI.parse
    ensure
      Prometheus::Client.config.data_store = previous
      FileUtils.rm_rf(dir)
    end

    it "shares the shutdown flag between workers and keeps it across a test reset" do
      path = state_file("drain")
      master = Aforo::SharedState::SqliteStore.new(path)
      worker = Aforo::SharedState::SqliteStore.new(path)
      expect(worker.draining?).to be(false)
      master.drain!
      master.drain! # idempotent
      expect(worker.draining?).to be(true)
      worker.clear
      expect(master.draining?).to be(true)
      memory = Aforo::SharedState::MemoryStore.new
      expect(memory.draining?).to be(false)
      memory.drain!
      expect(memory.draining?).to be(true)
      [ master, worker ].each(&:close)
    end

    it "keeps the memory store's claims and picks the store from the settings" do
      store = Aforo::SharedState::MemoryStore.new
      expect(store.claim("k", 1.0)).to be(true)
      expect(store.claim("k", 2.0)).to be(false)
      store.release("k")
      expect(store.claim("k", 3.0)).to be(true)
      expect(store.close).to be_nil
      expect(described_class.build(settings("AFORO_TEST_MODE" => "1"))).to be_a(Aforo::SharedState::MemoryStore)
      clustered = settings("AFORO_TEST_MODE" => "1", "WEB_CONCURRENCY" => "4", "AFORO_DB_URL" => "/data/a.sqlite3")
      expect(clustered.workers).to eq(4)
      expect(described_class.build(clustered)).to be_a(Aforo::SharedState::SqliteStore)
      expect(clustered.state_db_path).to eq("/data/a-state.sqlite3")
      expect(settings("AFORO_TEST_MODE" => "1", "AFORO_SHARED_STATE" => "sqlite").shared_state?).to be(true)
      expect(Aforo::Metrics.multi_process_dir({ "WEB_CONCURRENCY" => "1" })).to be_nil
      expect(Aforo::Metrics.multi_process_dir({ "WEB_CONCURRENCY" => "3", "AFORO_METRICS_DIR" => "/m" })).to eq("/m")
    end
  end

  describe Aforo::Drain do
    let(:fake_app) do
      Struct.new(:state, :drained) do
        def drain! = self.drained = (drained || 0) + 1
      end.new(Aforo::SharedState::MemoryStore.new)
    end

    it "marks the app draining, waits, then hands SIGTERM back to Puma once" do
      slept = []
      resumed = 0
      drain = described_class.new(5, app: fake_app, resume: -> { resumed += 1 }, sleeper: ->(s) { slept << s })
      expect(drain.started?).to be(false)
      drain.call.join
      expect(fake_app.drained).to eq(1)
      expect(slept).to eq([ 5 ])
      expect(resumed).to eq(1)
      drain.call # a later signal does not hand it back twice
      expect(resumed).to eq(1)
    end

    it "skips the wait on a second SIGTERM" do
      resumed = 0
      gate = Queue.new
      drain = described_class.new(30, app: fake_app, resume: -> { resumed += 1 }, sleeper: ->(_) { gate.pop })
      thread = drain.call
      sleep 0.01 until fake_app.drained
      expect(drain.call).to be_nil
      expect(resumed).to eq(1)
      thread.join(1)
      expect(thread.alive?).to be(false)
      expect(resumed).to eq(1)
    end

    it "reads AFORO_DRAIN_SECONDS within 0..60 and installs a handler that restores the previous one" do
      expect(settings("AFORO_TEST_MODE" => "1").drain_seconds).to eq(0)
      expect(settings("AFORO_TEST_MODE" => "1", "AFORO_DRAIN_SECONDS" => "5").drain_seconds).to eq(5.0)
      expect(settings("AFORO_TEST_MODE" => "1", "AFORO_DRAIN_SECONDS" => "600").drain_seconds).to eq(60)
      expect(settings("AFORO_TEST_MODE" => "1", "AFORO_DRAIN_SECONDS" => "x").drain_seconds).to eq(0)
      seen = []
      original = Signal.trap("TERM") { seen << :puma }
      begin
        drain = described_class.install(0, app: fake_app, signal: "TERM", logger: nil)
        expect(drain).to be_a(described_class)
        allow(Process).to receive(:kill)
        drain.call.join
        expect(fake_app.drained).to eq(1)
        expect(Process).to have_received(:kill).with("TERM", Process.pid)
        expect(Signal.trap("TERM", "DEFAULT")).to be_a(Proc) # Puma's handler is back in place
      ensure
        Signal.trap("TERM", original || "DEFAULT")
      end
    end
  end

  it "negotiates the problem language by q-value" do
    expect(Aforo::ProblemCatalog.negotiate("en;q=0.2, es-PE;q=0.9")).to eq("es")
    expect(Aforo::ProblemCatalog.negotiate("fr, de")).to eq("en")
    expect(Aforo::ProblemCatalog.negotiate("es;q=0, en;q=0.1")).to eq("en")
    expect(Aforo::ProblemCatalog.negotiate(nil)).to eq("en")
  end

  it "keeps the shipped contract identical to the pinned spec, and every route covered" do
    pinned = Rails.root.join(".aforo-spec", "contract")
    expect(pinned).to exist if ENV["CI"] # the pin is a CI prerequisite: a missing checkout must fail, not pass
    { "openapi.yaml" => "openapi.yaml", "problems.yaml" => "problems.yaml", "seed/seed-v1.json" => "seed-v1.json" }.each do |spec, copy|
      next unless pinned.join(spec).exist?
      expect(Aforo::Contract.read(copy)).to eq(File.read(pinned.join(spec), encoding: "UTF-8")), "#{copy} drifted from the pinned spec"
    end
    report, gaps = Aforo::Policies.report
    expect(gaps).to eq(0)
    expect(report).to include("| POST | `/api/v1/orgs/{orgId}/events/{eventId}/bookings` | Bearer (ES256) |")
    broken = AforoRoutes::ALL.map { |r| r.path == "/api/v1/me" ? r.with(auth: false) : r } + [ AforoRoutes::Row.new("GET", "/nope", "x#y", false, nil, false, nil) ]
    expect(Aforo::Policies.report(broken).last).to eq(2)
  end
end
