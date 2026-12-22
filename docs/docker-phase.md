# Docker phase (odd/tasks/docker-phase.md) — 2026-12-17

Run on the development laptop (Windows 11, Docker Desktop 4.103.0, engine 29.10.2, WSL2 with 16 vCPU
and a 24 GB cap), shared with other agents' stacks. Every figure below was measured in this run;
anything not run says so. At 13:34 drive C: filled up and Docker's data had to be wiped (E019); the
phase resumed at 14:15 from a cold cache.

## Images (official, tag and digest)

| Use | Image |
|---|---|
| Runtime and build base | `ruby:4.0.10-slim@sha256:ccc3afdcf3fdf474e7faea6b82ee071e5744c1c045bbf126cc9ecd407f8ce0df` |
| Litestream build stage | `golang:1.27.5-bookworm@sha256:d4287285014a0f2664e06158c254c19ac707abbdc2120e66cf6a5b6b6d29ed8f` (source benbjohnson/litestream tag v0.5.21, commit e641bf355a6d0242970f55a5cb60677f890e85a1, checked in the build; go-jose bumped to 4.1.6) |
| Litestream release image (tried first, dropped, E018) | `litestream/litestream:0.5.21@sha256:6b1f965e3f8d6bc6b8b6664f956526b340e10b5f7ae04dc2b51c9cbce097d1a1` |
| Trivy | `aquasec/trivy:0.77.0@sha256:6c905f47039ccead7e05e9c452b9a880e02d5a410d7eb6b70fa71fd9f7f54a36` |
| ZAP | `zaproxy/zap-stable:2.17.1@sha256:d0fa70b1d435b883ed66ab97f8b50a5406dc75e9fbaeef80a8884293c8f9437c` |
| k6 | `grafana/k6:1.8.3@sha256:2cd9cd09e4119340a122aaf06f30cf3009c19db23b87954909fba0d3eda58e08` |
| Stampede client (measure_race.py) | `python:3.13.18-slim@sha256:168d3a5d10f2152f8e8d77b6843ac82c22a846cfefeef7afdf9aa630404e82a7` |

## D1 — image

- Thruster 0.1.29 on port 80 in front of Puma, which listens on 127.0.0.1:3000 only; user 1000; one
  data volume `/rails/storage`; YJIT on (`ruby 4.0.10 +YJIT` in the boot log); `BUNDLE_WITHOUT=development:test`;
  no curl and no sqlite3 CLI (healthcheck through bash `/dev/tcp`); `.dockerignore` keeps vendor/bundle,
  .aforo-spec, reports, deploy/secrets and docs out of the context.
- **613 MB**; cold build 369 s after the Docker wipe (base images pulled again); 164-229 s with a warm
  base cache earlier.
- Trivy `image --severity HIGH,CRITICAL`: **0 Critical; 0 High with a fix available** (`--ignore-unfixed`: 0).
  48 High remain in Debian 13.8 packages with no fix published (util-linux family 36, libsqlite3-0 4 via
  liblastlog2-2, dpkg, libacl1, libsystemd0, libudev1, libtinfo6), all pulled in by essential base
  packages (coreutils, apt, login). The first scan had 80 High (E018): fixed with `apt-get upgrade`,
  dropping curl and the sqlite3 CLI, Thruster 0.1.29 and Litestream rebuilt with go-jose 4.1.6.
- Trivy `fs` (vuln, secret, misconfig) on the tracked files: **0** (Gemfile.lock 0, Dockerfile 0).
- Cold start (`docker compose up -d` to the first `/readyz` 200, test mode, which recreates the database
  and loads the seed): 10.1 s, 10.4 s, 10.6 s. Production-like `up -d --wait`: healthy in 12.3 s
  (2 s healthcheck interval). Idle RSS after start: 121 MiB.

## D2 — compose and conformance

