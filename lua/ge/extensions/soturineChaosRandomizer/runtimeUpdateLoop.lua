-- Per-frame work: clocks, deadlines, polls and the coordinators' ticks (onUpdate),
-- and the read-only formation preview (onPreRender).

local cooperativeScheduler = require("ge/extensions/soturineChaosRandomizer/runtime/cooperativeScheduler")
local diagnosticsModule = require("ge/extensions/soturineChaosRandomizer/diagnostics")
local domainOperations = require("ge/extensions/soturineChaosRandomizer/runtime/domainOperations")
local frameBudget = require("ge/extensions/soturineChaosRandomizer/frameBudget")
local operationState = require("ge/extensions/soturineChaosRandomizer/operationState")
local performanceMetrics = require("ge/extensions/soturineChaosRandomizer/performanceMetrics")
local previewRenderer = require("ge/extensions/soturineChaosRandomizer/racePreviewRenderer")
local progressWatchdog = require("ge/extensions/soturineChaosRandomizer/progressWatchdog")
local racePreview = require("ge/extensions/soturineChaosRandomizer/racePreview")
local raceScheduler = require("ge/extensions/soturineChaosRandomizer/raceScheduler")
local registryReadiness = require("ge/extensions/soturineChaosRandomizer/registryReadiness")
local spawnAdapter = require("ge/extensions/soturineChaosRandomizer/spawnApiAdapter")
local timeSource = require("ge/extensions/soturineChaosRandomizer/timeSource")
local uiPublisher = require("ge/extensions/soturineChaosRandomizer/uiPublisher")
local util = require("ge/extensions/soturineChaosRandomizer/util")

local M = {}

