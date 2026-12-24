local util = require("ge/extensions/soturineChaosRandomizer/util")
local rng = require("ge/extensions/soturineChaosRandomizer/rng")
local schema = require("ge/extensions/soturineChaosRandomizer/lineupSchema")
local managedRegistry = require("ge/extensions/soturineChaosRandomizer/managedVehicleRegistry")
local dnaSchema = require("ge/extensions/soturineChaosRandomizer/vehicleDNASchema")
local formationEnum = require("ge/extensions/soturineChaosRandomizer/formationEnum")

local M = {}

local episodeSeedSequence = 0
local lineupSequence = 0

local PRESETS = {Balanced = true, ["Maximum Chaos"] = true, ["Mods Showcase"] = true, Custom = true}
local RULE_DEFAULTS = {
  avoidDuplicateModels = true, avoidDuplicateConfigurations = true,
  avoidDuplicateFamilies = false, maximumSameFamily = 2,
  diversifyVehicleClasses = true, diversifyPropulsion = false,
  diversifyDrivetrain = false, diversifySource = true,
  diversifyBodyTypes = false,
  allowOfficialVehicles = true, allowModVehicles = true,
  allowAutomationVehicles = false, allowTrailers = false, allowProps = false,
  allowHeavyMachinery = false,
}

local PARTICIPATION_MODES = {player = true, spectator = true}

local ACCEPTED_STATES = {ready = true, ready_with_warnings = true, partial = true}

local function acceptedState(lineup, competitor)
  if type(competitor) ~= "table" then return false end
  if competitor.status == "partial" then return lineup and lineup.acceptPartial == true end
  return ACCEPTED_STATES[competitor.status] == true
end

-- A slot is physically bound when it owns a managed handle and a live id.
local function isBound(competitor)
  return type(competitor) == "table" and type(competitor.managedHandle) == "string"
    and competitor.managedHandle ~= "" and type(competitor.currentVehicleId) == "number"
end

-- Canonical readiness, in dependency order. Every consumer (summary, placement,
-- AI, UI projection) derives from these instead of re-deriving flags.
local function isGenerationUsable(lineup, competitor)
  return acceptedState(lineup, competitor) and isBound(competitor) and competitor.generationReady == true
end

local function isPlacementUsable(lineup, competitor, registry)
  if not isGenerationUsable(lineup, competitor) then return false end
  if registry == nil then return true end
  local entry = managedRegistry.readyEntry(registry, competitor.managedHandle)
  return entry ~= nil and entry.vehicleId == competitor.currentVehicleId
end

local function isAIUsable(lineup, competitor, registry)
  return isPlacementUsable(lineup, competitor, registry) and competitor.placementReady == true
    and competitor.drivable == true
end

local function knownRemoved(competitor)
  local tombstone = type(competitor) == "table" and competitor.removalTombstone or nil
  return type(tombstone) == "table" and tombstone.confirmed == true
    and competitor.status == "removed" and competitor.managedHandle == nil
    and competitor.currentVehicleId == nil and competitor.concreteVehicleId == nil
end

local function markRemoved(competitor, evidence)
  if type(competitor) ~= "table" then return false, "lineup_competitor_missing" end
  if knownRemoved(competitor) then return true, "already_removed" end
  evidence = type(evidence) == "table" and evidence or {}
  competitor.removalTombstone = {
    confirmed = true,
    lineupId = evidence.lineupId,
    competitorId = competitor.id,
    slotId = competitor.slotId or tostring(competitor.index),
    managedHandle = evidence.managedHandle or competitor.managedHandle,
    vehicleId = evidence.vehicleId or competitor.currentVehicleId,
    operationId = evidence.operationId or competitor.operationId,
    generation = evidence.generation or competitor.generation,
    reason = tostring(evidence.reason or "managed_vehicle_removed"),
    removedAt = tonumber(evidence.removedAt) or os.time(),
  }
  competitor.removedFromStatus = competitor.status
  competitor.managedHandle, competitor.currentVehicleId = nil, nil
  competitor.concreteVehicleId, competitor.acceptedVehicleId = nil, nil
  competitor.candidateVehicleId = nil
  competitor.status, competitor.phase, competitor.terminalState = "removed", "removed", "removed"
  competitor.generationStatus, competitor.generationClosed = "removed", true
  competitor.phaseProgress = 1
  competitor.generationReady, competitor.placementReady = false, false
  competitor.drivabilityState, competitor.drivable = "NOT_APPLICABLE", false
  competitor.aiState, competitor.aiReady = "REMOVED", false
  competitor.aiCommandDispatched, competitor.aiDispatch = false, nil
  competitor.raceStatus, competitor.spawnState = "DNS", "removed"
  competitor.randomizationState, competitor.validationState = "removed", "removed"
  competitor.placementState = "removed"
  return true, "removed"
end

local function cleanupClassification(lineup, competitor, registry, objectExists)
  if type(competitor) ~= "table" then return "UNRELATED", "lineup_competitor_missing" end
  if knownRemoved(competitor) then return "KNOWN_REMOVED", competitor.removalTombstone end
  local handle, vehicleId = competitor.managedHandle, competitor.currentVehicleId
  if not handle or type(vehicleId) ~= "number" then
    if acceptedState(lineup, competitor) or handle ~= nil or vehicleId ~= nil then
      return "UNKNOWN_BINDING", "race_cleanup_binding_missing"
    end
    return "UNRELATED", "slot_has_no_managed_binding"
  end
  local matches, entryOrReason = managedRegistry.matchesSlot(registry, handle, {
    lineupId = lineup and lineup.id, competitorId = competitor.id,
    slotId = competitor.slotId or tostring(competitor.index), vehicleId = vehicleId,
  })
  if not matches then return "UNKNOWN_BINDING", entryOrReason end
  if type(objectExists) == "function" and objectExists(vehicleId) ~= true then
    return "ORPHANED_BUT_PROVABLY_OWNED", entryOrReason
  end
  return "BOUND_AND_OWNED", entryOrReason
end

local function aiEligibility(competitor, managedReady, modeAvailable)
  if type(competitor) ~= "table" then return false, "race_ai_slot_missing" end
  if managedReady ~= true or type(competitor.managedHandle) ~= "string"
    or type(competitor.currentVehicleId) ~= "number"
  then return false, "race_ai_binding_not_ready" end
  if competitor.generationReady ~= true then return false, "race_ai_generation_not_ready" end
  if competitor.placementReady ~= true then return false, "race_ai_placement_not_ready" end
  if competitor.drivable ~= true then return false, "vehicle_not_drivable" end
  if modeAvailable ~= true then return false, "ai_mode_unavailable" end
  return true, "race_ai_eligible"
end

