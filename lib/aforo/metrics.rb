module Aforo
  VERSION = ENV.fetch("AFORO_VERSION", "1.1.0")

  # Custom meters on Yabeda (yabeda-rails adds the request metrics); /metrics renders the
  # Prometheus text format from the same registry.
  module Metrics
    module_function

    def setup!
      Yabeda.configure do
        group :aforo do
          counter :bookings_total, comment: "Booking outcomes (confirmed, waitlisted, full, promoted, refusals).", tags: %i[outcome]
          counter :webhook_attempts_total, comment: "Webhook attempts by resulting delivery status.", tags: %i[outcome]
          gauge :outbox_pending, comment: "Pending webhook deliveries."
          gauge :sqlite_busy_timeout_ms, comment: "SQLite busy_timeout of the primary database."
          counter :sqlite_busy_total, comment: "Requests that failed because SQLite stayed busy past busy_timeout (answered 500)."
        end
      end
    end

    def booking(outcome) = Yabeda.aforo.bookings_total.increment({ outcome: outcome.to_s })
    def attempt(outcome) = Yabeda.aforo.webhook_attempts_total.increment({ outcome: outcome.to_s })
    def busy = Yabeda.aforo.sqlite_busy_total.increment({})

    def render
      Yabeda.aforo.outbox_pending.set({}, WebhookDelivery.where(status: "pending").count)
      Yabeda.aforo.sqlite_busy_timeout_ms.set({}, ActiveRecord::Base.connection.select_value("PRAGMA busy_timeout").to_i)
      Prometheus::Client::Formats::Text.marshal(Yabeda::Prometheus.registry)
    end
  end
end
