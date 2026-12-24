-- Creative locks: what a Chaos operation must keep on the current vehicle.

local configVerification = require("ge/extensions/soturineChaosRandomizer/configVerification")
local settingsModule = require("ge/extensions/soturineChaosRandomizer/settings")
local slotScanner = require("ge/extensions/soturineChaosRandomizer/slotScanner")
local util = require("ge/extensions/soturineChaosRandomizer/util")
local vehicleDNALocks = require("ge/extensions/soturineChaosRandomizer/vehicleDNALocks")
local vehicleDNAStorage = require("ge/extensions/soturineChaosRandomizer/vehicleDNAStorage")

local M = {}

function M.create(ctx)
  local C = {}
  local runtime = ctx.runtime
  local adapter = ctx.adapter
  local initialize = ctx.initialize
  local setResult = ctx.setResult
  local publishState = ctx.publishState

  local function persistLockProfile(profile, code, message)
    if runtime.state.busy then return false end
    profile = vehicleDNALocks.normalize(profile)
    if vehicleDNALocks.requiresModel(profile) then
      local okModel, modelKey = adapter.getCurrentModelKey()
      if not okModel then
        setResult(false, "lock_model_unresolved", "Model-bound locks require an active vehicle")
        publishState()
        return false
      end
      profile.boundModelKey = modelKey
      if profile.configuration then
        local okConfig, config = adapter.getCurrentConfig()
        if not okConfig then
          setResult(false, "lock_configuration_unresolved", "Configuration Lock requires a readable active configuration")
          publishState()
          return false
        end
        profile.boundConfigKey = configVerification.normalizePath(config.partConfigFilename)
      else
        profile.boundConfigKey = nil
      end
    else
      profile.boundModelKey = nil
      profile.boundConfigKey = nil
    end
    runtime.settings.lockProfile = vehicleDNALocks.normalize(profile)
    local ok, saveError = adapter.saveSettings(settingsModule.forPersistence(runtime.settings))
    if ok then setResult(true, code or "lock_profile_updated", message or "Lock profile updated", {
      summary = vehicleDNALocks.summary(runtime.settings.lockProfile),
    }) else setResult(false, saveError.code, saveError.message, {settingsAppliedForSession = true}) end
    publishState()
    return ok
  end

  function C.updateLockProfile(patch)
    initialize()
    return persistLockProfile(vehicleDNALocks.applyPatch(runtime.settings.lockProfile, patch))
  end

  function C.lockVehicle(locked)
    return C.updateLockProfile({vehicle = locked ~= false})
  end

  function C.lockConfiguration(locked)
    return C.updateLockProfile({configuration = locked ~= false})
  end

  function C.lockCategory(category, locked)
    initialize()
    local allowed = false
    for _, value in ipairs(vehicleDNALocks.CATEGORIES) do if value == category then allowed = true; break end end
    if not allowed then setResult(false, "lock_category_invalid", "Unknown lock category"); publishState(); return false end
    local profile = vehicleDNALocks.normalize(runtime.settings.lockProfile)
    profile.categories[category] = locked ~= false and true or nil
    return persistLockProfile(profile, "lock_category_updated", "Category lock updated")
  end

  local function currentLockScan()
    local okSnapshot, snapshot = adapter.getCurrentSlotSnapshot()
    if not okSnapshot then return nil, snapshot end
    local scan, reason = slotScanner.scan(snapshot.tree, snapshot.metadataByPath)
    if not scan then return nil, adapter.errorValue(reason, "Current slot tree is unavailable for locks") end
    return scan
  end

  function C.lockCurrentParts()
    initialize()
    if runtime.state.busy then return false end
    local scan, scanError = currentLockScan()
    if not scan then setResult(false, scanError.code, scanError.message); publishState(); return false end
    local profile = vehicleDNALocks.normalize(runtime.settings.lockProfile)
    local count = 0
    for _, slot in ipairs(scan.slots or {}) do
      if count >= vehicleDNALocks.MAX_SLOT_LOCKS then break end
      if type(slot.currentPart) == "string" and slot.currentPart ~= "" then
        profile.parts[slot.path] = {
          path = slot.path, slotId = slot.id, parentPath = slot.parentPath,
          parentPart = slot.parentPart, partName = slot.currentPart,
        }
        count = count + 1
      end
    end
    return persistLockProfile(profile, "current_parts_locked", string.format("Locked %d current parts", count))
  end

  function C.lockSlot(path, locked)
    initialize()
    if runtime.state.busy then return false end
    local profile = vehicleDNALocks.normalize(runtime.settings.lockProfile)
    if locked == false then profile.slots[path] = nil
    else
      local scan, scanError = currentLockScan()
      if not scan then setResult(false, scanError.code, scanError.message); publishState(); return false end
      local slot = scan.byPath[path]
      if not slot then setResult(false, "lock_slot_unresolved", "The slot path is not present in the current tree"); publishState(); return false end
      profile.slots[path] = {
        path = path, slotId = slot.id, parentPath = slot.parentPath,
        parentPart = slot.parentPart, partName = slot.currentPart ~= "" and slot.currentPart or nil,
      }
    end
    return persistLockProfile(profile, "lock_slot_updated", "Slot lock updated")
  end

  function C.unlockSlot(path) return C.lockSlot(path, false) end

  function C.lockPart(path, locked)
    initialize()
    if runtime.state.busy then return false end
    local profile = vehicleDNALocks.normalize(runtime.settings.lockProfile)
    if locked == false then profile.parts[path] = nil
    else
      local scan, scanError = currentLockScan()
      if not scan then setResult(false, scanError.code, scanError.message); publishState(); return false end
      local slot = scan.byPath[path]
      if not slot or type(slot.currentPart) ~= "string" or slot.currentPart == "" then
        setResult(false, "lock_part_unresolved", "No current part can be locked at this slot"); publishState(); return false
      end
      profile.parts[path] = {
        path = path, slotId = slot.id, parentPath = slot.parentPath,
        parentPart = slot.parentPart, partName = slot.currentPart,
      }
    end
    return persistLockProfile(profile, "lock_part_updated", "Part lock updated")
  end

  function C.lockTuning(name, locked, normalizedValue)
    initialize()
    local profile = vehicleDNALocks.normalize(runtime.settings.lockProfile)
    if name == "*" then profile.tuning.all = locked ~= false
    elseif type(name) == "string" and name ~= "" and #name <= 256 then
      profile.tuning.variables[name] = locked ~= false and true or nil
      local normalized = tonumber(normalizedValue)
      if locked ~= false and util.isFinite(normalized) then profile.tuning.normalized[name] = util.clamp(normalized, 0, 1)
      else profile.tuning.normalized[name] = nil end
    else setResult(false, "lock_tuning_invalid", "Tuning lock name is invalid"); publishState(); return false end
    return persistLockProfile(profile, "lock_tuning_updated", "Tuning lock updated")
  end

  function C.lockPaint(layer, field, locked)
    initialize()
    local profile = vehicleDNALocks.normalize(runtime.settings.lockProfile)
    if layer == "*" then profile.paints.all = locked ~= false
    else
      layer = math.floor(tonumber(layer) or -1)
      if layer < 1 or layer > vehicleDNALocks.MAX_PAINT_LAYERS then
        setResult(false, "lock_paint_invalid", "Paint layer is invalid"); publishState(); return false
      end
      if field == "*" then profile.paints.layers[layer] = locked ~= false and true or nil
      elseif type(field) == "string" then
        local allowedFields = {
          baseColor = true, metallic = true, roughness = true,
          clearcoat = true, clearcoatRoughness = true,
        }
        if not allowedFields[field] then
          setResult(false, "lock_paint_invalid", "Paint field is invalid"); publishState(); return false
        end
        profile.paints.fields[layer] = profile.paints.fields[layer] or {}
        profile.paints.fields[layer][field] = locked ~= false and true or nil
      else setResult(false, "lock_paint_invalid", "Paint field is invalid"); publishState(); return false end
    end
    return persistLockProfile(profile, "lock_paint_updated", "Paint lock updated")
  end

  function C.applyLockPreset(name)
    initialize()
    local profile, reason = vehicleDNALocks.applyPreset(runtime.settings.lockProfile, name)
    if not profile then setResult(false, reason, "Lock preset is invalid"); publishState(); return false end
    return persistLockProfile(profile, "lock_preset_applied", "Lock preset applied: " .. tostring(name))
  end

  function C.getVehicleDNALocks(id)
    initialize()
    local profile = runtime.settings.lockProfile
    if id ~= nil and id ~= "" then
      local entry = vehicleDNAStorage.find(runtime.dna.library, id)
      if not entry then setResult(false, "dna_not_found", "Vehicle DNA entry was not found"); publishState(); return false end
      profile = entry.lockProfile or vehicleDNALocks.empty()
    end
    local result = {id = id, profile = vehicleDNALocks.normalize(profile), summary = vehicleDNALocks.summary(profile)}
    local scan = currentLockScan()
    if scan then
      result.resolution = vehicleDNALocks.resolve(profile, scan)
      result.slots = {}
      for _, slot in ipairs(scan.slots or {}) do
        result.slots[#result.slots + 1] = {
          path = slot.path, slotId = slot.id, partName = slot.currentPart,
          displayName = slot.description or slot.id,
          category = vehicleDNALocks.classifySlot(slot), locked = vehicleDNALocks.isSlotLocked(profile, slot),
        }
      end
    end
    adapter.emit("SoturineChaosRandomizerLocks", result)
    return result
  end

  return C
end

return M
