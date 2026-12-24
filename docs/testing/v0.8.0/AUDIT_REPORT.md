# v0.8.0 audit report

Baseline: v0.7.12 (`fccc561`). Date: 2026-12-24. Game: BeamNG.drive 0.41.0.0,
build 332972 (Steam build 27318751).

Related: [0.41 impact matrix](../../BEAMNG_0.41_COMPATIBILITY.md),
[module inventory](LUA_MODULE_INVENTORY.md), [live results](LIVE_RESULTS.md),
[dogfood](../../assurance/DOGFOOD_v0.8.0.md),
[mod research](../../RESEARCH_0.8.0_MODS.md).

## How the evidence was obtained

`tools/live_run.py` starts the installed game without a window, with its own user
folder, the built ZIP and a small runner extension that calls the same commands
as the HUD App. It answers "does the command have its effect in the real game",
not "does the screen look right". Each failure was traced to a cause. Defects of
the mod were fixed, covered by a test that fails without the fix, and run again;
a few failures came from the runner itself and only the runner changed.

Words used: **Live** = seen in those runs; **Contract** = automated test only;
**Pending** = nobody has seen it.

## Functional matrix

| Feature | v0.7.12 in 0.41 | Cause | v0.8.0 | Evidence |
| --- | --- | --- | --- | --- |
| Random Car | PARTIAL: worked, always with a cardinality warning | world list read the wrong iterator value | one replacement, no false warning | Live |
| Scramble | PARTIAL: same vehicle, never a clean result | empty optional slots counted as warnings | same vehicle; real warnings only | Live |
| Undo | WORKS | - | unchanged | Live |
| Full Random | PARTIAL: false rejections | air-cooled engines, electric to combustion, slots of replaced parents | accepted with verified evidence | Live |
| Vehicle DNA save | BROKEN for most randomized cars | 128 KB limit; reversed alignment ranges | fits real cars; never saves another car's DNA | Live |
| Vehicle DNA Restore Exact | BROKEN for DNA from Scramble or Full Random | parts compared before their parents; leftover tuning demanded | restores and verifies | Live |
| Race generation | BROKEN with the player at the wheel | the slot took the player's vehicle as its target | opponents generated, player and camera untouched | Live |
| Formation Preview | WORKS (drawn frame reported) | - | unchanged | Live, frame counter only |
| Position All | UNVERIFIED | - | one command places every slot | Live |
| AI presets | UNVERIFIED | - | mode confirmed from the vehicle | Live for Roam, Convoy, Destination, Route and Recorded; the rest Contract |
| Route loop, laps, finish order | BROKEN | loop never reached the vehicle; start taken for finish; queued cars never finished | fixed | Live for laps and first place; full order Contract |
| Recorded route | BROKEN | opponents teleported to the start of the path | each starts from its own position | Live |
| Human enters an opponent | UNVERIFIED | - | AI released, removal refused | Live |
| Remove all | WORKS | - | only owned vehicles removed | Live |
| Hirochi Starlander, 4x4 and 6x6 | not tried | - | Scramble, Undo, Save and Restore Exact | Live |
| Long sessions | BROKEN on slow computers | loading freezes used up deadlines | freezes are excluded | Live and Contract |
| Interface update cost | 173 ms with six saved cars | whole library serialized twice per update | no serialization | Measured |
| Locks, compare, packages, import, export | WORKS_WITH_EVIDENCE | - | limits raised to real sizes | Contract |
| Split-screen | UNVERIFIED | - | unchanged | Contract; Pending with two players |
| HUD App drawn by the game | UNVERIFIED | - | host exports checked against 0.41 | Pending |
| Scripted path | UNSUPPORTED | Route and Recorded cover it | still not offered | - |
| BeamMP | UNSUPPORTED | no server or client to test with | still refuses what it cannot prove it owns | - |

## Findings ledger

Severity: P0 = data or player affected, P1 = main flow broken, P2 = wrong or
misleading, P3 = cost or upkeep. Every fix has a test in `tests/lua/cases`.

