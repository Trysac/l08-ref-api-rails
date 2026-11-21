require "active_support/core_ext/integer/time"

# The environment the app runs in (bin/aforo), test mode included: eager loading, no reloading.
Rails.application.configure do
  config.enable_reloading = false
  config.eager_load = true
  config.consider_all_requests_local = false

  # TLS ends at the proxy in front (Thruster in the image). force_ssl stays off for the local
  # demo, as the sheet allows (section 8): the suite talks plain HTTP to 127.0.0.1.
  config.assume_ssl = false
  config.force_ssl = false

  config.logger = ActiveSupport::TaggedLogging.logger(STDOUT)
  config.log_level = ENV.fetch("RAILS_LOG_LEVEL", "warn")
  config.active_support.report_deprecations = false

  # No cookies or sessions: the key only satisfies Rails; it is not used to sign anything.
  config.secret_key_base = ENV.fetch("SECRET_KEY_BASE") { SecureRandom.hex(64) }

  config.active_job.queue_adapter = :solid_queue
  config.solid_queue.connects_to = { database: { writing: :queue } }

  config.active_record.dump_schema_after_migration = false
  config.active_record.attributes_for_inspect = [ :uid ]

  # Errors raised before a controller (a malformed URL, for example) still answer a problem.
  config.exceptions_app = ->(env) { Aforo::ExceptionsApp.call(env) }
end
