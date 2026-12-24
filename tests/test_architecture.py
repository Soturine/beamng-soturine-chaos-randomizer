from __future__ import annotations

from collections import deque
from pathlib import Path
import re
import unittest


ROOT = Path(__file__).resolve().parents[1]
ENTRYPOINT = ROOT / "lua/ge/extensions/soturineChaosRandomizer.lua"
MODULE_ROOT = ROOT / "lua/ge/extensions/soturineChaosRandomizer"
MODULE_PREFIX = "ge/extensions/soturineChaosRandomizer"
ENTRYPOINT_MODULES = (MODULE_PREFIX,)
REQUIRE_PATTERN = re.compile(
    r'''\brequire\s*\(?\s*["'](ge/extensions/soturineChaosRandomizer(?:/[A-Za-z0-9_./-]+)?)["']'''
)


def module_name(path: Path) -> str:
    relative = path.relative_to(MODULE_ROOT).with_suffix("").as_posix()
    return f"{MODULE_PREFIX}/{relative}"


class ProductionModuleGraphTests(unittest.TestCase):
    def test_every_production_module_is_reachable_from_beamng_entrypoint(self) -> None:
        sources = {MODULE_PREFIX: ENTRYPOINT}
        sources.update({module_name(path): path for path in MODULE_ROOT.rglob("*.lua")})

        graph: dict[str, set[str]] = {}
        unresolved: list[str] = []
        for source_name, path in sources.items():
            dependencies = set(REQUIRE_PATTERN.findall(path.read_text(encoding="utf-8")))
            graph[source_name] = dependencies
            unresolved.extend(
                f"{source_name} -> {dependency}"
                for dependency in sorted(dependencies)
                if dependency not in sources
            )

        self.assertEqual(unresolved, [], "internal require(s) without a production module")

        reachable: set[str] = set()
        pending = deque(ENTRYPOINT_MODULES)
        while pending:
            current = pending.popleft()
            if current in reachable:
                continue
            reachable.add(current)
            pending.extend(graph.get(current, ()))

        production = set(sources) - {MODULE_PREFIX}
        orphaned = sorted(production - reachable)
        self.assertEqual(
            orphaned,
            [],
            "orphaned Lua production module(s); wire them into the entrypoint graph or remove them",
        )

    def test_only_main_wires_coordinators_and_no_require_is_circular(self) -> None:
        graph = {
            module_name(path): set(REQUIRE_PATTERN.findall(path.read_text(encoding="utf-8")))
            for path in MODULE_ROOT.rglob("*.lua")
        }
        state: dict[str, str] = {}
        cycles: list[str] = []

        def visit(name: str, trail: list[str]) -> None:
            state[name] = "open"
            for dependency in sorted(graph.get(name, ())):
                if state.get(dependency) == "open":
                    cycles.append(" -> ".join([*trail, name, dependency]))
                elif dependency not in state:
                    visit(dependency, [*trail, name])
            state[name] = "done"

        for name in sorted(graph):
            if name not in state:
                visit(name, [])
        self.assertEqual(cycles, [])

        wired = {
            f"{MODULE_PREFIX}/{name}" for name in (
                "aiCoordinator", "chaosCoordinator", "contentRegistry", "dnaApplication", "garageCoordinator",
                "lockCoordinator", "operationLifecycle", "raceCoordinator", "recoveryCoordinator",
                "runtimeUpdateLoop", "statePublisher", "stressCoordinator", "vehicleEvents", "vehicleSafety",
            )
        }
        self.assertEqual(wired - graph.keys(), set())
        self.assertEqual(wired - graph[f"{MODULE_PREFIX}/main"], set())
        intruders = [f"{name} -> {found}" for name, required in graph.items()
                     if name != f"{MODULE_PREFIX}/main" for found in sorted(required & wired)]
        self.assertEqual(intruders, [], "coordinators reach each other through the services table")

    def test_race_generation_uses_id_bound_background_writes(self) -> None:
        adapter = (MODULE_ROOT / "host/vehicleWriter.lua").read_text(encoding="utf-8")
        lifecycle = (MODULE_ROOT / "operationLifecycle.lua").read_text(encoding="utf-8")

        self.assertIn("core_vehicle_partmgmt.setConfigOfVehicle", adapter)
        self.assertIn("backgroundTarget = true", (MODULE_ROOT / "raceCoordinator.lua").read_text(encoding="utf-8"))
        self.assertIn('"background_owned"', (MODULE_ROOT / "host/vehicleReader.lua").read_text(encoding="utf-8"))

        candidate_block = lifecycle[
            lifecycle.index("local function recordReplacementCandidate"):
            lifecycle.index("function C.issueReplacement")
        ]
        self.assertIn("raceFocusGuard.restore", candidate_block)
        self.assertIn("playerVehicleId = active.lineupPlayerVehicleId", candidate_block)
        self.assertIn("candidateVehicleId = result.vehicleId", candidate_block)
        self.assertEqual(candidate_block.count("adapter.enterVehicle"), 1)
        self.assertIn("enterVehicle = adapter.enterVehicle", candidate_block)
        self.assertNotIn("lineupFocusSwitchInFlight", candidate_block)


if __name__ == "__main__":
    unittest.main()
