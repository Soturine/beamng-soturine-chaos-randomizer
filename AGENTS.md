# Repository execution rules

## Runtime and package

- Production Lua must remain compatible with BeamNG.drive 0.39 and the Lua 5.1 fixture runner. BeamNG 0.40 modules (`core_multiseat`, `gameplay_seatOccupants`, `core_vehicle_configTarget`) are read with `rawget` and an explicit single-player fallback.
- The HUD App is a native Vue 3 Runtime UI app. Runtime code must not use CDNs, remote assets, `node_modules`, source maps, or raw Sass.
- Release compatibility targets BeamNG 0.41; 0.40.4 stays source-checked history, 0.39.4 and 0.39.2.1 remain historical live evidence and 0.39.3 is the minimum documented Runtime UI baseline. `testedGameVersions` lists only builds executed live with the published ZIP.
- Every local player is protected, not only player 0: occupancy covers all `core_multiseat` players and seat presences, and unreadable occupancy is never free. Implicit part-manager calls are used only while no foreign config target would redirect them.
- Only `lua/`, `ui/`, `settings/`, `locales/` (when present), `mod_info/` (when present), `COMPATIBILITY.json`, `LICENSE`, `NOTICE`, and `VERSION` may enter the mod ZIP.

## Evidence

- `tools/live_run.py` proves command effects in the headless game only; it is recorded apart from owner sessions and proves no rendering, input or HUD App result.
- A mock of a BeamNG function copies behavior observed in the game or its source, never what the caller expects.
- Automated tests do not prove live gameplay, visuals, controller input, renderer behavior, language rendering, or performance.
- Test records must distinguish `Automated`, `Executed live`, `Failed`, `Pending`, and `Not applicable`. Missing evidence is never a pass.
- Never claim D3D11, D3D12, Vulkan, UI scale, safe-zone, controller, or gameplay approval without evidence from the exact published ZIP.

## Runtime architecture

- Every operation has an `operationId`, domain, generation, phase sequence, cancellation state, deadline, and explicit ownership.
- Deferred callbacks must prove current operation, generation, phase/callback token, expected vehicle, and Race slot before causing side effects.
- Cleanup may remove only a vehicle whose current operation ownership is proven. Race cleanup additionally proves slot ownership.
- Full Random owns at most one unaccepted temporary vehicle at a time. Race owns at most one candidate per slot.
- Scramble never spawns or replaces a vehicle. Random Car uses its dedicated selection/spawn/bind/accept path, not Full Random mutation passes.
- The player vehicle is never a Race AI staging target or fallback. Each Race slot has exclusive physical ownership.
- Safety uses `VALID`, `INVALID_CONFIRMED`, and `UNKNOWN_OR_PENDING`; only confirmed invalid evidence may start destructive rollback.
- Runtime integrity is distinct from drivability and chaos acceptance. Unknown telemetry is not invalid, and destructive rollback requires confirmed runtime-integrity failure; a stable non-drivable result may be accepted by an explicit chaos policy.
- Applied outcome and verification confidence are independent axes. A warning, unsupported probe, or inconclusive readback cannot convert an already proven commit into failure; `PARTIAL_APPLIED` is reserved for an actually incomplete applied mutation.
- Replacement cardinality records the expected source removal and candidate addition explicitly. Unrelated world additions or removals are diagnostics and never authorize cleanup of an unowned vehicle.
- Visible protocol state uses stable codes and normalized structures. Translation belongs to the frontend, and one component failure must not unmount the HUD shell.
- Race background generation must never leave the player vehicle or camera as the staging focus. An accepted slot is immutable to cleanup owned by another slot; failed or skipped slots never persist partial DNA as valid, and one slot failure must not prevent later slots from running.
- An active Race lineup with planned competitors cannot remain idle: bounded scheduler progress must start the next slot or publish an explicit terminal reason. Persistence failure is contained from valid in-memory lineup state.
- Race previews are read-only world-space overlays. Preview code must never spawn, replace, remove, enter, focus, mutate, or take ownership of a vehicle.
- Preview data readiness is not renderer visibility. User-facing visible state requires a successful drawn frame and marker count; draw errors and unavailable renderers remain explicit. Disabling preview removes the overlay in the same logical cycle.
- Vehicle cleanup and mutation require both operation ownership and local authority. Matching a local numeric vehicle ID alone is never sufficient for multiplayer-facing code.
- A recoverable Race failure releases its transient lock, preserves the requested setup, and leaves a persistent retry action. Every retry creates a new operation ID and generation; callbacks from the failed attempt stay inert.
- Race persistence failures use stable typed causes and never invalidate an otherwise valid in-memory lineup.

## Runtime UI

- Do not add native HTML `<select>` controls. Use the shared `ScrSelect` adapter backed by BeamNG's supported `BngSmartSelect`.
- Selection controls must support mouse, keyboard, scoped UINav/controller navigation, Back/Escape, disabled options, focus visibility, scrolling, scale, and safe zones.
- Technical IDs and internal policy keys stay in explicit diagnostics/developer disclosure, not the normal flow.
- Responsive content decisions use the AppHost/container width, never the global game viewport. Normal UI presents translated human labels; stable codes remain inside explicit technical disclosure.
- Compact mode changes content and internal geometry for every tab. The 0.39.4 AppHost owns persisted outer placement; do not call private resizing APIs.
- Compact views use dedicated tab content, not merely scaled normal views. Closed drawers/details return to minimum intrinsic app height, and raw phase codes never appear in normal UI.
- Transient statuses expire and remain scoped. Overall progress is structured, translated, and monotonic.
- Normal and compact are explicit modes. Normal mode has safe per-tab minima and must never enter compact geometry because content measured small.
- Internal content measurements must not overwrite a user-sized normal AppHost preference or feed an application-caused resize back into another shrink.
- Recoverable errors remain visible until dismissal, a successful new attempt, or an explicit clear; their normal-flow action is translated and usable without opening diagnostics.
- The primary fox mark is a validated transparent PNG produced from an image-generation workflow, not a procedural low-effort SVG substitute.

## Version, legal, and documentation

- `VERSION` is the canonical current version; derived metadata is validated against it. Historical version references are not bulk-replaced.
- `LICENSE` is the legal source of truth (Apache-2.0). README is a stable entry point, CHANGELOG/releases hold history, and ROADMAP contains future work only.
- Architecture documentation is organized by system. `main.lua` only wires coordinators, settings, routing and the public API; coordinators never `require` each other and meet through the `services` table. GE calls live in `host/`, behind the `apiAdapter.lua` façade.

## Validation and release

Run from the repository root:

```text
npm ci --ignore-scripts
npm run verify           # every essential check once, then the package
npm run verify:release   # verify + release-evidence checks before tagging
```

`tools/verify.py` is the single validation path; CI and the package workflow
call it. Do not add parallel gates that re-run the same checks.

Publish only the deterministic ZIP, its `.zip.sha256`, and its manifest. Never use GitHub's source archive as the mod package.
