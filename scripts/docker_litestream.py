"""Litestream in the image, measured on Linux (docker phase D5; docs/docker-phase.md).

Needs the stack with Litestream in test mode:
  docker compose -f compose.yaml -f compose.test.yaml -f compose.backup.yaml up -d --wait
Writes real traffic through the published port (10 events, 200 test members, 200 bookings), stops
the service (Litestream makes its last sync after the server exits), then, in a one-off container
of the same image with the same two volumes, compares every table of the original database with
a fresh `litestream restore` (row counts and a SHA-256 of the rows in rowid order) and times the
restore. Writes docs/measurements/litestream-linux.json. Standard library only.
"""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
import time
import urllib.error
import urllib.request
import uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BASE = os.environ.get("AFORO_BASE", "http://127.0.0.1:20883")
ORG = "a35371ea-7ea7-5fdc-8683-300fcba5912f"
HALL = "5c5980fc-f034-5033-8192-55b686085fc5"
TABLES = ["users", "memberships", "events", "bookings", "audit_entries", "idempotency_records", "webhook_deliveries"]
COMPOSE = ["docker", "compose", "-f", "compose.yaml", "-f", "compose.test.yaml", "-f", "compose.backup.yaml"]

# Runs inside the image (POSIX sh, litestream and the sqlite3 gem; the image has no sqlite3 CLI) and
# prints one JSON object.
DIGEST = (
    'require "bundler/setup"; require "sqlite3"; require "digest"; require "json"; '
    'db = SQLite3::Database.new(ARGV[0], readonly: true); '
    'puts JSON.generate(ARGV[1].split(",").to_h { |t| [ t, [ db.get_first_value("SELECT COUNT(*) FROM #{t}"), '
    'Digest::SHA256.hexdigest(db.execute("SELECT * FROM #{t} ORDER BY rowid").inspect)[0, 16] ] ] })'
)
PROBE = f"""
set -e
cd /rails
DB=/rails/storage/aforo.sqlite3
OUT=/tmp/restored.sqlite3
# Timed in Ruby: BusyBox date (alpine image, ADR 0007) has no %N.
ms=$(ruby -e 't = Process.clock_gettime(Process::CLOCK_MONOTONIC); ok = system("litestream", "restore", "-config", "/rails/deploy/litestream.yml", "-o", ARGV[0], ARGV[1], out: "/tmp/restore.log", err: [:child, :out]); exit 3 unless ok; print(((Process.clock_gettime(Process::CLOCK_MONOTONIC) - t) * 1000).round)' "$OUT" "$DB") || {{ cat /tmp/restore.log >&2; exit 3; }}
orig=$(ruby -e '{DIGEST}' "$DB" {",".join(TABLES)})
rest=$(ruby -e '{DIGEST}' "$OUT" {",".join(TABLES)})
printf '{{"restoreMs":%d,"original":%s,"restored":%s,"dataFilesKB":%d,"replicaKB":%d}}\n' \
  "$ms" "$orig" "$rest" "$(du -sk /rails/storage | cut -f1)" "$(du -sk /rails/backup | cut -f1)"
"""


def call(method: str, path: str, token: str | None = None, body: object | None = None, key: bool = False) -> tuple[int, dict]:
    req = urllib.request.Request(BASE + path, data=json.dumps(body).encode() if body is not None else None, method=method)
    req.add_header("Content-Type", "application/json")
    if token:
        req.add_header("Authorization", f"Bearer {token}")
    if key:
        req.add_header("Idempotency-Key", str(uuid.uuid4()))
    try:
        with urllib.request.urlopen(req, timeout=60) as r:  # noqa: S310
            raw = r.read().decode()
            return r.status, json.loads(raw) if raw.startswith("{") else {}
    except urllib.error.HTTPError as e:
        return e.code, {}


def main() -> int:
    docker = shutil.which("docker") or "docker"
    compose = [docker, *COMPOSE[1:]]
    owner = call("POST", "/api/v1/auth/login", body={"email": "ava@aforo.example", "password": "Aforo-Demo-2027!"})[1]["accessToken"]
    events = []
    for i in range(10):
        ev = call("POST", f"/api/v1/orgs/{ORG}/events", owner, {"venueId": HALL, "title": f"Backup {i}", "start": "2027-03-25T14:00:00Z",
                                                              "end": "2027-03-25T16:00:00Z", "capacity": 30, "waitlistEnabled": True})[1]
        call("POST", f"/api/v1/orgs/{ORG}/events/{ev['id']}/publish", owner)
        events.append(ev["id"])
    users = call("POST", "/__test__/users", body={"orgId": ORG, "count": 200, "emailPrefix": f"backup{uuid.uuid4().hex[:6]}"})[1]["users"]
    booked = sum(1 for i, u in enumerate(users)
                 if call("POST", f"/api/v1/orgs/{ORG}/events/{events[i % 10]}/bookings", u["accessToken"], {"seats": 1}, key=True)[0] == 201)
    time.sleep(2)
    subprocess.run([*compose, "stop", "api"], cwd=ROOT, check=True, capture_output=True)
    probe = subprocess.run([*compose, "run", "--rm", "--no-deps", "--entrypoint", "sh", "api", "-c", PROBE],
                           cwd=ROOT, capture_output=True, text=True, check=False)
    if probe.returncode != 0:
        print(probe.stdout[-2000:], probe.stderr[-2000:], file=sys.stderr)
        return 1
    data = json.loads(probe.stdout.strip().splitlines()[-1])
    result = {
        "litestream": "0.5.21 (in the image)",
        "platform": "Linux container (Docker Desktop, WSL2), Ruby 4.0.10 with YJIT",
        "replica": "file replica on its own volume (aforo-backup), no cloud",
        "bookingsWritten": booked,
        "restoreMs": data["restoreMs"],
        "restoredMatches": data["original"] == data["restored"],
        "comparison": "row counts and a SHA-256 of every row in rowid order, per table",
        "rows": {t: int(v[0]) for t, v in data["original"].items()},
        "dataVolumeMB": round(data["dataFilesKB"] / 1024, 2),
        "replicaMB": round(data["replicaKB"] / 1024, 2),
        "note": "the data set is the seed plus 10 events and 200 bookings; the service was stopped before the restore",
    }
    target = ROOT / "docs" / "measurements" / "litestream-linux.json"
    target.write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(result, indent=2))
    return 0 if result["restoredMatches"] and booked == 200 else 1


if __name__ == "__main__":
    sys.exit(main())
