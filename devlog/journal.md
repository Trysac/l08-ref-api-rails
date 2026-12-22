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
- 17:30 Contract 1.1.0 (branch `feat/spec-1.1`, session in the portfolio manager's conversation). Ruby is
  no longer on this machine, so the gate and the API ran in a Docker dev container (`ruby:4.0.10-slim`,
  gems in a named volume) and the suite ran on the host. #7: a PATCH of an event, venue or member that
  changes nothing returns early with the current representation (no version bump, audit or webhook).
  #15: the iCal feed is UTC only, the VTIMEZONE tables and `FeedEvent#timezone` are gone. #16-#18 needed
  no change; request specs pin #16 and #18. The container exposed a stale read in every write
  transaction (E013), fixed in 1638695. Full profile 350/350 (acceptance 59, security 135, webhooks 6, race 5, contract 47, newman 98) on 1638695.
- The ci.jsonl lines of this session come from `run_ci.py ci` inside the container: the first stopped at
  the race spec (E013, before the fix); the second passed every step up to `conformance-fast`, which
  cannot run there (no uv or Hurl in the container), so the full profile ran from the host instead.
- Learned: SQLite's BEGIN IMMEDIATE only protects reads that reach the database; Rails' query cache and
  lazy BEGIN let an in-transaction read return a row from before the lock.
- 18:20 Contract 2.0.0 (branch `feat/spec-2.0`, issue #3, uniform invitations RN-15). Same setup as 1.1,
  authorized for this patch only: one Docker dev container from `ruby:4.0.10-slim`, gems in the named
  volume `l08-gems` (the 1.1 volume no longer existed), the test-mode API on 20880 and the non-test probe
  on 20881 bound to 127.0.0.1 inside the container and published through socat forwarders, and a third
  forwarder from the container's 127.0.0.1:29101 to host.docker.internal:29101 for the suite's webhook
  receiver. `addMember` now answers `202` with an `Invitation` and never reads the users table; new
  `invitations` table (migration 20261121220000); owner list and revoke, invitee list and accept; the
  `invite` limit (20 per user per 600 s) after the `user` limit. RED: 7 failing examples, then GREEN.
- The ci.jsonl `ci` line of this session comes from `run_ci.py ci` inside the container: every step passed
  (46 examples, 96.84 % lines) up to `conformance-fast`, which cannot run there (no uv or Hurl), so both
  profiles ran from the host against the container: full 379/379 (acceptance 63, security 148, webhooks 6,
  race 5, contract 51, newman 106) and fast 273/273, on f7957b0. The `e2e` line records the full run.
- Found on the way (E015): the limiter's sweep would have reset the 600-second invite window after a
  minute; each window now keeps its own length. Case 113 (any owner revokes any org token) passed with
  no change: the revoke was already org-scoped.

## 2026-12-16 (session closure, C7)
- Closure pass on a fresh clone of `main` (5ab90b4). Ruby is not installed on the main PC: the Ruby gates (rubocop, zeitwerk, brakeman, bundler-audit, RSpec) ran in a `ruby:4.0.10` container under the Docker lock (gems in a throw-away volume, removed afterwards), and the fast conformance suite ran on the host against the containerised app. First webhook layer run failed 5/6 because the receiver was on host loopback; re-run with `--receiver-host 0.0.0.0 --receiver-url http://host.docker.internal:29101`: 273/273.
- osv-scanner flagged `addressable` and `websocket-driver`; bundle update fixed them. gitleaks clean over the full history; semgrep 10 findings accepted in docs/security-notes.md.
- `portfolio.yaml` fixed to pass the hub validator. STATE.md and the checklist corrected: the repo is public. A native `make ci` run is listed under Falta.

## 2026-12-17 (docker phase, laptop)
- Docker authorized by Miguel for D1-D5. Toolchain: RubyInstaller 4.0.10 per user, gems in vendor/bundle;
  `.aforo-spec` is a git-ignored junction to the shared oracle checkout (spec/lib/core_spec.rb reads it).
- Image: base `ruby:4.0.10-slim` pinned by digest, Puma moved to 127.0.0.1:3000 behind Thruster (only
  port 80 is reachable), test gems left out (`BUNDLE_WITHOUT=development:test`), host files kept out of the
  build context (`.dockerignore`: vendor/bundle, .aforo-spec, reports, deploy/secrets...). Cold build 187 s.
- First Trivy image scan: 80 High (E018). Fixed: `apt-get upgrade` in the base stage (11 Debian fixes),
  no curl and no sqlite3 CLI in the runtime (healthcheck through bash /dev/tcp), Thruster 0.1.28 -> 0.1.29
  (Go stdlib and x/net), Litestream built from its v0.5.21 tag with go-jose 4.1.6. What is left has no
  Debian fix yet (see docs/docker-phase.md).
- Test mode in the container: behind Thruster the peer is always 127.0.0.1, which would have let any
  container-network client through the loopback-peer guard. The guard now looks at the forwarded client
  (X-Forwarded-For walked from a trusted proxy, shared with the rate limiter), and the container opts in
  explicitly with `AFORO_TEST_BIND_ANY=true` (only with test mode; specs in core_spec and api_flow_spec).
- 13:33 Docker Desktop stopped answering ("unable to start") while a Trivy fs scan ran. Cause: drive C:
  full; the engine's bbolt database is corrupted and Docker needs a data reset (Miguel). Work pushed;
  Docker work paused on the coordinator's order, state in docs/docker-phase.md (E019).
- 14:15 Root cause from the coordinator: C: hit 0 bytes free while six agents built images in parallel
  without pruning. Miguel approved wiping Docker's data; this repo's earlier images, volumes and stack
  went with it. Lesson and rule (brief addenda 14:15/14:30): `df -h /c` before each build, pull or heavy
  test (>= 20 GB free), prune own images and build cache as you go, push finished work before each build.
- 14:15 Resumed: rebuilt cold in 369 s (base images pulled again), 613 MB.
- 14:20 Trivy on the rebuilt image: 48 High, all Debian packages with no fix published (0 with
  `--ignore-unfixed`), 0 Critical; the Litestream binary built with go-jose 4.1.6 is clean. Trivy fs on
  the tracked files (vuln, secret, misconfig): 0. Full conformance against the test-mode stack,
  through Thruster, with the receiver on the host: 379/379 (E020 first: the local non-test probe
  booted too slowly on the loaded laptop).
- 14:40-15:15 D5 Litestream (restore 134 ms, all rows identical, after E021), D4 bench (k6 in the API's
  network namespace; one Puma process tops out near 75 RPS with p99 < 250 ms, 200 RPS not met; the
  first fixed run sent non-UUID Idempotency-Keys, kept as invalid), stampede and spread on Linux, ZAP
  (0 High, 0 Medium). The compose port moved to 20883 so the stack never collides with `make ci`.
- Learned: on a laptop shared with other stacks, two identical k6 runs differed up to 5x in p99; a
  YJIT comparison needs a quiet machine.
- Teardown done: stack, volumes, image, Trivy cache, build cache.

## 2026-12-21 — wave 2: Puma cluster (backlog item 6), devcontainer and vhs (item 9)

- 16:42 Started wave 2 (green light from Miguel). Read the brief, ADR 0002, the docker phase notes.
  Found: `core.hooksPath` was not set in this checkout, so the pre-push gate was not running; set it
  to the repo's own `.githooks` (what `make setup` does).
- 16:46 Unclean laptop reboot (the whole machine) while the baseline RSpec run was starting; nothing
  had been written yet. 16:55 resumed: working tree clean, no containers of this project, Docker
  Desktop back, C: 77 GB free.
- 17:00-17:45 Shared state (`lib/aforo/shared_state.rb`): memory store for one process, SQLite file for
  Puma workers (one UPSERT ... RETURNING per hit, WAL, synchronous=OFF, wiped at boot). Devcontainer
  built and verified with the Dev Containers CLI (RSpec 50/50 inside); it exposed E026. A 4-worker
  smoke test exposed E023 (`/metrics` 500), E024 (request metrics never installed) and E025.
- 17:45-18:45 Under the conformance lock: store microbench (E027 found and fixed), worker matrix,
  saturation steps, YJIT on/off. The afternoon was quieter than 2026-12-17: one process met
  200 RPS for 3 min (p99 215 ms) where it had reached 106-114 RPS; the stable difference is the
  ceiling (about 270 RPS for one process, about 600 for four). Chose 4 workers and 1 GiB (ADR 0006).
  YJIT showed no gain again, now on a calmer machine; kept on (sheet) with a proposal for Miguel.
- 18:46 First conformance run against the 4-worker stack stopped before the suite (E028: bin/aforo
  needed bundler before puma/cli; the script waited 240 s for a dead probe). Lock released for the
  other repos waiting; `vhs` recording made meanwhile (recorder in a container, Docker Desktop host
  path mount so compose's secret files resolve).
- 19:48-19:57 (lock handed over by the coordinator): full conformance against the 4-worker stack
  379/379; stampede with 4 workers exact in 5 rounds, p99 median 1,224 ms.
- Learned: on a shared laptop, compare worker counts by where throughput falls behind the target,
  not by p99; a smoke test of the cluster before the bench found three real defects in /metrics.
- 20:15-20:35 Rescan requested by the coordinator: image rebuilt from 73eee19 (with E029's bumps),
  614 MB. Trivy image: 0 Critical, 0 fixable High, 50 High without a Debian fix (48 on 12-17; two
  new Debian advisories on base packages). Trivy fs on the tracked files: 0 after E030 (the vhs
  recorder now runs as uid 1000). ZAP on the 4-worker production-like stack: 0 High, 0 Medium,
  1 Low type (CORP, 5 instances), as on 12-17. The GIF was re-recorded with the non-root recorder.

## 2026-12-22 — wave 3: every vulnerability fixed, decisions delegated by Miguel

- 01:30 Started wave 3. `App#drain!` wired to SIGTERM (`Aforo::Drain`, E038), CORP header (E037),
  specs (56/56, 97.15 % lines). bundler-audit and osv-scanner on `Gemfile.lock`: 0.
- 01:35-02:00 Slim image (refreshed digest) built and scanned: 50 High, 74 Medium, 68 Low, 19 Unknown,
  no Debian fix; one fixable Low in Ruby's default json gem (E034). First Trivy run hit the 5-minute
  timeout (E036). Disk rule of 01:55: own Trivy cache volume removed, shared cache under trivy.lock.
- 02:30-05:05 C: at 21-22 GB (build gate 25 GB) and the shared locks held by other repos (E033): the
  slim image was removed after its scan (one candidate at a time), the alpine image built at 02:50
  (0 findings at every severity), and its runtime runs waited for the conformance lock until 05:05.
- 05:05-05:20 Under the lock, alpine 4-worker stack: 379/379, stampede exact (p99 median 1,014 ms),
  drain measured (503 from 0.3 s to 5.4 s), R1 200/s p99 25.9 ms (peak 534 MiB), login storm peak
  652 MiB (no argon2 cap). Then ZAP 0/0/0, Trivy fs 4 → 0 (E035), final image with misconfig 0
  (E039), Litestream restore 74 ms on alpine (E040). Decision: alpine (ADR 0007).
- Decisions delegated by Miguel (2026-12-22): ADR 0006 accepted; YJIT kept; Debian Highs removed by
  the alpine base; no global argon2 cap; CORP `same-origin`.
- Learned: scan every severity and every scanner from the start (wave 2's High/Critical scope hid
  four fs misconfigurations); a lock loop that polls every 15 s loses to faster pollers.
- 07:15-07:40 Final-image check requested by the gestor: image rebuilt from 740b9d8 (cached layers,
  `c1d3c93efcff`, 455 MB), test stack up, waiting in the FIFO conformance queue.
- 07:40 Unclean laptop reboot (Kernel-Power 41, the whole machine; BRIEF 09:55 addendum) before the
  conformance run started; Docker back at about 09:50. Resumed: `git fsck` clean, working tree clean
  (origin/main = HEAD = 740b9d8), the dead `aforo-l08-api-1` (exit 255) removed with compose down -v;
  the image survived and is reused. Nothing was lost (wave 3 had been pushed at 07:07).
- 10:40-10:53 YJIT on/off on the final image (gestor request), R1 ×2 interleaved under the FIFO lock,
  build lock watched (no overlap), zone 82-89 C: p99 on 33.4/29.5 ms, off 25.4/24.1 ms; peak on
  566/534 MiB, off 518/516 MiB. Decision amended: YJIT off by default (ADR 0006 amendment).
- 11:23-11:36 Final image rebuilt from be6cbc6 (YJIT off by default), FIFO lock before compose up:
  YJIT confirmed off in the container; 379/379 and the stampede exact in 5 rounds (p99 median
  1,025 ms). measure_race.py no longer claims YJIT for every Docker run.

## 2026-12-22 · `make ci` on Ubuntu 24.04

- Clean clone of 4984eb3 (WSL2, Ruby 4.0.10): `make setup && make ci` green, 329 tests, 0 failed, 0 skipped.
- Fixed: `.githooks/pre-push` was mode 100644 (committed from Windows), so git ignored the gate on Linux.
