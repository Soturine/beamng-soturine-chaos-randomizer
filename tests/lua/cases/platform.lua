local S = require("tests/lua/support")
local assert = S.assert
local contentIndex = S.contentIndex
local crc32 = S.crc32
local equal = S.equal
local near = S.near
local operationState = S.operationState
local p1 = S.p1
local p2 = S.p2
local performanceMetrics = S.performanceMetrics
local pngValidator = S.pngValidator
local settings = S.settings
local timeSource = S.timeSource
local transactionalJSON = S.transactionalJSON
local truthy = S.truthy
local userDataMigration = S.userDataMigration
local util = S.util
local root = S.root

local tests = {}

tests.crc32_canonical_vectors = function()
  equal(crc32.digest(""), 0)
  equal(crc32.digest("123456789"), 3421780262)
  equal(crc32.digest("The quick brown fox jumps over the lazy dog"), 1095738169)
  equal(crc32.digest({}), nil)
end

tests.performance_metrics_are_bounded_and_report_percentiles = function()
  local metrics = performanceMetrics.create({sampleLimit = 8, eventLimit = 16})
  for value = 1, 100 do truthy(performanceMetrics.record(metrics, "onUpdate", value)) end
  truthy(not performanceMetrics.record(metrics, "onUpdate", 0 / 0))
  for index = 1, 20 do performanceMetrics.recordEvent(metrics, "ui", index / 20) end
  local report = performanceMetrics.snapshot(metrics, 1)
  equal(report.categories.onUpdate.count, 100)
  equal(report.categories.onUpdate.sampleCount, 8)
  truthy(report.categories.onUpdate.p50 <= report.categories.onUpdate.p95)
  truthy(report.categories.onUpdate.p95 <= report.categories.onUpdate.p99)
  equal(report.categories.onUpdate.max, 100)
  equal(report.eventRates.ui.count, 20)
  equal(report.eventRates.ui.perSecond, 16)
end

tests.settings_migration = function()
  local migrated = settings.validate({
    schemaVersion = 0,
    chaos = 140,
    allowEmptyParts = false,
    fairMode = false,
    historyLimit = 0,
  })
  equal(migrated.schemaVersion, 9)
  equal(migrated.chaos, 100)
  equal(migrated.allowMissingParts, false)
  equal(migrated.selectionFairness, "configuration")
  equal(migrated.historyLimit, 1)
end

tests.blacklist_details_are_present_in_public_state = function()
  local index = contentIndex.create()
  local context = {modelKey = "car", configKey = "bad", seed = "0000-0001", timestamp = 5}
  for _ = 1, 3 do contentIndex.recordFailure(index, "config", context, {code = "vehicle_replace_rejected", seed = context.seed}) end
  equal(index.lastBlocked.type, "config")
  equal(index.lastBlocked.failureCount, 3)
  equal(index.lastBlocked.seed, "0000-0001")
end