-- The names with spaces are the ones BeamNG writes in info_*.json.
local TRAIT_FIELDS = {
  family = {"family", "Family", "platform", "Platform", "vehicleFamily"},
  vehicleClass = {"vehicleClass", "VehicleClass", "Derby Class", "class", "Class"},
  propulsion = {"Fuel Type", "fuelType", "FuelType", "propulsion", "Propulsion"},
  drivetrain = {"Drivetrain", "drivetrain", "driveType", "DriveType"},
  bodyType = {"Body Style", "bodyType", "BodyType", "bodyStyle", "BodyStyle"},
}

-- Candidate policy owned by a preset. Fixed presets are immutable templates;
-- Custom keeps its own policy (options.customPolicy), so switching presets
-- never destroys it and a fixed preset never reports an altered policy.
local POLICY_FIELDS = {
  "acceptPartial", "acceptMetadataUncertain", "acceptPotentiallyUndrivable",
  "avoidDuplicateModels", "avoidDuplicateConfigurations", "avoidDuplicateFamilies", "maximumSameFamily",
  "diversifyVehicleClasses", "diversifyPropulsion", "diversifyDrivetrain", "diversifySource",
  "diversifyBodyTypes",
  "allowOfficialVehicles", "allowModVehicles", "allowAutomationVehicles", "allowTrailers", "allowProps",
  "allowHeavyMachinery",
  "maxAttemptsPerCompetitor", "maxConsecutiveFailures", "retainAcceptedOnCancel",
}

local BALANCED_POLICY = {
  acceptPartial = false, acceptMetadataUncertain = true, acceptPotentiallyUndrivable = false,
  avoidDuplicateModels = true, avoidDuplicateConfigurations = true, avoidDuplicateFamilies = false,
  maximumSameFamily = 2,
  diversifyVehicleClasses = true, diversifyPropulsion = false, diversifyDrivetrain = false,
  diversifySource = true, diversifyBodyTypes = false,
  allowOfficialVehicles = true, allowModVehicles = true, allowAutomationVehicles = false,
  allowTrailers = false, allowProps = false,
  -- Mining trucks and loaders weigh up to 75 t and cannot keep a race pace.
  allowHeavyMachinery = false,
  maxAttemptsPerCompetitor = 3, maxConsecutiveFailures = 4, retainAcceptedOnCancel = true,
}

local PRESET_POLICIES = {
  Balanced = BALANCED_POLICY,
  ["Maximum Chaos"] = util.shallowMerge(BALANCED_POLICY, {
    acceptPartial = true, acceptPotentiallyUndrivable = true,
    diversifyPropulsion = true, diversifyDrivetrain = true,
    diversifyBodyTypes = true, allowHeavyMachinery = true,
  }),
  -- Accepts stable unusual mod vehicles; runtime integrity and slot ownership
  -- remain mandatory while metadata and drivability are advisory.
  ["Mods Showcase"] = util.shallowMerge(BALANCED_POLICY, {
    acceptPotentiallyUndrivable = true, allowOfficialVehicles = false, diversifyBodyTypes = true,
  }),
}

local PRESET_ACTIONS = {
  Balanced = {chaos = 65, protectCriticalParts = true, allowMissingParts = false, extremeTuning = false},
  ["Maximum Chaos"] = {chaos = 100, protectCriticalParts = false, allowMissingParts = true, extremeTuning = true},
  ["Mods Showcase"] = {chaos = 80, protectCriticalParts = true, allowMissingParts = false,
    extremeTuning = false, tuningIntensity = "medium"},
}

local function sanitizePolicy(raw, base)
  raw = type(raw) == "table" and raw or {}
  local result = util.deepCopy(base or BALANCED_POLICY)
  for _, field in ipairs(POLICY_FIELDS) do
    local default = result[field]
    if type(default) == "boolean" and type(raw[field]) == "boolean" then result[field] = raw[field]
    elseif type(default) == "number" and tonumber(raw[field]) then
      local limit = field == "maxAttemptsPerCompetitor" and 10 or 32
      result[field] = math.max(1, math.min(limit, math.floor(tonumber(raw[field]))))
    end
  end
  return result
end

local function presetOptions(name, options)
  options = type(options) == "table" and options or {}
  local result = util.deepCopy(options)
  result.customPolicy = nil
  local policy
  if name == "Custom" then
    -- Legacy callers passed Custom policy fields at the top level.
    policy = sanitizePolicy(type(options.customPolicy) == "table" and options.customPolicy or options)
    -- Race sources are decided by the policy itself, never by the global
    -- Randomizer content filter.
    result.contentFilter = "everything"
  else
    policy = PRESET_POLICIES[name] or BALANCED_POLICY
    for key, value in pairs(PRESET_ACTIONS[name] or PRESET_ACTIONS.Balanced) do result[key] = value end
    result.contentFilter = policy.allowOfficialVehicles and "everything" or "mods"
  end
  for _, field in ipairs(POLICY_FIELDS) do result[field] = policy[field] end
  result.preset = name
  return result
end

local function cleanEvidence(value)
  if type(value) ~= "string" and type(value) ~= "number" then return nil end
  value = tostring(value):gsub("[%z\1-\31]", " "):gsub("^%s+", ""):gsub("%s+$", "")
  local normalized = util.normalizeText(value)
  if value == "" or normalized == "unknown" or normalized == "unclassified" or normalized == "n/a" then return nil end
  return value:sub(1, 96)
end

local function firstEvidence(sources, keys)
  for _, key in ipairs(keys) do
    for _, source in ipairs(sources) do
      local value = type(source) == "table" and cleanEvidence(source[key])
      if value then return value end
    end
  end
  return nil
end

local function verifiedTraits(model, config)
  model = type(model) == "table" and model or {}
  config = type(config) == "table" and config or {}
  local sources = {config, config.raw or {}, model, model.raw or {}}
  local result = {
    modelKey = cleanEvidence(config.modelKey or model.key),
    configuration = cleanEvidence(config.key),
    sourceKind = cleanEvidence(config.sourceKind or model.sourceKind),
    automation = model.isAutomation == true or config.isAutomation == true,
    trailer = model.isTrailer == true or config.isTrailer == true,
    prop = model.isProp == true or config.isProp == true,
    heavyMachinery = model.isHeavyMachinery == true,
  }
  for field, keys in pairs(TRAIT_FIELDS) do result[field] = firstEvidence(sources, keys) end
  -- "Type" on a configuration means something else, so only the model's counts.
  result.vehicleClass = result.vehicleClass or cleanEvidence(model.type)
  return result
end

local function metadataUncertain(traits)
  traits = type(traits) == "table" and traits or {}
  local source = util.normalizeText(traits.sourceKind)
  local sourceKnown = source == "official" or source == "mod" or source == "user"
  local descriptiveEvidence = traits.vehicleClass or traits.propulsion
    or traits.drivetrain or traits.bodyType
  return not sourceKnown or descriptiveEvidence == nil
end

local function sameEvidence(left, right)
  local a, b = cleanEvidence(left), cleanEvidence(right)
  return a ~= nil and b ~= nil and util.normalizeText(a) == util.normalizeText(b)
