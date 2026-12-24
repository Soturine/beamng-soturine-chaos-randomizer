-- Reads vehicles: identity, who is seated, parts, tuning, paint and the state used for verification.

local configVerification = require("ge/extensions/soturineChaosRandomizer/configVerification")
local core = require("ge/extensions/soturineChaosRandomizer/host/core")
local paintVerification = require("ge/extensions/soturineChaosRandomizer/paintVerification")
local util = require("ge/extensions/soturineChaosRandomizer/util")
local validator = require("ge/extensions/soturineChaosRandomizer/validator")
local vehicleIterator = require("ge/extensions/soturineChaosRandomizer/vehicleIterator")

local M = {}

local function getCurrentVehicleId()
  if type(be) ~= "table" and type(be) ~= "userdata" then
    return false, core.errorValue("unsupported_api", "The BeamNG vehicle interface is unavailable")
  end
  return core.safeCall("be:getPlayerVehicleID", function()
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
  return core.errorValue("target_id_changed", "The active player vehicle no longer matches the operation target", {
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
        return false, core.errorValue("target_vehicle_missing", "The ID-bound background vehicle no longer exists", {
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
    return false, core.errorValue("no_active_vehicle", "No active player vehicle was found")
  end
  if type(getObjectByID) == "function" then
    local ok, vehicle = core.safeCall("getObjectByID", function() return getObjectByID(vehicleId) end)
    if not ok then return false, vehicle end
    if vehicle ~= nil then return true, vehicle end
  end
  if allowBackgroundTarget == true or type(getPlayerVehicle) ~= "function" then
    return false, core.errorValue("unsupported_api", "The active vehicle function is unavailable")
  end
  return core.safeCall("getPlayerVehicle", function() return getPlayerVehicle(0) end)
end

-- vdata.energyStorage only lists {type, name}. Capacity, energy type and the
-- starting level live in the section with the storage's own name, and BeamNG
-- merges both (lua/vehicle/energyStorage.lua) before creating the tank.
local function energyStorageRecords(vdata)
  vdata = type(vdata) == "table" and vdata or {}
  local records = {}
  for key, storage in pairs(type(vdata.energyStorage) == "table" and vdata.energyStorage or {}) do
    local record = util.deepCopy(storage)
    if type(record) == "table" and type(record.name) == "string" and type(vdata[record.name]) == "table" then
      record = util.shallowMerge(record, vdata[record.name])
      record.name = storage.name
    end
    records[key] = record
  end
  return records
end

local function getCurrentVehicleData(expectedVehicleId, allowBackgroundTarget)
  local hasById = type(core_vehicle_manager) == "table"
    and type(core_vehicle_manager.getVehicleData) == "function"
  local hasPlayer = type(core_vehicle_manager) == "table"
    and type(core_vehicle_manager.getPlayerVehicleData) == "function"
  if not hasById and not hasPlayer then
    return false, core.errorValue("unsupported_api", "The current vehicle manager is unavailable", {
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
    return false, core.errorValue("temporarily_unreadable", "No player vehicle ID is available for the ID-specific vehicle manager", {
      capabilityState = "temporarily_unreadable",
      expectedVehicleId = expectedVehicleId,
      hasById = hasById,
      hasPlayer = hasPlayer,
    })
  end
  local callName = idSpecific and "core_vehicle_manager.getVehicleData"
    or "core_vehicle_manager.getPlayerVehicleData"
  local ok, data = core.safeCall(callName, function()
    if idSpecific then return core_vehicle_manager.getVehicleData(vehicleId) end
    return core_vehicle_manager.getPlayerVehicleData()
  end)
  if not ok then return false, data end
  if type(data) ~= "table" then
    return false, core.errorValue("temporarily_unreadable", "The target vehicle data is not readable yet", {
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
  if not vehicle then return false, core.errorValue("no_active_vehicle", "No active player vehicle was found") end
  local success, model = core.safeCall("vehicle model key", function()
    if type(vehicle.getJBeamFilename) == "function" then return vehicle:getJBeamFilename() end
    return vehicle.JBeam
  end)
  if not success then return false, model end
  if type(model) ~= "string" or model == "" then
    return false, core.errorValue("invalid_vehicle_data", "The active vehicle has no model key")
  end
  return true, model
end

local function getCurrentConfig(expectedVehicleId, allowBackgroundTarget)
  if type(expectedVehicleId) == "number" then
    local okData, data = getCurrentVehicleData(expectedVehicleId, allowBackgroundTarget)
    if not okData then return false, data end
    if type(data.config) ~= "table" then
      return false, core.errorValue("tree_unavailable", "The target configuration is not readable yet", {
        expectedVehicleId = expectedVehicleId,
      })
    end
    return true, util.deepCopy(data.config)
  end
  if type(core_vehicle_partmgmt) ~= "table" or type(core_vehicle_partmgmt.getConfig) ~= "function" then
    return false, core.errorValue("unsupported_api", "The current configuration API is unavailable")
  end
  local okPlayer, playerVehicleId = getCurrentVehicleId()
  local foreignTarget = foreignConfigTarget(okPlayer and playerVehicleId or nil)
  if foreignTarget then
    return false, core.errorValue("config_target_foreign", "Another player's vehicle is open in the configuration menu", {
      configTargetVehicleId = foreignTarget,
    })
  end
  local ok, config = core.safeCall("core_vehicle_partmgmt.getConfig", function()
    return core_vehicle_partmgmt.getConfig()
  end)
  if not ok then return false, config end
  if type(config) ~= "table" then return false, core.errorValue("no_active_vehicle", "No active vehicle configuration was found") end
  return true, util.deepCopy(config)
end

local function captureCurrentState(operationType, seed, expectedVehicleId, allowBackgroundTarget)
  local okTarget, vehicleId = resolveTargetVehicleId(
    expectedVehicleId, "capture_current_state", allowBackgroundTarget
  )
  if not okTarget then return false, vehicleId end
  if vehicleId == nil then return false, core.errorValue("no_active_vehicle", "No active player vehicle was found") end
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
  local energyStorages = type(vdata.energyStorage) == "table" and energyStorageRecords(vdata) or nil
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

-- The game decodes a part again on every read, and one car can choose among
-- hundreds. What is read from a part is kept under the record the game holds for
-- it; that record is replaced when its file changes.
local readParts = setmetatable({}, {__mode = "k"})

local function getCurrentSlotSnapshot(expectedVehicleId, allowBackgroundTarget)
  if type(core.jbeamIO) ~= "table" or type(core.jbeamIO.getPart) ~= "function" then
    return false, core.errorValue("unsupported_api", "The current JBeam slot API is unavailable")
  end
  local okTarget, vehicleId = resolveTargetVehicleId(
    expectedVehicleId, "slot_snapshot", allowBackgroundTarget
  )
  if not okTarget then return false, vehicleId end
  local okData, vehicleData = getCurrentVehicleData(vehicleId, allowBackgroundTarget)
  if not okData then return false, vehicleData end
  local tree = vehicleData.config and vehicleData.config.partsTree
  if type(tree) ~= "table" then return false, core.errorValue("missing_parts_tree", "The active vehicle has no hierarchical parts tree") end
  local ok, snapshot = core.safeCall("hierarchical slot metadata", function()
    local ioCtx = vehicleData.ioCtx
    local availableParts = core.jbeamIO.getAvailableParts(ioCtx) or {}
    local metadataByPath = {}
    local unlisted = {}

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

    -- Everything already read from one part: `metadata` and `slots`.
    local function readPart(partName)
      local key = availableParts[partName]
      local cache = readParts
      if type(key) ~= "table" then key, cache = partName, unlisted end
      if not cache[key] then
        local part = core.jbeamIO.getPart(ioCtx, partName)
        cache[key] = {
          metadata = candidateSource(partName, availableParts[partName], part),
          slots = type(part) == "table" and {slots = part.slots, slots2 = part.slots2} or nil,
        }
      end
      return cache[key]
    end

    local function visit(parentNode)
      if type(parentNode) ~= "table" then return end
      local parentPart = parentNode.chosenPartName and readPart(parentNode.chosenPartName).slots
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
              candidateMetadata[candidate] = readPart(candidate).metadata
            end
          end
          if child.chosenPartName and child.chosenPartName ~= "" and not candidateMetadata[child.chosenPartName] then
            candidateMetadata[child.chosenPartName] = readPart(child.chosenPartName).metadata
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
    energyStorages = energyStorageRecords(data.vdata),
  }
end

local function getPaints(expectedVehicleId, allowBackgroundTarget)
  local ok, config = getCurrentConfig(expectedVehicleId, allowBackgroundTarget)
  if not ok then return false, config end
  return true, util.deepCopy(config.paints or {})
end

M.getCurrentVehicleId = getCurrentVehicleId
M.humanOccupancy = humanOccupancy
M.isPlayerCharacter = isPlayerCharacter
M.getCurrentVehicleObject = getCurrentVehicleObject
M.getCurrentVehicleData = getCurrentVehicleData
M.getCurrentModelKey = getCurrentModelKey
M.getCurrentConfig = getCurrentConfig
M.captureCurrentState = captureCurrentState
M.worldVehicleIds = worldVehicleIds
M.verifyPaints = verifyPaints
M.prepareConfigExpectation = prepareConfigExpectation
M.getCurrentSlotSnapshot = getCurrentSlotSnapshot
M.getTuningSnapshot = getTuningSnapshot
M.getPaints = getPaints
M.getVerificationState = getVerificationState
M.flattenChosenParts = flattenChosenParts
M.vehicleObjectId = vehicleObjectId
M.resolveTargetVehicleId = resolveTargetVehicleId
M.foreignConfigTarget = foreignConfigTarget

return M
