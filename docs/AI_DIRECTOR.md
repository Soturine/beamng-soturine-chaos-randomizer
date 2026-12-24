# AI Director

v0.7.9 keeps one capability-derived mode list across adapter, director and UI:
Destination, Route, Follow, Chase, Flee, Traffic and Roam. Quick presets are
Follow, Convoy, Chase, Flee, Traffic, Roam and mixed-role Swarm. Speed entered
as km/h is converted once to the adapter's m/s value; aggression is bounded to
0.3–1.0. See [Playground](PLAYGROUND.md) for the Tag foundation boundary.

AI Director is the internal engine for **Race → Drive** and controls only Spawn Director managed vehicles through audited
in-game BeamNG APIs. It has no BeamNGpy dependency, external process, Python
server, network service, or imported executable script.

Drive stays disabled, with an explanation, until Placement has produced at
least one confirmed managed vehicle with independent drivability and AI
command-readback readiness. The compact public controls expose the
core AI mode, destination/route, speed, aggression, stagger, start and stop
workflow; capability details remain honest rather than working-looking stubs.

## Audited boundary and capabilities

`aiAdapter.lua` is the only AI command boundary. For BeamNG
0.39, installed source confirms vehicle-Lua commands for speed,
speed mode, aggression, lane/avoidance settings, path driving, target object,
traffic, stop/disable, and recording; GE Lua confirms NavGraph road/path calls.
Every mode is capability-gated at runtime.

Destination, Route, Recorded, Chase, Follow, and Traffic are exposed when
their required boundary exists. Recorded uses the contract BeamNG ships
(`lua/vehicle/scriptai.lua`, 0.40.4 and 0.41): `ai.startRecording(true)` samples the
player's own car without taking control, `ai.stopRecording()` returns the path,
and the Vehicle Lua extension `soturineChaosRandomizerPathRecorder` compacts it
to at most 600 points and returns it through `queueGameEngineLua`. GE accepts
only the pending request from the recording vehicle. Playback calls
`ai.driveUsingPath{script = ...}`, which first places the car at `script[1]`,
so each opponent's script starts at its own position. Scripted (free-form)
paths are not offered; Route covers user-placed points.

The AI mode is confirmed by a probe queued after the start command on the same
vehicle queue; it replies with Vehicle Lua `ai.mode`. Destination, Route and
Recorded confirm against `manual` (what `ai.driveUsingPath` sets), Roam
against `random`. A different mode fails the slot; no reply within 3 s is
reported as running with `mode_confirmation_unavailable`, never as confirmed.
A car any local player has entered is never started.

## Modes

- **Destination** computes a reachable NavGraph path from each managed vehicle
  to the confirmed static destination.
- **Route** computes bounded segments through user points, with add, remove
  last, clear, reverse, and loop controls.
- **Chase** and **Follow** require a real player or managed vehicle ID distinct
  from the controlled vehicle; removal stops with `ai_target_removed`.
- **Traffic** requests the audited vehicle-Lua traffic mode.

AI starts only for a registry entry whose target generation is current,
confirmed, validated, and free of pending writes/timers/callbacks.

## Settings and controls

Target speed is shown in km/h and converted to m/s at the UI boundary. `Set`
asks the AI to target the value; `Limit` lets the AI choose a value up to it,
matching the installed API contract. Aggression is clamped to the audited
0.3–1 range. Lane and vehicle avoidance are passed only as the installed
string flags.

Start delay and stagger produce separate start times so a group does not start on one
frame. All AI waits use simulation time and stop while the game is paused. Start all, Pause all, Resume all, Stop all, and
Reset all operate across the bounded director registry. Reset also clears the
route editor; stop/reset clean the temporary destination marker. Finish actions
in the app are Stop and Loop. Loop runs until the opponents are stopped. Laps,
progress and finishing order come from the distance driven along the path.

Record my route starts and stops recording on the local player's vehicle (not
on opponents, whose AI would be switched off by recording).

## Arrival, stuck, and finish

Each assignment records arrival radius/speed, timeout, progress timestamps,
remaining distance, minimum progress/speed, stuck timeout/action, and bounded
replans. Arrival requires final-destination proximity plus sufficiently low
speed or stopped evidence. Timeout and missing target end with explicit
reasons.

Optional stuck actions in the app are Do nothing, Replan, Respawn from DNA, and
Stop. Replan has a hard count limit. Respawn is never the default. Damaged
vehicles are allowed to continue by default; this mod does not invent a generic
damage threshold.

## Isolation and diagnostics

Commands are addressed to one verified runtime ID. Updating one AI entry does
not alter another, and managed target generations prevent stale respawn
callbacks from controlling a replacement. Diagnostics are bounded and include
mode, status, reason, vehicle/target, destination distance, replans, start
schedule, and recent director events.

## Evidence status

Capability detection, path/no-path, route editing, real target use/removal,
stagger, stop-all, arrival, stuck, replan bounds, marker cleanup, and
cross-vehicle isolation have automated evidence. Actual driving behavior,
traffic integration, arrival, collision recovery, and camera recording remain
interactive Pending.
