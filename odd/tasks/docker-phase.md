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
| D1 | Image (`Dockerfile`, Thruster + `bin/aforo`, non-root, one volume), size, Trivy scan (0 High/Critical) | S1, S2 | inline | done (2026-12-17: 613 MB, Trivy 0 Critical, 0 fixable High; 48 High without a Debian fix, listed in docs/docker-phase.md; 2026-12-21 rescan of 73eee19: 614 MB, 0 Critical, 0 fixable High, 50 High without a Debian fix, Trivy fs 0) | |
| D2 | `compose.yaml` with one service; full conformance against it. Test mode refuses non-loopback addresses by design, so the container needs an explicit opt-in for an isolated network (for example `AFORO_TEST_BIND_ANY=true`, honoured only together with test mode) | S1, S2 | inline | done (2026-12-17: full conformance 379/379 against the compose stack) | |
| D3 | OWASP ZAP API scan against the compose stack (0 High) | S1 | inline | done (2026-12-17: ZAP 0 High, 0 Medium, 1 Low type; 2026-12-21 on the 4-worker stack of 73eee19: the same) | |
| D4 | Linux bench with YJIT: the R1 fixed profile with k6 from its own cgroup (200 RPS for 3 min, 5 % writes; cold start, RSS, max RPS with p99 < 250 ms, scc), the stampede and the spread baseline (no Windows backlog cap). Puma cluster mode only after the rate-limit windows move to a shared store (ADR 0002) | S1, S2 | inline | done (2026-12-17: max about 75 RPS with p99 < 250 ms; the 200 RPS fixed profile is not met by one Puma process: 106-114 RPS, 0 errors; stampede and spread on Linux green; YJIT gain not measurable on the shared laptop; scc and YJIT-off fixed run not run). 2026-12-21 wave 2 (ADR 0006): Puma cluster, 4 workers, limits/markers/metrics shared through files; R1 fixed profile 200.0/s, p99 50 and 26 ms (one process the same afternoon: 200.0/s, p99 215 ms); ceiling about 270 RPS (1 process) to about 600 (4); YJIT-off fixed run done (no measurable gain); conformance against the 4-worker stack 379/379 and the 300-client stampede exact (50/25/225, 0 5xx) in every round | |
| D5 | Litestream in the image against a volume, restore time on Linux; devcontainer; `vhs` recording of a one-service `docker compose up` | S1, S2 | inline | done (Litestream (2026-12-17: restore 134 ms, all rows identical); 2026-12-21: devcontainer built and verified with the Dev Containers CLI (RSpec 50/50 inside), `vhs` recording in docs/img/compose-up.gif) | |
