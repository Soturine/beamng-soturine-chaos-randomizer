local S = require("tests/lua/support")
local adapter = S.adapter
local assert = S.assert
local be32 = S.be32
local capabilities = S.capabilities
local contentIndex = S.contentIndex
local domainOperations = S.domainOperations
local equal = S.equal
local fakeSHA = S.fakeSHA
local fixturePNG = S.fixturePNG
local fixtures = S.fixtures
local fullMutationPolicy = S.fullMutationPolicy
local mutationEngine = S.mutationEngine
local mutationPolicy = S.mutationPolicy
local near = S.near
local p1 = S.p1
local packageFixture = S.packageFixture
local paintRandomizer = S.paintRandomizer
local pipelineHarness = S.pipelineHarness
local pngValidator = S.pngValidator
local raceFocusGuard = S.raceFocusGuard
local raceManager = S.raceManager
local refreshDNAFingerprints = S.refreshDNAFingerprints
local rng = S.rng
local sampleDNA = S.sampleDNA
local settings = S.settings
local slotScanner = S.slotScanner
local stressRunner = S.stressRunner
local timeSource = S.timeSource
local truthy = S.truthy
local tuningPipeline = S.tuningPipeline
local util = S.util
local vehicleDNA = S.vehicleDNA
local vehicleDNACompare = S.vehicleDNACompare
local vehicleDNACompatibility = S.vehicleDNACompatibility
local vehicleDNAFingerprint = S.vehicleDNAFingerprint
local vehicleDNAGallery = S.vehicleDNAGallery
local vehicleDNAImport = S.vehicleDNAImport
local vehicleDNALocks = S.vehicleDNALocks
local vehicleDNAMutations = S.vehicleDNAMutations
local vehicleDNANormalizer = S.vehicleDNANormalizer
local vehicleDNAPackage = S.vehicleDNAPackage
local vehicleDNAPassBudget = S.vehicleDNAPassBudget
local vehicleDNARestore = S.vehicleDNARestore
local vehicleDNASchema = S.vehicleDNASchema
local vehicleDNAStorage = S.vehicleDNAStorage
local vehicleTargetTracker = S.vehicleTargetTracker
local uiProtocol = require("ge/extensions/soturineChaosRandomizer/uiProtocol")

local tests = {}

tests.stress_does_not_block_in_synchronous_loop = function()
  local state = assert(stressRunner.create({iterations = 50}, 0))
  equal(state.summary.attempts, 0)
  equal(state.pendingNext, true)
end

tests.suspect_batch_does_not_block_every_member_immediately = function()
  local index = contentIndex.create()
  for _, candidate in ipairs({"one", "two", "three"}) do
    local context = {
      modelKey = "car", slotPath = "/slot/", candidate = candidate,
      suspectBatch = true, batchSize = 3, batchFingerprint = "same-batch",
    }
    contentIndex.recordFailure(index, "part", context, {code = "parts_reload_timeout", timestamp = 1})
    truthy(not contentIndex.isBlacklisted(index, "part", context))
  end
end

tests.dna_schema_accepts_valid_v1 = function()
  local valid, reason = vehicleDNASchema.validateEntry(sampleDNA())
  equal(valid, true, tostring(reason))
end

tests.dna_schema_rejects_future_version = function()
  local entry = sampleDNA()
  entry.schemaVersion = 99
  local valid, reason = vehicleDNASchema.validateEntry(entry)
  equal(valid, false)
  equal(reason, "dna_future_schema_read_only")
end

tests.dna_schema_rejects_duplicate_slot_paths = function()
  local slot = {path = "/body/", slotId = "body", partName = "body_a"}
  local entry = sampleDNA({slots = {slot, util.deepCopy(slot)}})
  local valid, reason = vehicleDNASchema.validateEntry(entry)
  equal(valid, false)
  equal(reason, "dna_slot_duplicate_path")
end

tests.dna_schema_migration_is_idempotent = function()
  local entry = sampleDNA()
  local first, firstError = vehicleDNASchema.migrateEntry(entry)
  truthy(first, tostring(firstError))
  local second, secondError = vehicleDNASchema.migrateEntry(first)
  truthy(second, tostring(secondError))
  truthy(util.deepEqual(first, second))
end

tests.dna_schema_rejects_missing_required_format = function()
  local entry = sampleDNA()
  entry.format = nil
  local valid, reason = vehicleDNASchema.validateEntry(entry)
  equal(valid, false)
  equal(reason, "dna_format_invalid")
end

