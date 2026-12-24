-- Changes vehicles. Every write names its target and is refused for a vehicle it cannot prove.

local core = require("ge/extensions/soturineChaosRandomizer/host/core")
local paintVerification = require("ge/extensions/soturineChaosRandomizer/paintVerification")
local reader = require("ge/extensions/soturineChaosRandomizer/host/vehicleReader")
local spawnOutcome = require("ge/extensions/soturineChaosRandomizer/spawnOutcome")
local util = require("ge/extensions/soturineChaosRandomizer/util")

local M = {}

local function enterVehicle(vehicleId)
  if type(vehicleId) ~= "number" or type(getObjectByID) ~= "function"
    or type(be) ~= "userdata" and type(be) ~= "table"
  then return false, core.errorValue("vehicle_focus_unavailable", "The requested vehicle cannot become the temporary player target") end
  local okObject, vehicle = pcall(getObjectByID, vehicleId)
  if not okObject or vehicle == nil then
    return false, core.errorValue("vehicle_focus_target_missing", "The requested temporary player target no longer exists", {vehicleId = vehicleId})
  end
  local ok = pcall(function() be:enterVehicle(0, vehicle) end)
  if not ok then return false, core.errorValue("vehicle_focus_failed", "BeamNG rejected the temporary player target", {vehicleId = vehicleId}) end
  return true, vehicleId
end

local function requestFluidEvidence(vehicleId, requestId, ownership)
  if type(vehicleId) ~= "number" or type(requestId) ~= "string" or requestId == ""
    or type(getObjectByID) ~= "function"
  then return false, core.errorValue("fluid_probe_request_invalid", "Engine-fluid evidence request is invalid") end
  local okObject, vehicle = pcall(getObjectByID, vehicleId)
  if not okObject or vehicle == nil then
    return false, core.errorValue("fluid_probe_vehicle_missing", "Engine-fluid target no longer exists", {vehicleId = vehicleId})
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
    return false, core.errorValue("fluid_probe_queue_failed", "Engine-fluid evidence could not be requested", {vehicleId = vehicleId})
  end
  return true, {vehicleId = vehicleId, requestId = requestId, source = "vehicle_lua_probe"}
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
    return false, core.errorValue("unsupported_api", "Vehicle replacement is unavailable")
  end
  if type(modelKey) ~= "string" or modelKey == "" then
    return false, core.errorValue("invalid_model", "A valid vehicle model is required")
  end
  local spawnTransaction = spawnOutcome.begin({
    requestedModel = modelKey, requestedConfig = config, requestedPlacement = spawnPlacement,
    sourceVehicleId = targetVehicleId, worldVehicleIdsBefore = reader.worldVehicleIds(),
  })
  local targetVehicle
  if targetVehicleId ~= nil then
    if type(targetVehicleId) ~= "number" or type(getObjectByID) ~= "function" then
      return false, core.errorValue("vehicle_replace_target_unavailable", "The exact replacement target is unavailable", {
        targetVehicleId = targetVehicleId,
      })
    end
    local resolved, value = pcall(getObjectByID, targetVehicleId)
    if not resolved or value == nil then
      return false, core.errorValue("vehicle_replace_target_unavailable", "The exact replacement target no longer exists", {
        targetVehicleId = targetVehicleId,
      })
    end
    targetVehicle = value
  end
  local operationName = targetVehicle == nil and canSpawn and "core_vehicles.spawnNewVehicle" or "core_vehicles.replaceVehicle"
  local ok, result = core.callContract(operationName, "vehicle_replace_rejected", "object_required", function()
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
      worldVehicleIdsAfter = reader.worldVehicleIds(),
    })
    result.context = result.context or {}
    result.context.spawnOutcomeReason = spawnTransaction.reason
    result.context.spawnTransaction = spawnTransaction
    return false, result
  end
  local vehicleId, strategy = reader.vehicleObjectId(result.value)
  spawnOutcome.finish(spawnTransaction, {
    apiResult = result.value, returnedObjectEvidence = result.value ~= nil,
    returnedVehicleId = vehicleId, worldVehicleIdsAfter = reader.worldVehicleIds(),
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
  local okTarget, value = reader.resolveTargetVehicleId(expectedVehicleId, source, allowBackgroundTarget)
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
      local okId, currentId = reader.getCurrentVehicleId()
      vehicleId = okId and currentId or nil
    end
    if not reader.foreignConfigTarget(vehicleId) then return true, nil end
  end
  if type(core_vehicle_partmgmt.setConfigOfVehicle) ~= "function" then
    return false, core.errorValue(allowBackgroundTarget == true and "background_write_unsupported" or "config_target_foreign",
      "This BeamNG build cannot " .. action .. " a vehicle by ID")
  end
  return reader.getCurrentVehicleObject(expectedVehicleId, allowBackgroundTarget)
end

local function applyPartsTree(tree, expectedVehicleId, allowBackgroundTarget)
  if type(core_vehicle_partmgmt) ~= "table" or type(core_vehicle_partmgmt.setPartsTreeConfig) ~= "function" then
    return false, core.errorValue("unsupported_api", "Hierarchical part configuration is unavailable")
  end
  if type(tree) ~= "table" then return false, core.errorValue("invalid_parts_tree", "A valid parts tree is required") end
  local targetOk, targetFailure = ensureWriteTarget(
    expectedVehicleId, "parts_write", allowBackgroundTarget
  )
  if not targetOk then return false, targetFailure end
  local resolved, targetVehicle = idBoundWriteVehicle(expectedVehicleId, allowBackgroundTarget, "mutate")
  if not resolved then return false, targetVehicle end
  local operationName = targetVehicle and "core_vehicle_partmgmt.setConfigOfVehicle.partsTree"
    or "core_vehicle_partmgmt.setPartsTreeConfig"
  local ok, result = core.callContract(operationName, "parts_apply_rejected", "nil_then_event", function()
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
    return false, core.errorValue("unsupported_api", "Tuning application is unavailable")
  end
  local targetOk, targetFailure = ensureWriteTarget(
    expectedVehicleId, "tuning_write", allowBackgroundTarget
  )
  if not targetOk then return false, targetFailure end
  local resolved, targetVehicle = idBoundWriteVehicle(expectedVehicleId, allowBackgroundTarget, "tune")
  if not resolved then return false, targetVehicle end
  local operationName = targetVehicle and "core_vehicle_partmgmt.setConfigOfVehicle.vars"
    or "core_vehicle_partmgmt.setConfigVars"
  local ok, result = core.callContract(operationName, "tuning_apply_rejected", "nil_then_event", function()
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
    return false, core.errorValue("unsupported_api", "Paint application is unavailable")
  end
  local expected, normalizationError = paintVerification.normalizePaints(paints or {})
  if not expected then
    return false, core.errorValue("paint_data_invalid", "Paint data could not be normalized", {reason = normalizationError})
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
  local ok, result = core.callContract(operationName, "paint_apply_rejected", "nil_then_readback", function()
    if targetVehicle then
      return core_vehicle_partmgmt.setConfigOfVehicle(
        targetVehicle, {paints = payload}, false
      )
    end
    return core_vehicle_partmgmt.setConfigPaints(payload, false)
  end)
  if not ok then return false, result end
  local okConfig, config = reader.getCurrentConfig(expectedVehicleId, allowBackgroundTarget)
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

M.enterVehicle = enterVehicle
M.requestFluidEvidence = requestFluidEvidence
M.replaceVehicle = replaceVehicle
M.applyPartsTree = applyPartsTree
M.applyTuning = applyTuning
M.applyPaints = applyPaints

return M
