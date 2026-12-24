local S = require("tests/lua/support")
local alpha2State = S.alpha2State
local alpha2Tracker = S.alpha2Tracker
local assert = S.assert
local candidateIsolation = S.candidateIsolation
local capabilities = S.capabilities
local contentIndex = S.contentIndex
local coverageLimits = S.coverageLimits
local criticalRepair = S.criticalRepair
local decisionsByReason = S.decisionsByReason
local deepTree = S.deepTree
local energyStorageGuard = S.energyStorageGuard
local equal = S.equal
local fixtures = S.fixtures
local fullMutationPolicy = S.fullMutationPolicy
local graphFixture = S.graphFixture
local history = S.history
local historyTransaction = S.historyTransaction
local lifecycle = S.lifecycle
local managedVehicleRegistry = S.managedVehicleRegistry
local mutationEngine = S.mutationEngine
local mutationPolicy = S.mutationPolicy
local near = S.near
local operationContext = S.operationContext
local paintCoverageLedger = S.paintCoverageLedger
local paintVerification = S.paintVerification
local raceManager = S.raceManager
local rng = S.rng
local scriptedGenerator = S.scriptedGenerator
local settings = S.settings
local slotCoverageLedger = S.slotCoverageLedger
local slotScanner = S.slotScanner
local treeConvergence = S.treeConvergence
local truthy = S.truthy
local tuningCoverageLedger = S.tuningCoverageLedger
local tuningPipeline = S.tuningPipeline
local util = S.util
local validator = S.validator
local vehicleDNANormalizer = require("ge/extensions/soturineChaosRandomizer/vehicleDNANormalizer")
local vehicleStabilizer = S.vehicleStabilizer
local vehicleTargetTracker = S.vehicleTargetTracker

local tests = {}

