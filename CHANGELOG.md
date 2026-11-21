# Changelog

## [1.0.0] — 2026-11-21

### Added

- Full Aforo contract 1.0.0 on Ruby 4.0 / Rails 8.1 (API mode): 41 `/api/v1` operations plus
  health, readiness, metrics, OpenAPI, JWKS and the test-mode endpoints, from one route table
  through before_actions that apply the spec's error precedence (ADR 0002).
- SQLite as the production database: every mutation is one `BEGIN IMMEDIATE` transaction
  (Rails 8.1's default, verified), WAL, busy_timeout 5 s; RN-02 also enforced by a partial unique
  index, overbooking by a `CHECK` (ADR 0001).
- Transactional outbox pumped by Solid Queue jobs running inside Puma (async mode), ordered per
  resource, HMAC-signed, SSRF-guarded per attempt, retries 1–32 min, a recurring sweep (ADR 0003).
- Durable idempotency records with byte-identical replays; audit log with JSON Patch; CSV export
  with injection escaping; iCal feed; Yabeda metrics; OpenTelemetry when configured.
- Tests: 39 RSpec examples including a committee contract walk and a 50-thread race against a
  real Puma; SimpleCov 96.5 %; RuboCop (omakase + rspec), Brakeman, bundler-audit, Zeitwerk,
  endpoint policy report (u709), gitleaks; `scripts/run_ci.py` and the pre-push gate.
- Measurements: the 300-client stampede against its spread baseline (`make bench`), Litestream
  backup and restore to a local directory (`make backup`).
- Conformance: full profile 344/344, fast profile 246/246.
