-- Shared support for the Lua cases: production modules and fixture helpers.
-- Case files import only the names they use.
local S = {}
S.root = rawget(_G, "SCR_TEST_ROOT") or os.getenv("SCR_TEST_VFS_ROOT") or "."

S.configSelector = require("ge/extensions/soturineChaosRandomizer/configSelector")
S.coverageLimits = require("ge/extensions/soturineChaosRandomizer/coverageLimits")
S.slotCoverageLedger = require("ge/extensions/soturineChaosRandomizer/slotCoverageLedger")
S.treeConvergence = require("ge/extensions/soturineChaosRandomizer/treeConvergence")
S.timeSource = require("ge/extensions/soturineChaosRandomizer/timeSource")
S.candidateIsolation = require("ge/extensions/soturineChaosRandomizer/candidateIsolation")
S.baselineSemantics = require("ge/extensions/soturineChaosRandomizer/baselineSemantics")
S.coherentStateGate = require("ge/extensions/soturineChaosRandomizer/coherentStateGate")
S.criticalRepair = require("ge/extensions/soturineChaosRandomizer/criticalRepair")
S.engineFluidGuard = require("ge/extensions/soturineChaosRandomizer/engineFluidGuard")
S.adapter = require("ge/extensions/soturineChaosRandomizer/apiAdapter")
S.capabilities = require("ge/extensions/soturineChaosRandomizer/capabilities")
S.contentIndex = require("ge/extensions/soturineChaosRandomizer/contentIndex")
S.configVerification = require("ge/extensions/soturineChaosRandomizer/configVerification")
S.compatibility = require("ge/extensions/soturineChaosRandomizer/compatibility")
S.pathIdentity = require("ge/extensions/soturineChaosRandomizer/pathIdentity")
S.registryReadiness = require("ge/extensions/soturineChaosRandomizer/registryReadiness")
S.safetyGate = require("ge/extensions/soturineChaosRandomizer/safetyGate")
S.safetyModel = require("ge/extensions/soturineChaosRandomizer/runtime/safetyModel")
S.crc32 = require("ge/extensions/soturineChaosRandomizer/crc32")
S.failureAttribution = require("ge/extensions/soturineChaosRandomizer/failureAttribution")
S.energyStorageGuard = require("ge/extensions/soturineChaosRandomizer/energyStorageGuard")
S.history = require("ge/extensions/soturineChaosRandomizer/history")
S.historyTransaction = require("ge/extensions/soturineChaosRandomizer/historyTransaction")
S.lifecycle = require("ge/extensions/soturineChaosRandomizer/lifecycle")
S.mutationEngine = require("ge/extensions/soturineChaosRandomizer/mutationEngine")
S.mutationPolicy = require("ge/extensions/soturineChaosRandomizer/mutationPolicy")
S.operationState = require("ge/extensions/soturineChaosRandomizer/operationState")
S.operationContext = require("ge/extensions/soturineChaosRandomizer/runtime/operationContext")
S.domainOperations = require("ge/extensions/soturineChaosRandomizer/runtime/domainOperations")
S.cooperativeScheduler = require("ge/extensions/soturineChaosRandomizer/runtime/cooperativeScheduler")
S.stabilityLimits = require("ge/extensions/soturineChaosRandomizer/runtime/stabilityLimits")
S.progressWatchdog = require("ge/extensions/soturineChaosRandomizer/progressWatchdog")
S.operationOutcome = require("ge/extensions/soturineChaosRandomizer/operationOutcome")
S.formationEnum = require("ge/extensions/soturineChaosRandomizer/formationEnum")
S.vehicleIdentity = require("ge/extensions/soturineChaosRandomizer/vehicleIdentity")
S.paintRandomizer = require("ge/extensions/soturineChaosRandomizer/paintRandomizer")
S.paintVerification = require("ge/extensions/soturineChaosRandomizer/paintVerification")
S.partBatchRecovery = require("ge/extensions/soturineChaosRandomizer/partBatchRecovery")
S.performanceMetrics = require("ge/extensions/soturineChaosRandomizer/performanceMetrics")
S.pngValidator = require("ge/extensions/soturineChaosRandomizer/pngValidator")
S.rng = require("ge/extensions/soturineChaosRandomizer/rng")
S.settings = require("ge/extensions/soturineChaosRandomizer/settings")
S.slotScanner = require("ge/extensions/soturineChaosRandomizer/slotScanner")
S.stressRunner = require("ge/extensions/soturineChaosRandomizer/stressRunner")
S.tuningCoverageLedger = require("ge/extensions/soturineChaosRandomizer/tuningCoverageLedger")
S.tuningPipeline = require("ge/extensions/soturineChaosRandomizer/tuningPipeline")
S.transactionalJSON = require("ge/extensions/soturineChaosRandomizer/transactionalJSON")
S.userDataMigration = require("ge/extensions/soturineChaosRandomizer/userDataMigration")
S.paintCoverageLedger = require("ge/extensions/soturineChaosRandomizer/paintCoverageLedger")
S.lineupSchema = require("ge/extensions/soturineChaosRandomizer/lineupSchema")
S.raceManager = require("ge/extensions/soturineChaosRandomizer/raceManager")
S.raceFocusGuard = require("ge/extensions/soturineChaosRandomizer/raceFocusGuard")
S.racePreview = require("ge/extensions/soturineChaosRandomizer/racePreview")
S.racePreviewRenderer = require("ge/extensions/soturineChaosRandomizer/racePreviewRenderer")
S.raceFormationFrame = require("ge/extensions/soturineChaosRandomizer/raceFormationFrame")
S.raceAttemptCoordinator = require("ge/extensions/soturineChaosRandomizer/raceAttemptCoordinator")
S.raceScheduler = require("ge/extensions/soturineChaosRandomizer/raceScheduler")
S.lineupPersistence = require("ge/extensions/soturineChaosRandomizer/lineupPersistence")
S.managedVehicleRegistry = require("ge/extensions/soturineChaosRandomizer/managedVehicleRegistry")
S.spawnDirector = require("ge/extensions/soturineChaosRandomizer/spawnDirector")
S.spawnApiAdapter = require("ge/extensions/soturineChaosRandomizer/spawnApiAdapter")
S.spawnOutcome = require("ge/extensions/soturineChaosRandomizer/spawnOutcome")
S.routePlanner = require("ge/extensions/soturineChaosRandomizer/routePlanner")
S.destinationMarker = require("ge/extensions/soturineChaosRandomizer/destinationMarker")
S.aiAdapter = require("ge/extensions/soturineChaosRandomizer/aiAdapter")
S.aiDirector = require("ge/extensions/soturineChaosRandomizer/aiDirector")
S.util = require("ge/extensions/soturineChaosRandomizer/util")
S.validator = require("ge/extensions/soturineChaosRandomizer/validator")
S.vehicleDNA = require("ge/extensions/soturineChaosRandomizer/vehicleDNA")
S.vehicleDNACompatibility = require("ge/extensions/soturineChaosRandomizer/vehicleDNACompatibility")
S.vehicleDNAFingerprint = require("ge/extensions/soturineChaosRandomizer/vehicleDNAFingerprint")
S.vehicleDNAImport = require("ge/extensions/soturineChaosRandomizer/vehicleDNAImport")
S.vehicleDNANormalizer = require("ge/extensions/soturineChaosRandomizer/vehicleDNANormalizer")
S.vehicleDNAPassBudget = require("ge/extensions/soturineChaosRandomizer/vehicleDNAPassBudget")
S.vehicleDNALocks = require("ge/extensions/soturineChaosRandomizer/vehicleDNALocks")
S.vehicleDNAMutations = require("ge/extensions/soturineChaosRandomizer/vehicleDNAMutations")
S.vehicleDNACompare = require("ge/extensions/soturineChaosRandomizer/vehicleDNACompare")
S.vehicleDNAGallery = require("ge/extensions/soturineChaosRandomizer/vehicleDNAGallery")
S.vehicleDNAPackage = require("ge/extensions/soturineChaosRandomizer/vehicleDNAPackage")
S.vehicleDNARestore = require("ge/extensions/soturineChaosRandomizer/vehicleDNARestore")
S.vehicleDNASchema = require("ge/extensions/soturineChaosRandomizer/vehicleDNASchema")
S.vehicleDNAStorage = require("ge/extensions/soturineChaosRandomizer/vehicleDNAStorage")
S.vehicleRecovery = require("ge/extensions/soturineChaosRandomizer/vehicleRecovery")
S.vehicleStabilizer = require("ge/extensions/soturineChaosRandomizer/vehicleStabilizer")
S.vehicleTargetTracker = require("ge/extensions/soturineChaosRandomizer/vehicleTargetTracker")
S.fixtures = require("tests/lua/fixtures/content")
S.pipelineHarness = require("tests/lua/pipelineHarness")

