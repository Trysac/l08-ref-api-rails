## What worked and what we would improve

- **Worked:** porting behaviour, not code. L02's use cases were read operation by operation and
  rewritten in Rails idiom; the suite passed 344/344 on the first full run, because every rule had
  already been settled against the oracle once.
- **Worked:** reading the framework instead of trusting the sheet's "to verify": Rails 8.1's
  SQLite adapter really does force `BEGIN IMMEDIATE`, so the twin's whole concurrency story is
  one framework default, checked in its source.
- **Worked:** tests that try to break the tools. The committee walk is paired with a test that
  proves it rejects a broken body, and a token test exposed that the jwt gem accepts
  non-canonical base64url.
- **Improve:** benchmark harnesses must count what they cannot see. The first stampede runs
  silently dropped client-side refused connects; the fix was to record them and check invariants
  over served requests.
- **Improve:** Windows changes several numbers (no fork, no YJIT, a capped listen backlog). The
  Linux run in the docker phase is what the scoreboard should compare.
