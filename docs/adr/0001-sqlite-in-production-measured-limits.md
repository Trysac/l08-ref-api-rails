# ADR-0001: SQLite in production, with IMMEDIATE transactions as the concurrency strategy

- Status: accepted (revisable-por-miguel)
- Date: 2026-11-21
- Deciders: principal engineer (agent); Miguel reviews

## Context and problem statement

The L08 sheet makes this the "one person, zero infrastructure" twin: Rails 8.1 with SQLite as the
production database, so the service is one process and a volume. SQLite has one writer at a time.
The sheet's claim is that Rails 8 opens `BEGIN IMMEDIATE` transactions ("to verify that it is
the default in 8.1") with a 5 s `busy_timeout`, so a booking takes the write lock when it starts,
and that this survives the family's 300-client stampede. The sheet (not the contract 1.0.0,
whose problem catalog has no such code) allows this twin to answer `503 storage-busy` with
`Retry-After: 1` when `busy_timeout` is exceeded; it must be 0 in the race.

## Decision drivers

- Exact race invariants with no busy errors.
- Use what Rails ships; no hand-rolled locking.
- Publish the limit, not just the pass (sheet section 13).

## Verified

- Rails 8.1.4.1's SQLite adapter always connects with `default_transaction_mode: :immediate`
  (`activerecord/lib/active_record/connection_adapters/sqlite3_adapter.rb`), so every
  `transaction` begins `BEGIN IMMEDIATE`. `timeout: 5000` in `database.yml` is the busy timeout;
  the sqlite3 gem's busy handler releases the GVL while it waits.
- Rails sets `journal_mode=WAL`, `synchronous=NORMAL` and `foreign_keys=ON` on connect.

## Decision

Every mutation is one `ActiveRecord::Base.transaction`, so it holds the database's write lock
from its first statement: a booking reads the event's counters, decides with the pure rules
(`Aforo::Rules.decide`) and writes the booking, the counters, the audit entry, the outbox rows and
the idempotency record, with no lost update possible and no retry loop (the manifest's
`single-writer-queue`). `CHECK (seats_taken <= capacity)` and the partial unique index for RN-02
stay as the safety net; a unique violation is mapped to `409 booking-exists`. `storage-busy` is
never used: it is not in the contract's problem catalog. A busy timeout would surface as a 500,
and the app counts each one (`aforo_sqlite_busy_total`), so "no busy errors" is a counted zero.

Every write transaction runs inside `ActiveRecord::Base.uncached` (1.0.1). Without it the request's
query cache answered the in-transaction event read from the row loaded before `BEGIN`, and Rails'
lazy `BEGIN IMMEDIATE` came only at the first write: a stale seat count and lost updates. The
Windows runs never showed it; the Linux container did (the race spec failed 3 of 3 on 1.0.0).

The invitation writes of spec 2.0 (1.1.0) use the same uncached IMMEDIATE `tx`: `addMember` reads
the pending invitation for (org, lower-case email) and creates one only if there is none, and
`accept` checks the invitation and the membership before writing both, so two concurrent requests
for the same email cannot create two pending invitations or two memberships.

## Consequences

Measured with `scripts/measure_race.py` (Puma 5 threads, one process, Windows 11, Ruby 4.0.10
without YJIT; five rounds each):

| Scenario | p50 | p99 | 5xx / busy exceptions | Refused connects | Invariants |
|---|---|---|---|---|---|
| Stampede: 300 clients, one 50-seat event (`race.json`) | ≈ 1.9 s | ≈ 2.9 s | 0 / 0 | 0 | exact: 50 confirmed, 25 waitlisted, 225 full, every round |
| Spread: 300 clients on 300 events (`race-spread.json`) | ≈ 2.2 s | ≈ 4.3 s | 0 / 0 | 0 | exact |

These are the runs on the release code; earlier runs on the same machine gave p99 ≈ 3.0 to 3.5 s
and ≈ 4.8 to 5.3 s, with 0 to 16 refused connects in some rounds (below).

- Good: the stampede passes with no busy errors and no retry logic; the suite's race layer is 5/5
  and the own 50-thread race against Puma is exact.
- The tail is the write queue, not contention: every write waits for the one before it. The spread
  run is slower than the stampede because each of its 300 requests writes a booking, an audit
  entry and two counters, while 225 of the stampede's requests are refusals that only record an
  idempotency entry. The L02 twin (.NET, the same single-writer setup) answers the spread run with
  p99 ≈ 1.1 s, so most of this tail is Ruby per-write cost (no YJIT on Windows).
- Bad: on this Windows client edition the listen backlog is capped at about 200, so a burst of 300
  simultaneous connects occasionally sees a few refused connections (0 to 16 per round across the
  runs) before Puma's accept loop drains them. They never reach the app; the measurement reports
  them apart and checks the invariants over the requests served. The Linux image (backlog 1024)
  is docker phase D4.
- Bad: one process. Puma's cluster mode needs `fork`, which Windows lacks; on Linux two workers
  would still serialize writes on SQLite (the sheet's point), so the scoreboard would show the same
  write ceiling.

Method notes (review A11): the 300 clients are Python threads on the same laptop as the server,
so part of each tail is the client's own scheduling; the L02 figure was taken with the same
script. The spread run is a writes-only baseline (one client per event, no waitlist), kept to
separate queueing from contention. Every measured round is published as run.

## Validation

`spec/race_spec.rb` (50 threads against a real Puma), the conformance race layer on every `ci`
run, and `python scripts/measure_race.py` for the figures above. Revisit with YJIT on Linux (D4), where k6 runs the R1 fixed profile from its own cgroup.
