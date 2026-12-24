local S = require("tests/lua/support")
local alpha2State = S.alpha2State
local alpha2Tracker = S.alpha2Tracker
local assert = S.assert
local baselineSemantics = S.baselineSemantics
local capabilities = S.capabilities
local coherentStateGate = S.coherentStateGate
local configVerification = S.configVerification
local cooperativeScheduler = S.cooperativeScheduler
local decisionsByReason = S.decisionsByReason
local domainOperations = S.domainOperations
local energyStorageGuard = S.energyStorageGuard
local engineFluidGuard = S.engineFluidGuard
local equal = S.equal
local failureAttribution = S.failureAttribution
local fixtures = S.fixtures
local fullMutationPolicy = S.fullMutationPolicy
local history = S.history
local historyTransaction = S.historyTransaction
local lifecycle = S.lifecycle
local mutationEngine = S.mutationEngine
local mutationPolicy = S.mutationPolicy
local near = S.near
local operationContext = S.operationContext
local operationOutcome = S.operationOutcome
local operationState = S.operationState
local partBatchRecovery = S.partBatchRecovery
local pipelineHarness = S.pipelineHarness
local progressWatchdog = S.progressWatchdog
local rng = S.rng
local safetyGate = S.safetyGate
local safetyModel = S.safetyModel
local scriptedGenerator = S.scriptedGenerator
local settings = S.settings
local slotScanner = S.slotScanner
local spawnOutcome = S.spawnOutcome
local stabilityLimits = S.stabilityLimits
local stressRunner = S.stressRunner
local truthy = S.truthy
local util = S.util
local validator = S.validator
local vehicleRecovery = S.vehicleRecovery
local vehicleStabilizer = S.vehicleStabilizer
local vehicleTargetTracker = S.vehicleTargetTracker
local root = S.root

local tests = {}

tests.deterministic_prng = function()
  local left = rng.new("test-seed")
  local right = rng.new("test-seed")
  for _ = 1, 20 do equal(left:nextUInt(), right:nextUInt()) end
  local other = rng.new("different-seed")
  truthy(left:nextUInt() ~= other:nextUInt(), "different seeds should diverge")
end

tests.seed_normalization = function()
  equal(rng.normalizeSeed("  test-seed  "), rng.normalizeSeed("test-seed"))
  truthy(rng.normalizeSeed("test-seed"):match("^SCR6%-%x%x%x%x%-%x%x%x%x$") ~= nil)
  equal(rng.new("8F31-A902").seed, rng.new("8f31a902").seed)
  equal(rng.new("8F31-A902").seed, rng.new("SCR4-8F31-A902").seed)
end

tests.number_ranges = function()
  local generator = rng.new("ranges")
  for _ = 1, 500 do
    local integer = generator:integer(-3, 7)
    truthy(integer >= -3 and integer <= 7 and integer == math.floor(integer))
    local float = generator:float(-2.5, 4.25)
    truthy(float >= -2.5 and float <= 4.25)
  end
end

tests.chaos_policy_boundaries = function()
  local low = mutationPolicy.fromSettings({chaos = 0, allowMissingParts = true})
  local high = mutationPolicy.fromSettings({chaos = 100, allowMissingParts = true})
  equal(low.slider, 0)
  equal(high.slider, 100)
  equal(low.emptySlotChance, 0)
  truthy(high.emptySlotChance > 0)
  equal(low.maxMutationPasses, 48)
  equal(high.maxMutationPasses, 48)
  truthy(mutationPolicy.mutationChance(high, {depth = 2}, 1) <= 1)
end

tests.operation_state_and_timeout = function()
  local now = 10
  local state = operationState.create(function() return now end, 5)
  local ok, token = operationState.begin(state, "scramble", 42, 5)
  truthy(ok)
  truthy(operationState.isCurrent(state, token))
  truthy(operationState.transition(state, "scanning", false))
  truthy(not operationState.isExpired(state))
  truthy(operationState.transition(state, "mutating", false))
  truthy(operationState.transition(state, "waitingForReload", 5))
  now = 14.99
  truthy(not operationState.isExpired(state))
  now = 15
  truthy(operationState.isExpired(state))
end

tests.stale_callback_rejection = function()
  local state = operationState.create(function() return 0 end, 5)
  local _, oldToken = operationState.begin(state, "scramble", 1, 5)
  operationState.finish(state, "cancelled", "test")
  operationState.reset(state)
  local _, currentToken = operationState.begin(state, "scramble", 1, 5)
  truthy(oldToken ~= currentToken)
  truthy(not operationState.isCurrent(state, oldToken))
  truthy(operationState.isCurrent(state, currentToken))
end

