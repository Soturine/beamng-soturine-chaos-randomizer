local S = require("tests/lua/support")
local near = S.near
local timeSource = S.timeSource
local adapter = S.adapter
local aiAdapter = S.aiAdapter
local assert = S.assert
local capabilities = S.capabilities
local compatibility = S.compatibility
local equal = S.equal
local spawnApiAdapter = S.spawnApiAdapter
local truthy = S.truthy
local util = S.util
local withWorld040 = S.withWorld040
local root = S.root

local tests = {}

-- The game decodes a part on every read and keeps one record for it until its file changes.
tests.v090_a_part_is_read_once_until_its_file_changes = function()
  local core = require("ge/extensions/soturineChaosRandomizer/host/core")
  local reads, records = 0, {body = {description = "Body"}, wing = {description = "Wing"}, other = {description = "Other"}}
  local originalIO, originalManager = core.jbeamIO, rawget(_G, "core_vehicle_manager")
  core.jbeamIO = {
    getAvailableParts = function() return records end,
    getPart = function(_, name)
      reads = reads + 1
      if name ~= "body" then return {partName = name, hydros = name == "wing" and {} or nil} end
      return {partName = name, slots2 = {{name = "wing", description = "A wing", allowTypes = {"wing"}, coreSlot = true}}}
    end,
  }
  core_vehicle_manager = {getVehicleData = function()
    return {ioCtx = {}, config = {partsTree = {chosenPartName = "body", path = "/", children = {
      wing = {id = "wing", path = "/wing/", chosenPartName = "wing", suitablePartNames = {"wing", "other"}, children = {}},
    }}}, vdata = {}}
  end}
  local first, second, afterFirst, afterSecond, okFirst, okSecond
  local ran, failure = pcall(withWorld040, {drivers = {[0] = 7}}, function()
    okFirst, first = adapter.getCurrentSlotSnapshot(7)
    afterFirst = reads
    okSecond, second = adapter.getCurrentSlotSnapshot(7)
    afterSecond = reads
    records.wing = {description = "Wing"}
    adapter.getCurrentSlotSnapshot(7)
  end)
  core.jbeamIO, core_vehicle_manager = originalIO, originalManager
  truthy(ran, failure)
  truthy(okFirst, okFirst or first.message); truthy(okSecond)
  equal(afterFirst, 3); equal(afterSecond, 3); equal(reads, 4)
  truthy(util.deepEqual(first.metadataByPath, second.metadataByPath))
  local slot = second.metadataByPath["/wing/"]
  equal(slot.coreSlot, true); equal(slot.description, "A wing"); equal(slot.allowTypes[1], "wing")
  equal(slot.candidateMetadata.wing.roles[1], "steering"); equal(#slot.candidateMetadata.other.roles, 0)
end

tests.v090_the_interface_does_not_receive_the_parts_of_each_opponent = function()
  local registry = require("ge/extensions/soturineChaosRandomizer/managedVehicleRegistry")
  local state = registry.create()
  registry.register(state, 9, {name = "Car", config = {partsTree = {}}, spawnTransform = {x = 1}})
  local public = registry.publicList(state)[1]
  equal(public.metadata, nil); equal(public.lastKnownState, nil)
  equal(public.name, "Car"); equal(public.vehicleId, 9)
  truthy(registry.list(state)[1].metadata.config)
  public.spawnTransform.x = 2
  equal(registry.list(state)[1].spawnTransform.x, 1)
  -- A car renamed in the lineup is found under its new name.
  registry.register(state, 10, {name = "Old", lineupId = "l", lineupCompetitorId = "c1"})
  equal(registry.publicList(state, {id = "l", competitors = {{id = "c1", name = "New"}}})[2].name, "New")
  equal(registry.publicList(state, {id = "other", competitors = {{id = "c1", name = "New"}}})[2].name, "Old")
end

tests.v090_copy_with_replaces_one_field_and_shares_nothing_else = function()
  local source = {key = "a", nested = {1}, configs = {1, 2, 3}}
  local configs = {4}
  local copy = util.copyWith(source, "configs", configs)
  equal(copy.configs, configs); equal(#source.configs, 3); equal(copy.key, "a")
  truthy(copy.nested ~= source.nested); equal(copy.nested[1], 1)
end

tests.adapter_rejects_false_api_result = function()
  local original = core_vehicle_partmgmt
  core_vehicle_partmgmt = {setPartsTreeConfig = function() return false end}
  local ok, err = adapter.applyPartsTree({})
  core_vehicle_partmgmt = original
  equal(ok, false)
  equal(err.code, "parts_apply_rejected")
end

tests.adapter_handles_nil_contract_explicitly = function()
  local original = core_vehicle_partmgmt
  core_vehicle_partmgmt = {setConfigVars = function() return nil end}
  local ok, result = adapter.applyTuning({value = 1})
  core_vehicle_partmgmt = original
  equal(ok, true)
  equal(result.confirmationRequired, true)
  equal(result.contract, "nil_then_event")
end

tests.adapter_preserves_thrown_api_error = function()
  local original = core_vehicle_partmgmt
  core_vehicle_partmgmt = {setConfigVars = function() error("fixture API exception") end}
  local ok, err = adapter.applyTuning({value = 1})
  core_vehicle_partmgmt = original
  equal(ok, false)
  truthy(err.context.thrown)
  truthy(err.context.detail:find("fixture API exception", 1, true) ~= nil)
end

tests.adapter_uses_phase_specific_error_code = function()
  local originalVehicles = core_vehicles
  local originalParts = core_vehicle_partmgmt
  core_vehicles = {replaceVehicle = function() return nil end}
  core_vehicle_partmgmt = {setConfigPaints = function() return false end}
  local _, vehicleError = adapter.replaceVehicle("fixture", "base")
  local _, paintError = adapter.applyPaints({})
  core_vehicles = originalVehicles
  core_vehicle_partmgmt = originalParts
  equal(vehicleError.code, "vehicle_replace_rejected")
  equal(paintError.code, "paint_apply_rejected")
end

tests.adapter_does_not_report_unconfirmed_write_as_success = function()
  local original = core_vehicle_partmgmt
  core_vehicle_partmgmt = {
    setConfigPaints = function() return nil end,
    getConfig = function() return {paints = {{baseColor = {0, 0, 0, 1}}}} end,
  }
  local ok, result = adapter.applyPaints({{baseColor = {1, 1, 1, 1}}})
  core_vehicle_partmgmt = original
  equal(ok, true)
  equal(result.confirmationRequired, true)
  equal(result.verified, false)
end

tests.adapter_passes_exact_replacement_target = function()
  local originalVehicles = core_vehicles
  local originalGetObjectByID = getObjectByID
  local target = {getID = function() return 42 end}
  local receivedTarget
  getObjectByID = function(id) if id == 42 then return target end end
  core_vehicles = {
    replaceVehicle = function(_, _, otherVehicle)
      receivedTarget = otherVehicle
      return otherVehicle
    end,
  }
  local ok, result = adapter.replaceVehicle("fixture", "base", 42)
  core_vehicles = originalVehicles
  getObjectByID = originalGetObjectByID
  truthy(ok)
  equal(receivedTarget, target)
  equal(result.vehicleId, 42)
  equal(result.requestedTargetVehicleId, 42)
end

tests.v072_adapter_mutates_background_vehicle_without_player_staging = function()
  local originalBe = be
  local originalGetObjectByID = getObjectByID
  local originalManager = core_vehicle_manager
  local originalParts = core_vehicle_partmgmt
  local playerId, enterCalls = 1, 0
  local target = {
    getID = function() return 42 end,
    getJBeamFilename = function() return "race_target" end,
  }
  local config = {
    partConfigFilename = "/vehicles/race_target/base.pc",
    partsTree = {chosenPartName = "root", children = {}},
    vars = {boost = 1},
    paints = {{baseColor = {0, 0, 0, 1}}},
  }
  be = {
    getPlayerVehicleID = function() return playerId end,
    enterVehicle = function() enterCalls = enterCalls + 1 end,
  }
  getObjectByID = function(id) if id == 42 then return target end end
  core_vehicle_manager = {
    getVehicleData = function(id)
      if id == 42 then return {config = config, vdata = {variables = {}}} end
    end,
  }
  core_vehicle_partmgmt = {
    setPartsTreeConfig = function() error("player parts API must not be used") end,
    setConfigVars = function() error("player tuning API must not be used") end,
    setConfigPaints = function() error("player paint API must not be used") end,
    setConfigOfVehicle = function(vehicle, patch)
      equal(vehicle, target)
      for key, value in pairs(patch) do config[key] = util.deepCopy(value) end
      return nil
    end,
  }
  local parts = {chosenPartName = "background", children = {}}
  truthy(adapter.applyPartsTree(parts, 42, true))
  truthy(adapter.applyTuning({boost = 2}, 42, true))
  local paintOk, paintResult = adapter.applyPaints({{baseColor = {1, 0, 0, 1}}}, 42, true)
  truthy(paintOk); truthy(paintResult.verified)
  local observedOk, observed = adapter.getVerificationState(42, true)
  truthy(observedOk)
  equal(observed.vehicleId, 42)
  equal(observed.targetRole, "background_owned")
  equal(observed.playerIndex, nil)
  equal(config.partsTree.chosenPartName, "background")
  equal(config.vars.boost, 2)
  equal(playerId, 1)
  equal(enterCalls, 0)
  be = originalBe
  getObjectByID = originalGetObjectByID
  core_vehicle_manager = originalManager
  core_vehicle_partmgmt = originalParts
end

tests.v062_adapter_reads_one_id_specific_target_snapshot = function()
  local originalBe = be
  local originalGetObjectByID = getObjectByID
  local originalManager = core_vehicle_manager
  local originalParts = core_vehicle_partmgmt
  local playerId = 42
  local managerReads = {}
  be = {getPlayerVehicleID = function() return playerId end}
  getObjectByID = function(id)
    if id == 42 then return {getJBeamFilename = function() return "target_model" end} end
  end
  core_vehicle_manager = {
    getPlayerVehicleData = function() error("global player data must not be used") end,
    getVehicleData = function(id)
      managerReads[#managerReads + 1] = id
      return {config = {
        partConfigFilename = "/vehicles/target_model/target.pc",
        partsTree = {chosenPartName = "target_body", children = {}},
        vars = {boost = 2},
        paints = {},
      }}
    end,
  }
  core_vehicle_partmgmt = {getConfig = function() error("global config must not be used") end}
  local ok, state = adapter.getVerificationState(42)
  be = originalBe
  getObjectByID = originalGetObjectByID
  core_vehicle_manager = originalManager
  core_vehicle_partmgmt = originalParts
  truthy(ok)
  equal(state.vehicleId, 42)
  equal(state.modelKey, "target_model")
  equal(state.configIdentity.key, "target")
  truthy(state.coherentTargetRead)
  equal(#managerReads, 2)
  equal(managerReads[1], 42)
  equal(managerReads[2], 42)
end

tests.v064_adapter_exposes_fresh_player_config_beside_stale_manager_bundle = function()
  local originalBe = be
  local originalGetObjectByID = getObjectByID
  local originalManager = core_vehicle_manager
  local originalParts = core_vehicle_partmgmt
  be = {getPlayerVehicleID = function() return 42 end}
  getObjectByID = function(id)
    if id == 42 then return {getJBeamFilename = function() return "target_model" end} end
  end
  core_vehicle_partmgmt = {getConfig = function()
    return {
      partConfigFilename = "/vehicles/target_model/new.pc",
      partsTree = {children = {body = {path = "/body/", chosenPartName = "body_new", children = {}}}},
      vars = {boost = 0.8}, paints = {},
    }
  end}
  core_vehicle_manager = {getVehicleData = function()
    return {config = {
      partConfigFilename = "/vehicles/target_model/old.pc",
      partsTree = {children = {body = {path = "/body/", chosenPartName = "body_old", children = {}}}},
      vars = {boost = 0.2}, paints = {},
    }}
  end}
  local ok, state = adapter.getVerificationState(nil)
  be = originalBe
  getObjectByID = originalGetObjectByID
  core_vehicle_manager = originalManager
  core_vehicle_partmgmt = originalParts
  truthy(ok)
  equal(#state.configCandidates, 2)
  equal(state.configCandidates[1].source, "player_partmgmt")
  equal(state.configCandidates[1].parts["/body/"], "body_new")
  equal(state.configCandidates[2].source, "manager_by_id")
  equal(state.configCandidates[2].parts["/body/"], "body_old")
  truthy(state.readiness.player and state.readiness.model and state.readiness.parts)
end

tests.v063_adapter_detects_id_specific_reads_independently = function()
  local originalBe = be
  local originalManager = core_vehicle_manager
  be = {getPlayerVehicleID = function() return 42 end}
  local reads = {}
  core_vehicle_manager = {
    getVehicleData = function(id)
      reads[#reads + 1] = id
      return {config = {partsTree = {children = {}}, vars = {boost = 1}}}
    end,
  }
  local ok, data = adapter.getCurrentVehicleData(42)
  local capabilities = adapter.getCapabilities()
  be = originalBe
  core_vehicle_manager = originalManager
  truthy(ok)
  truthy(type(data.config) == "table")
  equal(#reads, 1)
  equal(reads[1], 42)
  truthy(capabilities.vehicleDataById)
  truthy(not capabilities.vehicleDataByPlayer)
end

tests.v063_adapter_distinguishes_temporary_read_failure = function()
  local originalBe = be
  local originalManager = core_vehicle_manager
  be = {getPlayerVehicleID = function() return 42 end}
  core_vehicle_manager = {getVehicleData = function() return nil end}
  local ok, errorData = adapter.getCurrentVehicleData(42)
  be = originalBe
  core_vehicle_manager = originalManager
  equal(ok, false)
  equal(errorData.code, "temporarily_unreadable")
  equal(errorData.context.capabilityState, "temporarily_unreadable")
end

tests.v062_adapter_rejects_target_change_during_readback = function()
  local originalBe = be
  local originalGetObjectByID = getObjectByID
  local originalManager = core_vehicle_manager
  local idReads = 0
  be = {getPlayerVehicleID = function()
    idReads = idReads + 1
    return idReads >= 4 and 99 or 42
  end}
  getObjectByID = function(id)
    if id == 42 then return {getJBeamFilename = function() return "target_model" end} end
  end
  core_vehicle_manager = {
    getPlayerVehicleData = function() return nil end,
    getVehicleData = function()
      return {config = {partConfigFilename = "/vehicles/target_model/target.pc", partsTree = {children = {}}}}
    end,
  }
  local ok, err = adapter.getVerificationState(42)
  be = originalBe
  getObjectByID = originalGetObjectByID
  core_vehicle_manager = originalManager
  equal(ok, false)
  equal(err.code, "target_id_changed")
  equal(err.context.expectedVehicleId, 42)
  equal(err.context.currentVehicleId, 99)
end

tests.v062_adapter_rejects_write_to_wrong_player_target = function()
  local originalBe = be
  local originalParts = core_vehicle_partmgmt
  local writeCalled = false
  be = {getPlayerVehicleID = function() return 99 end}
  core_vehicle_partmgmt = {setPartsTreeConfig = function() writeCalled = true end}
  local ok, err = adapter.applyPartsTree({}, 42)
  be = originalBe
  core_vehicle_partmgmt = originalParts
  equal(ok, false)
  equal(err.code, "target_id_changed")
  truthy(not writeCalled)
end

tests.v066_known_conflicts_are_warning_only_and_never_disabled = function()
  local previousExtensions, previousFS = rawget(_G, "extensions"), rawget(_G, "FS")
  _G.extensions = {beamLR = {}, driver_assistance_angelo234 = {}}
  _G.FS = nil
  local conflicts = adapter.detectKnownConflicts()
  _G.extensions, _G.FS = previousExtensions, previousFS
  equal(#conflicts, 2)
  for _, conflict in ipairs(conflicts) do
    equal(conflict.action, "warning_only")
    equal(conflict.disabledByRandomizer, false)
    truthy(conflict.id == "beamlr" or conflict.id == "driver_assistance_angelo234")
  end
end

-- Owner finding in 0.8.0: single player was told that multiplayer sync was active.
tests.v081_the_games_own_multiplayer_modules_are_not_a_conflict = function()
  local previousExtensions, previousFS = rawget(_G, "extensions"), rawget(_G, "FS")
  _G.FS = nil
  _G.extensions = {core_settings_multiplayer = {}, gameplay_crawl_freeroamMultiplayer = {},
    gameplay_drift_multiplayer = {}, ui_router_routes_multiplayer = {}}
  local stock = adapter.detectKnownConflicts()
  local found = {}
  for _, name in ipairs({"MPCoreNetwork_beammp", "kissmp_main", "multiplayer_multiplayer"}) do
    _G.extensions = {[name] = {}}
    found[name] = adapter.detectKnownConflicts()
  end
  _G.extensions, _G.FS = previousExtensions, previousFS
  equal(#stock, 0)
  for name, conflicts in pairs(found) do equal(#conflicts, 1, name) end
end

tests.v068_compatibility_metadata_classification_is_explicit = function()
  local metadata = {primaryBeamNGTarget = "0.39", minimumBeamNGVersion = "0.38.6"}
  equal(compatibility.evaluate(metadata, "0.39.0.0").compatibilityState, "primary_target")
  equal(compatibility.evaluate(metadata, "0.38.6.0").compatibilityState, "supported_legacy")
  equal(compatibility.evaluate(metadata, "0.40.0.0").compatibilityState, "newer_unverified")
  equal(compatibility.evaluate(metadata, "0.38.5.9").compatibilityState, "older_unsupported")
  equal(compatibility.evaluate(metadata, "unknown").compatibilityState, "unknown")
  truthy(#compatibility.evaluate(metadata, "0.40.0.0").compatibilityWarnings > 0)
end

tests.v068_adapter_classifies_confirmed_low_memory_without_inventing_space_failure = function()
  local originalVehicles, originalAll = core_vehicles, getAllVehicles
  core_vehicles = {spawnNewVehicle = function() return false end}
  getAllVehicles = function() return {} end
  local ok, failure = adapter.replaceVehicle("fixture", "base")
  core_vehicles, getAllVehicles = originalVehicles, originalAll
  equal(ok, false)
  equal(failure.code, "vehicle_replace_rejected")
  equal(failure.context.spawnOutcomeReason, "DENIED_LOW_MEMORY")
  equal(failure.context.spawnTransaction.reason, "DENIED_LOW_MEMORY")
  equal(failure.context.spawnTransaction.acceptedVehicleId, nil)
end

tests.v040_split_screen_occupancy_covers_every_local_player_and_passenger = function()
  withWorld040({players = {0, 1, 2}, drivers = {[0] = 10, [1] = 42, [2] = 50},
    presences = {[60] = {{player = 2, seatId = "passenger"}}}}, function()
    local state, players = adapter.humanOccupancy(42)
    equal(state, "occupied"); equal(players[1], 1)
    -- Player 2 drives 50 but also has a seat presence in 60.
    state, players = adapter.humanOccupancy(60)
    equal(state, "occupied"); equal(players[1], 2)
    equal(adapter.humanOccupancy(77), "free")
  end)
  -- Single player 0.39 world: no multiseat or seat modules, only player 0.
  withWorld040({drivers = {[0] = 10, [1] = 42}}, function()
    equal(adapter.humanOccupancy(42), "free")
    equal(adapter.humanOccupancy(10), "occupied")
  end)
  -- Unreadable occupancy is never reported as free.
  withWorld040({players = {0, 1}, drivers = {}, throwPlayers = true}, function()
    equal(adapter.humanOccupancy(42), "unknown")
  end)
  withWorld040({drivers = {}, throwPlayerRead = true}, function()
    equal(adapter.humanOccupancy(42), "unknown")
  end)
end

tests.v040_physical_side_effects_refuse_vehicles_with_humans_aboard = function()
  local world = {players = {0, 1}, drivers = {[0] = 10, [1] = 42}}
  withWorld040(world, function()
    local deleted, reason = spawnApiAdapter.deleteVehicle(42)
    equal(deleted, false); equal(reason, "vehicle_human_occupied")
    _G.spawn = {safeTeleport = function() error("teleport must not run") end}
    local placed, placeReason = spawnApiAdapter.placeVehicle(42, {position = {x = 0, y = 0, z = 0}})
    equal(placed, false); equal(placeReason, "vehicle_human_occupied")
    local started, aiReason = aiAdapter.start(42, "Roam", {})
    equal(started, false); equal(aiReason, "vehicle_human_occupied")
    equal(#world.commands, 0)
    -- Negative control: an unoccupied managed car is still removable.
    truthy(spawnApiAdapter.deleteVehicle(77))
    equal(world.deleted[1], 77)
    equal(#world.deleted, 1)
  end)
end

tests.v040_foreign_config_target_never_redirects_player_writes = function()
  local writes = {}
  local playerCar = {getJBeamFilename = function() return "fixture_car" end, getID = function() return 42 end}
  local config = {partConfigFilename = "/vehicles/fixture_car/base.pc", partsTree = {children = {}}, vars = {}, paints = {}}
  withWorld040({players = {0, 1}, drivers = {[0] = 42, [1] = 77}, configTarget = 77,
    getObjectByID = function(id) if id == 42 then return playerCar end end}, function()
    _G.core_vehicle_manager = {getVehicleData = function(id) if id == 42 then return {config = config} end end}
    _G.core_vehicle_partmgmt = {
      getConfig = function() error("implicit read would return player 1's car") end,
      setPartsTreeConfig = function() error("implicit write would hit player 1's car") end,
      setConfigVars = function() error("implicit write would hit player 1's car") end,
      setConfigOfVehicle = function(vehicle, patch) writes[#writes + 1] = {vehicle = vehicle, patch = patch} end,
    }
    truthy(adapter.applyPartsTree({chosenPartName = "root", children = {}}, 42))
    truthy(adapter.applyTuning({boost = 1}, 42))
    equal(#writes, 2)
    equal(writes[1].vehicle, playerCar); equal(writes[2].vehicle, playerCar)
    local readOk, readError = adapter.getCurrentConfig(nil)
    equal(readOk, false); equal(readError.code, "config_target_foreign")
    local observedOk, observed = adapter.getVerificationState(42)
    truthy(observedOk)
    equal(#observed.configCandidates, 1)
    equal(observed.configCandidates[1].source, "manager_by_id")
  end)
  -- Negative control: without a foreign target the 0.39 implicit API is kept.
  local implicitWrites = 0
  withWorld040({drivers = {[0] = 42}, getObjectByID = function(id) if id == 42 then return playerCar end end}, function()
    _G.core_vehicle_partmgmt = {
      setPartsTreeConfig = function() implicitWrites = implicitWrites + 1 end,
      setConfigOfVehicle = function() error("ID-bound write is not needed") end,
    }
    truthy(adapter.applyPartsTree({chosenPartName = "root", children = {}}, 42))
  end)
  equal(implicitWrites, 1)
end

tests.v073_beamng_0394_fixture_covers_identity_failures_and_managed_ai = function()
  local path = root .. "/tests/fixtures/v0.7.3/beamng-0.39.4.json"
  local file = assert(io.open(path, "rb"))
  local fixture = file:read("*a")
  file:close()
  truthy(fixture:find('"targetBeamNG": "0.39.4"', 1, true))
  truthy(fixture:find('"registryKey": "fixture_sport_mk2.track_rwd"', 1, true))
  truthy(fixture:find('"filename": "track_awd.pc"', 1, true))
  truthy(fixture:find('"description": ""', 1, true))
  truthy(fixture:find('"spawnRefused"', 1, true))
  truthy(fixture:find('"identityDivergence"', 1, true))
  truthy(fixture:find('"reusedId"', 1, true))
  truthy(fixture:find('"driveInLane": true', 1, true))
  truthy(fixture:find('"engine_renderer_known_issue"', 1, true))
end

-- BeamNG 0.40+ (core/vehicle/manager.lua): after any spawn or respawn the
-- engine seats player 0 unless the vehicle carries autoEnterVehicle "false",
-- and clears the field afterwards.
local function engineSeating(world)
  local vehicles, seated = {}, {}
  local function vehicle(id)
    local fields = {}
    local object = {fields = fields}
    function object:getID() return id end
    function object:getJBeamFilename() return "race_target" end
    function object:setDynDataFieldbyName(name, _, value) fields[name] = value end
    function object:respawned()
      if fields.autoEnterVehicle ~= "false" then seated[#seated + 1] = id; world.playerId = id end
      fields.autoEnterVehicle = ""
    end
    vehicles[id] = object
    return object
  end
  return vehicle, vehicles, seated
end

tests.v080_background_spawn_and_respawn_never_seat_the_player = function()
  local saved = {be = be, core_vehicles = core_vehicles, core_vehicle_manager = core_vehicle_manager,
    core_vehicle_partmgmt = core_vehicle_partmgmt, getObjectByID = getObjectByID}
  local world = {playerId = 1}
  local vehicle, vehicles, seated = engineSeating(world)
  vehicle(1)
  local config = {partConfigFilename = "/vehicles/race_target/base.pc",
    partsTree = {chosenPartName = "root", children = {}}, vars = {}, paints = {}}
  be = {getPlayerVehicleID = function(_, player) return player == 0 and world.playerId or -1 end}
  getObjectByID = function(id) return vehicles[id] end
  core_vehicle_manager = {getVehicleData = function(id) return vehicles[id] and {config = config, vdata = {variables = {}}} end}
  core_vehicles = {
    spawnNewVehicle = function(_, options)
      local object = vehicle(42)
      object:setDynDataFieldbyName("autoEnterVehicle", 0, tostring(options.autoEnterVehicle ~= false))
      object:respawned()
      return object
    end,
    replaceVehicle = function() error("a new Race candidate must be spawned") end,
  }
  core_vehicle_partmgmt = {
    setPartsTreeConfig = function() end, setConfigVars = function() end, setConfigPaints = function() end,
    setConfigOfVehicle = function(object, _, respawn) if respawn then object:respawned() end end,
  }
  local ok, failure = pcall(function()
    local spawned, result = adapter.replaceVehicle("race_target", "base", nil, {
      position = {x = 1, y = 2, z = 3}, forward = {x = 0, y = 1, z = 0}}, true)
    truthy(spawned); equal(result.vehicleId, 42)
    equal(#seated, 0, "background spawn"); equal(world.playerId, 1)
    truthy(adapter.applyPartsTree({chosenPartName = "root", children = {}}, 42, true))
    equal(#seated, 0, "background parts respawn")
    truthy(adapter.applyTuning({boost = 1}, 42, true))
    equal(#seated, 0, "background tuning respawn"); equal(world.playerId, 1)

    local direct, vehicleId = spawnApiAdapter.spawnVehicle("race_target", {}, {position = {x = 0, y = 0, z = 0}})
    truthy(direct); equal(vehicleId, 42)
    equal(#seated, 0, "managed placement spawn")

    -- The player's own replacement keeps the engine default and is entered.
    truthy(adapter.replaceVehicle("race_target", "base", nil))
    equal(#seated, 1); equal(world.playerId, 42)
  end)
  for name in pairs({be = 1, core_vehicles = 1, core_vehicle_manager = 1, core_vehicle_partmgmt = 1, getObjectByID = 1}) do
    _G[name] = saved[name]
  end
  if not ok then error(failure, 0) end
end

-- Seen live: BeamNG froze for 63 s inside one frame while loading a truck and the
-- 45 s deadline of the operation expired before anything could be observed.
tests.v080_a_frozen_frame_does_not_use_up_operation_deadlines = function()
  local original, now = os.clockhp, 100
  os.clockhp = function() return now end
  adapter.beginFrame()
  local started = adapter.clock()
  now = now + 0.016; adapter.beginFrame()
  local normal = adapter.clock() - started
  now = now + 63
  local during = adapter.clock() - started
  adapter.beginFrame()
  local after = adapter.clock() - started
  for _ = 1, 120 do now = now + 0.5; adapter.beginFrame() end
  local slowFrames = adapter.clock() - started - after
  -- The per-frame time that expires deadlines must stay on that same clock.
  local clocks = timeSource.create(adapter.clock)
  for _ = 1, 40 do
    now = now + 6; adapter.beginFrame()
    timeSource.sample(clocks, 6, 0.05, 6, false, adapter.clock())
  end
  near(clocks.realMonotonicTime, adapter.clock(), 1e-6)
  os.clockhp = original
  adapter.beginFrame()
  truthy(math.abs(normal - 0.016) < 1e-9)
  truthy(during <= 1.1); truthy(after <= 1.1); truthy(after >= during)
  truthy(math.abs(slowFrames - 60) < 1e-6)
end

-- vdata.energyStorage lists only {type, name}; the tank itself is vdata.mainTank.
tests.v080_fuel_capacity_is_read_from_the_named_storage_section = function()
  local manager, object, enabled = core_vehicle_manager, getObjectByID, be
  local vehicle = {getID = function() return 42 end, getJBeamFilename = function() return "hopper" end}
  getObjectByID = function(id) return id == 42 and vehicle or nil end
  be = {getPlayerVehicleID = function() return 42 end, getPlayerVehicle = function() return vehicle end}
  core_vehicle_manager = {getVehicleData = function() return {
    config = {vars = {["$fuel"] = 60}},
    vdata = {
      variables = {["$fuel"] = {name = "$fuel", unit = "L", min = 0, max = 90, default = 90}},
      energyStorage = {{type = "fuelTank", name = "mainTank"}},
      mainTank = {energyType = "gasoline", fuelCapacity = 90, startingFuelCapacity = 60},
    },
  } end}
  local ok, snapshot = adapter.getTuningSnapshot(42)
  core_vehicle_manager, getObjectByID, be = manager, object, enabled
  truthy(ok, type(snapshot) == "table" and snapshot.code)
  local report = S.energyStorageGuard.analyze(snapshot, 0.1)
  equal(report.storages[1].capacity, 90); equal(report.storages[1].status, "confirmed"); truthy(report.confirmed)
end

tests.v080_a_hotfix_of_the_target_is_the_target = function()
  local broad = {primaryBeamNGTarget = "0.41", minimumBeamNGVersion = "0.39"}
  equal(compatibility.evaluate(broad, "0.41.0.0.332972").compatibilityState, "primary_target")
  equal(compatibility.evaluate(broad, "0.41.2.0.340000").compatibilityState, "primary_target")
  equal(compatibility.evaluate(broad, "0.42.0.0").compatibilityState, "newer_unverified")
  equal(compatibility.evaluate(broad, "0.40.6").compatibilityState, "supported_legacy")
  broad.primaryBeamNGTarget = "0.41.0"
  equal(compatibility.evaluate(broad, "0.41.2.0").compatibilityState, "newer_unverified")
end

return tests
