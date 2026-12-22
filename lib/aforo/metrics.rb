module Aforo
  VERSION = ENV.fetch("AFORO_VERSION", "1.1.0")

  # Custom meters on Yabeda (yabeda-rails adds the request metrics); /metrics renders the
  # Prometheus text format from the same registry.
  module Metrics
    module_function

    # With Puma workers (ADR 0006) each process counts on its own: the registry then keeps its values
    # in per-process files that any worker sums up when /metrics is scraped. bin/aforo empties the
    # directory before Puma forks.
    def multi_process_dir(env = ENV)
      return nil unless Integer(env["WEB_CONCURRENCY"].presence || 0, exception: false).to_i > 1
      env["AFORO_METRICS_DIR"].presence || File.join(Dir.tmpdir, "aforo-metrics-#{env.fetch('AFORO_PORT', '8080')}")
    end

    def setup!
      if (dir = multi_process_dir)
        FileUtils.mkdir_p(dir)
        Prometheus::Client.config.data_store = Prometheus::Client::DataStores::DirectFileStore.new(dir: dir)
      end
      Yabeda.configure do
        group :aforo do
          counter :bookings_total, comment: "Booking outcomes (confirmed, waitlisted, full, promoted, refusals).", tags: %i[outcome]
          counter :webhook_attempts_total, comment: "Webhook attempts by resulting delivery status.", tags: %i[outcome]
          gauge :outbox_pending, comment: "Pending webhook deliveries.", aggregation: :most_recent
          gauge :sqlite_busy_timeout_ms, comment: "SQLite busy_timeout of the primary database.", aggregation: :most_recent
          counter :sqlite_busy_total, comment: "Requests that failed because SQLite stayed busy past busy_timeout (answered 500)."
        end
      end
    end

    def booking(outcome) = Yabeda.aforo.bookings_total.increment({ outcome: outcome.to_s })
    def attempt(outcome) = Yabeda.aforo.webhook_attempts_total.increment({ outcome: outcome.to_s })
    def busy = Yabeda.aforo.sqlite_busy_total.increment({})

    # Rails 8.1 waits through the sqlite3 gem's busy_handler_timeout (it releases the GVL), not the
    # busy_timeout PRAGMA, so the PRAGMA reads 0: report the configured `timeout` instead.
    def busy_timeout_ms = ActiveRecord::Base.connection_db_config.configuration_hash[:timeout].to_i

    def render
      Yabeda.aforo.outbox_pending.set({}, WebhookDelivery.where(status: "pending").count)
      Yabeda.aforo.sqlite_busy_timeout_ms.set({}, busy_timeout_ms)
      Prometheus::Client::Formats::Text.marshal(Yabeda::Prometheus.registry)
    end
  end
end
