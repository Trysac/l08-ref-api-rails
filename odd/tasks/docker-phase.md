# Docker phase

Objective: Run every check that needs containers once Miguel authorizes Docker for this repo.
Branch: `main`
Delivery: direct merge to main after local `make ci`
Runner: `docker compose up -d --wait && make conformance`

## Specs
- S1 Protocol §3.0.5: every task that needs Docker is listed here as `needs-miguel` with the RAM estimate.
- S2 Sheet L08 §9, §10, §11: Rails 8 generated Dockerfile with Thruster, one container and one volume, YJIT, compose and devcontainer, the `vhs` recording of `docker compose up`.

## Tasks
| ID | Task | Specs | Route | Status | Commit |
|---|---|---|---|---|---|
| D1 | Image (`Dockerfile`, Thruster + `bin/aforo`, non-root, one volume), size, Trivy scan (0 High/Critical) | S1, S2 | inline | blocked (needs-miguel: Docker data reset after disk-full engine DB corruption, E019). Image built (Thruster, Puma on loopback, non-root, one volume, base pinned by digest); Trivy on the second build: 0 fixable High/Critical in Debian, 48 High with no Debian fix yet, 1 in the Litestream release binary, now built from source with go-jose 4.1.6 (third build not scanned). See docs/docker-phase.md | |
| D2 | `compose.yaml` with one service; full conformance against it. Test mode refuses non-loopback addresses by design, so the container needs an explicit opt-in for an isolated network (for example `AFORO_TEST_BIND_ANY=true`, honoured only together with test mode) | S1, S2 | inline | blocked (needs-miguel: Docker reset, E019). compose.yaml, compose.test.yaml, AFORO_TEST_BIND_ANY with specs, AFORO_CONFORMANCE_TARGET/RECEIVER_URL done; conformance against the stack not run | |
| D3 | OWASP ZAP API scan against the compose stack (0 High) | S1 | inline | blocked (needs-miguel: Docker reset, E019); not run | |
| D4 | Linux bench with YJIT: the R1 fixed profile with k6 from its own cgroup (200 RPS for 3 min, 5 % writes; cold start, RSS, max RPS with p99 < 250 ms, scc), the stampede and the spread baseline (no Windows backlog cap). Puma cluster mode only after the rate-limit windows move to a shared store (ADR 0002) | S1, S2 | inline | blocked (needs-miguel: Docker reset, E019); bench/k6-profile.js written, not run | |
| D5 | Litestream in the image against a volume, restore time on Linux; devcontainer; `vhs` recording of a one-service `docker compose up` | S1, S2 | inline | blocked (needs-miguel: Docker reset, E019); Litestream in the image (deploy/litestream.yml, entrypoint, compose.backup.yaml, scripts/docker_litestream.py) written, not run; devcontainer and vhs not started | |
