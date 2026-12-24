local S = require("tests/lua/support")
local alpha2State = S.alpha2State
local alpha2Tracker = S.alpha2Tracker
local assert = S.assert
local capabilities = S.capabilities
local configSelector = S.configSelector
local configVerification = S.configVerification
local contentIndex = S.contentIndex
local domainOperations = S.domainOperations
local equal = S.equal
local fixtures = S.fixtures
local fullMutationPolicy = S.fullMutationPolicy
local graphFixture = S.graphFixture
local mutationEngine = S.mutationEngine
local near = S.near
local pathIdentity = S.pathIdentity
local registryReadiness = S.registryReadiness
local rng = S.rng
local scriptedGenerator = S.scriptedGenerator
local slotScanner = S.slotScanner
local timeSource = S.timeSource
local truthy = S.truthy
local util = S.util
local validator = S.validator
local vehicleIdentity = S.vehicleIdentity
local vehicleTargetTracker = S.vehicleTargetTracker

local raceManager = S.raceManager
local tests = {}

tests.weighted_selection = function()
  local generator = rng.new("weights")
  for _ = 1, 40 do equal(generator:weightedChoice({"never", "always"}, {0, 1}), "always") end
end

tests.anti_repeat_selection = function()
  local generator = rng.new("anti-repeat")
  local model = configSelector.selectModel({{key = "a"}, {key = "b"}}, generator, {"a"})
  equal(model.key, "b")
  local config = configSelector.select({
    {modelKey = "a", key = "one"},
    {modelKey = "a", key = "two"},
  }, generator, {"a/one"})
  equal(config.key, "two")
  -- Everything recent falls back to the whole pool, with the same single draw
  -- a direct choice would make, so seeds keep reproducing the same vehicle.
  local pool = {{key = "a"}, {key = "b"}, {key = "c"}}
  equal(configSelector.selectModel(pool, rng.new("seeded"), {"a", "b", "c"}).key, rng.new("seeded"):choice(pool).key)
  local empty, reason = configSelector.selectModel({}, generator, {})
  equal(empty, nil); equal(reason, "no_eligible_vehicles")
  equal(select(2, configSelector.select({}, generator, {})), "no_eligible_configurations")
end

tests.session_blacklist_threshold = function()
  local index = contentIndex.create()
  local count, blocked = contentIndex.recordFailure(index, "config", "car/base")
  equal(count, 1)
  equal(blocked, false)
  contentIndex.recordFailure(index, "config", "car/base")
  count, blocked = contentIndex.recordFailure(index, "config", "car/base")
  equal(count, 3)
  equal(blocked, true)
end

