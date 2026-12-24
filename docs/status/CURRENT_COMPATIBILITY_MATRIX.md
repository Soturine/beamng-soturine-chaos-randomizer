# Current compatibility matrix

Published: **0.9.0 experimental prerelease**. Primary target: BeamNG 0.41
(source-checked against 0.41.0.0 build 332972). Minimum family: 0.39.

"Headless" means the command was seen working in the real 0.41 game without a
window. "Pending" means the owner has not tried it.

| Surface | Automated and source evidence | Real game |
| --- | --- | --- |
| Native Vue UI | SFC, module and style gates; host imports checked against the 0.41 export snapshot; mounted lifecycle tests | Pending |
| ScrSelect and input | official-component adapter and interaction tests | Pending |
| Chaos | generations, callback tokens, cardinality, rollback invariants | Headless |
| Vehicle DNA | schema 1 unchanged; limits sized from real cars; round trip, corruption and import tests | Headless |
| Events and Race | slot ownership, placement, Preview frame loop, empty-map formation | Headless; what is drawn is Pending |
| AI | command parity, Vehicle Lua mode probe, routes, laps, recorder and playback | Headless for the presets in the live results; rest Pending |
| Split-screen and occupants | every local player and seat presence protected | Headless with one player; two players Pending |
| Safety | ternary stable-evidence gate, bounded recovery | Headless |
| Registry and content | classified by the fields BeamNG writes; hidden content excluded | Headless: 127 models, 1,817 configurations |
| Multiplayer readiness | fail-closed authority; no BeamMP integration claim | Not applicable |
| i18n and locales | twelve complete catalogs, nine without native review; other languages show English | Pending |
| Persistence | settings schema 9, UI preferences 2, Vehicle DNA schema 1 | Headless; upgrade over real data Pending |
| Determinism | generator 6 and stable substream vectors | Automated only |
| Package | deterministic ZIP, checksum, manifest; extracted graph gates | Not applicable |
| PS5 | mods are not supported on PS5 | Not applicable |

The API-by-API rationale is in
[BeamNG 0.41 compatibility](../BEAMNG_0.41_COMPATIBILITY.md); earlier families
are in [0.40](../BEAMNG_0.40_COMPATIBILITY.md) and
[0.39](../BEAMNG_0.39_COMPATIBILITY.md).
