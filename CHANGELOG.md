# Changelog

All notable changes are documented here using [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.9.0] - 2026-12-24

### Added

- Nine languages: Deutsch, Français, Polski, Русский, Українська, Čeština, Svenska, Türkçe and 中文（简体）, besides English, Português (Brasil) and Español. The app follows the language of BeamNG, and the settings offer all twelve. The nine new ones still need a review by native speakers.
- Formations are chosen from small drawings that show your car and as many opponents as you asked for.
- Compact mode has its own controls for every tab and for each of the four steps of an event.

### Changed

- The whole interface was redrawn: one main action per screen, three tabs, and the settings behind the gear, which also brings you back to where you were.
- The garage is a grid of pictures with one button per car. Everything else about a car is one press away.
- Settings are closed sections that show their current choice. The language comes first.
- The app adapts when you drag its size, from 300 px on.
- Less waiting in the mod itself. Each part is read once instead of on every check, a car is not checked again while it stays the same, races and garages are written without rewriting the backup, and the interface no longer receives the parts of every opponent. In the same test in the game, reading parts fell from 6.0 to 1.1 s and writing files from 1.5 to 0.3 s. Most of what is left is the game loading vehicles.
- The website of the mod: <https://soturine.github.io/beamng-soturine-chaos-randomizer/>.

### Fixed

- The list for managing the cars on the map showed numbers instead of the names of the cars.

## [0.8.1] - 2026-12-24

Fixes from the first owner session of v0.8.0.

### Changed

- Opponents are named after their car, such as *Gavril D-Series*, in the lineup, the AI list and the world markers. The garage uses the same names. Names you type are kept.
- The Mod Manager shows the name, a description, the author, the version and a picture of the mod, instead of the file name and "Description unavailable".

### Fixed

- Position All left long vehicles out. Car sizes were never read in the real game, and slots were planned and checked by the reference node instead of the center of the car.
- A slot was accepted by the ground at its center only, so a rock or drop under one end pushed the car metres away. The ground under the whole car is checked now, and a nearby even place is used.
- Position All could put a car on top of another when the new places were close to the old ones. The cars were crushed before the start and then stood still with their AI on. They are now placed apart, and repaired at the same time.
- Saved cars could disappear after restarting the game, and the next save then replaced the file. One car with a long number in its settings was enough. Those cars are read again, and a file that cannot be read in full is copied aside.
- Some cars could not be saved at all because of the same long numbers.
- A saved car without an essential part, such as the engine, could not be restored: the final check never decided. A restore was also thrown away when the game was still loading parts at that moment.
- Since v0.7.3, the mod took the place of the game's own main file of English texts while it was active, and added two languages that do not exist, `pt-BR` and `es-ES`, to the list the game reads. It now has its own files in the folders of the game.
- Single player showed a warning that multiplayer synchronization was active.
- Scramble and Full Random ended with a verification warning only because optional parts were removed, which *Allow missing parts* asks for.
- The Race progress bar reached 100% when the first car was ready.
- A car that is not positioned or does not start now shows the reason, and counts in the warnings before the start.
- The race was not saved while cars were being positioned.
- The text of an orange button was hard to read under the pointer, and AI names ran into their status.

## [0.8.0] - 2026-12-24

BeamNG.drive 0.41 experimental prerelease. For the first time the package itself was run inside the real game, headless and with an isolated profile; most fixes below come from what that showed.

### Fixed

- Race could not generate any opponent while the player was in a car: every slot took the player's own vehicle as its target.
- Each new opponent briefly took the player and the camera. Background spawns now opt out of BeamNG's automatic seating.
- Vehicle DNA: a randomized car (110 to 130 KB) hit a 128 KB limit and could not be saved, and the library stopped at about ten cars. After such a failure, Save stored the previous car's DNA instead.
- Restore Exact refused DNA made by Scramble or Full Random: it compared parts before their parents were back, and demanded tuning values of parts no longer fitted.
- Good results were rejected or marked uncertain: air-cooled engines, electric to combustion swaps, slots of a replaced engine or bumper, and every empty optional slot.
- Tuning skipped alignment values that BeamNG declares from high to low, and one of them made a car impossible to save.
- A long loading freeze used up the time limit of an operation.
- Loop routes never looped, a start line counted as the finish, recorded routes teleported the car, and a refused start still sent commands.
- AI started while opponents were still being positioned made every one of them fail. The start is now refused with a message, and positioning again stops the cars first.
- With a shared finish, cars held behind the first one to arrive were never counted as finished.
- The AI destination marker ignored where the camera was looking.
- Content BeamNG hides from its own selector could be picked, as could trailer and prop configurations of a normal model.
- Unknown failures were shown as success, and several result codes had no translated message.

### Added

- AI: lap count, progress and finishing order, and a wait measured in simulation time, so pausing never expires it.
- Custom races can allow or exclude heavy machinery. Balanced races leave it out.
- `tools/live_run.py` runs the package in the installed game, headless, without touching the player's profile.

### Changed

- Target is BeamNG 0.41 and its hotfixes; the minimum stays 0.39.
- Race variety uses the class, body, fuel and drivetrain that vehicles really declare, and no longer favors well documented ones. The wheel-style rule is gone because no vehicle provides that data.
- Publishing the interface state no longer serializes the DNA library (173 ms per update with six saved cars, now none). Marking a favorite went from 500 to 31 ms.
- The vehicle index cache is gone: it wrote 13 MB, was never read back and froze the game for seconds.
- `main.lua` went from 9,968 to 917 lines and `apiAdapter.lua` from 1,596 to 19; coordinators and host modules hold the rest.
- The Lua suite is split by domain, runs in parallel, and reports each case.

## [0.7.12] - 2026-11-02

BeamNG.drive 0.40 compatibility experimental prerelease targeting BeamNG 0.40.4 (minimum 0.39), audited against the installed 0.40.4.0 (build 296339) source.

### Fixed

- Split-screen safety: occupancy now covers every `core_multiseat` player and `gameplay_seatOccupants` presence; Race delete, teleport and AI start refuse occupied cars, Chaos refuses cars shared with another player and the walking `unicycle` character, and unreadable occupancy is never treated as free.
- The 0.40 per-player config target (`core_vehicle_configTarget`) redirected the implicit part-manager API to another player's car; player writes are bound by ID when that target is foreign, and the foreign implicit read is refused instead of being used as verification evidence.
- AI mode confirmation probed GE getters BeamNG does not have, so every dispatch showed as running; the mode is now read from Vehicle Lua `ai.mode`, and Destination/Route confirm against `manual` (the old `traffic` mapping and its test were wrong).
- `resetManagedAI` had no control; Reset AI is in the Start step.
- `race_competitor_transfer_required` pointed to a transfer action that never existed.
- The release workflow hard-coded the v0.7.10 title (v0.7.11 was published under it); it now uses the notes heading.

### Added

- Recorded route: record the player's driven path with BeamNG's scriptai recorder (Vehicle Lua extension, bounded to 600 points) and replay it on opponents with `ai.driveUsingPath{script}`, each from its own slot. Replaces a per-NPC Recording toggle that switched the NPC's AI off and discarded the path.

### Changed

- `COMPATIBILITY.json` targets 0.40.4; the package check enforces the Runtime UI version contract instead of the literal string `0.39`.
- Runtime UI named imports are checked against a snapshot of the 0.40.4 host exports.
- The prerelease gate requires disclosure, not zero live failures: notes must repeat the live report's exact counts and disclose failed or blocked cases.
- The public AI list is a projection; route nodes no longer cross the UI bridge on every publish.
- Removed proven-dead Lua functions and unused export aliases; merged the duplicate model/configuration anti-repeat selectors; one Lua runner serves the suite and both benchmarks.

### Testing and live status

