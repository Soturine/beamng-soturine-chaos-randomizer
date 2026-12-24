-- The life of one operation: begin, phases, waits, replacement of the vehicle, guarded
-- writes, cancel and the single terminal step. Exactly one operation runs at a time.

local baselineSemantics = require("ge/extensions/soturineChaosRandomizer/baselineSemantics")
local configVerification = require("ge/extensions/soturineChaosRandomizer/configVerification")
local contentIndex = require("ge/extensions/soturineChaosRandomizer/contentIndex")
local coverageLimits = require("ge/extensions/soturineChaosRandomizer/coverageLimits")
local diagnosticsModule = require("ge/extensions/soturineChaosRandomizer/diagnostics")
local domainOperations = require("ge/extensions/soturineChaosRandomizer/runtime/domainOperations")
local historyModule = require("ge/extensions/soturineChaosRandomizer/history")
local historyTransaction = require("ge/extensions/soturineChaosRandomizer/historyTransaction")
local lifecycle = require("ge/extensions/soturineChaosRandomizer/lifecycle")
local managedRegistry = require("ge/extensions/soturineChaosRandomizer/managedVehicleRegistry")
local mutationPolicy = require("ge/extensions/soturineChaosRandomizer/mutationPolicy")
local operationContextModule = require("ge/extensions/soturineChaosRandomizer/runtime/operationContext")
local operationOutcome = require("ge/extensions/soturineChaosRandomizer/operationOutcome")
local operationState = require("ge/extensions/soturineChaosRandomizer/operationState")
local paintCoverageLedger = require("ge/extensions/soturineChaosRandomizer/paintCoverageLedger")
local partBatchRecovery = require("ge/extensions/soturineChaosRandomizer/partBatchRecovery")
local performanceMetrics = require("ge/extensions/soturineChaosRandomizer/performanceMetrics")
local progressWatchdog = require("ge/extensions/soturineChaosRandomizer/progressWatchdog")
local raceFocusGuard = require("ge/extensions/soturineChaosRandomizer/raceFocusGuard")
local raceManager = require("ge/extensions/soturineChaosRandomizer/raceManager")
local rngModule = require("ge/extensions/soturineChaosRandomizer/rng")
local safetyGate = require("ge/extensions/soturineChaosRandomizer/safetyGate")
local settingsModule = require("ge/extensions/soturineChaosRandomizer/settings")
local slotCoverageLedger = require("ge/extensions/soturineChaosRandomizer/slotCoverageLedger")
local spawnAdapter = require("ge/extensions/soturineChaosRandomizer/spawnApiAdapter")
local stabilityLimits = require("ge/extensions/soturineChaosRandomizer/runtime/stabilityLimits")
local stressRunner = require("ge/extensions/soturineChaosRandomizer/stressRunner")
local treeConvergence = require("ge/extensions/soturineChaosRandomizer/treeConvergence")
local tuningCoverageLedger = require("ge/extensions/soturineChaosRandomizer/tuningCoverageLedger")
local uiPublisher = require("ge/extensions/soturineChaosRandomizer/uiPublisher")
local util = require("ge/extensions/soturineChaosRandomizer/util")
local vehicleDNACompatibility = require("ge/extensions/soturineChaosRandomizer/vehicleDNACompatibility")
local vehicleDNAStorage = require("ge/extensions/soturineChaosRandomizer/vehicleDNAStorage")
local vehicleRecovery = require("ge/extensions/soturineChaosRandomizer/vehicleRecovery")
local vehicleStabilizer = require("ge/extensions/soturineChaosRandomizer/vehicleStabilizer")
local vehicleTargetTracker = require("ge/extensions/soturineChaosRandomizer/vehicleTargetTracker")

local M = {}

