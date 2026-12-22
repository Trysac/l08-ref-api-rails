module Aforo
  # Graceful shutdown in front of a load balancer (wave 3). bin/aforo installs this as the Puma
  # master's SIGTERM handler once Puma has booted (Thruster, PID 1 in the image, relays the signal):
  #
  #   1. SIGTERM: App#drain! — /readyz answers 503 {"checks":{"shutdown":"draining"}} in every
  #      worker (the flag is in the shared store), while every other request is still served;
  #   2. after AFORO_DRAIN_SECONDS, Puma's own SIGTERM handler runs (its graceful stop: listeners
  #      closed, in-flight requests finished, workers stopped);
  #   3. a second SIGTERM during the wait skips the rest of it.
  #
  # The trap body only flips booleans and starts a thread: the store write (a mutex, SQLite) and
  # the log line run in that thread, because neither is allowed in a trap context.
  class Drain
    attr_reader :seconds

    # Installs the handler for `signal` and returns it; nil where the platform cannot trap it.
    def self.install(seconds, app: App, signal: "TERM", logger: Rails.logger)
      previous = Signal.trap(signal) { nil }
      resume = lambda do
        Signal.trap(signal, previous)
        Process.kill(signal, Process.pid)
      end
      drain = new(seconds, app: app, resume: resume, logger: logger)
      Signal.trap(signal) { drain.call }
      drain
    rescue ArgumentError
      nil
    end

    def initialize(seconds, app:, resume:, logger: nil, sleeper: ->(s) { sleep(s) })
      @seconds = seconds
      @app = app
      @resume = resume
      @logger = logger
      @sleeper = sleeper
      @started = false
      @resumed = false
      @thread = nil
    end

    def started? = @started

    # The signal handler. Returns the drain thread (nil on the second signal).
    def call
      return resume! if @started
      @started = true
      @thread = Thread.new do
        @app.drain!
        @app.state.close # the master forks no worker after this with an inherited handle
        @logger&.warn("aforo draining: /readyz answers 503 for #{seconds}s, then Puma stops")
        @sleeper.call(seconds) if seconds.positive?
        resume!
      end
    end

    private

    def resume!
      return nil if @resumed
      @resumed = true
      @thread.kill if @thread && @thread != Thread.current
      @resume.call
      nil
    end
  end
end
