# RSpec (spec/rails_helper.rb sets test mode and the fixed clock before Rails loads).
Rails.application.configure do
  config.enable_reloading = false
  config.eager_load = ENV["CI"].present?
  config.consider_all_requests_local = false
  config.action_dispatch.show_exceptions = :all
  config.exceptions_app = ->(env) { Aforo::ExceptionsApp.call(env) }
  config.active_support.deprecation = :stderr
  config.action_controller.raise_on_missing_callback_actions = true
  config.active_job.queue_adapter = :test
  config.solid_queue.connects_to = { database: { writing: :queue } }
  config.secret_key_base = "test-only-not-a-secret"
  config.hosts.clear
  config.log_level = :warn
end