function M.create(ctx)
  local C = {}
  -- Other coordinators are looked up when called: they are created in turn.
  local services = ctx.services
  local runtime = ctx.runtime
  local adapter = ctx.adapter
  local publishState = ctx.publishState
  local WAIT_TIMEOUT = ctx.WAIT_TIMEOUT
  local initialize = ctx.initialize

  function C.ensureOperationContext(active)
    if not active.operationContext then
      active.operationContext = operationContextModule.create(
        runtime.state, active.token, runtime.time.realMonotonicTime, {
          domain = active.domain,
          action = active.kind,
          generation = active.domainGeneration,
          expectedSlot = active.expectedSlot,
          expectedLogicalTarget = active.logicalTarget,
          sourceVehicleId = active.originalVehicleId,
        }
      )
    else
      operationContextModule.sync(active.operationContext, runtime.state)
    end
    return active.operationContext
  end

  function C.addDNADeviation(active, deviation)
    if type(deviation) ~= "table" then return end
    active.dnaDeviationKeys = active.dnaDeviationKeys or {}
    local key = vehicleDNACompatibility.deviationKey(deviation)
    if active.dnaDeviationKeys[key] then return end
    active.dnaDeviationKeys[key] = true
    active.dnaDeviations[#active.dnaDeviations + 1] = util.deepCopy(deviation)
  end

  function C.operationDomain(kind, context)
    context = type(context) == "table" and context or {}
    if context.domain == "chaos" or context.domain == "race" or context.domain == "garage" then
      return context.domain
    end
    if context.lineupIndex ~= nil then return "race" end
    if type(kind) == "string" and kind:sub(1, 3) == "dna" then return "garage" end
    return "chaos"
  end

  function C.domainCallbackToken(active, kind, values)
    if not active or not active.domainContext then return nil end
    return domainOperations.callbackToken(active.domainContext, kind, values)
  end

  function C.reapOwnedOrphans(active, reason)
    if not active or not active.domainContext then return {removed = {}, failed = {}, skipped = {}} end
    local started = adapter.clock()
    local result = domainOperations.reap(
      runtime.domainOperations, spawnAdapter.deleteVehicle,
      {
        domain = active.domain, operationId = active.domainContext.operationId,
        now = adapter.clock(), clock = adapter.clock, budgetMs = 1, maxItems = 8,
      }
    )
    local elapsedMs = math.max(0, (adapter.clock() - started) * 1000)
    performanceMetrics.record(runtime.performanceTelemetry, "ownershipCleanup", elapsedMs)
    performanceMetrics.record(runtime.performanceTelemetry, "orphanReaper", elapsedMs)
    if #result.removed > 0 or #result.failed > 0 then
      diagnosticsModule.write(runtime.diagnostics, #result.failed == 0 and "I" or "W", "orphan_cleanup", {
        domain = active.domain, operationId = active.domainContext.operationId,
        reason = reason, cleanupResult = result,
      }, true)
    end
    return result
  end

  local function overallProgress(active, phaseProgress)
    return raceManager.overallProgress(runtime.lineup.current, active and active.lineupIndex, phaseProgress)
  end

  function C.setProgress(_, value)
    local active = runtime.active
    local phase = active and (active.lifecyclePhase or active.phase) or runtime.state.phase or "idle"
    local phaseProgress = util.clamp(value or 0, 0, 1)
    local overall = overallProgress(active, phaseProgress)
    local sameOperation = runtime.progress.operationId == runtime.state.operationId
    local sameRace = active and active.lineupIndex and runtime.progress.raceId == runtime.lineup.current.id
    if sameOperation or sameRace then overall = math.max(runtime.progress.overallProgress or 0, overall) end
    runtime.progress = {
      operationId = runtime.state.operationId,
      raceId = active and active.lineupIndex and runtime.lineup.current.id or nil,
      phase = phase,
      phaseProgress = phaseProgress,
      overallProgress = overall,
      value = overall,
      pass = active and active.pass or nil,
      attempt = active and (active.retryCount or active.configRetryCount) or nil,
      slotId = active and active.expectedSlot or nil,
      label = phase,
    }
    uiPublisher.mark(runtime.uiPublisher, "progressDirty")
    services.publisher.publishProgress(false)
  end

  function C.noteProgress(active, kind, reason)
    if active and active.progressWatchdog then
      local semantic = progressWatchdog.note(
        active.progressWatchdog, kind, reason, runtime.time.realMonotonicTime
      )
      if semantic and active.domainContext then
        active.domainContext.semanticProgressSequence =
          (active.domainContext.semanticProgressSequence or 0) + 1
      end
    end
  end

  function C.setLifecyclePhase(active, phase, timeout, reason)
    local phaseChanged = active and active.lifecyclePhase ~= phase
    if phaseChanged then
      if active.lifecyclePhase and active.phaseStartedAt then
        active.phaseTimings = active.phaseTimings or {}
        active.phaseTimings[active.lifecyclePhase] = (active.phaseTimings[active.lifecyclePhase] or 0)
          + math.max(0, runtime.time.realMonotonicTime - active.phaseStartedAt)
      end
      active.phaseStartedAt = runtime.time.realMonotonicTime
      active.phaseStartedSimulationAt = runtime.time.simulationTime
    end
    local ok, phaseError = operationState.setPhase(runtime.state, phase, timeout, reason)
    if ok then
      if active then
        active.lifecyclePhase = phase
        active.phaseGeneration = runtime.state.phaseGeneration
        if active.domainContext then
          domainOperations.setPhase(active.domainContext, phase, "active")
        end
        if active.progressWatchdog then
          progressWatchdog.setPhase(active.progressWatchdog, phase, runtime.time.realMonotonicTime)
          progressWatchdog.setDeadlines(
            active.progressWatchdog,
            runtime.state.deadline,
            runtime.state.operationDeadline
          )
        end
        if active.lineupIndex and runtime.lineup.current then
          local racePhase = phase == "selecting" and "selecting_vehicle"
            or phase == "issuing_spawn" and "spawning_vehicle"
            or (phase == "tracking_target_identity" or phase == "stabilizing_tree") and "binding_vehicle"
            or (phase == "final_validation") and "validating"
            or (phase == "planning_parts" or phase == "applying_parts" or phase == "waiting_parts_reload"
              or phase == "planning_tuning" or phase == "applying_tuning" or phase == "waiting_tuning_reload"
              or phase == "applying_paint" or phase == "verifying_paint") and "randomizing"
          if racePhase then
            raceManager.setPhase(
              runtime.lineup.current, active.lineupIndex, racePhase, runtime.progress.phaseProgress
            )
          end
        end
      end
      if phaseChanged then C.noteProgress(active, "phase", reason or phase) end
    end
    return ok, phaseError
  end

  function C.targetDescriptor(state)
    if type(state) ~= "table" then return nil end
    return {
      vehicleId = state.vehicleId,
      modelKey = state.modelKey,
      configKey = configVerification.stableKey(
        state.configKey or state.selectedConfiguration
          or (state.configIdentity and state.configIdentity.path)
      ),
    }
  end

  function C.bindMutationPlan(active, stage)
    local expected = util.deepCopy(active.reloadWriteTarget or active.operationCurrentTarget or {
      vehicleId = active.vehicleId,
      modelKey = active.modelKey or (active.selectedModel and active.selectedModel.key),
    })
    local context = operationState.captureContext(runtime.state, expected)
    active.operationMutationPlan = {
      stage = stage,
      operationId = context.operationId,
      operationToken = context.operationToken,
      operationGeneration = context.operationGeneration,
      phaseGeneration = context.phaseGeneration,
      targetGeneration = context.targetGeneration,
      expectedTarget = expected,
    }
    return active.operationMutationPlan
  end

  function C.guardMutationWrite(active, stage)
    if not active or active.recoveryOnly then
      local code = "recovery_target_received_stale_mutation"
      if active then
        diagnosticsModule.write(runtime.diagnostics, "E", code, {
          stage = stage,
          recoveryOnly = true,
          operationId = runtime.state.operationId,
          targetGeneration = runtime.state.targetGeneration,
        }, true)
      end
      return false, adapter.errorValue(code, "A stale mutation was blocked from the recovery target")
    end
    local plan = active.operationMutationPlan
    if type(plan) ~= "table" or plan.stage ~= stage then
      return false, adapter.errorValue("mutation_plan_unbound", "Mutation write has no current transaction binding", {stage = stage})
    end
    local expectedVehicleId = active.reloadWriteTarget and active.reloadWriteTarget.vehicleId
      or active.operationCurrentTarget and active.operationCurrentTarget.vehicleId or active.vehicleId
    local okObserved, observedOrError = adapter.getVerificationState(
      expectedVehicleId, active.backgroundTarget == true
    )
    if not okObserved then return false, observedOrError end
    local observed = C.targetDescriptor(observedOrError)
    local valid, reason = operationState.validateContinuation(runtime.state, plan, observed)
    if not valid then
      diagnosticsModule.write(runtime.diagnostics, "E", reason, {
        stage = stage,
        expected = util.deepCopy(plan.expectedTarget),
        observed = observed,
        recoveryOnly = active.recoveryOnly == true,
      }, true)
      return false, adapter.errorValue(reason, "A stale or wrong-target mutation write was blocked", {
        stage = stage, expected = plan.expectedTarget, observed = observed,
      })
    end
    return true
  end

  function C.noteSuccessfulWrite(active, stage)
    active.lastAcceptedCheckpoint = stage .. "_write_confirmed"
    C.noteProgress(active, "write", stage .. "_write_confirmed")
  end

  function C.setResult(success, code, message, details)
    runtime.lastResult = {
      success = success == true,
      code = code,
      message = message,
      details = util.deepCopy(details or {}),
      timestamp = os.time(),
    }
  end

  local function validateTerminalVehicleCardinality(active)
    if not active or type(adapter.worldVehicleIds) ~= "function" or not active.domainContext then return true, {} end
    local after = adapter.worldVehicleIds()
    domainOperations.recordWorldAfter(active.domainContext, after)
    local valid, details = domainOperations.classifyWorldDelta(active.domainContext, after)
    details.worldVehicleIdsBefore = util.deepCopy(active.worldVehicleIdsBefore or {})
    details.worldVehicleIdsObserved = util.deepCopy(after)
    details.ignoredBackgroundCallbacks = active.ignoredBackgroundCallbacks or 0
    details.playerUsedAsStaging = active.backgroundTarget and false or nil
    return valid, details
  end

  function C.finishOperation(success, code, message, details, terminalState)
    local active = runtime.active
    terminalState = terminalState or (success and "completed" or "failed")
    details = type(details) == "table" and details or {}
    if active and success == true and active.kind == "scramble" then
      local currentOk, currentVehicleId = adapter.getCurrentVehicleId()
      if not currentOk or currentVehicleId ~= active.originalVehicleId then
        if spawnAdapter.objectExists(active.originalVehicleId) then
          adapter.enterVehicle(active.originalVehicleId)
          active.vehicleId = active.originalVehicleId
        end
        success = false
        code = "scramble_cardinality_violation"
        message = "Scramble stopped because the controlled vehicle identity changed"
        terminalState = "failed"
        details.cardinalityViolation = true
      end
    end
    if active and success == true then
      active.operationMutationPlan = nil
      active.pendingTuningPlan = nil
      active.pendingPaintPlan = nil
      active.pendingTuningChanges = nil
      active.currentBatch = nil
      active.batchRollbackDecisions = nil
      active.afterReload = nil
      if active.slotLedger and slotCoverageLedger.isComplete(active.slotLedger) then
        active.slotLedger.closed, active.slotLedger.closeReason = true, "terminal_readback_complete"
      end
      if active.tuningLedger and tuningCoverageLedger.isComplete(active.tuningLedger) then
        active.tuningLedger.closed, active.tuningLedger.closeReason = true, "terminal_readback_complete"
      end
      if active.paintLedger and paintCoverageLedger.isComplete(active.paintLedger) then
        active.paintLedger.closed, active.paintLedger.closeReason = true, "terminal_readback_complete"
      end
    end
    operationState.finish(runtime.state, terminalState, not success and code or nil)
    if active then vehicleRecovery.cleanup(active) end
    if active and active.domainContext then
      local currentOk, currentVehicleId = adapter.getCurrentVehicleId()
      local acceptedVehicleId = tonumber(active.vehicleId) or (currentOk and currentVehicleId or nil)
      if success == true and acceptedVehicleId ~= nil then
        local role = active.domain == "race" and "race_competitor" or "player_result"
        domainOperations.acceptVehicle(
          runtime.domainOperations, active.domainContext, acceptedVehicleId, role,
          currentOk and currentVehicleId or acceptedVehicleId
        )
        operationContextModule.markAccepted(
          C.ensureOperationContext(active), acceptedVehicleId,
          currentOk and currentVehicleId or acceptedVehicleId
        )
        if active.domain == "chaos" and active.kind ~= "scramble"
          and type(active.originalVehicleId) == "number"
          and active.originalVehicleId ~= acceptedVehicleId
        then
          domainOperations.expectRemoval(active.domainContext, active.originalVehicleId)
          if spawnAdapter.objectExists(active.originalVehicleId) then
            local deleted, deleteReason = spawnAdapter.deleteVehicle(active.originalVehicleId)
            if deleted then
              domainOperations.recordRemoval(
                runtime.domainOperations, active.originalVehicleId, "replaced_player_source_removed"
              )
              details.sourceVehicleRemoved = active.originalVehicleId
            else
              details.cardinalityCleanupWarning = deleteReason
            end
          end
        end
      elseif details.rollback == "completed" and acceptedVehicleId ~= nil then
        domainOperations.acceptVehicle(
          runtime.domainOperations, active.domainContext, acceptedVehicleId, "player_result",
          currentOk and currentVehicleId or acceptedVehicleId
        )
        domainOperations.rollback(
          active.domainContext, acceptedVehicleId, active.rollbackFailure and active.rollbackFailure.code
        )
      end
      local domainTerminal = details.rollback == "completed" and "rolled_back"
        or terminalState == "partial" and "partial_success"
        or terminalState == "completed" and "completed"
        or terminalState == "cancelled" and "cancelled" or "failed"
      domainOperations.terminal(runtime.domainOperations, active.domainContext, domainTerminal, {
        restoredVehicleId = details.rollback == "completed" and acceptedVehicleId or nil,
        sourceStillExists = spawnAdapter.objectExists(active.originalVehicleId),
        playerVehicleIdAfter = currentOk and currentVehicleId or acceptedVehicleId,
        rollbackReason = active.rollbackFailure and active.rollbackFailure.code,
        endedAt = runtime.time.realMonotonicTime,
      })
      if active.progressWatchdog then progressWatchdog.setStatus(active.progressWatchdog, "cleaning") end
      local cleanup = C.reapOwnedOrphans(active, domainTerminal)
      details.cleanupResult = util.deepCopy(cleanup)
      local worldVehicleIdsAfter = type(adapter.worldVehicleIds) == "function"
        and adapter.worldVehicleIds() or {}
      domainOperations.recordWorldAfter(
        active.domainContext, worldVehicleIdsAfter
      )
      operationContextModule.markTerminal(C.ensureOperationContext(active), domainTerminal, {
        restoredVehicleId = details.rollback == "completed" and acceptedVehicleId or nil,
        sourceStillExists = spawnAdapter.objectExists(active.originalVehicleId),
        playerVehicleIdAfter = currentOk and currentVehicleId or acceptedVehicleId,
        removedVehicleIds = cleanup.removed,
        worldVehicleIdsAfter = worldVehicleIdsAfter,
      })
      details.operationTransaction = operationContextModule.summary(
        C.ensureOperationContext(active)
      )
      if success == true and (active.kind == "scramble" or active.kind == "randomConfig" or active.kind == "fullRandom") then
        local cardinalityOk, cardinality = validateTerminalVehicleCardinality(active)
        details.vehicleCardinality = cardinality
        if not cardinalityOk then
          details.cardinalityWarning = "expected_vehicle_transaction_incomplete"
          details.partialApplied = true
          details.appliedIncomplete = true
        elseif cardinality.hasExternalWorldChanges then
          details.cardinalityWarning = "unrelated_world_change_observed"
          active.nonFatalPartial = true
        end
      end
    end
    if active and active.spawnTransaction then
      if (success == true or details.rollback == "completed") and tonumber(active.vehicleId) then
        spawnAdapter.spawnOutcome.accept(active.spawnTransaction, active.vehicleId)
      end
      details.spawnCleanup = services.race.cleanupSpawnTransaction(active.spawnTransaction)
      details.spawnTransaction = util.deepCopy(active.spawnTransaction)
    end
    if active and active.criticalRepairSucceeded == true then
      details.criticalRepairSucceeded = true
    end
    if active then
      details.baselines = baselineSemantics.summary(active.baselines)
      details.baselineType = active.criticalRepairSourceType
        or active.recoveryStep
        or (active.baselines and active.baselines.lastAcceptedGeneratedResult
          and "last_accepted_generated_result" or "current_generated_result")
      details.candidateClassification = details.safety and details.safety.classification
        or active.safetyResult and active.safetyResult.classification
        or active.safetyBaseline and active.safetyBaseline.classification
      details.missingCriticalItems = details.safety and util.deepCopy(details.safety.failures or {})
        or util.deepCopy(active.criticalRepairFailures or {})
      details.missingOptionalItems = details.safety and util.deepCopy(details.safety.missingParts or {}) or {}
      details.engineFluids = details.engineFluids or util.deepCopy(active.engineFluidReport)
      details.partsTreeStabilitySamples = active.lastTargetMetrics
        and active.lastTargetMetrics.coherentState and active.lastTargetMetrics.coherentState.stableSamples
      details.repairAttempts = util.deepCopy(active.criticalRepairAttempts or {})
      details.rollbackReason = active.rollbackFailure and active.rollbackFailure.code or nil
    end
    details.nonFatalPartial = active and active.nonFatalPartial == true or nil
    details.energyGuardUncertain = active and active.energyGuardUncertain == true or nil
    details.engineFluidUncertain = active and active.engineFluidUncertain == true or nil
    local outcomeAxes = operationOutcome.axes(
      success, code, details, terminalState
    )
    details.terminalOutcome = outcomeAxes.terminalOutcome
    details.appliedState = outcomeAxes.appliedState
    details.verificationConfidence = outcomeAxes.verificationConfidence
    details.outcomeConfidence = outcomeAxes.verificationConfidence
    details.failureKind = outcomeAxes.failureKind
    details.legacyTerminalOutcome = operationOutcome.legacy(details.terminalOutcome)
    if active then
      details.targetGeneration = active.targetGeneration
      details.lifecycleAcceptance = {
        finalValidationPassed = success == true,
        busy = operationState.deriveBusy(runtime.state),
        targetConfirmed = active.operationCurrentTarget ~= nil,
        pendingWrites = active.currentBatch and #active.currentBatch or 0,
        pendingTimers = (active.treeRescanAt and 1 or 0)
          + (active.safetyRevalidateAt and 1 or 0)
          + (active.paintConfirmation and 1 or 0),
        pendingCallbacks = active.targetTracker and 1 or 0,
        staleCallbackCount = runtime.state.staleCallbackCount,
        coverageLedgersClosed = (not active.slotLedger or active.slotLedger.closed == true)
          and (not active.tuningLedger or active.tuningLedger.closed == true)
          and (not active.paintLedger or active.paintLedger.closed == true),
        targetOwnershipConfirmed = active.targetOwnershipConfirmed == true
          or active.operationCurrentTarget ~= nil,
      }
      details.snapshotPromoted = false
      details.snapshotSource = active.recoveryOnly and "recovery_target" or "operation_final"
    end
    if active and (success == true or details.rollback == "completed") then
      local readable, finalSnapshot = adapter.captureCurrentState(
        "operation_final", active.seed, active.vehicleId, active.backgroundTarget == true
      )
      if readable then
        vehicleRecovery.rememberReadable(runtime.recovery, finalSnapshot)
        local accepted = success == true and (
            details.terminalOutcome == "COMPLETED"
            or details.terminalOutcome == "COMPLETED_WITH_SKIPS"
            or details.terminalOutcome == "COMPLETED_WITH_WARNING"
            or details.terminalOutcome == "PARTIAL_APPLIED"
          )
          and details.lifecycleAcceptance.busy == false
          and details.lifecycleAcceptance.pendingWrites == 0
          and details.lifecycleAcceptance.pendingTimers == 0
          and details.lifecycleAcceptance.pendingCallbacks == 0
          and details.lifecycleAcceptance.targetOwnershipConfirmed == true
          and active.recoveryOnly ~= true
        if accepted then
          vehicleRecovery.rememberCompletedGood(runtime.recovery, finalSnapshot, false, {
            operationId = active.operationId,
            operationGeneration = active.operationGeneration,
            targetGeneration = active.targetGeneration,
            completedAt = adapter.clock(),
          })
          details.snapshotPromoted = true
          details.snapshotSource = details.terminalOutcome == "PARTIAL_APPLIED"
            and "accepted_partial_operation" or "completed_operation"
        end
      end
    end
    if active then
      if active.lifecyclePhase and active.phaseStartedAt then
        active.phaseTimings = active.phaseTimings or {}
        active.phaseTimings[active.lifecyclePhase] = (active.phaseTimings[active.lifecyclePhase] or 0)
          + math.max(0, runtime.time.realMonotonicTime - active.phaseStartedAt)
        active.phaseStartedAt = runtime.time.realMonotonicTime
      end
      local phaseDuration = 0
      for _, duration in pairs(active.phaseTimings or {}) do phaseDuration = phaseDuration + (tonumber(duration) or 0) end
      active.phaseDuration = phaseDuration
      details.runtimeMetrics = {
        partsReloadCount = active.partsReloadCount or 0,
        tuningReloadCount = active.tuningReloadCount or 0,
        readbackCount = active.readbackCount or 0,
        repairReloadCount = active.repairReloadCount or 0,
        reloadDuration = active.reloadDuration or 0,
        phaseDuration = active.phaseDuration or 0,
        maxSingleStep = active.maxSingleStep or 0,
        reloadBudget = util.deepCopy(active.reloadBudget),
        semanticProgressSequence = active.progressWatchdog
          and active.progressWatchdog.semanticProgressSequence or 0,
        duplicateCallbackCount = active.progressWatchdog
          and active.progressWatchdog.duplicateSemanticCount or 0,
      }
    end
    C.setResult(success, code, message, details)
    local finalProgress = success and overallProgress(active, 1) or runtime.progress.overallProgress or 0
    runtime.progress = {
      operationId = active and active.operationId or runtime.state.operationId,
      raceId = active and active.lineupIndex and runtime.lineup.current and runtime.lineup.current.id or nil,
      phase = success and "complete" or terminalState == "cancelled" and "cancelled" or "failed",
      phaseProgress = 1,
      overallProgress = finalProgress,
      value = finalProgress,
      slotId = active and active.expectedSlot or nil,
    }
    diagnosticsModule.write(runtime.diagnostics, success and "I" or "E", "operation_finished", {
      code = code,
      message = message,
      details = details,
    }, true)
    if active then
      runtime.performance.lastOperation = {
        kind = active.kind,
        duration = math.max(0, adapter.clock() - active.startedAt),
        reloadCount = active.reloadCount or 0,
        partsReloadCount = active.partsReloadCount or 0,
        tuningReloadCount = active.tuningReloadCount or 0,
        readbackCount = active.readbackCount or 0,
        repairReloadCount = active.repairReloadCount or 0,
        reloadDuration = active.reloadDuration or 0,
        phaseDuration = active.phaseDuration or 0,
        maxSingleStep = active.maxSingleStep or 0,
        reloadBudget = util.deepCopy(active.reloadBudget),
        semanticProgressSequence = active.progressWatchdog
          and active.progressWatchdog.semanticProgressSequence or 0,
        duplicateCallbackCount = active.progressWatchdog
          and active.progressWatchdog.duplicateSemanticCount or 0,
        slotScanDuration = active.slotScanDuration or 0,
        mutationPlanningDuration = active.mutationPlanningDuration or 0,
        slotCount = active.lastScanMetrics and active.lastScanMetrics.slotCount or 0,
        candidateCount = active.lastScanMetrics and active.lastScanMetrics.candidateCount or 0,
        treeDepth = active.lastScanMetrics and active.lastScanMetrics.maxDepth or 0,
        lifecycle = active.lastTargetMetrics and util.deepCopy(active.lastTargetMetrics) or nil,
        recovery = util.deepCopy(vehicleRecovery.metrics(runtime.recovery)),
        batchRecovery = active.batchRecovery and partBatchRecovery.metrics(active.batchRecovery) or nil,
        success = success == true,
      }
    end
    if active and active.lineupIndex and runtime.lineup.current then
      -- Only this slot's own capture: a failed capture must not inherit another car's DNA.
      local dna = runtime.dna.pending and active.capturedDNAId == runtime.dna.pending.id
        and util.deepCopy(runtime.dna.pending) or nil
      local okSnapshot, spawnSnapshot = adapter.captureCurrentState(
        "lineup", active.seed, active.vehicleId, active.backgroundTarget == true
      )
      local competitor = runtime.lineup.current.competitors[active.lineupIndex]
      if competitor and active.domainContext then
        local candidates = active.domainContext.candidateVehicleIds or {}
        competitor.slotId = tostring(active.lineupIndex)
        competitor.operationId = active.domainContext.operationId
        competitor.generation = active.domainContext.generation
        competitor.derivedSeed = active.seed
        competitor.candidateVehicleId = candidates[#candidates]
        competitor.acceptedVehicleId = active.domainContext.acceptedVehicleId
        competitor.ownedTemporaryIds = util.deepCopy(active.domainContext.ownedTemporaryIds or {})
        competitor.baseline = active.operationOriginalSnapshot and {
          vehicleId = active.operationOriginalSnapshot.vehicleId,
          modelKey = active.operationOriginalSnapshot.modelKey,
          configKey = active.operationOriginalSnapshot.selectedConfiguration,
        } or nil
        competitor.retryCount = math.max(0, (competitor.attemptCount or 0))
      end
      raceManager.record(
        runtime.lineup.current, active.lineupIndex, runtime.lastResult, dna, active.lineupTargetGeneration
      )
      if competitor and okSnapshot then competitor.spawnConfig = util.deepCopy(spawnSnapshot.config) end
      if competitor and competitor.dna and runtime.capabilities.dnaWrite then
        local updated = vehicleDNAStorage.add(runtime.dna.library, competitor.dna)
        if updated then
          local saved = adapter.saveDNALibrary(updated, runtime.dna.library)
          if saved then runtime.dna.library = updated; runtime.dna.pending = nil end
        end
      end
      local lineup = runtime.lineup.current
      local accepted = competitor and (
        competitor.status == "ready" or competitor.status == "ready_with_warnings"
          or competitor.status == "partial" and lineup.acceptPartial == true
      )
      if accepted and (type(active.vehicleId) ~= "number"
        or active.vehicleId == active.lineupPlayerVehicleId)
      then
        competitor.status = "failed"
        competitor.phase = "failed"
        competitor.terminalState = "failed"
        competitor.failureCode = "independent_target_missing"
        competitor.validationState = "independent_target_missing"
        competitor.warning = "Generation did not retain an independent competitor vehicle"
        accepted = false
      end
      if accepted then
        raceManager.nameAfterVehicle(lineup, competitor.index,
          contentIndex.vehicleName(runtime.index, competitor.modelKey))
      end
      if accepted and type(active.vehicleId) == "number"
        and active.vehicleId ~= active.lineupPlayerVehicleId
      then
        local entry = managedRegistry.findByVehicle(runtime.managedVehicles, active.vehicleId)
        if entry then
          local matches = managedRegistry.matchesSlot(
            runtime.managedVehicles, entry.handle, {
              lineupId = lineup.id, competitorId = competitor.id,
              slotId = competitor.slotId or tostring(competitor.index),
              vehicleId = active.vehicleId,
            }
          )
          if not matches then entry = nil end
        end
        local registryReason
        if not entry then
          entry, registryReason = managedRegistry.register(runtime.managedVehicles, active.vehicleId, {
            competitorId = competitor.id, lineupCompetitorId = competitor.id,
            lineupId = lineup.id, name = competitor.name, dnaId = competitor.dnaId,
            slotId = competitor.slotId or tostring(competitor.index), generationId = lineup.id,
            episodeSeed = lineup.episodeSeed, slotSeed = competitor.seed,
            modelKey = competitor.modelKey,
            configIdentity = {
              modelKey = competitor.modelKey, configPath = competitor.configuration,
            },
            spawnTransform = util.deepCopy(competitor.stagingPlacement),
            lastKnownState = okSnapshot and util.deepCopy(spawnSnapshot) or {
              vehicleId = active.vehicleId, modelKey = competitor.modelKey,
            },
            config = util.deepCopy(competitor.spawnConfig),
            targetConfirmed = true, validated = true,
          })
        end
        if entry then
          managedRegistry.setPending(runtime.managedVehicles, entry.handle, {
            writes = 0, timers = 0, callbacks = 0,
          })
          managedRegistry.markReady(
            runtime.managedVehicles, entry.handle, entry.targetGeneration,
            {busy = false, targetConfirmed = true, validated = true}
          )
          competitor.managedHandle = entry.handle
          competitor.currentVehicleId = entry.vehicleId
          competitor.concreteVehicleId = entry.vehicleId
          competitor.raceStatus = "Ready"
          competitor.spawnState = "spawned_and_retained"
          competitor.placementState = "staged"
          competitor.generationReady = true
          competitor.placementReady = true
          competitor.aiReady = raceManager.isAIUsable(lineup, competitor, runtime.managedVehicles)
          competitor.aiState = competitor.aiReady and "ELIGIBLE" or "BLOCKED_NOT_DRIVABLE"
        else
          competitor.status = "failed"
          competitor.phase = "failed"
          competitor.terminalState = "failed"
          competitor.failureCode = "managed_registry_failed"
          competitor.validationState = "registry_failed"
          competitor.warning = "Generated vehicle could not be registered as an isolated managed competitor"
          competitor.bindingFailureReason = registryReason or "managed_slot_binding_failed"
          accepted = false
        end
      end
      if active.lineupOwnedTarget and not accepted and type(active.vehicleId) == "number"
        and active.vehicleId ~= active.lineupPlayerVehicleId
      then
        -- A run can complete (and be domain-accepted) and still be rejected by
        -- the Race policy. Ownership by this exact operation is proven, then the
        -- acceptance is revoked so the vehicle is removed or reaped, never kept.
        local expected = {operationId = active.domainContext.operationId, generation = active.domainContext.generation}
        local owner = domainOperations.ownership(runtime.domainOperations, active.vehicleId)
        local discardable = owner and owner.accepted ~= true and owner.domain == "race"
          and owner.operationId == expected.operationId and owner.generation == expected.generation
        if not discardable and owner and owner.accepted == true then
          discardable = domainOperations.authorizeDiscard(
            runtime.domainOperations, active.vehicleId, expected
          )
        end
        if discardable then
          local deleted, deleteReason = spawnAdapter.deleteVehicle(active.vehicleId)
          if deleted or deleteReason == "vehicle_missing" then
            domainOperations.recordRemoval(
              runtime.domainOperations, active.vehicleId, "race_candidate_rejected_by_policy"
            )
          else
            domainOperations.markOrphan(
              runtime.domainOperations, active.vehicleId, "race_candidate_rejected_by_policy"
            )
          end
        else
          diagnosticsModule.write(runtime.diagnostics, "W", "race_rejected_candidate_not_owned", {
            vehicleId = active.vehicleId, slot = active.lineupIndex,
          }, true)
        end
        if competitor then
          competitor.currentVehicleId = nil
          competitor.concreteVehicleId = nil
          competitor.generationReady = false
          competitor.placementReady = false
          competitor.aiReady = false
          competitor.spawnState = "failed_target_removed"
          competitor.placementState = "unavailable"
        end
      end
      if accepted and competitor and type(active.vehicleId) == "number" then
        local dimensions = spawnAdapter.vehicleDimensions(
          active.vehicleId, active.targetGeneration or 0
        )
        if type(dimensions) == "table" then
          dimensions.source = "actual_vehicle_bounds"
          competitor.previewDimensions = util.deepCopy(dimensions)
        end
      end
      runtime.previewReplanDue = runtime.racePreviewRequest ~= nil
      if active.backgroundTarget and type(active.lineupPlayerVehicleId) == "number" then
        local focused, focusReason = adapter.enterVehicle(active.lineupPlayerVehicleId)
        if not focused then
          lineup.warnings[#lineup.warnings + 1] =
            "The original player vehicle was preserved but could not be re-entered automatically."
          diagnosticsModule.write(runtime.diagnostics, "W", "lineup_player_focus_restore_failed", {
            playerVehicleId = active.lineupPlayerVehicleId, reason = focusReason,
          }, true)
        end
      end
      if terminalState == "cancelled" then
        raceManager.cancel(lineup, "Race generation cancelled by user")
        if lineup.settings and lineup.settings.retainAcceptedOnCancel == false then
          services.race.clearManagedRaceVehicles("race_cancel_policy_cleanup")
        end
      else
        services.race.settleLineupSlot(lineup, active.lineupIndex, accepted == true)
      end
      if type(services.race.persistCurrentLineup) == "function" then services.race.persistCurrentLineup() end
      runtime.lineup.pendingNext = lineup.active == true
      lineup.schedulerState = lineup.active and "scheduled" or "finished"
      lineup.schedulerLastProgressAt = runtime.time.realMonotonicTime
      if active.lineupPreviousSettings then runtime.settings = settingsModule.validate(active.lineupPreviousSettings) end
    end
    if active and active.progressWatchdog then progressWatchdog.setStatus(active.progressWatchdog, "terminal") end
    runtime.active = nil

    if active and active.stressIteration and runtime.stress then
      runtime.stress.vehicleId = active.vehicleId
      local duration = math.max(0, adapter.clock() - active.startedAt)
      stressRunner.record(runtime.stress, {
        success = success,
        duration = duration,
        seed = active.seed,
        phase = details and details.originalFailure and details.originalFailure.phase or active.phase,
        timeout = type(code) == "string" and code:find("timeout", 1, true) ~= nil,
        rollback = details and details.rollback == "completed",
      })
      runtime.stress.summary.blacklists = contentIndex.blacklistCounts(runtime.index)
      if not runtime.stress.active then services.stressTest.restoreStressSettings() end
    end

    publishState()
  end

  local function operationSeed()
    local source = runtime.settings.manualSeed
    local fixed = runtime.settings.seedMode == "fixed"
      or (runtime.settings.seedMode == nil and type(source) == "string" and source ~= "")
    if not fixed or type(source) ~= "string" or source == "" then source = adapter.entropy() end
    local generator = rngModule.new(source)
    return generator.seed, generator, fixed and "fixed_manual_seed" or "automatic_entropy"
  end

  function C.beginOperation(kind, context)
    initialize()
    context = type(context) == "table" and context or {}
    if runtime.state.busy then return false, adapter.errorValue("busy", "Another Chaos Randomizer operation is already running") end
    if runtime.stress and runtime.stress.active and not context.stressIteration then
      return false, adapter.errorValue("stress_active", "Developer stress diagnostics are running")
    end
    if runtime.state.state ~= "idle" then operationState.reset(runtime.state) end
    local okId, currentPlayerVehicleId = adapter.getCurrentVehicleId()
    -- A Race slot starts without a target: its vehicle does not exist yet, and
    -- the player's own vehicle must never stand in for it.
    local vehicleId
    if context.startWithoutVehicle ~= true then
      vehicleId = tonumber(context.targetVehicleId) or currentPlayerVehicleId
    end
    local canStartEmpty = kind == "randomConfig" or kind == "fullRandom"
    if ((not okId and context.startWithoutVehicle ~= true) or vehicleId == nil) and not canStartEmpty then
      return false, adapter.errorValue("no_active_vehicle", "Scramble requires an active vehicle. Use Random Car or Spawn Safe Vehicle.")
    end
    if not okId and context.startWithoutVehicle ~= true then vehicleId = nil end
    local domain = C.operationDomain(kind, context)
    if type(vehicleId) == "number" then
      local refusal = services.humanTargetRefusal(vehicleId, domain)
      if refusal then return false, refusal end
      local owner = domainOperations.ownership(runtime.domainOperations, vehicleId)
      if owner and owner.domain ~= domain and owner.role == "race_competitor" then
        return false, adapter.errorValue("race_competitor_transfer_required",
          "This vehicle belongs to Race. Remove it from Race before using Chaos on it.", {
            vehicleId = vehicleId, ownerDomain = owner.domain, requestedDomain = domain,
          })
      end
    end
    local seed, generator, seedSource = operationSeed()
    local worldVehicleIdsBefore = type(adapter.worldVehicleIds) == "function"
      and adapter.worldVehicleIds() or {}
    runtime.lastSeed = seed
    local operationTimeout = context.operationTimeout
      or stabilityLimits.operationTimeoutMs(runtime.stabilityLimits, kind, domain) / 1000
    operationTimeout = math.min(
      operationTimeout, runtime.stabilityLimits.maxOperationWallClockMs / 1000
    )
    local phaseTimeout = context.phaseTimeout or WAIT_TIMEOUT
    local initialLoadTimeout = context.initialLoadTimeout
      or ((kind == "randomConfig" or kind == "fullRandom" or domain == "race") and 45)
      or phaseTimeout
    local ok, token = operationState.begin(runtime.state, kind, vehicleId, operationTimeout)
    if not ok then return false, adapter.errorValue("busy", "Another operation is already running") end
    local previousDetails = runtime.lastResult and runtime.lastResult.details or nil
    runtime.active = {
      token = token,
      kind = kind,
      seed = seed,
      rng = generator,
      retryRng = generator:fork("retry"),
      rngSubstreams = {
        modelConfig = "vehicle/configuration",
        parts = "parts:pass",
        tuning = "tuning:pass",
        paint = "paint",
        retry = "retry",
      },
      seedSource = seedSource,
      selectionSubstream = "vehicle_selection:operation:" .. tostring(runtime.state.operationGeneration),
      previousResultIdentity = previousDetails and services.chaos.selectionIdentity(
        previousDetails.model,
        previousDetails.configuration or (previousDetails.baseConfiguration and previousDetails.baseConfiguration.path)
      ) or nil,
      settings = util.deepCopy(runtime.settings),
      policy = mutationPolicy.fromSettings(runtime.settings),
      originalVehicleId = vehicleId,
      vehicleId = vehicleId,
      pass = 1,
      coveragePass = 0,
      previousScan = nil,
      deferredPaths = {},
      mutatedPaths = {},
      changes = {},
      tuningChanges = {},
      paintChanges = 0,
      warnings = {},
      destructiveStarted = false,
      historyCommitted = false,
      baseConfirmed = kind == "scramble",
      startedAt = adapter.clock(),
      startedSimulationAt = runtime.time.simulationTime,
      phaseStartedAt = runtime.time.realMonotonicTime,
      phaseStartedSimulationAt = runtime.time.simulationTime,
      lastAcceptedCheckpoint = "operation_started",
      operationId = runtime.state.operationId,
      operationGeneration = runtime.state.operationGeneration,
      phaseGeneration = runtime.state.phaseGeneration,
      targetGeneration = runtime.state.targetGeneration,
      recoveryOnly = false,
      progressWatchdog = progressWatchdog.create(runtime.time.realMonotonicTime, {
        warningAfter = kind == "randomConfig" and 5 or 10,
        stalledAfter = kind == "randomConfig" and 15 or 30,
        operationDeadline = runtime.time.realMonotonicTime + operationTimeout,
      }),
      phase = kind == "scramble" and "parts" or "selection",
      stressIteration = context.stressIteration,
      waitTimeout = phaseTimeout,
      initialLoadTimeout = initialLoadTimeout,
      operationTimeout = operationTimeout,
      lineupExcludedModels = util.deepCopy(context.lineupExcludedModels),
      lineupExcludedConfigurations = util.deepCopy(context.lineupExcludedConfigurations),
      lineupRules = util.deepCopy(context.lineupRules),
      lineupAcceptedCompetitors = util.deepCopy(context.lineupAcceptedCompetitors),
      lineupIndex = context.lineupIndex,
      lineupSeed = context.lineupSeed,
      lineupAttempt = context.lineupAttempt,
      lineupTargetGeneration = context.lineupTargetGeneration,
      lineupPreviousSettings = util.deepCopy(context.lineupPreviousSettings),
      lineupPlayerVehicleId = context.lineupPlayerVehicleId or currentPlayerVehicleId,
      lineupOwnedTarget = context.lineupOwnedTarget == true,
      backgroundTarget = context.backgroundTarget == true,
      backgroundTargetVehicleId = nil,
      unboundSpawnCallbacks = {},
      ignoredBackgroundCallbacks = 0,
      lineupStagingPlacement = util.deepCopy(context.lineupStagingPlacement),
      racePermissiveDrivability = context.racePermissiveDrivability == true,
      reloadCount = 0,
      partsReloadCount = 0,
      tuningReloadCount = 0,
      readbackCount = 0,
      repairReloadCount = 0,
      reloadDuration = 0,
      phaseDuration = 0,
      maxSingleStep = 0,
      reloadBudget = {
        mutationTarget = 1, repairLimit = 1, hardLimit = 4, hardLimitReached = false,
        coherentBatchCount = 0, largestCoherentBatch = 0, plannedPartWrites = 0,
        perWriteReloadsPrevented = 0,
      },
      partPassesApplied = 0,
      safetyBaseline = nil,
      safetyResult = nil,
      finalSafetyGate = safetyGate.create({maxAttempts = 3, retryWindow = 1.5, retryDelay = 0.1}),
      partsSafetyGate = safetyGate.create({maxAttempts = 3, retryWindow = 1.0, retryDelay = 0.05}),
      phaseTimings = {},
      startedWithoutVehicle = context.startWithoutVehicle == true or vehicleId == nil,
      batchRecovery = partBatchRecovery.create(),
      treeStabilizer = vehicleStabilizer.create({persistentTreeScans = 2}),
      safeOfficial = context.safeOfficial == true,
      stageReasons = {},
      coverageLimits = coverageLimits.copyDefaults(),
      slotLedger = slotCoverageLedger.create({}),
      tuningLedger = tuningCoverageLedger.create(),
      paintLedger = nil,
      convergence = treeConvergence.create(coverageLimits.copyDefaults(), adapter.clock()),
      baselines = baselineSemantics.create(nil),
      criticalRepairAttempts = {},
      engineFluidEvidence = nil,
      domain = domain,
      expectedSlot = context.expectedSlot or context.lineupIndex,
      worldVehicleIdsBefore = util.deepCopy(worldVehicleIdsBefore),
      stabilityLimits = util.deepCopy(runtime.stabilityLimits),
    }
    local domainContext, superseded = domainOperations.begin(runtime.domainOperations, {
      domain = domain,
      operationId = runtime.state.operationId,
      action = kind,
      expectedSlot = context.expectedSlot or context.lineupIndex,
      expectedLogicalTarget = context.expectedLogicalTarget,
      sourceVehicleId = vehicleId,
      seed = seed,
      createdAt = runtime.time.realMonotonicTime,
      worldVehicleIdsBefore = util.deepCopy(worldVehicleIdsBefore),
    })
    if not domainContext then
      operationState.finish(runtime.state, "failed", superseded)
      runtime.active = nil
      return false, adapter.errorValue(superseded, "The operation domain context could not start")
    end
    runtime.active.domainContext = domainContext
    runtime.active.domainGeneration = domainContext.generation
    runtime.active.callbackToken = C.domainCallbackToken(runtime.active, "operation")
    if type(vehicleId) == "number" then
      domainOperations.ownVehicle(runtime.domainOperations, vehicleId, {
        domain = domain, operationId = domainContext.operationId, generation = domainContext.generation,
        role = "player_source", managed = false, created = false, accepted = false,
      })
    end
    runtime.active.operationContext = operationContextModule.create(
      runtime.state, token, runtime.time.realMonotonicTime, {
        domain = domain,
        action = kind,
        generation = domainContext.generation,
        expectedSlot = context.expectedSlot or context.lineupIndex,
        expectedLogicalTarget = context.expectedLogicalTarget,
        sourceVehicleId = vehicleId,
        worldVehicleIdsBefore = util.deepCopy(worldVehicleIdsBefore),
      }
    )
    diagnosticsModule.write(runtime.diagnostics, "D", "operation_started", {
      kind = kind,
      seed = seed,
      vehicleId = vehicleId,
      chaos = runtime.settings.chaos,
      stressIteration = context.stressIteration,
      operationId = runtime.state.operationId,
      operationGeneration = runtime.state.operationGeneration,
      phaseGeneration = runtime.state.phaseGeneration,
      targetGeneration = runtime.state.targetGeneration,
      domain = domain,
      domainGeneration = domainContext.generation,
      supersededOperation = superseded and superseded.operationId or nil,
    })
    C.setProgress("Starting " .. kind, 0.02)
    return true, runtime.active
  end

  function C.captureOriginal(active)
    C.setLifecyclePhase(active, "capturing_original", false, "capture_original_snapshot")
    if active.startedWithoutVehicle then
      active.originalState = nil
      return true
    end
    local ok, snapshot = adapter.captureCurrentState(
      active.kind, active.seed, active.vehicleId, active.backgroundTarget == true
    )
    if not ok then return false, snapshot end
    vehicleRecovery.rememberReadable(runtime.recovery, snapshot)
    active.operationOriginalSnapshot = util.deepCopy(snapshot)
    active.baselines.originalPlayerVehicle = util.deepCopy(snapshot)
    local logicalTarget = C.targetDescriptor(snapshot)
    logicalTarget.vehicleId = nil
    operationState.nextTarget(runtime.state, logicalTarget)
    active.targetGeneration = runtime.state.targetGeneration
    local context = C.ensureOperationContext(active)
    context.originalSnapshot = util.deepCopy(snapshot)
    operationContextModule.beginLogicalTarget(context, runtime.state, logicalTarget, runtime.time.realMonotonicTime)
    active.operationCurrentTarget = util.deepCopy(operationContextModule.bindInitial(
      context, runtime.state, util.shallowMerge(C.targetDescriptor(snapshot), {
        source = "captured_original", coherentTargetRead = snapshot.coherentTargetRead ~= false,
      }), runtime.time.realMonotonicTime
    ))
    active.logicalTarget = util.deepCopy(context.logicalTarget)
    active.targetOwnershipConfirmed = true
    runtime.state.expectedTarget = util.deepCopy(logicalTarget)
    return historyTransaction.capture(active, snapshot)
  end

  function C.commitHistory(active)
    if active.startedWithoutVehicle and not active.originalState then
      active.destructiveStarted = true
      return true
    end
    local ok, committed = historyTransaction.commit(active, runtime.history, historyModule.push)
    if not ok then
      return false, adapter.errorValue("history_commit_failed", "The original state could not be committed to history")
    end
    if committed then
      diagnosticsModule.write(runtime.diagnostics, "D", "history_committed", {
        token = active.token,
        phase = active.phase,
      })
    end
    return true
  end

  function C.enterWaiting(active, phase, afterReload, expected, label, value)
    active.phase = phase
    active.reloadStartedAt = runtime.time.realMonotonicTime
    active.afterReload = afterReload
    local target = (phase == "spawn" or phase == "rollback" or phase == "undo" or phase == "dna_base_spawn")
      and "waitingForVehicle" or "waitingForReload"
    local waitTimeout = (phase == "spawn" or phase == "dna_base_spawn")
        and (active.initialLoadTimeout or active.waitTimeout)
      or active.waitTimeout or WAIT_TIMEOUT
    active.currentWaitTimeout = waitTimeout
    local ok, transitionError = operationState.transition(runtime.state, target, waitTimeout)
    if not ok then return false, adapter.errorValue("state_error", transitionError) end
    local lifecyclePhase = (
        phase == "parts" or phase == "part_isolation_test"
        or phase == "part_batch_rollback" or phase == "dna_parts" or phase == "critical_repair"
      ) and "waiting_parts_reload"
      or (phase == "tuning" or phase == "dna_tuning" or phase == "fuel_guard") and "waiting_tuning_reload"
      or (phase == "rollback") and (
        (active.recoveryTier or 6) <= 3 and "recovering_previous"
        or active.recoveryStep == "explicit_safe_baseline" and "recovering_last_completed_good"
        or "recovering_fallback"
      )
      or "tracking_target_identity"
    C.setLifecyclePhase(active, lifecyclePhase, waitTimeout, "wait:" .. tostring(phase))
    active.phaseCallbackTokens = {
      onVehicleSpawned = C.domainCallbackToken(active, "onVehicleSpawned", {
        expectedSlot = active.expectedSlot,
      }),
      onVehicleSwitched = C.domainCallbackToken(active, "onVehicleSwitched", {
        expectedSlot = active.expectedSlot,
      }),
    }
    if phase == "parts" or phase == "part_isolation_test" or phase == "part_batch_rollback"
      or phase == "dna_parts" or phase == "critical_repair"
    then
      active.readBackStatus = "parts_reload_pending"
    elseif phase == "tuning" or phase == "dna_tuning" or phase == "fuel_guard" then
      active.readBackStatus = "tuning_reload_pending"
    else
      active.readBackStatus = "target_identity_unstable"
    end
    expected = util.shallowMerge(expected or {}, {
      token = active.token,
      phase = phase,
      eventType = "onVehicleSpawned",
      startedAt = adapter.clock(),
    })
    local createsTarget = phase == "spawn" or phase == "rollback" or phase == "undo" or phase == "dna_base_spawn"
    local expectedTarget = {
      modelKey = expected.modelKey,
      configIdentity = util.deepCopy(expected.configIdentity),
      configKey = configVerification.stableKey(
        expected.configKey or (expected.configIdentity and expected.configIdentity.path)
      ),
    }
    if createsTarget then
      operationState.nextTarget(runtime.state, expectedTarget)
      active.targetGeneration = runtime.state.targetGeneration
    end
    active.phaseGeneration = runtime.state.phaseGeneration
    local context = C.ensureOperationContext(active)
    if context.concreteTarget == nil and active.operationCurrentTarget then
      operationContextModule.bindInitial(context, runtime.state, active.operationCurrentTarget, runtime.time.realMonotonicTime)
    end
    local contextWait, logicalTarget = operationContextModule.beginWait(
      context, runtime.state, expectedTarget, phase, runtime.time.realMonotonicTime
    )
    active.reloadWriteTarget = util.deepCopy(contextWait.writeTarget or active.operationCurrentTarget)
    active.logicalTarget = util.deepCopy(logicalTarget)
    active.operationCurrentTarget = nil
    if active.recoveryOnly then active.operationRecoveryTarget = nil end
    active.targetOwnershipConfirmed = false
    active.vehicleId = nil
    runtime.state.vehicleId = nil
    runtime.state.expectedTarget = util.deepCopy(logicalTarget)
    active.waitContext = operationState.captureContext(runtime.state, expectedTarget)
    expected.vehicleId = nil
    active.wait = lifecycle.createExpectation(expected)
    active.wait.context = util.deepCopy(active.waitContext)
    local expectedTuningMetadata = {}
    for _, change in ipairs(active.pendingTuningChanges or {}) do
      expectedTuningMetadata[change.name] = {
        minimum = change.minimum, maximum = change.maximum,
        tolerance = change.step and math.max(change.step * 0.45, 1e-9) or 1e-7,
      }
    end
    active.targetTracker = vehicleTargetTracker.create({
      token = active.token,
      operationId = runtime.state.operationId,
      operationGeneration = runtime.state.operationGeneration,
      phaseGeneration = runtime.state.phaseGeneration,
      targetGeneration = runtime.state.targetGeneration,
      phase = phase,
      vehicleId = nil,
      modelKey = active.wait.modelKey,
      configKey = active.wait.configKey,
      configIdentity = active.wait.configIdentity,
      parts = active.wait.parts,
      tuning = active.wait.tuning,
      tuningMetadata = expectedTuningMetadata,
      originalVehicleId = active.reloadWriteTarget and active.reloadWriteTarget.vehicleId,
      startedAt = active.wait.startedAt,
      timeout = active.waitTimeout or WAIT_TIMEOUT,
      recoveryOnly = active.recoveryOnly == true,
      stabilizer = {minimumFrames = 5, minimumScans = 2, pollInterval = 0.05, persistentTreeScans = 2},
      treeStabilizer = {minimumFrames = 2, minimumScans = 2, pollInterval = 0},
      requirePartsReadable = next(active.wait.parts or {}) ~= nil
        or (createsTarget and afterReload ~= "randomConfig"),
      requirePowertrainAvailable = active.safetyBaseline ~= nil
        and (active.safetyBaseline.classification == "drivable_combustion"
          or active.safetyBaseline.classification == "drivable_electric"
          or active.safetyBaseline.classification == "drivable_hybrid"),
      requireEnergyStorageAvailable = active.safetyBaseline ~= nil
        and (active.safetyBaseline.classification == "drivable_combustion"
          or active.safetyBaseline.classification == "drivable_electric"
          or active.safetyBaseline.classification == "drivable_hybrid"),
      coherentSamples = 2,
    })
    if active.reloadWriteTarget and active.reloadWriteTarget.vehicleId then
      vehicleTargetTracker.addCandidate(active.targetTracker, active.reloadWriteTarget.vehicleId, "reload_origin", {
        observedAt = runtime.time.realMonotonicTime,
        modelKey = active.reloadWriteTarget.modelKey,
        configKey = active.reloadWriteTarget.configKey,
      })
    end
    diagnosticsModule.write(runtime.diagnostics, "D", "lifecycle_wait_started", {
      phase = phase,
      waitReason = active.wait.reason,
      expectedEvent = active.wait.eventType,
      vehicleId = active.wait.vehicleId,
      modelKey = active.wait.modelKey,
      operationId = runtime.state.operationId,
      operationGeneration = runtime.state.operationGeneration,
      phaseGeneration = runtime.state.phaseGeneration,
      targetGeneration = runtime.state.targetGeneration,
      lifecyclePhase = runtime.state.phase,
    })
    C.setProgress(label, value)
    return true
  end

  local function recordReplacementCandidate(active, result, phase)
    if type(result) ~= "table" then return false, adapter.errorValue("vehicle_replace_rejected", "The replacement request returned no result") end
    active.expectedReplacementVehicleId = result.vehicleId
    active.replaceRequestModel = active.wait and active.wait.modelKey
    active.replaceRequestConfig = active.wait and (active.wait.configIdentity or active.wait.configKey)
    active.replaceIssuedAt = adapter.clock()
    active.replaceCorrelationStrategy = result.correlationStrategy
    active.spawnTransaction = util.deepCopy(result.spawnTransaction)
    local operationContext = C.ensureOperationContext(active)
    operationContext.spawnTransaction = util.deepCopy(result.spawnTransaction)
    if result.spawnTransaction then
      operationContext.requestedModel = result.spawnTransaction.requestedModel
      operationContext.requestedConfig = util.deepCopy(result.spawnTransaction.requestedConfig)
      operationContext.requestedPlacement = util.deepCopy(result.spawnTransaction.requestedPlacement)
      operationContext.worldVehicleIdsBefore = util.deepCopy(result.spawnTransaction.worldVehicleIdsBefore)
      operationContext.worldVehicleIdsAfter = util.deepCopy(result.spawnTransaction.worldVehicleIdsAfter)
      operationContext.returnedObjectEvidence = result.spawnTransaction.returnedObjectEvidence
      operationContext.returnedVehicleId = result.spawnTransaction.returnedVehicleId
      operationContext.rejectedVehicleIds = util.deepCopy(result.spawnTransaction.rejectedVehicleIds)
      operationContext.spawnOutcome = result.spawnTransaction.outcome
      local afterIds = result.spawnTransaction.worldVehicleIdsAfter or {}
      local present = {}
      for _, worldId in ipairs(afterIds) do present[tostring(worldId)] = true end
      for _, ownedId in ipairs(active.domainContext and active.domainContext.ownedTemporaryIds or {}) do
        if not present[tostring(ownedId)] then
          domainOperations.recordRemoval(
            runtime.domainOperations, ownedId, "replacement_world_snapshot_absent"
          )
        end
      end
    end
    if active.targetTracker and type(result.vehicleId) == "number" then
      vehicleTargetTracker.bindReturned(active.targetTracker, result.vehicleId, result.correlationStrategy)
    end
    if type(result.vehicleId) == "number" then
      domainOperations.expectAddition(active.domainContext, result.vehicleId)
      if active.backgroundTarget and type(active.lineupPlayerVehicleId) == "number" then
        local isolated, isolation = raceFocusGuard.restore({
          playerVehicleId = active.lineupPlayerVehicleId,
          candidateVehicleId = result.vehicleId,
          getCurrentVehicleId = adapter.getCurrentVehicleId,
          enterVehicle = adapter.enterVehicle,
        })
        active.playerFocusIsolation = util.deepCopy(type(isolation) == "table" and isolation or {
          reason = isolation,
        })
        if not isolated then
          return false, adapter.errorValue(isolation,
            "Race generation could not restore the preserved player focus", {
              playerVehicleId = active.lineupPlayerVehicleId,
              candidateVehicleId = result.vehicleId,
            })
        end
      end
      if active.backgroundTarget then
        for _, token in pairs(active.phaseCallbackTokens or {}) do token.expectedVehicleId = result.vehicleId end
      end
      local callbackToken = C.domainCallbackToken(active, phase, {
        expectedSlot = active.expectedSlot, expectedVehicleId = result.vehicleId,
      })
      if callbackToken then
        local registered, registerReason = domainOperations.registerCandidate(
          runtime.domainOperations, callbackToken, result.vehicleId, {
            source = "replace_return", created = result.vehicleId ~= active.originalVehicleId,
            observedAt = runtime.time.realMonotonicTime,
          }
        )
        if not registered then
          if registerReason == "owned_temporary_cardinality_violation" then
            spawnAdapter.deleteVehicle(result.vehicleId)
          end
          return false, adapter.errorValue(registerReason, "The replacement candidate belongs to a stale or foreign operation")
        end
      end
      operationContextModule.recordCandidate(C.ensureOperationContext(active), runtime.state, {
        vehicleId = result.vehicleId,
        source = "replace_return",
        observedAt = runtime.time.realMonotonicTime,
        operationId = runtime.state.operationId,
        operationGeneration = runtime.state.operationGeneration,
        targetGeneration = runtime.state.targetGeneration,
        modelKey = active.wait and active.wait.modelKey or active.modelKey,
        configKey = active.wait and active.wait.configKey,
        configIdentity = active.wait and active.wait.configIdentity,
        readStatus = "candidate_only",
        correlationEvidence = {strategy = result.correlationStrategy},
      })
    end
    if active.backgroundTarget and phase == "spawn" and type(result.vehicleId) == "number" then
      active.backgroundTargetVehicleId = result.vehicleId
      for _, callbackVehicleId in ipairs(active.unboundSpawnCallbacks or {}) do
        if callbackVehicleId ~= result.vehicleId then
          active.ignoredBackgroundCallbacks = active.ignoredBackgroundCallbacks + 1
        end
      end
      active.unboundSpawnCallbacks = {}
    end
    C.noteProgress(active, "target", "replacement_candidate_recorded")
    diagnosticsModule.write(runtime.diagnostics, "D", "replacement_candidate_recorded", {
      phase = phase,
      requestedModel = active.replaceRequestModel,
      requestedConfig = active.replaceRequestConfig,
      requestedTargetId = active.replaceTargetVehicleId,
      returnedTargetId = result.vehicleId,
      correlationStrategy = result.correlationStrategy,
    }, true)
    return true
  end

  function C.issueReplacement(active, modelKey, config, phase)
    active.replaceRequestModel = modelKey
    active.replaceRequestConfig = util.deepCopy(config)
    active.replaceIssuedAt = adapter.clock()
    active.replaceTargetVehicleId = active.reloadWriteTarget and active.reloadWriteTarget.vehicleId
      or active.vehicleId
    local capacity, capacityReason = domainOperations.canCreateTemporary(
      runtime.domainOperations, active.domainContext, active.replaceTargetVehicleId
    )
    if not capacity then
      return false, adapter.errorValue(capacityReason,
        "The operation already owns a live temporary vehicle and cannot create another")
    end
    active.replaceWriteInFlight = true
    local ok, result = adapter.replaceVehicle(
      modelKey, config, active.replaceTargetVehicleId,
      phase == "spawn" and active.lineupStagingPlacement or nil,
      active.backgroundTarget == true
    )
    active.replaceWriteInFlight = false
    if not ok then return false, result end
    local recorded, recordError = recordReplacementCandidate(active, result, phase)
    if not recorded then return false, recordError end
    if active.backgroundTarget and phase == "spawn" and type(result.vehicleId) == "number"
      and type(active.lineupStagingPlacement) == "table"
    then
      local placed, placementReason = spawnAdapter.placeVehicle(
        result.vehicleId, active.lineupStagingPlacement
      )
      if not placed then
        return false, adapter.errorValue("lineup_staging_apply_failed",
          "The Race candidate could not be moved to its owned staging slot", {
            vehicleId = result.vehicleId, expectedSlot = active.expectedSlot,
            reason = placementReason,
          })
      end
      active.stagingPlacementApplied = true
      active.stagingPlacementVehicleId = result.vehicleId
      C.noteProgress(active, "binding", "candidate_staging_placement_requested")
    end
    return true, result
  end

  function C.isUnsafeCorrelationFailure(errorData)
    local code = type(errorData) == "table" and errorData.code
    return code == "vehicle_replace_target_ambiguous"
      or code == "vehicle_replace_target_unavailable"
      or code == "vehicle_replace_event_ambiguous"
      or code == "vehicle_switched"
  end

  function C.cancelOperation(code, message)
    if not runtime.state.busy then return end
    local active = runtime.active
    if active then
      C.setLifecyclePhase(active, "cancelling", false, code or "operation_cancelled")
      active.token = operationState.invalidate(runtime.state, code or "operation_cancelled", {
        operation = true, target = true,
      })
      active.operationGeneration = runtime.state.operationGeneration
      active.phaseGeneration = runtime.state.phaseGeneration
      active.targetGeneration = runtime.state.targetGeneration
      vehicleRecovery.cleanup(active)
    end
    local failure = services.recovery.failureRecord(runtime.active, "lifecycle", adapter.errorValue(code or "operation_cancelled", message or "Operation cancelled"))
    runtime.lastFailure = failure
    C.finishOperation(false, failure.code, failure.message, {failure = failure}, "cancelled")
  end

  function C.cancelCurrentOperation()
    if not runtime.state.busy or not runtime.active then return false end
    local active = runtime.active
    local isDNA = type(active.kind) == "string" and active.kind:sub(1, 3) == "dna"
    local code = isDNA and "dna_partial_cancelled" or "operation_cancelled"
    local message = isDNA and "Vehicle DNA operation cancelled by the user" or "Operation cancelled by the user"
    if active.destructiveStarted then
      C.setLifecyclePhase(active, "cancelling", false, "user_cancel")
      active.token = operationState.invalidate(runtime.state, "user_cancel", {
        operation = true, target = true,
      })
      active.operationGeneration = runtime.state.operationGeneration
      active.phaseGeneration = runtime.state.phaseGeneration
      active.targetGeneration = runtime.state.targetGeneration
      services.recovery.failActive(adapter.errorValue(code, message), true, active.phase or "lifecycle", {requestedByUser = true})
    else
      C.cancelOperation(code, message)
    end
    return true
  end

  return C
end

return M
