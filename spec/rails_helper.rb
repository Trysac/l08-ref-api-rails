# Test mode with the suite's fixed clock, set before Rails loads (Aforo::Settings reads ENV once).
ENV["RAILS_ENV"] = "test"
ENV["AFORO_TEST_MODE"] = "true"
ENV["AFORO_CLOCK_FIXED"] = "2027-03-01T12:00:00Z"
ENV["AFORO_ADDR"] = "127.0.0.1"
require_relative "../config/environment"
require "rspec/rails"
require "webmock/rspec"

ActiveRecord::Tasks::DatabaseTasks.prepare_all
WebMock.disable_net_connect!(allow_localhost: true)

Dir[Rails.root.join("spec/support/**/*.rb")].each { |f| require f }

RSpec.configure do |config|
  config.use_transactional_fixtures = false
  config.infer_spec_type_from_file_location!
  config.include ApiHelpers, type: :request
  config.include ActiveJob::TestHelper
  config.before(:each, type: :request) do
    host! "127.0.0.1"
    Aforo::App.reset!
  end
end
