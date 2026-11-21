# Independent reviews and their resolution

Three read-only reviewers (separate agent contexts, no access to the builder's reasoning) reviewed
commit `666e302` on 2026-11-21 (protocol §5 and §9.5): code, security, and architecture against the
sheets and the spec. None found a correctness bug in the core: one IMMEDIATE transaction per
mutation, the idempotency claim and release, refresh-token reuse, the rate limiter. Each finding
is fixed (with a test where it is testable), moved to the docker phase, or justified. After the
fixes the full conformance profile was run again on a clean tree; the evidence carries the commit.

## Code (1 high, 5 medium, 4 low)

| ID | Sev. | Finding | Resolution |
|---|---|---|---|
| C1 | high | Webhook attempts had no total deadline or body cap, and `record` did not check lease ownership (a slow receiver could cause duplicates and double counts) | **Fixed.** 8 s hard deadline inside the 30 s lease, 64 KiB response drain, the lease value is a token that `record` must still match. Tests: slow receiver, stale pump, 512 KiB body. |
| C2 | medium | A failed enqueue after the commit turned a committed write into a 500 | **Fixed.** Logged and left to the 30 s sweep. |
| C3 | medium | Zones other than Toronto and Madrid got one fixed offset in VTIMEZONE (DST lost) | **Justified for 1.0** (same rendering as the L02 twin and the oracle's seed zones; Lima has no DST). Full TZInfo transitions are a 1.1 item. **Superseded by contract 1.1.0 (#15):** the feed now writes DTSTART/DTEND in UTC with no VTIMEZONE. |
| C4 | medium | Pump jobs were never deduplicated (delayed copies piled up) | **Fixed.** At most one delayed wake-up per queue and due time in the process; duplicates that do run exit at once. Test: three wake-ups, one job. |
| C5 | medium | Event lists loaded every event of the org | **Fixed.** Filters (status, finished, venue, dates, text) and paging in SQL. Tests: `finished`, `q`, venue + status. |
| C6 | low | `drain!` is never called | **Justified.** Puma's graceful shutdown already stops accepting before it drains; the readiness branch stays for the image's orchestrator (D2). |
| C7 | low | `raw_post` read chunked bodies before the 64 KiB check | **Fixed** with S5: Puma refuses bodies above 1 MiB, and it turns chunked bodies into a content length. |
| C8 | low | Nothing purged expired idempotency records, refresh tokens or revoked families | **Fixed.** Hourly `PurgeJob` (recurring). Test. |
| C9 | low | Waitlist positions were queried for every event on a page | **Fixed.** Only for events with a waitlisted booking on the page. |
| C10 | low | The idempotency hash covers only the body | **Justified.** Spec RN-05. |

## Security (1 high, 2 medium, 9 low)

| ID | Sev. | Finding | Resolution |
|---|---|---|---|
| S1 | high | A receiver could stream a huge or endless response into the one process | **Fixed** (C1). |
| S2 | medium | argon2 slots waited without a bound (5 Puma threads) | **Fixed.** Three slots and a 5 s bounded wait that answers 429. Test. A per-account login budget is not in the contract. |
| S3 | medium | The image did not trust Thruster for X-Forwarded-For | **Fixed.** `AFORO_TRUSTED_PROXIES=127.0.0.1` in the Dockerfile. |
| S4 | low/med | Test mode checked the configured address and Host, not the TCP peer | **Fixed.** Test mode also requires a loopback peer. Test. |
| S5 | low | No server-side body cap | **Fixed.** `http_content_length_limit` 1 MiB in Puma. |
| S6 | low | ECDSA signatures are malleable (high-S) | **Documented** in SECURITY.md; tokens are never used as keys. |
| S7 | low | `Net::HTTP` honoured proxy variables, bypassing the address pin | **Fixed.** No proxy. Ports stay open: the contract allows any https URL. |
| S8 | low | OTel records full URLs when enabled | **Documented** in SECURITY.md (trusted collector only); OTel is off by default. |
| S9 | low | Keys from one SHA-256 of the operator key; no AAD | **Justified for 1.0** (≥ 32 characters, domain-separated); HKDF, AAD and key versions are a 1.1 item, as in the L02 twin. |
| S10 | low | Public `/metrics`, `/readyz`, feed without rate limit | **Documented** (edge blocks `/metrics`); the contract's limit policies do not cover them. |
| S11 | low | The seed path is allow-listed in gitleaks as a whole | **Justified.** The file is a byte-for-byte copy of the pinned spec's seed, and a spec fails if it drifts, so a new secret cannot enter it unnoticed. |
| S12 | info | Access tokens live 15 min after logout; owners can probe emails via addMember | **Accepted** (spec and oracle behaviour). **The email probe is closed by contract 2.0.0 (#3, RN-15):** addMember is a uniform invitation (`202` for any email, no account lookup). |

## Architecture and spec (3 high, 6 medium, 8 low)

| ID | Sev. | Finding | Resolution |
|---|---|---|---|
| A1 | high | The evidence named the L02 repo and no commit; the dirty check looked at `src/` | **Fixed.** `l08-ref-api-rails`, dirty check over app, lib, config, bin, db and the gem files, empty sha refused; full profile rerun. |
| A2 | high | README links to reviews and the development report that did not exist | **Fixed.** This file and `docs/development-report.md`. |
| A3 | high | The R1 benchmark profile (k6 200 RPS, cold start, RSS, max RPS) was silently missing | **Moved** to docker phase D4, with a row in the sheet coverage and a note in the manifest. |
| A4 | medium | The full profile predated later code changes | **Fixed.** Rerun at the release commit. |
| A5 | medium | "0 busy errors" counted 503s the app never sends | **Fixed.** A busy timeout is a 500 that the app now counts (`aforo_sqlite_busy_total`); the benchmark reads that counter and the 5xx count. |
| A6 | medium | Lowering capacity or disabling the waitlist can leave `waitlistTaken` above its capacity | **Follows the oracle** (only `capacity-below-taken`). Proposed spec issue for Miguel (same as L02). |
| A7 | medium | In-process limits and claims would split under Puma cluster mode | **Documented** in ADR 0002 and D4: one worker until the windows move to a shared store. |
| A8 | medium | Sheet coverage said committee "done" for every request test | **Fixed.** "deviated (walk)". |
| A9 | medium | Litestream "row for row" compared only counts | **Fixed.** A SHA-256 of every row per table. |
| A10 | low | Clean runs selected; spread purpose unclear | **Fixed.** Every round published as run, refused connects in the tables, spread described as a writes-only baseline. |
| A11 | low | Client and server share the laptop | **Documented** in ADR 0001; D4 uses k6 from its own cgroup. |
| A12 | low | References to D6 and D3 that do not exist | **Fixed.** |
| A13 | low | VCR still a dependency | **Fixed.** Removed. |
| A14 | low | ADR 0001 said the contract allows `storage-busy` | **Fixed.** The sheet allows it; the contract does not. |
| A15 | low | Enqueue failure after commit (same as C2) | **Fixed** (C2). |
| A16 | low | The drift check covered only `openapi.yaml` and passed without the pin | **Fixed.** All three files; the pin is required in CI. |
| A17 | low | `visibility: public` while the repo is private | **Fixed.** Marked as the target in `portfolio.yaml`. |