- 458 Lua cases (8 new for 0.40 contracts), 7 deliberate defects killed by them; Assertiva 0.10.1 and Derivanta-Engine 0.1.0 (M3) dogfood reports in `docs/assurance/`.
- v0.7.12 live BeamNG status starts **Pending owner validation**: 0 executed / 18 pending. No 0.40 session has run the mod yet.

## [0.7.11] - 2026-09-27

Live Preview and Events UI experimental prerelease targeting BeamNG 0.39.4.x, derived from the owner's v0.7.10 live session.

### Fixed

- The formation preview stored absolute positions and stayed where it was calculated; slots are now offsets in the anchor frame and follow the player or camera every frame (Custom stays fixed).
- `onPreRender` published the full application state from the render callback; it now only flags transitions and `onUpdate` sends a minimal Race diff. Full planning runs only on changes or after drift.
- The app shell could be scrolled out of view by focus changes, leaving a dark rectangle; the shell is clipped, guarded, and state-application failures show a recoverable root panel.
- A preview-only Race diff would have wiped the UI's placement state.

### Changed

- One Show/Hide formation preview that works before generation; preview and placement gates are independent; staging preview and its preference were removed from the UI.
- Setup no longer renders an empty competitor card; origin labels are short with helper text; pt-BR uses "prévia".

### Testing and live status

- Added contracts for anchor follow, a light render hook, deferred Race diff, the Formation preview flow, shell stability and root recovery.
- v0.7.10 owner results recorded: renderer visibility confirmed, preview follow, UI after preview, discoverability and origin label fit failed.
- v0.7.11 live BeamNG status starts **Pending owner validation**: 0 executed / 13 pending.

## [0.7.10] - 2026-09-27

Race stabilization and simplification experimental prerelease targeting BeamNG 0.39.4.x, derived from the owner's v0.7.9 live session.

### Fixed

- World Preview never drew because the renderer required `type(ColorF) == "function"` while BeamNG binds it as a callable class; bindings are injected, probed by calling them, and missing ones are named. The AI destination marker shared the bug.
- Race Custom inherited the previous preset's policy, rejected partial slots constrained later slots, empty pools failed without relaxation and recovery needed manual clicks; Custom now owns `customPolicy`, pools relax variety only, and slots retry then fall back to one verified official vehicle.
- A candidate rejected by Race policy after a completed run stayed in the world; it is now removed after proving operation ownership.
- Position All is one batch with parallel, settling-tolerant readback and a retry of only the failed slot.
- Formation neighbours were treated as overlaps, deforming Line/Grid even on empty maps.
- AI no longer refuses to start because another slot failed; results report how many NPCs started.

### Changed

- Events redesigned into Setup, Formation, Behavior and Start with progressive disclosure; readiness is canonical in Lua and presented by the UI.
- `npm run verify` replaces overlapping gates; packaging no longer re-runs tests; manifest v4 describes the artifact and its live evidence.
- Removed the legacy lineup facade, unused playground/contact modules, separate lineup storage, duplicate Preview code and payloads, and orphaned translations/CSS.

### Testing and live status

- Added contract tests for the Preview frame loop with engine-like bindings, pool relaxation, recovery, discard authorization, Custom policy, canonical readiness, batch placement, empty-map formation geometry and the Events UI flow.
- v0.7.10 live BeamNG status starts **Pending owner validation**: 0 executed / 15 pending.
- v0.7.9 owner results are recorded as history: Preview visibility and Position All failed; Behavior cases were blocked.

## [0.7.9] - 2026-08-30

Race end-to-end stabilization experimental prerelease targeting BeamNG 0.39.4.x.

### Fixed

- Restored AI quick-preset command parity and contained command rejection inside the Behavior view.
- Reconciled explicit Race removal into an idempotent non-ready tombstone while preserving fail-closed unknown-binding cleanup.
- Separated formation origin from heading, defaulted participating-player layouts to the player frame and protected player-bound clearance.
- Preserved Line/Grid geometry through bounded rigid-group translation/spacing before explicitly degraded per-slot fallback.
- Added one bounded fast reposition transaction with progress, readback, cancellation and harmless repeated-click behavior.
- Routed read-only world Preview primitives through the BeamNG render callback and kept data readiness separate from a drawn frame.
- Required physical placement, drivability and capability for AI eligibility and retained partial startup evidence.
- Expanded generic Balanced ICE/EV/control/nested dependency recognition without accepting undrivable candidates.
- Contained long Participation labels at narrow AppHost widths and separated contaminated external-clock samples from overruns.

### Testing and live status

- Added command-parity, cleanup/tombstone, formation/frame/geometry, Preview adapter, AI eligibility, Balanced dependency, responsive UI and telemetry regressions.
- v0.7.9 live BeamNG status starts **Pending owner validation**: 0 executed / 15 pending. The v0.7.8 owner failures remain historical evidence and are not inherited as passes or failures for this release.

## [0.7.8] - 2026-08-23

Owner-live v0.7.7 findings stabilization experimental prerelease targeting BeamNG 0.39.4.

### Fixed

- Made default normal App height content-driven and long status actions responsive while retaining explicit AppHost sizing and compact mode.
- Normalized Preview slots, legacy formation values and smart-select inputs before Runtime UI consumers.
- Added deterministic bounded safe-placement alternatives for blocked, missing-ground and excessive-slope candidates, with player-safe generation staging.

### Changed

- Projected final parts/tuning/paint evidence from the authoritative coverage ledgers into compact status and full Details.
- Exposed bounded placement attempts, rejection summaries/samples, fallback depth, exhaustion and duration without making Preview rendering a generation prerequisite.
- Naturalized Preview/staging language across pt-BR, en-US and es-ES.

### Testing and live status

- Added Lua solver recovery/budget/determinism regressions and mounted UI tests for content sizing, legacy/malformed Formation payloads, real smart-select normalization, narrow status and ledger-derived details.
- Owner live validation on BeamNG 0.39.4.0.20972 / Direct3D 11 executed five of seven cases: 0 passed, 5 failed and 2 remained pending.
- Maximum Chaos generation, Move Up/Down, physical Remove and sequential placement showed partial functionality, while Balanced usability, cleanup after explicit removal, player-relative/group-preserving formation, visible Preview, AI quick presets/end-to-end movement and narrow Participation layout failed their observed acceptance paths.

## [0.7.7] - 2026-08-13

v0.7.6 live-findings stabilization experimental prerelease targeting BeamNG 0.39.4.

### Fixed

- Canonicalized Garage entry shapes before Saved/Compare/filter consumers.
- Minted fresh blank-seed Race episodes while keeping explicit/Repeat determinism.
- Reconciled prior exact Race-owned lineups and made managed regeneration an atomic source-to-candidate handoff with stable cardinality.
- Decoupled physical placement and forward staging from World Preview renderer availability.
- Corrected Balanced warning-only acceptance and Mods Showcase zero-pool preflight with structured policy/eligibility causes.
- Replaced the dead global Details CTA with a shared scoped diagnostic drawer.

### Changed

- Unified slot, generation, seed, concrete vehicle, managed handle and placement lineage; cleanup/movement require exact ownership and local authority.
- Split generation, placement, drivability and AI readiness, including command dispatch/readback evidence.
- Made canonical order observable downstream and made preview capability, fallback data and drawn visibility independent.

### UI/UX and localization

- Added localized scoped compatibility dismissal, useful preview fallback, human normal-flow labels and typed Race recovery messages.
- Improved long-label behavior and safe per-tab normal sizing across 320-720 px without changing explicit compact mode.

### Testing and live status

- Added Garage-shape, seed-intent, lineage/atomic replacement, preset/readiness, renderer-free placement, ordering, Details and three-locale width regressions.
- Live BeamNG 0.39.4.x status: **Pending owner validation** (0 executed / 11 pending).

## [0.7.6] - 2026-08-11

