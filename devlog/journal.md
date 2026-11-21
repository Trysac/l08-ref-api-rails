# Journal

## 2026-11-21

- Session S001 starts at 08:30 -05:00, right after L02 closed, in the same conversation (line
  L51 → L04 → L02 → L08 confirmed by Miguel; "Instala todo lo que necesites" for the Ruby toolchain).
- Created `Trysac/l08-ref-api-rails` (private) with the repo-local noreply identity.
- Ruby 4.0.10 (RubyInstaller2 portable 7z, SHA-256 checked against the release digest) per user in
  `~/.toolchains`; MSYS2 DevKit via `ridk install 1 3` for native gems. YJIT is not built on the
  Windows MinGW Ruby: measured figures here are without YJIT (the Linux image has it).
- 09:30 First implementation complete: conformance **344/344** (full profile) on the first full run.
  Ported from L02's behaviour: own pipeline in before_actions, JSON Schema subset validator,
  problem catalog, ES256 tokens, argon2id through the gem's raw binding (the gem's API only takes
  power-of-two memory; the spec needs 19 MiB), outbox pumped by Solid Queue jobs in Puma (async
  mode: no fork on Windows). Fixes on the way: ECMAScript `^`/`$` anchors translated to `\A`/`\z`;
  Rack::ETag and Rack::ConditionalGet removed (they add weak ETags and 304s the contract does not
  define); unknown verbs such as QUERY rerouted to TRACE so they reach the template's 405 with Allow
  (Rails raises UnknownHttpMethod before routing, ST204 x35).
- Verified in the gems: Rails 8.1's SQLite adapter always opens transactions with BEGIN IMMEDIATE
  (`default_transaction_mode: :immediate`), the sheet's "to verify".
- 09:40 Tests and gates: 35 RSpec examples (request flows, outbox jobs, core, a committee walk that
  is also proven to reject a broken body, a 50-thread race against a real Puma), SimpleCov 96.7 %,
  RuboCop with rubocop-rspec, Brakeman, bundler-audit, Zeitwerk, the policy report; `run_ci.py ci`
  green in ~3.5 min. A test found that the jwt gem accepts non-canonical base64url.
- 09:55 Measurements: stampede exact with 0 busy errors (p99 ≈ 3.4 s), spread baseline slower
  (p99 ≈ 4.8 s: every request is a full booking write). Refused connects from the Windows backlog
  are reported apart. Litestream 0.5.18: 1.06 MB replica, 66 ms restore, verified.
- 10:05 Three independent reviews: no correctness bug in the core. Fixed: bounded webhook attempts
  (deadline, body cap, lease token, no proxy), wake-up dedupe, post-commit enqueue failures, SQL
  event filters, bounded argon2 slots, loopback peers in test mode, Puma body cap, hourly purge,
  counted busy timeouts, and the evidence attribution (the copied conformance script named L02).
- 10:28 Full profile 344/344 on the clean commit b1f5299. Release 1.0.0; the line L51 → L04 → L02
  → L08 is closed, and nothing else is started (Miguel's instruction via the portfolio manager).
- Left for Miguel: an empty folder C:\replica created by a failed Litestream URL attempt; the
  safety check did not let the agent remove it.
