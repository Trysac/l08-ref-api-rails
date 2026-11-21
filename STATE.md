# Aforo API Ruby on Rails — state

Last update: 2026-11-21 (v1.0.1 released on contract 1.1.0; full conformance 350/350 on 1638695 in the Linux dev container; repo private)
Phase: F6 — Released 1.0.1 (contract 1.1.0); publication and Docker phase wait on Miguel

## Waiting on Miguel
- Review ADRs 0001-0005 tagged revisable-por-miguel (since 2026-11-21; ref odd/tasks/l08-aforo-api.md T9)
- Decide when to make the repository public (since 2026-11-21; ref odd/tasks/l08-aforo-api.md T10)
- Authorize Docker for the image, compose, ZAP, the Linux bench with YJIT and Litestream in the image (since 2026-11-21; ref odd/tasks/docker-phase.md D1-D5)
- Decide whether to open the spec issue on waitlist capacity after edits (since 2026-11-21; ref docs/reviews/README.md A6)

## Blocked
none

## Next step
- None on the line: L08 closes L51 → L04 → L02 → L08. Docker phase D1-D5 when authorized.

## Blocks
| Block | Content | Status | Verify |
|---|---|---|---|
| B1 | Full Aforo contract 1.1.0 in Ruby on Rails on SQLite, green on the conformance suite | done (350/350, v1.0.1) | `python scripts/run_ci.py ci && python scripts/run_ci.py e2e` |
| DP | Docker phase (image, compose, ZAP, Linux bench, Litestream in the image) | needs-miguel | `odd/tasks/docker-phase.md` |
