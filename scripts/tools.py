"""Locate the per-user toolchains (protocol §5: nothing global, no committed user paths).

Looks on PATH first, then $AFORO_<NAME>, then ~/go/bin and ~/.toolchains/<name>-*/.
"""

from __future__ import annotations

import os
import shutil
from pathlib import Path

EXE = ".exe" if os.name == "nt" else ""
HOME = Path.home()


def find(name: str) -> str | None:
    found = shutil.which(name) or os.environ.get(f"AFORO_{name.upper().replace('-', '_')}")
    if found:
        return found
    candidates = [HOME / "go" / "bin" / f"{name}{EXE}"]
    candidates += sorted((HOME / ".toolchains").glob(f"{name}*/{name}{EXE}"))
    candidates += sorted((HOME / ".toolchains").glob(f"{name}*/{name}/bin/{name}{EXE}"))
    candidates += sorted((HOME / ".toolchains").glob(f"{name}/{name}{EXE}"))
    # RubyInstaller2 portable: ~/.toolchains/rubyinstaller-<v>-x64/bin/{ruby,bundle,gem,rails}
    for ext in ([EXE, ".bat", ".cmd"] if EXE else [""]):
        candidates += sorted((HOME / ".toolchains").glob(f"rubyinstaller-*/bin/{name}{ext}"))
    for c in reversed(candidates):
        if c.exists():
            return str(c)
    return None


def env() -> dict[str, str]:
    """Environment with the per-user toolchains (Go, .NET, Ruby) first on PATH."""
    out = dict(os.environ)
    go = find("go")
    if go:
        out["PATH"] = str(Path(go).parent) + os.pathsep + out.get("PATH", "")
    dotnet = find("dotnet")
    if dotnet:
        out["PATH"] = str(Path(dotnet).parent) + os.pathsep + out.get("PATH", "")
        out.setdefault("DOTNET_ROOT", str(Path(dotnet).parent))
    ruby = find("ruby")
    if ruby:
        out["PATH"] = str(Path(ruby).parent) + os.pathsep + out.get("PATH", "")
    out.setdefault("DOTNET_CLI_TELEMETRY_OPTOUT", "1")
    out.setdefault("DOTNET_NOLOGO", "1")
    out.setdefault("UV_PYTHON_INSTALL_DIR", str(HOME / ".toolchains" / "python"))
    return out
