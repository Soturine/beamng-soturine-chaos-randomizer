local M = {}

local function clamp(value, minimum, maximum)
  value = tonumber(value) or minimum
  if value < minimum then return minimum end
  if value > maximum then return maximum end
  return value
end

local function isFinite(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function deepCopy(value, seen)
  if type(value) ~= "table" then return value end
  seen = seen or {}
  if seen[value] then return seen[value] end

  local copy = {}
  seen[value] = copy
  for key, child in pairs(value) do
    copy[deepCopy(key, seen)] = deepCopy(child, seen)
  end
  return copy
end

-- Deep copy with one field replaced; the old value of that field is not copied.
local function copyWith(source, field, value)
  local result = {}
  for key, child in pairs(source) do
    if key ~= field then result[key] = deepCopy(child) end
  end
  result[field] = value
  return result
end

local function copyArray(source)
  local result = {}
  if type(source) ~= "table" then return result end
  for index = 1, #source do
    result[index] = source[index]
  end
  return result
end

local function sortedKeys(source)
  local keys = {}
  if type(source) ~= "table" then return keys end
  local onlyText = true
  for key in pairs(source) do
    keys[#keys + 1] = key
    onlyText = onlyText and type(key) == "string"
  end
  -- Same order either way; without the function it takes a fraction of the time.
  if onlyText then table.sort(keys)
  else table.sort(keys, function(a, b) return tostring(a) < tostring(b) end) end
  return keys
end

local function stableValue(value, depth)
  depth = depth or 0
  if type(value) ~= "table" then return tostring(value) end
  if depth > 10 then return "<depth>" end
  local out = {"{"}
  for _, key in ipairs(sortedKeys(value)) do
    out[#out + 1] = tostring(key)
    out[#out + 1] = "="
    out[#out + 1] = stableValue(value[key], depth + 1)
    out[#out + 1] = ";"
  end
  out[#out + 1] = "}"
  return table.concat(out)
end

local function arrayContains(source, value)
  if type(source) ~= "table" then return false end
  for index = 1, #source do
    if source[index] == value then return true end
  end
  return false
end

local function shallowMerge(base, patch)
  local result = deepCopy(base or {})
  if type(patch) == "table" then
    for key, value in pairs(patch) do
      result[key] = deepCopy(value)
    end
  end
  return result
end

local function roundToStep(value, step, origin)
  if not isFinite(value) then return value end
  if not isFinite(step) or step <= 0 then return value end
  origin = isFinite(origin) and origin or 0
  return origin + math.floor(((value - origin) / step) + 0.5) * step
end

local function normalizeText(value)
  if value == nil then return "" end
  return tostring(value):lower():gsub("^%s+", ""):gsub("%s+$", "")
end

local function deepEqual(left, right, epsilon, seen)
  if type(left) ~= type(right) then return false end
  if type(left) == "number" and epsilon then
    local difference = math.abs(left - right)
    return difference <= epsilon or difference <= epsilon * math.max(math.abs(left), math.abs(right))
  end
  if type(left) ~= "table" then return left == right end
  seen = seen or {}
  if seen[left] == right then return true end
  seen[left] = right
  for key, value in pairs(left) do
    if not deepEqual(value, right[key], epsilon, seen) then return false end
  end
  for key in pairs(right) do
    if left[key] == nil then return false end
  end
  return true
end

M.clamp = clamp
M.isFinite = isFinite
M.deepCopy = deepCopy
M.copyArray = copyArray
M.sortedKeys = sortedKeys
M.stableValue = stableValue
M.arrayContains = arrayContains
M.shallowMerge = shallowMerge
M.copyWith = copyWith
M.roundToStep = roundToStep
M.normalizeText = normalizeText
M.deepEqual = deepEqual
-- Largest relative difference left by the ten digits of a BeamNG JSON file.
M.FILE_PRECISION = 1e-9

-- Appends a value once: the same warning can come from every mutation pass.
function M.appendUnique(list, value)
  for _, item in ipairs(list) do if item == value then return false end end
  list[#list + 1] = value
  return true
end

return M
