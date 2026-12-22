# ADR-0006: Puma cluster mode (4 workers) with the rate-limit windows in a shared SQLite file

- Status: accepted. Accepted (decision delegated by Miguel, 2026-12-22): the measured figures
  hold the decision (379/379 against the 4-worker stack, R1 200 RPS for 3 min with p99 50 and 26 ms,
  ceiling from about 270 to about 600 RPS, the 300-client stampede exact); no extra service.
  Amended by ADR 0007 (base image) only in what the image is built on.
- Date: 2026-12-21
- Deciders: principal engineer (agent); Miguel gave the green light (backlog item 6)
- Amends: ADR 0002 ("Process-wide state": one Puma process, windows in memory)

## Context and problem statement

R1's fixed profile is 200 RPS for 3 minutes (95 % reads, 5 % bookings, `bench/k6-profile.js`).
On 2026-12-17 one Puma process reached 106-114 RPS with p99 11-15 s on a heavily loaded laptop,
and about 75 RPS with p99 < 250 ms. One Ruby process is bound by the GVL: it never used more than
about 1.8 CPUs (Thruster and Solid Queue included). Puma's cluster mode (`fork`, Linux) adds
processes, but ADR 0002 kept three pieces of state in process memory, so each worker would hold
its own copy:

- the rate-limit windows: a user's 120 per minute would become 120 per worker;
- the idempotency in-flight markers: two workers could both start the same Idempotency-Key, and
  the second would replay instead of answering 409 `idempotency-in-progress`;
- the Prometheus registry: `/metrics` would show one random worker's counters.

(The argon2 slots stay per process: they bound memory and CPU per process, not a contract figure.)

## Decision drivers

- Exact contract semantics with any number of workers: the per-IP and per-user windows, the
  `RateLimit` headers, the in-flight 409, the test-mode reset that clears all of them.
- Keep the twin's claim: one container, one volume, no extra service (sheet section 1, ADR 0003).
- Measured cost per request must stay small next to a ~5 ms request.

## Considered options

1. **One process** (status quo): no shared state; capacity bounded by one GVL.
2. **Redis** for the windows and markers: atomic `INCR`/`SET NX`, but a second service, a second
   image to pin and scan, and a network hop; it breaks the one-container claim for state that is
   ephemeral by nature.
3. **Solid Cache** (SQLite through Active Record): no atomic "start the window at the first hit"
   operation (increment plus expiry is two statements and a race), and an Active Record round trip
   per hit; ADR 0003 already removed the gem.
4. **A small SQLite file shared by the workers** (`<db>-state.sqlite3`), written with one
   `INSERT ... ON CONFLICT DO UPDATE ... RETURNING` per hit, WAL, `synchronous=OFF` (the content is
   as ephemeral as the memory it replaces: `bin/aforo` deletes it at boot), one connection per
   process, reopened after a fork.

## Decision

Option 4, with 4 workers in `compose.yaml`.

- `Aforo::SharedState` has two stores with the same interface: `MemoryStore` (one process, the
  default, Windows) and `SqliteStore` (chosen when `WEB_CONCURRENCY > 1`, or forced with
  `AFORO_SHARED_STATE=sqlite`). The window keeps ADR 0002's semantics: it starts at the first hit,
  uses CLOCK_MONOTONIC (one clock for every process of the machine), each entry keeps its own length
  (invite: 600 s), and a refused hit does not count. A claim older than 300 s is treated as left by
  a worker that died mid-request.
- `config/puma.rb`: `workers WEB_CONCURRENCY` and `preload_app!` when the value is above 1 and the
  platform can fork. Solid Queue's Puma plugin (async mode) then runs once, in the master.
  `bin/aforo` closes the master's handle on the state file before Puma forks (the sqlite3 gem
  refuses writable handles inherited across a fork).
- Metrics: with workers, prometheus-client's `DirectFileStore` (one file per process, summed on
  scrape; the two gauges use `most_recent`). It needs `CGI.parse`, which Ruby 4.0 no longer ships,
  hence the `cgi` gem.
