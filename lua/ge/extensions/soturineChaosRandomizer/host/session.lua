-- The running game session: capabilities, known conflicts, clock, pause, UI events and metadata files.

local capabilityModel = require("ge/extensions/soturineChaosRandomizer/capabilities")
local core = require("ge/extensions/soturineChaosRandomizer/host/core")
local reader = require("ge/extensions/soturineChaosRandomizer/host/vehicleReader")
local util = require("ge/extensions/soturineChaosRandomizer/util")

local M = {}

local COMPATIBILITY_PATH = "/COMPATIBILITY.json"
local CONTENT_ALIASES_PATH = "/settings/soturineChaosRandomizer/contentAliases.json"
local entropySequence = 0
local entropySession = tostring({}):gsub("table: ", "")

local function getCapabilities()
  local hasVehicleDataById = type(core_vehicle_manager) == "table"
    and type(core_vehicle_manager.getVehicleData) == "function"
  local hasPlayerVehicleData = type(core_vehicle_manager) == "table"
    and type(core_vehicle_manager.getPlayerVehicleData) == "function"
  local vehicleManager = hasVehicleDataById or hasPlayerVehicleData
  local configRead = type(core_vehicle_partmgmt) == "table"
    and type(core_vehicle_partmgmt.getConfig) == "function"
  local hierarchicalRead = type(core.jbeamIO) == "table"
    and type(core.jbeamIO.getPart) == "function"
    and type(core.jbeamIO.getAvailableParts) == "function"
  local jsonRead = type(jsonReadFile) == "function"
  local jsonWrite = type(jsonWriteFile) == "function"
  local raw = {
    vehicleDataById = hasVehicleDataById,
    vehicleDataByPlayer = hasPlayerVehicleData,
    vehicleRegistry = type(core_vehicles) == "table"
      and type(core_vehicles.getModelList) == "function"
      and type(core_vehicles.getConfigList) == "function",
    vehicleReplace = type(core_vehicles) == "table" and type(core_vehicles.replaceVehicle) == "function"
      and type(getObjectByID) == "function",
    vehicleSpawn = type(core_vehicles) == "table" and type(core_vehicles.spawnNewVehicle) == "function",
    partsRead = vehicleManager and configRead and hierarchicalRead,
    partsWrite = type(core_vehicle_partmgmt) == "table"
      and type(core_vehicle_partmgmt.setPartsTreeConfig) == "function",
    tuningRead = vehicleManager and configRead,
    tuningWrite = type(core_vehicle_partmgmt) == "table"
      and type(core_vehicle_partmgmt.setConfigVars) == "function",
    paintRead = configRead,
    paintWrite = type(core_vehicle_partmgmt) == "table"
      and type(core_vehicle_partmgmt.setConfigPaints) == "function",
    backgroundVehicleWrite = type(core_vehicle_partmgmt) == "table"
      and type(core_vehicle_partmgmt.setConfigOfVehicle) == "function",
    settingsRead = jsonRead,
    settingsWrite = jsonWrite,
    settingsPersistence = jsonRead and jsonWrite,
    dnaRead = jsonRead,
    dnaWrite = jsonRead and jsonWrite,
    dnaExportFile = jsonWrite,
    dnaBackup = jsonRead and jsonWrite,
    lineupRead = jsonRead,
    lineupWrite = jsonWrite,
    dnaPackageWrite = type(hashStringSHA256) == "function" and type(io) == "table" and FS ~= nil,
    dnaPackageRead = type(hashStringSHA256) == "function" and type(io) == "table" and FS ~= nil,
    thumbnailCapture = type(extensions) == "table" and type(extensions.load) == "function"
      and type(getObjectByID) == "function" and FS ~= nil,
    thumbnailDelete = FS ~= nil,
    uiEvents = type(guihooks) == "table" and type(guihooks.trigger) == "function",
    lifecycleConfirmation = type(extensions) == "table" and type(extensions.hook) == "function",
    navgraph = type(map) == "table" and type(map.findClosestRoad) == "function"
      and type(map.getPath) == "function",
    vehicleLuaQueue = type(getObjectByID) == "function",
    managedMultiVehicle = type(core_vehicles) == "table" and type(core_vehicles.spawnNewVehicle) == "function"
      and type(getObjectByID) == "function" and vehicleManager
      and type(core_vehicle_partmgmt) == "table"
      and type(core_vehicle_partmgmt.setConfigOfVehicle) == "function",
    raycast = type(Engine) == "table" and type(Engine.castRay) == "function",
  }
  return capabilityModel.derive(raw)
end

