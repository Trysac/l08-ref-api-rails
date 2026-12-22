# ADR-0007: The runtime image moves from ruby slim (Debian 13) to the official ruby alpine image

- Status: accepted. Accepted (decision delegated by Miguel, 2026-12-22): the Debian base carried
  50 High findings with no Debian fix; the official alpine variant of the same Ruby carries none, and
  it passes the same conformance, stampede and R1 profile (figures below).
- Date: 2026-12-22
- Deciders: principal engineer (agent), decision delegated by Miguel (wave 3)
- Amends: docs/docker-phase.md D1 (the image base); no earlier ADR chose the base

## Context and problem statement

Wave 3 asks for 0 Critical and 0 High in every image. The runtime image was built on
`ruby:4.0.10-slim` (Debian 13.8). After `apt-get upgrade` it still had 50 High (util-linux family,
libsqlite3-0 via liblastlog2-2, dpkg, libacl1, libsystemd0, libudev1, ncurses, perl-base) that Debian
has not fixed. None of these packages is used by the service: they come with the essential base
(coreutils, apt, login), so they cannot be removed from a Debian image either.

## Decision drivers

- 0 Critical and 0 High in `trivy image` at every severity scanned, without ignore files.
- Official images only (Docker Official Images), pinned by tag and digest.
- No regression: full conformance 379/379, the 300-client stampede exact, the R1 profile (200 RPS
  for 3 min) with 4 Puma workers, memory under the 1 GiB limit.
- The native gems must work: argon2 (compiled, FFI), sqlite3 (precompiled), ffi, nokogiri,
  google-protobuf, prism (precompiled), puma, nio4r, bootsnap, json (compiled); YJIT must stay available (it is off by default since the ADR 0006 amendment).

## Considered options

1. **Stay on `ruby:4.0.10-slim`**, refreshed digest (rebuilt by Docker on 2026-12-19): the same
   Debian 13.8 packages, so the same 50 High.
2. **`ruby:4.0.10-alpine3.25`** (Alpine 3.25.1, musl).
3. A distroless or chainguard base: no official Docker image for Ruby; refused by the brief.
4. A newer official Debian tag: none exists for Ruby 4.0.10 beyond trixie-slim (option 1).

## Measured figures (same laptop, same commit, 2026-12-22)

| | slim (Debian 13.8) | alpine 3.25.1 |
|---|---|---|
| Base | `ruby:4.0.10-slim@sha256:eaecebca63205af55a09292294e4d2421c20b07ae5ee7192ae6a9c3f7aff07f5` | `ruby:4.0.10-alpine3.25@sha256:2683bb75460193a2a7c3bb63189929587a224bcdeeb01247361350a588969208` |
| Image size (`docker images`, disk / content) | 574 MB / 153 MB | **455 MB / 123 MB** |
| Trivy image (vuln, all severities) | 0 Critical, **50 High**, 74 Medium, 68 Low, 19 Unknown (fixable: 1 Low, json 2.18.3 default gem) | **0 / 0 / 0 / 0 / 0** |
| Ruby | 4.0.10 +YJIT x86_64-linux | 4.0.10 +YJIT +PRISM x86_64-linux-musl, `RubyVM::YJIT.enabled?` true |
| Full conformance, 4-worker test-mode stack | not rerun in wave 3 (379/379 on 2026-12-21, same base) | **379/379** (acceptance 63, security 148, webhooks 6, race 5 with 300 clients, contract 51, newman 106; 496 s) |
| API memory after the full suite | (594 MiB on 2026-12-21) | 571 MiB of 1 GiB, no OOM, no restart |
| Stampede, 300 clients on 50 seats, 5 rounds | (50/25/225, p99 median 1,224 ms on 2026-12-21) | 50/25/225 in every round, 0 errors, 0 busy, 0 refused; p99 median **1,014 ms** |
| R1 fixed profile, 200 RPS, 3 min, 4 workers | (200.0/s, p99 50 and 26 ms on 2026-12-21) | **200.0/s**, 0 dropped, 0 errors; p50 4.3 ms, p95 10.7 ms, **p99 25.9 ms** (writes 92 ms) |
| Memory in the R1 run | (idle 199-200, peak 548-587 MiB on 2026-12-21) | idle 205 MiB, **peak 534 MiB** |
| Ready after `up -d --wait` (test mode) | | 7.3-8 s |

The slim column's conformance, stampede and R1 cells are the 2026-12-21 figures on the same Debian
base, shown for comparison only: the wave 3 slim image was built and scanned (size, Trivy) but its
runtime runs were not repeated, because the shared conformance lock was out of reach for about three
hours and the disk rule allows one candidate image at a time (see docs/docker-phase.md, wave 3).

## Decision

Option 2. The Dockerfile's base stage is `ruby:4.0.10-alpine3.25` pinned by digest; `apk upgrade`,
jemalloc (`LD_PRELOAD=/usr/lib/libjemalloc.so.2`, as before) and tzdata (the organisation time zone
check uses TZInfo, which reads the system zoneinfo). `Gemfile.lock` adds the `x86_64-linux-musl`
platform (precompiled sqlite3, ffi, nokogiri, google-protobuf, prism; Thruster's `x86_64-linux` gem
is a static Go binary and runs on musl). The entrypoint is POSIX `sh` and the compose healthcheck uses
BusyBox `wget` (the alpine image has neither bash nor curl). The litestream stage is unchanged (a
static Go binary). The Debian slim base stays only in `.devcontainer/` (a development tool, not shipped).

## Consequences

- Good: 0 findings at every severity in the image; 119 MB smaller on disk.
- Good: musl was not a problem for any native gem (all precompiled or compiled in the build stage).
- Bad: musl's allocator is slow; jemalloc is preloaded as on Debian, so this matters only if the
  preload is removed.
- Bad: BusyBox is now in the image (wget for the healthcheck); it is scanned with the rest (0 findings).
- Bad: a gem without a musl build in the future must compile in the build stage (build-base is there).

## Validation

- `trivy image` on the built image (commands in docs/docker-phase.md, wave 3); full conformance
  against the 4-worker compose stack; `scripts/measure_race.py --base`; `scripts/docker_bench.py`.
- Revisit when: Debian publishes fixes for the base packages and a Debian image is needed again
  (for example a gem that needs glibc), or Alpine stops shipping a Ruby 4.0 image.
