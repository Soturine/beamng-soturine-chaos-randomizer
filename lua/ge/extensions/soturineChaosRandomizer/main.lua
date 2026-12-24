local adapter = require("ge/extensions/soturineChaosRandomizer/apiAdapter")
local contentIndex = require("ge/extensions/soturineChaosRandomizer/contentIndex")
local diagnosticsModule = require("ge/extensions/soturineChaosRandomizer/diagnostics")
local historyModule = require("ge/extensions/soturineChaosRandomizer/history")
local lifecycle = require("ge/extensions/soturineChaosRandomizer/lifecycle")
local operationState = require("ge/extensions/soturineChaosRandomizer/operationState")
local rngModule = require("ge/extensions/soturineChaosRandomizer/rng")
local settingsModule = require("ge/extensions/soturineChaosRandomizer/settings")
local timeSource = require("ge/extensions/soturineChaosRandomizer/timeSource")
local util = require("ge/extensions/soturineChaosRandomizer/util")
local vehicleDNALocks = require("ge/extensions/soturineChaosRandomizer/vehicleDNALocks")
local vehicleDNAMutations = require("ge/extensions/soturineChaosRandomizer/vehicleDNAMutations")
local vehicleDNAStorage = require("ge/extensions/soturineChaosRandomizer/vehicleDNAStorage")
local vehicleRecovery = require("ge/extensions/soturineChaosRandomizer/vehicleRecovery")
local vehicleTargetTracker = require("ge/extensions/soturineChaosRandomizer/vehicleTargetTracker")
local productionModules = {
  compatibility = require("ge/extensions/soturineChaosRandomizer/compatibility"),
  registryReadiness = require("ge/extensions/soturineChaosRandomizer/registryReadiness"),
  userDataMigration = require("ge/extensions/soturineChaosRandomizer/userDataMigration"),
  raceManager = require("ge/extensions/soturineChaosRandomizer/raceManager"),
  racePreview = require("ge/extensions/soturineChaosRandomizer/racePreview"),
  raceAttemptCoordinator = require("ge/extensions/soturineChaosRandomizer/raceAttemptCoordinator"),
  lineupPersistence = require("ge/extensions/soturineChaosRandomizer/lineupPersistence"),
  managedRegistry = require("ge/extensions/soturineChaosRandomizer/managedVehicleRegistry"),
  raceCoordinator = require("ge/extensions/soturineChaosRandomizer/raceCoordinator"),
  garageCoordinator = require("ge/extensions/soturineChaosRandomizer/garageCoordinator"),
  lockCoordinator = require("ge/extensions/soturineChaosRandomizer/lockCoordinator"),
  dnaApplication = require("ge/extensions/soturineChaosRandomizer/dnaApplication"),
  statePublisher = require("ge/extensions/soturineChaosRandomizer/statePublisher"),
  operationLifecycle = require("ge/extensions/soturineChaosRandomizer/operationLifecycle"),
  chaosCoordinator = require("ge/extensions/soturineChaosRandomizer/chaosCoordinator"),
  recoveryCoordinator = require("ge/extensions/soturineChaosRandomizer/recoveryCoordinator"),
  vehicleSafety = require("ge/extensions/soturineChaosRandomizer/vehicleSafety"),
  vehicleEvents = require("ge/extensions/soturineChaosRandomizer/vehicleEvents"),
  contentRegistry = require("ge/extensions/soturineChaosRandomizer/contentRegistry"),
  stressCoordinator = require("ge/extensions/soturineChaosRandomizer/stressCoordinator"),
  runtimeUpdateLoop = require("ge/extensions/soturineChaosRandomizer/runtimeUpdateLoop"),
  aiCoordinator = require("ge/extensions/soturineChaosRandomizer/aiCoordinator"),
  domainOperations = require("ge/extensions/soturineChaosRandomizer/runtime/domainOperations"),
  performanceMetrics = require("ge/extensions/soturineChaosRandomizer/performanceMetrics"),
  frameBudget = require("ge/extensions/soturineChaosRandomizer/frameBudget"),
  incrementalIndexer = require("ge/extensions/soturineChaosRandomizer/incrementalIndexer"),
  uiPublisher = require("ge/extensions/soturineChaosRandomizer/uiPublisher"),
  uiProtocol = require("ge/extensions/soturineChaosRandomizer/uiProtocol"),
  uiCommandRouter = require("ge/extensions/soturineChaosRandomizer/uiCommandRouter"),
  uiPreferences = require("ge/extensions/soturineChaosRandomizer/uiPreferences"),
  cooperativeScheduler = require("ge/extensions/soturineChaosRandomizer/runtime/cooperativeScheduler"),
  stabilityLimits = require("ge/extensions/soturineChaosRandomizer/runtime/stabilityLimits"),
}

local M = {}
local production = {}

M.dependencies = {"core_modmanager", "core_vehicle_manager", "core_vehicle_partmgmt", "core_vehicles"}

local EXTENSION_VERSION = "0.8.1"
local WAIT_TIMEOUT = 25
local PAINT_CONFIRM_TIMEOUT = 2
local DNA_RESTORE_TIMEOUT = 120

