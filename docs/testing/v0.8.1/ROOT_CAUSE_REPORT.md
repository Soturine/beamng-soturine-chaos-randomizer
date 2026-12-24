# v0.8.1 root causes

From the owner session of v0.8.0: screenshots, `beamng.log` and the saved race.
Every number below was measured in BeamNG 0.41.0.0.

| # | What the owner saw | Cause | Fix |
| --- | --- | --- | --- |
| 1 | Position All placed 2 of 3; the race truck ended beside the pickup | Two defects, below | Real sizes, and centers instead of reference nodes |
| 2 | "Multiplayer sync is active" in single player | BeamNG 0.41 ships modules with that word in the name (`core_settings_multiplayer`), and any name counted | The game's own `core_`, `gameplay_` and `ui_` modules are ignored |
| 3 | "Completed with a verification warning" on normal results | With *Allow missing parts* on, each optional part taken out was a warning. Every Scramble was also marked uncertain, because it has no catalog choice to check | An allowed removal is a result, not a warning. Only a chosen car is checked against the catalog |
| 4 | Bar at 100% with one car of three ready | The end of each car set the progress of the whole race to 1, and the bar never goes back | Each car counts as its share |
| 5 | "Open Details for more" where there is no Details | The reason for the refusal had no translated message | Reasons are shown for positioning and for the AI start |
| 6 | "Warnings: none" with one car not positioned | Only generation failures were counted | Positioning failures count |
| 7 | Not visible; found in the saved race | Moving a car set a status that the save format refuses, so saves failed while cars were moving. The last save of the session worked | The status is no longer changed |
| 8 | Not reported; found while adding languages | The mod shipped `locales/translations/en-US/main.translation.json`, the path of a game file. A headless run read 2 texts from it instead of the game's 14,802. The folders `pt-BR` and `es-ES` are not names the game uses, so it listed them as languages and never read them | The files have their own name and use the game's folders |

## Position All in detail

**Sizes were never read.** BeamNG vectors have the LuaJIT type `cdata`. The mod
accepted only `table` and `userdata`, so every car was planned as 4.8 x 2 m. The
test mocks used tables and hid it. Real lengths: race truck 5.6 m, crew pickup
6.3 m, city bus 12.6 m.

**The wrong point was used.** `spawn.safeTeleport` puts the *center* of the car
on the slot. The mod planned from, and checked, the *reference node*:

| Vehicle | Center to requested point | Reference node to requested point |
| --- | ---: | ---: |
| Race truck | 0.00 m | 0.44 m |
| Pickup, regular cab | 0.01 m | 1.20 m |
| Pickup, crew cab | 0.01 m | 1.83 m |
| City bus | 0.00 m | 4.81 m |

The limit is 1.5 m, so a crew pickup or a bus was reported as failed even in the
right place. In the owner's case the first slot was planned from the pickup's
reference node, 1.8 m ahead of its center, and with too short a truck. The slot
overlapped the pickup, and BeamNG moved the truck aside.

**The ground was checked at one point.** A slot was accepted by the height and
slope under its center. In a headless run on Small Island the ground under a
race truck's slot varied by 8.4 m, and the game moved the truck 5.4 m aside. On even
ground the same command missed by 1 mm. The ground under the whole box is now
compared with the slope at its center; more than 0.8 m off means that the next
nearby place is tried. If no even place exists, the first one is still used.

The reason was not in the log either. Failed slots are now logged.

## Restore Exact thrown away while the parts were loading

**Seen in** a headless run: a Starlander with 147 changed slots was saved, undone
and restored. Every part was back, then the restore ended with `state_error` and
rolled back. The run before it had passed.

**Cause.** The final check of a restore can find the parts still loading. It then
waits and starts again, which is intended. The second start asked for the change
`validating -> validating`, which the state machine refuses, and the restore took
the refusal as a failure. The same check after Scramble and Full Random ignores
that refusal, so only restores were affected.

**Fix.** The restore asks for the change only when it is not already in that
state. A test with one unreadable check fails with `state_error` without the fix.
