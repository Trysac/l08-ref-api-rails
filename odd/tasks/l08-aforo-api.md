# L08 Aforo API in Ruby on Rails

Objective: Implement the full Aforo contract 1.0.0 on Rails 8.1 with SQLite as the production database and Solid Queue, green on the shared conformance suite.
Branch: `main`
Delivery: direct merge to main after local `make ci` (protocol §2.1, no pull requests)
Runner: `python scripts/run_ci.py ci`

## Specs
Sources: `00a/01-planificacion/27b-portafolio-fichas/L08-ref-api-rails.md` (piece), `R1-comun.md` (family), contract `r1-aforo-spec` tag `v1.0.0` (`contract/openapi.yaml`, `docs/spec.md`), reference oracle `src/aforo_oracle`. Quoted verbatim where marked.
- S1 Repo per protocol §2 and wave 2 §2.3: `l08-ref-api-rails`, MIT, private until §9 (kept private by Miguel's instruction); ports `20800–20899`.
- S2 Stack (verbatim): "Ruby 3.4 (o 4.0 si es estable, por verificar) · Rails 8.1 modo API · SQLite 3 (WAL) · Solid Queue · Solid Cache · Puma · RSpec" (ADR 0005).
- S3 Concurrency (verbatim): "SQLite serializa escrituras; Rails 8 abre transacciones `BEGIN IMMEDIATE` (por verificar que sea el valor por defecto en 8.1) y `busy_timeout` de 5 s" (ADR 0001).
- S4 Webhooks on Active Job + Solid Queue in Puma; OTel; yabeda; Litestream to a local directory (ADR 0003, 0005).
- S5 Contract checks: `committee-rails`, u637, VCR + u642, Zeitwerk (u1038), i18n (u740), `503 storage-busy` allowed (ADR 0002, 0004).
- S6 Data: migrations, partial unique index, CHECK, UUIDv7, PRAGMAs, seed with `insert_all`.
- S7 Tests (verbatim): "RSpec + `committee-rails`; carrera propia con 50 hilos (`Concurrent::Promises`) contra Puma real; mutación con `mutant` (licencia gratuita para código abierto, por verificar) o se omite y se documenta; SimpleCov ≥ 85 %; Brakeman y `bundler-audit` en CI; RuboCop sin ofensas".
- S8 Security: `jwt` with explicit ES256, `argon2`, strong parameters, Brakeman gate, `force_ssl` off only in the demo.
- S9 Measurements: containers, data volume size, write latency under contention, Litestream restore time.
- S10 Docs: ADRs "SQLite en producción: límites medidos", "Solid Queue en lugar de Redis/Sidekiq", "Committee: la spec valida cada prueba"; README EN/ES; `aforo.impl.yaml`.
- S11 Protocol obligations: devlog v1, seguimiento-v2, `portfolio.yaml`, local gates, §9.

## Tasks
| ID | Task | Specs | Route | Status | Commit |
|---|---|---|---|---|---|
| T1 | Bootstrap repo, Ruby 4.0 + DevKit per user, pinned spec, suite installed | S1, S2, S11 | inline | done | ca750d1 |
| T2 | Schema migration, seed loader, settings, security core | S3, S6, S8 | inline | done | ca750d1 |
| T3 | Pipeline and all use cases (auth, tenancy, events, bookings, extras, test mode) | S3, S5 | inline | done | ca750d1 |
| T4 | Outbox on Solid Queue in Puma, metrics, OTel | S4 | inline | done | ca750d1 |
| T5 | Conformance green (fast and full) | S7 | inline | done (fast 246/246, full 344/344) | ca750d1 |
| T6 | RSpec, committee, own race, SimpleCov, RuboCop, Brakeman, bundler-audit, Zeitwerk, policy report, CI runner | S5, S7, S8 | inline | done (96.5 % lines, 39 examples) | ee6a2f4, f7cd72d |
| T7 | Measurements: stampede and spread, Litestream backup and restore | S9 | inline | done (ADR 0001, README) | 666e302, b1f5299 |
| T8 | README EN/ES, ADRs, manifests, reviews, release | S10, S11 | inline | done (reviews resolved, full 344/344 on b1f5299, tag v1.0.0) | 666e302, b1f5299 |
| T9 | Review ADRs tagged revisable-por-miguel (0001-0005) | S10 | user | needs-miguel (accept or change each ADR) | |
| T10 | Make the repository public when decided | S1 | user | needs-miguel (kept private by Miguel's instruction) | |

## Log
- L1 (2026-11-21) Request (Miguel, AskUserQuestion), verbatim: "Yes, L51 → L04 → L02 → L08".
- L2 (2026-11-21) Toolchain approval (Miguel), verbatim: "Instala todo lo que necesites." (Ruby 4.0 with the MSYS2 DevKit, Litestream, per user).
- L3 (2026-11-21) Git identity decided by Miguel (AskUserQuestion), verbatim: "Keep the noreply" (repo-local `Miguel <id+Trysac@users.noreply.github.com>`).
- L4 (2026-11-21) Portfolio manager relayed Miguel's instruction to finish L08 to §9 and stop; nothing else is started after it.