local runtime = {
  initialized = false,
  settings = settingsModule.defaults(),
  index = contentIndex.create(),
  state = operationState.create(adapter.clock, WAIT_TIMEOUT),
  time = timeSource.create(adapter.clock),
  history = historyModule.create(10),
  diagnostics = diagnosticsModule.create(adapter.logRecord),
  active = nil,
  stress = nil,
  lastSeed = nil,
  lastResult = nil,
  lastFailure = nil,
  progress = {phase = "idle", phaseProgress = 0, overallProgress = 0, value = 0},
  recentModels = {},
  recentConfigs = {},
  recentRandomCarResults = {},
  recentFullRandomBaseResults = {},
  recentCompletedDNA = {},
  capabilities = {},
  conflicts = {},
  compatibility = productionModules.compatibility.evaluate({}, "unknown"),
  contentAliases = {},
  registry = productionModules.registryReadiness.create(),
  indexer = productionModules.incrementalIndexer.create(),
  migrationReport = productionModules.userDataMigration.create(EXTENSION_VERSION),
  recovery = vehicleRecovery.create(),
  lineup = {
    current = nil,
    library = productionModules.lineupPersistence.create(20),
    loaded = false,
    pendingNext = false,
  },
  managedVehicles = productionModules.managedRegistry.create(32),
  domainOperations = productionModules.domainOperations.create(),
  spawnDirector = {preview = nil, run = nil, lastResult = nil, sequence = 0},
  racePreview = nil,
  raceAttempts = productionModules.raceAttemptCoordinator.create(),
  uiMode = "expanded",
  uiPublisher = productionModules.uiPublisher.create(),
  uiSequence = productionModules.uiProtocol.createSequence(),
  uiCommandRouter = nil,
  frameBudgets = productionModules.frameBudget.create(),
  cooperativeScheduler = productionModules.cooperativeScheduler.create(),
  stabilityLimits = productionModules.stabilityLimits.normalize(),
  performance = {
    indexBuilds = 0,
    indexCacheHits = 0,
    lastIndexDuration = 0,
    lastOperation = nil,
    garageLoadMs = 0,
    compatibilityMs = 0,
    thumbnailLoadMs = 0,
    compareMs = 0,
    exportMs = 0,
    importMs = 0,
  },
  performanceTelemetry = productionModules.performanceMetrics.create({enabled = false, sampleLimit = 256, eventLimit = 512}),
  dna = {
    library = vehicleDNAStorage.create(100),
    loaded = false,
    loadStatus = "not_loaded",
    pending = nil,
    preflight = nil,
    exportText = nil,
    selectedId = nil,
    page = 0,
    pageSize = 8,
    query = {search = "", filter = "all", sort = "updated", model = "", tag = "", collection = ""},
    details = nil,
    comparison = nil,
    sharePreview = nil,
    importPreview = nil,
    thumbnailPending = nil,
  },
}

production.publisher = productionModules.statePublisher.create({
  runtime = runtime,
  adapter = adapter,
  extensionVersion = EXTENSION_VERSION,
})
local publishState = production.publisher.publishState

-- No mutation may land on the walking character or on a vehicle another local
-- human occupies (BeamNG 0.40 split-screen players and seat occupants). Race
-- targets are managed NPCs, so any human aboard - player 0 included - blocks
-- them. Unreadable occupancy is not treated as free.
production.humanTargetRefusal = function(vehicleId, domain)
  if adapter.isPlayerCharacter(vehicleId) then
    return adapter.errorValue("player_on_foot", "Enter a vehicle before randomizing", {vehicleId = vehicleId})
  end
  local occupancy, players = adapter.humanOccupancy(vehicleId)
  if occupancy == "unknown" then
    return adapter.errorValue("vehicle_occupancy_unknown", "Local player occupancy could not be read", {vehicleId = vehicleId})
  end
  for _, player in ipairs(players) do
    if domain == "race" or player ~= 0 then
      local race = domain == "race"
      return adapter.errorValue(race and "managed_vehicle_human_occupied" or "target_shared_with_other_player",
        race and "A player is inside this Race vehicle" or "Another player is inside this vehicle",
        {vehicleId = vehicleId, players = util.deepCopy(players)})
    end
  end
  return nil
end

