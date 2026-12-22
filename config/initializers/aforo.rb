# The framework-free core of the service (lib/aforo), required in dependency order.
%w[problem domain contract security shared_state settings views seed_loader metrics app drain policies].each do |name|
  require Rails.root.join("lib", "aforo", name).to_s
end

# Bodies are parsed and validated by the contract pipeline (ApplicationController#json_body), so
# Rails must not parse JSON bodies itself (a malformed body would fail before the precedence).
ActionDispatch::Request.parameter_parsers = {}

Aforo::Metrics.setup!

# OpenTelemetry traces only when an OTLP endpoint is configured (the R1 rule).
if ENV["OTEL_EXPORTER_OTLP_ENDPOINT"].present?
  require "opentelemetry/sdk"
  require "opentelemetry/exporter/otlp"
  require "opentelemetry/instrumentation/all"
  OpenTelemetry::SDK.configure do |c|
    c.service_name = "aforo-l08"
    c.use_all
  end
end
