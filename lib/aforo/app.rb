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

    attr_reader :settings, :issuer, :signer, :box, :catalog, :limiter, :seed, :seed_hash, :in_flight

    def initialize(settings)
      @settings = settings
      @issuer = TokenIssuer.new(settings.jwt_key_file)
      @signer = Signer.new(settings.signing_key)
      @box = SecretBox.new(settings.webhook_key)
      @catalog = ProblemCatalog.new(Contract.problems)
      @limiter = RateLimiter.new
      @seed = Contract.seed
      @seed_hash = PasswordHasher.hash(seed.dig("defaults", "password")) # once: seed and test users share it
      @in_flight = Concurrent::Map.new
      @draining = false
    end

    def now = settings.now
    def test_mode? = settings.test_mode?
    def drain! = @draining = true
    def draining? = @draining
    def self.new_id = SecureRandom.uuid_v7

    # Test mode (spec §3.9): back to the seed, limits and in-flight markers cleared.
    def reset!
      SeedLoader.reset!(seed, seed_hash, box)
      limiter.clear
      in_flight.clear
    end

    def claim(user, key) = in_flight.put_if_absent("#{user}:#{key}", true).nil?
    def release(user, key) = in_flight.delete("#{user}:#{key}")
  end
end
