local util = require("ge/extensions/soturineChaosRandomizer/util")
local apiAdapter = require("ge/extensions/soturineChaosRandomizer/apiAdapter")

local M = {}

local MODES = {
  Destination = true, Route = true, Chase = true, Follow = true,
  Flee = true, Traffic = true, Roam = true, Recorded = true,
}
local SPEED_MODES = {set = true, limit = true}

local function quote(value) return string.format("%q", tostring(value or "")) end

local function object(vehicleId)
  if type(getObjectByID) ~= "function" then return nil, "vehicle_lookup_unavailable" end
  local ok, result = pcall(getObjectByID, vehicleId)
  if not ok or result == nil then return nil, "vehicle_missing" end
  return result
end

local function queue(vehicleId, command)
  local vehicle, reason = object(vehicleId)
  if not vehicle then return false, reason end
  local readable, method = pcall(function() return vehicle.queueLuaCommand end)
  if not readable or type(method) ~= "function" then return false, "vehicle_lua_queue_unavailable" end
  local ok = pcall(method, vehicle, command)
  return ok, ok and "queued" or "vehicle_lua_queue_failed"
end

local function encodeNodeList(nodes)
  if type(nodes) ~= "table" or #nodes < 1 or #nodes > 512 then return nil end
  local values = {}
  for _, node in ipairs(nodes) do
    if type(node) ~= "string" and type(node) ~= "number" then return nil end
    local value = tostring(node)
    if #value > 128 or value:find("[%z\1-\31]") then return nil end
    values[#values + 1] = quote(value)
  end
  return "{" .. table.concat(values, ",") .. "}"
end

-- ai.driveUsingPath{script = ...} puts the front of the car at script[1], so
-- the first point is read from the car itself when the command runs: it stays
-- where it stands and facing the same way.
local SCRIPT_START = "local p,d,u=vec3(obj:getFrontPosition()),vec3(obj:getDirectionVector()),vec3(obj:getDirectionVectorUp());"

local function encodeScript(points)
  if type(points) ~= "table" or #points < 1 or #points > 1024 then return nil end
  local values = {"{x=p.x,y=p.y,z=p.z,dir=d,up=u}"}
  for _, point in ipairs(points) do
    local x, y, z = tonumber(point.x), tonumber(point.y), tonumber(point.z)
    if not util.isFinite(x) or not util.isFinite(y) or not util.isFinite(z) then return nil end
    local v = tonumber(point.v)
    values[#values + 1] = string.format("{x=%.2f,y=%.2f,z=%.2f%s}", x, y, z,
      util.isFinite(v) and string.format(",v=%.2f", math.max(0, v)) or "")
  end
  return "{" .. table.concat(values, ",") .. "}"
end

local MAX_LAPS = 1000

-- Everything is validated before anything is sent: a refused start must leave
-- the vehicle exactly as it was.
local function startCommand(vehicleId, mode, options)
  if not MODES[mode] then
    return nil, mode == "Scripted" and "ai_mode_scripted_unavailable" or "ai_mode_unsupported"
  end
  local speed = util.clamp(tonumber(options.speed) or 15, 0, 120)
  local speedMode = quote(SPEED_MODES[options.speedMode] and options.speedMode or "limit")
  local aggression = util.clamp(tonumber(options.aggression) or 0.5, 0.3, 1)
  local lane = quote(options.driveInLane == false and "off" or "on")
  local avoid = quote(options.avoidCars == false and "off" or "on")
  local drive
  if mode == "Destination" or mode == "Route" then
    local targets = encodeNodeList(options.targets)
    if not targets then return nil, "ai_route_invalid" end
    drive = string.format("ai.driveUsingPath{wpTargetList=%s,driveInLane=%s,avoidCars=%s,routeSpeed=%s,"
      .. "routeSpeedMode=%s,aggression=%s,noOfLaps=%d}", targets, lane, avoid, tostring(speed), speedMode,
      tostring(aggression), options.loop == true and MAX_LAPS or 1)
  elseif mode == "Recorded" then
    local script = encodeScript(options.script)
    if not script then return nil, "ai_recording_missing" end
    drive = SCRIPT_START .. string.format(
      "ai.driveUsingPath{script=%s,driveInLane=\"off\",avoidCars=%s,aggression=%s}", script, avoid, tostring(aggression))
  elseif mode == "Chase" or mode == "Follow" or mode == "Flee" then
    local targetId = math.floor(tonumber(options.targetVehicleId) or -1)
    if targetId < 0 or targetId == vehicleId then return nil, "ai_target_invalid" end
    drive = "ai.setTargetObjectID(" .. tostring(targetId) .. ");ai.setMode(" .. quote(mode:lower()) .. ")"
  else
    drive = mode == "Traffic" and "ai.setMode('traffic')" or "ai.setMode('random')"
  end
  return table.concat({
    "ai.setSpeed(" .. tostring(speed) .. ")",
    "ai.setSpeedMode(" .. speedMode .. ")",
    "ai.setAggression(" .. tostring(aggression) .. ")",
    "ai.driveInLane(" .. lane .. ")",
    "ai.setAvoidCars(" .. avoid .. ")",
    drive,
  }, ";")
end

local function occupancyReason(vehicleId)
  local occupancy = apiAdapter.humanOccupancy(vehicleId)
  if occupancy == "free" then return nil end
  return occupancy == "occupied" and "vehicle_human_occupied" or "vehicle_occupancy_unknown"
end

local function start(vehicleId, mode, options)
  local command, reason = startCommand(vehicleId, mode, type(options) == "table" and options or {})
  if not command then return false, reason end
  -- AI never takes over a car a local player has entered (0.40 seat occupants).
  local occupied = occupancyReason(vehicleId)
  if occupied then return false, occupied end
  return queue(vehicleId, command)
end

-- 'stop' brakes to a halt and sets the parking brake. A car someone may be
-- driving only gets the AI switched off, which releases the controls.
local function stop(vehicleId, disable)
  local release = disable == true or occupancyReason(vehicleId) ~= nil
  return queue(vehicleId, release and "ai.setMode('disabled')" or "ai.setMode('stop')")
end

local RECORDER = "soturineChaosRandomizerPathRecorder"

-- Records the player's own driving on its vehicle; stopping sends the bounded
-- path back to GE through onRecordedPath (see the Vehicle Lua extension).
local function recording(vehicleId, enabled, requestId)
  return queue(vehicleId, "extensions.load(" .. quote(RECORDER) .. "); if extensions." .. RECORDER
    .. " then extensions." .. RECORDER .. (enabled and ".start()" or ".stop(" .. quote(requestId) .. ")") .. " end")
end

local function targetExists(vehicleId)
  local vehicle, reason = object(math.floor(tonumber(vehicleId) or -1))
  return vehicle ~= nil, vehicle and "vehicle_target_confirmed" or reason
end

-- BeamNG keeps the AI mode inside Vehicle Lua (ai.mode); GE vehicle objects
-- have no AI-mode getter, and the game's own flowgraph getAIMode node reads it
-- the same way. The probe is queued after the start command on the same
-- vehicle queue, so the reply describes the mode that command produced.
local PROBE_REPLY = "if extensions.soturineChaosRandomizer then "
  .. "extensions.soturineChaosRandomizer.onAIModeProbe(%d,%q,%q) end"

local function requestMode(vehicleId, requestId)
  return queue(vehicleId, "obj:queueGameEngineLua(string.format(" .. string.format("%q", PROBE_REPLY)
    .. ", obj:getID(), " .. quote(requestId) .. ", tostring(ai.mode)))")
end

local function findClosestRoad(position)
  if type(map) ~= "table" or type(map.findClosestRoad) ~= "function" then return false, "navgraph_unavailable" end
  local value = type(vec3) == "function" and vec3(position.x, position.y, position.z) or position
  local ok, first, second = pcall(map.findClosestRoad, value)
  return ok, first, second
end

local function getPath(first, second)
  if type(map) ~= "table" or type(map.getPath) ~= "function" then return false, "navgraph_unavailable" end
  local ok, result = pcall(map.getPath, first, second)
  return ok and type(result) == "table", result
end

local function nodePosition(node)
  if type(map) ~= "table" or type(map.getMap) ~= "function" then return nil end
  local ok, x, y, z = pcall(function()
    local position = map.getMap().nodes[node].pos
    return tonumber(position.x), tonumber(position.y), tonumber(position.z)
  end)
  if not ok or not util.isFinite(x) or not util.isFinite(y) or not util.isFinite(z) then return nil end
  return {x = x, y = y, z = z}
end

local function capabilities()
  local nav = type(map) == "table" and type(map.findClosestRoad) == "function" and type(map.getPath) == "function"
  local vehicleQueue = type(getObjectByID) == "function"
  local result = {
    Destination = nav and vehicleQueue, Route = nav and vehicleQueue,
    Chase = vehicleQueue, Follow = vehicleQueue, Flee = vehicleQueue,
    Traffic = vehicleQueue, Roam = vehicleQueue,
    Recording = vehicleQueue, Recorded = vehicleQueue, Scripted = false,
    driveInLane = vehicleQueue,
    ModeReadback = vehicleQueue,
    driveInLaneDefault = "explicit_per_request",
    scriptedReason = "Not offered: Route already drives user-placed points; a free-form scripted path is not exposed.",
    supportedModes = vehicleQueue and {
      "Destination", "Route", "Recorded", "Follow", "Chase", "Flee", "Traffic", "Roam",
    } or {},
    quickPresets = vehicleQueue and {
      "Follow", "Convoy", "Chase", "Flee", "Traffic", "Roam", "Swarm",
    } or {},
  }
  if not nav then result.navgraphReason = "No reachable NavGraph API is available in this map/build." end
  if not vehicleQueue then
    result.modeConfirmationReason = "mode_confirmation_unavailable"
    result.driveInLaneReason = "Vehicle Lua command queue is unavailable."
    result.recordedReason = result.driveInLaneReason
  end
  return result
end

M.MODES = MODES
M.queue = queue
M.start = start
M.stop = stop
M.recording = recording
M.encodeScript = encodeScript
M.targetExists = targetExists
M.requestMode = requestMode
M.findClosestRoad = findClosestRoad
M.getPath = getPath
M.nodePosition = nodePosition
M.occupancyReason = occupancyReason
M.capabilities = capabilities

return M
