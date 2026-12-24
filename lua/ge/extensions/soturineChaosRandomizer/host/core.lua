-- Shared by every host module: typed errors, guarded calls into the game, JSON, hashing and log.

local util = require("ge/extensions/soturineChaosRandomizer/util")

local M = {}

local LOG_TAG = "SoturineChaosRandomizer"
local jbeamIO
local okJbeam, loadedJbeam = pcall(require, "jbeam/io")
if okJbeam then jbeamIO = loadedJbeam end

local function errorValue(code, message, context)
  return {
    code = code,
    message = message,
    context = context or {},
  }
end

local function safeCall(name, callback)
  local ok, value, extra = pcall(callback)
  if not ok then
    return false, errorValue("api_failure", "BeamNG API call failed: " .. name, {detail = tostring(value)})
  end
  return true, value, extra
end

local function callContract(name, failureCode, contract, callback)
  local ok, value, extra = pcall(callback)
  if not ok then
    return false, errorValue(failureCode, "BeamNG API call failed: " .. name, {
      detail = tostring(value),
      thrown = true,
      contract = contract,
    })
  end
  if value == false then
    return false, errorValue(failureCode, "BeamNG rejected the write: " .. name, {
      result = false,
      contract = contract,
    })
  end
  if contract == "object_required" and value == nil then
    return false, errorValue(failureCode, "BeamNG did not return the required vehicle object: " .. name, {
      result = "nil",
      contract = contract,
    })
  end
  return true, {
    value = value,
    extra = extra,
    confirmationRequired = contract == "nil_then_event",
    contract = contract,
  }
end

local function encodeJSON(value, pretty)
  local encoder = pretty and jsonEncodePretty or jsonEncode
  if type(encoder) ~= "function" then return false, errorValue("dna_export_unavailable", "JSON encoding is unavailable") end
  local ok, encoded = safeCall("Vehicle DNA JSON encode", function() return encoder(util.deepCopy(value)) end)
  if not ok then return false, encoded end
  if type(encoded) ~= "string" then return false, errorValue("dna_export_failed", "Vehicle DNA JSON encoding failed") end
  return true, encoded
end

local function decodeJSON(value)
  if type(jsonDecode) ~= "function" or type(value) ~= "string" then
    return false, errorValue("dna_import_unavailable", "JSON decoding is unavailable")
  end
  local ok, decoded = safeCall("Vehicle DNA JSON decode", function() return jsonDecode(value) end)
  if not ok then return false, decoded end
  if type(decoded) ~= "table" then return false, errorValue("dna_import_invalid", "Decoded JSON is not an object") end
  return true, decoded
end

local function sha256(value)
  if type(hashStringSHA256) ~= "function" or type(value) ~= "string" then
    return false, errorValue("checksum_unavailable", "SHA-256 is unavailable")
  end
  local ok, digest = safeCall("hashStringSHA256", function() return hashStringSHA256(value) end)
  if not ok then return false, digest end
  digest = tostring(digest or ""):lower()
  if not digest:match("^[0-9a-f]+$") or #digest ~= 64 then
    return false, errorValue("checksum_invalid", "BeamNG returned an invalid SHA-256 digest")
  end
  return true, digest
end

local function logRecord(level, event, details)
  if type(log) ~= "function" then return end
  local detailText = ""
  if type(details) == "table" and next(details) ~= nil then
    if type(jsonEncode) == "function" then
      local ok, encoded = pcall(jsonEncode, details)
      detailText = ok and (" " .. tostring(encoded)) or ""
    else
      detailText = " " .. tostring(details)
    end
  end
  log(level or "D", LOG_TAG, tostring(event or "event") .. detailText)
end

M.errorValue = errorValue
M.encodeJSON = encodeJSON
M.decodeJSON = decodeJSON
M.sha256 = sha256
M.logRecord = logRecord
M.jbeamIO = jbeamIO
M.safeCall = safeCall
M.callContract = callContract

return M