- Worker count **4**, `mem_limit` **1g** (see the figures). `RUBY_YJIT_ENABLE` stays 1 (amended
  2026-12-22: 0, see "YJIT amendment" below).

## Measured figures (Linux, Docker Desktop on the shared 16-vCPU laptop, 2026-12-21)

Store cost (`bench/state-store.rb`, `docs/measurements/state-store-linux.json`): one hit costs
1.3 µs in memory and 43 µs in the SQLite file (106 µs on the Windows dev Ruby, which keeps the
memory store); 2, 4 and 8 processes hammering one key reach 22,300, 19,400 and 19,100 hits/s with the
count exact every time. The R1 profile needs at most two hits per request, so at 600 RPS the store
works at about 6 % of that.

Worker count (`scripts/docker_bench.py`, `docs/measurements/k6-cluster-linux.json`; achieved RPS
is iterations over the scenario time; no request failed in any run):

| Workers | Target | Achieved | p50 | p95 | p99 | Peak RSS (idle) | Peak CPU |
|---|---|---|---|---|---|---|---|
| 1 | 200/s, 3 min | 200.0/s | 4.3 ms | 31 ms | 215 ms | 285 MiB (165) | 177 % |
| 2 | 200/s, 3 min | 199.6/s | 5.6 ms | 656 ms | 905 ms | 404 MiB (192) | 311 % |
| 3 | 200/s, 3 min | 200.0/s | 4.4 ms | 14 ms | 102 ms | 447 MiB (203) | 204 % |
| **4** | **200/s, 3 min** | **200.0/s** | **4.4 ms** | **13 ms** | **50 ms** | **548 MiB (200)** | 336 % |
| 4 (repeat, `mem_limit` 1g) | 200/s, 3 min | 200.0/s | 4.3 ms | 11 ms | 26 ms | 587 MiB (199) | 200 % |
| 1 | 300/s, 60 s | **254/s** (2,758 dropped) | 2,348 ms | 2,692 ms | 2,761 ms | 358 MiB | 170 % |
| 1 | 400/s, 60 s | **276/s** (7,423 dropped) | 2,189 ms | 2,383 ms | 2,506 ms | 374 MiB | 177 % |
| 2 | 300/s, 60 s | 298.5/s | 6.2 ms | 451 ms | 829 ms | 398 MiB | 290 % |
| 2 | 400/s, 60 s | **375/s** (1,512 dropped) | 1,331 ms | 2,094 ms | 2,304 ms | 452 MiB | 300 % |
| 4 | 300/s, 60 s | 299.6/s | 4.5 ms | 28 ms | 363 ms | 567 MiB | 399 % |
| 4 | 400/s, 60 s | 398.5/s | 4.5 ms | 49 ms | 491 ms | 586 MiB | 536 % |
| 4 | 600/s, 60 s | 592.8/s | 348 ms | 891 ms | 1,121 ms | 606 MiB | 602 % |
| 6 | 600/s, 60 s | 594.9/s | 5.6 ms | 363 ms | 803 ms | 811 MiB (269) | 813 % |

YJIT, 4 workers, same session: 200/s for 3 min p99 25.7 ms without YJIT and 25.8 ms with it
(peak 511 vs 587 MiB); 400/s for 60 s p99 548 vs 660 ms. No measurable gain; YJIT stays on
because the sheet asks for it, and the cost (about 70 MiB more at peak) is recorded.
YJIT decision: Accepted (decision delegated by Miguel, 2026-12-22): YJIT stays on. It is Rails 8's
default for production images, the sheet asks for it, the on/off comparison was inconclusive on a
laptop shared with other stacks (a difference inside the noise, not a measured loss), and its cost
(about 70 MiB at peak) fits the 1 GiB limit (wave 3 alpine image: peak 534 MiB in the R1 run,
652 MiB in the login storm). Revisit on a quiet machine if memory becomes the constraint.