Live-findings stabilization experimental prerelease targeting BeamNG 0.39.4.

### Fixed

- Prevented AppHost normal geometry from self-collapsing through intrinsic child measurement feedback.
- Made preview/staging retries use fresh attempt IDs and generations; stale, duplicate, cancelled and superseded callbacks remain inert.
- Made recoverable Events failures persist until Retry, Dismiss, success or clear, and classified persistence/spawn/bind/reload causes explicitly.
- Required a successfully drawn marker frame for Preview visibility and removed the legacy fallback that could silently claim readiness.

### Changed

- Separated terminal outcome, applied state, verification confidence and failure kind; compatible skips and unknown probes no longer imply an incomplete mutation.
- Centralized Race preview enums and the executable localization/product termbase.

### Performance

- Batched coherent Full Random part writes and exposed batch/write/prevented-reload metrics. No live performance improvement is claimed.

### UI/UX

- Added explicit normal and compact layouts per tab, safe normal minima, container-based sizing and clearer Events/Behavior next actions.
- Kept lock management secondary and presented applied parts, tuning and paint separately from skipped optional choices.

### Events

- Added durable Position blocked/staging-unsafe recovery, bounded planned scheduler progress, typed persistence retry and immediate player-focus restoration before background nomination.
- Preserved accepted slot ownership, read-only previews and Stop AI/owned-NPC cleanup boundaries.

### Runtime

- Extended phase-aware semantic watchdog coverage for first load, bind, reload and engine waits.
- Added stable spawn, bind, reload and persistence terminal codes plus adversarial ownership/callback property tests.

### Localization

- Preserved Soturine's Chaos Randomizer, Chaos Randomizer, Seed, DNA, HUD and AppHost as canonical terms.
- Kept raw phase codes/backend English prose out of normal translated status presentation.

### Branding

- Replaced the prior geometric fox with generated transparent 1024/256/64 PNG variants and a derived selector image.
- Added automated PNG signature, RGBA, alpha, dimension, import and package checks.

### Testing

- Added AppHost 50-cycle, Events retry, renderer false/throw/toggle, scheduler/persistence, outcome, watchdog, i18n, branding, batching and 64-sequence ownership regressions.
- Live plan contains 54 owner cases bound to the exact downloaded published ZIP.

### Known limitations

- Live BeamNG 0.39.4 gameplay, rendering, controller, safe-zone/scale, language, third-party content and performance validation is pending owner execution.
- Pega-Pega/Tag is foundation-only; Infection, party modes, BeamMP and broad coordinator decomposition remain future work.

### Live validation status

- 0 executed / 0 passed / 0 failed / 54 pending / 0 blocked.
- Status: **Pending owner validation**.

## [0.7.5] - 2026-08-09

Post-v0.7.4 live-findings experimental prerelease targeting BeamNG 0.39.4.

### Fixed

- Separated terminal outcome from verification confidence and made committed
  success immutable to late warnings.
- Made watchdog liveness phase-aware and semantic; callback noise cannot renew
  progress and engine waits are distinct from confirmed stalls.
- Restored Race player focus on spawn/switch, applied initial owned staging,
  contained slot cleanup, storage failures and Planned scheduler recovery.

### Changed

- Stable unusual vehicles can be accepted by Mods Showcase while runtime
  integrity and ownership remain strict.
- Formation values use stable codes and Preview visibility now requires a
  successfully rendered marker frame.

### Performance

- Full Random exposes reload/readback/repair/tuning counts, phase durations,
  semantic progress and duplicate activity, with four parts reloads and one
  repair as hard bounds. No live performance improvement is claimed.

### Race

- Persistence checkpoints are transactional and retryable; failed DNA is
  dropped, accepted slots are immutable, spectator totals exclude the player,
  and an idle active lineup schedules or explicitly closes its next slot.

### Preview

- Added disabled, data-ready, renderer-unavailable, render-error, visible and
  stale states plus preference on/off/on round-trip coverage.

### AI/Playground

- Aligned adapter/UI support for Destination, Route, Follow, Chase, Flee,
  Traffic and Roam; added Follow, Convoy, Chase, Flee, Traffic, Roam and Swarm
  presets. Contact and Tag state-machine foundations ship without a Tag button.

### UI/UX

- Renamed the normal Race destination to Events, introduced Setup, Formation,
  Behavior and Start, moved technical AI controls into advanced disclosure,
  used intrinsic content height and removed viewport-relative popup sizing.

### Localization

- Added localized outcome/Preview/formation/AI states and a terminology policy
  preserving Seed, DNA, Preview, Grid, Preset and Mod in pt-BR contexts.

### Multiplayer readiness

- Added owner/network/environment identity and fail-closed authority checks.
  BeamMP integration is not included or claimed supported.

### Testing

- Added live-derived outcome, watchdog, budget, renderer, focus, staging,
  retention, persistence, scheduler, AI, contact, authority, i18n and layout
  regressions. Automated evidence remains separate from live evidence.

### Known limitations

- Tag is foundation-only. BeamMP adapters and broad coordinator decomposition
  remain future work.
- Renderer, controller, UI-scale/safe-zone, gameplay, third-party vehicles and
  performance require the exact published ZIP in BeamNG.

### Live validation status

- 0 executed / 0 passed / 0 failed / 47 pending / 0 blocked.
- Status: **Pending owner validation**.

## [0.7.4] - 2026-08-08

Live-derived stabilization experimental prerelease targeting BeamNG 0.39.4.
Automated validation is recorded separately; live gameplay remains **Pending
owner validation** against the downloaded GitHub asset.

### Fixed

- Replaced global world-count inference with transaction-aware expected
  additions/removals, accepted IDs and ownership evidence for Random Car and
  same-ID Scramble.
- Preserved proven commit outcomes through late diagnostics and split Safety
  into runtime integrity, drivability, chaos acceptance and fluid-evidence
  states; pending/unknown evidence is non-destructive.
- Restored player focus immediately after Race background spawn, retained
  accepted competitors across later slots, contained slot failure and rejected
  failed or invalid DNA before lineup persistence.
- Corrected lock classification precedence so specific leaf evidence wins over
  generic ancestry.

### Changed

- Added read-only generation-staging and final-grid world overlays with
  footprint, safety margin, heading, slot state and actual/fallback bounds.
- Made the Vue app responsive to measured AppHost width and simplified Garage,
  lock management, Race summaries, policy disclosure, compact content and idle
  status.
- Added human labels and complete en-US/pt-BR/es-ES catalog entries for new
  preview, placement, lock and Race presentation.

### Performance

- Bounded reload/readback/repair churn and published purpose-specific counts,
  durations and longest-step metrics. This is automated evidence, not a live
  FPS or latency claim.

### Race

- Enforced player/slot focus isolation, accepted-slot physical ownership,
  slot-local failure, validated ready DNA, policy-aware chaotic acceptance,
  exclusive staging and physical counters.

### UI

- Covered AppHost widths 320–720 px, 50 compact cycles on all tabs, drawer
  dismissal, SmartSelect bounds/input, human Garage cards and removal of the
  persistent idle `Ready` footer.

### Compatibility

- Reviewed the official combined BeamNG 0.39.3/0.39.4 notes, including HUD UI,
  `BngSmartSelect`, `driveInLane`, JBeam description, ZIP encoding and Intel
  D3D12 VRAM/OOM notes. BeamNG 0.39.4 remains the primary release target.

### Testing

- Added transaction-interference, Safety decision, reload-budget, Race
  focus/retention/failure/DNA, preview no-mutation, classifier, app-width and
  mounted progressive-disclosure regressions.

### Known limitations

- AppHost placement, controller/UINav, safe zones/scaling, renderers,
  third-party vehicles, gameplay and performance remain live-pending.
- `main.lua` and `apiAdapter.lua` decomposition remains v0.8.0 debt.

### Live validation status

