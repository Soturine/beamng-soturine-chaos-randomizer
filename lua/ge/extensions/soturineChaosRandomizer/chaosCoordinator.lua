-- Chaos: Random Car, Scramble, Full Random and Undo. Chooses the configuration and
-- runs the parts, tuning and paint passes until the final result is verified.

local baselineSemantics = require("ge/extensions/soturineChaosRandomizer/baselineSemantics")
local configSelector = require("ge/extensions/soturineChaosRandomizer/configSelector")
local configVerification = require("ge/extensions/soturineChaosRandomizer/configVerification")
local contentIndex = require("ge/extensions/soturineChaosRandomizer/contentIndex")
local coverageLimits = require("ge/extensions/soturineChaosRandomizer/coverageLimits")
local diagnosticsModule = require("ge/extensions/soturineChaosRandomizer/diagnostics")
local domainOperations = require("ge/extensions/soturineChaosRandomizer/runtime/domainOperations")
local engineFluidGuard = require("ge/extensions/soturineChaosRandomizer/engineFluidGuard")
local historyModule = require("ge/extensions/soturineChaosRandomizer/history")
local mutationEngine = require("ge/extensions/soturineChaosRandomizer/mutationEngine")
local mutationPolicy = require("ge/extensions/soturineChaosRandomizer/mutationPolicy")
local operationContextModule = require("ge/extensions/soturineChaosRandomizer/runtime/operationContext")
local operationState = require("ge/extensions/soturineChaosRandomizer/operationState")
local paintCoverageLedger = require("ge/extensions/soturineChaosRandomizer/paintCoverageLedger")
local paintRandomizer = require("ge/extensions/soturineChaosRandomizer/paintRandomizer")
local paintVerification = require("ge/extensions/soturineChaosRandomizer/paintVerification")
local partBatchRecovery = require("ge/extensions/soturineChaosRandomizer/partBatchRecovery")
local performanceMetrics = require("ge/extensions/soturineChaosRandomizer/performanceMetrics")
local raceManager = require("ge/extensions/soturineChaosRandomizer/raceManager")
local rngModule = require("ge/extensions/soturineChaosRandomizer/rng")
local safetyGate = require("ge/extensions/soturineChaosRandomizer/safetyGate")
local slotCoverageLedger = require("ge/extensions/soturineChaosRandomizer/slotCoverageLedger")
local slotScanner = require("ge/extensions/soturineChaosRandomizer/slotScanner")
local treeConvergence = require("ge/extensions/soturineChaosRandomizer/treeConvergence")
local tuningCoverageLedger = require("ge/extensions/soturineChaosRandomizer/tuningCoverageLedger")
local tuningPipeline = require("ge/extensions/soturineChaosRandomizer/tuningPipeline")
local util = require("ge/extensions/soturineChaosRandomizer/util")
local validator = require("ge/extensions/soturineChaosRandomizer/validator")
local vehicleDNA = require("ge/extensions/soturineChaosRandomizer/vehicleDNA")
local vehicleDNAFingerprint = require("ge/extensions/soturineChaosRandomizer/vehicleDNAFingerprint")
local vehicleDNALocks = require("ge/extensions/soturineChaosRandomizer/vehicleDNALocks")
local vehicleDNANormalizer = require("ge/extensions/soturineChaosRandomizer/vehicleDNANormalizer")
local vehicleDNASchema = require("ge/extensions/soturineChaosRandomizer/vehicleDNASchema")
local vehicleRecovery = require("ge/extensions/soturineChaosRandomizer/vehicleRecovery")
local vehicleStabilizer = require("ge/extensions/soturineChaosRandomizer/vehicleStabilizer")

local M = {}

