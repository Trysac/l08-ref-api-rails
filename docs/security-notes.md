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

## Wave 3 vulnerability sweep (2026-12-22)

Standard: every finding with a fix is fixed, at every severity; Highs and Criticals without a fix are
removed by a smaller official base; only unfixable Mediums and Lows may remain, listed here by ID.

| Scope | Tool | Before | After |
|---|---|---|---|
| `Gemfile.lock`, all groups (production, development, test) | bundler-audit (ruby-advisory-db 2026-12-21, 1,508 advisories) | 0 | **0** |
| `Gemfile.lock` | osv-scanner 2.8.0 (190 packages) | 0 | **0** |
| Tracked files (a copy of `git ls-files`, as in E031): vuln, secret, misconfig, all severities | Trivy 0.77.0 `fs` | 4: DS-0013 (Medium, `RUN cd` in the Litestream stage), DS-0026 (Low, no HEALTHCHECK) in `Dockerfile`, `.devcontainer/Dockerfile`, `scripts/vhs/Dockerfile` | **0** |
| Runtime image, all severities | Trivy 0.77.0 `image` (vuln; on the final image also secret and misconfig) | slim (Debian 13.8): 0 Critical, 50 High, 74 Medium, 68 Low, 19 Unknown; with a fix: 1 Low (CVE-2026-54696, Ruby's default json gem 2.18.3) | alpine 3.25.1 (ADR 0007): **0 at every severity**; final image (vuln, secret, misconfig): **0** after E039 |
| Running API, production-like stack, authenticated | ZAP 2.17.1 API scan | 0 High, 0 Medium, 1 Low type (90004 CORP, 5 instances) | **0 High, 0 Medium, 0 Low**; WARN 0, PASS 120 |

Fixes:
- The 50 Debian Highs (no Debian fix: util-linux family, libsqlite3-0 via liblastlog2-2, dpkg,
  libacl1, libsystemd0, libudev1, ncurses, perl-base) and every Debian Medium/Low/Unknown: the runtime
  base moved to the official `ruby:4.0.10-alpine3.25` (ADR 0007). No Debian package is left to accept.
- CVE-2026-54696 (Low): the default json gem 2.18.3 that ships with Ruby 4.0.10 is never loaded (the
  bundle activates json 3.1.0 first); its files are removed from the runtime image.
- DS-0013: the Litestream stage uses `WORKDIR /src`. DS-0026: the runtime image declares the
  `/readyz` HEALTHCHECK (BusyBox wget); the devcontainer and the vhs recorder declare
  `HEALTHCHECK NONE` (tools, not services).
- E039: Dockerfile templates shipped inside gems (railties, rbs: DS-0002 High, DS-0026 Low in the
  image's misconfig scan) are deleted in the build stage; `scripts/vhs` stays out of the build context.
- ZAP 90004: every response carries `Cross-Origin-Resource-Policy: same-origin`. Safe for this API:
  CORP applies to no-cors subresource loads only, the API has no CORS configuration and no browser
  front end embeds it; API clients and calendar readers are not browsers' no-cors loads.

Accepted residue (unfixable Medium/Low): **none**.

Not scanned as images: the devcontainer and the vhs recorder (development tools, not shipped; their
Dockerfiles are in the `fs` scan above).
