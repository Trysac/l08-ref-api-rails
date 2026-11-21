# Security policy

## Reporting a vulnerability

Please report vulnerabilities privately through GitHub's "Report a vulnerability" (Security tab of
https://github.com/Trysac/l08-ref-api-rails). Do not open a public issue. You should receive an
answer within 7 days.

## Supported versions

Only the latest release receives fixes.

## Controls in this repository

- Authentication: ES256 access tokens (15 min, `kid` pinned, algorithm explicit on decode,
  `jwk`/`jku`/`x5u`/`x5c`/`crit` headers rejected, canonical base64url only), refresh tokens stored
  as SHA-256 and rotated with family revocation on reuse, argon2id passwords (m = 19 MiB, t = 2,
  p = 1, at most three hashes at once with a bounded wait that answers 429) with equal work for
  unknown emails. ECDSA signatures are malleable by nature (a second valid `s` exists); tokens are
  never used as cache, deny-list or log keys, so this has no effect here.
- Tenancy: resources of another organization answer 404, never 403 (RN-11).
- SQL only through Active Record (parameterized); `CHECK` constraints and a partial unique index
  back the booking rules. Brakeman runs in `ci` and fails on any warning.
- Webhooks: secrets sealed with AES-256-GCM at rest (`AFORO_WEBHOOK_SECRET_KEY`), HMAC-SHA256
  signatures, SSRF guard at creation and before every attempt (https only, every resolved address
  globally routable, the connection pinned to the checked address and never sent through a proxy),
  no redirects, an 8 s deadline and a 64 KiB response cap per attempt; URLs are logged without
  their query string. With OpenTelemetry enabled the HTTP instrumentation records full URLs, query
  strings included: point it only at a trusted collector.
- Request limits: 64 KiB bodies (a 413 problem from the app; Puma refuses anything above 1 MiB
  before it reaches the disk), fixed-window rate limits per IP (login, register, refresh; IPv6
  per /64) and per user; `X-Forwarded-For` only from `AFORO_TRUSTED_PROXIES`.
- Test mode (`/__test__/*`, fixed clock, seed) is off by default, refuses a non-loopback address,
  serves loopback Host names and loopback peers only, and answers 404 when off; the suite proves it with a non-test
  instance on every run. Outside test mode the process refuses to start without a 32+ character
  webhook key and a JWT key file (`ruby bin/aforo keygen > jwt.pem`).
- Every route's authentication is checked against the contract in CI (`bin/aforo policies`, u709).
- Secrets never live in the repository; gitleaks runs in `ci` and in the pre-push hook (the
  shipped seed's synthetic secrets are allow-listed). bundler-audit runs in `ci`.
- `/metrics`, `/healthz`, `/readyz` and the OpenAPI document are public like in every twin; block
  `/metrics` at the edge in production. The image trusts Thruster (`AFORO_TRUSTED_PROXIES=127.0.0.1`)
  so per-IP limits see the real client.
- Local servers bind to `127.0.0.1`; TLS ends at Thruster or a proxy (`force_ssl` is off for the
  local demo, as the sheet allows).
