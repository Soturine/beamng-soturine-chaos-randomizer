local util = require("ge/extensions/soturineChaosRandomizer/util")
local fingerprint = require("ge/extensions/soturineChaosRandomizer/vehicleDNAFingerprint")
local configVerification = require("ge/extensions/soturineChaosRandomizer/configVerification")

local M = {}

local function resolveSlot(saved, scan, modelKey)
  local candidates = {}
  for _, current in ipairs(type(scan) == "table" and scan.slots or {}) do
    local parentMatches = saved.parentPart == nil or saved.parentPart == current.parentPart
    if current.path == saved.path and current.id == saved.slotId and parentMatches then
      return current, "exact_path_slot_parent"
    end
  end
  for _, current in ipairs(type(scan) == "table" and scan.slots or {}) do
    if current.path == saved.path and current.id == saved.slotId then
      return current, "exact_path_slot"
    end
  end
  for _, current in ipairs(type(scan) == "table" and scan.slots or {}) do
    if current.id == saved.slotId and (saved.parentPart == nil or saved.parentPart == current.parentPart) then
      candidates[#candidates + 1] = current
    end
  end
  if #candidates == 1 and modelKey then return candidates[1], "unique_slot_parent_model" end
  if #candidates > 1 then return nil, "slot_resolution_ambiguous" end
  return nil, "slot_missing"
end

local function contains(values, expected)
  for _, value in ipairs(values or {}) do if value == expected then return true end end
  return false
end

local function slotIndex(slots)
  local index = {}
  for _, slot in ipairs(type(slots) == "table" and slots or {}) do index[slot.path] = slot end
  return index
end

-- Parts are restored parent first. While an ancestor still carries another part,
-- the slots below it belong to that other part, so a saved slot that cannot be
-- found yet is pending. It is missing only when every ancestor already matches.
local function pendingAncestor(saved, savedByPath, currentByPath)
  local path, visited = saved.parentPath, {}
  while type(path) == "string" and not visited[path] do
    visited[path] = true
    local parent, current = savedByPath[path], currentByPath[path]
    if not parent then return nil end
    if current and current.id == parent.slotId then
      if current.currentPart == parent.partName then return nil end
      return contains(current.candidates, parent.partName) and path or nil
    end
    path = parent.parentPath
  end
  return nil
end

local function resolver(slots, scan, modelKey)
  local savedByPath, currentByPath = slotIndex(slots), slotIndex(type(scan) == "table" and scan.slots)
  return function(saved)
    local current, strategy = resolveSlot(saved, scan, modelKey)
    if strategy ~= "exact_path_slot_parent" and pendingAncestor(saved, savedByPath, currentByPath) then
      return nil, "slot_pending_parent"
    end
    return current, strategy
  end
end

-- Wheel alignment is declared from high to low in most official vehicles.
-- DNA saved up to v0.7.12 can hold values of parts that were already gone.
local function isLeftoverTuning(saved, metadata)
  return type(metadata) ~= "table" and saved.minimum == nil and saved.maximum == nil and saved.title == nil
end

local function tuningBounds(metadata)
  local minimum, maximum = tonumber(metadata.min), tonumber(metadata.max)
  if minimum and maximum and minimum > maximum then return maximum, minimum end
  return minimum, maximum
end

local function deviationKey(value)
  return table.concat({
    tostring(value.phase or "target"), tostring(value.savedPath or ""), tostring(value.slotId or ""),
    tostring(value.partName or ""), tostring(value.reason or ""),
  }, "|")
end

local function addDeviation(report, value)
  report._deviationKeys = report._deviationKeys or {}
  local key = deviationKey(value)
  if report._deviationKeys[key] then return end
  report._deviationKeys[key] = true
  report.deviations[#report.deviations + 1] = value
end

local function evaluate(entry, environment, mode)
  entry = type(entry) == "table" and entry or {}
  environment = type(environment) == "table" and environment or {}
  mode = mode == "compatible" and "compatible" or "exact"
  local report = {
    mode = mode,
    status = "exact",
    model = {expected = entry.base and entry.base.modelKey, available = false},
    configuration = {expected = entry.base and (entry.base.configPath or entry.base.configKey), available = false, confirmed = false},
    slots = {}, tuning = {}, paints = {}, dependencies = {}, warnings = {}, actions = {}, deviations = {},
    environment = {},
    missing = 0, changed = 0, ambiguous = 0,
    blocking = 0, pending = 0,
  }
  local models = environment.modelsByKey or {}
  report.model.available = models[report.model.expected] ~= nil
  if not report.model.available then report.missing = report.missing + 1 end
  local registryConfig, configStrategy = configVerification.resolveRegistryConfig(
    report.model.expected,
    entry.base and entry.base.configPath,
    entry.base and entry.base.configKey,
    entry.base and entry.base.stateSignature,
    environment.configs
  )
  report.configuration.available = registryConfig ~= nil
  report.configuration.strategy = configStrategy
  report.configuration.resolvedPath = registryConfig and configVerification.normalizePath(registryConfig.path)
  report.configuration.resolvedKey = registryConfig and registryConfig.key
  if not report.configuration.available then report.missing = report.missing + 1 end
  local expectedConfig = configVerification.normalizePath(entry.base and entry.base.configPath)
  local currentConfig = configVerification.normalizePath(environment.currentConfigPath)
  local expectedScoped = configVerification.scopedKey(report.model.expected, entry.base and entry.base.configKey)
  local currentScoped = configVerification.scopedKey(environment.currentModelKey, environment.currentConfigKey or currentConfig)
  report.configuration.confirmed = (expectedConfig and currentConfig and currentConfig == expectedConfig)
    or (expectedScoped and currentScoped and expectedScoped == currentScoped)

  report.registryStatus = report.model.available and report.configuration.available
    and (configStrategy == "normalized_path" and "registry_exact" or "registry_compatible")
    or "registry_incompatible"

  local slotEvidence = type(environment.scan) == "table"
  local resolve = resolver(entry.final and entry.final.slots, environment.scan, report.model.expected)
  local partsDiffer = false
  for _, saved in ipairs(entry.final and entry.final.slots or {}) do
    if not slotEvidence then
      report.slots[#report.slots + 1] = {savedPath = saved.path, slotId = saved.slotId, partName = saved.partName, available = nil, strategy = "target_not_loaded"}
    else
    local current, strategy = resolve(saved)
    local available = current ~= nil and (saved.partName == "" or contains(current.candidates, saved.partName) or current.currentPart == saved.partName)
    local item = {
      savedPath = saved.path, resolvedPath = current and current.path, slotId = saved.slotId,
      partName = saved.partName, strategy = strategy, available = available,
      required = saved.required == true or saved.coreSlot == true,
    }
    if current and current.currentPart ~= saved.partName then partsDiffer = true end
    if strategy == "slot_pending_parent" then
      item.available = nil
      report.pending = report.pending + 1
      report.actions[#report.actions + 1] = {phase = "parts", path = saved.path, action = "apply_after_parent", reason = strategy}
    elseif not current then
      if strategy == "slot_resolution_ambiguous" then report.ambiguous = report.ambiguous + 1 else report.missing = report.missing + 1 end
      if item.required then report.blocking = report.blocking + 1 end
      report.actions[#report.actions + 1] = {phase = "parts", path = saved.path, action = "omit", reason = strategy}
      if not item.required then addDeviation(report, {
        phase = "target_preflight", savedPath = saved.path, resolvedPath = nil, slotId = saved.slotId,
        partName = saved.partName, reason = "optional_slot_omitted", blocking = false,
      }) end
    elseif not available then
      report.missing = report.missing + 1
      if item.required then report.blocking = report.blocking + 1 end
      report.actions[#report.actions + 1] = {phase = "parts", path = saved.path, action = "omit", reason = "part_missing"}
      if not item.required then
        addDeviation(report, {
          phase = "target_preflight", savedPath = saved.path, resolvedPath = current.path, slotId = saved.slotId,
          partName = saved.partName, reason = "optional_part_omitted", blocking = false,
        })
        if current.defaultPart and current.currentPart == current.defaultPart then addDeviation(report, {
          phase = "target_preflight", savedPath = saved.path, resolvedPath = current.path, slotId = saved.slotId,
          partName = saved.partName, reason = "optional_part_defaulted", blocking = false,
        }) end
      end
    elseif strategy ~= "exact_path_slot_parent" then
      addDeviation(report, {
        phase = "target_preflight", savedPath = saved.path, resolvedPath = current.path, slotId = saved.slotId,
        partName = saved.partName, reason = "slot_remapped", blocking = false,
      })
    end
    report.slots[#report.slots + 1] = item
    end
  end
  -- Different parts legitimately open different slots and tuning variables. Both
  -- can only be compared once the saved parts are on the vehicle.
  if slotEvidence and not partsDiffer and #(environment.scan.slots or {}) ~= #(entry.final and entry.final.slots or {}) then
    report.changed = report.changed + 1
    report.warnings[#report.warnings + 1] = "Loaded slot topology differs from the saved DNA."
  end

  local variables = environment.variables or {}
  for _, saved in ipairs(entry.final and entry.final.tuning or {}) do
    local metadata = variables[saved.name]
    if not isLeftoverTuning(saved, metadata) then
      local minimum, maximum = tuningBounds(type(metadata) == "table" and metadata or {})
      local available = minimum ~= nil and maximum ~= nil
      local inRange = available and saved.value >= minimum and saved.value <= maximum
      if partsDiffer and not inRange then
        available, inRange = nil, nil
        report.actions[#report.actions + 1] = {phase = "tuning", name = saved.name, action = "apply_after_parent", reason = "tuning_pending_parts"}
      elseif not available then
        report.missing = report.missing + 1
        report.actions[#report.actions + 1] = {phase = "tuning", name = saved.name, action = "omit", reason = "tuning_missing"}
        addDeviation(report, {phase = "target_preflight", reason = "tuning_missing", name = saved.name, blocking = false})
      elseif not inRange then
        report.changed = report.changed + 1
        report.actions[#report.actions + 1] = {phase = "tuning", name = saved.name, action = "clamp", reason = "tuning_out_of_range"}
        addDeviation(report, {phase = "target_preflight", reason = "tuning_clamped", name = saved.name, blocking = false})
      end
      report.tuning[#report.tuning + 1] = {name = saved.name, available = available, inRange = inRange}
    end
  end
  local paintCount = #(environment.paints or {})
  for index, _ in ipairs(entry.final and entry.final.paints or {}) do
    local available = index <= paintCount
    if not available then
      report.missing = report.missing + 1
      report.actions[#report.actions + 1] = {phase = "paint", layer = index, action = "omit", reason = "paint_layer_missing"}
      addDeviation(report, {phase = "target_preflight", reason = "paint_layer_omitted", layer = index, blocking = false})
    end
    report.paints[#report.paints + 1] = {layer = index, available = available}
  end
  if paintCount ~= #(entry.final and entry.final.paints or {}) then report.changed = report.changed + 1 end

  local availableModIDs = environment.availableModIDs or {}
  local baseDependency = entry.dependencies and entry.dependencies.baseConfiguration
  if type(baseDependency) == "table" and next(baseDependency) ~= nil then
    local baseID = baseDependency.modID and tostring(baseDependency.modID) or tostring(baseDependency.configPath or baseDependency.configKey or "")
    local baseAvailable = report.configuration.available
    if baseDependency.sourceKind == "mod" and baseDependency.modID ~= nil then
      baseAvailable = baseAvailable and availableModIDs[tostring(baseDependency.modID)] == true
    end
    report.dependencies[#report.dependencies + 1] = {
      kind = "baseConfiguration", id = baseID, label = baseDependency.sourceLabel, available = baseAvailable,
    }
    if not baseAvailable then report.actions[#report.actions + 1] = {
      phase = "dependencies", id = baseID, action = "report_missing", reason = "base_configuration_missing",
    } end
  end
  for _, dependency in ipairs(entry.dependencies and entry.dependencies.mods or {}) do
    local dependencyId = tostring(dependency.modID or dependency.id or "")
    local available = dependencyId ~= "" and availableModIDs[dependencyId] == true
    report.dependencies[#report.dependencies + 1] = {
      kind = "mod", id = dependencyId, label = dependency.label, available = available,
    }
    if not available then
      report.missing = report.missing + 1
      report.actions[#report.actions + 1] = {phase = "dependencies", id = dependencyId, action = "report_missing", reason = "mod_missing"}
    end
  end
  for _, dependency in ipairs(entry.dependencies and entry.dependencies.unknown or {}) do
    report.dependencies[#report.dependencies + 1] = {
      kind = "unknown", id = dependency.id, label = dependency.label, available = nil,
    }
  end

  local currentEnvironment = {
    beamNGVersion = tostring(environment.gameVersion or "unknown"),
    extensionVersion = tostring(environment.extensionVersion or "unknown"),
    targetBeamNG = tostring(environment.targetBeamNG or "unknown"),
    schemaVersion = tonumber(entry.schemaVersion),
    generatorVersion = tonumber(environment.generatorVersion),
  }
  local currentFingerprint = fingerprint.fingerprint(currentEnvironment)
  report.environment = {
    savedBeamNG = entry.environment and entry.environment.beamNGVersion,
    currentBeamNG = currentEnvironment.beamNGVersion,
    savedExtension = entry.environment and entry.environment.extensionVersion,
    currentExtension = currentEnvironment.extensionVersion,
    savedGenerator = entry.generation and entry.generation.generatorVersion,
    currentGenerator = currentEnvironment.generatorVersion,
    savedFingerprint = entry.fingerprints and entry.fingerprints.environment,
    currentFingerprint = currentFingerprint,
  }
  if report.environment.savedBeamNG ~= report.environment.currentBeamNG then
    report.changed = report.changed + 1
    report.warnings[#report.warnings + 1] = "BeamNG version differs from the saved DNA environment."
  end
  if report.environment.savedExtension ~= report.environment.currentExtension then
    report.changed = report.changed + 1
    report.warnings[#report.warnings + 1] = "Chaos Randomizer version differs from the saved DNA environment."
  end
  if tonumber(report.environment.savedGenerator) ~= tonumber(report.environment.currentGenerator) then
    report.changed = report.changed + 1
    report.warnings[#report.warnings + 1] = "Generator version differs; Replay Seed is unavailable for this algorithm."
  end

  if report.registryStatus == "registry_incompatible" then report.status = "incompatible"
  elseif not slotEvidence or not report.configuration.confirmed
    or (environment.currentModelKey ~= nil and environment.currentModelKey ~= report.model.expected)
  then
    report.status = "target_inspection_required"
    report.targetInspectionRequired = true
  elseif report.ambiguous > 0 or report.blocking > 0 then report.status = "incompatible"
  elseif report.pending > 0 and environment.baseLoaded ~= true then
    -- The restore reloads the saved base first; only that inspection is conclusive.
    report.status = "target_inspection_required"
    report.targetInspectionRequired = true
  elseif report.missing == 0 and report.changed == 0 and #report.deviations == 0 then report.status = "exact"
  elseif mode == "compatible" and report.model.available and report.configuration.available then
    report.status = (report.missing > 0 or #report.deviations > 0) and "partial" or "compatible"
  else report.status = "incompatible" end
  report._deviationKeys = nil
  return report
end

M.resolveSlot = resolveSlot
M.resolver = resolver
M.tuningBounds = tuningBounds
M.isLeftoverTuning = isLeftoverTuning
M.evaluate = evaluate
M.deviationKey = deviationKey

return M