tests.immutable_candidates = function()
  local candidates = {"current", "alternate", "alternate", ""}
  local cleaned = mutationEngine.cleanCandidates(candidates, "current")
  equal(#candidates, 4, "candidate source must not be mutated")
  equal(candidates[1], "current")
  equal(#cleaned, 1)
  equal(cleaned[1], "alternate")
end

tests.core_slots_cannot_be_emptied = function()
  local canEmpty, reason = validator.canEmpty({coreSlot = true, depth = 1}, false)
  equal(canEmpty, false)
  equal(reason, "required_or_core")

  local tree = {children = {engine = {
    id = "engine", path = "/engine/", chosenPartName = "engine_a",
    suitablePartNames = {"engine_a"}, children = {},
  }}}
  local scan = assert(slotScanner.scan(tree, { ["/engine/"] = {coreSlot = true} }))
  local result = mutationEngine.plan(scan, nil, {
    partMutationChance = 1, parentMutationChance = 1, nestedMutationChance = 1,
    allowMissingParts = true, emptySlotChance = 1, protectCriticalParts = false,
  }, scriptedGenerator({true, true}))
  equal(result.children.engine.chosenPartName, "engine_a")
end

tests.optional_slots_follow_empty_probability = function()
  local tree = {children = {hood = {
    id = "hood", path = "/hood/", chosenPartName = "hood_a",
    suitablePartNames = {"hood_a", "hood_b"}, children = {},
  }}}
  local scan = assert(slotScanner.scan(tree, {}))
  local result, decisions = mutationEngine.plan(scan, nil, {
    partMutationChance = 1, parentMutationChance = 1, nestedMutationChance = 1,
    allowMissingParts = true, emptySlotChance = 1, protectCriticalParts = false,
  }, scriptedGenerator({true, true}))
  equal(result.children.hood.chosenPartName, "")
  equal(decisions[1].wasRemoved, true)
end

tests.selects_a_different_candidate = function()
  local tree = {children = {door = {
    id = "door", path = "/door/", chosenPartName = "door_a",
    suitablePartNames = {"door_a", "door_b"}, children = {},
  }}}
  local scan = assert(slotScanner.scan(tree, {}))
  local result, decisions = mutationEngine.plan(scan, nil, {
    partMutationChance = 1, parentMutationChance = 1, nestedMutationChance = 1,
    allowMissingParts = false, emptySlotChance = 0, protectCriticalParts = false,
  }, scriptedGenerator({true}))
  equal(result.children.door.chosenPartName, "door_b")
  equal(decisions[1].previousPart, "door_a")
  equal(tree.children.door.chosenPartName, "door_a", "source tree must remain immutable")
end

tests.nested_slot_change_detection = function()
  local firstTree = {children = {body = {
    id = "body", path = "/body/", chosenPartName = "body_a",
    suitablePartNames = {"body_a", "body_b"}, children = {},
  }}}
  local secondTree = util.deepCopy(firstTree)
  secondTree.children.body.children.spoiler = {
    id = "spoiler", path = "/body/spoiler/", chosenPartName = "spoiler_a",
    suitablePartNames = {"spoiler_a", "spoiler_b"}, children = {},
  }
  local first = assert(slotScanner.scan(firstTree, {}))
  local second = assert(slotScanner.scan(secondTree, {}))
  local changed = slotScanner.changedPaths(first, second)
  truthy(changed["/body/spoiler/"])
  truthy(not changed["/body/"])
end

tests.tuning_clamping_and_quantization = function()
  local variable = tuningPipeline.normalize("pressure", {
    min = 10, max = 20, default = 40, step = 2,
  }, {pressure = -50})
  equal(variable.default, 20)
  equal(variable.current, 10)
  equal(util.roundToStep(15.1, 2, 10), 16)

  local value = tuningPipeline.choose(variable, {
    slider = 100, extremeTuningChance = 0, chaos = 1,
  }, scriptedGenerator({false}, {0.37}), false)
  truthy(value >= 10 and value <= 20)
  equal((value - 10) % 2, 0)
end

tests.default_centered_tuning = function()
  local variable = tuningPipeline.normalize("spring", {
    min = 0, max = 100, default = 50,
  }, {spring = 25})
  local value, distribution = tuningPipeline.choose(variable, {
    slider = 0, extremeTuningChance = 0, chaos = 0,
  }, scriptedGenerator({false}, {0.5}), false)
  near(value, 50)
  equal(distribution, "attempted")
end

tests.extreme_biased_tuning = function()
  local variable = tuningPipeline.normalize("spring", {
    min = 0, max = 100, default = 50,
  }, {spring = 50})
  local value, distribution = tuningPipeline.choose(variable, {
    slider = 100, extremeTuningChance = 1, chaos = 1,
  }, scriptedGenerator({true}), true)
  equal(value, 0)
  equal(distribution, "attempted")
end

tests.changing_parent_defers_descendant_mutation = function()
  local scan = assert(slotScanner.scan(fixtures.nestedTree, {}))
  local eligible = {["/engine/"] = true, ["/engine/intake/"] = true}
  local tree, decisions = mutationEngine.plan(scan, eligible, fullMutationPolicy(false), scriptedGenerator({true, true, true}))
  equal(tree.children.engine.chosenPartName, "engine_b")
  equal(tree.children.engine.children.intake.chosenPartName, "intake_a")
  equal(#decisionsByReason(decisions, "deferred_due_to_ancestor_change"), 1)
end

tests.sibling_mutations_remain_allowed = function()
  local scan = assert(slotScanner.scan(fixtures.nestedTree, {}))
  local eligible = {["/engine/"] = true, ["/accessory/"] = true}
  local tree = mutationEngine.plan(scan, eligible, fullMutationPolicy(false), scriptedGenerator({true, true}))
  equal(tree.children.engine.chosenPartName, "engine_b")
  equal(tree.children.accessory.chosenPartName, "part_pack_b")
end

tests.deferred_descendant_uses_new_tree_candidates = function()
  local first = assert(slotScanner.scan(fixtures.nestedTree, {}))
  local eligible = {["/engine/"] = true, ["/engine/intake/"] = true}
  local _, firstDecisions = mutationEngine.plan(first, eligible, fullMutationPolicy(false), scriptedGenerator({true, true}))
  equal(#decisionsByReason(firstDecisions, "deferred_due_to_ancestor_change"), 1)
  local reloaded = util.deepCopy(fixtures.nestedTree)
  reloaded.children.engine.chosenPartName = "engine_b"
  reloaded.children.engine.children.intake.chosenPartName = "intake_new_a"
  reloaded.children.engine.children.intake.suitablePartNames = {"intake_new_a", "intake_new_b"}
  local second = assert(slotScanner.scan(reloaded, {}))
  local secondEligible = slotScanner.eligiblePaths(first, second, {["/engine/intake/"] = true}, {["/engine/"] = true})
  equal(secondEligible["/engine/"], nil, "a changed ancestor must not be selected again")
  truthy(secondEligible["/engine/intake/"], "the deferred descendant must use the fresh tree")
  local result = mutationEngine.plan(second, secondEligible, fullMutationPolicy(false), scriptedGenerator({true}))
  equal(result.children.engine.children.intake.chosenPartName, "intake_new_b")
end

tests.mutation_pass_cap_is_respected = function()
  equal(mutationPolicy.fromSettings({chaos = 100}).maxMutationPasses, 48)
  truthy(mutationPolicy.fromSettings({chaos = 100}).maxMutationPasses >= 12)
end

tests.stale_candidates_are_never_applied = function()
  local reloaded = util.deepCopy(fixtures.nestedTree)
  reloaded.children.engine.children.intake.suitablePartNames = {"intake_a", "intake_new"}
  local scan = assert(slotScanner.scan(reloaded, {}))
  local result = mutationEngine.plan(scan, {["/engine/intake/"] = true}, fullMutationPolicy(false), scriptedGenerator({true}))
  equal(result.children.engine.children.intake.chosenPartName, "intake_new")
  truthy(result.children.engine.children.intake.chosenPartName ~= "intake_stale")
end

tests.critical_nonempty_replacement_is_protected = function()
  local scan = assert(slotScanner.scan(fixtures.nestedTree, {}))
  local result, decisions = mutationEngine.plan(scan, {["/engine/"] = true}, fullMutationPolicy(true), scriptedGenerator({true}))
  equal(result.children.engine.chosenPartName, "engine_a")
  local found = false
  for _, decision in ipairs(decisions) do
    if decision.reason and decision.reason:find("critical_current_preserved", 1, true) == 1 then found = true end
  end
  truthy(found)
end

tests.critical_slot_prefers_current_or_default = function()
  local slot = {
    id = "energy", description = "Energy Storage", currentPart = "",
    defaultPart = "battery_default", candidates = {"battery_other", "battery_default"},
  }
  local selected, reason = validator.protectedSelection(slot, true)
  equal(selected, "battery_default")
  truthy(reason:find("critical_default_restored", 1, true) == 1)
end

tests.optional_unknown_slot_remains_mutable = function()
  local scan = assert(slotScanner.scan(fixtures.nestedTree, {}))
  local result = mutationEngine.plan(scan, {["/accessory/"] = true}, fullMutationPolicy(true), scriptedGenerator({true}))
  equal(result.children.accessory.chosenPartName, "part_pack_b")
end

tests.protection_reason_is_exposed = function()
  local valid, reason = validator.validateSelection({
    id = "wheel", description = "Wheel", currentPart = "wheel_a", defaultPart = "wheel_a",
    candidates = {"wheel_a", "wheel_b"},
  }, "wheel_b", true)
  equal(valid, false)
  truthy(reason:find("safety_evidence_unproven", 1, true) == 1)
end

tests.part_blacklist_key_includes_model_and_slot = function()
  local left = contentIndex.identifier("part", {modelKey = "a", slotPath = "/wheel/", candidate = "part"})
  local right = contentIndex.identifier("part", {modelKey = "b", slotPath = "/wheel/", candidate = "part"})
  local otherSlot = contentIndex.identifier("part", {modelKey = "a", slotPath = "/tire/", candidate = "part"})
  truthy(left ~= right and left ~= otherSlot)
end

tests.blacklisted_candidate_is_not_selected = function()
  local tree = {children = {slot = {id = "slot", path = "/slot/", chosenPartName = "a", suitablePartNames = {"a", "bad", "good"}, children = {}}}}
  local scan = assert(slotScanner.scan(tree, {}))
  local result = mutationEngine.plan(scan, nil, fullMutationPolicy(false), scriptedGenerator({true}), {
    isBlacklisted = function(_, candidate) return candidate == "bad" end,
  })
  equal(result.children.slot.chosenPartName, "good")
end

tests.batch_failure_does_not_immediately_blacklist_every_candidate = function()
  local index = contentIndex.create()
  local context = {modelKey = "car", slotPath = "/slot/", candidate = "suspect", suspectBatch = true}
  contentIndex.recordFailure(index, "part", context, {code = "parts_reload_timeout"})
  equal(contentIndex.isBlacklisted(index, "part", context), false)
  equal(index.suspects.part[contentIndex.identifier("part", context)].failedBatchCount, 1)
end

tests.parts_event_cannot_complete_tuning_wait = function()
  local expectation = lifecycle.createExpectation({phase = "tuning", tuning = {pressure = 20}})
  local verified = lifecycle.verify(expectation, {tuning = {pressure = 10}})
  equal(verified, false)
end

tests.trailer_and_prop_classification_regression = function()
  equal(contentIndex.normalizeModel({key = "a", Type = "Trailer"}).isTrailer, true)
  equal(contentIndex.normalizeModel({key = "b", Type = "Property Car"}).isProp, false)
  equal(contentIndex.normalizeModel({key = "c", Type = "Prop"}).isProp, true)
end

tests.uncorrelated_variables_remain_independent = function()
  local _, changes, _, _, _, groups = tuningPipeline.plan({
    frontPressure = {min = 0, max = 10, default = 5},
    rearPressure = {min = 0, max = 10, default = 5},
  }, {}, mutationPolicy.fromSettings({chaos = 100}), rng.new("independent"), {extremeTuning = false})
  equal(#groups, 0)
  truthy(#changes > 0)
end

tests.explicit_group_uses_shared_substream = function()
  local _, _, _, _, _, groups = tuningPipeline.plan(fixtures.variables, {},
    mutationPolicy.fromSettings({chaos = 100}), rng.new("group"), {extremeTuning = false})
  equal(#groups, 1)
  equal(groups[1].groupId, "explicit_axle")
  equal(groups[1].memberCount, 2)
  equal(groups[1].strategy, "shared_normalized_sample")
end

tests.group_members_remain_in_range = function()
  local values = tuningPipeline.plan(fixtures.variables, {},
    mutationPolicy.fromSettings({chaos = 100}), rng.new("range"), {extremeTuning = false})
  truthy(values.groupedA >= 0 and values.groupedA <= 100)
  truthy(values.groupedB >= 10 and values.groupedB <= 20)
end

tests.group_members_keep_individual_steps = function()
  local values = tuningPipeline.plan(fixtures.variables, {},
    mutationPolicy.fromSettings({chaos = 100}), rng.new("steps"), {extremeTuning = false})
  equal(values.groupedA % 5, 0)
  equal((values.groupedB - 10) % 2, 0)
end

tests.missing_group_metadata_does_not_infer_relationship = function()
  local _, changes, _, _, _, groups = tuningPipeline.plan({
    frontSpring = {min = 0, max = 1, default = 0.5, category = "alignment"},
    rearSpring = {min = 0, max = 1, default = 0.5, category = "alignment"},
  }, {}, mutationPolicy.fromSettings({chaos = 100}), rng.new("no-inferred-group"), {extremeTuning = false})
  equal(#groups, 0)
  equal(#changes, 2)
end

tests.group_sampling_is_seed_deterministic = function()
  local policy = mutationPolicy.fromSettings({chaos = 100})
  local left = tuningPipeline.plan(fixtures.variables, {}, policy, rng.new("same-group-seed"), {extremeTuning = false})
  local right = tuningPipeline.plan(fixtures.variables, {}, policy, rng.new("same-group-seed"), {extremeTuning = false})
  truthy(util.deepEqual(left, right, 1e-10))
end

tests.multi_pass_mutation_creates_one_history_entry = function()
  local stack = history.create(10)
  local active = {kind = "scramble", originalState = {modelKey = "car"}}
  historyTransaction.commit(active, stack, history.push)
  local _, second = historyTransaction.commit(active, stack, history.push)
  equal(second, false)
  equal(#stack.entries, 1)
end

tests.parts_can_run_without_paint_capability = function()
  local value = capabilities.derive({partsRead = true, partsWrite = true, lifecycleConfirmation = true})
  equal(value.scramble, true)
  equal(value.scramblePaint, false)
  truthy(#value.warnings > 0)
end

tests.repeated_suspect_batch_eventually_isolates_candidate = function()
  local index = contentIndex.create()
  local context = {modelKey = "car", slotPath = "/wheel/", candidate = "bad", suspectBatch = true, batchSize = 2}
  for attempt = 1, 3 do
    context.batchFingerprint = "batch-" .. attempt
    contentIndex.recordFailure(index, "part", context, {code = "parts_reload_timeout", timestamp = attempt})
    if attempt == 2 then
      local allowed, reason = contentIndex.isCandidateEligible(index, context)
      equal(allowed, false)
      equal(reason, "candidate_suspect_suppressed")
      truthy(contentIndex.isCandidateEligible(index, context))
    end
  end
  truthy(contentIndex.isBlacklisted(index, "part", context))
end

tests.successful_candidate_reduces_suspicion = function()
  local index = contentIndex.create()
  local context = {
    modelKey = "car", slotPath = "/wheel/", candidate = "maybe", suspectBatch = true,
    batchSize = 2, batchFingerprint = "first", timestamp = 1,
  }
  contentIndex.recordFailure(index, "part", context, {code = "parts_reload_timeout", timestamp = 1})
  local record = index.suspects.part[contentIndex.identifier("part", context)]
  local before = record.suspicionScore
  contentIndex.recordSuccess(index, "part", context, 2)
  record = index.suspects.part[contentIndex.identifier("part", context)]
  truthy(record == nil or record.suspicionScore < before)
end

tests.single_candidate_failure_is_stronger_than_batch_failure = function()
  local singleIndex = contentIndex.create()
  local batchIndex = contentIndex.create()
  local base = {modelKey = "car", slotPath = "/slot/", candidate = "part"}
  contentIndex.recordFailure(singleIndex, "part", base, {code = "parts_apply_rejected", timestamp = 1})
  contentIndex.recordFailure(batchIndex, "part", util.shallowMerge(base, {
    suspectBatch = true, batchSize = 4, batchFingerprint = "batch",
  }), {code = "parts_reload_timeout", timestamp = 1})
  local id = contentIndex.identifier("part", base)
  truthy(singleIndex.suspects.part[id].suspicionScore > batchIndex.suspects.part[id].suspicionScore)
end

tests.paint_readback_allows_extra_fields = function()
  local expected = {{baseColor = {0.1, 0.2, 0.3, 1}, metallic = 0.2}}
  local actual = {{baseColor = {0.1, 0.2, 0.3, 1}, metallic = 0.2, extra = "preserved"}}
  truthy(paintVerification.compare(expected, actual))
end

tests.paint_readback_compares_requested_fields_only = function()
  local expected = {{baseColor = {0.1, 0.2, 0.3, 1}}}
  local actual = {{baseColor = {0.1, 0.2, 0.3, 1}, metallic = 0.95, roughness = 0.01}}
  truthy(paintVerification.compare(expected, actual))
end

tests.paint_readback_accepts_normalized_float_values = function()
  local expected = {{baseColor = {0.1, 0.2, 0.3, 1}, roughness = 0.5}}
  local actual = {{baseColor = {x = 0.100001, y = 0.199999, z = 0.3, w = 1}, roughness = 0.500001}}
  truthy(paintVerification.compare(expected, actual))
end

tests.paint_readback_rejects_significant_mismatch = function()
  local matches, reason = paintVerification.compare(
    {{baseColor = {0.1, 0.2, 0.3, 1}}},
    {{baseColor = {0.8, 0.2, 0.3, 1}}}
  )
  equal(matches, false)
  truthy(reason:find("paint_field_mismatch", 1, true) == 1)
end

tests.paint_readback_supports_bounded_deferred_confirmation = function()
  local state = paintVerification.createDeferred(fixtures.paints.one, 10, 2, 0.1, 3)
  truthy(paintVerification.shouldCheck(state, 10))
  paintVerification.recordAttempt(state, 10)
  equal(state.attempts, 1)
  truthy(not paintVerification.shouldCheck(state, 10.05))
  truthy(paintVerification.expired(state, 12))
end

tests.selected_part_uses_selected_candidate_source = function()
  local tree = {children = {slot = {
    id = "slot", path = "/slot/", chosenPartName = "official_part",
    suitablePartNames = {"official_part", "mod_part"}, children = {},
  }}}
  local scan = assert(slotScanner.scan(tree, { ["/slot/"] = {candidateMetadata = {
    official_part = {sourceKind = "official", sourceLabel = "BeamNG - Official"},
    mod_part = {sourceKind = "mod", sourceLabel = "Wheel Pack", modID = "wheel_pack"},
  }}}))
  local _, decisions = mutationEngine.plan(scan, nil, fullMutationPolicy(false), scriptedGenerator({true}))
  equal(decisions[1].selectedSource.sourceKind, "mod")
  equal(decisions[1].selectedSource.sourceLabel, "Wheel Pack")
end

tests.unknown_candidate_source_remains_unknown = function()
  local tree = {children = {slot = {id = "slot", path = "/slot/", chosenPartName = "a", suitablePartNames = {"a", "b"}, children = {}}}}
  local scan = assert(slotScanner.scan(tree, {}))
  local _, decisions = mutationEngine.plan(scan, nil, fullMutationPolicy(false), scriptedGenerator({true}))
  equal(decisions[1].selectedSource.sourceKind, "unknown")
end

tests.combustion_vehicle_requires_applicable_energy_path = function()
  local baseline = graphFixture("standard_road", {energy_fuel = 1, propulsion_combustion = 1, power_path = 1})
  local current = graphFixture("standard_road", {propulsion_combustion = 1, power_path = 1})
  equal(validator.validateGraph(current, baseline, true).status, "unsafe")
end

tests.electric_vehicle_does_not_require_fuel_tank = function()
  local baseline = graphFixture("electric", {energy_electric = 1, propulsion_electric = 1, power_path = 1})
  local current = graphFixture("electric", {energy_electric = 1, propulsion_electric = 2, power_path = 2})
  equal(validator.validateGraph(current, baseline, true).status, "safe")
end

tests.electric_vehicle_preserves_battery_or_energy_source = function()
  local baseline = graphFixture("electric", {energy_electric = 1, propulsion_electric = 1, power_path = 1})
  local current = graphFixture("electric", {propulsion_electric = 1, power_path = 1})
  equal(validator.validateGraph(current, baseline, true).status, "unsafe")
end

tests.trailer_does_not_require_engine = function()
  local trailer = graphFixture("trailer", {})
  equal(validator.validateGraph(trailer, trailer, true).status, "safe")
end

tests.prop_does_not_require_drivetrain = function()
  local prop = graphFixture("prop", {})
  equal(validator.validateGraph(prop, prop, true).status, "not_applicable")
end

tests.two_wheel_vehicle_is_not_forced_to_four_wheels = function()
  local baseline = graphFixture("standard_road", {wheel = 2, tire_contact = 2})
  local current = graphFixture("standard_road", {wheel = 2, tire_contact = 2})
  truthy(validator.validateGraph(current, baseline, true).valid)
end

tests.multi_differential_layout_is_supported = function()
  local baseline = graphFixture("standard_road", {differential = 3}, {differential = 3})
  local current = graphFixture("standard_road", {differential = 3}, {differential = 3})
  truthy(validator.validateGraph(current, baseline, true).valid)
end

tests.required_core_missing_is_unsafe = function()
  local graph = graphFixture("special", {}, {}, {"/required/"})
  equal(validator.validateGraph(graph, graph, true).status, "unsafe")
end

tests.optional_cosmetic_missing_is_safe = function()
  local graph = graphFixture("standard_road", {})
  truthy(validator.validateGraph(graph, graph, true).valid)
end

tests.uncertain_layout_does_not_claim_drivable = function()
  local graph = graphFixture("unknown", {})
  equal(validator.validateGraph(graph, graph, true).status, "uncertain")
end

tests.trailer_optional_attachment_mutation = function()
  local tree = {children = {cargo = {id = "cargo", path = "/cargo/", chosenPartName = "a", suitablePartNames = {"a", "b"}, children = {}}}}
  local scan = assert(slotScanner.scan(tree, {}))
  local result = mutationEngine.plan(scan, nil, fullMutationPolicy(true), scriptedGenerator({true}))
  equal(result.children.cargo.chosenPartName, "b")
end

tests.trailer_filters_remain_opt_in = function()
  local defaults = settings.defaults()
  equal(defaults.includeTrailers, false)
end

tests.prop_filter_is_opt_in = function()
  equal(settings.defaults().includeProps, false)
end

tests.electric_energy_path_is_detected = function()
  local evidence = validator.evidenceFromPart({
    powertrain = {{"type"}, {type = "electricMotor"}},
    energyStorage = {{"type"}, {type = "electricBattery"}},
  })
  truthy(util.arrayContains(evidence.roles, "propulsion_electric"))
  truthy(util.arrayContains(evidence.roles, "energy_electric"))
  truthy(util.arrayContains(evidence.roles, "power_path"))
end

tests.dual_motor_layout_is_supported = function()
  local baseline = graphFixture("electric", {energy_electric = 1, propulsion_electric = 2, power_path = 2})
  truthy(validator.validateGraph(baseline, baseline, true).valid)
end

tests.direct_drive_does_not_require_gearbox = function()
  local baseline = graphFixture("electric", {energy_electric = 1, propulsion_electric = 1, power_path = 1})
  truthy(validator.validateGraph(baseline, baseline, true).valid)
end

tests.electric_critical_group_is_preserved_when_unproven = function()
  local tree = {children = {energy = {
    id = "energy", path = "/energy/", chosenPartName = "battery_a",
    suitablePartNames = {"battery_a", "unknown_pack"}, children = {},
  }}}
  local scan = assert(slotScanner.scan(tree, { ["/energy/"] = {candidateMetadata = {
    battery_a = {roles = {"energy_electric"}}, unknown_pack = {roles = {}},
  }}}))
  local result = mutationEngine.plan(scan, nil, fullMutationPolicy(true), scriptedGenerator({true}))
  equal(result.children.energy.chosenPartName, "battery_a")
end

tests.front_rear_differentials_are_both_preserved_when_required = function()
  local baseline = graphFixture("standard_road", {differential = 2}, {differential = 2})
  truthy(validator.validateGraph(baseline, baseline, true).valid)
end

tests.multiple_driven_axles_are_supported = function()
  local graph = graphFixture("standard_road", {driven_axle = 4})
  truthy(validator.validateGraph(graph, graph, true).valid)
end

tests.differential_free_layout_is_not_rejected = function()
  local graph = graphFixture("electric", {energy_electric = 1, propulsion_electric = 2, power_path = 2})
  truthy(validator.validateGraph(graph, graph, true).valid)
end

tests.deep_tree_scan_is_bounded = function()
  local scan = assert(slotScanner.scan(deepTree(100), {}))
  equal(scan.metrics.slotCount, 100)
  equal(scan.metrics.maxDepth, 100)
  equal(scan.metrics.candidateCount, 100)
end

tests.deep_tree_does_not_overflow_reasonable_recursion = function()
  local scan = assert(slotScanner.scan(deepTree(160), {}))
  equal(#scan.slots, 160)
end

tests.v063_returned_vehicle_id_remains_a_candidate = function()
  local tracker = alpha2Tracker({returnedVehicleId = 2})
  vehicleTargetTracker.onSpawned(tracker, 3)
  local status
  for frame = 1, 5 do
    status = vehicleTargetTracker.observe(
      tracker,
      "alpha2-token",
      alpha2State(3, "target_model"),
      frame * 0.1
    )
  end
  equal(status, "stable")
  local summary = vehicleTargetTracker.summary(tracker, 0.5)
  equal(summary.returnedVehicleId, 2)
  equal(summary.currentCandidateId, 3)
end

tests.v064_only_core_slot_absence_is_structurally_fatal = function()
  local tree = {children = {
    core = {id = "core", path = "/core/", chosenPartName = "", suitablePartNames = {"core_part"}, children = {}},
  }}
  local scan = assert(slotScanner.scan(tree, {["/core/"] = {coreSlot = true}}))
  local graph = validator.buildGraph(scan, {type = "Car"}, {allowMissingParts = true})
  local result = validator.validateGraph(graph, graph, true)
  truthy(not result.valid)
  equal(result.failures[1].reason, "core_infrastructure_missing")
end

tests.v063_operation_context_rejects_stale_and_destroyed_candidates = function()
  local state = {
    operationId = "SCR-context", operationToken = "token", operationGeneration = 3,
    phaseGeneration = 5, targetGeneration = 7,
  }
  local context = operationContext.create(state, "token", 1)
  operationContext.beginLogicalTarget(context, state, {modelKey = "target_model"}, 1)
  operationContext.beginWait(context, state, {modelKey = "target_model"}, "spawn", 2)
  local recorded, reason = operationContext.recordCandidate(context, state, {
    vehicleId = 20, operationId = "SCR-previous", operationGeneration = 2,
    targetGeneration = 6, observedAt = 2.1,
  })
  truthy(not recorded)
  equal(reason, "stale_callback_rejected")
  operationContext.markDestroyed(context, 21)
  local rebound, destroyedReason = operationContext.rebindConcreteTarget(context, state, {
    vehicleId = 21, source = "player_poll", observedAt = 2.1,
    operationId = "SCR-context", operationGeneration = 3, targetGeneration = 7,
    modelKey = "target_model", playerIndex = 0, readStatus = "ready",
    coherentTargetRead = true, stable = true,
  }, 2.1)
  truthy(not rebound)
  equal(destroyedReason, "candidate_destroyed")
  equal(context.staleCandidateCount, 1)
end

tests.v063_final_unbound_read_rejects_wrong_tuning = function()
  local tracker = vehicleTargetTracker.create({
    token = "deadline", modelKey = "target_model", tuning = {boost = 0.8},
    tuningMetadata = {boost = {minimum = 0.5, maximum = 1, tolerance = 0.01}},
    startedAt = 0, timeout = 1,
  })
  local status, reason, details = vehicleTargetTracker.observe(tracker, "deadline", {
    vehicleId = 99, playerIndex = 0, modelKey = "target_model", parts = {},
    tuning = {boost = 0.1}, readStatus = "ready", coherentTargetRead = true,
  }, 1)
  equal(status, "failed")
  equal(reason, "operation_deadline_exceeded")
  equal(details.finalReadReason, "tuning_readback_mismatch")
end

tests.alpha2_tree_stabilizer_contract = function()
  local stabilizer = vehicleStabilizer.create({persistentTreeScans = 2})
  local persistent, reason = vehicleStabilizer.observeTreeIssue(stabilizer, "required:/engine")
  equal(persistent, false)
  equal(reason, "tree_issue_transient")
  persistent, reason = vehicleStabilizer.observeTreeIssue(stabilizer, "required:/engine")
  equal(persistent, true)
  equal(reason, "tree_issue_persistent")
  equal(vehicleStabilizer.observeTreeIssue(stabilizer, nil), false)
end

tests.v060_coverage_chaos100_and_slot_identity = function()
  local policy = mutationPolicy.fromSettings({chaos = 100, protectCriticalParts = true})
  equal(mutationPolicy.mutationChance(policy, {depth = 1}, 1), 1)
  equal(mutationPolicy.mutationChance(policy, {depth = 7}, 9), 1)
  local ledger = slotCoverageLedger.create({modelKey = "fixture", configIdentity = {key = "base"}, operationId = "op-a", targetGeneration = 4})
  truthy(slotCoverageLedger.bindContext(ledger, {operationId = "op-a", targetGeneration = 4}))
  truthy(not slotCoverageLedger.bindContext(ledger, {operationId = "op-a", targetGeneration = 5}))
  local scan = {slots = {
    {parentPath = "/front/", path = "/shared/", id = "shared", depth = 2, currentPart = "a", candidates = {"a", "b"}},
    {parentPath = "/rear/", path = "/shared/", id = "shared", depth = 2, currentPart = "c", candidates = {"c"}},
  }}
  slotCoverageLedger.observeScan(ledger, {modelKey = "fixture", configIdentity = {key = "base"}}, scan, 1)
  equal(#ledger.order, 2)
  truthy(ledger.order[1] ~= ledger.order[2])
  slotCoverageLedger.classify(ledger, ledger.order[1], "changed", {eligible = true, selectedByChaos = true})
  slotCoverageLedger.classify(ledger, ledger.order[2], "no_alternative", {eligible = true, selectedByChaos = true})
  slotCoverageLedger.markFinalParts(ledger, { ["/shared/"] = "b" })
  local summary = slotCoverageLedger.summary(ledger)
  equal(summary.slotsEligible, 2)
  equal(summary.slotsSelectedByChaos, 2)
  truthy(slotCoverageLedger.isComplete(ledger))
end

tests.v060_tree_convergence_and_absolute_limits = function()
  local limits = coverageLimits.derive({slotCount = 40, maxDepth = 8})
  truthy(limits.maxTotalPasses > 12)
  truthy(limits.maxTotalPasses <= coverageLimits.DEFAULTS.maxTotalPasses)
  local state = treeConvergence.create(limits, 0)
  truthy(not treeConvergence.observe(state, {signature = "a", discovered = 8, pending = 1, changesApplied = 1}))
  truthy(not treeConvergence.observe(state, {signature = "b", discovered = 9, pending = 0, changesApplied = 0}))
  truthy(not treeConvergence.observe(state, {signature = "b", discovered = 9, pending = 0, changesApplied = 0}))
  truthy(treeConvergence.observe(state, {signature = "b", discovered = 9, pending = 0, changesApplied = 0}))
  equal(coverageLimits.exceeded(limits, {noProgressPasses = limits.maxNoProgressPasses}, 1), "maxNoProgressPasses")
end

tests.v060_coverage_tracks_new_and_disappearing_slots = function()
  local context = {modelKey = "fixture", configIdentity = "base"}
  local ledger = slotCoverageLedger.create(context)
  slotCoverageLedger.observeScan(ledger, context, {slots = {
    {parentPath = "/", path = "/body/", id = "body", depth = 1, currentPart = "a", candidates = {"a", "b"}},
    {parentPath = "/body/", path = "/body/child/", id = "child", depth = 2, currentPart = "x", candidates = {"x", "y"}},
  }}, 1)
  slotCoverageLedger.observeScan(ledger, context, {slots = {
    {parentPath = "/", path = "/body/", id = "body", depth = 1, currentPart = "b", candidates = {"a", "b"}},
    {parentPath = "/body/", path = "/body/new/", id = "new", depth = 6, currentPart = "n", candidates = {"n"}},
  }}, 2)
  local disappeared, newly = 0, 0
  for _, key in ipairs(ledger.order) do
    local entry = ledger.entries[key]
    if entry.status == "disappeared_after_parent_change" then disappeared = disappeared + 1 end
    if entry.newlyDiscovered then newly = newly + 1 end
  end
  equal(disappeared, 1)
  equal(newly, 1)
end

tests.v060_candidate_isolation_proves_only_the_culprit = function()
  local state = candidateIsolation.create({
    {slotPath = "/a/", selectedPart = "a2"},
    {slotPath = "/b/", selectedPart = "b2"},
    {slotPath = "/c/", selectedPart = "c2"},
  }, 20)
  equal(#assert(candidateIsolation.nextBatch(state)), 3)
  equal(candidateIsolation.record(state, false, "batch_failed"), "batch_split")
  equal(#assert(candidateIsolation.nextBatch(state)), 1)
  equal(candidateIsolation.record(state, true), "confirmed")
  equal(#assert(candidateIsolation.nextBatch(state)), 2)
  equal(candidateIsolation.record(state, false, "batch_failed"), "batch_split")
  candidateIsolation.nextBatch(state); candidateIsolation.record(state, true)
  candidateIsolation.nextBatch(state); candidateIsolation.record(state, false, "candidate_failed")
  truthy(candidateIsolation.complete(state))
  equal(#state.confirmed, 2)
  equal(#state.suspects, 1)
  equal(state.suspects[1].slotPath, "/c/")
end

tests.v060_tuning_pipeline_covers_metadata_and_readback = function()
  local variables = {
    boost = {min = 0, max = 1, default = 0.5, step = 0.25, category = "Engine", subCategory = "Boost"},
    fixed = {min = 1, max = 1, default = 1, category = "Engine"},
    hidden = {min = 0, max = 1, hideInUI = true},
    action = {min = 0, max = 1, action = true},
  }
  local values, changes, ledger = tuningPipeline.plan(variables, {boost = 0.5, fixed = 1},
    mutationPolicy.fromSettings({chaos = 100}), rng.new("tuning-v060"), {}, nil, 1)
  equal(#changes, 1)
  truthy(values.boost ~= 0.5)
  tuningCoverageLedger.readBack(ledger, {boost = 0.8}, 1)
  local summary = tuningCoverageLedger.summary(ledger)
  equal(summary.tuningEligible, 1)
  equal(summary.tuningSelectedByChaos, 1)
  equal(summary.tuningFixed, 1)
  equal(summary.tuningClamped, 1)
  truthy(tuningCoverageLedger.isComplete(ledger))
  truthy(tuningCoverageLedger.bindContext(ledger, {operationId = "tuning-op", targetGeneration = 2}))
  truthy(not tuningCoverageLedger.bindContext(ledger, {operationId = "tuning-op", targetGeneration = 3}))
end

tests.v060_tuning_rescan_discovers_only_new_variables = function()
  local policy = mutationPolicy.fromSettings({chaos = 100})
  local variables = {spring = {min = 0, max = 10, default = 5, step = 1, category = "Suspension"}}
  local _, _, ledger = tuningPipeline.plan(variables, {spring = 5}, policy, rng.new("pass-1"), {}, nil, 1)
  variables.nitrous = {min = 0, max = 100, default = 50, step = 10, category = "Powertrain"}
  local _, changes, _, newly = tuningPipeline.plan(variables, {spring = 5, nitrous = 50}, policy,
    rng.new("pass-2"), {onlyNew = true}, ledger, 2)
  equal(#newly, 1)
  equal(newly[1], "nitrous")
  equal(#changes, 1)
  equal(changes[1].name, "nitrous")
end

tests.v063_tuning_metadata_revision_is_reprocessed = function()
  local policy = mutationPolicy.fromSettings({chaos = 100})
  local variables = {boost = {min = 0, max = 1, default = 0.5, step = 0.1, category = "Engine"}}
  local _, first, ledger = tuningPipeline.plan(
    variables, {boost = 0.5}, policy, rng.new("metadata-pass-1"), {}, nil, 1
  )
  equal(#first, 1)
  variables.boost.max = 2
  variables.boost.step = 0.25
  local _, second, updated, newly, changed = tuningPipeline.plan(
    variables, {boost = first[1].selectedValue}, policy, rng.new("metadata-pass-2"),
    {onlyNew = true}, ledger, 2
  )
  equal(#newly, 0)
  equal(#changed, 1)
  equal(changed[1], "boost")
  equal(#second, 1)
  local entry = updated.entries[second[1].identity]
  equal(entry.maximum, 2)
  equal(entry.step, 0.25)
  equal(entry.metadataChangeCount, 1)
end

tests.v063_tuning_signature_detects_fixed_point_and_cycle = function()
  local first = {a = {min = 0, max = 1, default = 0.5}}
  local second = {a = {min = 0, max = 2, default = 0.5}}
  equal(tuningPipeline.snapshotSignature(first), tuningPipeline.snapshotSignature(util.deepCopy(first)))
  truthy(tuningPipeline.snapshotSignature(first) ~= tuningPipeline.snapshotSignature(second))
end

tests.v063_tuning_disappearance_and_nonfinite_metadata_are_classified = function()
  local policy = mutationPolicy.fromSettings({chaos = 100})
  local variables = {
    valid = {min = 0, max = 1, default = 0.5},
    infinite = {min = 0, max = math.huge, default = 1},
    notANumber = {min = 0 / 0, max = 1, default = 0.5},
  }
  local _, changes, ledger = tuningPipeline.plan(
    variables, {valid = 0.5}, policy, rng.new("tuning-disappear"), {}, nil, 1
  )
  equal(#changes, 1)
  tuningCoverageLedger.readBack(ledger, {valid = changes[1].selectedValue}, 1)
  tuningPipeline.plan({}, {}, policy, rng.new("tuning-disappear-2"), {onlyNew = true}, ledger, 2)
  tuningCoverageLedger.readBack(ledger, {}, 2)
  equal(ledger.entries[changes[1].identity].status, "disappeared_after_apply")
  equal(tuningCoverageLedger.summary(ledger).tuningInvalid, 2)
end

tests.v063_combustion_fuel_floor_single_and_multiple_tanks = function()
  local single = energyStorageGuard.plan({
    variables = {['$fuel'] = {name = '$fuel', min = 0, max = 60, default = 60, unit = 'L', title = 'Fuel Volume'}},
    values = {['$fuel'] = 0},
    energyStorages = {{name = 'mainTank', type = 'fuelTank', energyType = 'gasoline', fuelCapacity = 60, startingFuelCapacity = '$fuel'}},
  })
  equal(#single.changes, 1)
  near(single.values['$fuel'], 6)
  equal(single.report.storages[1].classification, 'combustion_fuel')

  local multiple = energyStorageGuard.plan({
    variables = {
      leftLevel = {name = 'leftLevel', min = 0, max = 500, default = 500, unit = 'L', sourcePart = 'left_tank'},
      auxLevel = {name = 'auxLevel', min = 0, max = 500, default = 500, unit = 'L', sourcePart = 'aux_tank'},
    },
    values = {leftLevel = 1, auxLevel = 49},
    energyStorages = {
      {name = 'leftTank', type = 'fuelTank', energyType = 'diesel', fuelCapacity = 500, startingFuelCapacity = 'leftLevel', sourcePart = 'left_tank'},
      {name = 'auxTank', type = 'fuelTank', energyType = 'diesel', fuelCapacity = 500, startingFuelCapacity = 'auxLevel', sourcePart = 'aux_tank'},
    },
  })
  equal(#multiple.changes, 2)
  near(multiple.values.leftLevel, 50)
  near(multiple.values.auxLevel, 50)
  equal(multiple.report.fuelStorageCount, 2)
end

tests.v063_energy_storage_classification_excludes_non_fuel = function()
  equal(energyStorageGuard.classifyStorage({type = 'electricBattery', name = 'mainBattery'}), 'electric_energy')
  equal(energyStorageGuard.classifyStorage({type = 'n2oTank', name = 'mainBottle'}), 'nitrous')
  equal(energyStorageGuard.classifyStorage({type = 'pressureTank', name = 'airTank'}), 'air_pressure')
  equal(energyStorageGuard.classifyStorage({type = 'pressureTank', name = 'hydraulicReservoir'}), 'hydraulic')
  equal(energyStorageGuard.classifyVariable({name = '$n2o_power', title = 'Nitrous Shot', unit = 'kW'}), 'nitrous')
  equal(energyStorageGuard.classifyVariable({name = '$batteryCapacity', unit = 'kWh'}), 'electric_energy')
  equal(energyStorageGuard.classifyVariable({name = '$hydraulicPressure', category = 'Hydraulics'}), 'hydraulic')
end

tests.v063_removed_or_absent_fuel_tank_is_not_applicable = function()
  local plan = energyStorageGuard.plan({
    variables = {battery = {name = 'battery', min = 0, max = 100, unit = 'kWh'}},
    values = {battery = 0},
    energyStorages = {{name = 'battery', type = 'electricBattery', batteryCapacity = 100}},
  })
  truthy(plan.report.notApplicable)
  truthy(plan.report.compliant)
  equal(#plan.changes, 0)
end

tests.v060_paint_coverage_confirms_supported_fields = function()
  local before = {{baseColor = {0, 0, 0, 1}, metallic = 0, roughness = 0.5, clearcoat = 0, clearcoatRoughness = 0.5}}
  local after = {{baseColor = {1, 0, 0, 1}, metallic = 0.8, roughness = 0.2, clearcoat = 1, clearcoatRoughness = 0.1}}
  local ledger = paintCoverageLedger.create(before, function(_, field) return field == "clearcoat" end, true)
  paintCoverageLedger.requested(ledger, before, after, {[1] = true})
  paintCoverageLedger.readBack(ledger, after)
  local summary = paintCoverageLedger.summary(ledger)
  equal(summary.paintLocked, 1)
  equal(summary.paintRejected, 0)
  truthy(summary.paintChanged > 0)
  truthy(paintCoverageLedger.isComplete(ledger))
  truthy(paintCoverageLedger.bindContext(ledger, {operationId = "paint-op", targetGeneration = 8}))
  truthy(not paintCoverageLedger.bindContext(ledger, {operationId = "paint-op", targetGeneration = 9}))
  local unsupported = paintCoverageLedger.create({}, nil, false)
  equal(paintCoverageLedger.summary(unsupported).paintUnsupported, 1)
end

tests.v060_target_identity_tree_separation_contract = function()
  local tracker = vehicleTargetTracker.create({
    token = "op", operationId = "SCR-1", operationGeneration = 1,
    phaseGeneration = 2, targetGeneration = 3, modelKey = "model",
    configKey = "/vehicles/model/base.pc", parts = {["/body/"] = "body_b"},
    startedAt = 0, timeout = 5,
    stabilizer = {minimumFrames = 2, minimumScans = 2, pollInterval = 0},
    treeStabilizer = {minimumFrames = 2, minimumScans = 2, pollInterval = 0},
  })
  local context = {
    operationId = "SCR-1", operationGeneration = 1,
    phaseGeneration = 2, targetGeneration = 3,
  }
  local changing = {
    vehicleId = 7, modelKey = "model", configKey = "/vehicles/model/base.pc",
    parts = {["/body/"] = "body_a"},
  }
  local fingerprintA = vehicleTargetTracker.stateFingerprint(changing)
  vehicleTargetTracker.observe(tracker, "op", changing, 0.1, context)
  local status = vehicleTargetTracker.observe(tracker, "op", changing, 0.2, context)
  equal(status, "waiting")
  truthy(vehicleTargetTracker.summary(tracker, 0.2).identityConfirmed)
  changing.parts["/body/"] = "body_b"
  equal(vehicleTargetTracker.stateFingerprint(changing), fingerprintA)
  status = vehicleTargetTracker.observe(tracker, "op", changing, 0.3, context)
  equal(status, "waiting")
  status = vehicleTargetTracker.observe(tracker, "op", changing, 0.4, context)
  equal(status, "stable")
  local report = vehicleTargetTracker.summary(tracker, 0.4)
  truthy(report.identityConfirmed)
  equal(report.treeStatus, "vehicle_target_stable")
end

tests.v062_target_ownership_precedes_tree_convergence = function()
  local tracker = vehicleTargetTracker.create({
    token = "ownership", operationId = "SCR-own", operationGeneration = 1,
    phaseGeneration = 1, targetGeneration = 1, vehicleId = 42, modelKey = "fixture",
    configKey = "/vehicles/fixture/base.pc", requirePartsReadable = true,
    startedAt = 0, timeout = 5,
    stabilizer = {minimumFrames = 1, minimumScans = 1, pollInterval = 0},
  })
  local status, reason, details = vehicleTargetTracker.observe(tracker, "ownership", {
    vehicleId = 42, modelKey = "fixture", configKey = "/vehicles/fixture/base.pc",
    configIdentity = {path = "/vehicles/fixture/base.pc", key = "base"},
    partsAvailable = false, readStatus = "tree_unavailable",
  }, 0.1, {operationId = "SCR-own", operationGeneration = 1, phaseGeneration = 1, targetGeneration = 1})
  equal(status, "waiting")
  equal(reason, "tree_unavailable")
  truthy(details.identityConfirmed)
  truthy(vehicleTargetTracker.summary(tracker, 0.1).identityConfirmed)
end

tests.v066_critical_repair_is_surgical_and_restores_missing_dependency_parent = function()
  local current = {
    tree = {children = {
      body = {chosenPartName = "body_wild", children = {}},
      accessory = {chosenPartName = "accessory_wild", children = {}},
    }},
    byPath = {
      ["/body/"] = {path = "/body/", keys = {"body"}, currentPart = "body_wild"},
      ["/accessory/"] = {path = "/accessory/", keys = {"accessory"}, currentPart = "accessory_wild"},
    }, slots = {{}, {}},
  }
  local source = {
    byPath = {
      ["/body/"] = {path = "/body/", keys = {"body"}, currentPart = "body_safe"},
      ["/body/engine/"] = {path = "/body/engine/", keys = {"body", "engine"},
        currentPart = "engine_safe", parentPath = "/body/"},
    },
  }
  local plan = assert(criticalRepair.plan(current, source, {
    {slotPath = "/body/engine/", reason = "protected_functional_slot_missing"},
  }, "last_accepted_generated_result"))
  equal(#plan.repairs, 1)
  equal(plan.repairs[1].slotPath, "/body/")
  equal(plan.repairs[1].requestedSlotPath, "/body/engine/")
  equal(plan.tree.children.body.chosenPartName, "body_safe")
  equal(plan.tree.children.accessory.chosenPartName, "accessory_wild")
end

tests.v066_critical_repair_failure_is_explicit_before_full_recovery = function()
  local plan, reason, details = criticalRepair.plan(
    {tree = {children = {}}, byPath = {}, slots = {}},
    {byPath = {}}, {{slotPath = "/missing/"}}, "clean_candidate_baseline"
  )
  equal(plan, nil); equal(reason, "critical_repair_dependency_unresolved")
  equal(details.unresolved[1].reason, "repair_source_part_unavailable")
end

tests.v066_safety_precedence_protects_structural_role_but_accepts_optional_missing = function()
  local baselineTree = {children = {engine = {
    id = "engine", path = "/engine/", chosenPartName = "engine_a",
    suitablePartNames = {"engine_a"}, children = {},
  }, trim = {
    id = "trim", path = "/trim/", chosenPartName = "trim_a",
    suitablePartNames = {"trim_a"}, children = {},
  }}}
  local metadata = { ["/engine/"] = {candidateMetadata = {
    engine_a = {roles = {"propulsion_combustion", "power_path"}, heuristic = false},
  }}}
  local baselineScan = assert(slotScanner.scan(baselineTree, metadata))
  local currentTree = util.deepCopy(baselineTree)
  currentTree.children.engine.chosenPartName = ""
  currentTree.children.trim.chosenPartName = ""
  local currentScan = assert(slotScanner.scan(currentTree, metadata))
  local baselineGraph = validator.buildGraph(baselineScan, {type = "Car"}, {allowMissingParts = true})
  local currentGraph = validator.buildGraph(currentScan, {type = "Car"}, {allowMissingParts = true})
  local protected = validator.validateGraph(currentGraph, baselineGraph, true)
  truthy(not protected.valid)
  truthy(protected.failures[1].slotPath == "/engine/" or protected.failures[2] and protected.failures[2].slotPath == "/engine/")
  local permissive = validator.validateGraph(currentGraph, baselineGraph, false)
  truthy(permissive.valid)
  equal(#permissive.missingParts, 2)
end

tests.v079_generic_balanced_dependencies_cover_ice_ev_control_and_nested_slots = function()
  local function fixture(currentPart, candidates)
    return {
      id = "generic_slot", description = "", currentPart = currentPart,
      candidates = candidates, allowTypes = {}, depth = 2,
    }
  end
  local ice = fixture("mod_engine_internals", {"mod_engine_internals", "mod_longblock", "decorative_cover"})
  truthy(validator.validateSelection(ice, "mod_longblock", true))
  local rejected, rejectedReason = validator.validateSelection(ice, "decorative_cover", true)
  equal(rejected, false); equal(rejectedReason, "safety_evidence_unproven:propulsion_combustion")
  local ev = fixture("custom_electricmotor", {"custom_electricmotor", "custom_tractionmotor"})
  truthy(validator.validateSelection(ev, "custom_tractionmotor", true))
  local control = fixture("custom_controller", {"custom_controller", "custom_ecu"})
  truthy(validator.validateSelection(control, "custom_ecu", true))
  local nested = fixture("custom_oilpan", {"custom_oilpan", "custom_lubrication"})
  truthy(validator.validateSelection(nested, "custom_lubrication", true))
end

tests.v066_candidate_classification_matrix_is_explicit = function()
  equal(validator.candidateClassification({isProp = true}, {}, {slotCount = 1}), "prop")
  equal(validator.candidateClassification({isTrailer = true}, {}, {slotCount = 1}), "trailer")
  equal(validator.candidateClassification({intentionalNonDrivable = true}, {}, {slotCount = 1}), "intentional_non_drivable_shell")
  equal(validator.candidateClassification({}, {propulsion_combustion = true}, {slotCount = 1}), "drivable_combustion")
  equal(validator.candidateClassification({}, {propulsion_electric = true}, {slotCount = 1}), "drivable_electric")
  equal(validator.candidateClassification({}, {propulsion_combustion = true, propulsion_electric = true}, {slotCount = 1}), "drivable_hybrid")
  equal(validator.candidateClassification({type = "Car"}, {}, {slotCount = 1}), "unknown")
end

tests.v079_cleanup_fails_closed_for_accepted_slots_without_proven_binding = function()
  local lineup = assert(raceManager.create({count = 2, episodeSeed = "v079-cleanup-missing"}))
  local competitor = lineup.competitors[1]
  competitor.status = "ready_with_warnings"
  competitor.currentVehicleId = nil
  competitor.managedHandle = nil
  local classification, reason = raceManager.cleanupClassification(
    lineup, competitor, managedVehicleRegistry.create(4), function() return false end
  )
  equal(classification, "UNKNOWN_BINDING")
  equal(reason, "race_cleanup_binding_missing")
  equal(raceManager.summary(lineup).ready, 0)
end

-- Seen live in 0.41: a different engine or bumper has other nested slots, and
-- every Race slot was refused as undrivable because the old ones were gone.
tests.v080_slots_of_a_replaced_parent_are_not_lost_functional_parts = function()
  local function slot(path, parentPath, part, extra)
    local value = {
      path = path, id = path:match("([^/]+)/$"), parentPath = parentPath, currentPart = part,
      candidates = {part ~= "" and part or "any"}, allowTypes = {}, depth = parentPath and 2 or 1,
    }
    for key, item in pairs(extra or {}) do value[key] = item end
    return value
  end
  local engine = {candidateMetadata = {
    engine_v8 = {roles = {"propulsion_combustion", "power_path"}}, engine_i4 = {roles = {"propulsion_combustion", "power_path"}},
  }}
  local before = {slots = {
    slot("/body/", nil, "body", {coreSlot = true}),
    slot("/body/engine/", "/body/", "engine_v8", engine),
    slot("/body/engine/header_v8/", "/body/engine/", "header_v8", {coreSlot = true}),
    slot("/body/bumper/", "/body/", "bumper_a"),
    slot("/body/bumper/trim/", "/body/bumper/", "trim_a", {declaredRequired = true}),
  }}
  local baseline = validator.buildGraph(before, {type = "Car"}, {})
  local function validate(slots) return validator.validateGraph(validator.buildGraph({slots = slots}, {type = "Car"}, {}), baseline, true) end
  local body = before.slots[1]
  local replaced = validate({
    body, slot("/body/engine/", "/body/", "engine_i4", engine), slot("/body/bumper/", "/body/", "bumper_b"),
  })
  equal(#replaced.failures, 0); equal(replaced.decision, "VALID")

  -- An emptied slot, or an engine that is really gone, still fails.
  local emptied = validate({body, before.slots[2], slot("/body/engine/header_v8/", "/body/engine/", "", {coreSlot = true}),
    before.slots[4], before.slots[5]})
  equal(emptied.valid, false)
  local noEngine = validate({body, slot("/body/engine/", "/body/", "", engine), before.slots[4], before.slots[5]})
  equal(noEngine.valid, false)

  -- A nested core slot for which the content ships no part cannot be filled by anyone.
  local unfillable = validate({body, before.slots[2], before.slots[3], before.slots[4], before.slots[5],
    slot("/body/bumper/cover/", "/body/bumper/", "", {coreSlot = true, candidates = {}})})
  equal(#unfillable.failures, 0)
end

tests.v080_reversed_official_tuning_ranges_stay_usable = function()
  local variables = {["$toe_F"] = {min = 1.02, max = 0.98, default = 1, step = 0.001, category = "Wheel Alignment"}}
  local variable = tuningPipeline.normalize("$toe_F", variables["$toe_F"], {["$toe_F"] = 1.01})
  equal(variable.status, "eligible"); equal(variable.minimum, 0.98); equal(variable.maximum, 1.02); equal(variable.current, 1.01)
  local records = vehicleDNANormalizer.normalizeTuning(variables, {["$toe_F"] = 1.01})
  equal(records[1].minimum, 0.98); equal(records[1].maximum, 1.02)
end

tests.v080_changed_slots_are_counted_after_every_rescan = function()
  local ledger = slotCoverageLedger.create()
  local context = {}
  local function scan(part) return {slots = {{path = "/body/hood/", id = "hood", currentPart = part, candidates = {"a", "b"}}}} end
  slotCoverageLedger.observeScan(ledger, context, scan("a"), 1)
  slotCoverageLedger.classify(ledger, ledger.order[1], "attempted")
  slotCoverageLedger.observeScan(ledger, context, scan("b"), 2)
  slotCoverageLedger.markFinalParts(ledger, {["/body/hood/"] = "b"})
  equal(slotCoverageLedger.summary(ledger).slotsChanged, 1)
end

-- Live 0.41 finding: a Vivace EV that received a combustion engine was refused for
-- "missing" its electric propulsion.
tests.v080_another_kind_of_propulsion_is_not_a_missing_role = function()
  local baseline = {nodes = {}, roles = {propulsion_other = 1, steering = 1}, requiredRoles = {propulsion_other = 1, steering = 1}}
  local function failures(roles)
    return validator.validateGraph({nodes = {}, missingParts = {}, missingRequired = {}, roles = roles}, baseline, false).failures
  end
  equal(#failures({propulsion_combustion = 1, steering = 1}), 0)
  equal(failures({steering = 1})[1].role, "propulsion_other")
  equal(failures({propulsion_combustion = 1})[1].role, "steering")
end

return tests
