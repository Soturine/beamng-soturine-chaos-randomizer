from __future__ import annotations

from pathlib import Path
import unittest

from tools.lua_metrics import run_lua_suite


ROOT = Path(__file__).resolve().parents[1]
SUITES = {path.stem for path in (ROOT / "tests/lua/cases").glob("*.lua")}


class LuaLogicTests(unittest.TestCase):
    def test_actual_lua_modules(self) -> None:
        unfinished, cases = run_lua_suite(ROOT)
        for case in cases:
            if not case.passed:
                with self.subTest(suite=case.suite, case=case.name):
                    self.fail(case.error)
        self.assertEqual([output[-4000:] for output in unfinished], [])
        self.assertEqual({case.suite for case in cases}, SUITES)


if __name__ == "__main__":
    unittest.main()
