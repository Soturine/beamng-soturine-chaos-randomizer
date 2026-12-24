# Performance

## Since v0.9.0

Measured in the game with the same scenarios (Random Car, Scramble, Undo, Full
Random, save and restore, a race of three) before and after. The computer was two
to three times slower during the second run, so the gain is at least this large.

| Work of the mod, whole run | Before | After |
| --- | ---: | ---: |
| Reading the parts a car can use | 6.0 s | 1.1 s |
| Writing the garage and the races | 1.5 s | 0.3 s |

- What is read from a part is kept under the record the game holds for it
  (`host/vehicleReader.lua`). The game replaces that record when the file changes.
- A DNA entry that was checked is not checked again while it does not change.
- Files are written without indentation, which the game does about nine times
  faster, and the previous checked file becomes the backup by being renamed.
- The interface receives neither the parts nor the last state of each opponent.

While nothing happens the mod takes 0.07 ms per frame, or 0.19 ms on the busier
computer of the second run.

What remains is mostly the game loading vehicles, one to three seconds each on
that computer. This says nothing about frame rate while driving.

## v0.7.9 Full Random batching and instrumentation

Full Random records total and per-phase duration, parts/tuning/repair reloads,
readbacks, longest cooperative step, semantic progress and duplicate activity.
The mutation path applies one coherent part batch per pass, records planned
writes, the largest batch and prevented per-write reloads,
uses a hard four-parts-reload cap and permits at most one bounded repair before
final readback. Reaching a cap after real mutation is `PARTIAL_APPLIED`, not a
telemetry warning. These are automated limits, not live FPS or latency proof.

The performance goal is bounded, observable work. Automated timings are useful
regression signals but are not claims about BeamNG FPS, 1% low, CEF memory, or
driver behavior.

Race lifecycle tests also assert bounded candidate cardinality and no growth
after 20 managed-slot regenerations. This is an automated ownership guard, not
a live world-performance claim.

Race placement uses at most 12 candidates per slot by default (hard-clamped to
24), a 180 m default search distance (hard-clamped to 250 m), and a capped
rejection sample. Total attempts, rejection counts, fallback depth and planning
duration are published without copying world or parts-tree state.

Existing Race vehicles use one bounded reposition transaction rather than the
spawn/load interval. It publishes requested/completed/failed/current-slot
progress, performs stable readback with one retry, and treats an immediate
repeat request as the same active operation. External-clock stalls and
discontinuities are retained as contaminated samples and cannot become frame
overrun evidence.

## Permanent architecture

- Registry indexing is incremental, cancellable, and atomically published.
- Heavy runtime work uses one cooperative scheduler with a bounded per-frame
  budget and no synchronous stress loop.
- Adaptive polling backs off and stops at terminal states.
- Full state is used for mount/recovery; normal changes are domain-scoped diffs.
- Stores keep stable keys and avoid cloning unrelated Garage/Race collections.
- Diagnostics, histories, candidates, callbacks, caches, and telemetry have
  explicit caps.
- Layout work is coalesced; teardown returns observers, timers, subscriptions,
  and event handlers to baseline.

## Budgets

Central limits in `runtime/stabilityLimits.lua` define interactive operation,
phase, Race slot, callback, and ownership budgets. Random Car is shortest,
Scramble remains short and spawn-free, Full Random has a larger interactive
budget, and each Race slot is bounded independently. The semantic watchdog
requires meaningful progress and moves stalled work through abort/cleanup to a
terminal state.

Full Random records parts reload, readback, and repair reload counts separately,
plus reload duration, phase duration, and maximum single cooperative step. The
normal target is one mutation reload with at most one repair reload; a hard cap
terminates further churn while preserving the last coherent result.

Mounted UI regression tests require synthetic local tab and button p95 below
50 ms. This threshold protects JavaScript/UI regressions only; it is not a live
game latency statement.

## Metrics

Runtime telemetry includes phase/operation duration, time-to-first-progress,
watchdog age, callback/stale/drop counts, pending writes/timers/callbacks,
candidate/owned/orphan IDs, peak owned temporary count, state full/diff bytes,
component invalidations, and bounded percentile samples. Race reports per-slot
and global progress separately.

## Methodology

Automated gates run pure Lua/fixture invariants, JavaScript services, mounted Vue
cycles, graph/style validation, Python integration checks, and deterministic ZIP
rebuild. Live testing starts from the downloaded release asset and records map,
renderer, hardware, traffic, mod set, FPS/1% low, timings, and diagnostic export.
No live percentile or improvement is published without that evidence.

## Results history

Version-specific automated numbers are recorded in
[`docs/testing/`](testing/) and changelog entries. Live historical outcomes stay
in their original reports. Current in-game performance is **Pending owner
validation**; the v0.7.4 automated report contains only measurements produced by
the release gates.