- 0 executed / 0 passed / 0 failed / 48 pending / 0 blocked.
- Status: **Pending owner validation**.

## [0.7.3] - 2026-08-07

Experimental prerelease targeting BeamNG 0.39.4. Automated validation passed;
real gameplay remains **Pending owner validation** until the owner executes the
downloaded GitHub release ZIP.

### Fixed

- Replaced native selects with `ScrSelect` over BeamNG `BngSmartSelect` and
  normalized map/array state before Vue components consume it.
- Added app/tab/Race-step error boundaries, scoped status expiry/deduplication,
  translated structured progress, real compact content, human lock labels, and
  accurate Race configured/opponent/ready/failed/cancelled counters.
- Bound callbacks to operation, generation, phase, expected vehicle, slot, and
  one-time consumption; stale callbacks and recycled IDs are side-effect free.
- Enforced one temporary/one accepted target for single-target Chaos, zero
  spawn/replacement for Scramble, and exclusive physical ownership per Race slot.
- Made Safety decisions ternary and bounded so UNKNOWN evidence cannot authorize
  destructive cleanup or rollback.

### Changed

- Race publishes explicit selection/spawn/bind/randomize/validate and terminal
  outcomes, including partial, failed, and cancelled lineups.
- Progress is a monotonic structured protocol projected and translated by Vue.
- `VERSION` is canonical and a synchronization gate checks package, mod, Lua,
  and UI metadata.
- Declared license is consistently Apache-2.0. Unused Sass and duplicate/dead
  helpers were removed.

### Performance

- Heavy phases are cooperative and bounded by centralized short operation/phase/
  slot limits and a semantic watchdog. Automated mounted UI latency remains
  below its synthetic 50 ms p95 budget; no live FPS or latency claim is made.

### Compatibility

- Primary target is BeamNG 0.39.4, with 0.39.2.1 retained as historical failure
  evidence. `0.39.4 changelog not yet publicly documented at implementation time`.
- Added packaged en-US, pt-BR, and es-ES BeamNG locale metadata plus sanitized
  fixtures for registry/config identity, subgroups, metadata change, JBeam
  descriptions, instability, spawn refusal, ID reuse, memory classification,
  and managed AI `driveInLane` state.

### Documentation

- Replaced release-specific README/architecture guidance with stable system
  documentation, current compatibility and troubleshooting guidance, versioned
  release notes, and an owner evidence template.

### Testing

- Added 0.39.4 fixture consumption in Lua, JavaScript, and Python; fault/callback,
  status, compact, select, boundary, Race ownership, package locale, license,
  and version synchronization gates.

### Known limitations

- AppHost outer-frame layout, safe areas/scaling/alignment, controller input,
  renderers, third-party vehicles, and gameplay require live owner evidence.
- `main.lua` and `apiAdapter.lua` decomposition is future v0.8.0 work.

### Live validation status

- 0 executed / 0 passed / 0 failed / 61 pending / 0 blocked.
- Status: **Pending owner validation**.

## [0.7.2] - 2026-08-03

Rescue prerelease for Runtime UI rendering, bounded Chaos transactions, Race
slot isolation, stability limits, and automatic Spanish localization.

### Added

- Pure runtime CSS plus source, ZIP, and downloaded-package style graph gates.
- Real mounted Vue Test Utils/jsdom tests covering 100 mount cycles,
  subscription cleanup, resize coalescing, local tab changes, domain diffs, and
  p95 latency budgets.
- Complete `es-ES` catalog, BeamNG locale mapping, manual override, return to
  auto, persistence, and migration coverage.
- Cooperative Race scheduling, watchdog telemetry, explicit binding states,
  cardinality evidence, and stale-callback counters.

### Fixed

- Bind Random Car and Full Random to one accepted concrete target; keep
  Scramble on the same concrete vehicle without spawn or replacement.
- Give each Race slot its own target, derived seed, deadline, and ownership set;
  background writes no longer use the player vehicle as staging.
- Preserve accepted Race competitors across partial failure and clean only the
  temporaries owned by the failed or cancelled operation.
- Restore the compact v0.6.9 visual hierarchy in native Vue without treating
  that historical release as gameplay-approved.

### Validation

- Automated validation is required by the experimental prerelease gate. Live
  BeamNG 0.39.2.1 validation remains **Pending owner validation**: 0 executed,
  0 passed, 0 failed, 138 pending, 0 blocked.

## [0.7.1] - 2026-08-02

Focused P2 hotfix for the native Runtime UI Vue module graph. Automated source
and extracted-ZIP graph validation passed. Subsequent owner validation proved
that Vue mounted and pt-BR loaded, but Runtime styling, usability, UI latency,
Full Random, Race generation, ownership/cleanup, and stability failed.

### Fixed

- Replace directory-style store imports with explicit `stores/index.js` paths.
- Add explicit, case-correct extensions to every project-local Vue,
  JavaScript, JSON, and SCSS import while preserving host runtime aliases.
- Prevent recurrence with a cross-platform, case-sensitive module graph
  validator integrated into CI, packaging, and prerelease gates.

### Validation

- Validate 193 references with zero directory imports, missing modules, case
  mismatches, initialization cycles, or named-export errors in source and ZIP.
- Preserve the v0.7.0 live outcome as 1 Executed / 0 Passed / 1 Failed /
  0 Pending / 81 Blocked after the HUD failed to mount on a `/stores` 404.
- Define 97 owner-executed v0.7.1 cases. Mounted Vue component tests are not
  implemented, and automated cleanup cycles are not described as AppHost runs.

## [0.7.0] - 2026-08-02

Experimental P2 architecture prerelease. Automated validation passed, but its
first live case failed before the HUD mounted with
`404 /ui/modules/apps/soturineChaosRandomizer/stores`; the other 81 cases were
blocked.

### Added

- Native Runtime UI Vue app with 55 focused SFCs, nine domain/UI stores,
  centralized command bridge, versioned full/diff protocol, and deterministic
  stale/gap recovery.
- English and Brazilian Portuguese catalogs with game-locale default, English
  fallback, interpolation, pluralization, and locale-aware numbers.
- Scoped UINav, keyboard/controller navigation, semantic dialogs, visible focus,
  high-contrast behavior, reduced motion, and tab-specific compact summaries.
- Lua UI protocol, command router, state projector, UI-preference schema, and
  legacy Race Policy migration.
- Feature-parity fixtures, Vue compiler validation, lifecycle/layout 100-cycle
  tests, and native Vue packaging/security gates.

### Changed

- The real minimum version is now BeamNG.drive 0.39. The native `app.vue` is the
  only packaged runtime frontend; v0.6.9 remains the last Angular/0.38.6 release.
- Settings schema advances from 8 to 9 for persisted locale and Race Policy UI
  preferences. Vehicle DNA schema and generator version do not change.
- Garage restore/delete/non-exact actions use accessible confirmation dialogs;
  metadata editing includes rename without browser prompts.
- Compatibility metadata advances to schema 2 and records the no-fallback
  decision explicitly.

### Preserved

- Every P0 compatibility, lifecycle, ownership, data-integrity, and safety
  contract.
- Every P1 profiling, budget, cache, indexing, dirty-diff, polling, diagnostic,
  AI confirmation, and deterministic seed contract.

## [0.6.9] - 2026-08-02

Experimental P1 performance prerelease. Automated validation passes; all 64
live BeamNG performance cases remain Pending owner validation.

### Added

- Opt-in bounded runtime profiling for 18 required stages with circular sample
  windows, count/total/min/max/mean/last, p50/p95/p99, reset/export, and optional
  `timeprobe`, `gcprobe`, and `luaProfiler` capability reporting.
- Configurable idle, busy, Race, UI publish, and index-chunk budgets with
  amortized diagnostics that never cancel an operation.
