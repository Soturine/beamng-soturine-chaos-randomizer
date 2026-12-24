#!/usr/bin/env python3
"""Single validation entry point: every essential check runs exactly once.

    npm run verify           static checks, UI, Lua and Python tests, package
    npm run verify:release   the above plus release-evidence checks for a tag

Independent checks run side by side with a small worker limit; every one runs
to completion, so one failure never hides another. The package that is actually
published is built and validated last, only when all of them passed.
"""

from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import shutil
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[1]
APP = "ui/modules/apps/soturineChaosRandomizer"


WORKERS = 3
Step = tuple[str, list[str]]


def independent_steps() -> list[Step]:
    node = shutil.which("node") or "node"
    python = sys.executable
    # Longest first, so the short ones fill the remaining workers.
    result = [
        ("Lua tests", [python, "-m", "unittest", "tests.test_lua"]),
        ("UI mounted contracts", [node, "node_modules/vitest/vitest.mjs", "run", "--config", "vitest.config.mjs"]),
    ]
    result += [
        (f"Python {path.stem}", [python, "-m", "unittest", f"tests.{path.stem}"])
        for path in sorted((ROOT / "tests").glob("test_*.py")) if path.stem != "test_lua"
    ]
    result += [
        ("version metadata", [python, "tools/sync_version.py"]),
        ("Vue SFC compile", [node, "tools/validate_vue_sfc.mjs", APP, "."]),
        ("UI command parity", [python, "tools/validate_ui_command_parity.py"]),
        ("Vue module graph", [node, "tools/validate_vue_module_graph.mjs"]),
        ("Vue style graph", [node, "tools/validate_vue_style_graph.mjs"]),
        ("UI runtime contracts", [node, "tests/js/vue_runtime.test.mjs"]),
    ]
    luac = shutil.which("luac5.1")
    if luac:
        lua_files = sorted(str(path) for path in (ROOT / "lua").rglob("*.lua"))
        result.append(("Lua 5.1 syntax", [luac, "-p", *lua_files]))
    return result


def package_steps(release: bool) -> list[Step]:
    python = sys.executable
    result = [
        ("package build", [python, "tools/package_mod.py"]),
        ("package validation", [python, "tools/validate_package.py"]),
    ]
    if release:
        result.append(("release evidence", [python, "tools/validate_release_gate.py", "--channel", "prerelease"]))
    return result


def run(step: Step) -> bool:
    name, command = step
    started = time.monotonic()
    result = subprocess.run(command, cwd=ROOT, text=True, capture_output=True, encoding="utf-8", errors="replace")
    elapsed = time.monotonic() - started
    if result.returncode == 0:
        print(f"ok   {name} ({elapsed:.1f}s)", flush=True)
        return True
    print(f"FAIL {name} ({elapsed:.1f}s)\n{result.stdout[-8000:]}\n{result.stderr[-8000:]}", flush=True)
    return False


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--release", action="store_true", help="also validate release evidence")
    args = parser.parse_args()
    sys.stdout.reconfigure(errors="replace")  # legacy Windows code pages
    started = time.monotonic()
    with ThreadPoolExecutor(max_workers=WORKERS) as pool:
        passed = all(list(pool.map(run, independent_steps())))
    # Each packaging step uses the previous one's output.
    passed = passed and all(run(step) for step in package_steps(args.release))
    print(f"VERIFY_{'OK' if passed else 'FAILED'} in {time.monotonic() - started:.1f}s")
    return 0 if passed else 1


if __name__ == "__main__":
    raise SystemExit(main())
