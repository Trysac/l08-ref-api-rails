"""Write random secrets for the compose stack into deploy/secrets/ (git-ignored); prints no value.

webhook_key: 48 random URL-safe characters; jwt.pem: a new P-256 key from `bin/aforo keygen`
(the per-user Ruby). Existing files are kept unless --force.

Usage: python scripts/compose_secrets.py [--force]
"""

from __future__ import annotations

import argparse
import secrets
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))
from tools import env as tool_env, find  # noqa: E402

OUT = ROOT / "deploy" / "secrets"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--force", action="store_true")
    args = parser.parse_args()
    OUT.mkdir(parents=True, exist_ok=True)
    webhook = OUT / "webhook_key"
    if args.force or not webhook.exists():
        webhook.write_bytes(secrets.token_urlsafe(36).encode())
    jwt = OUT / "jwt.pem"
    if args.force or not jwt.exists():
        pem = subprocess.run([find("ruby") or "ruby", str(ROOT / "bin" / "aforo"), "keygen"], cwd=ROOT, check=True,
                             capture_output=True, env=tool_env()).stdout
        jwt.write_bytes(pem)
    print(f"secrets in {OUT.relative_to(ROOT).as_posix()} (values not shown)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
