local S = require("tests/lua/support")
local driveAppliedStatesWithoutCallbacks = S.driveAppliedStatesWithoutCallbacks
local equal = S.equal
local near = S.near
local operationOutcome = S.operationOutcome
local operationState = S.operationState
local pipelineHarness = S.pipelineHarness
local truthy = S.truthy
local util = S.util

local tests = {}

tests.expected_replace_switch_is_accepted = function()
  local harness = pipelineHarness.new({vehicleId = 1, returnedVehicleId = 2})
  truthy(harness.main.fullRandom({chaos = 100, manualSeed = "replace"}))
  harness.main.onVehicleSwitched(1, 2, 0)
  local state = harness.main.requestState()
  truthy(state.busy)
  equal(state.operationState, "waitingForVehicle")
end

tests.unrelated_switch_during_spawn_cancels = function()
  local harness = pipelineHarness.new({vehicleId = 1, returnedVehicleId = 2})
  truthy(harness.main.randomConfig({manualSeed = "replace"}))
  harness.main.onVehicleSwitched(1, 99, 0)
  harness.vehicleId = 99
  harness.now = harness.now + 0.06
  harness.main.onUpdate()
  local state = harness.main.requestState()
  equal(state.busy, false)
  equal(state.lastResult.code, "vehicle_switched")
end

tests.manual_switch_does_not_retarget_spawn = function()
  local harness = pipelineHarness.new({vehicleId = 1, returnedVehicleId = 2})
  truthy(harness.main.randomConfig({manualSeed = "replace"}))
  harness.main.onVehicleSwitched(1, 99, 0)
  harness.vehicleId = 99
  harness.main.onVehicleSpawned(99)
  harness.now = harness.now + 0.06
  harness.main.onUpdate()
  local state = harness.main.requestState()
  equal(state.lastResult.code, "vehicle_switched")
end

tests.manual_switch_does_not_retarget_rollback = function()
  local harness = pipelineHarness.new({paintFailure = true, vehicleId = 1, returnedVehicleId = 2})
  truthy(pipelineHarness.driveSuccess(harness, "fullRandom", {manualSeed = "rollback"}))
  truthy(harness.pendingReplacement and harness.pendingReplacement.restoring)
  local beforeSwitch = harness.main.requestState()
  truthy(beforeSwitch.transaction.recoveryOnly)
  equal(beforeSwitch.targetMetrics.returnedVehicleId, 2)
  harness.main.onVehicleSwitched(2, 77, 0)
  harness.vehicleId = 77
  harness.modelKey = "fixture_unrelated"
  harness.configPath = "/vehicles/fixture_unrelated/manual.pc"
  pipelineHarness.advance(harness, 0.1, nil, 1)
  local afterSwitch = harness.main.requestState()
  truthy(afterSwitch.lastResult, "rollback switch remained busy: "
    .. tostring(afterSwitch.lifecyclePhase) .. "/"
    .. tostring(afterSwitch.targetMetrics and afterSwitch.targetMetrics.lastReason))
  equal(afterSwitch.lastResult.code, "vehicle_switched")
end

tests.undo_wait_rejects_unrelated_vehicle = function()
  local harness = pipelineHarness.new()
  truthy(pipelineHarness.driveSuccess(harness, "scramble"))
  truthy(harness.main.undo(), harness.main.requestState().lastResult.message)
  harness.main.onVehicleSwitched(1, 88, 0)
  harness.vehicleId = 88
  harness.modelKey = "fixture_unrelated"
  harness.now = harness.now + 0.06
  harness.main.onUpdate()
  equal(harness.main.requestState().lastResult.code, "vehicle_switched")
end

tests.spawn_event_for_other_vehicle_is_ignored = function()
  local harness = pipelineHarness.new({vehicleId = 1, returnedVehicleId = 2})
  truthy(harness.main.randomConfig({manualSeed = "spawn"}))
  harness.vehicleId = 99
  harness.main.onVehicleSpawned(99)
  truthy(harness.main.requestState().busy)
end

tests.replace_without_returned_id_uses_player_discovery = function()
  local harness = pipelineHarness.new({ambiguousReplace = true})
  truthy(harness.main.randomConfig({manualSeed = "missing-return-id"}))
  equal(harness.pendingReplacement, nil)
  harness.vehicleId = 44
  harness.modelKey = "fixture_new"
  harness.configPath = "/vehicles/fixture_new/base_version.pc"
  pipelineHarness.advance(harness, 0.06, nil, 6)
  local state = harness.main.requestState()
  truthy(not state.busy)
  equal(state.lastResult.code, "random_config_loaded")
end

tests.synchronous_expected_switch_is_correlated = function()
  local harness = pipelineHarness.new({vehicleId = 1, returnedVehicleId = 2, synchronousSwitchId = 2})
  truthy(harness.main.randomConfig({manualSeed = "synchronous-expected"}))
  truthy(harness.main.requestState().busy)
  pipelineHarness.confirmReplacement(harness)
  equal(harness.main.requestState().lastResult.code, "random_config_loaded")
end

tests.synchronous_unrelated_switch_never_starts_rollback = function()
  local harness = pipelineHarness.new({vehicleId = 1, returnedVehicleId = 2, synchronousSwitchId = 99})
  truthy(harness.main.randomConfig({manualSeed = "synchronous-unrelated"}))
  truthy(harness.pendingReplacement and not harness.pendingReplacement.restoring)
  pipelineHarness.confirmReplacement(harness)
  equal(harness.main.requestState().lastResult.code, "random_config_loaded")
end

tests.rollback_never_targets_unrelated_vehicle = function()
  local harness = pipelineHarness.new({vehicleId = 1, returnedVehicleId = 2, paintFailure = true})
  truthy(pipelineHarness.driveSuccess(harness, "fullRandom", {manualSeed = "rollback-id"}))
  truthy(harness.pendingReplacement and harness.pendingReplacement.restoring)
  equal(harness.pendingReplacement.vehicleId, 2)
end

tests.paint_confirmation_does_not_use_spawn_event = function()
  local harness = pipelineHarness.new({deferredPaint = true})
  truthy(harness.main.scramble({chaos = 100, manualSeed = "paint"}))
  pipelineHarness.confirmParts(harness)
  pipelineHarness.confirmTuning(harness)
  local before = harness.main.requestState()
  equal(before.waitReason, nil)
  harness.main.onVehicleSpawned(harness.vehicleId)
  truthy(harness.main.requestState().busy)
  harness.now = harness.now + 0.2
  harness.main.onUpdate()
  equal(harness.main.requestState().busy, false)