end

local function previousTraits(previous)
  local result = {}
  for _, competitor in ipairs(type(previous) == "table" and previous or {}) do
    local verified = competitor.traits and competitor.traits.verified
    if type(verified) == "table" then result[#result + 1] = verified end
  end
  return result
end

local function hardAllowed(rules, candidate, previous)
  if candidate.sourceKind == "official" and rules.allowOfficialVehicles == false then return false, "official_source_disabled" end
  if candidate.sourceKind == "mod" and rules.allowModVehicles == false then return false, "mod_source_disabled" end
  if candidate.automation and rules.allowAutomationVehicles == false then return false, "automation_disabled" end
  if candidate.trailer and rules.allowTrailers == false then return false, "trailer_disabled" end
  if candidate.prop and rules.allowProps == false then return false, "prop_disabled" end
  if candidate.heavyMachinery and rules.allowHeavyMachinery == false then return false, "heavy_machinery_disabled" end
  local familyCount = 0
  for _, old in ipairs(previous) do
    if rules.avoidDuplicateModels and sameEvidence(candidate.modelKey, old.modelKey) then return false, "duplicate_model" end
    if rules.avoidDuplicateConfigurations and sameEvidence(candidate.modelKey, old.modelKey)
      and sameEvidence(candidate.configuration, old.configuration)
    then return false, "duplicate_configuration" end
    if sameEvidence(candidate.family, old.family) then familyCount = familyCount + 1 end
  end
  if candidate.family and rules.avoidDuplicateFamilies and familyCount > 0 then return false, "duplicate_family" end
  if candidate.family and familyCount >= (tonumber(rules.maximumSameFamily) or 2) then return false, "maximum_same_family" end
  return true
end

local DIVERSITY_FIELDS = {
  {rule = "diversifyVehicleClasses", field = "vehicleClass"},
  {rule = "diversifyPropulsion", field = "propulsion"},
  {rule = "diversifyDrivetrain", field = "drivetrain"},
  {rule = "diversifySource", field = "sourceKind"},
  {rule = "diversifyBodyTypes", field = "bodyType"},
}

-- One point per enabled rule that the candidate does not repeat. Missing
-- metadata is not a repetition: a sparsely documented mod keeps its chance.
local function diversityScore(rules, candidate, previous)
  local score = 0
  for _, descriptor in ipairs(DIVERSITY_FIELDS) do
    if rules[descriptor.rule] then
      score = score + 1
      for _, old in ipairs(previous) do
        if sameEvidence(candidate[descriptor.field], old[descriptor.field]) then score = score - 1; break end
      end
    end
  end
  return score
end

-- Insisting on the single most different vehicle would make a lineup
-- predictable, so variety settles for less until this many models remain.
local DIVERSE_POOL_MODELS = 6

local function filterModels(models, rules, acceptedCompetitors)
  rules = type(rules) == "table" and rules or RULE_DEFAULTS
  local old = previousTraits(acceptedCompetitors)
  local allowed, bestScore, modelsAt = {}, 0, {}
  for _, model in ipairs(type(models) == "table" and models or {}) do
    local configs, modelScore = {}, -1
    for _, config in ipairs(model.configs or {}) do
      local traits = verifiedTraits(model, config)
      if hardAllowed(rules, traits, old) then
        local score = diversityScore(rules, traits, old)
        configs[#configs + 1] = {config = config, score = score}
        modelScore = math.max(modelScore, score)
      end
    end
    if #configs > 0 then
      allowed[#allowed + 1] = {model = model, configs = configs}
      modelsAt[modelScore] = (modelsAt[modelScore] or 0) + 1
      bestScore = math.max(bestScore, modelScore)
    end
  end
  local target = math.min(DIVERSE_POOL_MODELS, math.ceil(#allowed / 4))
  local minimumScore, reached = bestScore, modelsAt[bestScore] or 0
  while reached < target do
    minimumScore = minimumScore - 1
    reached = reached + (modelsAt[minimumScore] or 0)
  end
  local result = {}
  for _, group in ipairs(allowed) do
    local configs = {}
    for _, item in ipairs(group.configs) do
      if item.score >= minimumScore then configs[#configs + 1] = item.config end
    end
    if #configs > 0 then
      local copy = util.shallowMerge(group.model, {})
      copy.configs = configs
      result[#result + 1] = copy
    end
  end
  return result, {eligible = #result, bestDiversityScore = bestScore, previousWithEvidence = #old}
end

local function domainSeed(lineup, competitor, domain, attempt)
  if type(lineup) ~= "table" or type(competitor) ~= "table" then return nil, "lineup_seed_context_invalid" end
  local normalizedDomain = cleanEvidence(domain)
  if not normalizedDomain then return nil, "lineup_seed_domain_invalid" end
  local suffix = ":competitor:" .. string.format("%02d", tonumber(competitor.index) or 0)
    .. ":" .. util.normalizeText(normalizedDomain):gsub("%s+", "_")
    .. ":attempt:" .. tostring(math.max(1, math.floor(tonumber(attempt) or 1)))
  return rng.new(tostring(lineup.episodeSeed) .. suffix).seed
end

local function explicitEpisodeSeed(value)
  if type(value) ~= "string" and type(value) ~= "number" then return nil end
  local seed = tostring(value):gsub("[%z\1-\31]", " "):gsub("^%s+", ""):gsub("%s+$", "")
  if seed == "" then return nil end
  return seed:sub(1, 64)
end

local function poolSummary(models, rules, acceptedCompetitors)
  local filtered, diversity = filterModels(models, rules, acceptedCompetitors)
  local configurations = 0
  for _, model in ipairs(filtered) do configurations = configurations + #(model.configs or {}) end
  return {
    available = #filtered > 0 and configurations > 0,
    models = #filtered,
    configurations = configurations,
    reason = (#filtered == 0 or configurations == 0) and "ZERO_POOL" or nil,
    diversity = diversity,
  }
end

-- Bounded, deterministic relaxation used only when the strict pool is empty.
-- Only variety preferences relax; source, automation, trailer and prop rules,
-- runtime integrity, drivability policy and ownership never do.
local RELAXATION_LEVELS = {
  {name = "strict", rules = {}},
  {name = "relaxed_traits", rules = {
    avoidDuplicateFamilies = false, maximumSameFamily = 32,
    diversifyVehicleClasses = false, diversifyPropulsion = false, diversifyDrivetrain = false,
    diversifySource = false, diversifyBodyTypes = false,
  }},
  {name = "repeated_model", rules = {avoidDuplicateModels = false}},
  {name = "repeated_configuration", rules = {avoidDuplicateConfigurations = false}},
}

local function candidateKey(modelKey, configuration)
  local model, config = cleanEvidence(modelKey), cleanEvidence(configuration)
  if not model or not config then return nil end
  return util.normalizeText(model) .. "/" .. util.normalizeText(config)
end

local function withoutRejected(models, rejected)
  local excluded = {}
  for _, item in ipairs(type(rejected) == "table" and rejected or {}) do
    local key = candidateKey(item.modelKey, item.configuration)
    if key then excluded[key] = true end
  end
  if next(excluded) == nil then return models end
  local result = {}
  for _, model in ipairs(models) do
    local configs = {}
    for _, config in ipairs(model.configs or {}) do
      if not excluded[candidateKey(config.modelKey or model.key, config.key)] then configs[#configs + 1] = config end
    end
    if #configs > 0 then
      local copy = util.shallowMerge(model, {})
      copy.configs = configs
      result[#result + 1] = copy
    end
  end
  return result
end

local function selectCandidatePool(models, rules, acceptedCompetitors, rejected)
  rules = type(rules) == "table" and rules or RULE_DEFAULTS
  local source = withoutRejected(type(models) == "table" and models or {}, rejected)
  for level, relaxation in ipairs(RELAXATION_LEVELS) do
    local filtered, info = filterModels(source, util.shallowMerge(rules, relaxation.rules), acceptedCompetitors)
    if #filtered > 0 then
      info.relaxation, info.relaxationLevel = relaxation.name, level - 1
      return filtered, info
    end
  end
  return {}, {eligible = 0, relaxation = "exhausted", relaxationLevel = #RELAXATION_LEVELS}
end

-- Other slots that genuinely hold an accepted vehicle. A rejected partial or a
-- failed slot never constrains the remaining pool.
local function diversityReferences(lineup, competitor)
  local accepted, models, configurations = {}, {}, {}
  local rules = lineup and lineup.varietyRules or {}
  for _, other in ipairs(lineup and lineup.competitors or {}) do
    if other ~= competitor and acceptedState(lineup, other) and isBound(other) then
      accepted[#accepted + 1] = util.deepCopy(other)
      if rules.avoidDuplicateModels and other.modelKey then models[#models + 1] = other.modelKey end
      if rules.avoidDuplicateConfigurations and other.modelKey and other.configuration then
        configurations[#configurations + 1] = tostring(other.modelKey) .. "/" .. tostring(other.configuration)
      end
    end
  end
  return accepted, models, configurations
end

-- Decides the bounded automatic recovery for a slot that just ended without an
-- accepted vehicle: retry with a new attempt substream, then one verified
-- official fallback when official vehicles are allowed. nil means terminal.
local function planRecovery(lineup, index)
  local competitor = lineup and lineup.competitors and lineup.competitors[index]
  if not competitor or lineup.active ~= true then return nil end
  if competitor.status ~= "failed" and not (competitor.status == "partial" and lineup.acceptPartial ~= true) then
    return nil
  end
  local poolExhausted = competitor.failureCode == "no_eligible_vehicles"
  if not poolExhausted and (competitor.attemptCount or 0) < (lineup.maxAttemptsPerCompetitor or 3) then
    return "retry"
  end
  local rules = lineup.varietyRules or {}
  if rules.allowOfficialVehicles ~= false and competitor.officialFallbackUsed ~= true then return "fallback" end
  return nil
end

local function raceSeed(value)
  local explicit = explicitEpisodeSeed(value)
  if explicit then return explicit end
  episodeSeedSequence = episodeSeedSequence + 1
  local material = table.concat({
    tostring(os.time()), tostring(os.clock()), tostring(episodeSeedSequence), "lineup",
  }, ":")
  local numeric = rng.hashText(material)
  local compact = string.format("%08X", numeric)
  return "RACE-" .. compact:sub(1, 4) .. "-" .. compact:sub(5, 8)
end

local function create(options)
  options = type(options) == "table" and options or {}
  local count = math.floor(tonumber(options.count) or 2)
  local minimum = options.advancedAllowOne == true and 1 or schema.MIN_COMPETITORS
  if count < minimum or count > schema.MAX_COMPETITORS then return nil, "lineup_competitor_limit" end
  local participationMode = PARTICIPATION_MODES[options.participationMode]
    and options.participationMode or "spectator"
  local playerParticipates = participationMode == "player"
  local opponentCount = playerParticipates and count - 1 or count
  if opponentCount < 1 then return nil, "lineup_opponent_limit" end
  local episodeSeed = raceSeed(options.episodeSeed)
  local seedIntent = options.seedIntent == "repeat" and "repeat"
    or explicitEpisodeSeed(options.episodeSeed) and "explicit" or "new"
  local preset = PRESETS[options.preset] and options.preset or "Balanced"
  options = presetOptions(preset, options)
  lineupSequence = lineupSequence + 1
  local varietyRules = {}
  for key, default in pairs(RULE_DEFAULTS) do
    if type(default) == "boolean" then varietyRules[key] = options[key] == nil and default or options[key] == true
    else varietyRules[key] = math.max(1, math.min(16, math.floor(tonumber(options[key]) or default))) end
  end
  local lineup = {
    kind = "soturineChaosLineup", lineupSchemaVersion = schema.SCHEMA_VERSION,
    generatorVersion = 6,
    id = "lineup-" .. string.format("%08X", rng.hashText(table.concat({
      episodeSeed, tostring(os.time()), tostring(os.clock()), tostring(lineupSequence),
    }, ":"))),
    name = type(options.name) == "string" and options.name:sub(1, 80) or "Race Grid",
    episodeSeed = episodeSeed, seedIntent = seedIntent,
    repeatedFromLineupId = seedIntent == "repeat" and options.repeatOfLineupId or nil,
    preset = preset, createdAt = os.time(), updatedAt = os.time(),
    settings = {
      preset = preset, count = count,
      countSemantics = "total_vehicles",
      participationMode = participationMode,
      playerParticipates = playerParticipates,
      totalVehicles = count,
      aiOpponents = opponentCount,
      acceptPartial = options.acceptPartial == true,
      acceptMetadataUncertain = options.acceptMetadataUncertain == true,
      acceptPotentiallyUndrivable = options.acceptPotentiallyUndrivable == true,
      maxAttemptsPerCompetitor = math.max(1, math.min(10, math.floor(tonumber(options.maxAttemptsPerCompetitor) or 3))),
      maxConsecutiveFailures = math.max(1, math.min(16, math.floor(tonumber(options.maxConsecutiveFailures) or 4))),
      maxWallClockSecondsPerCompetitor = math.max(30, math.min(300,
        math.floor(tonumber(options.maxWallClockSecondsPerCompetitor) or 180))),
      retainAcceptedOnCancel = options.retainAcceptedOnCancel ~= false,
      formation = formationEnum.normalize(options.formation),
      spacingMode = options.spacingMode == "manual" and "manual" or "automatic",
      longitudinalSpacing = tonumber(options.longitudinalSpacing) or 8,
      lateralSpacing = tonumber(options.lateralSpacing) or 5,
      safetyMargin = tonumber(options.safetyMargin) or 1.5,
      actionSettings = {
        chaos = options.chaos,
        contentFilter = options.contentFilter,
        allowMissingParts = options.allowMissingParts,
        protectCriticalParts = options.protectCriticalParts,
        extremeTuning = options.extremeTuning,
        includeAutomation = options.allowAutomationVehicles,
        includeTrailers = options.allowTrailers,
        includeProps = options.allowProps,
      },
    }, varietyRules = varietyRules,
    spawnPlan = {}, aiPlan = {}, warnings = {}, dependencies = {},
    collectionName = "Race Grid - " .. os.date("%Y-%m-%d"),
    competitors = {}, nextIndex = 1, active = true,
    generationState = "lineup_processing",
    processingState = "lineup_processing",
    participationMode = participationMode,
    playerParticipates = playerParticipates,
    totalVehicles = count,
    aiOpponentCount = opponentCount,
    acceptPartial = options.acceptPartial == true,
    acceptMetadataUncertain = options.acceptMetadataUncertain == true,
    acceptPotentiallyUndrivable = options.acceptPotentiallyUndrivable == true,
    maxAttemptsPerCompetitor = math.max(1, math.min(10, math.floor(tonumber(options.maxAttemptsPerCompetitor) or 3))),
    maxConsecutiveFailures = math.max(1, math.min(16, math.floor(tonumber(options.maxConsecutiveFailures) or 4))),
    consecutiveFailures = 0,
  }
  for index = 1, opponentCount do
    local seed = rng.new(episodeSeed .. ":competitor:" .. tostring(index)).seed
    lineup.competitors[index] = {
      index = index, id = lineup.id .. "-" .. tostring(index),
      competitorId = lineup.id .. "-" .. tostring(index), requestedIndex = index,
      name = "Competitor " .. tostring(index), seed = seed,
      selectionSeed = rng.new(seed .. ":selection").seed,
      mutationSeed = rng.new(seed .. ":mutation").seed,
      placementSeed = rng.new(seed .. ":placement").seed,
      status = "planned", phase = "planned", phaseProgress = 0,
      terminalState = nil, failureCode = nil,
      raceStatus = "Pending", traits = {verified = {}},
      compatibility = {status = "local"},
      attemptCount = 0, position = index, targetGeneration = 0,
      generationClosed = false,
      vehicleDNAId = nil, thumbnail = nil, notes = "",
      operationId = nil, generation = 0, logicalCandidate = nil,
      slotId = tostring(index), derivedSeed = seed,
      candidateVehicleId = nil, acceptedVehicleId = nil,
      ownedTemporaryIds = {}, baseline = nil, retryCount = 0,
      currentVehicleId = nil, spawnState = "planned",
      randomizationState = "pending", validationState = "pending",
      placementState = "planned", terminalResult = nil,
      generationReady = false, placementReady = false,
      drivabilityState = "UNKNOWN_OR_PENDING", drivable = nil,
      aiState = "NOT_PROBED", aiReady = false, aiCommandDispatched = false,
      startedAtMonotonic = nil, deadlineAtMonotonic = nil,
    }
  end
  return lineup
end

local function nextCompetitor(lineup)
  if not lineup or not lineup.active then return nil end
  for index = lineup.nextIndex or 1, #lineup.competitors do
    local competitor = lineup.competitors[index]
    if competitor.status == "planned" then
      competitor.targetGeneration = (competitor.targetGeneration or 0) + 1
      competitor.generationToken = competitor.id .. ":target:" .. tostring(competitor.targetGeneration)
      competitor.pendingWrites = 0
      competitor.pendingTimers = 0
      competitor.pendingCallbacks = 0
      competitor.status = "selecting_vehicle"
      competitor.phase = "selecting_vehicle"
      competitor.phaseProgress = 0
      competitor.spawnState = "spawning"
      competitor.randomizationState = "selecting"
      competitor.validationState = "pending"
      competitor.placementState = "staging"
      competitor.generation = competitor.targetGeneration
      lineup.generationState = "lineup_processing"
      lineup.nextIndex = index
      lineup.updatedAt = os.time()
      return competitor
    end
  end
  lineup.active = false
  local summaryResult = M.summary and M.summary(lineup) or nil
  if summaryResult and summaryResult.ready == summaryResult.total then lineup.generationState = "lineup_ready"
  elseif summaryResult and summaryResult.ready + summaryResult.partial > 0 then lineup.generationState = "lineup_partial"
  else lineup.generationState = "lineup_failed" end
  lineup.processingState = "lineup_processing_finished"
  lineup.updatedAt = os.time()
  return nil
end

local function setPhase(lineup, index, phase, progress)
  local competitor = lineup and lineup.competitors and lineup.competitors[index]
  if not competitor or competitor.generationClosed then return false, "lineup_competitor_closed" end
  local allowed = {
    planned = true, selecting_vehicle = true, spawning_vehicle = true,
    binding_vehicle = true, randomizing = true, validating = true,
  }
  if not allowed[phase] then return false, "lineup_phase_invalid" end
  competitor.status = phase
  competitor.phase = phase
  competitor.generationStatus = phase
  competitor.randomizationState = phase
  competitor.phaseProgress = util.clamp(tonumber(progress) or 0, 0, 1)
  competitor.progress = competitor.phaseProgress
  lineup.generationState = "lineup_processing"
  lineup.processingState = "lineup_processing"
  lineup.updatedAt = os.time()
  return true
end

local function cancel(lineup, reason)
  if not lineup then return false, "lineup_missing" end
  for _, competitor in ipairs(lineup.competitors or {}) do
    if not competitor.generationClosed and competitor.status ~= "ready"
      and competitor.status ~= "ready_with_warnings" and competitor.status ~= "partial"
      and competitor.status ~= "failed" and competitor.status ~= "skipped"
    then
      competitor.status = "cancelled"
      competitor.phase = "cancelled"
      competitor.phaseProgress = 1
      competitor.terminalState = "cancelled"
      competitor.generationStatus = "cancelled"
      competitor.generationClosed = true
      competitor.warning = reason or "Race generation cancelled by user"
      competitor.spawnState = "cancelled"
      competitor.validationState = "cancelled"
      competitor.placementState = "cancelled"
    end
  end
  lineup.active = false
  lineup.generationState = "lineup_cancelled"
  lineup.processingState = "lineup_processing_finished"
  lineup.updatedAt = os.time()
  return true
end

local function record(lineup, index, result, dna, targetGeneration)
  local competitor = lineup and lineup.competitors and lineup.competitors[index]
  if not competitor then return false, "lineup_competitor_missing" end
  if competitor.generationClosed == true then return false, "lineup_competitor_closed" end
  if targetGeneration ~= nil and competitor.targetGeneration ~= targetGeneration then
    return false, "stale_callback_ignored"
  end
  result = type(result) == "table" and result or {}
  local details = type(result.details) == "table" and result.details or {}
  competitor.attemptCount = (competitor.attemptCount or 0) + 1
  competitor.terminalResult = util.deepCopy(result)
  local hasWarnings = type(details.warnings) == "table" and #details.warnings > 0
  local lifecycle = type(details.lifecycleAcceptance) == "table" and details.lifecycleAcceptance or {}
  competitor.pendingWrites = tonumber(lifecycle.pendingWrites) or 0
  competitor.pendingTimers = tonumber(lifecycle.pendingTimers) or 0
  competitor.pendingCallbacks = tonumber(lifecycle.pendingCallbacks) or 0
  local verified = type(details.verifiedTraits) == "table" and util.deepCopy(details.verifiedTraits) or {}
  local uncertain = details.metadataUncertain == true or metadataUncertain(verified)
  local safety = type(details.safety) == "table" and details.safety or {}
  local potentiallyUndrivable = details.potentiallyUndrivable == true
    or safety.drivability == "UNDRIVABLE" or safety.drivability == "PARTIAL"
  local acceptanceBlocked = (uncertain and not lineup.acceptMetadataUncertain)
    or (potentiallyUndrivable and not lineup.acceptPotentiallyUndrivable)
  local acceptedWarning = (uncertain and lineup.acceptMetadataUncertain)
    or (potentiallyUndrivable and lineup.acceptPotentiallyUndrivable)
    or safety.chaosAcceptance == "ACCEPT_WITH_WARNING"
  local dnaValid = dna ~= nil and dnaSchema.validateEntry(dna) == true
  local dnaMalformed = dna ~= nil and not dnaValid
  local outcome = details.terminalOutcome
  local applied = outcome == "COMPLETED" or outcome == "COMPLETED_WITH_SKIPS"
    or outcome == "COMPLETED_WITH_WARNING"
    or outcome == "PARTIAL_APPLIED" and lineup.acceptPartial == true
  if outcome == nil then applied = result.success == true and details.partial ~= true end
  local ready = result.success == true and applied and not acceptanceBlocked
    and lifecycle.finalValidationPassed == true and lifecycle.busy == false
    and competitor.pendingWrites == 0 and competitor.pendingTimers == 0 and competitor.pendingCallbacks == 0
    and not dnaMalformed
  competitor.status = result.success == true and (
    outcome == "PARTIAL_APPLIED" and not lineup.acceptPartial and "partial"
    or ready and ((hasWarnings or acceptedWarning or outcome == "COMPLETED_WITH_SKIPS"
      or outcome == "COMPLETED_WITH_WARNING" or dna == nil)
      and "ready_with_warnings" or "ready")
    or "partial"
  ) or "failed"
  competitor.phase = competitor.status
  competitor.phaseProgress = 1
  competitor.terminalState = competitor.status
  competitor.failureCode = result.success ~= true and result.code or nil
  competitor.generationStatus = competitor.status
  competitor.generationReady = competitor.status == "ready"
    or competitor.status == "ready_with_warnings"
    or competitor.status == "partial" and lineup.acceptPartial == true
  competitor.placementReady = false
  competitor.drivabilityState = safety.drivability or "UNKNOWN_OR_PENDING"
  if competitor.drivabilityState == "DRIVABLE" then competitor.drivable = true
  elseif competitor.drivabilityState == "UNDRIVABLE"
    or competitor.drivabilityState == "PARTIAL"
    or competitor.drivabilityState == "NOT_APPLICABLE"
  then competitor.drivable = false
  else competitor.drivable = nil end
  competitor.aiState = competitor.drivable == false and "BLOCKED_NOT_DRIVABLE" or "NOT_PROBED"
  competitor.aiReady = false
  competitor.aiCommandDispatched = false
  local failureContext = type(details.failure) == "table" and details.failure.context or {}
  local acceptanceReason = safety.safetyReasons and safety.safetyReasons.acceptance
    or failureContext and failureContext.ruleId
  local decision = acceptanceBlocked and "REJECT"
    or (hasWarnings or acceptedWarning or safety.chaosAcceptance == "ACCEPT_WITH_WARNING")
      and "ACCEPT_WITH_WARNING" or result.success == true and "ACCEPT" or "FAILED_BEFORE_DECISION"
  competitor.policyDecision = {
    policyProfile = lineup.preset,
    ruleId = acceptanceReason or (uncertain and "metadata_advisory") or "policy_requirements_satisfied",
    severity = decision == "REJECT" and "error"
      or decision == "ACCEPT_WITH_WARNING" and "warning" or "info",
    evidence = {
      runtimeIntegrity = safety.runtimeIntegrity,
      drivability = safety.drivability,
      metadataUncertain = uncertain,
      potentiallyUndrivable = potentiallyUndrivable,
    },
    decision = decision,
  }
  competitor.warning = (result.success ~= true or outcome == "PARTIAL_APPLIED") and result.message or nil
  local persistDNA = (competitor.status == "ready" or competitor.status == "ready_with_warnings")
    and dnaValid
  if result.success == true and dnaMalformed then
    competitor.status = "failed"
    competitor.phase = "failed"
    competitor.terminalState = "failed"
    competitor.failureCode = "lineup_dna_invalid"
    competitor.warning = "Generated Vehicle DNA failed schema validation"
    competitor.generationReady = false
    competitor.placementReady = false
    competitor.aiReady = false
    persistDNA = false
  end
  competitor.dna = persistDNA and util.deepCopy(dna) or nil
  competitor.dnaId = persistDNA and dna and dna.id or nil
  competitor.vehicleDNAId = competitor.dnaId
  competitor.thumbnail = persistDNA and util.deepCopy(dna.thumbnail) or nil
  competitor.modelKey = dna and dna.final and dna.final.modelKey or details.model
  competitor.configuration = details.configuration or dna and dna.base and (dna.base.configKey or dna.base.configPath)
  competitor.source = details.baseConfiguration and {kind = details.baseConfiguration.sourceKind, label = details.baseConfiguration.sourceLabel} or nil
  competitor.dependencies = dna and util.deepCopy(dna.dependencies or {}) or {}
  competitor.coverage = util.deepCopy(details.coverage)
  competitor.raceStatus = "Pending"
  competitor.traits = {
    verified = verified,
    metadataUncertain = uncertain,
    potentiallyUndrivable = potentiallyUndrivable,
  }
  competitor.generationClosed = true
  competitor.validationState = result.success == true and "validated" or "failed"
  competitor.randomizationState = result.success == true and "complete" or "failed"
  if result.success == true and dnaMalformed then
    competitor.generationStatus = "failed"
    competitor.validationState = "dna_schema_failed"
    competitor.randomizationState = "failed"
  end
  if result.success ~= true then
    competitor.spawnState = "failed"
    competitor.placementState = "failed"
  elseif competitor.status == "partial" then
    competitor.placementState = "partial_ready"
  end
  if acceptanceBlocked then
    competitor.warning = uncertain and not lineup.acceptMetadataUncertain
      and "Metadata-uncertain result requires explicit acceptance"
      or "Potentially undrivable result requires explicit acceptance"
  elseif competitor.status == "partial" and not lineup.acceptPartial then
    competitor.warning = "Partial result requires explicit acceptance"
  elseif acceptedWarning and not competitor.warning then
    competitor.warning = uncertain and "Metadata uncertainty was explicitly accepted"
      or "Potentially undrivable status was explicitly accepted"
  elseif competitor.status == "ready_with_warnings" and dna == nil and not competitor.warning then
    competitor.warning = "Vehicle retained; DNA persistence was unavailable"
  end
  if not acceptedState(lineup, competitor) and competitor.modelKey and competitor.configuration
    and competitor.failureCode ~= "no_eligible_vehicles"
  then
    competitor.rejectedCandidates = competitor.rejectedCandidates or {}
    if #competitor.rejectedCandidates < 8 then
      competitor.rejectedCandidates[#competitor.rejectedCandidates + 1] = {
        modelKey = competitor.modelKey, configuration = competitor.configuration,
        failureCode = competitor.failureCode, decision = competitor.policyDecision and competitor.policyDecision.decision,
      }
    end
  end
  lineup.nextIndex = index + 1
  lineup.updatedAt = os.time()
  return true
end

local function defaultName(index) return "Competitor " .. tostring(index) end

-- Names an accepted car after its vehicle. A name typed by the player is never replaced.
local function nameAfterVehicle(lineup, index, vehicleName)
  local competitor = lineup and lineup.competitors and lineup.competitors[index]
  if not competitor or type(vehicleName) ~= "string" or vehicleName == ""
    or competitor.name ~= defaultName(index)
  then return false end
  local base, taken = vehicleName:sub(1, 70), {}
  for _, other in ipairs(lineup.competitors) do taken[other.name] = true end
  local name, copy = base, 2
  while taken[name] do name, copy = base .. " (" .. copy .. ")", copy + 1 end
  competitor.name = name
  return true
end

local function reorder(lineup, index, newPosition)
  local competitor = lineup and lineup.competitors and lineup.competitors[index]
  newPosition = math.floor(tonumber(newPosition) or -1)
  if not competitor then return false, "lineup_competitor_missing" end
  if newPosition < 1 or newPosition > #lineup.competitors then return false, "lineup_position_invalid" end
  local oldPosition = math.floor(tonumber(competitor.position) or index)
  if oldPosition == newPosition then return true end
  for _, other in ipairs(lineup.competitors) do
    local position = math.floor(tonumber(other.position) or other.index)
    if other ~= competitor then
      if newPosition < oldPosition and position >= newPosition and position < oldPosition then
        other.position = position + 1
      elseif newPosition > oldPosition and position > oldPosition and position <= newPosition then
        other.position = position - 1
      end
    end
  end
  competitor.position = newPosition
  lineup.updatedAt = os.time()
  return true
end

-- Vehicles that already exist are repositioned as one batch; DNA-only slots
-- (e.g. an imported lineup) are spawned only when nothing exists yet, so the
-- fast reposition path never inherits the conservative spawn pipeline.
local function placementCompetitors(lineup, options, registry)
  options = type(options) == "table" and options or {}
  local existing, dnaOnly = {}, {}
  for _, competitor in ipairs(lineup and lineup.competitors or {}) do
    if isPlacementUsable(lineup, competitor, registry) then existing[#existing + 1] = competitor
    elseif acceptedState(lineup, competitor) and competitor.managedHandle == nil
      and competitor.currentVehicleId == nil
    then dnaOnly[#dnaOnly + 1] = competitor end
  end
  local result = #existing > 0 and existing or dnaOnly
  table.sort(result, function(left, right)
    local leftPosition = tonumber(left.position) or tonumber(left.index) or 0
    local rightPosition = tonumber(right.position) or tonumber(right.index) or 0
    return leftPosition == rightPosition and tostring(left.id) < tostring(right.id)
      or leftPosition < rightPosition
  end)
  if options.spawnAll == false then
    local selected = result[1]
    if options.useNextLineupCompetitor == true then
      selected = nil
      for _, competitor in ipairs(result) do
        if competitor.placementReady ~= true then selected = competitor; break end
      end
    end
    result = selected and {selected} or {}
  end
  return result
end

local function placementAvailability(lineup, managedVehicles, operationBusy, placementBusy)
  if not lineup then return {available = false, count = 0, reason = "race_required"} end
  local count = 0
  for _, competitor in ipairs(lineup.competitors or {}) do
    if managedVehicles and isPlacementUsable(lineup, competitor, managedVehicles) then count = count + 1 end
  end
  if operationBusy == true then
    return {available = false, count = count, reason = "operation_busy"}
  end
  if placementBusy == true then
    return {available = false, count = count, reason = "placement_busy"}
  end
  if count == 0 then
    return {available = false, count = 0,
      reason = "no_ready_competitors"}
  end
  return {available = true, count = count}
end

local function resetForAttempt(lineup, competitor, index)
  competitor.status, competitor.phase, competitor.generationStatus, competitor.generationClosed = "planned", "planned", "planned", false
  competitor.phaseProgress, competitor.terminalState, competitor.failureCode = 0, nil, nil
  competitor.spawnState, competitor.validationState, competitor.placementState = "planned", "pending", "planned"
  competitor.dna, competitor.dnaId, competitor.vehicleDNAId = nil, nil, nil
  competitor.currentVehicleId, competitor.acceptedVehicleId, competitor.candidateVehicleId = nil, nil, nil
  competitor.ownedTemporaryIds = {}
  competitor.generationReady, competitor.placementReady, competitor.aiReady = false, false, false
  competitor.drivabilityState, competitor.drivable = "UNKNOWN_OR_PENDING", nil
  competitor.aiState, competitor.aiCommandDispatched = "NOT_PROBED", false
  lineup.nextIndex, lineup.active = index, true
end

-- options.automatic marks recovery chosen by planRecovery rather than a click.
local function resolveFailure(lineup, index, action, options)
  local competitor = lineup and lineup.competitors and lineup.competitors[index]
  if not competitor then return false, "lineup_competitor_missing" end
  if competitor.status ~= "failed" and competitor.status ~= "partial" then return false, "lineup_competitor_not_failed" end
  local originalFailure = competitor.failureCode
    or competitor.policyDecision and competitor.policyDecision.decision == "REJECT" and "policy_rejected" or nil
  if action == "retry" then
    if (competitor.attemptCount or 0) >= (lineup.maxAttemptsPerCompetitor or 3) then return false, "lineup_attempt_limit" end
    resetForAttempt(lineup, competitor, index)
    competitor.warning = "Retry requested with a new target generation and independent retry substream"
  elseif action == "fallback" then
    resetForAttempt(lineup, competitor, index)
    competitor.forceOfficialFallback = true
    competitor.officialFallbackUsed = true
    competitor.warning = "Verified official fallback requested"
  elseif action == "skip" then
    competitor.status, competitor.phase, competitor.generationStatus, competitor.generationClosed = "skipped", "skipped", "skipped", true
    competitor.phaseProgress, competitor.terminalState = 1, "skipped"
    competitor.warning = "Slot skipped by user"
    competitor.spawnState, competitor.validationState, competitor.placementState = "skipped", "skipped", "skipped"
    competitor.dna, competitor.dnaId, competitor.vehicleDNAId = nil, nil, nil
    competitor.currentVehicleId, competitor.acceptedVehicleId, competitor.candidateVehicleId = nil, nil, nil
    competitor.ownedTemporaryIds = {}
    competitor.generationReady, competitor.placementReady, competitor.aiReady = false, false, false
    competitor.drivabilityState, competitor.drivable = "NOT_APPLICABLE", false
    competitor.aiState, competitor.aiCommandDispatched = "SKIPPED", false
    lineup.nextIndex, lineup.active = math.max(lineup.nextIndex or 1, index + 1), true
  elseif action == "stop" then
    cancel(lineup, "Generation stopped by user")
    competitor.warning = "Generation stopped by user"
  else
    return false, "lineup_failure_action_invalid"
  end
  if action == "retry" or action == "fallback" then
    competitor.recoveryLog = competitor.recoveryLog or {}
    if #competitor.recoveryLog < 8 then
      competitor.recoveryLog[#competitor.recoveryLog + 1] = {
        action = action, automatic = type(options) == "table" and options.automatic == true,
        originalFailure = originalFailure, attempt = competitor.attemptCount or 0,
      }
    end
  end
  lineup.updatedAt = os.time()
  return true
end

local function summary(lineup)
  local result = {
    active = lineup and lineup.active == true, total = 0, ready = 0, partial = 0,
    failed = 0, cancelled = 0, removed = 0, skipped = 0, pending = 0, generated = 0,
    generationReady = 0, placementReady = 0, positioned = 0, drivable = 0, aiReady = 0,
    generatedNotDrivable = 0, aiCommandDispatched = 0,
    retries = 0, quarantinedCandidates = 0,
    totalGenerationTime = lineup and math.max(0, os.time() - (tonumber(lineup.createdAt) or os.time())) or 0,
    generationState = lineup and lineup.generationState or "failed",
    totalVehicles = lineup and (lineup.totalVehicles or #(lineup.competitors or {})) or 0,
    aiOpponents = lineup and (lineup.aiOpponentCount or #(lineup.competitors or {})) or 0,
    playerParticipates = lineup and lineup.playerParticipates == true,
  }
  result.configuredVehicles = result.totalVehicles
  result.plannedOpponents = result.aiOpponents
  for _, competitor in ipairs(lineup and lineup.competitors or {}) do
    result.total = result.total + 1
    local physicallyBound = isBound(competitor)
    local generationUsable = isGenerationUsable(lineup, competitor)
    if physicallyBound then result.generated = result.generated + 1 end
    if generationUsable then result.generationReady = result.generationReady + 1 end
    if generationUsable and competitor.placementReady == true then result.placementReady = result.placementReady + 1 end
    if generationUsable and competitor.placementState == "placed" then result.positioned = result.positioned + 1 end
    if generationUsable and competitor.drivable == true then result.drivable = result.drivable + 1
    elseif generationUsable and competitor.drivable == false then
      result.generatedNotDrivable = result.generatedNotDrivable + 1
    end
    if isAIUsable(lineup, competitor) then result.aiReady = result.aiReady + 1 end
    if physicallyBound and competitor.aiCommandDispatched == true then
      result.aiCommandDispatched = result.aiCommandDispatched + 1
    end
    if acceptedState(lineup, competitor) and physicallyBound then
      if competitor.status == "partial" then result.partial = result.partial + 1
      else result.ready = result.ready + 1 end
    elseif competitor.status == "failed" then result.failed = result.failed + 1
    elseif competitor.status == "cancelled" then result.cancelled = result.cancelled + 1
    elseif competitor.status == "removed" then result.removed = result.removed + 1
    elseif competitor.status == "skipped" then result.skipped = result.skipped + 1
    else result.pending = result.pending + 1 end
    result.retries = result.retries + math.max(0, (competitor.attemptCount or 0) - 1)
    if competitor.forceOfficialFallback or competitor.quarantinedCandidateReplaced then
      result.quarantinedCandidates = result.quarantinedCandidates + 1
    end
  end
  local terminal = result.ready + result.partial + result.failed + result.cancelled
    + result.removed + result.skipped
  local activeProgress = 0
  for _, competitor in ipairs(lineup and lineup.competitors or {}) do
    if competitor.generationClosed ~= true then
      activeProgress = math.max(activeProgress, util.clamp(tonumber(competitor.phaseProgress) or 0, 0, 1))
    end
  end
  result.overallProgress = result.total > 0 and util.clamp((terminal + activeProgress) / result.total, 0, 1) or 0
  return result
end

-- One opponent's progress as a share of the whole Race; any other operation is its own whole.
local function overallProgress(lineup, index, phaseProgress)
  if not lineup or not index then return phaseProgress end
  return util.clamp((index - 1 + phaseProgress) / math.max(1, #(lineup.competitors or {})), 0, 1)
end

M.PRESETS = PRESETS
M.overallProgress = overallProgress
M.RULE_DEFAULTS = RULE_DEFAULTS
M.POLICY_FIELDS = POLICY_FIELDS
M.PRESET_POLICIES = PRESET_POLICIES
M.sanitizePolicy = sanitizePolicy
M.PARTICIPATION_MODES = PARTICIPATION_MODES
M.raceSeed = raceSeed
M.verifiedTraits = verifiedTraits
M.metadataUncertain = metadataUncertain
M.presetOptions = presetOptions
M.filterModels = filterModels
M.selectCandidatePool = selectCandidatePool
M.RELAXATION_LEVELS = RELAXATION_LEVELS
M.diversityReferences = diversityReferences
M.planRecovery = planRecovery
M.isBound = isBound
M.isGenerationUsable = isGenerationUsable
M.isPlacementUsable = isPlacementUsable
M.isAIUsable = isAIUsable
M.poolSummary = poolSummary
M.domainSeed = domainSeed
M.create = create
M.nextCompetitor = nextCompetitor
M.record = record
M.nameAfterVehicle = nameAfterVehicle
M.setPhase = setPhase
M.cancel = cancel
M.resolveFailure = resolveFailure
M.summary = summary
M.reorder = reorder
M.placementCompetitors = placementCompetitors
M.placementAvailability = placementAvailability
M.acceptedState = acceptedState
M.knownRemoved = knownRemoved
M.markRemoved = markRemoved
M.cleanupClassification = cleanupClassification
M.aiEligibility = aiEligibility

return M
