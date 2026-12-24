-- Lua case runner. Every suite in SUITES returns {case_name = function}.
-- One SCR_CASE line is printed per case (suite, name, status, milliseconds,
-- assertions), so callers can report results case by case.
--   SCR_TEST_SUITES  comma-separated suite names (default: all)
--   SCR_TEST_FILTER  plain substring of the case name
local root = rawget(_G, "SCR_TEST_ROOT") or os.getenv("SCR_TEST_VFS_ROOT") or "."
package.path = root .. "/?.lua;" .. root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

local SUITES = {"content", "mutation", "operations", "pipeline", "garage", "race", "ai", "host", "platform"}

local function setting(name)
  local value = rawget(_G, name) or os.getenv(name)
  return value ~= "" and value or nil
end

-- BeamNG's console also defines engine helpers such as vec3. A case has to mock
-- the ones it needs, or it would pass there and fail on plain Lua 5.1 (CI).
local STANDARD = {}
for name in ([[_G _VERSION assert bit collectgarbage coroutine debug dofile error gcinfo getfenv
  getmetatable io ipairs jit load loadfile loadstring math module newproxy next os package pairs pcall
  print rawequal rawget rawset require select setfenv setmetatable string table tonumber tostring type
  unpack xpcall SCR_TEST_ROOT SCR_TEST_SUITES SCR_TEST_FILTER]]):gmatch("%S+") do STANDARD[name] = true end
local engineHelpers = {}
for name in pairs(_G) do if not STANDARD[name] then engineHelpers[#engineHelpers + 1] = name end end
for _, name in ipairs(engineHelpers) do rawset(_G, name, nil) end

local support = require("tests/lua/support")
local filter, requested = setting("SCR_TEST_FILTER"), setting("SCR_TEST_SUITES")
local selected = {}
for name in (requested or table.concat(SUITES, ",")):gmatch("[^,%s]+") do selected[#selected + 1] = name end

-- Cases mock host globals. A case that fails, or forgets to clean up, must not
-- change the result of the next one.
local function globalsSnapshot()
  local result = {}
  for key, value in pairs(_G) do result[key] = value end
  return result
end

local function restoreGlobals(before)
  local leaked = {}
  for key, value in pairs(_G) do
    if before[key] ~= value then leaked[#leaked + 1] = tostring(key) end
  end
  for key in pairs(before) do
    if rawget(_G, key) == nil then leaked[#leaked + 1] = tostring(key) end
  end
  for _, key in ipairs(leaked) do rawset(_G, key, before[key]) end
  table.sort(leaked)
  return leaked
end

local failures, seen, executed = {}, {}, 0
for _, suite in ipairs(selected) do
  local cases = require("tests/lua/cases/" .. suite)
  local names = {}
  for name in pairs(cases) do
    if seen[name] then error("duplicate Lua case " .. name .. " in " .. suite .. " and " .. seen[name]) end
    seen[name] = suite
    if not filter or name:find(filter, 1, true) then names[#names + 1] = name end
  end
  table.sort(names)
  for _, name in ipairs(names) do
    local globals, assertions, started = globalsSnapshot(), support.assertionCount(), os.clock()
    local ok, message = pcall(cases[name])
    local elapsed = (os.clock() - started) * 1000
    local leaked = restoreGlobals(globals)
    if ok and #leaked > 0 then ok, message = false, "leaked globals: " .. table.concat(leaked, ", ") end
    executed = executed + 1
    print(string.format("SCR_CASE %s %s %s %.2f %d", ok and "PASS" or "FAIL", suite, name,
      elapsed, support.assertionCount() - assertions))
    if not ok then
      failures[#failures + 1] = suite .. "/" .. name .. ": " .. tostring(message)
      print("SCR_CASE_ERROR " .. suite .. " " .. name .. " " .. tostring(message):gsub("[\r\n]+", " | "))
    end
  end
end

print(string.format("SCR_TEST_METRICS cases=%d assertions=%d failures=%d",
  executed, support.assertionCount(), #failures))
if #failures > 0 then error("SCR_TESTS_FAILED " .. tostring(#failures) .. "\n" .. table.concat(failures, "\n")) end
print("SCR_TESTS_" .. "OK " .. tostring(executed))