- Low-GC vehicle iteration with safe fallback, owned reusable buffers, OOBB XYZ
  dimension reads, generation-keyed dimension cache, and invalidation on
  destruction/replacement/config changes.
- Versioned persistent registry cache with compatibility fingerprint, checksum,
  size/privacy validation and last-valid atomic restoration.
- Incremental cancellable/restartable catalog indexing, dirty/diff UI publishing,
  diagnostics aggregation, adaptive polling, and AI mode readback confirmation.
- Reproducible 11-scenario synthetic Lua benchmark matrix plus explicit 1/4/8/12
  Race and seed regression vectors.

### Changed

- Progress uses debounced partial UI events instead of rebuilding the full state
  on each update; full state remains available at mount and explicit request.
- Managed AI work is distributed across frames, prioritizes due confirmations,
  and falls back honestly when mode readback is unavailable.
- Owned orphan cleanup uses a bounded queue/batch budget rather than repeated
  world enumeration; repeated diagnostics retain aggregate evidence.
- Settings schema advances to 8 for profiling and frame-budget preferences.

### Preserved

- Chaos, Garage, Race, Race Policy, Vehicle DNA/replay, seed generator version 6,
  compatibility metadata semantics, and the Angular compatibility host.
- Vue migration, internationalization, and architectural modernization remain
  P2 for v0.7.0; a fresh compatibility audit remains scheduled after v0.7.0 and
  the BeamNG 0.39.x hotfix cycle.

## [0.6.8] - 2026-07-29

Experimental prerelease for BeamNG.drive 0.39 compatibility. Automated
validation passes; all 60 live BeamNG cases remain Pending owner validation.

### Added

- Central `COMPATIBILITY.json`, runtime version classification, bounded registry
  readiness/retry states, atomic index replacement, and explicit UI diagnostics.
- Case-preserving physical paths separated from lowercase comparison identity,
  traversal rejection, registry model/config keys, technical IDs, families,
  display groups, and data-driven aliases.
- Evidence-based spawn/replacement transactions with before/after world IDs,
  returned-object evidence, explicit acceptance, cardinality checks, and
  ownership-scoped cleanup.
- Settings schema 7, last-known-good settings/lineup backups, verified readback,
  rollback, migration fixtures, and a structured migration report.

### Changed

- Legacy Angular remains the packaged HUD App and is explicitly hosted by the
  BeamNG 0.39 runtime Vue UI; resize/timer/observer teardown is bounded.
- Low-memory spawn denial, temporary registry state, unknown isolated failure,
  uncorrelated destruction, and placement pressure never blacklist content.
- AI always sends `driveInLane` explicitly and records a failed initial command
  as failed rather than started.
- Release manifests derive compatibility from the central metadata and expose
  the full v0.6.8 deterministic artifact contract.

### Fixed

- Preserve a valid content cache during partial/empty registry reads and rebuild
  only from a complete model/config snapshot.
- Avoid translated display labels in technical selection, seeds, DNA identity,
  locks, Race policy, and compatibility matching.
- Make conflict detection warning-only for BeamLR, Driver Assistance, other
  randomizers, and multiplayer vehicle synchronization.

## [0.6.7] - 2026-07-27

Experimental prerelease for owner validation. Automated validation passes;
all 48 live BeamNG cases remain Pending.

### Added

- Independent Chaos, Race, and Garage operation generations with vehicle
  ownership, callback tokens, terminal invalidation, and orphan cleanup.
- Explicit Race participant semantics, derived per-slot RNG domains, dynamic
  formations, dimension-aware spacing, preview-before-confirm Placement, and
  a focus command for spectator competitors.
- Per-tab expanded/compact sizing, tab-specific compact controls, bounded Race
  lists/policy, and non-sticky Details restoration.

### Changed

- Safety reports `VALID`, `INVALID_CONFIRMED`, or `UNKNOWN_OR_PENDING`.
- Race policy remains fully configurable and now persists through UI lifecycle
  and lineup export/import with visible preset/custom state.
- Release manifests use the versioned required asset name and contain explicit
  automated/live validation summaries.

### Fixed

- Prevent Chaos actions from consuming pending Race slots or resuming Race
  generation afterward.
- Enforce one accepted replacement for Random Car/Full Random, same identity
  for Scramble, idempotent rollback, stale-callback rejection, and bounded
  session quarantine for invalid configurations.
- Repair Race staging terminal states, cancel scope, retained-ID Placement, and
  narrow-area fallback without accumulating invisible managed vehicles.

## [0.6.6] - 2026-07-27

Experimental prerelease published for additional owner live validation.
Automated validation is separate from the 99 Pending interactive cases.

### Fixed

- Separate five baseline meanings and prefer the last accepted generated state.
- Require stable generation/ID-bound parts, tuning, powertrain and energy reads.
- Give evidence-backed critical protection precedence and surgically repair
  exact dependency paths before full rollback.
- Guard exposed engine-fluid tuning and verify real combustion thermal oil
  evidence with a bounded vehicle-VM probe.
- Generate persistent independent Race targets, preserve the player vehicle,
  validate unique IDs, and make Placement reorder/reposition retained vehicles.
- Warn about detected BeamLR/Driver Assistance conflicts without disabling them.
- Replace the ambiguous mark with an original fox SVG and transparent raster set.

## [0.6.4] - 2026-07-27

Live Lifecycle, Read-back Convergence, Safety Policy, Responsive UI, and
Evergreen Documentation hotfix. This is an Experimental prerelease for owner
validation; automated evidence passes, while the exact 110-case BeamNG plan is
0 executed / 0 passed / 0 failed / 110 pending / 0 blocked.

### Fixed

- Observe the player part-manager configuration and ID-specific vehicle-manager
  bundle independently, select the coherent matching evidence, and accept a
  state already applied without requiring spawn/reload callbacks.
- Keep logical target intent separate from concrete IDs through replacement,
  reload, object recreation, late/duplicate callbacks, and stale-generation
  rejection. Polling and deadlines remain driven by GE `onUpdate`, not pause
  toggles or simulation time.
- Report explicit terminal outcomes (`success`, `partial_success`, preserved
  failure, explicit rollback, cancellation) while preventing uncertainty alone
  from restoring stock or a previous vehicle.
- Classify combustion fuel separately from electric, nitrous, pressure,
  hydraulic, unknown storage, and normal tuning. Confirmed sub-floor fuel is
  corrected; unavailable or ambiguous correlation becomes a non-destructive
  warning.
- Treat documented BeamNG `coreSlot` absence and proven lost functional roles
  as fatal. Optional absence, Allow Missing, and non-standard/incomplete mod
  `required` metadata are classified honestly without false rollback.
- Replace inferred sticky window height with explicit auto/user size modes,
  post-render tab measurement, programmatic-resize debounce, and collapsed-mode
  precedence. Settings→Chaos now shrinks in automatic mode.
- Replace the rejected mark and old car/banner icon with an original friendly
  flat fox shared by the header SVG and 250×120 app PNG; preserve the orange
  slider fill and endpoint behavior.

### Documentation and validation

- Record the actual v0.6.3 owner-reproduced failures without inventing run
  counts or environment details.
- Expand the README into an evergreen user and maintainer guide.
- Add versioned lifecycle investigation, fuel/parts policy, UI validation,
  requirements, regression, automated, live, research, and release audits.
- Add multi-source read-back, callback-order, no-callback public-flow,
  uncertain fuel, unavailable energy read-back, optional/mod missing parts,
  core-slot, UI tab-cycle, manual resize, collapsed mode, and slider endpoint
  regressions.

### Compatibility

- Settings schema 6, Vehicle DNA schema 1, generator 6, `SCR6` seeds, and the
  legacy Lineup facade remain compatible.
- Compatibility with third-party content and future BeamNG builds remains best
  effort and evidence-based; uncertainty is disclosed rather than promoted to
  proof.

