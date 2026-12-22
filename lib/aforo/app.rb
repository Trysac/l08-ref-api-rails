module Aforo
  # The process-wide collaborators, built once at boot (config/initializers/aforo.rb).
  class App
    API_BASE = "/api/v1".freeze
    STAFF_ROLES = %w[staff owner].freeze
    OWNER_ROLE = %w[owner].freeze

    class << self
      # Built on first use, so Rake tasks and tools run without the runtime key material.
      def instance = @instance ||= new(Settings.new)

      def boot!(settings = Settings.new)
        @instance = new(settings)
      end

      def booted? = !@instance.nil?

      delegate_missing_to :instance
    end

    attr_reader :settings, :issuer, :signer, :box, :catalog, :limiter, :seed, :seed_hash, :state

    def initialize(settings)
      @settings = settings
      @issuer = TokenIssuer.new(settings.jwt_key_file)
      @signer = Signer.new(settings.signing_key)
      @box = SecretBox.new(settings.webhook_key)
      @catalog = ProblemCatalog.new(Contract.problems)
      @state = SharedState.build(settings) # memory, or SQLite shared by Puma workers (ADR 0006)
      @limiter = RateLimiter.new(@state)
      @seed = Contract.seed
      @seed_hash = PasswordHasher.hash(seed.dig("defaults", "password")) # once: seed and test users share it
      @draining = false
    end

    def now = settings.now
    def test_mode? = settings.test_mode?
    # Shutdown (bin/aforo, Aforo::Drain): /readyz answers 503 "draining" from here on. With Puma
    # workers the flag lives in the shared store, because SIGTERM reaches the master only.
    def drain!
      @draining = true
      state.drain!
    end

    def draining? = @draining || state.draining?
    def self.new_id = SecureRandom.uuid_v7

    # Test mode (spec §3.9): back to the seed, limits and in-flight markers cleared.
    def reset!
      SeedLoader.reset!(seed, seed_hash, box)
      state.clear # rate-limit windows and in-flight markers, for every worker
    end

    def claim(user, key) = state.claim("#{user}:#{key}", Process.clock_gettime(Process::CLOCK_MONOTONIC))
    def release(user, key) = state.release("#{user}:#{key}")
  end
end