end

tests.trailer_full_random_can_complete_without_engine = function()
  local harness = pipelineHarness.new({modelType = "Trailer", tuningUnavailable = true, paintUnavailable = true})
  truthy(pipelineHarness.driveSuccess(harness, "fullRandom", {allowPartialResult = true}))
  local state = harness.main.requestState()
  equal(state.lastResult.success, true)
  truthy(#state.lastResult.details.warnings >= 2)
end

tests.prop_operation_reports_control_limit_honestly = function()
  local harness = pipelineHarness.new({modelType = "Prop", tuningUnavailable = true, paintUnavailable = true})
  truthy(pipelineHarness.driveSuccess(harness, "fullRandom", {allowPartialResult = true}))
  local result = harness.main.requestState().lastResult
  equal(result.details.safety.status, "not_applicable")
  truthy(result.message:find("prop control is not validated", 1, true) ~= nil)
  truthy(#result.details.warnings >= 1)
end

tests.full_random_is_one_operation = function()
  local harness = pipelineHarness.new()
  truthy(pipelineHarness.driveSuccess(harness, "fullRandom"))
  local state = harness.main.requestState()
  equal(state.lastResult.success, true)
  equal(#state.history, 1)
end

tests.full_random_does_not_finish_after_spawn = function()
  local harness = pipelineHarness.new()
  truthy(harness.main.fullRandom({chaos = 100, manualSeed = "full"}))
  pipelineHarness.confirmReplacement(harness)
  local state = harness.main.requestState()
  truthy(state.busy)
  truthy(harness.pendingParts ~= nil)
end

tests.full_random_runs_parts_tuning_and_paint = function()
  local harness = pipelineHarness.new()
  truthy(pipelineHarness.driveSuccess(harness, "fullRandom"))
  local seen = {}
  for _, call in ipairs(harness.calls) do seen[call] = true end
  truthy(seen.replace and seen.tuning and seen.paint,
    "pipeline calls replace=" .. tostring(seen.replace) .. " parts=" .. tostring(seen.parts)
      .. " tuning=" .. tostring(seen.tuning) .. " paint=" .. tostring(seen.paint))
end

tests.full_random_skips_unavailable_optional_stage_with_warning = function()
  local harness = pipelineHarness.new({tuningUnavailable = true, paintUnavailable = true})
  truthy(pipelineHarness.driveSuccess(harness, "fullRandom", {allowPartialResult = true}))
  local details = harness.main.requestState().lastResult.details
  truthy(#details.warnings >= 2)
  equal(details.status, "CompletedWithWarning")
  equal(details.terminalOutcome, "COMPLETED_WITH_SKIPS")
end

tests.v060_partial_result_setting_controls_rollback = function()
  local rollback = pipelineHarness.new({tuningUnavailable = true, paintUnavailable = true})
  truthy(pipelineHarness.driveSuccess(rollback, "fullRandom", {allowPartialResult = false}))
  local rejected = rollback.main.requestState().lastResult
  equal(rejected.success, true)
  equal(rejected.details.terminalOutcome, "COMPLETED_WITH_SKIPS")
  truthy(not (rollback.pendingReplacement and rollback.pendingReplacement.restoring))

  local kept = pipelineHarness.new({tuningUnavailable = true, paintUnavailable = true})
  truthy(pipelineHarness.driveSuccess(kept, "fullRandom", {allowPartialResult = true}))
  local accepted = kept.main.requestState().lastResult
  equal(accepted.success, true)
  equal(accepted.details.status, "CompletedWithWarning")
  equal(accepted.details.terminalOutcome, "COMPLETED_WITH_SKIPS")
end

tests.full_random_result_reports_base_version_and_final_changes = function()
  local harness = pipelineHarness.new()
  truthy(pipelineHarness.driveSuccess(harness, "fullRandom"))
  local details = harness.main.requestState().lastResult.details
  equal(details.baseConfiguration.key, "base_version")
  equal(details.baseConfiguration.sourceKind, "official")
  truthy(details.partsChanged >= 0)
  truthy(details.stageReasons.parts == "tree_converged" or details.partsChanged > 0)
  truthy(#details.tuningValues >= 1)
  truthy(details.paintLayers >= 1)
  truthy(type(details.safety) == "table")
end

tests.random_config_mocked_success_pipeline = function()
  local harness = pipelineHarness.new()
  truthy(pipelineHarness.driveSuccess(harness, "randomConfig"))
  equal(harness.main.requestState().lastResult.code, "random_config_loaded")
end

tests.scramble_mocked_success_pipeline = function()
  local harness = pipelineHarness.new()
  truthy(pipelineHarness.driveSuccess(harness, "scramble"))
  equal(harness.main.requestState().lastResult.success, true)
end

tests.spawn_failure_blacklists_config = function()
  local harness = pipelineHarness.new({replaceFailure = true})
  truthy(not harness.main.randomConfig({manualSeed = "spawn-failure"}))
  pipelineHarness.confirmReplacement(harness)
  local state = harness.main.requestState()
  equal(state.recovery.quarantinedConfigurations, 1)
  equal(state.busy, false)
end

tests.parts_failure_after_confirmed_spawn_does_not_blacklist_config = function()
  local harness = pipelineHarness.new({partsFailure = true})
  truthy(harness.main.fullRandom({chaos = 100, manualSeed = "parts-failure"}))
  pipelineHarness.confirmReplacement(harness)
  equal(harness.main.requestState().index.blacklists.config, 0)
end

tests.parts_timeout_attributes_current_batch = function()
  local harness = pipelineHarness.new()
  truthy(harness.main.fullRandom({chaos = 100, manualSeed = "parts-timeout"}))
  pipelineHarness.confirmReplacement(harness)
  harness.now = 30
  harness.main.onUpdate()
  local state = harness.main.requestState()
  equal(state.waitReason, "waitingForPartBatchRollback")
  truthy(state.busy)
end

tests.paint_failure_rolls_back = function()
  local harness = pipelineHarness.new({paintFailure = true})
  truthy(harness.main.scramble({chaos = 100, manualSeed = "paint-failure"}))
  pipelineHarness.confirmParts(harness)
  pipelineHarness.confirmTuning(harness)
  truthy(harness.pendingReplacement and harness.pendingReplacement.restoring)
  pipelineHarness.confirmReplacement(harness)
  equal(harness.main.requestState().lastResult.details.rollback, "completed")
end

tests.stress_runs_operations_sequentially = function()
  local harness = pipelineHarness.new()
  truthy(harness.main.runDeveloperStress({iterations = 2, mode = "randomConfig", seed = "stress"}))
  harness.main.onUpdate()
  truthy(harness.pendingReplacement ~= nil)
  pipelineHarness.confirmReplacement(harness)
  harness.main.onUpdate()
  truthy(harness.pendingReplacement ~= nil)
  pipelineHarness.confirmReplacement(harness)
  local state = harness.main.getDeveloperStressState()
  equal(state.active, false)
  equal(state.summary.attempts, 2)
end

tests.mod_change_cancels_pipeline = function()
  local harness = pipelineHarness.new()
  truthy(harness.main.fullRandom({manualSeed = "mod-change"}))
  harness.main.onModActivated({modname = "fixture"})
  local state = harness.main.requestState()
  equal(state.busy, false)
  equal(state.lastResult.code, "content_changed")
end

tests.map_change_cancels_pipeline = function()
  local harness = pipelineHarness.new()
  truthy(harness.main.fullRandom({manualSeed = "map-change"}))
  harness.main.onClientEndMission()
  local state = harness.main.requestState()
  equal(state.busy, false)
  equal(state.lastResult.code, "map_changed")
end

tests.index_cache_is_reused = function()
  local harness = pipelineHarness.new()
  truthy(pipelineHarness.driveSuccess(harness, "randomConfig"))
  truthy(pipelineHarness.driveSuccess(harness, "randomConfig"))
  local performance = harness.main.requestState().performance
  equal(performance.indexBuilds, 1)
  truthy(performance.indexCacheHits >= 1)
end

tests.partial_discovered_after_spawn_rolls_back_without_authorization = function()
  local harness = pipelineHarness.new()
  truthy(pipelineHarness.driveSuccess(harness, "fullRandom"))
  truthy(harness.main.saveVehicleDNA("Partial Authorization"))
  local id = harness.main.requestState().garage.entries[1].id
  harness.modelKey, harness.configPath = "fixture_old", "/vehicles/fixture_old/original.pc"
  harness.tuningMaximum = 0
  truthy(harness.main.restoreVehicleDNA(id, "compatible", false))
  pipelineHarness.confirmReplacement(harness)
  truthy(harness.pendingReplacement ~= nil, "target partial must start rollback; phase="
    .. tostring(harness.main.requestState().lifecyclePhase) .. " code="
    .. tostring(harness.main.requestState().lastResult and harness.main.requestState().lastResult.code))
  pipelineHarness.confirmReplacement(harness)
  local result = harness.main.requestState().lastResult
  equal(result.success, false)
  equal(result.code, "dna_partial_authorization_required")
  equal(result.details.rollback, "completed")
end

tests.replay_generation_freezes_saved_base_from_different_model = function()
  local harness = pipelineHarness.new()
  truthy(pipelineHarness.driveSuccess(harness, "fullRandom"))
  truthy(harness.main.saveVehicleDNA("Replay Frozen Base"))
  local id = harness.main.requestState().garage.entries[1].id
  harness.modelKey, harness.configPath = "fixture_old", "/vehicles/fixture_old/original.pc"
  truthy(harness.main.replayVehicleDNAGeneration(id))
  equal(harness.pendingReplacement.modelKey, "fixture_new")
  equal(harness.pendingReplacement.path, "/vehicles/fixture_new/base_version.pc")
  pipelineHarness.confirmReplacement(harness)
  while harness.pendingParts do pipelineHarness.confirmParts(harness) end
  if harness.pendingTuning then pipelineHarness.confirmTuning(harness) end
  local result = harness.main.requestState().lastResult
  truthy(result.code == "dna_replay_exact" or result.code == "dna_replay_close"
    or result.code == "dna_replay_partial")
  equal(result.details.baseSelectionFrozen, true)
end

tests.random_config_replay_loads_saved_config_without_reselection = function()
  local harness = pipelineHarness.new()
  truthy(pipelineHarness.driveSuccess(harness, "randomConfig"))
  truthy(harness.main.saveVehicleDNA("Random Config Replay"))
  local id = harness.main.requestState().garage.entries[1].id
  harness.modelKey, harness.configPath = "fixture_old", "/vehicles/fixture_old/original.pc"
  truthy(harness.main.replayVehicleDNAGeneration(id))
  equal(harness.pendingReplacement.path, "/vehicles/fixture_new/base_version.pc")
  pipelineHarness.confirmReplacement(harness)
  local result = harness.main.requestState().lastResult
  truthy(result.code == "dna_replay_exact" or result.code == "dna_replay_close")
  equal(result.details.baseSelectionFrozen, true)
end

tests.pure_seed_replay_remains_separate = function()
  local harness = pipelineHarness.new()
  truthy(pipelineHarness.driveSuccess(harness, "randomConfig"))
  truthy(harness.main.saveVehicleDNA("Pure Seed"))
  local id = harness.main.requestState().garage.entries[1].id
  harness.modelKey, harness.configPath = "fixture_old", "/vehicles/fixture_old/original.pc"
  truthy(harness.main.pureSeedReplayVehicleDNA(id))
  truthy(harness.pendingReplacement ~= nil)
  pipelineHarness.confirmReplacement(harness)
  equal(harness.main.requestState().lastResult.code, "random_config_loaded")
end

tests.v063_random_car_accepts_recreated_player_target_without_pause = function()
  local harness = pipelineHarness.new({vehicleId = 1, returnedVehicleId = 2})
  truthy(harness.main.randomConfig({manualSeed = "candidate-rebind", seedMode = "fixed"}))
  harness.pendingReplacement.vehicleId = 3
  pipelineHarness.applyPendingReplacement(harness, true)
  pipelineHarness.advance(harness, 0.06, 0.06, 12)
  local state = harness.main.requestState()
  truthy(not state.busy, "recreated target remained Busy at " .. tostring(state.lifecyclePhase))
  equal(state.lastResult.code, "random_config_loaded")
  equal(state.lastResult.details.model, "fixture_new")
end

tests.v064_public_random_car_completes_without_any_lifecycle_callback = function()
  local harness = pipelineHarness.new({vehicleId = 1, returnedVehicleId = 2})
  truthy(harness.main.randomConfig({manualSeed = "no-callback-random-car", seedMode = "fixed"}))
  pipelineHarness.applyPendingReplacement(harness, false)
  pipelineHarness.advance(harness, 0.06, 0.06, 16)
  local state = harness.main.requestState()
  truthy(not state.busy, "Random Car remained Busy at " .. tostring(state.lifecyclePhase))
  equal(state.lastResult.code, "random_config_loaded")
end

tests.v064_full_random_and_scramble_accept_readback_without_callbacks = function()
  for _, action in ipairs({"fullRandom", "scramble"}) do
    local harness = pipelineHarness.new()
    truthy(harness.main.runAction(action, {
      chaos = 100, allowMissingParts = false, protectCriticalParts = true,
      manualSeed = "no-callback-" .. action, seedMode = "fixed",
      includeAutomation = true, includeTrailers = true, includeProps = true,
    }))
    local state = driveAppliedStatesWithoutCallbacks(harness, 220)
    truthy(not state.busy, action .. " remained Busy at " .. tostring(state.lifecyclePhase))
    truthy(state.lastResult and state.lastResult.success, action .. " did not succeed")
    equal(state.lastResult.details.lifecycleAcceptance.pendingCallbacks, 0)
  end
end

tests.alpha2_no_active_vehicle_contract = function()
  local randomCar = pipelineHarness.new({noActive = true})
  truthy(randomCar.main.randomConfig({manualSeed = "empty-random-car"}))
  pipelineHarness.confirmReplacement(randomCar)
  equal(randomCar.main.requestState().lastResult.code, "random_config_loaded")
  local full = pipelineHarness.new({noActive = true})
  truthy(full.main.fullRandom({chaos = 100, manualSeed = "empty-full"}))
  pipelineHarness.confirmReplacement(full)
  if full.pendingParts then pipelineHarness.confirmParts(full) end
  if full.pendingTuning then pipelineHarness.confirmTuning(full) end
  truthy(not full.main.requestState().busy)
  local scramble = pipelineHarness.new({noActive = true})
  truthy(not scramble.main.scramble({manualSeed = "empty-scramble"}))
  equal(scramble.main.requestState().lastResult.code, "no_active_vehicle")
end

tests.v063_tuning_pipeline_reaches_fixed_point_after_multiple_waves = function()
  local boost = {min = 0, max = 1, default = 0.5, step = 0.1, category = "Engine"}
  local spring = {min = 0, max = 10, default = 5, step = 1, category = "Suspension"}
  local nitrous = {min = 0, max = 100, default = 50, step = 10, category = "Powertrain"}
  local harness = pipelineHarness.new({tuningWaves = {
    {variables = {boost = boost}},
    {variables = {boost = boost, spring = spring}, values = {spring = 5}},
    {variables = {boost = boost, spring = spring, nitrous = nitrous}, values = {nitrous = 50}},
    {variables = {boost = boost, spring = spring, nitrous = nitrous}},
  }})
  truthy(pipelineHarness.driveSuccess(harness, "scramble", {manualSeed = "tuning-waves"}))
  pipelineHarness.driveActive(harness, 256)
  local state = harness.main.requestState()
  truthy(not state.busy, "tuning waves remained Busy at " .. tostring(state.lifecyclePhase))
  equal(state.lastResult.code, "scramble_completed_with_warning")
  equal(state.lastResult.details.terminalOutcome, "COMPLETED_WITH_WARNING")
  local tuningWrites = 0
  for _, write in ipairs(harness.writes) do if write.kind == "tuning" then tuningWrites = tuningWrites + 1 end end
  equal(tuningWrites, 3)
  equal(state.lastResult.details.coverage.tuning.tuningDiscovered, 3)
  equal(state.lastResult.details.coverage.tuning.tuningNewlyDiscovered, 2)
end

tests.v063_tuning_discovery_cycle_stops_without_remaining_busy = function()
  local first = {boost = {min = 0, max = 1, default = 0.5, step = 0.1}}
  local second = {boost = {min = 0, max = 2, default = 0.5, step = 0.1}}
  local harness = pipelineHarness.new({tuningWaves = {
    {variables = first}, {variables = second}, {variables = first},
  }})
  truthy(pipelineHarness.driveSuccess(harness, "scramble", {manualSeed = "tuning-cycle"}))
  pipelineHarness.driveActive(harness, 256)
  local state = harness.main.requestState()
  truthy(not state.busy)
  equal(state.lastResult.details.stageReasons.tuning, "tuning_discovery_cycle_detected")
end

tests.v063_random_car_applies_fuel_floor_before_completion = function()
  local variables = {
    ['$fuel'] = {name = '$fuel', min = 0, max = 50, default = 50, unit = 'L', title = 'Fuel Volume'},
  }
  local harness = pipelineHarness.new({
    tuningWaves = {{variables = variables}},
    newTargetTuning = {['$fuel'] = 0},
    energyStorages = {{name = 'mainTank', type = 'fuelTank', energyType = 'diesel',
      fuelCapacity = 50, startingFuelCapacity = '$fuel'}},
  })
  harness.tuning['$fuel'] = 0
  truthy(harness.main.randomConfig({manualSeed = 'random-car-fuel'}))
  pipelineHarness.confirmReplacement(harness)
  pipelineHarness.driveActive(harness, 128)
  local state = harness.main.requestState()
  truthy(not state.busy)
  equal(state.lastResult.code, 'random_config_loaded')
  near(harness.tuning['$fuel'], 5)
  equal(state.lastResult.details.energyStorages.status, 'readback_confirmed')
end

tests.v064_uncertain_fuel_metadata_preserves_randomized_result = function()
  local harness = pipelineHarness.new({
    energyStorages = {{name = 'mysteryTank', type = 'fuelTank', energyType = 'gasoline',
      fuelCapacity = 60, startingFuelCapacity = '$modSpecificFuel'}},
  })
  truthy(harness.main.randomConfig({manualSeed = 'uncertain-fuel'}))
  pipelineHarness.confirmReplacement(harness)
  pipelineHarness.driveActive(harness, 128)
  local state = harness.main.requestState()
  truthy(not state.busy)
  equal(state.lastResult.success, true)
  equal(state.lastResult.code, 'random_config_loaded_with_warning')
  equal(state.lastResult.details.terminalOutcome, 'COMPLETED_WITH_WARNING')
  equal(state.lastResult.details.energyStorages.status, 'uncertain_warning')
  truthy(#state.lastResult.details.warnings > 0)
  equal(harness.modelKey, 'fixture_new')
end

tests.v064_unavailable_fuel_readback_is_warning_not_rollback = function()
  local harness = pipelineHarness.new({energyReadFailure = true})
  truthy(harness.main.randomConfig({manualSeed = 'fuel-read-unavailable'}))
  pipelineHarness.confirmReplacement(harness)
  pipelineHarness.driveActive(harness, 128)
  local state = harness.main.requestState()
  truthy(not state.busy)
  equal(state.lastResult.success, true)
  equal(state.lastResult.code, 'random_config_loaded_with_warning')
  equal(state.lastResult.details.terminalOutcome, 'COMPLETED_WITH_WARNING')
  equal(state.lastResult.details.energyStorages.status, 'unavailable_warning')
  equal(harness.modelKey, 'fixture_new')
end

tests.v060_actions_complete_without_pause_toggle = function()
  for _, action in ipairs({"randomConfig", "scramble", "fullRandom"}) do
    local harness = pipelineHarness.new()
    truthy(pipelineHarness.driveSuccess(harness, action, {
      manualSeed = "no-pause-toggle-" .. action,
    }))
    local state = harness.main.requestState()
    truthy(not state.busy, action .. " stayed busy")
    truthy(state.lastResult and state.lastResult.success, action .. " did not succeed")
    truthy(type(state.lifecyclePhase) == "string")
  end
end

tests.v060_initial_pause_wait_resume_contract = function()
  for _, action in ipairs({"randomConfig", "scramble", "fullRandom"}) do
    local harness = pipelineHarness.new({paused = true})
    truthy(harness.main.runAction(action, {
      chaos = 100, manualSeed = "initially-paused-" .. action,
      includeAutomation = true, includeTrailers = true, includeProps = true,
    }))
    if harness.pendingReplacement then pipelineHarness.applyPendingReplacement(harness, true) end
    pipelineHarness.advance(harness, 0.1, 0, 8)
    local pausedState = harness.main.requestState()
    truthy(pausedState.lastResult == nil or pausedState.lastResult.code ~= "vehicle_target_timeout")
    truthy(pausedState.clocks.paused)
    pipelineHarness.setPaused(harness, false)
    local finalState = pipelineHarness.driveActive(harness, 128)
    truthy(not finalState.busy, action .. " did not leave paused state")
    truthy(finalState.lastResult and finalState.lastResult.success, action .. " failed after resume")
  end
end

tests.v060_pause_mid_pipeline_and_frame_step_contract = function()
  local harness = pipelineHarness.new({deferredPaint = true})
  truthy(harness.main.fullRandom({chaos = 100, manualSeed = "pause-mid-pipeline"}))
  pipelineHarness.confirmReplacement(harness)
  truthy(harness.pendingParts)
  harness.tree = harness.pendingParts
  harness.pendingParts = nil
  pipelineHarness.setPaused(harness, true)
  harness.main.onVehicleSpawned(harness.vehicleId)
  local targetGeneration = harness.main.requestState().lifecycle.targetGeneration
  pipelineHarness.advance(harness, 0.1, 0, 10)
  local pausedState = harness.main.requestState()
  truthy(pausedState.busy)
  equal(pausedState.lifecycle.targetGeneration, targetGeneration)
  pipelineHarness.frameStep(harness, 0.1, 1 / 60)
  equal(harness.main.requestState().lifecycle.targetGeneration, targetGeneration)
  pipelineHarness.setPaused(harness, false)
  local finalState = pipelineHarness.driveActive(harness, 128)
  truthy(not finalState.busy)
  truthy(finalState.lastResult and finalState.lastResult.success)
end

tests.v060_slow_motion_is_seed_independent = function()
  local normal = pipelineHarness.new({simulationScale = 1})
  local slow = pipelineHarness.new({simulationScale = 0.25})
  truthy(pipelineHarness.driveSuccess(normal, "fullRandom", {manualSeed = "slowmo-seed"}))
  truthy(pipelineHarness.driveSuccess(slow, "fullRandom", {manualSeed = "slowmo-seed"}))
  truthy(util.deepEqual(normal.tree, slow.tree, 1e-8))
  truthy(util.deepEqual(normal.tuning, slow.tuning, 1e-8))
  truthy(util.deepEqual(normal.paints, slow.paints, 1e-8))
end

tests.v060_recovery_stale_callback_isolation_contract = function()
  local harness = pipelineHarness.new({paintFailure = true, vehicleId = 1, returnedVehicleId = 2})
  harness.tuning.boost = -1
  harness.paints[1].metallic = 0.91
  local originalTree = util.deepCopy(harness.tree)
  truthy(pipelineHarness.driveSuccess(harness, "fullRandom", {manualSeed = "recovery-stale-B"}))
  truthy(harness.pendingReplacement and harness.pendingReplacement.restoring)
  pipelineHarness.applyPendingReplacement(harness, false)
  equal(harness.vehicleId, 2)
  local writesBeforeStale = #harness.writes
  harness.main.onVehicleSpawned(2)
  harness.main.onVehicleSpawned(1)
  pipelineHarness.advance(harness, 0.1, 0.1, 10)
  local state = harness.main.requestState()
  truthy(not state.busy, "recovery remained busy in " .. tostring(state.lifecyclePhase)
    .. " result=" .. tostring(state.lastResult and state.lastResult.code))
  truthy(state.lastResult and not state.lastResult.success)
  equal(state.lastResult.details.rollback, "completed")
  equal(#harness.writes, writesBeforeStale)
  truthy(util.deepEqual(harness.tree, originalTree, 1e-8))
  equal(harness.modelKey, "fixture_new")
  equal(harness.tuning.boost, 0.5)
  equal(state.lastResult.details.recoveryTier, 3)
end

tests.v060_busy_cancel_and_diagnostics_contract = function()
  for _, terminal in ipairs({"completed", "partial", "failed", "cancelled"}) do
    local state = operationState.create(function() return 0 end, 5)
    truthy(operationState.begin(state, "fixture", 1, 5))
    truthy(operationState.finish(state, terminal, terminal == "completed" and nil or "fixture"))
    truthy(not operationState.deriveBusy(state), terminal .. " stayed busy")
  end

  local harness = pipelineHarness.new({paused = true})
  truthy(harness.main.scramble({chaos = 100, manualSeed = "cancel-paused"}))
  truthy(harness.main.requestState().busy)
  truthy(harness.main.copyDiagnostics())
  truthy(harness.main.cancelCurrentOperation())
  -- The callback payload is retained here only by the mock adapter; main has
  -- invalidated and dropped the corresponding plan/generation.
  harness.pendingParts = nil
  pipelineHarness.setPaused(harness, false)
  local state = pipelineHarness.driveActive(harness, 128)
  truthy(not state.busy, "cancel remained busy in " .. tostring(state.lifecyclePhase)
    .. " result=" .. tostring(state.lastResult and state.lastResult.code))
  truthy(state.lastResult)
end

tests.v061_paused_pipeline_finishes_without_toggle = function()
  for _, action in ipairs({"randomConfig", "scramble", "fullRandom"}) do
    local harness = pipelineHarness.new({paused = true, deferredPaint = true})
    truthy(pipelineHarness.driveSuccess(harness, action, {
      manualSeed = "paused-v061-" .. action, seedMode = "fixed",
    }))
    local state = pipelineHarness.driveActive(harness, 192)
    truthy(not state.busy, action .. " remained Busy while paused")
    truthy(state.lastResult and state.lastResult.success, action .. " failed while paused")
    truthy(state.clocks.paused)
  end
end

tests.v061_bounded_parts_read_recovers = function()
  local harness = pipelineHarness.new({partsReadUnavailable = 3})
  truthy(harness.main.scramble({chaos = 100, manualSeed = "temporary-nil", seedMode = "fixed"}))
  local state = pipelineHarness.driveActive(harness, 192)
  truthy(not state.busy)
  truthy(state.lastResult and state.lastResult.success)
  truthy((harness.scanCount or 0) > 3)
end

tests.v061_persistent_parts_read_fails_terminally = function()
  local harness = pipelineHarness.new({partsReadAlwaysUnavailable = true})
  truthy(harness.main.scramble({chaos = 100, manualSeed = "persistent-nil", seedMode = "fixed"}))
  local state = pipelineHarness.driveActive(harness, 256)
  truthy(not state.busy)
  equal(state.lastResult and state.lastResult.success, false)
  equal(state.lastResult.code, "safety_confirmation_unavailable")
  equal(state.lastResult.details.terminalOutcome, "FAILED_NO_CHANGE")
  truthy(state.lastResult.details.preservedCurrentResult)
  equal(harness.modelKey, "fixture_old")
end

tests.v061_seed_modes_refresh_or_reproduce = function()
  local harness = pipelineHarness.new()
  truthy(pipelineHarness.driveSuccess(harness, "randomConfig", {manualSeed = "", seedMode = "random"}))
  local first = harness.main.requestState().seed
  truthy(pipelineHarness.driveSuccess(harness, "randomConfig", {manualSeed = "", seedMode = "random"}))
  local second = harness.main.requestState().seed
  truthy(first ~= second)
  truthy(pipelineHarness.driveSuccess(harness, "randomConfig", {manualSeed = "fixed-v061", seedMode = "fixed"}))
  local fixedA = harness.main.requestState().seed
  truthy(pipelineHarness.driveSuccess(harness, "randomConfig", {manualSeed = "fixed-v061", seedMode = "fixed"}))
  equal(harness.main.requestState().seed, fixedA)
end

tests.v062_random_car_completion_does_not_require_parts_tree = function()
  local harness = pipelineHarness.new({verificationTreeUnavailable = true})
  truthy(harness.main.runAction("randomConfig", {manualSeed = "tree-free-random-car", seedMode = "fixed"}))
  pipelineHarness.confirmReplacement(harness)
  local state = harness.main.requestState()
  truthy(not state.busy)
  equal(state.lastResult.code, "random_config_loaded")
  equal(state.lastResult.details.model, "fixture_new")
end

tests.v062_runtime_instrumentation_is_bounded_and_complete = function()
  local harness = pipelineHarness.new({paused = true, deferredPaint = true})
  truthy(harness.main.scramble({chaos = 100, manualSeed = "instrumentation", seedMode = "fixed"}))
  pipelineHarness.advance(harness, 0.1, 0, 16)
  local state = harness.main.requestState()
  truthy(state.transaction.operationId ~= nil)
  truthy(state.transaction.operationGeneration ~= nil)
  truthy(state.transaction.targetGeneration ~= nil)
  truthy(state.transaction.expectedPlayerIndex == 0)
  equal(state.transaction.expectedVehicleId, nil)
  truthy(state.transaction.operationContext.logicalTarget ~= nil)
  equal(state.transaction.operationContext.concreteTarget, nil)
  truthy(state.transaction.currentVehicleId == 1)
  truthy(state.transaction.phaseStartedAt ~= nil)
  truthy(state.transaction.wallElapsed >= state.transaction.simulationElapsed)
  truthy(state.transaction.readBackStatus ~= nil)
  truthy(state.transaction.lastProgressTimestamp ~= nil)
  truthy(#state.clocks.recentSamples <= 12)
  equal(state.clocks.recentSamples[#state.clocks.recentSamples].dtSim, 0)
end

tests.v063_performance_telemetry_covers_runtime_subsystems = function()
  local harness = pipelineHarness.new()
  truthy(pipelineHarness.driveSuccess(harness, "fullRandom", {
    chaos = 100, manualSeed = "performance-telemetry", seedMode = "fixed",
  }))
  harness.main.onPreRender()
  local telemetry = harness.main.requestState().performance.telemetry
  equal(telemetry.sampleLimit, 256)
  for _, category in ipairs({
    "onUpdate", "targetTracking", "treeScanning", "mutationPlanning", "tuningDiscovery",
    "uiState", "indexing", "spawnDirector", "aiDirector", "preview", "uiPayload",
  }) do
    local metric = telemetry.categories[category]
    truthy(metric ~= nil, "missing performance category " .. category)
    truthy(metric.count >= 1, "empty performance category " .. category)
    truthy(metric.sampleCount <= telemetry.sampleLimit)
    truthy(metric.p50 <= metric.p95 and metric.p95 <= metric.p99)
    truthy(metric.p99 <= metric.max)
  end
  truthy(telemetry.eventRates.uiEvents.count >= 1)
end

tests.v062_player_vehicle_loss_is_bounded_and_recovers = function()
  local harness = pipelineHarness.new()
  truthy(harness.main.scramble({chaos = 100, manualSeed = "player-loss", seedMode = "fixed"}))
  harness.vehicleId = nil
  pipelineHarness.advance(harness, 0.1, 0.1, 22)
  truthy(harness.pendingReplacement ~= nil, "player loss did not enter bounded recovery")
  pipelineHarness.driveActive(harness, 256)
  local state = harness.main.requestState()
  truthy(not state.busy, "player-loss recovery remained busy in " .. tostring(state.lifecyclePhase)
    .. " / " .. tostring(state.targetStatus))
  equal(state.lastFailure.code, "target_id_changed")
end

tests.v062_extension_unload_is_a_terminal_cleanup = function()
  local harness = pipelineHarness.new({paused = true})
  truthy(harness.main.scramble({chaos = 100, manualSeed = "unload", seedMode = "fixed"}))
  truthy(harness.main.requestState().busy)
  harness.main.onExtensionUnloaded()
  local state = harness.main.requestState()
  truthy(not state.busy)
  equal(state.lastResult.code, "extension_unloaded")
  equal(state.transaction, nil)
end

tests.v062_operation_exposes_isolated_rng_domains = function()
  local harness = pipelineHarness.new({paused = true})
  truthy(harness.main.scramble({chaos = 100, manualSeed = "rng-domains", seedMode = "fixed"}))
  local streams = harness.main.requestState().transaction.rngSubstreams
  equal(streams.modelConfig, "vehicle/configuration")
  equal(streams.parts, "parts:pass")
  equal(streams.tuning, "tuning:pass")
  equal(streams.paint, "paint")
  equal(streams.retry, "retry")
end

tests.v074_reload_and_readback_metrics_are_bounded_and_structured = function()
  local harness = pipelineHarness.new()
  truthy(pipelineHarness.driveSuccess(harness, "fullRandom", {manualSeed = "v074-reload-budget"}))
  local state = harness.main.requestState()
  local metrics = state.lastResult.details.runtimeMetrics
  truthy(type(metrics) == "table")
  truthy(type(metrics.partsReloadCount) == "number")
  truthy(type(metrics.readbackCount) == "number")
  truthy(type(metrics.repairReloadCount) == "number")
  truthy(type(metrics.reloadDuration) == "number")
  truthy(type(metrics.phaseDuration) == "number")
  truthy(type(metrics.maxSingleStep) == "number")
  equal(metrics.reloadBudget.mutationTarget, 1)
  equal(metrics.reloadBudget.repairLimit, 1)
  equal(metrics.reloadBudget.hardLimit, 4)
  truthy(metrics.partsReloadCount <= metrics.reloadBudget.hardLimit)
  truthy(metrics.repairReloadCount <= metrics.reloadBudget.hardLimit)
end

tests.v075_outcome_taxonomy_is_explicit_and_terminally_immutable = function()
  local cases = {
    {true, "ok", {}, "completed", "COMPLETED", "CONFIRMED"},
    {true, "ok", {skippedCount = 2}, "completed", "COMPLETED_WITH_SKIPS", "CONFIRMED"},
    {true, "ok", {warnings = {"fixture"}}, "completed", "COMPLETED_WITH_WARNING", "CONFIRMED"},
    {true, "ok", {partialApplied = true}, "partial", "PARTIAL_APPLIED", "CONFIRMED"},
    {false, "phase_timeout", {}, "failed", "FAILED_TIMEOUT", "CONFIRMED"},
    {false, "watchdog_no_progress", {}, "failed", "FAILED_STALLED", "CONFIRMED"},
    {false, "runtime_integrity_failed", {}, "failed", "FAILED_RUNTIME_INTEGRITY", "CONFIRMED"},
    {false, "unchanged", {}, "failed", "FAILED_NO_CHANGE", "CONFIRMED"},
    {false, "failed", {rollback = "completed"}, "failed", "FAILED_ROLLED_BACK", "CONFIRMED"},
    {false, "cancelled", {}, "cancelled", "CANCELLED", "CONFIRMED"},
    {true, "fluid_unknown", {telemetrySupported = false}, "completed",
      "COMPLETED_WITH_WARNING", "UNSUPPORTED_TELEMETRY"},
  }
  for _, fixture in ipairs(cases) do
    local outcome, confidence = operationOutcome.classify(fixture[1], fixture[2], fixture[3], fixture[4])
    equal(outcome, fixture[5])
    equal(confidence, fixture[6])
  end
  local terminal = {}
  truthy(operationOutcome.freeze(terminal, "COMPLETED_WITH_WARNING", "UNCERTAIN"))
  local changed, reason = operationOutcome.freeze(terminal, "FAILED_NO_CHANGE", "CONFIRMED")
  equal(changed, false)
  equal(reason, "terminal_outcome_immutable")
  equal(terminal.outcome, "COMPLETED_WITH_WARNING")
  equal(operationOutcome.legacy(terminal.outcome), "success_with_warning")

  local scramble = pipelineHarness.new({paintUnavailable = true})
  truthy(pipelineHarness.driveSuccess(scramble, "scramble", {manualSeed = "v075-paint-skip"}))
  equal(scramble.main.requestState().lastResult.details.terminalOutcome, "COMPLETED_WITH_SKIPS")

  local randomCar = pipelineHarness.new({energyReadFailure = true})
  truthy(randomCar.main.randomConfig({manualSeed = "v075-fluid-unknown"}))
  pipelineHarness.confirmReplacement(randomCar)
  pipelineHarness.driveActive(randomCar, 128)
  equal(randomCar.main.requestState().lastResult.details.terminalOutcome, "COMPLETED_WITH_WARNING")

  local treeSequence = {}
  for pass = 1, 8 do
    local tree = {chosenPartName = "fixture_root", children = {}}
    for slot = 1, pass do
      tree.children["slot" .. tostring(slot)] = {
        id = "slot" .. tostring(slot), path = "/slot" .. tostring(slot) .. "/",
        chosenPartName = "part_a", suitablePartNames = {"part_a", "part_b"}, children = {},
      }
    end
    treeSequence[#treeSequence + 1] = tree
  end
  local bounded = pipelineHarness.new({treeSequence = treeSequence})
  truthy(pipelineHarness.driveSuccess(bounded, "fullRandom", {
    manualSeed = "v075-bounded-partial", chaos = 100,
  }))
  local boundedResult = bounded.main.requestState().lastResult
  truthy(boundedResult.details.runtimeMetrics.reloadBudget.hardLimitReached)
  equal(boundedResult.details.terminalOutcome, "PARTIAL_APPLIED")
end

tests.v076_randomizer_paths_preserve_fast_identity_and_coherent_batching = function()
  local randomCar = pipelineHarness.new({vehicleId = 10, returnedVehicleId = 11})
  truthy(pipelineHarness.driveSuccess(randomCar, "randomConfig", {manualSeed = "v076-fast-car"}))
  local randomState = randomCar.main.requestState()
  truthy(not randomState.busy)
  equal(randomCar.vehicleId, 11)
  for _, write in ipairs(randomCar.writes) do
    truthy(write.kind ~= "parts" and write.kind ~= "tuning" and write.kind ~= "paint",
      "Random Car entered a Full Random mutation stage")
  end

  local scramble = pipelineHarness.new({vehicleId = 20})
  truthy(pipelineHarness.driveSuccess(scramble, "scramble", {manualSeed = "v076-same-object"}))
  equal(scramble.vehicleId, 20)
  local replacements = 0
  for _, call in ipairs(scramble.calls) do if call == "replace" then replacements = replacements + 1 end end
  equal(replacements, 0)

  local wideTree = {chosenPartName = "fixture_root", children = {}}
  for index = 1, 3 do
    wideTree.children["slot" .. tostring(index)] = {
      id = "slot" .. tostring(index), path = "/slot" .. tostring(index) .. "/",
      chosenPartName = "part_a", suitablePartNames = {"part_a", "part_b"}, children = {},
    }
  end
  local full = pipelineHarness.new({treeSequence = {wideTree, wideTree, wideTree}})
  truthy(pipelineHarness.driveSuccess(full, "fullRandom", {manualSeed = "v076-wide-batch"}))
  local metrics = full.main.requestState().lastResult.details.runtimeMetrics
  equal(metrics.partsReloadCount, 1)
  equal(metrics.reloadBudget.coherentBatchCount, 1)
  equal(metrics.reloadBudget.largestCoherentBatch, 3)
  equal(metrics.reloadBudget.plannedPartWrites, 3)
  equal(metrics.reloadBudget.perWriteReloadsPrevented, 2)
  truthy(metrics.partsReloadCount <= metrics.reloadBudget.hardLimit)
end

tests.v040_chaos_refuses_walking_player_and_shared_vehicles = function()
  local walking = pipelineHarness.new({})
  walking.onFoot = true
  truthy(not walking.main.scramble({manualSeed = "walking"}))
  equal(walking.main.requestState().lastResult.code, "player_on_foot")
  local shared = pipelineHarness.new({})
  shared.occupants = {[shared.vehicleId] = {0, 1}}
  truthy(not shared.main.scramble({manualSeed = "shared"}))
  equal(shared.main.requestState().lastResult.code, "target_shared_with_other_player")
  truthy(#shared.calls == 0 or shared.calls[#shared.calls] ~= "capture")
  -- Negative control: player 0 alone in the car is the normal Scramble path.
  local solo = pipelineHarness.new({})
  truthy(solo.main.scramble({manualSeed = "solo"}))
end

-- Live 0.41 finding: with the player at the wheel every opponent was refused,
-- because a slot without a vehicle borrowed the player's one as its target.
tests.v080_race_slot_never_starts_on_the_players_vehicle = function()
  local harness = pipelineHarness.new({})
  local player = harness.vehicleId
  local targets = {}
  local replace = harness.adapter.replaceVehicle
  harness.adapter.replaceVehicle = function(modelKey, config, targetVehicleId, placement, background)
    targets[#targets + 1] = {vehicleId = targetVehicleId, placed = placement ~= nil, background = background}
    return replace(modelKey, config, targetVehicleId, placement, background)
  end
  local saved = {core_camera = rawget(_G, "core_camera"), Engine = rawget(_G, "Engine"), vec3 = rawget(_G, "vec3")}
  _G.vec3 = function(x, y, z) return {x = x, y = y, z = z} end
  _G.core_camera = {getPosition = function() return {x = 0, y = 0, z = 2} end, getForward = function() return {x = 0, y = 1, z = 0} end}
  _G.Engine = {castRay = function(from) return {pt = {x = from.x, y = from.y, z = 0}, norm = {x = 0, y = 0, z = 1}} end}
  local started = harness.main.createChaosLineup({count = 2, preset = "Custom", participationMode = "spectator"})
  local reason = harness.main.requestState().lastResult.code
  for _ = 1, 10 do if #targets > 0 then break end pipelineHarness.advance(harness, 0.1, nil, 1) end
  local first = harness.main.requestState().lineup.current.competitors[1]
  _G.core_camera, _G.Engine, _G.vec3 = saved.core_camera, saved.Engine, saved.vec3
  truthy(started, reason)
  equal(first.failureCode, nil)
  equal(#targets, 1, "the first opponent was never requested")
  equal(targets[1].vehicleId, nil, "vehicle " .. tostring(player) .. " belongs to the player")
  truthy(targets[1].placed); equal(targets[1].background, true)
end

-- Live 0.41 finding: at 6 fps "Reindex" expired its fixed deadline while it was still advancing.
tests.v080_reindex_survives_a_slow_frame_rate = function()
  local harness = pipelineHarness.new({})
  local readRegistry = harness.adapter.getRegistryData
  harness.adapter.getRegistryData = function()
    local ok, registry = readRegistry()
    for index = 1, 900 do
      local key = "bulk_" .. index
      registry.models[key] = {key = key, Name = key, Type = "Car"}
      registry.configs[key .. "/base"] = {model_key = key, key = "base", Name = "base"}
    end
    return ok, registry
  end
  truthy(harness.main.reindex())
  local frames = 0
  while harness.main.requestState().busy and frames < 60 do
    pipelineHarness.advance(harness, 5, nil, 1); frames = frames + 1
  end
  local state = harness.main.requestState()
  truthy(frames * 5 > 25, "the job must outlive one fixed deadline to prove anything: " .. frames)
  equal(state.lastResult.code, "reindexed")
end

tests.v080_index_budget_follows_the_frame_time = function()
  local frameBudget = require("ge/extensions/soturineChaosRandomizer/frameBudget")
  equal(frameBudget.scaleToFrame(2, 1 / 60), 2)
  near(frameBudget.scaleToFrame(2, 0.16), 8)
  equal(frameBudget.scaleToFrame(2, 5), 10)
  equal(frameBudget.scaleToFrame(2, nil), 2)
end

return tests
