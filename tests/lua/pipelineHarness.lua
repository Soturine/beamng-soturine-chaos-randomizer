local util = require("ge/extensions/soturineChaosRandomizer/util")
local configVerification = require("ge/extensions/soturineChaosRandomizer/configVerification")

local M = {}

local ADAPTER_PATH = "ge/extensions/soturineChaosRandomizer/apiAdapter"
local MAIN_PATH = "ge/extensions/soturineChaosRandomizer/main"

-- What comes back after jsonWriteFile: the game writes numbers with "%.10g"
-- (lua/common/jsonPrettyEncoderCustom.lua, 0.41).
function M.gameFile(value)
  if type(value) == "number" then return tonumber(string.format("%.10g", value)) end
  if type(value) ~= "table" then return value end
  local result = {}
  for key, child in pairs(value) do result[key] = M.gameFile(child) end
  return result
end

local function vehicleObject(id)
  return {getID = function() return id end}
end

local function flatten(tree)
  local result = {}
  local function visit(node)
    for _, key in ipairs(util.sortedKeys(type(node) == "table" and node.children or {})) do
      local child = node.children[key]
      result[child.path or tostring(key)] = child.chosenPartName or ""
      visit(child)
    end
  end
  visit(tree)
  return result
end

local function baseTree()
  return {
    chosenPartName = "fixture_root",
    children = {
      body = {
        id = "body",
        path = "/body/",
        chosenPartName = "body_a",
        suitablePartNames = {"body_a", "body_b"},
        children = {},
      },
    },
  }
end

local function partMetadata()
  return {
    ["/body/"] = {
      candidateMetadata = {
        body_a = {sourceKind = "official", sourceLabel = "BeamNG - Official", roles = {}},
        body_b = {sourceKind = "mod", sourceLabel = "Fixture Parts", modID = "fixture_parts", roles = {}},
      },
    },
  }
end

