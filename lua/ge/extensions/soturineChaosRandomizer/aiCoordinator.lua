-- AI Director coordinator: turns UI requests into one plan per managed
-- opponent and walks every opponent through
--   scheduled -> confirming -> running -> arrived | stopped | failed | ...
-- It owns the destination, the user route and the recorded path. Vehicle and
-- map access stays in aiAdapter/spawnApiAdapter.
--
-- Every delay and deadline here uses simulation time: with the game paused no
-- car can answer or move, so nothing may expire.
local util = require("ge/extensions/soturineChaosRandomizer/util")
local adaptivePolling = require("ge/extensions/soturineChaosRandomizer/adaptivePolling")
local aiAdapter = require("ge/extensions/soturineChaosRandomizer/aiAdapter")
local aiDirector = require("ge/extensions/soturineChaosRandomizer/aiDirector")
local aiModeConfirmation = require("ge/extensions/soturineChaosRandomizer/aiModeConfirmation")
local coverageLimits = require("ge/extensions/soturineChaosRandomizer/coverageLimits")
local destinationMarker = require("ge/extensions/soturineChaosRandomizer/destinationMarker")
local managedRegistry = require("ge/extensions/soturineChaosRandomizer/managedVehicleRegistry")
local pathProgress = require("ge/extensions/soturineChaosRandomizer/pathProgress")
local raceManager = require("ge/extensions/soturineChaosRandomizer/raceManager")
local routePlanner = require("ge/extensions/soturineChaosRandomizer/routePlanner")
local spawnAdapter = require("ge/extensions/soturineChaosRandomizer/spawnApiAdapter")

local M = {}

local PICK_DISTANCE = 2000
local MAX_ROUTE_POINTS = 16
local PROBE_TIMEOUT = 3
local RECORDING_REPLY_TIMEOUT = 5
local RESPAWN_TIMEOUT = 45
-- A recording whose ends are this close is a circuit and can be repeated.
local CIRCUIT_GAP = 30
-- How far into a recording a car may already stand when it starts.
local RECORDING_ENTRY_LENGTH = 100
local PROGRESS_PUBLISH_STEP = 0.05
local TARGET_MODES = {Chase = true, Follow = true, Flee = true}
local SWARM_MODES = {"Follow", "Chase", "Flee", "Roam", "Traffic"}

local QUICK_PRESETS = {
  Follow = {mode = "Follow", speed = 14, aggression = 0.45, avoidCars = true},
  Convoy = {mode = "Follow", preset = "Convoy", speed = 13, aggression = 0.4, avoidCars = true, stagger = 0.25},
  Chase = {mode = "Chase", speed = 22, aggression = 0.75, avoidCars = true},
  Flee = {mode = "Flee", speed = 22, aggression = 0.65, avoidCars = true},
  Traffic = {mode = "Traffic", speed = 15, aggression = 0.45, avoidCars = true},
  Roam = {mode = "Roam", speed = 16, aggression = 0.5, avoidCars = true},
  Swarm = {mode = "Chase", preset = "Swarm", speed = 18, aggression = 0.55, avoidCars = true, stagger = 0.15},
}