tests.dna_normalizer_uses_final_slot_shape_only = function()
  local scan = assert(slotScanner.scan(fixtures.nestedTree, {}))
  local slots = vehicleDNANormalizer.normalizeSlots(scan)
  equal(#slots, #scan.slots)
  truthy(slots[1].path ~= nil)
  equal(slots[1].candidates, nil)
  equal(slots[1].raw, nil)
end

tests.dna_normalizer_sorts_tuning_and_filters_malformed = function()
  local values = vehicleDNANormalizer.normalizeTuning(fixtures.variables, {independentB = 0.2, malformed = "bad", independentA = 5})
  equal(#values, 2)
  equal(values[1].name, "independentA")
  equal(values[2].name, "independentB")
end

tests.dna_fingerprint_sorts_object_keys = function()
  local left = assert(vehicleDNAFingerprint.fingerprint({b = 2, a = 1}))
  local right = assert(vehicleDNAFingerprint.fingerprint({a = 1, b = 2}))
  equal(left, right)
end

tests.dna_fingerprint_preserves_array_order = function()
  local left = assert(vehicleDNAFingerprint.fingerprint({"a", "b"}))
  local right = assert(vehicleDNAFingerprint.fingerprint({"b", "a"}))
  truthy(left ~= right)
end

tests.dna_fingerprint_rejects_cycles = function()
  local value = {}
  value.self = value
  local result, reason = vehicleDNAFingerprint.fingerprint(value)
  equal(result, nil)
  truthy(reason:find("canonical_cycle", 1, true) ~= nil)
end

tests.dna_fingerprint_rejects_nonfinite_numbers = function()
  local result, reason = vehicleDNAFingerprint.fingerprint({value = 0 / 0})
  equal(result, nil)
  truthy(reason:find("canonical_non_finite_number", 1, true) ~= nil)
end

tests.dna_fingerprint_enforces_depth_limit = function()
  local rootValue = {}
  local current = rootValue
  for _ = 1, 10 do current.child = {}; current = current.child end
  local result, reason = vehicleDNAFingerprint.fingerprint(rootValue, {maxDepth = 4})
  equal(result, nil)
  truthy(reason:find("canonical_depth_limit", 1, true) ~= nil)
end

tests.dna_fingerprint_detects_final_state_changes = function()
  local entry = sampleDNA({
    slots = {{path = "/body/", slotId = "body", partName = "body_a"}},
    tuning = {{name = "boost", value = 0.5}},
    paints = {{roughness = 0.5}},
  })
  local original = entry.fingerprints.final
  entry.final.slots[1].partName = "body_b"
  truthy(vehicleDNAFingerprint.fingerprint(entry.final) ~= original)
  refreshDNAFingerprints(entry)
  original = entry.fingerprints.final
  entry.final.tuning[1].value = 0.6
  truthy(vehicleDNAFingerprint.fingerprint(entry.final) ~= original)
  refreshDNAFingerprints(entry)
  original = entry.fingerprints.final
  entry.final.paints[1].roughness = 0.6
  truthy(vehicleDNAFingerprint.fingerprint(entry.final) ~= original)
end

tests.dna_storage_add_rename_delete_roundtrip = function()
  local library = vehicleDNAStorage.create(3)
  local added, addError, id = vehicleDNAStorage.add(library, sampleDNA())
  truthy(added, tostring(addError))
  equal(#added.entries, 1)
  local renamed = assert(vehicleDNAStorage.rename(added, id, "Renamed DNA"))
  equal(vehicleDNAStorage.find(renamed, id).name, "Renamed DNA")
  local removed = assert(vehicleDNAStorage.remove(renamed, id))
  equal(#removed.entries, 0)
end

tests.dna_storage_favorite_roundtrip = function()
  local library = vehicleDNAStorage.create(3)
  library = assert(vehicleDNAStorage.add(library, sampleDNA()))
  library = assert(vehicleDNAStorage.setFavorite(library, library.entries[1].id, true))
  equal(library.entries[1].favorite, true)
  local summaries = vehicleDNAStorage.summaries(library, 0, 8)
  equal(summaries[1].favorite, true)
end

tests.dna_adapter_preserves_last_known_good_before_write = function()
  local oldRead, oldWrite = rawget(_G, "jsonReadFile"), rawget(_G, "jsonWriteFile")
  local written = {}
  _G.jsonReadFile = function(path) return util.deepCopy(written[path]) end
  _G.jsonWriteFile = function(path, value)
    written[path] = util.deepCopy(value)
    return true
  end
  local previous = {kind = "previous"}
  local nextValue = {kind = "next"}
  local ok = adapter.saveDNALibrary(nextValue, previous)
  equal(ok, true)
  truthy(util.deepEqual(written[adapter.DNA_BACKUP_PATH], previous))
  truthy(util.deepEqual(written[adapter.DNA_LIBRARY_PATH], nextValue))
  _G.jsonReadFile, _G.jsonWriteFile = oldRead, oldWrite
end

-- Numbers longer than the ten digits BeamNG writes to a file.
local longTuning = {{name = "$camber", value = 1 / 3}}

tests.v081_a_saved_vehicle_is_still_there_after_a_restart = function()
  local entry = sampleDNA({tuning = longTuning})
  local library = assert(vehicleDNAStorage.add(vehicleDNAStorage.create(3), entry))
  local reopened, reason = vehicleDNAStorage.normalizeLibrary(pipelineHarness.gameFile(library))
  truthy(reopened, reason)
  equal(#reopened.entries, 1)
end

tests.v081_long_numbers_do_not_refuse_the_save = function()
  local oldRead, oldWrite = rawget(_G, "jsonReadFile"), rawget(_G, "jsonWriteFile")
  local written = {}
  _G.jsonReadFile = function(path) return util.deepCopy(written[path]) end
  _G.jsonWriteFile = function(path, value) written[path] = pipelineHarness.gameFile(value); return true end
  local value = {kind = "next", distance = 1000 / 3}
  local ok, result = adapter.saveDNALibrary(value, {kind = "previous", distance = 2000 / 3})
  local lineupOk, lineupResult = adapter.saveLineupLibrary(value)
  written[adapter.DNA_LIBRARY_PATH].distance = 333.4
  local wrong = util.deepEqual(written[adapter.DNA_LIBRARY_PATH], value, 1e-10)
  _G.jsonReadFile, _G.jsonWriteFile = oldRead, oldWrite
  equal(ok, true); truthy(lineupOk, lineupResult and lineupResult.cause); equal(wrong, false)
end

tests.v081_a_saved_lineup_is_still_there_after_a_restart = function()
  local persistence = require("ge/extensions/soturineChaosRandomizer/lineupPersistence")
  local lineup = assert(S.raceManager.create({count = 2, episodeSeed = "restart"}))
  lineup.competitors[1].dna = sampleDNA({tuning = longTuning})
  local library = persistence.create(5)
  truthy(persistence.add(library, lineup))
  local file = pipelineHarness.gameFile(library)
  equal(#persistence.load(file).entries, 1)
  file.entries[1].competitors[1].dna.fingerprints.final = "scrfp1-0000000000000000"
  equal(#persistence.load(file).entries, 1)
end

tests.v081_one_damaged_vehicle_does_not_hide_the_others = function()
  local library = vehicleDNAStorage.create(5)
  for index = 1, 3 do library = assert(vehicleDNAStorage.add(library, sampleDNA({id = "car", name = "Car " .. index}))) end
  local file = pipelineHarness.gameFile(library)
  -- v0.8.0 signed the digits that the file does not keep; the third entry is really broken.
  file.entries[2].fingerprints.final = "scrfp1-0000000000000000"
  file.entries[3].final = nil
  local harness = pipelineHarness.new({library = file})
  local garage = harness.main.requestState().garage
  equal(garage.loaded, true)
  equal(garage.loadStatus, "partially_recovered")
  equal(garage.total, 2)
  -- The next save replaces the file, so what could not be read is kept aside first.
  equal(#harness.preservedLibrary.entries, 3)
  harness = pipelineHarness.new({library = {kind = "something else"}})
  garage = harness.main.requestState().garage
  equal(garage.loadStatus, "failed")
  equal(harness.preservedLibrary.kind, "something else")
end

tests.v090_a_checked_file_becomes_the_backup_without_being_rewritten = function()
  local oldRead, oldWrite, oldFS = rawget(_G, "jsonReadFile"), rawget(_G, "jsonWriteFile"), rawget(_G, "FS")
  local files, writes, broken = {}, {}, false
  _G.jsonReadFile = function(path) return util.deepCopy(files[path]) end
  _G.jsonWriteFile = function(path, value)
    writes[#writes + 1] = path
    files[path] = pipelineHarness.gameFile(value)
    if broken then files[path].revision = -1 end
    return true
  end
  _G.FS = {renameFile = function(_, from, to)
    if files[from] == nil then return -1 end
    files[to], files[from] = files[from], nil
    return 0
  end}
  local results = {}
  local function save(revision, previous) return {adapter.saveDNALibrary({revision = revision}, {revision = previous})} end
  local primary, backup = adapter.DNA_LIBRARY_PATH, adapter.DNA_BACKUP_PATH
  results[1] = save(1, 0)
  writes = {}
  results[2] = save(2, 1)
  local quick, afterSecond = #writes, {files[primary].revision, files[backup].revision}
  broken = true
  results[3] = save(3, 2)
  broken = false
  local afterFailure = files[primary].revision
  results[4] = save(4, 2)
  local afterLast = {files[primary].revision, files[backup].revision}
  -- The first save of a session still checks what was there.
  files, writes = {}, {}
  adapter.saveLineupLibrary({revision = 1}); adapter.saveLineupLibrary({revision = 2})
  local lineupWrites, lineupFiles = #writes, 0
  for _ in pairs(files) do lineupFiles = lineupFiles + 1 end
  _G.jsonReadFile, _G.jsonWriteFile, _G.FS = oldRead, oldWrite, oldFS
  equal(results[1][1], true); equal(results[2][1], true); equal(quick, 1)
  equal(afterSecond[1], 2); equal(afterSecond[2], 1)
  equal(results[3][1], false); equal(results[3][2].code, "dna_storage_recovered"); equal(afterFailure, 2)
  equal(results[4][1], true); equal(afterLast[1], 4); equal(afterLast[2], 2)
  equal(lineupWrites, 2); equal(lineupFiles, 2)
end

tests.dna_adapter_loads_last_known_good_explicitly = function()
  local oldRead = rawget(_G, "jsonReadFile")
  _G.jsonReadFile = function(path)
    if path == adapter.DNA_BACKUP_PATH then return {kind = "backup"} end
    return nil
  end
  local ok, value = adapter.loadDNALibraryBackup()
  equal(ok, true)
  equal(value.kind, "backup")
  _G.jsonReadFile = oldRead
end

tests.dna_storage_limit_is_bounded = function()
  local library = vehicleDNAStorage.create(1)
  library = assert(vehicleDNAStorage.add(library, sampleDNA({id = "one"})))
  local rejected, reason = vehicleDNAStorage.add(library, sampleDNA({id = "two"}))
  equal(rejected, nil)
  equal(reason, "dna_library_entry_limit")
end

tests.dna_storage_rejects_corrupt_entry = function()
  local library = vehicleDNAStorage.create(3)
  library.entries = {{kind = "bad"}}
  local result = vehicleDNAStorage.normalizeLibrary(library)
  equal(result, nil)
end

tests.dna_import_discards_unknown_top_level_fields = function()
  local entry = sampleDNA()
  entry.untrustedFutureField = "discard me"
  local imported = assert(vehicleDNAImport.sanitize(entry))
  equal(imported.untrustedFutureField, nil)
end

tests.dna_import_rejects_executable_values = function()
  local entry = sampleDNA()
  entry.extensions = {callback = function() end}
  local imported, reason = vehicleDNAImport.sanitize(entry)
  equal(imported, nil)
  truthy(reason:find("canonical_unsupported_type", 1, true) ~= nil)
end

tests.dna_slot_resolution_uses_exact_path_parent_first = function()
  local scan = assert(slotScanner.scan(fixtures.nestedTree, {}))
  local current, strategy = vehicleDNACompatibility.resolveSlot({
    path = "/engine/intake/", slotId = "intake", parentPart = nil, partName = "intake_a",
  }, scan, "fixture")
  equal(current.path, "/engine/intake/")
  equal(strategy, "exact_path_slot_parent")
end

tests.dna_slot_resolution_rejects_ambiguous_fallback = function()
  local scan = {slots = {
    {path = "/left/wheel/", id = "wheel", parentPart = "hub"},
    {path = "/right/wheel/", id = "wheel", parentPart = "hub"},
  }}
  local current, strategy = vehicleDNACompatibility.resolveSlot({path = "/old/wheel/", slotId = "wheel", parentPart = "hub"}, scan, "fixture")
  equal(current, nil)
  equal(strategy, "slot_resolution_ambiguous")
end

tests.dna_preflight_requires_target_inspection_without_target_tree = function()
  local entry = sampleDNA()
  local report = vehicleDNACompatibility.evaluate(entry, {
    modelsByKey = {fixture_model = {}},
    configs = {{modelKey = "fixture_model", key = "base", path = "/vehicles/fixture_model/base.pc"}},
    scan = nil, variables = {}, paints = {}, gameVersion = "fixture",
    extensionVersion = "0.4.0-alpha.1", generatorVersion = 4,
  }, "exact")
  equal(report.status, "target_inspection_required")
  equal(report.registryStatus, "registry_exact")
end

tests.dna_compatible_preflight_reports_partial = function()
  local scan = assert(slotScanner.scan(fixtures.nestedTree, {}))
  local entry = sampleDNA({slots = {{path = "/missing/", slotId = "missing", partName = "part"}}})
  local report = vehicleDNACompatibility.evaluate(entry, {
    modelsByKey = {fixture_model = {}}, configs = {{modelKey = "fixture_model", key = "base", path = entry.base.configPath}},
    scan = scan, variables = {}, paints = {}, gameVersion = "fixture",
    extensionVersion = "0.4.0-alpha.1", generatorVersion = 4,
    currentConfigPath = entry.base.configPath,
  }, "compatible")
  equal(report.status, "partial")
  truthy(report.missing > 0)
end

tests.dna_compatible_restore_blocks_missing_required_slot = function()
  local scan = assert(slotScanner.scan(fixtures.nestedTree, {}))
  local entry = sampleDNA({slots = {{path = "/missing/", slotId = "missing", partName = "part", required = true}}})
  local report = vehicleDNACompatibility.evaluate(entry, {
    modelsByKey = {fixture_model = {}}, configs = {{modelKey = "fixture_model", key = "base", path = entry.base.configPath}},
    scan = scan, variables = {}, paints = {}, gameVersion = "fixture",
    extensionVersion = "0.4.0-alpha.1", generatorVersion = 4, currentConfigPath = entry.base.configPath,
  }, "compatible")
  equal(report.status, "incompatible")
  truthy(report.blocking > 0)
  local tree = vehicleDNARestore.planPartsPass(entry, scan, "compatible")
  equal(tree, nil)
end

tests.dna_restore_parent_first_defers_descendant = function()
  local scan = assert(slotScanner.scan(fixtures.nestedTree, {}))
  local entry = sampleDNA({slots = {
    {path = "/engine/", slotId = "engine", partName = "engine_b"},
    {path = "/engine/intake/", slotId = "intake", partName = "intake_stale"},
  }})
  local tree, batch = vehicleDNARestore.planPartsPass(entry, scan, "exact")
  truthy(tree ~= nil)
  equal(#batch, 1)
  equal(batch[1].slotPath, "/engine/")
end

tests.dna_restore_exact_rejects_missing_part = function()
  local scan = assert(slotScanner.scan(fixtures.nestedTree, {}))
  local entry = sampleDNA({slots = {{path = "/engine/", slotId = "engine", partName = "missing_engine"}}})
  local tree, _, issues = vehicleDNARestore.planPartsPass(entry, scan, "exact")
  equal(tree, nil)
  equal(issues[1].reason, "part_missing")
end

tests.dna_restore_compatible_clamps_tuning = function()
  local entry = sampleDNA({tuning = {{name = "boost", value = 2}}})
  local values, issues = vehicleDNARestore.tuningValues(entry, {boost = {min = 0, max = 1}}, "compatible")
  equal(values.boost, 1)
  equal(issues[1].reason, "tuning_clamped")
end

tests.dna_restore_exact_does_not_clamp_tuning = function()
  local entry = sampleDNA({tuning = {{name = "boost", value = 2}}})
  local values, issues = vehicleDNARestore.tuningValues(entry, {boost = {min = 0, max = 1}}, "exact")
  equal(values.boost, nil)
  equal(issues[1].reason, "tuning_out_of_range")
end

tests.dna_creation_records_generator_and_schema_versions = function()
  local scan = assert(slotScanner.scan(fixtures.nestedTree, {}))
  local entry, reason = vehicleDNA.create({
    capture = {modelKey = "fixture_model", selectedConfiguration = "/vehicles/fixture_model/base.pc", tuning = {}, paints = {}},
    snapshot = {variables = {}}, scan = scan, seed = "SCR4-1234-5678", operation = "scramble",
    gameVersion = "fixture", extensionVersion = "0.4.0-alpha.1", settings = {}, timestamp = 1,
  })
  truthy(entry, tostring(reason))
  equal(entry.schemaVersion, 1)
  equal(entry.generation.generatorVersion, 6)
end

tests.dna_capabilities_are_granular = function()
  local derived = capabilities.derive({dnaRead = true, dnaWrite = true, dnaExportFile = false, dnaBackup = true})
  equal(derived.dnaList, true)
  equal(derived.dnaDelete, true)
  equal(derived.dnaExportFile, false)
  equal(derived.dnaBackup, true)
end

tests.completed_operation_exposes_pending_dna = function()
  local harness = pipelineHarness.new()
  truthy(pipelineHarness.driveSuccess(harness, "fullRandom"))
  local state = harness.main.requestState()
  equal(state.garage.pendingSave, true)
  equal(state.garage.pending.modelKey, "fixture_new")
end

tests.explicit_save_persists_dna_with_readback = function()
  local harness = pipelineHarness.new()
  truthy(pipelineHarness.driveSuccess(harness, "randomConfig"))
  truthy(harness.main.saveVehicleDNA("Saved Fixture"))
  local state = harness.main.requestState()
  equal(state.garage.total, 1)
  equal(state.garage.entries[1].name, "Saved Fixture")
  equal(state.garage.pendingSave, false)
end

tests.a_failed_capture_never_leaves_the_previous_car_to_be_saved = function()
  local harness = pipelineHarness.new()
  truthy(pipelineHarness.driveSuccess(harness, "randomConfig"))
  equal(harness.main.requestState().garage.pendingSave, true)
  local limit = vehicleDNASchema.MAX_ENTRY_BYTES
  vehicleDNASchema.MAX_ENTRY_BYTES = 16
  local ok, err = pcall(pipelineHarness.driveSuccess, harness, "fullRandom")
  vehicleDNASchema.MAX_ENTRY_BYTES = limit
  truthy(ok, err)
  equal(harness.main.requestState().garage.pendingSave, false)
  equal(harness.main.saveVehicleDNA("Wrong car"), false)
  equal(harness.main.requestState().lastResult.code, "dna_capture_unavailable")
end

-- Measured in the game: about 0.8 KB per slot, 110-130 KB for a normal car.
local function realSizeDNA(slotCount, id)
  local slots, parts = {}, {}
  for index = 1, slotCount do
    local name = "fixture_suspension_component_" .. index
    slots[index] = {
      path = "/fixture_frame/fixture_body/fixture_suspension/" .. name .. "/", slotId = name, partName = name .. "_heavy",
      defaultPart = name, parentPart = "fixture_suspension", parentPath = "/fixture_frame/fixture_body/fixture_suspension/",
      coreSlot = false, required = false, resolutionStrategy = "exact_path_slot_parent", sourceKind = "unknown", sourceLabel = "Unknown",
    }
    parts[index] = {id = name .. "_heavy", partName = name .. "_heavy", kind = "unknown", label = "Unknown", slotPath = slots[index].path}
  end
  local entry = sampleDNA({id = id, slots = slots})
  entry.dependencies = {parts = parts, unknown = util.deepCopy(parts)}
  return S.refreshDNAFingerprints(entry)
end

tests.a_real_size_vehicle_fits_every_dna_limit = function()
  local entry = realSizeDNA(400, "truck")
  local valid, reason, size = vehicleDNASchema.validateEntry(entry)
  truthy(valid, reason)
  truthy(size.canonicalBytes > 262144, "the fixture must be larger than the old limits")
  truthy(vehicleDNAStorage.add(vehicleDNAStorage.create(3), entry))
  truthy(vehicleDNAImport.sanitize(entry))
  local command = {protocolVersion = uiProtocol.PROTOCOL_VERSION, command = "importVehicleDNA", commandId = "c-1",
    sourceView = "garage", arguments = {entry}}
  local accepted, commandError = uiProtocol.validateCommand(command, size.canonicalBytes)
  truthy(accepted, commandError)
end

tests.publishing_a_large_library_does_not_serialize_it = function()
  local library = vehicleDNAStorage.create(20)
  for index = 1, 6 do library = assert(vehicleDNAStorage.add(library, realSizeDNA(130, "car-" .. index))) end
  local calls, original = 0, vehicleDNAFingerprint.canonicalize
  vehicleDNAFingerprint.canonicalize = function(...) calls = calls + 1; return original(...) end
  local size = vehicleDNAStorage.metrics(library)
  local afterMetrics = calls
  local updated = vehicleDNAStorage.setFavorite(library, "car-2", true)
  local afterUpdate = calls
  vehicleDNASchema.validateEntry(realSizeDNA(130, "one"))
  vehicleDNAFingerprint.canonicalize = original
  truthy(size.canonicalBytes > 500000 and size.largestEntryBytes > 80000 and size.elementCount > 0)
  equal(afterMetrics, 0, "metrics are published with every state change")
  truthy(updated and vehicleDNAStorage.find(updated, "car-2").favorite)
  equal(afterUpdate, calls - afterUpdate, "one changed entry is the only one validated again")
end

tests.v090_a_vehicle_is_written_once_when_it_is_checked = function()
  local entry = sampleDNA({tuning = {{name = "$camber", value = 0.5}}})
  local plain, _, metrics = vehicleDNAFingerprint.canonicalize(entry)
  local memo = {}
  vehicleDNAFingerprint.canonicalize(entry.final, nil, memo)
  -- Proof that the kept text is used, and that it changes neither text nor count.
  local text, count = memo[entry.final].text, memo[entry.final].elements
  local reused, _, reusedMetrics = vehicleDNAFingerprint.canonicalize(entry, nil, memo)
  equal(reused, plain); equal(reusedMetrics.elements, metrics.elements)
  memo[entry], memo[entry.final] = nil, {text = '"kept"', elements = count}
  truthy(vehicleDNAFingerprint.canonicalize(entry, nil, memo):find('"final":"kept"', 1, true) and not text:find("kept", 1, true))
  equal(select(2, vehicleDNAFingerprint.canonicalize(entry, {maxElements = count}, memo)), "canonical_element_limit")
  -- A changed part is still caught: nothing is remembered between two checks.
  truthy(vehicleDNASchema.validateEntry(entry))
  entry.final.tuning[1].value = 0.6
  equal(select(2, vehicleDNASchema.validateEntry(entry)), "dna_fingerprint_mismatch:final")
end

tests.canonical_errors_still_name_the_exact_path = function()
  local function reason(value, options) return select(2, vehicleDNAFingerprint.canonicalize(value, options)) end
  equal(reason({a = {1, {b = 0 / 0}}}), "canonical_non_finite_number:$.a[2].b")
  equal(reason({a = {1, print}}), "canonical_unsupported_type:function:$.a[2]")
  equal(reason({a = {[1] = 1, x = 2}}), "canonical_object_key_type:$.a")
  equal(reason({a = {b = {}}}, {maxDepth = 1}), "canonical_depth_limit:$.a.b")
  equal(reason({a = "long"}, {maxStringLength = 2}), "canonical_string_limit:$.a")
  equal(reason({abc = {def = 1}}, {maxPathLength = 6}), "canonical_path_limit")
  equal(reason({{}, {}}, {maxElements = 2}), "canonical_element_limit")
  equal(vehicleDNAFingerprint.canonicalize({b = {1, "x\"\n\1"}, a = -0, c = 1.5}),
    '{"a":0,"b":[1,"x\\"\\n\\u0001"],"c":1.5}')
end

tests.dna_preflight_performs_no_destructive_write = function()
  local harness = pipelineHarness.new()
  truthy(pipelineHarness.driveSuccess(harness, "fullRandom"))
  truthy(harness.main.saveVehicleDNA("Preflight Fixture"))
  local id = harness.main.requestState().garage.entries[1].id
  local before = #harness.calls
  local ok = harness.main.preflightVehicleDNA(id, "exact")
  truthy(ok)
  for index = before + 1, #harness.calls do
    truthy(harness.calls[index] ~= "replace" and harness.calls[index] ~= "parts"
      and harness.calls[index] ~= "tuning" and harness.calls[index] ~= "paint")
  end
end

tests.restore_compatible_reports_clamped_deviation_and_verifies_readback = function()
  local harness = pipelineHarness.new()
  truthy(pipelineHarness.driveSuccess(harness, "fullRandom"))
  truthy(harness.main.saveVehicleDNA("Compatible Fixture"))
  local id = harness.main.requestState().garage.entries[1].id
  harness.tuningMinimum = -1
  harness.tuningMaximum = -1
  truthy(harness.main.restoreVehicleDNA(id, "compatible", true))
  pipelineHarness.confirmReplacement(harness)
  while harness.pendingParts do pipelineHarness.confirmParts(harness) end
  if harness.pendingTuning then pipelineHarness.confirmTuning(harness) end
  local state = harness.main.requestState()
  equal(state.lastResult.code, "dna_restore_partial")
  equal(state.lastResult.details.verified, true)
  truthy(#state.lastResult.details.deviations > 0)
end

tests.failed_operation_does_not_expose_pending_dna = function()
  local harness = pipelineHarness.new({paintFailure = true})
  truthy(harness.main.runAction("fullRandom", {chaos = 100, protectCriticalParts = true, manualSeed = "failure"}))
  pipelineHarness.confirmReplacement(harness)
  pipelineHarness.driveActive(harness, 64)
  truthy(not harness.main.requestState().busy)
  equal(harness.main.requestState().garage.pendingSave, false)
end

tests.restore_exact_uses_one_transaction_and_strict_readback = function()
  local harness = pipelineHarness.new()
  truthy(pipelineHarness.driveSuccess(harness, "fullRandom"))
  truthy(harness.main.saveVehicleDNA("Exact Fixture"))
  local id = harness.main.requestState().garage.entries[1].id
  local preflightOk, report = harness.main.preflightVehicleDNA(id, "exact")
  truthy(preflightOk)
  equal(report.status, "exact")
  truthy(harness.main.restoreVehicleDNA(id, "exact", false))
  pipelineHarness.confirmReplacement(harness)
  while harness.pendingParts do pipelineHarness.confirmParts(harness) end
  if harness.pendingTuning then pipelineHarness.confirmTuning(harness) end
  local state = harness.main.requestState()
  equal(state.lastResult.code, "dna_restore_exact")
  equal(state.lastResult.details.exact, true)
  equal(state.lastResult.details.verified, true)
end

tests.v081_restore_waits_for_a_vehicle_that_cannot_be_checked_yet = function()
  local harness = pipelineHarness.new()
  truthy(pipelineHarness.driveSuccess(harness, "fullRandom"))
  truthy(harness.main.saveVehicleDNA("Slow Fixture"))
  local id = harness.main.requestState().garage.entries[1].id
  local read, unread = harness.adapter.getCurrentSlotSnapshot, 0
  harness.adapter.getCurrentSlotSnapshot = function(...)
    if unread < 1 and harness.main.requestState().operationState == "validating" then
      unread = unread + 1
      return false, harness.adapter.errorValue("missing_parts_tree", "the game is still loading the parts")
    end
    return read(...)
  end
  truthy(harness.main.restoreVehicleDNA(id, "exact", false))
  pipelineHarness.confirmReplacement(harness)
  while harness.pendingParts do pipelineHarness.confirmParts(harness) end
  if harness.pendingTuning then pipelineHarness.confirmTuning(harness) end
  pipelineHarness.advance(harness, 0.5, nil, 8)
  equal(unread, 1)
  local state = harness.main.requestState()
  equal(state.lastResult.code, "dna_restore_exact")
  equal(state.lastResult.success, true)
end

tests.v081_restore_judges_the_vehicle_with_current_evidence = function()
  local validator = require("ge/extensions/soturineChaosRandomizer/validator")
  local validateGraph, final = validator.validateGraph, {}
  local harness = pipelineHarness.new()
  truthy(pipelineHarness.driveSuccess(harness, "fullRandom"))
  truthy(harness.main.saveVehicleDNA("No Engine"))
  local id = harness.main.requestState().garage.entries[1].id
  -- A saved vehicle may lack its engine. Old evidence would leave that undecided forever.
  validator.validateGraph = function(graph, baseline, protect)
    final[#final + 1] = graph.evidence and graph.evidence.phaseCurrent
    return validateGraph(graph, util.shallowMerge(baseline, {requiredRoles = {propulsion_other = 1}}), protect)
  end
  local ok, message = pcall(function()
    truthy(harness.main.restoreVehicleDNA(id, "exact", false))
    pipelineHarness.confirmReplacement(harness)
    while harness.pendingParts do pipelineHarness.confirmParts(harness) end
    if harness.pendingTuning then pipelineHarness.confirmTuning(harness) end
    pipelineHarness.advance(harness, 0.5, nil, 8)
  end)
  validator.validateGraph = validateGraph
  truthy(ok, message)
  equal(final[#final], true)
  local state = harness.main.requestState()
  equal(state.lastResult.code, "dna_restore_exact")
  equal(state.lastResult.success, true)
end

tests.restore_exact_failure_rolls_back_original_state = function()
  local harness = pipelineHarness.new()
  truthy(pipelineHarness.driveSuccess(harness, "fullRandom"))
  truthy(harness.main.saveVehicleDNA("Rollback Fixture"))
  local id = harness.main.requestState().garage.entries[1].id
  harness.options.tuningFailure = true
  truthy(harness.main.restoreVehicleDNA(id, "exact", false))
  pipelineHarness.confirmReplacement(harness)
  truthy(harness.pendingReplacement ~= nil, "parts rejection should start rollback; phase="
    .. tostring(harness.main.requestState().lifecyclePhase) .. " code="
    .. tostring(harness.main.requestState().lastResult and harness.main.requestState().lastResult.code))
  pipelineHarness.confirmReplacement(harness)
  local state = harness.main.requestState()
  equal(state.lastResult.success, false)
  equal(state.lastResult.details.rollback, "completed")
end

tests.user_cancel_rolls_back_an_active_dna_operation = function()
  local harness = pipelineHarness.new()
  truthy(pipelineHarness.driveSuccess(harness, "fullRandom"))
  truthy(harness.main.saveVehicleDNA("Cancel Fixture"))
  local id = harness.main.requestState().garage.entries[1].id
  harness.modelKey, harness.configPath = "fixture_old", "/vehicles/fixture_old/original.pc"
  truthy(harness.main.restoreVehicleDNA(id, "compatible", true))
  truthy(harness.main.cancelCurrentOperation())
  truthy(harness.pendingReplacement ~= nil, "user cancellation must schedule rollback")
  pipelineHarness.confirmReplacement(harness)
  local result = harness.main.requestState().lastResult
  equal(result.success, false)
  equal(result.code, "dna_partial_cancelled")
  equal(result.details.rollback, "completed")
end

tests.dna_optional_missing_part_records_partial_deviation = function()
  local scan = assert(slotScanner.scan(fixtures.nestedTree, {}))
  local entry = sampleDNA({slots = {{path = "/engine/", slotId = "engine", partName = "not_installed"}}})
  local report = vehicleDNACompatibility.evaluate(entry, {
    modelsByKey = {fixture_model = {}}, configs = {{modelKey = "fixture_model", key = "base", path = entry.base.configPath}},
    scan = scan, variables = {}, paints = {}, gameVersion = "fixture", extensionVersion = "0.4.0-alpha.2",
    generatorVersion = 4, currentConfigPath = entry.base.configPath,
  }, "compatible")
  equal(report.status, "partial")
  equal(report.deviations[1].reason, "optional_part_omitted")
end

tests.dna_optional_missing_slot_records_partial_deviation = function()
  local scan = assert(slotScanner.scan(fixtures.nestedTree, {}))
  local entry = sampleDNA({slots = {{path = "/gone/", slotId = "gone", partName = "part"}}})
  local report = vehicleDNACompatibility.evaluate(entry, {
    modelsByKey = {fixture_model = {}}, configs = {{modelKey = "fixture_model", key = "base", path = entry.base.configPath}},
    scan = scan, variables = {}, paints = {}, gameVersion = "fixture", extensionVersion = "0.4.0-alpha.2",
    generatorVersion = 4, currentConfigPath = entry.base.configPath,
  }, "compatible")
  equal(report.status, "partial")
  equal(report.deviations[1].reason, "optional_slot_omitted")
end

tests.dna_slot_remap_records_deviation = function()
  local entry = sampleDNA({slots = {{path = "/old/body/", slotId = "body", parentPart = "root", partName = "body_a"}}})
  local scan = {slots = {{path = "/new/body/", id = "body", parentPart = "root", currentPart = "body_a", candidates = {"body_a"}}}}
  local report = vehicleDNACompatibility.evaluate(entry, {
    modelsByKey = {fixture_model = {}}, configs = {{modelKey = "fixture_model", key = "base", path = entry.base.configPath}},
    scan = scan, variables = {}, paints = {}, gameVersion = "fixture", extensionVersion = "0.4.0-alpha.2",
    generatorVersion = 4, currentConfigPath = entry.base.configPath,
  }, "compatible")
  equal(report.status, "partial")
  equal(report.deviations[1].reason, "slot_remapped")
end

tests.dna_pass_budget_supports_deep_trees = function()
  equal(vehicleDNAPassBudget.calculate(20, 1).passLimit, 24)
  equal(vehicleDNAPassBudget.calculate(50, 1).passLimit, 54)
  equal(vehicleDNAPassBudget.calculate(100, 1).passLimit, 104)
  equal(vehicleDNAPassBudget.calculate(200, 1).passLimit, 128)
end

tests.dna_pass_budget_detects_no_progress = function()
  local budget = vehicleDNAPassBudget.create(20, 20, 0, 120)
  truthy(vehicleDNAPassBudget.observe(budget, "A", 2, 1))
  local ok, reason = vehicleDNAPassBudget.observe(budget, "A", 2, 2)
  equal(ok, false)
  equal(reason, "dna_restore_no_progress")
end

tests.dna_pass_budget_detects_oscillation = function()
  local budget = vehicleDNAPassBudget.create(20, 20, 0, 120)
  truthy(vehicleDNAPassBudget.observe(budget, "A", 2, 1))
  truthy(vehicleDNAPassBudget.observe(budget, "B", 2, 2))
  local ok, reason = vehicleDNAPassBudget.observe(budget, "A", 2, 3)
  equal(ok, false)
  equal(reason, "dna_restore_repeated_state")
end

tests.dna_storage_metrics_expose_real_capacity = function()
  local library = assert(vehicleDNAStorage.add(vehicleDNAStorage.create(3), sampleDNA()))
  local value = assert(vehicleDNAStorage.metrics(library))
  equal(value.entryCount, 1)
  equal(value.entryLimit, 3)
  equal(value.byteLimit, vehicleDNAStorage.MAX_TOTAL_BYTES)
  truthy(value.canonicalBytes > 0 and value.largestEntryBytes > 0 and value.elementCount > 0)
end

tests.dna_storage_recovers_after_primary_write_failure = function()
  local oldRead, oldWrite = rawget(_G, "jsonReadFile"), rawget(_G, "jsonWriteFile")
  local stored = {[adapter.DNA_LIBRARY_PATH] = {kind = "old", revision = 7}}
  _G.jsonReadFile = function(path) return util.deepCopy(stored[path]) end
  _G.jsonWriteFile = function(path, value)
    if path == adapter.DNA_LIBRARY_PATH and value.kind == "new" then return false end
    stored[path] = util.deepCopy(value); return true
  end
  local ok, result = adapter.saveDNALibrary({kind = "new", revision = 8}, {kind = "old", revision = 7})
  equal(ok, false)
  equal(result.code, "dna_storage_recovered")
  equal(result.context.cause, "dna_storage_primary_write_failed")
  equal(stored[adapter.DNA_LIBRARY_PATH].kind, "old")
  _G.jsonReadFile, _G.jsonWriteFile = oldRead, oldWrite
end

tests.dna_dependencies_skip_empty_optional_slots = function()
  local harness = pipelineHarness.new({emptyOptional = true})
  truthy(pipelineHarness.driveSuccess(harness, "randomConfig"))
  truthy(harness.main.saveVehicleDNA("No Empty Dependency"))
  local dependencies = harness.library.entries[1].dependencies
  for _, item in ipairs(dependencies.parts or {}) do truthy(item.partName ~= "") end
end

tests.restore_exact_starts_from_different_model = function()
  local harness = pipelineHarness.new()
  truthy(pipelineHarness.driveSuccess(harness, "fullRandom"))
  truthy(harness.main.saveVehicleDNA("Cross Model Exact"))
  local id = harness.main.requestState().garage.entries[1].id
  harness.modelKey, harness.configPath = "fixture_old", "/vehicles/fixture_old/original.pc"
  local preflightOk, report = harness.main.preflightVehicleDNA(id, "exact")
  truthy(preflightOk)
  equal(report.status, "target_inspection_required")
  truthy(harness.main.restoreVehicleDNA(id, "exact", false))
  equal(harness.pendingReplacement.modelKey, "fixture_new")
  equal(harness.pendingReplacement.path, "/vehicles/fixture_new/base_version.pc")
  pipelineHarness.confirmReplacement(harness)
  while harness.pendingParts do pipelineHarness.confirmParts(harness) end
  if harness.pendingTuning then pipelineHarness.confirmTuning(harness) end
  equal(harness.main.requestState().lastResult.code, "dna_restore_exact")
end

tests.restore_compatible_starts_from_different_model = function()
  local harness = pipelineHarness.new()
  truthy(pipelineHarness.driveSuccess(harness, "fullRandom"))
  truthy(harness.main.saveVehicleDNA("Cross Model Compatible"))
  local id = harness.main.requestState().garage.entries[1].id
  harness.modelKey, harness.configPath = "fixture_old", "/vehicles/fixture_old/original.pc"
  truthy(harness.main.restoreVehicleDNA(id, "compatible", true))
  pipelineHarness.confirmReplacement(harness)
  while harness.pendingParts do pipelineHarness.confirmParts(harness) end
  if harness.pendingTuning then pipelineHarness.confirmTuning(harness) end
  local code = harness.main.requestState().lastResult.code
  truthy(code == "dna_restore_compatible" or code == "dna_restore_partial")
end

tests.replay_generation_current_lock_policy_is_explicit_and_records_deviation = function()
  local harness = pipelineHarness.new()
  truthy(pipelineHarness.driveSuccess(harness, "fullRandom"))
  truthy(harness.main.saveVehicleDNA("Replay Current Locks"))
  local id = harness.main.requestState().garage.entries[1].id
  truthy(harness.main.updateLockProfile({categories = {body = true}}))
  harness.modelKey, harness.configPath = "fixture_old", "/vehicles/fixture_old/original.pc"
  truthy(harness.main.replayVehicleDNAGeneration(id, "current"))
  pipelineHarness.confirmReplacement(harness)
  while harness.pendingParts do pipelineHarness.confirmParts(harness) end
  if harness.pendingTuning then pipelineHarness.confirmTuning(harness) end
  local result = harness.main.requestState().lastResult
  equal(result.code, "dna_replay_partial")
  local found = false
  for _, deviation in ipairs(result.details.deviations or {}) do
    if deviation.reason == "replay_current_lock_preserved" then found = true end
  end
  truthy(found)
end

tests.restore_snapshot_ignores_current_creative_locks = function()
  local harness = pipelineHarness.new()
  truthy(pipelineHarness.driveSuccess(harness, "fullRandom"))
  truthy(harness.main.saveVehicleDNA("Restore Ignores Locks"))
  local id = harness.main.requestState().garage.entries[1].id
  truthy(harness.main.updateLockProfile({
    vehicle = true, configuration = true, categories = {body = true, tuning = true, paint = true},
  }))
  harness.modelKey, harness.configPath = "fixture_old", "/vehicles/fixture_old/original.pc"
  truthy(harness.main.restoreVehicleDNA(id, "exact", false))
  pipelineHarness.confirmReplacement(harness)
  while harness.pendingParts do pipelineHarness.confirmParts(harness) end
  if harness.pendingTuning then pipelineHarness.confirmTuning(harness) end
  equal(harness.main.requestState().lastResult.code, "dna_restore_exact")
end

tests.lock_profile_migrates_and_persists_separately = function()
  local value = settings.validate({schemaVersion = 3})
  equal(value.schemaVersion, 9)
  equal(value.lockProfile.kind, "soturineVehicleDNALockProfile")
  local locked = vehicleDNALocks.applyPatch(value.lockProfile, {
    vehicle = true, categories = {engine = true}, tuning = {all = true},
  })
  truthy(locked.vehicle)
  truthy(locked.categories.engine)
  truthy(locked.tuning.all)
end

tests.lock_categories_use_slot_evidence_and_unknown_fallback = function()
  equal(vehicleDNALocks.classifySlot({id = "mainEngine", description = "Engine"}), "engine")
  equal(vehicleDNALocks.classifySlot({id = "frontWheelTire", path = "/wheels/front/tire/"}), "tires")
  equal(vehicleDNALocks.classifySlot({id = "mystery", description = "Unmapped component"}), "other")
  local category, reason = vehicleDNALocks.classifySlot({
    id = "navigation_unit", description = "Generic attachment", path = "/body/navigation_unit",
  })
  equal(category, "electronics")
  truthy(reason:find("slot_id_token", 1, true) ~= nil)
  equal(vehicleDNALocks.classifySlot({
    id = "generic_attachment", description = "Left Antenna", path = "/body/antenna_left",
  }), "electronics")
  equal(vehicleDNALocks.classifySlot({
    id = "unknown_mount", allowTypes = {"combustion_engine"}, path = "/body/unknown_mount",
  }), "engine")
  equal(vehicleDNALocks.classifySlot({
    id = "unknown_mount", currentPart = "race_suspension_arm", path = "/body/engine/unknown_mount",
  }), "suspension")
  equal(vehicleDNALocks.classifySlot({
    id = "unknown", path = "/body/navigation_unit",
  }), "electronics")
  category, reason = vehicleDNALocks.classifySlot({id = "unknown", path = "/body/mod_brand_widget"})
  equal(category, "body")
  truthy(reason:find("path_ancestry_token", 1, true) ~= nil)
  equal(vehicleDNALocks.classifySlot({
    id = "wheel_tire", description = "ModBrand Competition Product", path = "/body/engine/suspension/wheel_tire",
  }), "tires")
  equal(vehicleDNALocks.classifySlot({
    id = "modbrand_flux_capacitor", description = "ModBrand Flux Capacitor",
  }), "other")
end

tests.lock_summary_reports_bounded_category_slot_and_field_counts = function()
  local profile = vehicleDNALocks.normalize({
    vehicle = true, categories = {engine = true, paint = true},
    slots = {["/engine/"] = true}, tuning = {all = true},
    paints = {fields = {[1] = {metallic = true}}},
  })
  local value = vehicleDNALocks.summary(profile)
  equal(value.categories, 2)
  equal(value.unlockedCategories, #vehicleDNALocks.CATEGORIES - 2)
  equal(value.slots, 1)
  equal(value.tuning, 1)
  equal(value.paint, 1)
  equal(value.locked, 6)
end

tests.slot_and_part_locks_resolve_without_silent_substitution = function()
  local scan = assert(slotScanner.scan(fixtures.nestedTree, {}))
  local profile = vehicleDNALocks.normalize({
    slots = {["/engine/"] = {slotId = "engine", partName = "engine_a"}},
    parts = {["/accessory/"] = {slotId = "accessory", partName = "part_missing"}},
  })
  truthy(vehicleDNALocks.isSlotLocked(profile, scan.byPath["/engine/"]))
  local resolution = vehicleDNALocks.resolve(profile, scan)
  equal(resolution.unresolvedCount, 1)
  equal(resolution.unresolved[1].kind, "part")
end

tests.reroll_part_plan_preserves_locked_slots = function()
  local scan = assert(slotScanner.scan(fixtures.nestedTree, {}))
  local profile = vehicleDNALocks.normalize({categories = {engine = true}})
  local tree = mutationEngine.plan(scan, nil, fullMutationPolicy(false), rng.new("locked-plan"), {
    independentSubstreams = true,
    categoryForSlot = vehicleDNALocks.classifySlot,
    isLocked = function(slot) return vehicleDNALocks.isSlotLocked(profile, slot) end,
  })
  equal(tree.children.engine.chosenPartName, "engine_a")
end

tests.reroll_tuning_and_paint_preserve_individual_locks = function()
  local values = {independentA = 5, independentB = 0}
  local policy = mutationPolicy.fromSettings({chaos = 100, allowMissingParts = false})
  local randomized = tuningPipeline.plan(fixtures.variables, values, policy, rng.new("tuning-lock"), {
    isLocked = function(name) return name == "independentA" end,
  })
  equal(randomized.independentA, 5)
  local paints = {{baseColor = {0.2, 0.3, 0.4, 1}, metallic = 0.4, roughness = 0.5, clearcoat = 0.5, clearcoatRoughness = 0.2}}
  local painted = paintRandomizer.randomize(paints, policy, rng.new("paint-lock"), {
    independentSubstreams = true,
    isFieldLocked = function(_, field) return field == "metallic" end,
  })
  equal(painted[1].metallic, 0.4)
end

tests.reroll_independent_substreams_survive_unrelated_category_locks = function()
  local scan = assert(slotScanner.scan(fixtures.nestedTree, {}))
  local policy = fullMutationPolicy(false)
  local first = mutationEngine.plan(scan, nil, policy, rng.new("independent-locks"), {
    independentSubstreams = true, categoryForSlot = vehicleDNALocks.classifySlot,
  })
  local second = mutationEngine.plan(scan, nil, policy, rng.new("independent-locks"), {
    independentSubstreams = true, categoryForSlot = vehicleDNALocks.classifySlot,
    isLocked = function(slot) return vehicleDNALocks.classifySlot(slot) == "accessories" end,
  })
  equal(first.children.engine.chosenPartName, second.children.engine.chosenPartName)
end

tests.mutation_seed_and_lineage_are_deterministic = function()
  local parent = sampleDNA({id = "dna-parent"})
  local first = assert(vehicleDNAMutations.deriveSeed(parent.generation.seed, parent.id, 2, "small"))
  local second = assert(vehicleDNAMutations.deriveSeed(parent.generation.seed, parent.id, 2, "small"))
  equal(first, second)
  local lineage = assert(vehicleDNAMutations.lineage(parent, 2, "small", "mutation"))
  equal(lineage.parentId, parent.id)
  equal(lineage.rootId, parent.id)
  equal(lineage.generation, 1)
end

tests.mutation_strengths_are_bounded_direct_presets = function()
  equal(vehicleDNAMutations.settingsForStrength({chaos = 99}, "small").chaos, 25)
  equal(vehicleDNAMutations.settingsForStrength({chaos = 1}, "medium").chaos, 60)
  equal(vehicleDNAMutations.settingsForStrength({chaos = 1}, "wild").chaos, 100)
  equal(vehicleDNAMutations.settingsForStrength({}, "unknown"), nil)
end

tests.mutation_parent_is_immutable_children_are_unique_and_depth_is_bounded = function()
  local parent = sampleDNA({id = "mutation-root", name = "Immutable Parent"})
  local original = util.deepCopy(parent)
  local library = assert(vehicleDNAStorage.add(vehicleDNAStorage.create(10), parent))
  local child = util.deepCopy(parent)
  child.id, child.name = "mutation-root", "Mutation Child"
  child.lineage = assert(vehicleDNAMutations.lineage(parent, 1, "medium", "mutation"))
  library, _, child.id = vehicleDNAStorage.add(library, child)
  truthy(library)
  truthy(child.id ~= parent.id)
  truthy(util.deepEqual(vehicleDNAStorage.find(library, parent.id), original, 1e-8))
  equal(vehicleDNAMutations.nextIndex(library, parent.id), 2)
  local tooDeep = util.deepCopy(parent)
  tooDeep.lineage = {rootId = parent.id, generation = vehicleDNAMutations.MAX_LINEAGE_DEPTH}
  equal(vehicleDNAMutations.lineage(tooDeep, 2, "wild", "mutation"), nil)
end

tests.garage_metadata_filters_and_parent_delete_are_migratable = function()
  local library = vehicleDNAStorage.create(10)
  library = assert(vehicleDNAStorage.add(library, sampleDNA({id = "parent", name = "Parent"})))
  local child = sampleDNA({id = "child", name = "Child"})
  child.lineage = {parentId = "parent", rootId = "parent", generation = 1, createdFrom = "mutation"}
  library = assert(vehicleDNAStorage.add(library, child))
  library = assert(vehicleDNAStorage.setPinned(library, "child", true))
  library = assert(vehicleDNAStorage.setRating(library, "child", 5))
  library = assert(vehicleDNAStorage.setTags(library, "child", {"Track", "Orange"}))
  library = assert(vehicleDNAStorage.setCollection(library, "child", "Favorites"))
  local results, total = vehicleDNAStorage.query(library, {filter = "pinned", tag = "track", collection = "Favorites"})
  equal(total, 1)
  equal(results[1].rating, 5)
  library = assert(vehicleDNAStorage.remove(library, "parent"))
  truthy(vehicleDNAStorage.find(library, "child").lineage.parentMissing)
end

tests.garage_sort_and_pagination_are_bounded = function()
  local library = vehicleDNAStorage.create(10)
  for index, name in ipairs({"Zulu", "Alpha", "Mike"}) do
    local entry = sampleDNA({id = "page-" .. index, name = name})
    entry.updatedAt = index
    library = assert(vehicleDNAStorage.add(library, entry))
    library = assert(vehicleDNAStorage.setRating(library, entry.id, index))
  end
  local page, total = vehicleDNAStorage.query(library, {sort = "name", offset = 1, limit = 1})
  equal(total, 3)
  equal(#page, 1)
  equal(page[1].name, "Mike")
  local rated = vehicleDNAStorage.query(library, {sort = "rating", offset = 0, limit = 1})
  equal(rated[1].rating, 3)
end

tests.vehicle_dna_compare_is_field_by_field_not_fingerprint_only = function()
  local slots = {{path = "/engine/", slotId = "engine", partName = "engine_a"}}
  local left, right = sampleDNA({id = "left", slots = slots}), sampleDNA({id = "right", slots = slots})
  right.final.slots[1].partName = "changed_part"
  local comparison = assert(vehicleDNACompare.compare(left, right))
  equal(comparison.equal, false)
  truthy(#comparison.differences > 0)
  equal(comparison.differences[1].section == "slots" or comparison.differences[1].section == "configuration", true)
end

tests.gallery_thumbnail_bounds_and_fallback_are_safe = function()
  local dimensions = assert(vehicleDNAGallery.pngDimensions(fixturePNG(500, 281)))
  equal(dimensions.width, 500)
  equal(vehicleDNAGallery.pngDimensions(fixturePNG(501, 281)), nil)
  local fallback = vehicleDNAGallery.fallback(sampleDNA())
  equal(fallback.kind, "fallback")
  equal(fallback.sourceKind, "unknown")
  truthy(not vehicleDNAGallery.safeId("../../unsafe"):find(".", 1, true))
  equal(vehicleDNAGallery.pngDimensions(fixturePNG(32, 18) .. string.rep("x", vehicleDNAGallery.MAX_BYTES)), nil)
end

tests.vdna_zip_roundtrip_validates_crc_manifest_and_limits = function()
  local files, manifest = packageFixture(false)
  local archive = assert(vehicleDNAPackage.build(files))
  local inspected = assert(vehicleDNAPackage.inspect(archive))
  truthy(vehicleDNAPackage.validateManifest(manifest, inspected, fakeSHA))
  equal(inspected.entries["README.txt"], files["README.txt"])
  truthy(not inspected.entries["mod.jbeam"])
end

tests.vdna_zip_rejects_traversal_duplicate_symlink_and_bomb_shapes = function()
  local files = packageFixture(true)
  local archive = assert(vehicleDNAPackage.build(files))
  local traversed = archive:gsub("README%.txt", "../bad.txt?")
  equal(vehicleDNAPackage.inspect(traversed), nil)
  local duplicated = archive:gsub("manifest%.json", "thumbnail.png")
  equal(vehicleDNAPackage.inspect(duplicated), nil)
  local central = assert(archive:find("PK\1\2", 1, true))
  local function byteAt(value, index, byte)
    return value:sub(1, index - 1) .. string.char(byte) .. value:sub(index + 1)
  end
  local symlink = byteAt(archive, central + 5, 3)
  symlink = byteAt(symlink, central + 41, 160)
  equal(vehicleDNAPackage.inspect(symlink), nil)
  local bomb = byteAt(archive, central + 20, 1)
  bomb = byteAt(bomb, central + 21, 0)
  bomb = byteAt(bomb, central + 22, 0)
  bomb = byteAt(bomb, central + 23, 0)
  equal(vehicleDNAPackage.inspect(bomb), nil)
end

tests.vdna_manifest_rejects_missing_checksum_and_future_package_version = function()
  local files, manifest = packageFixture(false)
  local inspected = assert(vehicleDNAPackage.inspect(assert(vehicleDNAPackage.build(files))))
  manifest.files[1].sha256 = string.rep("0", 64)
  equal(vehicleDNAPackage.validateManifest(manifest, inspected, fakeSHA), false)
  local _, cleanManifest = packageFixture(false)
  cleanManifest.files[#cleanManifest.files + 1] = {name = "thumbnail.png", bytes = 0, sha256 = string.rep("0", 64)}
  equal(vehicleDNAPackage.validateManifest(cleanManifest, inspected, fakeSHA), false)
  local _, futureManifest = packageFixture(false)
  futureManifest.packageVersion = vehicleDNAPackage.PACKAGE_VERSION + 1
  equal(vehicleDNAPackage.validateManifest(futureManifest, inspected, fakeSHA), false)
end

tests.vdna_zip_truncation_and_local_offset_corruption_fail_closed = function()
  local files = packageFixture(false)
  local archive = assert(vehicleDNAPackage.build(files))
  local ok, inspected = pcall(vehicleDNAPackage.inspect, archive:sub(1, #archive - 7))
  truthy(ok)
  equal(inspected, nil)
  local central = assert(archive:find("PK\1\2", 1, true))
  local corrupted = archive:sub(1, central + 41) .. string.char(255, 255, 255, 127) .. archive:sub(central + 46)
  ok, inspected = pcall(vehicleDNAPackage.inspect, corrupted)
  truthy(ok)
  equal(inspected, nil)
end

tests.imported_origin_is_preserved_while_local_ids_stay_unique = function()
  local library = vehicleDNAStorage.create(10)
  local first = sampleDNA({id = "foreign-origin"})
  first.lineage = {originId = first.id, importedAt = 10, importStrategy = "validated_json_object"}
  local firstId, secondId
  library, _, firstId = vehicleDNAStorage.add(library, first)
  library, _, secondId = vehicleDNAStorage.add(library, first)
  truthy(firstId ~= secondId)
  equal(vehicleDNAStorage.find(library, secondId).lineage.originId, "foreign-origin")
end

tests.vdna_json_envelope_roundtrips_through_public_import = function()
  local harness = pipelineHarness.new()
  local entry = sampleDNA({id = "json-origin", name = "JSON Envelope"})
  truthy(harness.main.importVehicleDNA(vehicleDNAPackage.envelope(entry)))
  truthy(harness.main.importVehicleDNA(vehicleDNAPackage.envelope(entry)))
  local first, second = harness.library.entries[1], harness.library.entries[2]
  equal(first.lineage.originId, "json-origin")
  equal(second.lineage.originId, "json-origin")
  truthy(first.id ~= second.id)
end

tests.reroll_unlocked_creates_pending_dna_without_changing_locked_state = function()
  local harness = pipelineHarness.new()
  truthy(harness.main.updateLockProfile({
    configuration = true,
    categories = {body = true, engine = true, transmission = true, drivetrain = true, suspension = true,
      brakes = true, steering = true, wheels = true, tires = true, aero = true, interior = true,
      electronics = true, accessories = true, props = true, other = true, tuning = true, paint = true},
    tuning = {all = true}, paints = {all = true},
  }))
  truthy(harness.main.rerollUnlocked({seed = "reroll-locked"}))
  for _ = 1, 16 do
    if not harness.main.requestState().busy then break end
    harness.now = harness.now + 0.1
    harness.main.onUpdate()
  end
  local state = harness.main.requestState()
  equal(state.lastResult.code, "reroll_unlocked_completed")
  truthy(state.garage.pendingSave)
end

tests.dna_mutation_loads_parent_base_and_creates_child_lineage = function()
  local harness = pipelineHarness.new()
  truthy(pipelineHarness.driveSuccess(harness, "fullRandom"))
  truthy(harness.main.saveVehicleDNA("Mutation Parent"))
  local id = harness.main.requestState().garage.entries[1].id
  harness.modelKey, harness.configPath = "fixture_old", "/vehicles/fixture_old/original.pc"
  truthy(harness.main.mutateVehicleDNA(id, "small", {mutationIndex = 1}))
  equal(harness.pendingReplacement.modelKey, "fixture_new")
  pipelineHarness.confirmReplacement(harness)
  for _ = 1, 24 do
    if harness.pendingReplacement then pipelineHarness.confirmReplacement(harness)
    elseif harness.pendingParts then pipelineHarness.confirmParts(harness)
    elseif harness.pendingTuning then pipelineHarness.confirmTuning(harness)
    elseif not harness.main.requestState().busy then break
    else harness.now = harness.now + 0.1; harness.main.onUpdate() end
  end
  local state = harness.main.requestState()
  equal(state.lastResult.code, "dna_mutation_completed")
  truthy(state.garage.pendingSave)
end

tests.alpha2_png_integrity_contract = function()
  local valid = fixturePNG(32, 18)
  truthy(pngValidator.validate(valid))
  equal(pngValidator.validate(valid .. "x"), nil)
  local corrupt = valid:sub(1, 45) .. string.char((valid:byte(46) + 1) % 256) .. valid:sub(47)
  equal(pngValidator.validate(corrupt), nil)
  equal(pngValidator.validate(valid:sub(1, #valid - 12)), nil)
  local ihdr = valid:sub(9, 33)
  equal(pngValidator.validate(valid:sub(1, 33) .. ihdr .. valid:sub(34)), nil)
  local bomb = valid:sub(1, 33)
  local function chunk(kind, data) return be32(#data) .. kind .. data .. be32(pngValidator.crc32(kind .. data)) end
  for _ = 1, 129 do bomb = bomb .. chunk("tEXt", "x") end
  bomb = bomb .. chunk("IDAT", "x") .. chunk("IEND", "")
  equal(pngValidator.validate(bomb, {maxBytes = #bomb + 1, maxWidth = 500, maxHeight = 281, maxChunks = 128, maxChunkBytes = 262144, maxIDATBytes = 262144}), nil)
end

tests.alpha2_lock_model_binding_contract = function()
  local profile = vehicleDNALocks.normalize({
    boundModelKey = "model_a", boundConfigKey = "/vehicles/model_a/base.pc",
    configuration = true, parts = {["/body/"] = {partName = "body_a"}},
  })
  truthy(vehicleDNALocks.requiresModel(profile))
  local compatible = vehicleDNALocks.preflight(profile, "model_a", "/vehicles/model_a/base.pc", {
    byPath = {["/body/"] = {path = "/body/", currentPart = "body_a", candidates = {"body_a"}}},
  })
  truthy(compatible.valid)
  local incompatible = vehicleDNALocks.preflight(profile, "model_b", "/vehicles/model_b/base.pc", {byPath = {}})
  truthy(not incompatible.valid and incompatible.unresolvedCount > 0)
end

tests.alpha2_generator_legacy_restore_contract = function()
  local legacy = sampleDNA()
  truthy(vehicleDNASchema.validateEntry(legacy))
  equal(vehicleDNASchema.GENERATOR_VERSION, 6)
  truthy(vehicleDNASchema.isSupportedGenerator(4))
  local modern = sampleDNA()
  modern.generatorVersion = 5
  modern.generation.generatorVersion = 5
  modern.environment.generatorVersion = 5
  modern.base.modelKey = "parent_model"
  modern.final.modelKey = "wild_model"
  refreshDNAFingerprints(modern)
  truthy(vehicleDNASchema.validateEntry(modern))
end

tests.v063_fuel_floor_is_read_back_before_success_and_dna_capture = function()
  local variables = {
    boost = {min = 0, max = 1, default = 0.5, step = 0.1},
    ['$fuel'] = {name = '$fuel', min = 0, max = 60, default = 60, step = 0.5,
      unit = 'L', title = 'Fuel Volume', hideInUI = true},
  }
  local harness = pipelineHarness.new({
    tuningWaves = {{variables = variables}},
    energyStorages = {{name = 'mainTank', type = 'fuelTank', energyType = 'gasoline',
      fuelCapacity = 60, startingFuelCapacity = '$fuel'}},
  })
  harness.tuning['$fuel'] = 0
  truthy(pipelineHarness.driveSuccess(harness, 'scramble', {manualSeed = 'fuel-floor-seed'}))
  pipelineHarness.driveActive(harness, 256)
  local state = harness.main.requestState()
  truthy(not state.busy, 'fuel guard remained Busy at ' .. tostring(state.lifecyclePhase))
  truthy(state.lastResult.success)
  near(harness.tuning['$fuel'], 6)
  equal(state.lastResult.details.energyStorages.status, 'readback_confirmed')
  equal(state.lastResult.details.energyStorages.storages[1].status, 'confirmed')
  truthy(type(state.lastResult.details.seed) == 'string' and state.lastResult.details.seed ~= '')
  truthy(state.garage.pendingSave)
  truthy(harness.main.saveVehicleDNA('Fuel Floor DNA'))
  local pendingFuel
  for _, variable in ipairs(harness.library.entries[1].final.tuning or {}) do
    if variable.name == '$fuel' then pendingFuel = variable.value end
  end
  near(pendingFuel, 6)
end

tests.v061_settings_locks_and_seed_migration = function()
  local legacyLocks = vehicleDNALocks.applyPatch(vehicleDNALocks.empty(), {vehicle = true, categories = {body = true}})
  local migrated = settings.validate({schemaVersion = 5, manualSeed = "legacy", lockProfile = legacyLocks})
  equal(migrated.schemaVersion, 9)
  equal(migrated.seedMode, "random")
  truthy(not migrated.rememberLocks)
  equal(vehicleDNALocks.summary(migrated.lockProfile).locked, 0)
  local session = settings.update(migrated, {lockProfile = legacyLocks})
  truthy(vehicleDNALocks.summary(session.lockProfile).locked > 0)
  equal(vehicleDNALocks.summary(settings.forPersistence(session).lockProfile).locked, 0)
  session.rememberLocks = true
  truthy(vehicleDNALocks.summary(settings.forPersistence(session).lockProfile).locked > 0)
end

tests.v061_target_deadline_uses_wall_clock_while_paused = function()
  local tracker = vehicleTargetTracker.create({
    token = "wall", operationId = "SCR-wall", operationGeneration = 1,
    phaseGeneration = 1, targetGeneration = 1, modelKey = "fixture", startedAt = 0, timeout = 1,
  })
  local status, reason = vehicleTargetTracker.observe(tracker, "wall", nil, 1.1, {
    operationId = "SCR-wall", operationGeneration = 1, phaseGeneration = 1,
    targetGeneration = 1, waitingForSimulation = true,
  })
  equal(status, "failed")
  equal(reason, "target_callback_missing")
end

tests.v079_external_clock_stalls_and_discontinuities_are_contaminated_not_overruns = function()
  local source = timeSource.create(function() return 0 end)
  timeSource.sample(source, 0.016, 0.016, 0.016, false, 0)
  truthy(source.clockStalledThisFrame)
  local budgets = p1.frameBudget.create({idleBudgetMs = 0.2})
  local continued, warned, classification = p1.frameBudget.check(
    budgets, "onUpdate:idle", 50, 0.2, 0, nil, {
      clockStalled = source.clockStalledThisFrame,
      clockDiscontinuity = source.clockDiscontinuityThisFrame,
      externalClockDelta = source.externalClockDelta,
    }
  )
  truthy(continued); equal(warned, false); equal(classification, "contaminated")
  equal(budgets.totalExceeded, 0); equal(budgets.totalContaminated, 1)
  timeSource.sample(source, 0.016, 0.016, 0.016, false, 2)
  truthy(source.clockDiscontinuityThisFrame)
  local snapshot = timeSource.snapshot(source)
  truthy(snapshot.clockDiscontinuityThisFrame)
  truthy(snapshot.externalClockDelta > 1)
end

tests.v067_domain_operations_isolate_chaos_race_and_garage = function()
  local state = domainOperations.create()
  local race = assert(domainOperations.begin(state, {
    domain = "race", operationId = "race-1", action = "generate_cars",
    expectedSlot = 3, sourceVehicleId = 1, createdAt = 1,
  }))
  local raceToken = domainOperations.callbackToken(race, "spawn", {expectedSlot = 3})
  truthy(domainOperations.registerCandidate(state, raceToken, 103, {created = true}))
  truthy(domainOperations.acceptVehicle(state, race, 103, "race_competitor"))

  local chaos = assert(domainOperations.begin(state, {
    domain = "chaos", operationId = "chaos-1", action = "fullRandom",
    sourceVehicleId = 1, createdAt = 2,
  }))
  local chaosToken = domainOperations.callbackToken(chaos, "replace")
  truthy(domainOperations.registerCandidate(state, chaosToken, 2, {created = true}))
  local allowed, reason = domainOperations.canMutate(state, chaos, 103)
  equal(allowed, false); equal(reason, "race_competitor_requires_explicit_transfer")
  local duplicateRace, duplicateRaceReason = domainOperations.validateCallback(state, raceToken)
  equal(duplicateRace, false); equal(duplicateRaceReason, "callback_already_consumed")
  truthy(domainOperations.validateCallback(state, domainOperations.callbackToken(race, "probe")))

  local nextRace, superseded = domainOperations.begin(state, {
    domain = "race", operationId = "race-2", action = "generate_cars", createdAt = 3,
  })
  truthy(nextRace); equal(superseded.terminalState, "superseded")
  local valid, staleReason = domainOperations.validateCallback(state, raceToken)
  equal(valid, false); equal(staleReason, "ignored_stale_callback")
  local duplicateChaos, duplicateChaosReason = domainOperations.validateCallback(state, chaosToken)
  equal(duplicateChaos, false); equal(duplicateChaosReason, "callback_already_consumed")
  truthy(domainOperations.validateCallback(state, domainOperations.callbackToken(chaos, "probe")))

  local garage = assert(domainOperations.begin(state, {
    domain = "garage", operationId = "garage-1", action = "restore", sourceVehicleId = 7,
  }))
  equal(garage.generation, 1)
  local report = domainOperations.summary(state)
  equal(report.domains.chaos.operationId, "chaos-1")
  equal(report.domains.race.operationId, "race-2")
  equal(report.domains.garage.operationId, "garage-1")
end

tests.v074_race_focus_slots_and_dna_are_isolated = function()
  local currentVehicleId, entered = 42, {}
  local isolated, focus = raceFocusGuard.restore({
    playerVehicleId = 7, candidateVehicleId = 42,
    getCurrentVehicleId = function() return true, currentVehicleId end,
    enterVehicle = function(vehicleId) entered[#entered + 1] = vehicleId; currentVehicleId = vehicleId; return true end,
  })
  truthy(isolated)
  truthy(focus.restored)
  equal(focus.stolenFocusVehicleId, 42)
  equal(currentVehicleId, 7)
  equal(entered[1], 7)
  local reused, reusedReason = raceFocusGuard.restore({
    playerVehicleId = 7, candidateVehicleId = 7,
    getCurrentVehicleId = function() return true, 7 end,
    enterVehicle = function() error("player must not be used as candidate") end,
  })
  equal(reused, false); equal(reusedReason, "race_candidate_is_player")

  local lineup = assert(raceManager.create({count = 3, episodeSeed = "v074-race", preset = "Maximum Chaos"}))
  local function acceptedResult(model)
    return {success = true, details = {
      model = model, configuration = "base", verifiedTraits = {
        modelKey = model, configuration = "base", sourceKind = "official", vehicleClass = "Car",
      },
      safety = {runtimeIntegrity = "HEALTHY", drivability = "PARTIAL", chaosAcceptance = "ACCEPT_WITH_WARNING"},
      lifecycleAcceptance = {
        finalValidationPassed = true, busy = false,
        pendingWrites = 0, pendingTimers = 0, pendingCallbacks = 0,
      },
    }}
  end
  local first = assert(raceManager.nextCompetitor(lineup))
  truthy(raceManager.record(lineup, 1, acceptedResult("a"), sampleDNA({id = "v074-a"}), first.targetGeneration))
  first.currentVehicleId, first.managedHandle = 101, "fixture-v074-a"
  equal(first.status, "ready_with_warnings")
  truthy(first.dna ~= nil)
  local second = assert(raceManager.nextCompetitor(lineup))
  truthy(raceManager.record(lineup, 2, {success = false, code = "fixture_failure", message = "failed"},
    sampleDNA({id = "must-not-persist"}), second.targetGeneration))
  equal(second.status, "failed")
  equal(second.dna, nil)
  local third = assert(raceManager.nextCompetitor(lineup))
  truthy(raceManager.record(lineup, 3, acceptedResult("c"), sampleDNA({id = "v074-c"}), third.targetGeneration))
  third.currentVehicleId, third.managedHandle = 103, "fixture-v074-c"
  equal(third.status, "ready_with_warnings")
  equal(raceManager.nextCompetitor(lineup), nil)
  local summary = raceManager.summary(lineup)
  equal(summary.ready, 2)
  equal(summary.failed, 1)
  equal(lineup.generationState, "lineup_partial")
  truthy(first.dna ~= nil)

  local invalidLineup = assert(raceManager.create({count = 2, episodeSeed = "invalid-dna", preset = "Maximum Chaos"}))
  local invalid = assert(raceManager.nextCompetitor(invalidLineup))
  truthy(raceManager.record(invalidLineup, 1, acceptedResult("invalid"), {id = "not-a-dna"}, invalid.targetGeneration))
  equal(invalid.status, "failed")
  equal(invalid.failureCode, "lineup_dna_invalid")
  equal(invalid.dna, nil)
  truthy(raceManager.nextCompetitor(invalidLineup) ~= nil)

  local domains, removed = domainOperations.create(), {}
  local slotA = assert(domainOperations.begin(domains, {
    domain = "race", operationId = "slot-a", action = "fullRandom", expectedSlot = 1,
  }))
  local tokenA = domainOperations.callbackToken(slotA, "spawn", {expectedSlot = 1, expectedVehicleId = 101})
  truthy(domainOperations.registerCandidate(domains, tokenA, 101, {created = true}))
  truthy(domainOperations.acceptVehicle(domains, slotA, 101, "race_competitor", 7))
  truthy(domainOperations.terminal(domains, slotA, "completed"))
  local slotB = assert(domainOperations.begin(domains, {
    domain = "race", operationId = "slot-b", action = "fullRandom", expectedSlot = 2,
  }))
  local tokenB = domainOperations.callbackToken(slotB, "spawn", {expectedSlot = 2, expectedVehicleId = 102})
  truthy(domainOperations.registerCandidate(domains, tokenB, 102, {created = true}))
  truthy(domainOperations.terminal(domains, slotB, "failed"))
  domainOperations.reap(domains, function(vehicleId) removed[#removed + 1] = vehicleId; return true end,
    {domain = "race", operationId = "slot-b", budgetMs = 10, maxItems = 8, clock = function() return 0 end})
  equal(removed[1], 102)
  equal(#removed, 1)
  equal(domainOperations.ownership(domains, 101).accepted, true)
  equal(domainOperations.ownership(domains, 101).removed, nil)
end

-- Seen live: every DNA saved after a Scramble was "incompatible", because the slots
-- of its engine do not exist until that engine is back on the vehicle.
tests.v080_dna_slots_below_a_part_still_to_be_restored_are_pending = function()
  local function slot(path, parent, part, candidates, parentPart)
    return {path = path, id = path:match("([^/]+)/$"), parentPath = parent, parentPart = parentPart,
      currentPart = part, candidates = candidates or {part}, depth = select(2, path:gsub("/", "")) - 1,
      keys = {}}
  end
  local entry = sampleDNA({slots = {
    {path = "/engine/", slotId = "engine", partName = "engine_v8"},
    {path = "/engine/header_v8/", slotId = "header_v8", parentPath = "/engine/", parentPart = "engine_v8", partName = "race", coreSlot = true},
  }})
  entry.final.tuning = {{name = "$toe_F", value = 1.01}, {name = "$boost", value = 12}}
  local function environment(scan, variables, baseLoaded)
    return {
      modelsByKey = {fixture_model = {}}, configs = {{modelKey = "fixture_model", key = "base", path = entry.base.configPath}},
      scan = scan, variables = variables, paints = {}, gameVersion = "fixture", extensionVersion = "0.4.0-alpha.2",
      generatorVersion = 4, currentConfigPath = entry.base.configPath, baseLoaded = baseLoaded,
    }
  end
  entry.final.paints = {}
  local stock = {slots = {
    slot("/engine/", nil, "engine_i4", {"engine_i4", "engine_v8"}),
    slot("/engine/header_i4/", "/engine/", "stock", nil, "engine_i4"),
  }}
  local toe = {["$toe_F"] = {min = 1.02, max = 0.98}}
  local before = vehicleDNACompatibility.evaluate(entry, environment(stock, toe), "exact")
  equal(before.status, "target_inspection_required"); equal(before.pending, 1); equal(before.blocking, 0)
  local loaded = vehicleDNACompatibility.evaluate(entry, environment(stock, toe, true), "exact")
  equal(loaded.status, "exact"); equal(loaded.missing, 0)
  local _, issues = vehicleDNARestore.desiredByResolvedPath(entry, stock, "exact")
  equal(#issues, 0)

  -- With the engine in place the same absence is a real incompatibility.
  local restored = {slots = {slot("/engine/", nil, "engine_v8", {"engine_i4", "engine_v8"})}}
  local missing = vehicleDNACompatibility.evaluate(entry, environment(restored, toe, true), "exact")
  equal(missing.status, "incompatible"); truthy(missing.blocking > 0)
  local gone = vehicleDNACompatibility.evaluate(entry, environment({slots = {
    slot("/engine/", nil, "engine_i4", {"engine_i4"}),
  }}, toe, true), "exact")
  equal(gone.status, "incompatible")
  local values = vehicleDNARestore.tuningValues(entry, {["$toe_F"] = {min = 1.02, max = 0.98}, ["$boost"] = {min = 0, max = 20}}, "exact")
  equal(values["$toe_F"], 1.01); equal(values["$boost"], 12)
end

-- Live 0.41 finding: after Full Random the game still listed 16 values of a suspension
-- that was gone, the DNA saved them and Restore Exact then demanded them back.
tests.v080_dna_ignores_tuning_of_parts_that_are_gone = function()
  local normalizer = require("ge/extensions/soturineChaosRandomizer/vehicleDNANormalizer")
  local restore = require("ge/extensions/soturineChaosRandomizer/vehicleDNARestore")
  local declared = {["$boost"] = {min = 0, max = 10, val = 4, title = "Boost"}}
  local tuning = normalizer.normalizeTuning(declared, {["$boost"] = 4, ["$camber_FR"] = 0.935})
  equal(#tuning, 1); equal(tuning[1].name, "$boost")
  equal(#normalizer.normalizeTuning(nil, {["$boost"] = 4}), 1, "without declarations nothing proves a leftover")
  local old = {final = {tuning = {
    {name = "$boost", value = 4, minimum = 0, maximum = 10, title = "Boost"},
    {name = "$camber_FR", value = 0.935},
  }}}
  local values, issues = restore.tuningValues(old, declared, "exact")
  equal(values["$boost"], 4); equal(#issues, 0)
  old.final.tuning[2].minimum, old.final.tuning[2].maximum = 0.9, 1.1
  values, issues = restore.tuningValues(old, declared, "exact")
  equal(#issues, 1); equal(issues[1].reason, "tuning_missing")
end

return tests
