local util = require("ge/extensions/soturineChaosRandomizer/util")
local dnaSchema = require("ge/extensions/soturineChaosRandomizer/vehicleDNASchema")

local M = {}

M.SCHEMA_VERSION = 1
M.MIN_COMPETITORS = 2
M.MAX_COMPETITORS = 16

local STATUSES = {
  planned = true, selecting_vehicle = true, spawning_vehicle = true,
  binding_vehicle = true, randomizing = true, validating = true,
  ready = true, ready_with_warnings = true, partial = true, failed = true,
  cancelled = true, skipped = true,
  -- Accepted only while importing persisted pre-v0.7.3 data.
  Pending = true, Selecting = true, Loading = true, Randomizing = true, Verifying = true,
  Generating = true, Ready = true, ["Ready with warnings"] = true,
  Partial = true, Failed = true, Skipped = true,
  Cancelled = true,
  ["Quarantined candidate replaced"] = true, Spawned = true, Destroyed = true,
}
local LEGACY_STATUS = {
  Pending = "planned", Selecting = "selecting_vehicle", Loading = "binding_vehicle",
  Randomizing = "randomizing", Verifying = "validating", Generating = "spawning_vehicle",
  Ready = "ready", ["Ready with warnings"] = "ready_with_warnings",
  Partial = "partial", Failed = "failed", Skipped = "skipped", Cancelled = "cancelled",
  Spawned = "ready", Destroyed = "failed", ["Quarantined candidate replaced"] = "failed",
}
local LEGACY_GENERATION_STATE = {
  planning = "lineup_processing", spawning = "lineup_processing", binding = "lineup_processing",
  placing = "lineup_processing", running = "lineup_processing",
  ready = "lineup_ready", partial_ready = "lineup_partial", partial = "lineup_partial",
  failed = "lineup_failed", cancelled = "lineup_cancelled",
}
local RACE_STATUSES = {
  Pending = true, Ready = true, Eliminated = true, Qualified = true,
  Winner = true, DNS = true, DNF = true,
}

local function text(value, maximum)
  return type(value) == "string" and #value > 0 and #value <= maximum
end

-- A car's DNA is replaced as a whole and never edited, so each one is checked once,
-- not again for every other car that becomes ready.
local checkedDNA = setmetatable({}, {__mode = "k"})

