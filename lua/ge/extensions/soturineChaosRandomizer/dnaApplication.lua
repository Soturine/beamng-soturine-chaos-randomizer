-- Applies a Vehicle DNA to the current vehicle: exact and compatible restore,
-- seed replay and mutation, from the base replacement to the final readback.

local diagnosticsModule = require("ge/extensions/soturineChaosRandomizer/diagnostics")
local mutationPolicy = require("ge/extensions/soturineChaosRandomizer/mutationPolicy")
local operationState = require("ge/extensions/soturineChaosRandomizer/operationState")
local paintVerification = require("ge/extensions/soturineChaosRandomizer/paintVerification")
local rngModule = require("ge/extensions/soturineChaosRandomizer/rng")
local slotScanner = require("ge/extensions/soturineChaosRandomizer/slotScanner")
local util = require("ge/extensions/soturineChaosRandomizer/util")
local validator = require("ge/extensions/soturineChaosRandomizer/validator")
local vehicleDNACompatibility = require("ge/extensions/soturineChaosRandomizer/vehicleDNACompatibility")
local vehicleDNAFingerprint = require("ge/extensions/soturineChaosRandomizer/vehicleDNAFingerprint")
local vehicleDNALocks = require("ge/extensions/soturineChaosRandomizer/vehicleDNALocks")
local vehicleDNAMutations = require("ge/extensions/soturineChaosRandomizer/vehicleDNAMutations")
local vehicleDNAPassBudget = require("ge/extensions/soturineChaosRandomizer/vehicleDNAPassBudget")
local vehicleDNARestore = require("ge/extensions/soturineChaosRandomizer/vehicleDNARestore")
local vehicleDNASchema = require("ge/extensions/soturineChaosRandomizer/vehicleDNASchema")
local vehicleDNAStorage = require("ge/extensions/soturineChaosRandomizer/vehicleDNAStorage")

local M = {}