local pipelineHarness = S.pipelineHarness
local util = S.util
local vehicleDNAFingerprint = S.vehicleDNAFingerprint
local vehicleDNAPackage = S.vehicleDNAPackage
local vehicleTargetTracker = S.vehicleTargetTracker

local assertionCount = 0
local builtinAssert = assert
local assert
assert = function(...)
  assertionCount = assertionCount + 1
  return builtinAssert(...)
end
local function equal(actual, expected, message)
  assertionCount = assertionCount + 1
  if actual ~= expected then
    error((message or "values differ") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual), 2)
  end
end
local function truthy(value, message)
  assertionCount = assertionCount + 1
  if not value then error(message or "expected a truthy value", 2) end
end
local function near(actual, expected, epsilon, message)
  assertionCount = assertionCount + 1
  if math.abs(actual - expected) > (epsilon or 1e-9) then
    error((message or "values are not near") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual), 2)
  end
end

S.assert, S.equal, S.truthy, S.near = assert, equal, truthy, near
S.assertionCount = function() return assertionCount end

local p1 = {
  frameBudget = require("ge/extensions/soturineChaosRandomizer/frameBudget"),
  buffers = require("ge/extensions/soturineChaosRandomizer/vehicleBufferPool"),
  iterator = require("ge/extensions/soturineChaosRandomizer/vehicleIterator"),
  dimensions = require("ge/extensions/soturineChaosRandomizer/dimensionCache"),
  registryCache = require("ge/extensions/soturineChaosRandomizer/registryCache"),
  indexer = require("ge/extensions/soturineChaosRandomizer/incrementalIndexer"),
  ui = require("ge/extensions/soturineChaosRandomizer/uiPublisher"),
  polling = require("ge/extensions/soturineChaosRandomizer/adaptivePolling"),
  aiConfirmation = require("ge/extensions/soturineChaosRandomizer/aiModeConfirmation"),
  diagnostics = require("ge/extensions/soturineChaosRandomizer/diagnostics"),
}
S.p1 = p1