| ID | Sev | Layer | Root cause | Status | Commit |
| --- | --- | --- | --- | --- | --- |
| F01 | P0 | Race | `x and nil or y` always yields `y`: the slot targeted the player's vehicle; the same idiom elsewhere caused smaller faults; a check now forbids it | FIXED_VERIFIED | `bbb8b43` |
| F02 | P0 | DNA | failed capture left the previous car's DNA pending; Save stored it and a Race slot could inherit it | FIXED_VERIFIED | `49e8046` |
| F03 | P1 | DNA | limits sized without real cars (entry 128 KB, library 1 MB, import 4,096 values) | FIXED_VERIFIED | `49e8046` |
| F04 | P1 | Host | `vehiclesIterator` yields `(id, vehicle)` | FIXED_VERIFIED | `536aa2c` |
| F05 | P1 | Host | new vehicles seat the player | FIXED_VERIFIED | `d3e376a` |
| F06 | P1 | DNA | restore compared nested parts before their parents existed | FIXED_VERIFIED | `536aa2c` |
| F07 | P1 | DNA | tuning of parts no longer fitted was required | FIXED_VERIFIED | `9d481c3` |
| F08 | P1 | Safety | air-cooled engine read as "no coolant" | FIXED_VERIFIED | `9d481c3` |
| F09 | P1 | Safety | electric and combustion roles not interchangeable; slots of a replaced parent counted as lost | FIXED_VERIFIED | `9d481c3`, `536aa2c` |
| F10 | P1 | Lifecycle | loading freeze used up deadlines | FIXED_VERIFIED | `536aa2c` |
| F11 | P1 | Lifecycle | the first fix of F10 left two clocks that drifted apart by every freeze, until all waits expired; found by run 5, never released | FIXED_VERIFIED | `49e8046` |
| F12 | P1 | AI | loop flag dropped, start counted as finish, refused start still sent commands | FIXED_VERIFIED | `1a64035` |
| F13 | P1 | AI | recorded playback teleported the car | FIXED_VERIFIED | `1a64035` |
| F14 | P2 | Tuning | ranges declared from high to low | FIXED_VERIFIED | `536aa2c` |
| F15 | P2 | Fuel | capacity read from the wrong section | FIXED_VERIFIED | `536aa2c` |
| F16 | P2 | Content | hidden content, trailers and props in the pools | FIXED_VERIFIED | `9147e0b` |
| F17 | P2 | UI | unknown failure shown as success; result codes without a message | FIXED_VERIFIED | `1a64035` |
| F18 | P2 | Content | manual reindex expired while it was still progressing | FIXED_VERIFIED | `9d481c3` |
| F19 | P2 | AI | destination ray ignored the camera | FIXED_VERIFIED | `d3e376a` |
| F20 | P3 | Publishing | the library was serialized twice per interface update | FIXED_VERIFIED | `49e8046` |
| F21 | P3 | Content | registry cache written, never usable | FIXED_VERIFIED (removed) | `536aa2c` |
| F22 | P3 | Tests | one 8,400-line Lua file reported as a single result; one loop could pass without reading a file | FIXED_VERIFIED | `4229fbb`, `49e8046` |
| F23 | P3 | Chaos | Scramble also changes force-feedback strength | deferred: harmless, needs a decision about which tuning is "driver preference" | - |
| F24 | P2 | i18n | nine requested languages have no catalog | deferred: the project does not ship unreviewed machine translation; English is shown | - |
| F25 | P2 | AI | started right after Position All, every opponent kept its generation from before the teleport and failed with an internal code | FIXED_VERIFIED | `6086b2e` |
| F26 | P3 | Tests | the game's console supplies helpers that plain Lua lacks, so a case with a missing mock passed locally and failed in CI | FIXED_VERIFIED | `86bbd4c` |
| F27 | P2 | AI | with a shared finish, cars held behind the first one to arrive stayed "running" for ever | FIXED (automated test; not seen again live) | `757776c` |

## Performance

Measured in BeamNG's own Lua console on a laptop shared with other work. None of
this is a frame rate.

| Work | v0.7.12 | v0.8.0 | Kind |
| --- | ---: | ---: | --- |
| Library metrics on every interface update, six real cars | 173 ms | under 0.01 ms | real data, console |
| Mark one of them as favorite | 502 ms | 31 ms | real data, console |
| Load and validate that library | 225 ms | 143 ms | real data, console |
| Vehicle index of 500 models and 5,000 configurations | 164 ms | 158 ms | synthetic, best of five |
| Slot scan, 120 slots | 3.8 ms | 3.9 ms | synthetic, best of five |
| Planning, 2,400 candidates | 1.3 ms | 1.3 ms | synthetic, best of five |
| Race update, 12 cars, median | 0.026 ms | 0.024 ms | synthetic |
| One full state update, in the running game, median | not measured | 3.1 ms | real game, headless |
| Registry cache per session | seconds of freeze | removed | seen in the game |

The scan, planning, index and Race numbers are equal within noise: splitting the
large files cost nothing measurable. The library figures for v0.7.12 use the
same code that v0.8.0 had before the fix.

## Not run

Renderers, controller, wheel, two local players, North Cascades, Derby Arena, a real session of several hours, and the HUD App on
screen. They are listed for the owner in [live results](LIVE_RESULTS.md).
