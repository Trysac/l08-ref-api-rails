# Security notes (closure 2026-12-16)

Scans run on the closure checkout (fresh clone of `main`), from the main PC. Ruby is not installed on the
main PC, so the Ruby steps ran in a `ruby:4.0.10` container (gems in a throw-away volume, removed afterwards)
and the conformance suite ran on the host against the containerised app.

| Tool | Scope | Result |
|---|---|---|
| gitleaks 8.30.1 | full git history (`gitleaks git`) | no leaks found |
| semgrep 1.180.0 `p/default` | whole tree | 10 findings, all accepted below |
| osv-scanner 2.6.0 | `Gemfile.lock` | 17 advisories (`addressable` 2.9.2, `websocket-driver` 0.9.0), fixed |
| bundler-audit | `Gemfile.lock` | clean after the fix |
| brakeman | app | no warnings |
| Trivy (image, config) | not run | needs the image; listed under Falta (Miguel) |

## Fixed

- `bundle update addressable websocket-driver`: addressable 2.9.2 -> 2.10.0, websocket-driver 0.9.0 -> 0.9.2
  (pulling public_suffix 7.1.0 and websocket-extensions 0.3.0). rubocop, zeitwerk, brakeman, rspec (46 examples,
  96.84 % lines) and the fast conformance profile (273/273) re-run green.

## Accepted findings

- `force-ssl-false` in `config/environments/production.rb`: TLS ends at the proxy in front (Thruster in the
  image); the suite talks plain HTTP to loopback. Documented in the file and in the sheet (section 8).
- `detailed-exceptions` in `config/environments/development.rb`: development environment only.
- `dynamic-urllib-use-detected` in `scripts/conformance.py`, `scripts/measure_litestream.py`,
  `scripts/measure_race.py`: URLs are loopback addresses of instances the scripts start. Dev tooling.
- `formatted-sql-query` / `sqlalchemy-execute-raw-query` in `scripts/measure_litestream.py`: SQL built from
  constants of the measurement script, no external input. Dev tooling.
- `use-defused-xml-parse` in `scripts/run_ci.py`: parses the JUnit XML the same run has just written.

## Not covered

- Container image scan, ZAP, Linux bench (YJIT, workers), Litestream in the image, Linux CI: see `STATE.md`,
  "Falta (Miguel)".
