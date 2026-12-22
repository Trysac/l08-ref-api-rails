"""Linux bench of the compose stack in test mode, one fresh stack per run (ADR 0006).

Usage (Git Bash, Docker Desktop, under the shared conformance lock):
  python scripts/docker_bench.py --workers 1 2 4 --rate 200 --duration 60s [--no-yjit] [--label x]
  python scripts/docker_bench.py --workers 4 --argon2 40 --duration 60s   # login storm (wave 3)

For each Puma worker count it starts `compose.yaml + compose.test.yaml` with WEB_CONCURRENCY set,
runs bench/k6-profile.js from a k6 container that shares the API's network namespace, samples
`docker stats` every 2 s for the container's peak memory and CPU, and tears the stack down.
Every run is appended to docs/measurements/k6-cluster-linux.json. Achieved RPS is the iteration
count over the scenario duration (setup requests excluded). Standard library only.
"""

from __future__ import annotations

import argparse
import datetime as dt
import json
import os
import re
import subprocess
import tempfile
import threading
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
K6 = "grafana/k6:1.8.3@sha256:2cd9cd09e4119340a122aaf06f30cf3009c19db23b87954909fba0d3eda58e08"
CONTAINER = "aforo-l08-api-1"
COMPOSE = ["docker", "compose", "-f", "compose.yaml", "-f", "compose.test.yaml"]
OUT = ROOT / "docs" / "measurements" / "k6-cluster-linux.json"
ARGON2_OUT = ROOT / "docs" / "measurements" / "argon2-linux.json"


def mib(text: str) -> float:
    value, unit = re.match(r"([\d.]+)\s*([KMG]i?B)", text).groups()
    return float(value) * {"KiB": 1 / 1024, "MiB": 1, "GiB": 1024, "KB": 1 / 1024, "MB": 1, "GB": 1024}[unit]


def sample(stop: threading.Event, peaks: dict) -> None:
    while not stop.is_set():
        out = subprocess.run(["docker", "stats", "--no-stream", "--format", "{{.MemUsage}}|{{.CPUPerc}}", CONTAINER],
                             capture_output=True, text=True, check=False).stdout.strip()
        if "|" in out:
            mem, cpu = out.split("|")
            peaks["mem"] = max(peaks.get("mem", 0.0), mib(mem.split("/")[0].strip()))
            peaks["cpu"] = max(peaks.get("cpu", 0.0), float(cpu.strip().rstrip("%") or 0))
        stop.wait(2)


def seconds(duration: str) -> int:
    n, unit = re.fullmatch(r"(\d+)([sm])", duration).groups()
    return int(n) * (60 if unit == "m" else 1)


def wait_for_ram(min_mb: int = 4000) -> None:
    """Brief addendum 17:15: no heavy step while Windows has under 4000 MB free; retry every 60 s."""
    if os.name != "nt":
        return
    probe = ["powershell", "-NoProfile", "-Command", "[int]((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory/1024)"]
    while (free := int(subprocess.run(probe, capture_output=True, text=True, check=False).stdout.strip() or 0)) < min_mb:
        print(f"free RAM {free} MB < {min_mb} MB: waiting", flush=True)
        time.sleep(60)