local p2 = {
  protocol = require("ge/extensions/soturineChaosRandomizer/uiProtocol"),
  router = require("ge/extensions/soturineChaosRandomizer/uiCommandRouter"),
  projector = require("ge/extensions/soturineChaosRandomizer/uiStateProjector"),
  preferences = require("ge/extensions/soturineChaosRandomizer/uiPreferences"),
}
S.p2 = p2

local function scriptedGenerator(booleanValues, floatUnits)
  local booleanIndex = 0
  local floatIndex = 0
  return {
    boolean = function(self, probability)
      booleanIndex = booleanIndex + 1
      local value = booleanValues and booleanValues[booleanIndex]
      if value == nil then return (probability or 0) >= 1 end
      return value
    end,
    float = function(self, minimum, maximum)
      floatIndex = floatIndex + 1
      local unit = floatUnits and floatUnits[floatIndex] or 0.5
      return minimum + (maximum - minimum) * unit
    end,
    choice = function(self, items) return items[1] end,
  }
end
S.scriptedGenerator = scriptedGenerator

local function sampleDNA(options)
  options = options or {}
  local entry = {
    format = "SoturineVehicleDNA",
    kind = "soturineVehicleDNA",
    schemaVersion = 1,
    generatorVersion = 4,
    id = options.id or "dna-fixture",
    name = options.name or "Fixture DNA",
    createdAt = 1,
    updatedAt = 1,
    favorite = false,
    tags = {},
    environment = {
      beamNGVersion = "fixture", extensionVersion = "0.4.0-alpha.2",
      targetBeamNG = "0.38.6.0.19963", schemaVersion = 1, generatorVersion = 4,
    },
    generation = {
      generatorVersion = 4,
      operation = options.operation or "fullRandom",
      seed = "SCR4-1234-5678",
      settings = {chaos = 100},
      selectionContext = {},
      startingStateFingerprint = "scrfp1-fixture",
    },
    operation = options.operation or "fullRandom",
    seed = {display = "SCR4-1234-5678", legacy = false},
    base = {modelKey = options.modelKey or "fixture_model", configKey = "base", configPath = "/vehicles/fixture_model/base.pc"},
    final = {
      modelKey = options.modelKey or "fixture_model",
      slots = util.deepCopy(options.slots or {}),
      tuning = util.deepCopy(options.tuning or {}),
      paints = util.deepCopy(options.paints or {}),
    },
    safety = {}, warnings = {}, metrics = {}, dependencies = {}, fingerprints = {}, validation = {status = "captured"}, lineage = {},
  }
  entry.fingerprints.settings = vehicleDNAFingerprint.fingerprint(entry.generation.settings)
  entry.fingerprints.environment = vehicleDNAFingerprint.fingerprint(entry.environment)
  entry.fingerprints.base = vehicleDNAFingerprint.fingerprint(entry.base)
  entry.fingerprints.final = vehicleDNAFingerprint.fingerprint(entry.final)
  entry.fingerprints.dependencies = vehicleDNAFingerprint.fingerprint(entry.dependencies)
  return entry
