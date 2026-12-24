-- What happens when an operation goes wrong: isolates the parts of a failed batch,
-- repairs critical slots and brings back the previous or a safe vehicle.

local baselineSemantics = require("ge/extensions/soturineChaosRandomizer/baselineSemantics")
local candidateIsolation = require("ge/extensions/soturineChaosRandomizer/candidateIsolation")
local contentIndex = require("ge/extensions/soturineChaosRandomizer/contentIndex")
local criticalRepair = require("ge/extensions/soturineChaosRandomizer/criticalRepair")
local diagnosticsModule = require("ge/extensions/soturineChaosRandomizer/diagnostics")
local domainOperations = require("ge/extensions/soturineChaosRandomizer/runtime/domainOperations")
local failureAttribution = require("ge/extensions/soturineChaosRandomizer/failureAttribution")
local historyModule = require("ge/extensions/soturineChaosRandomizer/history")
local historyTransaction = require("ge/extensions/soturineChaosRandomizer/historyTransaction")
local mutationEngine = require("ge/extensions/soturineChaosRandomizer/mutationEngine")
local operationState = require("ge/extensions/soturineChaosRandomizer/operationState")
local partBatchRecovery = require("ge/extensions/soturineChaosRandomizer/partBatchRecovery")
local slotScanner = require("ge/extensions/soturineChaosRandomizer/slotScanner")
local spawnAdapter = require("ge/extensions/soturineChaosRandomizer/spawnApiAdapter")
local util = require("ge/extensions/soturineChaosRandomizer/util")
local vehicleRecovery = require("ge/extensions/soturineChaosRandomizer/vehicleRecovery")

local M = {}

