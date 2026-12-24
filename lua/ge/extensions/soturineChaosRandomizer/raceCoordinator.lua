-- The Race domain: lineup generation, persistence, formation preview, physical
-- placement and the managed vehicles that belong to the event.

local configVerification = require("ge/extensions/soturineChaosRandomizer/configVerification")
local contentIndex = require("ge/extensions/soturineChaosRandomizer/contentIndex")
local diagnosticsModule = require("ge/extensions/soturineChaosRandomizer/diagnostics")
local domainOperations = require("ge/extensions/soturineChaosRandomizer/runtime/domainOperations")
local lineupPersistence = require("ge/extensions/soturineChaosRandomizer/lineupPersistence")
local lineupSchema = require("ge/extensions/soturineChaosRandomizer/lineupSchema")
local managedRegistry = require("ge/extensions/soturineChaosRandomizer/managedVehicleRegistry")
local performanceMetrics = require("ge/extensions/soturineChaosRandomizer/performanceMetrics")
local raceAttemptCoordinator = require("ge/extensions/soturineChaosRandomizer/raceAttemptCoordinator")
local raceFormationFrame = require("ge/extensions/soturineChaosRandomizer/raceFormationFrame")
local raceManager = require("ge/extensions/soturineChaosRandomizer/raceManager")
local racePlacement = require("ge/extensions/soturineChaosRandomizer/racePlacement")
local racePreview = require("ge/extensions/soturineChaosRandomizer/racePreview")
local raceScheduler = require("ge/extensions/soturineChaosRandomizer/raceScheduler")
local settingsModule = require("ge/extensions/soturineChaosRandomizer/settings")
local spawnAdapter = require("ge/extensions/soturineChaosRandomizer/spawnApiAdapter")
local spawnDirector = require("ge/extensions/soturineChaosRandomizer/spawnDirector")
local util = require("ge/extensions/soturineChaosRandomizer/util")
local vehicleDNAStorage = require("ge/extensions/soturineChaosRandomizer/vehicleDNAStorage")

local M = {}