tests.diagnostic_history_is_bounded = function()
  local diagnostics = require("ge/extensions/soturineChaosRandomizer/diagnostics")
  local state = diagnostics.create(function() end)
  diagnostics.setEnabled(state, true)
  for value = 1, 250 do diagnostics.write(state, "D", "fixture", {value = value}) end
  equal(#diagnostics.snapshot(state), 200)
end

tests.settings_schema_two_migrates_to_four = function()
  local value = settings.validate({schemaVersion = 2, dnaLimit = 25, autoSaveDNA = true})
  equal(value.schemaVersion, 9)
  equal(value.dnaLibraryLimit, 25)
  equal(value.autoSaveDNA, false)
end

tests.v062_pause_transitions_are_diagnostic_only = function()
  local now = 0
  local clocks = timeSource.create(function() return now end)
  local state = operationState.create(function() return now end, 10)
  truthy(operationState.begin(state, "fullRandom", 1, 10))
  local generation = state.operationGeneration
  local targetGeneration = state.targetGeneration
  now = 0.1
  timeSource.sample(clocks, 0.1, 0, 0.1, true, now)
  now = 0.2
  timeSource.sample(clocks, 0.1, 0.1, 0.1, false, now)
  equal(clocks.pauseTransitions, 2)
  equal(state.operationGeneration, generation)
  equal(state.targetGeneration, targetGeneration)
end

tests.v062_diagnostics_redact_personal_paths = function()
  local diagnostics = require("ge/extensions/soturineChaosRandomizer/diagnostics")
  local state = diagnostics.create(function() end)
  diagnostics.setEnabled(state, true)
  diagnostics.write(state, "E", "fixture", {
    path = "C:" .. [[\Users\private-name\Documents\secret.json]], nested = {safe = "/settings/mod.json"},
  })
  local records = diagnostics.snapshot(state)
  equal(records[1].details.path, "<redacted-user-path>")
  equal(records[1].details.nested.safe, "/settings/mod.json")
end

tests.v061_compact_ui_contract = function()
  local function read(path)
    local file = assert(io.open(root .. path, "rb"))
    local value = file:read("*a")
    file:close()
    return value
  end
  local app = read("/ui/modules/apps/soturineChaosRandomizer/app.vue")
  local shell = read("/ui/modules/apps/soturineChaosRandomizer/components/shell/AppShell.vue")
  local navigation = read("/ui/modules/apps/soturineChaosRandomizer/components/shell/AppNavigation.vue")
  local garage = read("/ui/modules/apps/soturineChaosRandomizer/components/garage/GaragePanel.vue")
  local race = read("/ui/modules/apps/soturineChaosRandomizer/components/race/RacePanel.vue")
  local css = read("/ui/modules/apps/soturineChaosRandomizer/styles/app.css")
  local fox = read("/ui/modules/apps/soturineChaosRandomizer/assets/branding/fox-64.png")
  for _, key in ipairs({"chaos", "garage", "race", "settings"}) do
    truthy(navigation:find('"' .. key .. '"', 1, true), key)
  end
  for _, key in ipairs({"saved", "compare", "share"}) do truthy(garage:find('"' .. key .. '"', 1, true), key) end
  for _, key in ipairs({"setup", "formation", "behavior", "start"}) do truthy(race:find('"' .. key .. '"', 1, true), key) end
  truthy(app:find("<AppShell />", 1, true))
  truthy(shell:find("layout.compact", 1, true))
  truthy(css:find(".scr%-compact") ~= nil)
  truthy(css:find("prefers%-reduced%-motion") ~= nil)
  local foxReport = pngValidator.validate(fox, {
    maxBytes = 32768, maxWidth = 64, maxHeight = 64, maxChunks = 128,
    maxChunkBytes = 32768, maxIDATBytes = 32768,
  })
  truthy(foxReport and foxReport.width == 64 and foxReport.height == 64)
end

tests.v069_profiler_disabled_reset_overflow_and_capabilities = function()
  local metrics = performanceMetrics.create({
    enabled = false, sampleLimit = 8,
    toolSource = {timeprobe = {}, gcprobe = function() end, luaProfiler = {}},
  })
  truthy(not performanceMetrics.record(metrics, "onUpdate", 1))
  equal(performanceMetrics.snapshot(metrics, 0).categories.onUpdate.count, 0)
  truthy(performanceMetrics.setEnabled(metrics, true))
  for value = 1, 16 do truthy(performanceMetrics.record(metrics, "onUpdate", value)) end
  local report = performanceMetrics.export(metrics, 1)
  local metric = report.categories.onUpdate
  equal(metric.count, 16); equal(metric.sampleCount, 8); equal(metric.totalMs, 136)
  near(metric.meanMs, 8.5); equal(metric.minMs, 1); equal(metric.maxMs, 16)
  equal(metric.p50Ms, 12); equal(metric.p95Ms, 16); equal(metric.p99Ms, 16); equal(metric.lastMs, 16)
  truthy(report.capabilities.timeprobe); truthy(report.capabilities.gcprobe); truthy(report.capabilities.luaProfiler)
  truthy(performanceMetrics.reset(metrics))
  local reset = performanceMetrics.snapshot(metrics, 2).categories.onUpdate
  equal(reset.count, 0); equal(reset.sampleCount, 0); equal(reset.totalMs, 0)
end

tests.v069_frame_budgets_warn_without_cancelling = function()
  local warnings = {}
  local state = p1.frameBudget.create({idleBudgetMs = 0.2}, {warningCooldown = 2})
  local continued, warned = p1.frameBudget.check(state, "idle", 0.1, 0.2, 0, function(value)
    warnings[#warnings + 1] = value
  end)
  truthy(continued); equal(warned, false)
  continued, warned = p1.frameBudget.check(state, "idle", 0.3, 0.2, 0, function(value)
    warnings[#warnings + 1] = value
  end)
  truthy(continued); truthy(warned)
  continued, warned = p1.frameBudget.check(state, "idle", 0.4, 0.2, 1, function(value)
    warnings[#warnings + 1] = value
  end)
  truthy(continued); equal(warned, false)
  continued, warned = p1.frameBudget.check(state, "idle", 0.5, 0.2, 2, function(value)
    warnings[#warnings + 1] = value
  end)
  truthy(continued); truthy(warned); equal(#warnings, 2)
  equal(p1.frameBudget.snapshot(state).totalExceeded, 3)
  equal(p1.frameBudget.normalize({raceBudgetMs = 100}).raceBudgetMs, 20)
end

tests.v069_reusable_buffers_prevent_aliasing_and_stale_release = function()
  local pool = p1.buffers.create({"vehicleIdsBuffer"})
  local first, generation = assert(p1.buffers.acquire(pool, "vehicleIdsBuffer"))
  first[1], first[9], first.metadata = 7, 9, "stale"
  local owned = p1.buffers.copyOut(first)
  equal(owned[1], 7)
  truthy(p1.buffers.release(pool, "vehicleIdsBuffer", generation))
  equal(owned[1], 7, "released storage must not alias copied output")
  local second, nextGeneration = assert(p1.buffers.acquire(pool, "vehicleIdsBuffer"))
  equal(second, first); equal(#second, 0); equal(second[9], nil); equal(second.metadata, nil)
  truthy(nextGeneration > generation)
  local released, reason = p1.buffers.release(pool, "vehicleIdsBuffer", generation)
  equal(released, false); equal(reason, "stale_buffer_generation")
  truthy(p1.buffers.release(pool, "vehicleIdsBuffer", nextGeneration))
  local stats = p1.buffers.snapshot(pool)
  equal(stats.acquisitions, 2); equal(stats.reuses, 1); equal(stats.borrowed, 0)
end

tests.v069_vehicle_iterators_are_deterministic_with_safe_fallback = function()
  local values = {
    {getID = function() return 7 end}, {},
    {getId = function() return 2 end}, {id = 7}, {id = -1},
  }
  local environment = {
    vehiclesIterator = function()
      local index = 0
      return function() index = index + 1; return values[index] end
    end,
  }
  local buffer = {99}
  local ok, strategy, count = p1.iterator.collectIds(buffer, {environment = environment})
  truthy(ok); equal(strategy, "vehiclesIterator"); equal(count, 2)
  equal(buffer[1], 2); equal(buffer[2], 7)
  local fallback = {getAllVehicles = function() return {b = {id = 5}, a = {id = 3}} end}
  ok, strategy, count = p1.iterator.collectIds(buffer, {environment = fallback, activeOnly = true})
  truthy(ok); equal(strategy, "getAllVehicles"); equal(count, 2)
  equal(buffer[1], 3); equal(buffer[2], 5)
  ok, strategy, count = p1.iterator.collectIds(buffer, {environment = {getAllVehicles = function() return {} end}})
  truthy(ok); equal(count, 0); equal(#buffer, 0)
  local caps = p1.iterator.capabilities(environment)
  truthy(caps.vehiclesIterator); equal(caps.activeVehiclesIterator, false)
end

tests.v069_oobb_xyz_dimension_cache_invalidates_recycled_ids = function()
  local state = p1.dimensions.create({limit = 8})
  local measured = 0
  local object = {
    getSpawnWorldOOBBRearPointXYZ = function() measured = measured + 1; return 0, 0, 0 end,
    getSpawnWorldOOBBFrontPointXYZ = function() return 0, 10, 0 end,
    getSpawnWorldOOBBCenterXYZ = function() return 0, 5, 0 end,
    getSpawnWorldOOBB = function()
      return {getHalfExtents = function() return {x = 1, y = 2, z = 0.75} end}
    end,
  }
  local first, source = p1.dimensions.read(state, 44, 1, object, 5)
  equal(source, "measured"); equal(first.width, 2); equal(first.length, 10); equal(first.height, 1.5)
  equal(first.source, "spawn_oobb_xyz")
  first.width = 999
  local cached, cachedSource = p1.dimensions.read(state, 44, 1, object, 6)
  equal(cachedSource, "cache_hit"); equal(cached.width, 2); equal(measured, 1)
  local recycled = assert(p1.dimensions.read(state, 44, 2, {
    getWorldBox = function() return {getExtents = function() return {x = 4, y = 7, z = 2} end} end,
  }, 7))
  equal(recycled.width, 4); equal(recycled.length, 7); equal(recycled.source, "world_box_fallback")
  truthy(p1.dimensions.invalidate(state, 44, 1)); equal(p1.dimensions.get(state, 44, 1), nil)
  truthy(p1.dimensions.get(state, 44, 2) ~= nil)
  truthy(p1.dimensions.invalidate(state, 44)); equal(p1.dimensions.snapshot(state).size, 0)
end

tests.v069_registry_cache_fingerprint_checksum_and_partial_rejection = function()
  local parts = {
    beamNGVersion = "0.39.2", modVersion = "0.6.9", registryShapeVersion = 1,
    activeModsFingerprint = "mods-a", contentAliasesVersion = 1, settingsSchema = 8,
  }
  local fingerprint = assert(p1.registryCache.fingerprint(parts))
  local changed = assert(p1.registryCache.fingerprint(util.shallowMerge(parts, {activeModsFingerprint = "mods-b"})))
  truthy(fingerprint ~= changed)
  local envelope = p1.registryCache.envelope(fingerprint, {models = {{key = "car"}}, configurations = {}})
  local payload, reason = p1.registryCache.validate(envelope, fingerprint, 1024)
  truthy(payload ~= nil); equal(reason, "cache_hit")
  payload.models[1].key = "mutated"; equal(envelope.payload.models[1].key, "car")
  local corrupt = util.deepCopy(envelope); corrupt.payload.models[1].key = "corrupt"
  payload, reason = p1.registryCache.validate(corrupt, fingerprint, 1024)
  equal(payload, nil); equal(reason, "cache_checksum_invalid")
  local partial = util.deepCopy(envelope); partial.complete = false
  payload, reason = p1.registryCache.validate(partial, fingerprint, 1024)
  equal(payload, nil); equal(reason, "cache_snapshot_partial")
  payload, reason = p1.registryCache.validate(envelope, changed, 1024)
  equal(payload, nil); equal(reason, "cache_fingerprint_changed")
  local sensitive = p1.registryCache.envelope(fingerprint, {path = "C:\\Users\\owner\\catalog.json"})
  payload, reason = p1.registryCache.validate(sensitive, fingerprint, 1024)
  equal(payload, nil); equal(reason, "cache_sensitive_path_rejected")
  payload, reason = p1.registryCache.validate(envelope, fingerprint, p1.registryCache.DEFAULT_MAX_BYTES + 1)
  equal(payload, nil); equal(reason, "cache_too_large")
end

tests.v069_incremental_index_is_chunked_cancellable_restartable_and_atomic = function()
  local state = p1.indexer.create()
  local working, committed = {}, {"last-known-good"}
  p1.indexer.start(state, 5, function(cursor)
    working[cursor] = "item-" .. tostring(cursor); return true
  end, function() committed = util.copyArray(working); return true, committed end, {startedAt = 0})
  local ok, progress, done = p1.indexer.step(state, 0.1, function() return 0 end, 1, 2)
  truthy(ok); equal(done, false); equal(progress.cursor, 2); equal(committed[1], "last-known-good")
  truthy(p1.indexer.cancel(state, "fixture_cancel"))
  ok, progress = p1.indexer.step(state, 0.2, function() return 0 end, 1, 2)
  equal(ok, false); equal(progress, "indexer_cancelled"); equal(committed[1], "last-known-good")
  working = {}
  local restarted = assert(p1.indexer.start(state, 3, function(cursor, generation)
    working[cursor] = tostring(generation) .. ":" .. tostring(cursor); return true
  end, function() committed = util.copyArray(working); return true, committed end, {startedAt = 0.2, reason = "restart"}))
  truthy(restarted.generation > 1)
  ok, progress, done = p1.indexer.step(state, 0.3, function() return 0 end, 1, 8)
  truthy(ok); truthy(done); equal(#committed, 3)
  local snapshot = p1.indexer.snapshot(state)
  equal(snapshot.status, "ready"); equal(snapshot.items, 3); equal(snapshot.progress, 1)
end

tests.v069_ui_dirty_diff_debounce_and_full_request_are_bounded = function()
  local state = p1.ui.create({debounceSeconds = 0.1, now = 0})
  truthy(state.initialPending); truthy(state.flags.operationDirty)
  p1.ui.note(state, "full", 1000, 0); p1.ui.consume(state, "full")
  equal(state.initialPending, false); equal(state.flags.operationDirty, false)
  equal(p1.ui.due(state, 0.05, false), false)
  truthy(p1.ui.mark(state, "progressDirty")); truthy(state.flags.progressDirty)
  equal(p1.ui.suppress(state), false)
  p1.ui.note(state, "partial", 80, 0.1); p1.ui.consume(state, "partial")
  equal(state.flags.progressDirty, false)
  truthy(p1.ui.requestFull(state)); truthy(state.fullRequested); truthy(state.flags.garageDirty)
  local report = p1.ui.snapshot(state, 1)
  equal(report.fullStateCount, 1); equal(report.partialStateCount, 1)
  equal(report.suppressedPublishes, 1); equal(report.guihooksCount, 2); equal(report.bytesPublished, 1080)
  near(report.guihooksPerSecond, 2); near(report.bytesPerSecond, 1080)
end

tests.v069_diagnostics_deduplicate_rate_limit_export_and_reserve_critical = function()
  local now, emitted = 0, 0
  local state = p1.diagnostics.create(function() emitted = emitted + 1 end, {
    clock = function() return now end, limit = 16, rateLimitSeconds = 2,
  })
  truthy(p1.diagnostics.write(state, "W", "repeat", {value = 1}, true))
  now = 1; local ok, record, wasEmitted = p1.diagnostics.write(state, "W", "repeat", {value = 1}, true)
  truthy(ok); equal(record.repetitions, 2); equal(wasEmitted, false)
  now = 2; ok, record, wasEmitted = p1.diagnostics.write(state, "W", "repeat", {value = 1}, true)
  truthy(wasEmitted); equal(emitted, 2)
  local compact = p1.diagnostics.snapshot(state, {compact = true})
  equal(compact[1].details, nil); equal(compact[1].firstAt, 0); equal(compact[1].lastAt, 2)
  for index = 1, 16 do
    now = 3 + index
    p1.diagnostics.write(state, "E", "critical-" .. tostring(index), {path = "C:\\Users\\owner\\secret"}, true)
  end
  local accepted, reason = p1.diagnostics.write(state, "I", "noise", {}, true)
  equal(accepted, false); equal(reason, "diagnostic_capacity_reserved")
  local exported = p1.diagnostics.export(state, {compact = false})
  equal(#exported, 16)
  for _, item in ipairs(exported) do equal(item.severity, "E") end
  equal(exported[1].details.path, "<redacted-user-path>")
  local summary = p1.diagnostics.summary(state)
  equal(summary.unique, 16); truthy(summary.deduplicated >= 2)
end

tests.v069_adaptive_polling_fast_backoff_terminal_stale_and_wake = function()
  local state = p1.polling.create({fastInterval = 0.1, slowInterval = 0.8, multiplier = 2, stableThreshold = 2, generation = 4}, 0)
  truthy(p1.polling.due(state, 0, 4))
  truthy(p1.polling.observed(state, 0, false, 4)); near(state.currentInterval, 0.1)
  truthy(p1.polling.observed(state, 0.1, false, 4)); near(state.currentInterval, 0.2)
  truthy(p1.polling.observed(state, 0.3, false, 4)); near(state.currentInterval, 0.4)
  truthy(p1.polling.observed(state, 0.7, true, 4)); near(state.currentInterval, 0.1)
  local due, reason = p1.polling.due(state, 1, 3)
  equal(due, false); equal(reason, "stale_poll")
  truthy(p1.polling.stop(state)); equal(p1.polling.due(state, 100, 4), false)
  truthy(p1.polling.wake(state, 5, 5)); truthy(p1.polling.due(state, 5, 5)); equal(state.terminal, false)
end

tests.v070_ui_protocol_sequence_projection_and_validation = function()
  equal(p2.protocol.PROTOCOL_VERSION, 2)
  local sequence = p2.protocol.createSequence()
  local full = assert(p2.projector.full(sequence, {
    lifecycle = {operationId = 17, operationGeneration = 4, targetGeneration = 9},
    busy = false,
  }, 12.5))
  equal(full.eventType, "full")
  equal(full.domain, "all")
  equal(full.stateVersion, 1)
  equal(full.operationId, 17)
  equal(full.operationGeneration, 4)
  equal(full.targetGeneration, 9)
  local diff = assert(p2.projector.diff(sequence, "garage", {page = 2}, {"garage"}, {
    operationId = 17, operationGeneration = 4, targetGeneration = 10,
  }, 13))
  equal(diff.eventType, "diff")
  equal(diff.stateVersion, 2)
  equal(diff.targetGeneration, 10)

  local valid, reason = p2.protocol.validateCommand({
    protocolVersion = 2, command = "requestState", commandId = "scr-vue-1",
    sourceView = "chaos", arguments = {},
  })
  truthy(valid, reason)
  valid, reason = p2.protocol.validateCommand({
    protocolVersion = 1, command = "requestState", commandId = "scr-vue-2",
    sourceView = "chaos", arguments = {},
  })
  truthy(not valid); equal(reason, "protocol_version_unsupported")
  valid, reason = p2.protocol.validateCommand({
    protocolVersion = 2, command = "importVehicleDNA", commandId = "scr-vue-3",
    sourceView = "garage", arguments = {string.rep("x", p2.protocol.MAX_COMMAND_BYTES + 1)},
  })
  truthy(not valid); equal(reason, "command_string_oversize")
end

tests.v070_ui_command_router_is_allowlisted_bounded_and_idempotent = function()
  local calls = 0
  local router = p2.router.create({
    echo = function(value) calls = calls + 1; return {value = value} end,
    reject = function() return false, "fixture_rejected" end,
  }, {completedLimit = 16})
  local command = {
    protocolVersion = 2, command = "echo", commandId = "scr-vue-router-1",
    sourceView = "settings", arguments = {"safe'value\\path"},
  }
  local first = p2.router.dispatch(router, command)
  truthy(first.success); equal(first.result.value, "safe'value\\path"); equal(calls, 1)
  local duplicate = p2.router.dispatch(router, command)
  truthy(duplicate.success); equal(calls, 1)
  local unknown = p2.router.dispatch(router, {
    protocolVersion = 2, command = "arbitraryLuaMethod", commandId = "scr-vue-router-2",
    sourceView = "shell", arguments = {},
  })
  truthy(not unknown.success); equal(unknown.code, "command_not_allowed")
  local rejected = p2.router.dispatch(router, {
    protocolVersion = 2, command = "reject", commandId = "scr-vue-router-3",
    sourceView = "shell", arguments = {},
  })
  truthy(not rejected.success); equal(rejected.code, "fixture_rejected")
end

tests.v070_ui_preferences_migrate_once_and_keep_technical_policy = function()
  local normalized = p2.preferences.normalize({
    locale = "pt-BR", race = {count = 99, preset = "Custom", maximumSameFamily = 0,
      allowOfficialVehicles = false, allowModVehicles = true, episodeSeed = string.rep("s", 256)},
  })
  equal(normalized.schemaVersion, 2)
  equal(normalized.localeMode, "manual")
  equal(normalized.manualLocale, "pt-BR")
  equal(normalized.race.count, 32)
  -- A saved flat Custom policy is adopted as the Custom policy, bounded.
  equal(normalized.race.customPolicy.maximumSameFamily, 1)
  equal(normalized.race.customPolicy.allowOfficialVehicles, false)
  equal(normalized.race.customPolicy.allowModVehicles, true)
  equal(normalized.race.allowOfficialVehicles, nil, "fixed presets never carry a flat policy")
  equal(#normalized.race.episodeSeed, 128)
  -- A flat policy saved under a fixed preset was the preset template: ignored.
  local balanced = p2.preferences.normalize({race = {preset = "Balanced", allowOfficialVehicles = false}})
  equal(balanced.race.customPolicy.allowOfficialVehicles, true)
  local switched = p2.preferences.patch(normalized, {race = {preset = "Balanced"}})
  equal(switched.race.customPolicy.allowOfficialVehicles, false, "switching presets keeps Custom")
  local spanish = p2.preferences.normalize({localeMode = "manual", manualLocale = "es-ES"})
  equal(spanish.localeMode, "manual")
  equal(spanish.manualLocale, "es-ES")
  local automatic = p2.preferences.patch(spanish, {localeMode = "auto"})
  equal(automatic.localeMode, "auto")
  equal(automatic.manualLocale, "es-ES")
  local migrated, changed = p2.preferences.importLegacy(p2.preferences.defaults(), {
    avoidDuplicateModels = false, retainAcceptedOnCancel = false,
  })
  truthy(changed)
  equal(migrated.race.customPolicy.avoidDuplicateModels, false)
  equal(migrated.race.customPolicy.retainAcceptedOnCancel, false)
  equal(migrated.race.preset, "Balanced")
  local repeated, changedAgain = p2.preferences.importLegacy(migrated, {avoidDuplicateModels = true})
  truthy(not changedAgain)
  equal(repeated.race.customPolicy.avoidDuplicateModels, false)
end

tests.v070_native_vue_runtime_is_single_and_legacy_angular_is_absent = function()
  local function read(path)
    local file = assert(io.open(root .. path, "rb")); local value = file:read("*a"); file:close(); return value
  end
  local manifest = read("/ui/modules/apps/soturineChaosRandomizer/app.json")
  local app = read("/ui/modules/apps/soturineChaosRandomizer/app.vue")
  truthy(manifest:find('"vue": true', 1, true))
  truthy(manifest:match('"version"%s*:%s*"%d+%.%d+%.%d+"'))
  truthy(app:find('useEvents()', 1, true))
  truthy(app:find('SoturineChaosRandomizerState', 1, true))
  truthy(not io.open(root .. "/ui/modules/apps/soturineChaosRandomizer/app.js", "rb"))
  truthy(not io.open(root .. "/ui/modules/apps/soturineChaosRandomizer/app.html", "rb"))
  truthy(not io.open(root .. "/ui/modules/apps/soturineChaosRandomizer/app.css", "rb"))
end

tests.v068_user_data_writes_are_transactional_and_reported = function()
  local files = {primary = {schemaVersion = 6, value = "old"}}
  local function read(path) return true, util.deepCopy(files[path]) end
  local function write(path, value) files[path] = util.deepCopy(value); return true end
  local saved, result = transactionalJSON.store({
    path = "primary", backupPath = "backup", value = {schemaVersion = 7, value = "new"},
    read = read, write = write,
  })
  truthy(saved)
  truthy(result.verified)
  equal(files.backup.value, "old")
  equal(files.primary.value, "new")

  files.primary = {schemaVersion = 6, value = "stable"}
  local primaryWrites = 0
  local failed, failure = transactionalJSON.store({
    path = "primary", backupPath = "backup", value = {schemaVersion = 7, value = "candidate"},
    read = read,
    write = function(path, value)
      files[path] = util.deepCopy(value)
      if path == "primary" then
        primaryWrites = primaryWrites + 1
        if primaryWrites == 1 then files[path].value = "corrupt-readback" end
      end
      return true
    end,
  })
  equal(failed, false)
  equal(failure.code, "transaction_rolled_back")
  equal(files.primary.value, "stable")
  equal(files.backup.value, "stable")

  local writes = 0
  local refused, refusal = transactionalJSON.store({
    path = "unreadable", value = {value = "must-not-overwrite"},
    read = function() return false end,
    write = function() writes = writes + 1; return true end,
  })
  equal(refused, false)
  equal(refusal.code, "transaction_previous_read_failed")
  equal(writes, 0)

  local report = userDataMigration.create("0.6.8")
  userDataMigration.record(report, "settings", 6, 7, "migrated", {backup = true})
  userDataMigration.record(report, "vehicleDNA", 1, 1, "preserved")
  equal(report.status, "migrated")
  equal(#report.records, 2)
  equal(report.records[1].details.backup, true)
end

return tests
