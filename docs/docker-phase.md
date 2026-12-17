# Docker phase (odd/tasks/docker-phase.md) — started 2026-12-17, paused

Run on the development laptop (Windows 11, Docker Desktop 4.103.0, engine 29.10.2, WSL2). Figures
below were measured in this run only; anything not run says so.

**Status: blocked.** At about 13:34 the C: drive filled up and Docker's engine database was left
corrupted (bbolt panic "Page expected to be: 83, but self identifies as 0"); Docker Desktop will not
start until its data is reset, which deletes every image, container and volume on the laptop. That is
Miguel's decision (E019). Nothing of this repo was left running.

## Images (official, tag and digest)

| Use | Image |
|---|---|
| Runtime and build base | `ruby:4.0.10-slim@sha256:ccc3afdcf3fdf474e7faea6b82ee071e5744c1c045bbf126cc9ecd407f8ce0df` |
| Litestream build stage | `golang:1.27.5-bookworm@sha256:d4287285014a0f2664e06158c254c19ac707abbdc2120e66cf6a5b6b6d29ed8f` (source: benbjohnson/litestream tag v0.5.21, commit e641bf355a6d0242970f55a5cb60677f890e85a1, checked in the build) |
| Litestream release image (tried first, dropped, E018) | `litestream/litestream:0.5.21@sha256:6b1f965e3f8d6bc6b8b6664f956526b340e10b5f7ae04dc2b51c9cbce097d1a1` |
| Trivy | `aquasec/trivy:0.77.0@sha256:6c905f47039ccead7e05e9c452b9a880e02d5a410d7eb6b70fa71fd9f7f54a36` |
| ZAP (D3, not run) | `zaproxy/zap-stable:2.17.1@sha256:d0fa70b1d435b883ed66ab97f8b50a5406dc75e9fbaeef80a8884293c8f9437c` |
| k6 (D4, not run) | `grafana/k6:1.8.3@sha256:2cd9cd09e4119340a122aaf06f30cf3009c19db23b87954909fba0d3eda58e08` |

## D1 — image (partial)

- Thruster (0.1.29) on port 80 in front of Puma, which now listens on 127.0.0.1:3000 only; user 1000;
  one volume `/rails/storage`; YJIT on (`ruby 4.0.10 +YJIT` in the boot log); `BUNDLE_WITHOUT=development:test`;
  `.dockerignore` keeps vendor/bundle, .aforo-spec, reports, deploy/secrets and docs out of the context.
- Builds (`docker compose build api`): 187 s cold (591 MB), 229 s after `apt-get upgrade` (614 MB),
  164 s with Litestream built from source (size not read before Docker stopped).
- Production-like `docker compose up -d --wait` on the first build: healthy in 11.8 s (healthcheck
  interval 2 s); `/readyz` 200 through Thruster.
- Trivy `image --severity HIGH,CRITICAL`, first build: 80 High (Debian 71, Thruster binary 8, Litestream
  binary 1). Second build (upgrade, no curl or sqlite3 CLI, Thruster 0.1.29): **0 fixable in Debian**,
  48 High with no Debian fix published (util-linux family, libsqlite3-0 via liblastlog2-2, dpkg, libacl1,
  libsystemd0, libudev1, libtinfo6: all needed by essential base packages), and 1 in the Litestream
  release binary (go-jose 4.1.4). The third build swaps that binary for one built with go-jose 4.1.6;
  it was not scanned before Docker stopped.
- Trivy `fs` on the repository: not verified (the run ended with the engine failure).

## D2 — compose (files ready, not run)

`compose.yaml` (one service, one volume, `mem_limit: 768m`, healthcheck through bash `/dev/tcp`),
`compose.test.yaml` (test mode + `AFORO_TEST_BIND_ANY=true`), secrets from `python scripts/compose_secrets.py`
(git-ignored, values not printed). Behind Thruster the peer is always 127.0.0.1, so the loopback-peer
guard of test mode now uses the forwarded client from a trusted proxy (the same walk as the rate
limiter), and the container must opt in with `AFORO_TEST_BIND_ANY` (only with test mode; the Host
guard stays). `scripts/conformance.py` takes `AFORO_CONFORMANCE_TARGET` and `AFORO_CONFORMANCE_RECEIVER_URL`.

## D3, D4, D5 — not run

- D3: ZAP from the compose network against the production-like stack, Bearer of a registered user.
- D4: `bench/k6-profile.js` (200 RPS for 3 min, 5 % writes; then stepped rates for max RPS with p99 < 250 ms),
  k6 in its own container sharing the API's network namespace; YJIT on and off (`RUBY_YJIT_ENABLE=0`).
- D5: `compose.backup.yaml` + `scripts/docker_litestream.py` (restore time and row-level comparison).
  Devcontainer and the `vhs` recording not started.

## Next (after the Docker reset)

1. `python scripts/compose_secrets.py && docker compose build api`; Trivy image and fs.
2. `docker compose -f compose.yaml -f compose.test.yaml up -d --wait`, then under the conformance lock
   `AFORO_CONFORMANCE_TARGET=http://127.0.0.1:20880 AFORO_CONFORMANCE_RECEIVER_URL=http://host.docker.internal:29101 python scripts/conformance.py`.
3. ZAP, k6 profile, Litestream as above; teardown `docker compose -f compose.yaml -f compose.test.yaml -f compose.backup.yaml down -v`, `docker volume rm l08-trivy-cache`, `docker rmi aforo-l08-api:local`.
