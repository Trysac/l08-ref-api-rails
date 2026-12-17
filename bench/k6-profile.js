// Docker phase D4: the R1 fixed profile (docs/docker-phase.md). Constant arrival rate, 95 % reads
// and 5 % writes (a booking with its own Idempotency-Key), against the test-mode stack.
// k6 runs in its own container (its own cgroup) and shares the API container's network namespace,
// so it reaches Thruster on 127.0.0.1:80 as a loopback client:
//   docker run --rm -i --network container:aforo-l08-api-1 -e RATE=200 -e DURATION=3m \
//     grafana/k6:1.8.3@sha256:... run --summary-export=/dev/stdout - < bench/k6-profile.js
// setup() resets to the seed and makes 900 members (3 x 300, /__test__/users) and 40 published
// events of 2,000 seats, so the per-user quota (120/min) never bites at these rates. A write picks
// a random (member, event) pair with a UUID Idempotency-Key (the contract requires one): 201 is a
// new booking, 409 the rare repeat of a pair.
import http from "k6/http";
import { check } from "k6";

const RATE = Number(__ENV.RATE || 200);
const DURATION = __ENV.DURATION || "3m";
const BASE = __ENV.BASE || "http://127.0.0.1:80";
const ORG = "a35371ea-7ea7-5fdc-8683-300fcba5912f";
const HALL = "5c5980fc-f034-5033-8192-55b686085fc5";
const JSON_HEADERS = { "Content-Type": "application/json" };

export const options = {
  setupTimeout: "300s",
  scenarios: {
    profile: { executor: "constant-arrival-rate", rate: RATE, timeUnit: "1s", duration: DURATION,
               preAllocatedVUs: 100, maxVUs: 600 },
  },
  summaryTrendStats: ["med", "p(95)", "p(99)", "max"],
  thresholds: { "http_req_duration{kind:read}": ["p(99)>=0"], "http_req_duration{kind:write}": ["p(99)>=0"] },
};

function post(path, body, token) {
  const headers = { ...JSON_HEADERS };
  if (token) headers.Authorization = `Bearer ${token}`;
  return http.post(`${BASE}${path}`, body === undefined ? null : JSON.stringify(body), { headers });
}

export function setup() {
  if (post("/__test__/reset").status !== 204) throw new Error("reset failed");
  const owners = post("/__test__/users", { orgId: ORG, count: 20, emailPrefix: "bench-owner", role: "owner" }).json("users");
  const events = [];
  for (let i = 0; i < 40; i++) {
    const owner = owners[i % owners.length].accessToken;
    const ev = post(`/api/v1/orgs/${ORG}/events`, { venueId: HALL, title: `Bench ${i}`, start: "2027-03-25T14:00:00Z",
      end: "2027-03-25T16:00:00Z", capacity: 2000, waitlistEnabled: false }, owner);
    if (ev.status !== 201) throw new Error(`event ${ev.status} ${ev.body}`);
    const id = ev.json("id");
    if (post(`/api/v1/orgs/${ORG}/events/${id}/publish`, undefined, owner).status !== 200) throw new Error("publish");
    events.push(id);
  }
  let members = [];
  for (let b = 0; b < 3; b++) {
    const r = post("/__test__/users", { orgId: ORG, count: 300, emailPrefix: `bench-m${b}` });
    if (r.status !== 201) throw new Error(`users ${r.status}`);
    members = members.concat(r.json("users").map((u) => u.accessToken));
  }
  return { members, events };
}

const pick = (xs) => xs[Math.floor(Math.random() * xs.length)];

export default function (data) {
  const token = pick(data.members);
  const auth = { Authorization: `Bearer ${token}` };
  const event = pick(data.events);
  const roll = Math.random();
  if (roll < 0.05) {
    const r = http.post(`${BASE}/api/v1/orgs/${ORG}/events/${event}/bookings`, JSON.stringify({ seats: 1 }), {
      headers: { ...auth, ...JSON_HEADERS, "Idempotency-Key": crypto.randomUUID() },
      tags: { kind: "write" }, responseCallback: http.expectedStatuses(201, 409),
    });
    check(r, { "write 201/409": (x) => x.status === 201 || x.status === 409 });
    return;
  }
  // Reads: the events list, one event, its availability and the member's own bookings.
  const paths = [`/api/v1/orgs/${ORG}/events`, `/api/v1/orgs/${ORG}/events/${event}`,
                 `/api/v1/orgs/${ORG}/events/${event}/availability`, `/api/v1/orgs/${ORG}/me/bookings`];
  const r = http.get(`${BASE}${paths[Math.floor(roll * 100) % paths.length]}`, { headers: auth, tags: { kind: "read" } });
  check(r, { "read 200": (x) => x.status === 200 });
}
