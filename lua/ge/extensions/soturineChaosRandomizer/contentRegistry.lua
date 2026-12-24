-- Keeps the index of installed vehicles current: builds it in small steps per frame
-- and rebuilds it when mods change or the player asks.

local contentIndex = require("ge/extensions/soturineChaosRandomizer/contentIndex")
local diagnosticsModule = require("ge/extensions/soturineChaosRandomizer/diagnostics")
local domainOperations = require("ge/extensions/soturineChaosRandomizer/runtime/domainOperations")
local frameBudget = require("ge/extensions/soturineChaosRandomizer/frameBudget")
local incrementalIndexer = require("ge/extensions/soturineChaosRandomizer/incrementalIndexer")
local operationState = require("ge/extensions/soturineChaosRandomizer/operationState")
local performanceMetrics = require("ge/extensions/soturineChaosRandomizer/performanceMetrics")
local registryReadiness = require("ge/extensions/soturineChaosRandomizer/registryReadiness")
local vehicleRecovery = require("ge/extensions/soturineChaosRandomizer/vehicleRecovery")

local M = {}

function M.create(ctx)
  local C = {}
  -- Other coordinators are looked up when called: they are created in turn.
  local services = ctx.services
  local adapter = ctx.adapter
  local runtime = ctx.runtime
  local publishState = ctx.publishState
  local WAIT_TIMEOUT = ctx.WAIT_TIMEOUT
  local initialize = ctx.initialize

  function C.rebuildIndex()
    if runtime.indexer.active then return true, {scheduled = true, reason = "already_indexing"} end
    local started = adapter.clock()
    local okRegistry, registry
    if type(adapter.readRegistrySnapshot) == "function" then
      okRegistry, registry = adapter.readRegistrySnapshot()
    else
      okRegistry, registry = adapter.getRegistryData()
      if okRegistry then
        registry.modelsReady, registry.configsReady = true, true
        registry.modelCount, registry.configCount = 1, 1
        registry.issues = {}
      end
    end
    if not okRegistry then
      performanceMetrics.record(runtime.performanceTelemetry, "registryIndexing", math.max(0, (adapter.clock() - started) * 1000))
      return false, registry
    end
    local readinessState = registryReadiness.observe(runtime.registry, registry, adapter.clock())
    if readinessState ~= "ready" then
      performanceMetrics.record(runtime.performanceTelemetry, "registryIndexing", math.max(0, (adapter.clock() - started) * 1000))
      return false, adapter.errorValue(
        readinessState == "failed_confirmed" and "registry_failed_confirmed" or "registry_warming_up",
        readinessState == "failed_confirmed" and "The BeamNG vehicle registry did not become ready within the retry budget"
          or "The BeamNG vehicle registry is still warming up",
        registryReadiness.summary(runtime.registry)
      )
    end
    local contentJob = contentIndex.beginBuild(
      runtime.index, registry.models, registry.configs, os.time(), runtime.contentAliases
    )
    local total = #contentJob.models + #contentJob.configs
    local indexStartedAt = adapter.clock()
    incrementalIndexer.start(runtime.indexer, total,
      function()
        local ok, progress = contentIndex.stepBuild(contentJob, 1)
        return ok, progress
      end,
      function()
        local ok, counts = contentIndex.finishBuild(contentJob, adapter.clock() - indexStartedAt)
        if not ok then return false, adapter.errorValue("no_eligible_content", "No eligible vehicle configurations were discovered") end
        counts.sources = services.publisher.sourceCounts()
        runtime.performance.indexBuilds = runtime.performance.indexBuilds + 1
        runtime.performance.lastIndexDuration = counts.duration
        runtime.index.stale = false
        diagnosticsModule.write(runtime.diagnostics, "I", "content_index_built", counts, true)
        if runtime.active and runtime.active.kind == "reindex" then
          services.operation.finishOperation(true, "reindexed", string.format(
            "Indexed %d vehicles and %d configurations", counts.models, counts.configurations
          ), counts)
        end
        return true, counts
      end,
      {startedAt = indexStartedAt, reason = runtime.active and runtime.active.kind == "reindex" and "manual_reindex" or "registry_rebuild"}
    )
    performanceMetrics.record(runtime.performanceTelemetry, "registryIndexing", math.max(0, (adapter.clock() - started) * 1000))
    return true, {scheduled = true, totalItems = total}
  end

  function C.processIncrementalIndex()
    if not runtime.indexer.active then return false end
    local started = adapter.clock()
    local budgetMs = frameBudget.scaleToFrame(
      runtime.frameBudgets.values.indexChunkBudgetMs, runtime.time.realDelta
    )
    local ok, result, completed = incrementalIndexer.step(
      runtime.indexer, adapter.clock(), adapter.clock, budgetMs, 128
    )
    local elapsedMs = math.max(0, (adapter.clock() - started) * 1000)
    performanceMetrics.record(runtime.performanceTelemetry, "registryIndexing", elapsedMs)
    services.publisher.recordBudget("registryIndexing", elapsedMs, budgetMs)
    if runtime.active and runtime.active.kind == "reindex" and runtime.indexer.active then
      -- The number of installed vehicles bounds the job; a slow frame rate is not a stall.
      runtime.state.deadline = adapter.clock() + WAIT_TIMEOUT
      runtime.state.operationDeadline = runtime.state.deadline
      local progress = incrementalIndexer.snapshot(runtime.indexer).progress
      runtime.progress.label, runtime.progress.value = "Reindexing installed content", 0.1 + progress * 0.8
      services.publisher.publishProgress(false)
    end
    if not ok and runtime.active and runtime.active.kind == "reindex" then
      services.recovery.failActive(type(result) == "table" and result or adapter.errorValue(
        "registry_indexing_failed", "Incremental content indexing failed", {reason = result}
      ), false, "index")
    elseif completed and not (runtime.active and runtime.active.kind == "reindex") then
      publishState()
    end
    return true
  end

  function C.ensureIndex()
    if runtime.index.valid and runtime.index.stale ~= true then
      runtime.performance.indexCacheHits = runtime.performance.indexCacheHits + 1
      return true
    end
    local transitioned = operationState.transition(runtime.state, "indexing", false)
    if not transitioned then return false, adapter.errorValue("state_error", "Could not enter indexing state") end
    services.operation.setProgress("Indexing installed content", 0.08)
    if runtime.registry.state == "unavailable" or runtime.registry.state == "failed_confirmed" then
      registryReadiness.begin(runtime.registry, adapter.clock(), "operation_requires_index")
    end
    local scheduled, result = C.rebuildIndex()
    if scheduled then return false, adapter.errorValue("registry_indexing", "The content catalog is indexing incrementally", result) end
    return false, result
  end

  function C.startReindex()
    initialize()
    if runtime.state.busy or (runtime.stress and runtime.stress.active) then
      services.operation.setResult(false, "busy", "Wait for the current operation before reindexing content")
      publishState()
      return false
    end
    contentIndex.clearFailures(runtime.index)
    runtime.index.stale = true
    if runtime.indexer.active then
      incrementalIndexer.cancel(runtime.indexer, "manual_reindex_restart")
      runtime.indexer.last = runtime.indexer.active
      runtime.indexer.active = nil
    end
    registryReadiness.begin(runtime.registry, adapter.clock(), "manual_reindex")
    if runtime.state.state ~= "idle" then operationState.reset(runtime.state) end
    local okBegin, token = operationState.begin(runtime.state, "reindex", nil, WAIT_TIMEOUT)
    if not okBegin then return false end
    runtime.active = {token = token, kind = "reindex", phase = "index", startedAt = adapter.clock()}
    operationState.transition(runtime.state, "indexing", false)
    services.operation.setProgress("Reindexing installed content", 0.25)
    local ok, result = C.rebuildIndex()
    if not ok then services.recovery.failActive(result, false, "index"); return false end
    if result and result.scheduled then return true end
    services.operation.finishOperation(true, "reindexed", string.format("Indexed %d vehicles and %d configurations", result.models, result.configurations), result)
    return true
  end

  function C.retryQuarantinedConfigurations()
    if runtime.state.busy then return false end
    vehicleRecovery.retryQuarantined(runtime.recovery)
    contentIndex.clearTransientQuarantine(runtime.index)
    domainOperations.clearQuarantine(runtime.domainOperations, "chaos")
    domainOperations.clearQuarantine(runtime.domainOperations, "race")
    domainOperations.clearQuarantine(runtime.domainOperations, "garage")
    services.operation.setResult(true, "vehicle_quarantine_cleared", "Quarantined configurations are eligible for a manual retry")
    publishState()
    return true
  end

  function C.onModStateChanged(modData)
    runtime.index.stale = true
    if runtime.indexer.active then incrementalIndexer.cancel(runtime.indexer, "mod_state_changed") end
    registryReadiness.begin(runtime.registry, adapter.clock(), "mod_state_changed")
    contentIndex.clearFailures(runtime.index)
    diagnosticsModule.write(runtime.diagnostics, "I", "content_index_invalidated", {
      mod = type(modData) == "table" and modData.modname or nil,
    }, true)
    if runtime.stress and runtime.stress.active then services.stressTest.cancelDeveloperStressInternal("mod_state_changed") end
    if runtime.state.busy then
      services.operation.cancelOperation("content_changed", "Operation cancelled because enabled mod content changed")
    else
      publishState()
    end
  end

  return C
end

return M
