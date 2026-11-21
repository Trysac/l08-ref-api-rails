# ADR-0003: Solid Queue in Puma instead of Redis and Sidekiq

- Status: accepted (revisable-por-miguel)
- Date: 2026-11-21
- Deciders: principal engineer (agent); Miguel reviews

## Context and problem statement

Webhooks are a transactional outbox (spec §3.6): deliveries are written with the change, sent
after the commit, signed with HMAC, retried after 1, 2, 4, 8, 16 and 32 minutes of real time and
kept in commit order per resource (oracle issue #14); in test mode the first attempt must happen
within 5 s. The sheet wants Active Job on Solid Queue inside the same container (Puma plugin) and
Solid Cache for availability, so the twin needs no Redis.

## Decision

- **Solid Queue** 1.7, inside Puma with `plugin :solid_queue` and `solid_queue_mode :async`
  (threads; Windows has no `fork`), on its own SQLite file next to the primary. Four worker
  threads are the attempt slots; dispatcher polling 0.2 s, worker polling 0.1 s.
- The outbox rows live in the primary database, written in the booking's transaction. After the
  commit, the controller enqueues one `WebhookPumpJob(webhook_id, resource_id)` per queue that
  received rows. `limits_concurrency to: 1` per (webhook, resource) keeps commit order; a
  duplicate job waits behind the running one (`on_conflict: :block`), so a delivery committed
  while a pump is finishing is never missed.
- A failed attempt reschedules the pump with `wait_until` at its back-off on the real clock;
  `lastAttemptAt`/`nextAttemptAt` follow the business clock (#17). A recurring `OutboxSweepJob`
  every 30 s pumps every due queue, so deliveries survive a restart.
- **Solid Cache is not used.** Availability is one row by primary key (with an ETag and 304); a
  cache would add a third SQLite file and an invalidation write on the booking's path for no
  measured gain. The gem was removed.
- Attempts connect with a fresh `Net::HTTP` per attempt (`Connection: close`, no proxy) to the
  address the SSRF guard just checked (`ipaddr`), keeping the host name for TLS; no redirects.
  An attempt has a hard 8 s deadline (inside the 30 s lease) and drains at most 64 KiB of the
  response; only the pump that still holds the lease records the outcome, so a stale attempt can
  neither double-count nor clear another pump's lease (reviews C1, S1). A queue keeps at most one
  delayed wake-up per due time (C4).

## Consequences

- Good: zero extra infrastructure: one process, two SQLite files; conformance webhooks 5/5.
- Good: the job queue is inspectable with SQL and survives restarts with the volume.
- Bad: fairness across organizations is Solid Queue's FIFO, not an explicit round-robin (the L02
  dispatcher has one). With one tenant's dead endpoint, its pumps occupy at most the four
  threads for one 8 s attempt deadline each before backing off.
- Bad: async mode shares the GVL with Puma; under heavy webhook traffic the request threads feel
  it. On Linux, Solid Queue can run as forked processes (`bin/jobs`) if that shows up (D4).

## Validation

`spec/jobs/webhook_pump_job_spec.rb` (order, signatures, back-off, seven attempts, redeliver,
unreadable secrets, inactive subscriptions, sweep) and the suite's webhook layer on every `ci`.