function M.create(ctx)
  local C = {}
  local runtime = ctx.runtime
  local adapter = ctx.adapter
  local garage = ctx.garage
  local ensureEnergyStorageFloor = ctx.ensureEnergyStorageFloor
  local preserveUnconfirmedSafetyResult = ctx.preserveUnconfirmedSafetyResult
  local initialize = ctx.initialize
  local setResult = ctx.setResult
  local publishState = ctx.publishState
  local setProgress = ctx.setProgress
  local setLifecyclePhase = ctx.setLifecyclePhase
  local beginOperation = ctx.beginOperation
  local captureOriginal = ctx.captureOriginal
  local enterWaiting = ctx.enterWaiting
  local issueReplacement = ctx.issueReplacement
  local chooseConfiguration = ctx.chooseConfiguration
  local bindMutationPlan = ctx.bindMutationPlan
  local guardMutationWrite = ctx.guardMutationWrite
  local noteSuccessfulWrite = ctx.noteSuccessfulWrite
  local commitHistory = ctx.commitHistory
  local safetyContext = ctx.safetyContext
  local validateFinalVehicle = ctx.validateFinalVehicle
  local completeReplayGeneration = ctx.completeReplayGeneration
  local processMutationPass = ctx.processMutationPass
  local addDNADeviation = ctx.addDNADeviation
  local failActive = ctx.failActive
  local finishOperation = ctx.finishOperation
  local restoreTimeout = ctx.restoreTimeout
  local paintConfirmTimeout = ctx.paintConfirmTimeout

  function C.startVehicleDNABaseOperation(entry, registryReport, purpose, confirmPartial, creativeContext)
    local kind = purpose == "replay" and "dnaReplayGeneration"
      or purpose == "mutation" and "dnaMutation"
      or (purpose == "restore_exact" and "dnaRestoreExact" or "dnaRestoreCompatible")
    local okBegin, activeOrError = beginOperation(kind, {operationTimeout = restoreTimeout})
    if not okBegin then setResult(false, activeOrError.code, activeOrError.message); publishState(); return false end
    local active = activeOrError
    active.seed = entry.generation.seed
    active.rng = rngModule.new(active.seed)
    active.phase = "dna_registry_preflight"
    active.dnaEntry = entry
    active.dnaMode = purpose == "restore_exact" and "exact"
      or purpose == "restore_compatible" and "compatible"
      or purpose == "mutation" and "exact" or "replay"
    active.replayGeneration = purpose == "replay"
    active.confirmPartial = confirmPartial == true
    active.policy = mutationPolicy.fromSettings(entry.generation and entry.generation.settings or runtime.settings)
    if purpose == "replay" then
      creativeContext = type(creativeContext) == "table" and creativeContext or {}
      active.replayLockPolicy = creativeContext.lockPolicy or "original"
      active.lockProfileSnapshot = vehicleDNALocks.normalize(creativeContext.lockProfile)
    elseif purpose == "mutation" then
      creativeContext = type(creativeContext) == "table" and creativeContext or {}
      active.creativeOperation = creativeContext.creativeOperation or "mutation"
      active.captureOperation = entry.generation.operation
      active.seed = creativeContext.seed
      active.rng = rngModule.new(active.seed)
      active.policy = mutationPolicy.fromSettings(creativeContext.settings)
      active.lockProfileSnapshot = vehicleDNALocks.normalize(creativeContext.lockProfile)
      active.pendingLineage = util.deepCopy(creativeContext.lineage)
      active.mutationStrength = creativeContext.strength
      active.allowModelChange = creativeContext.allowModelChange == true
    end
    active.dnaReport = registryReport
    active.dnaDeviations = {}
    active.dnaDeviationKeys = {}
    for _, deviation in ipairs(registryReport.deviations or {}) do addDNADeviation(active, deviation) end
    active.dnaAppliedParts = {}
    active.dnaExpectedTuning = {}
    active.dnaExpectedPaints = {}
    active.dnaPass = 1
    active.modelKey = entry.base.modelKey
    active.baseConfirmed = false
    local resolvedConfig = registryReport.configuration and registryReport.configuration.resolvedPath
      or entry.base.configPath or entry.base.configKey
    for _, model in ipairs(runtime.index.models or {}) do
      if model.key == entry.base.modelKey then active.selectedModel = model; break end
    end
    for _, config in ipairs(runtime.index.allConfigs or {}) do
      if config.modelKey == entry.base.modelKey and (
        config.path == resolvedConfig or config.key == (registryReport.configuration and registryReport.configuration.resolvedKey)
      ) then active.selectedConfig = config; break end
    end
    active.selectionContext = {strategy = "saved_base_frozen", modelKey = entry.base.modelKey, config = resolvedConfig}
    local okCapture, captureError = captureOriginal(active)
    if not okCapture then failActive(captureError, false, "dna_registry_preflight"); return false end
    operationState.transition(runtime.state, "spawning", false)
    local configIdentity = {
      modelKey = entry.base.modelKey,
      key = entry.base.configKey,
      path = entry.base.configPath,
      registryIdentity = entry.base.configKey ~= nil,
    }
    local okWait, waitError = enterWaiting(active, "dna_base_spawn", "dna_target_preflight", {
      modelKey = entry.base.modelKey,
      configIdentity = configIdentity,
    }, "Loading saved Vehicle DNA base", 0.18)
    if not okWait then failActive(waitError, false, "dna_base_spawn"); return false end
    local okHistory, historyError = commitHistory(active)
    if not okHistory then failActive(historyError, false, "dna_base_spawn"); return false end
    local okReplace, replaceError = issueReplacement(active, entry.base.modelKey, resolvedConfig, "dna_base_spawn")
    if not okReplace then failActive(replaceError, true, "dna_base_spawn"); return false end
    return true
  end

  function C.replayVehicleDNAGeneration(id, lockPolicy)
    initialize()
    if runtime.state.busy then return false end
    local entry = vehicleDNAStorage.find(runtime.dna.library, id)
    if not entry then setResult(false, "dna_not_found", "Vehicle DNA entry was not found"); publishState(); return false end
    if tonumber(entry.generation and entry.generation.generatorVersion) ~= vehicleDNASchema.GENERATOR_VERSION then
      setResult(false, "dna_replay_generator_unsupported", "This Vehicle DNA generator version cannot replay generation stages")
      publishState()
      return false
    end
    local operation = entry.generation and entry.generation.operation
    if operation ~= "randomConfig" and operation ~= "scramble" and operation ~= "fullRandom" then
      setResult(false, "dna_replay_operation_unsupported", "This Vehicle DNA operation cannot be replayed")
      publishState()
      return false
    end
    local preflightOk, report = garage.preflightVehicleDNA(id, "compatible")
    if not preflightOk or not report or report.registryStatus == "registry_incompatible" then return false end
    runtime.dna.selectedId = id
    lockPolicy = lockPolicy == "current" and "current" or "original"
    local lockProfile = lockPolicy == "current" and runtime.settings.lockProfile or entry.lockProfile
    return C.startVehicleDNABaseOperation(entry, report, "replay", true, {lockPolicy = lockPolicy, lockProfile = lockProfile})
  end

  function C.replayVehicleDNA(id)
    return C.replayVehicleDNAGeneration(id, "original")
  end

  function C.mutateVehicleDNA(id, strength, options)
    initialize()
    if runtime.state.busy then return false end
    local entry = vehicleDNAStorage.find(runtime.dna.library, id)
    if not entry then setResult(false, "dna_not_found", "Vehicle DNA entry was not found"); publishState(); return false end
    if not vehicleDNAMutations.validateStrength(strength) then
      setResult(false, "mutation_strength_invalid", "Mutation strength must be small, medium, or wild"); publishState(); return false
    end
    options = type(options) == "table" and options or {}
    local index = math.max(1, math.floor(tonumber(options.mutationIndex) or vehicleDNAMutations.nextIndex(runtime.dna.library, id)))
    local seed, seedError = vehicleDNAMutations.deriveSeed(entry.generation.seed, entry.id, index, strength)
    if not seed then setResult(false, seedError, "Mutation seed could not be derived"); publishState(); return false end
    local lineage, lineageError = vehicleDNAMutations.lineage(entry, index, strength, "mutation")
    if not lineage then setResult(false, lineageError, "Mutation lineage limit reached"); publishState(); return false end
    lineage.mutationSeed = seed
    local mutationSettings = vehicleDNAMutations.settingsForStrength(entry.generation.settings, strength)
    local preflightOk, report = garage.preflightVehicleDNA(id, "compatible")
    if not preflightOk or not report or report.registryStatus == "registry_incompatible" then return false end
    runtime.dna.selectedId = id
    return C.startVehicleDNABaseOperation(entry, report, "mutation", true, {
      seed = seed,
      settings = mutationSettings,
      lockProfile = runtime.settings.lockProfile,
      lineage = lineage,
      strength = strength,
      allowModelChange = strength == "wild" and not vehicleDNALocks.requiresModel(runtime.settings.lockProfile),
    })
  end

  function C.restoreVehicleDNA(id, mode, confirmPartial)
    initialize()
    if runtime.state.busy then return false end
    mode = mode == "compatible" and "compatible" or "exact"
    local entry = vehicleDNAStorage.find(runtime.dna.library, id)
    if not entry then setResult(false, "dna_not_found", "Vehicle DNA entry was not found"); publishState(); return false end
    local preflightOk, report = garage.preflightVehicleDNA(id, mode)
    if not preflightOk or type(report) ~= "table" then return false end
    if report.registryStatus == "registry_incompatible" or report.status == "incompatible" then return false end
    if mode == "exact" and report.status ~= "exact" and report.status ~= "target_inspection_required" then
      setResult(false, "dna_registry_preflight_incompatible", "Restore Exact registry preflight is incompatible", report)
      publishState(); return false
    end
    if mode == "compatible" and report.status == "partial" and confirmPartial ~= true then
      setResult(false, "dna_partial_authorization_required", "Restore Compatible requires authorization for a partial result", report)
      publishState()
      return false
    end
    return C.startVehicleDNABaseOperation(entry, report, mode == "exact" and "restore_exact" or "restore_compatible", confirmPartial)
  end

  function C.runDNATargetPreflight(active)
    active.phase = "dna_target_preflight"
    setProgress("Inspecting loaded Vehicle DNA target", 0.24)
    local environment, environmentError = garage.dnaEnvironment(active.dnaEntry)
    if not environment then failActive(environmentError, true, "dna_target_preflight"); return end
    environment.baseLoaded = true
    local inspectionMode = active.creativeOperation and "compatible"
      or active.dnaMode == "exact" and "exact" or "compatible"
    local report = vehicleDNACompatibility.evaluate(active.dnaEntry, environment, inspectionMode)
    active.dnaTargetReport = report
    runtime.dna.preflight = report
    for _, deviation in ipairs(report.deviations or {}) do addDNADeviation(active, deviation) end
    diagnosticsModule.write(runtime.diagnostics, "I", "dna_target_preflight", report, true)
    if (report.status == "target_inspection_required" and not active.creativeOperation) or report.status == "incompatible" then
      failActive(adapter.errorValue("dna_target_preflight_incompatible", "Loaded Vehicle DNA target is incompatible", {report = report}), true, "dna_target_preflight")
      return
    end
    if active.dnaMode == "exact" and not active.creativeOperation and report.status ~= "exact" then
      failActive(adapter.errorValue("dna_target_preflight_incompatible", "Restore Exact target inspection found differences", {report = report}), true, "dna_target_preflight")
      return
    end
    if report.status == "partial" and active.dnaMode ~= "replay" and not active.confirmPartial then
      failActive(adapter.errorValue("dna_partial_authorization_required", "Partial target restore was not authorized", {report = report}), true, "dna_target_preflight")
      return
    end
    active.dnaTargetStatus = report.status
    if active.replayGeneration then
      if active.dnaEntry.generation.operation == "randomConfig" then
        local transitioned, transitionError = operationState.transition(runtime.state, "validating", false)
        if not transitioned then failActive(adapter.errorValue("state_error", transitionError), true, "dna_replay_verification"); return end
        local safe, safetyOrError = validateFinalVehicle(active, "dna_replay")
        if safe == nil then return end
        if not safe then
          local decision = safetyOrError and safetyOrError.context and safetyOrError.context.decision
          if decision == validator.DECISIONS.UNKNOWN_OR_PENDING then
            preserveUnconfirmedSafetyResult(active, safetyOrError.context.safety, "dna_replay_verification")
          else
            failActive(safetyOrError, decision == validator.DECISIONS.INVALID_CONFIRMED, "dna_replay_verification")
          end
          return
        end
        completeReplayGeneration(active, safetyOrError)
      else
        active.pass = 1
        active.previousScan = nil
        active.deferredPaths = {}
        active.mutatedPaths = {}
        operationState.transition(runtime.state, "scanning", false)
        processMutationPass(active)
      end
      return
    end
    operationState.transition(runtime.state, "scanning", false)
    C.processDNAParts(active)
  end

  function C.processDNAParts(active)
    if not operationState.isCurrent(runtime.state, active.token) then return end
    if active.recoveryOnly then guardMutationWrite(active, "dna_parts"); return end
    active.phase = "dna_parts"
    local okSnapshot, snapshot = adapter.getCurrentSlotSnapshot(
      active.vehicleId, active.backgroundTarget == true
    )
    if not okSnapshot then failActive(snapshot, true, "dna_parts"); return end
    local scan, scanError = slotScanner.scan(snapshot.tree, snapshot.metadataByPath)
    if not scan then failActive(adapter.errorValue(scanError, "Vehicle DNA parts scan failed"), true, "dna_parts"); return end
    if not active.safetyBaseline then
      active.safetyBaseline = validator.buildGraph(scan, safetyContext(active, snapshot), {
        allowMissingParts = active.policy and active.policy.allowMissingParts == true,
      })
    end
    local tree, batch, issues = vehicleDNARestore.planPartsPass(active.dnaEntry, scan, active.dnaMode)
    for _, issue in ipairs(issues or {}) do addDNADeviation(active, issue) end
    if not tree then
      failActive(adapter.errorValue("dna_parts_incompatible", "Saved Vehicle DNA parts are unavailable", {issues = issues}), true, "dna_parts")
      return
    end
    local scanState = {}
    for _, slot in ipairs(scan.slots or {}) do scanState[#scanState + 1] = {path = slot.path, partName = slot.currentPart} end
    local scanFingerprint = vehicleDNAFingerprint.fingerprint(scanState)
    if not active.dnaPassBudget then
      active.dnaPassBudget = vehicleDNAPassBudget.create(
        active.dnaEntry.metrics and active.dnaEntry.metrics.maxDepth,
        scan.metrics and scan.metrics.maxDepth,
        active.startedAt,
        restoreTimeout
      )
    end
    local progressOk, progressReason = vehicleDNAPassBudget.observe(active.dnaPassBudget, scanFingerprint, #batch, adapter.clock())
    if not progressOk then
      failActive(adapter.errorValue(progressReason, "Vehicle DNA restore stopped because the parts tree did not make bounded progress", {
        pass = active.dnaPassBudget.pass, passLimit = active.dnaPassBudget.passLimit,
        pending = #batch, scanFingerprint = scanFingerprint,
      }), true, "dna_parts")
      return
    end
    if #batch == 0 then
      operationState.transition(runtime.state, "tuning", false)
      C.startDNATuning(active)
      return
    end
    operationState.transition(runtime.state, "mutating", false)
    local expected = {}
    for _, change in ipairs(batch) do
      expected[change.slotPath] = change.selectedPart
      active.dnaAppliedParts[change.slotPath] = change.selectedPart
    end
    active.currentBatch = util.deepCopy(batch)
    local okWait, waitError = enterWaiting(active, "dna_parts", "dna_parts", {
      vehicleId = active.vehicleId, modelKey = active.dnaEntry.final.modelKey, parts = expected,
    }, "Restoring Vehicle DNA parts", 0.25 + math.min(active.dnaPass / active.dnaPassBudget.passLimit, 1) * 0.42)
    if not okWait then failActive(waitError, true, "dna_parts"); return end
    bindMutationPlan(active, "dna_parts")
    local guardOk, guardError = guardMutationWrite(active, "dna_parts")
    if not guardOk then failActive(guardError, true, "dna_parts"); return end
    local okApply, applyError = adapter.applyPartsTree(
      tree, active.reloadWriteTarget and active.reloadWriteTarget.vehicleId,
      active.backgroundTarget == true
    )
    if not okApply then failActive(applyError, true, "dna_parts"); return end
    noteSuccessfulWrite(active, "dna_parts")
    active.dnaPass = active.dnaPass + 1
  end

  function C.startDNATuning(active)
    if active.recoveryOnly then guardMutationWrite(active, "dna_tuning"); return end
    active.phase = "dna_tuning"
    if not runtime.capabilities.scrambleTuning then
      if active.dnaMode == "exact" and #(active.dnaEntry.final.tuning or {}) > 0 then
        failActive(adapter.errorValue("dna_tuning_capability_missing", "Restore Exact requires tuning read/write capability"), true, "dna_tuning")
        return
      end
      addDNADeviation(active, {phase = "execution", reason = "tuning_capability_missing"})
      operationState.transition(runtime.state, "painting", false)
      C.startDNAPaint(active)
      return
    end
    local okSnapshot, snapshot = adapter.getTuningSnapshot(
      active.vehicleId, active.backgroundTarget == true
    )
    if not okSnapshot then failActive(snapshot, true, "dna_tuning"); return end
    local values, issues = vehicleDNARestore.tuningValues(active.dnaEntry, snapshot.variables, active.dnaMode)
    active.dnaExpectedTuning = util.deepCopy(values)
    for _, issue in ipairs(issues) do
      issue.phase = issue.phase or "execution"
      addDNADeviation(active, issue)
    end
    if active.dnaMode == "exact" and #issues > 0 then
      failActive(adapter.errorValue("dna_tuning_incompatible", "Restore Exact tuning preconditions changed", {issues = issues}), true, "dna_tuning")
      return
    end
    if next(values) == nil then operationState.transition(runtime.state, "painting", false); C.startDNAPaint(active); return end
    local okWait, waitError = enterWaiting(active, "dna_tuning", "dna_paint", {
      vehicleId = active.vehicleId, modelKey = active.dnaEntry.final.modelKey, tuning = values,
    }, "Restoring Vehicle DNA tuning", 0.76)
    if not okWait then failActive(waitError, true, "dna_tuning"); return end
    bindMutationPlan(active, "dna_tuning")
    local guardOk, guardError = guardMutationWrite(active, "dna_tuning")
    if not guardOk then failActive(guardError, true, "dna_tuning"); return end
    local okApply, applyError = adapter.applyTuning(
      values, active.reloadWriteTarget and active.reloadWriteTarget.vehicleId,
      active.backgroundTarget == true
    )
    if not okApply then failActive(applyError, true, "dna_tuning"); return end
    noteSuccessfulWrite(active, "dna_tuning")
  end

  function C.startDNAPaint(active)
    if active.recoveryOnly then guardMutationWrite(active, "dna_paint"); return end
    active.phase = "dna_paint"
    local saved = active.dnaEntry.final.paints or {}
    if #saved == 0 then C.validateDNAFinal(active); return end
    if not runtime.capabilities.scramblePaint then
      if active.dnaMode == "exact" then failActive(adapter.errorValue("dna_paint_capability_missing", "Restore Exact requires paint read/write capability"), true, "dna_paint"); return end
      addDNADeviation(active, {phase = "execution", reason = "paint_capability_missing"})
      C.validateDNAFinal(active)
      return
    end
    local okPaints, current = adapter.getPaints(active.vehicleId, active.backgroundTarget == true)
    if not okPaints then failActive(current, true, "dna_paint"); return end
    local payload = util.deepCopy(saved)
    if active.dnaMode == "exact" and #current ~= #saved then
      failActive(adapter.errorValue("dna_paint_layer_mismatch", "Restore Exact paint layer count changed", {expected = #saved, actual = #current}), true, "dna_paint")
      return
    elseif active.dnaMode == "compatible" and #payload > #current then
      while #payload > #current do table.remove(payload) end
      addDNADeviation(active, {phase = "execution", reason = "paint_layers_omitted", expected = #saved, actual = #current})
    end
    if #payload == 0 then C.validateDNAFinal(active); return end
    setLifecyclePhase(active, "applying_paint", false, "dna_paint_write")
    bindMutationPlan(active, "dna_paint")
    local guardOk, guardError = guardMutationWrite(active, "dna_paint")
    if not guardOk then failActive(guardError, true, "dna_paint"); return end
    local okApply, applyResult = adapter.applyPaints(
      payload, active.vehicleId, active.backgroundTarget == true
    )
    if not okApply then failActive(applyResult, true, "dna_paint"); return end
    noteSuccessfulWrite(active, "dna_paint")
    active.dnaExpectedPaints = payload
    if applyResult.confirmationRequired then
      operationState.transition(runtime.state, "waitingForReload", paintConfirmTimeout)
      active.paintConfirmation = paintVerification.createDeferred(applyResult.expected, adapter.clock(), paintConfirmTimeout, 0.1, 12)
      setLifecyclePhase(active, "verifying_paint", paintConfirmTimeout, "dna_paint_readback")
      active.paintConfirmation.context = operationState.captureContext(
        runtime.state, active.operationCurrentTarget
      )
      setProgress("Confirming Vehicle DNA paint read-back", 0.91)
      return
    end
    C.validateDNAFinal(active)
  end

  function C.validateDNAFinal(active)
    if ensureEnergyStorageFloor(active, "dna_validation") then return end
    active.phase = "dna_validation"
    -- A check that found the parts still loading comes back here in the same state.
    if runtime.state.state ~= "validating" then
      local transitioned, transitionError = operationState.transition(runtime.state, "validating", false)
      if not transitioned then
        failActive(adapter.errorValue("state_error", transitionError), true, "dna_validation")
        return
      end
    end
    local safe, safetyOrError = validateFinalVehicle(active, "dna_validation")
    if safe == nil then return end
    if not safe then
      local decision = safetyOrError and safetyOrError.context and safetyOrError.context.decision
      if decision == validator.DECISIONS.UNKNOWN_OR_PENDING then
        preserveUnconfirmedSafetyResult(active, safetyOrError.context.safety, "dna_validation")
      else
        failActive(adapter.errorValue("dna_validation_failed", "Restored Vehicle DNA failed safety validation", {
          cause = safetyOrError, decision = decision,
        }), decision == validator.DECISIONS.INVALID_CONFIRMED, "dna_validation")
      end
      return
    end

    active.dnaSafetyResult = util.deepCopy(safetyOrError)
    C.verifyDNAFinal(active)
  end

  local function continueCreativeFromParent(active, capture, scan)
    local lockReport = vehicleDNALocks.preflight(
      active.lockProfileSnapshot,
      active.dnaEntry.final.modelKey,
      capture.selectedConfiguration,
      scan
    )
    if not lockReport.valid then
      failActive(adapter.errorValue("creative_lock_unresolved", "Creative locks do not resolve on the parent final state", {
        lockReport = lockReport,
      }), true, "creative_lock_preflight")
      return
    end
    active.parentFinalState = util.deepCopy(capture)
    active.parentFinalRestored = true
    active.dnaMode = nil
    active.dnaAppliedParts = nil
    active.dnaExpectedTuning = nil
    active.dnaExpectedPaints = nil
    active.dnaPassBudget = nil
    active.pass = 1
    active.previousScan = nil
    active.deferredPaths = {}
    active.mutatedPaths = {}
    active.safetyBaseline = nil
    active.modelKey = active.dnaEntry.final.modelKey
    if active.allowModelChange then
      operationState.transition(runtime.state, "selecting", false)
      active.excludeModelKey = active.dnaEntry.final.modelKey
      local model, config, selectionError = chooseConfiguration(active)
      active.excludeModelKey = nil
      if not model then failActive(selectionError, true, "creative_selection"); return end
      active.selectedModel = model
      active.selectedConfig = config
      active.modelKey = model.key
      active.configIdentity = adapter.prepareConfigExpectation(config)
      operationState.transition(runtime.state, "spawning", false)
      local okWait, waitError = enterWaiting(active, "spawn", "creativeMutationSpawn", {
        modelKey = model.key,
        configIdentity = active.configIdentity,
      }, "Loading Wild mutation vehicle", 0.28)
      if not okWait then failActive(waitError, true, "creative_selection"); return end
      local okReplace, replaceError = issueReplacement(active, model.key, config.path or config.key, "spawn")
      if not okReplace then failActive(replaceError, true, "creative_selection"); return end
      return
    end
    operationState.transition(runtime.state, "scanning", false)
    processMutationPass(active)
  end

  function C.verifyDNAFinal(active)
    active.phase = "dna_final_verification"
    setProgress("Verifying restored Vehicle DNA", 0.96)
    local okCapture, capture = adapter.captureCurrentState(
      active.kind, active.seed, active.vehicleId, active.backgroundTarget == true
    )
    if not okCapture then failActive(capture, true, "dna_final_verification"); return end
    local okSnapshot, snapshot = adapter.getCurrentSlotSnapshot(
      active.vehicleId, active.backgroundTarget == true
    )
    if not okSnapshot then failActive(snapshot, true, "dna_final_verification"); return end
    local scan, scanError = slotScanner.scan(snapshot.tree, snapshot.metadataByPath)
    if not scan then failActive(adapter.errorValue(scanError, "Vehicle DNA final verification scan failed"), true, "dna_final_verification"); return end
    local failures = {}
    for _, saved in ipairs(active.dnaEntry.final.slots or {}) do
      local current = vehicleDNACompatibility.resolveSlot(saved, scan, active.dnaEntry.final.modelKey)
      if active.dnaMode == "exact" then
        if not current or current.currentPart ~= saved.partName then failures[#failures + 1] = {path = saved.path, reason = "slot_readback_mismatch"} end
      elseif current then
        local available = saved.partName == "" or current.currentPart == saved.partName
        for _, candidate in ipairs(current.candidates or {}) do
          if candidate == saved.partName then available = true; break end
        end
        if available and current.currentPart ~= saved.partName then
          failures[#failures + 1] = {path = current.path, reason = "compatible_slot_readback_mismatch"}
        end
      end
    end
    local expectedTuning = active.dnaMode == "exact" and {} or active.dnaExpectedTuning
    if active.dnaMode == "exact" then
      for _, saved in ipairs(active.dnaEntry.final.tuning or {}) do
        expectedTuning[saved.name] = active.energyGuardOverrides and active.energyGuardOverrides[saved.name]
          or saved.value
      end
    end
    for name, expected in pairs(expectedTuning or {}) do
      local actual = tonumber(capture.tuning and capture.tuning[name])
      if not actual or math.abs(actual - expected) > 1e-8 then
        failures[#failures + 1] = {
          name = name,
          reason = "tuning_readback_mismatch",
          expected = expected,
          actual = actual,
        }
      end
    end
    if active.dnaMode == "compatible" and #(active.dnaExpectedPaints or {}) > 0 then
      local paintsMatch, paintReason = paintVerification.compare(active.dnaExpectedPaints, capture.paints or {})
      if not paintsMatch then failures[#failures + 1] = {reason = paintReason or "compatible_paint_readback_mismatch"} end
    end
    if active.dnaMode == "exact" then
      local paintsMatch, paintReason = paintVerification.compare(active.dnaEntry.final.paints or {}, capture.paints or {})
      if not paintsMatch or #(active.dnaEntry.final.paints or {}) ~= #(capture.paints or {}) then
        failures[#failures + 1] = {reason = paintReason or "paint_readback_mismatch"}
      end
      if #scan.slots ~= #(active.dnaEntry.final.slots or {}) then failures[#failures + 1] = {reason = "slot_topology_mismatch"} end
    end
    if #failures > 0 then
      failActive(adapter.errorValue("dna_final_verification_failed", "Restored Vehicle DNA diverged during final verification", {failures = failures}), true, "dna_final_verification")
      return
    end
    if active.creativeOperation == "mutation" or active.creativeOperation == "reroll_unlocked" then
      continueCreativeFromParent(active, capture, scan)
      return
    end
    local status = active.dnaMode == "exact" and "exact" or (#active.dnaDeviations > 0 and "partial" or "compatible")
    finishOperation(true, "dna_restore_" .. status, "Vehicle DNA restored: " .. status, {
      restoreStatus = status, dnaId = active.dnaEntry.id, deviations = util.deepCopy(active.dnaDeviations),
      exact = status == "exact", verified = true, safety = util.deepCopy(active.dnaSafetyResult),
      energyStorages = util.deepCopy(active.energyGuardReport),
    })
  end

  return C
end

return M
