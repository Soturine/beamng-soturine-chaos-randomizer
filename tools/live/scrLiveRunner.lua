-- Live qualification scenarios, run inside BeamNG.drive by tools/live_run.py.
-- Drives the installed mod through the same command envelope as the HUD App
-- and reads back both the published state and the real world objects.
local M = {}
local EXTENSION = "soturineChaosRandomizer"
local RESULT, DONE = "/scr_live_results.json", "/scr_live_done.json"

local clock, simulated, frames, routine, sequence = 0, 0, 0, nil, 0
local state = {}
local report = {cases = {}, notes = {}}

local function mod() return extensions[EXTENSION] end
local function save(path) jsonWriteFile(path or RESULT, report, true) end
local function note(text) report.notes[#report.notes + 1] = tostring(text); log("I", "scrLive", tostring(text)) end

local function send(command, ...)
  sequence = sequence + 1
  local result = mod().dispatchUICommand({command = command, commandId = "live-" .. sequence,
    protocolVersion = 2, arguments = {...}, sourceView = "live"})
  return result and result.success == true, result and (result.code or result.reason), result
end

-- Yields until the predicate holds; returns its value, or nil after `limit` seconds.
local function waitFor(limit, predicate)
  local started = clock
  repeat
    local value = predicate and predicate()
    if value then return value end
    coroutine.yield()
  until clock - started >= limit
  return nil
end
local function pause(seconds) waitFor(seconds) end
-- Vehicles live in simulated time, which runs slower than real time on a busy machine.
local function simulate(seconds, predicate)
  local target = simulated + seconds
  local value
  waitFor(seconds * 12, function()
    value = predicate and predicate()
    return value or simulated >= target
  end)
  return value
end

local function snapshot() mod().requestState(); return state end
local function idle(limit)
  pause(0.3)
  return waitFor(limit, function() return snapshot().busy ~= true and true end)
end
local function result() return snapshot().lastResult or {} end
local function check(value, message, ...)
  if not value then
    local last = state.lastResult or {}
    error(string.format("%s [last=%s]", message, tostring(last.code)), 2)
  end
  return value
end

local function playerId() return be:getPlayerVehicleID(0) end
local function vehicles()
  local ids = {}
  for index = 0, be:getObjectCount() - 1 do ids[#ids + 1] = be:getObject(index):getID() end
  table.sort(ids)
  return ids
end
local function speedOf(id) local object = getObjectByID(id); return object and object:getVelocity():length() or -1 end
local function positionOf(id) local object = getObjectByID(id); return object and vec3(object:getPosition()) end
local function parts(id)
  local data = extensions.core_vehicle_manager.getVehicleData(id)
  return data and data.config and jsonEncode(data.config.partsTree or data.config.parts or {}) or ""
end

-- What is fitted in each slot. The tree also carries descriptions and
-- highlights, which are not a difference between two cars.
local function fitted(id)
  local result, data = {}, extensions.core_vehicle_manager.getVehicleData(id)
  local function walk(node, path)
    result[path] = node.chosenPartName or ""
    for slot, child in pairs(node.children or {}) do walk(child, path .. "/" .. slot) end
  end
  walk(data.config.partsTree, "")
  return result
end
-- Slots that differ, as "path: before -> after".
local function differences(before, after)
  local list = {}
  for path, name in pairs(before) do
    if (after[path] or "") ~= name then list[#list + 1] = path .. ": " .. name .. " -> " .. tostring(after[path]) end
  end
  for path, name in pairs(after) do
    if before[path] == nil and name ~= "" then list[#list + 1] = path .. ": nil -> " .. name end
  end
  table.sort(list)
  return list
end

local cases = {}
local function case(id, title, callback) cases[#cases + 1] = {id = id, title = title, run = callback} end

case("BOOT", "Extension loads, indexes the installed content and accepts commands", function(evidence)
  extensions.load(EXTENSION)
  check(mod(), "extension did not load")
  if not (snapshot().index or {}).valid then send("runAction", "reindex") end
  check(waitFor(90, function() return (snapshot().index or {}).valid == true end), "index never became ready")
  evidence.index = {models = state.index.models, configurations = state.index.configurations, seconds = state.index.duration}
  evidence.compatibility = state.compatibility and state.compatibility.compatibilityState
  evidence.version = state.extensionVersion
  evidence.conflicts = {}
  for _, conflict in ipairs(state.conflicts or {}) do
    table.insert(evidence.conflicts, conflict.id .. " " .. tostring(conflict.evidence))
  end
  check(#evidence.conflicts == 0, "a conflict was reported in a clean game")
  evidence.missingCapabilities = {}
  for name, value in pairs(state.capabilities or {}) do
    if value == false then table.insert(evidence.missingCapabilities, name) end
  end
end)

local function chaos(action, limit)
  return function(evidence)
    local before, model, count = playerId(), getObjectByID(playerId()):getJBeamFilename(), #vehicles()
    local tree = parts(before)
    local accepted, code = send("runAction", action)
    check(accepted, action .. " refused: " .. tostring(code))
    check(idle(limit or 90), action .. " never finished")
    local last = result()
    local id = playerId()
      evidence.code, evidence.success = last.code, last.success
    evidence.warnings = last.details and (last.details.warnings or last.details.cardinalityWarning)
    evidence.from, evidence.to = model, getObjectByID(id) and getObjectByID(id):getJBeamFilename()
    evidence.partsChanged = parts(id) ~= tree
    evidence.vehicles = {before = count, after = #vehicles()}
    check(last.success, action .. " failed: " .. tostring(last.message))
    check(#vehicles() == count, "vehicle count changed")
    pause(1)
  end
end
-- A mod file with the path of a game file replaces it for as long as the mod is active.
case("LOCALES", "The game keeps its own texts and finds the name of the app", function(evidence)
  local own = jsonReadFile("/locales/translations/en-US/main.translation.json") or {}
  evidence.gameTexts = tableSize(own)
  evidence.languages, evidence.names = {}, {}
  for _, item in ipairs(core_locales.getAvailableLanguages()) do
    evidence.languages[#evidence.languages + 1] = item.key
    evidence.names[item.key] = core_locales.getLocale(item.key)["ui.apps.soturineChaosRandomizer.name"] or "missing"
  end
  check(evidence.gameTexts > 1000, "the mod hides the game's own texts")
  check(not evidence.names["pt-BR"], "the mod adds a language to the game's menu")
  check(evidence.names["pt_BR"] ~= "missing", "no app name in the game's language")
end)

case("MOD_CARD", "The Mod Manager shows the name, description and picture of the mod", function(evidence)
  local entry
  for _, item in pairs(core_modmanager.getMods()) do
    if item.modData and item.modData.title == "Soturine's Chaos Randomizer" then entry = item end
  end
  check(entry, "the Mod Manager has no card for the mod")
  evidence.version, evidence.author, evidence.icon = entry.modData.version_string, entry.modData.username, entry.modInfoPath .. "icon.jpg"
  evidence.description = core_locales.getLocale("pt_BR")[entry.modData.tag_line]
  check(evidence.version == snapshot().extensionVersion, "the card shows another version")
  check(FS:fileExists(evidence.icon) and entry.modData.icon == evidence.icon, "the picture is not found")
  check(evidence.description, "the description is not translated")
end)

case("RANDOM_CAR", "Random Car replaces the player's vehicle once", chaos("randomConfig"))
case("SCRAMBLE", "Scramble changes parts on the same vehicle", chaos("scramble"))
case("UNDO", "Undo restores the previous parts", function(evidence)
  local tree = parts(playerId())
  local accepted, code = send("runAction", "undo")
  check(accepted, "undo refused: " .. tostring(code)); check(idle(60), "undo never finished")
  evidence.code = result().code
  check(result().success, "undo failed"); check(parts(playerId()) ~= tree, "parts did not change back")
end)
case("FULL_RANDOM", "Full Random leaves exactly one player vehicle", chaos("fullRandom", 150))

case("GARAGE", "A saved DNA restores the same parts after another change", function(evidence)
  local accepted, code = send("saveVehicleDNA", "live")
  check(accepted, "save refused: " .. tostring(code)); check(idle(30), "save never finished")
  local entry = snapshot().garage and state.garage.entries and state.garage.entries[1]
  check(entry, "the DNA is not listed")
  evidence.saved, evidence.current = entry.modelKey, getObjectByID(playerId()):getJBeamFilename()
  check(evidence.saved == evidence.current, "the saved DNA belongs to another vehicle")
  local tree = parts(playerId())
  check(send("runAction", "scramble"), "scramble refused"); check(idle(90), "scramble never finished")
  evidence.changed = parts(playerId()) ~= tree
  accepted, code = send("restoreVehicleDNA", entry.id, "exact")
  check(accepted, "restore refused: " .. tostring(code)); check(idle(90), "restore never finished")
  evidence.code = result().code
  check(result().success, "restore failed: " .. tostring(result().message))
  check(parts(playerId()) == tree, "the restored parts differ")
end)

-- The vehicle introduced with 0.41, on four and on six wheels.
case("STARLANDER", "Scramble, Save, Undo and Restore Exact work on the Starlander", function(evidence)
  for _, config in ipairs({"wagon_hardtop_base", "wagon_hardtop_custom_6x6"}) do
    if not FS:fileExists("/vehicles/starlander/" .. config .. ".pc") then evidence.skipped = "not installed"; return end
    core_vehicles.replaceVehicle("starlander", {config = config}); simulate(4)
    local original, item = fitted(playerId()), {config = config}
    evidence[#evidence + 1] = item
    check(send("runAction", "scramble"), "scramble refused"); check(idle(120), "scramble never finished")
    item.scramble = result().code; check(result().success, config .. " scramble: " .. tostring(item.scramble))
    local scrambled = fitted(playerId())
    item.changedParts = #differences(original, scrambled); check(item.changedParts > 0, "no part changed")
    check(send("saveVehicleDNA", config), "save refused: " .. tostring(result().code)); check(idle(30), "save never finished")
    local saved = snapshot().garage.entries[1]
    check(saved and saved.modelKey == "starlander", "the DNA is not listed")
    check(send("runAction", "undo"), "undo refused"); check(idle(120), "undo never finished")
    item.undo, item.undoLeft = result().code, differences(original, fitted(playerId()))
    check(result().success and #item.undoLeft == 0, "undo did not bring the parts back")
    check(send("restoreVehicleDNA", saved.id, "exact"), "restore refused: " .. tostring(result().code)); check(idle(120), "restore never finished")
    item.restore, item.restoreLeft = result().code, differences(scrambled, fitted(playerId()))
    check(result().success and #item.restoreLeft == 0, "restore: " .. tostring(item.restore))
  end
end)

-- Also reproduces a report: copy its garage into the profile before the run.
case("RESTORE_ALL", "Every car in the garage comes back with its parts", function(evidence)
  local ids = {}
  for index, entry in ipairs(snapshot().garage.entries) do ids[index] = {entry.id, entry.modelKey} end
  check(#ids > 0, "the garage is empty")
  local failed
  for index, item in ipairs(ids) do
    local accepted, code = send("restoreVehicleDNA", item[1], "exact")
    check(accepted, "restore refused: " .. tostring(code)); check(idle(90), "restore never finished")
    local last = result()
    evidence[index] = {model = item[2], code = last.code, warnings = last.warnings and #last.warnings, message = last.message}
    if last.code ~= "dna_restore_exact" or getObjectByID(playerId()):getJBeamFilename() ~= item[2] then failed = failed or item[2] end
  end
  check(not failed, tostring(failed) .. " did not come back")
end)

local lineupSlots
case("RACE", "A Race generates and places opponents without moving the player", function(evidence)
  local player, position = playerId(), positionOf(playerId())
  local accepted, code = send("createChaosLineup", {count = 3, preset = "Balanced", participationMode = "spectator",
    episodeSeed = "LIVE-0001", formation = "GRID", spacingMode = "automatic", formationOrigin = "automatic", headingMode = "camera"})
  check(accepted, "race refused: " .. tostring(code))
  local seated, early = true, 0
  local done = waitFor(300, function()
    seated = seated and playerId() == player
    local current = snapshot().lineup and state.lineup.current
    local waiting = current and (current.summary or {}).generationReady or 3
    if waiting < 3 and state.busy then early = math.max(early, (state.progress or {}).overallProgress or 0) end
    return current and current.generationState ~= "lineup_processing" and state.busy ~= true
  end)
  check(done, "race generation never finished")
  evidence.highestProgressBeforeTheLastCar = early
  check(early < 1, "the bar showed 100% with cars still missing")
  local current = state.lineup.current
  evidence.generation, evidence.summary = current.generationState, current.summary
  evidence.slots = {}
  for _, item in ipairs(current.competitors or {}) do
    evidence.slots[#evidence.slots + 1] = {name = item.name, model = item.modelKey, status = item.status, code = item.failureCode, warning = item.warning}
  end
  evidence.playerMoved = position:distance(positionOf(player))
  check(seated, "the player was taken out of the vehicle")
  check(current.generationState == "lineup_ready", "generation ended as " .. tostring(current.generationState))
  check(evidence.playerMoved < 1, "the player's vehicle moved")
  for _, item in ipairs(current.competitors) do
    check(not tostring(item.name):find("^Competitor %d+$"), "a ready car was not named after its vehicle")
  end
  lineupSlots = current.competitors
end)

case("PREVIEW", "The formation preview can be shown and hidden", function(evidence)
  check(send("previewLineupSpawn", {mode = "GRID", count = 3, previewEnabled = true}), "preview refused"); pause(1)
  evidence.state = snapshot().racePreview and state.racePreview.state
  evidence.code = result().code
  send("previewLineupSpawn", {mode = "GRID", count = 3, previewEnabled = false}); pause(0.5)
  evidence.hidden = snapshot().racePreview and state.racePreview.state or "none"
  check(evidence.hidden == "none", "the preview stayed visible")
end)

local function managed()
  local list = {}
  for _, item in ipairs(snapshot().aiDirector and state.aiDirector.vehicles or {}) do list[#list + 1] = item end
  return list
end
local function statuses()
  local list = {}
  for _, item in ipairs(managed()) do
    list[#list + 1] = {status = item.status, reason = item.reason, speed = speedOf(item.vehicleId)}
  end
  return list
end
-- What each opponent is doing inside: tells a waiting car from one that cannot drive.
M.inspected = {}
function M.onInspected(id, text) M.inspected[id] = text end
local function inspect(target, cars)
  cars = cars or managed()
  M.inspected = {}
  local list = {}
  for _, item in ipairs(cars) do
    getObjectByID(item.vehicleId):queueLuaCommand([[
      local v, route = electrics.values, nil
      local function find(f, depth)
        for i = 1, 60 do
          local name, value = debug.getupvalue(f, i)
          if not name then return end
          if name == "currentRoute" and type(value) == "table" then route = value; return end
          if type(value) == "function" and depth > 0 then find(value, depth - 1); if route then return end end
        end
      end
      pcall(find, ai.updateGFX, 2)
      local plan = route and route.plan or {}
      local text = string.format("mode %s ign %s rpm %.0f gear %s thr %.2f brk %.2f park %s dmg %.0f route %s plan %s speeds %s %s",
        tostring(ai.mode), tostring(v.ignitionLevel), v.rpm or -1, tostring(v.gear), v.throttle or -1, v.brake or -1,
        tostring(v.parkingbrake), beamstate and beamstate.damage or -1, route and #(route.path or {}) or "none", #plan,
        plan[1] and string.format("%.1f", plan[1].speed or -1) or "-", plan[3] and string.format("%.1f", plan[3].speed or -1) or "-")
      obj:queueGameEngineLua(string.format("extensions.scrLiveRunner.onInspected(%d, %q)", obj:getID(), text))
    ]])
  end
  pause(1)
  for _, item in ipairs(cars) do
    local at, near = positionOf(item.vehicleId), {}
    for _, id in ipairs(vehicles()) do
      if id ~= item.vehicleId then near[#near + 1] = string.format("%.0f m%s", at:distance(positionOf(id)), id == playerId() and " (player)" or "") end
    end
    local ahead = target and vec3(getObjectByID(item.vehicleId):getDirectionVector()):dot((vec3(target) - at):normalized())
    list[#list + 1] = string.format("%s %.0f,%.0f faces target %.2f | others %s | %s", getObjectByID(item.vehicleId):getJBeamFilename(),
      at.x, at.y, ahead or 0, table.concat(near, ", "), M.inspected[item.vehicleId] or "no answer")
  end
  return list
end
local function placementEnded() return not ((snapshot().spawnDirector or {}).run or {}).active end
local function placeEvent(evidence, heading)
  if #managed() > 0 and not heading then return end
  pause(1) -- a spectator's cars form up at the camera, which has just come back to the player
  local accepted, code = send("startLineupSpawn", {mode = "GRID", spacingMode = "automatic", formationOrigin = "automatic", headingMode = heading or "camera"})
  evidence.placement = code
  waitFor(120, placementEnded)
  evidence.placed = state.spawnDirector.lastResult
end

case("PLACE_AGAIN", "Cars placed again a few metres away do not hit each other", function(evidence)
  evidence.inside = {}
  local worst = 0
  placeEvent(evidence, "camera")
  local from, rotation = vec3(core_camera.getPosition()), quat(core_camera.getQuat())
  local side = rotation * vec3(1, 0, 0)
  commands.setFreeCamera(0)
  for step, shift in ipairs({4, 8, 2}) do
    local at = from + side * shift
    core_camera.setPosRot(0, at.x, at.y, at.z, rotation.x, rotation.y, rotation.z, rotation.w)
    placeEvent(evidence, "camera"); simulate(2)
    check(evidence.placed.success, "not every car was placed")
    local lines = inspect(nil, snapshot().spawnDirector.managed)
    evidence.inside["shift " .. step] = lines
    for _, line in ipairs(lines) do worst = math.max(worst, tonumber(line:match("dmg (%d+)")) or math.huge) end
  end
  commands.setGameCamera(0); evidence.worstDamage = worst
  check(worst < 1000, "a car was damaged by placing it")
end)

case("AI_ROAM", "Opponents really drive, pause, resume and stop", function(evidence)
  placeEvent(evidence)
  evidence.managed = #(snapshot().spawnDirector and state.spawnDirector.managed or {})
  local accepted, code = send("startAIQuickPreset", "Roam")
  evidence.start, evidence.details = result().code, result().details
  check(accepted and result().success, "AI did not start: " .. tostring(code))
  check(simulate(8, function()
    local running = 0
    for _, item in ipairs(managed()) do if item.status == "running" then running = running + 1 end end
    evidence.states = statuses()
    return running == #managed() and running > 0
  end), "AI was never confirmed by the vehicles")
  local top = {}
  simulate(20, function()
    local moving = 0
    for _, item in ipairs(managed()) do
      top[item.handle] = math.max(top[item.handle] or 0, speedOf(item.vehicleId))
      if top[item.handle] > 3 then moving = moving + 1 end
    end
    return moving == #managed()
  end)
  evidence.topSpeeds = {}
  local moved = 0
  for _, speed in pairs(top) do evidence.topSpeeds[#evidence.topSpeeds + 1] = speed; if speed > 3 then moved = moved + 1 end end
  check(moved > 0, "no opponent moved")
  send("pauseManagedAI"); simulate(8)
  evidence.paused = {}
  for _, item in ipairs(managed()) do
    table.insert(evidence.paused, {status = item.status, speed = speedOf(item.vehicleId)})
    check(item.status == "paused", "pause left " .. tostring(item.status))
  end
  send("resumeManagedAI"); simulate(4)
  local resumed = 0
  for _, item in ipairs(managed()) do if item.status == "running" then resumed = resumed + 1 end end
  evidence.resumed = resumed
  check(resumed > 0, "resume did not restart any opponent")
  send("stopManagedAI"); simulate(6)
  for _, item in ipairs(managed()) do check(item.status == "stopped", "stop left " .. tostring(item.status)) end
end)

case("AI_FOLLOW", "Opponents follow the player's vehicle", function(evidence)
  check(send("startAIQuickPreset", "Convoy"), "convoy refused"); simulate(6)
  evidence.states = {}
  for _, item in ipairs(managed()) do
    table.insert(evidence.states, {status = item.status, reason = item.reason, speed = speedOf(item.vehicleId)})
    check(item.status == "running", "convoy vehicle is " .. tostring(item.status) .. "/" .. tostring(item.reason))
  end
  send("stopManagedAI"); pause(2)
end)

case("REPOSITION", "Positioning again stops the AI, and it starts again afterwards", function(evidence)
  check(send("startAIQuickPreset", "Roam"), "start refused"); simulate(4)
  send("startLineupSpawn", {mode = "GRID", spacingMode = "automatic", formationOrigin = "automatic", headingMode = "camera"})
  evidence.duringPlacement = {active = not placementEnded(), states = statuses()}
  if evidence.duringPlacement.active then
    send("startAIQuickPreset", "Roam"); evidence.early = result().code
    check(evidence.early == "spawn_director_busy", "AI started while cars were being positioned")
  end
  check(waitFor(120, placementEnded), "positioning never ended")
  evidence.placed = state.spawnDirector.lastResult
  check(evidence.placed.success, "positioning failed")
  check(send("startAIQuickPreset", "Roam") and result().success, "AI did not start again"); simulate(6)
  evidence.after = statuses()
  for _, item in ipairs(evidence.after) do check(item.status == "running", "after positioning: " .. item.status .. "/" .. tostring(item.reason)) end
  send("stopManagedAI"); pause(2)
end)

-- Three points around a closed circuit of real roads, and its length: for every road
-- of the map, the shortest way back to its start that does not use that road.
local function circuit(shortest, longest)
  local graph, origin = map.getMap().nodes, positionOf(playerId())
  -- The game lists each road at one of its ends only.
  local roads = {}
  for name in pairs(graph) do roads[name] = {} end
  for name, node in pairs(graph) do
    for link, road in pairs(node.links or {}) do
      if graph[link] and not road.oneWay and (road.drivability or 1) >= 0.25 then
        local distance = node.pos:distance(graph[link].pos)
        roads[name][link], roads[link][name] = distance, distance
      end
    end
  end
  local function wayBack(from, to)
    local cost, previous, open = {[from] = 0}, {}, {[from] = true}
    while next(open) do
      local node
      for candidate in pairs(open) do if not node or cost[candidate] < cost[node] then node = candidate end end
      open[node] = nil
      if node == to then
        local path = {}
        while node do table.insert(path, 1, node); node = previous[node] end
        return path, cost[to]
      end
      for link, distance in pairs(roads[node]) do
        local total = cost[node] + distance
        if not (node == from and link == to) and total < longest and total < (cost[link] or math.huge) then
          cost[link], previous[link], open[link] = total, node, true
        end
      end
    end
  end
  local best, bestScore, bestLength
  for name, node in pairs(graph) do
    local away = node.pos:distance(origin)
    for link, distance in pairs(roads[name]) do
      -- Already farther than the best one: not worth the search.
      if name < link and not (best and away + shortest >= bestScore) then
        local path, length = wayBack(name, link)
        length = path and length + distance or 0
        if path and length >= shortest and length <= longest and (not best or away + length < bestScore) then
          best, bestScore, bestLength = path, away + length, length
        end
      end
    end
  end
  if not best then return nil end
  local points, travelled = {graph[best[1]].pos}, 0
  for index = 2, #best do
    travelled = travelled + graph[best[index - 1]].pos:distance(graph[best[index]].pos)
    if #points < 3 and travelled >= bestLength * #points / 3 then points[#points + 1] = graph[best[index]].pos end
  end
  return #points == 3 and points or nil, bestLength
end
-- What a player does: free camera, look at the road, press the button.
local function lookAt(point)
  local from = vec3(point) + vec3(0, -6, 10)
  local rotation = quatFromDir((vec3(point) - from):normalized(), vec3(0, 0, 1))
  core_camera.setPosRot(0, from.x, from.y, from.z, rotation.x, rotation.y, rotation.z, rotation.w)
  pause(0.5)
end

-- The player drives onto a closed circuit, points the camera down the road, forms the
-- cars there and leaves: opponents wait behind any car parked on their road. A single
-- road would not do. There the cars must turn around on the spot and block each other.
-- Returns the points still ahead (the first one is the confirmed destination) and the length.
local function formOnCircuit(evidence)
  if #managed() > 0 then send("stopManagedAI"); pause(1) end
  placeEvent(evidence)
  local points, length = circuit(120, 1500)
  check(points, "no closed circuit on this map"); evidence.circuit = length
  local home, heading = positionOf(playerId()), vec3(points[2]) - vec3(points[1])
  local function movePlayer(to)
    spawn.safeTeleport(getObjectByID(playerId()), vec3(to), quatFromDir(vec3(heading):normalized(), vec3(0, 0, 1))); simulate(2)
  end
  movePlayer(points[1])
  table.insert(points, table.remove(points, 1))
  commands.setFreeCamera(0); lookAt(points[1])
  check(send("placeAIDestination"), "not placed: " .. tostring(result().code)); check(send("confirmAIDestination", "snap"), "not confirmed")
  evidence.missedBy = vec3(state.aiDirector.destination.point):distance(vec3(points[1]))
  check(evidence.missedBy < 15, "the marker is not where the camera looks")
  commands.setGameCamera(0); placeEvent(evidence, "destination"); movePlayer(home)
  check(evidence.placed.success, "not every car was placed")
  evidence.startsAt = {}
  for index, item in ipairs(snapshot().spawnDirector.managed) do
    evidence.startsAt[index] = positionOf(item.vehicleId):distance(vec3(points[1]))
    check(evidence.startsAt[index] > 25, "a car starts at the destination")
  end
  check(positionOf(playerId()):distance(vec3(points[3])) > 40, "the player's car is still on the road")
  return points, length
end

case("AI_DESTINATION", "Opponents drive to a point placed with the camera and finish in order", function(evidence)
  local target = formOnCircuit(evidence)[1]
  evidence.inside = {before = inspect(target, snapshot().spawnDirector.managed)}
  check(send("startManagedAI", {mode = "Destination", speedKph = 40}), "refused: " .. tostring(result().code))
  evidence.start = {code = result().code, details = result().details}
  local function finishers()
    local count = 0
    evidence.finish = {}
    for _, item in ipairs(managed()) do
      evidence.finish[#evidence.finish + 1] = {status = item.status, reason = item.reason, place = item.finishPosition, progress = item.progress}
      if item.status == "arrived" then count = count + 1 end
    end
    return count == #managed()
  end
  for _, seconds in ipairs({3, 5, 12}) do simulate(seconds, finishers); evidence.inside["then " .. seconds] = inspect(target) end
  simulate(70, finishers)
  local places = {}
  for _, item in ipairs(evidence.finish) do if item.place then places[item.place] = true end end
  check(places[1], "nobody arrived"); send("stopManagedAI"); pause(1)
end)

case("AI_ROUTE", "A route with loop counts laps", function(evidence)
  local points, length = formOnCircuit(evidence)
  evidence.trace = {}
  send("editAIRoute", "clear"); commands.setFreeCamera(0)
  for index, point in ipairs(points) do
    evidence["point" .. index] = string.format("%.0f,%.0f", point.x, point.y)
    lookAt(point); check(send("addAIRoutePoint"), "point refused: " .. tostring(result().code))
  end
  commands.setGameCamera(0)
  check(send("startManagedAI", {mode = "Route", speedKph = 40, finishAction = "loop"}), "refused: " .. tostring(result().code))
  -- Where each car is every 10 s: tells a blocked car from one that never got its route.
  local nextTrace = simulated
  simulate(math.max(120, length / 11 * 2 * 1.6), function() -- two laps at 40 km/h, with room
    local laps = 0
    if simulated >= nextTrace then
      nextTrace = simulated + 10
      local row = {}
      for _, item in ipairs(managed()) do
        local at = positionOf(item.vehicleId)
        row[#row + 1] = string.format("%.0f,%.0f v%.1f p%.2f l%d", at.x, at.y, speedOf(item.vehicleId), item.progress or -1, item.laps or -1)
      end
      evidence.trace[#evidence.trace + 1] = table.concat(row, " | ")
    end
    evidence.cars = {}
    for _, item in ipairs(managed()) do
      evidence.cars[#evidence.cars + 1] = {status = item.status, reason = item.reason, laps = item.laps, progress = item.progress}
      laps = math.max(laps, item.laps or 0)
    end
    evidence.laps = laps
    return laps >= 2
  end)
  if evidence.laps < 2 then evidence.inside = inspect(points[1]) end
  check(evidence.laps >= 2, "no second lap"); send("stopManagedAI"); pause(1)
end)

case("AI_RECORDED", "A route driven by the player is recorded and replayed", function(evidence)
  -- The car left by Full Random may have no gearbox; a player would take another one.
  core_vehicles.replaceVehicle("covet", {}); simulate(4)
  local player = playerId()
  check(send("setAIRecording", true), "recording refused")
  local before = positionOf(player)
  getObjectByID(player):queueLuaCommand('input.event("parkingbrake", 0, 1); input.event("throttle", 0.6, 1)')
  simulate(12, function() return before:distance(positionOf(player)) > 40 end)
  getObjectByID(player):queueLuaCommand('input.event("throttle", 0, 1); input.event("brake", 1, 1)')
  simulate(3)
  getObjectByID(player):queueLuaCommand('input.event("brake", 0, 1); input.event("parkingbrake", 1, 1)')
  evidence.driven = before:distance(positionOf(player))
  check(send("setAIRecording", false), "stop refused")
  check(waitFor(8, function() return (snapshot().aiDirector.recording or {}).status ~= "processing" end), "recorder did not answer")
  evidence.recording = state.aiDirector.recording
  check(evidence.recording.status == "ready", "recording is " .. tostring(evidence.recording.status))
  local start = {}
  for _, item in ipairs(managed()) do start[item.handle] = positionOf(item.vehicleId) end
  check(send("startManagedAI", {mode = "Recorded", speedKph = 40}), "replay refused: " .. tostring(result().code))
  pause(1.5)
  evidence.started = statuses()
  evidence.jumps = {}
  for _, item in ipairs(managed()) do
    local jump = start[item.handle] and start[item.handle]:distance(positionOf(item.vehicleId)) or -1
    table.insert(evidence.jumps, {status = item.status, jump = jump})
  end
  for _, item in ipairs(evidence.jumps) do check(item.jump < 8, "a replaying vehicle was teleported") end
  evidence.moved = {}
  simulate(10)
  for _, item in ipairs(managed()) do
    table.insert(evidence.moved, {status = item.status, reason = item.reason, progress = item.progress,
      meters = start[item.handle] and start[item.handle]:distance(positionOf(item.vehicleId)) or -1})
  end
  local farthest = 0
  for _, item in ipairs(evidence.moved) do farthest = math.max(farthest, item.meters) end
  check(farthest > 5, "no opponent followed the recorded route")
  send("stopManagedAI"); pause(2)
end)

case("HUMAN", "Entering an opponent takes it away from the AI", function(evidence)
  local player, target = playerId(), managed()[1]
  check(target, "no opponent"); check(send("startAIQuickPreset", "Roam"), "start refused"); simulate(4)
  be:enterVehicle(0, getObjectByID(target.vehicleId)); simulate(3)
  evidence.seated = playerId() == target.vehicleId
  for _, item in ipairs(managed()) do if item.handle == target.handle then evidence.status, evidence.reason = item.status, item.reason end end
  local accepted = send("removeManagedVehicle", target.handle); pause(1)
  evidence.removeRefused, evidence.code = not accepted or result().success ~= true, result().code
  evidence.stillThere = getObjectByID(target.vehicleId) ~= nil
  be:enterVehicle(0, getObjectByID(player)); pause(1)
  send("stopManagedAI"); pause(1)
  check(evidence.seated, "could not enter the opponent")
  check(evidence.status == "released", "AI kept the vehicle: " .. tostring(evidence.status))
  check(evidence.stillThere, "an occupied vehicle was removed")
end)

case("CLEANUP", "Removing the event leaves only the player's vehicles", function(evidence)
  local player = playerId()
  for _, item in ipairs(snapshot().spawnDirector.managed or {}) do send("removeManagedVehicle", item.handle); pause(1.5) end
  pause(1)
  evidence.left, evidence.managed = #vehicles(), #(snapshot().spawnDirector.managed or {})
  check(playerId() == player, "the player changed vehicle")
  check(evidence.managed == 0, "managed vehicles remain")
end)

-- Not a verdict: what one full publication costs in the running game, by section.
case("PERF_STATE", "Cost and size of the published state", function(evidence)
  local publisher = {times = {}}
  for _ = 1, 20 do
    local started = os.clockhp and os.clockhp() or os.clock()
    mod().requestState()
    publisher.times[#publisher.times + 1] = ((os.clockhp and os.clockhp() or os.clock()) - started) * 1000
    coroutine.yield()
  end
  table.sort(publisher.times)
  evidence.p50Ms, evidence.p95Ms = publisher.times[10], publisher.times[19]
  local encodeStarted, sizes = os.clockhp and os.clockhp() or os.clock(), {}
  evidence.bytes = #jsonEncode(state)
  evidence.encodeMs = ((os.clockhp and os.clockhp() or os.clock()) - encodeStarted) * 1000
  for key, value in pairs(state) do sizes[#sizes + 1] = {section = key, bytes = #jsonEncode({value})} end
  table.sort(sizes, function(left, right) return left.bytes > right.bytes end)
  evidence.largest = {}
  for index = 1, math.min(8, #sizes) do evidence.largest[index] = sizes[index] end
end)

-- Not a verdict: records what the engine reports around one background spawn.
case("DIAG_SPAWN", "Occupancy reported by the engine around a background spawn", function(evidence)
  local adapter = require("ge/extensions/soturineChaosRandomizer/apiAdapter")
  local function sample(label, id)
    local occupancy, players = adapter.humanOccupancy(id)
    evidence[#evidence + 1] = {at = label, id = id, occupancy = occupancy, players = players, driver = playerId(),
      presences = gameplay_seatOccupants and gameplay_seatOccupants.getVehiclePresences(id),
      multiseat = core_multiseat and core_multiseat.getPlayers and core_multiseat.getPlayers()}
  end
  sample("player", playerId())
  local vehicle = core_vehicles.spawnNewVehicle("covet", {pos = positionOf(playerId()) + vec3(8, 0, 0.5), autoEnterVehicle = false})
  local id = vehicle:getID()
  sample("same frame", id); coroutine.yield(); sample("next frame", id); pause(2); sample("two seconds", id)
  vehicle:delete(); pause(1)
end)

-- BeamNG centers a teleported car on the requested point; getPosition is the
-- reference node, which sits far from the center in long or modified vehicles.
-- Highest minus lowest surface (terrain, rock, tree) inside a car's box, in meters.
local function groundSpread(at, forward, size)
  local ahead = vec3(forward.x, forward.y, 0):normalized()
  local side = vec3(ahead.y, -ahead.x, 0)
  local low, high = math.huge, -math.huge
  for along = -2, 2 do
    for across = -1, 1 do
      local from = vec3(at.x, at.y, at.z + 6) + ahead * (along * 0.25 * (size.length or 5)) + side * (across * 0.5 * (size.width or 2))
      local z = from.z - castRayStatic(from, vec3(0, 0, -1), 40)
      low, high = math.min(low, z), math.max(high, z)
    end
  end
  return high - low
end

case("LONG_VEHICLES", "Long vehicles reach the slot they were given", function(evidence)
  local adapter = require("ge/extensions/soturineChaosRandomizer/spawnApiAdapter")
  local placement = require("ge/extensions/soturineChaosRandomizer/racePlacement")
  local base = positionOf(playerId())
  local failed = {}
  evidence.vehicles = {}
  for index, item in ipairs({{"racetruck", "tt1_unlimited"}, {"pickup", "d15_roadsport_awd_M"}, {"us_semi", "t83_sleeper"}, {"pickup", "d15_crew_4wd_M"},
    {"citybus", "base"}, {"etki", "2400ix_M_alt"}}) do
    local vehicle = core_vehicles.spawnNewVehicle(item[1], {config = "vehicles/" .. item[1] .. "/" .. item[2] .. ".pc",
      pos = base + vec3(40, 25 * index, 0.5), rot = quat(0, 0, 0, 1), autoEnterVehicle = false})
    pause(3)
    local id, target = vehicle:getID(), base + vec3(-40, 25 * index, 0)
    local found, surface = adapter.raycastGround(target)
    if found then target.z = surface.point.z + 0.2 end
    local center, forward = vec3(vehicle:getSpawnWorldOOBBCenterXYZ()), vec3(vehicle:getDirectionVector())
    local row = {model = item[1], length = (adapter.vehicleDimensions(id, 0) or {}).length,
      centerAheadOfReference = (center - vec3(vehicle:getPosition())):dot(forward)}
    row.groundSpread = groundSpread(target, vec3(0, 1, 0), {length = row.length, width = 2.5})
    row.placed, row.reason = adapter.placeVehicle(id, {position = {x = target.x, y = target.y, z = target.z}, forward = {x = 0, y = 1, z = 0}})
    pause(1.5)
    local function flat(value) return math.sqrt((value.x - target.x) ^ 2 + (value.y - target.y) ^ 2) end
    row.referenceError, row.centerError = flat(vehicle:getPosition()), flat(vec3(vehicle:getSpawnWorldOOBBCenterXYZ()))
    local readable, position = (adapter.objectCenter or adapter.objectPosition)(id)
    row.modError = readable and flat(position)
    -- This part asks for a fixed point, so rough ground says nothing about the mod.
    row.judged = row.groundSpread < 0.5
    if row.judged and (not row.modError or row.modError > placement.ARRIVAL_DISTANCE) then failed[#failed + 1] = item[1] end
    local half = vehicle:getSpawnWorldOOBB():getHalfExtents()
    row.realLength, row.extentsType = half.y * 2, type(half)
    if not row.length or math.abs(row.length - row.realLength) > 0.5 then failed[#failed + 1] = item[1] .. " (length)" end
    evidence.vehicles[#evidence.vehicles + 1] = row
    vehicle:delete(); pause(0.5)
  end
  local function spawnCar(model, config, position)
    local car = core_vehicles.spawnNewVehicle(model, {config = "vehicles/" .. model .. "/" .. config .. ".pc",
      pos = position, rot = quat(0, 0, 0, 1), autoEnterVehicle = false})
    return car:getID()
  end
  local lead = spawnCar("pickup", "d15_crew_4wd_M", base + vec3(80, 0, 0.5))
  local followers = {spawnCar("racetruck", "tt1_unlimited", base + vec3(110, 0, 0.5)), spawnCar("citybus", "base", base + vec3(130, 0, 0.5))}
  pause(4)
  local frame = require("ge/extensions/soturineChaosRandomizer/raceFormationFrame").resolve(adapter,
    {formationOrigin = "player"}, {playerParticipates = true, playerVehicleId = lead})
  local dimensions = {}
  for index, id in ipairs(followers) do dimensions[index] = adapter.vehicleDimensions(id, 1) or {} end
  evidence.formation = {}
  for _, mode in ipairs({"Single File Behind", "Line", "Grid"}) do
    local plan, reason = require("ge/extensions/soturineChaosRandomizer/spawnDirector").plan(frame, {mode = mode, count = 2,
      spacingMode = "automatic", safetyMargin = 1.5, headingMode = "camera", vehicleDimensions = dimensions,
      originDimensions = adapter.vehicleDimensions(lead, 0)}, adapter.raycastGround, {})
    check(plan, mode .. ": " .. tostring(reason))
    local ground = {}
    for index, id in ipairs(followers) do
      local slot = plan.placements[index]
      ground[index] = groundSpread(slot.position, slot.forward, dimensions[index])
      adapter.placeVehicle(id, slot)
    end
    pause(1.5)
    for index, id in ipairs(followers) do
      local wanted = plan.placements[index].position
      local x, y = getObjectByID(id):getSpawnWorldOOBBCenterXYZ()
      local miss = math.sqrt((x - wanted.x) ^ 2 + (y - wanted.y) ^ 2)
      table.insert(evidence.formation, {mode = mode, car = index, miss = miss, groundSpread = ground[index],
        attempt = plan.placements[index].attempt, rejected = plan.planning.rejectionSummary})
      if miss > placement.ARRIVAL_DISTANCE then failed[#failed + 1] = mode .. " car " .. index .. " pushed aside" end
    end
  end
  for _, id in ipairs({lead, followers[1], followers[2]}) do getObjectByID(id):delete() end
  check(#failed == 0, "wrong for: " .. table.concat(failed, ", "))
end)

local function runAll()
  local wanted = {}
  for _, id in ipairs(jsonReadFile("/scr_live_cases.json") or {}) do wanted[id] = true end
  check(waitFor(120, function() return getMissionFilename() ~= "" and playerId() and playerId() >= 0 end), "level never loaded")
  pause(5)
  report.game, report.level = beamng_versiond, getMissionFilename()
  report.renderer = "null (headless)"
  for _, item in ipairs(cases) do
    if next(wanted) == nil or wanted[item.id] or item.id == "BOOT" then
      local evidence, started, simStart, frameStart = {}, clock, simulated, frames
      local ok, failure = xpcall(item.run, function(message) return debug.traceback(tostring(message), 2) end, evidence)
      report.cases[#report.cases + 1] = {id = item.id, title = item.title, passed = ok, seconds = clock - started,
        simulatedSeconds = simulated - simStart, framesPerSecond = (frames - frameStart) / math.max(0.001, clock - started),
        failure = not ok and tostring(failure):match("^[^\n]+") or nil, trace = not ok and tostring(failure) or nil, evidence = evidence}
      note((ok and "PASS " or "FAIL ") .. item.id .. (ok and "" or ": " .. tostring(failure):match("^[^\n]+")))
      save()
      waitFor(30, function() return snapshot().busy ~= true end)
    end
  end
end

function M.onUpdate(dtReal, dtSim)
  clock, simulated, frames = clock + dtReal, simulated + (dtSim or 0), frames + 1
  if not routine or coroutine.status(routine) == "dead" then return end
  local ok, failure = coroutine.resume(routine)
  if not ok then report.fatal = tostring(failure); note("FATAL " .. report.fatal) end
  if coroutine.status(routine) == "dead" then save(); save(DONE); quit() end
end

function M.onExtensionLoaded()
  local trigger = guihooks.trigger
  guihooks.trigger = function(name, payload, ...)
    if name == "SoturineChaosRandomizerState" and type(payload) == "table" then state = payload.payload or payload end
    return trigger(name, payload, ...)
  end
  routine = coroutine.create(runAll)
end

return M
