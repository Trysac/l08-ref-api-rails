// Wave 3: memory of the argon2 slots under a login storm (STATE.md "argon2 slots are per process").
// Every login runs one argon2id hash (m = 19 MiB), also for an unknown email (equal work), so a
// login with an unknown address and a wrong password is a pure hashing request that answers 401.
// Each request comes from its own X-Forwarded-For address (k6 shares the API container's network
// namespace, so Thruster's peer is loopback, a trusted proxy) and the per-IP login quota never bites.
// With 4 workers x 3 slots, 12 hashes run at once; VUS above that keeps every slot busy.
//   docker run --rm -i --memory 512m --network container:aforo-l08-api-1 -e VUS=40 -e DURATION=60s \
//     grafana/k6:1.8.3@sha256:... run --summary-export=/out/summary.json - < bench/k6-argon2.js
// Peak memory comes from `docker stats` on the API container while it runs (scripts/docker_bench.py --argon2).
import http from "k6/http";
import { check } from "k6";
import { Counter } from "k6/metrics";

const hashed = new Counter("hashed_401");
const busy = new Counter("busy_429");

const VUS = Number(__ENV.VUS || 40);
const DURATION = __ENV.DURATION || "60s";
const BASE = __ENV.BASE || "http://127.0.0.1:80";

export const options = {
  scenarios: { storm: { executor: "constant-vus", vus: VUS, duration: DURATION } },
  summaryTrendStats: ["med", "p(95)", "p(99)", "max"],
  thresholds: { "http_req_duration": ["p(99)>=0"] },
};

export default function () {
  const ip = `10.${(__VU >> 8) & 255}.${__VU & 255}.${__ITER % 250 + 1}`;
  const res = http.post(`${BASE}/api/v1/auth/login`,
    JSON.stringify({ email: `storm-${__VU}-${__ITER}@nobody.example`, password: "not-the-password-1" }),
    { headers: { "Content-Type": "application/json", "X-Forwarded-For": ip } });
  check(res, { "401 or 429": (r) => r.status === 401 || r.status === 429 });
  if (res.status === 401) hashed.add(1);
  if (res.status === 429) busy.add(1);
}
