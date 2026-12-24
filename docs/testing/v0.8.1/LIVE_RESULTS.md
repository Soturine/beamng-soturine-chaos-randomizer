# v0.8.1 live results

Authoritative status: **Pending owner validation; not executed**.

| Field | Value |
| --- | --- |
| Release version | 0.8.1 |
| Validation owner | repository owner |
| Required artifact | exact ZIP downloaded from the GitHub v0.8.1 experimental prerelease |
| Target | BeamNG.drive 0.41 |

| Result | Count |
| --- | ---: |
| Executed | 0 |
| Passed | 0 |
| Failed | 0 |
| Pending | 18 |
| Blocked | 0 |

Start with case 4: it failed in the [v0.8.0 owner session](../v0.8.0/LIVE_RESULTS.md).
Try it in a pickup or another long vehicle.

## Owner checklist

Use only the downloaded ZIP, with no other copy of the mod enabled. Write down
the map and the renderer. If a P0 case fails, stop and keep `beamng.log` and a
screenshot.

| # | Level | Case | Expected | Status |
| ---: | --- | --- | --- | --- |
| 1 | P0 | Boot 0.41, open the Mod Manager, add the app from UI Apps | The Mod Manager shows the fox and a description; the app appears, the four tabs work, the console shows no Lua error | Pending owner validation |
| 2 | P0 | Sit in a car. Events → 3 opponents → Generate | 3 cars appear; you stay in your car and the camera does not jump | Pending owner validation |
| 3 | P0 | Formation → Show preview, drive and turn; Hide | Markers follow and turn with the car, then vanish; the app stays clickable | Pending owner validation |
| 4 | P0 | Position All, one click | The 3 cars line up in one go | Pending owner validation |
| 5 | P0 | Full Random, then Garage → Save | The car saved is the one you are in | Pending owner validation |
| 6 | P0 | Scramble, then restore the saved car with Exact | The saved car comes back | Pending owner validation |
| 7 | P1 | Follow me, then Stop | Opponents follow you, then stop | Pending owner validation |
| 8 | P1 | Record my route for 30 s, then Recorded route → Start | Each opponent starts from its own place and follows the path | Pending owner validation |
| 9 | P1 | Route of three points: Start with Loop, then again without Loop | With Loop the laps count up until you stop; without it a finishing order appears | Pending owner validation |
| 10 | P1 | Walk into an opponent and sit in it, then Remove | Refused; you keep the car | Pending owner validation |
| 11 | P1 | Drive a Starlander 4x4 and 6x6 after Scramble and Full Random | A usable truck or a readable failure | Pending owner validation |
| 12 | P1 | North Cascades: generate 3 opponents and Position All on a slope | No car under the ground or off a cliff | Pending owner validation |
| 13 | P1 | Restart the game and open the Garage | Saved cars and settings are still there | Pending owner validation |
| 14 | P1 | Update from v0.7.12 with saved cars | Nothing is lost | Pending owner validation |
| 15 | P2 | Controller only: open a list, choose, go back | Focus is visible and Back closes the list | Pending owner validation |
| 16 | P2 | Hide the game interface and show it again; Ctrl+L | The app comes back and no old operation is stuck | Pending owner validation |
| 17 | P2 | Split-screen: player 2 sits in an opponent; Remove it | Refused; player 2 keeps the car | Pending owner validation |
| 18 | P2 | D3D12 or Vulkan: repeat case 3 | Markers are visible | Pending owner validation |

## Headless runs of the real game

These runs use the installed 0.41.0.0 game (build 332972) without a window and
with an isolated profile. They show what a command does to the vehicles. They do
not show the HUD App, input, renderers or frame rate, and they do not count as
owner cases above.

Package: SHA-256
`35c986a99d9e3a13cef036abeef0ac9aa58b213a2c330e66ca9cfc5c87de46d4`. All 23
scenarios on Small Island passed in one run, and the long vehicles on Grid,
Small, Pure in a second one, where the start and card scenarios were repeated.

| Scenario | What was seen |
| --- | --- |
| Boot and index | no Lua error; 127 models and 1,817 configurations |
| Game languages | the 14,802 texts of the game are still there; no language that does not exist is listed |
| Mod card | name, description, author, version and picture are found |
| Random Car, Scramble, Undo, Full Random | one vehicle before, one after; parts change and come back |
| Save, Scramble, Restore Exact | the same parts come back |
| Starlander, 4x4 and 6x6 | Scramble changed 286 and 194 slots; Undo and Restore Exact brought back every one |
| Restore every car in the garage | 3 of 3 exact. An earlier build restored 6 of 6, one of them without a combustion engine |
| Race, 3 opponents | 3 of 3 ready, named after their car; the player stayed in place; the bar stayed below 100% until the last car |
| Formation Preview | reported as rendered, then hidden; nobody has seen it on a screen |
| Position All again, near the old places | three times in a row, 3 of 3 positioned, damage 0 |
| Roam, pause, resume, stop | 3 of 3 confirmed, drove, paused, resumed and stopped |
| Convoy behind the player | 3 of 3 confirmed |
| Position again while they drive | the AI stops; an early start is refused with a message; it starts again afterwards |
| Destination, from a start on the road | 3 of 3 started; two finished, in places 1 and 2; the third was still on its way after 100 s |
| Route with loop, 192 m | two laps, one lap and none in 86 s |
| Record a route, replay it | recorded over 56 m driven; every opponent began from its own place |
| Enter an opponent | its AI is released; Remove is refused |
| Remove all | only the player's car is left |
| Published state | about 92 KB; median 3.1 ms per full update |
| Background spawn probe | the player keeps the seat |
| Long vehicles | six vehicles of 4.7 to 12.6 m, a bus among them, placed one by one, and the opponents in three formations, all less than 1 cm from their place |

**Cars that wait.** The v0.8.0 notes blamed cars that stood still on BeamNG's
"avoid cars" behavior. That was only part of it: some of them had been crushed
when they were positioned again, which is fixed here. Cars can still queue
behind a parked one, or lose time turning around when they start off the road.
