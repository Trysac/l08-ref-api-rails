require "ipaddr"

module Aforo
  # Process configuration from the environment (spec §3.9), with the hardening the R1 twins share:
  # test mode only on loopback (or, in a container, with the explicit AFORO_TEST_BIND_ANY opt-in); outside it a 32+ character webhook key and a JWT key file are
  # required. The database path is the primary SQLite file; the queue and cache files sit next to it.
  class Settings
    attr_reader :addr, :port, :db_path, :jwt_key_file, :webhook_key, :clock_fixed, :trusted_proxies, :otlp_endpoint

    def initialize(env = ENV)
      @test_mode = %w[true 1].include?(env["AFORO_TEST_MODE"].to_s.downcase)
      # Docker phase D2: test mode inside an isolated container network whose port is published on
      # 127.0.0.1 only. Honoured only together with test mode; production ignores it.
      bind_any = %w[true 1].include?(env["AFORO_TEST_BIND_ANY"].to_s.downcase)
      warn "AFORO_TEST_BIND_ANY is ignored without AFORO_TEST_MODE" if bind_any && !@test_mode
      @test_bind_any = bind_any && @test_mode
      @port = Integer(env["AFORO_PORT"].presence || 8080, exception: false) || 8080
      @addr = env["AFORO_ADDR"].presence || "127.0.0.1"
      db = env["AFORO_DB_URL"].to_s
      if db.start_with?("postgres", "Server=")
        raise ArgumentError, "AFORO_DB_URL: L08 runs on SQLite by design (ADR 0001); give a file path"
      end
      db = db.delete_prefix("sqlite://")
      @db_path = db.presence || File.join(Dir.tmpdir, "aforo-l08-#{@port}.sqlite3")
      @clock_fixed = nil
      if (raw = env["AFORO_CLOCK_FIXED"].presence)
        if @test_mode
          @clock_fixed = Timestamps.parse?(raw) or raise ArgumentError, "AFORO_CLOCK_FIXED is not an RFC 3339 timestamp"
        else
          warn "AFORO_CLOCK_FIXED is ignored without AFORO_TEST_MODE (spec §3.8)"
        end
      end
      @jwt_key_file = env["AFORO_JWT_PRIVATE_KEY_FILE"].presence
      @webhook_key = env_or_file(env, "AFORO_WEBHOOK_SECRET_KEY")
      @trusted_proxies = env["AFORO_TRUSTED_PROXIES"].to_s.split(",").map(&:strip).reject(&:empty?).map { |p| self.class.normalize_ip(p) }.to_set
      @otlp_endpoint = env["OTEL_EXPORTER_OTLP_ENDPOINT"].presence
      # Puma workers (cluster mode, Linux only; ADR 0006). More than one needs the shared store;
      # AFORO_SHARED_STATE=sqlite forces it with one process (specs, Windows).
      @workers = Integer(env["WEB_CONCURRENCY"].presence || 0, exception: false) || 0
      @shared_state = @workers > 1 || env["AFORO_SHARED_STATE"].to_s.downcase == "sqlite"
      # Seconds between SIGTERM and Puma's graceful stop while /readyz answers "draining" (0..60).
      @drain_seconds = (Float(env["AFORO_DRAIN_SECONDS"].presence || 0, exception: false) || 0).clamp(0, 60)
      harden!
    end

    def test_mode? = @test_mode
    def test_bind_any? = @test_bind_any
    def workers = @workers
    def shared_state? = @shared_state
    def drain_seconds = @drain_seconds

    # The client address: X-Forwarded-For is honoured only from a trusted proxy, walked right to left.
    def client_address(remote_addr, forwarded_for)
      peer = (self.class.normalize_ip(remote_addr.to_s) rescue remote_addr.to_s)
      return peer if !trusted_proxies.include?(peer) || forwarded_for.to_s.empty?
      forwarded_for.to_s.split(",").map(&:strip).reverse_each do |hop|
        canonical = (self.class.normalize_ip(hop) rescue nil)
        return peer if canonical.nil?
        return canonical unless trusted_proxies.include?(canonical)
      end
      peer
    end
    def now = @clock_fixed || Time.now.utc

    # HMAC key of cursors and calendar tokens, derived (domain-separated) from the persistent key
    # material so they survive restarts; random in bare test mode.
    def signing_key = webhook_key.present? ? OpenSSL::Digest::SHA256.digest("aforo-signer-v1:#{webhook_key}") : nil

    def queue_db_path = db_path.sub(/(\.sqlite3)?\z/, "-queue.sqlite3")
    # The rate-limit windows and in-flight markers shared by Puma workers (ADR 0006); ephemeral.
    def state_db_path = db_path.sub(/(\.sqlite3)?\z/, "-state.sqlite3")
    def cache_db_path = db_path.sub(/(\.sqlite3)?\z/, "-cache.sqlite3")

    # Canonical text of an address (IPv4-mapped IPv6 as IPv4).
    def self.normalize_ip(value)
      ip = IPAddr.new(value)
      (ip.ipv4_mapped? ? ip.native : ip).to_s
    rescue IPAddr::InvalidAddressError
      raise ArgumentError, "AFORO_TRUSTED_PROXIES: '#{value}' is not an IP address"
    end

    private

    def env_or_file(env, name)
      return env[name] if env[name].present?
      path = env["#{name}_FILE"]
      path.present? && File.exist?(path) ? File.read(path).strip : nil
    end

    def loopback?(host) = host == "localhost" || (IPAddr.new(host).loopback? rescue false)

    def harden!
      if test_mode?
        # Test mode hands out owner tokens without a password: never off loopback (spec §3.9).
        raise ArgumentError, "AFORO_TEST_MODE requires a loopback AFORO_ADDR (or AFORO_TEST_BIND_ANY)" unless loopback?(addr) || test_bind_any?
        return
      end
      if webhook_key.to_s.length < 32
        raise ArgumentError, "AFORO_WEBHOOK_SECRET_KEY (or _FILE) of at least 32 characters is required outside test mode"
      end
      raise ArgumentError, "AFORO_JWT_PRIVATE_KEY_FILE is required outside test mode (bin/aforo keygen writes one)" if jwt_key_file.blank?
    end
  end

  # Fixed windows (60 s; 600 s for invite) that start at the first hit and use real elapsed time
  # (spec §3.5), one per (policy, subject); IPv6 clients are limited per /64. The counting lives in
  # a SharedState store: process memory with one Puma process, a shared SQLite file with Puma's
  # cluster mode (ADR 0006, amending ADR 0002), so a user's 120/min stays 120 whatever the workers.
  class RateLimiter
    Decision = Data.define(:allowed, :headers)

    attr_reader :store

    def initialize(store = SharedState::MemoryStore.new)
      @store = store
    end

    def self.subject(ip)
      addr = IPAddr.new(ip)
      return addr.native.to_s if addr.ipv4_mapped?
      return addr.to_s if addr.ipv4?
      "#{addr.mask(64)}/64"
    rescue IPAddr::InvalidAddressError
      ip
    end

    def hit(policy, subject, quota, window = 60)
      now = mono
      start, used = store.hit("#{policy}:#{subject}", now, quota, window)
      allowed = used <= quota
      reset = [ 1, (window - (now - start)).ceil ].max
      headers = {
        "RateLimit-Policy" => "\"#{policy}\";q=#{quota};w=#{window}",
        "RateLimit" => "\"#{policy}\";r=#{[ 0, quota - used ].max};t=#{reset}"
      }
      headers["Retry-After"] = reset.to_s unless allowed
      Decision.new(allowed, headers)
    end

    def clear = store.clear
    def size = store.size

    private

    def mono = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end
end