function M.create(ctx)
  local C = {}
  local runtime = ctx.runtime
  local adapter = ctx.adapter
  local initialize = ctx.initialize
  local rebuildIndex = ctx.rebuildIndex
  local setResult = ctx.setResult
  local publishState = ctx.publishState
  local publishRace = ctx.publishRace
  local cancelCurrentOperation = ctx.cancelCurrentOperation
  local runActionInternal = ctx.runActionInternal
  local localImportCompatibility = ctx.localImportCompatibility
  local waitTimeout = ctx.waitTimeout

  -- The AI coordinator needs respawnManagedVehicle first, so it arrives later.
  local ai
  function C.connectAI(coordinator) ai = coordinator end

  function C.clearManagedRaceVehicles(reason, lineup)
    lineup = lineup or runtime.lineup.current
    local result = {removed = {}, failed = {}, blocked = {}, skipped = {}}
    if not lineup then return result end
    local expectedHandles = {}
    local playerVehicleId = tonumber(lineup.playerVehicleId or lineup.playerParticipantVehicleId)
    for _, competitor in ipairs(lineup.competitors or {}) do
      local handle = competitor.managedHandle
      if handle then expectedHandles[handle] = true end
      local classification, entryOrReason = raceManager.cleanupClassification(
        lineup, competitor, runtime.managedVehicles,
        spawnAdapter.objectExists
      )
      if classification == "KNOWN_REMOVED" then
        result.skipped[#result.skipped + 1] = {
          slotId = competitor.slotId or tostring(competitor.index),
          reason = "already_removed",
        }
      elseif classification == "UNRELATED" then
        result.skipped[#result.skipped + 1] = {
          slotId = competitor.slotId or tostring(competitor.index),
          reason = entryOrReason,
        }
      elseif classification == "UNKNOWN_BINDING" then
        result.blocked[#result.blocked + 1] = {
          slotId = competitor.slotId or tostring(competitor.index),
          vehicleId = competitor.currentVehicleId,
          reason = type(entryOrReason) == "string" and entryOrReason or "race_cleanup_binding_missing",
        }
      else
        local entry = entryOrReason
        local authorized, ownerOrReason = false, nil
        if entry and tonumber(entry.vehicleId) ~= playerVehicleId then
          authorized, ownerOrReason = domainOperations.authorizeCleanup(
            runtime.domainOperations, entry.vehicleId, {
              operationId = competitor.operationId, generation = competitor.generation,
              slot = competitor.index,
            }
          )
        elseif entry then ownerOrReason = "race_cleanup_player_protected" end
        if not authorized then
          result.blocked[#result.blocked + 1] = {
            handle = handle, slotId = competitor.slotId or tostring(competitor.index),
            vehicleId = competitor.currentVehicleId,
            reason = type(ownerOrReason) == "string" and ownerOrReason or "race_cleanup_ownership_unproven",
          }
        else
          ai.release(entry.vehicleId)
          local deleted, deleteReason = spawnAdapter.deleteVehicle(entry.vehicleId)
          if deleted or deleteReason == "vehicle_missing" then
            result.removed[#result.removed + 1] = entry.vehicleId
            domainOperations.recordRemoval(
              runtime.domainOperations, entry.vehicleId, reason or "race_generation_replaced"
            )
            managedRegistry.remove(runtime.managedVehicles, entry.handle)
            raceManager.markRemoved(competitor, {
              lineupId = lineup.id, managedHandle = entry.handle,
              vehicleId = entry.vehicleId, operationId = competitor.operationId,
              generation = competitor.generation,
              reason = reason or "race_generation_replaced",
            })
          else
            result.failed[#result.failed + 1] = {
              handle = handle, slotId = competitor.slotId or tostring(competitor.index),
              vehicleId = entry.vehicleId, reason = deleteReason,
            }
          end
        end
      end
    end
    for _, entry in ipairs(managedRegistry.list(runtime.managedVehicles)) do
      if not expectedHandles[entry.handle] then
        result.skipped[#result.skipped + 1] = {
          handle = entry.handle, vehicleId = entry.vehicleId, reason = "not_owned_by_target_lineup",
        }
      end
    end
    return result
  end

  function C.cancelRaceGeneration(reason)
    local lineup = runtime.lineup.current
    if not lineup then return false end
    reason = reason or "Race generation cancelled by user"
    runtime.lineup.pendingNext = false
    raceManager.cancel(lineup, reason)
    lineup.removeAcceptedOnCancel = lineup.settings and lineup.settings.retainAcceptedOnCancel == false
    if runtime.active and runtime.active.domain == "race" then
      cancelCurrentOperation()
    else
      local domainContext = domainOperations.active(runtime.domainOperations, "race")
      if domainContext and domainContext.terminalState == nil then
        domainOperations.terminal(
          runtime.domainOperations, domainContext, "cancelled",
          {rollbackReason = reason, endedAt = runtime.time.realMonotonicTime}
        )
        domainOperations.reap(
          runtime.domainOperations, spawnAdapter.deleteVehicle,
          {domain = "race", operationId = domainContext.operationId}
        )
      end
      if lineup.removeAcceptedOnCancel then
        C.clearManagedRaceVehicles("race_cancel_policy_cleanup")
        lineup.removeAcceptedOnCancel = false
      end
    end
    C.persistCurrentLineup()
    setResult(true, "race_generation_cancelled", reason)
    publishState()
    return true
  end

  function C.persistCurrentLineup()
    local current = runtime.lineup.current
    if not current then return false, "lineup_missing" end
    local valid, reason = lineupSchema.validate(current, {allowOne = true})
    if not valid then
      local failure = lineupPersistence.recordFailure(
        current, reason, "schema", runtime.time.realMonotonicTime
      )
      return false, failure.code
    end
    local added, stored, candidateLibrary = lineupPersistence.checkpoint(
      runtime.lineup.library, current
    )
    if not added then
      local failure = lineupPersistence.recordFailure(
        current, stored, "serialization", runtime.time.realMonotonicTime
      )
      return false, failure.code
    end
    if runtime.capabilities.lineupWrite and type(adapter.saveLineupLibrary) == "function" then
      local ok, writeError = adapter.saveLineupLibrary(candidateLibrary)
      if not ok then
        local failure = lineupPersistence.recordFailure(
          current, writeError, "write", runtime.time.realMonotonicTime
        )
        if not util.arrayContains(current.warnings, "Race progress is active but its latest checkpoint is not saved.") then
          current.warnings[#current.warnings + 1] =
            "Race progress is active but its latest checkpoint is not saved."
        end
        return false, failure.code
      end
    end
    runtime.lineup.library = candidateLibrary
    lineupPersistence.recordSuccess(current, runtime.time.realMonotonicTime)
    return true
  end

  function C.retryLineupPersistence()
    initialize()
    if runtime.state.busy then
      setResult(false, "operation_busy", "Finish the active vehicle operation before retrying storage")
      publishState()
      return false
    end
    if not runtime.lineup.current then
      setResult(false, "lineup_missing", "There is no Race lineup to save")
      publishState()
      return false
    end
    local saved, reason = C.persistCurrentLineup()
    local persistence = util.deepCopy(runtime.lineup.current.persistence)
    setResult(saved, saved and "lineup_storage_recovered" or reason,
      saved and "The Race lineup checkpoint is saved" or "The Race lineup checkpoint is still not saved", {
        persistence = persistence, recoverable = not saved and persistence.recoverable == true,
        retryAction = not saved and persistence.retryAction or nil,
      })
    publishState()
    return saved
  end

  function C.generationPreviewContext(options, lineup, playerOk, playerVehicleId)
    options = type(options) == "table" and options or {}
    local frameOk, frame = spawnAdapter.cameraFrame()
    if not frameOk then return nil, "lineup_staging_frame_unavailable" end
    local origin = options.previewOrigin or "automatic"
    local playerPositionOk, playerPosition = false, nil
    local playerForwardOk, playerForward = false, nil
    if playerOk and type(playerVehicleId) == "number" then
      playerPositionOk, playerPosition = spawnAdapter.objectCenter(playerVehicleId)
      playerForwardOk, playerForward = spawnAdapter.playerForward()
    end
    if origin == "automatic" and playerPositionOk and playerForwardOk then
      frame.position = util.deepCopy(playerPosition)
      frame.forward = {
        x = tonumber(playerForward.x) or 0,
        y = tonumber(playerForward.y) or 1,
        z = 0,
      }
      frame.right = {x = frame.forward.y, y = -frame.forward.x, z = 0}
    elseif origin == "player_front" or origin == "player_behind" then
      if not playerPositionOk or not playerForwardOk then return nil, "preview_player_origin_unavailable" end
      local direction = origin == "player_behind" and -1 or 1
      frame.position = util.deepCopy(playerPosition)
      frame.forward = {
        x = (tonumber(playerForward.x) or 0) * direction,
        y = (tonumber(playerForward.y) or 1) * direction,
        z = 0,
      }
      frame.right = {x = frame.forward.y, y = -frame.forward.x, z = 0}
    elseif origin == "custom" then
      local custom = options.customPoint
      if type(custom) ~= "table" then
        custom = {x = options.customPointX, y = options.customPointY, z = options.customPointZ}
      end
      if not util.isFinite(tonumber(custom.x)) or not util.isFinite(tonumber(custom.y))
        or not util.isFinite(tonumber(custom.z))
      then return nil, "preview_custom_origin_invalid" end
      frame.position = {x = tonumber(custom.x), y = tonumber(custom.y), z = tonumber(custom.z)}
    end
    if playerForwardOk then frame.playerForward = util.deepCopy(playerForward) end
    if options.headingMode == "road" then
      local roadOk, roadForward = spawnAdapter.roadForward(frame.position)
      if roadOk then frame.roadForward = roadForward end
    end
    local occupied = C.occupiedManagedPositions() or {}
    if playerPositionOk then
      local dimensions = spawnAdapter.vehicleDimensions(playerVehicleId, 0)
      local playerRadius = type(dimensions) == "table"
        and math.max(tonumber(dimensions.width) or 2, tonumber(dimensions.length) or 4.8) * 0.5
        or 2.4
      occupied[#occupied + 1] = {
        x = playerPosition.x, y = playerPosition.y, z = playerPosition.z,
        radius = playerRadius + 1.5, vehicleId = playerVehicleId, protectedPlayer = true,
      }
    end
    local planningStarted = adapter.clock()
    local plan, planReason, planning = spawnDirector.plan(frame, {
      -- Generation uses a dedicated, forward staging grid. The requested final
      -- formation remains a later positioning concern and never falls back to a
      -- generic spawn beside or behind the camera.
      mode = "Staggered Grid",
      count = #lineup.competitors,
      spacingMode = lineup.settings.spacingMode,
      longitudinalSpacing = lineup.settings.longitudinalSpacing,
      lateralSpacing = lineup.settings.lateralSpacing,
      safetyMargin = lineup.settings.safetyMargin,
      columns = math.max(1, math.ceil(math.sqrt(#lineup.competitors))),
      headingMode = options.headingMode or "camera",
      destination = ai.confirmedDestination(),
      minimumObjectDistance = 3,
      interval = 0.25,
    }, spawnAdapter.raycastGround, occupied)
    planning = util.deepCopy(planning or plan and plan.planning or {})
    planning.durationMs = math.max(0, (adapter.clock() - planningStarted) * 1000)
    performanceMetrics.record(
      runtime.performanceTelemetry, "racePlacementPlanning", planning.durationMs
    )
    if not plan then return nil, planReason, planning end
    plan.planning = planning
    local playerPlacement
    if lineup.playerParticipates and playerPositionOk then
      local playerDimensions = spawnAdapter.vehicleDimensions(playerVehicleId, 0)
      if type(playerDimensions) == "table" then playerDimensions.source = "actual_vehicle_bounds" end
      playerPlacement = {
        position = playerPosition,
        forward = playerForwardOk and playerForward or frame.forward,
        normal = {x = 0, y = 0, z = 1},
        dimensions = playerDimensions,
        name = contentIndex.vehicleName(runtime.index, spawnAdapter.objectModelKey(playerVehicleId)),
      }
    end
    return {plan = plan, frame = frame, playerPlacement = playerPlacement,
      planning = util.deepCopy(planning)}
  end

  function C.createChaosLineup(options)
    initialize()
    if runtime.state.busy then
      setResult(false, "lineup_busy", "A lineup or vehicle operation is already running"); publishState(); return false
    end
    if runtime.capabilities.managedMultiVehicle ~= true
      or runtime.capabilities.backgroundVehicleWrite ~= true
    then
      setResult(false, "race_background_target_unsupported",
        "Race generation requires ID-bound non-player vehicle writes in this BeamNG build")
      publishState()
      return false
    end
    options = type(options) == "table" and util.deepCopy(options) or {}
    if not runtime.index.valid or runtime.index.stale == true then
      local scheduled, indexResult = rebuildIndex()
      setResult(false, scheduled and "race_pool_indexing" or "race_pool_index_unavailable",
        scheduled and "The installed vehicle catalog is being indexed; retry Race generation when it is ready"
          or "The Race candidate pool could not be inspected", {
          cause = scheduled and "CANDIDATE_POOL_PENDING" or "CANDIDATE_RESOLUTION_FAILED",
          index = util.deepCopy(indexResult), recoverable = scheduled == true,
          retryAction = scheduled and "createChaosLineup" or nil,
        })
      publishState()
      return false
    end
    local requestedPreset = raceManager.PRESETS[options.preset]
      and options.preset or "Balanced"
    local resolvedPoolOptions = raceManager.presetOptions(requestedPreset, options)
    local poolSettings = util.deepCopy(runtime.settings)
    poolSettings.contentFilter = resolvedPoolOptions.contentFilter or poolSettings.contentFilter
    poolSettings.includeAutomation = resolvedPoolOptions.allowAutomationVehicles == true
    poolSettings.includeTrailers = resolvedPoolOptions.allowTrailers == true
    poolSettings.includeProps = resolvedPoolOptions.allowProps == true
    local pool = raceManager.poolSummary(
      contentIndex.eligibleModels(runtime.index, poolSettings), resolvedPoolOptions, {}
    )
    if not pool.available then
      local zeroCode = requestedPreset == "Mods Showcase"
        and "race_zero_pool_mods_showcase" or "race_zero_pool"
      setResult(false, zeroCode,
        requestedPreset == "Mods Showcase"
          and "No eligible mod vehicles are installed for Mods Showcase"
          or "No eligible vehicles match the selected Race preset and filters", {
          cause = "ZERO_POOL", preset = requestedPreset, pool = pool,
          alternatives = {"Balanced", "Custom", "Maximum Chaos"},
          recoverable = true, retryAction = "createChaosLineup",
        })
      publishState()
      return false
    end
    local attempt = raceAttemptCoordinator.begin(runtime.raceAttempts,
      "lineup_generation", {now = runtime.time.realMonotonicTime, deadlineSeconds = 15, desired = options})
    local function finishAttempt(status, errorCode, recoverable)
      raceAttemptCoordinator.finish(runtime.raceAttempts, attempt, status, {
        now = runtime.time.realMonotonicTime, errorCode = errorCode, recoverable = recoverable,
        retryAction = "createChaosLineup",
      })
    end
    local lineup, reason = raceManager.create(options)
    if not lineup then
      finishAttempt("failed", reason, false)
      setResult(false, reason, "Race grid options are invalid", {
        operationId = attempt.operationId, generation = attempt.generation,
      }); publishState(); return false
    end
    local playerOk, playerVehicleId = adapter.getCurrentVehicleId()
    if lineup.playerParticipates and (not playerOk or type(playerVehicleId) ~= "number") then
      finishAttempt("failed", "lineup_player_vehicle_required", true)
      setResult(false, "lineup_player_vehicle_required",
        "Player participates requires an active player vehicle. Choose Spectator / camera only to generate without one.")
      publishState()
      return false
    end
    lineup.generationState = "lineup_processing"
    raceAttemptCoordinator.setPhase(runtime.raceAttempts, attempt, "planning_staging")
    local previewContext, stagingReason, stagingPlanning = C.generationPreviewContext(
      options, lineup, playerOk, playerVehicleId
    )
    if not previewContext then
      lineup.generationState = "lineup_failed"
      lineup.processingState = "lineup_processing_finished"
      finishAttempt("failed", "lineup_staging_unsafe", true)
      setResult(false, "lineup_staging_unsafe", "Race cars were not generated because safe staging failed", {
        reason = stagingReason, operationId = attempt.operationId, generation = attempt.generation,
        recoverable = true, retryAction = "createChaosLineup",
        planning = util.deepCopy(stagingPlanning),
      })
      publishState()
      return false
    end
    raceAttemptCoordinator.setPhase(runtime.raceAttempts, attempt, "replacing_previous_lineup")
    local previousLineup = runtime.lineup.current
    local cleanup = C.clearManagedRaceVehicles("new_race_generation", previousLineup)
    if #cleanup.failed > 0 or #cleanup.blocked > 0 then
      finishAttempt("failed", "race_cleanup_failed", true)
      setResult(false, "race_cleanup_failed", "Previous managed Race vehicles could not be cleaned safely", {
        removed = cleanup.removed, failed = cleanup.failed, blocked = cleanup.blocked,
        skipped = cleanup.skipped,
        operationId = attempt.operationId, generation = attempt.generation,
        recoverable = true, retryAction = "createChaosLineup",
      })
      publishState()
      return false
    end
    if previousLineup and previousLineup.active then
      raceManager.cancel(previousLineup, "Superseded by a new Race generation")
      runtime.lineup.pendingNext = false
    end
    lineup.playerVehicleId = playerOk and playerVehicleId or nil
    lineup.playerParticipantVehicleId = lineup.playerParticipates and playerVehicleId or nil
    lineup.preservedExternalVehicleId = playerOk and playerVehicleId or nil
    local staging = previewContext.plan
    lineup.stagingPlan = util.deepCopy(staging.placements)
    lineup.stagingPreview = {
      status = "validated",
      requestedMode = staging.options.requestedMode,
      effectiveMode = staging.options.mode,
      formation = lineup.settings.formation,
      fallbackReason = staging.options.fallbackReason,
      count = #staging.placements,
      resolvedLateralSpacing = staging.options.resolvedLateralSpacing,
      resolvedLongitudinalSpacing = staging.options.resolvedLongitudinalSpacing,
      planning = util.deepCopy(staging.planning),
    }
    for index, competitor in ipairs(lineup.competitors) do
      competitor.stagingPlacement = util.deepCopy(staging.placements[index])
    end
    runtime.lineup.current = lineup
    lineup.setupAttempt = {operationId = attempt.operationId, generation = attempt.generation}
    lineup.generationState = "lineup_processing"
    lineup.schedulerState = "scheduled"
    lineup.schedulerLastProgressAt = runtime.time.realMonotonicTime
    runtime.lineup.pendingNext = true
    local persisted, persistReason = C.persistCurrentLineup()
    finishAttempt("succeeded")
    setResult(true, persisted and "lineup_started" or "lineup_started_with_storage_warning",
      persisted and "Race grid generation started" or "The Race grid was created but its initial checkpoint could not be saved",
      {episodeSeed = lineup.episodeSeed, count = #lineup.competitors,
        seedIntent = lineup.seedIntent, repeatedFromLineupId = lineup.repeatedFromLineupId,
        totalVehicles = lineup.totalVehicles, aiOpponents = lineup.aiOpponentCount,
        playerParticipates = lineup.playerParticipates, cleanup = cleanup,
        stagingPreview = util.deepCopy(lineup.stagingPreview),
        planning = util.deepCopy(staging.planning), storageReason = persistReason})
    publishState()
    return true
  end

  function C.startNextLineupCompetitor()
    if runtime.state.busy or not runtime.lineup.pendingNext or not runtime.lineup.current then return false end
    runtime.lineup.pendingNext = false
    local competitor = raceManager.nextCompetitor(runtime.lineup.current)
    if not competitor then
      local summary = raceManager.summary(runtime.lineup.current)
      local saved, reason = C.persistCurrentLineup()
      local outcome = runtime.lineup.current.generationState
      local accepted = outcome == "lineup_ready" or outcome == "lineup_partial"
      setResult(accepted, saved and outcome or accepted and "lineup_ready_with_storage_warning"
          or "lineup_finished_with_storage_warning",
        saved and (outcome == "lineup_ready" and "Race grid ready"
          or outcome == "lineup_partial" and "Race grid generation completed partially"
          or "Race grid generation finished without a usable opponent")
          or accepted and "Race grid is ready, but its latest checkpoint is not saved"
          or "Race grid finished without a usable opponent and storage verification failed", {
        summary = summary, processingState = "lineup_processing_finished", reason = reason,
        persistenceWarning = not saved and reason or nil,
      })
      publishState()
      return false
    end
    local checkpointed, checkpointReason = C.persistCurrentLineup()
    if not checkpointed then
      competitor.warning = "Generation continues; this checkpoint is not saved yet"
      diagnosticsModule.write(runtime.diagnostics, "W", "lineup_checkpoint_deferred", {
        index = competitor.index, reason = checkpointReason,
      }, true)
    end
    local previousSettings = util.deepCopy(runtime.settings)
    local settings = util.deepCopy(runtime.settings)
    local attemptNumber = (competitor.attemptCount or 0) + 1
    settings.manualSeed = raceManager.domainSeed(
      runtime.lineup.current, competitor, "operation", attemptNumber
    ) or competitor.seed
    settings.seedMode = "fixed"
    settings.allowPartialResult = runtime.lineup.current.acceptPartial == true
    for key, value in pairs(runtime.lineup.current.settings.actionSettings or {}) do
      if value ~= nil then settings[key] = value end
    end
    if competitor.forceOfficialFallback then settings.contentFilter = "official" end
    runtime.settings = settingsModule.validate(settings)
    local rules = runtime.lineup.current.varietyRules or {}
    local acceptedCompetitors, excludedModels, excludedConfigurations =
      raceManager.diversityReferences(runtime.lineup.current, competitor)
    for index, identity in ipairs(excludedConfigurations) do
      local modelKey, configuration = identity:match("^([^/]+)/(.+)$")
      if modelKey then
        excludedConfigurations[index] = modelKey .. "/"
          .. tostring(configVerification.stableKey(configuration) or configuration)
      end
    end
    local started = runActionInternal("fullRandom", {
      domain = "race",
      expectedSlot = competitor.index,
      expectedLogicalTarget = {competitorId = competitor.id, requestedIndex = competitor.index},
      lineupExcludedModels = excludedModels,
      lineupExcludedConfigurations = excludedConfigurations,
      lineupRules = rules,
      lineupAcceptedCompetitors = acceptedCompetitors,
      lineupRejectedCandidates = util.deepCopy(competitor.rejectedCandidates or {}),
      safeOfficial = competitor.forceOfficialFallback == true,
      startWithoutVehicle = true,
      lineupIndex = competitor.index,
      lineupSeed = runtime.lineup.current.episodeSeed,
      lineupAttempt = attemptNumber,
      lineupTargetGeneration = competitor.targetGeneration,
      lineupPreviousSettings = previousSettings,
      lineupPlayerVehicleId = runtime.lineup.current.playerVehicleId,
      lineupOwnedTarget = true,
      backgroundTarget = true,
      lineupStagingPlacement = util.deepCopy(competitor.stagingPlacement),
      racePermissiveDrivability = runtime.lineup.current.acceptPotentiallyUndrivable == true,
      operationTimeout = runtime.lineup.current.settings.maxWallClockSecondsPerCompetitor or 180,
    })
    if started and runtime.active then
      runtime.active.captureOperation = "fullRandom"
      competitor.operationId = runtime.active.operationId
      competitor.generation = runtime.active.operationGeneration
      competitor.logicalCandidate = {
        targetGeneration = runtime.active.targetGeneration,
        stagingPlacement = util.deepCopy(competitor.stagingPlacement),
      }
      competitor.startedAtMonotonic = runtime.time.realMonotonicTime
      competitor.deadlineAtMonotonic = runtime.time.realMonotonicTime
        + (runtime.lineup.current.settings.maxWallClockSecondsPerCompetitor or 180)
      competitor.spawnState = "spawning_independent_vehicle"
      runtime.lineup.current.schedulerState = "operation_active"
      runtime.lineup.current.schedulerLastProgressAt = runtime.time.realMonotonicTime
      competitor.randomizationState = "running"
      competitor.forceOfficialFallback = nil
      raceManager.setPhase(
        runtime.lineup.current, competitor.index,
        runtime.state.phase == "selecting" and "selecting_vehicle" or "binding_vehicle",
        runtime.progress.phaseProgress
      )
    else
      runtime.settings = settingsModule.validate(previousSettings)
      raceManager.record(
        runtime.lineup.current, competitor.index, runtime.lastResult, nil, competitor.targetGeneration
      )
      C.settleLineupSlot(runtime.lineup.current, competitor.index, false)
      runtime.lineup.pendingNext = runtime.lineup.current.active == true
    end
    publishState()
    return started
  end

  -- Applies the bounded recovery policy after a slot ends. A slot that is not
  -- accepted is retried or moved to the official fallback automatically; only a
  -- terminally failed slot counts toward the consecutive-failure stop, so one bad
  -- slot never prevents later slots from running.
  function C.settleLineupSlot(lineup, index, accepted)
    if accepted then lineup.consecutiveFailures = 0; return "accepted" end
    local action = raceManager.planRecovery(lineup, index)
    if action then
      local competitor = lineup.competitors[index]
      local originalFailure = competitor.failureCode
      raceManager.resolveFailure(lineup, index, action, {automatic = true})
      diagnosticsModule.write(runtime.diagnostics, "I", "race_slot_recovery", {
        lineupId = lineup.id, slot = index, action = action, originalFailure = originalFailure,
        attempt = competitor.attemptCount,
      })
      return action
    end
    lineup.consecutiveFailures = (lineup.consecutiveFailures or 0) + 1
    if lineup.active and lineup.consecutiveFailures >= (lineup.maxConsecutiveFailures or 4) then
      lineup.active = false
      lineup.generationState = raceManager.summary(lineup).ready > 0
        and "lineup_partial" or "lineup_failed"
      lineup.processingState = "lineup_processing_finished"
      lineup.warnings[#lineup.warnings + 1] = "Generation stopped at the consecutive failure limit"
    end
    return "terminal"
  end

  function C.auditRaceScheduler()
    local lineup = runtime.lineup.current
    if not lineup then return false end
    local persistence = lineup.persistence
    if persistence and persistence.status == "warning"
      and tonumber(persistence.nextRetryAt)
      and runtime.time.realMonotonicTime >= persistence.nextRetryAt
      and not runtime.state.busy
    then
      C.persistCurrentLineup()
    end
    local audit = raceScheduler.audit(lineup, {
      busy = runtime.state.busy, activeOperation = runtime.active ~= nil,
      pendingNext = runtime.lineup.pendingNext,
    })
    lineup.schedulerState = audit.state
    if audit.terminal then
      runtime.lineup.pendingNext = false
      lineup.active = false
      lineup.generationState = "lineup_failed"
      lineup.processingState = "lineup_processing_finished"
      lineup.schedulerTerminalReason = audit.reason
      setResult(false, audit.reason, "Race generation stopped because scheduler progress could not be guaranteed", {
        scheduler = util.deepCopy(lineup.scheduler),
      })
      C.persistCurrentLineup()
      publishState()
      return false
    end
    if audit.schedule ~= true then return false end
    runtime.lineup.pendingNext = true
    lineup.schedulerLastProgressAt = runtime.time.realMonotonicTime
    if audit.healed then
      diagnosticsModule.write(runtime.diagnostics, "W", "lineup_scheduler_self_healed", {
        lineupId = lineup.id, slot = audit.slot,
        previousStatus = audit.previousStatus,
      }, true)
    end
    return true
  end

  function C.resolveLineupFailure(index, action)
    local lineup = runtime.lineup.current
    index = math.floor(tonumber(index) or -1)
    local ok, reason = raceManager.resolveFailure(lineup, index, action)
    if not ok then
      setResult(false, reason, "Lineup failure action was rejected")
      publishState()
      return false
    end
    runtime.lineup.pendingNext = lineup.active == true
    if action == "stop" and lineup.settings and lineup.settings.retainAcceptedOnCancel == false then
      C.clearManagedRaceVehicles("race_stop_policy_cleanup")
    end
    C.persistCurrentLineup()
    setResult(true, "lineup_failure_action_applied", "Lineup failure action applied", {index = index, action = action})
    publishState()
    return true
  end

  function C.renameLineupCompetitor(index, name)
    local lineup = runtime.lineup.current
    index = math.floor(tonumber(index) or -1)
    if not lineup or not lineup.competitors[index] or type(name) ~= "string" then return false end
    name = name:gsub("[%z\1-\31]", " "):gsub("^%s+", ""):gsub("%s+$", ""):sub(1, 80)
    if name == "" then return false end
    lineup.competitors[index].name = name
    lineup.updatedAt = os.time()
    local persisted, reason = C.persistCurrentLineup()
    if not persisted then
      setResult(false, "lineup_storage_failed", "The name changed in memory but could not be checkpointed", {reason = reason})
      publishState()
      return false
    end
    setResult(true, "lineup_competitor_renamed", "Competitor renamed without changing Vehicle DNA", {index = index})
    publishState()
    return true
  end

  function C.exportChaosLineup()
    if not runtime.lineup.current then return false end
    local copy = util.deepCopy(runtime.lineup.current)
    copy.active, copy.nextIndex, copy.acceptPartial, copy.acceptMetadataUncertain, copy.acceptPotentiallyUndrivable = nil, nil, nil, nil, nil
    for _, competitor in ipairs(copy.competitors or {}) do competitor.spawnConfig = nil end
    local valid, reason = lineupSchema.validate(copy, {allowOne = true})
    if not valid then setResult(false, reason, "Lineup export validation failed"); publishState(); return false end
    local ok, result = adapter.exportLineup(copy)
    setResult(ok, ok and "lineup_exported" or result.code, ok and "Lineup exported as .lineup.json" or result.message, ok and result or nil)
    publishState()
    return ok
  end

  function C.importChaosLineup()
    local ok, value = adapter.importLineup()
    if not ok then setResult(false, value.code, value.message); publishState(); return false end
    local lineup, reason = lineupSchema.sanitizedImport(value)
    if not lineup then setResult(false, reason, "Lineup import validation failed"); publishState(); return false end
    local compatibilityFailures = 0
    for _, competitor in ipairs(lineup.competitors or {}) do
      if competitor.dna then
        local report, reportError = localImportCompatibility(competitor.dna)
        if report then
          competitor.compatibility = {
            status = report.status,
            registryStatus = report.registryStatus,
            deviations = util.deepCopy(report.deviations or {}),
            recomputedLocally = true,
          }
        else
          compatibilityFailures = compatibilityFailures + 1
          competitor.compatibility = {
            status = "unavailable", reason = reportError and (reportError.code or reportError.message) or tostring(reportError),
            recomputedLocally = false,
          }
        end
      else
        competitor.compatibility = {status = "dna_missing", recomputedLocally = true}
      end
    end
    runtime.lineup.current = lineup
    runtime.lineup.current.active = false
    runtime.lineup.current.nextIndex = #lineup.competitors + 1
    C.persistCurrentLineup()
    setResult(true, "lineup_imported", "Lineup imported and local compatibility recomputed", {compatibilityFailures = compatibilityFailures})
    publishState()
    return true
  end

  function C.occupiedManagedPositions()
    local enumerationStarted = adapter.clock()
    local enumerated, all = spawnAdapter.occupiedVehiclePositions()
    performanceMetrics.record(runtime.performanceTelemetry, "vehicleEnumeration", math.max(0, (adapter.clock() - enumerationStarted) * 1000))
    if enumerated then return all end
    local positions = {}
    for _, entry in ipairs(managedRegistry.list(runtime.managedVehicles)) do
      if entry.status ~= "destroyed" then local ok, position = spawnAdapter.objectCenter(entry.vehicleId); if ok then positions[#positions + 1] = position end end
    end
    return positions
  end

  -- Plans the final formation in the current world frame. Read-only: nothing is
  -- spawned or moved. Existing competitors are planned with their real bounds;
  -- before generation the configured number of slots is planned with safe
  -- estimated bounds, so the preview works before any NPC exists.
  function C.planFormation(options)
    options = type(options) == "table" and util.deepCopy(options) or {}
    local lineup = runtime.lineup.current
    local competitors = {}
    if type(options.selectedDNAId) == "string" and options.selectedDNAId ~= "" then
      local dna = vehicleDNAStorage.find(runtime.dna.library, options.selectedDNAId)
      if not dna then return nil, "spawn_selected_dna_missing" end
      competitors[1] = {
        index = 1, id = "selected-dna:" .. dna.id, name = dna.name,
        status = "ready", phase = "ready", phaseProgress = 1,
        terminalState = "ready", raceStatus = "Pending", dnaId = dna.id,
        dna = util.deepCopy(dna), modelKey = dna.final and dna.final.modelKey,
      }
    elseif lineup then
      competitors = raceManager.placementCompetitors(lineup, options, runtime.managedVehicles)
    end
    local estimated = #competitors == 0
    local playerOk, currentVehicleId = adapter.getCurrentVehicleId()
    local frameLineup = lineup or {
      playerParticipates = options.participationMode == "player",
      playerVehicleId = playerOk and currentVehicleId or nil,
    }
    if estimated then
      local planned = math.floor(tonumber(options.plannedOpponents) or 0)
      if planned < 1 then
        planned = (tonumber(options.totalVehicles) or 4) - (frameLineup.playerParticipates and 1 or 0)
      end
      for index = 1, math.max(1, math.min(32, planned)) do
        competitors[index] = {index = index, name = "Competitor " .. tostring(index), status = "planned"}
      end
    end
    options.count = #competitors
    if options.spacingMode == "automatic" then
      options.vehicleDimensions = {}
      for index, competitor in ipairs(competitors) do
        local dimensions = type(competitor.currentVehicleId) == "number"
          and spawnAdapter.vehicleDimensions(
            competitor.currentVehicleId, competitor.targetGeneration or 0
          ) or nil
        options.vehicleDimensions[index] = dimensions or {width = 2, length = 4.8, source = "estimated_fallback"}
      end
    end
    if options.mode == "Custom point" or options.mode == "Custom" then
      options.customPoint = {
        x = tonumber(options.customPointX), y = tonumber(options.customPointY), z = tonumber(options.customPointZ),
      }
    end
    if options.headingMode == "destination" then
      options.destination = ai.confirmedDestination()
    else options.destination = nil end
    local frame, frameReason = raceFormationFrame.resolve(
      spawnAdapter, options, frameLineup
    )
    if not frame then return nil, frameReason end
    if options.headingMode == "road" then
      local okRoad, roadForward = spawnAdapter.roadForward(frame.position)
      if okRoad then frame.roadForward = roadForward end
    end
    options.formationOrigin = frame.originMode
    options.resolvedFormationOrigin = frame.originSource
    local playerVehicleId = tonumber(frameLineup.playerVehicleId)
    if frameLineup.playerParticipates and playerVehicleId then
      local originDimensions = spawnAdapter.vehicleDimensions(playerVehicleId, 0)
      if type(originDimensions) == "table" then options.originDimensions = originDimensions end
    end
    local selectedIds = {}
    for _, competitor in ipairs(competitors) do
      if type(competitor.currentVehicleId) == "number" then selectedIds[tostring(competitor.currentVehicleId)] = true end
    end
    local externalOccupied = {}
    for _, item in ipairs(C.occupiedManagedPositions() or {}) do
      if not selectedIds[tostring(item.vehicleId)] then externalOccupied[#externalOccupied + 1] = item end
    end
    local planningStarted = adapter.clock()
    local plan, reason, planning = spawnDirector.plan(
      frame, options, spawnAdapter.raycastGround, externalOccupied
    )
    planning = util.deepCopy(planning or plan and plan.planning or {})
    planning.durationMs = math.max(0, (adapter.clock() - planningStarted) * 1000)
    performanceMetrics.record(runtime.performanceTelemetry, "racePlacementPlanning", planning.durationMs)
    if not plan then return nil, reason, planning end
    plan.planning = planning
    plan.competitors = competitors
    plan.estimated = estimated
    plan.anchor = {
      mode = frame.originSource, vehicleId = frame.playerVehicleId,
      position = util.deepCopy(frame.position), forward = util.deepCopy(frame.forward),
    }
    if playerVehicleId then
      local positionOk, position = spawnAdapter.objectCenter(playerVehicleId)
      local frameOk, playerFrame = spawnAdapter.objectCenterFrame(playerVehicleId)
      local playerDimensions = spawnAdapter.vehicleDimensions(playerVehicleId, 0)
      if type(playerDimensions) == "table" then playerDimensions.source = "actual_vehicle_bounds" end
      if positionOk then
        plan.playerPlacement = {position = position, forward = frameOk and playerFrame.forward or frame.forward,
          normal = {x = 0, y = 0, z = 1}, dimensions = playerDimensions, vehicleId = playerVehicleId,
          name = contentIndex.vehicleName(runtime.index, spawnAdapter.objectModelKey(playerVehicleId))}
      end
    end
    return plan
  end

  -- Rebuilds the visible preview from the stored request. Quiet: used for option
  -- changes, anchor drift and generation/placement completion.
  function C.refreshFormationPreview()
    local request = runtime.racePreviewRequest
    if not request then return false end
    runtime.previewValidatedAt = runtime.time.realMonotonicTime
    runtime.previewReplanDue = false
    local plan, reason = C.planFormation(request)
    if not plan then
      runtime.racePreview = {enabled = true, state = "PREVIEW_FAILED", kind = "finalGrid", slots = {},
        renderer = {lastErrorCode = reason or "preview_plan_failed", missing = {}}}
      runtime.previewStateDirty = true
      return false, reason
    end
    runtime.racePreview = racePreview.build(
      "final_grid", plan, {competitors = plan.competitors}, plan.playerPlacement, true, plan.anchor
    )
    runtime.previewStateDirty = true
    return true
  end

  -- Show/Hide toggle of the single user-facing formation preview.
  function C.previewLineupSpawn(options)
    options = type(options) == "table" and util.deepCopy(options) or {}
    if options.previewEnabled == false then
      runtime.racePreviewRequest = nil
      if runtime.racePreview then racePreview.clear(runtime.racePreview, "preview_hidden") end
      runtime.racePreview = nil
      setResult(true, "race_preview_hidden", "Formation preview hidden")
      publishState()
      return true
    end
    runtime.racePreviewRequest = options
    local shown, reason = C.refreshFormationPreview()
    if shown then
      setResult(true, "spawn_preview_ready", "Formation preview is shown")
    else
      setResult(false, reason or "preview_plan_failed", "The formation preview could not be planned")
    end
    publishState()
    return shown
  end

  -- Minimal Race diff for preview transitions; never the full application state.
  -- Partial Race update: only the given sections are rebuilt and sent.
  function C.publishPreviewState()
    runtime.previewStateDirty = false
    publishRace({racePreview = racePreview.public(runtime.racePreview) or false})
  end

  function C.startLineupSpawn(options)
    if runtime.state.busy then
      setResult(false, "operation_busy", "Spawn Director cannot start during a vehicle mutation operation"); publishState(); return false
    end
    if runtime.spawnDirector.run and runtime.spawnDirector.run.active then
      local activeRun = runtime.spawnDirector.run
      setResult(true, "spawn_director_already_active", "Placement is already in progress", {
        operationId = activeRun.operationId, generation = activeRun.generation,
        completed = activeRun.completed, requested = activeRun.requested,
      })
      publishState()
      return true
    end
    -- Physical positioning always plans fresh from the current world with the
    -- full safety planner; preview markers are never used as positions.
    local plan, planReason, planning = C.planFormation(options)
    if not plan or plan.estimated then
      local code = plan and "race_no_ready_cars" or planReason
      setResult(false, code, plan and "No race cars are ready yet. Generate cars first."
        or "Placement is unsafe: " .. tostring(planReason), {planning = planning})
      publishState()
      return false
    end
    plan.active, plan.cursor, plan.nextAt = true, 1, adapter.clock()
    runtime.spawnDirector.sequence = (runtime.spawnDirector.sequence or 0) + 1
    local allManaged = true
    for _, competitor in ipairs(plan.competitors or {}) do
      if type(competitor.managedHandle) ~= "string" or competitor.managedHandle == "" then
        allManaged = false
        break
      end
    end
    plan.operationId = "race-placement:" .. tostring(runtime.lineup.current and runtime.lineup.current.id or "selection")
      .. ":" .. tostring(runtime.spawnDirector.sequence)
    plan.generation = runtime.spawnDirector.sequence
    plan.kind = allManaged and "reposition" or "spawn"
    plan.requested = #(plan.placements or {})
    plan.completed, plan.failed, plan.currentSlot = 0, 0, nil
    plan.cancelRequested = false
    plan.startedAt = adapter.clock()
    plan.pendingBatch = {}
    if runtime.lineup.current then runtime.lineup.current.placementState = "placing" end
    if allManaged then ai.stopForPlacement() end
    runtime.spawnDirector.run = plan
    -- Hide the preview while vehicles move; it is rebuilt when placement ends.
    if runtime.racePreviewRequest then runtime.racePreview = nil end
    setResult(true, "spawn_director_started", allManaged
      and "Fast placement started for existing Race vehicles"
      or "Spawn Director started sequential spawning", {
        operationId = plan.operationId, generation = plan.generation,
        kind = plan.kind, requested = plan.requested,
      })
    publishState()
    return true
  end

  function C.configForCompetitor(competitor)
    if type(competitor.spawnConfig) == "table" then return util.deepCopy(competitor.spawnConfig) end
    local dna = competitor.dna
    if type(dna) ~= "table" then return nil end
    local config = {partConfigFilename = dna.base and dna.base.configPath, parts = {}, vars = {}, paints = util.deepCopy(dna.final and dna.final.paints or {})}
    for _, slot in ipairs(dna.final and dna.final.slots or {}) do config.parts[slot.slotId] = slot.partName end
    for _, variable in ipairs(dna.final and dna.final.tuning or {}) do config.vars[variable.name] = variable.value end
    return config
  end

  local function verifyPendingSpawn(pending)
    local candidates, seen = {pending.vehicleId}, {[tostring(pending.vehicleId)] = true}
    for _, vehicleId in ipairs(pending.candidateIds or {}) do
      local key = tostring(vehicleId)
      if not seen[key] then candidates[#candidates + 1], seen[key] = vehicleId, true end
    end
    local waiting, lastReason = false, "spawn_readback_pending"
    for _, vehicleId in ipairs(candidates) do
      local verified, stateOrReason = spawnAdapter.verifySpawnTarget(
        vehicleId, pending.modelKey, pending.config
      )
      if verified == true then
        if vehicleId ~= pending.vehicleId then
          local rebound, rebindReason
          if pending.replacement then
            rebound, rebindReason = managedRegistry.rebindReplacementCandidate(
              runtime.managedVehicles, pending.handle, pending.vehicleId, vehicleId,
              pending.targetGeneration
            )
          else
            rebound, rebindReason = managedRegistry.rebind(
              runtime.managedVehicles, pending.handle, pending.vehicleId, vehicleId,
              pending.targetGeneration
            )
          end
          if not rebound then return false, rebindReason end
          pending.vehicleId = vehicleId
          pending.targetGeneration = runtime.managedVehicles.entries[pending.handle].targetGeneration
          pending.lastVerifiedState, pending.stableScans = nil, 0
        end
        return true, stateOrReason
      elseif verified == nil then
        waiting, lastReason = true, stateOrReason
      else lastReason = stateOrReason end
    end
    -- nil keeps waiting for the readback; false is a refusal.
    if waiting then return nil, lastReason end
    return false, lastReason
  end

  function C.cleanupSpawnTransaction(transaction)
    if type(transaction) ~= "table" then return {removed = {}, failed = {}} end
    local result = {removed = {}, failed = {}}
    for _, vehicleId in ipairs(spawnAdapter.spawnOutcome.cleanupIds(transaction)) do
      local deleted, reason = spawnAdapter.deleteVehicle(vehicleId)
      if deleted or reason == "vehicle_missing" then
        result.removed[#result.removed + 1] = vehicleId
      else
        result.failed[#result.failed + 1] = {vehicleId = vehicleId, reason = reason}
      end
    end
    transaction.cleanup = util.deepCopy(result)
    return result
  end

  -- One proof for moving an existing Race vehicle: a ready registry entry that is
  -- not the player, bound to exactly this slot and owned by the slot's operation.
  -- Returns entry, or nil, reason, placementState.
  function C.authorizeSlotPlacement(competitor)
    local lineup = runtime.lineup.current
    local entry, readyReason = managedRegistry.readyEntry(
      runtime.managedVehicles, competitor.managedHandle
    )
    if not entry then return nil, readyReason or "managed_vehicle_unavailable", "managed_vehicle_unavailable" end
    if tonumber(entry.vehicleId) == tonumber(lineup and lineup.playerVehicleId) then
      return nil, "race_placement_player_protected", "placement_authority_denied"
    end
    local bound, bindingReason = managedRegistry.matchesSlot(
      runtime.managedVehicles, entry.handle, {
        lineupId = lineup and lineup.id, competitorId = competitor.id,
        slotId = competitor.slotId or tostring(competitor.index),
        vehicleId = competitor.currentVehicleId,
      }
    )
    if not bound then return nil, bindingReason or "race_placement_authority_denied", "placement_authority_denied" end
    local authorized, authorityReason = domainOperations.authorizePlacement(
      runtime.domainOperations, entry.vehicleId, {
        operationId = competitor.operationId, generation = competitor.generation, slot = competitor.index,
      }
    )
    if not authorized then return nil, authorityReason, "placement_authority_denied" end
    return entry
  end

  function C.processRepositionBatch(run)
    local now = adapter.clock()
    local deps = {
      registry = runtime.managedVehicles, now = now, timeout = racePlacement.TIMEOUT,
      authorize = C.authorizeSlotPlacement,
      place = spawnAdapter.placeVehicle,
      exists = spawnAdapter.objectExists,
      position = spawnAdapter.objectCenter,
      aiUsable = function(competitor)
        return raceManager.isAIUsable(runtime.lineup.current, competitor, runtime.managedVehicles)
      end,
    }
    local changed = true
    if not run.batchDispatched then racePlacement.dispatch(run, deps)
    else changed = racePlacement.poll(run, deps) end
    if racePlacement.finished(run) then
      run.active, run.currentSlot = false, nil
      runtime.previewReplanDue = runtime.racePreviewRequest ~= nil
      runtime.spawnDirector.lastResult = {
        success = run.failed == 0, positioned = #run.spawned, failed = run.failed,
        operationId = run.operationId, generation = run.generation, kind = run.kind,
        failures = util.deepCopy(run.failures),
      }
      if run.failed > 0 then
        diagnosticsModule.write(runtime.diagnostics, "W", "race_placement_partial", {
          operationId = run.operationId, positioned = #run.spawned, failures = run.failures,
        })
      end
      if runtime.lineup.current then
        runtime.lineup.current.placementState = run.failed == 0 and "ready" or "partial"
      end
      C.persistCurrentLineup()
      publishState()
      return false
    end
    run.nextAt = now + 0.1
    if changed then C.persistCurrentLineup(); publishState() end
    return true
  end

  function C.processSpawnDirector()
    local run = runtime.spawnDirector.run
    if not run or not run.active or adapter.clock() < run.nextAt then return false end
    if run.kind == "reposition" then return C.processRepositionBatch(run) end
    if run.pendingVerification then
      local pending = run.pendingVerification
      local verified, stateOrReason = verifyPendingSpawn(pending)
      if verified == true then
        if pending.lastVerifiedState and util.deepEqual(pending.lastVerifiedState, stateOrReason, 1e-8) then
          pending.stableScans = (pending.stableScans or 1) + 1
        else
          pending.lastVerifiedState = util.deepCopy(stateOrReason)
          pending.stableScans = 1
        end
        if pending.stableScans < 2 then
          pending.lastReason = "spawn_readback_stabilizing"
          run.nextAt = adapter.clock() + 0.1
          return true
        end
        if pending.replacement then
          local entry = runtime.managedVehicles.entries[pending.handle]
          local transaction = entry and entry.pendingReplacement
          local replacementValid = transaction
            and transaction.targetGeneration == pending.targetGeneration
            and transaction.sourceVehicleId == pending.replacement.sourceVehicleId
            and transaction.candidateVehicleId == pending.vehicleId
            and entry.vehicleId == transaction.sourceVehicleId
          if not replacementValid then
            C.cleanupSpawnTransaction(pending.spawnTransaction)
            managedRegistry.abortReplacement(
              runtime.managedVehicles, pending.handle, pending.targetGeneration,
              "managed_replacement_transaction_mismatch"
            )
            run.failures[#run.failures + 1] = {
              index = pending.competitor.index, reason = "managed_replacement_transaction_mismatch",
            }
            pending.competitor.raceStatus = "Ready"
            pending.competitor.replacementState = "failed_source_retained"
            run.pendingVerification = nil
            run.cursor = run.cursor + 1
            run.nextAt = adapter.clock() + run.options.interval
            publishState()
            return true
          end
          local sourceOwner = domainOperations.ownership(
            runtime.domainOperations, transaction.sourceVehicleId
          )
          local deleted, deleteReason = spawnAdapter.deleteVehicle(
            transaction.sourceVehicleId
          )
          if not deleted and deleteReason ~= "vehicle_missing" then
            C.cleanupSpawnTransaction(pending.spawnTransaction)
            managedRegistry.abortReplacement(
              runtime.managedVehicles, pending.handle, pending.targetGeneration, deleteReason
            )
            run.failures[#run.failures + 1] = {
              index = pending.competitor.index, reason = "managed_replacement_source_remove_failed",
              detail = deleteReason,
            }
            pending.competitor.raceStatus = "Ready"
            pending.competitor.replacementState = "failed_source_retained"
            run.pendingVerification = nil
            run.cursor = run.cursor + 1
            run.nextAt = adapter.clock() + run.options.interval
            publishState()
            return true
          end
          local committed, commitReason = managedRegistry.commitReplacement(
            runtime.managedVehicles, pending.handle, pending.targetGeneration
          )
          if not committed then
            C.cleanupSpawnTransaction(pending.spawnTransaction)
            run.failures[#run.failures + 1] = {
              index = pending.competitor.index, reason = commitReason,
            }
            pending.competitor.raceStatus = "DNS"
            pending.competitor.replacementState = "failed_after_source_removed"
            run.pendingVerification = nil
            run.cursor = run.cursor + 1
            run.nextAt = adapter.clock() + run.options.interval
            publishState()
            return true
          end
          domainOperations.recordRemoval(
            runtime.domainOperations, transaction.sourceVehicleId,
            "managed_replacement_source_removed"
          )
          if sourceOwner then
            domainOperations.ownVehicle(runtime.domainOperations, pending.vehicleId, {
              domain = sourceOwner.domain, operationId = sourceOwner.operationId,
              generation = sourceOwner.generation, role = sourceOwner.role,
              slot = sourceOwner.slot, managed = true, created = true, accepted = true,
              terminal = true, identity = sourceOwner.identity,
            })
          end
          pending.competitor.replacementState = "candidate_committed"
          pending.competitor.replacedVehicleId = transaction.sourceVehicleId
        end
        managedRegistry.setPending(runtime.managedVehicles, pending.handle, {
          writes = 0, timers = 0, callbacks = 0,
        })
        managedRegistry.updateState(
          runtime.managedVehicles, pending.handle, pending.targetGeneration, stateOrReason
        )
        local ready, readyReason = managedRegistry.markReady(
          runtime.managedVehicles, pending.handle, pending.targetGeneration, {
            busy = false, targetConfirmed = true, validated = true,
          }
        )
        if ready then
          if pending.spawnTransaction then
            spawnAdapter.spawnOutcome.accept(pending.spawnTransaction, pending.vehicleId)
            C.cleanupSpawnTransaction(pending.spawnTransaction)
            pending.competitor.spawnTransaction = util.deepCopy(pending.spawnTransaction)
          end
          run.spawned[#run.spawned + 1] = pending.handle
          pending.competitor.raceStatus = "Ready"
          pending.competitor.managedHandle = pending.handle
          pending.competitor.currentVehicleId = pending.vehicleId
          pending.competitor.concreteVehicleId = pending.vehicleId
          pending.competitor.placementState = "spawned"
          pending.competitor.placementReady = true
          pending.competitor.aiReady = raceManager.isAIUsable(
            runtime.lineup.current, pending.competitor, runtime.managedVehicles
          )
          pending.competitor.aiState = pending.competitor.aiReady and "ELIGIBLE" or "BLOCKED_NOT_DRIVABLE"
          if pending.replacement then pending.competitor.replacementState = "completed" end
          local entry = runtime.managedVehicles.entries[pending.handle]
          if entry and pending.placement then entry.spawnTransform = util.deepCopy(pending.placement) end
        else
          run.failures[#run.failures + 1] = {index = pending.competitor.index, reason = readyReason}
        end
        run.pendingVerification = nil
        run.cursor = run.cursor + 1
        run.nextAt = adapter.clock() + run.options.interval
        C.persistCurrentLineup()
        publishState()
        return true
      end
      if verified == false or adapter.clock() >= pending.deadline then
        if pending.spawnTransaction then
          C.cleanupSpawnTransaction(pending.spawnTransaction)
          pending.competitor.spawnTransaction = util.deepCopy(pending.spawnTransaction)
        end
        local entry = runtime.managedVehicles.entries[pending.handle]
        if pending.replacement then
          managedRegistry.abortReplacement(
            runtime.managedVehicles, pending.handle, pending.targetGeneration,
            verified == false and stateOrReason or "spawn_readback_timeout"
          )
        elseif entry then
          entry.status = "failed"
          entry.targetConfirmed, entry.validated = false, false
          entry.pendingWrites, entry.pendingTimers, entry.pendingCallbacks = 0, 0, 0
          entry.failureReason = stateOrReason
        end
        run.failures[#run.failures + 1] = {
          index = pending.competitor.index,
          reason = verified == false and stateOrReason or "spawn_readback_timeout",
        }
        pending.competitor.raceStatus = pending.replacement and "Ready" or "DNS"
        pending.competitor.placementState = pending.replacement and "staged" or "spawn_failed"
        pending.competitor.placementReady = pending.replacement == true
        if pending.replacement then pending.competitor.replacementState = "failed_source_retained" end
        run.pendingVerification = nil
        run.cursor = run.cursor + 1
        run.nextAt = adapter.clock() + run.options.interval
        C.persistCurrentLineup()
        publishState()
        return true
      end
      pending.lastReason = stateOrReason
      run.nextAt = adapter.clock() + 0.1
      return true
    end
    local placement, competitor = run.placements[run.cursor], run.competitors[run.cursor]
    if not placement or not competitor then
      run.active = false
      runtime.spawnDirector.lastResult = {success = #run.failures == 0, spawned = #run.spawned, failed = #run.failures}
      if runtime.lineup.current then
        runtime.lineup.current.placementState = #run.failures == 0 and "ready" or "partial"
      end
      runtime.previewReplanDue = runtime.racePreviewRequest ~= nil
      C.persistCurrentLineup()
      publishState()
      return false
    end
    local config = C.configForCompetitor(competitor)
    local modelKey = competitor.modelKey or competitor.dna and competitor.dna.final and competitor.dna.final.modelKey
    local ok, vehicleId, spawnTransaction
    if config and modelKey then
      ok, vehicleId, spawnTransaction = spawnAdapter.spawnVehicle(modelKey, config, placement)
    else ok, vehicleId = false, "spawn_config_unavailable" end
    if ok then
      local entry, reason = managedRegistry.register(runtime.managedVehicles, vehicleId, {
        competitorId = competitor.id,
        lineupId = runtime.lineup.current and runtime.lineup.current.id,
        name = competitor.name,
        lineupCompetitorId = competitor.id,
        slotId = competitor.slotId or tostring(competitor.index),
        generationId = runtime.lineup.current and runtime.lineup.current.id,
        episodeSeed = runtime.lineup.current and runtime.lineup.current.episodeSeed,
        slotSeed = competitor.seed,
        dnaId = competitor.dnaId,
        modelKey = modelKey,
        configIdentity = {modelKey = modelKey, configPath = config.partConfigFilename},
        spawnTransform = util.deepCopy(placement),
        lastKnownState = {vehicleId = vehicleId, modelKey = modelKey},
        config = util.deepCopy(config),
        targetConfirmed = false,
        validated = false,
      })
      if entry then
        managedRegistry.setPending(runtime.managedVehicles, entry.handle, {
          writes = 0, timers = 1, callbacks = 1,
        })
        run.pendingVerification = {
          handle = entry.handle,
          targetGeneration = entry.targetGeneration,
          vehicleId = vehicleId,
          modelKey = modelKey,
          config = util.deepCopy(config),
          competitor = competitor,
          startedAt = adapter.clock(),
          deadline = adapter.clock() + waitTimeout,
          candidateIds = {}, candidateSeen = {}, stableScans = 0,
          spawnTransaction = spawnTransaction,
        }
        run.nextAt = adapter.clock() + 0.1
        competitor.raceStatus, competitor.managedHandle = "Pending", entry.handle
        publishState()
        return true
      else
        C.cleanupSpawnTransaction(spawnTransaction)
        run.failures[#run.failures + 1] = {index = competitor.index, reason = reason}
      end
    else
      C.cleanupSpawnTransaction(spawnTransaction)
      run.failures[#run.failures + 1] = {index = competitor.index, reason = vehicleId}
      competitor.raceStatus = "DNS"
      competitor.spawnTransaction = util.deepCopy(spawnTransaction)
    end
    run.cursor = run.cursor + 1
    run.nextAt = adapter.clock() + run.options.interval
    publishState()
    return true
  end

  function C.cancelLineupSpawn()
    runtime.previewReplanDue = runtime.racePreviewRequest ~= nil
    local run = runtime.spawnDirector.run
    if run then
      run.cancelRequested = true
      run.active = false
      for _, pending in ipairs(run.pendingBatch or {}) do
        if not pending.terminal then
          local entry = runtime.managedVehicles.entries[pending.handle]
          if entry then
            entry.status, entry.targetConfirmed, entry.validated = "ready", true, true
            managedRegistry.setPending(runtime.managedVehicles, entry.handle, {
              writes = 0, timers = 0, callbacks = 0,
            })
          end
          pending.competitor.raceStatus = "Ready"
          pending.competitor.placementState = "placement_cancelled"
        end
      end
      if run.pendingVerification then
        if run.pendingVerification.spawnTransaction then
          C.cleanupSpawnTransaction(run.pendingVerification.spawnTransaction)
          if run.pendingVerification.competitor then
            run.pendingVerification.competitor.spawnTransaction = util.deepCopy(run.pendingVerification.spawnTransaction)
          end
        end
        local entry = runtime.managedVehicles.entries[run.pendingVerification.handle]
        if run.pendingVerification.replacement then
          managedRegistry.abortReplacement(
            runtime.managedVehicles, run.pendingVerification.handle,
            run.pendingVerification.targetGeneration, "managed_replacement_cancelled"
          )
          if run.pendingVerification.competitor then
            run.pendingVerification.competitor.raceStatus = "Ready"
            run.pendingVerification.competitor.replacementState = "cancelled_source_retained"
          end
        elseif entry and entry.status == "loading" then
          entry.status = "failed"
          entry.failureReason = "spawn_verification_cancelled"
          managedRegistry.setPending(runtime.managedVehicles, entry.handle, {
            writes = 0, timers = 0, callbacks = 0,
          })
        end
        if run.pendingVerification.competitor and not run.pendingVerification.replacement then
          run.pendingVerification.competitor.raceStatus = "DNS"
        end
        run.pendingVerification = nil
      end
    end
    C.persistCurrentLineup()
    setResult(true, "spawn_director_cancelled", "Spawn Director stopped; existing vehicles were preserved")
    publishState()
    return true
  end

  function C.removeManagedVehicle(handle)
    if runtime.state.busy then
      setResult(false, "operation_busy", "Managed vehicles cannot be removed during a vehicle mutation operation"); publishState(); return false
    end
    local entry = runtime.managedVehicles.entries[handle]
    if not entry then
      local lineup = runtime.lineup.current
      for _, competitor in ipairs(lineup and lineup.competitors or {}) do
        local tombstone = competitor.removalTombstone
        if raceManager.knownRemoved(competitor)
          and tombstone and tombstone.managedHandle == handle
        then
          setResult(true, "managed_vehicle_already_removed", "Managed vehicle was already removed", {
            handle = handle, slotId = competitor.slotId or tostring(competitor.index),
          })
          publishState()
          return true
        end
      end
      setResult(false, "managed_vehicle_unknown", "Managed vehicle is unavailable"); publishState(); return false
    end
    local lineup = runtime.lineup.current
    local competitor
    for _, candidate in ipairs(lineup and lineup.competitors or {}) do
      if candidate.managedHandle == handle then competitor = candidate; break end
    end
    local matches, bindingReason = false, "managed_slot_binding_unproven"
    if competitor then
      matches, bindingReason = managedRegistry.matchesSlot(
        runtime.managedVehicles, handle, {
          lineupId = lineup.id, competitorId = competitor.id,
          slotId = competitor.slotId or tostring(competitor.index),
          vehicleId = competitor.currentVehicleId,
        }
      )
    end
    if not matches then
      setResult(false, bindingReason, "Managed removal requires a proven Race slot binding"); publishState(); return false
    end
    if tonumber(entry.vehicleId) == tonumber(lineup.playerVehicleId) then
      setResult(false, "race_cleanup_player_protected", "The player vehicle cannot be removed by Race cleanup"); publishState(); return false
    end
    local authorized, authorizationReason = domainOperations.authorizeCleanup(
      runtime.domainOperations, entry.vehicleId, {
        operationId = competitor.operationId, generation = competitor.generation,
        slot = competitor.index,
      }
    )
    if not authorized then
      setResult(false, authorizationReason, "Managed removal lacks local cleanup authority"); publishState(); return false
    end
    ai.release(entry.vehicleId)
    local deleted, reason = spawnAdapter.deleteVehicle(entry.vehicleId)
    if not deleted and reason ~= "vehicle_missing" then
      setResult(false, reason, "Managed vehicle could not be removed"); publishState(); return false
    end
    domainOperations.recordRemoval(
      runtime.domainOperations, entry.vehicleId, "managed_vehicle_removed_by_user"
    )
    managedRegistry.remove(runtime.managedVehicles, handle)
    raceManager.markRemoved(competitor, {
      lineupId = lineup.id, managedHandle = handle, vehicleId = entry.vehicleId,
      operationId = competitor.operationId, generation = competitor.generation,
      reason = "managed_vehicle_removed_by_user",
    })
    setResult(true, "managed_vehicle_removed", "Managed vehicle removed", {handle = handle})
    publishState()
    return true
  end

  function C.respawnManagedVehicle(handle)
    if runtime.state.busy then
      setResult(false, "operation_busy", "Managed vehicles cannot respawn during a vehicle mutation operation"); publishState(); return false
    end
    if runtime.spawnDirector.run and runtime.spawnDirector.run.active then
      setResult(false, "spawn_director_busy", "Finish or cancel the active placement/replacement first"); publishState(); return false
    end
    local entry, readyReason = managedRegistry.readyEntry(
      runtime.managedVehicles, handle
    )
    if not entry then
      setResult(false, readyReason, "Managed vehicle is not ready for replacement"); publishState(); return false
    end
    local lineup = runtime.lineup.current
    local competitor
    for _, candidate in ipairs(lineup and lineup.competitors or {}) do
      if candidate.managedHandle == handle then competitor = candidate; break end
    end
    local bindingOk, bindingReason = false, "managed_slot_binding_unproven"
    if competitor then
      bindingOk, bindingReason = managedRegistry.matchesSlot(
        runtime.managedVehicles, handle, {
          lineupId = lineup.id, competitorId = competitor.id,
          slotId = competitor.slotId or tostring(competitor.index),
          vehicleId = competitor.currentVehicleId,
        }
      )
    end
    if not bindingOk then
      setResult(false, bindingReason, "Managed replacement requires a proven Race slot binding"); publishState(); return false
    end
    local authorized, authorizationReason = domainOperations.authorizeReplacement(
      runtime.domainOperations, entry.vehicleId, {
        operationId = competitor.operationId, generation = competitor.generation,
        slot = competitor.index,
      }
    )
    if not authorized then
      setResult(false, authorizationReason, "Managed replacement lacks local cleanup authority"); publishState(); return false
    end
    local modelKey = entry.modelKey or entry.metadata and entry.metadata.modelKey
    local config = entry.metadata and entry.metadata.config
    local placement = entry.spawnTransform or entry.metadata and entry.metadata.spawnTransform
    if not modelKey or type(config) ~= "table" or type(placement) ~= "table" then
      setResult(false, "managed_respawn_state_missing", "Managed vehicle has no verified spawn state"); publishState(); return false
    end
    local oldId = entry.vehicleId
    local spawned, newId, spawnTransaction = spawnAdapter.spawnVehicle(modelKey, config, placement)
    if not spawned then
      C.cleanupSpawnTransaction(spawnTransaction)
      setResult(false, newId, "Managed vehicle respawn failed"); publishState(); return false
    end
    if newId == oldId then
      setResult(false, "managed_replacement_reused_source_id",
        "Managed replacement returned the still-owned source identity; the source was preserved")
      publishState()
      return false
    end
    local generation = managedRegistry.beginGeneration(
      runtime.managedVehicles, handle, "atomic_replacement"
    )
    local began, reason = managedRegistry.beginReplacement(
      runtime.managedVehicles, handle, oldId, newId, generation
    )
    if not began then
      C.cleanupSpawnTransaction(spawnTransaction)
      managedRegistry.abortReplacement(
        runtime.managedVehicles, handle, generation, reason
      )
      setResult(false, reason, "Managed vehicle replacement transaction was rejected"); publishState(); return false
    end
    managedRegistry.setPending(runtime.managedVehicles, handle, {timers = 1, callbacks = 1})
    competitor.replacementState = "candidate_verifying"
    competitor.replacementCandidateVehicleId = newId
    runtime.spawnDirector.run = {
      active = true, options = {interval = 0.75}, placements = {}, competitors = {}, cursor = 1,
      nextAt = adapter.clock() + 0.1, spawned = {}, failures = {},
      pendingVerification = {
        handle = handle, targetGeneration = entry.targetGeneration,
        vehicleId = newId, modelKey = modelKey, config = util.deepCopy(config),
        competitor = competitor, startedAt = adapter.clock(), deadline = adapter.clock() + waitTimeout,
        candidateIds = {}, candidateSeen = {}, stableScans = 0,
        spawnTransaction = spawnTransaction,
        replacement = {sourceVehicleId = oldId, candidateVehicleId = newId},
      },
    }
    setResult(true, "managed_vehicle_replacement_started",
      "Managed replacement candidate is awaiting read-back; the source remains available", {
        handle = handle, sourceVehicleId = oldId, candidateVehicleId = newId,
        slotId = competitor.slotId, generation = generation,
      })
    publishState()
    return true
  end

  return C
end

return M