-- ctx: runtime (shared state table), adapter, setResult, publishState,
-- publishRace(sections) for a partial Race update, respawnManagedVehicle.
local function create(ctx)
  local runtime, adapter, setResult = ctx.runtime, ctx.adapter, ctx.setResult
  local C = {}

  runtime.aiDirector = aiDirector.create(32)
  runtime.aiDirector.polling = adaptivePolling.create({fastInterval = 0.1, slowInterval = 1, stableThreshold = 3}, 0)
  runtime.destination = destinationMarker.create()
  runtime.aiRoute = routePlanner.create(MAX_ROUTE_POINTS)
  runtime.aiRecording = {status = "idle", sequence = 0}
  runtime.aiModeProbes = {}

  local function clock() return runtime.time.simulationTime end

  local function finish(ok, code, message, details)
    setResult(ok, code, message, details)
    ctx.publishState()
    return ok
  end

  local function competitorFor(handle)
    local lineup = runtime.lineup.current
    for _, competitor in ipairs(lineup and lineup.competitors or {}) do
      if competitor.managedHandle == handle then return competitor end
    end
    return nil
  end

  local function setStatus(entry, status, reason)
    aiDirector.setStatus(runtime.aiDirector, entry.handle, status, reason)
  end

  -- Destination, user route and recording -------------------------------------

  function C.placeAIDestination()
    local ok, result = destinationMarker.placeFromCamera(runtime.destination, PICK_DISTANCE)
    if ok then destinationMarker.snapToNavGraph(runtime.destination, aiAdapter) end
    return finish(ok, ok and "ai_destination_preview" or result,
      ok and "AI destination preview placed; confirm exact or NavGraph-snapped point"
        or "AI destination could not be placed")
  end

  function C.confirmAIDestination(mode)
    local ok, result = destinationMarker.confirm(runtime.destination, mode)
    return finish(ok, ok and "ai_destination_confirmed" or result,
      ok and "AI destination confirmed" or "AI destination confirmation failed")
  end

  function C.clearAIDestination()
    destinationMarker.clear(runtime.destination)
    ctx.publishState()
    return true
  end

  function C.confirmedDestination()
    local destination = runtime.destination
    return destination.active and destination.confirmed and util.deepCopy(destination.point) or nil
  end

  function C.addAIRoutePoint()
    local ok, result = destinationMarker.pick(PICK_DISTANCE)
    if not ok then return finish(false, result, "Route point could not be placed") end
    local added, reason = routePlanner.addPoint(runtime.aiRoute, result)
    if not added then return finish(false, reason, "Route point was rejected") end
    return finish(true, "ai_route_point_added", "Route point added", {count = #runtime.aiRoute.points})
  end

  function C.editAIRoute(action)
    local method = ({
      remove = routePlanner.removeLast, clear = routePlanner.clear, reverse = routePlanner.reverse,
    })[action]
    if not method then return false end
    local ok, reason = method(runtime.aiRoute)
    return finish(ok, ok and "ai_route_updated" or reason,
      ok and "AI route updated" or "AI route could not be updated", {action = action})
  end

  -- The local player drives a route on their own vehicle; "Recorded" replays it
  -- on Race opponents. States: idle -> recording -> processing -> ready|failed.
  function C.setAIRecording(enabled)
    local recording = runtime.aiRecording
    if enabled == true then
      if recording.status == "recording" or recording.status == "processing" then return true end
      local okId, vehicleId = adapter.getCurrentVehicleId()
      if not okId or type(vehicleId) ~= "number" then
        return finish(false, "no_active_vehicle", "Enter a vehicle to record a route")
      end
      if adapter.isPlayerCharacter(vehicleId) then
        return finish(false, "player_on_foot", "Enter a vehicle to record a route")
      end
      local ok, reason = aiAdapter.recording(vehicleId, true)
      if not ok then return finish(false, reason, "Route recording could not start") end
      runtime.aiRecording = {
        status = "recording", vehicleId = vehicleId, sequence = recording.sequence + 1, startedAt = clock(),
      }
      return finish(true, "ai_recording_started", "Recording your route")
    end
    if recording.status ~= "recording" then return true end
    local requestId = "path:" .. tostring(recording.sequence)
    local ok, reason = aiAdapter.recording(recording.vehicleId, false, requestId)
    if not ok then
      recording.status, recording.reason = "failed", reason
      return finish(false, reason, "Route recording could not be stopped")
    end
    recording.status, recording.requestId, recording.stoppedAt = "processing", requestId, clock()
    return finish(true, "ai_recording_processing", "Reading the recorded route")
  end

  -- Reply from the Vehicle Lua path recorder. Only the pending request from the
  -- recording vehicle is accepted; every point must be finite.
  function C.onRecordedPath(payload)
    local recording = runtime.aiRecording
    if type(payload) ~= "table" or recording.status ~= "processing"
      or payload.requestId ~= recording.requestId or tonumber(payload.vehicleId) ~= recording.vehicleId
    then return false end
    local source = type(payload.points) == "table" and payload.points or {}
    local points = {}
    for _, value in ipairs(source) do
      local point = routePlanner.point(value)
      if not point then points = {}; break end
      point.v = util.isFinite(tonumber(value.v)) and tonumber(value.v) or nil
      points[#points + 1] = point
    end
    if #points < 2 or not aiAdapter.encodeScript(points) then
      recording.status, recording.reason, recording.points = "failed", "ai_recording_too_short", nil
      finish(false, "ai_recording_too_short", "The recorded route is too short or invalid; drive a little further")
      return true
    end
    local duration = tonumber(source[#source].t)
    recording.status, recording.reason, recording.points = "ready", nil, points
    recording.pointCount, recording.duration = #points, util.isFinite(duration) and duration or nil
    recording.circuit = pathProgress.pointDistance(points[1], points[#points]) <= CIRCUIT_GAP
    finish(true, "ai_recording_ready", "Recorded route ready for Race opponents", {points = #points})
    return true
  end

  -- A recorder that never answers must not leave the button disabled forever.
  local function checkRecording()
    local recording = runtime.aiRecording
    local reason
    if recording.status == "processing" and clock() - (recording.stoppedAt or 0) >= RECORDING_REPLY_TIMEOUT then
      reason = "ai_recording_timeout"
    elseif recording.status == "recording" and not aiAdapter.targetExists(recording.vehicleId) then
      reason = "ai_recording_vehicle_lost"
    end
    if not reason then return end
    recording.status, recording.reason = "failed", reason
    finish(false, reason, "The route recording did not finish")
  end

  -- Plans ----------------------------------------------------------------------

  -- What is left of the recording for a car at this position. A new start may
  -- skip the first metres so a car on the grid is not sent backwards.
  local function recordedScript(recording, frame, from)
    local points, first = recording.points, from or 1
    if not from and frame then
      local travelled, previous = 0, nil
      for index, point in ipairs(points) do
        if previous then travelled = travelled + pathProgress.pointDistance(previous, point) end
        if travelled > RECORDING_ENTRY_LENGTH then break end
        local ahead = (point.x - frame.position.x) * frame.forward.x + (point.y - frame.position.y) * frame.forward.y
        if ahead > 3 then first = index; break end
        previous = point
      end
    end
    first = math.min(first, #points - 1)
    local script = {}
    for index = first, #points do script[#script + 1] = points[index] end
    return script
  end

  -- Fills the options one start command needs. resume keeps what was driven.
  local function planVehicle(entry, resume)
    local options, mode = entry.options, entry.mode
    if TARGET_MODES[mode] then
      local ok = aiAdapter.targetExists(options.targetVehicleId)
      return ok, not ok and "ai_target_missing" or nil
    end
    if not aiDirector.FINITE_MODES[mode] then return true end
    local ok, frame = spawnAdapter.objectFrame(entry.vehicleId)
    if not ok then return false, "vehicle_position_unavailable" end
    if mode == "Recorded" then
      local recording = entry.recording
      if not recording then return false, "ai_recording_missing" end
      local from = resume and entry.track and pathProgress.nextIndex(entry.track) + (entry.scriptOffset or 0) or nil
      options.script = recordedScript(recording, frame, from)
      entry.scriptOffset = #recording.points - #options.script
      entry.track = pathProgress.create(options.script)
      return true
    end
    local points = entry.points
    if resume and entry.track and entry.route then
      points = routePlanner.remaining(points, entry.route, entry.track)
    end
    local planned, reason = routePlanner.plan(aiAdapter, frame.position, points, {
      loop = options.loop == true, maximum = coverageLimits.DEFAULTS.maxAIRouteNodes,
    })
    if not planned then return false, reason end
    entry.points, entry.route, options.targets = points, planned, planned.targets
    entry.lapsBefore = entry.laps or 0
    entry.track = pathProgress.create(planned.positions, planned.loop)
    return true
  end

  -- Generous on purpose: stuck cars are found by the stuck monitor.
  local function deadline(entry)
    if not entry.timeout then return nil end
    local speed = math.max(4, tonumber(entry.options.speed) or 15)
    return math.max(300, 4 * (entry.track and entry.track.length or 0) / speed)
  end

  local function noteDispatch(competitor, values)
    competitor.aiDispatch = util.shallowMerge(competitor.aiDispatch or {}, util.shallowMerge({
      vehicleId = competitor.currentVehicleId,
      slotId = competitor.slotId or tostring(competitor.index),
    }, values))
  end

  -- Starting -------------------------------------------------------------------

  local function selectedHandles(options, lineup)
    if type(options.handles) == "table" and #options.handles > 0 then return options.handles end
    if not lineup then return util.deepCopy(runtime.managedVehicles.order) end
    local ordered, result = {}, {}
    for _, competitor in ipairs(lineup.competitors or {}) do
      if competitor.managedHandle then ordered[#ordered + 1] = competitor end
    end
    table.sort(ordered, function(left, right)
      local leftPosition = tonumber(left.position) or tonumber(left.index) or 0
      local rightPosition = tonumber(right.position) or tonumber(right.index) or 0
      return leftPosition == rightPosition and tostring(left.id) < tostring(right.id)
        or leftPosition < rightPosition
    end)
    for _, competitor in ipairs(ordered) do result[#result + 1] = competitor.managedHandle end
    return result
  end

  local function pathSource(mode)
    if mode == "Destination" then
      local point = C.confirmedDestination()
      return point and {points = {point}} or nil, "ai_destination_missing"
    elseif mode == "Route" then
      if #runtime.aiRoute.points == 0 then return nil, "route_points_missing" end
      return {points = util.deepCopy(runtime.aiRoute.points)}
    elseif mode == "Recorded" then
      if runtime.aiRecording.status ~= "ready" then return nil, "ai_recording_missing" end
      -- Replacing runtime.aiRecording later never changes a running car.
      return {recording = runtime.aiRecording}
    end
    return {}
  end

  local function schedule(handle, order, mode, options, capabilities, convoyTarget)
    local managed, reason = managedRegistry.readyEntry(runtime.managedVehicles, handle)
    local competitor = competitorFor(handle)
    if managed and competitor then
      local eligible, eligibilityReason = raceManager.aiEligibility(competitor, true, capabilities[mode] == true)
      if not eligible then managed, reason = nil, eligibilityReason end
    end
    if not managed then return nil, reason end
    local occupied = aiAdapter.occupancyReason(managed.vehicleId)
    if occupied then return nil, occupied end
    local vehicleOptions = util.deepCopy(options)
    vehicleOptions.handles = nil
    if options.preset == "Swarm" then mode = SWARM_MODES[(order - 1) % #SWARM_MODES + 1] end
    vehicleOptions.targetGeneration = managed.targetGeneration
    vehicleOptions.delay = (tonumber(options.delay) or 0) + (order - 1) * (tonumber(options.stagger) or 0)
    if TARGET_MODES[mode] then
      local targetId = math.floor(tonumber(options.preset == "Convoy" and convoyTarget or options.targetVehicleId) or -1)
      if targetId == managed.vehicleId then return nil, "ai_target_invalid" end
      vehicleOptions.targetVehicleId = targetId
    end
    local source, sourceReason = pathSource(mode)
    if not source then return nil, sourceReason end
    if mode == "Destination" or mode == "Recorded" and not source.recording.circuit then vehicleOptions.loop = false end
    -- Planned on a detached entry first: a refused plan leaves the director and
    -- whatever this car was doing untouched.
    local draft = {
      handle = handle, vehicleId = managed.vehicleId, mode = mode, options = vehicleOptions,
      points = source.points, recording = source.recording,
    }
    local planned, planReason = planVehicle(draft, false)
    if not planned then return nil, planReason end
    local entry, assignReason = aiDirector.assign(runtime.aiDirector, handle, managed.vehicleId, mode,
      vehicleOptions, clock())
    if not entry then return nil, assignReason end
    for _, field in ipairs({"points", "recording", "route", "track", "scriptOffset"}) do entry[field] = draft[field] end
    entry.options, entry.laps, entry.lapsBefore = vehicleOptions, 0, 0
    entry.name = competitor and competitor.name or managed.metadata and managed.metadata.name
    entry.timeout = deadline(entry)
    managedRegistry.setAIState(runtime.managedVehicles, handle, managed.targetGeneration,
      {status = "scheduled", mode = mode})
    if competitor then
      competitor.aiState, competitor.aiReady, competitor.aiCommandDispatched = "SCHEDULED", true, false
      noteDispatch(competitor, {
        behaviorRequested = mode, targetVehicleId = vehicleOptions.targetVehicleId, aiCommand = mode,
        dispatchResult = "SCHEDULED", readbackState = "PENDING",
      })
    end
    return entry
  end

  function C.startManagedAI(options)
    options = type(options) == "table" and util.deepCopy(options) or {}
    options.speed = tonumber(options.speed) or tonumber(options.speedKph) and tonumber(options.speedKph) / 3.6 or nil
    options.loop = options.loop == true or options.finishAction == "loop"
    local lineup = runtime.lineup.current
    if lineup and lineup.active == true then
      return finish(false, "race_formation_not_ready", "Race AI cannot start while opponents are still being generated.")
    end
    -- Positioning gives every car a new generation; a respawn (no kind) only one.
    local placement = runtime.spawnDirector and runtime.spawnDirector.run
    if placement and placement.active and placement.kind then
      return finish(false, "spawn_director_busy", "Race AI cannot start while opponents are being positioned.")
    end
    -- Slots are independent: any AI-usable opponent can start while failed or
    -- skipped slots are reported, never used to block the others.
    if lineup and raceManager.summary(lineup).aiReady == 0 then
      return finish(false, "race_no_ai_ready_competitors",
        "No opponent is ready for AI. Fix generation or placement first.")
    end
    if #runtime.managedVehicles.order == 0 then
      return finish(false, "race_no_managed_vehicles", "No managed race cars are available. Place cars first.")
    end
    local mode = options.mode or "Destination"
    local capabilities = aiAdapter.capabilities()
    if capabilities[mode] ~= true then
      local reason = (mode == "Destination" or mode == "Route") and capabilities.navgraphReason
        or mode == "Recorded" and capabilities.recordedReason or capabilities.scriptedReason
      return finish(false, "ai_mode_unavailable", reason)
    end
    local anyActive = false
    for _, entry in pairs(runtime.aiDirector.entries) do anyActive = anyActive or aiDirector.ACTIVE[entry.status] end
    if not anyActive then runtime.aiDirector.finishCount = 0 end

    local selected = selectedHandles(options, lineup)
    local started, failures, lastVehicleId = 0, {}, nil
    for order, handle in ipairs(selected) do
      local entry, reason = schedule(handle, order, mode, options, capabilities, lastVehicleId)
      if entry then
        -- A convoy car follows the last car that really starts, never a gap.
        started, lastVehicleId = started + 1, entry.vehicleId
      else
        failures[#failures + 1] = {handle = handle, reason = reason}
        local previous = runtime.aiDirector.entries[handle]
        local competitor = competitorFor(handle)
        if competitor and not (previous and aiDirector.ACTIVE[previous.status]) then
          competitor.aiState, competitor.aiReady, competitor.aiCommandDispatched = "REJECTED", false, false
          noteDispatch(competitor, {
            behaviorRequested = mode, dispatchResult = "REJECTED", readbackState = "NOT_STARTED",
            failureReason = reason,
          })
        end
      end
    end
    if started > 0 then adaptivePolling.wake(runtime.aiDirector.polling, clock()) end
    local code = started > 0 and #failures > 0 and "ai_director_scheduled_partial"
      or started > 0 and "ai_director_scheduled" or "ai_director_failed"
    return finish(started > 0, code,
      started > 0 and "AI Director scheduled managed vehicles"
        or "Managed race cars could not start. Check Drive details and NavGraph availability.",
      {requested = #selected, started = started, failed = #failures, failures = failures})
  end

  function C.startAIQuickPreset(name)
    local options = util.deepCopy(QUICK_PRESETS[name])
    if not options then
      return finish(false, "ai_quick_preset_invalid", "The selected AI preset is unavailable")
    end
    if TARGET_MODES[options.mode] then
      local lineup = runtime.lineup.current
      local playerVehicleId = lineup and tonumber(lineup.playerVehicleId or lineup.playerParticipantVehicleId)
      if not playerVehicleId then
        local ok, value = adapter.getCurrentVehicleId()
        playerVehicleId = ok and value or nil
      end
      if type(playerVehicleId) ~= "number" then
        return finish(false, "ai_quick_preset_target_missing", "This AI preset needs an active local player vehicle")
      end
      options.targetVehicleId = playerVehicleId
    end
    return C.startManagedAI(options)
  end

  -- Projection of one entry into the registry and its Race slot ----------------

  local function project(entry)
    local managed = runtime.managedVehicles.entries[entry.handle]
    if not managed then return end
    managedRegistry.setAIState(runtime.managedVehicles, entry.handle, managed.targetGeneration, {
      status = entry.status, reason = entry.reason, mode = entry.mode,
      distance = entry.distanceToDestination, replans = entry.replanCount,
      modeConfirmation = entry.modeConfirmation and entry.modeConfirmation.status or nil,
    })
    local competitor = competitorFor(entry.handle)
    if not competitor then return end
    local modeConfirmed = entry.modeConfirmation and entry.modeConfirmation.status == "confirmed"
    local moving = tonumber(entry.speed) and entry.speed >= 0.5
    competitor.aiState = string.upper(tostring(entry.status))
    competitor.aiCommandDispatched = entry.dispatchResult == "QUEUED"
    if moving then competitor.drivable, competitor.drivabilityState = true, "MOTION_OBSERVED" end
    competitor.aiReady = competitor.placementReady == true and competitor.drivable == true
      and entry.status ~= "failed" and entry.status ~= "dnf"
    noteDispatch(competitor, {
      vehicleId = entry.vehicleId, behaviorRequested = entry.mode,
      targetVehicleId = entry.options.targetVehicleId, aiCommand = entry.mode,
      dispatchResult = entry.dispatchResult or "PENDING",
      readbackState = modeConfirmed and "CONFIRMED" or moving and "MOTION_CONFIRMED"
        or entry.reason == "mode_confirmation_unavailable" and "UNAVAILABLE" or competitor.aiState,
      failureReason = entry.dispatchFailureReason or entry.status == "failed" and entry.reason or nil,
    })
  end

  -- Pause, resume, stop, reset ---------------------------------------------------

  local function applyControl(action)
    local affected, reason = aiDirector.controlAll(runtime.aiDirector, action, clock(), function(entry, disable)
      aiAdapter.stop(entry.vehicleId, disable)
    end)
    for _, handle in ipairs(runtime.aiDirector.order) do
      local entry = runtime.aiDirector.entries[handle]
      if entry then
        if action == "resume" and entry.status == "scheduled" then entry.replanOnStart = true end
        project(entry)
      end
    end
    if affected > 0 then adaptivePolling.wake(runtime.aiDirector.polling, clock()) end
    return affected, reason
  end

  function C.controlManagedAI(action)
    local affected, reason = applyControl(action)
    if reason then return finish(false, reason, "AI Director control was rejected") end
    if action == "reset" then
      destinationMarker.clear(runtime.destination)
      routePlanner.clear(runtime.aiRoute)
    elseif affected == 0 then
      return finish(false, "ai_no_vehicle_to_" .. action, "No opponent can " .. action .. " right now")
    end
    return finish(true, "ai_" .. action, "AI Director " .. action .. " applied", {affected = affected})
  end

  -- Cars moved back to a formation stand still there until AI starts again.
  function C.stopForPlacement() applyControl("stop") end

  -- The map or the extension is going away: nothing recorded or placed on this
  -- map may be used on the next one.
  function C.clear()
    applyControl("reset")
    local sequence = runtime.aiRecording.sequence
    if runtime.aiRecording.status == "recording" then
      aiAdapter.recording(runtime.aiRecording.vehicleId, false, "discard")
    end
    local polling = runtime.aiDirector.polling
    runtime.aiDirector = aiDirector.create(32)
    runtime.aiDirector.polling = polling
    adaptivePolling.stop(polling)
    destinationMarker.clear(runtime.destination)
    routePlanner.clear(runtime.aiRoute)
    runtime.aiRecording = {status = "idle", sequence = sequence}
    runtime.aiModeProbes = {}
  end

  -- Per-vehicle steps ------------------------------------------------------------

  local function fail(entry, reason)
    entry.dispatchFailureReason = reason
    setStatus(entry, "failed", reason)
  end

  local function reschedule(entry, now, delay, reason, resume)
    entry.startAt, entry.replanOnStart, entry.resumeOnStart = now + delay, true, resume ~= false
    setStatus(entry, "scheduled", reason)
  end

  local function dispatch(entry, now)
    local managed, reason = managedRegistry.readyEntry(runtime.managedVehicles, entry.handle, entry.targetGeneration)
    local ok = managed ~= nil
    if ok and (entry.replanOnStart or TARGET_MODES[entry.mode]) then
      ok, reason = planVehicle(entry, entry.resumeOnStart ~= false)
    end
    if ok then ok, reason = aiAdapter.start(entry.vehicleId, entry.mode, entry.options) end
    entry.replanOnStart, entry.resumeOnStart = nil, nil
    entry.dispatchResult = ok and "QUEUED" or "REJECTED"
    if not ok then return fail(entry, reason) end
    entry.dispatchFailureReason, entry.routeDone = nil, nil
    entry.startedAt, entry.lastProgressAt, entry.lastDistance = now, now, nil
    entry.raceStartedAt = entry.raceStartedAt or now
    runtime.aiModeProbeSequence = (runtime.aiModeProbeSequence or 0) + 1
    entry.modeProbeRequestId = entry.handle .. ":" .. tostring(runtime.aiModeProbeSequence)
    if aiAdapter.requestMode(entry.vehicleId, entry.modeProbeRequestId) then
      entry.modeConfirmation = aiModeConfirmation.create(
        entry.vehicleId, entry.targetGeneration, entry.mode, now, PROBE_TIMEOUT)
      setStatus(entry, "confirming", "mode_confirmation_pending")
    else
      setStatus(entry, "running", "mode_confirmation_unavailable")
    end
  end

  local function confirm(entry, now)
    if not managedRegistry.readyEntry(runtime.managedVehicles, entry.handle, entry.targetGeneration) then
      aiModeConfirmation.destroyed(entry.modeConfirmation)
      return fail(entry, "vehicle_destroyed")
    end
    local probe = runtime.aiModeProbes[entry.vehicleId]
    local observed = probe and probe.requestId == entry.modeProbeRequestId and probe.mode or nil
    local result = aiModeConfirmation.observe(entry.modeConfirmation, observed, now, entry.targetGeneration)
    if result == "confirmed" then setStatus(entry, "running", "mode_confirmed")
    elseif result == "timeout" then
      -- No reply is unknown, not failure: the command was accepted and movement
      -- monitoring still applies, but nothing is claimed confirmed.
      setStatus(entry, "running", "mode_confirmation_unavailable")
    elseif result == "mismatch" or result == "stale" then
      aiAdapter.stop(entry.vehicleId, false)
      fail(entry, "ai_mode_" .. result)
    end
  end

  local function arrive(entry, now, reason)
    if entry.options.loop == true then
      -- The recorder path has no lap support, and a road circuit can run out of
      -- laps: both simply start again.
      entry.laps = (entry.laps or 0) + (entry.mode == "Recorded" and 1 or 0)
      return reschedule(entry, now, 0.25, "ai_lap_completed", false)
    end
    if entry.finishAction ~= "keep" then aiAdapter.stop(entry.vehicleId, entry.finishAction == "disable") end
    runtime.aiDirector.finishCount = (runtime.aiDirector.finishCount or 0) + 1
    entry.finishPosition = runtime.aiDirector.finishCount
    entry.elapsed = now - (entry.raceStartedAt or now)
    entry.routeProgress = 1
    setStatus(entry, "arrived", reason)
  end

  local function recoverStuck(entry, now, action)
    aiDirector.log(runtime.aiDirector, "ai_stuck", {handle = entry.handle, action = action})
    if action == "none" then return end
    if action == "replan" then
      if aiDirector.requestReplan(runtime.aiDirector, entry.handle) then
        return reschedule(entry, now, 0, "ai_replan", true)
      end
    elseif action == "reset" then
      aiAdapter.stop(entry.vehicleId, true)
      return reschedule(entry, now, 0.25, "stuck_reset", true)
    elseif action == "respawn" then
      if ctx.respawnManagedVehicle(entry.handle) == true then
        entry.respawnDeadline = now + RESPAWN_TIMEOUT
        return setStatus(entry, "recovering", "stuck_respawn")
      end
    end
    aiAdapter.stop(entry.vehicleId, false)
    if action == "dnf" then
      local competitor = competitorFor(entry.handle)
      if competitor then competitor.raceStatus = "DNF" end
      return setStatus(entry, "dnf", "stuck_dnf")
    end
    setStatus(entry, "stuck", action)
  end

  local function monitor(entry, now)
    local occupied = aiAdapter.occupancyReason(entry.vehicleId)
    if occupied == "vehicle_human_occupied" then
      -- Someone took the wheel: give them the controls and stay out.
      aiAdapter.stop(entry.vehicleId, true)
      return setStatus(entry, "released", occupied)
    end
    local managed, managedReason = managedRegistry.readyEntry(
      runtime.managedVehicles, entry.handle, entry.targetGeneration)
    local okPosition, position = spawnAdapter.objectPosition(entry.vehicleId)
    local okSpeed, speed = spawnAdapter.objectSpeed(entry.vehicleId)
    local distance
    if okPosition and entry.track and entry.track.length > 0 then
      if pathProgress.advance(entry.track, position) then entry.lastProgressAt = now end
      entry.routeProgress = pathProgress.fraction(entry.track)
      if entry.track.closed then entry.laps = entry.lapsBefore + entry.track.laps end
    end
    if okPosition and entry.mode == "Destination" then
      distance = pathProgress.pointDistance(position, entry.points[1])
    end
    local remaining, arrivedAhead
    if entry.track and not entry.track.closed and entry.options.loop ~= true then
      remaining, arrivedAhead = entry.track.length - entry.track.distance, 0
      for _, other in pairs(runtime.aiDirector.entries) do
        if other.status == "arrived" and other.mode == entry.mode then arrivedAhead = arrivedAhead + 1 end
      end
    end
    local event, reason = aiDirector.observe(runtime.aiDirector, entry.handle, {
      remaining = remaining, arrivedAhead = arrivedAhead,
      vehicleMissing = managed == nil or not okPosition,
      targetMissing = TARGET_MODES[entry.mode] and not aiAdapter.targetExists(entry.options.targetVehicleId),
      distance = distance, speed = okSpeed and speed or nil, routeDone = entry.routeDone,
    }, now)
    if event == "arrived" then arrive(entry, now, reason)
    elseif event == "timeout" or event == "stopped" then
      aiAdapter.stop(entry.vehicleId, false)
      setStatus(entry, event, managedReason or reason)
    elseif event == "stuck" then recoverStuck(entry, now, reason) end
  end

  -- A respawned car has a new vehicle and generation; drive on from there.
  local function recover(entry, now)
    local managed = managedRegistry.readyEntry(runtime.managedVehicles, entry.handle)
    if managed then
      entry.vehicleId, entry.targetGeneration = managed.vehicleId, managed.targetGeneration
      return reschedule(entry, now, 0, "respawned", true)
    end
    if now >= (entry.respawnDeadline or 0) then fail(entry, "ai_respawn_failed") end
  end

  local STEPS = {
    confirming = confirm, running = monitor, recovering = recover,
    scheduled = function(entry, now) if now >= entry.startAt then dispatch(entry, now) end end,
  }

  -- Pending commands are handled on every poll; running cars take turns.
  local function dueHandles()
    local director, handles, hasActive = runtime.aiDirector, {}, false
    local running = {}
    for _, handle in ipairs(director.order) do
      local entry = director.entries[handle]
      if entry and entry.status == "running" then running[#running + 1] = handle
      elseif entry and STEPS[entry.status] then handles[#handles + 1], hasActive = handle, true end
    end
    local batch = math.ceil(#running / 4)
    for _ = 1, batch do
      director.pollCursor = (director.pollCursor or 0) % #running + 1
      handles[#handles + 1] = running[director.pollCursor]
    end
    return handles, hasActive or #running > 0
  end

  function C.update()
    checkRecording()
    local now, polling = clock(), runtime.aiDirector.polling
    if not adaptivePolling.due(polling, now) then return false end
    local handles, hasActive = dueHandles()
    if not hasActive then adaptivePolling.stop(polling); return true end
    local changed, publish = false, false
    for _, handle in ipairs(handles) do
      local entry = runtime.aiDirector.entries[handle]
      local status = entry.status
      STEPS[status](entry, now)
      project(entry)
      if entry.status ~= status then changed, publish = true, true end
      local visible = (entry.laps or 0) + (entry.routeProgress or 0)
      if math.abs(visible - (entry.publishedProgress or 0)) >= PROGRESS_PUBLISH_STEP then
        entry.publishedProgress, publish = visible, true
      end
    end
    adaptivePolling.observed(polling, now, changed)
    if publish then ctx.publishRace({aiDirector = C.publicState()}) end
    return true
  end

  -- Reply from aiAdapter.requestMode, sent by Vehicle Lua with its own ID.
  function C.onAIModeProbe(vehicleId, requestId, mode)
    vehicleId = tonumber(vehicleId)
    if not vehicleId or type(requestId) ~= "string" or type(mode) ~= "string" then return false end
    runtime.aiModeProbes[vehicleId] = {requestId = requestId, mode = mode}
    adaptivePolling.wake(runtime.aiDirector.polling, clock())
    return true
  end

  -- Engine hook: the vehicle AI reached the end of its path and parked. Until
  -- the probe for the current command has answered, it may belong to the path
  -- that command replaced.
  function C.onAiRouteDone(vehicleId)
    vehicleId = tonumber(vehicleId)
    for _, handle in ipairs(runtime.aiDirector.order) do
      local entry = runtime.aiDirector.entries[handle]
      if entry and entry.vehicleId == vehicleId and aiDirector.FINITE_MODES[entry.mode] then
        local probe = runtime.aiModeProbes[vehicleId]
        if entry.status == "running"
          or entry.status == "confirming" and probe and probe.requestId == entry.modeProbeRequestId
        then
          entry.routeDone = true
          adaptivePolling.wake(runtime.aiDirector.polling, clock())
          return true
        end
      end
    end
    return false
  end

  -- Switches the AI off on a vehicle that is about to be removed or replaced.
  function C.release(vehicleId)
    return aiAdapter.stop(vehicleId, true)
  end

  function C.draw(bindings)
    return destinationMarker.draw(runtime.destination, bindings, runtime.aiRoute.points)
  end

  function C.publicState()
    local recording = runtime.aiRecording
    return {
      capabilities = aiAdapter.capabilities(),
      vehicles = aiDirector.list(runtime.aiDirector),
      destination = util.deepCopy(runtime.destination),
      route = util.deepCopy(runtime.aiRoute),
      recording = {
        status = recording.status, points = recording.pointCount or 0,
        duration = recording.duration, reason = recording.reason, circuit = recording.circuit == true,
      },
      diagnostics = runtime.uiMode == "collapsed" and {} or {count = #runtime.aiDirector.diagnostics},
    }
  end

  return C
end

M.create = create
M.QUICK_PRESETS = QUICK_PRESETS

return M
