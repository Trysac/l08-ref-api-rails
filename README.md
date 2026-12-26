# Aforo API · Ruby on Rails

[Español](README.es.md)

> **The contract is not public yet.** It lives with its conformance suite in `r1-aforo-spec`, a private
> repository for now: links to it return 404, and the commands that download it (`make setup`, the conformance
> profiles) only work for its owner. The results below come from local runs, with their evidence in this repository.

![conformance](https://img.shields.io/badge/aforo%20conformance-379%2F379-brightgreen)
![coverage](https://img.shields.io/badge/coverage-96%25-brightgreen)
![ruby](https://img.shields.io/badge/ruby-4.0-red)
![rails](https://img.shields.io/badge/rails-8.1-red)
![license](https://img.shields.io/badge/license-MIT-blue)

A booking API for events with limited seats (talks, workshops, rooms) that never sells a seat it
does not have. It implements the shared [Aforo contract 2.0.0](https://github.com/Trysac/r1-aforo-spec)
(OpenAPI 3.1, 45 operations) on Rails 8.1 and is graded by the family's black-box conformance
suite. This is the R1 twin of **one person, zero infrastructure**: SQLite is the production
database, Solid Queue runs the webhooks inside Puma, and the whole service is one container and a
volume of SQLite files (one Puma process on Windows; four workers in the Linux image, ADR 0006). It is the honest answer to "when do I not need PostgreSQL?", with the 300-client
stampede as the test.

## Results

| Check | Result | Evidence |
|---|---|---|
| Conformance, full profile (acceptance, security, webhooks, race, Schemathesis with 500 examples per operation, Newman) | **379 / 379** | [`evidence/`](evidence/) |
| Conformance, fast profile (every `ci` run) | 273 / 273 | `devlog/ci.jsonl` |
| RSpec: request flows, outbox jobs, core, committee contract walk, a 50-thread race against a real Puma | 39 / 39 | `make test` |
| Line coverage (SimpleCov) | 96.5 % (gate 85 %) | `coverage/` |
| RuboCop (rails-omakase + rubocop-rspec) · Brakeman · bundler-audit · Zeitwerk | 0 offenses · 0 warnings · 0 advisories · ok | `make ci` |
| Endpoint policy report (u709): routes whose authentication disagrees with the contract | 0 of 49 | [`docs/endpoint-policies.md`](docs/endpoint-policies.md) |

### The 300-user stampede on SQLite

`make bench` releases 300 clients at once (one seat each) against the running app, five rounds
([ADR 0001](docs/adr/0001-sqlite-in-production-measured-limits.md)):

| Scenario | p50 | p99 | 5xx (busy timeouts counted) | Invariants |
|---|---|---|---|---|
| 300 clients, one 50-seat event | ≈ 1.9 s | ≈ 2.9 s | 0 | exact: 50 confirmed, 25 waitlisted, 225 full |
| the same 300 clients on 300 events (writes-only baseline) | ≈ 2.2 s | ≈ 4.3 s | 0 | exact |

Every booking is one `BEGIN IMMEDIATE` transaction (Rails 8.1's default for SQLite, verified in
the adapter), so it holds the write lock from its first statement: no lost update, no retry
loop, no `storage-busy`. The tail is the write queue: the spread run is slower because all 300
requests write a booking, while 225 of the stampede's are cheap refusals. Ruby 4.0 runs without
YJIT on Windows; the Linux image ships it but leaves it off (`RUBY_YJIT_ENABLE=1` turns it on;
ADR 0006: no p99 gain measured at the R1 profile).

### Operations, measured

| Metric (sheet section 11) | Value |
|---|---|
| Containers to run it | 1 (Puma with Solid Queue inside; no database or cache server) |
| Data files after the seed, 10 events and 200 bookings | 8.05 MB (primary + queue) |
| Litestream replica of the same data (local directory) | 1.37 MB |
| Restore from Litestream, verified by row counts and a hash of every row | 70 ms |

Raw data in [`docs/measurements/`](docs/measurements/).

## Start in 3 commands

Ruby 4.0 (per user, with the MSYS2 DevKit on Windows), Python 3 and `uv` for the suite. No Docker.

```bash
make setup           # bundle into vendor/bundle, pin r1-aforo-spec v2.0.0, install the suite
make up              # API in test mode on 127.0.0.1:20880 (SQLite)
make e2e             # full conformance profile against two fresh instances
```

Without `make`: `python scripts/run_ci.py ci | e2e | eval | load`.

| Port (127.0.0.1) | Use |
|---|---|
| 20880 | API in test mode (`make up`, conformance target) |
| 20881 | non-test probe instance (`--non-test-target`) |
| 20885-20892 | measurements and the race spec |

## Architecture

```mermaid
flowchart LR
  c[client] --> p[Puma 5 threads: routes + before_actions = the contract's precedence]
  p --> u[controllers: 404, 403, 400, 422, 428/412, 409]
  u -->|BEGIN IMMEDIATE| db[(SQLite primary, WAL)]
  u -->|after commit| q[(SQLite queue: Solid Queue)]
  q --> j[WebhookPumpJob in Puma, 4 threads]
  j -->|HMAC-signed POST, SSRF guard per attempt| hook[webhook receivers]
  db -.-> ls[Litestream] -.-> bk[/local replica/]
```

- `config/routes.rb`: the route table, each operation's policy in its defaults.
- `app/controllers`: the pipeline (`ApplicationController`) and the use cases.
- `app/jobs`: the outbox pump and the recurring sweep.
- `lib/aforo`: framework-free core: contract loading and the JSON Schema validator, problems,
  rules, timestamps, JSON Patch, CSV, iCalendar, ES256 tokens, argon2id, signer, secret box, SSRF.
- `bin/aforo`: prepares the databases, loads the seed in test mode, runs Puma; `keygen`, `policies`.

## Decisions

| ADR | Decision |
|---|---|
| [0001](docs/adr/0001-sqlite-in-production-measured-limits.md) | SQLite in production; IMMEDIATE transactions as the concurrency strategy, limits measured |
| [0002](docs/adr/0002-own-pipeline-in-a-rails-api.md) | The contract pipeline in a Rails API, and what replaces the stock pieces |
| [0003](docs/adr/0003-solid-queue-instead-of-redis-and-sidekiq.md) | Solid Queue in Puma instead of Redis and Sidekiq; no Solid Cache |
| [0004](docs/adr/0004-committee-the-spec-validates-every-test.md) | Committee: the contract validates the tests |
| [0005](docs/adr/0005-toolchain-tests-and-operations.md) | Toolchain, test stack and operations defaults |
| [0006](docs/adr/0006-puma-cluster-with-shared-limits-in-sqlite.md) | Puma cluster mode (4 workers) with the rate-limit windows in a shared SQLite file (amends 0002) |

## How it was built

All code and docs were written by an AI coding agent (Claude) in one session (100 % generated),
from the R1 sheets, the contract and the spec's reference oracle. Every step is logged in
[`devlog/`](devlog/) (tokens, time, errors): see [`docs/development-report.md`](docs/development-report.md).
Independent agent reviews and their resolution are in [`docs/reviews/`](docs/reviews/); every
sheet requirement and its status is in [`docs/sheet-coverage.md`](docs/sheet-coverage.md). The
owner reviews the ADRs marked `revisable-por-miguel`.

## Limitations

- One process on Windows: Puma's cluster mode needs `fork`. The Linux image runs 4 workers
  (`WEB_CONCURRENCY`, ADR 0006) with the rate-limit windows, in-flight markers and metrics shared
  through files; writes still serialize on SQLite, which is the point this twin measures. Only one
  machine: the shared state file is local, so a second host would need a networked store.
- On this Windows client edition the listen backlog is capped at about 200, so a burst of 300
  simultaneous connects can see a few refused connections before Puma accepts them; the benchmark
  reports them apart (ADR 0001). The image, Linux numbers with YJIT and ZAP are the docker phase
  ([`odd/tasks/docker-phase.md`](odd/tasks/docker-phase.md)).
- Mutation testing is not run (`mutant` needs a licence registration); see ADR 0005.
- No public deployment: the API is a local demo (R1 sheet).

## Work with me

Need a Rails backend that stays simple and holds up, or a second opinion on when SQLite is enough?
See the [portfolio hub](https://github.com/Trysac).

## How to verify

Prerequisites: Ruby 4.0.10 (per user, with the MSYS2 DevKit on Windows), Python 3 and `uv`, Node 24 and `make`. No Ruby on the machine? Use a `ruby:4.0.10` container for the Ruby steps.

```bash
make setup   # bundle install into vendor/bundle, clone r1-aforo-spec at the pinned tag into .aforo-spec, pre-push hook
make ci      # rubocop, zeitwerk, brakeman, bundler-audit, RSpec with the 85 % gate, fast conformance, gitleaks
```

Expected: `make ci` ends with `conclusion: success`; the fast conformance profile reports 273 passed, 0 failed. Notes: on Windows the Hurl layer passes about 65 file paths to `hurl`; on a long checkout path `hurl.cmd` hits the 8191-character `cmd.exe` limit, so put `hurl.exe` (from `.aforo-spec/node_modules/@orangeopensource/hurl/dist`) on `PATH` and move the `.cmd` shims aside. With the app inside a container, run the suite with `--receiver-host 0.0.0.0 --receiver-url http://host.docker.internal:29101` so webhooks reach the host.
