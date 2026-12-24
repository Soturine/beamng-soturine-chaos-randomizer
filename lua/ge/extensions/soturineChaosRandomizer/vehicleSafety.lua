-- Decides whether a finished vehicle is accepted: parts graph, fuel floor, engine
-- fluids and the policy of the operation. Unknown evidence is never invalid.

local diagnosticsModule = require("ge/extensions/soturineChaosRandomizer/diagnostics")
local domainOperations = require("ge/extensions/soturineChaosRandomizer/runtime/domainOperations")
local energyStorageGuard = require("ge/extensions/soturineChaosRandomizer/energyStorageGuard")
local engineFluidGuard = require("ge/extensions/soturineChaosRandomizer/engineFluidGuard")
local operationContextModule = require("ge/extensions/soturineChaosRandomizer/runtime/operationContext")
local operationState = require("ge/extensions/soturineChaosRandomizer/operationState")
local safetyGate = require("ge/extensions/soturineChaosRandomizer/safetyGate")
local safetyModel = require("ge/extensions/soturineChaosRandomizer/runtime/safetyModel")
local slotScanner = require("ge/extensions/soturineChaosRandomizer/slotScanner")
local spawnAdapter = require("ge/extensions/soturineChaosRandomizer/spawnApiAdapter")
local util = require("ge/extensions/soturineChaosRandomizer/util")
local validator = require("ge/extensions/soturineChaosRandomizer/validator")

local M = {}

