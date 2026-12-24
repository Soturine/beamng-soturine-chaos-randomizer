from __future__ import annotations

from pathlib import Path
import unittest

from tools.lua_metrics import SUCCESS_PATTERN, run_lua_suite


ROOT = Path(__file__).resolve().parents[1]
SUITES = {path.stem for path in (ROOT / "tests/lua/cases").glob("*.lua")}


class LuaLogicTests(unittest.TestCase):
    def test_actual_lua_modules(self) -> None:
        output, cases = run_lua_suite(ROOT)
        for case in cases:
            if not case.passed:
                with self.subTest(suite=case.suite, case=case.name):
                    self.fail(case.error)
        finished = SUCCESS_PATTERN.search(output)
        # Without this a crash before the last case would look like a pass.
        self.assertIsNotNone(finished, msg=output[-4000:])
        self.assertEqual(int(finished.group(1)), len(cases))
        self.assertEqual({case.suite for case in cases}, SUITES)


if __name__ == "__main__":
    unittest.main()
