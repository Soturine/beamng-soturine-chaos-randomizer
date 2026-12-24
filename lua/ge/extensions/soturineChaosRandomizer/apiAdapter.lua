local util = require("ge/extensions/soturineChaosRandomizer/util")
local capabilityModel = require("ge/extensions/soturineChaosRandomizer/capabilities")
local configVerification = require("ge/extensions/soturineChaosRandomizer/configVerification")
local paintVerification = require("ge/extensions/soturineChaosRandomizer/paintVerification")
local spawnOutcome = require("ge/extensions/soturineChaosRandomizer/spawnOutcome")
local transactionalJSON = require("ge/extensions/soturineChaosRandomizer/transactionalJSON")
local validator = require("ge/extensions/soturineChaosRandomizer/validator")
local vehicleIterator = require("ge/extensions/soturineChaosRandomizer/vehicleIterator")

local M = {}

local LOG_TAG = "SoturineChaosRandomizer"
local SETTINGS_PATH = "/settings/soturineChaosRandomizer/settings.json"
local SETTINGS_BACKUP_PATH = "/settings/soturineChaosRandomizer/settings.last-known-good.json"
local DEFAULTS_PATH = "/settings/soturineChaosRandomizer/defaults.json"
local DNA_LIBRARY_PATH = "/settings/soturineChaosRandomizer/vehicleDNA/library.json"
local DNA_BACKUP_PATH = "/settings/soturineChaosRandomizer/vehicleDNA/library.last-known-good.json"
local DNA_EXPORT_PATH = "/settings/soturineChaosRandomizer/vehicleDNA/share/export.vdna.json"
local DNA_PACKAGE_EXPORT_PATH = "/settings/soturineChaosRandomizer/vehicleDNA/share/export.vdna.zip"
local DNA_PACKAGE_INBOX_PATH = "/settings/soturineChaosRandomizer/vehicleDNA/inbox/import.vdna.zip"
local DNA_THUMBNAIL_DIRECTORY = "/settings/soturineChaosRandomizer/vehicleDNA/thumbnails/"
local LINEUP_LIBRARY_PATH = "/settings/soturineChaosRandomizer/lineups/library.json"
local LINEUP_BACKUP_PATH = "/settings/soturineChaosRandomizer/lineups/library.last-known-good.json"
local LINEUP_EXPORT_PATH = "/settings/soturineChaosRandomizer/lineups/export.lineup.json"
local LINEUP_IMPORT_PATH = "/settings/soturineChaosRandomizer/lineups/inbox.lineup.json"
local COMPATIBILITY_PATH = "/COMPATIBILITY.json"
local CONTENT_ALIASES_PATH = "/settings/soturineChaosRandomizer/contentAliases.json"
local MIGRATION_REPORT_PATH = "/settings/soturineChaosRandomizer/migration-report.json"
local MIGRATION_REPORT_BACKUP_PATH = "/settings/soturineChaosRandomizer/migration-report.last-known-good.json"
local REGISTRY_CACHE_PATH = "/settings/soturineChaosRandomizer/cache/catalog-v1.json"

local jbeamIO
local entropySequence = 0
local entropySession = tostring({}):gsub("table: ", "")
local okJbeam, loadedJbeam = pcall(require, "jbeam/io")
if okJbeam then jbeamIO = loadedJbeam end

local function errorValue(code, message, context)
  return {
    code = code,
    message = message,
    context = context or {},
  }
end

local function safeCall(name, callback)
  local ok, value, extra = pcall(callback)
  if not ok then
    return false, errorValue("api_failure", "BeamNG API call failed: " .. name, {detail = tostring(value)})
  end
  return true, value, extra
end

local function callContract(name, failureCode, contract, callback)
  local ok, value, extra = pcall(callback)
  if not ok then
    return false, errorValue(failureCode, "BeamNG API call failed: " .. name, {
      detail = tostring(value),
      thrown = true,
      contract = contract,
    })
  end
  if value == false then
    return false, errorValue(failureCode, "BeamNG rejected the write: " .. name, {
      result = false,
      contract = contract,
    })
  end
  if contract == "object_required" and value == nil then
    return false, errorValue(failureCode, "BeamNG did not return the required vehicle object: " .. name, {
      result = "nil",
      contract = contract,
    })
  end
  return true, {
    value = value,
    extra = extra,
    confirmationRequired = contract == "nil_then_event",
    contract = contract,
  }
end

local function getCapabilities()
  local hasVehicleDataById = type(core_vehicle_manager) == "table"
    and type(core_vehicle_manager.getVehicleData) == "function"
  local hasPlayerVehicleData = type(core_vehicle_manager) == "table"
    and type(core_vehicle_manager.getPlayerVehicleData) == "function"
  local vehicleManager = hasVehicleDataById or hasPlayerVehicleData
  local configRead = type(core_vehicle_partmgmt) == "table"
    and type(core_vehicle_partmgmt.getConfig) == "function"
  local hierarchicalRead = type(jbeamIO) == "table"
    and type(jbeamIO.getPart) == "function"
    and type(jbeamIO.getAvailableParts) == "function"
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

local function getCurrentVehicleId()
  if type(be) ~= "table" and type(be) ~= "userdata" then
    return false, errorValue("unsupported_api", "The BeamNG vehicle interface is unavailable")
  end
  return safeCall("be:getPlayerVehicleID", function()
    local vehicleId = be:getPlayerVehicleID(0)
    if type(vehicleId) ~= "number" or vehicleId < 0 then return nil end
    return vehicleId
  end)
end

