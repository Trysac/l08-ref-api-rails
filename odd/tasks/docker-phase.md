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
| W3-1 | Wave 3: remove the 50 Debian Highs without a fix by moving to a smaller official base; measure both bases (Trivy, size, conformance, stampede, R1, memory); ADR | S1 | inline | done (2026-12-22, ADR 0007: `ruby:4.0.10-alpine3.25`, Trivy 0 at every severity (slim 0 C / 50 H / 74 M / 68 L / 19 U), 455 vs 574 MB, alpine 379/379, stampede exact, R1 200/s p99 25.9 ms, peak 534 MiB; slim runtime runs not repeated, E033) | |
| W3-2 | Wave 3: full vulnerability sweep (bundler-audit, osv-scanner, Trivy fs on tracked files, Trivy image, all severities); fix all with a fix; list unfixable Medium/Low in docs/security-notes.md | S1 | inline | done (2026-12-22: lockfile 0, fs 4 → 0 (E035), image 0, json default gem removed (E034); residue: none) | |
| W3-3 | Wave 3: accept ADR 0006; YJIT kept only if it pays (decisions delegated by Miguel) | S2 | inline | done (2026-12-22: ADR 0006 accepted; YJIT on/off on the final image, R1 ×2 interleaved: p99 29.5-33.4 vs 24.1-25.4 ms, peak +33 MiB: YJIT off by default, ADR 0006 amendment) | |
| W3-7 | Wave 3: full conformance and stampede on the final image built from the committed Dockerfile (gestor check) | S1 | inline | done (2026-12-22: YJIT on 379/379, stampede 50/25/225 ×5, p99 median 1,126 ms; again on be6cbc6 with YJIT off: 379/379, stampede exact ×5, p99 median 1,025 ms) | |
| W3-4 | Wave 3: wire `App#drain!` to SIGTERM so `/readyz` reports draining; test | S1 | inline | done (2026-12-22: `Aforo::Drain`, specs, measured on the 4-worker stack: 503 draining from 0.3 s to 5.4 s, E038) | |
| W3-5 | Wave 3: argon2 slots per process: cap globally only if a measurement shows a memory risk | S1 | inline | done (2026-12-22: login storm, 40 users, 4 workers: peak 652 MiB of 1 GiB, no cap) | |
| W3-6 | Wave 3: ZAP 90004 (Cross-Origin-Resource-Policy): add the header if safe, rerun ZAP | S1 | inline | done (2026-12-22: `same-origin` on every response; ZAP 0 High, 0 Medium, 0 Low, E037) | |
