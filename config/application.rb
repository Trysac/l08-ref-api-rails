require_relative "boot"

require "rails"
require "active_model/railtie"
require "active_job/railtie"
require "active_record/railtie"
require "action_controller/railtie"

Bundler.require(*Rails.groups)

module L08RefApiRails
  class Application < Rails::Application
    config.load_defaults 8.1

    # lib/aforo holds the framework-free core (contract, rules, security); it is required
    # explicitly (config/initializers/aforo.rb), not autoloaded.
    config.autoload_lib(ignore: %w[assets tasks aforo])

    config.api_only = true
    config.time_zone = "UTC"
    config.active_record.default_timezone = :utc

    # The contract's X-Request-Id rule instead of Rails' (lib/aforo/middleware.rb).
    require_relative "../lib/aforo/middleware"
    config.middleware.swap ActionDispatch::RequestId, Aforo::RequestIdMiddleware
    # ETags and conditional GETs are the contract's (spec §3.4), never Rack's automatic ones.
    config.middleware.delete Rack::ETag
    config.middleware.delete Rack::ConditionalGet
    config.middleware.delete Rack::Runtime
  end
end
