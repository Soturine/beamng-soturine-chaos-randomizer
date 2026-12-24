-- Reads the installed vehicle models and configurations.

local core = require("ge/extensions/soturineChaosRandomizer/host/core")
local util = require("ge/extensions/soturineChaosRandomizer/util")

local M = {}

local function enrichRegistryConfigs(configs)
  configs = util.deepCopy(type(configs) == "table" and configs or {})
  local modManager = type(core_modmanager) == "table" and core_modmanager
    or type(extensions) == "table" and extensions.core_modmanager
  if type(modManager) == "table" and type(modManager.getModFromPath) == "function" then
    for _, config in pairs(configs) do
      local label = type(config) == "table" and util.normalizeText(config.Source or config.source) or ""
      local hasExplicitSource = type(config) == "table" and (
        config.userSaved == true or config.player == true or config.modID ~= nil or config.modId ~= nil
        or label == "custom" or label == "mod" or label == "beamng - official" or label == "official"
      )
      if type(config) == "table" and type(config.pcFilename) == "string" and not hasExplicitSource then
        local owned, mod = pcall(modManager.getModFromPath, config.pcFilename)
        if owned and type(mod) == "table" then
          config.pathOwnership = {
            kind = "mod", modID = mod.modID, modName = mod.modname,
            sourceLabel = mod.modData and mod.modData.title or mod.modname,
            strategy = "core_modmanager.getModFromPath",
          }
        end
      end
    end
  end
  return configs
end

local function readRegistrySnapshot()
  if type(core_vehicles) ~= "table" or type(core_vehicles.getModelList) ~= "function" or type(core_vehicles.getConfigList) ~= "function" then
    return true, {
      modelsReady = false, configsReady = false, models = {}, configs = {},
      modelCount = 0, configCount = 0, issues = {"registry_api_unavailable"},
    }
  end
  local snapshot = {models = {}, configs = {}, issues = {}}
  local okModels, modelResult = pcall(core_vehicles.getModelList, true)
  if okModels and type(modelResult) == "table" and type(modelResult.models) == "table" then
    snapshot.models = util.deepCopy(modelResult.models)
    snapshot.modelsReady = next(snapshot.models) ~= nil
  else
    snapshot.modelsReady = false
    snapshot.issues[#snapshot.issues + 1] = okModels and "models_unexpected_shape" or "models_api_failure"
  end
  local okConfigs, configResult = pcall(core_vehicles.getConfigList, true)
  if okConfigs and type(configResult) == "table" and type(configResult.configs) == "table" then
    snapshot.configs = enrichRegistryConfigs(configResult.configs)
    snapshot.configsReady = next(snapshot.configs) ~= nil
  else
    snapshot.configsReady = false
    snapshot.issues[#snapshot.issues + 1] = okConfigs and "configs_unexpected_shape" or "configs_api_failure"
  end
  for _ in pairs(snapshot.models) do snapshot.modelCount = (snapshot.modelCount or 0) + 1 end
  for _ in pairs(snapshot.configs) do snapshot.configCount = (snapshot.configCount or 0) + 1 end
  snapshot.modelCount = snapshot.modelCount or 0
  snapshot.configCount = snapshot.configCount or 0
  return true, snapshot
end

local function getRegistryData()
  local ok, snapshot = readRegistrySnapshot()
  if not ok then return false, snapshot end
  if snapshot.modelsReady ~= true or snapshot.configsReady ~= true then
    return false, core.errorValue("registry_not_ready", "The BeamNG vehicle registry is not fully ready", {
      issues = snapshot.issues, models = snapshot.modelCount, configurations = snapshot.configCount,
    })
  end
  return true, {models = snapshot.models, configs = snapshot.configs}
end

M.getRegistryData = getRegistryData
M.readRegistrySnapshot = readRegistrySnapshot

return M
