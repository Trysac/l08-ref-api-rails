# ADR-0002: The contract pipeline in a Rails API, and what replaces the stock pieces

- Status: accepted (revisable-por-miguel)
- Amended by: [ADR 0006](0006-puma-cluster-with-shared-limits-in-sqlite.md) (2026-12-21): Puma cluster mode; the rate-limit windows, in-flight markers and metrics shared through files
- Date: 2026-11-21
- Deciders: principal engineer (agent); Miguel reviews

## Context and problem statement

The sheet asks for API controllers with `rescue_from` → `problem+json` from `problems.yaml`,
`Alba` or `jbuilder`, concerns `Idempotent` and `IfMatch`, `Rack::Attack` with a Solid Cache store,
strong parameters and `config/locales/{es,en}.yml`. The contract fixes an exact error precedence
(405 with `Allow`, 413, test-only 404, per-IP 429, 401, per-user 429, then 404 → 403 → 400 → 422 →
428/412 → 409 inside each use case), field-error keys, rate-limit headers and behaviours the
reference oracle settles where the text is open.

## Decision

One route table (`config/routes.rb`) carries each operation's policy in its route defaults;
`ApplicationController` applies the precedence as ordered `before_action`s and `rescue_from`
renders the contract's problems. Each template also gets a catch-all that answers 405 with
`Allow`, and unknown paths answer the contract's 404.

| Sheet | Here | Reason |
|---|---|---|
| `rescue_from` → problem+json | as asked: `Aforo::Problem` and the catalog loaded from `problems.yaml` (en/es) | - |
| `Alba` or `jbuilder` | plain hashes in `Aforo::Views` | each view is a few lines in contract field order; a serializer adds a dependency and nothing to measure |
| concerns `Idempotent`, `IfMatch` | helpers in `ApplicationController` and the booking flow | the idempotency record is written inside the booking's own IMMEDIATE transaction |
| `Rack::Attack` + Solid Cache | `Aforo::RateLimiter`, in process | the per-user limit must come after authentication (Rack::Attack runs before the app), and every limited response carries the contract's `RateLimit` headers; one process, so memory is the right store (Solid Cache would add a write per request to SQLite) |
| strong parameters | the contract's JSON Schema subset validator (`Aforo::Validator`) | unknown properties are a 422 with the oracle's field keys; strong parameters silently drop them |
| `config/locales/{es,en}.yml` (u740) | the problem catalog's own `en`/`es` titles and field messages | the texts are contract; a second copy in locales would drift |
| u637 route documentation | `bin/aforo policies` → `docs/endpoint-policies.md`, checked in CI | the same table, compared with the contract's `security` |

Rails pieces removed or replaced, each because it changed the wire: JSON body parsing
(`parameter_parsers = {}`; a malformed body must be a 400 after the precedence, not a framework
error), `ActionDispatch::RequestId` (the contract echoes any printable value up to 128
characters), `Rack::ETag` and `Rack::ConditionalGet` (weak ETags and 304s the contract does not
define). Verbs Rails does not know, such as `QUERY`, are rerouted as `TRACE` so they reach the
template's 405 with `Allow` instead of a framework error (Schemathesis ST204).

Process-wide state (review A7): the rate-limit windows, the idempotency in-flight markers and the
argon2 slots live in the one Puma process. With Puma's cluster mode (Linux, docker phase D4)
each worker would hold its own copy and a user's 120/min would become 120 per worker; D4 keeps one
worker, or moves the windows into SQLite (one small write per request) before adding workers.
(2026-12-21, ADR 0006: the second path was taken; with `WEB_CONCURRENCY > 1` the windows and markers
live in a shared SQLite file, the memory store stays for one process.)

Spec 2.0 (1.1.0 of this twin): `addMember` carries a second per-user policy, `invite` (20 per user
per 600 s), as the route default `aforo_user`. `user_limit` hits it right after the `user` limit, so
every `addMember` request counts whatever its outcome, and both policies are listed in each
`RateLimit-Policy` and `RateLimit` header. The limiter's once-a-minute sweep used to drop every
window older than 60 s; each window now keeps its own length, or the 600-second `invite` window
would have reset after a minute (pinned by a unit spec).

## Consequences

- Good: 344/344 on the conformance suite; the precedence reads top to bottom in one class.
- Bad: less "Rails way" than the sheet pictures in four places, each listed above with its reason.

## Validation

`spec/requests/*` and `spec/requests/contract_spec.rb` (committee) on every `ci` run, plus the suite.