`compose.yaml` (one service, one volume, `mem_limit: 768m`, published on 127.0.0.1:20883 so it never
collides with `make ci`'s local 20880), `compose.test.yaml` (test mode + `AFORO_TEST_BIND_ANY=true`),
secrets from `python scripts/compose_secrets.py` (git-ignored, values not printed). Behind Thruster
the peer is always 127.0.0.1, so test mode's loopback-peer guard now uses the forwarded client from a
trusted proxy (the same walk as the rate limiter); the container opts in with `AFORO_TEST_BIND_ANY`
(only with test mode; the loopback Host guard stays: `Host: evil.example` answered 400).

`AFORO_CONFORMANCE_TARGET=<stack> AFORO_CONFORMANCE_RECEIVER_URL=http://host.docker.internal:29101 python scripts/conformance.py`
(full profile, under the shared conformance lock): **379/379** — acceptance 63, security 148, webhooks 6,
race 5 (300 clients), contract 51, newman 106; 802 s. Evidence: `evidence/2026-12-17/conformance-L08.json`.
API memory after the run: 213 MiB. First attempt stopped before the suite (E020: the local non-test
probe booted too slowly on the loaded laptop; the wait is now 240 s).

## D3 — OWASP ZAP API scan

`zap-api-scan.py` from the compose network against the production-like stack (no test mode), OpenAPI
from `/openapi.json`, authenticated as a user registered through the API who owns one organization
(Bearer via the replacer). 72 imported URLs, 192 URLs, 61 s.
**0 High, 0 Medium.** FAIL 0, WARN 1, PASS 119. Low: `Cross-Origin-Resource-Policy Header Missing or
Invalid` (90004) on 5 responses. Informational: expected 4xx (163), authentication and session
responses, the calendar feed token in the URL (by contract), non-storable content.

## D4 — Linux bench (YJIT on and off)

`bench/k6-profile.js`: constant arrival rate, 95 % reads, 5 % bookings, 900 members and 40 events made
in `setup()`; k6 in its own container sharing the API's network namespace. All runs in
`docs/measurements/k6-linux.json`. The laptop was shared: the same configuration varied up to 5x in p99
between the first and the repeated YJIT runs, so read these as orders of magnitude.

| Run | Target | Achieved | p50 | p99 | Errors |
|---|---|---|---|---|---|
| YJIT | 50/s | 47/s | 5.4 ms | 161 ms | 0 |
| YJIT | 75/s | 73/s | 5.6 ms | 172 ms | 0 |
| YJIT | 100/s | 97/s | 11.8 ms | 514 ms | 0 |
| YJIT | 150/s | 142/s | 223 ms | 701 ms | 0 |
| no YJIT | 50/s | 48/s | 5.6 ms | 152 ms | 0 |
| no YJIT | 75/s | 74/s | 5.1 ms | 77 ms | 0 |
| no YJIT | 150/s | 124/s | 849 ms | 3,257 ms | 0 |
| **R1 fixed profile, YJIT, 3 min** | 200/s | 106-114/s | 4.3-4.9 s | 11-15 s | 0 (14,675-15,102 iterations dropped) |

- **Max RPS with p99 < 250 ms: about 75/s** for this mix (one Puma process, 5 threads, ADR 0002); 100/s
  already gives p99 514 ms. The R1 fixed profile (200 RPS) is **not met** by one process on this laptop:
  the container sat at 140-170 % CPU (one Ruby process plus Thruster and Solid Queue). No request failed.
- YJIT vs no YJIT: no difference larger than the noise of the shared laptop (75/s: 172 vs 77 ms p99 the
  other way round; 150/s: 142/s vs 124/s achieved). Not a measured YJIT gain.
- RSS: 121 MiB idle, 170-305 MiB peak under load (YJIT runs peaked higher: 194-305 vs 168-221 MiB).
- Stampede on Linux (`scripts/measure_race.py --base`, 300 clients, 5 rounds, client in a container
  sharing the namespace, so no Windows backlog cap): one event of 50 seats: every round 50 confirmed,
  25 waitlisted, 225 full, 0 errors, 0 refused, 0 busy; p99 median 4,148 ms
  (`docs/measurements/race-linux.json`; Windows native: 2,865 ms). Spread baseline, 300 events of 2
  seats: 300 confirmed per round, 0 errors; p99 median 6,367 ms (`race-spread-linux.json`; Windows 4,283 ms).
- Not run: the YJIT-off fixed 3-minute profile, `scc`, Puma cluster mode (waits for ADR 0002).

## D5 — Litestream in the image

`compose.backup.yaml` sets `LITESTREAM_REPLICA_PATH`; `bin/docker-entrypoint` then runs the server as
`litestream replicate -exec` with `deploy/litestream.yml` (both SQLite files, file replica on the
`aforo-backup` volume). `python scripts/docker_litestream.py`: 10 events, 200 test members, 200
bookings, service stopped, restore in a one-off container: **restore 134 ms**, every table identical
(row counts and a SHA-256 of the rows: users 214, memberships 230, events 70, bookings 620, audit 220,
idempotency 200, deliveries 210); data volume 25.6 MB, replica 2.2 MB
(`docs/measurements/litestream-linux.json`). First try failed: the new volume was root-owned (E021).
Not done: the devcontainer and the `vhs` recording.

## Wave 2 (2026-12-21): Puma cluster mode, devcontainer, vhs

Backlog items 6 and 9, green light from Miguel. Same laptop, shared with other agents' stacks (about a
dozen containers of other projects ran during the benches), so the 60-second p99s are noisy; the
saturation points and the 3-minute runs are the figures to read. Decision and full table:
[ADR 0006](adr/0006-puma-cluster-with-shared-limits-in-sqlite.md) (amends ADR 0002).

