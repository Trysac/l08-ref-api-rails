# Changelog

## [Unreleased]

### Changed

- YJIT is off by default in the image and compose (`RUBY_YJIT_ENABLE=0`): no p99 gain at the R1
  profile and about 33 MiB more at peak (ADR 0006 amendment). `RUBY_YJIT_ENABLE=1` turns it on.

### Added

- SIGTERM drain (`Aforo::Drain`, `AFORO_DRAIN_SECONDS`, 5 in `compose.yaml`): `/readyz` answers 503
  `draining` in every worker before Puma's graceful stop.
- `Cross-Origin-Resource-Policy: same-origin` on every response (ZAP 90004).
- `bench/k6-argon2.js` and `scripts/docker_bench.py --argon2` (login storm memory).
- ADR 0007: the runtime image moves to the official `ruby:4.0.10-alpine3.25` base (Trivy 0 at every
  severity; the Debian slim base had 50 High without a fix). `Gemfile.lock` adds x86_64-linux-musl.
- Puma cluster mode on Linux (`WEB_CONCURRENCY`, 4 workers in `compose.yaml`, ADR 0006): the
  rate-limit windows and idempotency in-flight markers move to a shared SQLite file when there is
  more than one worker, and the metrics to per-process files summed on scrape. One process (Windows,
  `WEB_CONCURRENCY=1`) keeps the memory store. No API change.
- `.devcontainer/` (verified with the Dev Containers CLI) and the `vhs` recording of
  `docker compose up` (`docs/img/compose-up.gif`, `scripts/vhs/`).
- `scripts/docker_bench.py` and `bench/state-store.rb` (the figures in ADR 0006).

### Fixed

- `/metrics` now carries yabeda-rails' request metrics (they were never installed under `bin/aforo`)
  and the real busy timeout (the gauge read 0).
- `rspec spec/lib` alone no longer fails on lazily drawn routes.
- `scripts/conformance.py` stops waiting as soon as a local app process exits.

### Security

- action_text-trix 2.1.21, crass 1.0.10 and jwt 3.5.0 close the 9 bundler-audit advisories published
  since 2026-12-17 (none reachable from this API: no Action Text, no CSS sanitizing, `nbf` unused).

## [1.1.1] — 2026-12-16

### Fixed

- Dependencies: addressable 2.10.0, public_suffix 7.1.0, websocket-driver 0.9.2 and websocket-extensions
  0.3.0 close the 17 osv-scanner advisories (`docs/security-notes.md`). No API change; `AFORO_VERSION`
  stays 1.1.0 and the contract stays r1-aforo-spec 2.0.0.

### Changed

- Closure pass: README verification notes, security notes, manifest fixes, Miguel checklist.
- Native `make ci` green on Windows with Ruby 4.0.9 (RubyInstaller DevKit): 319 tests, conformance
  273/273, gitleaks clean. Independent review (gentle-ai, lineage `review-302d0adc58cf7e33`) approved
  with advisory findings only.

## [1.1.0] — 2026-11-21

### Changed (contract r1-aforo-spec 2.0.0, breaking for 1.x clients)

- Issue #3 (RN-15): `POST /api/v1/orgs/{orgId}/members` (`addMember`) is a uniform invitation. It always
  answers `202` with an `Invitation` (`id`, `orgId`, lower-case `email`, `role`, `status`, `createdAt`,
  `expiresAt` = `createdAt` + 7 days on the business clock), `Location: /api/v1/orgs/{orgId}/invitations/{id}`
  and no `ETag`, whether or not the email has an account or is already a member. The path never reads the
  users table. A repeat while an invitation is pending returns it unchanged (same `id` and `role`, not
  audited). Gone: `201 Membership`, `422 user_unknown`, `409 member-exists` and the `membership.create`
  audit at add time; `invitation.create` (actor: the owner) replaces it.
- New rate-limit policy `invite`: 20 `addMember` requests per user per 600 s, counted after the `user`
  limit whatever the outcome; both policies are listed in the `RateLimit-Policy` and `RateLimit` headers.
- `POST /__test__/reset` also clears invitations (the limiter was already cleared).
- Spec pinned at `v2.0.0`, embedded contract copies synced (`/openapi.json` serves 2.0.0),
  `aforo.impl.yaml` declares `conformsTo: 2.x`, `AFORO_VERSION` 1.1.0.

### Added

- `GET /api/v1/orgs/{orgId}/invitations` (owner, paginated, newest first, `?status=` with the derived
  `expired`) and `DELETE /api/v1/orgs/{orgId}/invitations/{invitationId}` (pending → `204` and
  `invitation.revoke`; revoked or expired → `204` with no audit; accepted → `409 invalid-transition`;
  unknown or another organization's → `404`).
- `GET /api/v1/me/invitations` (the caller's pending, unexpired invitations with `orgName`) and
  `POST /api/v1/me/invitations/{invitationId}/accept` (`201 Membership` with `ETag` and `Location`,
  audited `invitation.accept` and `membership.create` by the invitee; anything else `404`; already a
  member `409 member-exists`).
- The `invitations` table (migration `20261121220000_create_invitations`).

### Fixed

- The rate limiter's once-a-minute sweep dropped every window older than 60 s; each window now keeps its
  own length (the 600-second `invite` window would otherwise reset after a minute).

### Verification

- Conformance on `f7957b0`, run from the host against the API in a Linux dev container (Ruby 4.0.10):
  full profile 379/379 (acceptance 63, security 148, webhooks 6, race 5, contract 51, newman 106),
  fast profile 273/273. Case 113 (any owner revokes any calendar token of the organization) passed
  unchanged.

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