local function validate(lineup, options)
  options = options or {}
  if type(lineup) ~= "table" or lineup.kind ~= "soturineChaosLineup" then return false, "lineup_format_invalid" end
  if tonumber(lineup.lineupSchemaVersion) ~= M.SCHEMA_VERSION then return false, "lineup_schema_unsupported" end
  if tonumber(lineup.generatorVersion) ~= 6 then return false, "lineup_generator_unsupported" end
  if not text(lineup.id, 128) or not text(lineup.name, 80) or not text(lineup.episodeSeed, 64) then return false, "lineup_identity_invalid" end
  if type(lineup.competitors) ~= "table" then return false, "lineup_competitors_invalid" end
  for _, field in ipairs({"settings", "varietyRules", "spawnPlan", "aiPlan", "warnings", "dependencies"}) do
    if type(lineup[field]) ~= "table" then return false, "lineup_" .. field .. "_invalid" end
  end
  local minimum = options.allowOne == true and 1 or M.MIN_COMPETITORS
  if #lineup.competitors < minimum or #lineup.competitors > M.MAX_COMPETITORS then return false, "lineup_competitor_limit" end
  local seen = {}
  local seenPositions = {}
  local seenVehicleIds = {}
  local seenManagedHandles = {}
  for index, competitor in ipairs(lineup.competitors) do
    if type(competitor) ~= "table" or tonumber(competitor.index) ~= index then return false, "lineup_competitor_index_invalid" end
    if not text(competitor.id, 128) or seen[competitor.id] then return false, "lineup_competitor_id_invalid" end
    seen[competitor.id] = true
    if competitor.competitorId ~= nil and competitor.competitorId ~= competitor.id then
      return false, "lineup_competitor_identity_changed"
    end
    if competitor.requestedIndex ~= nil and tonumber(competitor.requestedIndex) ~= index then
      return false, "lineup_requested_index_invalid"
    end
    if competitor.currentVehicleId ~= nil then
      local vehicleId = tonumber(competitor.currentVehicleId)
      if not util.isFinite(vehicleId) or vehicleId < 0 or vehicleId ~= math.floor(vehicleId)
        or seenVehicleIds[vehicleId]
      then return false, "lineup_vehicle_identity_invalid" end
      seenVehicleIds[vehicleId] = true
    end
    if competitor.managedHandle ~= nil then
      if not text(competitor.managedHandle, 128) or seenManagedHandles[competitor.managedHandle] then
        return false, "lineup_managed_identity_invalid"
      end
      seenManagedHandles[competitor.managedHandle] = true
    end
    if (competitor.currentVehicleId == nil) ~= (competitor.managedHandle == nil) then
      return false, "lineup_managed_binding_incomplete"
    end
    if competitor.concreteVehicleId ~= nil
      and tonumber(competitor.concreteVehicleId) ~= tonumber(competitor.currentVehicleId)
    then return false, "lineup_concrete_identity_mismatch" end
    if not text(competitor.seed, 64) or not text(competitor.name, 80) or not STATUSES[competitor.status] then
      return false, "lineup_competitor_invalid"
    end
    if competitor.dna ~= nil then
      local valid = checkedDNA[competitor.dna] or dnaSchema.validateEntry(competitor.dna)
      if not valid then return false, "lineup_dna_invalid" end
      checkedDNA[competitor.dna] = true
    end
    if competitor.compatibility ~= nil and type(competitor.compatibility) ~= "table" then return false, "lineup_compatibility_invalid" end
    if competitor.traits ~= nil and type(competitor.traits) ~= "table" then return false, "lineup_traits_invalid" end
    if competitor.raceStatus ~= nil and not RACE_STATUSES[competitor.raceStatus] then return false, "lineup_race_status_invalid" end
    if competitor.position ~= nil then
      local position = tonumber(competitor.position)
      if not util.isFinite(position) or position < 1 or position > #lineup.competitors
        or position ~= math.floor(position) or seenPositions[position]
      then return false, "lineup_position_invalid" end
      seenPositions[position] = true
    end
    if competitor.targetGeneration ~= nil and (not util.isFinite(tonumber(competitor.targetGeneration)) or tonumber(competitor.targetGeneration) < 0) then return false, "lineup_generation_invalid" end
    if competitor.vehicleDNAId ~= nil and not text(competitor.vehicleDNAId, 128) then return false, "lineup_dna_identity_invalid" end
    if competitor.notes ~= nil and (type(competitor.notes) ~= "string" or #competitor.notes > 2048) then return false, "lineup_notes_invalid" end
    if competitor.thumbnail ~= nil and type(competitor.thumbnail) ~= "table" then return false, "lineup_thumbnail_invalid" end
  end
  if lineup.createdAt ~= nil and not util.isFinite(tonumber(lineup.createdAt)) then return false, "lineup_timestamp_invalid" end
  return true
end

local function sanitizedImport(lineup)
  if type(lineup) ~= "table" then return nil, "lineup_format_invalid" end
  local copy = {
    kind = lineup.kind, lineupSchemaVersion = lineup.lineupSchemaVersion,
    generatorVersion = lineup.generatorVersion,
    id = lineup.id, name = lineup.name, episodeSeed = lineup.episodeSeed,
    seedIntent = lineup.seedIntent, repeatedFromLineupId = lineup.repeatedFromLineupId,
    preset = lineup.preset, createdAt = lineup.createdAt, updatedAt = lineup.updatedAt,
    settings = util.deepCopy(lineup.settings), varietyRules = util.deepCopy(lineup.varietyRules),
    spawnPlan = util.deepCopy(lineup.spawnPlan), aiPlan = util.deepCopy(lineup.aiPlan),
    warnings = util.deepCopy(lineup.warnings), dependencies = util.deepCopy(lineup.dependencies),
    collectionName = lineup.collectionName,
    participationMode = lineup.participationMode or "spectator",
    playerParticipates = lineup.playerParticipates == true,
    totalVehicles = lineup.totalVehicles or #lineup.competitors,
    aiOpponentCount = lineup.aiOpponentCount or #lineup.competitors,
    generationState = LEGACY_GENERATION_STATE[lineup.generationState]
      or lineup.generationState or "lineup_ready",
    processingState = lineup.processingState or "lineup_processing_finished",
    maxAttemptsPerCompetitor = lineup.maxAttemptsPerCompetitor,
    maxConsecutiveFailures = lineup.maxConsecutiveFailures,
    competitors = {},
  }
  for _, competitor in ipairs(type(lineup.competitors) == "table" and lineup.competitors or {}) do
    copy.competitors[#copy.competitors + 1] = {
      index = competitor.index, id = competitor.id, name = competitor.name,
      seed = competitor.seed, status = LEGACY_STATUS[competitor.status] or competitor.status,
      phase = LEGACY_STATUS[competitor.phase] or competitor.phase
        or LEGACY_STATUS[competitor.status] or competitor.status,
      phaseProgress = competitor.phaseProgress,
      terminalState = LEGACY_STATUS[competitor.terminalState] or competitor.terminalState,
      failureCode = competitor.failureCode,
      warning = competitor.warning,
      selectionSeed = competitor.selectionSeed, mutationSeed = competitor.mutationSeed,
      placementSeed = competitor.placementSeed,
      dnaId = competitor.dnaId, vehicleDNAId = competitor.vehicleDNAId or competitor.dnaId,
      dna = util.deepCopy(competitor.dna),
      traits = util.deepCopy(competitor.traits), raceStatus = competitor.raceStatus,
      position = competitor.position, attemptCount = competitor.attemptCount,
      modelKey = competitor.modelKey, configuration = competitor.configuration,
      source = util.deepCopy(competitor.source), dependencies = util.deepCopy(competitor.dependencies),
      coverage = util.deepCopy(competitor.coverage), generationStatus = competitor.generationStatus,
      thumbnail = util.deepCopy(competitor.thumbnail), notes = competitor.notes,
      targetGeneration = competitor.targetGeneration,
      competitorId = competitor.competitorId or competitor.id,
      requestedIndex = competitor.requestedIndex or competitor.index,
      operationId = competitor.operationId, generation = competitor.generation,
      slotId = competitor.slotId, derivedSeed = competitor.derivedSeed,
      candidateVehicleId = competitor.candidateVehicleId,
      acceptedVehicleId = competitor.acceptedVehicleId,
      ownedTemporaryIds = util.deepCopy(competitor.ownedTemporaryIds),
      baseline = util.deepCopy(competitor.baseline), retryCount = competitor.retryCount,
      logicalCandidate = util.deepCopy(competitor.logicalCandidate),
      -- Physical IDs and managed handles are session-local. Imported lineup
      -- data retains DNA/order but must be placed into fresh owned vehicles.
      currentVehicleId = nil, concreteVehicleId = nil, managedHandle = nil,
      spawnState = competitor.spawnState, randomizationState = competitor.randomizationState,
      validationState = competitor.validationState, placementState = "planned",
      generationReady = competitor.generationReady,
      placementReady = false,
      drivabilityState = competitor.drivabilityState,
      drivable = competitor.drivable,
      aiState = "NOT_PROBED", aiReady = false, aiCommandDispatched = false,
      policyDecision = util.deepCopy(competitor.policyDecision),
      terminalResult = util.deepCopy(competitor.terminalResult),
      compatibility = {status = "requires_local_recompute"},
    }
  end
  local valid, reason = validate(copy, {allowOne = true})
  if not valid then return nil, reason end
  return copy
end

-- See vehicleDNASchema: a lineup saved by 0.8.0 may carry signatures its file cannot match.
local function refreshFingerprints(lineup)
  local copy = util.deepCopy(lineup)
  for _, competitor in ipairs(type(copy) == "table" and type(copy.competitors) == "table" and copy.competitors or {}) do
    if type(competitor) == "table" and competitor.dna ~= nil then competitor.dna = dnaSchema.refreshFingerprints(competitor.dna) end
  end
  return copy
end

M.validate = validate
M.refreshFingerprints = refreshFingerprints
M.sanitizedImport = sanitizedImport
M.STATUSES = STATUSES
M.RACE_STATUSES = RACE_STATUSES

return M