local function initialize()
  if runtime.initialized then return end
  runtime.capabilities = adapter.getCapabilities()
  runtime.conflicts = type(adapter.detectKnownConflicts) == "function"
    and adapter.detectKnownConflicts() or {}
  local okCompatibility, compatibilityMetadata = false, nil
  if type(adapter.loadCompatibilityMetadata) == "function" then
    okCompatibility, compatibilityMetadata = adapter.loadCompatibilityMetadata()
  end
  runtime.compatibility = productionModules.compatibility.evaluate(
    okCompatibility and compatibilityMetadata or {}, adapter.getGameVersion()
  )
  local okAliases, aliases = false, nil
  if type(adapter.loadContentAliases) == "function" then okAliases, aliases = adapter.loadContentAliases() end
  runtime.contentAliases = okAliases and aliases or {}
  productionModules.registryReadiness.begin(runtime.registry, adapter.clock(), "extension_load")
  runtime.migrationReport = productionModules.userDataMigration.create(EXTENSION_VERSION)
  local okSettings, stored, settingsSource = adapter.loadSettings()
  if okSettings then
    local sourceVersion = tonumber(stored.schemaVersion) or 0
    runtime.settings = settingsModule.validate(stored)
    if sourceVersion < runtime.settings.schemaVersion and settingsSource ~= "defaults" then
      local saved, saveResult = adapter.saveSettings(settingsModule.forPersistence(runtime.settings))
      productionModules.userDataMigration.record(
        runtime.migrationReport, "settings", sourceVersion, runtime.settings.schemaVersion,
        saved and "migrated" or "failed", {source = settingsSource, persistence = saveResult}
      )
    else
      productionModules.userDataMigration.record(
        runtime.migrationReport, "settings", sourceVersion, runtime.settings.schemaVersion,
        "preserved", {source = settingsSource}
      )
    end
  else
    productionModules.userDataMigration.warning(runtime.migrationReport, "settings_unavailable", stored)
  end
  runtime.dna.library.limit = runtime.settings.dnaLibraryLimit
  if type(adapter.loadDNALibrary) == "function" and runtime.capabilities.dnaRead then
    local okLibrary, storedLibrary, source = adapter.loadDNALibrary()
    if okLibrary and storedLibrary == nil then
      runtime.dna.library = vehicleDNAStorage.create(runtime.settings.dnaLibraryLimit)
      runtime.dna.loaded = true
      runtime.dna.loadStatus = "empty"
    elseif okLibrary then
      local normalized, libraryError = vehicleDNAStorage.load(storedLibrary, runtime.settings.dnaLibraryLimit)
      local complete = normalized ~= nil and libraryError == 0
      -- The next save replaces this file: keep what could not be read.
      if not complete and type(adapter.preserveDNALibrary) == "function" then
        local kept, keepError = adapter.preserveDNALibrary(storedLibrary)
        diagnosticsModule.write(runtime.diagnostics, "W", "dna_library_incomplete",
          {reason = normalized and "vehicles_left_out" or libraryError, leftOut = normalized and libraryError or nil,
            kept = kept, keepError = not kept and keepError or nil}, true)
      end
      if normalized then
        runtime.dna.library = normalized
        runtime.dna.loaded = true
        runtime.dna.loadStatus = complete and (source or "primary") or "partially_recovered"
        productionModules.userDataMigration.record(
          runtime.migrationReport, "vehicleDNA", storedLibrary.schemaVersion,
          normalized.schemaVersion, "preserved", {source = source}
        )
      else
        local backupOk, backup = false, nil
        if type(adapter.loadDNALibraryBackup) == "function" then backupOk, backup = adapter.loadDNALibraryBackup() end
        local recovered = backupOk and vehicleDNAStorage.load(backup, runtime.settings.dnaLibraryLimit) or nil
        if recovered then
          runtime.dna.library = recovered
          runtime.dna.loaded = true
          runtime.dna.loadStatus = "last_known_good_recovered"
          diagnosticsModule.write(runtime.diagnostics, "W", "dna_library_recovered", {primaryReason = libraryError}, true)
        else
          runtime.dna.loadStatus = "failed" -- the reason is in the diagnostics record above
        end
      end
    else
      runtime.dna.loadStatus = "unavailable"
      productionModules.userDataMigration.warning(runtime.migrationReport, "vehicle_dna_unavailable", storedLibrary)
    end
  end
  if type(adapter.loadLineupLibrary) == "function" and runtime.capabilities.lineupRead then
    local okLineups, storedLineups, lineupSource = adapter.loadLineupLibrary()
    if okLineups then
      runtime.lineup.library = productionModules.lineupPersistence.load(storedLineups, 20)
      runtime.lineup.loaded = true
      productionModules.userDataMigration.record(
        runtime.migrationReport, "lineups", storedLineups and storedLineups.schemaVersion,
        runtime.lineup.library.schemaVersion, "preserved", {source = lineupSource}
      )
    else
      productionModules.userDataMigration.warning(runtime.migrationReport, "lineups_unavailable", storedLineups)
    end
  end
  if type(adapter.writeMigrationReport) == "function" then
    local reported, reportError = adapter.writeMigrationReport(runtime.migrationReport)
    if not reported then
      productionModules.userDataMigration.warning(runtime.migrationReport, "migration_report_write_failed", reportError)
    end
  end
  runtime.history = historyModule.create(runtime.settings.historyLimit)
  diagnosticsModule.setEnabled(runtime.diagnostics, runtime.settings.diagnosticLogging)
  productionModules.performanceMetrics.setEnabled(runtime.performanceTelemetry, runtime.settings.performanceProfiling)
  runtime.frameBudgets = productionModules.frameBudget.create(runtime.settings.performanceBudgets)
  if type(adapter.removeObsoleteRegistryCache) == "function" then adapter.removeObsoleteRegistryCache() end
  runtime.initialized = true
  diagnosticsModule.write(runtime.diagnostics, "I", "extension_loaded", {
    extensionVersion = EXTENSION_VERSION,
    gameVersion = adapter.getGameVersion(),
    compatibility = runtime.compatibility,
    capabilities = runtime.capabilities,
  }, true)
end