end
S.sampleDNA = sampleDNA

local function refreshDNAFingerprints(entry)
  entry.fingerprints.settings = vehicleDNAFingerprint.fingerprint(entry.generation.settings)
  entry.fingerprints.environment = vehicleDNAFingerprint.fingerprint(entry.environment)
  entry.fingerprints.base = vehicleDNAFingerprint.fingerprint(entry.base)
  entry.fingerprints.final = vehicleDNAFingerprint.fingerprint(entry.final)
  entry.fingerprints.dependencies = vehicleDNAFingerprint.fingerprint(entry.dependencies or {})
  return entry
end
S.refreshDNAFingerprints = refreshDNAFingerprints

local function fullMutationPolicy(protect)
  return {
    partMutationChance = 1,
    parentMutationChance = 1,
    nestedMutationChance = 1,
    allowMissingParts = false,
    emptySlotChance = 0,
    protectCriticalParts = protect == true,
    maxMutationPasses = 5,
  }
end
S.fullMutationPolicy = fullMutationPolicy

local function decisionsByReason(decisions, reason)
  local result = {}
  for _, decision in ipairs(decisions or {}) do
    if decision.reason == reason then result[#result + 1] = decision end
  end
  return result
end
S.decisionsByReason = decisionsByReason

local function graphFixture(profile, roles, requiredRoles, missingRequired)
  return {
    profile = profile,
    roles = util.deepCopy(roles or {}),
    requiredRoles = util.deepCopy(requiredRoles or {}),
    missingRequired = util.deepCopy(missingRequired or {}),
  }
end
S.graphFixture = graphFixture

local function deepTree(depth)
  local root = {chosenPartName = "root", children = {}}
  local node = root
  for value = 1, depth do
    local key = "slot" .. value
    node.children[key] = {
      id = key, path = "/" .. string.rep("nested/", value - 1) .. key .. "/",
      chosenPartName = "part" .. value, suitablePartNames = {"part" .. value}, children = {},
    }
    node = node.children[key]
  end
  return root
end
S.deepTree = deepTree

local function be32(value)
  return string.char(math.floor(value / 16777216) % 256, math.floor(value / 65536) % 256,
    math.floor(value / 256) % 256, value % 256)
end
S.be32 = be32

local function fixturePNG(width, height)
  local function chunk(kind, data)
    return be32(#data) .. kind .. data .. be32(vehicleDNAPackage.crc32(kind .. data))
  end
  local ihdr = be32(width) .. be32(height) .. string.char(8, 6, 0, 0, 0)
  return "\137PNG\13\10\26\10" .. chunk("IHDR", ihdr) .. chunk("IDAT", "x") .. chunk("IEND", "")
end
S.fixturePNG = fixturePNG

local function fakeSHA(data)
  return string.rep(string.format("%x", #data % 16), 64)
end
S.fakeSHA = fakeSHA

local function packageFixture(includeThumbnail)
  local files = {
    ["vehicle.vdna.json"] = "{\"format\":\"SoturineVehicleDNAShare\"}",
    ["compatibility.json"] = "{\"status\":\"not_evaluated\"}",
    ["README.txt"] = "metadata only; no mods",
  }
  if includeThumbnail then files["thumbnail.png"] = fixturePNG(32, 18) end
  local records = {}
  for _, name in ipairs({"vehicle.vdna.json", "compatibility.json", "README.txt", "thumbnail.png"}) do
    if files[name] then records[#records + 1] = {name = name, bytes = #files[name], sha256 = fakeSHA(files[name])} end
  end
  files["manifest.json"] = "manifest-placeholder"
  return files, {format = "SoturineVehicleDNAPackage", packageVersion = 1, files = records}
end
S.packageFixture = packageFixture

local function alpha2Tracker(options)
  options = options or {}
  return vehicleTargetTracker.create({
    token = "alpha2-token", phase = options.phase or "spawn", modelKey = options.modelKey or "target_model",
    parts = options.parts or {}, returnedVehicleId = options.returnedVehicleId,
    originalVehicleId = options.originalVehicleId or 1, startedAt = 0, timeout = options.timeout or 3,
    stabilizer = {minimumFrames = 5, minimumScans = 2, pollInterval = 0},
  })
end
S.alpha2Tracker = alpha2Tracker

local function alpha2State(id, model, parts)
  return {vehicleId = id, modelKey = model or "target_model", configKey = "/vehicles/target_model/base.pc", parts = parts or {}}
end
S.alpha2State = alpha2State

local function driveAppliedStatesWithoutCallbacks(harness, maxSteps)
  for _ = 1, maxSteps or 160 do
    local state = harness.main.requestState()
    if not state.busy then return state end
    if harness.pendingReplacement then
      pipelineHarness.applyPendingReplacement(harness, false)
    elseif harness.pendingParts then
      harness.tree = util.deepCopy(harness.pendingParts)
      harness.pendingParts = nil
    elseif harness.pendingTuning then
      harness.tuning = util.deepCopy(harness.pendingTuning)
      harness.pendingTuning = nil
    end
    pipelineHarness.advance(harness, 0.06, harness.paused and 0 or 0.06, 1)
  end
  return harness.main.requestState()
end
S.driveAppliedStatesWithoutCallbacks = driveAppliedStatesWithoutCallbacks

-- BeamNG exposes ColorF/ColorI as LuaIntf classes: callable tables, not Lua
-- functions. v0.7.9 rejected them with type() checks and never drew a frame.
local function engineLikeBindings(options)
  options = options or {}
  local calls = {sphere = 0, line = 0, text = 0}
  local drawer = {}
  function drawer:drawSphere() calls.sphere = calls.sphere + 1 end
  function drawer:drawLine() calls.line = calls.line + 1 end
  if options.text ~= false then
    function drawer:drawTextAdvanced()
      calls.text = calls.text + 1
      if options.textThrows then error("fixture text failure") end
    end
  end
  local function class(kind)
    return setmetatable({}, {__call = function(_, ...) return {kind = kind, ...} end})
  end
  return {
    debugDrawer = drawer, ColorF = class("ColorF"), ColorI = class("ColorI"),
    vec3 = function(x, y, z) return {x = x, y = y, z = z} end,
  }, calls
end
S.engineLikeBindings = engineLikeBindings

-- Owner live failure (v0.7.9, lineup-015B3BDA): Custom with official vehicles
-- disabled left five user "vivace" configs. Slot 1 was a rejected partial yet
-- still blocked "vivace" for slots 2-3, emptying the pool with no recovery.
local function vivaceCatalog()
  local configs = {}
  for _, key in ipairs({"definitivo394544", "definitivo534967", "melhor518727", "slick104223", "yhujiobhg541974"}) do
    configs[#configs + 1] = {key = key, modelKey = "vivace", sourceKind = "user", vehicleClass = "Car"}
  end
  return {
    {key = "vivace", sourceKind = "official", configs = configs},
    {key = "pickup", sourceKind = "official", configs = {
      {key = "d15", modelKey = "pickup", sourceKind = "official", vehicleClass = "Truck"},
    }},
  }
end
S.vivaceCatalog = vivaceCatalog

-- BeamNG 0.40.4 contracts read from the installed game source:
-- core_multiseat.getPlayers(), be:getPlayerVehicleID(player),
-- gameplay_seatOccupants.getVehiclePresences(vehId) and
-- core_vehicle_configTarget.getTargetVehicleId().
local WORLD040_GLOBALS = {"be", "getObjectByID", "core_multiseat", "gameplay_seatOccupants",
  "core_vehicle_configTarget", "core_vehicle_partmgmt", "core_vehicle_manager", "spawn"}
S.WORLD040_GLOBALS = WORLD040_GLOBALS

local function withWorld040(world, callback)
  local saved = {}
  for _, name in ipairs(WORLD040_GLOBALS) do saved[name] = rawget(_G, name) end
  _G.be = {getPlayerVehicleID = function(_, player)
    if world.throwPlayerRead then error("fixture be failure") end
    return world.drivers[player] or -1
  end}
  _G.getObjectByID = world.getObjectByID or function(id)
    return world.objects and world.objects[id] or {
      getJBeamFilename = function() return id == world.walkingId and "unicycle" or "fixture_car" end,
      queueLuaCommand = function(_, command) world.commands[#world.commands + 1] = {id = id, command = command} end,
      delete = function() world.deleted[#world.deleted + 1] = id end,
    }
  end
  _G.core_multiseat = world.players and {getPlayers = function()
    if world.throwPlayers then error("fixture multiseat failure") end
    return util.deepCopy(world.players)
  end} or nil
  _G.gameplay_seatOccupants = world.presences and {getVehiclePresences = function(vehId)
    return util.deepCopy(world.presences[vehId] or {})
  end} or nil
  _G.core_vehicle_configTarget = {getTargetVehicleId = function() return world.configTarget end}
  world.commands, world.deleted = world.commands or {}, world.deleted or {}
  local ok, failure = pcall(callback)
  for _, name in ipairs(WORLD040_GLOBALS) do _G[name] = saved[name] end
  if not ok then error(failure, 0) end
end
S.withWorld040 = withWorld040

local function loadVehicleExtension(name, env)
  local chunk = assert(loadfile(S.root .. "/lua/vehicle/extensions/" .. name .. ".lua"))
  setfenv(chunk, setmetatable(env, {__index = _G}))
  return chunk()
end
S.loadVehicleExtension = loadVehicleExtension

-- A small GE + Vehicle Lua world for the AI Director. Queued commands really
-- run, against an ai table that follows the BeamNG 0.41 contracts this mod
-- relies on (lua/vehicle/ai.lua):
--   * driveUsingPath{wpTargetList} counts laps only when the list closes;
--   * driveUsingPath{script} puts the front of the car at script[1];
--   * the end of a path is announced with the onAiRouteDone GE hook.
-- Roads are a straight line of nodes "n0", "n10", ... every 10 m along x.
local function aiWorld(count)
  local aiCoordinator = require("ge/extensions/soturineChaosRandomizer/aiCoordinator")
  local managedRegistry = S.managedVehicleRegistry
  local world = {cars = {}, results = {}, published = {}, respawns = {}, occupants = {}, wall = 0}
  local saved = {}
  for _, name in ipairs({"be", "getObjectByID", "map", "vec3", "core_multiseat", "gameplay_seatOccupants"}) do
    saved[name] = {rawget(_G, name)}
  end
  local function vector(x, y, z)
    if type(x) == "table" then return {x = x.x, y = x.y, z = x.z} end
    return {x = x, y = y, z = z or 0}
  end
  local runtime = {
    time = {simulationTime = 0}, uiMode = "expanded", lineup = {current = nil},
    managedVehicles = managedRegistry.create(32),
  }
  world.runtime = runtime

  local function addCar(id, x, y)
    local car = {id = id, x = x, y = y or 0, speed = 0, commands = {}, started = 0, ai = {mode = "disabled"}}
    world.cars[id] = car
    function car.ai.setMode(mode) car.ai.mode, car.drive = mode, nil end
    function car.ai.setTargetObjectID(target) car.target = target end
    for _, name in ipairs({"setSpeed", "setSpeedMode", "setAggression", "driveInLane", "setAvoidCars"}) do
      car.ai[name] = function(value) car[name] = value end
    end
    function car.ai.driveUsingPath(arguments)
      car.ai.mode, car.drive, car.started = "manual", arguments, car.started + 1
      if arguments.script then car.x, car.y = arguments.script[1].x - 2, arguments.script[1].y end
      local targets = arguments.wpTargetList
      car.laps = targets and arguments.noOfLaps > 1 and targets[2] and targets[1] == targets[#targets]
        and arguments.noOfLaps or 1
    end
    function car.run()
      if car.silent then return end
      local queued = car.commands
      car.commands = {}
      for _, text in ipairs(queued) do
        local chunk = assert(loadstring(text))
        setfenv(chunk, setmetatable({ai = car.ai, vec3 = vector, obj = {
          getID = function() return id end,
          getFrontPosition = function() return vector(car.x + 2, car.y) end,
          getDirectionVector = function() return vector(1, 0) end,
          getDirectionVectorUp = function() return vector(0, 0, 1) end,
          queueGameEngineLua = function(_, reply)
            local ge = assert(loadstring(reply))
            setfenv(ge, {extensions = {soturineChaosRandomizer = world.ai}})
            ge()
          end,
        }}, {__index = _G}))
        chunk()
      end
    end
    -- What ai.lua does when the last node of the path is reached.
    function car.routeDone() car.speed = 0; return world.ai.onAiRouteDone(id) end
    return car
  end
  world.addCar = addCar

  function world.manage(id, name)
    local entry = assert(managedRegistry.register(runtime.managedVehicles, id, {name = name or "NPC " .. id}))
    truthy(managedRegistry.markReady(runtime.managedVehicles, entry.handle, entry.targetGeneration,
      {targetConfirmed = true, validated = true}))
    return entry.handle
  end

  world.player = 1
  _G.vec3 = vector
  _G.core_multiseat, _G.gameplay_seatOccupants = nil, nil
  _G.be = {getPlayerVehicleID = function(_, player) return player == 0 and world.player or -1 end}
  _G.getObjectByID = function(id)
    local car = world.cars[id]
    if not car then return nil end
    return {
      getID = function() return id end, getId = function() return id end,
      queueLuaCommand = function(_, text) car.commands[#car.commands + 1] = text end,
      getPosition = function() return vector(car.x, car.y) end,
      getVelocity = function() return vector(car.speed, 0) end,
      getDirectionVector = function() return vector(1, 0) end,
    }
  end
  local function nodeX(node) return tonumber(tostring(node):match("^n(%-?%d+)$")) end
  local nodes = setmetatable({}, {__index = function(_, node)
    local x = nodeX(node)
    return x and {pos = vector(x, 0)} or nil
  end})
  _G.map = {
    getMap = function() return {nodes = nodes} end,
    findClosestRoad = function(position)
      local low = math.floor(position.x / 10) * 10
      return "n" .. low, "n" .. (low + 10), math.abs(position.y)
    end,
    getPath = function(from, to)
      local a, b, result = nodeX(from), nodeX(to), {}
      if world.unreachable and world.unreachable == to then return {} end
      for x = a, b, a <= b and 10 or -10 do result[#result + 1] = "n" .. x end
      return result
    end,
  }
  addCar(1, 500)
  for index = 1, count or 0 do addCar(9 + index, index * -10); world.manage(9 + index) end
  world.ai = aiCoordinator.create({
    runtime = runtime,
    adapter = {
      getCurrentVehicleId = function() return world.player ~= nil, world.player end,
      isPlayerCharacter = function() return world.onFoot == true end,
    },
    setResult = function(ok, code, _, details) world.results[#world.results + 1] = {ok = ok, code = code, details = details} end,
    publishState = function() world.fullPublishes = (world.fullPublishes or 0) + 1 end,
    publishRace = function(sections) world.published[#world.published + 1] = sections end,
    respawnManagedVehicle = function(handle)
      world.respawns[#world.respawns + 1] = handle
      return world.onRespawn and world.onRespawn(handle) or false
    end,
  })
  function world.last() return world.results[#world.results] or {} end
  function world.entry(id)
    for _, entry in pairs(runtime.aiDirector.entries) do if entry.vehicleId == id then return entry end end
  end
  function world.status(id) local entry = world.entry(id); return entry and entry.status, entry and entry.reason end
  -- One frame of 0.1 s; a paused game neither advances time nor runs vehicles.
  function world.step(frames)
    for _ = 1, frames or 1 do
      if not world.paused then
        runtime.time.simulationTime = runtime.time.simulationTime + 0.1
        for _, car in pairs(world.cars) do car.run() end
      end
      world.ai.update()
    end
  end
  function world.drive(id, x, speed) local car = world.cars[id]; car.x, car.speed = x, speed or 15; world.step(12) end
  function world.close() for name, value in pairs(saved) do _G[name] = value[1] end end
  return world
end

-- Runs a case in a fresh AI world and always restores the host globals.
local function withAIWorld(count, callback)
  local world = aiWorld(count)
  local ok, failure = pcall(callback, world)
  world.close()
  if not ok then error(failure, 0) end
end
S.withAIWorld = withAIWorld

return S