def run_one(workers: int, rate: int, duration: str, yjit: bool, label: str, mem_limit: str | None, argon2_vus: int = 0) -> dict:
    env = dict(os.environ, WEB_CONCURRENCY=str(workers), RUBY_YJIT_ENABLE="1" if yjit else "0")
    if mem_limit:
        env["AFORO_MEM_LIMIT"] = mem_limit
    subprocess.run([*COMPOSE, "down", "-v"], cwd=ROOT, env=env, capture_output=True, check=False)
    wait_for_ram()
    t0 = time.monotonic()
    subprocess.run([*COMPOSE, "up", "-d", "--wait", "--no-build"], cwd=ROOT, env=env, check=True)
    ready_s = round(time.monotonic() - t0, 1)
    idle = subprocess.run(["docker", "stats", "--no-stream", "--format", "{{.MemUsage}}", CONTAINER],
                          capture_output=True, text=True, check=True).stdout
    idle_mib = round(mib(idle.split("/")[0].strip()), 1)
    out_dir = Path(tempfile.mkdtemp(prefix="l08-k6-"))
    stop, peaks = threading.Event(), {}
    sampler = threading.Thread(target=sample, args=(stop, peaks), daemon=True)
    sampler.start()
    cmd = ["docker", "run", "--rm", "-i", "--memory", "1g", "--network", f"container:{CONTAINER}", "-e", f"RATE={rate}", "-e", f"DURATION={duration}",
           "-e", f"VUS={argon2_vus}", "-v", f"{out_dir}:/out", K6, "run", "--quiet", "--summary-export=/out/summary.json", "-"]
    script_name = "k6-argon2.js" if argon2_vus else "k6-profile.js"
    with open(ROOT / "bench" / script_name, "rb") as script:
        k6 = subprocess.run(cmd, stdin=script, capture_output=True, env=dict(env, MSYS_NO_PATHCONV="1"), check=False)
    stop.set()
    sampler.join()
    status = subprocess.run(["docker", "inspect", "-f", "{{.State.Status}} oom={{.State.OOMKilled}} restarts={{.RestartCount}}", CONTAINER],
                            capture_output=True, text=True, check=False).stdout.strip()
    summary_path = out_dir / "summary.json"
    if k6.returncode != 0 or not summary_path.exists():
        raise SystemExit(f"k6 failed ({k6.returncode}): {k6.stderr.decode(errors='replace')[-2000:]}")
    m = json.loads(summary_path.read_text(encoding="utf-8"))["metrics"]
    dur = m["http_req_duration"]
    write = m.get("http_req_duration{kind:write}", {})
    iterations = m["iterations"]["count"]
    if argon2_vus:
        return {
            "run": label or f"w{workers}-argon2-{argon2_vus}vus",
            "at": dt.datetime.now(dt.timezone(dt.timedelta(hours=-5))).isoformat(timespec="seconds"),
            "workers": workers, "yjit": yjit, "vus": argon2_vus, "durationS": seconds(duration),
            "logins": iterations, "hashed401": m.get("hashed_401", {}).get("count", 0), "busy429": m.get("busy_429", {}).get("count", 0),
            "p50ms": round(dur["med"], 1), "p99ms": round(dur["p(99)"], 1),
            "idleMiB": idle_mib, "peakMiB": round(peaks.get("mem", 0), 1), "peakCpuPct": round(peaks.get("cpu", 0)),
            "container": status,
        }
    return {
        "run": label or f"w{workers}-{'yjit' if yjit else 'noyjit'}-{rate}",
        "at": dt.datetime.now(dt.timezone(dt.timedelta(hours=-5))).isoformat(timespec="seconds"),
        "workers": workers, "yjit": yjit, "targetRps": rate, "durationS": seconds(duration),
        "iterations": iterations, "achievedRps": round(iterations / seconds(duration), 1),
        "dropped": m.get("dropped_iterations", {}).get("count", 0),
        "failedRate": round(m["http_req_failed"]["value"], 4),
        "p50ms": round(dur["med"], 1), "p95ms": round(dur["p(95)"], 1), "p99ms": round(dur["p(99)"], 1),
        "writeP99ms": round(write.get("p(99)", 0), 1),
        "readyS": ready_s, "idleMiB": idle_mib, "peakMiB": round(peaks.get("mem", 0), 1), "peakCpuPct": round(peaks.get("cpu", 0)),
        "container": status,
    }


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--workers", type=int, nargs="+", default=[1])
    ap.add_argument("--rate", type=int, default=200)
    ap.add_argument("--duration", default="60s")
    ap.add_argument("--no-yjit", action="store_true")
    ap.add_argument("--label", default="")
    ap.add_argument("--mem-limit", default=None)
    ap.add_argument("--keep", action="store_true", help="leave the last stack running")
    ap.add_argument("--argon2", type=int, default=0, metavar="VUS", help="login storm (bench/k6-argon2.js) instead of the R1 profile")
    args = ap.parse_args()
    out = ARGON2_OUT if args.argon2 else OUT
    data = json.loads(out.read_text(encoding="utf-8")) if out.exists() else {
        "script": f"bench/{'k6-argon2.js' if args.argon2 else 'k6-profile.js'} via scripts/docker_bench.py",
        "profile": "login storm: every request one argon2id hash (unknown email, 401)" if args.argon2 else "constant arrival rate, 95 % reads, 5 % bookings (see bench/k6-profile.js)",
        "stack": "compose.yaml + compose.test.yaml, one container: Thruster -> Puma (WEB_CONCURRENCY workers x 5 threads), Solid Queue in the Puma master; k6 1.8.3 in its own container sharing the API's network namespace",
        "runs": [],
    }
    try:
        for w in args.workers:
            run = run_one(w, args.rate, args.duration, not args.no_yjit, args.label, args.mem_limit, args.argon2)
            print(json.dumps(run), flush=True)
            data["runs"].append(run)
            out.write_text(json.dumps(data, indent=1) + "\n", encoding="utf-8")
    finally:
        if not args.keep:
            subprocess.run([*COMPOSE, "down", "-v"], cwd=ROOT, capture_output=True, check=False)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
