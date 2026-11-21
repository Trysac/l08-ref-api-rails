# ADR-0005: Toolchain, test stack and operations defaults

- Status: accepted (revisable-por-miguel)
- Date: 2026-11-21
- Deciders: principal engineer (agent); Miguel reviews

## Decision

- **Ruby 4.0.10** (stable since December 2025; the sheet's "4.0 if stable"), RubyInstaller2
  portable build per user in `~/.toolchains`, with the MSYS2 DevKit inside it for native gems
  (argon2). No YJIT on the Windows MinGW build; the Linux image enables it (`RUBY_YJIT_ENABLE=1`).
- **Rails 8.1.4.1** in API mode, Puma 8.1 (5 threads, one process, accept backlog 2048),
  SQLite 3.54 through the sqlite3 2.10 gem. Gems install into `vendor/bundle` (`bundle config
  path`), never globally. The lockfile carries `x64-mingw-ucrt` and `x86_64-linux`.
- **Passwords**: argon2id with the `argon2` gem, called through its raw binding
  (`Argon2::Ext.argon2id_hash_raw`, which releases the GVL) because the gem's API only takes
  power-of-two memory and the spec needs m = 19456 KiB, t = 2, p = 1; PHC strings, at most three
  hashes at once (fewer than the five Puma threads, with a 5 s bounded wait that answers
  429 instead of parking threads: review S2). The gem's own verifier accepts these hashes (tested).
- **Tokens**: the `jwt` gem, `algorithm: "ES256"` explicit on decode, `kid` pinned, forbidden
  headers rejected, expiry checked on the business clock, and only canonical base64url accepted
  (the gem tolerates a non-canonical last character; found by a test).
- **Tests**: RSpec 8.1, SimpleCov (≥ 85 % lines, branch coverage reported), committee (ADR
  0004), WebMock for webhook receivers, an own race with 50 threads (`Concurrent::Promises`)
  against a real Puma. VCR is not used (nor a dependency): the receivers are the tests' own stubs, so recording
  cassettes would only replay what the stub already says (u642 has nothing to redact).
- **Mutation testing**: not run. `mutant` needs a licence (free for open source after
  registration, an account to create), so the sheet's alternative applies: skipped and documented.
- **Static gates**: RuboCop (rails-omakase + rubocop-rspec, 0 offenses), Brakeman (0 warnings,
  fails on any), bundler-audit (advisory DB updated each run), `zeitwerk:check` (u1038).
- **Observability**: Yabeda (rails + prometheus) at `/metrics` with custom meters (booking
  outcomes, webhook attempts, outbox depth, busy timeout); OpenTelemetry with
  `opentelemetry-instrumentation-all` and OTLP only when `OTEL_EXPORTER_OTLP_ENDPOINT` is set.
- **Backups**: Litestream 0.5.18 (per user) to a local directory; restore measured (README).
- **TLS**: `force_ssl` off for the local demo, as the sheet allows; TLS ends at Thruster or a proxy.
- **Ports**: 20880 (test mode), 20881 (non-test probe), 20885-20892 (measurements and specs);
  block 20800-20899.

## Consequences

`python scripts/run_ci.py ci` reproduces every gate in about 3.5 minutes and the pre-push hook
runs it. Windows-specific limits (no fork, no YJIT, capped listen backlog) are named where they
affect a number.
