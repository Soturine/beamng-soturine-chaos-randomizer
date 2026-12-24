-- Builds the public state of the mod and sends it to the HUD: full snapshots,
-- progress updates and partial Race updates. Read-only for the rest of the mod.

local baselineSemantics = require("ge/extensions/soturineChaosRandomizer/baselineSemantics")
local contentIndex = require("ge/extensions/soturineChaosRandomizer/contentIndex")
local cooperativeScheduler = require("ge/extensions/soturineChaosRandomizer/runtime/cooperativeScheduler")
local diagnosticsModule = require("ge/extensions/soturineChaosRandomizer/diagnostics")
local domainOperations = require("ge/extensions/soturineChaosRandomizer/runtime/domainOperations")
local frameBudget = require("ge/extensions/soturineChaosRandomizer/frameBudget")
local historyModule = require("ge/extensions/soturineChaosRandomizer/history")
local incrementalIndexer = require("ge/extensions/soturineChaosRandomizer/incrementalIndexer")
local lifecycle = require("ge/extensions/soturineChaosRandomizer/lifecycle")
local lineupSchema = require("ge/extensions/soturineChaosRandomizer/lineupSchema")
local managedRegistry = require("ge/extensions/soturineChaosRandomizer/managedVehicleRegistry")
local operationContext = require("ge/extensions/soturineChaosRandomizer/runtime/operationContext")
local operationState = require("ge/extensions/soturineChaosRandomizer/operationState")
local paintCoverageLedger = require("ge/extensions/soturineChaosRandomizer/paintCoverageLedger")
local performanceMetrics = require("ge/extensions/soturineChaosRandomizer/performanceMetrics")
local progressWatchdog = require("ge/extensions/soturineChaosRandomizer/progressWatchdog")
local raceAttemptCoordinator = require("ge/extensions/soturineChaosRandomizer/raceAttemptCoordinator")
local raceManager = require("ge/extensions/soturineChaosRandomizer/raceManager")
local racePreview = require("ge/extensions/soturineChaosRandomizer/racePreview")
local registryReadiness = require("ge/extensions/soturineChaosRandomizer/registryReadiness")
local slotCoverageLedger = require("ge/extensions/soturineChaosRandomizer/slotCoverageLedger")
local spawnAdapter = require("ge/extensions/soturineChaosRandomizer/spawnApiAdapter")
local stressRunner = require("ge/extensions/soturineChaosRandomizer/stressRunner")
local timeSource = require("ge/extensions/soturineChaosRandomizer/timeSource")
local treeConvergence = require("ge/extensions/soturineChaosRandomizer/treeConvergence")
local tuningCoverageLedger = require("ge/extensions/soturineChaosRandomizer/tuningCoverageLedger")
local uiPublisher = require("ge/extensions/soturineChaosRandomizer/uiPublisher")
local uiStateProjector = require("ge/extensions/soturineChaosRandomizer/uiStateProjector")
local util = require("ge/extensions/soturineChaosRandomizer/util")
local vehicleDNALocks = require("ge/extensions/soturineChaosRandomizer/vehicleDNALocks")
local vehicleDNASchema = require("ge/extensions/soturineChaosRandomizer/vehicleDNASchema")
local vehicleDNAStorage = require("ge/extensions/soturineChaosRandomizer/vehicleDNAStorage")
local vehicleRecovery = require("ge/extensions/soturineChaosRandomizer/vehicleRecovery")
local vehicleTargetTracker = require("ge/extensions/soturineChaosRandomizer/vehicleTargetTracker")

local M = {}

