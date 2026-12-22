source "https://rubygems.org"

ruby "~> 4.0"

gem "rails", "~> 8.1.4", ">= 8.1.4.1"
gem "sqlite3", "~> 2.10"
gem "puma", "~> 8.1"
gem "tzinfo-data", platforms: %i[windows jruby]

# Zero infrastructure (sheet section 1): the job queue is a SQLite database too (ADR 0003).
gem "solid_queue", "~> 1.7"

gem "bootsnap", require: false
gem "thruster", require: false

# Security (sheet section 8)
gem "jwt", "~> 3.3"
gem "argon2", "~> 2.3"

# Observability (sheet section 2)
gem "yabeda-rails", "~> 0.11"
gem "yabeda-prometheus", "~> 0.9"
# prometheus-client 4.x reads its multi-process files (Puma workers, ADR 0006) with CGI.parse, which
# Ruby 4.0 no longer ships; yabeda-prometheus 0.9 keeps prometheus-client below 5.
gem "cgi", "~> 0.5"
gem "opentelemetry-sdk", "~> 1.13"
gem "opentelemetry-exporter-otlp", "~> 0.37"
gem "opentelemetry-instrumentation-all", "~> 0.102"

group :development, :test do
  gem "debug", platforms: %i[mri windows], require: "debug/prelude"
  gem "bundler-audit", require: false
  gem "brakeman", require: false
  gem "rubocop-rails-omakase", require: false
  gem "rubocop-rspec", require: false
  gem "rspec-rails", "~> 8.1"
end

group :test do
  gem "simplecov", require: false
  gem "committee-rails", "~> 0.10"
  gem "webmock", "~> 3.36"
end
