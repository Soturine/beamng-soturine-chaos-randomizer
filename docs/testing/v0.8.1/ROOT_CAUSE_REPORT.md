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

## Cars crushed by being positioned again

**Seen in** headless runs of a destination and a route: every opponent had a valid
route, its engine on and its AI running, and none moved. Reading the cars from the
inside showed 138,577 and 37,053 of damage *before* the AI started. The same cars had
none after being generated, and none when they were positioned from far away.

**Cause.** Position All moves every car in the same frame through
`spawn.safeTeleport`, which looks for a free place among the other cars. BeamNG
remembers where a car went in that frame only when the car is also reset. The mod
asked for no reset, so the game still saw each neighbour in its old place. When a new
place was under a neighbour's old one, the car was put beside it, and the neighbour
then landed there. The mod's second attempt moved the cars apart, already damaged.

This also explains part of "Cars that wait" in the v0.8.0 results, which blamed the
way BeamNG avoids other cars. A car still waits behind one parked on its road.

**Fix.** Cars that were already in use are positioned with a reset, which also repairs
them. After every car has left its old place, each one is positioned once more in the
same frame, so it gets the exact place. The test copies how the game tracks the cars
and fails without the reset.

## The garage was empty after a restart

**Seen in** a headless run that started with the garage of an earlier run: six
saved cars on disk, none in the mod. The owner's own garage, checked read-only,
was not affected.

**Cause.** BeamNG writes numbers to a JSON file with ten digits
(`lua/common/jsonPrettyEncoderCustom.lua`). The mod signed each saved car with
twelve. A car with a longer number, such as a camber of 1/3, no longer matched its
signature when read back. The save itself looked fine, because v0.8.0 compared the
file with a tolerance and kept the car in memory. On the next start one such car
made the mod refuse the whole library, then the backup for the same reason. The
next save replaced both files.

The tolerance was also absolute. A number such as 333.3333333333 differs from its
ten-digit form by more than it allowed, so that car could not be saved at all.

**Fix.** The signature covers the ten digits that the file keeps, and the check
after writing is relative to the number. The library is read car by car: a wrong
signature is made again when everything else is valid, and one unusable car no
longer hides the others. Whatever cannot be read in full is copied to
`library.unreadable-<revision>.json` first. Saved lineups had the same defect and
the same fix. The tests now store numbers the way the game does.

## Saved cars without an essential part could not be restored

**Seen in** two headless runs. A Starlander with 147 changed slots was saved,
undone and restored: every part was back, then the restore ended with
`state_error` and rolled back. After that was fixed, an SBR4 whose random engine
had left it without a combustion engine ended with "Safety could not confirm the
current vehicle". Other runs had passed, because the cars drawn had an engine.

**Cause 1.** The final check trusts what it reads only if the operation and the
state machine agree on the current phase. Scramble and Full Random update both.
A restore updated only the state machine, so the reading counted as old. With all
essential parts present nothing needs to be judged and the restore passed. With
one missing, the check answered "not known yet" every time and gave up. Scramble
had accepted the same car with a warning.

**Cause 2.** After "not known yet" the check starts again. The second start asked
for the change `validating -> validating`, which the state machine refuses, and
the restore took the refusal as a failure. That hid cause 1.

**Fix.** The final check, used by every operation, now sets the phase for both
sides before it reads. A restore asks for the state change only when it is not
already there. Two tests cover this: a restore without an essential part, and one
where the parts cannot be read the first time. Both fail without the fix.
