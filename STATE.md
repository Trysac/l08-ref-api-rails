# Aforo API Ruby on Rails — state

Last update: 2026-11-21 (conformance 344/344; reviews running; repo private)
Phase: F5 — Reviews and release 1.0.0; publication and Docker phase wait on Miguel

## Waiting on Miguel
- Review ADRs 0001-0005 tagged revisable-por-miguel (since 2026-11-21; ref odd/tasks/l08-aforo-api.md T9)
- Decide when to make the repository public (since 2026-11-21; ref odd/tasks/l08-aforo-api.md T10)
- Authorize Docker for the image, compose, ZAP, the Linux bench with YJIT and Litestream in the image (since 2026-11-21; ref odd/tasks/docker-phase.md D1-D5)

## Blocked
none

## Next step
- Resolve the independent reviews, rerun the full profile, release 1.0.0 (T8). Then stop: L08 closes the line.

## Blocks
| Block | Content | Status | Verify |
|---|---|---|---|
| B1 | Full Aforo contract 1.0.0 in Ruby on Rails on SQLite, green on the conformance suite | in-progress (344/344, release pending) | `python scripts/run_ci.py ci && python scripts/run_ci.py e2e` |
| DP | Docker phase (image, compose, ZAP, Linux bench, Litestream in the image) | needs-miguel | `odd/tasks/docker-phase.md` |