function M.create(ctx)
  local C = {}
  -- Other coordinators are looked up when called: they are created in turn.
  local services = ctx.services
  local runtime = ctx.runtime
  local adapter = ctx.adapter

  function C.safetyContext(active, snapshot)
    local model = active.selectedModel or snapshot and snapshot.modelMetadata or {}
    local config = active.selectedConfig or {}
    return {
      type = model.type or model.Type or model.Category or model.category,
      isAutomation = model.isAutomation,
      isTrailer = model.isTrailer,
      isProp = model.isProp,
      configKey = config.key or config.path,
      configName = config.name,
      description = config.description or config.Description,
      usage = config.usage or config.Usage,
      intentionalNonDrivable = config.intentionalNonDrivable == true,
    }
  end

  function C.safetyEvidence(active, snapshot)
    local stableSamples = active.lastTargetMetrics and active.lastTargetMetrics.coherentState
      and active.lastTargetMetrics.coherentState.stableSamples or 0
    if stableSamples < 2 and active.targetOwnershipConfirmed == true then stableSamples = 2 end
    local slotCurrent = active.domain ~= "race" or (
      active.domainContext and tostring(active.domainContext.expectedSlot)
        == tostring(active.expectedSlot)
    )
    -- A successful adapter snapshot is already bound to the requested target.
    -- Keep compatibility with older/test adapters that predate the explicit
    -- vehicle/read-coherence fields, while still honoring an explicit mismatch
    -- or incoherent read from the production adapter.
    local observedVehicleId = tonumber(snapshot and snapshot.vehicleId) or tonumber(active.vehicleId)
    return {
      operationId = active.operationId,
      operationGeneration = active.operationGeneration,
      targetGeneration = active.targetGeneration,
      phaseGeneration = active.phaseGeneration,
      expectedVehicleId = tonumber(active.vehicleId),
      vehicleId = observedVehicleId,
      slotId = active.expectedSlot,
      coherent = type(snapshot) == "table" and snapshot.coherentTargetRead ~= false
        and active.targetOwnershipConfirmed == true,
      operationCurrent = operationState.isCurrent(runtime.state, active.token),
      phaseCurrent = tonumber(active.phaseGeneration) == tonumber(runtime.state.phaseGeneration),
      slotCurrent = slotCurrent,
      stableSamples = stableSamples,
      readStatus = snapshot and (snapshot.readStatus or "ready"),
      objectExists = tonumber(active.vehicleId) ~= nil,
      ownershipCurrent = active.targetOwnershipConfirmed == true
        or active.operationCurrentTarget ~= nil,
      bindConverged = stableSamples >= 2,
      treeConverged = stableSamples >= 2 and type(snapshot) == "table"
        and snapshot.coherentTargetRead ~= false,
      bindDeadlineExpired = false,
      convergenceDeadlineExpired = false,
    }
  end

  function C.layerSafety(active, result, snapshot)
    local policy = util.shallowMerge(active.policy or {}, {
      allowPartialResult = active.settings and active.settings.allowPartialResult == true
        or active.racePermissiveDrivability == true,
    })
    return safetyModel.layer(
      result, policy, C.safetyEvidence(active, snapshot)
    )
  end

  function C.unknownSafetyResult(reason, detail)
    return {
      status = "pending", valid = nil, decision = validator.DECISIONS.UNKNOWN_OR_PENDING,
      profile = "unknown", classification = "unknown", failures = {},
      warnings = {{reason = reason}}, reason = reason, detail = util.deepCopy(detail),
    }
  end

  function C.preserveUnconfirmedSafetyResult(active, result, phase)
    if active.domain == "chaos" and tonumber(active.vehicleId) and active.domainContext then
      domainOperations.acceptVehicle(
        runtime.domainOperations, active.domainContext, active.vehicleId, "player_result", active.vehicleId
      )
      operationContextModule.markAccepted(
        services.operation.ensureOperationContext(active), active.vehicleId, active.vehicleId
      )
      if active.spawnTransaction then
        spawnAdapter.spawnOutcome.accept(active.spawnTransaction, active.vehicleId)
      end
    end
    services.operation.finishOperation(false, "safety_confirmation_unavailable",
      "Safety could not confirm the current vehicle within the bounded readback window", {
        safety = util.deepCopy(result), preservedCurrentResult = active.domain == "chaos",
        safetyGate = safetyGate.snapshot(active.finalSafetyGate or active.partsSafetyGate),
        failurePhase = phase,
      })
  end

  function C.evaluateFinalSafety(active, result, continuation)
    local action, details = safetyGate.observe(
      active.finalSafetyGate, result, runtime.time.realMonotonicTime,
      active.settings and active.settings.allowPartialResult == true
    )
    if action == "retry" then
      active.safetyRevalidateAt = details.retryAt
      active.safetyContinuation = continuation
      active.safetyResult = util.deepCopy(result)
      diagnosticsModule.write(runtime.diagnostics, "D", "safety_readback_retry_scheduled", {
        attempt = details.attempt, maxAttempts = details.maxAttempts,
        reason = details.reason, continuation = continuation,
      })
      return nil, {retryPending = true, safety = util.deepCopy(result)}
    end
    active.safetyRevalidateAt = nil
    active.safetyContinuation = nil
    if action == "accept_partial" then
      active.nonFatalPartial = true
      util.appendUnique(active.warnings, "Safety evidence remained incomplete after bounded readback; the partial-result policy preserved the vehicle.")
      return true, result
    end
    if action == "accept_warning" then
      active.nonFatalPartial = true
      util.appendUnique(active.warnings, "The stable result was accepted with warnings by the selected chaos policy.")
      return true, result
    end
    if action == "policy_rejected" then
      local ruleId = result.safetyReasons and result.safetyReasons.acceptance
        or result.chaosAcceptance or "policy_requirements_not_satisfied"
      return false, adapter.errorValue("rejected_by_chaos_policy",
        "The stable result does not satisfy the selected chaos policy", {
          policyProfile = active.domain == "race" and runtime.lineup.current
            and runtime.lineup.current.preset or "Chaos",
          ruleId = ruleId,
          severity = "error",
          decision = "REJECT",
          evidence = util.deepCopy(result),
          runtimeIntegrity = result.runtimeIntegrity,
          drivability = result.drivability,
          chaosAcceptance = result.chaosAcceptance,
        })
    end
    if action == "unconfirmed" then
      return false, adapter.errorValue("safety_confirmation_unavailable",
        "Safety evidence remained unknown after bounded readback", {
          decision = validator.DECISIONS.UNKNOWN_OR_PENDING,
          safety = util.deepCopy(result), safetyGate = safetyGate.snapshot(active.finalSafetyGate),
        })
    end
    return action == "accept", result
  end

  function C.validateFinalVehicle(active, continuation)
    services.operation.setProgress("Validating final vehicle", 0.96)
    -- The evidence below counts only while the operation and the lifecycle agree on
    -- the phase. Otherwise a vehicle without an engine could never be judged.
    services.operation.setLifecyclePhase(active, "final_validation", false, continuation)
    local scanStarted = adapter.clock()
    local okSnapshot, snapshot = adapter.getCurrentSlotSnapshot(
      active.vehicleId, active.backgroundTarget == true
    )
    if not okSnapshot then
      local code = type(snapshot) == "table" and snapshot.code or "parts_read_unavailable"
      local unreadable = code == "missing_parts_tree" or code == "parts_read_unavailable"
        or code == "temporarily_unreadable" or code == "config_read_unavailable"
      if unreadable then
        return C.evaluateFinalSafety(active, C.unknownSafetyResult(code, snapshot), continuation)
      end
      return false, snapshot
    end
    local scan, scanError = slotScanner.scan(snapshot.tree, snapshot.metadataByPath)
    active.slotScanDuration = (active.slotScanDuration or 0) + math.max(0, adapter.clock() - scanStarted)
    if not scan then
      return C.evaluateFinalSafety(active, C.unknownSafetyResult(scanError, snapshot), continuation)
    end
    local graph = validator.buildGraph(scan, C.safetyContext(active, snapshot), {
      allowMissingParts = active.policy and active.policy.allowMissingParts == true,
      evidence = C.safetyEvidence(active, snapshot),
    })
    if not active.safetyBaseline then active.safetyBaseline = util.deepCopy(graph) end
    local result = validator.validateGraph(graph, active.safetyBaseline, active.policy.protectCriticalParts)
    result = C.layerSafety(active, result, snapshot)
    active.safetyResult = result
    diagnosticsModule.write(runtime.diagnostics, result.valid and "D" or "E", "safety_validation", {
      phase = "validation",
      profile = result.profile,
      status = result.status,
      failures = result.failures,
      warnings = result.warnings,
      missingParts = result.missingParts,
      heuristicPaths = graph.heuristicPaths,
    }, not result.valid)
    if result.decision == validator.DECISIONS.UNKNOWN_OR_PENDING then
      return C.evaluateFinalSafety(active, result, continuation)
    end
    safetyGate.reset(active.finalSafetyGate)
    if result.decision == validator.DECISIONS.INVALID_CONFIRMED then
      local repairing, repairReason = services.recovery.attemptCriticalRepair(
        active, snapshot, scan, result.failures, "validation"
      )
      if repairing then
        return nil, {repairStarted = true, reason = repairReason, safety = util.deepCopy(result)}
      end
      return false, adapter.errorValue("safety_validation_failed", "Final vehicle safety evidence is invalid", {
        decision = validator.DECISIONS.INVALID_CONFIRMED,
        profile = result.profile,
        classification = result.classification,
        status = result.status,
        failures = result.failures,
        repairReason = repairReason,
      })
    end
    for _, warning in ipairs(result.warnings or {}) do
      active.nonFatalPartial = true
      active.partPolicyWarnings = active.partPolicyWarnings or {}
      local key = tostring(warning.reason) .. ":" .. tostring(warning.slotPath)
      if not active.partPolicyWarnings[key] then
        active.partPolicyWarnings[key] = true
        active.warnings[#active.warnings + 1] = string.format(
          "Parts warning at %s: %s.", tostring(warning.slotPath), tostring(warning.reason)
        )
      end
    end
    return true, result
  end

  function C.ensureEnergyStorageFloor(active, continuation)
    if active.energyGuardComplete then return false end
    local okSnapshot, snapshot = adapter.getTuningSnapshot(
      active.vehicleId, active.backgroundTarget == true
    )
    if not okSnapshot then
      active.energyGuardComplete = true
      active.energyGuardUncertain = true
      active.energyGuardReport = {
        status = "unavailable_warning", unresolved = 1, belowFloor = 0,
        safeToContinue = true, readError = util.deepCopy(snapshot), storages = {},
      }
      active.warnings = active.warnings or {}
      util.appendUnique(active.warnings, "Combustion-fuel metadata/read-back was unavailable; the randomized vehicle was preserved.")
      diagnosticsModule.write(runtime.diagnostics, "W", "fuel_floor_readback_unavailable",
        active.energyGuardReport, true)
      return false
    end
    local plan = energyStorageGuard.plan(snapshot)
    active.energyGuardReport = util.deepCopy(plan.report)
    if plan.report.notApplicable then
      active.energyGuardComplete = true
      active.energyGuardReport.status = "not_applicable"
      diagnosticsModule.write(runtime.diagnostics, "D", "fuel_floor_not_applicable", active.energyGuardReport)
      return false
    end
    if #plan.changes == 0 and plan.report.compliant then
      active.energyGuardComplete = true
      active.energyGuardReport.status = "readback_confirmed"
      active.energyGuardOverrides = active.energyGuardOverrides or {}
      for _, storage in ipairs(plan.report.storages or {}) do
        if storage.classification == "combustion_fuel" and storage.variable and util.isFinite(storage.current) then
          active.energyGuardOverrides[storage.variable] = storage.current
        end
      end
      active.lastAcceptedCheckpoint = "fuel_floor_readback_confirmed"
      diagnosticsModule.write(runtime.diagnostics, "I", "fuel_floor_readback_confirmed", active.energyGuardReport, true)
      return false
    end
    if plan.report.unresolved > 0 and #plan.changes == 0 then
      active.energyGuardComplete = true
      active.energyGuardUncertain = true
      active.energyGuardReport.status = "uncertain_warning"
      active.warnings = active.warnings or {}
      util.appendUnique(active.warnings, "Combustion-fuel storage could not be correlated confidently; no destructive fallback was applied.")
      diagnosticsModule.write(runtime.diagnostics, "W", "fuel_floor_unresolved_nonfatal",
        active.energyGuardReport, true)
      return false
    end
    active.energyGuardAttempts = (active.energyGuardAttempts or 0) + 1
    if active.energyGuardAttempts > 2 then
      active.energyGuardComplete = true
      active.energyGuardUncertain = true
      active.energyGuardReport.status = "correction_unconfirmed_warning"
      active.energyGuardReport.correctionAttempts = active.energyGuardAttempts - 1
      active.warnings = active.warnings or {}
      util.appendUnique(active.warnings, "The combustion-fuel floor correction could not be confirmed; the current randomized result was preserved.")
      diagnosticsModule.write(runtime.diagnostics, "W", "fuel_floor_correction_unconfirmed",
        active.energyGuardReport, true)
      return false
    end
    if runtime.state.state == "waitingForVehicle" or runtime.state.state == "validating" then
      operationState.transition(runtime.state, "scanning", false)
    end
    if runtime.state.state == "waitingForReload" then operationState.transition(runtime.state, "tuning", false) end
    if runtime.state.state == "scanning" then operationState.transition(runtime.state, "tuning", false) end
    local expected = {}
    for _, change in ipairs(plan.changes) do
      expected[change.name] = change.requested
      local record = util.deepCopy(change)
      record.energyFloor = true
      record.selectedValue = change.requested
      active.tuningChanges[#active.tuningChanges + 1] = record
      active.energyGuardOverrides = active.energyGuardOverrides or {}
      active.energyGuardOverrides[change.name] = change.requested
      if type(active.kind) == "string" and active.kind:sub(1, 3) == "dna" then
        services.operation.addDNADeviation(active, {
          kind = "tuning", name = change.name, reason = "minimum_combustion_fuel",
          requested = change.before, applied = change.requested,
        })
      end
    end
    active.pendingTuningChanges = nil
    active.energyGuardContinuation = continuation
    active.energyGuardPendingPlan = util.deepCopy(plan)
    local okWait, waitError = services.operation.enterWaiting(active, "fuel_guard", continuation, {
      vehicleId = active.vehicleId,
      modelKey = active.modelKey or (active.selectedModel and active.selectedModel.key),
      tuning = expected,
    }, "Enforcing minimum combustion fuel", 0.95)
    if not okWait then services.recovery.failActive(waitError, true, "fuel_guard"); return true end
    local okHistory, historyError = services.operation.commitHistory(active)
    if not okHistory then services.recovery.failActive(historyError, false, "fuel_guard"); return true end
    services.operation.bindMutationPlan(active, "fuel_guard")
    local guardOk, guardError = services.operation.guardMutationWrite(active, "fuel_guard")
    if not guardOk then services.recovery.failActive(guardError, true, "fuel_guard"); return true end
    local okApply, applyError = adapter.applyTuning(
      plan.values, active.reloadWriteTarget and active.reloadWriteTarget.vehicleId,
      active.backgroundTarget == true
    )
    if not okApply then services.recovery.failActive(applyError, true, "fuel_guard"); return true end
    services.operation.noteSuccessfulWrite(active, "fuel_guard")
    diagnosticsModule.write(runtime.diagnostics, "I", "fuel_floor_correction_applied", {
      attempt = active.energyGuardAttempts, changes = plan.changes, report = plan.report,
    }, true)
    return true
  end

  function C.ensureEngineFluidSafety(active, continuation, safety)
    local classification = safety and safety.classification
      or active.safetyResult and active.safetyResult.classification
      or active.safetyBaseline and active.safetyBaseline.classification
    if classification ~= "drivable_combustion" and classification ~= "drivable_hybrid" then
      active.engineFluidReport = {
        valid = true, status = "not_applicable", classification = classification,
        source = "candidate_classification",
      }
      return false
    end
    local guard = active.engineFluidGuard
    if guard and guard.complete == true and guard.vehicleId == active.vehicleId
      and guard.classification == classification
    then return false end
    if not guard or guard.vehicleId ~= active.vehicleId or guard.classification ~= classification then
      active.engineFluidGuard = {
        requestId = table.concat({
          tostring(active.operationId), tostring(active.operationGeneration),
          tostring(active.targetGeneration), tostring(active.vehicleId), "engine-fluid",
        }, ":"),
        vehicleId = active.vehicleId,
        operationId = active.operationId,
        operationGeneration = active.operationGeneration,
        targetGeneration = active.targetGeneration,
        classification = classification,
        continuation = continuation,
        attempts = 0,
        stableSamples = 0,
        nextRequestAt = runtime.time.realMonotonicTime,
        complete = false,
      }
      active.readBackStatus = "engine_fluid_evidence_pending"
      services.operation.setLifecyclePhase(active, "validating_engine_fluids", false, "direct_vehicle_runtime_probe")
      diagnosticsModule.write(runtime.diagnostics, "D", "engine_fluid_probe_started", {
        requestId = active.engineFluidGuard.requestId, vehicleId = active.vehicleId,
        classification = classification, requiredStableSamples = 2, maximumRequests = 8,
      }, true)
    else
      guard.continuation = continuation
    end
    return true
  end

  function C.resumeSafetyContinuation(active, continuation)
    if not active or not operationState.isCurrent(runtime.state, active.token) then return false end
    if continuation == "random_config" then
      services.chaos.completeRandomConfig(active, active.lastVerificationDetails)
    elseif continuation == "chaos" then
      services.chaos.completeChaos(active)
    elseif continuation == "dna_validation" then
      services.dna.validateDNAFinal(active)
    elseif continuation == "dna_replay" then
      local safe, safetyOrError = C.validateFinalVehicle(active, "dna_replay")
      if safe == nil then return true end
      if not safe then
        local decision = safetyOrError and safetyOrError.context and safetyOrError.context.decision
        if decision == validator.DECISIONS.UNKNOWN_OR_PENDING then
          C.preserveUnconfirmedSafetyResult(active, safetyOrError.context.safety, "dna_replay_verification")
        else
          services.recovery.failActive(safetyOrError, decision == validator.DECISIONS.INVALID_CONFIRMED, "dna_replay_verification")
        end
      else
        services.chaos.completeReplayGeneration(active, safetyOrError)
      end
    else
      C.preserveUnconfirmedSafetyResult(active, active.safetyResult or C.unknownSafetyResult(
        "safety_continuation_invalid", continuation
      ), "validation")
    end
    return true
  end

  function C.resumeEngineFluidContinuation(active, continuation)
    if not active or active ~= runtime.active or not operationState.isCurrent(runtime.state, active.token) then return end
    if continuation == "random_config" then
      services.chaos.completeRandomConfig(active)
    else
      services.chaos.completeChaos(active)
    end
  end

  function C.onFluidProbe(evidence)
    local active = runtime.active
    local guard = active and active.engineFluidGuard
    if not guard or guard.complete == true or type(evidence) ~= "table"
      or evidence.requestId ~= guard.requestId
      or tonumber(evidence.vehicleId) ~= tonumber(guard.vehicleId)
      or tostring(evidence.operationId) ~= tostring(guard.operationId)
      or tostring(evidence.operationGeneration) ~= tostring(guard.operationGeneration)
      or tostring(evidence.targetGeneration) ~= tostring(guard.targetGeneration)
    then
      diagnosticsModule.write(runtime.diagnostics, "W", "stale_engine_fluid_probe_ignored", {
        received = type(evidence) == "table" and {
          requestId = evidence.requestId, vehicleId = evidence.vehicleId,
          operationId = evidence.operationId, operationGeneration = evidence.operationGeneration,
          targetGeneration = evidence.targetGeneration,
        } or nil,
        expected = guard and {
          requestId = guard.requestId, vehicleId = guard.vehicleId,
          operationId = guard.operationId, operationGeneration = guard.operationGeneration,
          targetGeneration = guard.targetGeneration,
        } or nil,
      }, true)
      return false
    end
    local signature = engineFluidGuard.signature(evidence)
    guard.stableSamples = signature == guard.lastSignature and guard.stableSamples + 1 or 1
    guard.lastSignature = signature
    guard.lastEvidence = util.deepCopy(evidence)
    guard.awaitingResponse = false
    active.engineFluidEvidence = util.deepCopy(evidence)
    if guard.stableSamples < 2 then
      guard.nextRequestAt = runtime.time.realMonotonicTime
      return true
    end
    local assessment = engineFluidGuard.assess(evidence, guard.classification)
    active.engineFluidReport = assessment
    local fluidPermissive = active.policy and (active.policy.allowMissingParts == true
      or tonumber(active.policy.slider) == 100)
      or active.settings and active.settings.allowPartialResult == true
    if assessment.valid == false and not fluidPermissive then
      guard.failurePending = adapter.errorValue(
        "engine_fluid_safety_failed",
        "Direct vehicle evidence found an unsafe engine-fluid state; no unverified runtime setter was used",
        {assessment = util.deepCopy(assessment), tuningProtection = util.deepCopy(active.engineFluidTuningProtection)}
      )
    else
      guard.complete = true
      guard.resumePending = true
      active.readBackStatus = assessment.fluidState == "FLUID_OK" and "engine_fluid_safe" or "engine_fluid_uncertain"
      if assessment.fluidState ~= "FLUID_OK" then
        active.engineFluidUncertain = true
        active.nonFatalPartial = true
        active.warnings[#active.warnings + 1] =
          (assessment.fluidState == "UNSAFE_CONFIRMED"
            and "The selected chaos policy accepted a confirmed unsafe fluid state with a warning."
            or "Engine-fluid runtime evidence was incomplete; this result is preserved without a fluid-safety claim.")
      end
    end
    diagnosticsModule.write(runtime.diagnostics,
      assessment.valid == false and "E" or assessment.status == "safe" and "I" or "W",
      "engine_fluid_probe_completed", {
        stableSamples = guard.stableSamples, attempts = guard.attempts,
        assessment = util.deepCopy(assessment),
        tuningProtection = util.deepCopy(active.engineFluidTuningProtection),
      }, assessment.status ~= "safe")
    return true
  end

  function C.processEngineFluidGuard()
    local active = runtime.active
    local guard = active and active.engineFluidGuard
    if not guard or guard.complete == true and not guard.resumePending then return false end
    if guard.failurePending then
      local failure = guard.failurePending
      guard.failurePending = nil
      services.recovery.failActive(failure, true, "engine_fluid_validation")
      return true
    end
    if guard.resumePending then
      guard.resumePending = false
      C.resumeEngineFluidContinuation(active, guard.continuation)
      return true
    end
    local now = runtime.time.realMonotonicTime
    if now < (guard.nextRequestAt or 0) then return true end
    if guard.attempts >= 8 then
      guard.complete = true
      guard.resumePending = true
      active.engineFluidUncertain = true
      active.nonFatalPartial = true
      active.engineFluidReport = {
        valid = nil, status = "unavailable", classification = guard.classification,
        fluidState = "UNKNOWN",
        source = "bounded_vehicle_lua_probe", attempts = guard.attempts,
        lastEvidence = util.deepCopy(guard.lastEvidence), lastError = util.deepCopy(guard.lastError),
      }
      util.appendUnique(active.warnings, "Engine-fluid runtime evidence was unavailable after eight bounded requests; no fluid-safety claim is made.")
      diagnosticsModule.write(runtime.diagnostics, "W", "engine_fluid_probe_unavailable",
        util.deepCopy(active.engineFluidReport), true)
      return true
    end
    guard.attempts = guard.attempts + 1
    local queued, result = adapter.requestFluidEvidence(guard.vehicleId, guard.requestId, {
      operationId = guard.operationId, operationGeneration = guard.operationGeneration,
      targetGeneration = guard.targetGeneration,
    })
    guard.awaitingResponse = queued == true
    if not queued then guard.lastError = util.deepCopy(result) end
    guard.nextRequestAt = now + 0.25
    return true
  end

  return C
end

return M
