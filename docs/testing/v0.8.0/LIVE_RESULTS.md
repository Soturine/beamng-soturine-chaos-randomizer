# v0.8.0 live results

Authoritative status: **owner session of 2026-12-24, 1 passed and 1 failed; the
other cases are Pending owner validation**.

| Field | Value |
| --- | --- |
| Release version | 0.8.0 |
| Validation owner | repository owner |
| Required artifact | exact ZIP downloaded from the GitHub v0.8.0 experimental prerelease |
| Target | BeamNG.drive 0.41 |

| Result | Count |
| --- | ---: |
| Executed | 2 |
| Passed | 1 |
| Failed | 1 |
| Pending | 16 |
| Blocked | 0 |

## Owner checklist

Use only the downloaded ZIP, with no other copy of the mod enabled. Write down
the map and the renderer. If a P0 case fails, stop and keep `beamng.log` and a
screenshot.

| # | Level | Case | Expected | Status |
| ---: | --- | --- | --- | --- |
| 1 | P0 | Boot 0.41, add the app from UI Apps | The app appears, the four tabs work, the console shows no Lua error | Pending owner validation |
| 2 | P0 | Sit in a car. Events → 3 opponents → Generate | 3 cars appear; you stay in your car and the camera does not jump | **Passed** |
| 3 | P0 | Formation → Show preview, drive and turn; Hide | Markers follow and turn with the car, then vanish; the app stays clickable | Pending owner validation |
| 4 | P0 | Position All, one click | The 3 cars line up in one go | **Failed**: 2 of 3 |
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

## Owner session, 2026-12-24

Published ZIP, BeamNG 0.41.0.0 (build 332972), Direct3D 11, map gridmap_v2, screenshots
and `beamng.log`. The player drove a crew pickup changed by Full Random.

- **Case 2 passed:** 3 of 3 opponents generated around the player's pickup.
- **Case 4 failed:** Position All, single file behind, placed 2 of 3. The race
  truck ended beside the pickup, and the AI then refused to start it.
- **Seen, not complete:** the app opened in Portuguese on the Chaos and Events
  tabs (case 1); the Preview markers were drawn (case 3, following and hiding not
  shown); two opponents started a convoy (case 7).
- **Also found:** a multiplayer warning in single player, a verification warning
  after normal results, and a progress bar at 100% with one car of three ready.

Causes and fixes: [v0.8.1 root cause report](../v0.8.1/ROOT_CAUSE_REPORT.md).

## Headless runs of the real game

These runs use the installed 0.41.0.0 game (build 332972) without a window, an
isolated profile and the map Small Island. They show what a command does to the
vehicles. They do not show the HUD App, input, renderers or frame rate, and they
do not count as owner cases above.

Package: SHA-256
`a47b27a933edaf2595b68d9d7f638a2dd1225e9dcfa6f5da9fbd9939be35660c`. The CI build
of the same source produced the same bytes. All scenarios passed; the first 18
in one run, the Starlander in a separate one.

| Scenario | What was seen |
| --- | --- |
| Boot and index | no Lua error; 127 models and 1,817 configurations |
| Random Car | one vehicle before, one after; no warning |
| Scramble, Undo | same vehicle; parts change and come back |
| Full Random | one vehicle before, one after; reported with warnings for optional parts left empty |
| Save, Scramble, Restore Exact | the saved model is the current one; the same parts come back |
| Race, 3 opponents, player at the wheel | 3 of 3 ready; the player's car stayed in place |
| Formation Preview | reported as rendered, then hidden; nobody has seen it on a screen |
| Position All, Roam, pause, resume, stop | 3 of 3 positioned; 3 of 3 confirmed, drove, paused, resumed and stopped |
| Convoy behind the player | 3 of 3 confirmed |
| Position again while they drive | the AI stops; an early start is refused with a message; it starts again afterwards |
| Destination placed with the camera | first place given; 1 of 3 arrived in 90 s, see below |
| Route with loop | two laps counted for one car in 120 s, see below |
| Record a route, replay it | recorded over 40 m driven; every opponent began from its own place |
| Enter an opponent | its AI is released; Remove is refused |
| Remove all | only the player's car is left |
| Published state | about 100 KB; median 3.1 ms per full update |
| Background spawn probe | the player keeps the seat |
| Starlander, 4x4 and 6x6 | Scramble changed 217 and 135 slots; Undo and Restore Exact brought back every one |

**Cars that wait.** In the destination and route runs, some opponents stood
still. A separate run looked inside two of them: the vehicle AI had a valid plan
with a target speed near zero, and another parked car, the player's or an opponent's, was a few meters away. This
is BeamNG's own "avoid cars" behavior. Version 0.8.0 counts a car queued behind
one that already finished as finished; the runs of the published ZIP below show
it.

### The published ZIP

After publication, the ZIP was downloaded from the release and run again (same
SHA-256 as above). 18 of 19 scenarios passed in one run.

- **Destination:** all three opponents finished in 26 s, in places 1, 2 and 3;
  the second and third by the queue rule.
- **Route with loop: failed in that run**, no lap in 120 s. It started with the
  three cars still parked nose to tail at the previous finish, and the route
  needs them to turn around. Started from a fresh formation it passed, with two
  laps for one car; the scenario now does that. The other two opponents did not
  complete a lap, as in "Cars that wait".
