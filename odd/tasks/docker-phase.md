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
| D1 | Image (`Dockerfile`, Thruster + `bin/aforo`, non-root, one volume), size, Trivy scan (0 High/Critical) | S1, S2 | inline | done (2026-12-17: 613 MB, Trivy 0 Critical, 0 fixable High; 48 High without a Debian fix, listed in docs/docker-phase.md) | |
| D2 | `compose.yaml` with one service; full conformance against it. Test mode refuses non-loopback addresses by design, so the container needs an explicit opt-in for an isolated network (for example `AFORO_TEST_BIND_ANY=true`, honoured only together with test mode) | S1, S2 | inline | done (2026-12-17: full conformance 379/379 against the compose stack) | |
| D3 | OWASP ZAP API scan against the compose stack (0 High) | S1 | inline | done (2026-12-17: ZAP 0 High, 0 Medium, 1 Low type) | |
| D4 | Linux bench with YJIT: the R1 fixed profile with k6 from its own cgroup (200 RPS for 3 min, 5 % writes; cold start, RSS, max RPS with p99 < 250 ms, scc), the stampede and the spread baseline (no Windows backlog cap). Puma cluster mode only after the rate-limit windows move to a shared store (ADR 0002) | S1, S2 | inline | done (2026-12-17: max about 75 RPS with p99 < 250 ms; the 200 RPS fixed profile is not met by one Puma process: 106-114 RPS, 0 errors; stampede and spread on Linux green; YJIT gain not measurable on the shared laptop; scc and YJIT-off fixed run not run) | |
| D5 | Litestream in the image against a volume, restore time on Linux; devcontainer; `vhs` recording of a one-service `docker compose up` | S1, S2 | inline | done for Litestream (2026-12-17: restore 134 ms, all rows identical); devcontainer and vhs recording not done (todo) | |
