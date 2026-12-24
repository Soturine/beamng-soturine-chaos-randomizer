local S = require("tests/lua/support")
local aiAdapter = S.aiAdapter
local aiDirector = S.aiDirector
local assert = S.assert
local destinationMarker = S.destinationMarker
local equal = S.equal
local loadVehicleExtension = S.loadVehicleExtension
local near = S.near
local p1 = S.p1
local pipelineHarness = S.pipelineHarness
local raceManager = S.raceManager
local routePlanner = S.routePlanner
local spawnApiAdapter = S.spawnApiAdapter
local truthy = S.truthy
local withWorld040 = S.withWorld040

local tests = {}

tests.v060_navgraph_routes_and_ai_bounds = function()
  local fake = {
    findClosestRoad = function(position) return true, position.x < 5 and "start" or "finish" end,
    getPath = function(first, second) return true, {first, "middle", second} end,
  }
  local route = assert(routePlanner.destinationRoute(fake, {x = 0, y = 0, z = 0}, {x = 10, y = 0, z = 0}, 10))
  equal(route.kind, "NavGraph")
  equal(#route.nodes, 3)
  local noRoute, reason = routePlanner.destinationRoute({findClosestRoad = fake.findClosestRoad, getPath = function() return false end},
    {x = 0, y = 0, z = 0}, {x = 10, y = 0, z = 0}, 10)
  equal(noRoute, nil); equal(reason, "navgraph_route_unreachable")
  local director = aiDirector.create(1)
  local entry = assert(aiDirector.assign(director, "one", 1, "Destination", {delay = 2, arrivalRadius = 5}, 10))
  equal(entry.startAt, 12)
  local rejected, limitReason = aiDirector.assign(director, "two", 2, "Traffic", {}, 10)
  equal(rejected, nil); equal(limitReason, "ai_vehicle_limit")
  local staggered = aiDirector.create(3)
  local first = assert(aiDirector.assign(staggered, "first", 11, "Traffic", {delay = 0}, 5))
  local second = assert(aiDirector.assign(staggered, "second", 12, "Traffic", {delay = 0.4}, 5))
  local third = assert(aiDirector.assign(staggered, "third", 13, "Traffic", {delay = 0.8}, 5))
  near(second.startAt - first.startAt, 0.4, 1e-8)
  near(third.startAt - second.startAt, 0.4, 1e-8)
  aiDirector.setStatus(staggered, "first", "running", "fixture")
  aiDirector.setStatus(staggered, "second", "running", "fixture")
  aiDirector.setStatus(staggered, "third", "running", "fixture")
  local stoppedIds = {}
  local stopped = aiDirector.controlAll(staggered, "stop", 6, function(vehicleId) stoppedIds[vehicleId] = true end)
  equal(stopped, 3)
  truthy(stoppedIds[11] and stoppedIds[12] and stoppedIds[13])
  equal(staggered.entries.first.status, "stopped")
  equal(staggered.entries.second.status, "stopped")
  equal(staggered.entries.third.status, "stopped")
  local originalMap = map
  map = nil
  local detected = aiAdapter.capabilities()
  map = originalMap
  equal(detected.Destination, false)
  equal(detected.Scripted, false)
  local scripted, scriptedReason = aiAdapter.start(1, "Scripted", {})
  equal(scripted, false); equal(scriptedReason, "ai_mode_scripted_unavailable")
end

tests.v060_route_editor_ai_progress_and_isolation = function()
  local routeState = routePlanner.create(4)
  truthy(routePlanner.addPoint(routeState, {x = 1, y = 0, z = 0}))
  truthy(routePlanner.addPoint(routeState, {x = 2, y = 0, z = 0}))
  truthy(routePlanner.reverse(routeState))
  equal(routeState.points[1].x, 2)
  truthy(routePlanner.removeLast(routeState))
  equal(#routeState.points, 1)
  truthy(routePlanner.clear(routeState))
  equal(#routeState.points, 0)

  local fake = {
    findClosestRoad = function(position) return true, "n" .. tostring(position.x), nil end,
    getPath = function(first, second) return true, {first, second} end,
  }
  local loopRoute = assert(routePlanner.routeThrough(fake, {x = 0, y = 0, z = 0}, {
    {x = 1, y = 0, z = 0}, {x = 2, y = 0, z = 0},
  }, 20, true))
  truthy(#loopRoute.nodes >= 3)
  equal(loopRoute.points[1].x, loopRoute.points[#loopRoute.points].x)

  local director = aiDirector.create(2)
  local arrival = assert(aiDirector.assign(director, "arrival", 10, "Destination", {
    arrivalRadius = 5, arrivalSpeed = 1, timeout = 30, targetGeneration = 7,
  }, 0))
  aiDirector.setStatus(director, "arrival", "running", "fixture")
  arrival.startedAt = 0
  equal(aiDirector.observe(director, "arrival", {distance = 4, speed = 5}, 1), "running")
  local arrived, arrivedReason = aiDirector.observe(director, "arrival", {distance = 3, speed = 0.5}, 2)
  equal(arrived, "arrived"); equal(arrivedReason, "arrival_confirmed")

  local stuck = assert(aiDirector.assign(director, "stuck", 11, "Destination", {
    recoveryWhenStuck = true, stuckAction = "replan", stuckTimeout = 3,
    minimumSpeed = 1, maxReplans = 1,
  }, 0))
  aiDirector.setStatus(director, "stuck", "running", "fixture")
  stuck.startedAt, stuck.lastProgressAt = 0, 0
  equal(aiDirector.observe(director, "stuck", {distance = 100, speed = 0}, 0), "running")
  local stuckEvent, stuckAction = aiDirector.observe(director, "stuck", {distance = 100, speed = 0}, 4)
  equal(stuckEvent, "stuck"); equal(stuckAction, "replan")
  truthy(aiDirector.requestReplan(director, "stuck"))
  truthy(not aiDirector.requestReplan(director, "stuck"))

  aiDirector.setStatus(director, "arrival", "running", "fixture")
  local stopped, targetReason = aiDirector.observe(director, "arrival", {targetMissing = true}, 3)
  -- Destination has no live target, so targetMissing is deliberately ignored.
  equal(stopped, "running"); equal(targetReason, nil)

  local chaseDirector = aiDirector.create(1)
  local chaseEntry = assert(aiDirector.assign(chaseDirector, "chase", 12, "Chase", {targetVehicleId = 20}, 0))
  aiDirector.setStatus(chaseDirector, "chase", "running", "fixture")
  chaseEntry.startedAt = 0
  local removed, removedReason = aiDirector.observe(chaseDirector, "chase", {targetMissing = true}, 1)
  equal(removed, "stopped"); equal(removedReason, "ai_target_removed")

  local oldLookup, oldBe = getObjectByID, rawget(_G, "be")
  local commands = {}
  getObjectByID = function(id)
    return {queueLuaCommand = function(_, command) commands[id] = (commands[id] or "") .. command end}
  end
  _G.be = {getPlayerVehicleID = function() return 20 end}
  local chaseOk = aiAdapter.start(10, "Chase", {
    targetVehicleId = 20, speed = 15, speedMode = "limit", aggression = 0.5,
  })
  getObjectByID, _G.be = oldLookup, oldBe
  truthy(chaseOk)
  truthy(commands[10]:find("setTargetObjectID%(20%)") ~= nil)
  equal(commands[20], nil)

  local marker = destinationMarker.create()
  marker.exactPoint, marker.point, marker.status = {x = 1, y = 2, z = 3}, {x = 1, y = 2, z = 3}, "preview"
  truthy(destinationMarker.confirm(marker, "exact"))
  truthy(marker.active and marker.confirmed)
  truthy(destinationMarker.clear(marker))
  truthy(not marker.active and marker.point == nil)
end

tests.v060_public_state_exposes_lineup_spawn_ai_and_coverage = function()
  local harness = pipelineHarness.new()
  local state = harness.main.requestState()
  truthy(type(state.lineup) == "table")
  truthy(type(state.spawnDirector) == "table")
  truthy(type(state.aiDirector) == "table")
  truthy(type(state.coverage) == "table" or state.coverage == nil)
  local empty = pipelineHarness.new({noActive = true})
  truthy(not empty.main.scramble({manualSeed = "no-active-v060"}))
  equal(empty.main.requestState().lastResult.message,
    "Scramble requires an active vehicle. Use Random Car or Spawn Safe Vehicle.")
end

tests.v069_ai_mode_confirmation_handles_all_terminal_outcomes = function()
  local confirmed = p1.aiConfirmation.create(10, 2, "Destination", 0, 1)
  equal(confirmed.expectedMode, "manual")
  -- ai.driveUsingPath leaves Vehicle Lua ai.mode at "manual" (0.40.4 ai.lua).
  equal(p1.aiConfirmation.observe(confirmed, "traffic", 0.05, 2), "pending")
  equal(p1.aiConfirmation.observe(confirmed, "manual", 0.1, 2), "confirmed")
  equal(p1.aiConfirmation.observe(p1.aiConfirmation.create(16, 2, "Roam", 0, 1), "random", 0.1, 2), "confirmed")
  equal(p1.aiConfirmation.observe(p1.aiConfirmation.create(17, 2, "Recorded", 0, 1), "manual", 0.1, 2), "confirmed")
  local mismatch = p1.aiConfirmation.create(11, 3, "Chase", 0, 0.5)
  equal(p1.aiConfirmation.observe(mismatch, "follow", 0.1, 3), "pending")
  equal(p1.aiConfirmation.observe(mismatch, "follow", 0.5, 3), "mismatch")
  local timeout = p1.aiConfirmation.create(12, 4, "Follow", 0, 0.5)
  equal(p1.aiConfirmation.observe(timeout, nil, 0.5, 4), "timeout")
  local destroyed = p1.aiConfirmation.create(14, 6, "Route", 0, 1)
  equal(p1.aiConfirmation.destroyed(destroyed), "destroyed")
  local stale = p1.aiConfirmation.create(15, 7, "Chase", 0, 1)
  equal(p1.aiConfirmation.observe(stale, "chase", 0.1, 8), "stale")
end

tests.v079_ai_eligibility_requires_physical_placement_drivability_and_capability = function()
  local competitor = {
    managedHandle = "managed-1", currentVehicleId = 41,
    generationReady = true, placementReady = true, drivable = true,
  }
  truthy(raceManager.aiEligibility(competitor, true, true))
  competitor.placementReady = false
  local eligible, reason = raceManager.aiEligibility(competitor, true, true)
  equal(eligible, false); equal(reason, "race_ai_placement_not_ready")
  competitor.placementReady, competitor.drivable = true, false
  eligible, reason = raceManager.aiEligibility(competitor, true, true)
  equal(eligible, false); equal(reason, "vehicle_not_drivable")
  competitor.drivable = true
  eligible, reason = raceManager.aiEligibility(competitor, true, false)
  equal(eligible, false); equal(reason, "ai_mode_unavailable")
end

tests.v075_ai_capabilities_match_runtime_and_quick_presets = function()
  for mode in pairs(aiAdapter.MODES) do truthy(aiDirector.MODES[mode], "director missing " .. mode) end
  for mode in pairs(aiDirector.MODES) do truthy(aiAdapter.MODES[mode], "adapter missing " .. mode) end
  local oldLookup, oldBe = rawget(_G, "getObjectByID"), rawget(_G, "be")
  local commands = {}
  _G.getObjectByID = function()
    return {queueLuaCommand = function(_, command) commands[#commands + 1] = command end}
  end
  _G.be = {getPlayerVehicleID = function() return 11 end}
  local caps = aiAdapter.capabilities()
  local expectedModes = {"Destination", "Route", "Recorded", "Follow", "Chase", "Flee", "Traffic", "Roam"}
  local expectedPresets = {"Follow", "Convoy", "Chase", "Flee", "Traffic", "Roam", "Swarm"}
  equal(table.concat(caps.supportedModes, ","), table.concat(expectedModes, ","))
  equal(table.concat(caps.quickPresets, ","), table.concat(expectedPresets, ","))
  truthy(aiAdapter.start(10, "Flee", {targetVehicleId = 11, aggression = 0.8}))
  truthy(commands[#commands]:find("ai.setMode%(\"flee\"%)") ~= nil)
  truthy(aiAdapter.start(10, "Roam", {aggression = 0.8}))
  truthy(commands[#commands]:find("ai.setMode%('random'%)") ~= nil)
  _G.getObjectByID, _G.be = oldLookup, oldBe
end

-- Executes the queued text as Vehicle Lua, then its reply as GE Lua, so the
-- probe is proven by running it, not by matching its source.
tests.v040_ai_mode_probe_round_trips_through_vehicle_lua = function()
  local world = {drivers = {[0] = 1}}
  withWorld040(world, function()
    truthy(aiAdapter.requestMode(10, "slot-1:7"))
  end)
  equal(#world.commands, 1)
  equal(world.commands[1].id, 10)
  local geReply
  local vehicleChunk = assert(loadstring(world.commands[1].command))
  setfenv(vehicleChunk, {
    string = string, tostring = tostring,
    obj = {getID = function() return 10 end, queueGameEngineLua = function(_, text) geReply = text end},
    ai = {mode = "manual"},
  })
  vehicleChunk()
  local observed = {}
  local geChunk = assert(loadstring(geReply))
  setfenv(geChunk, {extensions = {soturineChaosRandomizer = {onAIModeProbe = function(...) observed = {...} end}}})
  geChunk()
  equal(observed[1], 10); equal(observed[2], "slot-1:7"); equal(observed[3], "manual")
end

tests.v040_path_recorder_bounds_and_returns_the_driven_path = function()
  local samples = {}
  for index = 1, 1500 do
    samples[index] = {x = index * 0.5, y = 2, z = 0.25, t = index * 0.05, v = 12.345}
  end
  local recording, sent = false, nil
  local recorder = loadVehicleExtension("soturineChaosRandomizerPathRecorder", {
    ai = {
      startRecording = function(withSpeed) recording = withSpeed end,
      stopRecording = function() return {path = samples} end,
    },
    obj = {getID = function() return 31 end, queueGameEngineLua = function(_, text) sent = text end},
    serialize = function(value) return "PAYLOAD" end,
  })
  recorder.start()
  equal(recording, true)
  local captured
  local recorderEnv = getfenv(recorder.stop)
  recorderEnv.serialize = function(value) captured = value; return "PAYLOAD" end
  recorder.stop("path:3")
  truthy(sent:find("onRecordedPath%(PAYLOAD%)") ~= nil)
  equal(captured.requestId, "path:3"); equal(captured.vehicleId, 31); equal(captured.sourceCount, 1500)
  truthy(#captured.points <= recorder.MAX_POINTS)
  equal(captured.points[1].x, 0.5)
  equal(captured.points[#captured.points].x, 750)
  equal(captured.points[1].v, 12.35)
end

tests.v040_recorded_playback_starts_each_car_from_its_own_position = function()
  local world = {drivers = {[0] = 1}}
  local origin = {x = 100, y = 50, z = 3}
  withWorld040(world, function()
    local missing, reason = aiAdapter.start(12, "Recorded", {})
    equal(missing, false); equal(reason, "ai_recording_missing")
    truthy(aiAdapter.start(12, "Recorded", {
      script = {origin, {x = 110, y = 50, z = 3, v = 8}, {x = 120, y = 52, z = 3, v = 9}},
      aggression = 0.6,
    }))
  end)
  local driven
  local vehicleChunk = assert(loadstring(world.commands[#world.commands].command))
  setfenv(vehicleChunk, {ai = {driveUsingPath = function(arguments) driven = arguments end}})
  vehicleChunk()
  equal(#driven.script, 3)
  equal(driven.script[1].x, 100); equal(driven.script[1].v, nil)
  equal(driven.script[3].v, 9)
  equal(driven.driveInLane, "off"); equal(driven.aggression, 0.6)
end

tests.v040_recorded_route_lifecycle_accepts_only_its_own_reply = function()
  local harness = pipelineHarness.new({})
  local world = {drivers = {[0] = harness.vehicleId}}
  withWorld040(world, function()
    truthy(harness.main.setAIRecording(true))
    equal(harness.main.requestState().aiDirector.recording.status, "recording")
    truthy(harness.main.setAIRecording(false))
  end)
  equal(harness.main.requestState().aiDirector.recording.status, "processing")
  local requestId = world.commands[#world.commands].command:match('%.stop%("([^"]+)"%)')
  equal(requestId, "path:1")
  local points = {{x = 0, y = 0, z = 0, t = 0}, {x = 30, y = 0, z = 0, t = 4, v = 9}}
  -- A stale request or another vehicle never completes the recording.
  equal(harness.main.onRecordedPath({requestId = "path:0", vehicleId = harness.vehicleId, points = points}), false)
  equal(harness.main.onRecordedPath({requestId = requestId, vehicleId = 999, points = points}), false)
  truthy(harness.main.onRecordedPath({requestId = requestId, vehicleId = harness.vehicleId, points = points}))
  local recording = harness.main.requestState().aiDirector.recording
  equal(recording.status, "ready"); equal(recording.points, 2); equal(recording.duration, 4)
  -- A walking player cannot start a recording.
  local walking = pipelineHarness.new({})
  walking.onFoot = true
  truthy(not walking.main.setAIRecording(true))
  equal(walking.main.requestState().lastResult.code, "player_on_foot")
end

tests.v080_destination_is_placed_where_the_camera_looks = function()
  local saved = {core_camera = core_camera, Engine = Engine, vec3 = vec3}
  vec3 = function(x, y, z) return {x = x, y = y, z = z} end
  core_camera = {
    getPosition = function() return {x = 0, y = 0, z = 10} end,
    getForward = function() return {x = 0, y = 0.8, z = -0.6} end,
  }
  -- Flat ground at z = 0: a level ray never reaches it.
  Engine = {castRay = function(from, to)
    if to.z >= 0 then return nil end
    local t = from.z / (from.z - to.z)
    return {pt = {x = from.x + (to.x - from.x) * t, y = from.y + (to.y - from.y) * t, z = 0}}
  end}
  local state = destinationMarker.create()
  local ok, point = destinationMarker.placeFromCamera(state, 2000)
  local _, frame = spawnApiAdapter.cameraFrame()
  core_camera, Engine, vec3 = saved.core_camera, saved.Engine, saved.vec3
  truthy(ok, tostring(point)); near(point.y, 13.333, 0.01); near(point.z, 0, 1e-6)
  equal(frame.forward.z, 0); equal(frame.right.x, 1)
end

return tests
