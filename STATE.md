# Aforo API Ruby on Rails — state

Last update: 2026-11-21 (v1.1.0 released on contract 2.0.0; full conformance 379/379 on f7957b0 in the Linux dev container; repo private)
Phase: F6 — Released 1.1.0 (contract 2.0.0); publication and Docker phase wait on Miguel

## Waiting on Miguel
- Public preparation: choose licence (MIT kept or Apache-2.0), choose history rewrite or publish without history, then decision 4 to make the repo public (since 2026-12-01; ref odd/tasks/public-prep.md P4-P6)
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
| B1 | Full Aforo contract 2.0.0 in Ruby on Rails on SQLite, green on the conformance suite | done (379/379, v1.1.0) | `python scripts/run_ci.py ci && python scripts/run_ci.py e2e` |
| DP | Docker phase (image, compose, ZAP, Linux bench, Litestream in the image) | needs-miguel | `odd/tasks/docker-phase.md` |