-- BeamNG 0.40 local split-screen: players come from core_multiseat (absent or
-- {0} in single player). Human presence in a vehicle is a driver binding
-- (be:getPlayerVehicleID) or a seat presence from gameplay_seatOccupants.
-- Returns "occupied", "free" or "unknown", plus the occupying player indices.
local function humanOccupancy(vehicleId)
  if type(vehicleId) ~= "number" then return "unknown", {} end
  if type(be) ~= "table" and type(be) ~= "userdata" then return "unknown", {} end
  local players = {0}
  local multiseat = rawget(_G, "core_multiseat")
  if type(multiseat) == "table" and type(multiseat.getPlayers) == "function" then
    local ok, value = pcall(multiseat.getPlayers)
    if not ok or type(value) ~= "table" then return "unknown", {} end
    if #value > 0 then players = value end
  end
  local occupants, seen = {}, {}
  for _, player in ipairs(players) do
    local ok, id = pcall(function() return be:getPlayerVehicleID(player) end)
    if not ok then return "unknown", occupants end
    if id == vehicleId and not seen[player] then
      seen[player] = true
      occupants[#occupants + 1] = player
    end
  end
  local seats = rawget(_G, "gameplay_seatOccupants")
  if type(seats) == "table" and type(seats.getVehiclePresences) == "function" then
    local ok, presences = pcall(seats.getVehiclePresences, vehicleId)
    if not ok or type(presences) ~= "table" then return "unknown", occupants end
    for _, presence in ipairs(presences) do
      local player = type(presence) == "table" and tonumber(presence.player)
      if player and not seen[player] then
        seen[player] = true
        occupants[#occupants + 1] = player
      end
    end
  end
  table.sort(occupants)
  return #occupants > 0 and "occupied" or "free", occupants
end

-- The walking player is a "unicycle" vehicle; it is never a mutation target.
local function isPlayerCharacter(vehicleId)
  if type(getObjectByID) ~= "function" or type(vehicleId) ~= "number" then return false end
  local ok, model = pcall(function()
    local vehicle = getObjectByID(vehicleId)
    return vehicle and vehicle:getJBeamFilename()
  end)
  return ok and model == "unicycle"
end

-- BeamNG 0.40 routes the implicit part-manager API (getConfig,
-- setPartsTreeConfig, setConfigVars, setConfigPaints) to
-- core_vehicle_configTarget while a split-screen participant configures a
-- vehicle. Implicit calls are safe only while no target is set or the target
-- is the operation's own vehicle.
local function foreignConfigTarget(vehicleId)
  local configTarget = rawget(_G, "core_vehicle_configTarget")
  if type(configTarget) ~= "table" or type(configTarget.getTargetVehicleId) ~= "function" then return nil end
  local ok, targetId = pcall(configTarget.getTargetVehicleId)
  targetId = ok and tonumber(targetId) or nil
  if targetId ~= nil and targetId ~= vehicleId then return targetId end
  return nil
end

local function targetError(expectedVehicleId, currentVehicleId, source)
  return errorValue("target_id_changed", "The active player vehicle no longer matches the operation target", {
    expectedVehicleId = expectedVehicleId,
    currentVehicleId = currentVehicleId,
    source = source,
  })
end

local function resolveTargetVehicleId(expectedVehicleId, source, allowBackgroundTarget)
  if allowBackgroundTarget == true and type(expectedVehicleId) == "number" then
    if type(getObjectByID) == "function" then
      local resolved, vehicle = pcall(getObjectByID, expectedVehicleId)
      if not resolved or vehicle == nil then
        return false, errorValue("target_vehicle_missing", "The ID-bound background vehicle no longer exists", {
          expectedVehicleId = expectedVehicleId,
          source = source,
        })
      end
    end
    return true, expectedVehicleId
  end
  local okId, currentVehicleId = getCurrentVehicleId()
  if not okId then return false, currentVehicleId end
  if type(expectedVehicleId) == "number" and currentVehicleId ~= expectedVehicleId then
    return false, targetError(expectedVehicleId, currentVehicleId, source)
  end
  return true, expectedVehicleId or currentVehicleId
end

local function getCurrentVehicleObject(expectedVehicleId, allowBackgroundTarget)
  local okTarget, vehicleId = resolveTargetVehicleId(
    expectedVehicleId, "vehicle_object", allowBackgroundTarget
  )
  if not okTarget then return false, vehicleId end
  if type(vehicleId) ~= "number" then
    return false, errorValue("no_active_vehicle", "No active player vehicle was found")
  end
  if type(getObjectByID) == "function" then
    local ok, vehicle = safeCall("getObjectByID", function() return getObjectByID(vehicleId) end)
    if not ok then return false, vehicle end
    if vehicle ~= nil then return true, vehicle end
  end
  if allowBackgroundTarget == true or type(getPlayerVehicle) ~= "function" then
    return false, errorValue("unsupported_api", "The active vehicle function is unavailable")
  end
  return safeCall("getPlayerVehicle", function() return getPlayerVehicle(0) end)
end

local function getCurrentVehicleData(expectedVehicleId, allowBackgroundTarget)
  local hasById = type(core_vehicle_manager) == "table"
    and type(core_vehicle_manager.getVehicleData) == "function"
  local hasPlayer = type(core_vehicle_manager) == "table"
    and type(core_vehicle_manager.getPlayerVehicleData) == "function"
  if not hasById and not hasPlayer then
    return false, errorValue("unsupported_api", "The current vehicle manager is unavailable", {
      capabilityState = "unsupported",
      hasById = false,
      hasPlayer = false,
    })
  end
  local okTarget, vehicleId = resolveTargetVehicleId(
    expectedVehicleId, "vehicle_data", allowBackgroundTarget
  )
  if not okTarget then return false, vehicleId end
  local idSpecific = type(vehicleId) == "number" and hasById
  if not idSpecific and not hasPlayer then
    return false, errorValue("temporarily_unreadable", "No player vehicle ID is available for the ID-specific vehicle manager", {
      capabilityState = "temporarily_unreadable",
      expectedVehicleId = expectedVehicleId,
      hasById = hasById,
      hasPlayer = hasPlayer,
    })
  end
  local callName = idSpecific and "core_vehicle_manager.getVehicleData"
    or "core_vehicle_manager.getPlayerVehicleData"
  local ok, data = safeCall(callName, function()
    if idSpecific then return core_vehicle_manager.getVehicleData(vehicleId) end
    return core_vehicle_manager.getPlayerVehicleData()
  end)
  if not ok then return false, data end
  if type(data) ~= "table" then
    return false, errorValue("temporarily_unreadable", "The target vehicle data is not readable yet", {
      capabilityState = "temporarily_unreadable",
      expectedVehicleId = vehicleId,
      source = callName,
    })
  end
  if allowBackgroundTarget ~= true then
    local okFinal, finalVehicleId = getCurrentVehicleId()
    if not okFinal then return false, finalVehicleId end
    if finalVehicleId ~= vehicleId then
      return false, targetError(vehicleId, finalVehicleId, "vehicle_data_readback")
    end
  end
  return true, data
end

local function getCurrentModelKey(expectedVehicleId, allowBackgroundTarget)
  local ok, vehicle = getCurrentVehicleObject(expectedVehicleId, allowBackgroundTarget)
  if not ok then return false, vehicle end
  if not vehicle then return false, errorValue("no_active_vehicle", "No active player vehicle was found") end
  local success, model = safeCall("vehicle model key", function()
    if type(vehicle.getJBeamFilename) == "function" then return vehicle:getJBeamFilename() end
    return vehicle.JBeam
  end)
  if not success then return false, model end
  if type(model) ~= "string" or model == "" then
    return false, errorValue("invalid_vehicle_data", "The active vehicle has no model key")
  end
  return true, model
end

local function getCurrentConfig(expectedVehicleId, allowBackgroundTarget)
  if type(expectedVehicleId) == "number" then
    local okData, data = getCurrentVehicleData(expectedVehicleId, allowBackgroundTarget)
    if not okData then return false, data end
    if type(data.config) ~= "table" then
      return false, errorValue("tree_unavailable", "The target configuration is not readable yet", {
        expectedVehicleId = expectedVehicleId,
      })
    end
    return true, util.deepCopy(data.config)
  end
  if type(core_vehicle_partmgmt) ~= "table" or type(core_vehicle_partmgmt.getConfig) ~= "function" then
    return false, errorValue("unsupported_api", "The current configuration API is unavailable")
  end
  local okPlayer, playerVehicleId = getCurrentVehicleId()
  local foreignTarget = foreignConfigTarget(okPlayer and playerVehicleId or nil)
  if foreignTarget then
    return false, errorValue("config_target_foreign", "Another player's vehicle is open in the configuration menu", {
      configTargetVehicleId = foreignTarget,
    })
  end
  local ok, config = safeCall("core_vehicle_partmgmt.getConfig", function()
    return core_vehicle_partmgmt.getConfig()
  end)
  if not ok then return false, config end
  if type(config) ~= "table" then return false, errorValue("no_active_vehicle", "No active vehicle configuration was found") end
  return true, util.deepCopy(config)
end

local function captureCurrentState(operationType, seed, expectedVehicleId, allowBackgroundTarget)
  local okTarget, vehicleId = resolveTargetVehicleId(
    expectedVehicleId, "capture_current_state", allowBackgroundTarget
  )
  if not okTarget then return false, vehicleId end
  if vehicleId == nil then return false, errorValue("no_active_vehicle", "No active player vehicle was found") end
  local okModel, modelKey = getCurrentModelKey(vehicleId, allowBackgroundTarget)
  if not okModel then return false, modelKey end
  local okConfig, config = getCurrentConfig(vehicleId, allowBackgroundTarget)
  if not okConfig then return false, config end
  if allowBackgroundTarget ~= true then
    local okFinal, finalVehicleId = getCurrentVehicleId()
    if not okFinal then return false, finalVehicleId end
    if finalVehicleId ~= vehicleId then return false, targetError(vehicleId, finalVehicleId, "capture_readback") end
  end
  return true, {
    modelKey = modelKey,
    selectedConfiguration = configVerification.physicalPath(config.partConfigFilename),
    config = util.deepCopy(config),
    partsTree = util.deepCopy(config.partsTree or {}),
    tuning = util.deepCopy(config.vars or {}),
    paints = util.deepCopy(config.paints or {}),
    seed = seed,
    vehicleId = vehicleId,
    coherentTargetRead = true,
    timestamp = os.time(),
    operationType = operationType,
  }
end

local function enrichRegistryConfigs(configs)
  configs = util.deepCopy(type(configs) == "table" and configs or {})
  local modManager = type(core_modmanager) == "table" and core_modmanager
    or type(extensions) == "table" and extensions.core_modmanager
  if type(modManager) == "table" and type(modManager.getModFromPath) == "function" then
    for _, config in pairs(configs) do
      local label = type(config) == "table" and util.normalizeText(config.Source or config.source) or ""
      local hasExplicitSource = type(config) == "table" and (
        config.userSaved == true or config.player == true or config.modID ~= nil or config.modId ~= nil
        or label == "custom" or label == "mod" or label == "beamng - official" or label == "official"
      )
      if type(config) == "table" and type(config.pcFilename) == "string" and not hasExplicitSource then
        local owned, mod = pcall(modManager.getModFromPath, config.pcFilename)
        if owned and type(mod) == "table" then
          config.pathOwnership = {
            kind = "mod", modID = mod.modID, modName = mod.modname,
            sourceLabel = mod.modData and mod.modData.title or mod.modname,
            strategy = "core_modmanager.getModFromPath",
          }
        end
      end
    end
  end
  return configs
end

local function readRegistrySnapshot()
  if type(core_vehicles) ~= "table" or type(core_vehicles.getModelList) ~= "function" or type(core_vehicles.getConfigList) ~= "function" then
    return true, {
      modelsReady = false, configsReady = false, models = {}, configs = {},
      modelCount = 0, configCount = 0, issues = {"registry_api_unavailable"},
    }
  end
  local snapshot = {models = {}, configs = {}, issues = {}}
  local okModels, modelResult = pcall(core_vehicles.getModelList, true)
  if okModels and type(modelResult) == "table" and type(modelResult.models) == "table" then
    snapshot.models = util.deepCopy(modelResult.models)
    snapshot.modelsReady = next(snapshot.models) ~= nil
  else
    snapshot.modelsReady = false
    snapshot.issues[#snapshot.issues + 1] = okModels and "models_unexpected_shape" or "models_api_failure"
  end
  local okConfigs, configResult = pcall(core_vehicles.getConfigList, true)
  if okConfigs and type(configResult) == "table" and type(configResult.configs) == "table" then
    snapshot.configs = enrichRegistryConfigs(configResult.configs)
    snapshot.configsReady = next(snapshot.configs) ~= nil
  else
    snapshot.configsReady = false
    snapshot.issues[#snapshot.issues + 1] = okConfigs and "configs_unexpected_shape" or "configs_api_failure"
  end
  for _ in pairs(snapshot.models) do snapshot.modelCount = (snapshot.modelCount or 0) + 1 end
  for _ in pairs(snapshot.configs) do snapshot.configCount = (snapshot.configCount or 0) + 1 end
  snapshot.modelCount = snapshot.modelCount or 0
  snapshot.configCount = snapshot.configCount or 0
  return true, snapshot
end

local function getRegistryData()
  local ok, snapshot = readRegistrySnapshot()
  if not ok then return false, snapshot end
  if snapshot.modelsReady ~= true or snapshot.configsReady ~= true then
    return false, errorValue("registry_not_ready", "The BeamNG vehicle registry is not fully ready", {
      issues = snapshot.issues, models = snapshot.modelCount, configurations = snapshot.configCount,
    })
  end
  return true, {models = snapshot.models, configs = snapshot.configs}
end

local function vehicleObjectId(vehicle)
  if type(vehicle) ~= "table" and type(vehicle) ~= "userdata" then return nil end
  for _, methodName in ipairs({"getID", "getId"}) do
    local readable, method = pcall(function() return vehicle[methodName] end)
    if readable and type(method) == "function" then
      local ok, value = pcall(method, vehicle)
      if ok and type(value) == "number" and value >= 0 then return value, methodName .. "()" end
    end
  end
  local readable, value = pcall(function() return vehicle.id or vehicle.ID end)
  if not readable then return nil end
  if type(value) == "number" and value >= 0 then return value, "id_field" end
  return nil
end

local function worldVehicleIds()
  local ids = {}
  vehicleIterator.collectIds(ids, {deterministic = true})
  return ids
end

local function enterVehicle(vehicleId)
  if type(vehicleId) ~= "number" or type(getObjectByID) ~= "function"
    or type(be) ~= "userdata" and type(be) ~= "table"
  then return false, errorValue("vehicle_focus_unavailable", "The requested vehicle cannot become the temporary player target") end
  local okObject, vehicle = pcall(getObjectByID, vehicleId)
  if not okObject or vehicle == nil then
    return false, errorValue("vehicle_focus_target_missing", "The requested temporary player target no longer exists", {vehicleId = vehicleId})
  end
  local ok = pcall(function() be:enterVehicle(0, vehicle) end)
  if not ok then return false, errorValue("vehicle_focus_failed", "BeamNG rejected the temporary player target", {vehicleId = vehicleId}) end
  return true, vehicleId
end

local function requestFluidEvidence(vehicleId, requestId, ownership)
  if type(vehicleId) ~= "number" or type(requestId) ~= "string" or requestId == ""
    or type(getObjectByID) ~= "function"
  then return false, errorValue("fluid_probe_request_invalid", "Engine-fluid evidence request is invalid") end
  local okObject, vehicle = pcall(getObjectByID, vehicleId)
  if not okObject or vehicle == nil then
    return false, errorValue("fluid_probe_vehicle_missing", "Engine-fluid target no longer exists", {vehicleId = vehicleId})
  end
  ownership = type(ownership) == "table" and ownership or {}
  local command = string.format(
    "extensions.load(%q); if extensions.soturineChaosRandomizerFluidProbe then extensions.soturineChaosRandomizerFluidProbe.collect(%q,%q,%q,%q) end",
    "soturineChaosRandomizerFluidProbe", requestId,
    tostring(ownership.operationId or ""), tostring(ownership.operationGeneration or ""),
    tostring(ownership.targetGeneration or "")
  )
  local okQueue = pcall(function() vehicle:queueLuaCommand(command) end)
  if not okQueue then
    return false, errorValue("fluid_probe_queue_failed", "Engine-fluid evidence could not be requested", {vehicleId = vehicleId})
  end
  return true, {vehicleId = vehicleId, requestId = requestId, source = "vehicle_lua_probe"}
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
      if normalized:find("multiplayer", 1, true) or normalized:find("beammp", 1, true) or normalized:find("kissmp", 1, true) then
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

-- After every spawn or respawn the engine seats player 0 in the vehicle unless
-- it carries autoEnterVehicle "false", and then clears the field. Background
-- vehicles must opt out before each one. Returns false when the opt-out could
-- not be set; the Race focus guard then remains the only protection.
local function keepPlayersSeated(vehicle)
  local ok = pcall(function() vehicle:setDynDataFieldbyName("autoEnterVehicle", 0, "false") end)
  return ok
end

-- background: a vehicle the player must not be moved into (Race opponents).
local function replaceVehicle(modelKey, config, targetVehicleId, spawnPlacement, background)
  local canReplace = type(core_vehicles) == "table" and type(core_vehicles.replaceVehicle) == "function"
  local canSpawn = type(core_vehicles) == "table" and type(core_vehicles.spawnNewVehicle) == "function"
  if not canReplace and not canSpawn then
    return false, errorValue("unsupported_api", "Vehicle replacement is unavailable")
  end
  if type(modelKey) ~= "string" or modelKey == "" then
    return false, errorValue("invalid_model", "A valid vehicle model is required")
  end
  local spawnTransaction = spawnOutcome.begin({
    requestedModel = modelKey, requestedConfig = config, requestedPlacement = spawnPlacement,
    sourceVehicleId = targetVehicleId, worldVehicleIdsBefore = worldVehicleIds(),
  })
  local targetVehicle
  if targetVehicleId ~= nil then
    if type(targetVehicleId) ~= "number" or type(getObjectByID) ~= "function" then
      return false, errorValue("vehicle_replace_target_unavailable", "The exact replacement target is unavailable", {
        targetVehicleId = targetVehicleId,
      })
    end
    local resolved, value = pcall(getObjectByID, targetVehicleId)
    if not resolved or value == nil then
      return false, errorValue("vehicle_replace_target_unavailable", "The exact replacement target no longer exists", {
        targetVehicleId = targetVehicleId,
      })
    end
    targetVehicle = value
  end
  local operationName = targetVehicle == nil and canSpawn and "core_vehicles.spawnNewVehicle" or "core_vehicles.replaceVehicle"
  local ok, result = callContract(operationName, "vehicle_replace_rejected", "object_required", function()
    local options = {config = util.deepCopy(config)}
    if background == true then options.autoEnterVehicle = false end
    if targetVehicle == nil and canSpawn then
      if type(spawnPlacement) == "table" and type(spawnPlacement.position) == "table"
        and type(vec3) == "function"
      then
        options.pos = vec3(
          tonumber(spawnPlacement.position.x) or 0,
          tonumber(spawnPlacement.position.y) or 0,
          tonumber(spawnPlacement.position.z) or 0
        )
        if type(quatFromDir) == "function" and type(spawnPlacement.forward) == "table" then
          local worked, rotation = pcall(
            quatFromDir,
            vec3(tonumber(spawnPlacement.forward.x) or 0, tonumber(spawnPlacement.forward.y) or 1, tonumber(spawnPlacement.forward.z) or 0),
            vec3(0, 0, 1)
          )
          if worked then options.rot = rotation end
        end
      end
      return core_vehicles.spawnNewVehicle(modelKey, options)
    end
    return core_vehicles.replaceVehicle(modelKey, options, targetVehicle)
  end)
  if not ok then
    local rejectedResult = nil
    if result.context and result.context.result == false then rejectedResult = false end
    spawnOutcome.finish(spawnTransaction, {
      thrown = result.context and result.context.thrown,
      apiResult = rejectedResult,
      worldVehicleIdsAfter = worldVehicleIds(),
    })
    result.context = result.context or {}
    result.context.spawnOutcomeReason = spawnTransaction.reason
    result.context.spawnTransaction = spawnTransaction
    return false, result
  end
  local vehicleId, strategy = vehicleObjectId(result.value)
  spawnOutcome.finish(spawnTransaction, {
    apiResult = result.value, returnedObjectEvidence = result.value ~= nil,
    returnedVehicleId = vehicleId, worldVehicleIdsAfter = worldVehicleIds(),
  })
  result.spawnTransaction = spawnTransaction
  if vehicleId == nil then
    -- A replacement return value is only candidate evidence. Some BeamNG
    -- builds expose the final player object after this call without exposing a
    -- usable ID on the immediate return value; player-0 discovery performs the
    -- authoritative correlation in the lifecycle tracker.
    result.vehicleId = nil
    result.correlationStrategy = "returned_vehicle_object.no_usable_id"
    result.requestedTargetVehicleId = targetVehicleId
    return true, result
  end
  result.vehicleId = vehicleId
  result.correlationStrategy = (targetVehicle == nil and canSpawn and "spawned_vehicle_object." or "returned_vehicle_object.") .. strategy
  result.requestedTargetVehicleId = targetVehicleId
  return true, result
end

local function ensureWriteTarget(expectedVehicleId, source, allowBackgroundTarget)
  if type(expectedVehicleId) ~= "number" then return true end
  local okTarget, value = resolveTargetVehicleId(expectedVehicleId, source, allowBackgroundTarget)
  if not okTarget then return false, value end
  return true
end

-- Background (Race) writes are always bound by ID. Player writes keep the
-- implicit part-manager API, which fires the game's own config hooks, unless a
-- foreign BeamNG 0.40 config target would redirect them to another vehicle.
-- Returns ok, vehicle (nil = use the implicit API).
local function idBoundWriteVehicle(expectedVehicleId, allowBackgroundTarget, action)
  if allowBackgroundTarget ~= true then
    local vehicleId = expectedVehicleId
    if type(vehicleId) ~= "number" then
      local okId, currentId = getCurrentVehicleId()
      vehicleId = okId and currentId or nil
    end
    if not foreignConfigTarget(vehicleId) then return true, nil end
  end
  if type(core_vehicle_partmgmt.setConfigOfVehicle) ~= "function" then
    return false, errorValue(allowBackgroundTarget == true and "background_write_unsupported" or "config_target_foreign",
      "This BeamNG build cannot " .. action .. " a vehicle by ID")
  end
  return getCurrentVehicleObject(expectedVehicleId, allowBackgroundTarget)
end

local function applyPartsTree(tree, expectedVehicleId, allowBackgroundTarget)
  if type(core_vehicle_partmgmt) ~= "table" or type(core_vehicle_partmgmt.setPartsTreeConfig) ~= "function" then
    return false, errorValue("unsupported_api", "Hierarchical part configuration is unavailable")
  end
  if type(tree) ~= "table" then return false, errorValue("invalid_parts_tree", "A valid parts tree is required") end
  local targetOk, targetFailure = ensureWriteTarget(
    expectedVehicleId, "parts_write", allowBackgroundTarget
  )
  if not targetOk then return false, targetFailure end
  local resolved, targetVehicle = idBoundWriteVehicle(expectedVehicleId, allowBackgroundTarget, "mutate")
  if not resolved then return false, targetVehicle end
  local operationName = targetVehicle and "core_vehicle_partmgmt.setConfigOfVehicle.partsTree"
    or "core_vehicle_partmgmt.setPartsTreeConfig"
  local ok, result = callContract(operationName, "parts_apply_rejected", "nil_then_event", function()
    if targetVehicle then
      if allowBackgroundTarget == true then keepPlayersSeated(targetVehicle) end
      return core_vehicle_partmgmt.setConfigOfVehicle(
        targetVehicle, {partsTree = util.deepCopy(tree)}, true
      )
    end
    return core_vehicle_partmgmt.setPartsTreeConfig(util.deepCopy(tree), true)
  end)
  if not ok then return false, result end
  return true, result
end

local function applyTuning(values, expectedVehicleId, allowBackgroundTarget)
  if type(core_vehicle_partmgmt) ~= "table" or type(core_vehicle_partmgmt.setConfigVars) ~= "function" then
    return false, errorValue("unsupported_api", "Tuning application is unavailable")
  end
  local targetOk, targetFailure = ensureWriteTarget(
    expectedVehicleId, "tuning_write", allowBackgroundTarget
  )
  if not targetOk then return false, targetFailure end
  local resolved, targetVehicle = idBoundWriteVehicle(expectedVehicleId, allowBackgroundTarget, "tune")
  if not resolved then return false, targetVehicle end
  local operationName = targetVehicle and "core_vehicle_partmgmt.setConfigOfVehicle.vars"
    or "core_vehicle_partmgmt.setConfigVars"
  local ok, result = callContract(operationName, "tuning_apply_rejected", "nil_then_event", function()
    if targetVehicle then
      if allowBackgroundTarget == true then keepPlayersSeated(targetVehicle) end
      return core_vehicle_partmgmt.setConfigOfVehicle(
        targetVehicle, {vars = util.deepCopy(values or {})}, true
      )
    end
    return core_vehicle_partmgmt.setConfigVars(util.deepCopy(values or {}), true)
  end)
  if not ok then return false, result end
  return true, result
end

local function applyPaints(paints, expectedVehicleId, allowBackgroundTarget)
  if type(core_vehicle_partmgmt) ~= "table" or type(core_vehicle_partmgmt.setConfigPaints) ~= "function" then
    return false, errorValue("unsupported_api", "Paint application is unavailable")
  end
  local expected, normalizationError = paintVerification.normalizePaints(paints or {})
  if not expected then
    return false, errorValue("paint_data_invalid", "Paint data could not be normalized", {reason = normalizationError})
  end
  local targetOk, targetFailure = ensureWriteTarget(
    expectedVehicleId, "paint_write", allowBackgroundTarget
  )
  if not targetOk then return false, targetFailure end
  local payload = util.deepCopy(paints or {})
  local resolved, targetVehicle = idBoundWriteVehicle(expectedVehicleId, allowBackgroundTarget, "paint")
  if not resolved then return false, targetVehicle end
  local operationName = targetVehicle and "core_vehicle_partmgmt.setConfigOfVehicle.paints"
    or "core_vehicle_partmgmt.setConfigPaints"
  local ok, result = callContract(operationName, "paint_apply_rejected", "nil_then_readback", function()
    if targetVehicle then
      return core_vehicle_partmgmt.setConfigOfVehicle(
        targetVehicle, {paints = payload}, false
      )
    end
    return core_vehicle_partmgmt.setConfigPaints(payload, false)
  end)
  if not ok then return false, result end
  local okConfig, config = getCurrentConfig(expectedVehicleId, allowBackgroundTarget)
  if not okConfig then
    result.confirmationRequired = true
    result.verified = false
    result.expected = expected
    result.readbackReason = "immediate_readback_unavailable"
    result.readbackError = config
    return true, result
  end
  local verified, reason = paintVerification.compare(expected, config.paints or {})
  if not verified then
    result.confirmationRequired = true
    result.verified = false
    result.expected = expected
    result.readbackReason = reason
    return true, result
  end
  result.confirmationRequired = false
  result.verified = true
  result.expected = expected
  result.readbackReason = reason
  return true, result
end

local function verifyPaints(expected, expectedVehicleId, allowBackgroundTarget)
  local okConfig, config = getCurrentConfig(expectedVehicleId, allowBackgroundTarget)
  if not okConfig then return false, "paint_readback_unavailable", config end
  local matches, reason = paintVerification.compare(expected or {}, config.paints or {})
  return matches, reason, util.deepCopy(config.paints or {})
end

local function flattenChosenParts(tree)
  local result = {}
  local function visit(node)
    for _, key in ipairs(util.sortedKeys(type(node) == "table" and node.children or {})) do
      local child = node.children[key]
      if type(child) == "table" then
        result[child.path or tostring(key)] = child.chosenPartName or ""
        visit(child)
      end
    end
  end
  visit(tree)
  return result
end

local function verificationCandidate(source, config)
  if type(config) ~= "table" then return nil end
  local partsAvailable = type(config.partsTree) == "table"
  return {
    source = source,
    configKey = config.partConfigFilename,
    configIdentity = {
      path = configVerification.normalizePath(config.partConfigFilename),
      key = configVerification.stableKey(config.partConfigFilename),
      signature = configVerification.signature(config),
    },
    parts = partsAvailable and flattenChosenParts(config.partsTree) or nil,
    partsAvailable = partsAvailable,
    tuning = util.deepCopy(config.vars or {}),
    paints = util.deepCopy(config.paints or {}),
    readStatus = partsAvailable and "ready" or "config_readable",
  }
end

local function getVerificationState(expectedVehicleId, allowBackgroundTarget)
  local okTarget, vehicleId = resolveTargetVehicleId(
    expectedVehicleId, "verification_start", allowBackgroundTarget
  )
  if not okTarget then return false, vehicleId end
  local okModel, modelKey = getCurrentModelKey(vehicleId, allowBackgroundTarget)
  if not okModel then return false, modelKey end

  -- BeamNG rebuilds the ID-specific manager bundle and the player part-manager
  -- view at different lifecycle moments. Observe both independently: neither
  -- cache is allowed to veto a coherent, already-applied state in the other.
  local candidates, readErrors = {}, {}
  if allowBackgroundTarget ~= true then
    local okPlayerConfig, playerConfig = getCurrentConfig(nil)
    if okPlayerConfig then
      candidates[#candidates + 1] = verificationCandidate("player_partmgmt", playerConfig)
    else
      readErrors.playerPartmgmt = util.deepCopy(playerConfig)
    end
  end
  local okManagerConfig, managerConfig = getCurrentConfig(vehicleId, allowBackgroundTarget)
  if okManagerConfig then
    candidates[#candidates + 1] = verificationCandidate("manager_by_id", managerConfig)
  else
    readErrors.managerById = util.deepCopy(managerConfig)
  end
  if allowBackgroundTarget ~= true then
    local okFinal, finalVehicleId = getCurrentVehicleId()
    if not okFinal then return false, finalVehicleId end
    if finalVehicleId ~= vehicleId then
      return false, targetError(vehicleId, finalVehicleId, "verification_readback")
    end
  end

  local primary = candidates[1] or {}
  local anyParts = false
  local anyTuning = false
  for _, candidate in ipairs(candidates) do
    if candidate.partsAvailable then anyParts = true; break end
  end
  for _, candidate in ipairs(candidates) do
    if type(candidate.tuning) == "table" then anyTuning = true; break end
  end
  local okVehicleData, vehicleData = getCurrentVehicleData(vehicleId, allowBackgroundTarget)
  local vdata = okVehicleData and type(vehicleData.vdata) == "table" and vehicleData.vdata or {}
  local powertrainEvidence = type(vdata.powertrain) == "table" and util.deepCopy(vdata.powertrain) or nil
  local energyStorages = type(vdata.energyStorage) == "table" and util.deepCopy(vdata.energyStorage) or nil
  if not okVehicleData then readErrors.vehicleDataById = util.deepCopy(vehicleData) end
  local observation = util.shallowMerge({}, primary)
  observation = util.shallowMerge(observation, {
    vehicleId = vehicleId,
    playerIndex = allowBackgroundTarget ~= true and 0 or nil,
    targetRole = allowBackgroundTarget == true and "background_owned" or "player_zero",
    modelKey = modelKey,
    configCandidates = candidates,
    readiness = {
      player = true,
      model = true,
      config = #candidates > 0,
      parts = anyParts,
      tuning = anyTuning,
      -- A successful ID-bound vehicle-data read is a coherent answer even
      -- when a particular vehicle legitimately exposes no such table.
      powertrain = okVehicleData,
      energyStorage = okVehicleData,
      replacementInProgress = false,
      newerReloadInProgress = false,
    },
    powertrainEvidence = powertrainEvidence,
    energyStorages = energyStorages,
    readErrors = readErrors,
    readStatus = anyParts and "ready" or (#candidates > 0 and "config_readable" or "identity_only"),
    coherentTargetRead = true,
  })
  return true, observation
end

local function getSlotDefinition(parentPart, slotId)
  local slots = type(parentPart) == "table" and (parentPart.slots2 or parentPart.slots) or nil
  if type(slots) ~= "table" then return nil end
  for _, definition in ipairs(slots) do
    if type(definition) == "table" and (definition.name or definition.type) == slotId then return definition end
  end
  return nil
end

local function getCurrentSlotSnapshot(expectedVehicleId, allowBackgroundTarget)
  if type(jbeamIO) ~= "table" or type(jbeamIO.getPart) ~= "function" then
    return false, errorValue("unsupported_api", "The current JBeam slot API is unavailable")
  end
  local okTarget, vehicleId = resolveTargetVehicleId(
    expectedVehicleId, "slot_snapshot", allowBackgroundTarget
  )
  if not okTarget then return false, vehicleId end
  local okData, vehicleData = getCurrentVehicleData(vehicleId, allowBackgroundTarget)
  if not okData then return false, vehicleData end
  local tree = vehicleData.config and vehicleData.config.partsTree
  if type(tree) ~= "table" then return false, errorValue("missing_parts_tree", "The active vehicle has no hierarchical parts tree") end
  local ok, snapshot = safeCall("hierarchical slot metadata", function()
    local ioCtx = vehicleData.ioCtx
    local availableParts = jbeamIO.getAvailableParts(ioCtx) or {}
    local metadataByPath = {}
    local candidateCache = {}

    local function candidateSource(partName, partInfo, partData)
      partInfo = type(partInfo) == "table" and partInfo or {}
      partData = type(partData) == "table" and partData or {}
      local modID = partInfo.modID or partData.modID
      local modName = partInfo.modName or partData.modName
      local sourceLabel = partInfo.Source or partInfo.source or partData.Source or partData.source
      local sourceKind = "unknown"
      if modID ~= nil or modName ~= nil then
        sourceKind = "mod"
        sourceLabel = sourceLabel or modName
      elseif util.normalizeText(sourceLabel) == "beamng - official" or util.normalizeText(sourceLabel) == "official" then
        sourceKind = "official"
      end
      local functional = validator.evidenceFromPart(partData)
      return {
        partName = partName,
        sourceKind = sourceKind,
        sourceLabel = sourceLabel or "Unknown",
        modID = modID,
        path = partInfo.filename or partInfo.sourceFile or partData.filename or partData.sourceFile,
        roles = functional.roles,
        evidence = functional.evidence,
        heuristic = functional.heuristic,
      }
    end

    local function metadataForCandidate(candidate)
      if candidateCache[candidate] then return candidateCache[candidate] end
      local candidatePart = jbeamIO.getPart(ioCtx, candidate) or {}
      candidateCache[candidate] = candidateSource(candidate, availableParts[candidate], candidatePart)
      return candidateCache[candidate]
    end

    local function visit(parentNode)
      if type(parentNode) ~= "table" then return end
      local parentPart = jbeamIO.getPart(ioCtx, parentNode.chosenPartName)
      for _, childKey in ipairs(util.sortedKeys(parentNode.children or {})) do
        local child = parentNode.children[childKey]
        if type(child) == "table" then
          local definition = getSlotDefinition(parentPart, child.id or childKey) or {}
          local allowTypes = {}
          if type(definition.allowTypes) == "table" then
            allowTypes = util.copyArray(definition.allowTypes)
          elseif type(definition.type) == "string" then
            allowTypes = {definition.type}
          end
          local candidateMetadata = {}
          for _, candidate in ipairs(child.suitablePartNames or {}) do
            if type(candidate) == "string" and candidate ~= "" then
              candidateMetadata[candidate] = metadataForCandidate(candidate)
            end
          end
          if child.chosenPartName and child.chosenPartName ~= "" and not candidateMetadata[child.chosenPartName] then
            candidateMetadata[child.chosenPartName] = metadataForCandidate(child.chosenPartName)
          end
          metadataByPath[child.path] = {
            coreSlot = definition.coreSlot == true,
            required = definition.coreSlot == true,
            declaredRequired = definition.required == true and definition.coreSlot ~= true,
            defaultPart = definition.default,
            description = definition.description,
            allowTypes = allowTypes,
            denyTypes = util.copyArray(definition.denyTypes or {}),
            parentPart = parentNode.chosenPartName,
            candidateMetadata = candidateMetadata,
          }
          visit(child)
        end
      end
    end
    visit(tree)
    local modelMetadata = {}
    if type(core_vehicles) == "table" and type(core_vehicles.getModel) == "function" then
      local modelRecord = core_vehicles.getModel(vehicleData.model or (vehicleData.vehicleObj and vehicleData.vehicleObj.JBeam))
      local model = type(modelRecord) == "table" and (modelRecord.model or modelRecord) or {}
      modelMetadata = {
        type = model.type or model.Type or model.Category or model.category,
        isAutomation = model.isAutomation,
        isTrailer = model.isTrailer,
        isProp = model.isProp,
      }
    end
    return {
      vehicleId = vehicleId,
      readStatus = "ready",
      coherentTargetRead = true,
      tree = util.deepCopy(tree),
      metadataByPath = metadataByPath,
      variables = util.deepCopy(vehicleData.vdata and vehicleData.vdata.variables or {}),
      currentTuning = util.deepCopy(vehicleData.config.vars or {}),
      paints = util.deepCopy(vehicleData.config.paints or {}),
      modelMetadata = modelMetadata,
      ioContextAvailable = ioCtx ~= nil,
    }
  end)
  if not ok then return false, snapshot end
  return true, snapshot
end

local function prepareConfigExpectation(configRecord)
  configRecord = type(configRecord) == "table" and configRecord or {}
  local pathValue = configRecord.physicalPathExact or configRecord.path or (configRecord.raw and configRecord.raw.pcFilename)
  local loadedConfig
  if type(pathValue) == "string" and type(jsonReadFile) == "function" then
    local ok, value = pcall(jsonReadFile, pathValue)
    if ok and type(value) == "table" then loadedConfig = value end
  end
  return configVerification.expectation(configRecord, loadedConfig)
end

local function getTuningSnapshot(expectedVehicleId, allowBackgroundTarget)
  local ok, data = getCurrentVehicleData(expectedVehicleId, allowBackgroundTarget)
  if not ok then return false, data end
  return true, {
    variables = util.deepCopy(data.vdata and data.vdata.variables or {}),
    values = util.deepCopy(data.config and data.config.vars or {}),
    energyStorages = util.deepCopy(data.vdata and data.vdata.energyStorage or {}),
  }
end

local function getPaints(expectedVehicleId, allowBackgroundTarget)
  local ok, config = getCurrentConfig(expectedVehicleId, allowBackgroundTarget)
  if not ok then return false, config end
  return true, util.deepCopy(config.paints or {})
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

local function transactionalStore(path, backupPath, value, previous, failureCode)
  if type(jsonReadFile) ~= "function" or type(jsonWriteFile) ~= "function" then
    return false, errorValue(failureCode, "Transactional JSON persistence is unavailable")
  end
  local ok, result = transactionalJSON.store({
    path = path, backupPath = backupPath, value = util.deepCopy(value), previous = util.deepCopy(previous),
    read = function(readPath)
      local worked, readValue = pcall(jsonReadFile, readPath)
      return worked, worked and readValue or nil
    end,
    write = function(writePath, writeValue)
      local worked, written = pcall(jsonWriteFile, writePath, util.deepCopy(writeValue), true, nil, true)
      return worked and written ~= false
    end,
  })
  if ok then return true, result end
  return false, errorValue(failureCode, "Transactional JSON write failed", result)
end

local function loadSettings()
  if type(jsonReadFile) ~= "function" then return false, errorValue("unsupported_api", "JSON settings are unavailable") end
  local ok, value, source = safeCall("jsonReadFile settings", function()
    local user = jsonReadFile(SETTINGS_PATH)
    if type(user) == "table" then return user, "user" end
    local backup = jsonReadFile(SETTINGS_BACKUP_PATH)
    if type(backup) == "table" then return backup, "last_known_good" end
    local defaults = jsonReadFile(DEFAULTS_PATH)
    return defaults, "defaults"
  end)
  if not ok then return false, value end
  if type(value) ~= "table" then return false, errorValue("invalid_settings", "Settings are missing or malformed") end
  return true, util.deepCopy(value), source
end

local function saveSettings(settings)
  return transactionalStore(SETTINGS_PATH, SETTINGS_BACKUP_PATH, settings, nil, "settings_write_failed")
end

local function loadDNALibrary()
  if type(jsonReadFile) ~= "function" then
    return false, errorValue("dna_storage_unavailable", "Vehicle DNA JSON storage is unavailable")
  end
  local ok, result = safeCall("jsonReadFile Vehicle DNA library", function()
    local primary = jsonReadFile(DNA_LIBRARY_PATH)
    if type(primary) == "table" then return {value = primary, source = "primary"} end
    local backup = jsonReadFile(DNA_BACKUP_PATH)
    if type(backup) == "table" then return {value = backup, source = "last_known_good"} end
    return {value = nil, source = "missing"}
  end)
  if not ok then return false, result end
  return true, util.deepCopy(result.value), result.source
end

local function loadDNALibraryBackup()
  if type(jsonReadFile) ~= "function" then
    return false, errorValue("dna_storage_unavailable", "Vehicle DNA JSON storage is unavailable")
  end
  local ok, result = safeCall("jsonReadFile Vehicle DNA last-known-good", function()
    return jsonReadFile(DNA_BACKUP_PATH)
  end)
  if not ok then return false, result end
  return true, type(result) == "table" and util.deepCopy(result) or nil
end

local function saveDNALibrary(library, lastKnownGood)
  if type(jsonReadFile) ~= "function" or type(jsonWriteFile) ~= "function" then
    return false, errorValue("dna_storage_unavailable", "Vehicle DNA JSON storage is unavailable")
  end
  if type(library) ~= "table" then return false, errorValue("dna_library_invalid", "Vehicle DNA library data is invalid") end
  local function write(path, value)
    local ok, result = pcall(jsonWriteFile, path, util.deepCopy(value), true, nil, true)
    return ok and result ~= false
  end
  local function read(path)
    local ok, result = pcall(jsonReadFile, path)
    return ok and result or nil
  end
  local function recover(cause)
    if type(lastKnownGood) ~= "table" or not write(DNA_LIBRARY_PATH, lastKnownGood) then
      return false, errorValue("dna_storage_recovery_failed", "Vehicle DNA storage failed and last-known-good could not be restored", {cause = cause})
    end
    local recovered = read(DNA_LIBRARY_PATH)
    if type(recovered) ~= "table" or not util.deepEqual(recovered, lastKnownGood, 1e-10) then
      return false, errorValue("dna_storage_recovery_failed", "Vehicle DNA last-known-good read-back failed", {cause = cause})
    end
    return false, errorValue("dna_storage_recovered", "Vehicle DNA write failed; last-known-good was restored", {
      cause = cause, recovered = true, revision = recovered.revision,
    })
  end
  if type(lastKnownGood) == "table" and not write(DNA_BACKUP_PATH, lastKnownGood) then
    local primary = read(DNA_LIBRARY_PATH)
    if type(primary) == "table" and util.deepEqual(primary, lastKnownGood, 1e-10) then
      return false, errorValue("dna_storage_recovered", "Vehicle DNA backup write failed; primary remained at last-known-good", {
        cause = "dna_storage_backup_write_failed", recovered = true, revision = primary.revision,
      })
    end
    return recover("dna_storage_backup_write_failed")
  end
  if not write(DNA_LIBRARY_PATH, library) then return recover("dna_storage_primary_write_failed") end
  local readback = read(DNA_LIBRARY_PATH)
  if type(readback) ~= "table" or not util.deepEqual(readback, library, 1e-10) then
    return recover("dna_storage_primary_readback_failed")
  end
  return true, {path = DNA_LIBRARY_PATH, backupPath = DNA_BACKUP_PATH, verified = true}
end

local function loadLineupLibrary()
  if type(jsonReadFile) ~= "function" then return false, errorValue("lineup_storage_unavailable", "Lineup JSON storage is unavailable") end
  local ok, value, source = safeCall("jsonReadFile lineup library", function()
    local primary = jsonReadFile(LINEUP_LIBRARY_PATH)
    if type(primary) == "table" then return primary, "primary" end
    local backup = jsonReadFile(LINEUP_BACKUP_PATH)
    if type(backup) == "table" then return backup, "last_known_good" end
    return nil, "missing"
  end)
  if not ok then return false, value end
  return true, type(value) == "table" and util.deepCopy(value) or nil, source
end

local function saveLineupLibrary(library)
  return transactionalStore(LINEUP_LIBRARY_PATH, LINEUP_BACKUP_PATH, library, nil, "lineup_write_failed")
end

local function writeMigrationReport(report)
  return transactionalStore(
    MIGRATION_REPORT_PATH, MIGRATION_REPORT_BACKUP_PATH, report, nil, "migration_report_write_failed"
  )
end

local function exportLineup(lineup)
  if type(jsonWriteFile) ~= "function" then return false, errorValue("lineup_export_unavailable", "Lineup export is unavailable") end
  local ok, value = safeCall("jsonWriteFile lineup export", function() return jsonWriteFile(LINEUP_EXPORT_PATH, util.deepCopy(lineup), true, nil, true) end)
  return ok and value ~= false, ok and {path = LINEUP_EXPORT_PATH} or value
end


local function importLineup()
  if type(jsonReadFile) ~= "function" then return false, errorValue("lineup_import_unavailable", "Lineup import is unavailable") end
  local ok, value = safeCall("jsonReadFile lineup inbox", function() return jsonReadFile(LINEUP_IMPORT_PATH) end)
  if not ok then return false, value end
  if type(value) ~= "table" then return false, errorValue("lineup_import_missing", "The fixed lineup inbox file was not found") end
  return true, util.deepCopy(value)
end

local function encodeJSON(value, pretty)
  local encoder = pretty and jsonEncodePretty or jsonEncode
  if type(encoder) ~= "function" then return false, errorValue("dna_export_unavailable", "JSON encoding is unavailable") end
  local ok, encoded = safeCall("Vehicle DNA JSON encode", function() return encoder(util.deepCopy(value)) end)
  if not ok then return false, encoded end
  if type(encoded) ~= "string" then return false, errorValue("dna_export_failed", "Vehicle DNA JSON encoding failed") end
  return true, encoded
end

local function decodeJSON(value)
  if type(jsonDecode) ~= "function" or type(value) ~= "string" then
    return false, errorValue("dna_import_unavailable", "JSON decoding is unavailable")
  end
  local ok, decoded = safeCall("Vehicle DNA JSON decode", function() return jsonDecode(value) end)
  if not ok then return false, decoded end
  if type(decoded) ~= "table" then return false, errorValue("dna_import_invalid", "Decoded JSON is not an object") end
  return true, decoded
end

local function sha256(value)
  if type(hashStringSHA256) ~= "function" or type(value) ~= "string" then
    return false, errorValue("checksum_unavailable", "SHA-256 is unavailable")
  end
  local ok, digest = safeCall("hashStringSHA256", function() return hashStringSHA256(value) end)
  if not ok then return false, digest end
  digest = tostring(digest or ""):lower()
  if not digest:match("^[0-9a-f]+$") or #digest ~= 64 then
    return false, errorValue("checksum_invalid", "BeamNG returned an invalid SHA-256 digest")
  end
  return true, digest
end

local function userRealPath(virtualPath, directory)
  if FS == nil or type(virtualPath) ~= "string" or virtualPath:find("..", 1, true)
    or not virtualPath:match("^/settings/soturineChaosRandomizer/vehicleDNA/")
  then return nil, errorValue("controlled_path_invalid", "The controlled Vehicle DNA path is invalid") end
  local ok, result = safeCall("FS:getUserPath", function()
    local root = FS:getUserPath()
    if type(root) ~= "string" or root == "" then return nil end
    if directory and type(FS.directoryCreate) == "function" then FS:directoryCreate(directory, true) end
    local separator = package.config and package.config:sub(1, 1) or "/"
    local relative = virtualPath:gsub("^/", ""):gsub("/", separator)
    if root:sub(-1) ~= "/" and root:sub(-1) ~= "\\" then root = root .. separator end
    return root .. relative
  end)
  if not ok or type(result) ~= "string" then return nil, result end
  return result
end

local function writeControlledBinary(virtualPath, directory, data)
  if type(io) ~= "table" or type(io.open) ~= "function" or type(data) ~= "string" then
    return false, errorValue("binary_write_unavailable", "Controlled binary writing is unavailable")
  end
  local realPath, pathError = userRealPath(virtualPath, directory)
  if not realPath then return false, pathError end
  local ok, result = safeCall("controlled binary write", function()
    local file = io.open(realPath, "wb")
    if not file then return false end
    local written = file:write(data)
    file:close()
    if not written then return false end
    local readback = io.open(realPath, "rb")
    if not readback then return false end
    local observed = readback:read("*all")
    readback:close()
    return observed == data
  end)
  if not ok or result ~= true then return false, errorValue("binary_write_failed", "Controlled binary write/read-back failed") end
  return true, {path = virtualPath, bytes = #data}
end

local function readControlledBinary(virtualPath, maximum)
  if type(io) ~= "table" or type(io.open) ~= "function" then
    return false, errorValue("binary_read_unavailable", "Controlled binary reading is unavailable")
  end
  local realPath, pathError = userRealPath(virtualPath)
  if not realPath then return false, pathError end
  local ok, result = safeCall("controlled binary read", function()
    local file = io.open(realPath, "rb")
    if not file then return nil end
    local value = file:read((maximum or 524288) + 1)
    file:close()
    return value
  end)
  if not ok then return false, result end
  if type(result) ~= "string" then return false, errorValue("controlled_file_missing", "The controlled file does not exist") end
  if #result > (maximum or 524288) then return false, errorValue("controlled_file_size_limit", "The controlled file exceeds its size limit") end
  return true, result
end

local function exportDNAPackage(data)
  return writeControlledBinary(DNA_PACKAGE_EXPORT_PATH, "/settings/soturineChaosRandomizer/vehicleDNA/share/", data)
end

local function importDNAPackage()
  return readControlledBinary(DNA_PACKAGE_INBOX_PATH, 524288)
end

local function thumbnailPath(id)
  local safe = tostring(id or ""):gsub("[^A-Za-z0-9_-]", "-"):sub(1, 96)
  if safe == "" then return nil end
  return DNA_THUMBNAIL_DIRECTORY .. safe .. ".png"
end

local function readDNAThumbnail(id)
  local virtualPath = thumbnailPath(id)
  if not virtualPath then return false, errorValue("thumbnail_path_invalid", "Thumbnail ID is invalid") end
  return readControlledBinary(virtualPath, 262144)
end

local function writeDNAThumbnail(id, data)
  local virtualPath = thumbnailPath(id)
  if not virtualPath or type(data) ~= "string" or #data > 262144 then
    return false, errorValue("thumbnail_write_invalid", "Thumbnail data is invalid")
  end
  return writeControlledBinary(virtualPath, DNA_THUMBNAIL_DIRECTORY, data)
end

local function captureDNAThumbnail(id, callback)
  local virtualPath = thumbnailPath(id)
  if not virtualPath or type(callback) ~= "function" or type(extensions) ~= "table" or type(extensions.load) ~= "function" then
    return false, errorValue("thumbnail_capture_unavailable", "Thumbnail capture is unavailable")
  end
  pcall(extensions.load, "render_renderViews")
  pcall(extensions.load, "util_screenshotCreator")
  if type(render_renderViews) ~= "table" or type(render_renderViews.takeScreenshot) ~= "function"
    or type(util_screenshotCreator) ~= "table" or type(util_screenshotCreator.frameVehicle) ~= "function"
    or type(vec3) ~= "function" or type(quatFromDir) ~= "function"
  then return false, errorValue("thumbnail_capture_unavailable", "The inspected screenshot chain is unavailable") end
  local okVehicle, vehicleId = getCurrentVehicleId()
  local vehicle = okVehicle and getObjectByID(vehicleId) or nil
  if not vehicle or type(vehicle.getSpawnWorldOOBB) ~= "function" then
    return false, errorValue("thumbnail_vehicle_unavailable", "No active vehicle is available for thumbnail capture")
  end
  local realPath, pathError = userRealPath(virtualPath, DNA_THUMBNAIL_DIRECTORY)
  if not realPath then return false, pathError end
  local ok, result = safeCall("bounded Vehicle DNA thumbnail capture", function()
    local box = vehicle:getSpawnWorldOOBB()
    local center = box:getCenter()
    local resolution, fov, nearPlane = vec3(500, 281, 0), 50, 0.1
    local position = util_screenshotCreator.frameVehicle(vehicle, fov, nearPlane, resolution.x / resolution.y)
    render_renderViews.takeScreenshot({
      pos = position,
      rot = quatFromDir(center - position),
      filename = realPath,
      renderViewName = "soturineVehicleDNAThumbnail",
      resolution = resolution,
      fov = fov,
      nearPlane = nearPlane,
      screenshotDelay = 0.5,
    }, function()
      local readOk, data = readControlledBinary(virtualPath, 262144)
      callback(readOk, readOk and {path = virtualPath, data = data, bytes = #data} or data)
    end)
    return true
  end)
  if not ok or result ~= true then return false, result end
  return true, {pending = true, path = virtualPath}
end

local function removeDNAThumbnail(id)
  local virtualPath = thumbnailPath(id)
  if not virtualPath or FS == nil or type(FS.removeFile) ~= "function" then
    return false, errorValue("thumbnail_delete_unavailable", "Thumbnail deletion is unavailable")
  end
  local ok, result = safeCall("FS:removeFile Vehicle DNA thumbnail", function()
    if type(FS.fileExists) == "function" and not FS:fileExists(virtualPath) then return true end
    local removed = FS:removeFile(virtualPath)
    return removed == 0 or removed == true
  end)
  if not ok or result ~= true then return false, errorValue("thumbnail_delete_failed", "Managed thumbnail could not be removed") end
  return true, {path = virtualPath}
end

local function exportDNAFile(entry)
  if type(jsonWriteFile) ~= "function" then return false, errorValue("dna_export_unavailable", "Vehicle DNA file export is unavailable") end
  local ok, result = safeCall("jsonWriteFile Vehicle DNA export", function()
    return jsonWriteFile(DNA_EXPORT_PATH, util.deepCopy(entry), true, nil, true)
  end)
  if not ok then return false, result end
  if result == false then return false, errorValue("dna_export_failed", "Vehicle DNA file export failed") end
  return true, {path = DNA_EXPORT_PATH}
end

local function logRecord(level, event, details)
  if type(log) ~= "function" then return end
  local detailText = ""
  if type(details) == "table" and next(details) ~= nil then
    if type(jsonEncode) == "function" then
      local ok, encoded = pcall(jsonEncode, details)
      detailText = ok and (" " .. tostring(encoded)) or ""
    else
      detailText = " " .. tostring(details)
    end
  end
  log(level or "D", LOG_TAG, tostring(event or "event") .. detailText)
end

local function clock()
  if type(os.clockhp) == "function" then return os.clockhp() end
  return os.clock()
end

local function getPauseState()
  if type(simTimeAuthority) ~= "table" or type(simTimeAuthority.getPause) ~= "function" then
    return false, errorValue("pause_state_unavailable", "BeamNG pause state is unavailable")
  end
  local ok, paused = safeCall("simTimeAuthority.getPause", function()
    return simTimeAuthority.getPause()
  end)
  if not ok then return false, paused end
  if type(paused) ~= "boolean" then
    return false, errorValue("pause_state_invalid", "BeamNG returned an invalid pause state")
  end
  return true, paused
end

local function getSimulationSpeed()
  if type(simTimeAuthority) ~= "table" or type(simTimeAuthority.getReal) ~= "function" then
    return false, errorValue("simulation_speed_unavailable", "BeamNG simulation speed is unavailable")
  end
  local ok, speed = safeCall("simTimeAuthority.getReal", function()
    return simTimeAuthority.getReal()
  end)
  if not ok then return false, speed end
  speed = tonumber(speed)
  if not speed then return false, errorValue("simulation_speed_invalid", "BeamNG returned an invalid simulation speed") end
  return true, speed
end

local function entropy()
  entropySequence = entropySequence + 1
  local vehicleId = -1
  local ok, id = getCurrentVehicleId()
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
  if type(jsonReadFile) ~= "function" then return false, errorValue(code, "JSON metadata is unavailable") end
  local ok, value = pcall(jsonReadFile, path)
  if not ok or type(value) ~= "table" then
    return false, errorValue(code, "JSON metadata is missing or malformed", {path = path, detail = not ok and tostring(value) or nil})
  end
  return true, util.deepCopy(value)
end

local function loadCompatibilityMetadata() return readMetadata(COMPATIBILITY_PATH, "compatibility_metadata_unavailable") end
local function loadContentAliases() return readMetadata(CONTENT_ALIASES_PATH, "content_aliases_unavailable") end

local function loadRegistryCache()
  if type(jsonReadFile) ~= "function" then return false, errorValue("registry_cache_read_unavailable", "Registry cache read is unavailable") end
  local ok, value = pcall(jsonReadFile, REGISTRY_CACHE_PATH)
  if not ok or type(value) ~= "table" then return false, errorValue("registry_cache_missing", "Registry cache is missing or malformed") end
  local encodedBytes = 0
  if type(jsonEncode) == "function" then
    local encodedOk, encoded = pcall(jsonEncode, value)
    if encodedOk and type(encoded) == "string" then encodedBytes = #encoded end
  end
  return true, util.deepCopy(value), encodedBytes
end

local function saveRegistryCache(value)
  if type(jsonWriteFile) ~= "function" or type(jsonReadFile) ~= "function" then
    return false, errorValue("registry_cache_write_unavailable", "Registry cache persistence is unavailable")
  end
  local ok, written = pcall(jsonWriteFile, REGISTRY_CACHE_PATH, util.deepCopy(value), true, nil, true)
  if not ok or written == false then return false, errorValue("registry_cache_write_failed", "Registry cache write failed") end
  local readOk, readback = pcall(jsonReadFile, REGISTRY_CACHE_PATH)
  if not readOk or type(readback) ~= "table" or not util.deepEqual(readback, value) then
    return false, errorValue("registry_cache_readback_failed", "Registry cache readback did not match")
  end
  return true, {path = REGISTRY_CACHE_PATH}
end

local function invalidateRegistryCache()
  if FS == nil or type(FS.removeFile) ~= "function" then return false, "registry_cache_delete_unavailable" end
  local ok, removed = pcall(function()
    if type(FS.fileExists) == "function" and not FS:fileExists(REGISTRY_CACHE_PATH) then return true end
    local value = FS:removeFile(REGISTRY_CACHE_PATH)
    return value == 0 or value == true
  end)
  return ok and removed == true, ok and "registry_cache_invalidated" or "registry_cache_delete_failed"
end

local function activeModsFingerprintSource()
  local values = {}
  if type(core_modmanager) == "table" and type(core_modmanager.getMods) == "function" then
    local ok, mods = pcall(core_modmanager.getMods)
    if ok and type(mods) == "table" then
      for key, mod in pairs(mods) do
        if type(mod) == "table" and mod.active ~= false and mod.enabled ~= false then
          values[#values + 1] = tostring(mod.modname or mod.name or key) .. "@" .. tostring(mod.version or "")
        end
      end
    end
  end
  table.sort(values)
  return #values > 0 and table.concat(values, "|") or "active_mods_unavailable"
end

M.errorValue = errorValue
M.getCapabilities = getCapabilities
M.getCurrentVehicleId = getCurrentVehicleId
M.humanOccupancy = humanOccupancy
M.isPlayerCharacter = isPlayerCharacter
M.getCurrentVehicleObject = getCurrentVehicleObject
M.getCurrentVehicleData = getCurrentVehicleData
M.getCurrentModelKey = getCurrentModelKey
M.getCurrentConfig = getCurrentConfig
M.captureCurrentState = captureCurrentState
M.getRegistryData = getRegistryData
M.readRegistrySnapshot = readRegistrySnapshot
M.worldVehicleIds = worldVehicleIds
M.enterVehicle = enterVehicle
M.requestFluidEvidence = requestFluidEvidence
M.detectKnownConflicts = detectKnownConflicts
M.replaceVehicle = replaceVehicle
M.applyPartsTree = applyPartsTree
M.applyTuning = applyTuning
M.applyPaints = applyPaints
M.verifyPaints = verifyPaints
M.prepareConfigExpectation = prepareConfigExpectation
M.getCurrentSlotSnapshot = getCurrentSlotSnapshot
M.getTuningSnapshot = getTuningSnapshot
M.getPaints = getPaints
M.emit = emit
M.notify = notify
M.loadSettings = loadSettings
M.saveSettings = saveSettings
M.loadDNALibrary = loadDNALibrary
M.loadDNALibraryBackup = loadDNALibraryBackup
M.saveDNALibrary = saveDNALibrary
M.loadLineupLibrary = loadLineupLibrary
M.saveLineupLibrary = saveLineupLibrary
M.writeMigrationReport = writeMigrationReport
M.exportLineup = exportLineup
M.importLineup = importLineup
M.encodeJSON = encodeJSON
M.decodeJSON = decodeJSON
M.sha256 = sha256
M.exportDNAFile = exportDNAFile
M.exportDNAPackage = exportDNAPackage
M.importDNAPackage = importDNAPackage
M.readDNAThumbnail = readDNAThumbnail
M.writeDNAThumbnail = writeDNAThumbnail
M.captureDNAThumbnail = captureDNAThumbnail
M.removeDNAThumbnail = removeDNAThumbnail
M.logRecord = logRecord
M.clock = clock
M.getPauseState = getPauseState
M.getSimulationSpeed = getSimulationSpeed
M.entropy = entropy
M.getGameVersion = getGameVersion
M.loadCompatibilityMetadata = loadCompatibilityMetadata
M.loadContentAliases = loadContentAliases
M.loadRegistryCache = loadRegistryCache
M.saveRegistryCache = saveRegistryCache
M.invalidateRegistryCache = invalidateRegistryCache
M.activeModsFingerprintSource = activeModsFingerprintSource
M.getVerificationState = getVerificationState
M.flattenChosenParts = flattenChosenParts
M.DNA_LIBRARY_PATH = DNA_LIBRARY_PATH
M.DNA_BACKUP_PATH = DNA_BACKUP_PATH
M.DNA_EXPORT_PATH = DNA_EXPORT_PATH
M.DNA_PACKAGE_EXPORT_PATH = DNA_PACKAGE_EXPORT_PATH
M.DNA_PACKAGE_INBOX_PATH = DNA_PACKAGE_INBOX_PATH
M.DNA_THUMBNAIL_DIRECTORY = DNA_THUMBNAIL_DIRECTORY
M.LINEUP_LIBRARY_PATH = LINEUP_LIBRARY_PATH
M.SETTINGS_BACKUP_PATH = SETTINGS_BACKUP_PATH
M.LINEUP_BACKUP_PATH = LINEUP_BACKUP_PATH
M.MIGRATION_REPORT_PATH = MIGRATION_REPORT_PATH
M.LINEUP_EXPORT_PATH = LINEUP_EXPORT_PATH
M.LINEUP_IMPORT_PATH = LINEUP_IMPORT_PATH
M.COMPATIBILITY_PATH = COMPATIBILITY_PATH
M.CONTENT_ALIASES_PATH = CONTENT_ALIASES_PATH
M.REGISTRY_CACHE_PATH = REGISTRY_CACHE_PATH

return M