### Images added (official or publisher images, tag and digest)

| Use | Image |
|---|---|
| vhs recorder (publisher image) | `ghcr.io/charmbracelet/vhs:v2.0.1@sha256:fa3ee7d3a83ff04336b62cb9071ba81ad6a8ef3f55942d15b3d3cc40252b961c` |
| Docker CLI + compose plugin for the recorder | `docker:29.10.2-cli@sha256:cc8dfc3346c62e18fef4a763004e6a4a09edbe23c2796b5a531bc416fea27439` |
| Devcontainer base (same as the runtime) | `ruby:4.0.10-slim@sha256:ccc3afdcf3fdf474e7faea6b82ee071e5744c1c045bbf126cc9ecd407f8ce0df` |

### D4 — cluster mode

- `compose.yaml` now runs **4 Puma workers** (`WEB_CONCURRENCY`, overridable) with `mem_limit: 1g`;
  `WEB_CONCURRENCY=1` is the old single process. The rate-limit windows, in-flight markers and
  metrics are shared through files (`<db>-state.sqlite3`, prometheus-client's DirectFileStore).
- Store cost (`bench/state-store.rb` in the image, `measurements/state-store-linux.json`): one hit
  1.3 µs in memory, 43 µs in the shared SQLite file; 2/4/8 forked processes on one key: 22,300 /
  19,400 / 19,100 hits/s, the count exact each time.
- **R1 fixed profile (200 RPS, 3 min), before/after on the same afternoon** (`scripts/docker_bench.py`,
  `measurements/k6-cluster-linux.json`): one process 200.0/s, p99 215 ms (the 2026-12-17 run on a
  busier laptop got 106-114/s); **4 workers 200.0/s, p99 50 ms and 26 ms** (two runs), 0 dropped,
  0 errors; peak 548-587 MiB, idle about 200 MiB.
- **Ceiling** (where achieved falls behind the target): one process 254-276 RPS (CPU pinned near
  175 %), two workers about 375, four keep up with 400/s (median 4.5 ms, p99 491 ms) and reach 593/s at
  a 600/s target (median 348 ms); six serve 600/s with a 5.6 ms median for 200 MiB more (811 MiB).
- Max RPS with p99 < 250 ms: one process 200/s in the 3-minute run (215 ms) but 998 ms in a 60-second
  run; four workers 200/s in both 3-minute runs (50 and 26 ms) and 363 ms at 300/s. On this shared
  laptop the p99 threshold is crossed between 200 and 300 RPS for 4 workers; the median stays at
  4-5 ms up to 400/s.
- YJIT on vs off (4 workers, same session): 200/s for 3 min p99 25.8 vs 25.7 ms; 400/s p99 660 vs
  548 ms; peak 587 vs 511 MiB. No measurable gain, about 70 MiB more; kept on because the sheet asks
  for it (proposal in STATE.md).
- Correctness with 4 workers: one token, 150 concurrent `GET /api/v1/orgs` from 50 connections:
  exactly 120 × 200 and 30 × 429 (the per-user window is shared); 14 sequential logins: 10 answers then
  429 with `RateLimit` counting down 9..0; `/metrics` sums the workers (12 requests → `12.0`).
- **Full conformance against the 4-worker test-mode stack: 379/379** (acceptance 63, security 148,
  webhooks 6, race 5 with 300 clients, contract 51, newman 106; 455 s; `evidence/2026-12-21/conformance-L08.json`);
  API 594 MiB of 1 GiB after the run, no OOM, no restart.
- **Stampede with 4 workers** (`scripts/measure_race.py --base ... --workers 4`, client in a container in
  the API's namespace, `measurements/race-cluster-linux.json`): every round 50 confirmed, 25
  waitlisted, 225 full, 0 errors, 0 busy, 0 refused; p99 median 1,224 ms (one process on 2026-12-17:
  4,148 ms).
- Found and fixed on the way (devlog E023-E028): `/metrics` 500 with workers (`CGI.parse` gone in Ruby
  4.0: `cgi` gem); yabeda-rails request metrics were never installed under `bin/aforo`; the busy-timeout
  gauge read 0; `rspec spec/lib` alone failed on lazily drawn routes; the master's state handle was
  inherited across fork; `bin/aforo` needed bundler before `puma/cli`.

### D5 — devcontainer and vhs

- `.devcontainer/` (Dockerfile on the runtime's pinned base, build tools, user `dev`, gems in the
  image's bundle path, `--memory=2g`). Verified with the Dev Containers CLI 0.93.0 (`@devcontainers/cli`,
  installed with npm in a scratch folder): `devcontainer build` 240 s (image 849 MB), `devcontainer up` 123 s including
  `bundle install` and `zeitwerk:check`; inside it `ruby 4.0.10 +PRISM [x86_64-linux]`, full RSpec
  50/50 with 97.18 % lines, RuboCop 0 offenses. Container and images removed afterwards.
- `docs/img/compose-up.gif`: `vhs` 2.0.1 recording of `docker compose up -d --wait` and `docker compose
  ps` (production-like stack, 4 workers, healthy in 7.1 s), made by `scripts/vhs/compose-up.tape` in
  the image from `scripts/vhs/Dockerfile`. The recorder talks to Docker Desktop through the socket;
  the checkout is mounted at its Docker Desktop host path (`/run/desktop/mnt/host/c/...`) so compose's
  secret files resolve for the engine:
  `docker run --rm --memory 2g --group-add 0 -v //var/run/docker.sock:/var/run/docker.sock -v "<repo>:/run/desktop/mnt/host/c/<repo path>" -w <same> aforo-l08-vhs:local scripts/vhs/compose-up.tape`.
  The tape tears the stack down off camera. The recorder runs as uid 1000 (Trivy DS-0002 flagged the
  first version, which ran as root); `--group-add 0` gives it Docker Desktop's socket group.

### Rescan of the final image (commit 73eee19, with the E029 bumps), 2026-12-21 20:15-20:35

| Check | 2026-12-17 | 2026-12-21 |
|---|---|---|
| Image size | 613 MB | 614 MB |
| Trivy image, Critical | 0 | **0** |
| Trivy image, High with a fix (`--ignore-unfixed`) | 0 | **0** |
| Trivy image, High without a Debian fix | 48 | **50** (all Debian 13.8 base packages: util-linux family 36, libsqlite3-0 6 via liblastlog2-2, dpkg, libacl1, libsystemd0, libudev1, libtinfo6, ncurses-base, ncurses-bin, perl-base) |
| Trivy fs (vuln, secret, misconfig) on the tracked files | 0 | **0** (after making the vhs recorder non-root; Gemfile.lock 0, three Dockerfiles 0) |
| ZAP API scan, production-like stack (now 4 workers), authenticated | 0 High, 0 Medium, 1 Low type | **0 High, 0 Medium, 1 Low type** (90004 Cross-Origin-Resource-Policy, 5 instances), 5 informational types; FAIL 0, WARN 1, PASS 119; 72 imported URLs, 193 URLs, 55 s |

Same commands as D1/D3 (Trivy 0.77.0 with `--memory 1g` and its own cache volume; Trivy fs on a
`git archive HEAD` copy, because a scan of the live checkout through the Windows mount timed out
at 5 minutes on `.bundle/config`; ZAP 2.17.1 `zap-api-scan.py -t http://api:80/openapi.json -f openapi
-O http://api:80` from the compose network, Bearer of a user registered through the API who owns one
organization, via the replacer). The two extra Highs are Debian advisories published since
2026-12-17 against base packages, still without a fixed version.

## Wave 3 (2026-12-22): every vulnerability fixed; decisions delegated by Miguel

Same laptop, shared with other agents' stacks. Every figure below was measured on 2026-12-22.

### Images (official, tag and digest)

| Use | Image |
|---|---|
| Runtime and build base (ADR 0007) | `ruby:4.0.10-alpine3.25@sha256:2683bb75460193a2a7c3bb63189929587a224bcdeeb01247361350a588969208` |
| Compared and dropped as runtime; kept for the devcontainer | `ruby:4.0.10-slim@sha256:eaecebca63205af55a09292294e4d2421c20b07ae5ee7192ae6a9c3f7aff07f5` (rebuilt by Docker on 2026-12-19) |
| Litestream build stage (digest refreshed) | `golang:1.27.5-bookworm@sha256:d545147393d9f53226bb60624f0f53a6173493c9d3eb456ec800e15b9152036e` |
| Trivy, ZAP, k6, stampede client | unchanged (table above) |

### Base image comparison (ADR 0007)

| | slim (Debian 13.8) | alpine 3.25.1 |
|---|---|---|
| Size (`docker images`, disk / content) | 574 MB / 153 MB | 455 MB / 123 MB |
| Trivy image, all severities | 0 C, 50 H, 74 M, 68 L, 19 U | 0 at every severity |
| YJIT | on | on (`RubyVM::YJIT.enabled?` true, x86_64-linux-musl) |
| Full conformance, 4 workers | not repeated (see below) | **379/379**, 496 s; API 571 MiB of 1 GiB after it |
| Stampede (300 clients, 50 seats, 5 rounds) | not repeated | 50/25/225 every round, 0 errors; p99 median 1,014 ms |
| R1 profile, 200 RPS × 3 min, 4 workers | not repeated | 200.0/s, 0 dropped, 0 errors, p50 4.3 ms, p99 25.9 ms; idle 205, peak 534 MiB |

The slim image was built, sized and scanned, then removed before the alpine build (disk rule: one
candidate image at a time, C: at 21-22 GB free). Its runtime runs were planned under the conformance
lock, but the lock stayed with other repos from 01:55 to 05:05 (E033); with the alpine image already
at 0 findings and passing everything, the slim runs were not repeated. Its 2026-12-21 figures on the
same Debian base are in the wave 2 section above.

### Native gems on musl

`Gemfile.lock` gains the `x86_64-linux-musl` platform: sqlite3 2.10.2, ffi 1.17.4, nokogiri 1.19.7,
google-protobuf 4.36.2 and prism 2.1.0 install precompiled; argon2, puma, nio4r, bootsnap, json and
the rest compile in the build stage (build-base, yaml-dev); Thruster's `x86_64-linux` gem is a static
Go binary and runs as is. The prometheus DirectFileStore is pure Ruby (the `/metrics` sum over 4
workers is exercised by the conformance run). jemalloc is preloaded as on Debian; tzdata is installed
for TZInfo (organisation time zones).

### Graceful drain on SIGTERM (`Aforo::Drain`)

`docker compose stop` on the 4-worker stack (AFORO_DRAIN_SECONDS=5, `stop_grace_period: 30s`), polling
`/readyz` and `/healthz` every 0.25 s from the host:

| From | `/readyz` | `/healthz` |
|---|---|---|
| 0 s | 200 ok | 200 |
| 0.3 s | **503 `{"status":"down","checks":{"shutdown":"draining"}}`** | 200 |
| 5.4 s | 502 from Thruster (Puma stopped) | 502 |
| 5.7 s | connection closed | — |

The container exited after 16.6 s (Puma's graceful stop, Solid Queue, Thruster). On the slim image
the same check gave the 503 from 1.5 s to 6.2 s.

### argon2 slots under a login storm (STATE.md proposal)

`python scripts/docker_bench.py --workers 4 --argon2 40 --duration 60s` (`bench/k6-argon2.js`, 40
virtual users, every request one argon2id hash): 7,910 hashes in 60 s, 0 refused (429), p50 273 ms,
p99 913 ms; container idle 197 MiB, **peak 652 MiB of 1 GiB**, CPU up to 1,295 %, no OOM
(`measurements/argon2-linux.json`). Decision: no global cap. With every slot of the 4 workers busy
the container stays 372 MiB under the limit; a cap would only add queueing. Revisit if
`WEB_CONCURRENCY` grows past 4 or `mem_limit` shrinks.

### Scans

Trivy `fs` on a copy of the tracked files (all severities, vuln/secret/misconfig): 4 misconfigurations
before (DS-0013, three DS-0026), **0 after**. bundler-audit and osv-scanner on `Gemfile.lock`: 0. ZAP on
the production-like alpine stack (authenticated, 72 imported URLs, 193 URLs): **0 High, 0 Medium,
0 Low**, WARN 0, PASS 120; 4 informational types (expected 4xx 188, authentication request, the
calendar token in the URL by contract, non-storable content). Details: docs/security-notes.md.
Final image (`aforo-l08-api:local` built from this commit's Dockerfile, 455 MB): Trivy image with
vuln, secret and misconfig scanners: **0** (after E039: gem-shipped Dockerfile templates removed).
Compose stack healthy through the image's own wget probe; `/readyz` 200.

### Final image: full conformance and stampede (gestor check, 2026-12-22 09:52-10:01)

Image `aforo-l08-api:local` (`sha256:c1d3c93efcff…`, 455 MB) rebuilt under the build lock from the
committed tree at 740b9d8, 4-worker test-mode stack, under the FIFO conformance lock (after the
07:40 reboot, E041): **379/379** (acceptance 63, security 148, webhooks 6, race 5 with 300 clients,
contract 51, newman 106; 509 s; `evidence/2026-12-22/conformance-L08.json`); API 613 MiB of 1 GiB
after it, running, no OOM, no restart. Stampede, 5 rounds: 50/25/225 in every round, 0 errors,
0 busy, 0 refused; p99 per round 1,126 / 1,115 / 1,153 / 1,277 / 1,000 ms, median 1,126 ms
(`measurements/race-cluster-alpine-final-linux.json`).

### YJIT on vs off on the final image (gestor request)

R1 profile, 200 RPS × 3 min, 4 workers, interleaved on/off/on/off under the FIFO lock (10:40-10:53),
no image build overlapping, ACPI zone 82-89 C: YJIT on p99 33.4 / 29.5 ms, peak 566 / 534 MiB; off
p99 25.4 / 24.1 ms, peak 518 / 516 MiB; all 200.0/s, 0 dropped, 0 errors. YJIT does not pay here: off by
default from now on (ADR 0006 amendment).

### Final image with YJIT off (be6cbc6, 11:28-11:36)

Image `sha256:083b70ba6c1d…` (455 MB) built under the build lock from be6cbc6 (not during a timed
run); FIFO lock taken before `compose up`; zone 88 C. Inside the container `RUBY_YJIT_ENABLE=0` (PID 1,
inherited by Puma) and `RubyVM::YJIT.enabled?` false. **Full conformance 379/379** (acceptance 63,
security 148, webhooks 6, race 5 with 300 clients, contract 51, newman 106; 446 s;
`evidence/2026-12-22/conformance-L08.json`); API 572 MiB of 1 GiB after it, no OOM, no restart.
**Stampede, 5 rounds:** 50/25/225 every round, 0 errors, 0 busy, 0 refused; p99 per round 1,025 / 813 /
830 / 1,129 / 1,143 ms, median 1,025 ms (`measurements/race-cluster-alpine-final-noyjit-linux.json`).

### D5 regression on alpine

`python scripts/docker_litestream.py` (compose + backup overlay): restore **74 ms**, every table
identical (users 214, memberships 230, events 70, bookings 620, audit 220, idempotency 200,
deliveries 210); data volume 21.5 MB, replica 1.8 MB. The probe now times the restore in Ruby (E040).

## Teardown

`docker compose -f compose.yaml -f compose.test.yaml -f compose.backup.yaml down -v`, image
`aforo-l08-api:local` and the `l08-trivy-cache` volume removed, `docker builder prune -f`; no container
or volume of the project `aforo-l08` left. Peaks seen: API container 305 MiB; WSL used about 2.5 GB of
24 GB; Windows RAM up to 92 % (other agents' stacks).