## [0.6.3] - 2026-07-27

Lifecycle identity, dynamic discovery, fuel safety, UI, architecture, and
release-evidence candidate. This is published as an Experimental pre-1.0
prerelease so the owner can test the exact asset. Automated tests pass; live
BeamNG validation is **0 executed / 0 passed / 0 failed / 110 pending / 0
blocked — Pending owner validation**.

### Implemented

- Separate the logical operation target from concrete vehicle candidates and
  promote an ID only after coherent player/model/configuration validation.
- Rebind recreated IDs atomically, reset concrete ownership at reload
  boundaries, reject stale generations, and perform a final unbound read before
  timeout recovery.
- Discover tuning variables through bounded fixed-point rescans, including
  metadata revisions, disappearing variables, clamps, malformed metadata, and
  explicit correlation groups.
- Classify energy storages from multiple metadata signals and enforce a
  verified 10% floor only for combustion fuel before final validation and DNA
  capture.
- Collect bounded p50/p95/p99/max telemetry for runtime subsystems without
  unbounded per-frame storage.
- Add state-machine properties, lifecycle regressions, dynamic tuning, fuel,
  UI calculation, architecture, orphan-module, CRC, and release-gate tests.

### Changed

- Restore the v0.6.1 fox asset, a real orange slider fill, and content-measured
  app sizing protected from resize feedback loops.
- Make Race the canonical manager behind a legacy Lineup facade.
- Remove the unused tuning randomizer, share CRC32, and share only the common
  operation/target binding context between coverage ledgers.
- Reorganize usage documentation as evergreen guides and archive prior release
  test evidence by version.
- Bind release manifests to explicit live executed/passed/failed/pending counts.
- Split the Experimental prerelease gate, which permits honest Pending owner
  validation, from the strict live-validated gate, which still requires exact
  artifact identity and zero Pending/Failed/Blocked cases.

### Validation

- Source behavior is covered by automated Lua, Python/static, JavaScript,
  JSON/schema, architecture, workflow, and package checks.
- The exact final counts, artifact bytes, checksum, and manifest are recorded in
  the v0.6.3 validation documents when the candidate is built.
- No v0.6.3 gameplay, rendering, physics, mod-compatibility, or performance run
  has been executed in BeamNG in this workspace.

### Known Issues

- The published v0.6.3 candidate reproduced live failures at 22% target
  tracking and 57% parts-reload waiting, including pause/unpause dependence.
- Non-critical fuel/read-back uncertainty and optional/mod/not-ready parts could
  trigger destructive recovery to stock or a previous state and discard a
  usable randomized result.
- Settings height could remain sticky after returning to Chaos; the fox mark
  was rejected by the owner; and the README was insufficient as an evergreen
  user/maintainer guide.
- These observations occurred outside the formal 110-row matrix, so missing
  attempt counts and environment details are explicitly not invented. See
  `docs/testing/v0.6.3/KNOWN_LIVE_FAILURES.md`.
- Compatibility remains best effort for third-party content and future BeamNG
  builds; malformed or insufficient metadata can yield an honest partial or
  unsupported result.

## [0.6.2] - 2026-07-27

Gameplay Lifecycle, Recovery Integrity, Full Feature Audit & UI Polish Hotfix.
This remains an Experimental pre-1.0 prerelease with best-effort mod support.
Automated/installed-source evidence passes; the exact 80-case live BeamNG plan
is 0 Passed / 0 Failed / 80 Pending / 0 Blocked, so gameplay fixes are not
claimed as interactively validated.

### Fixed

- Build one coherent exact-ID verification observation and reject a target that
  changes during the read instead of mixing player/object/global-config views.
- Confirm operation ownership before mutable parts-tree convergence and bind all
  parts, tuning, paint, DNA and completion work to operation/phase/target/
  recovery generations.
- Keep wall-clock housekeeping, Cancel, deadlines, watchdog, diagnostics, stale
  callback/timer cleanup, player-loss handling and Busy release active in every
  phase, including `dtSim == 0`.
- Separate original/candidate/readable/completed-good/recovery snapshots; gate
  completed-good promotion on final readback, closed ledgers and zero pending
  work; invalidate every old plan before recovery.
- Add six bounded recovery tiers, candidate/state fingerprints and terminal
  cycle detection so old clean/randomized states cannot be restored forever.
- Isolate operation and retry entropy domains while preserving fixed seed,
  replay, restore and single-option behavior.
- Expose terminal Race Cars, Placement and Drive controls plus honest available,
  degraded, unavailable and unsupported capability reasons.
- Remove Chaos dead space, dynamically size the host, bind slider fill/endpoint
  geometry to its exact percentage and replace the fox with a compact symmetric
  local SVG.

### Audited

- Audit every public Chaos, Garage, Vehicle DNA, Compare, Share, Race Cars,
  Placement, Drive/AI Director and Settings action, including adapter and
  capability dependencies.
- Register all 95 mandatory v0.6.2 mappings; the suite contains 319 unique Lua
  functions/executed cases and 4,031 Lua assertions before final packaging.
- Record 80 exact live-game cases separately and preserve the eight reproduced
  v0.6.1 lifecycle regressions as historical Failed evidence.
- Preserve Vehicle DNA schema 1, generator 6, `SCR6` seeds, v0.6.0/v0.6.1 saved
  data and legacy `lineup` storage/API reads.

## [0.6.1] - 2026-07-26

Runtime Lifecycle, Race Workflow & Compact UI Hotfix. Experimental pre-1.0
release with best-effort mod support. Automated validation passes; live v0.6.1
gameplay/UI validation remains 0 Passed / 0 Failed / 50 Pending / 0 Blocked.

### Fixed

- Decouple target identity, reload polling, bounded part-tree reads and
  wall-clock deadlines from simulation pause/`dtSim`, while keeping Busy,
  cancellation, stale-callback rejection and recovery generations terminal.
- Prevent recovery from promoting clean/intermediate snapshots, replaying old
  tuning/paint plans, cycling automatically, or writing to another vehicle.
- Refresh entropy for automatic clicks, retain fixed-seed reproducibility,
  avoid immediate Random Car repeats when alternatives exist, and quarantine
  failed candidates without counting recovery as a new result.
- Move Race competitors through explicit Selecting, Loading, Randomizing and
  Verifying phases into bounded terminal states; make all three presets apply
  real policies.
- Reset legacy persistent locks, default Remember locks to Off, and default to
  Random every run unless a fixed seed is explicitly selected.
- Correct the Chromium Chaos range track/thumb geometry and minimum control
  sizing for the compact panel.

### Changed

- Consolidate public navigation into Chaos, Garage, Race and Settings. Garage
  contains Saved/Compare/Share; Race contains Cars/Placement/Drive.
- Move seed and lock controls out of Chaos; remove ambiguous C/S header buttons;
  use only materially distinct Collapsed and Expanded layouts at 340×320.
- Add a lightweight, local, decorative fox SVG to the orange header.
- Keep schema-1 Vehicle DNA, generator 6, `SCR6` seeds and legacy Lineup data
  compatibility; public documentation now calls that workflow Race/Race Cars.

### Tests

- Register all 76 mandatory v0.6.1 mappings and expand the Lua suite to 304
  cases. The local suite is 44/44 Python tests, including 304/304 Lua cases.
- Publish an exact 50-case interactive plan and report all 50 as Pending; no
  harness result is promoted to gameplay evidence.

## [0.6.0] - 2026-07-24

Experimental pre-1.0 release. Automated validation passes; real BeamNG gameplay
validation remains 0 Passed / 0 Failed / 60 Pending.

### Added

- Full Coverage slot/tuning/paint ledgers with Chaos-100 terminal
  classification, bounded convergence, scoped rollback/quarantine, and honest
  Completed/Partial results.
