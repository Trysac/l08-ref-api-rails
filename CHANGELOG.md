# Changelog

## [1.0.1] — 2026-11-21

### Changed (contract r1-aforo-spec 1.1.0)

- #7 (RN-09, RN-12): a `PATCH` of an event, venue or member that changes no field is a no-op. After
  the same checks (auth, validation, `If-Match`, editability) it answers `200` with the current
  representation, keeps `version` and the ETag, writes no audit entry and emits no webhook. 1.0.0
  bumped the version, as the oracle then did.
- #15 (RN-13): the iCal feed writes `DTSTART`/`DTEND` in UTC (`YYYYMMDDTHHMMSSZ`) with no `TZID` and
  no `VTIMEZONE` (the fixed-offset `VTIMEZONE` of non-seed zones was wrong across DST; review C3).
- #16, #17, #18 were already met (revoke twice is `204` with one audit entry; delivery timestamps on
  the business clock; replays keep the recorded `Content-Language` and `Accept-Language` is q-ranked);
  request specs now pin #16 and #18.
- Spec pinned at `v1.1.0` (`SPEC_TAG`), embedded contract copies refreshed, `AFORO_VERSION` 1.0.1.

### Fixed

- Concurrent writes could decide on a stale row: the request's query cache answered the read
  inside the booking transaction with the event loaded before `BEGIN`, and Rails' lazy
  `BEGIN IMMEDIATE` only came with the first write (lost updates, oversold events). Found in the
  Linux container (own race spec 3 of 3 red on 1.0.0; suite RACE-01, -02, -05 red). Every write
  transaction now runs uncached (ADR 0001).

### Verification

- Conformance: full profile 350/350 (acceptance 59, security 135, webhooks 6, race 5, contract 47, newman 98) on `1638695`, run from the host against the API in a Linux dev container (Ruby 4.0.10).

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
