local S = require("tests/lua/support")
local assert = S.assert
local domainOperations = S.domainOperations
local engineLikeBindings = S.engineLikeBindings
local equal = S.equal
local fixtures = S.fixtures
local formationEnum = S.formationEnum
local lineupPersistence = S.lineupPersistence
local lineupSchema = S.lineupSchema
local managedVehicleRegistry = S.managedVehicleRegistry
local near = S.near
local p2 = S.p2
local pipelineHarness = S.pipelineHarness
local raceAttemptCoordinator = S.raceAttemptCoordinator
local raceFormationFrame = S.raceFormationFrame
local raceManager = S.raceManager
local racePreview = S.racePreview
local racePreviewRenderer = S.racePreviewRenderer
local raceScheduler = S.raceScheduler
local rng = S.rng
local sampleDNA = S.sampleDNA
local spawnApiAdapter = S.spawnApiAdapter
local spawnDirector = S.spawnDirector
local truthy = S.truthy
local util = S.util
local vivaceCatalog = S.vivaceCatalog

local tests = {}

tests.v060_lineup_seeds_progress_schema_and_storage = function()
  local lineup = assert(raceManager.create({count = 16, episodeSeed = "episode", acceptPartial = false}))
  truthy(lineupSchema.validate(lineup))
  local seeds = {}
  for _, competitor in ipairs(lineup.competitors) do
    truthy(not seeds[competitor.seed])
    seeds[competitor.seed] = true
  end
  local thirdSeed = lineup.competitors[3].seed
  local first = assert(raceManager.nextCompetitor(lineup))
  equal(first.targetGeneration, 1)
  local accepted = {
    success = true,
    details = {
      verifiedTraits = {modelKey = "model_a", configuration = "base", sourceKind = "official", vehicleClass = "Car"},
      lifecycleAcceptance = {
        finalValidationPassed = true, busy = false,
        pendingWrites = 0, pendingTimers = 0, pendingCallbacks = 0,
      },
    },
  }
  truthy(not raceManager.record(lineup, 1, accepted, sampleDNA({id = "dna-stale"}), first.targetGeneration + 1))
  equal(first.status, "selecting_vehicle")
  truthy(raceManager.record(lineup, 1, accepted, sampleDNA({id = "dna-ready"}), first.targetGeneration))
  equal(first.status, "ready")
  local second = assert(raceManager.nextCompetitor(lineup))
  local secondGeneration = second.targetGeneration
  truthy(raceManager.record(lineup, 2, {success = false, message = "fixture"}, nil, secondGeneration))
  truthy(raceManager.resolveFailure(lineup, 2, "retry"))
  local retry = assert(raceManager.nextCompetitor(lineup))
  equal(retry.targetGeneration, secondGeneration + 1)
  truthy(raceManager.record(lineup, 2, {success = false, message = "fixture retry"}, nil, retry.targetGeneration))
  equal(lineup.competitors[3].seed, thirdSeed)
  equal(raceManager.summary(lineup).failed, 1)
  local library = lineupPersistence.create(2)
  truthy(lineupPersistence.add(library, lineup))
  equal(#library.entries, 1)
  local invalid = util.deepCopy(lineup); invalid.competitors[17] = util.deepCopy(invalid.competitors[16]); invalid.competitors[17].index = 17; invalid.competitors[17].id = "extra"
  truthy(not lineupSchema.validate(invalid))
end

tests.v060_lineup_import_is_data_only = function()
  local lineup = assert(raceManager.create({count = 2, episodeSeed = "import"}))
  lineup.competitors[1].script = "os.execute('never')"
  lineup.competitors[1].compatibility = {status = "exporter_claim"}
  local imported = assert(lineupSchema.sanitizedImport(lineup))
  equal(imported.competitors[1].script, nil)
  equal(imported.competitors[1].compatibility.status, "requires_local_recompute")
end

tests.v060_lineup_variety_substreams_and_failure_actions = function()
  local lineup = assert(raceManager.create({
    count = 3, episodeSeed = "variety",
    avoidDuplicateModels = true, avoidDuplicateConfigurations = true,
    avoidDuplicateFamilies = true, diversifyVehicleClasses = true,
    diversifySource = true, maxAttemptsPerCompetitor = 3,
  }))
  local first = lineup.competitors[1]
  first.status = "ready"
  first.traits = {verified = {
    modelKey = "model_a", configuration = "base", family = "family_a",
    vehicleClass = "Car", sourceKind = "official",
  }}
  local models = {
    {key = "model_a", type = "Car", sourceKind = "official", raw = {Family = "family_a"}, configs = {
      {modelKey = "model_a", key = "sport", sourceKind = "official"},
    }},
    {key = "model_b", type = "Truck", sourceKind = "mod", raw = {Family = "family_b"}, configs = {
      {modelKey = "model_b", key = "base", sourceKind = "mod"},
    }},
  }
  local filtered, metrics = raceManager.filterModels(models, lineup.varietyRules, {first})
  equal(#filtered, 1)
  equal(filtered[1].key, "model_b")
  truthy(metrics.bestDiversityScore >= 1)

  local unknown = {{key = "unknown_model", sourceKind = "unknown", raw = {}, configs = {
    {modelKey = "unknown_model", key = "unknown_config", sourceKind = "unknown"},
  }}}
  local unknownFiltered = raceManager.filterModels(unknown, lineup.varietyRules, {first})
  equal(#unknownFiltered, 1)
  local unknownTraits = raceManager.verifiedTraits(unknown[1], unknown[1].configs[1])
  equal(unknownTraits.vehicleClass, nil)
  equal(unknownTraits.family, nil)

  local second = lineup.competitors[2]
  local operationA = assert(raceManager.domainSeed(lineup, second, "operation", 1))
  local operationRetry = assert(raceManager.domainSeed(lineup, second, "operation", 2))
  local paintA = assert(raceManager.domainSeed(lineup, second, "paint", 1))
  local thirdOperation = assert(raceManager.domainSeed(lineup, lineup.competitors[3], "operation", 1))
  truthy(operationA ~= operationRetry)
  truthy(operationA ~= paintA)
  local thirdAgain = assert(raceManager.domainSeed(lineup, lineup.competitors[3], "operation", 1))
  equal(thirdOperation, thirdAgain)

  second.status, second.attemptCount = "failed", 1
  truthy(raceManager.resolveFailure(lineup, 2, "retry"))
  equal(second.status, "planned")
  second.status = "failed"
  truthy(raceManager.resolveFailure(lineup, 2, "fallback"))
  truthy(second.forceOfficialFallback)
  second.status = "failed"
  truthy(raceManager.resolveFailure(lineup, 2, "skip"))
  equal(second.status, "skipped")
  lineup.competitors[3].status = "failed"
  truthy(raceManager.resolveFailure(lineup, 3, "stop"))
  truthy(not lineup.active)

  local lifecycleResult = {success = true, details = {
    verifiedTraits = {modelKey = "mystery", configuration = "base", sourceKind = "unknown"},
    metadataUncertain = true, potentiallyUndrivable = true,
    lifecycleAcceptance = {finalValidationPassed = true, busy = false, pendingWrites = 0, pendingTimers = 0, pendingCallbacks = 0},
  }}
  local strict = assert(raceManager.create({count = 2, episodeSeed = "strict"}))
  local strictCompetitor = assert(raceManager.nextCompetitor(strict))
  truthy(raceManager.record(strict, 1, lifecycleResult, sampleDNA({id = "strict-dna"}), strictCompetitor.targetGeneration))
  equal(strictCompetitor.status, "partial")
  truthy(strictCompetitor.warning:find("requires explicit acceptance", 1, true) ~= nil)
  local permissive = assert(raceManager.create({
    count = 2, episodeSeed = "permissive", preset = "Custom",
    acceptMetadataUncertain = true, acceptPotentiallyUndrivable = true,
  }))
  local permissiveCompetitor = assert(raceManager.nextCompetitor(permissive))
  truthy(raceManager.record(permissive, 1, lifecycleResult, sampleDNA({id = "permissive-dna"}), permissiveCompetitor.targetGeneration))
  equal(permissiveCompetitor.status, "ready_with_warnings")
end

tests.v060_spawn_plans_are_camera_relative_and_safe = function()
  local frame = {position = {x = 10, y = 20, z = 5}, forward = {x = 0, y = 1, z = 0}, right = {x = 1, y = 0, z = 0}}
  local ground = function(position) return true, {point = {x = position.x, y = position.y, z = 0}, normal = {x = 0, y = 0, z = 1}} end
  local right = assert(spawnDirector.plan(frame, {mode = "Right", count = 1, spacing = 6}, ground, {}))
  equal(right.placements[1].position.x, 16)
  equal(right.placements[1].position.y, 20)
  local gridA = assert(spawnDirector.plan(frame, {mode = "Grid", count = 4, spacing = 6, columns = 2}, ground, {}))
  local gridB = assert(spawnDirector.plan(frame, {mode = "Grid", count = 4, spacing = 6, columns = 2}, ground, {}))
  truthy(util.deepEqual(gridA.placements, gridB.placements))
  local circle = assert(spawnDirector.plan(frame, {mode = "Circle", count = 4, radius = 12}, ground, {}))
  equal(#circle.placements, 4)
  local missing, missingReason = spawnDirector.plan(frame, {count = 1}, function() return false, "ground_not_found" end, {})
  equal(missing, nil); equal(missingReason, "ground_not_found")
  local blocked, blockedReason = spawnDirector.plan(frame, {
    mode = "Right", count = 1, spacing = 6, maxPlacementAttemptsPerSlot = 1,
  }, ground, {{x = 16, y = 20, z = 0}})
  equal(blocked, nil); equal(blockedReason, "position_blocked")
end

tests.v078_bounded_spawn_solver_recovers_and_reports_evidence = function()
  local frame = {
    position = {x = 0, y = 0, z = 5}, forward = {x = 0, y = 1, z = 0},
    right = {x = 1, y = 0, z = 0},
  }
  local ground = function(position)
    return true, {point = {x = position.x, y = position.y, z = 0}, normal = {x = 0, y = 0, z = 1}}
  end
  local options = {
    mode = "Right", count = 1, spacing = 6, maxPlacementAttemptsPerSlot = 5,
    maxPlacementDistance = 40, maxRejectedSamples = 3,
  }
  local recovered = assert(spawnDirector.plan(frame, options, ground, {{x = 6, y = 0, z = 0}}))
  equal(recovered.placements[1].attempt, 2)
  equal(recovered.planning.totalAttempts, 2)
  equal(recovered.planning.rejectedCandidates, 1)
  equal(recovered.planning.rejectionSummary.position_blocked, 1)
  equal(recovered.planning.fallbackDepth, 1)
  truthy(not recovered.planning.budgetExhausted)
  local replay = assert(spawnDirector.plan(frame, options, ground, {{x = 6, y = 0, z = 0}}))
  truthy(util.deepEqual(recovered, replay))

  local groundCalls = 0
  local groundRecovered = assert(spawnDirector.plan(frame, options, function(position)
    groundCalls = groundCalls + 1
    if groundCalls == 1 then return false, "ground_not_found" end
    return ground(position)
  end, {}))
  equal(groundRecovered.placements[1].attempt, 2)
  equal(groundRecovered.planning.rejectionSummary.ground_not_found, 1)

  local slopeCalls = 0
  local slopeRecovered = assert(spawnDirector.plan(frame, options, function(position)
    slopeCalls = slopeCalls + 1
    if slopeCalls == 1 then
      return true, {point = position, normal = {x = 1, y = 0, z = 0}}
    end
    return ground(position)
  end, {}))
  equal(slopeRecovered.placements[1].attempt, 2)
  equal(slopeRecovered.planning.rejectionSummary.slope_too_high, 1)

  local exhausted, exhaustedReason, exhaustedReport = spawnDirector.plan(frame, {
    mode = "Front", count = 1, spacing = 6, maxPlacementAttemptsPerSlot = 5,
    maxRejectedSamples = 2,
  }, ground, {{x = 0, y = 0, z = 0, radius = 1000}})
  equal(exhausted, nil); equal(exhaustedReason, "position_blocked")
  equal(exhaustedReport.totalAttempts, 20)
  equal(exhaustedReport.rejectedCandidates, 20)
  equal(#exhaustedReport.rejectionSamples, 2)
  truthy(exhaustedReport.budgetExhausted)

  local sibling, siblingReason, siblingReport = spawnDirector.plan(frame, {
    mode = "Grid", count = 2, columns = 1, spacing = 6,
    maxPlacementAttemptsPerSlot = 3,
  }, function()
    return true, {point = {x = 10, y = 10, z = 0}, normal = {x = 0, y = 0, z = 1}}
  end, {})
  equal(sibling, nil); equal(siblingReason, "position_blocked")
  equal(siblingReport.failedSlot, 2)
  equal(siblingReport.rejectionSummary.position_blocked, 12)

  local distant, distantReason, distantReport = spawnDirector.plan(frame, {
    mode = "Right", count = 1, spacing = 40, maxPlacementDistance = 20,
    maxPlacementAttemptsPerSlot = 1,
  }, ground, {})
  equal(distant, nil); equal(distantReason, "outside_supported_area")
  equal(distantReport.totalAttempts, 4)
end

-- Live run on small_island: a bus slot was fine in the middle and 8 m higher at
-- one end, so the game pushed the bus 5 m out of its place.
tests.v081_the_whole_footprint_needs_even_ground = function()
  local frame = {
    position = {x = 0, y = 0, z = 5}, forward = {x = 0, y = 1, z = 0},
    right = {x = 1, y = 0, z = 0},
  }
  local function world(height, normal)
    return function(position)
      return true, {point = {x = position.x, y = position.y, z = height(position.x, position.y)},
        normal = normal or {x = 0, y = 0, z = 1}}
    end
  end
  local bus = {mode = "Right", count = 1, spacing = 6, vehicleDimensions = {{width = 2.5, length = 12.6}}}
  -- A rock under one end of the ideal slot.
  local rock = world(function(x, y) return x > 4 and x < 8 and y > 4 and y < 8 and 4 or 0 end)
  local moved = assert(spawnDirector.plan(frame, bus, rock, {}))
  equal(moved.planning.rejectionSummary.uneven_ground, 1)
  equal(moved.placements[1].attempt, 2)
  -- The same rock is outside the box of a short car, which keeps the ideal slot.
  local short = assert(spawnDirector.plan(frame, {mode = "Right", count = 1, spacing = 6,
    vehicleDimensions = {{width = 2, length = 4}}}, rock, {}))
  equal(short.placements[1].attempt, 1)
  -- An even hill and a kerb are not obstacles.
  local tilt = math.rad(15)
  local hill = world(function(_, y) return y * math.tan(tilt) end, {x = 0, y = -math.sin(tilt), z = math.cos(tilt)})
  equal(assert(spawnDirector.plan(frame, bus, hill, {})).placements[1].attempt, 1)
  local kerb = world(function(x) return x > 6 and 0.2 or 0 end)
  equal(assert(spawnDirector.plan(frame, bus, kerb, {})).placements[1].attempt, 1)
  -- With no even place anywhere the ideal slot is still used: never worse than before.
  local rubble = world(function(_, y) return y % 5 end)
  local kept = assert(spawnDirector.plan(frame, bus, rubble, {}))
  equal(kept.placements[1].position.x, 6); equal(kept.placements[1].position.y, 0)
end

tests.v079_final_formation_origin_heading_clearance_and_rigid_fallback_are_independent = function()
  local adapterFixture = {
    cameraFrame = function() return true, {
      position = {x = 100, y = 100, z = 5}, forward = {x = 0, y = 1, z = 0},
    } end,
    objectCenterFrame = function(vehicleId) return true, {
      position = {x = 10, y = 20, z = 5}, forward = {x = 1, y = 0, z = 0}, vehicleId = vehicleId,
    } end,
  }
  local lineup = {playerParticipates = true, playerVehicleId = 7}
  local frame = assert(raceFormationFrame.resolve(adapterFixture, {formationOrigin = "automatic"}, lineup))
  equal(frame.originSource, "player"); equal(frame.position.x, 10); equal(frame.position.y, 20)
  local camera = assert(raceFormationFrame.resolve(adapterFixture, {formationOrigin = "camera"}, lineup))
  equal(camera.originSource, "camera"); equal(camera.position.x, 100)

  frame.roadForward = {x = 0, y = 1, z = 0}
  local ground = function(position)
    return true, {point = {x = position.x, y = position.y, z = 0}, normal = {x = 0, y = 0, z = 1}}
  end
  local single = assert(spawnDirector.plan(frame, {
    mode = "Single File Behind", count = 2, spacingMode = "automatic", safetyMargin = 1,
    originDimensions = {width = 2, length = 6},
    vehicleDimensions = {{width = 2, length = 4}, {width = 2, length = 4}},
    headingMode = "road",
  }, ground, {}))
  truthy(single.placements[1].position.x <= 4)
  near(single.placements[1].forward.x, 0, 1e-8); near(single.placements[1].forward.y, 1, 1e-8)

  local solverFrame = {
    position = {x = 0, y = 0, z = 5}, forward = {x = 0, y = 1, z = 0},
    right = {x = 1, y = 0, z = 0},
  }
  local options = {mode = "Grid", count = 4, columns = 2, spacing = 6, maxPlacementAttemptsPerSlot = 5}
  local ideal = assert(spawnDirector.plan(solverFrame, options, ground, {}))
  local shifted = assert(spawnDirector.plan(solverFrame, options, ground, {{
    x = ideal.placements[1].position.x, y = ideal.placements[1].position.y, radius = 2,
  }}))
  truthy(shifted.planning.rigidGroupPreserved)
  equal(shifted.planning.individualFallbackCount, 0)
  local dx = shifted.placements[1].position.x - ideal.placements[1].position.x
  local dy = shifted.placements[1].position.y - ideal.placements[1].position.y
  for index = 2, #shifted.placements do
    near(shifted.placements[index].position.x - ideal.placements[index].position.x, dx, 1e-8)
    near(shifted.placements[index].position.y - ideal.placements[index].position.y, dy, 1e-8)
  end
end

tests.v0710_preview_renderer_contract_uses_engine_like_bindings = function()
  local deps, calls = engineLikeBindings()
  truthy(type(deps.ColorF) ~= "function", "fixture must model a non-function engine class")
  local probe = racePreviewRenderer.probe(deps)
  truthy(probe.available); truthy(probe.textAvailable); equal(#probe.missing, 0)
  local placements = {}
  for index = 1, 3 do
    placements[index] = {
      position = {x = index * 5, y = 2, z = 3}, forward = {x = 0, y = 1, z = 0},
      dimensions = {width = 2, length = 4}, clearance = 1.5,
      label = tostring(index) .. " - Fixture", visual = "ready", positionStatus = "valid",
    }
  end
  local drawn, report = racePreviewRenderer.draw(placements, deps, probe)
  truthy(drawn); equal(report.requestedMarkerCount, 3); equal(report.renderedMarkerCount, 3)
  equal(calls.sphere, 3); equal(calls.line, 27); equal(calls.text, 3)
  -- Text is optional: a text failure never removes geometric markers.
  local textDeps, textCalls = engineLikeBindings({textThrows = true})
  drawn, report = racePreviewRenderer.draw(placements, textDeps)
  truthy(drawn); equal(report.renderedMarkerCount, 3); equal(textCalls.sphere, 3)
  equal(report.textErrorCode, "preview_text_draw_failed")
  local noText = engineLikeBindings({text = false})
  drawn, report = racePreviewRenderer.draw(placements, noText)
  truthy(drawn); equal(report.renderedMarkerCount, 3)
  -- Each missing binding is named precisely instead of a generic "unavailable".
  local function failure(mutate)
    local broken = engineLikeBindings(); mutate(broken)
    local ok, failed = racePreviewRenderer.draw(placements, broken)
    equal(ok, false); equal(failed.renderedMarkerCount, 0)
    return failed.errorCode, failed.missing
  end
  equal(failure(function(value) value.debugDrawer = nil end), "preview_debug_drawer_missing")
  equal(failure(function(value) value.ColorF = nil end), "preview_color_api_missing")
  equal(failure(function(value) value.vec3 = nil end), "preview_vector_api_missing")
  equal(failure(function(value) value.debugDrawer = {drawSphere = function() end} end),
    "preview_draw_method_missing")
  local _, missing = failure(function(value) value.ColorF = nil end)
  truthy(util.arrayContains(missing, "ColorF"))
  drawn, report = racePreviewRenderer.draw({}, deps)
  equal(drawn, false); equal(report.errorCode, "preview_render_empty")
  -- The shared single-point primitive uses the same probed bindings.
  local pointDeps, pointCalls = engineLikeBindings()
  truthy(racePreviewRenderer.drawPoint({x = 1, y = 2, z = 3}, pointDeps,
    racePreviewRenderer.probe(pointDeps), 1.1, {1, 0, 0, 1}))
  equal(pointCalls.sphere, 1)
  equal(racePreviewRenderer.drawPoint({x = 1, y = 2, z = 3}, {}, racePreviewRenderer.probe({}), 1, {1, 0, 0, 1}), false)
end

tests.v0710_preview_frame_loop_state_contract = function()
  local plan = {options = {requestedMode = "GRID", safetyMargin = 1.5}, placements = {
    {position = {x = 0, y = 0, z = 0}, normal = {x = 0, y = 0, z = 1}},
    {position = {x = 5, y = 0, z = 0}, normal = {x = 0, y = 0, z = 1}},
  }}
  local lineup = {settings = {formation = "GRID"}, competitors = {{status = "ready"}, {status = "planned"}}}
  local preview = racePreview.build("generation", plan, lineup, nil, true)
  equal(preview.state, "PREVIEW_DATA_READY")
  local list = racePreview.placements(preview)
  equal(#list, 2)
  truthy(racePreview.placements(preview) == list, "draw list must not be rebuilt per frame")
  local deps, calls = engineLikeBindings()
  local probe = racePreviewRenderer.probe(deps)
  local function frame(now)
    local drawn, report = racePreviewRenderer.draw(racePreview.placements(preview), deps, probe)
    return racePreview.recordRender(preview, drawn, report, now)
  end
  truthy(frame(1), "first drawn frame changes state")
  equal(preview.state, "PREVIEW_RENDERED")
  equal(preview.renderer.renderedMarkerCount, 2)
  equal(frame(2), false, "an unchanged frame must not republish")
  equal(calls.sphere, 4)
  racePreview.update(preview, {competitors = {{status = "failed", name = "One"}, {status = "ready", name = "Two"}}})
  truthy(racePreview.placements(preview) ~= list, "update invalidates the draw list")
  equal(racePreview.placements(preview)[1].visual, "failed")
  truthy(racePreview.stale(preview, "race_options_changed"))
  frame(3)
  equal(preview.state, "PREVIEW_STALE", "stale markers keep drawing but stay stale")
  -- A failed frame is explicit and names its cause.
  local failed = racePreview.build("generation", plan, lineup, nil, true)
  local ok, report = racePreviewRenderer.draw(racePreview.placements(failed), {}, nil)
  truthy(racePreview.recordRender(failed, ok, report, 4))
  equal(failed.state, "PREVIEW_FAILED")
  equal(failed.renderer.lastErrorCode, "preview_debug_drawer_missing")
  -- Missing render callback is detected only while data is still unrendered.
  local waiting = racePreview.build("generation", plan, lineup, nil, true)
  truthy(racePreview.recordMissingCallback(waiting))
  equal(waiting.renderer.lastErrorCode, "preview_render_callback_missing")
  equal(racePreview.recordMissingCallback(preview), false)
  -- Disabling removes the overlay in the same logical cycle.
  racePreview.clear(preview, "toggle_off")
  equal(preview.state, "PREVIEW_DISABLED")
  equal(#racePreview.placements(preview), 0)
  equal(racePreview.recordRender(preview, true, {renderedMarkerCount = 2}, 5), false)
end

tests.v0711_preview_anchor_follow_contract = function()
  -- Planned with the player at the origin facing +Y; three slots ahead of it.
  local anchor = {mode = "player", vehicleId = 7, position = {x = 0, y = 0, z = 0}, forward = {x = 0, y = 1, z = 0}}
  local plan = {options = {requestedMode = "SINGLE_FILE_AHEAD"}, placements = {}}
  for index = 1, 3 do
    plan.placements[index] = {position = {x = 0, y = index * 7, z = 0.2}, forward = {x = 0, y = 1, z = 0},
      normal = {x = 0, y = 0, z = 1}}
  end
  local player = {position = {x = 0, y = 0, z = 0}, forward = {x = 0, y = 1, z = 0}, normal = {x = 0, y = 0, z = 1}}
  local preview = racePreview.build("final_grid", plan, {competitors = {}}, player, true, anchor)
  truthy(racePreview.isDynamic(preview))
  local function at(frame)
    local list = racePreview.placements(preview, {anchor = frame, player = frame})
    return list
  end
  -- Translation: every marker moves with the anchor, offsets preserved.
  local moved = at({position = {x = 0, y = 10, z = 0}, forward = {x = 0, y = 1, z = 0}})
  near(moved[1].position.y, 10, 1e-9, "player marker follows the player")
  for index = 2, 4 do near(moved[index].position.y, 10 + (index - 1) * 7, 1e-9) end
  -- Rotation: a 90 degree turn keeps Single File Ahead in front of the car.
  local turned = at({position = {x = 0, y = 0, z = 0}, forward = {x = 1, y = 0, z = 0}})
  for index = 2, 4 do
    near(turned[index].position.x, (index - 1) * 7, 1e-9); near(turned[index].position.y, 0, 1e-9)
    near(turned[index].forward.x, 1, 1e-9, "heading rotates with the origin")
  end
  local distance, yaw = racePreview.drift(preview, {position = {x = 6, y = 8, z = 0}, forward = {x = 1, y = 0}})
  near(distance, 10, 1e-9); near(yaw, math.pi / 2, 1e-9)
  -- Custom origin stays where it was planned.
  local fixed = racePreview.build("final_grid", plan, {competitors = {}}, nil, true,
    {mode = "custom", position = {x = 0, y = 0, z = 0}, forward = {x = 0, y = 1, z = 0}})
  truthy(not racePreview.isDynamic(fixed))
  local fixedList = racePreview.placements(fixed, {player = {position = {x = 50, y = 50, z = 0}, forward = {x = 1, y = 0}}})
  near(fixedList[1].position.y, 7, 1e-9)
  -- Losing the anchor draws nothing and says why, once.
  truthy(racePreview.recordAnchorUnavailable(preview, "preview_anchor_player_missing"))
  equal(preview.state, "PREVIEW_FAILED"); equal(preview.renderer.lastErrorCode, "preview_anchor_unavailable")
  equal(racePreview.recordAnchorUnavailable(preview), false)
  local public = racePreview.public(preview)
  equal(public.anchorMode, "player"); equal(public.renderer.attemptedFrames, nil)
end

tests.v0711_preview_follows_live_anchor_without_planning_or_publishing_per_frame = function()
  local harness = pipelineHarness.new({vehicleId = 7})
  local spawnAdapter = require("ge/extensions/soturineChaosRandomizer/spawnApiAdapter")
  local spawnDirector = require("ge/extensions/soturineChaosRandomizer/spawnDirector")
  local playerFrame = {position = {x = 0, y = 0, z = 0}, forward = {x = 0, y = 1, z = 0}, right = {x = 1, y = 0, z = 0}}
  local counts = {plan = 0, raycast = 0}
  local saved = {}
  local function frameCopy(frame)
    return {position = util.deepCopy(frame.position), forward = util.deepCopy(frame.forward),
      right = {x = frame.forward.y, y = -frame.forward.x, z = 0}, vehicleId = 7}
  end
  local stubs = {
    cameraFrame = function() return true, {position = {x = 100, y = 100, z = 30}, forward = {x = 0, y = 1, z = 0}, right = {x = 1, y = 0, z = 0}} end,
    objectCenterFrame = function(id) if id ~= 7 then return false, "vehicle_missing" end return true, frameCopy(playerFrame) end,
    objectCenter = function(id) if id ~= 7 then return false, "vehicle_missing" end return true, util.deepCopy(playerFrame.position) end,
    raycastGround = function(position)
      counts.raycast = counts.raycast + 1
      return true, {point = {x = position.x, y = position.y, z = 0}, normal = {x = 0, y = 0, z = 1}}
    end,
    occupiedVehiclePositions = function() return true, {} end,
    vehicleDimensions = function() return {width = 2, length = 4.6, source = "actual_vehicle_bounds"} end,
  }
  for name, stub in pairs(stubs) do saved[name], spawnAdapter[name] = spawnAdapter[name], stub end
  local originalPlan = spawnDirector.plan
  spawnDirector.plan = function(...) counts.plan = counts.plan + 1; return originalPlan(...) end
  local spheres = {}
  local drawer = {}
  function drawer:drawSphere(position) spheres[#spheres + 1] = {x = position.x, y = position.y} end
  function drawer:drawLine() end
  function drawer:drawTextAdvanced() end
  local class = function() return setmetatable({}, {__call = function(_, ...) return {...} end}) end
  local previous = {debugDrawer = _G.debugDrawer, ColorF = _G.ColorF, ColorI = _G.ColorI, vec3 = _G.vec3}
  _G.debugDrawer, _G.ColorF, _G.ColorI = drawer, class(), class()
  _G.vec3 = function(x, y, z) return {x = x, y = y, z = z} end
  local ok, failure = pcall(function()
    -- Before any generation: planned slots, estimated bounds, player anchor.
    truthy(harness.main.previewLineupSpawn({mode = "Single File Ahead", formationOrigin = "automatic",
      participationMode = "player", totalVehicles = 4, headingMode = "camera", spacingMode = "automatic"}))
    local state = harness.main.requestState().racePreview
    equal(state.quality, "estimated"); equal(state.anchorMode, "player"); equal(#state.slots, 4)
    local plansAfterShow, raycastsAfterShow = counts.plan, counts.raycast
    local emittedBefore = #harness.emitted
    local function frame()
      spheres = {}
      harness.main.onPreRender()
      return spheres
    end
    local first = frame()
    equal(#first, 4)
    equal(#harness.emitted, emittedBefore, "onPreRender never emits UI state")
    -- The player drives forward and turns; the markers follow every frame.
    playerFrame.position.y = 3
    local ahead = frame()
    near(ahead[1].y, 3, 1e-6); near(ahead[2].y - first[2].y, 3, 1e-6)
    playerFrame.forward = {x = 1, y = 0, z = 0}
    local turned = frame()
    for index = 2, 4 do
      truthy(turned[index].x > 0, "Single File Ahead stays in front after a 90 degree turn")
      near(turned[index].y, 3, 1e-6)
    end
    for _ = 1, 20 do frame() end
    equal(counts.plan, plansAfterShow, "no formation planning in the render hook")
    equal(counts.raycast, raycastsAfterShow, "no ground raycasts in the render hook")
    equal(#harness.emitted, emittedBefore)
    -- Transitions are published later, from onUpdate, as one bounded Race diff.
    pipelineHarness.advance(harness, 0.05, 0.05, 1)
    local published
    for index = emittedBefore + 1, #harness.emitted do
      local event = harness.emitted[index]
      if event.name == "SoturineChaosRandomizerStateDiff" and event.payload.domain == "race" then published = event end
    end
    truthy(published, "a Race preview diff is published from onUpdate")
    equal(published.payload.payload.racePreview.state, "PREVIEW_RENDERED")
    equal(published.payload.payload.garage, nil)
    -- Hide removes the overlay in the same cycle.
    truthy(harness.main.previewLineupSpawn({previewEnabled = false}))
    equal(#frame(), 0)
    equal(harness.main.requestState().racePreview, false)
    -- Custom origin is fixed in the world.
    truthy(harness.main.previewLineupSpawn({mode = "Line", formationOrigin = "custom", customPointX = 10,
      customPointY = 10, customPointZ = 0, participationMode = "spectator", totalVehicles = 2,
      headingMode = "camera", spacingMode = "automatic"}))
    local fixed = frame()
    playerFrame.position = {x = 40, y = -40, z = 0}
    local afterMove = frame()
    for index = 1, #fixed do near(afterMove[index].x, fixed[index].x, 1e-6) end
  end)
  for _, name in ipairs({"debugDrawer", "ColorF", "ColorI", "vec3"}) do _G[name] = previous[name] end
  for name, original in pairs(saved) do spawnAdapter[name] = original end
  spawnDirector.plan = originalPlan
  truthy(ok, failure)
end

tests.v0710_race_pool_relaxes_only_variety_and_ignores_rejected_slots = function()
  local lineup = assert(raceManager.create({
    count = 4, participationMode = "spectator", preset = "Custom", episodeSeed = "V0710-POOL",
    customPolicy = {allowOfficialVehicles = false, allowModVehicles = true},
  }))
  equal(lineup.varietyRules.allowOfficialVehicles, false)
  local first, second = lineup.competitors[1], lineup.competitors[2]
  first.status, first.modelKey, first.configuration = "partial", "vivace", "yhujiobhg541974"
  first.traits = {verified = {modelKey = "vivace", configuration = "yhujiobhg541974", sourceKind = "user"}}
  first.managedHandle, first.currentVehicleId = "managed-1", 35393
  -- A rejected partial (acceptPartial=false) never constrains other slots.
  local accepted, models = raceManager.diversityReferences(lineup, second)
  equal(#accepted, 0); equal(#models, 0)
  local pool, info = raceManager.selectCandidatePool(vivaceCatalog(), lineup.varietyRules, accepted, {})
  equal(info.relaxation, "strict"); equal(#pool, 1); equal(pool[1].key, "vivace")
  -- Once slot 1 is genuinely accepted the strict pool is empty; the ladder
  -- relaxes variety only (same model, different configuration) deterministically.
  first.status = "ready"
  accepted = raceManager.diversityReferences(lineup, second)
  equal(#accepted, 1)
  pool, info = raceManager.selectCandidatePool(vivaceCatalog(), lineup.varietyRules, accepted, {})
  equal(info.relaxation, "repeated_model"); equal(info.relaxationLevel, 2)
  equal(#pool[1].configs, 4, "the accepted configuration stays excluded")
  local again = raceManager.selectCandidatePool(vivaceCatalog(), lineup.varietyRules, accepted, {})
  equal(#again[1].configs, #pool[1].configs)
  -- Rejected candidates of this slot are never offered again.
  pool = raceManager.selectCandidatePool(vivaceCatalog(), lineup.varietyRules, accepted, {
    {modelKey = "vivace", configuration = "slick104223"},
  })
  equal(#pool[1].configs, 3)
  -- Source/trailer/prop rules never relax.
  local trailers = {{key = "tanker", sourceKind = "official", isTrailer = true,
    configs = {{key = "a", modelKey = "tanker", sourceKind = "official"}}}}
  pool, info = raceManager.selectCandidatePool(trailers, lineup.varietyRules, {}, {})
  equal(#pool, 0); equal(info.relaxation, "exhausted")
  local official = raceManager.selectCandidatePool({vivaceCatalog()[2]}, lineup.varietyRules, {}, {})
  equal(#official, 0, "official vehicles stay disabled when the policy disables them")
end

tests.v0710_race_recovery_retries_then_falls_back_then_stops = function()
  local lineup = assert(raceManager.create({count = 2, participationMode = "spectator",
    preset = "Balanced", episodeSeed = "V0710-RECOVERY"}))
  local competitor = assert(raceManager.nextCompetitor(lineup))
  local rejected = {success = true, details = {terminalOutcome = "COMPLETED_WITH_WARNING",
    potentiallyUndrivable = true, safety = {drivability = "UNDRIVABLE"},
    verifiedTraits = {modelKey = "vivace", configuration = "a", sourceKind = "official", vehicleClass = "Car"},
    model = "vivace", configuration = "a"}}
  local function fail(result)
    truthy(raceManager.record(lineup, competitor.index, result, nil, competitor.targetGeneration))
    return raceManager.planRecovery(lineup, competitor.index)
  end
  equal(fail(rejected), "retry", "a policy rejection retries automatically")
  equal(competitor.rejectedCandidates[1].modelKey, "vivace")
  truthy(raceManager.resolveFailure(lineup, competitor.index, "retry", {automatic = true}))
  equal(competitor.status, "planned"); equal(competitor.recoveryLog[1].automatic, true)
  equal(competitor.recoveryLog[1].originalFailure, "policy_rejected")
  for _ = 2, lineup.maxAttemptsPerCompetitor do
    competitor = assert(raceManager.nextCompetitor(lineup))
    local action = fail({success = false, code = "spawn_failed", message = "fixture"})
    if competitor.attemptCount < lineup.maxAttemptsPerCompetitor then
      equal(action, "retry"); raceManager.resolveFailure(lineup, competitor.index, action, {automatic = true})
    else
      equal(action, "fallback", "attempt budget exhausted falls back to verified official")
      raceManager.resolveFailure(lineup, competitor.index, action, {automatic = true})
      truthy(competitor.forceOfficialFallback and competitor.officialFallbackUsed)
    end
  end
  competitor = assert(raceManager.nextCompetitor(lineup))
  equal(fail({success = false, code = "spawn_failed"}), nil, "recovery is bounded")
  -- An empty pool skips pointless retries; without official vehicles it is terminal.
  local custom = assert(raceManager.create({count = 2, participationMode = "spectator", preset = "Custom",
    episodeSeed = "V0710-EMPTY", customPolicy = {allowOfficialVehicles = false}}))
  local slot = assert(raceManager.nextCompetitor(custom))
  raceManager.record(custom, slot.index, {success = false, code = "no_eligible_vehicles"}, nil, slot.targetGeneration)
  equal(raceManager.planRecovery(custom, slot.index), nil)
  local balanced = assert(raceManager.create({count = 2, participationMode = "spectator", preset = "Balanced",
    episodeSeed = "V0710-EMPTY-B"}))
  slot = assert(raceManager.nextCompetitor(balanced))
  raceManager.record(balanced, slot.index, {success = false, code = "no_eligible_vehicles"}, nil, slot.targetGeneration)
  equal(raceManager.planRecovery(balanced, slot.index), "fallback")
  -- Cancelled generation never recovers.
  raceManager.cancel(balanced, "fixture")
  equal(raceManager.planRecovery(balanced, slot.index), nil)
end

tests.v0710_managed_mutation_authorization_is_purpose_specific = function()
  local state = domainOperations.create()
  local context = assert(domainOperations.begin(state, {domain = "race", action = "fullRandom",
    operationId = "SCR-DISCARD", sourceVehicleId = 7, expectedSlot = 2}))
  truthy(domainOperations.acceptVehicle(state, context, 40, "race_competitor", 7))
  local expected = {operationId = context.operationId, generation = context.generation}
  -- Cleanup/placement/replacement require an accepted slot and keep stable codes.
  truthy(domainOperations.authorizeCleanup(state, 40, expected))
  truthy(domainOperations.authorizePlacement(state, 40, expected))
  truthy(domainOperations.authorizeReplacement(state, 40, expected))
  local _, placementReason = domainOperations.authorizePlacement(state, 99, expected)
  equal(placementReason, "race_placement_ownership_unproven")
  -- Discard requires the exact producing operation and revokes acceptance.
  local denied, deniedReason = domainOperations.authorizeDiscard(state, 40, {operationId = context.operationId})
  equal(denied, false); equal(deniedReason, "race_discard_operation_mismatch")
  equal(domainOperations.authorizeDiscard(state, 40, {operationId = "OTHER", generation = context.generation}), false)
  truthy(domainOperations.authorizeDiscard(state, 40, expected))
  equal(domainOperations.ownership(state, 40).accepted, false)
  local _, cleanupReason = domainOperations.authorizeCleanup(state, 40, expected)
  equal(cleanupReason, "race_cleanup_ownership_unproven", "a discarded candidate is never cleaned as a slot")
  truthy(domainOperations.markOrphan(state, 40, "race_candidate_rejected_by_policy"))
end

tests.v0710_custom_preset_owns_its_policy_and_fixed_presets_are_templates = function()
  local balanced = raceManager.presetOptions("Balanced", {allowOfficialVehicles = false, acceptPartial = true})
  equal(balanced.allowOfficialVehicles, true, "fixed presets ignore stray policy fields")
  equal(balanced.acceptPartial, false); equal(balanced.contentFilter, "everything")
  local customPolicy = {allowOfficialVehicles = false, acceptPartial = true, maximumSameFamily = 99}
  local custom = raceManager.presetOptions("Custom", {customPolicy = customPolicy, chaos = 40})
  equal(custom.allowOfficialVehicles, false); equal(custom.acceptPartial, true)
  equal(custom.maximumSameFamily, 32, "custom policy values are bounded")
  equal(custom.contentFilter, "everything", "global content filter never narrows a Race")
  equal(custom.chaos, 40); equal(custom.customPolicy, nil)
  equal(raceManager.presetOptions("Custom", {allowTrailers = true}).allowTrailers, true, "legacy top-level fields")
  equal(raceManager.presetOptions("Mods Showcase", {}).contentFilter, "mods")
  for name, policy in pairs(raceManager.PRESET_POLICIES) do
    for _, field in ipairs(raceManager.POLICY_FIELDS) do
      truthy(policy[field] ~= nil, name .. " is missing policy field " .. field)
    end
  end
end

tests.v0710_race_readiness_is_canonical_and_ordered = function()
  local lineup = assert(raceManager.create({count = 4, participationMode = "spectator", episodeSeed = "V0710-READY"}))
  local registry = managedVehicleRegistry.create()
  for index, competitor in ipairs(lineup.competitors) do
    competitor.status, competitor.generationReady, competitor.drivable = "ready", true, true
    if index <= 2 then
      local entry = assert(managedVehicleRegistry.register(registry, 100 + index, {
        lineupId = lineup.id, competitorId = competitor.id, slotId = tostring(index),
        targetConfirmed = true, validated = true,
      }))
      managedVehicleRegistry.markReady(registry, entry.handle, entry.targetGeneration, {busy = false, targetConfirmed = true, validated = true})
      competitor.managedHandle, competitor.currentVehicleId = entry.handle, entry.vehicleId
    end
  end
  lineup.competitors[1].placementReady = true
  lineup.competitors[2].placementReady = false
  lineup.competitors[3].placementReady = true -- not bound: never usable
  truthy(raceManager.isAIUsable(lineup, lineup.competitors[1], registry))
  equal(raceManager.isAIUsable(lineup, lineup.competitors[2], registry), false)
  truthy(raceManager.isPlacementUsable(lineup, lineup.competitors[2], registry))
  equal(raceManager.isGenerationUsable(lineup, lineup.competitors[3]), false)
  lineup.competitors[1].status = "partial"
  equal(raceManager.isGenerationUsable(lineup, lineup.competitors[1]), false, "rejected partial is not usable")
  lineup.competitors[1].status = "ready"
  local summary = raceManager.summary(lineup)
  equal(summary.generationReady, 2); equal(summary.placementReady, 1); equal(summary.aiReady, 1)
  equal(summary.drivable, 2)
end

-- Owner finding in 0.8.0: the bar showed 100% as soon as the first of three cars was ready.
tests.v081_race_progress_is_a_share_of_all_the_cars = function()
  local lineup = {competitors = {{}, {}, {}}}
  near(raceManager.overallProgress(lineup, 1, 1), 1 / 3, 1e-9)
  near(raceManager.overallProgress(lineup, 2, 0.5), 0.5, 1e-9)
  equal(raceManager.overallProgress(lineup, 3, 1), 1)
  equal(raceManager.overallProgress(nil, nil, 0.4), 0.4)
  equal(raceManager.overallProgress(lineup, nil, 1), 1)
end

-- Owner request after 0.8.0: the lineup shows the car, not "Competitor 2".
tests.v081_cars_are_named_after_the_vehicle_until_the_player_renames_them = function()
  local contentIndex = require("ge/extensions/soturineChaosRandomizer/contentIndex")
  local index = {modelsByKey = {
    pickup = {name = "D-Series", brand = "Gavril"}, vivace = {name = "Cherrier Vivace", brand = "Cherrier"},
    box = {name = "Box", brand = ""},
  }}
  equal(contentIndex.vehicleName(index, "pickup"), "Gavril D-Series")
  equal(contentIndex.vehicleName(index, "vivace"), "Cherrier Vivace")
  equal(contentIndex.vehicleName(index, "box"), "Box")
  equal(contentIndex.vehicleName(index, "gone"), nil)
  equal(contentIndex.vehicleName({}, "pickup"), nil)

  local lineup = assert(raceManager.create({count = 4, episodeSeed = "names"}))
  equal(raceManager.nameAfterVehicle(lineup, 1, "Gavril D-Series"), true)
  equal(raceManager.nameAfterVehicle(lineup, 2, "Gavril D-Series"), true)
  lineup.competitors[3].name = "Rival"
  equal(raceManager.nameAfterVehicle(lineup, 3, "Cherrier Vivace"), false)
  equal(raceManager.nameAfterVehicle(lineup, 4, nil), false)
  equal(lineup.competitors[1].name, "Gavril D-Series")
  equal(lineup.competitors[2].name, "Gavril D-Series (2)")
  equal(lineup.competitors[3].name, "Rival")
  equal(raceManager.nameAfterVehicle(lineup, 4, string.rep("x", 200)), true)
  truthy(lineupSchema.validate(lineup))

  -- World labels: the car's name, or only the number while there is no car yet.
  local plan = {options = {}, placements = {{position = {x = 0, y = 0, z = 0}}, {position = {x = 5, y = 0, z = 0}}}}
  local fresh = assert(raceManager.create({count = 2, episodeSeed = "labels"}))
  raceManager.nameAfterVehicle(fresh, 1, "Gavril D-Series")
  local preview = racePreview.build("final_grid", plan, fresh,
    {position = {x = 0, y = 9, z = 0}, name = "Ibishu Covet"}, true)
  equal(preview.slots[1].label, "P - Ibishu Covet")
  equal(preview.slots[2].label, "1 - Gavril D-Series")
  equal(preview.slots[3].label, "2")
  raceManager.nameAfterVehicle(fresh, 2, "Hirochi Sunburst")
  racePreview.update(preview, fresh)
  equal(preview.slots[3].label, "2 - Hirochi Sunburst")
end

-- spawn.safeTeleport (0.41) looks for a free place among the other cars. It knows where
-- a car went in this same frame only if that car was teleported with a reset; without
-- one it sees the old place. Seen live: 138,577 of damage before the start.
tests.v081_cars_placed_again_nearby_never_land_on_each_other = function()
  local spawnAdapter = require("ge/extensions/soturineChaosRandomizer/spawnApiAdapter")
  local racePlacement = require("ge/extensions/soturineChaosRandomizer/racePlacement")
  local registry = managedVehicleRegistry.create(8)
  local real, known = {[201] = 0, [202] = 4, [203] = 8}, {[201] = 0, [202] = 4, [203] = 8}
  local previousSpawn = rawget(_G, "spawn")
  _G.spawn = {safeTeleport = function(vehicle, position, _, _, _, _, _, reset)
    local x, free = position.x or position[1], false
    while not free do
      free = true
      for id, other in pairs(known) do
        if id ~= vehicle.id and math.abs(other - x) < 3 then x, free = other + 3, false end
      end
    end
    real[vehicle.id] = x
    if reset then known[vehicle.id] = x end
  end}
  local run = {competitors = {}, placements = {}, requested = 3}
  for index = 1, 3 do
    local entry = assert(managedVehicleRegistry.register(registry, 200 + index, {
      competitorId = "c" .. index, targetConfirmed = true, validated = true}))
    managedVehicleRegistry.markReady(registry, entry.handle, entry.targetGeneration,
      {busy = false, targetConfirmed = true, validated = true})
    run.competitors[index] = {index = index, id = "c" .. index, managedHandle = entry.handle, currentVehicleId = 200 + index}
    -- Two metres ahead of where the row is now: each slot is under another car.
    run.placements[index] = {position = {x = index * 4 - 2, y = 0, z = 0}, forward = {x = 0, y = 1, z = 0}}
  end
  local ok, failure = pcall(S.withWorld040, {players = {0}, drivers = {[0] = 10},
    getObjectByID = function(id) return real[id] and {id = id} or nil end}, function()
    racePlacement.dispatch(run, {registry = registry, now = 0, timeout = 5,
      authorize = function(competitor) return registry.entries[competitor.managedHandle] end,
      place = spawnAdapter.placeAgain})
  end)
  _G.spawn = previousSpawn
  truthy(ok, failure)
  equal(#run.pendingBatch, 3); equal(run.failed, 0)
  for index = 1, 3 do near(real[200 + index], index * 4 - 2, 1e-9) end
end

-- Owner finding in 0.8.0: BeamNG centers the car on the slot. Measured in 0.41,
-- the reference node is 1.8 m from the center in a crew pickup, 4.8 m in a bus.
tests.v081_long_vehicles_are_planned_and_checked_by_their_center = function()
  local spawnAdapter = require("ge/extensions/soturineChaosRandomizer/spawnApiAdapter")
  local racePlacement = require("ge/extensions/soturineChaosRandomizer/racePlacement")
  local center, headed = {x = 0, y = 0}, {x = 0, y = 1, z = 0}
  local offset = 4.8
  local previous = rawget(_G, "getObjectByID")
  _G.getObjectByID = function(id)
    if id ~= 301 then return nil end
    return {
      getPosition = function() return {x = center.x, y = center.y + offset, z = 0.4} end,
      getDirectionVector = function() return headed end,
      getSpawnWorldOOBBCenterXYZ = function() return center.x, center.y, 1.1 end,
    }
  end
  local ok, failure = pcall(function()
    local registry = managedVehicleRegistry.create(4)
    local entry = assert(managedVehicleRegistry.register(registry, 301, {
      competitorId = "c1", targetConfirmed = true, validated = true}))
    managedVehicleRegistry.markReady(registry, entry.handle, entry.targetGeneration,
      {busy = false, targetConfirmed = true, validated = true})
    local competitor = {index = 1, id = "c1", managedHandle = entry.handle, currentVehicleId = 301,
      drivable = true, raceStatus = "Ready"}
    local deps = {registry = registry, now = 0, timeout = 5,
      authorize = function() return entry end,
      place = function(_, placement) center = {x = placement.position.x, y = placement.position.y}; return true end,
      exists = function() return true end, position = spawnAdapter.objectCenter,
      aiUsable = function() return true end}
    local run = {competitors = {competitor}, requested = 1,
      placements = {{position = {x = 30, y = 40, z = 0.2}, forward = headed}}}
    racePlacement.dispatch(run, deps)
    equal(competitor.raceStatus, "Ready", "moving a car must keep a status the saved Race accepts")
    for scan = 1, 2 do deps.now = scan * 0.1; racePlacement.poll(run, deps) end
    equal(run.failed, 0); equal(competitor.placementState, "placed")

    local frame = assert(raceFormationFrame.resolve(spawnAdapter, {formationOrigin = "player"},
      {playerParticipates = true, playerVehicleId = 301}))
    near(frame.position.x, 30, 1e-9); near(frame.position.y, 40, 1e-9); near(frame.position.z, 0.4, 1e-9)
  end)
  _G.getObjectByID = previous
  if not ok then error(failure, 0) end
end

tests.v0710_position_all_is_one_batch_with_parallel_readback_and_targeted_retry = function()
  local racePlacement = require("ge/extensions/soturineChaosRandomizer/racePlacement")
  local registry = managedVehicleRegistry.create(8)
  local competitors, placements, entries = {}, {}, {}
  for index = 1, 3 do
    local entry = assert(managedVehicleRegistry.register(registry, 200 + index, {
      competitorId = "c" .. index, targetConfirmed = true, validated = true,
    }))
    managedVehicleRegistry.markReady(registry, entry.handle, entry.targetGeneration,
      {busy = false, targetConfirmed = true, validated = true})
    entries[index] = entry
    competitors[index] = {index = index, id = "c" .. index, managedHandle = entry.handle,
      currentVehicleId = entry.vehicleId, drivable = true}
    placements[index] = {position = {x = index * 10, y = 0, z = 0}, forward = {x = 0, y = 1, z = 0}}
  end
  local world, placeCalls, jitter = {}, {}, 0
  local stuck = {[202] = 2} -- slot 2 ignores its first two teleports
  local deps = {
    registry = registry, now = 0, timeout = 5,
    authorize = function(competitor) return registry.entries[competitor.managedHandle] end,
    place = function(vehicleId, placement)
      placeCalls[#placeCalls + 1] = vehicleId
      if stuck[vehicleId] and stuck[vehicleId] > 0 then stuck[vehicleId] = stuck[vehicleId] - 1; return true end
      world[vehicleId] = util.deepCopy(placement.position)
      return true
    end,
    exists = function() return true end,
    position = function(vehicleId)
      local position = world[vehicleId] or {x = -500, y = 0, z = 0}
      -- Suspension settling: a few centimetres of motion must still count as settled.
      return true, {x = position.x + jitter, y = position.y, z = position.z}
    end,
    aiUsable = function(competitor) return competitor.drivable == true end,
  }
  local run = {competitors = competitors, placements = placements, requested = 3}
  racePlacement.dispatch(run, deps)
  equal(#placeCalls, 6, "one click teleports every slot in the same step, then again once all have left")
  equal(#run.pendingBatch, 3)
  for scan = 1, 3 do
    jitter = scan * 0.01; deps.now = scan * 0.1
    racePlacement.poll(run, deps)
  end
  equal(run.completed, 2, "slots 1 and 3 settle in parallel")
  equal(competitors[1].placementState, "placed"); equal(competitors[3].placementState, "placed")
  equal(competitors[2].placementState, "placing")
  deps.now = 6
  racePlacement.poll(run, deps)
  equal(#placeCalls, 7); equal(placeCalls[7], 202, "only the failed slot is retried")
  for scan = 1, 2 do deps.now = 6 + scan * 0.1; racePlacement.poll(run, deps) end
  truthy(racePlacement.finished(run))
  equal(run.failed, 0); equal(#run.spawned, 3)
  for index = 1, 3 do
    truthy(competitors[index].placementReady); truthy(competitors[index].aiReady)
    equal(registry.entries[entries[index].handle].status, "ready")
  end
  -- A slot that never arrives fails alone after one bounded retry.
  local lonely = {index = 9, id = "c9", managedHandle = entries[1].handle, currentVehicleId = 201}
  stuck[201] = 99
  local failing = {competitors = {lonely}, placements = {{position = {x = 900, y = 0, z = 0}}}, requested = 1}
  deps.now = 20
  racePlacement.dispatch(failing, deps)
  deps.now = 26; racePlacement.poll(failing, deps)
  deps.now = 32; racePlacement.poll(failing, deps)
  truthy(racePlacement.finished(failing))
  equal(failing.failed, 1); equal(failing.failures[1].reason, "placement_readback_timeout")
  equal(registry.entries[entries[1].handle].status, "ready", "a failed placement releases the vehicle")
  -- Authorization failures are reported per slot without stopping the batch.
  local denied = {competitors = {{index = 4, id = "c4"}}, placements = {{position = {x = 0, y = 0, z = 0}}}, requested = 1}
  racePlacement.dispatch(denied, util.shallowMerge(deps, {
    authorize = function() return nil, "race_placement_ownership_unproven", "placement_authority_denied" end,
  }))
  truthy(racePlacement.finished(denied))
  equal(denied.failures[1].reason, "race_placement_ownership_unproven")
end

tests.v0710_empty_map_formations_keep_their_geometry = function()
  -- Player at the origin facing +Y; flat, empty ground everywhere.
  local frame = {position = {x = 0, y = 0, z = 0}, forward = {x = 0, y = 1, z = 0}, right = {x = 1, y = 0, z = 0},
    playerForward = {x = 0, y = 1, z = 0}}
  local ground = function(position) return true, {point = {x = position.x, y = position.y, z = 0}, normal = {x = 0, y = 0, z = 1}} end
  local occupied = {{x = 0, y = 0, z = 0, radius = 4, protectedPlayer = true}}
  local dimensions = {}
  for index = 1, 3 do dimensions[index] = {width = 2, length = 4.6, source = "actual_vehicle_bounds"} end
  local function local2d(position)
    return position.x, position.y -- right = +X, forward = +Y
  end
  local function planFor(mode, count)
    local planned, reason = spawnDirector.plan(frame, {mode = mode, count = count, spacingMode = "automatic",
      vehicleDimensions = dimensions, originDimensions = {width = 2, length = 4.6}, headingMode = "player"},
      ground, occupied)
    truthy(planned, mode .. " failed: " .. tostring(reason))
    local function dump(value, depth)
      depth = depth or 0
      if type(value) ~= "table" or depth > 3 then return tostring(value) end
      local parts = {}
      for key, item in pairs(value) do parts[#parts + 1] = tostring(key) .. "=" .. dump(item, depth + 1) end
      return "{" .. table.concat(parts, ",") .. "}"
    end
    truthy(planned.planning.rigidGroupPreserved, mode .. " lost its group geometry " .. dump(planned.planning)
      .. " placements=" .. dump(planned.placements))
    truthy(not planned.planning.degraded, mode .. " degraded in an empty map")
    return planned.placements
  end
  local line = planFor("Line", 3)
  local _, lineY = local2d(line[1].position)
  local xs = {}
  for _, placement in ipairs(line) do
    local x, y = local2d(placement.position)
    near(y, lineY, 1e-6); xs[#xs + 1] = x
  end
  table.sort(xs); truthy(xs[2] - xs[1] > 2 and math.abs((xs[3] - xs[2]) - (xs[2] - xs[1])) < 1e-6, "line is evenly spaced")
  for _, mode in ipairs({"Single File Ahead", "Single File Behind"}) do
    local file = planFor(mode, 3)
    local firstX = local2d(file[1].position)
    for _, placement in ipairs(file) do
      local x, y = local2d(placement.position)
      near(x, firstX, 1e-6)
      if mode == "Single File Ahead" then truthy(y > 0, "ahead of the player") else truthy(y < 0, "behind the player") end
    end
  end
  local grid = planFor("Grid", 4)
  local rows, columns = {}, {}
  for _, placement in ipairs(grid) do
    local x, y = local2d(placement.position)
    rows[string.format("%.3f", y)] = true; columns[string.format("%.3f", x)] = true
  end
  local rowCount, columnCount = 0, 0
  for _ in pairs(rows) do rowCount = rowCount + 1 end
  for _ in pairs(columns) do columnCount = columnCount + 1 end
  truthy(rowCount >= 2 and columnCount >= 2, "grid has rows and columns")
  equal(rowCount * columnCount, 4)
end

tests.v060_spawn_heading_readback_and_ownership = function()
  local frame = {
    position = {x = 0, y = 0, z = 5}, forward = {x = 0, y = 1, z = 0}, right = {x = 1, y = 0, z = 0},
    playerForward = {x = 1, y = 0, z = 0}, roadForward = {x = -1, y = 0, z = 0},
  }
  local ground = function(position) return true, {point = {x = position.x, y = position.y, z = 0}, normal = {x = 0, y = 0, z = 1}} end
  local player = assert(spawnDirector.plan(frame, {mode = "Front", count = 1, headingMode = "player"}, ground, {}))
  near(player.placements[1].forward.x, 1, 1e-8)
  local road = assert(spawnDirector.plan(frame, {mode = "Front", count = 1, heading = "Road direction"}, ground, {}))
  near(road.placements[1].forward.x, -1, 1e-8)
  local face = assert(spawnDirector.plan(frame, {
    mode = "Right", count = 1, headingMode = "destination", destination = {x = 100, y = 0, z = 0},
  }, ground, {}))
  truthy(face.placements[1].forward.x > 0.9)
  equal(face.options.maxConcurrentLoads, 1)
  local custom = assert(spawnDirector.plan(frame, {
    mode = "Custom point", count = 4, customPoint = {x = 25, y = 35, z = 5}, headingMode = "camera",
  }, ground, {}))
  equal(#custom.placements, 1)
  equal(custom.placements[1].position.x, 25)
  local noRoad, noRoadReason = spawnDirector.plan({
    position = frame.position, forward = frame.forward, right = frame.right,
  }, {mode = "Front", count = 1, headingMode = "road"}, ground, {})
  equal(noRoad, nil); equal(noRoadReason, "road_heading_unavailable")

  local steep, steepReason = spawnDirector.plan(frame, {count = 1}, function(position)
    return true, {point = position, normal = {x = 1, y = 0, z = 0}}
  end, {})
  equal(steep, nil); equal(steepReason, "slope_too_high")

  local oldManager = core_vehicle_manager
  core_vehicle_manager = {getVehicleData = function(id)
    return {model = "model_b", config = {parts = {engine = "engine_b"}, vars = {boost = 2}, paints = {{metallic = 0.5}}}}
  end}
  local verified, state = spawnApiAdapter.verifySpawnTarget(17, "model_b", {
    parts = {engine = "engine_b"}, vars = {boost = 2}, paints = {{metallic = 0.5}},
  })
  core_vehicle_manager = oldManager
  truthy(verified)
  equal(state.vehicleId, 17)

  local registry = managedVehicleRegistry.create(2)
  local entry = assert(managedVehicleRegistry.register(registry, 17, {
    targetConfirmed = false, validated = false, modelKey = "model_b", dnaId = "dna-b",
    competitorId = "competitor-b", spawnTransform = face.placements[1],
  }))
  truthy(not managedVehicleRegistry.attachAuxiliary(registry, entry.handle, 18, {proven = false, ownerVehicleId = 17}))
  truthy(managedVehicleRegistry.attachAuxiliary(registry, entry.handle, 18, {proven = true, ownerVehicleId = 17}))
  local owner, kind = managedVehicleRegistry.findByVehicle(registry, 18)
  equal(owner.handle, entry.handle); equal(kind, "auxiliary")
  truthy(managedVehicleRegistry.setPending(registry, entry.handle, {writes = 0, timers = 0, callbacks = 0}))
  truthy(managedVehicleRegistry.markReady(registry, entry.handle, entry.targetGeneration,
    {busy = false, targetConfirmed = true, validated = true}))
  truthy(managedVehicleRegistry.readyEntry(registry, entry.handle, entry.targetGeneration))
end

tests.v060_managed_registry_rebinds_without_cross_vehicle_damage = function()
  local registry = managedVehicleRegistry.create(3)
  local first = assert(managedVehicleRegistry.register(registry, 10, {competitor = 1}))
  local second = assert(managedVehicleRegistry.register(registry, 20, {competitor = 2}))
  equal(first.status, "active")
  local loading = assert(managedVehicleRegistry.register(registry, 30,
    {competitor = 3, targetConfirmed = false, validated = false}))
  equal(loading.status, "loading")
  local loadingGeneration = loading.targetGeneration
  truthy(managedVehicleRegistry.setPending(registry, loading.handle, {writes = 1, callbacks = 1}))
  truthy(not managedVehicleRegistry.markReady(registry, loading.handle, loadingGeneration,
    {busy = false, targetConfirmed = true, validated = true}))
  truthy(managedVehicleRegistry.setPending(registry, loading.handle, {writes = 0, timers = 0, callbacks = 0}))
  truthy(managedVehicleRegistry.markReady(registry, loading.handle, loadingGeneration,
    {busy = false, targetConfirmed = true, validated = true}))
  equal(loading.status, "ready")
  local oldGeneration = first.targetGeneration
  truthy(not managedVehicleRegistry.rebind(registry, first.handle, 10, 12, oldGeneration + 1))
  equal(first.vehicleId, 10)
  truthy(managedVehicleRegistry.rebind(registry, first.handle, 10, 11))
  truthy(first.targetGeneration > oldGeneration)
  truthy(not managedVehicleRegistry.rebind(registry, first.handle, 11, 20))
  truthy(managedVehicleRegistry.destroyed(registry, 11))
  equal(registry.entries[second.handle].status, "active")
  truthy(managedVehicleRegistry.remove(registry, first.handle))
  equal(#managedVehicleRegistry.list(registry), 2)
end

tests.v061_race_presets_apply_real_policy = function()
  local balanced = raceManager.presetOptions("Balanced", {})
  equal(balanced.chaos, 65)
  truthy(balanced.protectCriticalParts and not balanced.allowMissingParts and not balanced.extremeTuning)
  truthy(not balanced.acceptPartial and balanced.acceptMetadataUncertain)
  local maximum = raceManager.presetOptions("Maximum Chaos", {})
  equal(maximum.chaos, 100)
  truthy(maximum.allowMissingParts and maximum.extremeTuning and maximum.acceptPartial)
  truthy(maximum.diversifyVehicleClasses and maximum.diversifyBodyTypes)
  local mods = raceManager.presetOptions("Mods Showcase", {})
  equal(mods.contentFilter, "mods")
  truthy(not mods.allowOfficialVehicles and mods.allowModVehicles)
  truthy(mods.protectCriticalParts and mods.acceptMetadataUncertain)
end

tests.v061_race_statuses_and_cancel_are_terminal = function()
  local lineup = assert(raceManager.create({count = 3, preset = "Balanced", episodeSeed = "v061-race"}))
  local competitor = assert(raceManager.nextCompetitor(lineup))
  equal(competitor.status, "selecting_vehicle")
  truthy(raceManager.setPhase(lineup, 1, "binding_vehicle", 0.2))
  truthy(raceManager.setPhase(lineup, 1, "randomizing", 0.6))
  truthy(raceManager.setPhase(lineup, 1, "validating", 0.9))
  truthy(raceManager.cancel(lineup, "fixture cancel"))
  truthy(not lineup.active)
  for _, entry in ipairs(lineup.competitors) do equal(entry.status, "cancelled") end
  equal(raceManager.summary(lineup).pending, 0)
end

tests.v069_race_scale_and_seed_regression_vectors = function()
  for _, count in ipairs({1, 4, 8, 12}) do
    local left = assert(raceManager.create({
      count = count, participationMode = "spectator", episodeSeed = "v069-race-scale", advancedAllowOne = true,
    }))
    local right = assert(raceManager.create({
      count = count, participationMode = "spectator", episodeSeed = "v069-race-scale", advancedAllowOne = true,
    }))
    equal(#left.competitors, count); equal(#right.competitors, count)
    local seeds = {}
    for index, competitor in ipairs(left.competitors) do
      truthy(not seeds[competitor.seed]); seeds[competitor.seed] = true
      equal(competitor.seed, right.competitors[index].seed)
      equal(competitor.selectionSeed, right.competitors[index].selectionSeed)
    end
  end
  local vectors = {
    ["v069-random-car"] = {1698095037, 1442208684, 1878000565, 1238082304},
    ["v069-scramble"] = {757961919, 900898110, 708816060, 1550568256},
    ["v069-full-random"] = {1645692281, 1644509974, 407943599, 1567907986},
    ["v069-race"] = {1968766166, 1717768295, 1902273628, 397035115},
    ["v069-dna-replay"] = {51555989, 1873081793, 27240262, 654695038},
    ["v069-pure-seed"] = {1137238290, 1652511976, 125525681, 1198779364},
  }
  for seed, expected in pairs(vectors) do
    local generator = rng.new(seed)
    for index = 1, #expected do equal(generator:nextUInt(), expected[index], seed .. " vector changed") end
  end
end

tests.v066_race_contexts_ids_partial_cancel_and_placement_are_isolated = function()
  local lineup = assert(raceManager.create({count = 4, episodeSeed = "v066-race", acceptPartial = true}))
  local identities = {}
  for index, competitor in ipairs(lineup.competitors) do
    equal(competitor.competitorId, competitor.id)
    equal(competitor.requestedIndex, index)
    truthy(not identities[competitor.id]); identities[competitor.id] = true
  end
  local registry = managedVehicleRegistry.create(8)
  for index, competitor in ipairs(lineup.competitors) do
    local entry = assert(managedVehicleRegistry.register(registry, 100 + index, {
      competitorId = competitor.id, lineupCompetitorId = competitor.id,
      modelKey = "car" .. tostring(index), targetConfirmed = true, validated = true,
    }))
    truthy(managedVehicleRegistry.markReady(registry, entry.handle, entry.targetGeneration,
      {busy = false, targetConfirmed = true, validated = true}))
    competitor.managedHandle = entry.handle
    competitor.currentVehicleId = entry.vehicleId
    competitor.status, competitor.generationReady = "ready", true
  end
  equal(#managedVehicleRegistry.list(registry), 4)
  truthy(lineupSchema.validate(lineup))
  local available = raceManager.placementAvailability(lineup, registry, false, false)
  truthy(available.available); equal(available.count, 4)
  local busy = raceManager.placementAvailability(lineup, registry, true, false)
  equal(busy.available, false); equal(busy.reason, "operation_busy")
  truthy(raceManager.reorder(lineup, 4, 1)); equal(lineup.competitors[4].position, 1)
  equal(lineup.competitors[1].position, 2)
  lineup.competitors[4].currentVehicleId = lineup.competitors[1].currentVehicleId
  equal(lineupSchema.validate(lineup), false)

  local partialLineup = assert(raceManager.create({count = 4, episodeSeed = "v066-partial", acceptPartial = true, acceptMetadataUncertain = true}))
  local first = assert(raceManager.nextCompetitor(partialLineup))
  local partialDNA = sampleDNA({id = "v066-partial-dna"})
  truthy(raceManager.record(partialLineup, first.index, {
    success = true, message = "useful partial", details = {partial = true,
      lifecycleAcceptance = {finalValidationPassed = true, busy = false, pendingWrites = 0, pendingTimers = 0, pendingCallbacks = 0},
      verifiedTraits = {sourceKind = "official", vehicleClass = "Car"}},
  }, partialDNA, first.targetGeneration))
  equal(first.status, "partial")
  local second = assert(raceManager.nextCompetitor(partialLineup)); equal(second.index, 2)
  truthy(raceManager.cancel(partialLineup, "cancelled during competitor 2 of 4"))
  equal(second.status, "cancelled"); equal(partialLineup.competitors[4].status, "cancelled")
  equal(partialLineup.active, false)
end

tests.v067_race_participation_rng_and_state_machine = function()
  local spectator = assert(raceManager.create({
    count = 4, participationMode = "spectator", episodeSeed = "v067-participation",
  }))
  equal(spectator.totalVehicles, 4); equal(spectator.aiOpponentCount, 4)
  equal(#spectator.competitors, 4); equal(spectator.settings.countSemantics, "total_vehicles")
  equal(spectator.generationState, "lineup_processing")
  local player = assert(raceManager.create({
    count = 4, participationMode = "player", episodeSeed = "v067-participation",
  }))
  equal(player.totalVehicles, 4); equal(player.aiOpponentCount, 3)
  equal(#player.competitors, 3); truthy(player.playerParticipates)
  local seeds = {}
  for _, competitor in ipairs(spectator.competitors) do
    truthy(not seeds[competitor.seed]); seeds[competitor.seed] = true
    equal(competitor.slotId, tostring(competitor.index))
    equal(competitor.derivedSeed, competitor.seed)
    equal(#competitor.ownedTemporaryIds, 0)
    equal(competitor.phase, "planned")
    equal(competitor.phaseProgress, 0)
    truthy(competitor.selectionSeed ~= competitor.mutationSeed)
    truthy(competitor.mutationSeed ~= competitor.placementSeed)
  end
  local slotThreeAttemptOne = raceManager.domainSeed(spectator, spectator.competitors[3], "operation", 1)
  local slotThreeAttemptTwo = raceManager.domainSeed(spectator, spectator.competitors[3], "operation", 2)
  truthy(slotThreeAttemptOne ~= slotThreeAttemptTwo)
  local clone = assert(raceManager.create({
    count = 4, participationMode = "spectator", episodeSeed = "v067-participation",
  }))
  equal(raceManager.domainSeed(clone, clone.competitors[3], "operation", 1), slotThreeAttemptOne)
  spectator.competitors[1].traits.verified.family = "changed"
  equal(spectator.competitors[2].traits.verified.family, nil)
  local first = assert(raceManager.nextCompetitor(spectator))
  equal(first.spawnState, "spawning"); equal(first.placementState, "staging")
  truthy(raceManager.record(spectator, 1, {success = false, message = "fixture failure"}, nil, first.targetGeneration))
  equal(first.spawnState, "failed"); equal(first.placementState, "failed")
  truthy(raceManager.resolveFailure(spectator, 1, "retry"))
  equal(first.spawnState, "planned"); equal(first.placementState, "planned")
  truthy(raceManager.cancel(spectator, "fixture cancellation"))
  equal(spectator.generationState, "lineup_cancelled")
  equal(spectator.processingState, "lineup_processing_finished")
  local summary = raceManager.summary(spectator)
  equal(summary.configuredVehicles, 4); equal(summary.plannedOpponents, 4)
  equal(summary.generated, 0); equal(summary.cancelled, 4)
  truthy(summary.overallProgress >= 0 and summary.overallProgress <= 1)
end

tests.v079_removed_race_slots_are_idempotent_and_not_counted_as_ready = function()
  local lineup = assert(raceManager.create({count = 2, episodeSeed = "v079-cleanup", acceptPartial = true}))
  local registry = managedVehicleRegistry.create(8)
  local competitor = lineup.competitors[1]
  competitor.status = "ready"
  competitor.generationReady = true
  competitor.placementReady = true
  competitor.drivable = true
  competitor.aiReady = true
  competitor.currentVehicleId = 101
  local entry = assert(managedVehicleRegistry.register(registry, 101, {
    lineupId = lineup.id, competitorId = competitor.id, lineupCompetitorId = competitor.id,
    slotId = competitor.slotId, operationId = competitor.operationId,
    generation = competitor.generation,
  }))
  competitor.managedHandle = entry.handle

  local classification = raceManager.cleanupClassification(lineup, competitor, registry, function() return true end)
  equal(classification, "BOUND_AND_OWNED")
  truthy(raceManager.markRemoved(competitor, {
    lineupId = lineup.id, managedHandle = entry.handle, vehicleId = 101,
    reason = "fixture_explicit_remove", removedAt = 123,
  }))
  truthy(raceManager.knownRemoved(competitor))
  equal(competitor.status, "removed")
  equal(competitor.currentVehicleId, nil)
  equal(competitor.managedHandle, nil)
  local repeated, repeatedReason = raceManager.markRemoved(competitor, {})
  truthy(repeated); equal(repeatedReason, "already_removed")
  equal(raceManager.cleanupClassification(lineup, competitor, registry, function() return false end), "KNOWN_REMOVED")

  local summary = raceManager.summary(lineup)
  equal(summary.ready, 0); equal(summary.generated, 0); equal(summary.removed, 1)
  equal(summary.generationReady, 0); equal(summary.placementReady, 0)
  equal(summary.drivable, 0); equal(summary.aiReady, 0)
end

tests.v072_race_slots_are_independent_at_one_four_eight_and_twelve = function()
  for _, count in ipairs({1, 4, 8, 12}) do
    local lineup = assert(raceManager.create({
      count = count, advancedAllowOne = count == 1,
      episodeSeed = "v072-scale-" .. tostring(count),
      acceptMetadataUncertain = true,
    }))
    local registry = managedVehicleRegistry.create(16)
    local vehicleIds, operationSeeds = {}, {}
    for index = 1, count do
      local competitor = assert(raceManager.nextCompetitor(lineup))
      equal(competitor.index, index)
      local operationSeed = assert(raceManager.domainSeed(lineup, competitor, "operation", 1))
      truthy(not operationSeeds[operationSeed]); operationSeeds[operationSeed] = true
      local vehicleId = count * 100 + index
      truthy(not vehicleIds[vehicleId]); vehicleIds[vehicleId] = true
      local dna = sampleDNA({id = "v072-dna-" .. tostring(count) .. "-" .. tostring(index)})
      truthy(raceManager.record(lineup, index, {
        success = true, message = "ready", details = {
          model = dna.final.modelKey, configuration = "base_" .. tostring(index),
          lifecycleAcceptance = {
            finalValidationPassed = true, busy = false, pendingWrites = 0,
            pendingTimers = 0, pendingCallbacks = 0,
          },
          verifiedTraits = {sourceKind = "official", vehicleClass = "Car"},
        },
      }, dna, competitor.targetGeneration))
      local entry = assert(managedVehicleRegistry.register(registry, vehicleId, {
        competitorId = competitor.id, lineupCompetitorId = competitor.id,
        modelKey = dna.final.modelKey, targetConfirmed = true, validated = true,
      }))
      truthy(managedVehicleRegistry.markReady(registry, entry.handle, entry.targetGeneration, {
        busy = false, targetConfirmed = true, validated = true,
      }))
      competitor.managedHandle = entry.handle
      competitor.currentVehicleId = vehicleId
      competitor.spawnState = "spawned_and_retained"
      competitor.placementState = "staged"
    end
    equal(#managedVehicleRegistry.list(registry), count)
    truthy(lineupSchema.validate(lineup, {allowOne = count == 1}))
    equal(raceManager.placementAvailability(lineup, registry, false, false).count, count)
  end
end

tests.v072_race_failure_retry_and_stale_callbacks_preserve_other_slots = function()
  local lineup = assert(raceManager.create({
    count = 4, episodeSeed = "v072-failure", maxAttemptsPerCompetitor = 3,
    acceptMetadataUncertain = true,
  }))
  local first = assert(raceManager.nextCompetitor(lineup))
  local firstDNA = sampleDNA({id = "v072-first"})
  truthy(raceManager.record(lineup, 1, {
    success = true, message = "ready", details = {
      lifecycleAcceptance = {finalValidationPassed = true, busy = false,
        pendingWrites = 0, pendingTimers = 0, pendingCallbacks = 0},
      verifiedTraits = {sourceKind = "official", vehicleClass = "Car"},
    },
  }, firstDNA, first.targetGeneration))
  first.currentVehicleId = 701
  first.spawnState = "spawned_and_retained"
  local preservedFirst = util.deepCopy(first)

  local second = assert(raceManager.nextCompetitor(lineup))
  local staleSnapshot = util.deepCopy(second)
  local staleOk, staleReason = raceManager.record(
    lineup, 2, {success = true}, nil, second.targetGeneration + 1
  )
  equal(staleOk, false); equal(staleReason, "stale_callback_ignored")
  truthy(util.deepEqual(second, staleSnapshot))
  truthy(raceManager.record(lineup, 2, {
    success = false, message = "slot two failed", details = {},
  }, nil, second.targetGeneration))
  equal(second.status, "failed")
  truthy(util.deepEqual(first, preservedFirst))

  local seedAttemptOne = raceManager.domainSeed(lineup, second, "operation", 1)
  truthy(raceManager.resolveFailure(lineup, 2, "retry"))
  local retried = assert(raceManager.nextCompetitor(lineup))
  equal(retried.index, 2)
  local seedAttemptTwo = raceManager.domainSeed(lineup, retried, "operation", 2)
  truthy(seedAttemptOne ~= seedAttemptTwo)
  truthy(raceManager.record(lineup, 2, {
    success = false, message = "slot two failed again", details = {},
  }, nil, retried.targetGeneration))
  truthy(raceManager.resolveFailure(lineup, 2, "retry"))
  local thirdAttempt = assert(raceManager.nextCompetitor(lineup))
  truthy(raceManager.record(lineup, 2, {
    success = false, message = "slot two final bounded failure", details = {},
  }, nil, thirdAttempt.targetGeneration))
  local retryOk, retryReason = raceManager.resolveFailure(lineup, 2, "retry")
  equal(retryOk, false); equal(retryReason, "lineup_attempt_limit")
  truthy(util.deepEqual(first, preservedFirst))
end

tests.v074_race_previews_are_read_only_structured_and_generation_scoped = function()
  local worldMutations = {spawn = 0, delete = 0, focus = 0, physics = 0}
  local plan = {
    options = {
      mode = "Grid", requestedMode = "Grid", headingMode = "road",
      spacingMode = "automatic", resolvedLateralSpacing = 3.25,
      resolvedLongitudinalSpacing = 6.5, safetyMargin = 1.75,
      spawnVehicle = function() worldMutations.spawn = worldMutations.spawn + 1 end,
      deleteVehicle = function() worldMutations.delete = worldMutations.delete + 1 end,
      enterVehicle = function() worldMutations.focus = worldMutations.focus + 1 end,
      setPhysics = function() worldMutations.physics = worldMutations.physics + 1 end,
    },
    placements = {
      {position = {x = 10, y = 20, z = 1}, forward = {x = 1, y = 0, z = 0}, normal = {x = 0, y = 0, z = 1}},
      {position = {x = 10, y = 27, z = 1}, forward = {x = 1, y = 0, z = 0}, normal = {x = 0, y = 0, z = 1}},
    },
  }
  local lineup = {competitors = {
    {name = "Alpha", status = "selecting_vehicle", currentVehicleId = 101,
      previewDimensions = {width = 2.2, length = 5.1, source = "actual_vehicle_bounds"}},
    {name = "Bravo", status = "planned", currentVehicleId = 102},
  }}
  local player = {
    position = {x = 3, y = 4, z = 1}, forward = {x = 0, y = 1, z = 0},
    dimensions = {width = 2, length = 4.5, source = "actual_vehicle_bounds"}, vehicleId = 7,
  }
  local staging = racePreview.build("generation_staging", plan, lineup, player, true)
  equal(staging.kind, "staging")
  equal(staging.heading, "road")
  equal(staging.formation, "GRID")
  equal(staging.spacing.lateral, 3.25)
  equal(staging.spacing.longitudinal, 6.5)
  equal(#staging.slots, 3)
  equal(staging.slots[1].slot, 0)
  equal(staging.slots[1].visual, "player")
  equal(staging.slots[2].bounds.source, "actual_vehicle_bounds")
  equal(staging.slots[3].bounds.source, "estimated_fallback")
  equal(staging.slots[3].actualBoundsKnown, false)
  equal(staging.slots[3].groundStatus, "valid")
  equal(staging.slots[3].overlapStatus, "clear")
  truthy(not util.deepEqual(staging.slots[2].transform, staging.slots[3].transform))
  equal(util.stableValue(staging):find("vehicleId", 1, true), nil)
  equal(worldMutations.spawn + worldMutations.delete + worldMutations.focus + worldMutations.physics, 0)

  lineup.competitors[2].status = "failed"
  lineup.competitors[2].previewDimensions = {width = 2.5, length = 6, source = "actual_vehicle_bounds"}
  truthy(racePreview.update(staging, lineup))
  equal(staging.slots[3].visual, "failed")
  equal(staging.slots[3].bounds.source, "actual_vehicle_bounds")
  local placements = racePreview.placements(staging)
  equal(#placements, 3)
  equal(placements[3].visual, "failed")

  local finalGrid = racePreview.build("final_grid", plan, lineup, player, true)
  equal(finalGrid.kind, "finalGrid")
  equal(staging.kind, "staging")
  truthy(racePreview.clear(staging, "race_cancelled") ~= nil)
  equal(staging.enabled, false)
  equal(staging.clearedReason, "race_cancelled")
  equal(#staging.slots, 0)
  equal(#racePreview.placements(staging), 0)
  equal(worldMutations.spawn + worldMutations.delete + worldMutations.focus + worldMutations.physics, 0)
end

tests.v073_race_slots_cannot_reuse_accepted_physical_vehicles = function()
  local state = domainOperations.create()
  local slotOne = assert(domainOperations.begin(state, {
    domain = "race", operationId = "race-slot-1", action = "fullRandom", expectedSlot = 1,
  }))
  local oneToken = domainOperations.callbackToken(slotOne, "spawn", {expectedSlot = 1, expectedVehicleId = 41})
  truthy(domainOperations.registerCandidate(state, oneToken, 41, {created = true}))
  truthy(domainOperations.acceptVehicle(state, slotOne, 41, "race_competitor", 1))
  truthy(domainOperations.terminal(state, slotOne, "completed"))

  local slotTwo = assert(domainOperations.begin(state, {
    domain = "race", operationId = "race-slot-2", action = "fullRandom", expectedSlot = 2,
  }))
  local wrongSlot = domainOperations.callbackToken(slotTwo, "spawn", {expectedSlot = 1, expectedVehicleId = 42})
  local wrongSlotOk, wrongSlotReason = domainOperations.registerCandidate(state, wrongSlot, 42, {created = true})
  equal(wrongSlotOk, false); equal(wrongSlotReason, "callback_slot_mismatch")
  local reused = domainOperations.callbackToken(slotTwo, "spawn", {expectedSlot = 2, expectedVehicleId = 41})
  local reusedOk, reusedReason = domainOperations.registerCandidate(state, reused, 41, {created = true})
  equal(reusedOk, false); equal(reusedReason, "vehicle_owned_by_other_slot")
  equal(domainOperations.ownership(state, 41).slot, 1)
  local twoToken = domainOperations.callbackToken(slotTwo, "spawn", {expectedSlot = 2, expectedVehicleId = 42})
  truthy(domainOperations.registerCandidate(state, twoToken, 42, {created = true}))
  truthy(domainOperations.acceptVehicle(state, slotTwo, 42, "race_competitor", 1))
  equal(domainOperations.ownership(state, 42).slot, 2)
end

tests.v067_dynamic_race_formations_and_spacing = function()
  local frame = {
    position = {x = 0, y = 0, z = 5}, forward = {x = 0, y = 1, z = 0},
    right = {x = 1, y = 0, z = 0},
  }
  local ground = function(position)
    return true, {point = {x = position.x, y = position.y, z = 0}, normal = {x = 0, y = 0, z = 1}}
  end
  local dimensions = {
    {width = 2.2, length = 4.5}, {width = 3.2, length = 9},
    {width = 1.8, length = 3.8}, {width = 2.5, length = 5},
  }
  local automatic = assert(spawnDirector.plan(frame, {
    mode = "Automatic Best Fit", count = 4, spacingMode = "automatic",
    safetyMargin = 1.5, availableWidth = 18, columns = 3, vehicleDimensions = dimensions,
  }, ground, {}))
  equal(automatic.options.requestedMode, "Automatic Best Fit")
  equal(automatic.options.mode, "Staggered Grid")
  truthy(automatic.options.resolvedLateralSpacing >= 4.7)
  truthy(automatic.options.resolvedLongitudinalSpacing >= 10.5)
  equal(automatic.placements[2].dimensions.width, 3.2)
  local unknownWidth = assert(spawnDirector.plan(frame, {
    mode = "Automatic Best Fit", count = 3, spacingMode = "automatic",
    vehicleDimensions = dimensions,
  }, ground, {}))
  equal(unknownWidth.options.mode, "Single File Behind")
  equal(unknownWidth.options.fallbackReason, "available_width_unknown_single_file")
  local narrow = assert(spawnDirector.plan(frame, {
    mode = "Side-by-side Grid", count = 3, spacingMode = "automatic",
    availableWidth = 4, columns = 3, vehicleDimensions = dimensions,
  }, ground, {}))
  equal(narrow.options.mode, "Single File Behind")
  equal(narrow.options.fallbackReason, "narrow_area_single_file")
  local split = assert(spawnDirector.plan(frame, {
    mode = "Split Left and Right", count = 4, spacingMode = "manual",
    lateralSpacing = 5, longitudinalSpacing = 8,
  }, ground, {}))
  truthy(split.placements[1].position.x < 0); truthy(split.placements[2].position.x > 0)
  local ahead = assert(spawnDirector.plan(frame, {
    mode = "Single File Ahead", count = 2, longitudinalSpacing = 9,
  }, ground, {}))
  truthy(ahead.placements[2].position.y > ahead.placements[1].position.y)
end

tests.v067_race_policy_inventory_and_roundtrip = function()
  local expected = {
    "avoidDuplicateModels", "avoidDuplicateConfigurations", "avoidDuplicateFamilies",
    "maximumSameFamily", "diversifyVehicleClasses", "diversifyPropulsion",
    "diversifyDrivetrain", "diversifySource",
    "diversifyBodyTypes", "allowOfficialVehicles", "allowModVehicles",
    "allowAutomationVehicles", "allowTrailers", "allowProps", "allowHeavyMachinery",
  }
  for _, key in ipairs(expected) do truthy(raceManager.RULE_DEFAULTS[key] ~= nil, "missing policy " .. key) end
  local lineup = assert(raceManager.create({
    count = 5, participationMode = "player", preset = "Custom",
    episodeSeed = "policy-roundtrip", avoidDuplicateFamilies = true,
    maximumSameFamily = 1, diversifyPropulsion = true,
    allowOfficialVehicles = false, allowModVehicles = true,
    formation = "Split Left and Right", spacingMode = "manual",
    longitudinalSpacing = 11, lateralSpacing = 6, safetyMargin = 2,
  }))
  truthy(lineup.varietyRules.avoidDuplicateFamilies)
  equal(lineup.varietyRules.maximumSameFamily, 1)
  truthy(lineup.varietyRules.diversifyPropulsion)
  equal(lineup.settings.formation, "SPLIT_LEFT_RIGHT")
  equal(lineup.settings.longitudinalSpacing, 11)
  local imported = assert(lineupSchema.sanitizedImport(lineup))
  equal(imported.settings.participationMode, "player")
  equal(imported.settings.countSemantics, "total_vehicles")
  equal(imported.settings.formation, "SPLIT_LEFT_RIGHT")
  truthy(imported.varietyRules.avoidDuplicateFamilies)
end

tests.v075_preview_state_requires_a_rendered_frame = function()
  local plan = {
    options = {requestedMode = "Grid", safetyMargin = 1.5},
    placements = {{position = {x = 1, y = 2, z = 3}, normal = {x = 0, y = 0, z = 1}}},
  }
  local lineup = {settings = {formation = "Grid"}, competitors = {{status = "planned", name = "One"}}}
  local preview = racePreview.build("generation", plan, lineup, nil, true)
  equal(preview.state, "PREVIEW_DATA_READY")
  equal(preview.formation, "GRID")
  racePreview.recordRender(preview, false, {errorCode = "preview_debug_drawer_missing", requestedMarkerCount = 1}, 1)
  equal(preview.state, "PREVIEW_FAILED")
  equal(preview.renderer.lastErrorCode, "preview_debug_drawer_missing")
  racePreview.recordRender(preview, false, {
    requestedMarkerCount = 1, renderedMarkerCount = 0, errorCode = "fixture_renderer_error",
  }, 2)
  equal(preview.state, "PREVIEW_FAILED")
  racePreview.recordRender(preview, true, {requestedMarkerCount = 1, renderedMarkerCount = 1}, 3)
  equal(preview.state, "PREVIEW_RENDERED")
  equal(preview.renderer.lastErrorCode, nil)
  equal(preview.renderer.lastFrameAt, 3)
  truthy(racePreview.stale(preview, "generation_changed"))
  equal(preview.state, "PREVIEW_STALE")
  racePreview.clear(preview, "toggle_off")
  equal(preview.state, "PREVIEW_DISABLED")
  equal(#preview.slots, 0)
  local preferences = p2.preferences.patch(p2.preferences.defaults(), {
    race = {previewEnabled = false, formation = "Grid"},
  })
  -- The preview toggle is session UI state since v0.7.11, never a saved preference.
  equal(preferences.race.previewEnabled, nil)
  equal(preferences.race.formation, "GRID")
end

tests.v076_preview_renderer_failure_toggle_and_false_return_are_explicit = function()
  local plan = {options = {requestedMode = "GRID"}, placements = {
    {position = {x = 0, y = 0, z = 0}, normal = {x = 0, y = 0, z = 1}},
  }}
  local lineup = {settings = {formation = "GRID"}, competitors = {{status = "planned"}}}
  local preview = racePreview.build("generation", plan, lineup, nil, true)
  racePreview.recordRender(preview, false, nil, 1)
  equal(preview.state, "PREVIEW_FAILED")
  equal(preview.renderer.lastErrorCode, "preview_render_empty")
  -- A "successful" call that drew zero markers is never reported as rendered.
  racePreview.recordRender(preview, true, {requestedMarkerCount = 1, renderedMarkerCount = 0}, 2)
  equal(preview.state, "PREVIEW_FAILED")
  for cycle = 1, 50 do
    racePreview.clear(preview, "toggle_off")
    equal(preview.state, "PREVIEW_DISABLED")
    equal(#racePreview.placements(preview), 0)
    preview = racePreview.build("generation", plan, lineup, nil, true)
    equal(preview.state, "PREVIEW_DATA_READY")
  end
end

tests.v076_race_retry_attempts_are_fresh_persistent_and_stale_safe = function()
  local state = raceAttemptCoordinator.create()
  local desired = {formation = "GRID", previewOrigin = "camera", count = 4}
  local first = assert(raceAttemptCoordinator.begin(state, "preview_generation", {
    now = 1, deadlineSeconds = 10, desired = desired,
  }))
  local staleToken = assert(raceAttemptCoordinator.callbackToken(state, first, "plan_ready"))
  equal(first.generation, 1)
  truthy(raceAttemptCoordinator.finish(state, first, "failed", {
    now = 2, errorCode = "position_blocked", recoverable = true,
    retryAction = "previewRaceGeneration",
  }))
  equal(state.recoverable.preview_generation.code, "position_blocked")
  equal(state.recoverable.preview_generation.desired.formation, "GRID")
  equal(state.current.preview_generation.active, false, "failed attempt must release its transient lock")

  local second = assert(raceAttemptCoordinator.begin(state, "preview_generation", {
    now = 3, deadlineSeconds = 10, desired = desired,
  }))
  truthy(second.operationId ~= first.operationId)
  equal(second.generation, first.generation + 1)
  equal(state.recoverable.preview_generation.code, "position_blocked",
    "recoverable error stays until success or dismiss")
  local staleOk, staleReason = raceAttemptCoordinator.validateCallback(state, staleToken, true)
  equal(staleOk, false); equal(staleReason, "race_attempt_callback_stale")
  equal(second.staleCallbacksPrevented, 1)
  truthy(raceAttemptCoordinator.finish(state, second, "succeeded", {now = 4}))
  equal(state.recoverable.preview_generation, nil)

  local lineupOne = assert(raceAttemptCoordinator.begin(state, "lineup_generation", {
    now = 5, desired = {preset = "Mods Showcase"},
  }))
  truthy(raceAttemptCoordinator.finish(state, lineupOne, "failed", {
    now = 6, errorCode = "lineup_staging_unsafe", recoverable = true,
    retryAction = "createChaosLineup",
  }))
  local lineupTwo = assert(raceAttemptCoordinator.begin(state, "lineup_generation", {
    now = 7, desired = {preset = "Mods Showcase"},
  }))
  equal(lineupTwo.generation, lineupOne.generation + 1)
  equal(state.recoverable.lineup_generation.retryAction, "createChaosLineup")
  truthy(raceAttemptCoordinator.dismiss(state, "lineup_generation"))
  equal(state.recoverable.lineup_generation, nil)
end

tests.v075_race_acceptance_is_slot_local_and_terminally_immutable = function()
  local showcase = raceManager.presetOptions("Mods Showcase", {})
  truthy(showcase.acceptMetadataUncertain)
  truthy(showcase.acceptPotentiallyUndrivable)
  local lineup = assert(raceManager.create({
    count = 2, episodeSeed = "v075-terminal", preset = "Mods Showcase",
  }))
  local competitor = assert(raceManager.nextCompetitor(lineup))
  local result = {success = true, details = {
    terminalOutcome = "COMPLETED_WITH_WARNING",
    metadataUncertain = true,
    potentiallyUndrivable = true,
    verifiedTraits = {},
    safety = {runtimeIntegrity = "HEALTHY", drivability = "PARTIAL"},
    lifecycleAcceptance = {
      finalValidationPassed = true, busy = false,
      pendingWrites = 0, pendingTimers = 0, pendingCallbacks = 0,
    },
  }}
  truthy(raceManager.record(lineup, competitor.index, result, nil, competitor.targetGeneration))
  equal(competitor.status, "ready_with_warnings")
  equal(competitor.dna, nil)
  local changed, reason = raceManager.record(lineup, competitor.index,
    {success = false, code = "late_failure"}, nil, competitor.targetGeneration)
  equal(changed, false)
  equal(reason, "lineup_competitor_closed")
  equal(competitor.status, "ready_with_warnings")
end

tests.v075_lineup_persistence_and_scheduler_failures_are_contained = function()
  local lineup = assert(raceManager.create({
    count = 3, episodeSeed = "v075-scheduler", preset = "Mods Showcase",
  }))
  local library = lineupPersistence.create(4)
  local before = util.deepCopy(library)
  local invalid = util.deepCopy(lineup)
  invalid.competitors = "not-a-list"
  local failed, failureReason, unchanged = lineupPersistence.checkpoint(library, invalid)
  equal(failed, false)
  truthy(type(failureReason) == "string" and failureReason ~= "")
  truthy(util.deepEqual(library, before))
  truthy(unchanged == library)
  truthy(lineupSchema.validate(lineup))

  local saved, stored, committed = lineupPersistence.checkpoint(library, lineup)
  truthy(saved)
  truthy(stored ~= nil)
  truthy(committed ~= library)
  equal(#committed.entries, 1)
  equal(#library.entries, 0)

  local audit = raceScheduler.audit(lineup, {
    busy = false, activeOperation = false, pendingNext = false,
  })
  truthy(audit.schedule)
  equal(audit.slot, 1)
  local first = assert(raceManager.nextCompetitor(lineup))
  truthy(first.status ~= "planned")
  first.status = "randomizing"
  first.phase = "randomizing"
  local healed = raceScheduler.audit(lineup, {
    busy = false, activeOperation = false, pendingNext = false,
  })
  truthy(healed.healed)
  equal(first.status, "failed")
  equal(first.dna, nil)
  local nextSlot = assert(raceManager.nextCompetitor(lineup))
  equal(nextSlot.index, 2)
end

tests.v076_lineup_persistence_is_typed_and_scheduler_progress_is_bounded = function()
  local lineup = assert(raceManager.create({count = 3, episodeSeed = "v076-bounded"}))
  local schemaFailure = lineupPersistence.classify("lineup_schema_invalid", "schema")
  equal(schemaFailure.code, "lineup_storage_schema_validation")
  equal(schemaFailure.recoverable, false)
  local writeFailure = lineupPersistence.recordFailure(lineup,
    {code = "atomic_replace_failed"}, "write", 10)
  equal(writeFailure.code, "lineup_storage_atomic_commit")
  equal(lineup.persistence.lastCause, "atomic_replace_failed")
  equal(lineup.persistence.retryAction, "retryLineupPersistence")
  truthy(lineup.persistence.nextRetryAt > 10)
  lineupPersistence.recordSuccess(lineup, 20)
  equal(lineup.persistence.status, "saved")
  equal(lineup.persistence.lastCause, nil)

  local scheduled = raceScheduler.audit(lineup, {
    busy = false, activeOperation = false, pendingNext = false,
  })
  truthy(scheduled.schedule); equal(scheduled.slot, 1)
  local terminal
  for _ = 1, 20 do
    local audit = raceScheduler.audit(lineup, {
      busy = false, activeOperation = false, pendingNext = true,
    })
    if audit.terminal then terminal = audit; break end
  end
  truthy(terminal ~= nil, "planned idle scheduler must terminate explicitly within a bound")
  equal(terminal.reason, "lineup_scheduler_progress_exhausted")
  truthy(raceScheduler.noteDispatch(lineup))
  local afterDispatch = raceScheduler.audit(lineup, {
    busy = false, activeOperation = false, pendingNext = true,
  })
  equal(afterDispatch.terminal, nil)
end

tests.v075_formation_codes_roundtrip_at_the_runtime_boundary = function()
  local fixtures = {
    {"Automatic Best Fit", "AUTO_BEST_FIT"}, {"Grid", "GRID"},
    {"Circular / Radial", "RADIAL"}, {"Split Left and Right", "SPLIT_LEFT_RIGHT"},
  }
  for _, fixture in ipairs(fixtures) do
    equal(formationEnum.normalize(fixture[1]), fixture[2])
    equal(formationEnum.normalize(formationEnum.runtimeName(fixture[2])), fixture[2])
  end
end

tests.v077_episode_seed_intent_is_explicit_unique_and_repeatable = function()
  local first = assert(raceManager.create({count = 3, episodeSeed = "", seedIntent = "new"}))
  local second = assert(raceManager.create({count = 3, episodeSeed = "", seedIntent = "new"}))
  truthy(first.episodeSeed ~= second.episodeSeed)
  truthy(first.competitors[1].seed ~= second.competitors[1].seed)
  equal(first.seedIntent, "new")
  equal(second.seedIntent, "new")

  local explicit = assert(raceManager.create({count = 3, episodeSeed = "OWNER-SEED-X"}))
  local repeated = assert(raceManager.create({
    count = 3, episodeSeed = explicit.episodeSeed, seedIntent = "repeat",
    repeatOfLineupId = explicit.id,
  }))
  equal(explicit.episodeSeed, "OWNER-SEED-X")
  equal(repeated.episodeSeed, explicit.episodeSeed)
  equal(repeated.seedIntent, "repeat")
  equal(repeated.repeatedFromLineupId, explicit.id)
  truthy(repeated.id ~= explicit.id)
  for index = 1, 3 do
    equal(repeated.competitors[index].seed, explicit.competitors[index].seed)
    equal(repeated.competitors[index].selectionSeed, explicit.competitors[index].selectionSeed)
    equal(repeated.competitors[index].mutationSeed, explicit.competitors[index].mutationSeed)
  end

  local whitespace = assert(raceManager.create({count = 2, episodeSeed = "   "}))
  truthy(whitespace.episodeSeed ~= "")
  equal(whitespace.seedIntent, "new")

  local retryLineup = assert(raceManager.create({count = 2, episodeSeed = "RETRY-EPISODE"}))
  local retrySlot = assert(raceManager.nextCompetitor(retryLineup))
  local firstRetrySeed = raceManager.domainSeed(retryLineup, retrySlot, "operation", 1)
  retrySlot.status, retrySlot.generationClosed, retrySlot.attemptCount = "failed", true, 1
  truthy(raceManager.resolveFailure(retryLineup, 1, "retry"))
  local retried = assert(raceManager.nextCompetitor(retryLineup))
  equal(retried.seed, retrySlot.seed, "slot identity seed must remain stable across retry")
  truthy(raceManager.domainSeed(retryLineup, retried, "operation", 2) ~= firstRetrySeed,
    "retry substream must be fresh without minting a new episode")
end

tests.v077_managed_slot_binding_and_replacement_are_atomic = function()
  local registry = managedVehicleRegistry.create(4)
  local entry = assert(managedVehicleRegistry.register(registry, 10, {
    lineupId = "lineup-a", lineupCompetitorId = "slot-a", slotId = "1",
    generationId = "lineup-a", episodeSeed = "episode-a", slotSeed = "slot-seed-a",
    targetConfirmed = true, validated = true,
  }))
  entry.status = "ready"
  local duplicateSlot, duplicateSlotReason = managedVehicleRegistry.register(registry, 11, {
    lineupId = "lineup-a", lineupCompetitorId = "slot-a", slotId = "1",
  })
  equal(duplicateSlot, nil); equal(duplicateSlotReason, "managed_slot_already_bound")
  local duplicateVehicle, duplicateVehicleReason = managedVehicleRegistry.register(registry, 10, {
    lineupId = "lineup-a", lineupCompetitorId = "slot-b", slotId = "2",
  })
  equal(duplicateVehicle, nil); equal(duplicateVehicleReason, "managed_vehicle_already_bound")
  truthy(managedVehicleRegistry.matchesSlot(registry, entry.handle, {
    lineupId = "lineup-a", competitorId = "slot-a", slotId = "1", vehicleId = 10,
  }))

  local failedGeneration = assert(managedVehicleRegistry.beginGeneration(registry, entry.handle, "replacement"))
  truthy(managedVehicleRegistry.beginReplacement(registry, entry.handle, 10, 12, failedGeneration))
  equal(entry.vehicleId, 10)
  truthy(managedVehicleRegistry.abortReplacement(registry, entry.handle, failedGeneration, "fixture_failure"))
  equal(entry.vehicleId, 10)
  equal(entry.status, "ready")

  local staleGeneration = assert(managedVehicleRegistry.beginGeneration(registry, entry.handle, "replacement"))
  truthy(managedVehicleRegistry.beginReplacement(registry, entry.handle, 10, 13, staleGeneration))
  local newerGeneration = assert(managedVehicleRegistry.beginGeneration(registry, entry.handle, "replacement_retry"))
  local staleCommit, staleReason = managedVehicleRegistry.commitReplacement(registry, entry.handle, staleGeneration)
  equal(staleCommit, false); equal(staleReason, "stale_callback_ignored")
  truthy(managedVehicleRegistry.abortReplacement(registry, entry.handle, newerGeneration, "retry_reset"))
  equal(entry.vehicleId, 10)

  for cycle = 1, 20 do
    local generation = assert(managedVehicleRegistry.beginGeneration(registry, entry.handle, "replacement"))
    local candidate = 100 + cycle
    truthy(managedVehicleRegistry.beginReplacement(
      registry, entry.handle, entry.vehicleId, candidate, generation
    ))
    truthy(managedVehicleRegistry.commitReplacement(registry, entry.handle, generation))
    truthy(managedVehicleRegistry.setPending(registry, entry.handle, {
      writes = 0, timers = 0, callbacks = 0,
    }))
    truthy(managedVehicleRegistry.markReady(registry, entry.handle, generation, {
      busy = false, targetConfirmed = true, validated = true,
    }))
    equal(entry.vehicleId, candidate)
    equal(entry.concreteVehicleId, candidate)
    equal(#managedVehicleRegistry.list(registry), 1)
  end
end

tests.v077_race_cleanup_requires_exact_owned_slot_and_local_authority = function()
  local ownership = domainOperations.create()
  local context = assert(domainOperations.begin(ownership, {
    domain = "race", operationId = "race-slot-one", action = "fullRandom",
    expectedSlot = 1, createdAt = 1,
  }))
  local token = domainOperations.callbackToken(context, "spawn", {
    expectedSlot = 1, expectedVehicleId = 40,
  })
  truthy(domainOperations.registerCandidate(ownership, token, 40, {
    created = true, identity = {
      environment = "single_player", localVehicleId = 40, authority = "LOCAL",
    },
  }))
  truthy(domainOperations.acceptVehicle(ownership, context, 40, "race_competitor", 7))
  truthy(domainOperations.terminal(ownership, context, "completed", {endedAt = 2}))
  truthy(domainOperations.authorizeCleanup(ownership, 40, {
    operationId = context.operationId, generation = context.generation, slot = 1,
  }))
  local wrongSlot, wrongReason = domainOperations.authorizeCleanup(ownership, 40, {
    operationId = context.operationId, generation = context.generation, slot = 2,
  })
  equal(wrongSlot, false); equal(wrongReason, "race_cleanup_operation_mismatch")
  local unrelated, unrelatedReason = domainOperations.authorizeCleanup(ownership, 99, {})
  equal(unrelated, false); equal(unrelatedReason, "race_cleanup_ownership_unproven")
end

tests.v077_balanced_warning_policy_presets_and_readiness_axes_are_distinct = function()
  local balanced = assert(raceManager.create({count = 2, preset = "Balanced", episodeSeed = "BALANCED-WARN"}))
  local slot = assert(raceManager.nextCompetitor(balanced))
  truthy(raceManager.record(balanced, 1, {
    success = true, code = "full_random_completed_with_warning", message = "fixture warning",
    details = {
      terminalOutcome = "COMPLETED_WITH_WARNING",
      warnings = {"optional metadata missing"}, metadataUncertain = true,
      safety = {
        runtimeIntegrity = "VALID", drivability = "DRIVABLE",
        chaosAcceptance = "ACCEPT_WITH_WARNING",
        safetyReasons = {acceptance = "metadata_advisory"},
      },
      lifecycleAcceptance = {
        finalValidationPassed = true, busy = false, pendingWrites = 0,
        pendingTimers = 0, pendingCallbacks = 0,
      },
    },
  }, nil, slot.targetGeneration))
  equal(balanced.competitors[1].status, "ready_with_warnings")
  equal(balanced.competitors[1].policyDecision.decision, "ACCEPT_WITH_WARNING")
  equal(balanced.competitors[1].policyDecision.ruleId, "metadata_advisory")
  truthy(balanced.competitors[1].generationReady)
  equal(balanced.competitors[1].placementReady, false)
  equal(balanced.competitors[1].drivable, true)
  equal(balanced.competitors[1].aiReady, false)

  local maximum = raceManager.presetOptions("Maximum Chaos", {})
  truthy(maximum.extremeTuning and maximum.allowMissingParts
    and maximum.acceptPotentiallyUndrivable)
  local custom = raceManager.presetOptions("Custom", {
    preset = "Custom", chaos = 37, acceptMetadataUncertain = false,
    acceptPotentiallyUndrivable = false,
  })
  equal(custom.chaos, 37)
  equal(custom.acceptMetadataUncertain, false)
  equal(custom.acceptPotentiallyUndrivable, false)
  local modPool = raceManager.poolSummary({}, raceManager.presetOptions("Mods Showcase", {}), {})
  equal(modPool.available, false)
  equal(modPool.models, 0)
  equal(modPool.configurations, 0)
  equal(modPool.reason, "ZERO_POOL")
end

tests.v077_formation_selection_and_canonical_order_are_renderer_independent = function()
  local lineup = assert(raceManager.create({count = 4, episodeSeed = "PLACEMENT-ORDER"}))
  for index, competitor in ipairs(lineup.competitors) do
    competitor.status = "ready"
    competitor.generationReady = true
    competitor.placementReady = index == 1
    competitor.currentVehicleId = 200 + index
    competitor.managedHandle = "fixture-v077-" .. tostring(index)
  end
  local first = raceManager.placementCompetitors(lineup, {
    spawnAll = false, useNextLineupCompetitor = false,
  })
  equal(#first, 1); equal(first[1].index, 1)
  local nextSlot = raceManager.placementCompetitors(lineup, {
    spawnAll = false, useNextLineupCompetitor = true,
  })
  equal(#nextSlot, 1); equal(nextSlot[1].index, 2)
  local all = raceManager.placementCompetitors(lineup, {spawnAll = true})
  equal(#all, 4)

  truthy(raceManager.reorder(lineup, 4, 2))
  local ordered = raceManager.placementCompetitors(lineup, {spawnAll = true})
  equal(ordered[1].index, 1)
  equal(ordered[2].index, 4)
  equal(ordered[3].index, 2)
  equal(ordered[4].index, 3)
  equal(ordered[2].seed, lineup.competitors[4].seed)
  local none = raceManager.placementCompetitors({competitors = {
    {index = 1, position = 1, status = "failed"},
  }}, {spawnAll = false, useNextLineupCompetitor = true})
  equal(#none, 0)

  local summary = raceManager.summary(lineup)
  equal(summary.generationReady, 4)
  equal(summary.placementReady, 1)
  equal(summary.drivable, 0)
  equal(summary.aiReady, 0)
end

tests.v080_variety_prefers_differences_without_becoming_predictable = function()
  local function vehicle(key, class, body)
    return {key = key, sourceKind = "official", raw = {["Derby Class"] = class, ["Body Style"] = body},
      configs = {{modelKey = key, key = "base", sourceKind = "official"}}}
  end
  local rules = raceManager.presetOptions("Maximum Chaos")
  local function pool(models, previous)
    local result, seen = raceManager.filterModels(models, rules, previous), {}
    for _, model in ipairs(result) do seen[model.key] = true end
    return seen, #result
  end
  local first = {traits = {verified = {modelKey = "old", vehicleClass = "Compact", bodyType = "Sedan"}}}
  -- Few vehicles: the most different ones win, and an undocumented mod still competes.
  local seen, count = pool({vehicle("same", "Compact", "Sedan"), vehicle("other", "Truck", "Pickup"),
    vehicle("undocumented")}, {first})
  equal(count, 2); truthy(seen.other); truthy(seen.undocumented)
  -- Many vehicles and only one entirely different: it must not be a certainty.
  local models = {vehicle("unique", "Truck", "Pickup")}
  for index = 1, 12 do models[#models + 1] = vehicle("body" .. index, "Compact", "Wagon") end
  for index = 1, 12 do models[#models + 1] = vehicle("same" .. index, "Compact", "Sedan") end
  seen, count = pool(models, {first})
  equal(count, 13); truthy(seen.unique); truthy(seen.body1); equal(seen.same1, nil)
end

return tests
