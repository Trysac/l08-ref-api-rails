"""Small CI checks. Usage: python scripts/checks.py policies

policies: `bin/aforo policies` must report 0 gaps and match docs/endpoint-policies.md (u709).
Standard library only.
"""

from __future__ import annotations

import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))
from tools import env as tool_env, find  # noqa: E402


def policies() -> int:
    ruby = find("ruby") or "ruby"
    env = {**tool_env(), "AFORO_TEST_MODE": "true"}  # the report needs no key material
    out = subprocess.run([ruby, "bin/aforo", "policies"], cwd=ROOT, env=env, capture_output=True, text=True,
                         encoding="utf-8", check=False)
    committed = (ROOT / "docs" / "endpoint-policies.md").read_text(encoding="utf-8")
    if out.returncode != 0:
        print(out.stdout + out.stderr)
        print(f"policy report: {out.returncode} gap(s)", file=sys.stderr)
        return 1
    if out.stdout.replace("\r\n", "\n") != committed.replace("\r\n", "\n"):
        print("docs/endpoint-policies.md is stale: run ruby bin/aforo policies > docs/endpoint-policies.md", file=sys.stderr)
        return 1
    print("policy report: 0 gaps, docs up to date")
    return 0


if __name__ == "__main__":
    if sys.argv[1:] != ["policies"]:
        print(__doc__, file=sys.stderr)
        sys.exit(2)
    sys.exit(policies())
