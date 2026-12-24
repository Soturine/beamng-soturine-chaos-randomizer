#!/usr/bin/env python3
"""Run the live scenarios against a mod ZIP in the installed BeamNG.drive.

    python tools/live_run.py --game <BeamNG.drive> --work <empty folder> \
        [--package dist/x.zip] [--level smallgrid] [--cases RACE,AI_ROAM]

Uses its own user folder inside --work, so no save, setting or mod of the
player is read or written. The game runs headless (null renderer): results
prove Lua, spawning, physics and AI, and prove nothing about what is drawn,
the HUD in the embedded browser, or controller input.
"""

from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[1]
FLAGS = ["-headless", "-nosteam", "-noeos", "-notelemetry", "-nowebservers", "-dont-grab-window-focus"]


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--game", type=Path, required=True)
    parser.add_argument("--work", type=Path, required=True)
    parser.add_argument("--package", type=Path)
    parser.add_argument("--level", default="smallgrid")
    parser.add_argument("--cases", default="")
    parser.add_argument("--timeout", type=int, default=900)
    args = parser.parse_args()
    version = (ROOT / "VERSION").read_text(encoding="utf-8").strip()
    package = args.package or ROOT / "dist" / f"soturine_chaos_randomizer_{version}.zip"
    current = args.work.resolve() / "user" / "current"
    for stale in (current / "scr_live_results.json", current / "scr_live_done.json"):
        stale.unlink(missing_ok=True)
    mods = current / "mods"
    if mods.exists():
        shutil.rmtree(mods)
    extensions = current / "lua" / "ge" / "extensions"
    for folder in (mods, extensions):
        folder.mkdir(parents=True, exist_ok=True)
    shutil.copy2(package, mods)
    shutil.copy2(ROOT / "tools" / "live" / "scrLiveRunner.lua", extensions)
    selected = [name for name in args.cases.split(",") if name]
    (current / "scr_live_cases.json").write_text(json.dumps(selected), encoding="utf-8")
    command = [
        str(args.game / "Bin64" / "BeamNG.drive.x64.exe"), "-userpath", str(args.work.resolve() / "user"), *FLAGS,
        "-level", f"{args.level}/info.json",
        "-lua", "extensions.load('scrLiveRunner')",
    ]
    process = subprocess.Popen(command, cwd=args.game, creationflags=getattr(subprocess, "BELOW_NORMAL_PRIORITY_CLASS", 0))
    started = time.monotonic()
    try:
        while time.monotonic() - started < args.timeout and process.poll() is None:
            if (current / "scr_live_done.json").exists():
                try:  # let the game close by itself, so its log is complete
                    process.wait(timeout=20)
                except subprocess.TimeoutExpired:
                    pass
                break
            time.sleep(1)
    finally:
        if process.poll() is None:
            process.kill()
            process.wait()
    results = current / "scr_live_results.json"
    if not results.exists():
        print(f"no result after {time.monotonic() - started:.0f}s; see {current / 'beamng.log'}")
        return 1
    report = json.loads(results.read_text(encoding="utf-8"))
    report["packageSha256"] = hashlib.sha256(package.read_bytes()).hexdigest()
    report["finished"] = (current / "scr_live_done.json").exists()
    results.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    for case in report["cases"]:
        print("PASS" if case["passed"] else "FAIL", case["id"], f"{case['seconds']:.0f}s", case.get("failure") or "",
              json.dumps(case["evidence"])[:600])
    print("finished" if report["finished"] else "INCOMPLETE", report.get("game"), report.get("level"), report.get("fatal") or "")
    return 0 if report["finished"] and all(case["passed"] for case in report["cases"]) else 1


if __name__ == "__main__":
    sys.exit(main())
