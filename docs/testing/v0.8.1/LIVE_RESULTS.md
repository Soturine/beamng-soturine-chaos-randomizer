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

HEADLESS_PLACEHOLDER
