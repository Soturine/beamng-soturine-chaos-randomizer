local S = require("tests/lua/support")
local aiAdapter = S.aiAdapter
local aiDirector = S.aiDirector
local assert = S.assert
local destinationMarker = S.destinationMarker
local equal = S.equal
local loadVehicleExtension = S.loadVehicleExtension
local managedVehicleRegistry = S.managedVehicleRegistry
local near = S.near
local p1 = S.p1
local pipelineHarness = S.pipelineHarness
local raceManager = S.raceManager
local routePlanner = S.routePlanner
local spawnApiAdapter = S.spawnApiAdapter
local truthy = S.truthy
local withAIWorld = S.withAIWorld
local withWorld040 = S.withWorld040
local pathProgress = require("ge/extensions/soturineChaosRandomizer/pathProgress")

local tests = {}

tests.v060_navgraph_routes_and_ai_bounds = function()
  local fake = {
    findClosestRoad = function(position) return true, position.x < 5 and "start" or "finish" end,
    getPath = function(first, second) return true, {first, "middle", second} end,
  }
  fake.nodePosition = function(node) return ({start = {x = 0, y = 0, z = 0}, middle = {x = 5, y = 0, z = 0},
    finish = {x = 10, y = 0, z = 0}})[node] end
  local origin, goal = {x = 0, y = 0, z = 0}, {x = 10, y = 0, z = 0}
  local route = assert(routePlanner.plan(fake, origin, {goal}))
  equal(#route.targets, 1); equal(route.targets[1], "finish"); equal(#route.positions, 3)
  local noRoute, reason = routePlanner.plan({findClosestRoad = fake.findClosestRoad,
    nodePosition = fake.nodePosition, getPath = function() return false end}, origin, {goal})
  equal(noRoute, nil); equal(reason, "navgraph_route_unreachable")
  local tooLong, limitReason = routePlanner.plan(fake, origin, {goal}, {maximum = 2})
  equal(tooLong, nil); equal(limitReason, "navgraph_route_limit")
  local director = aiDirector.create(1)
  local entry = assert(aiDirector.assign(director, "one", 1, "Destination", {delay = 2, arrivalRadius = 5}, 10))
  equal(entry.startAt, 12)
  local rejected, vehicleLimit = aiDirector.assign(director, "two", 2, "Traffic", {}, 10)
  equal(rejected, nil); equal(vehicleLimit, "ai_vehicle_limit")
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
  local stopped = aiDirector.controlAll(staggered, "stop", 6, function(entry) stoppedIds[entry.vehicleId] = true end)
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
  withWorld040(world, function()
    local missing, reason = aiAdapter.start(12, "Recorded", {})
    equal(missing, false); equal(reason, "ai_recording_missing")
    truthy(aiAdapter.start(12, "Recorded", {
      script = {{x = 110, y = 50, z = 3, v = 8}, {x = 120, y = 52, z = 3, v = 9}},
      aggression = 0.6,
    }))
  end)
  local driven
  local vehicleChunk = assert(loadstring(world.commands[#world.commands].command))
  local function vector(value) return {x = value.x, y = value.y, z = value.z} end
  local noop = function() end
  setfenv(vehicleChunk, {
    vec3 = vector, ai = {driveUsingPath = function(arguments) driven = arguments end, setSpeed = noop,
      setSpeedMode = noop, setAggression = noop, driveInLane = noop, setAvoidCars = noop},
    obj = {getFrontPosition = function() return {x = 102, y = 50, z = 3} end,
      getDirectionVector = function() return {x = 1, y = 0, z = 0} end,
      getDirectionVectorUp = function() return {x = 0, y = 0, z = 1} end},
  })
  vehicleChunk()
  -- The engine puts the car's front at script[1] facing dir: its own pose.
  equal(#driven.script, 3)
  equal(driven.script[1].x, 102); equal(driven.script[1].dir.x, 1); equal(driven.script[1].v, nil)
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

tests.v080_progress_only_moves_forward_along_the_path = function()
  local square = {{x = 0, y = 0, z = 0}, {x = 100, y = 0, z = 0}, {x = 100, y = 100, z = 0}, {x = 0, y = 100, z = 0}}
  local lap = pathProgress.create(square, true)
  near(lap.length, 400)
  -- Standing at the start of a circuit is not standing at its end.
  equal(pathProgress.advance(lap, square[1]), false); equal(lap.laps, 0); equal(lap.distance, 0)
  for lapNumber = 1, 2 do
    for _, at in ipairs({{50, 0}, {100, 20}, {100, 90}, {50, 100}, {0, 90}, {0, 40}, {5, 0}}) do
      pathProgress.advance(lap, {x = at[1], y = at[2], z = 0})
    end
    equal(lap.laps, lapNumber)
  end
  local before = lap.distance
  equal(pathProgress.advance(lap, {x = 0, y = 0, z = 0}), false, "driving back is not progress")
  equal(lap.distance, before)
  equal(pathProgress.advance(lap, {x = 40, y = -300, z = 0}), false, "far from the path is not progress")
end

tests.v080_a_refused_ai_start_sends_nothing = function()
  withAIWorld(1, function(world)
    for _, case in ipairs({
      {"Route", {}, "ai_route_invalid"}, {"Recorded", {}, "ai_recording_missing"},
      {"Chase", {targetVehicleId = 10}, "ai_target_invalid"}, {"Unknown", {}, "ai_mode_unsupported"},
    }) do
      local ok, reason = aiAdapter.start(10, case[1], case[2])
      equal(ok, false); equal(reason, case[3])
    end
    world.player = 10
    local ok, reason = aiAdapter.start(10, "Roam", {})
    equal(ok, false); equal(reason, "vehicle_human_occupied")
    equal(#world.cars[10].commands, 0)
    local capabilities = aiAdapter.capabilities()
    equal(capabilities.navgraphReason, nil); equal(capabilities.recordedReason, nil)
    equal(capabilities.modeConfirmationReason, nil)
  end)
end

local function destinationAt(world, x, y)
  world.runtime.destination.exactPoint = {x = x, y = y or 0, z = 0}
  truthy(world.ai.confirmAIDestination("exact"))
end

tests.v080_destination_runs_from_dispatch_to_arrival = function()
  withAIWorld(2, function(world)
    destinationAt(world, 200)
    truthy(world.ai.startManagedAI({mode = "Destination", speedKph = 72, stagger = 0.5}))
    equal(world.status(10), "scheduled")
    world.step(3)
    equal(world.status(10), "running"); equal(world.entry(10).reason, "mode_confirmed")
    equal(world.cars[10].drive.wpTargetList[1], "n200"); equal(world.cars[10].setSpeed, 20)
    equal(world.cars[11].started, 0, "staggered start")
    world.step(5)
    equal(world.cars[11].started, 1)
    equal(world.published[#world.published].aiDirector.vehicles[1].status, "running")
    world.drive(10, 100); equal(world.status(10), "running")
    truthy(world.entry(10).routeProgress > 0.4)
    world.cars[10].x = 199; truthy(world.cars[10].routeDone()); world.step(12)
    equal(world.status(10), "arrived"); equal(world.entry(10).finishPosition, 1)
    equal(world.cars[10].ai.mode, "stop")
    local public = world.published[#world.published].aiDirector.vehicles[1]
    equal(public.status, "arrived"); equal(public.name, "NPC 10")
    -- Without the engine hook, stopping at the destination still counts.
    world.drive(11, 198, 0)
    equal(world.status(11), "arrived"); equal(world.entry(11).finishPosition, 2)
  end)
end

-- Live 0.41 finding: the first car parks on the finish, the game's AI holds the
-- next ones behind it, and they stayed "running" for ever.
tests.v080_cars_queued_behind_the_winner_have_finished = function()
  withAIWorld(3, function(world)
    destinationAt(world, 200)
    truthy(world.ai.startManagedAI({mode = "Destination", speedKph = 72})); world.step(3)
    -- Nobody has finished: stopping short is not an arrival.
    world.drive(11, 100); world.drive(11, 185, 0); world.step(40)
    equal(world.status(11), "running")
    world.drive(10, 100); world.cars[10].x = 199; truthy(world.cars[10].routeDone()); world.step(12)
    equal(world.entry(10).finishPosition, 1)
    world.step(12)
    local status, reason = world.status(11)
    equal(status, "arrived"); equal(reason, "arrived_in_queue"); equal(world.entry(11).finishPosition, 2)
    -- A car held far from the finish, or still moving, has not arrived.
    world.drive(12, 100, 0); world.step(40); equal(world.status(12), "running")
    world.drive(12, 180, 4); world.step(5); equal(world.status(12), "running")
  end)
end

tests.v080_route_loop_closes_and_counts_laps = function()
  withAIWorld(1, function(world)
    for _, x in ipairs({0, 100, 300}) do truthy(routePlanner.addPoint(world.runtime.aiRoute, {x = x, y = 0, z = 0})) end
    -- The UI only sends finishAction; it must reach the vehicle as a real loop.
    truthy(world.ai.startManagedAI({mode = "Route", finishAction = "loop", timeout = 600}))
    world.step(3)
    local car = world.cars[10]
    equal(table.concat(car.drive.wpTargetList, ","), "n0,n100,n300,n0")
    truthy(car.laps > 1, "the vehicle AI only laps a closed list")
    for _, x in ipairs({50, 150, 250, 300, 200, 100, 5, 30}) do world.drive(10, x) end
    equal(world.entry(10).laps, 1)
    -- A loop has no deadline.
    world.runtime.time.simulationTime = world.runtime.time.simulationTime + 5000
    world.step(12)
    equal(world.status(10), "running")
  end)
end

tests.v080_route_resume_keeps_only_the_waypoints_ahead = function()
  withAIWorld(1, function(world)
    for _, x in ipairs({50, 150, 300}) do truthy(routePlanner.addPoint(world.runtime.aiRoute, {x = x, y = 0, z = 0})) end
    truthy(world.ai.startManagedAI({mode = "Route"}))
    world.step(3); world.drive(10, 40); world.drive(10, 100)
    truthy(world.ai.controlManagedAI("pause")); equal(world.status(10), "paused")
    world.step(2); equal(world.cars[10].ai.mode, "stop")
    truthy(world.ai.controlManagedAI("resume")); world.step(3)
    equal(world.status(10), "running")
    equal(table.concat(world.cars[10].drive.wpTargetList, ","), "n150,n300")
  end)
end

local function recordCircuit(world)
  world.cars[1].x = 0
  truthy(world.ai.setAIRecording(true)); truthy(world.ai.setAIRecording(false))
  truthy(world.ai.onRecordedPath({requestId = "path:1", vehicleId = 1, points = {
    {x = 0, y = 0, z = 0, t = 0, v = 1}, {x = 100, y = 0, z = 0, t = 5, v = 20},
    {x = 100, y = 100, z = 0, t = 10, v = 20}, {x = 0, y = 100, z = 0, t = 15, v = 20},
    {x = 0, y = 10, z = 0, t = 20, v = 20}}}))
  equal(world.runtime.aiRecording.status, "ready")
  world.cars[1].commands = {}
end

tests.v080_recorded_circuit_is_not_finished_at_its_start = function()
  withAIWorld(1, function(world)
    recordCircuit(world)
    world.cars[10].x, world.cars[10].y = 0, 5
    truthy(world.ai.startManagedAI({mode = "Recorded"}))
    world.step(30)
    equal(world.status(10), "running", "slow at the start line is not an arrival")
    local car = world.cars[10]
    near(car.x, 0, 1e-6, "playback must not move the car")
    equal(car.drive.script[2].x, 100, "points behind the grid slot are skipped")
    -- Pause in the third leg: resuming must not send the car back to the start.
    world.drive(10, 98); car.y = 95; world.step(12); world.drive(10, 40)
    world.ai.controlManagedAI("pause"); world.step(2)
    world.ai.controlManagedAI("resume"); world.step(3)
    near(car.x, 40, 1e-6); equal(car.drive.script[2].x, 0); equal(car.drive.script[2].y, 100)
    car.routeDone(); world.step(12)
    equal(world.status(10), "arrived")
    -- Looping a circuit starts the whole recording again.
    car.x, car.y = 0, 5
    truthy(world.ai.startManagedAI({mode = "Recorded", finishAction = "loop"})); world.step(3)
    local starts = car.started
    car.routeDone(); world.step(12)
    equal(car.started, starts + 1); equal(world.status(10), "running"); equal(world.entry(10).laps, 1)
  end)
end

tests.v080_paused_game_never_expires_ai_deadlines = function()
  withAIWorld(1, function(world)
    truthy(world.ai.startManagedAI({mode = "Roam", recoveryWhenStuck = true, stuckAction = "dnf", stuckTimeout = 3}))
    world.step(1)
    world.paused = true
    for _ = 1, 200 do world.ai.update() end
    equal(world.status(10), "confirming", "an unanswered probe waits while paused")
    world.paused = false; world.step(3)
    equal(world.status(10), "running")
    -- Open-ended modes do not stop after ten minutes.
    world.cars[10].speed = 10
    world.runtime.time.simulationTime = 5000; world.step(12)
    equal(world.status(10), "running")
    world.cars[10].speed = 0; world.step(60)
    equal(world.status(10), "dnf")
  end)
end

-- Live 0.41 finding: started right after "Position All", every car kept the
-- generation from before the teleport and failed with an internal code.
tests.v080_ai_waits_for_the_cars_to_be_positioned = function()
  withAIWorld(2, function(world)
    world.runtime.spawnDirector = {run = {active = true, kind = "reposition"}}
    truthy(not world.ai.startManagedAI({mode = "Roam"}))
    equal(world.last().code, "spawn_director_busy"); equal(world.status(10), nil)
    -- One car being respawned does not hold the others back.
    world.runtime.spawnDirector.run = {active = true}
    truthy(world.ai.startManagedAI({mode = "Roam"}))
    world.runtime.spawnDirector.run = {active = false, kind = "reposition"}
    world.step(6); equal(world.status(10), "running")
    -- Positioning again ends whatever the cars were doing, also when paused.
    truthy(world.ai.controlManagedAI("pause")); equal(world.status(11), "paused")
    world.ai.stopForPlacement()
    equal(world.status(10), "stopped"); equal(world.status(11), "stopped")
    truthy(not world.ai.controlManagedAI("resume"))
    truthy(world.ai.startManagedAI({mode = "Roam"})); world.step(6)
    world.ai.stopForPlacement(); world.step(1)
    equal(world.cars[10].ai.mode, "stop")
  end)
end

tests.v080_a_human_taking_the_wheel_ends_the_ai = function()
  withAIWorld(2, function(world)
    truthy(world.ai.startManagedAI({mode = "Roam"})); world.step(6)
    equal(world.status(10), "running")
    world.player = 10; world.step(30)
    equal(world.status(10), "released"); equal(world.cars[10].ai.mode, "disabled")
    equal(world.status(11), "running")
    world.cars[10].commands = {}
    truthy(world.ai.controlManagedAI("stop"))
    equal(#world.cars[10].commands, 0, "stop never brakes the player's car"); world.step(2)
    equal(world.cars[11].ai.mode, "stop")
    truthy(not world.ai.controlManagedAI("pause")); equal(world.last().code, "ai_no_vehicle_to_pause")
    -- An occupied car is reported, not driven.
    truthy(world.ai.startManagedAI({mode = "Roam"}))
    equal(world.last().code, "ai_director_scheduled_partial")
    equal(world.last().details.failures[1].reason, "vehicle_human_occupied")
  end)
end

tests.v080_stuck_actions_do_what_the_ui_offers = function()
  local function stuckAfter(world, action)
    truthy(world.ai.startManagedAI({mode = "Roam", recoveryWhenStuck = true, stuckAction = action, stuckTimeout = 3}))
    world.step(60)
  end
  withAIWorld(1, function(world)
    stuckAfter(world, "stop")
    equal(world.status(10), "stuck"); equal(world.cars[10].ai.mode, "stop")
  end)
  withAIWorld(1, function(world)
    -- A respawn replaces the vehicle; the AI must continue on the new one.
    world.onRespawn = function(handle)
      local registry = world.runtime.managedVehicles
      managedVehicleRegistry.rebind(registry, handle, 10, 20)
      world.cars[10] = nil; world.addCar(20, 0).speed = 10
      managedVehicleRegistry.markReady(registry, handle, registry.entries[handle].targetGeneration,
        {targetConfirmed = true, validated = true})
      return true
    end
    stuckAfter(world, "respawn")
    equal(#world.respawns, 1); equal(world.status(20), "running")
    equal(world.cars[20].ai.mode, "random")
  end)
end

tests.v080_chase_family_stops_when_its_target_is_gone = function()
  for _, mode in ipairs({"Chase", "Follow", "Flee"}) do
    withAIWorld(1, function(world)
      truthy(not world.ai.startManagedAI({mode = mode, targetVehicleId = 77}))
      equal(world.last().details.failures[1].reason, "ai_target_missing")
      truthy(not world.ai.startManagedAI({mode = mode, targetVehicleId = 10}))
      equal(world.last().details.failures[1].reason, "ai_target_invalid")
      truthy(world.ai.startManagedAI({mode = mode, targetVehicleId = 1})); world.step(3)
      equal(world.cars[10].target, 1); equal(world.status(10), "running")
      world.cars[1] = nil; world.step(12)
      local status, reason = world.status(10)
      equal(status, "stopped"); equal(reason, "ai_target_removed")
    end)
  end
end

tests.v080_convoy_follows_the_last_car_that_really_started = function()
  withAIWorld(3, function(world)
    world.runtime.managedVehicles.entries[world.runtime.managedVehicles.order[2]].status = "loading"
    truthy(world.ai.startAIQuickPreset("Convoy")); world.step(10)
    equal(world.cars[10].target, 1); equal(world.cars[12].target, 10)
    equal(world.last().details.started, 2)
  end)
end

tests.v080_map_change_forgets_everything_placed_on_the_old_map = function()
  withAIWorld(1, function(world)
    recordCircuit(world); destinationAt(world, 100)
    truthy(routePlanner.addPoint(world.runtime.aiRoute, {x = 1, y = 0, z = 0}))
    truthy(world.ai.startManagedAI({mode = "Recorded"})); world.step(3)
    world.ai.clear()
    local state = world.ai.publicState()
    equal(state.recording.status, "idle"); equal(state.destination.status, "empty")
    equal(#state.route.points, 0); equal(#state.vehicles, 0)
    truthy(not world.ai.startManagedAI({mode = "Recorded"}))
    equal(world.last().details.failures[1].reason, "ai_recording_missing")
    -- A recorder that never answers frees the button.
    truthy(world.ai.setAIRecording(true)); truthy(world.ai.setAIRecording(false))
    world.cars[1].silent = true; world.step(60)
    equal(world.ai.publicState().recording.status, "failed"); equal(world.last().code, "ai_recording_timeout")
    truthy(world.ai.setAIRecording(true))
  end)
end

tests.v080_late_route_done_belongs_to_the_replaced_command = function()
  withAIWorld(1, function(world)
    destinationAt(world, 300)
    truthy(world.ai.startManagedAI({mode = "Destination"})); world.step(3)
    truthy(world.ai.startManagedAI({mode = "Destination"}))
    equal(world.ai.onAiRouteDone(10), false, "scheduled again: the old path cannot finish the new one")
    equal(world.ai.onAiRouteDone(999), false)
    world.cars[10].silent = true; world.step(1)
    equal(world.status(10), "confirming"); equal(world.ai.onAiRouteDone(10), false)
    world.cars[10].silent = false; world.step(3)
    equal(world.status(10), "running"); equal(world.ai.onAiRouteDone(10), true)
  end)
end

return tests