function M.create(ctx)
  local C = {}
  local runtime = ctx.runtime
  local adapter = ctx.adapter
  local extensionVersion = ctx.extensionVersion

  -- The AI coordinator is created after this module.
  local ai
  function C.connectAI(coordinator) ai = coordinator end

  function C.sourceCounts()
    local counts = {official = 0, mod = 0, user = 0, unknown = 0}
    for _, config in ipairs(runtime.index.allConfigs or {}) do
      local kind = counts[config.sourceKind] ~= nil and config.sourceKind or "unknown"
      counts[kind] = counts[kind] + 1
    end
    return counts
  end

  function C.publicStressState()
    if not runtime.stress then
      return {active = false, enabledByDefault = false, maxIterations = stressRunner.MAX_ITERATIONS}
    end
    return {
      active = runtime.stress.active == true,
      enabledByDefault = false,
      maxIterations = stressRunner.MAX_ITERATIONS,
      currentIteration = runtime.stress.currentIteration,
      currentSeed = runtime.stress.currentSeed,
      options = util.deepCopy(runtime.stress.options),
      summary = util.deepCopy(runtime.stress.summary),
      cancelReason = runtime.stress.cancelReason,
    }
  end

  function C.publicPerformance()
    local result = util.deepCopy(runtime.performance)
    result.telemetry = performanceMetrics.snapshot(runtime.performanceTelemetry, adapter.clock())
    result.frameBudgets = frameBudget.snapshot(runtime.frameBudgets)
    result.uiPublish = uiPublisher.snapshot(runtime.uiPublisher, adapter.clock())
    result.registryIndexing = incrementalIndexer.snapshot(runtime.indexer)
    result.vehicleRuntime = type(spawnAdapter.performanceSnapshot) == "function"
      and spawnAdapter.performanceSnapshot() or nil
    result.diagnostics = diagnosticsModule.summary(runtime.diagnostics)
    return result
  end

  function C.placementAvailability()
    return raceManager.placementAvailability(
      runtime.lineup.current, runtime.managedVehicles, runtime.state.busy,
      runtime.spawnDirector.run and runtime.spawnDirector.run.active
    )
  end

  function C.publicState()
    local blacklist = contentIndex.blacklistCounts(runtime.index)
    local storageMetrics = vehicleDNAStorage.metrics(runtime.dna.library) or {}
    local garageStarted = adapter.clock()
    local query = util.deepCopy(runtime.dna.query)
    query.offset, query.limit = runtime.dna.page * runtime.dna.pageSize, runtime.dna.pageSize
    local garageEntries, garageTotal = vehicleDNAStorage.query(runtime.dna.library, query)
    for _, entry in ipairs(garageEntries) do
      entry.modelLabel = contentIndex.vehicleName(runtime.index, entry.modelKey)
    end
    runtime.performance.garageLoadMs = math.max(0, (adapter.clock() - garageStarted) * 1000)
    performanceMetrics.record(runtime.performanceTelemetry, "garageLoad", runtime.performance.garageLoadMs)
    runtime.performance.storageBytes = storageMetrics.canonicalBytes or 0
    runtime.performance.storageElements = storageMetrics.elementCount or 0
    local publicSettings = util.deepCopy(runtime.settings)
    publicSettings.lockProfile = nil
    local lockProfile = vehicleDNALocks.normalize(runtime.settings.lockProfile)
    local trackerMetrics = runtime.active and runtime.active.targetTracker
      and vehicleTargetTracker.summary(runtime.active.targetTracker, adapter.clock()) or nil
    local recoveryMetrics = vehicleRecovery.metrics(runtime.recovery)
    local lifecycleMetrics = operationState.summary(runtime.state)
    local clockMetrics = timeSource.snapshot(runtime.time)
    local watchdogMetrics = runtime.active and runtime.active.progressWatchdog
      and progressWatchdog.snapshot(runtime.active.progressWatchdog, clockMetrics.realMonotonicTime) or nil
    local okActiveVehicle, activeVehicleId = adapter.getCurrentVehicleId()
    local publicLineup
    if runtime.lineup.current then
      publicLineup = {
        id = runtime.lineup.current.id, name = runtime.lineup.current.name,
        episodeSeed = runtime.lineup.current.episodeSeed, preset = runtime.lineup.current.preset,
        seedIntent = runtime.lineup.current.seedIntent,
        repeatedFromLineupId = runtime.lineup.current.repeatedFromLineupId,
        active = runtime.lineup.current.active == true,
        generationState = runtime.lineup.current.generationState,
        processingState = runtime.lineup.current.processingState,
        participationMode = runtime.lineup.current.participationMode,
        playerParticipates = runtime.lineup.current.playerParticipates == true,
        playerVehicleId = runtime.lineup.current.playerVehicleId,
        totalVehicles = runtime.lineup.current.totalVehicles,
        aiOpponentCount = runtime.lineup.current.aiOpponentCount,
        settings = util.deepCopy(runtime.lineup.current.settings),
        varietyRules = util.deepCopy(runtime.lineup.current.varietyRules),
        stagingPreview = util.deepCopy(runtime.lineup.current.stagingPreview),
        warnings = util.deepCopy(runtime.lineup.current.warnings),
        persistence = util.deepCopy(runtime.lineup.current.persistence),
        schedulerState = runtime.lineup.current.schedulerState,
        schedulerLastProgressAt = runtime.lineup.current.schedulerLastProgressAt,
        summary = raceManager.summary(runtime.lineup.current), competitors = {},
      }
      for _, competitor in ipairs(runtime.lineup.current.competitors or {}) do
        publicLineup.competitors[#publicLineup.competitors + 1] = {
          index = competitor.index, id = competitor.id, name = competitor.name, seed = competitor.seed,
          source = util.deepCopy(competitor.source), targetGeneration = competitor.targetGeneration,
          status = competitor.status, warning = competitor.warning,
          phase = competitor.phase, phaseProgress = competitor.phaseProgress,
          terminalState = competitor.terminalState, failureCode = competitor.failureCode,
          dnaId = competitor.dnaId, modelKey = competitor.modelKey,
          position = competitor.position, configuration = competitor.configuration,
          progress = competitor.progress,
          managedHandle = competitor.managedHandle,
          competitorId = competitor.competitorId or competitor.id,
          operationId = competitor.operationId, generation = competitor.generation,
          slotId = competitor.slotId, derivedSeed = competitor.derivedSeed,
          candidateVehicleId = competitor.candidateVehicleId,
          acceptedVehicleId = competitor.acceptedVehicleId,
          retryCount = competitor.retryCount,
          attemptCount = competitor.attemptCount,
          recovery = util.deepCopy(competitor.recoveryLog and competitor.recoveryLog[#competitor.recoveryLog]),
          requestedIndex = competitor.requestedIndex,
          currentVehicleId = competitor.currentVehicleId,
          concreteVehicleId = competitor.currentVehicleId,
          generationId = runtime.lineup.current.id,
          episodeSeed = runtime.lineup.current.episodeSeed,
          slotSeed = competitor.seed,
          spawnState = competitor.spawnState,
          randomizationState = competitor.randomizationState,
          validationState = competitor.validationState,
          placementState = competitor.placementState,
          generationReady = competitor.generationReady == true,
          placementReady = competitor.placementReady == true,
          drivabilityState = competitor.drivabilityState,
          drivable = competitor.drivable,
          aiState = competitor.aiState,
          aiReady = raceManager.isAIUsable(runtime.lineup.current, competitor),
          aiCommandDispatched = competitor.aiCommandDispatched == true,
          aiDispatch = util.deepCopy(competitor.aiDispatch),
          policyDecision = util.deepCopy(competitor.policyDecision),
          bindingFailureReason = competitor.bindingFailureReason,
          replacementState = competitor.replacementState,
          raceStatus = competitor.raceStatus,
        }
      end
    end
    return {
      extensionVersion = extensionVersion,
      gameVersion = adapter.getGameVersion(),
      detectedGameVersion = runtime.compatibility.detectedGameVersion,
      primaryTarget = runtime.compatibility.primaryTarget,
      minimumSupported = runtime.compatibility.minimumSupported,
      compatibilityState = runtime.compatibility.compatibilityState,
      compatibilityWarnings = util.deepCopy(runtime.compatibility.compatibilityWarnings),
      busy = operationState.deriveBusy(runtime.state),
      operationState = runtime.state.state,
      lifecyclePhase = runtime.state.phase,
      lifecycle = lifecycleMetrics,
      clocks = clockMetrics,
      paused = clockMetrics.paused,
      stalled = watchdogMetrics and watchdogMetrics.stalled == true or false,
      stalledWarning = watchdogMetrics and watchdogMetrics.warned == true or false,
      watchdog = watchdogMetrics,
      operationType = runtime.state.kind,
      waitReason = runtime.active and runtime.active.wait and runtime.active.wait.reason or nil,
      targetStatus = trackerMetrics and trackerMetrics.status or nil,
      targetMetrics = trackerMetrics,
      activeVehicleAvailable = okActiveVehicle and activeVehicleId ~= nil,
      uiMode = runtime.uiMode,
      domainOperations = domainOperations.summary(runtime.domainOperations),
      cooperativeScheduler = cooperativeScheduler.snapshot(runtime.cooperativeScheduler),
      stabilityLimits = util.deepCopy(runtime.stabilityLimits),
      recovery = recoveryMetrics,
      token = runtime.state.token,
      transaction = runtime.active and {
        operationId = runtime.active.operationId,
        operationGeneration = runtime.active.operationGeneration,
        phaseGeneration = runtime.active.phaseGeneration,
        targetGeneration = runtime.active.targetGeneration,
        recoveryGeneration = runtime.active.recoveryGeneration,
        recoveryOnly = runtime.active.recoveryOnly == true,
        expectedPlayerIndex = runtime.active.backgroundTarget ~= true and 0 or nil,
        targetRole = runtime.active.backgroundTarget and "background_owned" or "player_zero",
        expectedVehicleId = runtime.active.operationContext
          and runtime.active.operationContext.concreteTarget
          and runtime.active.operationContext.concreteTarget.vehicleId or nil,
        currentVehicleId = okActiveVehicle and activeVehicleId or nil,
        modelKey = runtime.active.modelKey or (runtime.active.selectedModel and runtime.active.selectedModel.key),
        configKey = runtime.active.selectedConfig and runtime.active.selectedConfig.key,
        configPath = runtime.active.selectedConfig and runtime.active.selectedConfig.path,
        phase = runtime.state.phase,
        phaseStartedAt = runtime.active.phaseStartedAt,
        wallElapsed = math.max(0, clockMetrics.realMonotonicTime - runtime.active.startedAt),
        simulationElapsed = math.max(0, clockMetrics.simulationTime - (runtime.active.startedSimulationAt or 0)),
        phaseWallElapsed = runtime.active.phaseStartedAt
          and math.max(0, clockMetrics.realMonotonicTime - runtime.active.phaseStartedAt) or nil,
        phaseSimulationElapsed = runtime.active.phaseStartedSimulationAt
          and math.max(0, clockMetrics.simulationTime - runtime.active.phaseStartedSimulationAt) or nil,
        phaseTimings = util.deepCopy(runtime.active.phaseTimings),
        readBackStatus = runtime.active.readBackStatus or (trackerMetrics and trackerMetrics.lastReason),
        targetIdentityFingerprint = trackerMetrics and trackerMetrics.stateFingerprint,
        treeFingerprint = trackerMetrics and trackerMetrics.treeFingerprint,
        configFingerprint = trackerMetrics and trackerMetrics.expectedConfigKey,
        callbackOwner = trackerMetrics and {
          operationGeneration = trackerMetrics.operationGeneration,
          phaseGeneration = trackerMetrics.phaseGeneration,
          targetGeneration = trackerMetrics.targetGeneration,
        } or nil,
        candidateIdChain = trackerMetrics and util.deepCopy(trackerMetrics.candidateChain) or {},
        lastProgressTimestamp = watchdogMetrics and watchdogMetrics.lastProgressAt,
        lastProgressReason = watchdogMetrics and watchdogMetrics.lastProgressReason,
        lastAcceptedCheckpoint = runtime.active.lastAcceptedCheckpoint,
        recoveryTier = runtime.active.recoveryTier,
        recoveryAttemptCount = recoveryMetrics.recoveryAttempts,
        rngSubstreams = util.deepCopy(runtime.active.rngSubstreams),
        originalSnapshot = runtime.active.operationOriginalSnapshot and {
          modelKey = runtime.active.operationOriginalSnapshot.modelKey,
          vehicleId = runtime.active.operationOriginalSnapshot.vehicleId,
        } or nil,
        candidateBase = runtime.active.operationCandidateBase and {
          modelKey = runtime.active.operationCandidateBase.modelKey,
          vehicleId = runtime.active.operationCandidateBase.vehicleId,
        } or nil,
        currentTarget = util.deepCopy(runtime.active.operationCurrentTarget),
        baselines = baselineSemantics.summary(runtime.active.baselines),
        candidateClassification = runtime.active.safetyResult and runtime.active.safetyResult.classification
          or runtime.active.safetyBaseline and runtime.active.safetyBaseline.classification,
        engineFluids = util.deepCopy(runtime.active.engineFluidReport),
        criticalRepairAttempts = util.deepCopy(runtime.active.criticalRepairAttempts),
        recoveryTarget = util.deepCopy(runtime.active.operationRecoveryTarget),
        operationContext = runtime.active.operationContext
          and operationContext.summary(runtime.active.operationContext) or nil,
        mutationPlan = runtime.active.operationMutationPlan and {
          stage = runtime.active.operationMutationPlan.stage,
          operationId = runtime.active.operationMutationPlan.operationId,
          targetGeneration = runtime.active.operationMutationPlan.targetGeneration,
        } or nil,
        spawnTransaction = util.deepCopy(runtime.active.spawnTransaction),
        pending = {
          currentBatch = runtime.active.currentBatch and #runtime.active.currentBatch or 0,
          afterReload = runtime.active.afterReload and 1 or 0,
          tuning = runtime.active.pendingTuningChanges and #runtime.active.pendingTuningChanges or 0,
          paint = runtime.active.paintConfirmation and 1 or 0,
          treeTimer = runtime.active.treeRescanAt and 1 or 0,
          safetyTimer = runtime.active.safetyRevalidateAt and 1 or 0,
          callbacks = runtime.active.targetTracker and 1 or 0,
          timers = (runtime.active.treeRescanAt and 1 or 0)
            + (runtime.active.safetyRevalidateAt and 1 or 0)
            + (runtime.active.paintConfirmation and 1 or 0),
          tuningPlan = runtime.active.pendingTuningPlan and 1 or 0,
          paintPlan = runtime.active.pendingPaintPlan and 1 or 0,
        },
      } or nil,
      progress = util.deepCopy(runtime.progress),
      settings = publicSettings,
      seed = runtime.active and runtime.active.seed or runtime.lastSeed or runtime.settings.manualSeed,
      lastResult = util.deepCopy(runtime.lastResult),
      lastFailure = util.deepCopy(runtime.lastFailure),
      index = {
        valid = runtime.index.valid == true,
        stale = runtime.index.stale == true,
        registry = registryReadiness.summary(runtime.registry),
        models = #runtime.index.models,
        configurations = #runtime.index.allConfigs,
        duration = runtime.index.duration,
        sources = C.sourceCounts(),
        blacklists = blacklist,
        blacklisted = blacklist.total,
        lastBlocked = util.deepCopy(runtime.index.lastBlocked),
        lastQuarantine = util.deepCopy(runtime.index.lastQuarantine),
        suspects = contentIndex.suspectCount(runtime.index),
        lastSuspect = util.deepCopy(runtime.index.lastSuspect),
        indexing = incrementalIndexer.snapshot(runtime.indexer),
      },
      canUndo = #runtime.history.entries > 0 and not runtime.state.busy,
      history = historyModule.summaries(runtime.history),
      capabilities = util.deepCopy(runtime.capabilities),
      conflicts = util.deepCopy(runtime.conflicts),
      migration = util.deepCopy(runtime.migrationReport),
      coverage = runtime.active and {
        slots = runtime.active.slotLedger and slotCoverageLedger.summary(runtime.active.slotLedger) or nil,
        tuning = runtime.active.tuningLedger and tuningCoverageLedger.summary(runtime.active.tuningLedger) or nil,
        paint = runtime.active.paintLedger and paintCoverageLedger.summary(runtime.active.paintLedger) or nil,
        limits = util.deepCopy(runtime.active.coverageLimits),
        convergence = runtime.active.convergence and treeConvergence.metrics(runtime.active.convergence) or nil,
      } or runtime.lastResult and util.deepCopy(runtime.lastResult.details and runtime.lastResult.details.coverage) or nil,
      developerStress = C.publicStressState(),
      lineup = {
        current = publicLineup,
        presetPolicies = raceManager.PRESET_POLICIES,
        stored = #(runtime.lineup.library.entries or {}),
        schemaVersion = lineupSchema.SCHEMA_VERSION,
        storagePath = adapter.LINEUP_LIBRARY_PATH,
      },
      racePreview = racePreview.public(runtime.racePreview) or false,
      spawnDirector = {
        placement = C.placementAvailability(),
        attempts = raceAttemptCoordinator.snapshot(runtime.raceAttempts),
        run = runtime.spawnDirector.run and {
          active = runtime.spawnDirector.run.active, cursor = runtime.spawnDirector.run.cursor,
          total = #(runtime.spawnDirector.run.placements or {}), spawned = #(runtime.spawnDirector.run.spawned or {}),
          failures = #(runtime.spawnDirector.run.failures or {}),
          operationId = runtime.spawnDirector.run.operationId,
          generation = runtime.spawnDirector.run.generation,
          kind = runtime.spawnDirector.run.kind,
          requested = runtime.spawnDirector.run.requested,
          completed = math.max(tonumber(runtime.spawnDirector.run.completed) or 0,
            math.max(0, (tonumber(runtime.spawnDirector.run.cursor) or 1) - 1)),
          failed = math.max(tonumber(runtime.spawnDirector.run.failed) or 0,
            #(runtime.spawnDirector.run.failures or {})),
          currentSlot = runtime.spawnDirector.run.currentSlot,
          cancelRequested = runtime.spawnDirector.run.cancelRequested == true,
          startedAt = runtime.spawnDirector.run.startedAt,
        } or nil,
        lastResult = util.deepCopy(runtime.spawnDirector.lastResult),
        managed = managedRegistry.publicList(runtime.managedVehicles, runtime.lineup.current),
      },
      aiDirector = ai.publicState(),
      performance = C.publicPerformance(),
      locks = {
        summary = vehicleDNALocks.summary(lockProfile),
        vehicle = lockProfile.vehicle,
        configuration = lockProfile.configuration,
        categories = util.deepCopy(lockProfile.categories),
        tuningAll = lockProfile.tuning.all,
        paintAll = lockProfile.paints.all,
      },
      garage = {
        loaded = runtime.dna.loaded,
        loadStatus = runtime.dna.loadStatus,
        entries = garageEntries,
        total = garageTotal,
        page = runtime.dna.page,
        pageSize = runtime.dna.pageSize,
        pageCount = math.max(1, math.ceil(garageTotal / runtime.dna.pageSize)),
        limit = runtime.dna.library.limit,
        storage = storageMetrics,
        query = util.deepCopy(runtime.dna.query),
        pendingSave = runtime.dna.pending ~= nil,
        pending = runtime.dna.pending and {
          id = runtime.dna.pending.id,
          name = runtime.dna.pending.name,
          modelKey = runtime.dna.pending.final.modelKey,
          seed = runtime.dna.pending.generation.seed,
        } or nil,
        selectedId = runtime.dna.selectedId,
        preflight = util.deepCopy(runtime.dna.preflight),
        exportReady = runtime.dna.exportText ~= nil,
        details = util.deepCopy(runtime.dna.details),
        comparison = util.deepCopy(runtime.dna.comparison),
        exportText = runtime.dna.exportText,
        sharePreview = util.deepCopy(runtime.dna.sharePreview),
        importPreview = runtime.dna.importPreview and util.deepCopy(runtime.dna.importPreview.public) or nil,
        thumbnailPending = runtime.dna.thumbnailPending,
        schemaVersion = vehicleDNASchema.SCHEMA_VERSION,
        generatorVersion = vehicleDNASchema.GENERATOR_VERSION,
        storagePath = adapter.DNA_LIBRARY_PATH,
      },
    }
  end

  -- Encoding the payload again only to count its bytes costs as much as publishing it.
  function C.payloadBytes(payload)
    if runtime.settings.performanceProfiling ~= true or type(adapter.encodeJSON) ~= "function" then return 0 end
    local ok, encoded = adapter.encodeJSON(payload, false)
    return ok and type(encoded) == "string" and #encoded or 0
  end

  function C.recordBudget(stage, elapsedMs, budgetMs)
    frameBudget.check(runtime.frameBudgets, stage, elapsedMs, budgetMs, adapter.clock(), function(value)
      diagnosticsModule.write(runtime.diagnostics, "W", "frame_budget_exceeded", value, true)
    end, {
      clockStalled = runtime.time.clockStalledThisFrame == true,
      clockDiscontinuity = runtime.time.clockDiscontinuityThisFrame == true,
      externalClockDelta = runtime.time.externalClockDelta,
    })
  end

  function C.publishState(forceFull)
    local started = adapter.clock()
    local state = C.publicState()
    local builtMs = math.max(0, (adapter.clock() - started) * 1000)
    performanceMetrics.record(runtime.performanceTelemetry, "uiState", builtMs)
    local envelope = uiStateProjector.full(
      runtime.uiSequence, state, adapter.clock(), forceFull == "reset" and "reset" or "full"
    )
    adapter.emit("SoturineChaosRandomizerState", envelope, true)
    local elapsedMs = math.max(0, (adapter.clock() - started) * 1000)
    performanceMetrics.record(runtime.performanceTelemetry, "uiPublish", elapsedMs)
    performanceMetrics.record(runtime.performanceTelemetry, "uiPayload", math.max(0, elapsedMs - builtMs))
    performanceMetrics.recordEvent(runtime.performanceTelemetry, "uiEvents", adapter.clock())
    uiPublisher.note(runtime.uiPublisher, "full", C.payloadBytes(envelope), adapter.clock())
    uiPublisher.consume(runtime.uiPublisher, "full")
    C.recordBudget("uiPublish", elapsedMs, runtime.frameBudgets.values.uiPublishBudgetMs)
    return state
  end

  -- Partial Race update: only the sections that changed.
  function C.publishRace(sections)
    local envelope = uiStateProjector.diff(
      runtime.uiSequence, "race", sections, util.sortedKeys(sections),
      {operationId = runtime.state.operationId}, adapter.clock()
    )
    adapter.emit("SoturineChaosRandomizerStateDiff", envelope, true)
    uiPublisher.note(runtime.uiPublisher, "partial", C.payloadBytes(envelope), adapter.clock())
  end

  function C.publishProgress(force)
    local now = adapter.clock()
    if force ~= true and not uiPublisher.due(runtime.uiPublisher, now, false) then
      runtime.pendingProgressPublish = true
      uiPublisher.suppress(runtime.uiPublisher)
      return false
    end
    runtime.pendingProgressPublish = false
    local started = adapter.clock()
    local payload = {
      progress = util.deepCopy(runtime.progress),
      busy = operationState.deriveBusy(runtime.state), operationState = runtime.state.state,
      lifecyclePhase = runtime.state.phase,
    }
    local envelope = uiStateProjector.diff(
      runtime.uiSequence, "core", payload,
      {"progress", "busy", "operationState", "lifecyclePhase"},
      {operationId = runtime.state.operationId, operationGeneration = runtime.state.operationGeneration},
      now
    )
    adapter.emit("SoturineChaosRandomizerStateDiff", envelope, true)
    local elapsedMs = math.max(0, (adapter.clock() - started) * 1000)
    performanceMetrics.record(runtime.performanceTelemetry, "uiPublish", elapsedMs)
    performanceMetrics.recordEvent(runtime.performanceTelemetry, "uiEvents", now)
    uiPublisher.note(runtime.uiPublisher, "partial", C.payloadBytes(envelope), now)
    uiPublisher.consume(runtime.uiPublisher, "partial")
    C.recordBudget("uiPublish", elapsedMs, runtime.frameBudgets.values.uiPublishBudgetMs)
    return true
  end

  return C
end

return M
