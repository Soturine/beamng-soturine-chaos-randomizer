-- Routes BeamNG vehicle events and the target poll to the operation that owns them.
-- A callback acts only after proving operation, generation and vehicle.

local baselineSemantics = require("ge/extensions/soturineChaosRandomizer/baselineSemantics")
local candidateIsolation = require("ge/extensions/soturineChaosRandomizer/candidateIsolation")
local configVerification = require("ge/extensions/soturineChaosRandomizer/configVerification")
local contentIndex = require("ge/extensions/soturineChaosRandomizer/contentIndex")
local criticalRepair = require("ge/extensions/soturineChaosRandomizer/criticalRepair")
local diagnosticsModule = require("ge/extensions/soturineChaosRandomizer/diagnostics")
local domainOperations = require("ge/extensions/soturineChaosRandomizer/runtime/domainOperations")
local historyModule = require("ge/extensions/soturineChaosRandomizer/history")
local historyTransaction = require("ge/extensions/soturineChaosRandomizer/historyTransaction")
local managedRegistry = require("ge/extensions/soturineChaosRandomizer/managedVehicleRegistry")
local operationContextModule = require("ge/extensions/soturineChaosRandomizer/runtime/operationContext")
local operationState = require("ge/extensions/soturineChaosRandomizer/operationState")
local partBatchRecovery = require("ge/extensions/soturineChaosRandomizer/partBatchRecovery")
local raceFocusGuard = require("ge/extensions/soturineChaosRandomizer/raceFocusGuard")
local spawnAdapter = require("ge/extensions/soturineChaosRandomizer/spawnApiAdapter")
local timeSource = require("ge/extensions/soturineChaosRandomizer/timeSource")
local util = require("ge/extensions/soturineChaosRandomizer/util")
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
  local WAIT_TIMEOUT = ctx.WAIT_TIMEOUT

  local function completeStableTarget(vehicleId, verificationState, verificationDetails)
    local active = runtime.active
    local elapsed = adapter.clock() - (active.wait.startedAt or adapter.clock())
    diagnosticsModule.write(runtime.diagnostics, "D", "vehicle_target_stable", {
      eventReceived = "stable_player_target",
      expectedEvent = active.wait.eventType,
      phase = active.wait.phase,
      stateVerified = true,
      verificationStrategy = verificationDetails and verificationDetails.strategy,
      identityConfirmed = verificationDetails and verificationDetails.identityConfirmed,
      elapsed = elapsed,
      lifecycle = active.lastTargetMetrics,
    }, true)

    local completedPhase = active.wait.phase
    local afterReload = active.afterReload
    local stableTarget = services.operation.targetDescriptor(verificationState) or {
      vehicleId = vehicleId,
      modelKey = active.wait.modelKey,
      configKey = configVerification.stableKey(
        active.wait.configKey or (active.wait.configIdentity and active.wait.configIdentity.path)
      ),
    }
    stableTarget.vehicleId = vehicleId
    if active.recoveryOnly then active.operationRecoveryTarget = util.deepCopy(stableTarget)
    else active.operationCurrentTarget = util.deepCopy(stableTarget) end
    runtime.state.expectedTarget = util.deepCopy(stableTarget)
    active.readBackStatus = "ready"
    active.lastAcceptedCheckpoint = completedPhase .. "_readback_confirmed"
    services.operation.noteProgress(active, "readback", "target_identity_and_tree_confirmed")
    active.wait = nil
    active.waitContext = nil
    active.targetTracker = nil
    active.vehicleId = vehicleId
    runtime.state.vehicleId = vehicleId
    if completedPhase == "spawn" or completedPhase == "parts" or completedPhase == "tuning"
      or completedPhase == "undo" or completedPhase == "rollback" or completedPhase == "dna_base_spawn"
      or completedPhase == "dna_parts" or completedPhase == "dna_tuning" or completedPhase == "part_batch_rollback"
      or completedPhase == "part_isolation_test" or completedPhase == "fuel_guard"
      or completedPhase == "critical_repair"
    then
      active.reloadCount = (active.reloadCount or 0) + 1
    end
    active.readbackCount = (active.readbackCount or 0) + 1
    if active.reloadStartedAt then
      active.reloadDuration = (active.reloadDuration or 0)
        + math.max(0, runtime.time.realMonotonicTime - active.reloadStartedAt)
      active.reloadStartedAt = nil
    end
    if completedPhase == "parts" or completedPhase == "dna_parts"
      or completedPhase == "part_batch_rollback" or completedPhase == "part_isolation_test"
      or completedPhase == "critical_repair"
    then active.partsReloadCount = (active.partsReloadCount or 0) + 1 end
    if completedPhase == "tuning" or completedPhase == "dna_tuning"
      or completedPhase == "fuel_guard"
    then active.tuningReloadCount = (active.tuningReloadCount or 0) + 1 end
    if completedPhase == "critical_repair" or completedPhase == "part_batch_rollback"
      or completedPhase == "part_isolation_test"
    then active.repairReloadCount = (active.repairReloadCount or 0) + 1 end

    if completedPhase == "parts" or completedPhase == "part_isolation_test"
      or completedPhase == "part_batch_rollback" or completedPhase == "dna_parts"
      or completedPhase == "critical_repair"
    then
      services.operation.setLifecyclePhase(active, "verifying_parts", false, "parts_reload_verified")
    elseif completedPhase == "tuning" or completedPhase == "dna_tuning" or completedPhase == "fuel_guard" then
      services.operation.setLifecyclePhase(active, "verifying_tuning", false, "tuning_reload_verified")
    end

    if completedPhase == "spawn" then
      active.baseConfirmed = true
      local baseOk, baseSnapshot = adapter.captureCurrentState(
        active.kind, active.seed, active.vehicleId, active.backgroundTarget == true
      )
      if baseOk then
        active.operationCandidateBase = util.deepCopy(baseSnapshot)
        baselineSemantics.setSelectedCandidate(active.baselines, baseSnapshot)
        baselineSemantics.setCleanCandidate(active.baselines, baseSnapshot)
        vehicleRecovery.rememberReadable(runtime.recovery, baseSnapshot)
      end
      if afterReload == "randomConfig" then
        services.chaos.completeRandomConfig(active, verificationDetails)
      else
        operationState.transition(runtime.state, "scanning", false)
        active.pass = 1
        services.chaos.processMutationPass(active)
      end
    elseif completedPhase == "parts" then
      active.pass = active.pass + 1
      operationState.transition(runtime.state, "scanning", false)
      services.chaos.processMutationPass(active)
    elseif completedPhase == "critical_repair" then
      local repairPlan = active.criticalRepairPlan or {repairs = {}}
      local repaired = criticalRepair.repairedPaths(repairPlan)
      for index = #active.changes, 1, -1 do
        if repaired[active.changes[index].slotPath] then table.remove(active.changes, index) end
      end
      for _, repair in ipairs(repairPlan.repairs or {}) do
        active.mutatedPaths[repair.slotPath] = true
        if active.slotLedger then
          for _, entry in pairs(active.slotLedger.entries or {}) do
            if entry.slotPath == repair.slotPath then
              entry.status = "repaired_critical_dependency"
              entry.reason = "critical_protection_precedence"
              entry.rollbackCount = (entry.rollbackCount or 0) + 1
            end
          end
        end
      end
      active.currentBatch = nil
      active.batchRollbackDecisions = nil
      if active.batchRecovery then active.batchRecovery.currentBatch = nil end
      active.criticalRepairSucceeded = true
      active.nonFatalPartial = true
      active.warnings[#active.warnings + 1] = string.format(
        "Repaired %d proven functional item(s) while retaining unrelated chaos changes.",
        #(repairPlan.repairs or {})
      )
      local acceptedOk, acceptedSnapshot = adapter.captureCurrentState(
        "critical_repair_accepted", active.seed, active.vehicleId,
        active.backgroundTarget == true
      )
      if acceptedOk then
        baselineSemantics.acceptGenerated(active.baselines, acceptedSnapshot, {
          phase = "critical_repair", repairs = util.deepCopy(repairPlan.repairs or {}),
        })
        active.operationCurrentSnapshot = util.deepCopy(acceptedSnapshot)
      end
      diagnosticsModule.write(runtime.diagnostics, "I", "critical_dependency_repair_completed", {
        repairs = repairPlan.repairs, sourceType = repairPlan.sourceType,
        retainedMutationCount = repairPlan.retainedMutationCount,
      }, true)
      local continuation = active.criticalRepairContinuation
      local originPhase = active.criticalRepairOriginPhase
      active.criticalRepairPlan = nil
      active.criticalRepairContinuation = nil
      active.criticalRepairOriginPhase = nil
      if continuation == "parts" then
        operationState.transition(runtime.state, "scanning", false)
        services.chaos.processMutationPass(active)
      elseif originPhase and originPhase:find("dna", 1, true) then
        services.dna.validateDNAFinal(active)
      elseif active.kind == "randomConfig" then
        services.chaos.completeRandomConfig(active, verificationDetails)
      else
        services.chaos.completeChaos(active)
      end
    elseif completedPhase == "part_isolation_test" then
      local successfulBatch = util.deepCopy(active.currentBatch or {})
      candidateIsolation.record(active.candidateIsolation, true)
      for _, decision in ipairs(successfulBatch) do
        active.changes[#active.changes + 1] = util.deepCopy(decision)
        active.mutatedPaths[decision.slotPath] = true
        local recorded, successDetails = contentIndex.recordSuccess(runtime.index, "part", {
          modelKey = active.modelKey or (active.selectedModel and active.selectedModel.key),
          slotPath = decision.slotPath, candidate = decision.selectedPart,
        }, os.time())
        if recorded then diagnosticsModule.write(runtime.diagnostics, "D", "part_candidate_isolated_success", successDetails) end
      end
      active.currentBatch = nil
      active.batchRecovery.currentBatch = nil
      operationState.transition(runtime.state, "scanning", false)
      services.recovery.applyNextIsolationBatch(active)
    elseif completedPhase == "part_batch_rollback" then
      partBatchRecovery.finishRollback(active.batchRecovery, true)
      for _, decision in ipairs(active.batchRollbackDecisions or {}) do
        active.mutatedPaths[decision.slotPath] = nil
        for index = #active.changes, 1, -1 do
          if active.changes[index].slotPath == decision.slotPath
            and active.changes[index].selectedPart == decision.selectedPart
          then
            table.remove(active.changes, index)
            break
          end
        end
      end
      active.batchRollbackDecisions = nil
      active.currentBatch = nil
      vehicleStabilizer.observeTreeIssue(active.treeStabilizer, nil)
      operationState.transition(runtime.state, "scanning", false)
      if active.candidateIsolation then
        services.recovery.applyNextIsolationBatch(active)
      else
        active.previousScan = nil
        active.pass = active.pass + 1
        services.chaos.processMutationPass(active)
      end
    elseif completedPhase == "tuning" then
      operationState.transition(runtime.state, "tuning", false)
      services.chaos.processTuningReadback(active)
    elseif completedPhase == "fuel_guard" then
      operationState.transition(runtime.state, "tuning", false)
      active.energyGuardPendingPlan = nil
      local continuation = active.energyGuardContinuation
      active.energyGuardComplete = false
      if services.safety.ensureEnergyStorageFloor(active, continuation) then return end
      if continuation == "random_config" then
        services.chaos.completeRandomConfig(active, verificationDetails)
      elseif continuation == "dna_validation" then
        services.dna.validateDNAFinal(active)
      else
        services.chaos.completeChaos(active)
      end
    elseif completedPhase == "undo" then
      historyModule.pop(runtime.history)
      services.operation.finishOperation(true, "undo_completed", "Previous vehicle state restored", {model = active.originalState.modelKey})
    elseif completedPhase == "rollback" then
      local originalFailure = active.rollbackFailure or services.recovery.failureRecord(active, "rollback", adapter.errorValue("operation_failed", "Operation failed"))
      historyTransaction.rollbackSucceeded(active, runtime.history, historyModule.pop)
      local readable, recoverySnapshot = adapter.captureCurrentState(
        "recovery", active.seed, active.vehicleId, active.backgroundTarget == true
      )
      if readable then vehicleRecovery.rememberReadable(runtime.recovery, recoverySnapshot) end
      local recoveryStep = active.recoveryStep or "previous"
      services.operation.finishOperation(false, originalFailure.code, originalFailure.message .. "; vehicle recovery completed", {
        rollback = "completed",
        recoveryStep = recoveryStep,
        recoveryTier = active.recoveryTier,
        recoveryOutcome = "restored_explicit_snapshot",
        locksRequireReview = (active.recoveryTier or 6) >= 4,
        originalFailure = originalFailure,
      })
    elseif completedPhase == "dna_base_spawn" then
      active.baseConfirmed = true
      active.dnaPass = 1
      operationState.transition(runtime.state, "scanning", false)
      services.dna.runDNATargetPreflight(active)
    elseif completedPhase == "dna_parts" then
      active.currentBatch = nil
      operationState.transition(runtime.state, "scanning", false)
      services.dna.processDNAParts(active)
    elseif completedPhase == "dna_tuning" then
      operationState.transition(runtime.state, "painting", false)
      services.dna.startDNAPaint(active)
    end
  end

  local function nominateSpawnDirectorCandidate(vehicleId, source, oldId)
    local run = runtime.spawnDirector.run
    local pending = run and run.active and run.pendingVerification
    if not pending or type(vehicleId) ~= "number" or vehicleId < 0 then return false end
    if source == "switch" and oldId ~= pending.vehicleId then return false end
    if vehicleId == pending.vehicleId then return true end
    pending.candidateIds = pending.candidateIds or {}
    pending.candidateSeen = pending.candidateSeen or {}
    local key = tostring(vehicleId)
    if pending.candidateSeen[key] then return true end
    if #pending.candidateIds >= 8 then return false end
    pending.candidateSeen[key] = true
    pending.candidateIds[#pending.candidateIds + 1] = vehicleId
    pending.lastCandidateSource = source
    return true
  end

  function C.restoreRacePlayerFocus(active, candidateVehicleId, source)
    if not active or active.backgroundTarget ~= true
      or type(active.lineupPlayerVehicleId) ~= "number"
    then return true end
    local restored, report = raceFocusGuard.restore({
      playerVehicleId = active.lineupPlayerVehicleId,
      candidateVehicleId = candidateVehicleId,
      getCurrentVehicleId = adapter.getCurrentVehicleId,
      enterVehicle = adapter.enterVehicle,
    })
    active.playerFocusIsolation = util.deepCopy(type(report) == "table" and report or {
      reason = report, source = source,
    })
    diagnosticsModule.write(runtime.diagnostics, restored and "D" or "E",
      restored and "race_player_focus_verified" or "race_player_focus_restore_failed", {
        source = source, candidateVehicleId = candidateVehicleId,
        playerVehicleId = active.lineupPlayerVehicleId,
        report = util.deepCopy(report),
      }, not restored)
    return restored, report
  end

  function C.onVehicleSpawned(vehicleId)
    nominateSpawnDirectorCandidate(vehicleId, "spawn")
    if not runtime.state.busy or not runtime.active or not runtime.active.targetTracker then return end
    local active = runtime.active
    if active.backgroundTarget then
      local expectedVehicleId = active.backgroundTargetVehicleId
        or active.expectedReplacementVehicleId or active.vehicleId
      if expectedVehicleId == nil and active.replaceWriteInFlight == true then
        if #active.unboundSpawnCallbacks < 16 then
          active.unboundSpawnCallbacks[#active.unboundSpawnCallbacks + 1] = vehicleId
        else
          active.ignoredBackgroundCallbacks = active.ignoredBackgroundCallbacks + 1
        end
        diagnosticsModule.write(runtime.diagnostics, "D", "background_spawn_callback_deferred", {
          vehicleId = vehicleId, expectedSlot = active.expectedSlot,
        })
        return
      end
      if type(expectedVehicleId) == "number" and vehicleId ~= expectedVehicleId then
        active.ignoredBackgroundCallbacks = active.ignoredBackgroundCallbacks + 1
        diagnosticsModule.write(runtime.diagnostics, "W", "background_spawn_callback_ignored", {
          vehicleId = vehicleId, expectedVehicleId = expectedVehicleId,
          expectedSlot = active.expectedSlot,
        }, true)
        return
      end
    end
    local owner = domainOperations.ownership(runtime.domainOperations, vehicleId)
    if owner and (owner.domain ~= active.domain or owner.operationId ~= active.domainContext.operationId
      or owner.generation ~= active.domainContext.generation)
    then
      if owner.managed and not owner.accepted then
        domainOperations.markOrphan(runtime.domainOperations, vehicleId, "ignored_stale_callback")
        domainOperations.reap(
          runtime.domainOperations, spawnAdapter.deleteVehicle,
          {domain = owner.domain, operationId = owner.operationId}
        )
      end
      runtime.state.staleCallbackCount = runtime.state.staleCallbackCount + 1
      diagnosticsModule.write(runtime.diagnostics, "W", "ignored_stale_callback", {
        source = "onVehicleSpawned", vehicleId = vehicleId,
        callbackDomain = owner.domain, activeDomain = active.domain,
        callbackOperationId = owner.operationId, activeOperationId = active.domainContext.operationId,
        cleanupResult = owner.managed and not owner.accepted and "orphan_removed" or "foreign_vehicle_preserved",
      }, true)
      return
    end
    local expectedCallbackVehicleId = active.expectedReplacementVehicleId
      or active.backgroundTargetVehicleId
    local callbackCorrelated = expectedCallbackVehicleId == nil
      or tonumber(expectedCallbackVehicleId) == tonumber(vehicleId)
    if callbackCorrelated then
      C.restoreRacePlayerFocus(active, vehicleId, "onVehicleSpawned")
      local domainToken = active.phaseCallbackTokens and active.phaseCallbackTokens.onVehicleSpawned
        or services.operation.domainCallbackToken(active, "onVehicleSpawned", {
          expectedVehicleId = vehicleId, expectedSlot = active.expectedSlot,
        })
      local domainAccepted, domainReason = domainOperations.registerCandidate(
        runtime.domainOperations, domainToken, vehicleId, {
          source = "onVehicleSpawned", created = vehicleId ~= active.originalVehicleId,
          observedAt = runtime.time.realMonotonicTime,
        }
      )
      if not domainAccepted then
        runtime.state.staleCallbackCount = runtime.state.staleCallbackCount + 1
        diagnosticsModule.write(runtime.diagnostics, "W", domainReason, {
          source = "onVehicleSpawned", vehicleId = vehicleId, activeDomain = active.domain,
        }, true)
        return
      end
      operationContextModule.recordCandidate(services.operation.ensureOperationContext(active), runtime.state, {
        vehicleId = vehicleId,
        source = "onVehicleSpawned",
        observedAt = runtime.time.realMonotonicTime,
        operationId = runtime.state.operationId,
        operationGeneration = runtime.state.operationGeneration,
        targetGeneration = runtime.state.targetGeneration,
        readStatus = "candidate_only",
      })
    else
      diagnosticsModule.write(runtime.diagnostics, "D", "callback_vehicle_mismatch_observed_only", {
        source = "onVehicleSpawned", vehicleId = vehicleId,
        expectedVehicleId = expectedCallbackVehicleId,
      })
    end
    local accepted, reason = vehicleTargetTracker.onSpawned(active.targetTracker, vehicleId)
    if not accepted and reason == "stale_callback_rejected" then
      runtime.state.staleCallbackCount = runtime.state.staleCallbackCount + 1
      diagnosticsModule.write(runtime.diagnostics, "E",
        active.recoveryOnly and "recovery_target_received_stale_mutation" or "stale_callback_rejected", {
          source = "onVehicleSpawned",
          phase = active.phase,
          vehicleId = vehicleId,
          recoveryOnly = active.recoveryOnly == true,
          operationGeneration = runtime.state.operationGeneration,
          phaseGeneration = runtime.state.phaseGeneration,
          targetGeneration = runtime.state.targetGeneration,
        }, true)
      return
    end
    services.operation.noteProgress(active, "target", "vehicle_spawn_callback")
    diagnosticsModule.write(runtime.diagnostics, "D", "vehicle_target_candidate", {
      source = "onVehicleSpawned",
      phase = active.phase,
      vehicleId = vehicleId,
      classification = reason,
    })
  end

  function C.processTargetTracking()
    local active = runtime.active
    if not runtime.state.busy or not active or not active.wait or not active.targetTracker then return false end
    local now = runtime.time.realMonotonicTime
    if not vehicleStabilizer.shouldPoll(active.targetTracker.stabilizer, now) then return true end
    local verificationVehicleId = active.backgroundTarget
      and (active.backgroundTargetVehicleId or active.expectedReplacementVehicleId or active.vehicleId)
      or nil
    local okState, stateOrError = adapter.getVerificationState(
      verificationVehicleId, active.backgroundTarget == true
    )
    local observed = okState and stateOrError or nil
    if okState then
      if observed.readStatus and observed.readStatus ~= "ready" then
        active.readUnavailable = active.readUnavailable or {count = 0, firstAt = now}
        active.readUnavailable.count = active.readUnavailable.count + 1
        active.readUnavailable.lastCode = observed.readStatus
        active.readUnavailable.lastAt = now
      else
        active.readUnavailable = nil
      end
    else
      local readCode = type(stateOrError) == "table" and stateOrError.code or "config_read_unavailable"
      active.readUnavailable = active.readUnavailable or {count = 0, firstAt = now}
      active.readUnavailable.count = active.readUnavailable.count + 1
      active.readUnavailable.lastCode = readCode
      active.readUnavailable.lastAt = now
    end
    local context = util.deepCopy(active.waitContext or {})
    local status, reason, details = vehicleTargetTracker.observe(active.targetTracker, active.token, observed, now, context)
    active.lastTargetMetrics = vehicleTargetTracker.summary(active.targetTracker, now)
    if active.lastTargetMetrics.identityConfirmed and active.lastTargetMetrics.treeStatus ~= "not_required"
      and runtime.state.phase ~= "stabilizing_tree" then
      services.operation.setLifecyclePhase(active, "stabilizing_tree",
        active.currentWaitTimeout or active.waitTimeout or WAIT_TIMEOUT, "target_identity_confirmed")
      active.targetTracker.phaseGeneration = runtime.state.phaseGeneration
      active.waitContext.phaseGeneration = runtime.state.phaseGeneration
      services.operation.noteProgress(active, "binding", "target_identity_confirmed")
    end
    if status == "stable" then
      local rebound, concreteOrReason = operationContextModule.rebindConcreteTarget(
        services.operation.ensureOperationContext(active), runtime.state, {
          vehicleId = details.vehicleId,
          source = active.backgroundTarget and "stable_background_read" or "stable_player_read",
          observedAt = now,
          operationId = runtime.state.operationId,
          operationGeneration = runtime.state.operationGeneration,
          targetGeneration = runtime.state.targetGeneration,
          modelKey = details.state.modelKey,
          configKey = details.state.configKey,
          configIdentity = details.state.configIdentity,
          playerIndex = active.backgroundTarget ~= true and (details.state.playerIndex or 0) or nil,
          targetRole = details.state.targetRole,
          readStatus = details.state.readStatus,
          coherentTargetRead = details.state.coherentTargetRead == true,
          stable = true,
          correlationEvidence = {
            identityConfirmed = true,
            treeStatus = active.lastTargetMetrics.treeStatus,
            returnedVehicleId = active.targetTracker.returnedVehicleId,
          },
        }, now
      )
      if not rebound then
        services.recovery.failActive(adapter.errorValue(concreteOrReason, "The stable player target could not be rebound", {
          lifecycle = active.lastTargetMetrics,
        }), true, active.wait and active.wait.phase or "lifecycle")
        return true
      end
      local concrete = util.deepCopy(concreteOrReason)
      active.targetOwnershipConfirmed = true
      active.targetOwnershipConfirmedAt = now
      active.vehicleId = concrete.vehicleId
      active.reloadWriteTarget = nil
      if active.recoveryOnly then active.operationRecoveryTarget = concrete
      else active.operationCurrentTarget = concrete end
      runtime.state.vehicleId = concrete.vehicleId
      runtime.state.expectedTarget = util.deepCopy(active.logicalTarget)
      active.lastAcceptedCheckpoint = "concrete_target_rebound"
      services.operation.noteProgress(active, "binding", "concrete_target_rebound")
      diagnosticsModule.write(runtime.diagnostics, "I", "concrete_target_rebound", {
        target = concrete,
        logicalTarget = util.deepCopy(active.logicalTarget),
        treeStatus = active.lastTargetMetrics.treeStatus,
        returnedVehicleId = active.targetTracker.returnedVehicleId,
        clocks = timeSource.snapshot(runtime.time),
        operationGeneration = runtime.state.operationGeneration,
        phaseGeneration = runtime.state.phaseGeneration,
        targetGeneration = runtime.state.targetGeneration,
      }, true)
      services.operation.noteProgress(active, "readback", "target_tree_converged")
      completeStableTarget(details.vehicleId, details.state, details.verification)
      return true
    end
    if status == "cancelled" then
      services.operation.cancelOperation("vehicle_switched", "Operation cancelled because the player selected an unrelated vehicle")
      return true
    end
    if status == "failed" then
      local phase = active.wait and active.wait.phase or active.phase or "lifecycle"
      if (phase == "parts" or phase == "part_isolation_test") and active.currentBatch then
        local recovering, recoveryReason = services.recovery.attemptPartBatchRollback(active, reason)
        if recovering then return true end
        diagnosticsModule.write(runtime.diagnostics, "E", "part_batch_recovery_exhausted", {
          reason = recoveryReason, lifecycle = active.lastTargetMetrics,
        }, true)
      end
      if phase == "rollback" then
        diagnosticsModule.write(runtime.diagnostics, "E", "vehicle_recovery_step_failed", {
          step = active.recoveryStep, reason = reason, lifecycle = active.lastTargetMetrics,
        }, true)
        services.recovery.startNextRecovery(active)
      else
        services.recovery.failActive(adapter.errorValue(reason, "The vehicle did not stabilize before timeout", {
          lifecycle = active.lastTargetMetrics,
          lastReadError = not okState and stateOrError or nil,
        }), true, phase)
      end
      return true
    end
    if reason ~= active.lastTargetReason then
      active.lastTargetReason = reason
      diagnosticsModule.write(runtime.diagnostics, "D", "vehicle_target_stabilizing", {
        phase = active.phase,
        reason = reason,
        lifecycle = active.lastTargetMetrics,
        readError = not okState and stateOrError or nil,
      })
    end
    return true
  end

  function C.onVehicleSwitched(oldId, newId, player)
    local playerSwitch = player == nil or player == 0
    if runtime.state.busy and runtime.active and runtime.active.backgroundTarget and playerSwitch then
      local active = runtime.active
      if tonumber(newId) == tonumber(active.lineupPlayerVehicleId) then
        active.ignoredBackgroundCallbacks = active.ignoredBackgroundCallbacks + 1
        diagnosticsModule.write(runtime.diagnostics, "D", "background_operation_player_focus_already_restored", {
          oldId = oldId, newId = newId, player = player, expectedSlot = active.expectedSlot,
        })
        return
      end
      local restored, restoreReason = C.restoreRacePlayerFocus(
        active, newId, "onVehicleSwitched"
      )
      active.ignoredBackgroundCallbacks = active.ignoredBackgroundCallbacks + 1
      diagnosticsModule.write(runtime.diagnostics, restored and "D" or "E",
        "background_operation_player_switch_restored", {
          oldId = oldId, newId = newId, player = player,
          expectedSlot = active.expectedSlot, restored = restored,
          reason = restoreReason,
        }, not restored)
      return
    end
    if playerSwitch then nominateSpawnDirectorCandidate(newId, "switch", oldId) end
    if runtime.stress and runtime.stress.active and not runtime.state.busy
      and (player == nil or player == 0)
      and newId ~= runtime.stress.vehicleId
    then
      services.stressTest.cancelDeveloperStressInternal("vehicle_changed")
      return
    end
    if not runtime.state.busy or not runtime.active then return end
    local active = runtime.active
    if player == nil or player == 0 then
      local owner = domainOperations.ownership(runtime.domainOperations, newId)
      if owner and (owner.domain ~= active.domain or owner.operationId ~= active.domainContext.operationId
        or owner.generation ~= active.domainContext.generation)
      then
        runtime.state.staleCallbackCount = runtime.state.staleCallbackCount + 1
        diagnosticsModule.write(runtime.diagnostics, "W", "ignored_stale_callback", {
          source = "onVehicleSwitched", oldId = oldId, newId = newId,
          callbackDomain = owner.domain, activeDomain = active.domain,
          callbackOperationId = owner.operationId, activeOperationId = active.domainContext.operationId,
        }, true)
        services.operation.cancelOperation("foreign_vehicle_switch", "Operation cancelled because the player switched to a vehicle owned by another domain")
        return
      end
    end
    if active.targetTracker then
      if player == nil or player == 0 then
        local expectedCallbackVehicleId = active.expectedReplacementVehicleId
          or active.backgroundTargetVehicleId
        local callbackCorrelated = active.replaceWriteInFlight ~= true
          and (expectedCallbackVehicleId == nil
            or tonumber(expectedCallbackVehicleId) == tonumber(newId))
        if callbackCorrelated then
          local domainToken = active.phaseCallbackTokens and active.phaseCallbackTokens.onVehicleSwitched
            or services.operation.domainCallbackToken(active, "onVehicleSwitched", {
              expectedVehicleId = newId, expectedSlot = active.expectedSlot,
            })
          local registered, registerReason = domainOperations.registerCandidate(
            runtime.domainOperations, domainToken, newId, {
              source = "onVehicleSwitched", created = newId ~= active.originalVehicleId,
              observedAt = runtime.time.realMonotonicTime,
            }
          )
          if not registered then
            runtime.state.staleCallbackCount = runtime.state.staleCallbackCount + 1
            diagnosticsModule.write(runtime.diagnostics, "W", registerReason, {
              source = "onVehicleSwitched", oldId = oldId, newId = newId,
            }, true)
            return
          end
          operationContextModule.recordCandidate(services.operation.ensureOperationContext(active), runtime.state, {
            vehicleId = newId,
            source = "onVehicleSwitched",
            observedAt = runtime.time.realMonotonicTime,
            operationId = runtime.state.operationId,
            operationGeneration = runtime.state.operationGeneration,
            targetGeneration = runtime.state.targetGeneration,
            playerIndex = 0,
            readStatus = "candidate_only",
            correlationEvidence = {oldId = oldId},
          })
        else
          diagnosticsModule.write(runtime.diagnostics, "D", "callback_vehicle_mismatch_observed_only", {
            source = "onVehicleSwitched", oldId = oldId, newId = newId,
            expectedVehicleId = expectedCallbackVehicleId,
            replaceWriteInFlight = active.replaceWriteInFlight == true,
          })
        end
      end
      local accepted, reason = vehicleTargetTracker.onSwitched(
        active.targetTracker, oldId, newId, player,
        active.replaceWriteInFlight == true
      )
      if not accepted and reason == "stale_callback_rejected" then
        runtime.state.staleCallbackCount = runtime.state.staleCallbackCount + 1
        diagnosticsModule.write(runtime.diagnostics, "E",
          active.recoveryOnly and "recovery_target_received_stale_mutation" or reason, {
            source = "onVehicleSwitched", oldId = oldId, newId = newId, player = player,
            recoveryOnly = active.recoveryOnly == true,
            operationGeneration = runtime.state.operationGeneration,
            phaseGeneration = runtime.state.phaseGeneration,
            targetGeneration = runtime.state.targetGeneration,
          }, true)
        return
      end
      services.operation.noteProgress(active, "target", "vehicle_switch_callback")
      diagnosticsModule.write(runtime.diagnostics, "D", "vehicle_switch_observed", {
        phase = active.phase, oldId = oldId, newId = newId, player = player, classification = reason,
      })
      return
    end
    if (player == nil or player == 0) and newId ~= runtime.state.vehicleId then
      if runtime.stress and runtime.stress.active then
        services.stressTest.cancelDeveloperStressInternal("vehicle_changed")
      else
        services.operation.cancelOperation("vehicle_switched", "Operation cancelled because the active vehicle changed")
      end
    end
  end

  function C.onVehicleDestroyed(vehicleId, destructionReason)
    if type(spawnAdapter.invalidateDimensions) == "function" then
      spawnAdapter.invalidateDimensions(vehicleId)
    end
    local normalizedReason = util.normalizeText(type(destructionReason) == "table"
      and (destructionReason.reason or destructionReason.cause) or destructionReason)
    local correlatedCause = normalizedReason:find("instabil", 1, true)
      and "INSTABILITY_CONFIRMED" or "UNKNOWN_FAILURE"
    domainOperations.recordRemoval(runtime.domainOperations, vehicleId, correlatedCause)
    local spawnPending = runtime.spawnDirector.run and runtime.spawnDirector.run.pendingVerification
    local expectedSpawnReplacement = spawnPending and spawnPending.vehicleId == vehicleId
    local managed, managedEntry = managedRegistry.destroyed(runtime.managedVehicles, vehicleId)
    if managed and managedEntry and expectedSpawnReplacement then
      managedEntry.status = "loading"
      managedEntry.failureReason = "awaiting_replacement_candidate"
    elseif managed and managedEntry and runtime.lineup.current then
      for _, competitor in ipairs(runtime.lineup.current.competitors or {}) do
        if competitor.managedHandle == managedEntry.handle then competitor.raceStatus = "DNF"; break end
      end
    end
    if runtime.stress and runtime.stress.active and not runtime.state.busy
      and vehicleId == runtime.stress.vehicleId
    then
      services.stressTest.cancelDeveloperStressInternal("vehicle_destroyed")
      return
    end
    if runtime.stress and runtime.stress.active and runtime.state.busy and vehicleId == runtime.state.vehicleId then
      services.stressTest.cancelDeveloperStressInternal("vehicle_destroyed")
      return
    end
    if runtime.state.busy and runtime.active then
      local active = runtime.active
      if active.targetTracker then
        vehicleTargetTracker.onDestroyed(active.targetTracker, vehicleId)
        if active.operationContext then
          operationContextModule.markDestroyed(active.operationContext, vehicleId)
        end
        diagnosticsModule.write(runtime.diagnostics, "D", "vehicle_target_destroyed_observed", {
          phase = active.phase, vehicleId = vehicleId, destructionReason = destructionReason,
          correlatedCause = correlatedCause,
        })
        return
      end
      if vehicleId == runtime.state.vehicleId or vehicleId == active.expectedReplacementVehicleId then
        services.operation.cancelOperation("vehicle_destroyed", "Operation cancelled because the active vehicle disappeared")
      end
    end
  end

  function C.onClientEndMission()
    if runtime.stress and runtime.stress.active then services.stressTest.cancelDeveloperStressInternal("map_changed") end
    services.operation.cancelOperation("map_changed", "Operation cancelled because the map changed")
    runtime.racePreviewRequest, runtime.racePreview, runtime.previewLiveAnchor = nil, nil, nil
    if runtime.spawnDirector.run then runtime.spawnDirector.run.active = false end
    services.ai.clear()
  end

  return C
end

return M
