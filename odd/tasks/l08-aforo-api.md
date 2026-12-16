# L08 Aforo API in Ruby on Rails

Objective: Implement the full Aforo contract (1.0.0, then 1.1.0, then 2.0.0) on Rails 8.1 with SQLite as the production database and Solid Queue, green on the shared conformance suite.
Branch: `main`
Delivery: direct merge to main after local `make ci` (protocol §2.1, no pull requests)
Runner: `python scripts/run_ci.py ci`
Status: blocked (2026-12-16) - closure commit 5112094 is local only: the pre-push hook runs `make ci` natively and this PC has no Ruby. Container evidence (ruby:4.0.10) is in the 00a validation record. Proposal for Miguel: approve the push with `make ci` green in the ruby:4.0.10 container, or install Ruby/WSL on this PC.

## Specs
Sources: `private requirements sheet L08-ref-api-rails.md` (piece), `R1-comun.md` (family), contract `r1-aforo-spec` tag `v1.0.0` (`contract/openapi.yaml`, `docs/spec.md`), reference oracle `src/aforo_oracle`. Quoted verbatim where marked.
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
- S12 Contract 1.1.0 (r1-aforo-spec `v1.1.0`, `docs/spec.md` RN-09, RN-12, RN-13, RN-14, §3.8): "a PATCH of an event, a venue or a member that changes no field is a no-op. After the same checks as today (auth, validation, If-Match, editability), it answers 200 with the current representation, keeps `version` and the ETag, writes NO audit entry and emits NO webhook." and "the iCal feed writes `DTSTART:YYYYMMDDTHHMMSSZ` and `DTEND:YYYYMMDDTHHMMSSZ` in UTC. No `TZID` anywhere and no `VTIMEZONE` component."
- S13 Contract 2.0.0 (r1-aforo-spec `v2.0.0`, `docs/spec.md` RN-15, RN-12, §3.1, §3.5, §3.9; `docs/migration-2.0.md`): "`addMember` (`POST /orgs/{orgId}/members`, owner): It ALWAYS answers `202` with an `Invitation` `{id, orgId, email (lower case), role, status, createdAt, expiresAt (= createdAt + 7 days, business clock)}`, with `Location: /api/v1/orgs/{orgId}/invitations/{id}` and no ETag." and "It MUST NOT look up whether the email has an account or is a member"; rate limit `invite` "20 `addMember` requests per user per 600 s, counted for every request whatever the outcome"; owner list and revoke, invitee list and accept, audit `invitation.create`, `invitation.revoke`, `invitation.accept` and `membership.create`; `/__test__/reset` clears invitations and the invite limiter; calendar tokens belong to the organization (case 113).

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
| T11 | Follow contract 1.1.0: no-op PATCH (#7), iCal in UTC (#15); confirm #16-#18 with the suite; fix the stale read the Linux race exposed | S12, S3 | inline | done (RED then GREEN in the own suite, full 350/350 on 1638695, tag v1.0.1) | 15d12ff, 1638695 |
| T12 | Follow contract 2.0.0: uniform invitations (RN-15, issue #3), invite rate limit, invitations table (migration); confirm the revoke erratum (113) | S13 | inline | done (RED then GREEN in the own suite, full 379/379 and fast 273/273 on f7957b0, tag v1.1.0) | f7957b0 |

## Log
- L1 (2026-11-21) Request (Miguel, AskUserQuestion), verbatim: "Yes, L51 → L04 → L02 → L08".
- L2 (2026-11-21) Toolchain approval (Miguel), verbatim: "Instala todo lo que necesites." (Ruby 4.0 with the MSYS2 DevKit, Litestream, per user).
- L3 (2026-11-21) Git identity decided by Miguel (AskUserQuestion), verbatim: "Keep the noreply" (repo-local `Miguel <id+Trysac@users.noreply.github.com>`).
- L4 (2026-11-21) Portfolio manager relayed Miguel's instruction to finish L08 to §9 and stop; nothing else is started after it.
- L5 (2026-11-21) Spec 1.1.0 brief from the portfolio manager: #7 and #15 change in L08, #16-#18 expected compliant (calendar tokens belong to the organization: no per-user owner check). Ruby is not installed on this machine any more, so the gate and the API ran in a Docker dev container (`ruby:4.0.10-slim`, gems in a named volume), authorized by the brief; the suite ran on the host. RED observed (no-op PATCH spec, iCal unit and request specs), then GREEN.
- L6 (2026-11-21) The Linux container exposed a pre-existing stale read: the own race spec failed 3 of 3 on main (41 confirmed on 20 seats) and the suite failed RACE-01, -02, -05 (121 confirmed on 50 seats). Cause: the request's query cache answered the in-transaction event read from the row `visible_event!` loaded before BEGIN, and Rails' lazy BEGIN IMMEDIATE came only at the first write. Fix 1638695: `tx` runs uncached; race spec 3 of 3 green, suite race 5/5. Full profile 350/350 (acceptance 59, security 135, webhooks 6, race 5, contract 47, newman 98) on 1638695.
- L7 (2026-11-21) Spec 2.0.0 brief from the portfolio manager (issue #3, Miguel's decision relayed: "Sí, corrige la filtración, no podemos mantener. Corrige la filtración."). Same Docker dev container setup as L5, authorized for this patch only (gems volume `l08-gems`; the 1.1 volume no longer existed). RED observed (7 failing examples: the invitation request specs, the committee walk, the member flow and the limiter sweep unit spec), then GREEN. The limiter's sweep dropped every window older than 60 s, which would have reset the 600-second invite window after a minute; each window now keeps its own length. Calendar-token revoke was already org-scoped (no change).