- Sequential Chaos Lineup, data-only schema/import/export, independent episode
  substreams, variety/acceptance rules, incremental checkpoints, and failure
  actions.
- Spawn Director formations/custom point, audited headings, spatial preview,
  stable DNA read-back, and generation-bound managed vehicle registry.
- Capability-gated AI Director, NavGraph Destination/Route, real-target
  Chase/Follow/Traffic, route editor, stagger, arrival/stuck policies, and
  compact director controls.

### Fixed

- Separate target identity from parts-tree convergence and prevent a mutable
  parts fingerprint from retargeting vehicle writes.
- Derive Busy from an explicit phase machine; separate real/simulation clocks;
  preserve housekeeping during target waits; expose progress watchdog,
  simulation-resume, cancel, details, and diagnostics states.
- Bind callbacks, timers, mutation plans, and coverage ledgers to operation,
  phase, and target generations; invalidate them before recovery and block old
  parts/tuning/paint writes from recovery targets.
- Separate original, candidate-base, current-target, recovery-target,
  last-readable, and last-completed-good snapshot roles.

### Compatibility

- Use generator 6 and `SCR6-...` while preserving schema-1 generator-4/5
  snapshots and the internal `randomConfig` action identity.
- Keep Recorded/Scripted AI playback disabled with a capability reason because
  the audited build lacks a bounded portable path-transfer contract.

### Tests

- Add the 104 master mappings and 52 pause-lifecycle mappings with unique-test,
  executed-case, assertion, package, and interactive counts reported
  separately.
- Interactive status is 0 Passed / 0 Failed / 60 Pending and is disclosed as
  post-publication validation work.

## [0.5.0-alpha.2] - 2026-07-24

Mod Vehicle Lifecycle, Creative Integrity & Compact UI Hotfix. Automated validation passes; alpha.2 interactive gameplay remains Pending.

### Fixed

- Track replacement/reload targets across bounded multi-ID chains, auxiliary vehicles, destroyed intermediates, returned non-final IDs, and delayed model/config/parts availability; callbacks now nominate candidates and five stable frames plus two coherent scans confirm the final player target.
- Continue Full Random into verified post-spawn parts/tuning/paint work instead of reporting success after selection, with explicit completed, partial, and no-mutable-content results.
- Rescan transient/deep part trees and recover persistent incompatible changes through localized batch rollback, scoped quarantine, bounded retry, and total rollback only when recovery cannot continue.
- Recover failed configuration loads through the previous snapshot, last-known-good target, and safe official fallback; always clean operation state, and permit Random Car/Full Random with no active vehicle.
- Restore and verify `parent.final` before Reroll Unlocked or Small/Medium/Wild mutations; bind model-dependent locks, preserve parents, and keep truthful lineage.
- Preserve exporter compatibility as metadata while recomputing receiver-local import compatibility; require exact thumbnail state unless explicitly overridden and fully validate bounded PNG structure/CRC.

### Changed

- Rename the visible Random Config action to **Random Car** while preserving the internal `randomConfig` enum and old DNA compatibility.
- Add collapsed, compact, standard, and expanded UI modes; default to 330×430 with a 300×340 minimum; move Reroll into Advanced and hide contextual mutation actions when no DNA is selected.
- Bump deterministic generation to version 5 and emit `SCR5-...` seeds because retry/selection/mutation decisions changed. Schema remains version 1; generator-4 snapshots remain restorable and are never reinterpreted as generator 5.
- Refresh the 250×120 UI App icon and expose bounded lifecycle/recovery diagnostics and user-facing recovery controls.

### Tests

- Register all 113 requested alpha.2 lifecycle, Full Random, Scramble, batch recovery, safety, Random Car, creative, locks, sharing, PNG, load-recovery, and compact-UI regression scenarios.
- Add a dedicated alpha.1 maintainer-observation report and an honest all-Pending alpha.2 interactive plan.

## [0.5.0-alpha.1] - 2026-07-23

Creative Vehicle DNA alpha prerelease. Automated and package checks pass; all real BeamNG world/UI and multi-PC cases remain Pending.

### Added

- Persisted locks for vehicle, configuration, evidence categories, hierarchical slots/current parts, tuning, and paint, with unresolved evidence and four direct presets.
- Reroll Unlocked plus deterministic Small/Medium/Wild child mutations, independent substreams, mutation indices, origin-aware lineage, and parent deletion behavior.
- Garage pins, ratings, tags, notes, collections, search/filter/sort, grid/list gallery, lazy details, bounded managed capture/fallback, and field-by-field Compare.
- Validated `.vdna.json` envelopes and deterministic `.vdna.zip` packages with fixed paths, preview/confirmation, SHA-256 manifest, unique local IDs, and optional explicitly captured image.
- Randomize, Locks, Garage, Compare, and Share UI views with fixed bridge allowlist, explicit Replay lock policy, responsive layout, focus/reduced-motion treatment, and one-off detail/export events.

### Security

- ZIP import rejects unknown entries, traversal, slashes/backslashes, absolute paths, duplicates, symlinks, encryption/flags, compression, hidden gaps, local/central mismatch, CRC/SHA/schema mismatch, over-limit PNGs, and bomb-shaped sizes.
- Full DNA, thumbnail bytes, and export text are excluded from periodic public state. Imports cannot choose methods or local paths, and no mod assets are exported.

### Compatibility

- Vehicle DNA remains schema 1 because all new entry fields are optional; settings migrate explicitly to schema 4. Alpha.1/alpha.2 IDs, timestamps, favorites, seeds, and snapshots remain valid.
- Restore Snapshot ignores locks. Replay Generation explicitly chooses original/current locks; current-lock deviations are partial. Pure Seed Replay remains separate.

## [0.4.0-alpha.2] - 2026-07-23

Vehicle DNA restore hotfix prerelease. Automated tests and package validation pass; all real BeamNG world/UI and multi-PC cases remain Pending.

### Fixed

- Normalize configuration paths and scope registry keys by model during capture, import, preflight, and read-back.
- Restore saved DNA from a different active model by loading the saved base, inspecting the actual target tree, and continuing or rolling back inside one transaction.
- Restore the last-known-good library immediately when backup, primary write, or primary read-back fails.
- Replace the fixed 12-pass restore cap with a bounded depth-derived budget plus timeout, no-progress, repeated-state, and maximum guards.

### Changed

- Replace the ambiguous Replay Seed primary action with Replay Generation, which freezes the saved base. Pure Seed Replay remains a separate advanced operation.
- Record empty optional slots, remaps, clamps, omissions, environment differences, and partial authorization as explicit deviations.
- Add storage usage metrics, clearer compatibility states, modern Garage cards, manual-seed copy, reduced-motion/focus treatment, and Cancel and Roll Back.

### Tests

- Expanded coverage for cross-model Exact/Compatible/Replay, config collisions, adaptive budgets, optional slots, durable storage recovery, and cancellation rollback. Exact final counts are recorded in `docs/TESTING.md` from the release tree.

## [0.4.0-alpha.1] - 2026-07-23

Vehicle-DNA-and-persistence alpha artifact; interactive BeamNG, restart, corruption-recovery, representative-content, and multi-PC evidence remains Pending.

### Added

- Versioned Vehicle DNA schema v1 with normalized final slots, tuning, supported paint fields, base identity, generation context, categorized dependencies, safety evidence, and deterministic change-detection fingerprints.
- Explicit Save Vehicle DNA flow and bounded persistent Garage with rename, favorite, delete, pagination, JSON copy/import, controlled file export, and last-known-good recovery.
- Separate read-only compatibility preflight, transactional Restore Exact, explicitly confirmed Restore Compatible, and generator-versioned Replay Seed operations.
- Parent-first restore passes, DNA-specific lifecycle phases, safety validation, strict/subset final read-back, one history transaction, and rollback on divergence.
- Generator version 4 seeds in `SCR4-XXXX-XXXX` form while preserving legacy `XXXX-XXXX` parsing and generator sequences.
- Release manifest, tag/VERSION validation, verified prerelease workflow, and a non-publishing Windows/Ubuntu beta-readiness comparison workflow.
- Vehicle DNA, schema, and multi-PC/beta-gate documentation plus expanded schema/storage/import/compatibility/pipeline/UI/package regressions.