local function detectKnownConflicts()
  local result, seen = {}, {}
  local function add(id, label, evidence)
    if seen[id] then return end
    seen[id] = true
    result[#result + 1] = {
      id = id, conflictId = id, label = label, evidence = evidence,
      loadedExtension = evidence:match("^loaded_extension:(.+)$"),
      mountedPath = evidence:find("mounted_", 1, true) and evidence or nil,
      action = "warning_only", recommendedAction = "Temporarily disable overlapping vehicle mutation while reproducing an issue.",
      disabledByRandomizer = false,
      message = label .. " may also replace or mutate vehicles during Chaos/Race operations.",
    }
  end
  if type(extensions) == "table" then
    for name in pairs(extensions) do
      local normalized = util.normalizeText(name)
      if normalized:find("beamlr", 1, true) then add("beamlr", "BeamLR", "loaded_extension:" .. tostring(name)) end
      if normalized:find("driver_assistance", 1, true) or normalized:find("angelo234", 1, true) then
        add("driver_assistance_angelo234", "Driver Assistance (angelo234)", "loaded_extension:" .. tostring(name))
      end
      if normalized:find("randomizer", 1, true) and not normalized:find("soturinechaosrandomizer", 1, true) then
        add("other_vehicle_randomizer", "Another vehicle randomizer", "loaded_extension:" .. tostring(name))
      end
      -- The game ships its own modules with this word, in single player too.
      local stock = normalized:find("^core_") or normalized:find("^gameplay_") or normalized:find("^ui_")
      if not stock and normalized:find("multiplayer", 1, true) or normalized:find("beammp", 1, true) or normalized:find("kissmp", 1, true) then
        add("multiplayer_vehicle_sync", "Multiplayer vehicle synchronization", "loaded_extension:" .. tostring(name))
      end
    end
  end
  if type(FS) == "userdata" or type(FS) == "table" then
    if type(FS.findFiles) == "function" then
      local worked, files = pcall(function()
        return FS:findFiles("/scripts/driver_assistance_angelo234", "*.lua", -1, true, false)
      end)
      if worked and type(files) == "table" and #files > 0 then
        add("driver_assistance_angelo234", "Driver Assistance (angelo234)", "mounted_script_path")
      end
      worked, files = pcall(function()
        return FS:findFiles("/mods", "*beamlr*", -1, true, false)
      end)
      if worked and type(files) == "table" and #files > 0 then
        add("beamlr", "BeamLR", "mounted_mod_path")
      end
    end
  end
  table.sort(result, function(left, right) return left.id < right.id end)
  return result
end

local function emit(eventName, payload, ownedPayload)
  if type(guihooks) ~= "table" or type(guihooks.trigger) ~= "function" then return false end
  local value = ownedPayload == true and (payload or {}) or util.deepCopy(payload or {})
  local ok = pcall(guihooks.trigger, eventName, value)
  return ok
end

local function notify(message, icon, ttl)
  return emit("Message", {
    msg = tostring(message or ""),
    icon = icon or "info",
    ttl = tonumber(ttl) or 5,
    category = "soturineChaosRandomizer",
  })
end

local function rawClock()
  if type(os.clockhp) == "function" then return os.clockhp() end
  return os.clock()
end
-- Loading a vehicle can freeze the game for a minute inside a single frame, and
-- nothing here can observe or act meanwhile. Operation clocks therefore advance
-- by at most this much per frame, so a freeze never uses up a deadline that
-- counts how long BeamNG was given to answer. Bounded: frames keep coming.
local MAX_FRAME_ADVANCE = 1
local frameRaw, frameClock = nil, nil

local function clock()
  local raw = rawClock()
  if frameRaw == nil then return raw end
  return frameClock + math.min(math.max(0, raw - frameRaw), MAX_FRAME_ADVANCE)
end

local function beginFrame()
  frameClock = clock()
  frameRaw = rawClock()
end

local function getPauseState()
  if type(simTimeAuthority) ~= "table" or type(simTimeAuthority.getPause) ~= "function" then
    return false, core.errorValue("pause_state_unavailable", "BeamNG pause state is unavailable")
  end
  local ok, paused = core.safeCall("simTimeAuthority.getPause", function()
    return simTimeAuthority.getPause()
  end)
  if not ok then return false, paused end
  if type(paused) ~= "boolean" then
    return false, core.errorValue("pause_state_invalid", "BeamNG returned an invalid pause state")
  end
  return true, paused
end

local function getSimulationSpeed()
  if type(simTimeAuthority) ~= "table" or type(simTimeAuthority.getReal) ~= "function" then
    return false, core.errorValue("simulation_speed_unavailable", "BeamNG simulation speed is unavailable")
  end
  local ok, speed = core.safeCall("simTimeAuthority.getReal", function()
    return simTimeAuthority.getReal()
  end)
  if not ok then return false, speed end
  speed = tonumber(speed)
  if not speed then return false, core.errorValue("simulation_speed_invalid", "BeamNG returned an invalid simulation speed") end
  return true, speed
end

local function entropy()
  entropySequence = entropySequence + 1
  local vehicleId = -1
  local ok, id = reader.getCurrentVehicleId()
  if ok and id then vehicleId = id end
  return table.concat({
    tostring(os.time()),
    string.format("%.9f", clock()),
    tostring(vehicleId),
    tostring(entropySequence),
    entropySession,
  }, ":")
end

local function getGameVersion()
  return tostring(beamng_versiond or beamng_version or "unknown")
end

local function readMetadata(path, code)
  if type(jsonReadFile) ~= "function" then return false, core.errorValue(code, "JSON metadata is unavailable") end
  local ok, value = pcall(jsonReadFile, path)
  if not ok or type(value) ~= "table" then
    return false, core.errorValue(code, "JSON metadata is missing or malformed", {path = path, detail = not ok and tostring(value) or nil})
  end
  return true, util.deepCopy(value)
end

local function loadCompatibilityMetadata() return readMetadata(COMPATIBILITY_PATH, "compatibility_metadata_unavailable") end

local function loadContentAliases() return readMetadata(CONTENT_ALIASES_PATH, "content_aliases_unavailable") end

M.getCapabilities = getCapabilities
M.detectKnownConflicts = detectKnownConflicts
M.emit = emit
M.notify = notify
M.clock = clock
M.getPauseState = getPauseState
M.getSimulationSpeed = getSimulationSpeed
M.entropy = entropy
M.getGameVersion = getGameVersion
M.loadCompatibilityMetadata = loadCompatibilityMetadata
M.loadContentAliases = loadContentAliases
M.beginFrame = beginFrame
M.COMPATIBILITY_PATH = COMPATIBILITY_PATH
M.CONTENT_ALIASES_PATH = CONTENT_ALIASES_PATH

return M
