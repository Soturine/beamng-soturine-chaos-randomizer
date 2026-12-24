# Lua module inventory - v0.8.0

Generated from the v0.8.0 tree. `Was` and `Now` are physical lines in v0.7.12
and v0.8.0; `prod` and `tests` count the files and places that `require` the
module. Function names called only by BeamNG or by the HUD App are not dead code:
the interface reaches them through the command router.

Decision: KEEP (one clear responsibility), REDUCED (its content moved to a
module of its own), NEW (created by the v0.8.0 decomposition).

## What changed

| | v0.7.12 | v0.8.0 |
| --- | ---: | ---: |
| Production modules | 106 | 126 |
| Production lines | 28,018 | 29,061 |
| `main.lua` | 9,968 lines, 199 of the 200 locals Lua allows | 917 lines |
| `apiAdapter.lua` | 1,596 lines | 19 lines over six host modules |
| Largest module | `main.lua`, 9,968 | `raceCoordinator.lua`, 1,543 |

Coordinators receive the shared state once and reach each other through one
services table, looked up when a function is called. No module requires another
coordinator, so there is no require cycle; `tests/test_architecture.py` keeps it so.

Removed: `registryCache.lua` (it wrote 13 MB, was always above its own 4 MB read
limit and never produced a hit) and seven unreferenced symbols confirmed by
Derivanta-Engine and by a whole-repository name search: `resetPerformance`,
`exportPerformance`, `GENERATION_STATES`, `BINDING_STATES`, `REASONS`
(`spawnOutcome`), `Generator:shuffle` and `isFormationOrigin`.

Still large on purpose: `raceCoordinator`, `chaosCoordinator` and
`operationLifecycle` each hold one state machine. Splitting them further needs
live coverage of the Race flow first.

## Modules

