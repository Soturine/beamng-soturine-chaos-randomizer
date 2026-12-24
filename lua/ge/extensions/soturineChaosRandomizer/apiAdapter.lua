-- The only door to the game API. Tests and the coordinators receive this table;
-- the implementation is split by responsibility under host/.

local M = {}

local MODULES = {
  require("ge/extensions/soturineChaosRandomizer/host/core"),
  require("ge/extensions/soturineChaosRandomizer/host/session"),
  require("ge/extensions/soturineChaosRandomizer/host/registry"),
  require("ge/extensions/soturineChaosRandomizer/host/vehicleReader"),
  require("ge/extensions/soturineChaosRandomizer/host/vehicleWriter"),
  require("ge/extensions/soturineChaosRandomizer/host/persistence"),
}

for _, module in ipairs(MODULES) do
  for name, value in pairs(module) do M[name] = value end
end

return M
