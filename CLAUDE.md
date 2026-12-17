# Aforo API · Ruby on Rails (l08-ref-api-rails)

The Aforo booking API (contract r1-aforo-spec v2.0.0, pinned in `.aforo-spec`) on Rails 8.1 with
SQLite as the production database and Solid Queue inside Puma. Every booking is one BEGIN
IMMEDIATE transaction (ADR 0001). This file is context for coding agents, not a security boundary.

Tracking: follow seguimiento-v2 (private tracking standard).
Keep mirador.yaml, STATE.md and odd/tasks/*.md in that exact shape; update them in the same
commit that changes the state. Anything that needs Miguel is `needs-miguel`, never a note
inside `done`. No secrets or client data in these files.

## Hard rules

- The contract wins: never edit `.aforo-spec`; ambiguities become issues on Trysac/r1-aforo-spec.
  Where the spec is open, follow its reference oracle. `config/contract/` holds copies of the
  contract files (a spec fails if they drift; `make spec-sync` refreshes them).
- The error precedence of spec §3.1 lives in `ApplicationController`'s before_actions and in each
  use case; keep it. Route policies live in `config/routes.rb`.
- `lib/aforo` is required explicitly (config/initializers/aforo.rb), not autoloaded.
- Docker only for the docker phase (protocol §3.0): image, compose and results in `docs/docker-phase.md`.
- Toolchain per user: RubyInstaller portable in `~/.toolchains` (with MSYS2 DevKit); gems in
  `vendor/bundle`. Never install anything globally.
- Validation is local: `python scripts/run_ci.py ci` (the pre-push hook runs it); `e2e` before a
  release. Coverage ≥ 85 % lines, RuboCop 0 offenses, Brakeman 0 warnings, 0 policy gaps.
- Shell heredocs mangle escapes (`\n`, `\`) in Ruby and Python: write such files with the editor.
- Commits: repo-local identity (Miguel, GitHub noreply address); no co-author trailers.
- Every session, error and validation goes to `devlog/` (schema `devlog.v1`).
- Ports: 20880 test mode, 20881 non-test probe, 20883 the compose stack, 20885-20892 measurements (block 20800-20899).
