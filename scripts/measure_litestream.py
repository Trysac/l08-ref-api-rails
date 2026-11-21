"""Litestream backup and restore, measured (sheet sections 2 and 11): no cloud, a local directory.

Starts the app in test mode on its own SQLite file, runs `litestream replicate` against it with a
local file replica, writes real traffic (test users and bookings through the API), stops the
app, lets Litestream finish its last sync, then times `litestream restore` into a new file and
checks that the restored database has the same rows as the original. Also records the size of the
data files (the "volume") and of the replica. Writes docs/measurements/litestream.json.
Standard library only; Litestream is the per-user binary in ~/.toolchains/litestream-*.
"""

from __future__ import annotations

import hashlib
import json
import shutil
import sqlite3
import subprocess
import sys
import time
import urllib.error
import urllib.request
import uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))
from tools import env as tool_env, find  # noqa: E402

PORT = 20892
BASE = f"http://127.0.0.1:{PORT}"
ORG = "a35371ea-7ea7-5fdc-8683-300fcba5912f"
HALL = "5c5980fc-f034-5033-8192-55b686085fc5"
TABLES = ["users", "memberships", "events", "bookings", "audit_entries", "idempotency_records", "webhook_deliveries"]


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


def litestream() -> str:
    found = sorted((Path.home() / ".toolchains").glob("litestream-*/litestream.exe")) or sorted((Path.home() / ".toolchains").glob("litestream-*/litestream"))
    if not found:
        raise SystemExit("litestream not found in ~/.toolchains/litestream-*")
    return str(found[-1])


def counts(db: Path) -> dict[str, int]:
    with sqlite3.connect(db) as c:
        return {t: c.execute(f"SELECT COUNT(*) FROM {t}").fetchone()[0] for t in TABLES}  # noqa: S608 (fixed names)


def checksums(db: Path) -> dict[str, str]:
    """SHA-256 of every row of each table in rowid order: contents, not just counts (review A9)."""
    out = {}
    with sqlite3.connect(db) as c:
        for t in TABLES:
            h = hashlib.sha256()
            for row in c.execute(f"SELECT * FROM {t} ORDER BY rowid"):  # noqa: S608 (fixed names)
                h.update(repr(row).encode())
            out[t] = h.hexdigest()[:16]
    return out


def size_mb(paths: list[Path]) -> float:
    total = 0
    for p in paths:
        if p.is_dir():
            total += sum(f.stat().st_size for f in p.rglob("*") if f.is_file())
        elif p.exists():
            total += p.stat().st_size
    return round(total / 1e6, 2)


def main() -> int:
    work = ROOT / "reports" / "litestream"
    shutil.rmtree(work, ignore_errors=True)
    work.mkdir(parents=True)
    db = work / "aforo.sqlite3"
    replica = work / "replica"
    restored = work / "restored.sqlite3"
    # A config file with a file replica path: on Windows, file:// URLs double the drive letter.
    config = work / "litestream.yml"
    config.write_text("\n".join(["dbs:", f"  - path: {db.as_posix()}", "    replicas:", "      - type: file",
                                 f"        path: {replica.as_posix()}", ""]), encoding="utf-8")
    env = {**tool_env(), "AFORO_TEST_MODE": "true", "AFORO_ADDR": "127.0.0.1", "AFORO_PORT": str(PORT),
           "AFORO_DB_URL": str(db), "AFORO_CLOCK_FIXED": "2027-03-01T12:00:00Z", "RAILS_LOG_LEVEL": "error"}
    app = subprocess.Popen([find("ruby") or "ruby", str(ROOT / "bin" / "aforo")], cwd=ROOT, env=env,
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    ls = None
    try:
        for _ in range(240):
            try:
                if call("GET", "/readyz")[0] == 200:
                    break
            except OSError:
                pass
            time.sleep(0.25)
        ls = subprocess.Popen([litestream(), "replicate", "-config", str(config)], cwd=work,
                              stdout=(work / "litestream.log").open("w"), stderr=subprocess.STDOUT)
        time.sleep(3)  # first snapshot
        owner = call("POST", "/api/v1/auth/login", body={"email": "ava@aforo.example", "password": "Aforo-Demo-2027!"})[1]["accessToken"]
        events = []
        for i in range(10):
            ev = call("POST", f"/api/v1/orgs/{ORG}/events", owner, {"venueId": HALL, "title": f"Backup {i}", "start": "2027-03-25T14:00:00Z",
                                                                  "end": "2027-03-25T16:00:00Z", "capacity": 30, "waitlistEnabled": True})[1]
            call("POST", f"/api/v1/orgs/{ORG}/events/{ev['id']}/publish", owner)
            events.append(ev["id"])
        users = call("POST", "/__test__/users", body={"orgId": ORG, "count": 200, "emailPrefix": "backup"})[1]["users"]
        booked = sum(1 for i, u in enumerate(users)
                     if call("POST", f"/api/v1/orgs/{ORG}/events/{events[i % 10]}/bookings", u["accessToken"], {"seats": 1}, key=True)[0] == 201)
    finally:
        app.terminate()
        app.wait(timeout=30)
    time.sleep(5)  # Litestream's last sync after the final writes and the checkpoint
    if ls:
        ls.terminate()
        ls.wait(timeout=30)
    original = counts(db)
    t0 = time.perf_counter()
    rc = subprocess.run([litestream(), "restore", "-config", str(config), "-o", str(restored), str(db)], cwd=work,
                        capture_output=True, text=True, check=False)
    restore_ms = round((time.perf_counter() - t0) * 1000)
    restored_counts = counts(restored) if rc.returncode == 0 and restored.exists() else {}
    same_rows = rc.returncode == 0 and restored.exists() and checksums(restored) == checksums(db)
    result = {
        "litestream": Path(litestream()).parent.name,
        "replica": "local directory (type: file), no cloud",
        "bookingsWritten": booked,
        "restoreMs": restore_ms,
        "restoreExit": rc.returncode,
        "restoredMatches": restored_counts == original and same_rows,
        "comparison": "row counts and a SHA-256 of every row, per table",
        "rows": original,
        "dataFilesMB": size_mb([db, Path(f"{db}-wal"), Path(str(db).replace(".sqlite3", "-queue.sqlite3"))]),
        "replicaMB": size_mb([replica]),
        "note": "restore time on this laptop (NVMe, Windows 11); the data set is the seed plus 10 events and 200 bookings",
    }
    if rc.returncode != 0:
        result["restoreError"] = (rc.stdout + rc.stderr)[-500:]
    target = ROOT / "docs" / "measurements" / "litestream.json"
    target.write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(result, indent=2))
    return 0 if result["restoredMatches"] else 1


if __name__ == "__main__":
    sys.exit(main())
