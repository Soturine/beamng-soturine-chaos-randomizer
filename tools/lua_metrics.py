"""Run repository Lua scripts (suite and benchmarks) and parse their results.

Without a standalone Lua 5.1/LuaJIT interpreter, scripts run in BeamNG's
shipped console. Its virtual filesystem is rooted at the game folder, so the
scripts are staged in a uniquely named temporary folder there and always
removed afterwards; nothing else in the game folder is touched.
"""

from __future__ import annotations

from dataclasses import dataclass
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import uuid
from xml.etree import ElementTree


CASE_PATTERN = re.compile(r"^SCR_CASE (PASS|FAIL) (\S+) (\S+) ([\d.]+) (\d+)\s*$", re.MULTILINE)
CASE_ERROR_PATTERN = re.compile(r"^SCR_CASE_ERROR (\S+) (\S+) (.*?)\s*$", re.MULTILINE)
SUCCESS_PATTERN = re.compile(r"^SCR_TESTS_OK (\d+)\s*$", re.MULTILINE)
JUNIT_PATH = Path("dist") / "test-results" / "lua-junit.xml"


@dataclass(frozen=True)
class LuaCase:
    suite: str
    name: str
    passed: bool
    milliseconds: float
    assertions: int
    error: str = ""


def find_beamng_console() -> Path | None:
    configured = os.environ.get("BEAMNG_CONSOLE")
    candidates = [
        Path(configured) if configured else None,
        Path(r"D:\SteamLibrary\steamapps\common\BeamNG.drive\Bin64\console.x64.exe"),
        Path(r"C:\Program Files (x86)\Steam\steamapps\common\BeamNG.drive\Bin64\console.x64.exe"),
    ]
    return next((path for path in candidates if path and path.is_file()), None)


SELECTION_VARIABLES = ("SCR_TEST_FILTER", "SCR_TEST_SUITES")
STAGED_DIRECTORIES = ("lua", "tests/lua", "tests/fixtures", "ui")


def run_lua_file(root: Path, script: str) -> tuple[int, str]:
    """Run tests/lua/<script> from the repository root; return (exit code, output)."""
    lua_command = os.environ.get("LUA") or next(
        (command for command in ("lua5.1", "lua", "luajit") if shutil.which(command)),
        None,
    )
    if lua_command:
        result = subprocess.run(
            [lua_command, str(root / "tests" / "lua" / script)],
            cwd=root, text=True, capture_output=True, check=False,
        )
        return result.returncode, result.stdout + result.stderr
    console = find_beamng_console()
    if not console:
        raise RuntimeError("No Lua 5.1-compatible interpreter found; set LUA or BEAMNG_CONSOLE")
    game_root = console.parent.parent
    stage = game_root / f"scr_lua_{os.getpid()}_{uuid.uuid4().hex[:8]}"
    if stage.parent.resolve() != game_root.resolve():
        raise RuntimeError("Lua staging path escaped the BeamNG root")
    try:
        for directory in STAGED_DIRECTORIES:
            shutil.copytree(root / directory, stage / directory)
        bootstrap = stage / "bootstrap.lua"
        virtual_root = "/" + stage.name
        # The game console does not expose environment variables to Lua.
        selection = "".join(
            f"{name} = {json.dumps(os.environ[name])}\n" for name in SELECTION_VARIABLES if os.environ.get(name)
        )
        bootstrap.write_text(
            "SCR_TEST_ROOT = " + json.dumps(virtual_root) + "\n" + selection
            + "dofile(" + json.dumps(f"{virtual_root}/tests/lua/{script}") + ")\n",
            encoding="utf-8",
            newline="\n",
        )
        result = subprocess.run(
            [str(console), "file", str(bootstrap)],
            cwd=game_root, text=True, capture_output=True, check=False,
        )
        return result.returncode, result.stdout + result.stderr
    finally:
        if stage.exists():
            if stage.parent.resolve() != game_root.resolve():
                raise RuntimeError("Refusing to remove an unsafe Lua staging path")
            shutil.rmtree(stage)


def parse_cases(output: str) -> list[LuaCase]:
    errors = {(suite, name): text for suite, name, text in CASE_ERROR_PATTERN.findall(output)}
    return [
        LuaCase(suite, name, status == "PASS", float(elapsed), int(assertions), errors.get((suite, name), ""))
        for status, suite, name, elapsed, assertions in CASE_PATTERN.findall(output)
    ]


def write_junit(cases: list[LuaCase], path: Path) -> None:
    root = ElementTree.Element("testsuites", name="lua")
    for suite in dict.fromkeys(case.suite for case in cases):
        members = [case for case in cases if case.suite == suite]
        element = ElementTree.SubElement(
            root, "testsuite", name=suite, tests=str(len(members)),
            failures=str(sum(not case.passed for case in members)),
            time=f"{sum(case.milliseconds for case in members) / 1000:.3f}",
        )
        for case in members:
            node = ElementTree.SubElement(
                element, "testcase", classname=f"lua.{suite}", name=case.name,
                time=f"{case.milliseconds / 1000:.3f}", assertions=str(case.assertions),
            )
            if not case.passed:
                ElementTree.SubElement(node, "failure", message=case.error[:500]).text = case.error
    path.parent.mkdir(parents=True, exist_ok=True)
    ElementTree.ElementTree(root).write(path, encoding="utf-8", xml_declaration=True)


def run_lua_suite(root: Path) -> tuple[str, list[LuaCase]]:
    """Run every Lua case, write the JUnit report and return (output, cases)."""
    _, output = run_lua_file(root, "run.lua")
    cases = parse_cases(output)
    write_junit(cases, root / JUNIT_PATH)
    return output, cases
