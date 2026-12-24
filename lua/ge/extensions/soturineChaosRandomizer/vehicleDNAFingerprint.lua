local util = require("ge/extensions/soturineChaosRandomizer/util")

local M = {}

local DEFAULT_LIMITS = {
  maxDepth = 32,
  maxElements = 10000,
  maxStringLength = 4096,
  maxPathLength = 512,
}

local ESCAPES = {['"'] = '\\"', ['\\'] = '\\\\', ['\b'] = '\\b', ['\f'] = '\\f', ['\n'] = '\\n', ['\r'] = '\\r', ['\t'] = '\\t'}

local function escapeString(value)
  if not value:find('[%z\1-\31\\"]') then return '"' .. value .. '"' end
  return '"' .. value:gsub('[%z\1-\31\\"]', function(character)
    return ESCAPES[character] or string.format("\\u%04x", string.byte(character))
  end) .. '"'
end

local function arrayLength(value)
  local maximum = 0
  local count = 0
  for key in pairs(value) do
    if type(key) ~= "number" or key < 1 or key ~= math.floor(key) then return nil end
    maximum = math.max(maximum, key)
    count = count + 1
  end
  if maximum ~= count then return nil end
  return maximum
end

-- Only the length of the path is carried down; the readable path of an error is
-- put together on the way back up, so a valid value never pays for it.
-- memo keeps the text of each value it is asked for, by identity: a vehicle
-- is then written once and its parts are signed from the same text. Only for one
-- pass over data that nobody changes meanwhile.
local function canonicalize(value, options, memo)
  options = util.shallowMerge(DEFAULT_LIMITS, options or {})
  local maxDepth, maxElements = options.maxDepth, options.maxElements
  local maxStringLength, maxPathLength = options.maxStringLength, options.maxPathLength
  local seen = {}
  local elements = 0
  local quoted = {} -- the same few words fill most of a vehicle
  local function quote(text)
    local result = quoted[text]
    if not result then result = escapeString(text); quoted[text] = result end
    return result
  end

  -- Failure: nil, error code, path below the current value (nil when the code has no path).
  local function encode(current, depth, pathLength)
    if depth > maxDepth then return nil, "canonical_depth_limit", "" end
    local kind = type(current)
    if kind == "nil" then return "null" end
    if kind == "boolean" then return current and "true" or "false" end
    if kind == "number" then
      if not util.isFinite(current) then return nil, "canonical_non_finite_number", "" end
      if current == 0 then return "0" end
      -- BeamNG keeps ten digits in a JSON file. Signing more than that would make a
      -- saved vehicle look altered the next time the game starts.
      local stored = string.format("%.10g", current)
      if current == math.floor(current) then return string.format("%.0f", tonumber(stored)) end
      return stored
    end
    if kind == "string" then
      if #current > maxStringLength then return nil, "canonical_string_limit", "" end
      return quote(current)
    end
    if kind ~= "table" then return nil, "canonical_unsupported_type:" .. kind, "" end
    local known = memo and memo[current]
    if known then
      elements = elements + known.elements
      if elements > maxElements then return nil, "canonical_element_limit" end
      return known.text
    end
    if seen[current] then return nil, "canonical_cycle", "" end
    seen[current] = true
    elements = elements + 1
    if elements > maxElements then seen[current] = nil; return nil, "canonical_element_limit" end

    local length = arrayLength(current)
    local output = {}
    if length ~= nil then
      for index = 1, length do
        local encoded, err, path = encode(current[index], depth + 1, pathLength + 2 + #tostring(index))
        if not encoded then
          seen[current] = nil
          return nil, err, path and "[" .. index .. "]" .. path
        end
        output[index] = encoded
      end
      seen[current] = nil
      return "[" .. table.concat(output, ",") .. "]"
    end

    for position, key in ipairs(util.sortedKeys(current)) do
      if type(key) ~= "string" then seen[current] = nil; return nil, "canonical_object_key_type", "" end
      local childLength = pathLength + 1 + #key
      if childLength > maxPathLength then seen[current] = nil; return nil, "canonical_path_limit" end
      local encoded, err, path = encode(current[key], depth + 1, childLength)
      if not encoded then
        seen[current] = nil
        return nil, err, path and "." .. key .. path
      end
      output[position] = quote(key) .. ":" .. encoded
    end
    seen[current] = nil
    return "{" .. table.concat(output, ",") .. "}"
  end

  local canonical, err, path = encode(value, 0, 1)
  if not canonical then return nil, path and err .. ":$" .. path or err, {elements = elements} end
  if memo and type(value) == "table" then memo[value] = {text = canonical, elements = elements} end
  return canonical, nil, {elements = elements}
end

local function digest(text)
  local first = 5381
  local second = 52711
  local modulus = 2147483647
  for index = 1, #text do
    local byte = string.byte(text, index)
    first = (first * 33 + byte) % modulus
    second = (second * 131 + byte + index) % modulus
  end
  return string.format("scrfp1-%08X%08X", first, second)
end

local function fingerprint(value, options, memo)
  local canonical, err, metrics = canonicalize(value, options, memo)
  if not canonical then return nil, err end
  return digest(canonical), canonical, metrics
end

M.defaults = DEFAULT_LIMITS
M.canonicalize = canonicalize
M.fingerprint = fingerprint
M.digest = digest

return M
