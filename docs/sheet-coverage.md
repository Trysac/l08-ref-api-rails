# Sheet coverage (L08 and R1 common)

Every requirement of the L08 sheet, and where it stands. "Docker phase" items are in
[`odd/tasks/docker-phase.md`](../odd/tasks/docker-phase.md) with RAM estimates and wait on Miguel.

| Sheet § | Requirement | Status | Where |
|---|---|---|---|
| repo | Ruby 3.4 (or 4.0 if stable) · Rails 8.1 API · SQLite 3 (WAL) · Solid Queue · Solid Cache · Puma · RSpec | done with Ruby 4.0.10; Solid Cache dropped with reasons | ADR 0003, ADR 0005 |
| 1 | `BEGIN IMMEDIATE` by default in 8.1 (to verify) and 5 s `busy_timeout` | verified in the adapter; in use | ADR 0001 |
| 1, 10 | The 300-VU stampede passes on SQLite, published as is | done: exact, 0 5xx and 0 counted busy timeouts, p99 ≈ 2.9 s | ADR 0001, `docs/measurements/race*.json` |
| 2 | Webhooks with Active Job on Solid Queue inside Puma (`solid_queue` plugin) | done (async mode: threads) | ADR 0003 |
| 2 | OTel with `opentelemetry-instrumentation-all`; `/metrics` with yabeda-rails + yabeda-prometheus | done (OTel only when an OTLP endpoint is set) | ADR 0005 |
| 2 | Litestream backups to a local directory | done, restore measured (70 ms, verified by a hash of every row) | `scripts/measure_litestream.py` |
| 3 | `rails new --api --database=sqlite3`; three SQLite databases (primary, queue, cache) in a volume | two databases: no cache (ADR 0003) | `config/database.yml` |
| 3 | `committee-rails` validates against `openapi.yaml` in every request test | deviated: one dedicated walk (success and error statuses) plus a proof that it rejects bad bodies, not every request spec | ADR 0004 |
| 3 | u637 route documentation compared with the spec | `bin/aforo policies` against the contract's `security` | `docs/endpoint-policies.md` |
| 3 | Webhooks tested with VCR, u642 cleans cassettes | WebMock stubs instead (the receivers are the tests' own; nothing to record or redact) | ADR 0005 |
| 3 | Zeitwerk check (u1038) and full i18n (u740) in CI | Zeitwerk in `ci`; texts are the contract's own `en`/`es` catalog, no Rails locales | ADR 0002 |
| 3 | `503 storage-busy` with `Retry-After: 1` allowed, 0 in the race | never needed (0 counted busy timeouts); not in the problem catalog, so not implemented | ADR 0001 |
| 4 | Active Record migrations, same tables, partial unique index, `CHECK`, UUIDv7 strings, JSON columns | done (`json_valid` not used: JSON columns are text written by the app) | `db/migrate` |
| 4 | PRAGMAs WAL, synchronous NORMAL, foreign_keys ON, busy_timeout 5000 | Rails 8.1 defaults + `timeout: 5000` | `config/database.yml` |
| 4 | Seed with `insert_all` in batches (`bin/rails aforo:seed`) | `insert_all!` in batches, run by `/__test__/reset` and `bin/aforo` in test mode | `lib/aforo/seed_loader.rb` |
| 5 | `rescue_from` → problem+json; Alba or jbuilder; concerns `Idempotent`, `IfMatch`; Rack::Attack on Solid Cache; locales | `rescue_from` as asked; the rest deviated, each with a reason | ADR 0002 |
| 6 | `app/services`, `spec/{models,requests,services,jobs}`, `compose.yaml`, `Makefile`, `.rubocop.yml` (omakase + rspec) | use cases live in controllers and `lib/aforo` (no `app/services`); specs in `requests`, `jobs`, `lib` and a race spec | repo |
| 7 | RSpec + committee; own race with 50 threads (`Concurrent::Promises`) against real Puma | done | `spec/` |
| 7 | mutant (licence to verify) or skip and document | skipped and documented | ADR 0005 |
| 7 | SimpleCov ≥ 85 %, Brakeman and bundler-audit in CI, RuboCop clean | done (96.5 %, 0, 0, 0) | `scripts/run_ci.py` |
| 8 | `jwt` gem with `algorithm: "ES256"` on decode; `argon2` gem with the common parameters; strong parameters; Brakeman gate; `force_ssl` off only in the demo, documented | done; argon2 through the gem's raw binding for the exact memory; schema validation instead of strong parameters | ADR 0002, ADR 0005 |
| 9 | Puma 2 workers × 5 threads, YJIT, Rails Dockerfile with Thruster, compose and devcontainer | one process × 5 threads on Windows (no fork, no YJIT); Dockerfile and compose written; workers, YJIT and devcontainer are docker phase | D1, D4, D5 |
| 10 | ADR-0001 "SQLite in production: measured limits", ADR-0002 "Solid Queue instead of Redis/Sidekiq", ADR-0003 "Committee: the spec validates every test" | done (numbered 0001, 0003, 0004; 0002 is the pipeline) | `docs/adr/` |
| 10 | `vhs` recording, post | not done: the recording needs Docker (D5); the post is the owner's | - |
| 11 | Containers (1), data volume size, write latency under contention, Litestream restore time | done | README "Operations, measured" |
| R1 §7, L08 §13 | The R1 benchmark profile: k6 at a fixed 200 RPS for 3 min with 5 % writes, cold start, RSS, max RPS with p99 < 250 ms, image size, Trivy, scc | not run: `make bench` is the stampede, not this profile; k6 against the image on Linux is docker phase D4 | `odd/tasks/docker-phase.md` |
| R1 §4 | `aforo.impl.yaml`, `make conformance`, port 8080 | done | `aforo.impl.yaml`, `Makefile` |