local function new(options)
  options = type(options) == "table" and options or {}
  local harness = {
    library = options.library, backupLibrary = options.library,
    now = 0,
    simulationTime = 0,
    frameCounter = 0,
    paused = options.paused == true,
    simulationScale = tonumber(options.simulationScale) or 1,
    vehicleId = options.vehicleId or 1,
    returnedVehicleId = options.returnedVehicleId or options.vehicleId or 1,
    modelKey = "fixture_old",
    configPath = "/vehicles/fixture_old/original.pc",
    tree = baseTree(),
    metadata = partMetadata(),
    tuning = {boost = 0.5},
    tuningMinimum = 0,
    tuningMaximum = 1,
    paints = {{baseColor = {0.2, 0.3, 0.4, 1}, metallic = 0.2, roughness = 0.5, clearcoat = 0.8, clearcoatRoughness = 0}},
    calls = {},
    writes = {},
    callbackLog = {},
    emitted = {},
    options = options,
    pendingReplacement = nil,
    pendingParts = nil,
    pendingTuning = nil,
    original = nil,
  }
  if options.noActive then harness.vehicleId = nil end
  if options.emptyOptional then
    harness.tree.children.optional = {
      id = "optional", path = "/optional/", chosenPartName = "", suitablePartNames = {}, children = {},
    }
  end

  local capabilities = {
    randomConfig = true,
    scramble = true,
    fullRandom = true,
    undo = true,
    developerStress = true,
    scrambleParts = true,
    scrambleTuning = options.tuningUnavailable ~= true,
    scramblePaint = options.paintUnavailable ~= true,
    warnings = {},
    dnaRead = true,
    dnaWrite = true,
    dnaList = true,
    dnaDelete = true,
    dnaImportText = true,
    dnaExportFile = true,
    dnaBackup = true,
    managedMultiVehicle = true,
    backgroundVehicleWrite = true,
  }
  if options.tuningUnavailable then capabilities.warnings[#capabilities.warnings + 1] = "Tuning unavailable." end
  if options.paintUnavailable then capabilities.warnings[#capabilities.warnings + 1] = "Paint unavailable." end

  local adapter = {}
  harness.adapter = adapter
  function adapter.clock() return harness.now end
  function adapter.getPauseState() return true, harness.paused end
  function adapter.getSimulationSpeed() return true, harness.simulationScale end
  function adapter.logRecord() end
  function adapter.errorValue(code, message, context) return {code = code, message = message, context = context or {}} end
  function adapter.getCapabilities() return util.deepCopy(capabilities) end
  function adapter.loadSettings()
    return true, {performanceProfiling = options.performanceProfiling ~= false}
  end
  function adapter.saveSettings() return true end
  function adapter.loadDNALibrary() return true, util.deepCopy(harness.library), harness.library and "primary" or "missing" end
  function adapter.loadDNALibraryBackup() return true, util.deepCopy(harness.backupLibrary) end
  function adapter.saveDNALibrary(value, previous)
    harness.backupLibrary, harness.library = M.gameFile(previous), M.gameFile(value)
    return true, {verified = true}
  end
  function adapter.preserveDNALibrary(value) harness.preservedLibrary = util.deepCopy(value); return true end
  function adapter.encodeJSON() return true, "{\"kind\":\"soturineVehicleDNA\"}" end
  function adapter.saveLineupLibrary() return true, {verified = true} end
  function adapter.exportDNAFile() return true, {path = "/settings/fixture/export.json"} end
  adapter.DNA_LIBRARY_PATH = "/settings/fixture/library.json"
  function adapter.getGameVersion() return "fixture" end
  function adapter.entropy()
    harness.entropyCount = (harness.entropyCount or 0) + 1
    return "fixture-entropy:" .. tostring(harness.entropyCount)
  end
  function adapter.emit(name, payload)
    harness.emitted[#harness.emitted + 1] = {name = name, payload = util.deepCopy(payload)}
    harness.lastState = util.deepCopy(payload)
    return true
  end
  function adapter.notify() return true end
  function adapter.getRegistryData()
    harness.calls[#harness.calls + 1] = "registry"
    return true, {
      models = {
        fixture_new = {key = "fixture_new", Name = "Fixture New", Source = "BeamNG - Official", Type = options.modelType or "Car"},
      },
      configs = {
        fixture_new_base = {
          model_key = "fixture_new",
          key = "base_version",
          Configuration = "Base Version",
          Source = "BeamNG - Official",
          pcFilename = "/vehicles/fixture_new/base_version.pc",
        },
      },
    }
  end
  function adapter.getCurrentVehicleId() return true, harness.vehicleId end
  -- Single player by default: player 0 drives harness.vehicleId. Tests add
  -- split-screen occupants with harness.occupants[vehicleId] = {players}.
  function adapter.humanOccupancy(vehicleId)
    local players = harness.occupants and harness.occupants[vehicleId]
      or (vehicleId == harness.vehicleId and {0} or {})
    return #players > 0 and "occupied" or "free", util.deepCopy(players)
  end
  function adapter.enterVehicle(vehicleId) harness.entered = vehicleId; return true end
  function adapter.isPlayerCharacter(vehicleId)
    return harness.onFoot == true and vehicleId == harness.vehicleId
  end
  function adapter.getCurrentModelKey() return true, harness.modelKey end
  function adapter.getCurrentConfig() return true, {partConfigFilename = harness.configPath} end
  function adapter.captureCurrentState(kind, seed)
    harness.calls[#harness.calls + 1] = "capture"
    local snapshot = {
      modelKey = harness.modelKey,
      selectedConfiguration = harness.configPath,
      config = {
        partConfigFilename = harness.configPath,
        partsTree = util.deepCopy(harness.tree),
        vars = util.deepCopy(harness.tuning),
        paints = util.deepCopy(harness.paints),
      },
      partsTree = util.deepCopy(harness.tree),
      tuning = util.deepCopy(harness.tuning),
      paints = util.deepCopy(harness.paints),
      vehicleId = harness.vehicleId,
      seed = seed,
      operationType = kind,
      timestamp = 1,
    }
    if harness.original == nil then harness.original = util.deepCopy(snapshot) end
    return true, snapshot
  end
  function adapter.prepareConfigExpectation(record)
    return configVerification.expectation(record)
  end
  function adapter.replaceVehicle(modelKey, config, targetVehicleId)
    harness.calls[#harness.calls + 1] = "replace"
    local restoring = type(config) == "table"
    if options.replaceFailure and not restoring then
      return false, adapter.errorValue("vehicle_replace_rejected", "fixture replace rejected")
    end
    if options.ambiguousReplace and not restoring then
      return true, {correlationStrategy = "fixture_missing_id"}
    end
    local targetId = restoring and (targetVehicleId or harness.original.vehicleId) or harness.returnedVehicleId
    harness.pendingReplacement = {
      restoring = restoring,
      vehicleId = targetId,
      modelKey = modelKey,
      config = util.deepCopy(config),
      path = restoring and config.partConfigFilename or config,
    }
    if options.synchronousSwitchId and not restoring then
      harness.main.onVehicleSwitched(harness.vehicleId, options.synchronousSwitchId, 0)
    end
    if options.spawnCallbackBeforeReturn then
      harness.callbackLog[#harness.callbackLog + 1] = {kind = "spawn_before_return", vehicleId = targetId}
      harness.main.onVehicleSpawned(targetId)
    end
    return true, {value = vehicleObject(targetId), vehicleId = targetId, correlationStrategy = "fixture_returned_id"}
  end
  function adapter.getVerificationState()
    if options.newTargetUnavailable and harness.modelKey == "fixture_new" then
      return false, adapter.errorValue("fixture_target_unavailable", "fixture new target unavailable")
    end
    local partsAvailable = options.verificationTreeUnavailable ~= true
    return true, {
      vehicleId = harness.vehicleId,
      playerIndex = 0,
      modelKey = harness.modelKey,
      configKey = harness.configPath,
      configIdentity = {path = harness.configPath, key = configVerification.stableKey(harness.configPath)},
      parts = partsAvailable and flatten(harness.tree) or nil,
      partsAvailable = partsAvailable,
      readStatus = partsAvailable and "ready" or "tree_unavailable",
      tuning = util.deepCopy(harness.tuning),
      paints = util.deepCopy(harness.paints),
      coherentTargetRead = true,
    }
  end
  function adapter.getCurrentSlotSnapshot()
    harness.calls[#harness.calls + 1] = "scan"
    harness.scanCount = (harness.scanCount or 0) + 1
    if harness.scanCount <= math.max(0, math.floor(tonumber(options.partsReadUnavailable) or 0)) then
      return false, adapter.errorValue("missing_parts_tree", "fixture parts tree temporarily unavailable")
    end
    if options.partsReadAlwaysUnavailable then
      return false, adapter.errorValue("missing_parts_tree", "fixture parts tree unavailable")
    end
    if type(options.treeSequence) == "table" and #options.treeSequence > 0 then
      local index = math.min(harness.scanCount, #options.treeSequence)
      harness.tree = util.deepCopy(options.treeSequence[index])
    elseif options.treeNeverConverges then
      harness.tree.children.body.chosenPartName = harness.scanCount % 2 == 0 and "body_a" or "body_b"
    end
    local snapshotVariables = {boost = {min = harness.tuningMinimum, max = harness.tuningMaximum, default = 0.5, step = 0.1}}
    if type(options.tuningWaves) == "table" and #options.tuningWaves > 0 then
      local waveIndex = math.min(math.max(1, harness.tuningSnapshotCount or 1), #options.tuningWaves)
      local wave = options.tuningWaves[waveIndex] or {}
      snapshotVariables = util.deepCopy(wave.variables or wave)
    end
    return true, {
      tree = util.deepCopy(harness.tree),
      metadataByPath = util.deepCopy(harness.metadata),
      modelMetadata = {Type = options.modelType or "Car"},
      variables = snapshotVariables,
      currentTuning = util.deepCopy(harness.tuning),
      paints = util.deepCopy(harness.paints),
    }
  end
  function adapter.applyPartsTree(tree)
    harness.calls[#harness.calls + 1] = "parts"
    harness.writes[#harness.writes + 1] = {
      kind = "parts", vehicleId = harness.vehicleId, modelKey = harness.modelKey,
      payload = util.deepCopy(tree),
    }
    if options.partsFailure then return false, adapter.errorValue("parts_apply_rejected", "fixture parts rejected") end
    harness.pendingParts = util.deepCopy(tree)
    return true, {confirmationRequired = true}
  end
  function adapter.getTuningSnapshot()
    harness.tuningSnapshotCount = (harness.tuningSnapshotCount or 0) + 1
    if options.energyReadFailure and harness.tuningSnapshotCount >= (options.energyReadFailureAfter or 1) then
      return false, adapter.errorValue("temporarily_unreadable", "fixture energy metadata unavailable")
    end
    local waves = options.tuningWaves
    if type(waves) == "table" and #waves > 0 then
      local wave = waves[math.min(harness.tuningSnapshotCount, #waves)] or {}
      local variables = util.deepCopy(wave.variables or wave)
      local values = util.deepCopy(harness.tuning)
      for name, value in pairs(type(wave.values) == "table" and wave.values or {}) do values[name] = value end
      for name, metadata in pairs(variables) do
        if values[name] == nil then values[name] = tonumber(metadata.default) or tonumber(metadata.min) or 0 end
      end
      harness.tuning = util.deepCopy(values)
      return true, {variables = variables, values = values, energyStorages = util.deepCopy(options.energyStorages or {})}
    end
    return true, {
      variables = {boost = {min = harness.tuningMinimum, max = harness.tuningMaximum, default = 0.5, step = 0.1}},
      values = util.deepCopy(harness.tuning),
      energyStorages = util.deepCopy(options.energyStorages or {}),
    }
  end
  function adapter.applyTuning(values)
    harness.calls[#harness.calls + 1] = "tuning"
    harness.writes[#harness.writes + 1] = {
      kind = "tuning", vehicleId = harness.vehicleId, modelKey = harness.modelKey,
      payload = util.deepCopy(values),
    }
    if options.tuningFailure then return false, adapter.errorValue("tuning_apply_rejected", "fixture tuning rejected") end
    harness.pendingTuning = util.deepCopy(values)
    return true, {confirmationRequired = true}
  end
  function adapter.getPaints() return true, util.deepCopy(harness.paints) end
  function adapter.applyPaints(paints)
    harness.calls[#harness.calls + 1] = "paint"
    harness.writes[#harness.writes + 1] = {
      kind = "paint", vehicleId = harness.vehicleId, modelKey = harness.modelKey,
      payload = util.deepCopy(paints),
    }
    if options.paintFailure then return false, adapter.errorValue("paint_apply_rejected", "fixture paint rejected") end
    if options.deferredPaint then
      harness.pendingPaint = util.deepCopy(paints)
      harness.paintReadyAt = harness.now + 0.15
      return true, {confirmationRequired = true, expected = util.deepCopy(paints), readbackReason = "fixture_deferred"}
    end
    harness.paints = util.deepCopy(paints)
    return true, {confirmationRequired = false, verified = true, expected = util.deepCopy(paints)}
  end
  function adapter.verifyPaints(expected)
    if options.paintNeverConfirms then return false, "fixture_mismatch" end
    if options.deferredPaint and harness.pendingPaint and harness.now < harness.paintReadyAt then
      return false, "fixture_deferred"
    end
    harness.paints = util.deepCopy(expected)
    harness.pendingPaint = nil
    return true, "requested_fields_match"
  end
  adapter.flattenChosenParts = flatten

  local originalAdapter = package.loaded[ADAPTER_PATH]
  package.loaded[ADAPTER_PATH] = adapter
  package.loaded[MAIN_PATH] = nil
  harness.main = require(MAIN_PATH)
  package.loaded[ADAPTER_PATH] = originalAdapter
  harness.main.onExtensionLoaded()
  -- The production registry is intentionally built incrementally after extension
  -- load. Pump the tiny fixture catalog so action tests start from the same
  -- ready state that the in-game UI observes.
  for _ = 1, 8 do
    harness.now = harness.now + 0.01
    harness.simulationTime = harness.simulationTime + 0.01
    harness.frameCounter = harness.frameCounter + 1
    harness.main.onUpdate(0.01, 0.01, 0.01)
  end
  return harness
end

local function advance(harness, realDelta, simulationDelta, frames)
  realDelta = tonumber(realDelta) or 0.1
  frames = math.max(1, math.floor(tonumber(frames) or 1))
  for _ = 1, frames do
    local simDelta = tonumber(simulationDelta)
    if simDelta == nil then
      simDelta = harness.paused and 0 or realDelta * harness.simulationScale
    end
    harness.now = harness.now + realDelta
    harness.simulationTime = harness.simulationTime + simDelta
    harness.frameCounter = harness.frameCounter + 1
    harness.main.onUpdate(realDelta, simDelta, realDelta)
  end
  return harness.main.requestState()
end

local function setPaused(harness, paused)
  harness.paused = paused == true
  return harness.paused
end

local function frameStep(harness, realDelta, simulationDelta)
  harness.paused = true
  return advance(harness, realDelta or 0.1, simulationDelta or (1 / 60), 1)
end

local function applyPendingReplacement(harness, emitCallback)
  local pending = assert(harness.pendingReplacement, "no pending replacement")
  harness.pendingReplacement = nil
  harness.vehicleId = pending.vehicleId
  harness.modelKey = pending.modelKey
  harness.configPath = pending.path
  if pending.restoring then
    harness.tree = util.deepCopy(pending.config.partsTree or {})
    harness.tuning = util.deepCopy(pending.config.vars or {})
    harness.paints = util.deepCopy(pending.config.paints or {})
  else
    harness.tree = baseTree()
    if harness.options.emptyOptional then
      harness.tree.children.optional = {
        id = "optional", path = "/optional/", chosenPartName = "", suitablePartNames = {}, children = {},
      }
    end
    if harness.options.targetMissingBodyB then
      harness.tree.children.body.suitablePartNames = {"body_a"}
    end
    harness.tuning = util.deepCopy(harness.options.newTargetTuning or {boost = 0.5})
  end
  if emitCallback ~= false then
    harness.callbackLog[#harness.callbackLog + 1] = {kind = "spawn", vehicleId = harness.vehicleId}
    harness.main.onVehicleSpawned(harness.vehicleId)
  end
  return pending
end

local function confirmReplacement(harness)
  applyPendingReplacement(harness, true)
  for _ = 1, 24 do
    advance(harness, 0.06, nil, 1)
    if harness.pendingParts or harness.pendingTuning or not harness.main.requestState().busy then break end
  end
end

local function confirmParts(harness)
  harness.tree = assert(harness.pendingParts, "no pending parts")
  harness.pendingParts = nil
  harness.main.onVehicleSpawned(harness.vehicleId)
  for _ = 1, 24 do
    advance(harness, 0.06, nil, 1)
    if harness.pendingParts or harness.pendingTuning or not harness.main.requestState().busy then break end
  end
end

local function confirmTuning(harness)
  harness.tuning = assert(harness.pendingTuning, "no pending tuning")
  harness.pendingTuning = nil
  harness.main.onVehicleSpawned(harness.vehicleId)
  for _ = 1, 5 do
    advance(harness, 0.06, nil, 1)
  end
end

local function driveActive(harness, maxSteps)
  for _ = 1, math.max(1, math.floor(tonumber(maxSteps) or 128)) do
    if not harness.main.requestState().busy then break
    elseif harness.pendingReplacement then confirmReplacement(harness)
    elseif harness.pendingParts then confirmParts(harness)
    elseif harness.pendingTuning then confirmTuning(harness)
    else advance(harness, harness.pendingPaint and 0.2 or 0.1, nil, 1) end
  end
  return harness.main.requestState()
end

local function driveSuccess(harness, action, overrides)
  local actionSettings = {
    schemaVersion = 9,
    chaos = 100,
    allowMissingParts = false,
    protectCriticalParts = true,
    contentFilter = "everything",
    includeAutomation = true,
    includeTrailers = true,
    includeProps = true,
    selectionFairness = "vehicle",
    manualSeed = "pipeline-seed",
    seedMode = "fixed",
    performanceProfiling = true,
  }
  for key, value in pairs(type(overrides) == "table" and overrides or {}) do actionSettings[key] = value end
  local started = harness.main.runAction(action, actionSettings)
  if not started then return false end
  if action == "randomConfig" or action == "fullRandom" then confirmReplacement(harness) end
  if action == "scramble" or action == "fullRandom" then
    for _ = 1, 64 do
      if not harness.main.requestState().busy then break
      elseif harness.pendingReplacement then break
      elseif harness.pendingParts then confirmParts(harness)
      elseif harness.pendingTuning then confirmTuning(harness)
      else advance(harness, harness.pendingPaint and 0.2 or 0.1, nil, 1) end
    end
  end
  return true
end

M.new = new
M.advance = advance
M.setPaused = setPaused
M.frameStep = frameStep
M.applyPendingReplacement = applyPendingReplacement
M.confirmReplacement = confirmReplacement
M.confirmParts = confirmParts
M.confirmTuning = confirmTuning
M.driveActive = driveActive
M.driveSuccess = driveSuccess

return M