| Module | Was | Now | prod | tests | Responsibility | Decision |
| --- | ---: | ---: | ---: | ---: | --- | --- |
| `adaptivePolling.lua` | 58 | 57 | 1 | 2 | fast/slow poll cadence for AI supervision | KEEP |
| `aiAdapter.lua` | 192 | 215 | 1 | 1 | Vehicle Lua AI commands, mode probe, path recorder commands | KEEP |
| `aiCoordinator.lua` | - | 746 | 1 | 1 | opponent AI, routes, recordings and finish order | NEW |
| `aiDirector.lua` | 168 | 188 | 1 | 1 | per-vehicle AI assignment, status, stuck/arrival observation | KEEP |
| `aiModeConfirmation.lua` | 52 | 51 | 1 | 1 | expected vs observed Vehicle Lua ai.mode state machine | KEEP |
| `apiAdapter.lua` | 1596 | 19 | 3 | 2 | one table over the six host modules | REDUCED |
| `baselineSemantics.lua` | 103 | 102 | 5 | 1 | baseline vs mutation comparison rules | KEEP |
| `candidateIsolation.lua` | 68 | 67 | 2 | 1 | split failing part batches into smaller groups | KEEP |
| `capabilities.lua` | 95 | 94 | 1 | 1 | derive capability states from raw API presence | KEEP |
| `chaosCoordinator.lua` | - | 1527 | 1 | 0 | Random Car, Scramble, Full Random and Undo: passes, capture, completion | NEW |
| `coherentStateGate.lua` | 140 | 139 | 1 | 1 | accept a readback only when all sources agree | KEEP |
| `compatibility.lua` | 67 | 78 | 1 | 1 | running build vs declared target/minimum | KEEP |
| `configSelector.lua` | 40 | 39 | 1 | 1 | anti-repeat deterministic pick of models and configurations | KEEP |
| `configVerification.lua` | 165 | 164 | 15 | 2 | config path identity and signatures | KEEP |
| `contentIndex.lua` | 593 | 565 | 8 | 3 | official/mod/user/Automation classification and pools | KEEP |
| `contentRegistry.lua` | - | 190 | 1 | 0 | incremental content indexing and its deadline | NEW |
| `coverageContext.lua` | 36 | 35 | 3 | 0 | operation/generation binding shared by coverage ledgers | KEEP |
| `coverageLimits.lua` | 69 | 68 | 3 | 1 | hard stops for passes, nodes, route length | KEEP |
| `crc32.lua` | 37 | 36 | 2 | 1 | CRC32 for DNA packages and PNG checks | KEEP |
| `criticalRepair.lua` | 95 | 94 | 2 | 1 | restore critical slots after a failed pass | KEEP |
| `destinationMarker.lua` | 83 | 95 | 1 | 1 | AI destination marker draw/state | KEEP |
| `diagnostics.lua` | 142 | 141 | 13 | 4 | bounded diagnostic records and log levels | KEEP |
| `dimensionCache.lua` | 179 | 178 | 1 | 1 | cached vehicle bounding dimensions by generation | KEEP |
| `dnaApplication.lua` | - | 571 | 1 | 0 | applying a Vehicle DNA to a vehicle and verifying it | NEW |
| `energyStorageGuard.lua` | 216 | 215 | 1 | 1 | fuel/battery floor checks after mutation | KEEP |
| `engineFluidGuard.lua` | 172 | 172 | 2 | 2 | oil/coolant evidence evaluation | KEEP |
| `failureAttribution.lua` | 13 | 12 | 1 | 1 | map a failing phase to the item to blame | KEEP |
| `formationEnum.lua` | 38 | 37 | 3 | 1 | formation codes and runtime names | KEEP |
| `frameBudget.lua` | 91 | 97 | 5 | 2 | per-frame work budget | KEEP |
| `garageCoordinator.lua` | - | 701 | 1 | 0 | Vehicle DNA library, metadata, sharing, packages, thumbnails | NEW |
| `history.lua` | 60 | 59 | 7 | 1 | bounded Undo history | KEEP |
| `historyTransaction.lua` | 33 | 32 | 3 | 1 | commit/rollback of the Undo entry for one operation | KEEP |
| `host/core.lua` | - | 112 | 6 | 0 | safe calls and error values | NEW |
| `host/persistence.lua` | - | 365 | 1 | 0 | settings, DNA, lineup and export files | NEW |
| `host/registry.lua` | - | 79 | 1 | 0 | installed models, configurations and parts | NEW |
| `host/session.lua` | - | 236 | 1 | 0 | clock, pause, speed, notifications, map | NEW |
| `host/vehicleReader.lua` | - | 586 | 4 | 0 | reading vehicles, parts, tuning and occupancy | NEW |
| `host/vehicleWriter.lua` | - | 280 | 1 | 0 | spawn, replace, parts, tuning, paint, removal | NEW |
| `incrementalIndexer.lua` | 89 | 86 | 3 | 1 | time-sliced content index rebuild | KEEP |
| `lifecycle.lua` | 92 | 91 | 3 | 1 | operation wait reasons and phase lifecycle | KEEP |
| `lineupPersistence.lua` | 116 | 115 | 2 | 1 | saved lineup library storage | KEEP |
| `lineupSchema.lua` | 194 | 193 | 4 | 1 | lineup schema validation and statuses | KEEP |
| `lockCoordinator.lua` | - | 219 | 1 | 0 | part, tuning, paint and slot lock profiles | NEW |
| `main.lua` | 9969 | 917 | 1 | 1 | extension entry: runtime state, operations, UI handlers, hooks | REDUCED |
| `managedVehicleRegistry.lua` | 320 | 319 | 8 | 1 | Race-owned vehicle handles, generations, readiness | KEEP |
| `mutationEngine.lua` | 226 | 225 | 3 | 3 | part tree mutation planning | KEEP |
| `mutationPolicy.lua` | 49 | 48 | 4 | 3 | Balanced / Maximum Chaos policy from settings | KEEP |
| `operationLifecycle.lua` | - | 1400 | 1 | 0 | start, target binding, waits, terminal result and cancellation of every operation | NEW |
| `operationOutcome.lua` | 174 | 173 | 1 | 1 | terminal outcome and confidence axes | KEEP |
| `operationState.lua` | 335 | 334 | 10 | 1 | operation state machine and transitions | KEEP |
| `paintCoverageLedger.lua` | 114 | 113 | 3 | 1 | paint coverage accounting | KEEP |
| `paintRandomizer.lua` | 76 | 75 | 1 | 1 | seeded paint generation | KEEP |
| `paintVerification.lua` | 143 | 142 | 6 | 1 | paint normalisation and readback comparison | KEEP |
| `partBatchRecovery.lua` | 151 | 150 | 4 | 1 | batch rollback bookkeeping | KEEP |
| `pathIdentity.lua` | 55 | 54 | 2 | 1 | normalised slot/part path identity | KEEP |
| `pathProgress.lua` | - | 92 | 2 | 1 | Progress of one vehicle along a planned polyline. Progress only moves | NEW |
| `performanceMetrics.lua` | 181 | 180 | 7 | 1 | opt-in timing telemetry | KEEP |
| `pngValidator.lua` | 88 | 87 | 1 | 1 | thumbnail PNG validation | KEEP |
| `progressWatchdog.lua` | 273 | 272 | 3 | 1 | stall/pause detection for operations | KEEP |
| `raceAttemptCoordinator.lua` | 183 | 182 | 3 | 1 | Race retry attempts and generations | KEEP |
| `raceCoordinator.lua` | - | 1543 | 1 | 0 | Race commands: setup, slots, formation, placement, removal | NEW |
| `raceFocusGuard.lua` | 29 | 28 | 2 | 1 | return focus to the player after background work | KEEP |
| `raceFormationFrame.lua` | 77 | 76 | 1 | 1 | formation origin/heading frame | KEEP |
| `raceManager.lua` | 1058 | 1072 | 7 | 1 | lineup lifecycle, slots, cleanup classification | KEEP |
| `racePlacement.lua` | 136 | 135 | 1 | 1 | one-click reposition of existing Race cars | KEEP |
| `racePreview.lua` | 350 | 349 | 4 | 1 | formation preview data and render state | KEEP |
| `racePreviewRenderer.lua` | 161 | 160 | 2 | 1 | debugDrawer preview drawing and binding probe | KEEP |
| `raceScheduler.lua` | 94 | 93 | 2 | 1 | bounded slot scheduler progress audit | KEEP |
| `recoveryCoordinator.lua` | - | 557 | 1 | 0 | tiered rollback and last-known-good recovery | NEW |
| `registryReadiness.lua` | 84 | 83 | 4 | 1 | vehicle registry readiness backoff | KEEP |
| `rng.lua` | 127 | 117 | 7 | 3 | seeded RNG with named substreams | KEEP |
| `routePlanner.lua` | 97 | 146 | 1 | 1 | NavGraph destination/route planning | KEEP |
| `runtime/cooperativeScheduler.lua` | 106 | 105 | 3 | 1 | cooperative time-sliced jobs | KEEP |
| `runtime/domainOperations.lua` | 869 | 868 | 10 | 1 | operation ownership, callbacks, cleanup authority | KEEP |
| `runtime/operationContext.lua` | 387 | 381 | 5 | 1 | per-operation candidate and target binding | KEEP |
| `runtime/safetyModel.lua` | 131 | 130 | 1 | 1 | VALID / INVALID_CONFIRMED / UNKNOWN classification | KEEP |
| `runtime/stabilityLimits.lua` | 70 | 69 | 2 | 1 | operation timeouts and wall-clock limits | KEEP |
| `runtimeUpdateLoop.lua` | - | 410 | 1 | 0 | per-frame clocks, deadlines and coordinator ticks | NEW |
| `safetyGate.lua` | 94 | 93 | 3 | 1 | accept/reject a result by safety evidence | KEEP |
| `settings.lua` | 141 | 140 | 6 | 1 | settings defaults, validation, migration | KEEP |
| `slotCoverageLedger.lua` | 220 | 221 | 3 | 1 | slot coverage accounting | KEEP |
| `slotScanner.lua` | 123 | 122 | 6 | 3 | flatten slot tree with metadata | KEEP |
| `spawnApiAdapter.lua` | 338 | 341 | 9 | 2 | spawn/teleport/delete/dimension boundary | KEEP |
| `spawnDirector.lua` | 473 | 472 | 1 | 3 | formation planning and placement | KEEP |
| `spawnOutcome.lua` | 141 | 131 | 2 | 1 | spawn transaction identity resolution | KEEP |
| `statePublisher.lua` | - | 479 | 1 | 0 | builds the state sent to the HUD App | NEW |
| `stressCoordinator.lua` | - | 131 | 1 | 0 | developer stress loop | NEW |
| `stressRunner.lua` | 105 | 104 | 3 | 1 | developer stress diagnostics | KEEP |
| `timeSource.lua` | 129 | 134 | 4 | 1 | real/sim time and pause sampling | KEEP |
| `transactionalJSON.lua` | 62 | 61 | 1 | 1 | write-verify-backup JSON storage | KEEP |
| `treeConvergence.lua` | 51 | 50 | 3 | 1 | detect parts tree convergence | KEEP |
| `tuningCoverageLedger.lua` | 194 | 193 | 4 | 1 | tuning coverage accounting | KEEP |
| `tuningPipeline.lua` | 196 | 198 | 1 | 1 | tuning plan and verification | KEEP |
| `uiCommandRouter.lua` | 72 | 71 | 1 | 1 | allow-listed UI command dispatch with replay cache | KEEP |
| `uiPreferences.lua` | 140 | 139 | 2 | 1 | persisted UI preferences | KEEP |
| `uiProtocol.lua` | 114 | 113 | 3 | 2 | UI envelope/command validation | KEEP |
| `uiPublisher.lua` | 94 | 93 | 4 | 2 | dirty-section UI publishing | KEEP |
| `uiStateProjector.lua` | 33 | 32 | 1 | 1 | full/diff UI envelopes | KEEP |
| `userDataMigration.lua` | 35 | 34 | 1 | 1 | migration report records | KEEP |
| `util.lua` | 124 | 130 | 95 | 2 | shared pure helpers | KEEP |
| `validator.lua` | 527 | 567 | 5 | 1 | functional evidence and critical-slot validation | KEEP |
| `vehicleBufferPool.lua` | 64 | 63 | 1 | 2 | reused buffers for world vehicle scans | KEEP |
| `vehicleDNA.lua` | 140 | 139 | 2 | 1 | DNA capture model | KEEP |
| `vehicleDNACompare.lua` | 91 | 90 | 1 | 1 | field-by-field DNA diff | KEEP |
| `vehicleDNACompatibility.lua` | 249 | 317 | 4 | 1 | local content compatibility of a DNA | KEEP |
| `vehicleDNAFingerprint.lua` | 109 | 122 | 8 | 1 | DNA fingerprints | KEEP |
| `vehicleDNAGallery.lua` | 71 | 70 | 4 | 1 | garage gallery projection | KEEP |
| `vehicleDNAImport.lua` | 64 | 63 | 1 | 1 | bounded DNA JSON import | KEEP |
| `vehicleDNALocks.lua` | 372 | 371 | 7 | 1 | lock profiles | KEEP |
| `vehicleDNAMutations.lua` | 68 | 67 | 2 | 1 | DNA mutation strengths | KEEP |
| `vehicleDNANormalizer.lua` | 72 | 79 | 3 | 3 | DNA normalisation | KEEP |
| `vehicleDNAPackage.lua` | 235 | 234 | 1 | 1 | DNA zip packages | KEEP |
| `vehicleDNAPassBudget.lua` | 52 | 51 | 1 | 1 | restore pass budget | KEEP |
| `vehicleDNARestore.lua` | 106 | 110 | 1 | 2 | restore planning | KEEP |
| `vehicleDNASchema.lua` | 225 | 224 | 9 | 1 | DNA schema and limits | KEEP |
| `vehicleDNAStorage.lua` | 318 | 332 | 7 | 2 | DNA library storage | KEEP |
| `vehicleEvents.lua` | - | 735 | 1 | 0 | BeamNG vehicle callbacks and target tracking | NEW |
| `vehicleIdentity.lua` | 53 | 52 | 1 | 1 | local/network identity and authority model | KEEP |
| `vehicleIterator.lua` | 81 | 81 | 2 | 1 | deterministic world vehicle iteration | KEEP |
| `vehicleRecovery.lua` | 291 | 290 | 7 | 1 | recovery candidate chain | KEEP |
| `vehicleSafety.lua` | - | 548 | 1 | 0 | fuel, engine fluid and drivability evidence before acceptance | NEW |
| `vehicleStabilizer.lua` | 107 | 106 | 4 | 1 | post-spawn stabilisation wait | KEEP |
| `vehicleTargetTracker.lua` | 525 | 524 | 4 | 1 | target identity tracking across respawns | KEEP |
| `lua/ge/extensions/soturineChaosRandomizer.lua` | 2 | 1 | 0 | 0 | extension loader shim (BeamNG extension name) | KEEP |
| `lua/vehicle/extensions/soturineChaosRandomizerFluidProbe.lua` | 56 | 55 | 0 | 0 | Vehicle Lua engine-fluid probe | KEEP |
| `lua/vehicle/extensions/soturineChaosRandomizerPathRecorder.lua` | 58 | 57 | 0 | 0 | Vehicle Lua path recorder (new in 0.7.12) | KEEP |
