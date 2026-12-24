# v0.8.0 checkpoint

Where the work stands, for whoever continues it.

| Step | State |
| --- | --- |
| Audit against v0.7.12 and BeamNG 0.41 | done, [audit report](AUDIT_REPORT.md) |
| Fixes and coordinators | done, `npm run verify` passes locally and in CI |
| Real game, headless | 19 scenarios passed on the release bytes; one needed a second run, [live results](LIVE_RESULTS.md) |
| Dogfood of the owner's tools | done, [dogfood report](../../assurance/DOGFOOD_v0.8.0.md) |
| Publication | done; the downloaded ZIP, its checksum and manifest were compared and run in the game |
| Owner session | 18 cases pending |

## Next, in order

1. The owner runs the seven P0 and P1 cases that need a screen first: 1 to 7.
2. Any failure becomes v0.8.1, with a new tag. The v0.8.0 assets are never replaced.
3. Open decisions: whether Scramble may change force-feedback strength (F23), and
   who reviews translations for the nine missing languages (F24).
4. Not tried yet: North Cascades, two players, D3D12 and Vulkan, controller.

## Repeat the headless runs

```text
npm run verify
python tools/live_run.py --game "<BeamNG.drive folder>" --work <empty folder> --level small_island --timeout 3000
```

It needs an installed game. It uses its own profile in the work folder. Allow
from 10 to 40 minutes, depending on how busy the computer is.