tests.circular_history = function()
  local value = history.create(2)
  history.push(value, {modelKey = "one"})
  history.push(value, {modelKey = "two"})
  history.push(value, {modelKey = "three"})
  equal(#value.entries, 2)
  equal(value.entries[1].modelKey, "two")
  equal(history.pop(value).modelKey, "three")
end

tests.multiple_ancestor_changes_defer_all_descendants = function()
  local scan = assert(slotScanner.scan(fixtures.nestedTree, {}))
  local _, decisions = mutationEngine.plan(scan, nil, fullMutationPolicy(false), scriptedGenerator({true, true, true, true, true}))
  truthy(#decisionsByReason(decisions, "deferred_due_to_ancestor_change") >= 4)
end

tests.legacy_keep_vehicle_drivable_setting_migrates = function()
  local value = settings.validate({schemaVersion = 1, keepVehicleDrivable = true})
  equal(value.schemaVersion, 9)
  equal(value.protectCriticalParts, true)
  equal(value.keepVehicleDrivable, nil)
end

tests.phase_specific_failure_attribution = function()
  equal(failureAttribution.targetForPhase("spawn", false), "config")
  equal(failureAttribution.targetForPhase("spawn", true), nil)
  equal(failureAttribution.targetForPhase("parts", true), "part")
  equal(failureAttribution.targetForPhase("paint", true), nil)
end

tests.spawn_event_cannot_complete_parts_wait = function()
  local expectation = lifecycle.createExpectation({token = "A", phase = "parts", vehicleId = 1, parts = {["/slot/"] = "new"}})
  truthy(lifecycle.matches(expectation, {token = "A", eventType = "onVehicleSpawned", vehicleId = 1}))
  local verified = lifecycle.verify(expectation, {parts = {["/slot/"] = "old"}})
  equal(verified, false)
end

tests.stale_lifecycle_event_is_ignored = function()
  local expectation = lifecycle.createExpectation({token = "new", phase = "parts"})
  local matched, reason = lifecycle.matches(expectation, {token = "old", eventType = "onVehicleSpawned"})
  equal(matched, false)
  equal(reason, "stale_operation_token")
end

tests.post_event_state_must_be_verified = function()
  local expectation = lifecycle.createExpectation({phase = "spawn", modelKey = "expected", configKey = "base"})
  local verified, reason = lifecycle.verify(expectation, {modelKey = "expected", configKey = "/vehicles/expected/other.pc"})
  equal(verified, false)
  equal(reason, "config_identity_unverified")
  local paintExpectation = lifecycle.createExpectation({phase = "undo", paints = fixtures.paints.one})
  local mismatchedPaints = util.deepCopy(fixtures.paints.one)
  mismatchedPaints[1].baseColor[1] = 0.9
  local paintVerified, paintReason = lifecycle.verify(paintExpectation, {paints = mismatchedPaints})
  equal(paintVerified, false)
  truthy(paintReason:find("paint_state_mismatch", 1, true) == 1)
end

tests.wrong_vehicle_event_cancels_or_is_ignored = function()
  local expectation = lifecycle.createExpectation({phase = "parts", vehicleId = 10})
  local matched, reason = lifecycle.matches(expectation, {eventType = "onVehicleSpawned", vehicleId = 11})
  equal(matched, false)
  equal(reason, "wrong_vehicle_event")
end

tests.timeout_reports_exact_wait_phase = function()
  equal(lifecycle.createExpectation({phase = "parts"}).reason, "waitingForPartsReload")
  equal(lifecycle.createExpectation({phase = "tuning"}).reason, "waitingForTuningReload")
end

tests.stress_defaults_are_bounded = function()
  local options = assert(stressRunner.normalizeOptions({}))
  equal(options.iterations, 10)
  truthy(options.iterations <= stressRunner.MAX_ITERATIONS)
  truthy(options.maxDuration <= 300)
end

tests.stress_rejects_more_than_max_iterations = function()
  local options, err = stressRunner.normalizeOptions({iterations = 51})
  equal(options, nil)
  equal(err, "stress_iteration_limit")
end

tests.stress_can_be_cancelled = function()
  local state = assert(stressRunner.create({}, 0))
  truthy(stressRunner.cancel(state, "manual"))
  equal(state.active, false)
  equal(state.cancelReason, "manual")
end

tests.stress_never_overlaps_normal_operation = function()
  local state = assert(stressRunner.create({}, 0))
  truthy(state.active)
  truthy(state.pendingNext)
  equal(state.summary.attempts, 0)
end

tests.stress_stops_after_failure_policy = function()
  local state = assert(stressRunner.create({iterations = 5, stopOnFailure = true}, 0))
  stressRunner.record(state, {success = false, seed = "FAIL", phase = "parts"})
  equal(state.active, false)
  equal(state.pendingNext, false)
end

tests.stress_summary_counts_phases = function()
  local state = assert(stressRunner.create({iterations = 2}, 0))
  stressRunner.record(state, {success = false, seed = "A", phase = "parts", timeout = true, duration = 2})
  stressRunner.record(state, {success = true, seed = "B", phase = "validation", duration = 4})
  equal(state.summary.attempts, 2)
  equal(state.summary.phaseCounts.parts, 1)
  equal(state.summary.timeouts, 1)
  near(state.summary.averageDuration, 3)
end

tests.stress_uses_deterministic_iteration_seeds = function()
  local state = assert(stressRunner.create({seed = "base"}, 0))
  local left = stressRunner.iterationSeed(state, rng.new("base"), 3)
  local right = stressRunner.iterationSeed(state, rng.new("base"), 3)
  equal(left, right)
end

tests.failed_pre_destructive_operation_does_not_create_undo = function()
  local stack = history.create(10)
  local active = {kind = "scramble"}
  historyTransaction.capture(active, {modelKey = "car"})
  equal(#stack.entries, 0)
end

tests.history_is_pushed_once_before_first_write = function()
  local stack = history.create(10)
  local active = {kind = "scramble", originalState = {modelKey = "car"}}
  local ok, committed = historyTransaction.commit(active, stack, history.push)
  truthy(ok and committed)
  equal(#stack.entries, 1)
  truthy(active.destructiveStarted)
end

tests.undo_does_not_create_history_entry = function()
  local stack = history.create(10)
  local ok, committed = historyTransaction.commit({kind = "undo", originalState = {modelKey = "car"}}, stack, history.push)
  truthy(ok)
  equal(committed, false)
  equal(#stack.entries, 0)
end

tests.rollback_history_policy_is_consistent = function()
  local stack = history.create(10)
  local active = {kind = "scramble", originalState = {modelKey = "car"}}
  historyTransaction.commit(active, stack, history.push)
  truthy(historyTransaction.rollbackSucceeded(active, stack, history.pop))
  equal(#stack.entries, 0)
  equal(active.historyCommitted, false)
end

tests.missing_parts_write_disables_scramble = function()
  local value = capabilities.derive({partsRead = true, partsWrite = false, lifecycleConfirmation = true})
  equal(value.scramble, false)
end

tests.capability_warning_is_exposed = function()
  local value = capabilities.derive({
    partsRead = true, partsWrite = true, lifecycleConfirmation = true,
    tuningRead = false, tuningWrite = false, paintRead = false, paintWrite = false,
  })
  truthy(#value.warnings >= 2)
end

tests.v062_capability_report_has_explicit_four_state_contract = function()
  local value = capabilities.derive({
    vehicleReplace = true, vehicleSpawn = false,
    partsRead = true, partsWrite = true,
    tuningRead = true, tuningWrite = false,
    paintRead = false, paintWrite = false,
    navgraph = false, vehicleLuaQueue = true,
    managedMultiVehicle = true, raycast = false,
    thumbnailCapture = false, uiEvents = true,
    dnaPackageRead = true, dnaPackageWrite = true,
  })
  equal(value.report.vehicleReplaceSpawn.status, "degraded")
  equal(value.report.partsReadWrite.status, "available")
  equal(value.report.tuningReadWrite.status, "degraded")
  equal(value.report.paintReadWrite.status, "unavailable")
  equal(value.report.scriptAI.status, "unsupported")
  equal(value.report.managedMultiVehicle.status, "available")
  equal(value.report.raycastCustomPoint.status, "degraded")
  equal(value.report.fileImportExport.status, "available")
  truthy(type(value.report.aiDestination.reason) == "string")
end

tests.full_random_requires_replace_and_parts = function()
  local value = capabilities.derive({
    vehicleRegistry = true, vehicleReplace = true, partsRead = true, partsWrite = false,
    lifecycleConfirmation = true,
  })
  equal(value.randomConfig, true)
  equal(value.fullRandom, false)
end

tests.model_mismatch_always_fails = function()
  local expected = configVerification.expectation({modelKey = "expected", key = "base", path = "/vehicles/expected/base.pc"})
  local verified, reason = configVerification.verify(expected, {
    modelKey = "other", configIdentity = {path = "/vehicles/expected/base.pc"},
  })
  equal(verified, false)
  equal(reason, "model_mismatch")
end

tests.verification_strategy_is_logged = function()
  local expectation = lifecycle.createExpectation({
    phase = "spawn", modelKey = "car",
    configIdentity = configVerification.expectation({modelKey = "car", key = "base", path = "/vehicles/car/base.pc"}),
  })
  local verified, _, details = lifecycle.verify(expectation, {
    modelKey = "car", configIdentity = {path = "/vehicles/car/base.pc"},
  })
  truthy(verified)
  equal(details.strategy, "filename")
end

tests.full_random_rollback_restores_original = function()
  local harness = pipelineHarness.new({partsFailure = true})
  truthy(harness.main.fullRandom({chaos = 100, manualSeed = "rollback"}))
  pipelineHarness.confirmReplacement(harness)
  local state = harness.main.requestState()
  equal(state.busy, false)
  equal(state.lastResult.details.rollback, "completed")
  equal(#state.history, 0)
  equal(harness.modelKey, "fixture_new")
  equal(state.lastResult.details.recoveryTier, 3)
  equal(state.lastResult.details.recoveryStep, "clean_candidate_baseline")
end

tests.rollback_restores_and_pops_history = function()
  tests.full_random_rollback_restores_original()
end

tests.undo_restores_expected_vehicle = function()
  local harness = pipelineHarness.new()
  truthy(pipelineHarness.driveSuccess(harness, "scramble"))
  truthy(harness.main.undo(), harness.main.requestState().lastResult.message)
  pipelineHarness.confirmReplacement(harness)
  local state = harness.main.requestState()
  equal(state.lastResult.code, "undo_completed")
  equal(#state.history, 0)
end

tests.manual_seed_legacy_and_v4_keep_same_generator_sequence = function()
  local legacy = rng.new("1234-5678")
  local current = rng.new("SCR4-1234-5678")
  for _ = 1, 20 do equal(legacy:nextUInt(), current:nextUInt()) end
end

tests.alpha2_tracker_rebind_chain_contract = function()
  local tracker = alpha2Tracker({returnedVehicleId = 2})
  vehicleTargetTracker.onSwitched(tracker, 1, 2, 0, true)
  vehicleTargetTracker.onSpawned(tracker, 77) -- auxiliary entity, never player target
  vehicleTargetTracker.onDestroyed(tracker, 2)
  vehicleTargetTracker.onSwitched(tracker, 2, 3, 0, false)
  local status
  for frame = 1, 5 do status = vehicleTargetTracker.observe(tracker, "alpha2-token", alpha2State(3), frame * 0.1) end
  equal(status, "stable")
  equal(vehicleTargetTracker.summary(tracker, 0.5).currentCandidateId, 3)
end

tests.v063_reload_can_rebind_same_logical_target = function()
  local tracker = vehicleTargetTracker.create({
    token = "reload", operationId = "SCR-reload", operationGeneration = 4,
    phaseGeneration = 7, targetGeneration = 2, phase = "parts",
    vehicleId = 10, modelKey = "target_model",
    configKey = "/vehicles/target_model/base.pc",
    parts = {["/body/"] = "body_b"}, requirePartsReadable = true,
    startedAt = 0, timeout = 3,
    stabilizer = {minimumFrames = 2, minimumScans = 2, pollInterval = 0},
    treeStabilizer = {minimumFrames = 2, minimumScans = 2, pollInterval = 0},
  })
  vehicleTargetTracker.onSpawned(tracker, 11)
  local context = {
    operationId = "SCR-reload", operationGeneration = 4,
    phaseGeneration = 7, targetGeneration = 2,
  }
  local status
  for frame = 1, 3 do
    status = vehicleTargetTracker.observe(tracker, "reload", {
      vehicleId = 11, playerIndex = 0, modelKey = "target_model",
      configKey = "/vehicles/target_model/base.pc",
      configIdentity = {path = "/vehicles/target_model/base.pc", key = "base"},
      parts = {["/body/"] = "body_b"}, partsAvailable = true, readStatus = "ready",
    }, frame * 0.1, context)
  end
  equal(status, "stable")
  equal(vehicleTargetTracker.summary(tracker, 0.3).currentCandidateId, 11)
end

tests.v064_tracker_accepts_applied_state_from_matching_evidence_without_callback = function()
  local tracker = vehicleTargetTracker.create({
    token = "evidence", operationId = "SCR-evidence", operationGeneration = 1,
    phaseGeneration = 2, targetGeneration = 3, phase = "parts",
    modelKey = "target_model", configKey = "/vehicles/target_model/new.pc",
    parts = {["/body/"] = "body_new"}, requirePartsReadable = true,
    startedAt = 0, timeout = 3,
    stabilizer = {minimumFrames = 2, minimumScans = 2, pollInterval = 0},
    treeStabilizer = {minimumFrames = 2, minimumScans = 2, pollInterval = 0},
  })
  local observation = {
    vehicleId = 42, playerIndex = 0, modelKey = "target_model",
    readStatus = "ready", coherentTargetRead = true,
    configCandidates = {
      {
        source = "manager_by_id", configKey = "/vehicles/target_model/old.pc",
        configIdentity = {path = "/vehicles/target_model/old.pc", key = "old"},
        parts = {["/body/"] = "body_old"}, partsAvailable = true,
      },
      {
        source = "player_partmgmt", configKey = "/vehicles/target_model/new.pc",
        configIdentity = {path = "/vehicles/target_model/new.pc", key = "new"},
        parts = {["/body/"] = "body_new"}, partsAvailable = true,
      },
    },
  }
  local context = {
    operationId = "SCR-evidence", operationGeneration = 1,
    phaseGeneration = 2, targetGeneration = 3,
  }
  local status
  for frame = 1, 3 do
    status = vehicleTargetTracker.observe(tracker, "evidence", observation, frame * 0.1, context)
  end
  equal(status, "stable")
  local report = vehicleTargetTracker.summary(tracker, 0.3)
  truthy(not report.callbackSeen)
  equal(report.treeStatus, "vehicle_target_stable")
  equal(tracker.lastState.evidenceSource, "player_partmgmt")
end

tests.v064_callback_order_is_advisory_and_duplicate_safe = function()
  local tracker = alpha2Tracker({returnedVehicleId = 2})
  vehicleTargetTracker.onSpawned(tracker, 2)
  vehicleTargetTracker.onSpawned(tracker, 2)
  vehicleTargetTracker.onSwitched(tracker, 1, 2, 0, true)
  local status
  for frame = 1, 5 do
    status = vehicleTargetTracker.observe(tracker, "alpha2-token", alpha2State(2), frame * 0.1)
  end
  equal(status, "stable")
  vehicleTargetTracker.onSpawned(tracker, 2)
  local report = vehicleTargetTracker.summary(tracker, 0.6)
  equal(report.candidateCount, 1)
  truthy(report.callbackSeen)
end

tests.v063_operation_context_rebind_requires_current_stable_player = function()
  local state = {
    operationId = "SCR-context", operationToken = "token", operationGeneration = 3,
    phaseGeneration = 5, targetGeneration = 7,
  }
  local context = operationContext.create(state, "token", 1)
  operationContext.beginLogicalTarget(context, state, {
    modelKey = "target_model", configKey = "/vehicles/target_model/base.pc",
  }, 1)
  operationContext.bindInitial(context, state, {
    vehicleId = 10, modelKey = "target_model", configKey = "/vehicles/target_model/base.pc",
  }, 1)
  local wait = operationContext.beginWait(context, state, {
    modelKey = "target_model", configKey = "/vehicles/target_model/base.pc",
  }, "parts", 2)
  equal(wait.writeTarget.vehicleId, 10)
  equal(context.concreteTarget, nil)

  local candidate = {
    vehicleId = 11, source = "player_poll", observedAt = 2.1,
    operationId = "SCR-context", operationGeneration = 3, targetGeneration = 7,
    modelKey = "target_model", configKey = "/vehicles/target_model/base.pc",
    playerIndex = 0, readStatus = "ready", coherentTargetRead = true, stable = true,
  }
  local invalid = util.deepCopy(candidate)
  invalid.playerIndex = 1
  equal(select(2, operationContext.rebindConcreteTarget(context, state, invalid, 2.1)), "candidate_not_player_zero")
  invalid = util.deepCopy(candidate)
  invalid.observedAt = 1.9
  equal(select(2, operationContext.rebindConcreteTarget(context, state, invalid, 2.1)), "candidate_before_current_wait")
  invalid = util.deepCopy(candidate)
  invalid.coherentTargetRead = false
  equal(select(2, operationContext.rebindConcreteTarget(context, state, invalid, 2.1)), "candidate_read_incoherent")
  invalid = util.deepCopy(candidate)
  invalid.modelKey = "wrong_model"
  equal(select(2, operationContext.rebindConcreteTarget(context, state, invalid, 2.1)), "target_model_mismatch")

  local rebound, concrete = operationContext.rebindConcreteTarget(context, state, candidate, 2.1)
  truthy(rebound)
  equal(concrete.vehicleId, 11)
  equal(context.logicalTarget.modelKey, "target_model")
  equal(context.rebindCount, 1)
end

tests.v063_final_unbound_read_accepts_converged_target_at_deadline = function()
  local tracker = vehicleTargetTracker.create({
    token = "deadline", operationId = "SCR-deadline", operationGeneration = 1,
    phaseGeneration = 2, targetGeneration = 3, modelKey = "target_model",
    configKey = "/vehicles/target_model/base.pc", parts = {["/body/"] = "body_b"},
    tuning = {boost = 0.8}, tuningMetadata = {boost = {minimum = 0, maximum = 1, tolerance = 0.01}},
    requirePartsReadable = true, startedAt = 0, timeout = 1,
  })
  local status, reason, details = vehicleTargetTracker.observe(tracker, "deadline", {
    vehicleId = 99, playerIndex = 0, modelKey = "target_model",
    configKey = "/vehicles/target_model/base.pc", parts = {["/body/"] = "body_b"},
    partsAvailable = true, tuning = {boost = 0.8}, readStatus = "ready", coherentTargetRead = true,
  }, 1, {
    operationId = "SCR-deadline", operationGeneration = 1,
    phaseGeneration = 2, targetGeneration = 3,
  })
  equal(status, "failed")
  equal(reason, "operation_deadline_exceeded")
  equal(details.finalReadReason, "coherent_state_did_not_stabilize")
  local summary = vehicleTargetTracker.summary(tracker, 1)
  truthy(summary.finalReadAttempted)
  truthy(not summary.finalReadAccepted)
end

tests.v063_state_machine_terminal_and_generation_properties = function()
  local phases = {
    "capturing_original", "selecting", "issuing_spawn", "tracking_target_identity",
    "stabilizing_tree", "planning_parts", "applying_parts", "waiting_parts_reload",
    "verifying_parts", "planning_tuning", "applying_tuning", "waiting_tuning_reload",
    "verifying_tuning", "applying_paint", "verifying_paint", "final_validation",
  }
  local terminals = {"completed", "partial", "failed", "cancelled"}
  for sequence = 1, 32 do
    local state = operationState.create(function() return sequence end, 10)
    truthy(operationState.begin(state, "property", sequence, 10))
    local generator = rng.new("state-machine-property:" .. tostring(sequence))
    local operationGeneration = state.operationGeneration
    local phaseGeneration = state.phaseGeneration
    local targetGeneration = state.targetGeneration
    for _ = 1, 24 do
      local phase = phases[generator:integer(1, #phases)]
      truthy(operationState.setPhase(state, phase, 10, "property_sequence"))
      truthy(state.operationGeneration >= operationGeneration)
      truthy(state.phaseGeneration >= phaseGeneration)
      truthy(state.targetGeneration >= targetGeneration)
      operationGeneration, phaseGeneration, targetGeneration =
        state.operationGeneration, state.phaseGeneration, state.targetGeneration
    end
    truthy(operationState.finish(state, terminals[(sequence - 1) % #terminals + 1]))
    truthy(not operationState.deriveBusy(state))
    local resumed, reason = operationState.setPhase(state, "planning_parts", 10, "invalid_resume")
    equal(resumed, false)
    equal(reason, "terminal_phase_cannot_resume")
    truthy(not operationState.deriveBusy(state))
  end
end

tests.v063_cancel_is_terminal_from_every_active_phase = function()
  for phase, definition in pairs(operationState.phases) do
    if definition.terminal ~= true then
      local state = operationState.create(function() return 1 end, 10)
      truthy(operationState.begin(state, "cancel-property", 1, 10))
      truthy(operationState.setPhase(state, phase, 10, "cancel_property"))
      truthy(operationState.finish(state, "cancelled", "cancelled_by_user"))
      equal(state.phase, "cancelled")
      truthy(not operationState.deriveBusy(state), phase .. " remained Busy after cancel")
    end
  end
end

tests.v063_concrete_target_changes_only_after_validated_rebind = function()
  local state = {
    operationId = "SCR-property", operationGeneration = 4, phaseGeneration = 2,
    targetGeneration = 9, operationToken = "token",
  }
  local context = operationContext.create(state, "token", 0)
  operationContext.beginLogicalTarget(context, state, {modelKey = "expected"}, 0)
  operationContext.beginWait(context, state, {modelKey = "expected"}, "parts_reload", 1)
  local logical = util.deepCopy(context.logicalTarget)
  local invalid = {
    {vehicleId = 10, modelKey = "wrong", playerIndex = 0, stable = true, coherentTargetRead = true, observedAt = 2},
    {vehicleId = 11, modelKey = "expected", playerIndex = 1, stable = true, coherentTargetRead = true, observedAt = 2},
    {vehicleId = 12, modelKey = "expected", playerIndex = 0, stable = false, coherentTargetRead = true, observedAt = 2},
    {vehicleId = 13, modelKey = "expected", playerIndex = 0, stable = true, coherentTargetRead = false, observedAt = 2},
    {vehicleId = 14, modelKey = "expected", playerIndex = 0, stable = true, coherentTargetRead = true, observedAt = 0.5},
  }
  for _, candidate in ipairs(invalid) do
    local rebound = operationContext.rebindConcreteTarget(context, state, candidate, 2)
    equal(rebound, false)
    equal(context.concreteTarget, nil)
    truthy(util.deepEqual(context.logicalTarget, logical, 1e-10))
  end
  local accepted, target = operationContext.rebindConcreteTarget(context, state, {
    vehicleId = 15, modelKey = "expected", playerIndex = 0, stable = true,
    coherentTargetRead = true, readStatus = "ready", observedAt = 2,
  }, 2)
  truthy(accepted)
  equal(target.vehicleId, 15)
  truthy(util.deepEqual(context.logicalTarget, logical, 1e-10))
end

tests.v063_recovery_property_is_bounded_per_generation = function()
  local recovery = vehicleRecovery.create({cycleVisitLimit = 1})
  local lastGeneration = 0
  for sequence = 1, 32 do
    local generation = vehicleRecovery.beginRecovery(recovery, "SCR-recovery-property", sequence)
    truthy(generation > lastGeneration)
    lastGeneration = generation
    local step = {kind = "abort_candidate", tier = 3, snapshot = {
      modelKey = "candidate-" .. tostring(sequence), selectedConfiguration = "base.pc",
    }}
    truthy(vehicleRecovery.observeRecoveryStep(recovery, "SCR-recovery-property", generation, step))
    local repeated, reason = vehicleRecovery.observeRecoveryStep(
      recovery, "SCR-recovery-property", generation, step
    )
    equal(repeated, false)
    equal(reason, "candidate_cycle_detected")
    equal(recovery.recoveryAttempts, 2)
  end
end

tests.alpha2_tracker_limits_contract = function()
  local tracker = alpha2Tracker()
  for id = 1, 40 do vehicleTargetTracker.onSpawned(tracker, id) end
  local report = vehicleTargetTracker.summary(tracker, 0)
  equal(report.candidateCount, vehicleTargetTracker.LIMITS.candidates)
  equal(report.switchEventCount, vehicleTargetTracker.LIMITS.events)
  truthy(report.candidateDrops > 0)
  truthy(report.eventDrops > 0)
end

tests.alpha2_tracker_stability_timeout_stale_destroy_contract = function()
  local tracker = alpha2Tracker({returnedVehicleId = 2, timeout = 1})
  equal(vehicleTargetTracker.observe(tracker, "stale", alpha2State(2), 0.1), "failed")
  vehicleTargetTracker.onDestroyed(tracker, 2)
  local status = vehicleTargetTracker.observe(tracker, "alpha2-token", alpha2State(3), 1)
  equal(status, "failed")
  local stabilizer = vehicleStabilizer.create({minimumFrames = 5, minimumScans = 2})
  for frame = 1, 4 do truthy(not vehicleStabilizer.observe(stabilizer, 3, "same", true)) end
  truthy(vehicleStabilizer.observe(stabilizer, 3, "same", true))
end

tests.alpha2_batch_recovery_contract = function()
  local state = partBatchRecovery.create({retriesPerSlot = 2, retriesPerPass = 3, operationRetries = 4})
  partBatchRecovery.beginBatch(state, {
    modelKey = "model_a", configKey = "base", pass = 1,
    treeBefore = {chosenPartName = "root", children = {}},
    changes = {{slotPath = "/body/", selectedPart = "broken"}},
  })
  local retry = partBatchRecovery.recordFailure(state, {
    modelKey = "model_a", configKey = "base", pass = 1, slotPath = "/body/", candidate = "broken",
  }, "required_slot_missing")
  truthy(retry)
  truthy(partBatchRecovery.isQuarantined(state, "model_a", "base", "/body/", "broken"))
  truthy(not partBatchRecovery.isQuarantined(state, "model_b", "base", "/body/", "broken"))
  local rollback, tree = partBatchRecovery.beginRollback(state)
  truthy(rollback and type(tree) == "table")
  truthy(partBatchRecovery.finishRollback(state, true))
  local filtered = partBatchRecovery.filterCandidates(state, "model_a", "base", "/body/", {"broken", "alternative"})
  equal(#filtered, 1); equal(filtered[1], "alternative")
end

tests.alpha2_recovery_contract = function()
  local state = vehicleRecovery.create({consecutiveFailureLimit = 3})
  vehicleRecovery.rememberGood(state, {modelKey = "known", selectedConfiguration = "known.pc", config = {}})
  for index = 1, 3 do vehicleRecovery.recordLoadFailure(state, {modelKey = "bad", configKey = "bad" .. index}, "load_failed") end
  truthy(state.circuitOpen)
  truthy(vehicleRecovery.isQuarantined(state, "bad", "bad1"))
  vehicleRecovery.beginRecovery(state, "SCR-alpha2", 2)
  local plan = vehicleRecovery.choosePlan(state, {modelKey = "previous", selectedConfiguration = "previous.pc"}, {
    {modelKey = "safe", key = "base", path = "safe.pc", sourceKind = "official"},
  })
  equal(plan[1].kind, "original_player_vehicle"); equal(plan[1].tier, 5)
  equal(plan[2].kind, "explicit_safe_baseline"); equal(plan[2].tier, 6)
  equal(plan[3].kind, "safe_official_fallback"); equal(plan[3].tier, 7)
  equal(plan[4].kind, "hard_failure"); equal(plan[4].tier, 8)
  local operation = {wait = {}, targetTracker = {}, paintConfirmation = {}, replaceWriteInFlight = true}
  vehicleRecovery.cleanup(operation)
  equal(operation.wait, nil); equal(operation.targetTracker, nil); equal(operation.replaceWriteInFlight, false)
end

tests.v063_hybrid_only_clamps_combustion_storage = function()
  local plan = energyStorageGuard.plan({
    variables = {
      fuelLevel = {name = 'fuelLevel', min = 0, max = 50, default = 50, unit = 'L', title = 'Diesel Fuel Volume'},
      batteryLevel = {name = 'batteryLevel', min = 0, max = 100, default = 100, unit = 'kWh', title = 'Battery Energy'},
      n2oLevel = {name = 'n2oLevel', min = 0, max = 10, default = 10, title = 'N2O Bottle'},
    },
    values = {fuelLevel = 0, batteryLevel = 0, n2oLevel = 0},
    energyStorages = {
      {name = 'fuel', type = 'fuelTank', energyType = 'diesel', fuelCapacity = 50, startingFuelCapacity = 'fuelLevel'},
      {name = 'battery', type = 'electricBattery', batteryCapacity = 100, startingCapacity = 'batteryLevel'},
      {name = 'nitrous', type = 'n2oTank', capacity = 10, startingCapacity = 'n2oLevel'},
    },
  })
  equal(#plan.changes, 1)
  near(plan.values.fuelLevel, 5)
  equal(plan.values.batteryLevel, 0)
  equal(plan.values.n2oLevel, 0)
end

tests.v060_explicit_lifecycle_generations_contract = function()
  local now = 0
  local state = operationState.create(function() return now end, 10)
  local ok, token = operationState.begin(state, "fullRandom", 1, 10)
  truthy(ok)
  equal(state.phase, "capturing_original")
  truthy(operationState.deriveBusy(state))
  local operationGeneration = state.operationGeneration
  truthy(operationState.setPhase(state, "tracking_target_identity", 5, "fixture"))
  local context = operationState.captureContext(state, {vehicleId = 2, modelKey = "B"})
  truthy(operationState.validateContinuation(state, context, {vehicleId = 2, modelKey = "B"}))
  truthy(operationState.setPhase(state, "stabilizing_tree", 5, "fixture_tree"))
  local current, reason = operationState.validateContinuation(state, context, {vehicleId = 2, modelKey = "B"})
  equal(current, false)
  equal(reason, "stale_callback_rejected")
  local timerCurrent, timerReason = operationState.validateTimer(state, context, {vehicleId = 2, modelKey = "B"})
  equal(timerCurrent, false)
  equal(timerReason, "stale_timer_rejected")
  truthy(operationState.nextTarget(state, {vehicleId = 3}) > context.targetGeneration)
  local replacement = operationState.invalidate(state, "recovery", {operation = true, target = true})
  truthy(replacement ~= token)
  truthy(state.operationGeneration > operationGeneration)
  truthy(operationState.setPhase(state, "recovering_previous", 5, "fixture_recovery"))
  truthy(operationState.phasePolicy(state).pauseIndependent)
  truthy(operationState.finish(state, "failed", "fixture"))
  truthy(not operationState.deriveBusy(state))
  equal(state.phase, "failed")
end

tests.v060_recovery_snapshot_roles_contract = function()
  local recovery = vehicleRecovery.create()
  local damaged = {modelKey = "A", vehicleId = 1, selectedConfiguration = "damaged.pc"}
  truthy(vehicleRecovery.rememberReadable(recovery, damaged))
  equal(recovery.lastCompletedGoodSnapshot, nil)
  local final = {modelKey = "B", vehicleId = 2, selectedConfiguration = "final.pc"}
  truthy(vehicleRecovery.rememberCompletedGood(recovery, final))
  equal(recovery.lastReadableSnapshot.modelKey, "B")
  equal(recovery.lastCompletedGoodSnapshot.modelKey, "B")

  local operation = {
    currentBatch = {{slotPath = "/body/"}}, afterReload = "mutation",
    paintConfirmation = {}, pendingTuningChanges = {{name = "boost"}},
    treeRescanAt = 10, operationMutationPlan = {stage = "parts"},
    targetTracker = {}, wait = {},
    slotLedger = {}, tuningLedger = {}, paintLedger = {},
    batchRecovery = {currentBatch = {}},
  }
  truthy(vehicleRecovery.invalidateForRecovery(operation))
  truthy(operation.recoveryOnly)
  equal(operation.currentBatch, nil)
  equal(operation.afterReload, nil)
  equal(operation.paintConfirmation, nil)
  equal(operation.operationMutationPlan, nil)
  truthy(operation.slotLedger.closed and operation.tuningLedger.closed and operation.paintLedger.closed)
end

tests.v062_recovery_tiers_are_ordered_and_deduplicated = function()
  local recovery = vehicleRecovery.create()
  vehicleRecovery.rememberCompletedGood(recovery, {modelKey = "baseline", selectedConfiguration = "baseline.pc"})
  local generation = vehicleRecovery.beginRecovery(recovery, "SCR-tiers", 9)
  local plan = vehicleRecovery.choosePlan(recovery, {
    transient = true,
    currentTargetSnapshot = {modelKey = "current", selectedConfiguration = "current.pc"},
    candidateBaseSnapshot = {modelKey = "candidate", selectedConfiguration = "candidate.pc"},
    originalSnapshot = {modelKey = "original", selectedConfiguration = "original.pc"},
  }, {{modelKey = "safe", key = "base", path = "safe.pc", sourceKind = "official"}})
  equal(generation, 1)
  equal(plan[1].tier, 1); equal(plan[1].kind, "continue_current_target")
  equal(plan[2].tier, 3); equal(plan[2].kind, "clean_candidate_baseline")
  equal(plan[3].tier, 5); equal(plan[3].kind, "original_player_vehicle")
  equal(plan[4].tier, 6); equal(plan[4].kind, "explicit_safe_baseline")
  equal(plan[5].tier, 7); equal(plan[5].kind, "safe_official_fallback")
  equal(plan[#plan].tier, 8); equal(plan[#plan].kind, "hard_failure")
end

tests.v062_recovery_rejects_old_generation_and_repeated_state = function()
  local recovery = vehicleRecovery.create({cycleVisitLimit = 1})
  local generation = vehicleRecovery.beginRecovery(recovery, "SCR-cycle", 4)
  local step = {kind = "abort_candidate", tier = 3, snapshot = {
    modelKey = "loop", selectedConfiguration = "loop.pc", partsTree = {body = "same"},
  }}
  local accepted = vehicleRecovery.observeRecoveryStep(recovery, "SCR-cycle", generation, step)
  truthy(accepted)
  local repeated, repeatReason = vehicleRecovery.observeRecoveryStep(recovery, "SCR-cycle", generation, step)
  equal(repeated, false)
  equal(repeatReason, "candidate_cycle_detected")
  local stale, staleReason = vehicleRecovery.observeRecoveryStep(recovery, "SCR-cycle", generation - 1, step)
  equal(stale, false)
  equal(staleReason, "recovery_snapshot_old_generation")
end

tests.v060_progress_watchdog_contract = function()
  local watchdog = progressWatchdog.create(0, {warningAfter = 2, stalledAfter = 4, pauseDependencyWindow = 1})
  equal(progressWatchdog.evaluate(watchdog, 2.1, false), "SLOW_PROGRESS")
  equal(progressWatchdog.evaluate(watchdog, 4.1, false), "NO_PROGRESS")
  progressWatchdog.observePause(watchdog, true, 4.2)
  local callbackAdvanced, callbackClass = progressWatchdog.note(
    watchdog, "target", "vehicle_spawn_callback", 4.25
  )
  equal(callbackAdvanced, false); equal(callbackClass, "callback_noise")
  equal(progressWatchdog.evaluate(watchdog, 4.3, false), "NO_PROGRESS")
  progressWatchdog.note(watchdog, "binding", "target_evidence_confirmed", 4.3)
  truthy(watchdog.pauseDependentProgressDetected)
  equal(progressWatchdog.evaluate(watchdog, 20, true), "WAITING_FOR_SIMULATION_RESUME")
  truthy(not watchdog.stalled)
  local report = progressWatchdog.snapshot(watchdog, 20)
  equal(report.lastSemanticProgressAt, 4.3)
  equal(report.callbackNoiseCount, 1)
end

tests.v060_onupdate_housekeeping_contract = function()
  local file = assert(io.open(root .. "/lua/ge/extensions/soturineChaosRandomizer/runtimeUpdateLoop.lua", "rb"))
  local source = file:read("*a")
  file:close()
  truthy(not source:find("if services%.events%.processTargetTracking%(%) then return end"))
  truthy(source:find("services%.race%.processSpawnDirector%(%)") ~= nil)
  truthy(source:find("services%.ai%.update%(%)") ~= nil)
  truthy(source:find("operation_watchdog", 1, true) ~= nil)
end

tests.v061_recovery_invalidation_drops_all_old_plans = function()
  local operation = {
    selectedModel = {key = "old"}, selectedConfig = {key = "old"},
    operationMutationPlan = {}, currentBatch = {}, batchRollbackDecisions = {}, afterReload = "mutation",
    pendingTuningChanges = {}, pendingTuningPlan = {}, pendingPaintPlan = {}, paintConfirmation = {},
    targetTracker = {}, treeRescanAt = 4, readRetry = {}, readUnavailable = {},
    slotLedger = {}, tuningLedger = {}, paintLedger = {}, batchRecovery = {currentBatch = {}},
  }
  truthy(vehicleRecovery.invalidateForRecovery(operation))
  truthy(operation.recoveryOnly)
  for _, key in ipairs({"selectedModel", "selectedConfig", "operationMutationPlan", "currentBatch", "afterReload",
    "pendingTuningChanges", "pendingTuningPlan", "pendingPaintPlan", "paintConfirmation", "targetTracker",
    "treeRescanAt", "readRetry", "readUnavailable"}) do
    equal(operation[key], nil, key .. " survived recovery invalidation")
  end
end

tests.v062_mandatory_reason_codes_are_stable_contract = function()
  local required = {
    "target_callback_missing", "target_id_changed", "target_model_mismatch", "target_config_mismatch",
    "target_identity_unstable", "tree_unavailable", "tree_changed_legitimately", "parts_reload_pending",
    "tuning_reload_pending", "paint_readback_pending", "pause_toggle_unblocked_operation",
    "stale_callback_rejected", "stale_timer_rejected", "recovery_snapshot_old_generation",
    "recovery_loop_detected", "candidate_cycle_detected", "operation_deadline_exceeded",
  }
  local sources = {}
  for _, path in ipairs({
    "/lua/ge/extensions/soturineChaosRandomizer/operationLifecycle.lua",
    "/lua/ge/extensions/soturineChaosRandomizer/chaosCoordinator.lua",
    "/lua/ge/extensions/soturineChaosRandomizer/recoveryCoordinator.lua",
    "/lua/ge/extensions/soturineChaosRandomizer/runtimeUpdateLoop.lua",
    "/lua/ge/extensions/soturineChaosRandomizer/operationState.lua",
    "/lua/ge/extensions/soturineChaosRandomizer/vehicleTargetTracker.lua",
    "/lua/ge/extensions/soturineChaosRandomizer/vehicleRecovery.lua",
  }) do
    local file = assert(io.open(root .. path, "rb"))
    sources[#sources + 1] = file:read("*a")
    file:close()
  end
  local joined = table.concat(sources, "\n")
  for _, code in ipairs(required) do truthy(joined:find(code, 1, true) ~= nil, code) end
end

tests.v066_baselines_are_distinct_and_repair_prefers_last_accepted = function()
  local state = baselineSemantics.create({modelKey = "player", vehicleId = 1, marker = "original"})
  baselineSemantics.setSelectedCandidate(state, {modelKey = "candidate", vehicleId = 2, marker = "selected"})
  baselineSemantics.setCleanCandidate(state, {modelKey = "candidate", vehicleId = 2, marker = "clean"})
  baselineSemantics.beginAttempt(state, {modelKey = "candidate", vehicleId = 2, marker = "attempt"}, {pass = 1})
  local accepted = {modelKey = "candidate", vehicleId = 2, marker = "accepted"}
  truthy(baselineSemantics.acceptGenerated(state, accepted, {pass = 1}))
  accepted.marker = "mutated_after_accept"
  local source, sourceType = baselineSemantics.repairSource(state)
  equal(sourceType, "last_accepted_generated_result")
  equal(source.marker, "accepted")
  equal(state.originalPlayerVehicle.marker, "original")
  equal(state.selectedRandomCandidate.marker, "selected")
  equal(state.cleanCandidateBaseline.marker, "clean")
  equal(state.currentMutationAttempt, nil)
end

tests.v066_coherent_gate_requires_same_generation_id_and_stable_cycles = function()
  local gate = coherentStateGate.create({
    operationId = "SCR-66", operationGeneration = 4, targetGeneration = 9,
    vehicleId = 42, logicalTarget = {modelKey = "car", configKey = "base.pc"},
    requireParts = true, requireTuning = true, requirePowertrain = true,
    requireEnergyStorage = true, minimumSamples = 2,
  })
  local context = {operationId = "SCR-66", operationGeneration = 4, targetGeneration = 9}
  local evidence = {
    vehicleId = 42, modelKey = "car", configKey = "base.pc", coherentTargetRead = true,
    parts = {engine = "engine_a"}, tuning = {boost = 1},
    powertrainEvidence = {engine = true}, energyStorages = {tank = 1},
    readiness = {config = true, parts = true, tuning = true, powertrain = true,
      energyStorage = false, replacementInProgress = false, newerReloadInProgress = false},
  }
  local stable, reason = coherentStateGate.observe(gate, evidence, context)
  equal(stable, false); equal(reason, "coherent_state_energy_storage_pending")
  evidence.readiness.energyStorage = true
  stable, reason = coherentStateGate.observe(gate, evidence, context)
  equal(stable, false); equal(reason, "coherent_state_stabilizing")
  stable, reason = coherentStateGate.observe(gate, evidence, context)
  truthy(stable); equal(reason, "coherent_state_stable")
  local wrongId = util.deepCopy(evidence); wrongId.vehicleId = 99
  equal(coherentStateGate.validate(gate, wrongId, context), false)
  local stale = util.deepCopy(context); stale.targetGeneration = 10
  local staleOk, staleReason = coherentStateGate.validate(gate, evidence, stale)
  equal(staleOk, false); equal(staleReason, "coherent_state_stale_generation")
end

tests.v066_tracker_rejects_stale_concrete_id_after_return_binding = function()
  local tracker = vehicleTargetTracker.create({
    token = "bound", operationId = "SCR-bound", operationGeneration = 1,
    phaseGeneration = 1, targetGeneration = 1, modelKey = "car", configKey = "base.pc",
    startedAt = 0, timeout = 2,
    stabilizer = {minimumFrames = 2, minimumScans = 2, pollInterval = 0},
  })
  vehicleTargetTracker.bindReturned(tracker, 22, "spawned_vehicle_object.getID")
  local status, reason = vehicleTargetTracker.observe(tracker, "bound", {
    vehicleId = 21, modelKey = "car", configKey = "base.pc",
  }, 0.1, {operationId = "SCR-bound", operationGeneration = 1, phaseGeneration = 1, targetGeneration = 1})
  equal(status, "waiting"); equal(reason, "target_concrete_id_mismatch")
end

tests.v066_engine_fluid_guard_distinguishes_zero_unavailable_valid_and_noncombustion = function()
  local values, report = engineFluidGuard.protectTuning(
    {oilVolume = 0, coolantVolume = 0, oilTemperature = 0},
    {
      oilVolume = {name = "oilVolume", title = "Engine oil volume", min = 0, max = 8, default = 6},
      coolantVolume = {name = "coolantVolume", title = "Coolant volume", min = 0, max = 12, default = 10},
      oilTemperature = {name = "oilTemperature", title = "Oil temperature", min = 0, max = 200, default = 90},
    }, {oilVolume = 6, coolantVolume = 10}, "drivable_combustion"
  )
  equal(values.oilVolume, 6); equal(values.coolantVolume, 10); equal(values.oilTemperature, 0)
  equal(#report.protected, 2)
  local unavailable = engineFluidGuard.assess(nil, "drivable_combustion")
  equal(unavailable.valid, nil); equal(unavailable.status, "unavailable")
  local zero = engineFluidGuard.assess({available = true, engines = {{name = "engine", oilMass = 0, minimumSafeOilMass = 1}}}, "drivable_combustion")
  equal(zero.valid, false); equal(zero.failures[1].reason, "engine_oil_zero")
  local disabled = engineFluidGuard.assess({available = true, engines = {{name = "engine", oilMass = 5, minimumSafeOilMass = 1, disabled = true}}}, "drivable_hybrid")
  equal(disabled.valid, false); equal(disabled.failures[1].reason, "combustion_engine_disabled")
  truthy(engineFluidGuard.assess({available = true, engines = {{name = "engine", oilMass = 5, minimumSafeOilMass = 1}}}, "drivable_combustion").valid)
  for _, class in ipairs({"drivable_electric", "trailer", "prop", "intentional_non_drivable_shell"}) do
    equal(engineFluidGuard.assess(nil, class).status, "not_applicable")
  end
end

tests.v068_spawn_outcomes_are_evidence_based_and_cleanup_is_owned = function()
  local denied = spawnOutcome.begin({requestedModel = "car", worldVehicleIdsBefore = {1}})
  spawnOutcome.finish(denied, {apiResult = false, worldVehicleIdsAfter = {1}})
  equal(denied.reason, "DENIED_LOW_MEMORY")
  equal(#spawnOutcome.cleanupIds(denied), 0)
  truthy(not spawnOutcome.blacklistEligible(denied.reason))

  local observed = spawnOutcome.begin({requestedModel = "car", worldVehicleIdsBefore = {1}})
  spawnOutcome.finish(observed, {apiResult = nil, worldVehicleIdsAfter = {1, 2}})
  equal(observed.outcome, "observed_candidate")
  equal(observed.acceptedVehicleId, nil)
  equal(observed.candidateVehicleIds[1], 2)
  truthy(spawnOutcome.accept(observed, 2))
  equal(#spawnOutcome.cleanupIds(observed), 0)

  local ambiguous = spawnOutcome.begin({worldVehicleIdsBefore = {1}})
  spawnOutcome.finish(ambiguous, {apiResult = {}, returnedVehicleId = 2, worldVehicleIdsAfter = {1, 2, 3}})
  equal(ambiguous.reason, "UNKNOWN_FAILURE")
  equal(#spawnOutcome.cleanupIds(ambiguous), 2)
  equal(ambiguous.acceptedVehicleId, nil)
end

tests.v067_stale_callbacks_are_rejected_and_owned_orphans_are_reaped = function()
  local state = domainOperations.create()
  local context = assert(domainOperations.begin(state, {
    domain = "chaos", operationId = "chaos-timeout", action = "randomConfig",
    sourceVehicleId = 1, createdAt = 1,
  }))
  truthy(domainOperations.ownVehicle(state, 1, {
    domain = "chaos", operationId = context.operationId, generation = context.generation,
    role = "player_source", managed = false, created = false,
  }))
  local token = domainOperations.callbackToken(context, "replace")
  truthy(domainOperations.registerCandidate(state, token, 2, {created = true}))
  truthy(domainOperations.terminal(state, context, "rolled_back", {
    restoredVehicleId = 1, sourceStillExists = true, playerVehicleIdAfter = 1,
  }))
  local accepted, reason = domainOperations.registerCandidate(state, token, 3, {created = true})
  equal(accepted, false); equal(reason, "ignored_stale_callback")
  local deleted = {}
  local cleanup = domainOperations.reap(state, function(vehicleId)
    deleted[#deleted + 1] = vehicleId
    return true, "vehicle_deleted"
  end)
  equal(#cleanup.removed, 1); equal(cleanup.removed[1], 2)
  equal(#deleted, 1); equal(deleted[1], 2)
  equal(domainOperations.ownership(state, 1).role, "player_source")
  equal(domainOperations.summary(state).orphanVehicles, 0)
end

tests.v067_cardinality_and_rollback_are_idempotent = function()
  local state = domainOperations.create()
  local context = assert(domainOperations.begin(state, {
    domain = "chaos", operationId = "full-1", action = "fullRandom", sourceVehicleId = 10,
  }))
  local token = domainOperations.callbackToken(context, "replace")
  truthy(domainOperations.registerCandidate(state, token, 11, {created = true}))
  local duplicate, duplicateReason = domainOperations.registerCandidate(state, token, 12, {created = true})
  equal(duplicate, false); equal(duplicateReason, "callback_already_consumed")
  local secondToken = domainOperations.callbackToken(context, "replace_retry")
  local second, secondReason = domainOperations.registerCandidate(state, secondToken, 12, {created = true})
  equal(second, false); equal(secondReason, "owned_temporary_cardinality_violation")
  truthy(domainOperations.acceptVehicle(state, context, 11, "player_result", 11))
  truthy(domainOperations.terminal(state, context, "completed", {playerVehicleIdAfter = 11}))
  equal(context.acceptedVehicleId, 11); equal(context.playerVehicleIdAfter, 11)
  equal(domainOperations.ownership(state, 11).accepted, true)
  equal(domainOperations.ownership(state, 12), nil)
  equal(context.peakOwnedTemporaryCount, 1)

  local rollbackContext = assert(domainOperations.begin(state, {
    domain = "chaos", operationId = "full-2", action = "fullRandom", sourceVehicleId = 20,
  }))
  local first, firstReason, restored = domainOperations.rollback(rollbackContext, 20, "target_timeout")
  truthy(first); equal(firstReason, "rollback_applied"); equal(restored, 20)
  local repeated, repeatedReason, repeatedId = domainOperations.rollback(rollbackContext, 99, "again")
  truthy(repeated); equal(repeatedReason, "rollback_already_applied"); equal(repeatedId, 20)
end

tests.v067_quarantine_is_generation_scoped_and_non_persistent = function()
  local state = domainOperations.create()
  local race = assert(domainOperations.begin(state, {
    domain = "race", operationId = "race-q", action = "generate_cars",
  }))
  local added, record = domainOperations.quarantine(state, race, "vivace", "broken.pc", "load_failed", 4)
  truthy(added); equal(record.retryPolicy, "next_configuration_same_generation")
  truthy(domainOperations.isQuarantined(state, "race", "vivace", "broken.pc"))
  equal(domainOperations.isQuarantined(state, "chaos", "vivace", "broken.pc"), false)
  local repeated, repeatedReason = domainOperations.quarantine(
    state, race, "vivace", "broken.pc", "load_failed_again", 5
  )
  equal(repeated, false); equal(repeatedReason, "config_already_quarantined")
  truthy(domainOperations.clearQuarantine(state, "race"))
  equal(domainOperations.isQuarantined(state, "race", "vivace", "broken.pc"), false)
end

tests.v067_operation_context_exposes_domain_cardinality_contract = function()
  local state = {operationId = 7, operationGeneration = 4, phaseGeneration = 2, targetGeneration = 9}
  local context = operationContext.create(state, "token", 1, {
    domain = "chaos", action = "randomConfig", generation = 4,
    expectedSlot = "player", expectedLogicalTarget = {modelKey = "car"}, sourceVehicleId = 1,
  })
  operationContext.beginLogicalTarget(context, state, {modelKey = "car", configKey = "base.pc"}, 1)
  truthy(operationContext.recordCandidate(context, state, {vehicleId = 2, source = "replace"}))
  truthy(operationContext.markAccepted(context, 2, 2))
  truthy(operationContext.markTerminal(context, "completed", {
    sourceStillExists = false, playerVehicleIdAfter = 2, removedVehicleIds = {1},
  }))
  local report = operationContext.summary(context)
  equal(report.domain, "chaos"); equal(report.action, "randomConfig")
  equal(report.sourceVehicleId, 1); equal(report.candidateVehicleIds[1], 2)
  equal(report.acceptedVehicleId, 2); equal(report.playerVehicleIdAfter, 2)
  equal(report.removedVehicleIds[1], 1); equal(report.terminalState, "completed")
end

tests.v072_transaction_binding_and_cardinality_are_explicit = function()
  local domains = domainOperations.create()
  local context = assert(domainOperations.begin(domains, {
    domain = "race", operationId = "race-v072", action = "fullRandom",
    expectedSlot = 2, worldVehicleIdsBefore = {1, 8},
  }))
  equal(context.bindingState, "UNBOUND")
  local token = domainOperations.callbackToken(context, "spawn", {expectedSlot = 2})
  truthy(domainOperations.registerCandidate(domains, token, 42, {created = true}))
  equal(context.bindingState, "CANDIDATE_DISCOVERED")
  truthy(domainOperations.acceptVehicle(domains, context, 42, "race_competitor", 1))
  equal(context.bindingState, "BOUND")
  local secondOk, secondReason = domainOperations.acceptVehicle(
    domains, context, 43, "race_competitor", 1
  )
  equal(secondOk, false); equal(secondReason, "accepted_vehicle_cardinality_violation")
  truthy(domainOperations.terminal(domains, context, "completed", {playerVehicleIdAfter = 1}))
  truthy(domainOperations.recordWorldAfter(context, {1, 8, 42}))
  equal(context.worldVehicleDelta, 1)
  equal(context.bindingState, "TERMINAL")
  local staleOk, staleReason = domainOperations.registerCandidate(domains, token, 99, {created = true})
  equal(staleOk, false); equal(staleReason, "ignored_stale_callback")
  equal(domainOperations.ownership(domains, 99), nil)
  equal(context.staleCallbackSideEffects, 0)
  equal(context.staleCallbackEffectsPrevented, 1)

  local state = operationState.create()
  assert(operationState.begin(state, "fullRandom", nil, 30))
  local operation = operationContext.create(state, "token", 0, {
    domain = "race", action = "fullRandom", expectedSlot = 2,
    worldVehicleIdsBefore = {1, 8},
  })
  operationContext.beginLogicalTarget(operation, state, {modelKey = "car", configKey = "base.pc"}, 0)
  operationContext.beginWait(operation, state, {modelKey = "car", configKey = "base.pc"}, "spawn", 0)
  truthy(operationContext.rebindConcreteTarget(operation, state, {
    vehicleId = 42, modelKey = "car", configKey = "base.pc",
    targetRole = "background_owned", stable = true, coherentTargetRead = true,
    observedAt = 1,
  }, 1))
  equal(operation.bindingState, "BOUND")
  truthy(operationContext.markAccepted(operation, 42, 1))
  local marked, markReason = operationContext.markAccepted(operation, 43, 1)
  equal(marked, false); equal(markReason, "accepted_vehicle_cardinality_violation")
  truthy(operationContext.markTerminal(operation, "completed", {
    playerVehicleIdAfter = 1, worldVehicleIdsAfter = {1, 8, 42},
  }))
  local summary = operationContext.summary(operation)
  equal(summary.bindingState, "TERMINAL")
  equal(summary.worldVehicleDelta, 1)
  equal(summary.staleCallbackSideEffects, 0)
  equal(summary.staleCallbackEffectsPrevented, 0)
end

tests.v072_scheduler_limits_and_watchdog_are_bounded = function()
  local limits = stabilityLimits.normalize({
    maxConcurrentVehicleBuilds = 99, maxOwnedTemporaryVehicles = 99,
    maxRetriesPerTarget = 99, maxRetriesPerRaceSlot = 99,
    maxStaleCallbacksPerOperation = 999,
    maxOperationWallClockMs = 1, maxRaceGenerationWallClockMs = 99999999,
    maxSpawnAttemptsPerFrame = 99, maxHeavyReloadsPerFrame = 99,
  })
  equal(limits.maxConcurrentVehicleBuilds, 1)
  equal(limits.maxOwnedTemporaryVehicles, 1)
  equal(limits.maxRetriesPerTarget, 3)
  equal(limits.maxRetriesPerRaceSlot, 3)
  equal(limits.maxStaleCallbacksPerOperation, 256)
  equal(limits.maxOperationWallClockMs, 10000)
  equal(limits.maxRaceGenerationWallClockMs, 360000)
  equal(limits.maxSpawnAttemptsPerFrame, 2)
  equal(limits.maxHeavyReloadsPerFrame, 2)
  equal(stabilityLimits.operationTimeoutMs(limits, "randomConfig", "chaos"), 30000)
  equal(stabilityLimits.operationTimeoutMs(limits, "scramble", "chaos"), 60000)
  equal(stabilityLimits.operationTimeoutMs(limits, "fullRandom", "chaos"), 120000)
  equal(stabilityLimits.operationTimeoutMs(limits, "fullRandom", "race"), 120000)

  local scheduler = cooperativeScheduler.create({limit = 4})
  truthy(cooperativeScheduler.enqueue(scheduler, "spawn", "slot:1", {slot = 1}))
  truthy(cooperativeScheduler.enqueue(scheduler, "spawn", "slot:2", {slot = 2}))
  local executed = {}
  local steps, pending = cooperativeScheduler.tick(scheduler, function(kind, payload)
    executed[#executed + 1] = {kind = kind, slot = payload.slot}
  end, {maxSteps = 1, budgetMs = 10, clock = function() return 0 end})
  equal(steps, 1); equal(pending, 1); equal(#executed, 1)
  equal(cooperativeScheduler.snapshot(scheduler).yieldedFrames, 1)
  steps, pending = cooperativeScheduler.tick(scheduler, function(kind, payload)
    executed[#executed + 1] = {kind = kind, slot = payload.slot}
  end, {maxSteps = 1, budgetMs = 10, clock = function() return 0 end})
  equal(steps, 1); equal(pending, 0); equal(#executed, 2)

  truthy(cooperativeScheduler.enqueue(scheduler, "parts", "parts:1", {step = 1}))
  steps, pending = cooperativeScheduler.tick(scheduler, function(_, payload)
    if payload.step == 1 then return {done = false, payload = {step = 2}} end
  end, {maxSteps = 1, budgetMs = 10, clock = function() return 0 end})
  equal(steps, 1); equal(pending, 1)
  equal(cooperativeScheduler.snapshot(scheduler).resumed, 1)
  steps, pending = cooperativeScheduler.tick(scheduler, function(_, payload)
    equal(payload.step, 2)
  end, {maxSteps = 1, budgetMs = 10, clock = function() return 0 end})
  equal(steps, 1); equal(pending, 0)

  local watchdog = progressWatchdog.create(0, {warningAfter = 2, stalledAfter = 4})
  progressWatchdog.observeMetrics(watchdog, {
    ownedVehicleCount = 2, temporaryVehicleCount = 1, callbackCount = 7,
    frameBudgetOverruns = 3,
  })
  equal(progressWatchdog.evaluate(watchdog, 2.1, false), "SLOW_PROGRESS")
  equal(progressWatchdog.snapshot(watchdog, 2.1).status, "slow")
  equal(progressWatchdog.evaluate(watchdog, 4.1, false), "NO_PROGRESS")
  truthy(progressWatchdog.setStatus(watchdog, "aborting"))
  equal(progressWatchdog.snapshot(watchdog, 4.1).status, "aborting")
  truthy(progressWatchdog.setStatus(watchdog, "cleaning"))
  truthy(progressWatchdog.setStatus(watchdog, "terminal"))
  local report = progressWatchdog.snapshot(watchdog, 4.1)
  equal(report.status, "terminal")
  equal(report.ownedVehicleCount, 2)
  equal(report.temporaryVehicleCount, 1)
  equal(report.callbackCount, 7)
  equal(report.frameBudgetOverruns, 3)
end

tests.v073_callback_tokens_are_phase_vehicle_and_consumption_bound = function()
  local state = domainOperations.create()
  local context = assert(domainOperations.begin(state, {
    domain = "chaos", operationId = "v073-callback", action = "fullRandom",
    sourceVehicleId = 1, worldVehicleIdsBefore = {1},
  }))
  local oldPhase = domainOperations.callbackToken(context, "spawn", {expectedVehicleId = 2})
  truthy(domainOperations.setPhase(context, "binding", "active"))
  local oldAccepted, oldReason = domainOperations.registerCandidate(state, oldPhase, 2, {created = true})
  equal(oldAccepted, false); equal(oldReason, "callback_phase_mismatch")
  equal(domainOperations.ownership(state, 2), nil)

  local token = domainOperations.callbackToken(context, "spawn", {expectedVehicleId = 2})
  local wrong, wrongReason = domainOperations.registerCandidate(state, token, 3, {created = true})
  equal(wrong, false); equal(wrongReason, "callback_vehicle_mismatch")
  truthy(domainOperations.registerCandidate(state, token, 2, {created = true}))
  local duplicate, duplicateReason = domainOperations.registerCandidate(state, token, 2, {created = true})
  equal(duplicate, false); equal(duplicateReason, "callback_already_consumed")
  equal(context.staleCallbackSideEffects, 0)
  truthy(#state.callbackDiagnostics >= 3)
  truthy(#state.callbackDiagnostics <= 32)
end

tests.v073_full_random_cardinality_and_scramble_identity_are_absolute = function()
  local state = domainOperations.create()
  local full = assert(domainOperations.begin(state, {
    domain = "chaos", operationId = "v073-full", action = "fullRandom",
    sourceVehicleId = 1, worldVehicleIdsBefore = {1},
  }))
  local first = domainOperations.callbackToken(full, "spawn", {expectedVehicleId = 2})
  truthy(domainOperations.registerCandidate(state, first, 2, {created = true}))
  local blocked, blockedReason = domainOperations.canCreateTemporary(state, full, nil)
  equal(blocked, false); equal(blockedReason, "owned_temporary_cardinality_violation")
  local second = domainOperations.callbackToken(full, "spawn_retry", {expectedVehicleId = 3})
  local added, addReason = domainOperations.registerCandidate(state, second, 3, {created = true})
  equal(added, false); equal(addReason, "owned_temporary_cardinality_violation")
  equal(full.peakOwnedTemporaryCount, 1)
  truthy(domainOperations.terminal(state, full, "failed", {worldVehicleIdsAfter = {1}}))

  local scramble = assert(domainOperations.begin(state, {
    domain = "chaos", operationId = "v073-scramble", action = "scramble",
    sourceVehicleId = 1, worldVehicleIdsBefore = {1},
  }))
  local stale, staleReason = domainOperations.registerCandidate(state, first, 3, {created = true})
  equal(stale, false); equal(staleReason, "ignored_stale_callback")
  local same = domainOperations.callbackToken(scramble, "reload", {expectedVehicleId = 1})
  truthy(domainOperations.registerCandidate(state, same, 1, {created = false}))
  truthy(domainOperations.acceptVehicle(state, scramble, 1, "player_result", 1))
  local changed = domainOperations.callbackToken(scramble, "reload", {expectedVehicleId = 9})
  local changedOk, changedReason = domainOperations.registerCandidate(state, changed, 9, {created = true})
  equal(changedOk, false); equal(changedReason, "scramble_identity_changed")
  equal(#scramble.ownedTemporaryIds, 0)
  equal(scramble.acceptedConcreteId, 1)
end

tests.v074_replacement_cardinality_uses_expected_sets_and_preserves_external_ids = function()
  local state = domainOperations.create()
  local replacement = assert(domainOperations.begin(state, {
    domain = "chaos", operationId = "v074-random-car", action = "randomConfig",
    sourceVehicleId = 17, worldVehicleIdsBefore = {17, 99},
  }))
  truthy(domainOperations.expectRemoval(replacement, 17))
  truthy(domainOperations.expectAddition(replacement, 23))
  local token = domainOperations.callbackToken(replacement, "spawn", {expectedVehicleId = 23})
  truthy(domainOperations.registerCandidate(state, token, 23, {created = true}))
  truthy(domainOperations.acceptVehicle(state, replacement, 23, "player_result", 23))
  local valid, report = domainOperations.classifyWorldDelta(replacement, {23})
  truthy(valid)
  equal(report.expectedRemovedIds[1], 17)
  equal(report.expectedAddedIds[1], 23)
  equal(report.acceptedIds[1], 23)
  equal(report.unexpectedRemovedIds[1], 99)
  equal(#report.unexpectedAddedIds, 0)
  equal(#replacement.ownedTemporaryIds, 0)
  equal(domainOperations.ownership(state, 23).accepted, true)

  valid, report = domainOperations.classifyWorldDelta(replacement, {23, 77})
  truthy(valid)
  equal(report.unexpectedRemovedIds[1], 99)
  equal(report.unexpectedAddedIds[1], 77)
  equal(domainOperations.ownership(state, 77), nil)
end

tests.v074_scramble_cardinality_is_owned_identity_not_global_delta = function()
  local state = domainOperations.create()
  local scramble = assert(domainOperations.begin(state, {
    domain = "chaos", operationId = "v074-scramble", action = "scramble",
    sourceVehicleId = 17, worldVehicleIdsBefore = {17, 99},
  }))
  local token = domainOperations.callbackToken(scramble, "reload", {expectedVehicleId = 17})
  truthy(domainOperations.registerCandidate(state, token, 17, {created = false}))
  truthy(domainOperations.acceptVehicle(state, scramble, 17, "player_result", 17))
  local valid, report = domainOperations.classifyWorldDelta(scramble, {17, 77})
  truthy(valid)
  equal(report.scrambleIdentityValid, true)
  equal(#report.expectedRemovedIds, 0)
  equal(#report.expectedAddedIds, 0)
  equal(#scramble.ownedTemporaryIds, 0)
  equal(report.unexpectedRemovedIds[1], 99)
  equal(report.unexpectedAddedIds[1], 77)
end

tests.v073_callback_sequence_fault_injection_is_side_effect_free = function()
  for iteration = 1, 64 do
    local state = domainOperations.create()
    local context = assert(domainOperations.begin(state, {
      domain = "chaos", operationId = "fault-" .. tostring(iteration),
      action = "randomConfig", sourceVehicleId = 1,
    }))
    local expectedId = 1000 + iteration
    local token = domainOperations.callbackToken(context, "spawn", {expectedVehicleId = expectedId})
    local wrongId = expectedId + 10000
    local wrong, wrongReason = domainOperations.registerCandidate(state, token, wrongId, {created = true})
    equal(wrong, false); equal(wrongReason, "callback_vehicle_mismatch")
    truthy(domainOperations.registerCandidate(state, token, expectedId, {created = true}))
    truthy(domainOperations.acceptVehicle(state, context, expectedId, "player_result", expectedId))
    truthy(domainOperations.terminal(state, context, iteration % 2 == 0 and "completed" or "cancelled"))
    local late, lateReason = domainOperations.registerCandidate(state, token, wrongId, {created = true})
    equal(late, false); equal(lateReason, "ignored_stale_callback")
    equal(domainOperations.ownership(state, wrongId), nil)
    equal(context.staleCallbackSideEffects, 0)
  end
end

tests.v076_ownership_properties_hold_across_adversarial_callback_sequences = function()
  for iteration = 1, 64 do
    local sourceId = 100 + iteration
    local candidateId = 1000 + iteration
    local externalId = 10000 + iteration
    local newcomerId = 20000 + iteration

    -- Unrelated world additions are diagnostic only and never become owned.
    local worldState = domainOperations.create()
    local replacement = assert(domainOperations.begin(worldState, {
      domain = "chaos", operationId = "property-world-" .. tostring(iteration),
      action = "randomConfig", sourceVehicleId = sourceId,
      worldVehicleIdsBefore = {sourceId, externalId},
    }))
    truthy(domainOperations.expectRemoval(replacement, sourceId))
    truthy(domainOperations.expectAddition(replacement, candidateId))
    local worldToken = domainOperations.callbackToken(replacement, "spawn", {expectedVehicleId = candidateId})
    truthy(domainOperations.registerCandidate(worldState, worldToken, candidateId, {created = true}))
    truthy(domainOperations.acceptVehicle(worldState, replacement, candidateId, "player_result", candidateId))
    local valid, report = domainOperations.classifyWorldDelta(
      replacement, {candidateId, externalId, newcomerId})
    truthy(valid)
    equal(report.unexpectedAddedIds[1], newcomerId)
    equal(domainOperations.ownership(worldState, newcomerId), nil)

    -- Phase reordering and duplicate delivery cannot create a second effect.
    local callbackState = domainOperations.create()
    local callbackContext = assert(domainOperations.begin(callbackState, {
      domain = "chaos", operationId = "property-callback-" .. tostring(iteration),
      action = "fullRandom", sourceVehicleId = sourceId,
    }))
    local outOfOrder = domainOperations.callbackToken(
      callbackContext, "spawn", {expectedVehicleId = candidateId})
    truthy(domainOperations.setPhase(callbackContext, "binding", "active"))
    local reordered, reorderedReason = domainOperations.registerCandidate(
      callbackState, outOfOrder, candidateId, {created = true})
    equal(reordered, false); equal(reorderedReason, "callback_phase_mismatch")
    equal(domainOperations.ownership(callbackState, candidateId), nil)
    local current = domainOperations.callbackToken(
      callbackContext, "spawn", {expectedVehicleId = candidateId})
    truthy(domainOperations.registerCandidate(callbackState, current, candidateId, {created = true}))
    local duplicate, duplicateReason = domainOperations.registerCandidate(
      callbackState, current, candidateId, {created = true})
    equal(duplicate, false); equal(duplicateReason, "callback_already_consumed")
    equal(#callbackContext.candidateVehicleIds, 1)

    -- A removed candidate releases temporary ownership and a recycled id starts clean.
    truthy(domainOperations.recordRemoval(callbackState, candidateId, "fixture_candidate_removed"))
    equal(#callbackContext.ownedTemporaryIds, 0)
    equal(domainOperations.ownership(callbackState, candidateId).removed, true)
    truthy(domainOperations.terminal(callbackState, callbackContext, "failed"))
    local recycled = assert(domainOperations.begin(callbackState, {
      domain = "chaos", operationId = "property-recycled-" .. tostring(iteration),
      action = "randomConfig", sourceVehicleId = sourceId,
    }))
    local recycledToken = domainOperations.callbackToken(
      recycled, "spawn", {expectedVehicleId = candidateId})
    truthy(domainOperations.registerCandidate(callbackState, recycledToken, candidateId, {created = true}))
    local recycledOwner = domainOperations.ownership(callbackState, candidateId)
    equal(recycledOwner.operationId, recycled.operationId)
    equal(recycledOwner.generation, recycled.generation)
    equal(recycledOwner.removed, nil)

    -- Cancellation during reload invalidates the callback before any ownership change.
    local cancelState = domainOperations.create()
    local cancelled = assert(domainOperations.begin(cancelState, {
      domain = "chaos", operationId = "property-cancel-" .. tostring(iteration),
      action = "scramble", sourceVehicleId = sourceId,
    }))
    truthy(domainOperations.setPhase(cancelled, "reload", "active"))
    local reloadToken = domainOperations.callbackToken(
      cancelled, "reload", {expectedVehicleId = sourceId})
    truthy(domainOperations.terminal(cancelState, cancelled, "cancelled"))
    local afterCancel, cancelReason = domainOperations.registerCandidate(
      cancelState, reloadToken, sourceId, {created = false})
    equal(afterCancel, false); equal(cancelReason, "ignored_stale_callback")
    equal(domainOperations.ownership(cancelState, sourceId), nil)

    -- A new operation supersedes the old generation before its callback arrives.
    local supersedeState = domainOperations.create()
    local old = assert(domainOperations.begin(supersedeState, {
      domain = "chaos", operationId = "property-old-" .. tostring(iteration),
      action = "randomConfig", sourceVehicleId = sourceId,
    }))
    local lateToken = domainOperations.callbackToken(old, "spawn", {expectedVehicleId = candidateId})
    local newest, superseded = domainOperations.begin(supersedeState, {
      domain = "chaos", operationId = "property-new-" .. tostring(iteration),
      action = "randomConfig", sourceVehicleId = sourceId,
    })
    truthy(newest); equal(superseded.terminalState, "superseded")
    local late, lateReason = domainOperations.registerCandidate(
      supersedeState, lateToken, candidateId, {created = true})
    equal(late, false); equal(lateReason, "ignored_stale_callback")
    equal(domainOperations.ownership(supersedeState, candidateId), nil)
    equal(newest.staleCallbackSideEffects, 0)
  end
end

tests.v067_ternary_safety_decisions_are_evidence_based = function()
  local unknownGraph = validator.buildGraph({slots = {}}, {type = "Car"}, {})
  local unknown = validator.validateGraph(unknownGraph, unknownGraph, true)
  equal(unknown.decision, "UNKNOWN_OR_PENDING"); equal(unknown.valid, nil)
  local unsafeGraph = validator.buildGraph({slots = {{
    path = "main", id = "main", currentPart = "", required = true, coreSlot = true,
    candidates = {}, allowTypes = {}, depth = 0,
  }}}, {type = "Car"}, {})
  local unsafe = validator.validateGraph(unsafeGraph, unsafeGraph, true)
  equal(unsafe.decision, "INVALID_CONFIRMED"); equal(unsafe.valid, false)
  local unavailable = engineFluidGuard.assess({available = false}, "drivable_combustion")
  equal(unavailable.decision, "UNKNOWN_OR_PENDING"); equal(unavailable.valid, nil)
  local missingRuntime = engineFluidGuard.assess({available = true, engines = {}}, "drivable_combustion")
  equal(missingRuntime.decision, "UNKNOWN_OR_PENDING"); equal(missingRuntime.valid, nil)
  local zeroOil = engineFluidGuard.assess({available = true, engines = {{
    name = "engine", oilMass = 0, minimumSafeOilMass = 1,
  }}}, "drivable_combustion")
  equal(zeroOil.decision, "INVALID_CONFIRMED"); equal(zeroOil.valid, false)
  local healthy = engineFluidGuard.assess({available = true, engines = {{
    name = "engine", oilMass = 4, minimumSafeOilMass = 1,
  }}}, "drivable_combustion")
  equal(healthy.decision, "VALID"); truthy(healthy.valid)
  local fuelUnknown = energyStorageGuard.analyze({energyStorages = {{
    name = "tank", type = "fuelTank", fuelCapacity = 50,
  }}}, 0.1)
  equal(fuelUnknown.decision, "UNKNOWN_OR_PENDING")
end

tests.v073_safety_gate_requires_current_stable_evidence_and_is_bounded = function()
  local slot = {
    path = "main", id = "main", currentPart = "", required = true, coreSlot = true,
    candidates = {}, allowTypes = {}, depth = 0,
  }
  local staleGraph = validator.buildGraph({slots = {slot}}, {type = "Car"}, {evidence = {
    coherent = true, expectedVehicleId = 7, vehicleId = 8,
    operationCurrent = true, phaseCurrent = true, slotCurrent = true, stableSamples = 2,
  }})
  local stale = validator.validateGraph(staleGraph, staleGraph, true)
  equal(stale.decision, "UNKNOWN_OR_PENDING")
  equal(stale.valid, nil)
  truthy(#(stale.pendingFailures or {}) > 0)

  local confirmedGraph = validator.buildGraph({slots = {slot}}, {type = "Car"}, {evidence = {
    coherent = true, expectedVehicleId = 7, vehicleId = 7,
    operationCurrent = true, phaseCurrent = true, slotCurrent = true, stableSamples = 2,
  }})
  local confirmed = validator.validateGraph(confirmedGraph, confirmedGraph, true)
  equal(confirmed.decision, "INVALID_CONFIRMED")

  local gate = safetyGate.create({maxAttempts = 3, retryWindow = 1.5, retryDelay = 0.1})
  local action, details = safetyGate.observe(gate, stale, 0, false)
  equal(action, "retry"); equal(details.attempt, 1)
  action, details = safetyGate.observe(gate, stale, 0.1, false)
  equal(action, "retry"); equal(details.attempt, 2)
  action = safetyGate.observe(gate, stale, 0.2, false)
  equal(action, "unconfirmed"); equal(safetyGate.snapshot(gate).attempts, 3)

  safetyGate.reset(gate)
  action = safetyGate.observe(gate, confirmed, 0.3, false)
  equal(action, "invalid_confirmed")
  safetyGate.reset(gate)
  action = safetyGate.observe(gate, stale, 0.4, true)
  equal(action, "retry")
  action = safetyGate.observe(gate, stale, 0.5, true)
  equal(action, "retry")
  action = safetyGate.observe(gate, stale, 0.6, true)
  equal(action, "accept_partial")
end

tests.v074_safety_v2_separates_integrity_drivability_policy_and_fluids = function()
  local functionalFailure = {
    decision = "INVALID_CONFIRMED", valid = false, status = "unsafe",
    classification = "drivable_combustion",
    failures = {{reason = "required_role_missing:wheel"}}, warnings = {}, missingParts = {},
  }
  local converged = {
    objectExists = true, ownershipCurrent = true, bindConverged = true, treeConverged = true,
  }
  local maximum = safetyModel.layer(functionalFailure, {
    chaos = 100, allowMissingParts = true, protectCriticalParts = false,
  }, converged)
  equal(maximum.runtimeIntegrity, "HEALTHY")
  equal(maximum.drivability, "UNDRIVABLE")
  equal(maximum.chaosAcceptance, "ACCEPT_WITH_WARNING")
  equal(maximum.decision, "VALID")
  truthy(maximum.valid)

  local strict = safetyModel.layer(functionalFailure, {
    chaos = 20, allowMissingParts = false, allowPartialResult = false, protectCriticalParts = true,
  }, converged)
  equal(strict.runtimeIntegrity, "HEALTHY")
  equal(strict.drivability, "UNDRIVABLE")
  equal(strict.chaosAcceptance, "REJECT_BY_POLICY")
  equal(strict.decision, "VALID")
  equal(strict.destructiveRollbackAuthorized, false)
  local gate = safetyGate.create()
  equal(safetyGate.observe(gate, strict, 0, false), "policy_rejected")

  local missingObject = safetyModel.layer(functionalFailure, {chaos = 100}, {
    objectExists = false, ownershipCurrent = true, bindConverged = true, treeConverged = true,
  })
  equal(missingObject.runtimeIntegrity, "INVALID_CONFIRMED")
  equal(missingObject.decision, "INVALID_CONFIRMED")

  local transient = safetyModel.layer({
    decision = "UNKNOWN_OR_PENDING", valid = nil, status = "pending", classification = "unknown",
  }, {chaos = 100}, {
    objectExists = true, ownershipCurrent = true, bindConverged = false, treeConverged = false,
  })
  equal(transient.runtimeIntegrity, "UNKNOWN_OR_PENDING")
  equal(transient.drivability, "UNKNOWN")
  equal(transient.decision, "UNKNOWN_OR_PENDING")

  equal(engineFluidGuard.assess(nil, "drivable_combustion").fluidState, "UNKNOWN")
  equal(engineFluidGuard.assess({available = false}, "drivable_combustion").fluidState, "UNKNOWN")
  equal(engineFluidGuard.assess({available = true, engines = {}}, "drivable_combustion").fluidState, "UNKNOWN")
  equal(engineFluidGuard.assess({available = true, engines = {{oilMass = 0}}}, "drivable_combustion").fluidState,
    "UNSAFE_CONFIRMED")
  equal(engineFluidGuard.assess({available = true, engines = {{oilMass = 4}}}, "drivable_combustion").fluidState,
    "FLUID_OK")
  equal(engineFluidGuard.assess(nil, "prop").fluidState, "NOT_APPLICABLE")
end

tests.v075_phase_watchdog_tracks_semantic_progress_and_engine_waits = function()
  local state = progressWatchdog.create(0, {warningAfter = 1, stalledAfter = 2})
  truthy(progressWatchdog.setPhase(state, "waiting_parts_reload", 0))
  equal(progressWatchdog.evaluate(state, 21, {waitingForEngineEvent = true}),
    "WAITING_FOR_CONFIRMED_ENGINE_EVENT")
  local progressAt = state.lastSemanticProgressAt
  local accepted, class = progressWatchdog.note(state, "callback", "callback_received", 22)
  equal(accepted, false)
  equal(class, "callback_noise")
  equal(state.lastSemanticProgressAt, progressAt)

  truthy(progressWatchdog.setPhase(state, "applying_parts", 22))
  equal(progressWatchdog.evaluate(state, 38, {engineActive = true}),
    "LONG_RUNNING_BUT_ENGINE_ACTIVE")
  truthy(progressWatchdog.setPhase(state, "planning_parts", 38))
  equal(progressWatchdog.evaluate(state, 74, {}), "NO_PROGRESS")
  progressWatchdog.setDeadlines(state, 75, 90)
  equal(progressWatchdog.evaluate(state, 75, {}), "PHASE_DEADLINE")
  truthy(progressWatchdog.setStatus(state, "terminal"))
  equal(progressWatchdog.evaluate(state, 1000, {}), "PHASE_DEADLINE")

  local global = progressWatchdog.create(0, {operationDeadline = 5})
  equal(progressWatchdog.evaluate(global, 5, {}), "OPERATION_DEADLINE")
  local progressing = progressWatchdog.create(0, {warningAfter = 2, stalledAfter = 4})
  truthy(progressWatchdog.note(progressing, "reload", "generation_1", 3))
  equal(progressWatchdog.evaluate(progressing, 5, {}), "SLOW_PROGRESS")
  truthy(progressWatchdog.note(progressing, "reload", "generation_2", 5))
  equal(progressWatchdog.evaluate(progressing, 7, {}), "SLOW_PROGRESS")
end

tests.v076_outcome_axes_separate_application_verification_and_failure = function()
  local cases = {
    {true, "fluid_unknown", {telemetrySupported = false}, "completed",
      "COMPLETED_WITH_WARNING", "APPLIED", "UNSUPPORTED_TELEMETRY", nil},
    {true, "ok", {skippedCount = 2}, "completed",
      "COMPLETED_WITH_SKIPS", "APPLIED", "CONFIRMED", nil},
    {true, "batch_incomplete", {partialApplied = true, appliedIncomplete = true}, "partial",
      "PARTIAL_APPLIED", "PARTIALLY_APPLIED", "CONFIRMED", nil},
    {false, "phase_deadline", {}, "failed",
      "FAILED_TIMEOUT", "NOT_APPLIED", "CONFIRMED", "TIMEOUT"},
    {false, "watchdog_no_progress", {}, "failed",
      "FAILED_STALLED", "NOT_APPLIED", "CONFIRMED", "STALLED"},
    {false, "runtime_integrity_failed", {}, "failed",
      "FAILED_RUNTIME_INTEGRITY", "NOT_APPLIED", "CONFIRMED", "RUNTIME_INTEGRITY"},
    {false, "vehicle_spawn_failed", {}, "failed",
      "FAILED_SPAWN", "NOT_APPLIED", "CONFIRMED", "SPAWN"},
    {false, "target_identity_unbound", {}, "failed",
      "FAILED_BIND", "NOT_APPLIED", "CONFIRMED", "BIND"},
    {false, "parts_reload_failed", {}, "failed",
      "FAILED_RELOAD", "NOT_APPLIED", "CONFIRMED", "RELOAD"},
    {false, "lineup_storage_write", {}, "failed",
      "FAILED_PERSISTENCE", "NOT_APPLIED", "CONFIRMED", "PERSISTENCE"},
    {false, "rollback_failed_candidate", {rollback = "completed"}, "failed",
      "FAILED_ROLLED_BACK", "ROLLED_BACK", "CONFIRMED", "ROLLED_BACK"},
  }
  for _, fixture in ipairs(cases) do
    local axes = operationOutcome.axes(fixture[1], fixture[2], fixture[3], fixture[4])
    equal(axes.terminalOutcome, fixture[5])
    equal(axes.appliedState, fixture[6])
    equal(axes.verificationConfidence, fixture[7])
    equal(axes.failureKind, fixture[8])
  end
end

tests.v076_phase_watchdog_accepts_unique_evidence_but_not_callback_churn = function()
  local firstLoad = progressWatchdog.create(0, {
    warningAfter = 1, stalledAfter = 2, phaseDeadline = 45, operationDeadline = 90,
  })
  truthy(progressWatchdog.setPhase(firstLoad, "issuing_spawn", 0))
  equal(progressWatchdog.evaluate(firstLoad, 44, {waitingForEngineEvent = true}),
    "WAITING_FOR_CONFIRMED_ENGINE_EVENT")
  equal(progressWatchdog.evaluate(firstLoad, 45, {waitingForEngineEvent = true}),
    "PHASE_DEADLINE")

  local readback = progressWatchdog.create(0, {warningAfter = 1, stalledAfter = 4})
  truthy(progressWatchdog.note(readback, "target", "vehicle:101", 3))
  equal(readback.lastTargetEvidenceAt, 3)
  truthy(progressWatchdog.note(readback, "tree", "revision:7", 6))
  equal(readback.lastTreeChangeAt, 6)
  truthy(progressWatchdog.note(readback, "readback", "generation:1", 9))
  local progressAt = readback.lastSemanticProgressAt
  local duplicate, duplicateClass = progressWatchdog.note(readback, "readback", "generation:1", 10)
  equal(duplicate, false)
  equal(duplicateClass, "incidental_activity")
  for index = 1, 20 do
    local accepted = progressWatchdog.note(readback, "callback", "stale_callback_" .. tostring(index), 10 + index)
    equal(accepted, false)
  end
  equal(readback.lastSemanticProgressAt, progressAt)
  truthy(progressWatchdog.setPhase(readback, "planning_parts", 30))
  equal(progressWatchdog.evaluate(readback, 66, {}), "NO_PROGRESS")

  for _, phase in ipairs({
    "isolating_failed_candidate", "rolling_back_batch", "retrying_candidate",
    "rescanning_tree", "validating_engine_fluids", "recovering_previous",
    "recovering_last_completed_good", "recovering_fallback", "cancelling",
  }) do
    truthy(progressWatchdog.PHASE_PROFILES[phase], "missing watchdog profile " .. phase)
  end
end

-- Live 0.41 finding: every result with an air-cooled engine (MidTruck petrol, Autobello,
-- Autobuggy) was thrown away because its coolant mass reads 0.
tests.v080_air_cooled_engine_is_not_unsafe = function()
  local guard = require("ge/extensions/soturineChaosRandomizer/engineFluidGuard")
  local function assess(engine)
    engine.name = "mainEngine"
    return guard.assess({available = true, vehicleId = 7, engines = {engine}}, "drivable_combustion")
  end
  local airCooled = assess({oilMass = 3.48, minimumSafeOilMass = 2.61, maximumSafeOilMass = 4.35, coolantMass = 0, coolantExposed = true})
  equal(airCooled.decision, guard.DECISIONS.VALID)
  local notStarted = assess({oilMass = 0, minimumSafeOilMass = 0, maximumSafeOilMass = 0, coolantMass = 0, coolantExposed = true})
  equal(notStarted.decision, guard.DECISIONS.UNKNOWN_OR_PENDING)
  local empty = assess({oilMass = 0, minimumSafeOilMass = 2.61, maximumSafeOilMass = 4.35})
  equal(empty.decision, guard.DECISIONS.INVALID_CONFIRMED)
end

return tests