function M.create(ctx)
  local C = {}
  -- Other coordinators are looked up when called: they are created in turn.
  local services = ctx.services
  local runtime = ctx.runtime
  local adapter = ctx.adapter

  function C.failureRecord(active, phase, errorData, context)
    errorData = type(errorData) == "table" and errorData or adapter.errorValue("operation_failed", tostring(errorData))
    context = util.shallowMerge(errorData.context or {}, context or {})
    local resolvedPhase = phase or (active and active.phase) or "lifecycle"
    if resolvedPhase == "parts" and active and active.currentBatch then
      context.batch = util.deepCopy(active.currentBatch)
      if #active.currentBatch == 1 then
        context.slotPath = context.slotPath or active.currentBatch[1].slotPath
        context.candidate = context.candidate or active.currentBatch[1].selectedPart
      end
    end
    local selectedModel = active and active.selectedModel
    local selectedConfig = active and active.selectedConfig
    context.operationId = context.operationId or active and active.operationId
    context.operationGeneration = context.operationGeneration or active and active.operationGeneration
    context.preset = context.preset or active and active.domain == "race"
      and runtime.lineup.current and runtime.lineup.current.preset
    context.sourceVehicleId = context.sourceVehicleId or active and active.originalVehicleId
    context.candidateVehicleId = context.candidateVehicleId or active and active.vehicleId
    context.spawnAction = context.spawnAction or active and active.kind
    return {
      phase = resolvedPhase,
      code = errorData.code or "operation_failed",
      message = errorData.message or tostring(errorData.code or "Operation failed"),
      modelKey = context.modelKey or (selectedModel and selectedModel.key) or (active and active.modelKey),
      configKey = context.configKey or (selectedConfig and selectedConfig.key),
      slotPath = context.slotPath,
      candidate = context.candidate,
      tuningVariable = context.tuningVariable,
      paintLayer = context.paintLayer,
      seed = active and active.seed,
      operationToken = active and active.token,
      operationId = context.operationId,
      operationGeneration = context.operationGeneration,
      preset = context.preset,
      sourceVehicleId = context.sourceVehicleId,
      candidateVehicleId = context.candidateVehicleId,
      attempt = context.attempt or (active and active.pass),
      timestamp = os.time(),
      context = context,
    }
  end

  local function attributeFailure(active, failure)
    if not active then return end
    local target = failureAttribution.targetForPhase(failure.phase, active.baseConfirmed)
    if target == "config" and active.selectedConfig then
      local count, blocked, id = contentIndex.recordFailure(runtime.index, "config", {
        modelKey = active.selectedConfig.modelKey,
        configKey = active.selectedConfig.key,
        seed = active.seed,
        timestamp = failure.timestamp,
      }, failure)
      diagnosticsModule.write(runtime.diagnostics, "W", "configuration_failure", {
        id = id, failureCount = count, blacklisted = blocked, reason = failure.code,
      }, true)
    elseif target == "part" and active.currentBatch then
      local suspectBatch = #active.currentBatch > 1
      local fingerprintValues = {}
      for _, item in ipairs(active.currentBatch) do
        fingerprintValues[#fingerprintValues + 1] = tostring(item.slotPath) .. "=" .. tostring(item.selectedPart)
      end
      table.sort(fingerprintValues)
      local batchFingerprint = table.concat(fingerprintValues, "|")
      for _, decision in ipairs(active.currentBatch) do
        if decision.selectedPart and decision.selectedPart ~= "" then
          local count, blocked, id, suspect = contentIndex.recordFailure(runtime.index, "part", {
            modelKey = active.modelKey or (active.selectedModel and active.selectedModel.key),
            slotPath = decision.slotPath,
            candidate = decision.selectedPart,
            suspectBatch = suspectBatch,
            batchSize = #active.currentBatch,
            batchFingerprint = batchFingerprint,
            seed = active.seed,
            timestamp = failure.timestamp,
          }, failure)
          diagnosticsModule.write(runtime.diagnostics, "W", "part_candidate_failure", {
            id = id, failureCount = count, blacklisted = blocked, suspectBatch = suspectBatch,
            reason = failure.code, suspect = suspect,
          }, true)
        end
      end
    end
  end

  function C.startNextRecovery(active)
    active.recoveryIndex = (active.recoveryIndex or 0) + 1
    local step = active.recoverySteps and active.recoverySteps[active.recoveryIndex]
    if not step then
      services.operation.finishOperation(false, "vehicle_recovery_failed", "The operation and all bounded vehicle recovery attempts failed", {
        originalFailure = active.rollbackFailure,
        recovery = vehicleRecovery.metrics(runtime.recovery),
        attempts = (active.recoveryIndex or 1) - 1,
      })
      return false
    end
    if step.kind == "hard_failure" then
      local cycleReason = vehicleRecovery.metrics(runtime.recovery).recoveryCycleReason
      services.operation.finishOperation(false, cycleReason and "recovery_loop_detected" or "vehicle_recovery_failed",
        cycleReason and "Recovery stopped after detecting a repeated target state"
          or "The operation and all bounded vehicle recovery attempts failed", {
          originalFailure = active.rollbackFailure,
          recovery = vehicleRecovery.metrics(runtime.recovery),
          attempts = (active.recoveryIndex or 1) - 1,
          recoveryTier = 6,
        })
      return false
    end
    local accepted, recoveryReason = vehicleRecovery.observeRecoveryStep(
      runtime.recovery, runtime.state.operationId, active.recoveryGeneration, step
    )
    if not accepted then
      diagnosticsModule.write(runtime.diagnostics, "E", recoveryReason, {
        step = step.kind, tier = step.tier, attempt = active.recoveryIndex,
        recoveryGeneration = active.recoveryGeneration,
      }, true)
      return C.startNextRecovery(active)
    end
    local snapshot = step.snapshot or {}
    if step.kind == "local_rollback" then
      local readable, currentSnapshot = adapter.captureCurrentState(
        "recovery_local_check", active.seed, active.vehicleId, active.backgroundTarget == true
      )
      if readable and vehicleRecovery.targetStateFingerprint(currentSnapshot) == step.fingerprint then
        active.recoveryStep = step.kind
        active.recoveryTier = step.tier
        active.recoverySnapshot = util.deepCopy(snapshot)
        vehicleRecovery.rememberReadable(runtime.recovery, currentSnapshot)
        historyTransaction.rollbackSucceeded(active, runtime.history, historyModule.pop)
        local originalFailure = active.rollbackFailure
          or C.failureRecord(active, "rollback", adapter.errorValue("operation_failed", "Operation failed"))
        services.operation.finishOperation(false, originalFailure.code,
          originalFailure.message .. "; current target restored to its clean candidate baseline", {
            rollback = "completed",
            recoveryStep = step.kind,
            recoveryTier = step.tier,
            recoveryOutcome = "continued_current_target_at_verified_baseline",
            locksRequireReview = false,
            originalFailure = originalFailure,
          })
        return true
      end
    end
    if step.kind == "original_player_vehicle" and active.domain == "chaos" then
      local sourceId = tonumber(active.operationOriginalSnapshot and active.operationOriginalSnapshot.vehicleId)
        or tonumber(active.originalVehicleId)
      if sourceId and spawnAdapter.objectExists(sourceId) then
        local focused, focusReason = adapter.enterVehicle(sourceId)
        if focused then
          active.vehicleId = sourceId
          runtime.state.vehicleId = sourceId
          active.operationCurrentTarget = {
            vehicleId = sourceId,
            modelKey = snapshot.modelKey,
            source = "existing_player_source_reused",
          }
          for _, candidateId in ipairs(active.domainContext and active.domainContext.candidateVehicleIds or {}) do
            if candidateId ~= sourceId then
              domainOperations.markOrphan(
                runtime.domainOperations, candidateId, "rollback_reused_existing_source"
              )
            end
          end
          local cleanup = services.operation.reapOwnedOrphans(active, "rollback_reused_existing_source")
          domainOperations.rollback(
            active.domainContext, sourceId, active.rollbackFailure and active.rollbackFailure.code
          )
          historyTransaction.rollbackSucceeded(active, runtime.history, historyModule.pop)
          local originalFailure = active.rollbackFailure
            or C.failureRecord(active, "rollback", adapter.errorValue("operation_failed", "Operation failed"))
          services.operation.finishOperation(false, originalFailure.code,
            originalFailure.message .. "; the existing player source was reused without spawning another vehicle", {
              rollback = "completed",
              recoveryStep = step.kind,
              recoveryTier = step.tier,
              recoveryOutcome = "existing_player_source_reused",
              cleanupResult = cleanup,
              originalFailure = originalFailure,
            })
          return true
        end
        diagnosticsModule.write(runtime.diagnostics, "W", "existing_source_focus_failed", {
          vehicleId = sourceId, reason = focusReason,
        }, true)
      end
    end
    local configValue = snapshot.config or snapshot.selectedConfiguration
    if type(configValue) == "table" and configValue.path then configValue = configValue.path end
    local configIdentity
    if step.kind == "safe_official_fallback" and type(snapshot.config) == "table" then
      configIdentity = adapter.prepareConfigExpectation(snapshot.config)
    end
    local okTransition = operationState.transition(runtime.state, "rollingBack", false)
    if not okTransition then runtime.state.state = "rollingBack" end
    active.phase = "rollback"
    active.recoveryStep = step.kind
    active.recoveryTier = step.tier
    active.recoverySnapshot = util.deepCopy(snapshot)
    local okWait, waitError = services.operation.enterWaiting(active, "rollback", "recovery", {
      modelKey = snapshot.modelKey,
      configIdentity = configIdentity,
      configKey = not configIdentity and snapshot.selectedConfiguration or nil,
      parts = snapshot.partsTree and adapter.flattenChosenParts(snapshot.partsTree) or {},
      tuning = snapshot.tuning or {},
      paints = snapshot.paints,
    }, "Recovering vehicle: " .. tostring(step.kind), 0.1)
    if not okWait then
      diagnosticsModule.write(runtime.diagnostics, "E", "vehicle_recovery_step_failed", {
        step = step.kind, reason = waitError,
      }, true)
      return C.startNextRecovery(active)
    end
    local ok, rollbackResult = services.operation.issueReplacement(active, snapshot.modelKey, configValue, "rollback")
    if not ok then
      diagnosticsModule.write(runtime.diagnostics, "E", "vehicle_recovery_step_failed", {
        step = step.kind, reason = rollbackResult,
      }, true)
      return C.startNextRecovery(active)
    end
    diagnosticsModule.write(runtime.diagnostics, "W", "vehicle_recovery_started", {
      step = step.kind, tier = step.tier, attempt = active.recoveryIndex, modelKey = snapshot.modelKey,
      recoveryGeneration = active.recoveryGeneration,
    }, true)
    return true
  end

  local function beginRollback(failure)
    local active = runtime.active
    if not active then return end
    active.rollbackFailure = failure
    if active.selectedConfig then
      vehicleRecovery.quarantine(
        runtime.recovery,
        active.selectedConfig.modelKey or (active.selectedModel and active.selectedModel.key),
        active.selectedConfig.key,
        failure.code
      )
    end
    local failedOperationGeneration = runtime.state.operationGeneration
    active.token = operationState.invalidate(runtime.state, "recovery_started", {
      operation = true,
      target = true,
    })
    active.operationGeneration = runtime.state.operationGeneration
    active.phaseGeneration = runtime.state.phaseGeneration
    active.targetGeneration = runtime.state.targetGeneration
    vehicleRecovery.invalidateForRecovery(active)
    active.failedOperationGeneration = failedOperationGeneration
    active.recoveryGeneration = vehicleRecovery.beginRecovery(
      runtime.recovery, runtime.state.operationId, runtime.state.operationGeneration
    )
    local recoveryContext = baselineSemantics.recoveryContext(
      active.baselines or baselineSemantics.create(active.operationOriginalSnapshot),
      active.operationCurrentSnapshot or active.operationCandidateBase
    )
    recoveryContext.explicitBaselineSnapshot = runtime.recovery.lastCompletedGoodSnapshot
    recoveryContext.transient = false
    active.recoverySteps = vehicleRecovery.choosePlan(runtime.recovery, recoveryContext, runtime.index.allConfigs)
    active.recoveryIndex = 0
    services.operation.setLifecyclePhase(active, "rolling_back_operation", false, "recovery_started")
    diagnosticsModule.write(runtime.diagnostics, "W", "recovery_pipeline_invalidated", {
      operationId = runtime.state.operationId,
      operationGeneration = runtime.state.operationGeneration,
      phaseGeneration = runtime.state.phaseGeneration,
      targetGeneration = runtime.state.targetGeneration,
      recoveryOnly = true,
      failedOperationGeneration = failedOperationGeneration,
      recoveryGeneration = active.recoveryGeneration,
    }, true)
    C.startNextRecovery(active)
  end

  function C.safetyFailureFingerprint(failures)
    local values = {}
    for _, failure in ipairs(failures or {}) do
      values[#values + 1] = table.concat({
        tostring(failure.code or failure.reason or "invalid"),
        tostring(failure.slotPath or failure.path or failure.role or ""),
        tostring(failure.partName or failure.candidate or ""),
      }, ":")
    end
    table.sort(values)
    return table.concat(values, "|")
  end

  function C.attemptPartBatchRollback(active, reason)
    if not active or not active.currentBatch or #active.currentBatch == 0 or not active.batchRecovery then
      return false, "part_batch_snapshot_missing"
    end
    local failedBatch = util.deepCopy(active.currentBatch)
    local configKey = active.selectedConfig and active.selectedConfig.key
      or active.originalState and active.originalState.selectedConfiguration
    if not active.candidateIsolation then
      active.candidateIsolation = candidateIsolation.create(failedBatch, active.coverageLimits.maxCandidateAttempts)
      active.isolationBaseTree = util.deepCopy(active.batchRecovery.currentBatch and active.batchRecovery.currentBatch.treeBefore or {})
      candidateIsolation.nextBatch(active.candidateIsolation)
    end
    candidateIsolation.record(active.candidateIsolation, false, reason)
    local retryAllowed, retryReason
    if #failedBatch == 1 then
      local decision = failedBatch[1]
      active.deferredPaths[decision.slotPath] = true
      retryAllowed, retryReason = partBatchRecovery.recordFailure(active.batchRecovery, {
        modelKey = active.modelKey or (active.selectedModel and active.selectedModel.key),
        configKey = configKey,
        slotPath = decision.slotPath,
        candidate = decision.selectedPart,
        pass = active.pass,
        confidence = "confirmed",
        scope = "session",
        failureType = "candidate",
      }, reason)
      if active.slotLedger then
        for _, entry in pairs(active.slotLedger.entries) do
          if entry.slotPath == decision.slotPath then
            entry.quarantinedCandidates[#entry.quarantinedCandidates + 1] = decision.selectedPart
            entry.status, entry.reason = "failed_and_rolled_back", reason
            entry.rollbackCount = (entry.rollbackCount or 0) + 1
          end
        end
      end
    else
      retryAllowed, retryReason = partBatchRecovery.recordSuspectFailure(active.batchRecovery, {
        modelKey = active.modelKey or (active.selectedModel and active.selectedModel.key),
        configKey = configKey,
        pass = active.pass,
        batchSize = #failedBatch,
      }, reason)
    end
    if not retryAllowed then return false, retryReason end
    local rollbackAllowed, treeOrReason = partBatchRecovery.beginRollback(active.batchRecovery)
    if not rollbackAllowed then return false, treeOrReason end
    diagnosticsModule.write(runtime.diagnostics, "W", #failedBatch == 1 and "part_candidate_quarantined" or "part_batch_isolation_started", {
      modelKey = active.modelKey,
      configKey = configKey,
      slotPath = #failedBatch == 1 and failedBatch[1].slotPath or nil,
      candidate = #failedBatch == 1 and failedBatch[1].selectedPart or nil,
      batchSize = #failedBatch,
      confidence = #failedBatch == 1 and "confirmed" or "suspect",
      reason = reason,
      recovery = partBatchRecovery.metrics(active.batchRecovery),
    }, true)
    if runtime.state.state == "waitingForReload" then operationState.transition(runtime.state, "scanning", false) end
    if runtime.state.state == "scanning" then operationState.transition(runtime.state, "mutating", false) end
    active.batchRollbackDecisions = util.deepCopy(active.currentBatch)
    local expectedParts = adapter.flattenChosenParts(treeOrReason)
    local okWait, waitError = services.operation.enterWaiting(active, "part_batch_rollback", "batchRetry", {
      vehicleId = active.vehicleId,
      modelKey = active.modelKey or (active.selectedModel and active.selectedModel.key),
      parts = expectedParts,
    }, "Rolling back unsafe part batch", 0.46)
    if not okWait then return false, waitError.code or "part_batch_rollback_wait_failed" end
    services.operation.bindMutationPlan(active, "part_batch_rollback")
    local guardOk, guardError = services.operation.guardMutationWrite(active, "part_batch_rollback")
    if not guardOk then return false, guardError.code or "stale_callback_ignored" end
    local okApply, applyError = adapter.applyPartsTree(
      treeOrReason, active.reloadWriteTarget and active.reloadWriteTarget.vehicleId,
      active.backgroundTarget == true
    )
    if not okApply then
      partBatchRecovery.finishRollback(active.batchRecovery, false)
      return false, applyError.code or "part_batch_rollback_failed"
    end
    services.operation.noteSuccessfulWrite(active, "part_batch_rollback")
    return true, "part_batch_rollback_started"
  end

  function C.attemptCriticalRepair(active, currentSnapshot, currentScan, failures, continuation)
    if not active or type(currentScan) ~= "table" then return false, "critical_repair_scan_missing" end
    local fingerprint = C.safetyFailureFingerprint(failures)
    active.criticalRepairAttempts = active.criticalRepairAttempts or {}
    local attempts = (active.criticalRepairAttempts[fingerprint] or 0) + 1
    active.criticalRepairAttempts[fingerprint] = attempts
    if attempts > 1 then return false, "critical_repair_already_attempted" end

    local sourceSnapshot, sourceType
    if active.batchRecovery and active.batchRecovery.currentBatch
      and type(active.batchRecovery.currentBatch.treeBefore) == "table"
    then
      sourceSnapshot = {partsTree = active.batchRecovery.currentBatch.treeBefore}
      sourceType = "current_mutation_attempt_start"
    else
      sourceSnapshot, sourceType = baselineSemantics.repairSource(active.baselines)
    end
    if type(sourceSnapshot) ~= "table" or type(sourceSnapshot.partsTree) ~= "table" then
      return false, "critical_repair_source_missing"
    end
    local sourceScan, sourceError = slotScanner.scan(
      sourceSnapshot.partsTree, currentSnapshot and currentSnapshot.metadataByPath
    )
    if not sourceScan then return false, sourceError or "critical_repair_source_scan_failed" end
    local repairPlan, planReason, planDetails = criticalRepair.plan(
      currentScan, sourceScan, failures, sourceType
    )
    if not repairPlan then
      diagnosticsModule.write(runtime.diagnostics, "E", planReason, {
        failures = failures, sourceType = sourceType, details = planDetails,
      }, true)
      return false, planReason
    end
    if runtime.state.state == "waitingForReload" then operationState.transition(runtime.state, "scanning", false) end
    if runtime.state.state == "scanning" or runtime.state.state == "validating" then
      operationState.transition(runtime.state, "mutating", false)
    end
    active.criticalRepairPlan = util.deepCopy(repairPlan)
    active.criticalRepairSourceType = sourceType
    active.criticalRepairContinuation = continuation or "parts"
    active.criticalRepairOriginPhase = active.phase
    active.criticalRepairFailures = util.deepCopy(failures)
    local okWait, waitError = services.operation.enterWaiting(active, "critical_repair", continuation or "parts", {
      vehicleId = active.vehicleId,
      modelKey = active.modelKey or (active.selectedModel and active.selectedModel.key),
      parts = adapter.flattenChosenParts(repairPlan.tree),
    }, "Repairing the proven functional dependency", 0.94)
    if not okWait then return false, waitError.code or "critical_repair_wait_failed" end
    services.operation.bindMutationPlan(active, "critical_repair")
    local guardOk, guardError = services.operation.guardMutationWrite(active, "critical_repair")
    if not guardOk then return false, guardError.code or "critical_repair_target_changed" end
    local applied, applyError = adapter.applyPartsTree(
      repairPlan.tree, active.reloadWriteTarget and active.reloadWriteTarget.vehicleId,
      active.backgroundTarget == true
    )
    if not applied then return false, applyError.code or "critical_repair_apply_failed" end
    services.operation.noteSuccessfulWrite(active, "critical_repair")
    diagnosticsModule.write(runtime.diagnostics, "W", "critical_dependency_repair_started", {
      sourceType = sourceType, repairs = repairPlan.repairs,
      retainedMutationCount = repairPlan.retainedMutationCount,
      failures = failures,
    }, true)
    return true, "critical_repair_started"
  end

  local function treeWithDecisions(baseTree, decisions)
    local tree = util.deepCopy(baseTree or {})
    for _, decision in ipairs(decisions or {}) do
      local node = mutationEngine.getTreeNode(tree, decision.keys)
      if node then node.chosenPartName = decision.selectedPart end
    end
    return tree
  end

  function C.applyNextIsolationBatch(active)
    local isolation = active.candidateIsolation
    if not isolation then return false end
    local batch, reason = candidateIsolation.nextBatch(isolation)
    if not batch then
      diagnosticsModule.write(runtime.diagnostics, "I", "part_candidate_isolation_complete", {
        reason = reason, metrics = candidateIsolation.metrics(isolation),
      }, true)
      active.candidateIsolation = nil
      active.isolationBaseTree = nil
      active.currentBatch = nil
      active.batchRecovery.currentBatch = nil
      active.pass = active.pass + 1
      operationState.transition(runtime.state, "scanning", false)
      services.chaos.processMutationPass(active)
      return true
    end
    local confirmed = isolation.confirmed or {}
    local treeBefore = treeWithDecisions(active.isolationBaseTree, confirmed)
    local combined = util.deepCopy(confirmed)
    for _, decision in ipairs(batch) do combined[#combined + 1] = util.deepCopy(decision) end
    local tree = treeWithDecisions(active.isolationBaseTree, combined)
    local expected = {}
    for _, decision in ipairs(combined) do expected[decision.slotPath] = decision.selectedPart end
    active.currentBatch = util.deepCopy(batch)
    partBatchRecovery.beginBatch(active.batchRecovery, {
      modelKey = active.modelKey or (active.selectedModel and active.selectedModel.key),
      configKey = active.selectedConfig and active.selectedConfig.key
        or active.originalState and active.originalState.selectedConfiguration,
      pass = active.pass, treeBefore = treeBefore, changes = batch,
    })
    if runtime.state.state == "scanning" then operationState.transition(runtime.state, "mutating", false) end
    local okWait, waitError = services.operation.enterWaiting(active, "part_isolation_test", "candidateIsolation", {
      vehicleId = active.vehicleId,
      modelKey = active.modelKey or (active.selectedModel and active.selectedModel.key),
      parts = expected,
    }, "Isolating a failing part candidate", 0.52)
    if not okWait then C.failActive(waitError, true, "parts"); return true end
    services.operation.bindMutationPlan(active, "part_isolation_test")
    local guardOk, guardError = services.operation.guardMutationWrite(active, "part_isolation_test")
    if not guardOk then C.failActive(guardError, true, "parts"); return true end
    local okApply, applyError = adapter.applyPartsTree(
      tree, active.reloadWriteTarget and active.reloadWriteTarget.vehicleId,
      active.backgroundTarget == true
    )
    if not okApply then C.failActive(applyError, true, "parts") end
    if okApply then services.operation.noteSuccessfulWrite(active, "part_isolation_test") end
    return true
  end

  function C.failActive(errorData, attemptRollback, phase, context)
    local active = runtime.active
    local failure = C.failureRecord(active, phase, errorData, context)
    runtime.lastFailure = failure
    if failure.phase == "spawn" and active and active.selectedConfig then
      vehicleRecovery.recordLoadFailure(runtime.recovery, {
        modelKey = active.selectedConfig.modelKey,
        configKey = active.selectedConfig.key,
      }, failure.code)
      if active.domainContext then
        local quarantined, quarantineRecord = domainOperations.quarantine(
          runtime.domainOperations, active.domainContext,
          active.selectedConfig.modelKey or (active.selectedModel and active.selectedModel.key),
          active.selectedConfig.key, failure.code, runtime.time.realMonotonicTime
        )
        if quarantined then
          diagnosticsModule.write(runtime.diagnostics, "W", "config_quarantined", quarantineRecord, true)
        end
      end
    end
    attributeFailure(active, failure)
    diagnosticsModule.write(runtime.diagnostics, "E", "operation_error", failure, true)
    -- A Race candidate has no previous vehicle to go back to: the terminal cleanup
    -- removes it and the scheduler retries the slot with a new one.
    if attemptRollback and active and active.destructiveStarted and active.backgroundTarget ~= true
      and failure.phase ~= "rollback" and failure.phase ~= "undo"
    then
      beginRollback(failure)
    else
      services.operation.finishOperation(false, failure.code, failure.message, {failure = failure})
    end
  end

  return C
end

return M