function M.create(ctx)
  local C = {}
  -- Other coordinators are looked up when called: they are created in turn.
  local services = ctx.services
  local runtime = ctx.runtime
  local adapter = ctx.adapter
  local publishState = ctx.publishState

  -- Resolves the GE render bindings from this extension's environment and
  -- re-probes them only when one of them changes. Each change is logged once.
  function C.previewBindings()
    local deps = runtime.previewBindings
    if not deps or deps.debugDrawer ~= debugDrawer or deps.ColorF ~= ColorF
      or deps.ColorI ~= ColorI or deps.vec3 ~= vec3
    then
      deps = {debugDrawer = debugDrawer, ColorF = ColorF, ColorI = ColorI, vec3 = vec3}
      deps.probe = previewRenderer.probe(deps)
      runtime.previewBindings = deps
      local probe = deps.probe
      diagnosticsModule.write(runtime.diagnostics, probe.available and "I" or "W", "race_preview_runtime_probe", {
        onPreRenderObserved = true, debugDrawer = probe.debugDrawer, ColorF = probe.ColorF,
        ColorI = probe.ColorI, vec3 = probe.vec3, drawSphere = probe.drawSphere,
        drawLine = probe.drawLine, drawTextAdvanced = probe.drawTextAdvanced,
        errorCode = probe.errorCode, missing = util.deepCopy(probe.missing),
      }, probe.available ~= true)
    end
    return deps
  end

  -- Live frame of the anchor a dynamic preview follows, plus the player frame for
  -- the player marker. Two cheap object/camera reads; no planning.
  function C.previewFrames(preview)
    local anchor = preview.anchor or {}
    local frames = runtime.previewFrames or {}
    runtime.previewFrames = frames
    frames.anchor, frames.player = nil, nil
    local playerId = anchor.mode == "player" and anchor.vehicleId or nil
    for _, marker in ipairs(preview.slots or {}) do
      if marker.slot == 0 then playerId = playerId or (runtime.lineup.current and runtime.lineup.current.playerVehicleId) end
    end
    if tonumber(playerId) then
      local ok, frame = spawnAdapter.objectCenterFrame(tonumber(playerId))
      if ok then frames.player = frame end
    end
    if anchor.mode == "player" then
      if not frames.player then return nil, "preview_anchor_player_missing" end
      frames.anchor = frames.player
    elseif anchor.mode == "camera" then
      local ok, frame = spawnAdapter.cameraFrame()
      if not ok then return nil, "preview_anchor_camera_missing" end
      frames.anchor = frame
    end
    return frames
  end

  -- Render hook: resolve anchor, draw, note transitions. It never plans, never
  -- publishes application state and never touches a vehicle.
  function C.onPreRender()
    local previewStarted = adapter.clock()
    runtime.lastPreRenderAt = runtime.time.realMonotonicTime
    local preview = runtime.racePreview
    local deps
    if preview and preview.enabled and preview.slots and #preview.slots > 0 then
      deps = C.previewBindings()
      local frames, anchorReason = C.previewFrames(preview)
      if not frames then
        if racePreview.recordAnchorUnavailable(preview, anchorReason) then
          runtime.previewStateDirty = true
        end
      else
        runtime.previewLiveAnchor = frames.anchor
        local worked, drawn, report = pcall(previewRenderer.draw,
          racePreview.placements(preview, frames), deps, deps.probe)
        if not worked then
          drawn, report = false, {requestedMarkerCount = #preview.slots, renderedMarkerCount = 0,
            errorCode = "preview_marker_draw_failed", errorMessage = tostring(drawn)}
        end
        if racePreview.recordRender(preview, drawn, report, runtime.time.realMonotonicTime) then
          runtime.previewStateDirty = true
        end
      end
    end
    if runtime.destination.point or #runtime.aiRoute.points > 0 then
      services.ai.draw(deps or C.previewBindings())
    end
    performanceMetrics.record(runtime.performanceTelemetry, "preview",
      math.max(0, (adapter.clock() - previewStarted) * 1000))
  end

  -- Throttled re-validation and deferred publish of the preview, from onUpdate.
  function C.updatePreview()
    local now = runtime.time.realMonotonicTime
    local preview = runtime.racePreview
    local placementActive = runtime.spawnDirector.run and runtime.spawnDirector.run.active
    if runtime.racePreviewRequest and not placementActive
      and now - (runtime.previewValidatedAt or -math.huge) >= 1
    then
      local distance, yaw = racePreview.drift(preview, runtime.previewLiveAnchor)
      local failedRetry = preview and preview.state == "PREVIEW_FAILED"
        and now - (runtime.previewValidatedAt or -math.huge) >= 3
      if runtime.previewReplanDue or preview == nil or failedRetry or distance > 8 or yaw > math.rad(20) then
        services.race.refreshFormationPreview()
        preview = runtime.racePreview
      end
    end
    if preview and preview.enabled and preview.state == "PREVIEW_DATA_READY" then
      preview.dataReadyAt = preview.dataReadyAt or now
      if now - preview.dataReadyAt > 2 and (runtime.lastPreRenderAt or -1) < preview.dataReadyAt
        and racePreview.recordMissingCallback(preview)
      then runtime.previewStateDirty = true end
    end
    if runtime.previewStateDirty then services.race.publishPreviewState() end
  end

  function C.onUpdate(dtReal, dtSim, dtRaw)
    if type(adapter.beginFrame) == "function" then adapter.beginFrame() end
    local updateStarted = adapter.clock()
    local pauseKnown, paused = false, nil
    if type(adapter.getPauseState) == "function" then
      local okPause, pauseValue = adapter.getPauseState()
      if okPause then pauseKnown, paused = true, pauseValue end
    end
    timeSource.sample(runtime.time, dtReal, dtSim, dtRaw, pauseKnown and paused or nil, adapter.clock())
    services.content.processIncrementalIndex()
    if not runtime.indexer.active and (runtime.index.valid ~= true or runtime.index.stale == true)
      and registryReadiness.due(runtime.registry, adapter.clock())
    then
      local previousRegistryState = runtime.registry.state
      local indexed = services.content.rebuildIndex()
      if indexed or runtime.registry.state ~= previousRegistryState then publishState() end
    end
    local fluidStarted = adapter.clock()
    local fluidWorkHandled = services.safety.processEngineFluidGuard()
    performanceMetrics.record(runtime.performanceTelemetry, "fluidGuard", math.max(0, (adapter.clock() - fluidStarted) * 1000))
    local activeAtFrameStart = runtime.active
    if activeAtFrameStart and activeAtFrameStart.progressWatchdog then
      progressWatchdog.observePause(
        activeAtFrameStart.progressWatchdog, runtime.time.paused, runtime.time.realMonotonicTime
      )
    end

    if runtime.state.busy and runtime.active then
      local active = runtime.active
      local waitPhase = active.wait and active.wait.phase
      local targetMayBeInTransit = waitPhase == "spawn" or waitPhase == "rollback"
        or waitPhase == "undo" or waitPhase == "dna_base_spawn"
        or (active.startedWithoutVehicle and active.operationCurrentTarget == nil)
      local okPlayer, playerVehicleId = adapter.getCurrentVehicleId()
      if not targetMayBeInTransit and (not okPlayer or playerVehicleId == nil) then
        active.playerVehicleMissingSince = active.playerVehicleMissingSince or runtime.time.realMonotonicTime
        active.readBackStatus = "target_identity_unstable"
        if runtime.time.realMonotonicTime - active.playerVehicleMissingSince >= 2 then
          services.recovery.failActive(adapter.errorValue("target_id_changed", "The player vehicle disappeared during the operation", {
            expectedVehicleId = active.operationCurrentTarget and active.operationCurrentTarget.vehicleId or active.vehicleId,
            currentVehicleId = playerVehicleId,
            wallElapsed = runtime.time.realMonotonicTime - active.playerVehicleMissingSince,
          }), true, runtime.state.phase or "lifecycle")
        end
      else
        active.playerVehicleMissingSince = nil
      end
    end

    if runtime.stress and runtime.stress.active
      and adapter.clock() - runtime.stress.startedAt >= runtime.stress.options.maxDuration
    then
      services.stressTest.cancelDeveloperStressInternal("duration_limit")
    end

    local targetTrackingStarted = adapter.clock()
    local phaseWorkHandled = fluidWorkHandled or services.events.processTargetTracking()
    performanceMetrics.record(
      runtime.performanceTelemetry, "targetTracking", math.max(0, (adapter.clock() - targetTrackingStarted) * 1000)
    )
    if not phaseWorkHandled then
      local paintStarted = adapter.clock()
      phaseWorkHandled = services.chaos.processPaintConfirmation()
      performanceMetrics.record(runtime.performanceTelemetry, "paintConfirmation", math.max(0, (adapter.clock() - paintStarted) * 1000))
    end
    if not phaseWorkHandled and runtime.state.busy and runtime.active
      and runtime.active.safetyRevalidateAt
      and runtime.time.realMonotonicTime >= runtime.active.safetyRevalidateAt
    then
      local safetyActive = runtime.active
      local continuation = safetyActive.safetyContinuation
      safetyActive.safetyRevalidateAt = nil
      safetyActive.safetyContinuation = nil
      phaseWorkHandled = services.safety.resumeSafetyContinuation(safetyActive, continuation)
    end
    if not phaseWorkHandled and runtime.state.busy and runtime.active and runtime.active.treeRescanAt
      and adapter.clock() >= runtime.active.treeRescanAt
    then
      local treeActive = runtime.active
      local contextOk, contextReason = operationState.validateTimer(
        runtime.state, treeActive.treeRescanContext or {},
        treeActive.operationCurrentTarget
      )
      treeActive.treeRescanAt = nil
      treeActive.treeRescanContext = nil
      if contextOk then
        local treeStarted = adapter.clock()
        services.operation.setLifecyclePhase(treeActive, "rescanning_tree", false, "tree_rescan_timer")
        services.chaos.processMutationPass(treeActive)
        performanceMetrics.record(runtime.performanceTelemetry, "treeRescan", math.max(0, (adapter.clock() - treeStarted) * 1000))
      else
        diagnosticsModule.write(runtime.diagnostics, "W", contextReason, {
          source = "tree_rescan_timer",
        }, true)
      end
      phaseWorkHandled = true
    end

    -- Housekeeping must run even while a lifecycle phase is waiting.
    local spawnDirectorStarted = adapter.clock()
    services.race.processSpawnDirector()
    performanceMetrics.record(
      runtime.performanceTelemetry, "spawnDirector", math.max(0, (adapter.clock() - spawnDirectorStarted) * 1000)
    )
    local aiDirectorStarted = adapter.clock()
    services.ai.update()
    performanceMetrics.record(
      runtime.performanceTelemetry, "aiDirector", math.max(0, (adapter.clock() - aiDirectorStarted) * 1000)
    )
    local orphanStarted = adapter.clock()
    local orphanResult = domainOperations.reap(
      runtime.domainOperations, spawnAdapter.deleteVehicle,
      {now = adapter.clock(), clock = adapter.clock, budgetMs = 0.25, maxItems = 2}
    )
    local orphanElapsed = math.max(0, (adapter.clock() - orphanStarted) * 1000)
    performanceMetrics.record(runtime.performanceTelemetry, "orphanReaper", orphanElapsed)
    if #orphanResult.removed > 0 or #orphanResult.failed > 0 then
      diagnosticsModule.write(runtime.diagnostics, #orphanResult.failed == 0 and "I" or "W", "orphan_reaper_batch", {
        removed = #orphanResult.removed, failed = #orphanResult.failed, pending = orphanResult.pending,
      }, #orphanResult.failed > 0)
    end

    local waitingForSimulation = runtime.state.phase == "waiting_for_simulation_resume"
    local watchdogState
    if runtime.active and runtime.active.progressWatchdog then
      local watchdogDomain = runtime.active.domainContext
      local temporaryCount = 0
      if watchdogDomain then
        for _, vehicleId in ipairs(watchdogDomain.ownedVehicleIds or {}) do
          local owner = domainOperations.ownership(runtime.domainOperations, vehicleId)
          if owner and owner.managed and owner.accepted ~= true and owner.removed ~= true then
            temporaryCount = temporaryCount + 1
          end
        end
      end
      progressWatchdog.observeMetrics(runtime.active.progressWatchdog, {
        ownedVehicleCount = watchdogDomain and #(watchdogDomain.ownedVehicleIds or {}) or 0,
        temporaryVehicleCount = temporaryCount,
        callbackCount = (runtime.state.staleCallbackCount or 0)
          + (runtime.active.targetTracker and #(runtime.active.targetTracker.events or {}) or 0),
        frameBudgetOverruns = runtime.frameBudgets.totalExceeded or 0,
      })
      local phaseCode = runtime.state.phase
      local waitingForEngineEvent = phaseCode == "issuing_spawn"
        or phaseCode == "tracking_target_identity"
        or phaseCode == "waiting_parts_reload"
        or phaseCode == "waiting_tuning_reload"
        or phaseCode == "rolling_back_operation"
      local engineActive = phaseCode == "stabilizing_tree" or phaseCode == "applying_parts"
        or phaseCode == "verifying_parts" or phaseCode == "applying_tuning"
        or phaseCode == "verifying_tuning" or phaseCode == "applying_paint"
        or phaseCode == "verifying_paint" or phaseCode == "final_validation"
      watchdogState = progressWatchdog.evaluate(runtime.active.progressWatchdog,
        runtime.time.realMonotonicTime, {
          waitingForSimulation = waitingForSimulation,
          waitingForEngineEvent = waitingForEngineEvent,
          engineActive = engineActive,
        })
      if watchdogState ~= runtime.active.lastWatchdogState then
        runtime.active.lastWatchdogState = watchdogState
        diagnosticsModule.write(runtime.diagnostics,
          watchdogState == "NO_PROGRESS" and "W" or "D", "operation_watchdog", {
            state = watchdogState,
            lifecyclePhase = runtime.state.phase,
            clocks = timeSource.snapshot(runtime.time),
            watchdog = progressWatchdog.snapshot(
              runtime.active.progressWatchdog, runtime.time.realMonotonicTime
            ),
          }, watchdogState == "NO_PROGRESS")
      end
      if runtime.active.progressWatchdog.pauseDependentProgressDetected
        and not runtime.active.pauseDependencyReported
      then
        runtime.active.pauseDependencyReported = true
        diagnosticsModule.write(runtime.diagnostics, "E", "pause_toggle_unblocked_operation", {
          lifecyclePhase = runtime.state.phase,
          clocks = timeSource.snapshot(runtime.time),
        }, true)
      end
      if watchdogState == "NO_PROGRESS" and runtime.state.busy and runtime.active
        and runtime.active.watchdogAbortStarted ~= true
      then
        runtime.active.watchdogAbortStarted = true
        progressWatchdog.setStatus(runtime.active.progressWatchdog, "aborting")
        services.recovery.failActive(adapter.errorValue("operation_watchdog_stalled",
          "The operation watchdog stopped a transaction that made no bounded progress", {
            watchdog = progressWatchdog.snapshot(
              runtime.active.progressWatchdog, runtime.time.realMonotonicTime
            ),
          }), true, runtime.state.phase or "lifecycle")
      end
    end

    if runtime.state.busy and operationState.isOperationExpired(
      runtime.state, runtime.time.realMonotonicTime
    ) then
      services.recovery.failActive(adapter.errorValue("operation_deadline_exceeded", "The operation exceeded its bounded wall-clock deadline", {
        lifecyclePhase = runtime.state.phase,
        clocks = timeSource.snapshot(runtime.time),
      }), true, runtime.state.phase or "lifecycle")
    elseif runtime.state.busy and not waitingForSimulation and operationState.isExpired(
      runtime.state, runtime.time.realMonotonicTime
    ) then
      local active = runtime.active
      local phase = active and active.wait and active.wait.phase or active and active.phase or "lifecycle"
      if phase == "rollback" then
        services.operation.finishOperation(false, "rollback_timeout", "Rollback vehicle reload timed out", {rollback = "timeout"})
      else
        services.recovery.failActive(adapter.errorValue(phase .. "_reload_timeout", "Operation timed out while " .. tostring(
          active and active.wait and active.wait.reason or phase
        )), true, phase)
      end
    end

    services.stressTest.startStressIteration()
    C.updatePreview()
    local raceStarted = adapter.clock()
    services.race.auditRaceScheduler()
    if runtime.lineup.pendingNext and runtime.lineup.current then
      local enqueued, enqueueReason = cooperativeScheduler.enqueue(
        runtime.cooperativeScheduler, "race_slot",
        "race_slot:" .. tostring(runtime.lineup.current.id) .. ":"
          .. tostring(runtime.lineup.current.nextIndex or 1),
        {lineupId = runtime.lineup.current.id}
      )
      local enqueueState = raceScheduler.noteEnqueue(
        runtime.lineup.current, enqueued, enqueueReason
      )
      if enqueueState.terminal then
        runtime.lineup.pendingNext = false
        runtime.lineup.current.active = false
        runtime.lineup.current.generationState = "lineup_failed"
        runtime.lineup.current.processingState = "lineup_processing_finished"
        runtime.lineup.current.schedulerState = "terminal"
        runtime.lineup.current.schedulerTerminalReason = enqueueState.reason
        services.operation.setResult(false, enqueueState.reason,
          "Race generation stopped because its scheduler queue remained unavailable")
        services.race.persistCurrentLineup()
        publishState()
      end
    end
    cooperativeScheduler.tick(
      runtime.cooperativeScheduler,
      function(kind, payload)
        if kind == "race_slot" and runtime.lineup.current
          and payload.lineupId == runtime.lineup.current.id
        then
          raceScheduler.noteDispatch(runtime.lineup.current)
          services.race.startNextLineupCompetitor()
        end
      end,
      {maxSteps = runtime.stabilityLimits.maxSpawnAttemptsPerFrame,
        budgetMs = 0.5, clock = adapter.clock}
    )
    performanceMetrics.record(runtime.performanceTelemetry, "raceGeneration", math.max(0, (adapter.clock() - raceStarted) * 1000))
    if runtime.pendingProgressPublish and uiPublisher.due(runtime.uiPublisher, adapter.clock(), false) then
      services.publisher.publishProgress(true)
    end
    local updateElapsedMs = math.max(0, (adapter.clock() - updateStarted) * 1000)
    if runtime.active then
      runtime.active.maxSingleStep = math.max(runtime.active.maxSingleStep or 0, updateElapsedMs)
    elseif activeAtFrameStart then
      activeAtFrameStart.maxSingleStep = math.max(activeAtFrameStart.maxSingleStep or 0, updateElapsedMs)
    end
    performanceMetrics.record(runtime.performanceTelemetry, "onUpdate", updateElapsedMs)
    local mode = runtime.lineup.current and runtime.lineup.current.active and "race"
      or runtime.state.busy and "busy" or "idle"
    local budget = frameBudget.budgetFor(runtime.frameBudgets, mode)
    services.publisher.recordBudget("onUpdate:" .. mode, updateElapsedMs, budget)
  end

  return C
end

return M