### Changed

- Settings schema is now 3 with a 100-entry DNA limit, autosave fixed off, and Exact as the default restore mode.
- The UI uses compact Randomize, Garage, and Compatibility views; destructive restores happen only after a visible preflight and confirmation.
- Persistence capabilities are split into settings read/write and DNA read/write/list/delete/import/export/backup behavior.
- Package output now includes a deterministic external `release-manifest.json` with real automated counts and zero invented interactive passes.

### Security

- Pasted imports are capped, parsed as JSON data before bridge serialization, canonicalized, schema/fingerprint validated, and denied arbitrary paths, method names, code execution, network access, non-finite numbers, cycles, and unbounded structures.
- DNA IDs and names never become storage paths; file export uses one adapter-controlled path under the documented settings directory.

### Known limitations

- No BeamNG world/UI session, exact restart restore, last-known-good recovery in game, third-party content, or cross-PC transfer result is claimed.
- Exact preflight blocks as `unverified` when the target slot tree cannot be inspected without first changing the active vehicle.
- Fingerprints are deterministic change detectors, not cryptographic signatures, mod-file hashes, or equality proof.
- `0.4.0-beta.1` is prepared but must not be versioned, tagged, or published until the documented interactive gate passes.

## [0.3.0-alpha.1] - 2026-07-23

Safety-and-compatibility alpha artifact; interactive BeamNG and representative third-party content validation remains Pending.

### Added

- Evidence-based safety graph with standard-road, electric, hybrid-like, Automation, trailer, prop, special, and unknown profiles plus `safe`, `uncertain`, `unsafe`, and `not_applicable` results.
- Layered loaded-config verification using model, normalized filename, registry identity, and minimal stable state signature.
- Per-candidate part source metadata and separate previous/selected source diagnostics.
- Bounded deferred paint confirmation, tolerant field normalization, and requested-field-only read-back comparison.
- Full mocked `main.lua` success, failure, timeout, cancellation, rollback, Undo, and stress pipeline coverage.
- Deterministic large-registry/deep-tree performance fixtures, profiling tool, metrics, budgets, and compatibility matrix.

### Changed

- Full Random is explicitly one seed/token/history transaction and completes only after spawn, parts, optional tuning/paint, and final safety validation.
- External mod configurations use confirmed mounted-path ownership rather than inheriting their parent model's source.
- Multi-candidate failures accumulate bounded suspicion with independent batch fingerprints; successful use reduces suspicion.
- Selected part provenance comes from the selected candidate, not the previously installed part.
- Advanced UI reports bounded suspect counts/details and clarifies all three action semantics.

### Fixed

- Vehicle replacement passes the exact recorded target object, then binds switch expectations to the ID extracted from the returned object; unrelated or ambiguous switches neither retarget the operation nor start an unsafe rollback.
- Rollback and Undo reject unrelated restore targets and validate their original vehicle context.
- Legitimate paint defaults, extra fields, equivalent color objects, float normalization, and delayed cache updates no longer create immediate false failures.
- Config packs on official models and full-mod configs with confirmed path ownership are classified consistently.
- Required/core and baseline-proven functional safety roles are checked after reload and before final success without assuming four wheels, fuel, one differential, or a conventional gearbox.
- Undo now enters its legal spawn state before waiting for restore confirmation.

### Known limitations

- No interactive world/UI, Automation export, trailer, prop, electric vehicle, multi-differential vehicle, or third-party mod result is claimed.
- Safety evidence cannot prove generic drivability; insufficient unusual layouts remain `uncertain`.
- Installed 0.38.6 tuning metadata still provides no proven real correlation-group contract.

## [0.2.0-alpha.1] - 2026-07-23

Content-hardening alpha artifact; interactive BeamNG validation remains Pending.

### Added

- Explicit object-return, normal-`nil`/event, false-rejection, thrown-error, and read-back adapter contracts.
- Phase-aware lifecycle expectations with token, vehicle/model/config, event, requested-state, elapsed-time, and exact timeout diagnostics.
- Stable depth/path/ID slot order, ancestor-change descendant deferral, fresh-tree candidate use, and detailed mutation-pass records.
- Separate model/config/part/tuning session blacklists; part keys include model, slot path, and candidate.
- Conservative suspect-batch attribution and public Advanced blacklist details.
- Evidence-based `official`, `mod`, `user`, and `unknown` classification plus exact Automation/trailer/prop classification.
- Explicit-only correlated tuning-group normalizer with group substreams and per-member range/step enforcement.
- Bounded developer stress API, cancellation, deterministic iteration seeds, and aggregate summary.
- Granular read/write/lifecycle/persistence/UI capabilities and optional-stage warnings.
- Synthetic license-safe fixtures for official/config-pack/full-mod/part-pack/wheel-pack/user/unknown/legacy/nested/electric/multi-differential/malformed/paint shapes.
- Regression cases for all content-hardening contracts and a small JavaScript boundary harness through static assertions.

### Changed

- Renamed **Keep Vehicle Drivable** to **Protect Critical Parts**, with schema migration and no drivability guarantee.
- Protected critical non-empty substitutions now preserve current/default when functional equivalence is unproven.
- Actions receive the displayed settings snapshot atomically; pending UI debounce is cancelled first.
- History snapshots stay temporary until immediately before the first destructive write and commit once across passes.
- Parts can continue when optional tuning or paint capabilities are unavailable.
- Unknown source labels are included only by Everything, not guessed as mods.
- Tuning variables without explicit correlation metadata use independent name-derived substreams.
- App host explicitly fills the UI container with `replace: false`.
- Selector icon reduced from 1810×869 / 1,111,288 bytes to 500×240 / 32,100 bytes while preserving the artwork.
- Package output reports version, commit, filename, entries, bytes, and SHA-256.
- CI uses current Node 24-based official actions pinned by full commit SHA.

### Fixed

- `false`/`nil` adapter results can no longer be reported as unconditional write success.
- Known synchronous write rejection no longer waits for the reload timeout.
- Parent and descendant candidates from one stale tree can no longer be applied together.
- A later parts/tuning/paint failure no longer penalizes a confirmed base configuration.
- Blacklisted part candidates are actually filtered by `mutationEngine.plan()`.
- Spawn/parts/tuning reloads cannot advance without phase-specific state verification.
- Immediate action clicks cannot use stale Chaos, seed, filter, or checkbox values.
- Pre-write scan/selection failure no longer leaves a no-op Undo entry.
- Successful automatic rollback removes its redundant history entry; failed rollback preserves evidence.
- ZIP member order, timestamps, permissions, paths, text line endings, checksum, icon constraints, and machine-path checks are enforced.

### Known limitations

- No interactive world/UI or representative third-party content result is claimed.
- Installed 0.38.6 tuning metadata revealed no proven correlation group, so real variables remain independent.
- Protect Critical Parts is conservative metadata protection, not a generic drivability validator.
- Cross-platform byte identity applies to this artifact after comparing the actual CI/Linux and Windows ZIPs.

## [0.1.0-alpha.1] - 2026-07-23

### Added

- BeamNG 0.38.6 adapter and modular GE Lua/UI App foundation.
- Seeded model/config selection, hierarchical parts, tuning, paint, rollback, Undo, diagnostics, tests, and deterministic package tooling.

No tag, GitHub Release, PR, or BeamNG Repository submission is implied by a changelog entry.

[Unreleased]: https://github.com/Soturine/beamng-soturine-chaos-randomizer/commits/main