local function applySettingsSnapshot(snapshot)
  if type(snapshot) ~= "table" then return true end
  local candidate = util.deepCopy(snapshot)
  if candidate.lockProfile == nil then candidate.lockProfile = runtime.settings.lockProfile end
  runtime.settings = settingsModule.validate(candidate)
  runtime.settings.dnaLibraryLimit = math.max(runtime.settings.dnaLibraryLimit, #(runtime.dna.library.entries or {}))
  runtime.dna.library.limit = runtime.settings.dnaLibraryLimit
  historyModule.setLimit(runtime.history, runtime.settings.historyLimit)
  diagnosticsModule.setEnabled(runtime.diagnostics, runtime.settings.diagnosticLogging)
  productionModules.performanceMetrics.setEnabled(runtime.performanceTelemetry, runtime.settings.performanceProfiling)
  runtime.frameBudgets = productionModules.frameBudget.create(runtime.settings.performanceBudgets)
  local ok, saveError = adapter.saveSettings(settingsModule.forPersistence(runtime.settings))
  if not ok then
    production.operation.setResult(false, saveError.code, saveError.message, {settingsAppliedForSession = true})
    diagnosticsModule.write(runtime.diagnostics, "W", "settings_persistence_failed", saveError, true)
  end
  return true
end

local function runActionInternal(action, context)
  if (action == "randomConfig" or action == "fullRandom" or action == "scramble")
    and not runtime.capabilities[action]
  then
    production.operation.setResult(false, "capability_unavailable", "The requested action is unavailable in this BeamNG build", {
      action = action,
      warnings = runtime.capabilities.warnings,
    })
    publishState()
    return false
  end
  if action == "randomConfig" then return production.chaos.startSpawnOperation("randomConfig", context) end
  if action == "scramble" then return production.chaos.startScramble(context) end
  if action == "fullRandom" then return production.chaos.startSpawnOperation("fullRandom", context) end
  if action == "undo" then return production.chaos.startUndo() end
  if action == "reindex" then return production.content.startReindex() end
  production.operation.setResult(false, "unknown_action", "Unknown Chaos Randomizer action")
  publishState()
  return false
end

production.operation = productionModules.operationLifecycle.create({
  services = production,
  runtime = runtime,
  adapter = adapter,
  publishState = publishState,
  WAIT_TIMEOUT = WAIT_TIMEOUT,
  initialize = initialize,
})
production.chaos = productionModules.chaosCoordinator.create({
  services = production,
  runtime = runtime,
  adapter = adapter,
  EXTENSION_VERSION = EXTENSION_VERSION,
  PAINT_CONFIRM_TIMEOUT = PAINT_CONFIRM_TIMEOUT,
  WAIT_TIMEOUT = WAIT_TIMEOUT,
  publishState = publishState,
  initialize = initialize,
})
production.recovery = productionModules.recoveryCoordinator.create({
  services = production,
  runtime = runtime,
  adapter = adapter,
})
production.safety = productionModules.vehicleSafety.create({
  services = production,
  runtime = runtime,
  adapter = adapter,
})
production.events = productionModules.vehicleEvents.create({
  services = production,
  runtime = runtime,
  adapter = adapter,
  WAIT_TIMEOUT = WAIT_TIMEOUT,
})
production.content = productionModules.contentRegistry.create({
  services = production,
  adapter = adapter,
  runtime = runtime,
  publishState = publishState,
  WAIT_TIMEOUT = WAIT_TIMEOUT,
  initialize = initialize,
})
production.stressTest = productionModules.stressCoordinator.create({
  services = production,
  runtime = runtime,
  adapter = adapter,
  publishState = publishState,
  initialize = initialize,
  runActionInternal = runActionInternal,
  applySettingsSnapshot = applySettingsSnapshot,
})
production.loop = productionModules.runtimeUpdateLoop.create({
  services = production,
  runtime = runtime,
  adapter = adapter,
  publishState = publishState,
})

local function runAction(action, settingsSnapshot)
  initialize()
  if runtime.state.busy then
    production.operation.setResult(false, "busy", "Another Chaos Randomizer operation is already running")
    publishState()
    return false
  end
  if runtime.stress and runtime.stress.active then
    production.operation.setResult(false, "stress_active", "Developer stress diagnostics are running")
    publishState()
    return false
  end
  if action == "randomConfig" or action == "scramble" or action == "fullRandom" then
    local lineup = runtime.lineup.current
    if lineup and (lineup.active or runtime.lineup.pendingNext) then
      runtime.lineup.pendingNext = false
      productionModules.raceManager.cancel(
        lineup, "Race generation stopped before starting an independent Chaos action"
      )
      diagnosticsModule.write(runtime.diagnostics, "I", "race_generation_isolated_from_chaos", {
        chaosAction = action, lineupId = lineup.id,
      }, true)
    end
  end
  applySettingsSnapshot(settingsSnapshot)
  return runActionInternal(action, {})
end

local function rerollUnlocked(options)
  initialize()
  if runtime.state.busy or (runtime.stress and runtime.stress.active) then return false end
  options = type(options) == "table" and options or {}
  local profile = vehicleDNALocks.normalize(runtime.settings.lockProfile)
  local lineage, seed
  local parent = options.parentDNAId and vehicleDNAStorage.find(runtime.dna.library, options.parentDNAId) or nil
  if parent then
    local index = math.max(1, math.floor(tonumber(options.mutationIndex) or vehicleDNAMutations.nextIndex(runtime.dna.library, parent.id)))
    seed = rngModule.new(table.concat({parent.generation.seed, parent.id, "reroll_unlocked", index}, ":")).seed
    lineage = {
      parentId = parent.id,
      rootId = parent.lineage and parent.lineage.rootId or parent.id,
      generation = math.min(vehicleDNAMutations.MAX_LINEAGE_DEPTH, math.floor(tonumber(parent.lineage and parent.lineage.generation) or 0) + 1),
      mutationIndex = index,
      createdFrom = "reroll_unlocked",
      parentSeed = parent.generation.seed,
    }
  else
    seed = options.seed and rngModule.normalizeSeed(options.seed) or nil
    lineage = {generation = 0, createdFrom = "reroll_unlocked"}
  end
  local context = {
    creativeOperation = "reroll_unlocked",
    captureOperation = profile.configuration and "scramble" or "fullRandom",
    lockProfile = profile,
    lineage = lineage,
    seed = seed,
  }
  if parent then
    local preflightOk, report = production.garage.preflightVehicleDNA(parent.id, "compatible")
    if not preflightOk or not report or report.registryStatus == "registry_incompatible" then return false end
    return production.dna.startVehicleDNABaseOperation(parent, report, "mutation", true, {
      seed = seed,
      settings = runtime.settings,
      lockProfile = profile,
      lineage = lineage,
      creativeOperation = "reroll_unlocked",
      strength = "wild",
      allowModelChange = not vehicleDNALocks.requiresModel(profile),
    })
  end
  if profile.configuration then return production.chaos.startScramble(context) end
  return production.chaos.startSpawnOperation("fullRandom", context)
end

local function updateSettings(patch)
  initialize()
  if runtime.state.busy or (runtime.stress and runtime.stress.active) then return false end
  runtime.settings = settingsModule.update(runtime.settings, patch)
  runtime.settings.dnaLibraryLimit = math.max(runtime.settings.dnaLibraryLimit, #(runtime.dna.library.entries or {}))
  runtime.dna.library.limit = runtime.settings.dnaLibraryLimit
  historyModule.setLimit(runtime.history, runtime.settings.historyLimit)
  diagnosticsModule.setEnabled(runtime.diagnostics, runtime.settings.diagnosticLogging)
  productionModules.performanceMetrics.setEnabled(runtime.performanceTelemetry, runtime.settings.performanceProfiling)
  runtime.frameBudgets = productionModules.frameBudget.create(runtime.settings.performanceBudgets)
  local ok, saveError = adapter.saveSettings(settingsModule.forPersistence(runtime.settings))
  if not ok then production.operation.setResult(false, saveError.code, saveError.message, {settingsAppliedForSession = true}) end
  publishState()
  return ok
end

production.updateUIPreferences = function(patch)
  initialize()
  if runtime.state.busy or (runtime.stress and runtime.stress.active) then return false, "busy" end
  if type(patch) == "table" and type(patch.race) == "table" and runtime.racePreview then
    productionModules.racePreview.stale(runtime.racePreview, "race_options_changed")
  end
  local nextPreferences = productionModules.uiPreferences.patch(runtime.settings.uiPreferences, patch)
  runtime.settings = settingsModule.update(runtime.settings, {uiPreferences = nextPreferences})
  local ok, saveError = adapter.saveSettings(settingsModule.forPersistence(runtime.settings))
  if not ok then
    production.operation.setResult(false, saveError.code, saveError.message, {settingsAppliedForSession = true})
  end
  publishState()
  return ok
end

production.migrateLegacyUIPreferences = function(legacyRacePolicy)
  initialize()
  local nextPreferences, changed = productionModules.uiPreferences.importLegacy(
    runtime.settings.uiPreferences, legacyRacePolicy
  )
  if not changed then return true end
  runtime.settings = settingsModule.update(runtime.settings, {uiPreferences = nextPreferences})
  local ok, saveError = adapter.saveSettings(settingsModule.forPersistence(runtime.settings))
  if not ok then
    production.operation.setResult(false, saveError.code, saveError.message, {settingsAppliedForSession = true})
  end
  publishState()
  return ok
end

production.locks = productionModules.lockCoordinator.create({
  runtime = runtime,
  adapter = adapter,
  initialize = initialize,
  setResult = production.operation.setResult,
  publishState = publishState,
})

local function requestState()
  initialize()
  productionModules.uiPublisher.requestFull(runtime.uiPublisher)
  return publishState(true)
end

local function setUICompactMode(mode)
  initialize()
  local allowed = {collapsed = true, expanded = true}
  if not allowed[mode] then return false end
  runtime.uiMode = mode
  publishState()
  return true
end

local function copyDiagnostics()
  initialize()
  local serializationStarted = adapter.clock()
  local state = production.publisher.publicState()
  local active = runtime.active
  local tracker = active and active.targetTracker and vehicleTargetTracker.summary(active.targetTracker, adapter.clock()) or nil
  local pending = state.transaction and state.transaction.pending or {}
  local payload = {
    extensionVersion = EXTENSION_VERSION,
    gameVersion = adapter.getGameVersion(),
    state = runtime.state.state,
    lifecycle = {
      operationId = runtime.state.operationId,
      operationToken = runtime.state.token,
      operationGeneration = runtime.state.operationGeneration,
      phaseGeneration = runtime.state.phaseGeneration,
      targetGeneration = runtime.state.targetGeneration,
      phase = runtime.state.phase,
      busy = operationState.deriveBusy(runtime.state),
      pauseState = state.clocks.pauseKnown and state.clocks.paused or "unknown",
      realTime = state.clocks.realMonotonicTime,
      simulationTime = state.clocks.simulationTime,
      realDelta = state.clocks.realDelta,
      simulationDelta = state.clocks.simulationDelta,
      frame = state.clocks.frameCounter,
      expectedTarget = util.deepCopy(runtime.state.expectedTarget),
      expectedPlayerIndex = 0,
      currentPlayerVehicle = state.transaction and state.transaction.currentVehicleId or nil,
      candidateIdChain = tracker and util.deepCopy(tracker.candidateChain) or {},
      modelKey = state.transaction and state.transaction.modelKey,
      configKey = state.transaction and state.transaction.configKey,
      configPath = state.transaction and state.transaction.configPath,
      targetIdentityStatus = tracker and tracker.identityStatus,
      treeConvergenceStatus = tracker and tracker.treeStatus,
      stableIdentityFrames = tracker and tracker.stabilizationFrames,
      stableTreeScans = tracker and tracker.treeStabilizationScans,
      staleCallbackCount = runtime.state.staleCallbackCount,
      recoveryOnly = active and active.recoveryOnly == true or false,
      originalSnapshotIdentity = state.transaction and state.transaction.originalSnapshot,
      candidateBaseIdentity = state.transaction and state.transaction.candidateBase,
      lastCompletedGoodIdentity = state.recovery and state.recovery.lastCompletedGoodSnapshot,
      recoveryTargetIdentity = state.transaction and state.transaction.recoveryTarget,
      pendingPartsCount = pending.currentBatch or 0,
      pendingTuningCount = pending.tuning or 0,
      pendingPaintCount = pending.paint or 0,
      pendingCallbackCount = pending.callbacks or 0,
      pendingTimerCount = pending.timers or 0,
      currentBatchCount = pending.currentBatch or 0,
      currentTuningPlan = pending.tuningPlan or 0,
      currentPaintPlan = pending.paintPlan or 0,
      readBackStatus = state.transaction and state.transaction.readBackStatus,
      targetIdentityFingerprint = state.transaction and state.transaction.targetIdentityFingerprint,
      treeFingerprint = state.transaction and state.transaction.treeFingerprint,
      configFingerprint = state.transaction and state.transaction.configFingerprint,
      callbackOwner = state.transaction and util.deepCopy(state.transaction.callbackOwner),
      phaseStartedAt = state.transaction and state.transaction.phaseStartedAt,
      phaseWallElapsed = state.transaction and state.transaction.phaseWallElapsed,
      operationWallElapsed = state.transaction and state.transaction.wallElapsed,
      operationSimulationElapsed = state.transaction and state.transaction.simulationElapsed,
      lastProgressTimestamp = state.transaction and state.transaction.lastProgressTimestamp,
      lastProgressReason = state.transaction and state.transaction.lastProgressReason,
      lastAcceptedCheckpoint = state.transaction and state.transaction.lastAcceptedCheckpoint,
      recoveryGeneration = state.transaction and state.transaction.recoveryGeneration,
      recoveryTier = state.transaction and state.transaction.recoveryTier,
      recoveryAttemptCount = state.transaction and state.transaction.recoveryAttemptCount,
      recentClockSamples = util.deepCopy(state.clocks.recentSamples),
      watchdog = util.deepCopy(state.watchdog),
    },
    lastResult = util.deepCopy(runtime.lastResult),
    lastFailure = util.deepCopy(runtime.lastFailure),
    performance = production.publisher.publicPerformance(),
    recovery = vehicleRecovery.metrics(runtime.recovery),
    lineup = state.lineup and state.lineup.current and {
      episodeSeed = state.lineup.current.episodeSeed,
      summary = util.deepCopy(state.lineup.current.summary),
    } or nil,
    ai = state.aiDirector and {
      vehicles = util.deepCopy(state.aiDirector.vehicles),
      destinationStatus = state.aiDirector.destination and state.aiDirector.destination.status,
      routePoints = state.aiDirector.route and #(state.aiDirector.route.points or {}) or 0,
    } or nil,
    records = diagnosticsModule.snapshot(runtime.diagnostics),
  }
  local ok, encoded = adapter.encodeJSON(payload, true)
  if not ok then return false end
  while #encoded > 262144 and #payload.records > 0 do
    table.remove(payload.records, 1)
    ok, encoded = adapter.encodeJSON(payload, true)
    if not ok then return false end
  end
  adapter.emit("SoturineChaosRandomizerDiagnostics", {text = encoded, bytes = #encoded})
  productionModules.performanceMetrics.record(runtime.performanceTelemetry, "diagnosticsSerialization", math.max(0, (adapter.clock() - serializationStarted) * 1000))
  return true
end

local function spawnSafeVehicle()
  initialize()
  if runtime.state.busy then return false end
  return production.chaos.startSpawnOperation("randomConfig", {safeOfficial = true})
end

production.garage = productionModules.garageCoordinator.create({
  runtime = runtime,
  adapter = adapter,
  initialize = initialize,
  rebuildIndex = production.content.rebuildIndex,
  setResult = production.operation.setResult,
  publishState = publishState,
  runAction = runAction,
  extensionVersion = EXTENSION_VERSION,
})

production.dna = productionModules.dnaApplication.create({
  runtime = runtime,
  adapter = adapter,
  garage = production.garage,
  ensureEnergyStorageFloor = production.safety.ensureEnergyStorageFloor,
  preserveUnconfirmedSafetyResult = production.safety.preserveUnconfirmedSafetyResult,
  initialize = initialize,
  setResult = production.operation.setResult,
  publishState = publishState,
  setProgress = production.operation.setProgress,
  setLifecyclePhase = production.operation.setLifecyclePhase,
  beginOperation = production.operation.beginOperation,
  captureOriginal = production.operation.captureOriginal,
  enterWaiting = production.operation.enterWaiting,
  issueReplacement = production.operation.issueReplacement,
  chooseConfiguration = production.chaos.chooseConfiguration,
  bindMutationPlan = production.operation.bindMutationPlan,
  guardMutationWrite = production.operation.guardMutationWrite,
  noteSuccessfulWrite = production.operation.noteSuccessfulWrite,
  commitHistory = production.operation.commitHistory,
  safetyContext = production.safety.safetyContext,
  validateFinalVehicle = production.safety.validateFinalVehicle,
  completeReplayGeneration = production.chaos.completeReplayGeneration,
  processMutationPass = production.chaos.processMutationPass,
  addDNADeviation = production.operation.addDNADeviation,
  failActive = production.recovery.failActive,
  finishOperation = production.operation.finishOperation,
  restoreTimeout = DNA_RESTORE_TIMEOUT,
  paintConfirmTimeout = PAINT_CONFIRM_TIMEOUT,
})

production.race = productionModules.raceCoordinator.create({
  runtime = runtime,
  adapter = adapter,
  initialize = initialize,
  rebuildIndex = production.content.rebuildIndex,
  setResult = production.operation.setResult,
  publishState = publishState,
  publishRace = production.publisher.publishRace,
  cancelCurrentOperation = production.operation.cancelCurrentOperation,
  runActionInternal = runActionInternal,
  localImportCompatibility = production.garage.localImportCompatibility,
  waitTimeout = WAIT_TIMEOUT,
})

production.ai = productionModules.aiCoordinator.create({
  runtime = runtime, adapter = adapter, setResult = production.operation.setResult, publishState = publishState,
  publishRace = production.publisher.publishRace, respawnManagedVehicle = production.race.respawnManagedVehicle,
})
production.race.connectAI(production.ai)
production.publisher.connectAI(production.ai)

function production.focusManagedVehicle(handle)
  local entry = runtime.managedVehicles.entries[handle]
  if not entry then
    production.operation.setResult(false, "managed_vehicle_unknown", "The requested Race competitor is unavailable")
    publishState()
    return false
  end
  local focused, reason = adapter.enterVehicle(entry.vehicleId)
  production.operation.setResult(focused, focused and "race_competitor_focused" or reason,
    focused and "Focused the selected Race competitor" or "The selected competitor could not be focused",
    {handle = handle, vehicleId = entry.vehicleId})
  publishState()
  return focused
end

function production.reorderLineupCompetitor(index, newPosition)
  local lineup = runtime.lineup.current
  index = math.floor(tonumber(index) or -1)
  local changed, reason = productionModules.raceManager.reorder(lineup, index, newPosition)
  if not changed then
    production.operation.setResult(false, reason, "Competitor order was not changed")
    publishState()
    return false
  end
  local persisted, persistReason = production.race.persistCurrentLineup()
  production.operation.setResult(persisted, persisted and "lineup_competitor_reordered" or "lineup_storage_failed",
    persisted and "Competitor placement order updated" or "The new order could not be checkpointed",
    {index = index, position = newPosition, reason = persistReason})
  publishState()
  return persisted
end

production.onExtensionLoaded = function()
  initialize()
  if runtime.index.valid ~= true then production.content.rebuildIndex() end
  publishState()
end

M.runAction = runAction
M.randomConfig = function(settingsSnapshot) return runAction("randomConfig", settingsSnapshot) end
M.scramble = function(settingsSnapshot) return runAction("scramble", settingsSnapshot) end
M.fullRandom = function(settingsSnapshot) return runAction("fullRandom", settingsSnapshot) end
M.undo = function() return runAction("undo") end
M.reindex = function() return runAction("reindex") end
M.updateSettings = updateSettings
M.updateUIPreferences = production.updateUIPreferences
M.migrateLegacyUIPreferences = production.migrateLegacyUIPreferences
M.updateLockProfile = production.locks.updateLockProfile
M.getVehicleDNALocks = production.locks.getVehicleDNALocks
M.lockVehicle = production.locks.lockVehicle
M.lockConfiguration = production.locks.lockConfiguration
M.lockCategory = production.locks.lockCategory
M.lockSlot = production.locks.lockSlot
M.unlockSlot = production.locks.unlockSlot
M.lockPart = production.locks.lockPart
M.lockCurrentParts = production.locks.lockCurrentParts
M.lockTuning = production.locks.lockTuning
M.lockPaint = production.locks.lockPaint
M.applyLockPreset = production.locks.applyLockPreset
M.rerollUnlocked = rerollUnlocked
M.requestState = requestState
M.setUICompactMode = setUICompactMode
M.copyDiagnostics = copyDiagnostics
M.spawnSafeVehicle = spawnSafeVehicle
M.retryQuarantinedConfigurations = production.content.retryQuarantinedConfigurations
M.runDeveloperStress = production.stressTest.runDeveloperStress
M.cancelDeveloperStress = production.stressTest.cancelDeveloperStress
M.cancelCurrentOperation = production.operation.cancelCurrentOperation
M.cancelRaceGeneration = production.race.cancelRaceGeneration
M.getDeveloperStressState = production.stressTest.getDeveloperStressState
M.createChaosLineup = production.race.createChaosLineup
M.retryLineupPersistence = production.race.retryLineupPersistence
M.renameLineupCompetitor = production.race.renameLineupCompetitor
M.reorderLineupCompetitor = production.reorderLineupCompetitor
M.resolveLineupFailure = production.race.resolveLineupFailure
M.exportChaosLineup = production.race.exportChaosLineup
M.importChaosLineup = production.race.importChaosLineup
M.previewLineupSpawn = production.race.previewLineupSpawn
M.startLineupSpawn = production.race.startLineupSpawn
M.cancelLineupSpawn = production.race.cancelLineupSpawn
M.removeManagedVehicle = production.race.removeManagedVehicle
M.respawnManagedVehicle = production.race.respawnManagedVehicle
M.focusManagedVehicle = production.focusManagedVehicle
M.placeAIDestination = production.ai.placeAIDestination
M.confirmAIDestination = production.ai.confirmAIDestination
M.clearAIDestination = production.ai.clearAIDestination
M.addAIRoutePoint = production.ai.addAIRoutePoint
M.editAIRoute = production.ai.editAIRoute
M.startManagedAI = production.ai.startManagedAI
M.startAIQuickPreset = production.ai.startAIQuickPreset
M.pauseManagedAI = function() return production.ai.controlManagedAI("pause") end
M.resumeManagedAI = function() return production.ai.controlManagedAI("resume") end
M.stopManagedAI = function() return production.ai.controlManagedAI("stop") end
M.resetManagedAI = function() return production.ai.controlManagedAI("reset") end
M.setAIRecording = production.ai.setAIRecording
M.saveVehicleDNA = production.garage.saveVehicleDNA
M.setVehicleDNAPage = production.garage.setVehicleDNAPage
M.deleteVehicleDNA = production.garage.deleteVehicleDNA
M.renameVehicleDNA = production.garage.renameVehicleDNA
M.setVehicleDNAFavorite = production.garage.setVehicleDNAFavorite
M.setVehicleDNAPinned = production.garage.setVehicleDNAPinned
M.setVehicleDNARating = production.garage.setVehicleDNARating
M.setVehicleDNATags = production.garage.setVehicleDNATags
M.setVehicleDNACollection = production.garage.setVehicleDNACollection
M.setVehicleDNANotes = production.garage.setVehicleDNANotes
M.duplicateVehicleDNA = production.garage.duplicateVehicleDNA
M.setVehicleDNAQuery = production.garage.setVehicleDNAQuery
M.getVehicleDNADetails = production.garage.getVehicleDNADetails
M.compareVehicleDNA = production.garage.compareVehicleDNA
M.importVehicleDNA = production.garage.importVehicleDNA
M.exportVehicleDNA = production.garage.exportVehicleDNA
M.exportVehicleDNAJson = production.garage.exportVehicleDNAJson
M.exportVehicleDNAPackage = production.garage.exportVehicleDNAPackage
M.importVehicleDNAPackage = production.garage.importVehicleDNAPackage
M.confirmVehicleDNAPackageImport = production.garage.confirmVehicleDNAPackageImport
M.captureVehicleDNAThumbnail = production.garage.captureVehicleDNAThumbnail
M.removeVehicleDNAThumbnail = production.garage.removeVehicleDNAThumbnail
M.preflightVehicleDNA = production.garage.preflightVehicleDNA
M.replayVehicleDNA = production.dna.replayVehicleDNA
M.replayVehicleDNAGeneration = production.dna.replayVehicleDNAGeneration
M.pureSeedReplayVehicleDNA = production.garage.pureSeedReplayVehicleDNA
M.mutateVehicleDNA = production.dna.mutateVehicleDNA
M.restoreVehicleDNA = production.dna.restoreVehicleDNA

production.uiCommandHandlers = {
  requestState = function() requestState(); return true end,
  runAction = runAction,
  updateSettings = updateSettings,
  updateUIPreferences = production.updateUIPreferences,
  migrateLegacyUIPreferences = production.migrateLegacyUIPreferences,
  setUICompactMode = setUICompactMode,
  cancelCurrentOperation = production.operation.cancelCurrentOperation,
  cancelRaceGeneration = production.race.cancelRaceGeneration,
  getVehicleDNALocks = production.locks.getVehicleDNALocks,
  copyDiagnostics = copyDiagnostics,
  spawnSafeVehicle = spawnSafeVehicle,
  retryQuarantinedConfigurations = production.content.retryQuarantinedConfigurations,
  rerollUnlocked = rerollUnlocked,
  saveVehicleDNA = production.garage.saveVehicleDNA,
  deleteVehicleDNA = production.garage.deleteVehicleDNA,
  renameVehicleDNA = production.garage.renameVehicleDNA,
  setVehicleDNAFavorite = production.garage.setVehicleDNAFavorite,
  setVehicleDNAPinned = production.garage.setVehicleDNAPinned,
  setVehicleDNARating = production.garage.setVehicleDNARating,
  setVehicleDNATags = production.garage.setVehicleDNATags,
  setVehicleDNACollection = production.garage.setVehicleDNACollection,
  setVehicleDNANotes = production.garage.setVehicleDNANotes,
  duplicateVehicleDNA = production.garage.duplicateVehicleDNA,
  setVehicleDNAQuery = production.garage.setVehicleDNAQuery,
  getVehicleDNADetails = production.garage.getVehicleDNADetails,
  compareVehicleDNA = production.garage.compareVehicleDNA,
  importVehicleDNA = production.garage.importVehicleDNA,
  exportVehicleDNAJson = production.garage.exportVehicleDNAJson,
  exportVehicleDNAPackage = production.garage.exportVehicleDNAPackage,
  importVehicleDNAPackage = production.garage.importVehicleDNAPackage,
  confirmVehicleDNAPackageImport = production.garage.confirmVehicleDNAPackageImport,
  captureVehicleDNAThumbnail = production.garage.captureVehicleDNAThumbnail,
  removeVehicleDNAThumbnail = production.garage.removeVehicleDNAThumbnail,
  preflightVehicleDNA = production.garage.preflightVehicleDNA,
  replayVehicleDNAGeneration = production.dna.replayVehicleDNAGeneration,
  pureSeedReplayVehicleDNA = production.garage.pureSeedReplayVehicleDNA,
  mutateVehicleDNA = production.dna.mutateVehicleDNA,
  restoreVehicleDNA = production.dna.restoreVehicleDNA,
  setVehicleDNAPage = production.garage.setVehicleDNAPage,
  lockVehicle = production.locks.lockVehicle,
  lockConfiguration = production.locks.lockConfiguration,
  lockCategory = production.locks.lockCategory,
  lockSlot = production.locks.lockSlot,
  unlockSlot = production.locks.unlockSlot,
  lockPart = production.locks.lockPart,
  lockCurrentParts = production.locks.lockCurrentParts,
  lockTuning = production.locks.lockTuning,
  lockPaint = production.locks.lockPaint,
  applyLockPreset = production.locks.applyLockPreset,
  updateLockProfile = production.locks.updateLockProfile,
  createChaosLineup = production.race.createChaosLineup,
  retryLineupPersistence = production.race.retryLineupPersistence,
  renameLineupCompetitor = production.race.renameLineupCompetitor,
  reorderLineupCompetitor = production.reorderLineupCompetitor,
  resolveLineupFailure = production.race.resolveLineupFailure,
  exportChaosLineup = production.race.exportChaosLineup,
  importChaosLineup = production.race.importChaosLineup,
  previewLineupSpawn = production.race.previewLineupSpawn,
  startLineupSpawn = production.race.startLineupSpawn,
  cancelLineupSpawn = production.race.cancelLineupSpawn,
  removeManagedVehicle = production.race.removeManagedVehicle,
  respawnManagedVehicle = production.race.respawnManagedVehicle,
  focusManagedVehicle = production.focusManagedVehicle,
  placeAIDestination = production.ai.placeAIDestination,
  confirmAIDestination = production.ai.confirmAIDestination,
  clearAIDestination = production.ai.clearAIDestination,
  addAIRoutePoint = production.ai.addAIRoutePoint,
  editAIRoute = production.ai.editAIRoute,
  startManagedAI = production.ai.startManagedAI,
  startAIQuickPreset = production.ai.startAIQuickPreset,
  pauseManagedAI = function() return production.ai.controlManagedAI("pause") end,
  resumeManagedAI = function() return production.ai.controlManagedAI("resume") end,
  stopManagedAI = function() return production.ai.controlManagedAI("stop") end,
  resetManagedAI = function() return production.ai.controlManagedAI("reset") end,
  setAIRecording = production.ai.setAIRecording,
}

M.dispatchUICommand = function(envelope)
  if not runtime.uiCommandRouter then
    runtime.uiCommandRouter = productionModules.uiCommandRouter.create(production.uiCommandHandlers, {
      encodeJSON = adapter.encodeJSON,
      completedLimit = 128,
    })
  end
  return productionModules.uiCommandRouter.dispatch(runtime.uiCommandRouter, envelope)
end
M.onExtensionLoaded = production.onExtensionLoaded
M.onVehicleSpawned = production.events.onVehicleSpawned
M.onVehicleSwitched = production.events.onVehicleSwitched
M.onVehicleDestroyed = production.events.onVehicleDestroyed
M.onFluidProbe = production.safety.onFluidProbe
M.onAIModeProbe = production.ai.onAIModeProbe
M.onRecordedPath = production.ai.onRecordedPath
M.onAiRouteDone = production.ai.onAiRouteDone
M.onClientEndMission = production.events.onClientEndMission
M.onModActivated = production.content.onModStateChanged
M.onModDeactivated = production.content.onModStateChanged
M.onUpdate = production.loop.onUpdate
M.onPreRender = production.loop.onPreRender
M.onExtensionUnloaded = function()
  if runtime.state.busy then
    production.operation.cancelOperation("extension_unloaded", "Operation cancelled because the Randomizer extension unloaded")
  end
  if runtime.active then vehicleRecovery.cleanup(runtime.active) end
  runtime.active = nil
  runtime.racePreviewRequest, runtime.racePreview = nil, nil
  if runtime.spawnDirector.run then runtime.spawnDirector.run.active = false end
  production.ai.clear()
  runtime.uiCommandRouter = nil
  productionModules.cooperativeScheduler.clear(runtime.cooperativeScheduler)
  runtime.uiSequence = productionModules.uiProtocol.createSequence()
  runtime.initialized = false
end

return M