**YJIT amendment (2026-12-22, supersedes the "stays on" line above).** Accepted (decision delegated
by Miguel, 2026-12-22; the gestor asked to keep YJIT only if it pays): YJIT is **off** by default
(`RUBY_YJIT_ENABLE=0` in the image and in compose; set 1 to turn it on). Measured on the final alpine
image (`c1d3c93efcff`), 4 workers, R1 profile 200 RPS for 3 min, interleaved on/off/on/off under the
FIFO lock, no image build overlapping (build lock watched), ACPI zone 82-89 C, 19.4-20.1 GB free RAM
(`measurements/k6-cluster-linux.json`, runs `w4-r1-final-*`):

| Run | YJIT | Achieved | p50 | p95 | p99 | writes p99 | Idle | Peak RSS |
|---|---|---|---|---|---|---|---|---|
| 1 | on | 200.0/s | 4.1 ms | 10.1 ms | 33.4 ms | 118 ms | 217 MiB | 566 MiB |
| 1 | off | 200.0/s | 4.1 ms | 10.0 ms | 25.4 ms | 111 ms | 189 MiB | 518 MiB |
| 2 | on | 200.0/s | 4.2 ms | 10.4 ms | 29.5 ms | 103 ms | 194 MiB | 534 MiB |
| 2 | off | 200.0/s | 4.1 ms | 10.0 ms | 24.1 ms | 79 ms | 190 MiB | 516 MiB |

No run dropped an iteration or failed a request. YJIT gave no p99 gain (29.5-33.4 ms on, 24.1-25.4 ms
off) and raised peak RSS by about 33 MiB on average (550 vs 517 MiB). It does not pay at this load, so
it is off. Revisit when the profile becomes CPU-bound in Ruby code (the request is mostly SQLite and
I/O), or with a Ruby release whose YJIT changes the result.

Why 4: one process tops out at 254-276 RPS whatever the target (one GVL; CPU pinned near 175 %),
two at about 375; four keep up with 400/s with a 4.5 ms median and are just short of saturating at
600/s (median 348 ms); six serve 600/s with a 5.6 ms median but cost 200 MiB more. The 60-second
runs at 200/s (in `k6-cluster-linux.json`) are noisier than the 3-minute ones (warm-up weighs more).

## Consequences

- Good: the R1 fixed profile (200 RPS, 3 min) with 4 workers: 200.0/s, 0 dropped, 0 errors, p99 50 and 26 ms in two runs; the throughput ceiling goes from about 270 RPS (one process) to about 600 RPS.
- Good: no new service; the windows, markers and metrics are right with any worker count (unit
  specs share one file between two stores; a burst from 4 workers counted exactly, see
  docs/docker-phase.md D4).
- Bad: memory grows with the workers (idle about 200 MiB, peak about 600 MiB at 600 RPS with 4).
- Bad: one more SQLite file and a small write per limited request (43 µs); the Windows dev run keeps
  the memory store, so the SQLite store is exercised there only by the unit specs.
- Bad: the laptop is shared with other agents' stacks: two identical runs differ by several times
  in p99 (one process met 200 RPS today, missed it on 2026-12-17). The saturation points (where
  achieved RPS falls behind the target) are the stable figures, not the p99s.

## Validation

- `spec/lib/core_spec.rb` (shared store, exact counts under 8 threads on 4 connections, claims,
  metric files), `spec/race_spec.rb` (bin/aforo: request metrics present).
- Full conformance against the 4-worker stack: 379/379 (`evidence/2026-12-21/conformance-L08.json`);
  the 300-client stampede: 50/25/225 with 0 errors in all 5 rounds, p99 median 1,224 ms (one
  process: 4,148 ms on 2026-12-17); 150 concurrent requests on one token: exactly 120 × 200, 30 × 429.
- Revisit when: the twin runs on a host where one worker meets the profile with margin, or when a
  second machine is needed (then the state file must move to a networked store).
