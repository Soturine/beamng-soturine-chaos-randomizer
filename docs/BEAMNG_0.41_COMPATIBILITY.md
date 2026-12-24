# BeamNG.drive 0.41 compatibility

Status for v0.8.0: **target BeamNG 0.41, minimum 0.39**. The rows below were
checked against the installed game, **0.41.0.0 build 332972** (Steam build
27318751), and the main flows were run in that build by the project's own
headless runner (`tools/live_run.py`). Results and their limits are in
[v0.8.0 live results](testing/v0.8.0/LIVE_RESULTS.md).

`testedGameVersions` lists only builds run by the owner with the published ZIP,
so it stays empty until then.

Sources read on 2026-12-24: patch notes for
[0.40.5](https://www.beamng.com/game/news/patch/beamng-drive-v0-40-5/) (Nov 6),
[0.40.6](https://beamng.com/game/news/patch/beamng-drive-v0-40-6/) (Nov 19) and
[0.41](https://beamng.com/game/news/patch/beamng-drive-v0-41/) (Dec 15), the
[known issues](https://documentation.beamng.com/known-issues/) page (Dec 18) and
the game's own Lua and Vue sources. No 0.41 hotfix was published at that date;
the target `0.41` also covers its hotfixes. The 0.40 to 0.40.4 rationale stays in
[BeamNG 0.40 compatibility](BEAMNG_0.40_COMPATIBILITY.md).

Evidence words: **Live** = run in 0.41.0.0 by the headless runner; **Source** =
read in the installed game; **Contract** = automated test with a fixture that
copies the observed behavior; **Pending** = nobody has seen it.

## Impact matrix

| ID | Change (source, date) | Mod call site | Risk | Solution or reason for N/A | Test or probe | Status |
| --- | --- | --- | --- | --- | --- | --- |
| C01 | Percheron side tanks, fuel values, fifth wheel (0.40.5) | slot scanner, fuel guard, DNA | wrong fuel floor | capacity is read from the named storage section; no model names in code | `v080_fuel_capacity_is_read_from_the_named_storage_section` | Contract; Percheron itself Pending |
| C02 | Miramar/Burnside cargo and stiffness (0.40.5) | none | none | N/A: content data only | - | N/A |
| C03 | Seat occupants and split-screen fixes, `seatOccupants.lua` (0.40.5) | occupancy guard | deleting an occupied car | local protection kept; it does not depend on the upstream fix | `v040_split_screen_occupancy_*` | Contract; second player Pending |
| C04 | Differential overspeed and hang after instability, `differential.lua` (0.40.5) | safety gate | a stuck vehicle read as invalid | ternary evidence unchanged; unknown telemetry never starts a rollback | existing safety tests | Contract |
| C05 | `partmgmt.lua`, `traffic.lua`, `traffic/vehicle.lua`, `main.lua` changed (0.40.5) | part and tuning writes, spawn | signature change | functions the mod calls keep name, arguments and return | source diff; live Scramble, Undo, Full Random | Live |
| C06 | Hide User Interface, `ui/visibility.lua` (0.40.6) | HUD app | app left blank after showing the UI again | N/A in code: the host hides the layer and does not unmount the app | mounted lifecycle tests | Pending |
| C07 | Unspecified security improvements (0.40.6) | command bridge, imports | removed API | no function used by the mod was removed; imports stay bounded and inert | command parity, import limits | Source |
| C08 | Hirochi Starlander: 44 configurations, `Truck`, 4x4 and 6x6 (0.41) | content index, scanner, validator | excluded or misjudged | no model-specific code; classified by its own metadata | index of all 127 models; class tests; Scramble, Undo and Restore on a 4x4 and a 6x6 | Live |
| C09 | WL-40, `Heavy Machinery`, 11 configurations (0.41) | Random Car and Race pools | machine picked as a racing opponent | kept out of Balanced races; own switch in Custom | `content` suite; Random Car, Scramble and Undo on a WL-40 | Live |
| C10 | Mobile car crusher, `Trailer`; large crusher, `Prop` (0.41) | Random Car and Race pools | trailer picked as a car | trailers and props filtered by declared type, also per configuration | `content` suite | Contract |
| C11 | Content hidden by the game (`isAuxiliary`, test rigs, traffic stand-ins) | content index | invisible or broken pick | same rule as the game's own selector | `content` suite | Live index |
| C12 | North Cascades (0.41) | formation, route planner | gaps in the road graph, slopes, ice | existing fallbacks report an empty or partial road graph; no grip heuristic was invented | empty-map formation tests | Not in the inspected installation: Pending |
| C13 | Washington plates (0.41) | paint, DNA | plate lost on restore | plates are ordinary parts in the tree | DNA round trip | Contract |
| C14 | Hydraulic pump, cylinder, accumulator (0.41) | none | activating an implement | the mod sends no hydraulic command | - | N/A |
| C15 | Coupler camera modifier only while towing (0.41) | Race focus guard | camera taken from the player | the mod does not touch that modifier; background spawns opt out of seating | live Race: player and camera unchanged | Live |
| C16 | Wheel defaults (RevoSim, Moza), planar reflections off (0.41) | none | input capture | the app only uses scoped UINav | mounted input tests | N/A |
| C17 | Vehicle selector tiles, badges, credits (0.41) | none | renamed host export | host export snapshot regenerated from 0.41 | `test_host_export_removed_by_beamng_is_rejected` | Source |
| C18 | New missions, achievements, career insurance (0.40.6, 0.41) | none | touching mission vehicles | only vehicles owned by the operation are changed | ownership tests | Contract; missions Pending |
| C19 | Sound changes, road editor, PS5 (0.40.5, 0.41) | none | none | N/A: unrelated, and mods do not exist on PS5 | - | N/A |

## Contracts the real game corrected

These were wrong in the mod before 0.41 and are not in any patch note. Automated
tests had agreed with the code; running the game disproved them.

| ID | Real behavior | What the mod did | Now |
| --- | --- | --- | --- |
| G01 | `vehiclesIterator()` yields `(id, vehicle)` | read the ID as the vehicle; the world list was always empty | reads both |
| G02 | A spawned or respawned vehicle seats player 0 unless `autoEnterVehicle` is `"false"` first | the player was moved into each new opponent | background spawns and reloads opt out |
| G03 | Alignment variables may be declared from high to low | such a car could not be saved | range is ordered first |
| G04 | `config.vars` keeps values of parts no longer fitted | Restore Exact demanded them | not saved, and ignored in old DNA |
| G05 | `energyStorage` lists type and name; the capacity is in the section with that name | capacity unknown | read from the section |
| G06 | An air-cooled engine publishes a coolant mass of 0 | judged unsafe | not a failure |
| G07 | Loading a vehicle can freeze the game for over a minute inside one frame | the freeze used up the operation deadline | at most one second of a frame counts |
| G08 | `onAiRouteDone(vehicleID)` passes only the ID | finish order not detected | handled |
| G09 | The vehicle AI holds a car behind a parked one, for as long as it is there | queued cars never finished a race | a car queued behind a finished one has finished |

## Known upstream issues that can look like mod faults

From the known issues page: AMD 9070 XT on D3D12 needs driver 26.9.2; Intel
D3D12 drivers may use too much video memory; on Steam Deck the main menu may
vanish (start with `-safemode`); more than 300 active mods is beyond the
supported load. The mod works around none of these.

## Still needs a person at the game

Renderers (D3D11, D3D12, Vulkan), controller and wheel navigation, two players
in split-screen, North Cascades, and the HUD App
as drawn by the game.