tests.mod_config_pack_filtering = function()
  local index = contentIndex.create()
  local ok = contentIndex.build(index, {
    {key = "official_car", Name = "Official Car", Source = "BeamNG - Official", Type = "Car"},
  }, {
    {model_key = "official_car", key = "mod_config", Source = "A Config Pack", modID = "pack", pcFilename = "/vehicles/official_car/mod_config.pc"},
    {model_key = "official_car", key = "official_config", Source = "BeamNG - Official", pcFilename = "/vehicles/official_car/official_config.pc"},
  }, 1, 0.1)
  truthy(ok)
  local models = contentIndex.eligibleModels(index, {
    contentFilter = "mods", includeAutomation = true, includeTrailers = true, includeProps = true,
  })
  equal(#models, 1)
  equal(#models[1].configs, 1)
  equal(models[1].configs[1].key, "mod_config")
end

tests.stable_path_order_is_deterministic = function()
  local scan = assert(slotScanner.scan(fixtures.nestedTree, {}))
  for index = 2, #scan.slots do
    local previous, current = scan.slots[index - 1], scan.slots[index]
    truthy(previous.depth < current.depth or previous.depth == current.depth and previous.path <= current.path)
  end
  local again = assert(slotScanner.scan(util.deepCopy(fixtures.nestedTree), {}))
  equal(scan.signature, again.signature)
end

tests.part_blacklist_is_applied = function()
  local index = contentIndex.create()
  local context = {modelKey = "car", slotPath = "/wheel/", candidate = "bad_wheel"}
  for _ = 1, 3 do contentIndex.recordFailure(index, "part", context, {code = "parts_reload_timeout"}) end
  truthy(contentIndex.isBlacklisted(index, "part", context))
end

tests.full_random_part_failure_does_not_blacklist_base_config = function()
  local index = contentIndex.create()
  local part = {modelKey = "car", slotPath = "/engine/", candidate = "engine_bad"}
  for _ = 1, 3 do contentIndex.recordFailure(index, "part", part, {code = "parts_apply_rejected"}) end
  equal(contentIndex.isBlacklisted(index, "config", {modelKey = "car", configKey = "base"}), false)
end

tests.spawn_failure_blacklists_configuration_only = function()
  local index = contentIndex.create()
  local config = {modelKey = "car", configKey = "base"}
  for _ = 1, 3 do contentIndex.recordFailure(index, "config", config, {code = "vehicle_replace_rejected"}) end
  truthy(contentIndex.isBlacklisted(index, "config", config))
  equal(contentIndex.blacklistCounts(index).part, 0)
end

tests.reindex_clears_all_session_blacklists = function()
  local index = contentIndex.create()
  for _ = 1, 3 do contentIndex.recordFailure(index, "model", {modelKey = "bad"}, {code = "spawn"}) end
  for _ = 1, 3 do contentIndex.recordFailure(index, "part", {modelKey = "bad", slotPath = "/x/", candidate = "x"}, {code = "parts"}) end
  contentIndex.clearFailures(index)
  equal(contentIndex.blacklistCounts(index).total, 0)
  equal(index.lastBlocked, nil)
end

tests.unknown_source_remains_unknown = function()
  equal(contentIndex.sourceKind({Source = "Community Label"}), "unknown")
  local model = contentIndex.normalizeModel({key = "official_parent", Source = "BeamNG - Official"})
  local config = contentIndex.normalizeConfig({model_key = "official_parent", key = "missing_source"}, {
    official_parent = model,
  })
  equal(config.sourceKind, "unknown")
  equal(config.sourceLabel, "Unknown")
end

tests.mod_id_overrides_official_parent_model = function()
  local index = contentIndex.create()
  contentIndex.build(index, {{key = "car", Source = "BeamNG - Official"}}, {
    {model_key = "car", key = "pack", modID = "pack", Source = "Pack"},
  })
  equal(index.allConfigs[1].sourceKind, "mod")
end

tests.user_saved_config_is_user = function()
  equal(contentIndex.sourceKind({Source = "Custom"}), "user")
  equal(contentIndex.sourceKind({player = true}), "user")
end

tests.official_aliases_are_explicit = function()
  equal(contentIndex.sourceKind({Source = "BeamNG - Official"}), "official")
  equal(contentIndex.sourceKind({Source = "Official"}), "official")
  equal(contentIndex.sourceKind({Source = "Official-ish"}), "unknown")
end

tests.arbitrary_nonempty_source_is_not_mod = function()
  equal(contentIndex.sourceKind({Source = "An Arbitrary Pack Name"}), "unknown")
end

tests.unknown_filter_behavior_is_documented = function()
  local index = contentIndex.create()
  contentIndex.build(index, fixtures.models, fixtures.configs)
  local base = {includeAutomation = true, includeTrailers = true, includeProps = true}
  local everything = contentIndex.eligibleConfigs(index, util.shallowMerge(base, {contentFilter = "everything"}))
  local mods = contentIndex.eligibleConfigs(index, util.shallowMerge(base, {contentFilter = "mods"}))
  local foundUnknown, modHasUnknown = false, false
  for _, config in ipairs(everything) do if config.sourceKind == "unknown" then foundUnknown = true end end
  for _, config in ipairs(mods) do if config.sourceKind == "unknown" then modHasUnknown = true end end
  truthy(foundUnknown)
  equal(modHasUnknown, false)
end

tests.automation_detection_uses_evidence = function()
  equal(contentIndex.normalizeModel({key = "automation_named_only", Type = "Car"}).isAutomation, false)
  equal(contentIndex.normalizeModel({key = "fixture", Type = "Automation"}).isAutomation, true)
end

tests.missing_registry_disables_random_config = function()
  local value = capabilities.derive({vehicleRegistry = false, vehicleReplace = true, lifecycleConfirmation = true})
  equal(value.randomConfig, false)
end

tests.suspect_entries_affect_selection_policy = function()
  local index = contentIndex.create()
  local context = {modelKey = "car", slotPath = "/slot/", candidate = "suspect", suspectBatch = true, batchSize = 2}
  for attempt = 1, 2 do
    context.batchFingerprint = "different-" .. attempt
    contentIndex.recordFailure(index, "part", context, {code = "parts_reload_timeout", timestamp = attempt})
  end
  local allowed, reason = contentIndex.isCandidateEligible(index, context)
  equal(allowed, false)
  equal(reason, "candidate_suspect_suppressed")
  equal(contentIndex.isBlacklisted(index, "part", context), false)
end

tests.suspect_memory_is_bounded = function()
  local index = contentIndex.create()
  for value = 1, contentIndex.suspectLimits.records + 25 do
    contentIndex.recordFailure(index, "part", {
      modelKey = "car", slotPath = "/slot/", candidate = "part" .. value,
      suspectBatch = true, batchSize = 2, batchFingerprint = "batch" .. value, timestamp = value,
    }, {code = "parts_reload_timeout", timestamp = value})
  end
  truthy(contentIndex.suspectCount(index) <= contentIndex.suspectLimits.records)
end

tests.reindex_clears_suspects = function()
  local index = contentIndex.create()
  contentIndex.recordFailure(index, "part", {
    modelKey = "car", slotPath = "/slot/", candidate = "part", suspectBatch = true,
    batchSize = 2, batchFingerprint = "batch",
  }, {code = "parts_reload_timeout"})
  contentIndex.clearFailures(index)
  equal(contentIndex.suspectCount(index), 0)
  equal(index.lastSuspect, nil)
end

tests.external_mod_config_uses_confirmed_path_ownership = function()
  local model = contentIndex.normalizeModel({key = "external", Source = "Unknown"})
  local config = contentIndex.normalizeConfig({
    model_key = "external", key = "base", pcFilename = "/vehicles/external/base.pc",
    pathOwnership = {kind = "mod", modID = "external", sourceLabel = "External Pack", strategy = "core_modmanager.getModFromPath"},
  }, {external = model})
  equal(config.sourceKind, "mod")
  equal(config.sourceStrategy, "core_modmanager.getModFromPath")
end

tests.official_parent_with_mod_config_remains_mod = function()
  local model = contentIndex.normalizeModel({key = "official", Source = "BeamNG - Official"})
  local config = contentIndex.normalizeConfig({
    model_key = "official", key = "pack",
    pathOwnership = {kind = "mod", modID = "pack", sourceLabel = "Pack"},
  }, {official = model})
  equal(config.sourceKind, "mod")
end

tests.mod_parent_without_config_evidence_stays_unknown = function()
  local model = contentIndex.normalizeModel({key = "modcar", modID = "vehicle_mod"})
  local config = contentIndex.normalizeConfig({model_key = "modcar", key = "base"}, {modcar = model})
  equal(config.sourceKind, "unknown")
end

tests.arbitrary_brand_name_is_not_mod_evidence = function()
  equal(contentIndex.sourceKind({Brand = "Community Customs", Source = "Unknown"}), "unknown")
end

tests.repository_and_external_mods_share_same_registry_path = function()
  local repository = {pathOwnership = {kind = "mod", modID = "repo"}}
  local external = {pathOwnership = {kind = "mod", modName = "forum_zip"}}
  equal(contentIndex.sourceKind(repository), contentIndex.sourceKind(external))
  equal(contentIndex.sourceKind(repository), "mod")
end

tests.unknown_is_not_promoted_without_proof = function()
  equal(contentIndex.sourceKind({Source = "A Cool Author", pcFilename = "/vehicles/car/base.pc"}), "unknown")
end

tests.filename_verification_works = function()
  local expected = configVerification.expectation({modelKey = "car", key = "base", path = "/vehicles/car/base.pc"})
  local verified, _, details = configVerification.verify(expected, {
    modelKey = "car", configIdentity = {path = "/vehicles/car/base.pc"},
  })
  truthy(verified)
  equal(details.strategy, "filename")
end

tests.user_config_verifies_without_standard_filename = function()
  local expected = configVerification.expectation({modelKey = "car", key = "my setup", path = "settings/vehicles/car/my setup"})
  truthy(configVerification.verify(expected, {
    modelKey = "car", configIdentity = {path = "\\settings\\vehicles\\car\\my setup.pc"},
  }))
end

tests.generated_config_uses_state_signature = function()
  local generated = {parts = {engine = "engine_a", body = "body_a"}, vars = {boost = 0.5}}
  local expected = configVerification.expectation({modelKey = "car", raw = {loadedConfig = generated}}, generated)
  local verified, _, details = configVerification.verify(expected, {
    modelKey = "car", configIdentity = {signature = configVerification.signature(generated)},
  })
  truthy(verified)
  equal(details.strategy, "state_signature")
end

tests.unusual_mod_path_normalizes_correctly = function()
  equal(
    configVerification.normalizePath("mods\\unpacked\\Pack\\vehicles\\Car\\Config"),
    "/mods/unpacked/pack/vehicles/car/config.pc"
  )
end

tests.unverified_config_identity_is_not_claimed = function()
  local expected = configVerification.expectation({modelKey = "car", key = "base", path = "/vehicles/car/base.pc"})
  local verified, reason, details = configVerification.verify(expected, {modelKey = "car"})
  equal(verified, false)
  equal(reason, "config_identity_unverified")
  equal(details.identityConfirmed, false)
end

tests.current_part_source_is_preserved_separately = function()
  local tree = {children = {slot = {id = "slot", path = "/slot/", chosenPartName = "a", suitablePartNames = {"a", "b"}, children = {}}}}
  local scan = assert(slotScanner.scan(tree, { ["/slot/"] = {candidateMetadata = {
    a = {sourceKind = "official", sourceLabel = "Official"}, b = {sourceKind = "mod", sourceLabel = "Mod"},
  }}}))
  local _, decisions = mutationEngine.plan(scan, nil, fullMutationPolicy(false), scriptedGenerator({true}))
  equal(decisions[1].previousSource.sourceKind, "official")
  equal(decisions[1].selectedSource.sourceKind, "mod")
end

tests.unknown_vehicle_uses_conservative_fallback = function()
  local unknown = graphFixture("unknown", {power_path = 1})
  local result = validator.validateGraph(unknown, unknown, true)
  equal(result.status, "uncertain")
  truthy(result.valid)
end

tests.large_registry_fixture_is_deterministic = function()
  local models, configs = {}, {}
  for modelIndex = 1, 250 do
    local modelKey = string.format("model_%03d", modelIndex)
    models[modelKey] = {key = modelKey, Source = "BeamNG - Official", Type = "Car"}
    for configIndex = 1, 20 do
      local key = string.format("config_%03d_%02d", modelIndex, configIndex)
      configs[key] = {model_key = modelKey, key = key, Source = "BeamNG - Official"}
    end
  end
  local left, right = contentIndex.create(), contentIndex.create()
  contentIndex.build(left, models, configs, 1, 0)
  contentIndex.build(right, models, configs, 1, 0)
  equal(#left.models, 250)
  equal(#left.allConfigs, 5000)
  equal(left.allConfigs[4321].key, right.allConfigs[4321].key)
end

tests.config_paths_are_normalized_across_supported_forms = function()
  local expected = "/vehicles/fixture/base.pc"
  for _, value in ipairs({
    "vehicles/fixture/base", "/VEHICLES/FIXTURE/BASE.PC", "\\vehicles\\fixture\\base.pc",
    "//vehicles///fixture//base.pc",
  }) do equal(configVerification.normalizePath(value), expected) end
end

tests.config_resolution_is_model_scoped = function()
  local config, strategy = configVerification.resolveRegistryConfig("model_b", nil, "shared", nil, {
    {modelKey = "model_a", key = "shared", path = "/vehicles/model_a/shared.pc"},
    {modelKey = "model_b", key = "shared", path = "/vehicles/model_b/shared.pc"},
  })
  equal(config.modelKey, "model_b")
  equal(strategy, "model_scoped_key")
end

tests.v064_optional_and_unproven_mod_absence_are_nonfatal = function()
  local tree = {children = {
    optional = {id = "optional", path = "/optional/", chosenPartName = "", children = {}},
    modHint = {id = "modHint", path = "/modHint/", chosenPartName = "", children = {}},
  }}
  local scan = assert(slotScanner.scan(tree, {
    ["/modHint/"] = {required = true, description = "non-standard mod hint"},
  }))
  local graph = validator.buildGraph(scan, {type = "Car"}, {allowMissingParts = true})
  local result = validator.validateGraph(graph, graph, true)
  truthy(result.valid)
  equal(#result.missingParts, 2)
  equal(result.missingParts[1].classification, "mod_metadata_required_unproven")
  equal(result.missingParts[2].classification, "optional_missing_allowed")
  equal(result.status, "uncertain")
  equal(#result.failures, 0)
end

-- Owner finding in 0.8.0: every Scramble with missing parts allowed ended "with a verification warning".
tests.v081_a_part_the_player_allowed_to_go_is_not_a_warning = function()
  local function graph(part, allow)
    local scan = assert(slotScanner.scan({children = {
      optional = {id = "optional", path = "/optional/", chosenPartName = part, children = {}},
    }}, {["/optional/"] = {}}))
    return validator.buildGraph(scan, {type = "Car"}, {allowMissingParts = allow})
  end
  local allowed = validator.validateGraph(graph("", true), graph("spoiler", true), false)
  equal(#allowed.warnings, 0); equal(#allowed.missingParts, 1)
  local refused = validator.validateGraph(graph("", false), graph("spoiler", false), false)
  equal(refused.warnings[1].reason, "optional_missing")
end

tests.alpha2_tracker_switch_classification_contract = function()
  local tracker = alpha2Tracker({returnedVehicleId = 2})
  vehicleTargetTracker.onSwitched(tracker, 2, 99, 1, false)
  local status = vehicleTargetTracker.observe(tracker, "alpha2-token", alpha2State(2), 0.1)
  equal(status, "waiting")
  vehicleTargetTracker.onSwitched(tracker, 2, 99, 0, false)
  status = vehicleTargetTracker.observe(tracker, "alpha2-token", alpha2State(99, "unrelated"), 0.2)
  equal(status, "cancelled")
end

tests.v060_pause_time_sources_contract = function()
  local now = 0
  local clocks = timeSource.create(function() return now end)
  now = 0.1
  timeSource.sample(clocks, 0.1, 0, 0.1, true, now)
  equal(clocks.realMonotonicTime, 0.1)
  equal(clocks.simulationTime, 0)
  equal(clocks.realDelta, 0.1)
  equal(clocks.simulationDelta, 0)
  equal(clocks.frameCounter, 1)
  truthy(clocks.paused)

  now = 0.2
  timeSource.sample(clocks, 0.1, 0.025, 0.1, false, now)
  near(clocks.simulationTime, 0.025, 1e-8)
  near(clocks.slowMotionRatio, 0.25, 1e-8)
  truthy(not clocks.paused)

  now = 0.3
  timeSource.sample(clocks, 0.1, 1 / 60, 0.1, true, now)
  truthy(clocks.paused)
  truthy(clocks.simulationDelta > 0)
  equal(clocks.frameCounter, 3)
end

tests.v068_paths_preserve_physical_case_and_reject_traversal = function()
  local identity = pathIdentity.create("mods\\unpacked\\Pack\\vehicles\\Car\\Config.PC")
  equal(identity.physicalPathExact, "/mods/unpacked/Pack/vehicles/Car/Config.PC")
  equal(identity.comparisonPathNormalized, "/mods/unpacked/pack/vehicles/car/config.pc")
  equal(identity.basenameKey, "config")
  equal(configVerification.normalizePath(identity.physicalPathExact), identity.comparisonPathNormalized)
  equal(pathIdentity.physical("/vehicles/Car/../Evil.pc"), nil)
  equal(pathIdentity.physical("C:/outside/config.pc"), nil)
  equal(pathIdentity.physical("https://outside/config.pc"), nil)
end

tests.v068_registry_readiness_is_bounded_and_atomic_index_is_preserved = function()
  local state = registryReadiness.create({retryInterval = 0.5, timeout = 2, maxAttempts = 3})
  registryReadiness.begin(state, 10, "test")
  truthy(registryReadiness.due(state, 10))
  equal(registryReadiness.observe(state, {modelsReady = true, configsReady = false, modelCount = 2}, 10), "partial")
  equal(state.nextAttemptAt, 10.5)
  equal(registryReadiness.observe(state, {modelsReady = false, configsReady = false}, 10.5), "warming_up")
  equal(registryReadiness.observe(state, {modelsReady = false, configsReady = false}, 11), "failed_confirmed")
  truthy(not registryReadiness.due(state, 20))

  local index = contentIndex.create()
  truthy(contentIndex.build(index, {{key = "Car"}}, {{model_key = "Car", key = "Base", pcFilename = "/vehicles/Car/Base.pc"}}, 1, 0))
  local original = index.allConfigs[1]
  equal(original.physicalPathExact, "/vehicles/Car/Base.pc")
  equal(original.comparisonPathNormalized, "/vehicles/car/base.pc")
  local rebuilt, counts = contentIndex.build(index, {}, {}, 2, 0)
  equal(rebuilt, false)
  equal(counts.cachePreserved, true)
  equal(index.allConfigs[1].technicalId, original.technicalId)
  equal(index.allConfigs[1].physicalPathExact, "/vehicles/Car/Base.pc")
end

tests.v068_temporary_failures_never_blacklist_catalog_content = function()
  for _, reason in ipairs({"DENIED_LOW_MEMORY", "DENIED_NO_SPACE", "TEMPORARY_REGISTRY", "UNKNOWN_FAILURE", "vehicle_destroyed"}) do
    local index = contentIndex.create()
    for _ = 1, 6 do
      local count, blocked = contentIndex.recordFailure(index, "config", {
        modelKey = "car", configKey = "base",
      }, {code = "vehicle_replace_rejected", context = {spawnOutcomeReason = reason}})
      equal(count, 0)
      equal(blocked, false)
    end
    equal(contentIndex.blacklistCounts(index).total, 0)
    equal(index.lastQuarantine.reason, reason)
  end
  local domains = domainOperations.create()
  local context = assert(domainOperations.begin(domains, {domain = "chaos", action = "randomConfig"}))
  for _, reason in ipairs({"DENIED_LOW_MEMORY", "DENIED_NO_SPACE", "TEMPORARY_REGISTRY", "UNKNOWN_FAILURE"}) do
    local quarantined, why = domainOperations.quarantine(domains, context, "car", "base", reason, 1)
    equal(quarantined, false)
    equal(why, "condition_not_catalog_quarantinable")
  end
end

tests.v075_vehicle_identity_authority_is_bounded = function()
  local localIdentity = vehicleIdentity.normalize({
    environment = "multiplayer_compatible", localVehicleId = 7,
    ownerPlayerId = "local", networkVehicleId = "net-7", authority = "LOCAL",
  })
  local remoteIdentity = vehicleIdentity.normalize({
    environment = "multiplayer_compatible", localVehicleId = 7,
    ownerPlayerId = "remote", networkVehicleId = "net-7", authority = "REMOTE",
  })
  truthy(not vehicleIdentity.same(localIdentity, remoteIdentity))
  truthy(vehicleIdentity.canMutate(localIdentity))
  truthy(not vehicleIdentity.canMutate(remoteIdentity))

  truthy(vehicleIdentity.canMutate(vehicleIdentity.normalize({
    environment = "beammp", localVehicleId = 8, authority = "SERVER_GRANTED",
  })))
  truthy(not vehicleIdentity.canCleanup(vehicleIdentity.normalize({
    environment = "beammp", localVehicleId = 9, authority = "UNKNOWN",
  })))
  local ownershipState = domainOperations.create()
  local denied, deniedReason = domainOperations.ownVehicle(ownershipState, 7, {
    domain = "race", operationId = "remote-fixture", generation = 1,
    role = "race_candidate", managed = true, identity = remoteIdentity,
  })
  equal(denied, false)
  equal(deniedReason, "vehicle_authority_not_mutable")

end

-- Field names and values as BeamNG 0.41 writes them in info.json/info_*.json.
tests.v080_real_registry_fields_drive_the_pools = function()
  local function model(key, kind, extra)
    return util.shallowMerge({key = key, Name = key, Type = kind, Source = "BeamNG - Official"}, extra or {})
  end
  local function config(modelKey, key, extra)
    return util.shallowMerge({model_key = modelKey, key = key, Configuration = key, Source = "BeamNG - Official",
      pcFilename = "/vehicles/" .. modelKey .. "/" .. key .. ".pc"}, extra or {})
  end
  local index = contentIndex.create()
  truthy(contentIndex.build(index, {
    model("coupe", "Car", {["Derby Class"] = "Sports Car", ["Body Style"] = "Coupe"}),
    model("semi", "Truck", {["Derby Class"] = "Heavy Truck"}),
    model("haul", "Heavy Machinery", {["Derby Class"] = "Heavy Truck"}),
    model("stand_in", "Traffic", {isAuxiliary = true}), model("test_rig", "Debug"),
    model("walker", "Car", {isAuxiliary = true}), model("crusher", "Trailer"),
  }, {
    config("coupe", "sport", {["Config Type"] = "Factory", ["Fuel Type"] = "Gasoline", Drivetrain = "RWD"}),
    config("coupe", "wagon", {["Config Type"] = "Custom", ["Body Style"] = "Wagon", ["Fuel Type"] = "Diesel"}),
    config("semi", "tractor"), config("semi", "frame_only", {isAuxiliary = true}),
    config("semi", "box", {Type = "Trailer"}),
    config("haul", "standard"), config("stand_in", "sedan", {Type = "PropTraffic"}),
    config("test_rig", "base"), config("walker", "base"), config("crusher", "base"),
  }, 1, 0.1))
  local function keys(settings)
    local result = {}
    for _, item in ipairs(contentIndex.eligibleConfigs(index, util.shallowMerge({contentFilter = "everything"}, settings))) do
      result[#result + 1] = item.modelKey .. "/" .. item.key
    end
    return table.concat(result, " ")
  end
  equal(keys({}), "coupe/sport coupe/wagon haul/standard semi/tractor")
  equal(keys({includeTrailers = true, includeProps = true, includeAutomation = true}),
    "coupe/sport coupe/wagon crusher/base haul/standard semi/box semi/tractor")

  local models = contentIndex.eligibleModels(index, {contentFilter = "everything"})
  local sport, wagon = models[1].configs[1], models[1].configs[2]
  equal(sport.isStock, true); equal(wagon.isStock, false)
  local traits = raceManager.verifiedTraits(models[1], wagon)
  equal(traits.vehicleClass, "Sports Car"); equal(traits.bodyType, "Wagon")
  equal(traits.propulsion, "Diesel"); equal(traits.drivetrain, nil); equal(traits.family, "coupe")
  equal(raceManager.verifiedTraits(models[1], sport).bodyType, "Coupe")

  local function racers(preset)
    local result = {}
    for _, item in ipairs(raceManager.filterModels(models, raceManager.presetOptions(preset), {})) do
      result[#result + 1] = item.key
    end
    return table.concat(result, " ")
  end
  equal(racers("Balanced"), "coupe semi")
  equal(racers("Maximum Chaos"), "coupe haul semi")
end

return tests