function M.create(ctx)
  local C = {}
  -- Other coordinators are looked up when called: they are created in turn.
  local services = ctx.services
  local runtime = ctx.runtime
  local adapter = ctx.adapter
  local EXTENSION_VERSION = ctx.EXTENSION_VERSION
  local PAINT_CONFIRM_TIMEOUT = ctx.PAINT_CONFIRM_TIMEOUT
  local WAIT_TIMEOUT = ctx.WAIT_TIMEOUT
  local publishState = ctx.publishState
  local initialize = ctx.initialize

  local RECENT_LIMIT = 4
  local READ_RETRY_TIMEOUT = 5
  local READ_RETRY_INTERVAL = 0.10

  local function pushRecent(list, value)
    if not value then return end
    for index = #list, 1, -1 do
      if list[index] == value then table.remove(list, index) end
    end
    list[#list + 1] = value
    while #list > RECENT_LIMIT do table.remove(list, 1) end
  end

  function C.selectionIdentity(modelKey, configKey)
    if not modelKey or not configKey then return nil end
    return tostring(modelKey) .. "/" .. tostring(configVerification.stableKey(configKey) or configKey)
  end

  local function withoutRecentPairs(models, recentPairs)
    local recent = {}
    for _, value in ipairs(recentPairs or {}) do recent[value] = true end
    if next(recent) == nil then return models, false end
    local total = 0
    for _, model in ipairs(models or {}) do total = total + #(model.configs or {}) end
    if total <= 1 then return models, false end
    local filtered, remaining = {}, 0
    for _, model in ipairs(models or {}) do
      local copy = util.deepCopy(model)
      copy.configs = {}
      for _, config in ipairs(model.configs or {}) do
        if not recent[C.selectionIdentity(config.modelKey or model.key, config.path or config.key)] then
          copy.configs[#copy.configs + 1] = util.deepCopy(config)
          remaining = remaining + 1
        end
      end
      if #copy.configs > 0 then filtered[#filtered + 1] = copy end
    end
    return remaining > 0 and filtered or models, remaining > 0
  end

  local function applyCreativeContext(active, context)
    context = type(context) == "table" and context or {}
    if context.seed then
      active.seed = rngModule.normalizeSeed(context.seed)
      active.rng = rngModule.new(active.seed)
      runtime.lastSeed = active.seed
    end
    if context.creativeOperation then
      active.creativeOperation = context.creativeOperation
      active.captureOperation = context.captureOperation or active.kind
      active.lockProfileSnapshot = vehicleDNALocks.normalize(context.lockProfile or runtime.settings.lockProfile)
      active.pendingLineage = util.deepCopy(context.lineage or {})
      if context.settings then active.policy = mutationPolicy.fromSettings(context.settings) end
    end
    return active
  end

  function C.chooseConfiguration(active)
    local models = contentIndex.eligibleModels(runtime.index, runtime.settings)
    local availableModels = {}
    for _, model in ipairs(models) do
      local availableConfigs = {}
      for _, config in ipairs(model.configs or {}) do
        local allowedByCircuit = (not runtime.recovery.circuitOpen and not active.safeOfficial) or config.sourceKind == "official"
        if allowedByCircuit and not vehicleRecovery.isQuarantined(runtime.recovery, config.modelKey, config.key)
          and not domainOperations.isQuarantined(
            runtime.domainOperations, active.domain, config.modelKey, config.key
          )
        then
          availableConfigs[#availableConfigs + 1] = config
        end
      end
      if #availableConfigs > 0 then
        local copy = util.deepCopy(model)
        copy.configs = availableConfigs
        availableModels[#availableModels + 1] = copy
      end
    end
    models = availableModels
    if active.lineupRules then
      local filtered, variety = raceManager.selectCandidatePool(
        models, active.lineupRules, active.lineupAcceptedCompetitors, active.lineupRejectedCandidates
      )
      models = filtered
      active.lineupVariety = variety
      if (variety.relaxationLevel or 0) > 0 and #filtered > 0 then
        active.warnings[#active.warnings + 1] = "Race variety relaxed to " .. tostring(variety.relaxation)
          .. " because the strict pool had no eligible vehicle."
      end
    end
    local vehicleLocked = false
    if active.lockProfileSnapshot and vehicleDNALocks.requiresModel(active.lockProfileSnapshot) then
      local currentModel = active.lockProfileSnapshot.boundModelKey
      if not currentModel then
        return nil, nil, adapter.errorValue("lock_model_unresolved", "Model-bound locks have no compatible vehicle binding")
      end
      local sameModel = {}
      for _, model in ipairs(models) do if model.key == currentModel then sameModel[#sameModel + 1] = model end end
      models = sameModel
      vehicleLocked = true
    end
    if active.excludeModelKey and not vehicleLocked and #models > 1 then
      local alternatives = {}
      for _, model in ipairs(models) do
        if model.key ~= active.excludeModelKey then alternatives[#alternatives + 1] = model end
      end
      if #alternatives > 0 then models = alternatives end
    end
    if #models == 0 then return nil, nil, adapter.errorValue("no_eligible_vehicles", "No vehicles match the current content filters") end
    local manualSeed = active.seedSource == "fixed_manual_seed"
    local recentPairs = active.kind == "randomConfig" and runtime.recentRandomCarResults
      or active.kind == "fullRandom" and runtime.recentFullRandomBaseResults or {}
    local recentPairFilterApplied = false
    if not manualSeed and not active.replayGeneration and not active.lineupRules then
      models, recentPairFilterApplied = withoutRecentPairs(models, recentPairs)
    end
    local recentModels = active.lineupExcludedModels or (manualSeed and {} or runtime.recentModels)
    local recentConfigs = active.lineupExcludedConfigurations or (manualSeed and {} or runtime.recentConfigs)
    active.selectionContext = {
      fairness = runtime.settings.selectionFairness,
      contentFilter = runtime.settings.contentFilter,
      manualSeed = manualSeed,
      recentPolicy = manualSeed and "ignored_for_manual_seed" or "bounded_session_recent",
      eligibleModels = #models,
      vehicleLock = vehicleLocked,
      recentPairFilterApplied = recentPairFilterApplied,
      selectionSubstream = active.selectionSubstream,
    }
    if runtime.settings.selectionFairness == "configuration" then
      local configs = contentIndex.eligibleConfigs(runtime.index, runtime.settings)
      local filteredConfigs = {}
      local allowedModels, allowedConfigs = {}, {}
      for _, model in ipairs(models) do
        allowedModels[model.key] = true
        for _, allowedConfig in ipairs(model.configs or {}) do
          allowedConfigs[configSelector.identifier(allowedConfig)] = true
        end
      end
      for _, config in ipairs(configs) do
        if allowedModels[config.modelKey] and allowedConfigs[configSelector.identifier(config)]
          and not vehicleRecovery.isQuarantined(runtime.recovery, config.modelKey, config.key)
          and not domainOperations.isQuarantined(
            runtime.domainOperations, active.domain, config.modelKey, config.key
          )
          and (not (active.lockProfileSnapshot and active.lockProfileSnapshot.configuration)
            or configVerification.normalizePath(config.path or config.key) == active.lockProfileSnapshot.boundConfigKey)
        then
          filteredConfigs[#filteredConfigs + 1] = config
        end
      end
      configs = filteredConfigs
      active.selectionContext.eligibleConfigurations = #configs
      local config, selectionError = configSelector.select(configs, active.rng:fork("configuration"), recentConfigs)
      if not config then return nil, nil, adapter.errorValue(selectionError, "No configurations match the current filters") end
      for _, model in ipairs(models) do
        if model.key == config.modelKey then return model, config end
      end
      return nil, nil, adapter.errorValue("model_config_mismatch", "The selected configuration has no eligible model")
    end
    local model, modelError = configSelector.selectModel(models, active.rng:fork("vehicle"), recentModels)
    if not model then return nil, nil, adapter.errorValue(modelError, "No vehicles match the current filters") end
    active.selectionContext.eligibleConfigurations = #model.configs
    local selectableConfigs = model.configs
    if active.lockProfileSnapshot and active.lockProfileSnapshot.configuration then
      selectableConfigs = {}
      for _, candidate in ipairs(model.configs or {}) do
        if configVerification.normalizePath(candidate.path or candidate.key) == active.lockProfileSnapshot.boundConfigKey then
          selectableConfigs[#selectableConfigs + 1] = candidate
        end
      end
    end
    local config, configError = configSelector.select(selectableConfigs, active.rng:fork("configuration:" .. model.key), recentConfigs)
    if not config then return nil, nil, adapter.errorValue(configError, "The selected vehicle has no eligible configurations") end
    return model, config
  end

  local function currentDependencies(scan)
    local values = {
      baseConfiguration = {},
      parts = {},
      wheelTire = {},
      mods = {},
      official = {},
      user = {},
      unknown = {},
    }
    local seen = {parts = {}, wheelTire = {}, mods = {}, official = {}, user = {}, unknown = {}}
    for _, slot in ipairs(type(scan) == "table" and scan.slots or {}) do
      if type(slot.currentPart) ~= "string" or slot.currentPart == "" then
        -- Empty optional slots are state, not content dependencies.
      else
      local metadata = slot.candidateMetadata and slot.candidateMetadata[slot.currentPart] or {}
      local kind = metadata.sourceKind == "mod" and "mods"
        or metadata.sourceKind == "official" and "official"
        or metadata.sourceKind == "user" and "user" or "unknown"
      local id = tostring(metadata.modID or slot.currentPart)
      local record = {
        kind = metadata.sourceKind or "unknown",
        id = id,
        label = metadata.sourceLabel or "Unknown",
        partName = slot.currentPart,
        slotPath = slot.path,
        modID = metadata.modID,
      }
      if not seen.parts[slot.path] then
        seen.parts[slot.path] = true
        values.parts[#values.parts + 1] = util.deepCopy(record)
      end
      local normalizedSlot = util.normalizeText(tostring(slot.id or "") .. " " .. tostring(slot.description or ""))
      local wheelOrTire = false
      for token in normalizedSlot:gmatch("[%w]+") do
        if token == "wheel" or token == "wheels" or token == "tire" or token == "tires" then
          wheelOrTire = true
          break
        end
      end
      if wheelOrTire then
        if not seen.wheelTire[slot.path] then
          seen.wheelTire[slot.path] = true
          values.wheelTire[#values.wheelTire + 1] = util.deepCopy(record)
        end
      end
      local aggregateId = kind == "mods" and metadata.modID and tostring(metadata.modID) or id
      if aggregateId ~= "" and not seen[kind][aggregateId] then
        seen[kind][aggregateId] = true
        values[kind][#values[kind] + 1] = util.deepCopy(record)
      end
      end
    end
    for _, key in ipairs({"parts", "wheelTire", "mods", "official", "user", "unknown"}) do
      table.sort(values[key], function(a, b)
        if a.id ~= b.id then return a.id < b.id end
        return tostring(a.slotPath) < tostring(b.slotPath)
      end)
    end
    return values
  end

  local function capturePendingDNA(active, details)
    runtime.dna.pending = nil -- a failed capture must not leave the previous car's DNA to be saved
    local okCapture, capture = adapter.captureCurrentState(
      active.kind, active.seed, active.vehicleId, active.backgroundTarget == true
    )
    if not okCapture then return false, capture end
    local okSnapshot, snapshot = adapter.getCurrentSlotSnapshot(
      active.vehicleId, active.backgroundTarget == true
    )
    if not okSnapshot then return false, snapshot end
    local scan, scanError = slotScanner.scan(snapshot.tree, snapshot.metadataByPath)
    if not scan then return false, adapter.errorValue(scanError, "Vehicle DNA final slot normalization failed") end
    local selected = active.selectedConfig
    local dependencies = currentDependencies(scan)
    dependencies.baseConfiguration = {
      modelKey = selected and selected.modelKey or capture.modelKey,
      configKey = selected and selected.key or nil,
      configPath = selected and selected.path or capture.selectedConfiguration,
      sourceKind = selected and selected.sourceKind or "unknown",
      sourceLabel = selected and selected.sourceLabel or "Unknown",
      modID = selected and selected.raw and (selected.raw.modID or selected.raw.modId) or nil,
    }
    local entry, createError, written = vehicleDNA.create({
      capture = capture,
      snapshot = snapshot,
      scan = scan,
      result = details,
      settings = runtime.settings,
      seed = active.seed,
      operation = active.captureOperation or active.kind,
      gameVersion = adapter.getGameVersion(),
      extensionVersion = EXTENSION_VERSION,
      base = selected and {
        modelKey = selected.modelKey,
        configKey = selected.key,
        configName = selected.name,
        configPath = selected.path,
        registryIdentity = true,
        sourceKind = selected.sourceKind,
        sourceLabel = selected.sourceLabel,
        sourceStrategy = selected.sourceStrategy,
        modID = selected.raw and (selected.raw.modID or selected.raw.modId),
        identityStrategy = active.configIdentity and active.configIdentity.strategy,
        stateSignature = active.configIdentity and active.configIdentity.signature,
      } or {
        modelKey = capture.modelKey,
        configPath = capture.selectedConfiguration,
      },
      startingState = active.parentFinalState or active.originalState,
      selectionContext = active.selectionContext,
      recentPolicy = active.selectionContext and active.selectionContext.recentPolicy or "not_applicable",
      dependencies = dependencies,
      safety = active.safetyResult,
      warnings = active.warnings,
      lineage = active.pendingLineage,
      lockProfile = active.lockProfileSnapshot,
      tuningCoverage = active.tuningLedger and (function()
        local records = {}
        for _, key in ipairs(active.tuningLedger.order or {}) do
          records[#records + 1] = util.deepCopy(active.tuningLedger.entries[key])
        end
        return records
      end)() or {},
      metrics = {
        reloadCount = active.reloadCount or 0,
        partPasses = active.partPassesApplied or 0,
        slotCount = scan.metrics.slotCount,
        candidateCount = scan.metrics.candidateCount,
        maxDepth = scan.metrics.maxDepth,
      },
    })
    if not entry then return false, adapter.errorValue("dna_capture_invalid", "Vehicle DNA schema validation failed", {reason = createError}) end
    if active.creativeOperation and (not entry.lineage or not entry.lineage.rootId) then
      entry.lineage = util.shallowMerge(entry.lineage or {}, {
        rootId = entry.id,
        generation = tonumber(entry.lineage and entry.lineage.generation) or 0,
        createdFrom = active.creativeOperation,
      })
      written.memo[entry] = nil -- its lineage changed, its parts did not
      local valid, reason = vehicleDNASchema.validateEntry(entry, written)
      if not valid then return false, adapter.errorValue("dna_capture_invalid", "Creative Vehicle DNA lineage is invalid", {reason = reason}) end
    end
    runtime.dna.pending = entry
    active.capturedDNAId = entry.id
    diagnosticsModule.write(runtime.diagnostics, "I", "dna_capture_ready", {
      id = entry.id, modelKey = entry.final.modelKey, schemaVersion = entry.schemaVersion,
      generatorVersion = entry.generation.generatorVersion,
    }, true)
    return true, entry
  end

  function C.completeReplayGeneration(active, safetyResult)
    active.phase = "dna_replay_verification"
    services.operation.setProgress("Verifying replayed generation", 0.97)
    local okCapture, capture = adapter.captureCurrentState(
      active.kind, active.seed, active.vehicleId, active.backgroundTarget == true
    )
    if not okCapture then services.recovery.failActive(capture, true, "dna_replay_verification"); return end
    local okSnapshot, snapshot = adapter.getCurrentSlotSnapshot(
      active.vehicleId, active.backgroundTarget == true
    )
    if not okSnapshot then services.recovery.failActive(snapshot, true, "dna_replay_verification"); return end
    local scan, scanError = slotScanner.scan(snapshot.tree, snapshot.metadataByPath)
    if not scan then services.recovery.failActive(adapter.errorValue(scanError, "Replay final slot scan failed"), true, "dna_replay_verification"); return end
    local observed = {
      modelKey = capture.modelKey,
      configIdentity = capture.selectedConfiguration,
      slots = vehicleDNANormalizer.normalizeSlots(scan),
      tuning = vehicleDNANormalizer.normalizeTuning(snapshot.variables, capture.tuning or snapshot.currentTuning),
      paints = vehicleDNANormalizer.normalizePaints(capture.paints or snapshot.paints),
    }
    local expected = util.deepCopy(active.dnaEntry.final or {})
    local stateExact = util.deepEqual(expected, observed, 1e-8)
    local environmentChanged = active.dnaEntry.environment
      and active.dnaEntry.environment.beamNGVersion ~= adapter.getGameVersion()
    local exact = stateExact and not environmentChanged
    local observedFingerprint = vehicleDNAFingerprint.fingerprint(observed)
    local fingerprintMatches = observedFingerprint ~= nil and observedFingerprint == (active.dnaEntry.fingerprints and active.dnaEntry.fingerprints.final)
    local status = exact and "exact" or (#(active.dnaDeviations or {}) > 0 and "partial" or "close")
    services.operation.finishOperation(true, "dna_replay_" .. status, "Vehicle DNA generation replay: " .. status, {
      replayStatus = status,
      dnaId = active.dnaEntry.id,
      baseSelectionFrozen = true,
      exact = exact,
      fingerprintMatches = fingerprintMatches,
      observedFingerprint = observedFingerprint,
      savedFingerprint = active.dnaEntry.fingerprints and active.dnaEntry.fingerprints.final,
      deviations = util.deepCopy(active.dnaDeviations or {}),
      safety = util.deepCopy(safetyResult),
      stateExact = stateExact,
      environmentChanged = environmentChanged,
    })
  end

  function C.completeRandomConfig(active, verificationDetails)
    if services.safety.ensureEnergyStorageFloor(active, "random_config") then return end
    local message = "Loaded " .. tostring(active.selectedConfig.name)
    local warnings = util.deepCopy(active.warnings or {})
    if active.selectedModel.isProp then
      message = message .. "; prop control is not validated"
      warnings[#warnings + 1] = "The selected prop may not provide an active controllable vehicle."
    end
    local details = {
      seed = active.seed,
      model = active.selectedModel.key,
      configuration = active.selectedConfig.key,
      configurationName = active.selectedConfig.name,
      sourceKind = active.selectedConfig.sourceKind,
      sourceLabel = active.selectedConfig.sourceLabel,
      verifiedTraits = raceManager.verifiedTraits(active.selectedModel, active.selectedConfig),
      verificationStrategy = verificationDetails and verificationDetails.strategy,
      warnings = warnings,
      energyStorages = util.deepCopy(active.energyGuardReport),
      selection = {
        kind = "new_selection", substream = active.selectionSubstream, seedSource = active.seedSource,
        reusedFromRetry = false, restoredFromRecovery = false,
        previousResultIdentity = active.previousResultIdentity,
      },
    }
    operationState.transition(runtime.state, "validating", false)
    local dnaSafe, dnaSafety = services.safety.validateFinalVehicle(active, "random_config")
    if dnaSafe == nil then return end
    if not dnaSafe then
      local decision = dnaSafety and dnaSafety.context and dnaSafety.context.decision
      if decision == validator.DECISIONS.UNKNOWN_OR_PENDING then
        services.safety.preserveUnconfirmedSafetyResult(active, dnaSafety.context.safety, "random_config")
      else
        services.recovery.failActive(dnaSafety, decision == validator.DECISIONS.INVALID_CONFIRMED, "validation")
      end
      return
    end
    if dnaSafe and services.safety.ensureEngineFluidSafety(active, "random_config", dnaSafety) then return end
    details.safety = dnaSafe and util.deepCopy(dnaSafety) or nil
    local dnaReady, dnaOrError = false, dnaSafety
    if dnaSafe then dnaReady, dnaOrError = capturePendingDNA(active, details) end
    for _, warning in ipairs(active.warnings or {}) do
      if not util.arrayContains(details.warnings, warning) then details.warnings[#details.warnings + 1] = warning end
    end
    details.dnaReady = dnaReady
    if dnaReady then details.dnaId = dnaOrError.id else
      details.warnings[#details.warnings + 1] = "Vehicle DNA capture was unavailable because final validation or capture did not complete."
      diagnosticsModule.write(runtime.diagnostics, "W", "dna_capture_failed", dnaOrError, true)
    end
    pushRecent(runtime.recentModels, active.selectedModel.key)
    pushRecent(runtime.recentConfigs, configSelector.identifier(active.selectedConfig))
    pushRecent(runtime.recentRandomCarResults, C.selectionIdentity(
      active.selectedModel.key, active.selectedConfig.path or active.selectedConfig.key
    ))
    if dnaReady then pushRecent(runtime.recentCompletedDNA, dnaOrError.id) end
    details.engineFluids = util.deepCopy(active.engineFluidReport)
    details.uncertain = active.energyGuardUncertain == true or active.engineFluidUncertain == true
    if active.nonFatalPartial == true then
      details.warnings[#details.warnings + 1] = "Additional verification was unavailable for this vehicle."
    end
    services.operation.finishOperation(true, (details.uncertain or active.nonFatalPartial == true)
        and "random_config_loaded_with_warning" or "random_config_loaded",
      message, details, "completed")
  end

  function C.completeChaos(active)
    if services.safety.ensureEnergyStorageFloor(active, "chaos") then return end
    operationState.transition(runtime.state, "validating", false)
    active.phase = "validation"
    services.operation.setLifecyclePhase(active, "final_validation", false, "chaos_final_validation")
    local safe, safetyOrError = services.safety.validateFinalVehicle(active, "chaos")
    if safe == nil then return end
    if not safe then
      local decision = safetyOrError and safetyOrError.context and safetyOrError.context.decision
      if decision == validator.DECISIONS.UNKNOWN_OR_PENDING then
        services.safety.preserveUnconfirmedSafetyResult(active, safetyOrError.context.safety, "chaos")
      else
        services.recovery.failActive(safetyOrError, decision == validator.DECISIONS.INVALID_CONFIRMED, "validation")
      end
      return
    end
    if services.safety.ensureEngineFluidSafety(active, "chaos", safetyOrError) then return end
    if active.replayGeneration then C.completeReplayGeneration(active, safetyOrError); return end
    local completionMessage
    if safetyOrError.status == "not_applicable" then
      util.appendUnique(active.warnings, "Prop safety validation is not applicable; this result does not claim a controllable vehicle.")
      completionMessage = "Chaos complete; prop control is not validated"
    end
    local removed = 0
    for _, change in ipairs(active.changes) do if change.wasRemoved then removed = removed + 1 end end
    local okReadBack, finalState = adapter.getVerificationState(
      active.vehicleId, active.backgroundTarget == true
    )
    if okReadBack and active.slotLedger then
      slotCoverageLedger.markFinalParts(active.slotLedger, finalState.parts)
    end
    local slotSummary = active.slotLedger and slotCoverageLedger.summary(active.slotLedger) or nil
    local tuningSummary = active.tuningLedger and tuningCoverageLedger.summary(active.tuningLedger) or nil
    local paintSummary = active.paintLedger and paintCoverageLedger.summary(active.paintLedger) or nil
    local verifiedTraits = raceManager.verifiedTraits(active.selectedModel, active.selectedConfig)
    local details = {
      seed = active.seed,
      model = active.selectedModel and active.selectedModel.key or active.modelKey,
      configuration = active.selectedConfig and active.selectedConfig.key,
      verifiedTraits = verifiedTraits,
      -- Scramble keeps the current car: there is no catalog choice to doubt.
      metadataUncertain = active.selectedModel ~= nil and raceManager.metadataUncertain(verifiedTraits)
        or safetyOrError.status == "uncertain",
      potentiallyUndrivable = safetyOrError.status == "uncertain"
        or safetyOrError.status == "not_applicable"
        or safetyOrError.profile == "prop" or safetyOrError.profile == "trailer"
        or safetyOrError.profile == "special" or safetyOrError.profile == "unknown",
      mutationPasses = active.pass,
      baseConfiguration = active.selectedConfig and {
        key = active.selectedConfig.key,
        name = active.selectedConfig.name,
        path = active.selectedConfig.path,
        sourceKind = active.selectedConfig.sourceKind,
        sourceLabel = active.selectedConfig.sourceLabel,
      } or nil,
      selection = {
        kind = "new_selection",
        substream = active.selectionSubstream,
        seedSource = active.seedSource,
        reusedFromRetry = active.lineupAttempt and active.lineupAttempt > 1 or false,
        restoredFromRecovery = false,
        previousResultIdentity = active.previousResultIdentity,
      },
      partsChanged = #active.changes,
      partsRemoved = removed,
      nestedPasses = active.partPassesApplied or 0,
      tuningValues = util.deepCopy(active.tuningChanges),
      paintLayers = active.paintChanges,
      stageReasons = util.deepCopy(active.stageReasons or {}),
      lifecycle = util.deepCopy(active.lastTargetMetrics),
      batchRecovery = active.batchRecovery and partBatchRecovery.metrics(active.batchRecovery) or nil,
      safety = util.deepCopy(safetyOrError),
      warnings = util.deepCopy(active.warnings),
      energyStorages = util.deepCopy(active.energyGuardReport),
      engineFluids = util.deepCopy(active.engineFluidReport),
      coverage = {
        slots = slotSummary,
        tuning = tuningSummary,
        paint = paintSummary,
        limits = util.deepCopy(active.coverageLimits),
        convergence = active.convergence and treeConvergence.metrics(active.convergence) or nil,
      },
    }
    local totalChanges = #active.changes + #active.tuningChanges + active.paintChanges
    local coveragePartial = not okReadBack
      or not active.slotLedger or not slotCoverageLedger.isComplete(active.slotLedger)
      or not active.tuningLedger or not tuningCoverageLedger.isComplete(active.tuningLedger)
      or not active.paintLedger or not paintCoverageLedger.isComplete(active.paintLedger)
      or (tuningSummary and tuningSummary.tuningRejected > 0)
      or (paintSummary and paintSummary.paintRejected > 0)
      or details.stageReasons.tuning == "tuning_capability_unavailable"
      or details.stageReasons.paint == "paint_capability_unavailable"
    local nonFatalPartial = active.energyGuardUncertain == true or active.engineFluidUncertain == true
      or active.nonFatalPartial == true
    local warningOnly = coveragePartial or nonFatalPartial
    local dnaReady, dnaOrError = capturePendingDNA(active, details)
    details.dnaReady = dnaReady
    if dnaReady then
      details.dnaId = dnaOrError.id
    else
      warningOnly = true
      details.warnings[#details.warnings + 1] = "Vehicle DNA capture was unavailable: " .. tostring(dnaOrError.message or dnaOrError.code)
      diagnosticsModule.write(runtime.diagnostics, "W", "dna_capture_failed", dnaOrError, true)
    end
    details.uncertain = nonFatalPartial or not okReadBack
    local partsLimitReason = tostring(details.stageReasons.parts or "")
    details.partialApplied = active.kind == "fullRandom" and #active.changes > 0
      and partsLimitReason:find("coverage_limit_", 1, true) == 1
    details.appliedIncomplete = details.partialApplied or nil
    details.skippedCount = (tuningSummary and tuningSummary.tuningRejected or 0)
      + (paintSummary and paintSummary.paintRejected or 0)
      + (details.stageReasons.tuning == "tuning_capability_unavailable" and 1 or 0)
      + (details.stageReasons.paint == "paint_capability_unavailable" and 1 or 0)
    details.status = warningOnly and "CompletedWithWarning" or "Completed"
    local completionCode = active.creativeOperation == "reroll_unlocked" and "reroll_unlocked_completed"
      or active.creativeOperation == "mutation" and "dna_mutation_completed" or "completed"
    if active.kind == "fullRandom" then
      completionCode = details.partialApplied and "full_random_partial_applied"
        or details.skippedCount > 0 and "full_random_completed_with_skips"
        or warningOnly and "full_random_completed_with_warning" or "full_random_completed"
    elseif active.kind == "scramble" and not active.creativeOperation then
      completionCode = details.skippedCount > 0 and "scramble_completed_with_skips"
        or warningOnly and "scramble_completed_with_warning"
        or totalChanges == 0 and "scramble_no_mutable_content" or "completed"
    end
    local creativeMessage = active.creativeOperation == "reroll_unlocked" and "Reroll Unlocked complete"
      or active.creativeOperation == "mutation" and "Vehicle DNA mutation complete" or nil
    if active.kind == "fullRandom" and active.selectedConfig then
      pushRecent(runtime.recentFullRandomBaseResults, C.selectionIdentity(
        active.selectedModel and active.selectedModel.key or active.modelKey,
        active.selectedConfig.path or active.selectedConfig.key
      ))
    end
    if dnaReady then pushRecent(runtime.recentCompletedDNA, dnaOrError.id) end
    services.operation.finishOperation(true, completionCode, creativeMessage or completionMessage or string.format(
      "%s: %d parts, %d tuning values, %d paints",
      warningOnly and "Chaos complete with warnings" or "Chaos complete",
      #active.changes, #active.tuningChanges, active.paintChanges
    ), details, details.partialApplied and "partial" or "completed")
  end

  function C.startPaint(active)
    if not operationState.isCurrent(runtime.state, active.token) then return end
    if active.recoveryOnly then services.operation.guardMutationWrite(active, "paint"); return end
    if not runtime.capabilities.scramblePaint then
      util.appendUnique(active.warnings, "Paint randomization was skipped because paint read/write capability is unavailable.")
      active.stageReasons = active.stageReasons or {}
      active.stageReasons.paint = "paint_capability_unavailable"
      active.paintLedger = paintCoverageLedger.create({}, nil, false, {
        operationId = active.operationId, targetGeneration = active.targetGeneration,
        modelKey = active.modelKey or (active.selectedModel and active.selectedModel.key),
        configIdentity = active.configIdentity,
      })
      C.completeChaos(active)
      return
    end
    if runtime.state.state ~= "painting" then
      local ok, transitionError = operationState.transition(runtime.state, "painting", false)
      if not ok then services.recovery.failActive(adapter.errorValue("state_error", transitionError), true, "paint"); return end
    end
    active.phase = "paint"
    services.operation.setLifecyclePhase(active, "applying_paint", false, "paint_planning")
    services.operation.setProgress("Applying paints", 0.90)
    local okPaints, paints = adapter.getPaints(active.vehicleId, active.backgroundTarget == true)
    if not okPaints then services.recovery.failActive(paints, true, "paint"); return end
    active.paintLedger = paintCoverageLedger.create(paints, active.lockProfileSnapshot and function(layer, field)
      return vehicleDNALocks.isPaintLocked(active.lockProfileSnapshot, layer, field)
    end or nil, true, {
      operationId = active.operationId, targetGeneration = active.targetGeneration,
      modelKey = active.modelKey or (active.selectedModel and active.selectedModel.key),
      configIdentity = active.configIdentity,
    })
    local result, changed, selectedLayers = paintRandomizer.randomize(paints, active.policy, active.rng:fork("paint"), {
      independentSubstreams = active.creativeOperation ~= nil,
      isFieldLocked = active.lockProfileSnapshot and function(layer, field)
        return vehicleDNALocks.isPaintLocked(active.lockProfileSnapshot, layer, field)
      end or nil,
    })
    paintCoverageLedger.requested(active.paintLedger, paints, result, selectedLayers)
    active.paintChanges = changed
    active.stageReasons = active.stageReasons or {}
    active.stageReasons.paint = changed > 0 and "paint_processed" or "paint_no_mutable_fields"
    diagnosticsModule.write(runtime.diagnostics, "D", "paint_randomized", {changes = changed})
    if changed > 0 then
      local okHistory, historyError = services.operation.commitHistory(active)
      if not okHistory then services.recovery.failActive(historyError, false, "paint"); return end
      services.operation.setLifecyclePhase(active, "applying_paint", false, "paint_write")
      services.operation.bindMutationPlan(active, "paint")
      local guardOk, guardError = services.operation.guardMutationWrite(active, "paint")
      if not guardOk then services.recovery.failActive(guardError, true, "paint"); return end
      local okApply, applyResult = adapter.applyPaints(
        result, active.vehicleId, active.backgroundTarget == true
      )
      if not okApply then services.recovery.failActive(applyResult, true, "paint"); return end
      services.operation.noteSuccessfulWrite(active, "paint")
      if applyResult.confirmationRequired then
        local transitioned, transitionError = operationState.transition(runtime.state, "waitingForReload", PAINT_CONFIRM_TIMEOUT)
        if not transitioned then services.recovery.failActive(adapter.errorValue("state_error", transitionError), true, "paint"); return end
        active.paintConfirmation = paintVerification.createDeferred(
          applyResult.expected, adapter.clock(), PAINT_CONFIRM_TIMEOUT, 0.1, 12
        )
        services.operation.setLifecyclePhase(active, "verifying_paint", PAINT_CONFIRM_TIMEOUT, "paint_readback")
        active.readBackStatus = "paint_readback_pending"
        active.paintConfirmation.context = operationState.captureContext(
          runtime.state, active.operationCurrentTarget
        )
        active.phase = "paint"
        diagnosticsModule.write(runtime.diagnostics, "D", "paint_confirmation_deferred", {
          strategy = active.paintConfirmation.strategy,
          reason = applyResult.readbackReason,
          timeout = PAINT_CONFIRM_TIMEOUT,
        })
        services.operation.setProgress("Confirming paint read-back", 0.93)
        return
      end
      local okReadBack, readBack = adapter.getPaints(active.vehicleId, active.backgroundTarget == true)
      if okReadBack then paintCoverageLedger.readBack(active.paintLedger, readBack) end
    else
      paintCoverageLedger.readBack(active.paintLedger, paints)
    end
    C.completeChaos(active)
  end

  local function applyTuningPass(active, snapshot, pass, onlyNew)
    services.operation.setLifecyclePhase(active, "applying_tuning", false, "tuning_pass_" .. tostring(pass))
    active.tuningDiscoverySignatures = active.tuningDiscoverySignatures or {}
    active.tuningDiscoveryOrder = active.tuningDiscoveryOrder or {}
    local signature = tuningPipeline.snapshotSignature(snapshot.variables)
    local previousPass = active.tuningDiscoverySignatures[signature]
    if previousPass then
      active.tuningDiscoveryStopReason = previousPass == pass - 1
        and "tuning_fixed_point_reached" or "tuning_discovery_cycle_detected"
      active.stageReasons = active.stageReasons or {}
      active.stageReasons.tuning = active.tuningDiscoveryStopReason
      diagnosticsModule.write(runtime.diagnostics,
        active.tuningDiscoveryStopReason == "tuning_discovery_cycle_detected" and "W" or "D",
        active.tuningDiscoveryStopReason, {pass = pass, firstSeenPass = previousPass})
      return false
    end
    if pass > active.coverageLimits.maxTuningDiscoveryPasses then
      active.tuningDiscoveryStopReason = "tuning_discovery_limit_reached"
      active.stageReasons = active.stageReasons or {}
      active.stageReasons.tuning = active.tuningDiscoveryStopReason
      util.appendUnique(active.warnings, "Tuning discovery stopped at its bounded pass limit.")
      diagnosticsModule.write(runtime.diagnostics, "W", active.tuningDiscoveryStopReason, {
        pass = pass, limit = active.coverageLimits.maxTuningDiscoveryPasses,
        variableCount = #util.sortedKeys(snapshot.variables or {}),
      }, true)
      return false
    end
    active.tuningDiscoverySignatures[signature] = pass
    active.tuningDiscoveryOrder[#active.tuningDiscoveryOrder + 1] = signature
    local tuningStarted = adapter.clock()
    local values, changes, ledger, newly, metadataChanged = tuningPipeline.plan(
      snapshot.variables, snapshot.values, active.policy, active.rng:fork("tuning:pass:" .. tostring(pass)), {
        onlyNew = onlyNew == true,
        extremeTuning = runtime.settings.extremeTuning == true,
        maxVariables = active.coverageLimits.maxTuningVariables,
        isLocked = active.lockProfileSnapshot and function(name, category, subCategory)
          return vehicleDNALocks.isTuningLocked(active.lockProfileSnapshot, name, category, subCategory)
        end or nil,
      }, active.tuningLedger, pass
    )
    local fluidValues, fluidProtection = engineFluidGuard.protectTuning(
      values, snapshot.variables, snapshot.values,
      active.safetyBaseline and active.safetyBaseline.classification
    )
    values = fluidValues
    active.engineFluidTuningProtection = fluidProtection
    for _, protected in ipairs(fluidProtection.protected or {}) do
      local matched = false
      for _, change in ipairs(changes) do
        if change.name == protected.name then
          change.selectedValue = protected.restored
          change.distribution = "critical_engine_fluid_protection"
          change.engineFluidProtection = util.deepCopy(protected)
          tuningCoverageLedger.update(ledger, change.identity, "attempted", {
            eligible = true, requested = protected.restored,
            tolerance = ledger.entries[change.identity] and ledger.entries[change.identity].tolerance,
            reason = "critical_engine_fluid_protection",
          })
          matched = true
          break
        end
      end
      if not matched then
        local variable = tuningPipeline.normalize(
          protected.name, snapshot.variables[protected.name], snapshot.values
        )
        local entry = tuningCoverageLedger.observe(ledger, variable, pass, false)
        tuningCoverageLedger.update(ledger, entry.identity, "attempted", {
          eligible = true, requested = protected.restored, tolerance = variable.tolerance,
          reason = "critical_engine_fluid_protection",
        })
        changes[#changes + 1] = {
          identity = entry.identity, name = protected.name, previousValue = variable.current,
          selectedValue = protected.restored, minimum = variable.minimum, maximum = variable.maximum,
          step = variable.step, default = variable.default, category = variable.category,
          subCategory = variable.subCategory, sourcePart = variable.sourcePart,
          distribution = "critical_engine_fluid_protection",
          engineFluidProtection = util.deepCopy(protected),
        }
      end
    end
    performanceMetrics.record(
      runtime.performanceTelemetry, "tuningDiscovery", math.max(0, (adapter.clock() - tuningStarted) * 1000)
    )
    active.tuningLedger = ledger
    active.tuningPass = pass
    active.pendingTuningChanges = changes
    for _, change in ipairs(changes) do active.tuningChanges[#active.tuningChanges + 1] = change end
    active.stageReasons = active.stageReasons or {}
    active.stageReasons.tuning = #changes > 0 and "tuning_processed" or "tuning_no_mutable_values"
    diagnosticsModule.write(runtime.diagnostics, "D", "tuning_pass_planned", {
      pass = pass, changes = #changes, newlyDiscovered = newly,
      metadataChanged = metadataChanged,
      variableDrops = active.tuningLedger.variableDrops,
      coverage = tuningCoverageLedger.summary(active.tuningLedger),
      engineFluidProtection = util.deepCopy(fluidProtection),
    })
    if #changes == 0 then return false end
    local expected = {}
    for _, change in ipairs(changes) do expected[change.name] = change.selectedValue end
    local okWait, waitError = services.operation.enterWaiting(active, "tuning", "paint", {
      vehicleId = active.vehicleId,
      modelKey = active.modelKey or (active.selectedModel and active.selectedModel.key),
      tuning = expected,
    }, pass == 1 and "Applying tuning and reloading" or "Applying newly discovered tuning", 0.85)
    if not okWait then services.recovery.failActive(waitError, true, "tuning"); return true end
    local okHistory, historyError = services.operation.commitHistory(active)
    if not okHistory then services.recovery.failActive(historyError, false, "tuning"); return true end
    services.operation.bindMutationPlan(active, "tuning")
    local guardOk, guardError = services.operation.guardMutationWrite(active, "tuning")
    if not guardOk then services.recovery.failActive(guardError, true, "tuning"); return true end
    local okApply, applyError = adapter.applyTuning(
      values, active.reloadWriteTarget and active.reloadWriteTarget.vehicleId,
      active.backgroundTarget == true
    )
    if not okApply then services.recovery.failActive(applyError, true, "tuning") end
    if okApply then services.operation.noteSuccessfulWrite(active, "tuning") end
    return true
  end

  function C.processTuningReadback(active)
    services.operation.setLifecyclePhase(active, "verifying_tuning", false, "tuning_readback")
    active.readBackStatus = "tuning_reload_pending"
    local okSnapshot, snapshot = adapter.getTuningSnapshot(
      active.vehicleId, active.backgroundTarget == true
    )
    if not okSnapshot then services.recovery.failActive(snapshot, true, "tuning_readback"); return end
    tuningCoverageLedger.readBack(active.tuningLedger, snapshot.values, active.tuningPass or 1)
    active.readBackStatus = "ready"
    active.lastAcceptedCheckpoint = "tuning_readback_confirmed"
    for _, change in ipairs(active.pendingTuningChanges or {}) do
      local entry = active.tuningLedger.entries[change.identity]
      if entry then
        change.requestedValue = entry.requested
        change.readBackValue = entry.readBack
        change.readBackStatus = entry.status
        change.clamped = entry.clamped == true
      end
    end
    local nextPass = (active.tuningPass or 1) + 1
    if applyTuningPass(active, snapshot, nextPass, true) then return end
    tuningCoverageLedger.readBack(active.tuningLedger, snapshot.values, nextPass)
    operationState.transition(runtime.state, "painting", false)
    C.startPaint(active)
  end

  function C.startTuning(active)
    if not operationState.isCurrent(runtime.state, active.token) then return end
    if active.recoveryOnly then services.operation.guardMutationWrite(active, "tuning"); return end
    if not runtime.capabilities.scrambleTuning then
      util.appendUnique(active.warnings, "Tuning randomization was skipped because tuning read/write capability is unavailable.")
      active.stageReasons = active.stageReasons or {}
      active.stageReasons.tuning = "tuning_capability_unavailable"
      active.tuningLedger.finalReadBack = true
      operationState.transition(runtime.state, "painting", false)
      C.startPaint(active)
      return
    end
    if runtime.state.state ~= "tuning" then
      local ok, transitionError = operationState.transition(runtime.state, "tuning", false)
      if not ok then services.recovery.failActive(adapter.errorValue("state_error", transitionError), true, "tuning"); return end
    end
    active.phase = "tuning"
    services.operation.setLifecyclePhase(active, "planning_tuning", false, "tuning_planning")
    local tuningBound, tuningBindReason = tuningCoverageLedger.bindContext(active.tuningLedger, {
      operationId = active.operationId, targetGeneration = active.targetGeneration,
      modelKey = active.modelKey or (active.selectedModel and active.selectedModel.key),
      configIdentity = active.configIdentity or (active.selectedConfig and (active.selectedConfig.path or active.selectedConfig.key)),
    })
    if not tuningBound then services.recovery.failActive(adapter.errorValue(tuningBindReason, "Tuning ledger target changed"), true, "tuning"); return end
    services.operation.setProgress("Applying tuning", 0.80)
    local okSnapshot, snapshot = adapter.getTuningSnapshot(
      active.vehicleId, active.backgroundTarget == true
    )
    if not okSnapshot then services.recovery.failActive(snapshot, true, "tuning"); return end
    if not applyTuningPass(active, snapshot, 1, false) then
      tuningCoverageLedger.readBack(active.tuningLedger, snapshot.values, 1)
      operationState.transition(runtime.state, "painting", false)
      C.startPaint(active)
    end
  end

  function C.processMutationPass(active)
    if not operationState.isCurrent(runtime.state, active.token) then return end
    if active.recoveryOnly then services.operation.guardMutationWrite(active, "parts"); return end
    if runtime.state.state ~= "scanning" then
      local ok, transitionError = operationState.transition(runtime.state, "scanning", false)
      if not ok then services.recovery.failActive(adapter.errorValue("state_error", transitionError), true, "parts"); return end
    end
    active.phase = "parts"
    services.operation.setLifecyclePhase(active, "planning_parts", false, "parts_scan_and_plan")
    active.coveragePass = (active.coveragePass or 0) + 1
    services.operation.setProgress(string.format("Scanning complete slot tree (pass %d)", active.coveragePass), 0.30 + math.min(active.coveragePass, 8) * 0.045)
    local scanStarted = adapter.clock()
    local okSnapshot, snapshot = adapter.getCurrentSlotSnapshot(
      active.vehicleId, active.backgroundTarget == true
    )
    if not okSnapshot then
      local readCode = type(snapshot) == "table" and snapshot.code or "parts_read_unavailable"
      local retryable = readCode == "missing_parts_tree" or readCode == "parts_read_unavailable"
        or readCode == "temporarily_unreadable"
        or readCode == "config_read_unavailable" or readCode == "no_active_vehicle"
      if retryable then
        local now = runtime.time.realMonotonicTime
        active.readRetry = active.readRetry or {
          firstAt = now,
          deadline = now + math.min(READ_RETRY_TIMEOUT, active.waitTimeout or WAIT_TIMEOUT),
          count = 0,
        }
        active.readRetry.count = active.readRetry.count + 1
        active.readRetry.lastCode = readCode
        active.readRetry.lastAt = now
        if now < active.readRetry.deadline then
          active.treeRescanAt = now + READ_RETRY_INTERVAL
          active.treeRescanContext = operationState.captureContext(runtime.state, active.operationCurrentTarget)
          services.operation.setProgress("Waiting for the target parts tree to become readable", runtime.progress.value)
          diagnosticsModule.write(runtime.diagnostics, "W", "parts_read_retry", {
            code = readCode,
            attempt = active.readRetry.count,
            deadline = active.readRetry.deadline,
            target = util.deepCopy(active.operationCurrentTarget),
          })
          return
        end
        snapshot = adapter.errorValue("parts_read_unavailable", "The target parts tree remained unavailable after bounded retries", {
          sourceCode = readCode,
          attempts = active.readRetry.count,
          elapsed = math.max(0, now - active.readRetry.firstAt),
        })
        if type(active.kind) == "string" and active.kind:sub(1, 3) ~= "dna" then
          active.nonFatalPartial = true
          active.preserveCurrentResult = true
          active.stageReasons.parts = "parts_tree_unavailable_warning"
          util.appendUnique(active.warnings, "The parts tree remained unreadable; the current stable vehicle was preserved without fallback.")
          active.slotLedger.limitReason = "parts_tree_unavailable"
          slotCoverageLedger.markFinalParts(active.slotLedger, {})
          diagnosticsModule.write(runtime.diagnostics, "W", "parts_tree_unavailable_nonfatal", {
            error = snapshot, target = util.deepCopy(active.operationCurrentTarget),
          }, true)
          operationState.transition(runtime.state, "tuning", false)
          C.startTuning(active)
          return
        end
      end
      services.recovery.failActive(snapshot, active.destructiveStarted, "parts")
      return
    end
    active.readRetry = nil
    local scan, scanError = slotScanner.scan(snapshot.tree, snapshot.metadataByPath)
    local scanDuration = math.max(0, adapter.clock() - scanStarted)
    active.slotScanDuration = (active.slotScanDuration or 0) + scanDuration
    performanceMetrics.record(runtime.performanceTelemetry, "treeScanning", scanDuration * 1000)
    if not scan then services.recovery.failActive(adapter.errorValue(scanError, "Could not scan the current parts tree"), active.destructiveStarted, "parts"); return end
    if active.lastTreeSignature ~= scan.signature then
      active.lastTreeSignature = scan.signature
      services.operation.noteProgress(active, "batch", "parts_tree_changed")
    end
    active.lastScanMetrics = util.deepCopy(scan.metrics)
    if active.coveragePass == 1 then
      active.coverageLimits = coverageLimits.derive(scan.metrics)
      active.convergence.limits = active.coverageLimits
    end
    local ledgerContext = {
      operationId = active.operationId,
      targetGeneration = active.targetGeneration,
      modelKey = active.modelKey or (active.selectedModel and active.selectedModel.key),
      configIdentity = active.configIdentity or (active.selectedConfig and (active.selectedConfig.path or active.selectedConfig.key))
        or (active.originalState and active.originalState.selectedConfiguration),
    }
    local slotBound, slotBindReason = slotCoverageLedger.bindContext(active.slotLedger, ledgerContext)
    if not slotBound then services.recovery.failActive(adapter.errorValue(slotBindReason, "Slot ledger target changed"), true, "parts"); return end
    local discoveredBefore = #(active.slotLedger.order or {})
    slotCoverageLedger.observeScan(active.slotLedger, ledgerContext, scan, active.coveragePass)
    active.slotLedger.reloadsUsed = active.reloadCount or 0
    local graph = validator.buildGraph(scan, services.safety.safetyContext(active, snapshot), {
      allowMissingParts = active.policy and active.policy.allowMissingParts == true,
      evidence = services.safety.safetyEvidence(active, snapshot),
    })
    if not active.safetyBaseline then active.safetyBaseline = util.deepCopy(graph) end
    local safetyResult = validator.validateGraph(graph, active.safetyBaseline, active.policy.protectCriticalParts)
    safetyResult = services.safety.layerSafety(active, safetyResult, snapshot)
    active.safetyResult = safetyResult
    local safetyAction, safetyActionDetails = safetyGate.observe(
      active.partsSafetyGate, safetyResult, runtime.time.realMonotonicTime,
      active.settings and active.settings.allowPartialResult == true
    )
    if safetyAction == "retry" then
      active.treeRescanAt = safetyActionDetails.retryAt
      active.treeRescanContext = operationState.captureContext(runtime.state, active.operationCurrentTarget)
      diagnosticsModule.write(runtime.diagnostics, "D", "safety_tree_retry_scheduled", {
        attempt = safetyActionDetails.attempt, maxAttempts = safetyActionDetails.maxAttempts,
        reason = safetyActionDetails.reason,
      })
      services.operation.setProgress("Waiting for current safety evidence", 0.44)
      return
    elseif safetyAction == "unconfirmed" then
      services.safety.preserveUnconfirmedSafetyResult(active, safetyResult, "parts")
      return
    elseif safetyAction == "accept_partial" then
      active.nonFatalPartial = true
      util.appendUnique(active.warnings, "Parts safety remained uncertain; partial-result policy preserved the bounded result.")
    elseif safetyAction == "accept_warning" then
      active.nonFatalPartial = true
      util.appendUnique(active.warnings, "The stable parts result was accepted with warnings by the selected chaos policy.")
    elseif safetyAction == "policy_rejected" then
      local ruleId = safetyResult.safetyReasons and safetyResult.safetyReasons.acceptance
        or safetyResult.chaosAcceptance or "policy_requirements_not_satisfied"
      services.recovery.failActive(adapter.errorValue("rejected_by_chaos_policy",
        "The stable parts result does not satisfy the selected chaos policy", {
          policyProfile = active.domain == "race" and runtime.lineup.current
            and runtime.lineup.current.preset or "Chaos",
          ruleId = ruleId,
          severity = "error",
          decision = "REJECT",
          evidence = util.deepCopy(safetyResult),
          runtimeIntegrity = safetyResult.runtimeIntegrity,
          drivability = safetyResult.drivability,
          chaosAcceptance = safetyResult.chaosAcceptance,
        }), false, "validation")
      return
    end
    local protectionFailures = safetyResult.failures
    if safetyAction == "invalid_confirmed" then
      local persistent, persistenceReason = vehicleStabilizer.observeTreeIssue(
        active.treeStabilizer, services.recovery.safetyFailureFingerprint(protectionFailures)
      )
      if not persistent then
        active.treeRescanAt = adapter.clock() + 0.05
        active.treeRescanContext = operationState.captureContext(runtime.state, active.operationCurrentTarget)
        diagnosticsModule.write(runtime.diagnostics, "W", "tree_validation_deferred", {
          reason = persistenceReason,
          failures = protectionFailures,
          metrics = vehicleStabilizer.metrics(active.treeStabilizer),
        })
        services.operation.setProgress("Waiting for a coherent parts tree", 0.44)
        return
      end
      local repairing, criticalRepairReason = services.recovery.attemptCriticalRepair(
        active, snapshot, scan, protectionFailures, "parts"
      )
      if repairing then return end
      if active.currentBatch then
        local recovering, recoveryReason = services.recovery.attemptPartBatchRollback(active, "critical_state_invalid")
        if recovering then return end
        diagnosticsModule.write(runtime.diagnostics, "E", "part_batch_recovery_exhausted", {
          reason = recoveryReason, recovery = partBatchRecovery.metrics(active.batchRecovery),
        }, true)
      end
      services.recovery.failActive(adapter.errorValue("critical_state_invalid", "Critical or required parts are missing after reload", {
        failures = protectionFailures,
        criticalRepairReason = criticalRepairReason,
        destructiveRollbackAuthorized = safetyResult.destructiveRollbackAuthorized == true,
      }), safetyResult.destructiveRollbackAuthorized == true, "validation")
      return
    end
    vehicleStabilizer.observeTreeIssue(active.treeStabilizer, nil)
    active.treeRescanAt = nil
    if active.currentBatch then
      active.partPassesApplied = (active.partPassesApplied or 0) + 1
      for _, decision in ipairs(active.currentBatch) do
        if decision.selectedPart and decision.selectedPart ~= "" then
          local recorded, successDetails = contentIndex.recordSuccess(runtime.index, "part", {
            modelKey = active.modelKey or (active.selectedModel and active.selectedModel.key),
            slotPath = decision.slotPath,
            candidate = decision.selectedPart,
          }, os.time())
          if recorded then diagnosticsModule.write(runtime.diagnostics, "D", "part_candidate_success", successDetails) end
        end
      end
      active.currentBatch = nil
      active.batchRecovery.currentBatch = nil
      local acceptedOk, acceptedSnapshot = adapter.captureCurrentState(
        "accepted_generated_checkpoint", active.seed, active.vehicleId,
        active.backgroundTarget == true
      )
      if acceptedOk then
        baselineSemantics.acceptGenerated(active.baselines, acceptedSnapshot, {
          phase = "parts", pass = active.pass, targetGeneration = active.targetGeneration,
        })
        active.operationCurrentSnapshot = util.deepCopy(acceptedSnapshot)
      end
    end
    local eligible = slotScanner.eligiblePaths(active.previousScan, scan, active.deferredPaths, active.mutatedPaths)
    active.previousScan = scan
    active.deferredPaths = {}
    operationState.transition(runtime.state, "mutating", false)
    local modelKey = active.modelKey or (active.selectedModel and active.selectedModel.key)
    local planningStarted = adapter.clock()
    local partsGenerator = active.creativeOperation and active.rng:fork("parts") or active.rng:fork("parts:" .. active.pass)
    local tree, decisions = mutationEngine.plan(scan, eligible, active.policy, partsGenerator, {
      passNumber = active.pass,
      isBlacklisted = function(slot, candidate)
        local configKey = active.selectedConfig and active.selectedConfig.key
          or active.originalState and active.originalState.selectedConfiguration
        if partBatchRecovery.isQuarantined(active.batchRecovery, modelKey, configKey, slot.path, candidate) then
          return true, "part_candidate_quarantined"
        end
        local allowed, reason = contentIndex.isCandidateEligible(runtime.index, {
          modelKey = modelKey,
          slotPath = slot.path,
          candidate = candidate,
        })
        return not allowed, reason
      end,
      independentSubstreams = active.creativeOperation ~= nil,
      categoryForSlot = vehicleDNALocks.classifySlot,
      isLocked = active.lockProfileSnapshot and function(slot)
        return vehicleDNALocks.isSlotLocked(active.lockProfileSnapshot, slot)
      end or nil,
    })
    local attemptOk, attemptSnapshot = adapter.captureCurrentState(
      "current_mutation_attempt", active.seed, active.vehicleId,
      active.backgroundTarget == true
    )
    if attemptOk then baselineSemantics.beginAttempt(active.baselines, attemptSnapshot, {pass = active.pass}) end
    local planningDuration = math.max(0, adapter.clock() - planningStarted)
    active.mutationPlanningDuration = (active.mutationPlanningDuration or 0) + planningDuration
    performanceMetrics.record(runtime.performanceTelemetry, "mutationPlanning", planningDuration * 1000)
    local actual = {}
    local ancestors = {}
    local deferred = 0
    local rejected = 0
    local protected = 0
    for _, decision in ipairs(decisions) do
      local observedSlot = scan.byPath and scan.byPath[decision.slotPath]
      if observedSlot then
        slotCoverageLedger.classifyDecision(active.slotLedger, ledgerContext, observedSlot, decision, active.coveragePass)
      end
      if not decision.skipped and decision.selectedPart ~= decision.previousPart then
        actual[#actual + 1] = decision
        active.changes[#active.changes + 1] = decision
        ancestors[#ancestors + 1] = decision.slotPath
        active.mutatedPaths[decision.slotPath] = true
      elseif decision.deferred then
        deferred = deferred + 1
        active.deferredPaths[decision.slotPath] = true
      elseif decision.reason == "candidate_blacklisted" or decision.reason == "candidate_suspect_suppressed" then
        rejected = rejected + 1
      elseif decision.protected then
        protected = protected + 1
      end
      if decision.locked and active.replayGeneration and active.replayLockPolicy == "current" then
        services.operation.addDNADeviation(active, {
          phase = "generation",
          reason = "replay_current_lock_preserved",
          savedPath = decision.slotPath,
          expected = "generated_part_decision",
          actual = decision.previousPart,
        })
      end
    end
    diagnosticsModule.write(runtime.diagnostics, "D", "mutation_pass", {
      pass = active.coveragePass,
      slotsScanned = #scan.slots,
      ancestorsChanged = ancestors,
      descendantsDeferred = deferred,
      candidatesRejected = rejected,
      protectedSubstitutions = protected,
      actualChanges = #actual,
      reloadReason = #actual > 0 and "coherent_parts_batch" or "none",
      scanMetrics = scan.metrics,
      safetyProfile = graph.profile,
      safetyStatus = safetyResult.status,
      changes = actual,
      coverage = slotCoverageLedger.summary(active.slotLedger),
    })
    local slotSummary = slotCoverageLedger.summary(active.slotLedger)
    local converged = treeConvergence.observe(active.convergence, {
      signature = scan.signature,
      discovered = slotSummary.slotsDiscovered,
      pending = slotSummary.slotsUnresolved,
      newDescendants = math.max(0, slotSummary.slotsDiscovered - discoveredBefore),
      pendingRetries = active.batchRecovery.currentBatch and 1 or 0,
      changesApplied = #actual,
    })
    local convergenceMetrics = treeConvergence.metrics(active.convergence)
    local limitReason = coverageLimits.exceeded(active.coverageLimits, {
      passesUsed = active.coveragePass,
      reloadsUsed = active.reloadCount or 0,
      noProgressPasses = convergenceMetrics.noProgressPasses,
      slotsDiscovered = slotSummary.slotsDiscovered,
      candidateAttempts = slotSummary.slotsAttempted,
      startedAt = active.startedAt,
    }, adapter.clock())
    if limitReason then
      active.slotLedger.limitReason = limitReason
      active.convergence.limitReason = limitReason
      active.warnings[#active.warnings + 1] = "Slot coverage stopped at safety limit: " .. limitReason
      active.stageReasons.parts = "coverage_limit_" .. limitReason
      operationState.transition(runtime.state, "tuning", false)
      C.startTuning(active)
      return
    end
    if #actual == 0 then
      if converged then
        active.slotLedger.converged = true
        active.stageReasons.parts = "tree_converged"
        operationState.transition(runtime.state, "tuning", false)
        C.startTuning(active)
        return
      end
      operationState.transition(runtime.state, "scanning", false)
      active.treeRescanAt = adapter.clock() + 0.05
      active.treeRescanContext = operationState.captureContext(runtime.state, active.operationCurrentTarget)
      services.operation.setProgress("Confirming slot-tree convergence", 0.74)
      return
    end

    if (active.partsReloadCount or 0) >= (active.reloadBudget and active.reloadBudget.hardLimit or 4) then
      active.reloadBudget.hardLimitReached = true
      active.nonFatalPartial = true
      active.slotLedger.limitReason = "parts_reload_hard_limit"
      active.convergence.limitReason = "parts_reload_hard_limit"
      active.stageReasons.parts = "coverage_limit_parts_reload_hard_limit"
      util.appendUnique(active.warnings, "Part mutation stopped at the bounded reload limit; the last coherent result was preserved.")
      operationState.transition(runtime.state, "tuning", false)
      C.startTuning(active)
      return
    end

    local expectedParts = {}
    for _, decision in ipairs(actual) do expectedParts[decision.slotPath] = decision.selectedPart end
    active.reloadBudget.coherentBatchCount = (active.reloadBudget.coherentBatchCount or 0) + 1
    active.reloadBudget.largestCoherentBatch = math.max(
      active.reloadBudget.largestCoherentBatch or 0, #actual
    )
    active.reloadBudget.plannedPartWrites = (active.reloadBudget.plannedPartWrites or 0) + #actual
    active.reloadBudget.perWriteReloadsPrevented =
      (active.reloadBudget.perWriteReloadsPrevented or 0) + math.max(0, #actual - 1)
    active.currentBatch = util.deepCopy(actual)
    partBatchRecovery.beginBatch(active.batchRecovery, {
      modelKey = modelKey,
      configKey = active.selectedConfig and active.selectedConfig.key
        or active.originalState and active.originalState.selectedConfiguration,
      pass = active.pass,
      treeBefore = snapshot.tree,
      changes = actual,
    })
    local applyingLabel = active.pass > 1
      and string.format("Applying nested part pass %d", active.pass)
      or "Applying part pass 1"
    local okWait, waitError = services.operation.enterWaiting(active, "parts", "mutation", {
      vehicleId = active.vehicleId,
      modelKey = modelKey,
      parts = expectedParts,
    }, applyingLabel, 0.48 + math.min(active.pass, 5) * 0.06)
    if not okWait then services.recovery.failActive(waitError, true, "parts"); return end
    local okHistory, historyError = services.operation.commitHistory(active)
    if not okHistory then services.recovery.failActive(historyError, false, "parts"); return end
    services.operation.bindMutationPlan(active, "parts")
    local guardOk, guardError = services.operation.guardMutationWrite(active, "parts")
    if not guardOk then services.recovery.failActive(guardError, true, "parts"); return end
    local okApply, applyError = adapter.applyPartsTree(
      tree, active.reloadWriteTarget and active.reloadWriteTarget.vehicleId,
      active.backgroundTarget == true
    )
    if not okApply then services.recovery.failActive(applyError, true, "parts"); return end
    services.operation.noteSuccessfulWrite(active, "parts")
    services.operation.setProgress(string.format("Reloading after part pass %d", active.pass), 0.51 + math.min(active.pass, 5) * 0.06)
  end

  function C.startSpawnOperation(kind, context)
    local okBegin, activeOrError = services.operation.beginOperation(kind, context)
    if not okBegin then
      services.operation.setResult(false, activeOrError.code, activeOrError.message)
      publishState()
      return false
    end
    local active = applyCreativeContext(activeOrError, context)
    local okIndex, indexError = services.content.ensureIndex()
    if not okIndex then services.recovery.failActive(indexError, false, "index"); return false end
    if runtime.state.state ~= "selecting" then
      local ok, transitionError = operationState.transition(runtime.state, "selecting", false)
      if not ok then services.recovery.failActive(adapter.errorValue("state_error", transitionError), false, "selection"); return false end
    end
    active.phase = "selection"
    services.operation.setLifecyclePhase(active, "selecting", false, "vehicle_selection")
    services.operation.setProgress("Selecting vehicle", 0.15)
    local model, config, selectionError = C.chooseConfiguration(active)
    if not model then services.recovery.failActive(selectionError, false, "selection"); return false end
    active.selectedModel = model
    active.selectedConfig = config
    active.modelKey = model.key
    active.configIdentity = adapter.prepareConfigExpectation(config)
    diagnosticsModule.write(runtime.diagnostics, "D", "configuration_selected", {
      model = model.key,
      configuration = config.key,
      source = config.sourceKind,
      sourceLabel = config.sourceLabel,
      sourceStrategy = config.sourceStrategy,
      seed = active.seed,
      fairness = runtime.settings.selectionFairness,
    })
    local okCapture, captureError = services.operation.captureOriginal(active)
    if not okCapture then services.recovery.failActive(captureError, false, "selection"); return false end
    operationState.transition(runtime.state, "spawning", false)
    services.operation.setLifecyclePhase(active, "issuing_spawn", false, "vehicle_spawn_request")
    local okWait, waitError = services.operation.enterWaiting(active, "spawn", kind, {
      modelKey = model.key,
      configIdentity = active.configIdentity,
    }, "Loading configuration: " .. tostring(config.name), 0.22)
    if not okWait then services.recovery.failActive(waitError, false, "spawn"); return false end
    local okHistory, historyError = services.operation.commitHistory(active)
    if not okHistory then services.recovery.failActive(historyError, false, "spawn"); return false end
    local okReplace, replaceResult = services.operation.issueReplacement(active, model.key, config.path or config.key, "spawn")
    if not okReplace then
      local unsafeCorrelation = services.operation.isUnsafeCorrelationFailure(replaceResult)
      services.recovery.failActive(replaceResult, not unsafeCorrelation, unsafeCorrelation and "lifecycle" or "spawn")
      return false
    end
    return true
  end

  function C.startScramble(context)
    local okBegin, activeOrError = services.operation.beginOperation("scramble", context)
    if not okBegin then
      services.operation.setResult(false, activeOrError.code, activeOrError.message)
      publishState()
      return false
    end
    local active = applyCreativeContext(activeOrError, context)
    if not runtime.capabilities.scramble then
      services.recovery.failActive(adapter.errorValue("missing_parts_write", "This BeamNG build cannot read and write hierarchical parts"), false, "parts")
      return false
    end
    local okModel, modelKey = adapter.getCurrentModelKey(active.vehicleId)
    if not okModel then services.recovery.failActive(modelKey, false, "parts"); return false end
    active.modelKey = modelKey
    local okCapture, captureError = services.operation.captureOriginal(active)
    if not okCapture then services.recovery.failActive(captureError, false, "parts"); return false end
    operationState.transition(runtime.state, "scanning", false)
    C.processMutationPass(active)
    return true
  end

  function C.startUndo()
    initialize()
    if runtime.state.busy or (runtime.stress and runtime.stress.active) then
      services.operation.setResult(false, "busy", "Wait for the current operation before using Undo")
      publishState()
      return false
    end
    if not runtime.capabilities.undo then
      services.operation.setResult(false, "undo_unsupported", "Vehicle replacement confirmation is unavailable")
      publishState()
      return false
    end
    local entry = historyModule.peek(runtime.history)
    if not entry then
      services.operation.setResult(false, "undo_unavailable", "There is no previous Chaos Randomizer state to restore")
      publishState()
      return false
    end
    local okCurrent, currentId = adapter.getCurrentVehicleId()
    if not okCurrent or currentId ~= entry.vehicleId then
      services.operation.setResult(false, "undo_context_mismatch", "Undo is only available for the vehicle context that created the history entry")
      publishState()
      return false
    end
    if runtime.state.state ~= "idle" then operationState.reset(runtime.state) end
    local ok, token = operationState.begin(runtime.state, "undo", entry.vehicleId, WAIT_TIMEOUT)
    if not ok then return false end
    runtime.active = {
      token = token,
      kind = "undo",
      phase = "undo",
      seed = entry.seed,
      originalState = entry,
      originalVehicleId = entry.vehicleId,
      vehicleId = entry.vehicleId,
      destructiveStarted = true,
      startedAt = adapter.clock(),
      reloadCount = 0,
      operationId = runtime.state.operationId,
      operationGeneration = runtime.state.operationGeneration,
      phaseGeneration = runtime.state.phaseGeneration,
      targetGeneration = runtime.state.targetGeneration,
      recoveryOnly = false,
      lastAcceptedCheckpoint = "operation_started",
      domain = "chaos",
    }
    local undoDomainContext, undoDomainError = domainOperations.begin(runtime.domainOperations, {
      domain = "chaos",
      operationId = runtime.state.operationId,
      action = "undo",
      sourceVehicleId = entry.vehicleId,
      seed = entry.seed,
      createdAt = runtime.time.realMonotonicTime,
    })
    if not undoDomainContext then
      operationState.finish(runtime.state, "failed", undoDomainError)
      runtime.active = nil
      services.operation.setResult(false, undoDomainError, "Undo could not acquire its Chaos operation context")
      publishState()
      return false
    end
    runtime.active.domainContext = undoDomainContext
    runtime.active.domainGeneration = undoDomainContext.generation
    runtime.active.callbackToken = services.operation.domainCallbackToken(runtime.active, "operation")
    domainOperations.ownVehicle(runtime.domainOperations, entry.vehicleId, {
      domain = "chaos",
      operationId = undoDomainContext.operationId,
      generation = undoDomainContext.generation,
      role = "player_source",
      managed = false,
      created = false,
      accepted = false,
    })
    runtime.active.operationContext = operationContextModule.create(
      runtime.state, token, runtime.time.realMonotonicTime, {
        domain = "chaos",
        action = "undo",
        generation = undoDomainContext.generation,
        sourceVehicleId = entry.vehicleId,
      }
    )
    local undoLogicalTarget = {
      modelKey = entry.modelKey,
      configKey = configVerification.stableKey(entry.selectedConfiguration),
    }
    operationContextModule.beginLogicalTarget(
      runtime.active.operationContext, runtime.state, undoLogicalTarget, runtime.time.realMonotonicTime
    )
    runtime.active.operationCurrentTarget = util.deepCopy(operationContextModule.bindInitial(
      runtime.active.operationContext, runtime.state, {
        vehicleId = entry.vehicleId,
        modelKey = entry.modelKey,
        configKey = entry.selectedConfiguration,
        source = "undo_source",
        coherentTargetRead = true,
      }, runtime.time.realMonotonicTime
    ))
    runtime.active.logicalTarget = util.deepCopy(runtime.active.operationContext.logicalTarget)
    runtime.active.targetOwnershipConfirmed = true
    runtime.lastSeed = entry.seed
    operationState.transition(runtime.state, "spawning", false)
    local okWait, waitError = services.operation.enterWaiting(runtime.active, "undo", "undo", {
      modelKey = entry.modelKey,
      configKey = entry.selectedConfiguration,
      parts = adapter.flattenChosenParts(entry.partsTree),
      tuning = entry.tuning,
      paints = entry.paints,
    }, "Restoring the previous vehicle", 0.35)
    if not okWait then services.recovery.failActive(waitError, false, "undo"); return false end
    local okReplace, replaceResult = services.operation.issueReplacement(runtime.active, entry.modelKey, entry.config, "undo")
    if not okReplace then services.recovery.failActive(replaceResult, false, "undo"); return false end
    return true
  end

  function C.processPaintConfirmation()
    local active = runtime.active
    if not active or not active.paintConfirmation then return false end
    local confirmation = active.paintConfirmation
    local now = runtime.time.realMonotonicTime
    if active.recoveryOnly then
      active.paintConfirmation = nil
      services.operation.guardMutationWrite(active, "paint_confirmation")
      return true
    end
    local okObserved, observed = adapter.getVerificationState(
      active.vehicleId, active.backgroundTarget == true
    )
    local validContext, contextReason = operationState.validateContinuation(
      runtime.state, confirmation.context or {}, okObserved and services.operation.targetDescriptor(observed) or nil
    )
    if not validContext then
      active.paintConfirmation = nil
      diagnosticsModule.write(runtime.diagnostics, "E", contextReason, {
        source = "paint_confirmation",
        recoveryOnly = active.recoveryOnly == true,
      }, true)
      return true
    end
    if paintVerification.shouldCheck(confirmation, now) then
      paintVerification.recordAttempt(confirmation, now)
      local verified, reason = adapter.verifyPaints(
        confirmation.expected, active.vehicleId, active.backgroundTarget == true
      )
      diagnosticsModule.write(runtime.diagnostics, verified and "D" or "W", "paint_confirmation_attempt", {
        strategy = confirmation.strategy,
        attempt = confirmation.attempts,
        verified = verified,
        reason = reason,
        elapsed = now - confirmation.startedAt,
      })
      if verified then
        active.paintConfirmation = nil
        active.readBackStatus = "ready"
        active.lastAcceptedCheckpoint = "paint_readback_confirmed"
        local okPaints, paints = adapter.getPaints(active.vehicleId, active.backgroundTarget == true)
        if okPaints and active.paintLedger then paintCoverageLedger.readBack(active.paintLedger, paints) end
        if active.kind == "dnaRestoreExact" or active.kind == "dnaRestoreCompatible" then
          services.dna.validateDNAFinal(active)
        else
          C.completeChaos(active)
        end
        return true
      end
    end
    if paintVerification.expired(confirmation, now) then
      active.paintConfirmation = nil
      local isDNA = active.kind == "dnaRestoreExact" or active.kind == "dnaRestoreCompatible"
      services.recovery.failActive(adapter.errorValue(isDNA and "dna_paint_apply_unconfirmed" or "paint_apply_unconfirmed", "Paint write was not confirmed within the bounded read-back window", {
        strategy = confirmation.strategy,
        attempts = confirmation.attempts,
        elapsed = now - confirmation.startedAt,
      }), true, isDNA and "dna_paint" or "paint")
      return true
    end
    return true
  end

  return C
end

return M
