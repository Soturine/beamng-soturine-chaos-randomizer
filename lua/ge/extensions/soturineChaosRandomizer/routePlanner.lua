local util = require("ge/extensions/soturineChaosRandomizer/util")
local pathProgress = require("ge/extensions/soturineChaosRandomizer/pathProgress")

local M = {}
local point

local function create(maximum)
  return {points = {}, maximum = math.max(2, math.min(64, math.floor(tonumber(maximum) or 16))), revision = 0}
end

local function addPoint(state, value)
  local valuePoint = point(value)
  if not valuePoint then return false, "route_point_invalid" end
  if #state.points >= state.maximum then return false, "route_point_limit" end
  state.points[#state.points + 1] = valuePoint
  state.revision = (state.revision or 0) + 1
  return true
end

local function removeLast(state)
  if #state.points == 0 then return false, "route_points_missing" end
  table.remove(state.points)
  state.revision = (state.revision or 0) + 1
  return true
end

local function clear(state)
  state.points = {}
  state.revision = (state.revision or 0) + 1
  return true
end

local function reverse(state)
  local reversed = {}
  for index = #state.points, 1, -1 do reversed[#reversed + 1] = util.deepCopy(state.points[index]) end
  state.points = reversed
  state.revision = (state.revision or 0) + 1
  return true
end

point = function(value)
  if type(value) ~= "table" then return nil end
  local x, y, z = tonumber(value.x or value[1]), tonumber(value.y or value[2]), tonumber(value.z or value[3])
  if not util.isFinite(x) or not util.isFinite(y) or not util.isFinite(z) then return nil end
  return {x = x, y = y, z = z}
end

-- The road node nearest to a point. findClosestRoad returns the two ends of the
-- closest segment; the nearer end avoids sending a car past its waypoint.
local function nearestNode(adapter, value)
  local position = point(value)
  if not position then return nil, "destination_invalid" end
  local ok, first, second = adapter.findClosestRoad(position)
  if not ok or (first == nil and second == nil) then return nil, "navgraph_node_not_found" end
  if first == nil or second == nil then return first or second end
  local a, b = adapter.nodePosition(first), adapter.nodePosition(second)
  if a and b and pathProgress.pointDistance(position, b) < pathProgress.pointDistance(position, a) then
    return second
  end
  return first
end

-- Waypoints for ai.driveUsingPath{wpTargetList}. Vehicle Lua plans every leg
-- itself, starting from the car's real position; the GE plan only proves that
-- each leg exists and gives the polyline used to measure progress.
-- A loop repeats the first waypoint at the end, which is what makes the vehicle
-- AI count laps.
local function plan(adapter, origin, points, options)
  options = type(options) == "table" and options or {}
  if type(points) ~= "table" or #points == 0 then return nil, "route_points_missing" end
  local maximum = options.maximum or 512
  local waypoints, pointIndex = {}, {}
  for index, value in ipairs(points) do
    local node, reason = nearestNode(adapter, value)
    if not node then return nil, reason end
    if waypoints[#waypoints] ~= node then
      waypoints[#waypoints + 1], pointIndex[#pointIndex + 1] = node, index
    end
  end
  local loop = options.loop == true
  if loop and #waypoints > 1 and waypoints[1] == waypoints[#waypoints] then waypoints[#waypoints] = nil end
  if loop and #waypoints < 2 then return nil, "ai_route_loop_needs_two_points" end

  local start, startReason = nearestNode(adapter, origin)
  if not start then return nil, startReason end
  local nodeCount, positions = 0, {}
  local function leg(from, to, measured)
    local ok, nodes = adapter.getPath(from, to)
    if not ok or type(nodes) ~= "table" or #nodes == 0 or (#nodes == 1 and from ~= to) then
      return false, "navgraph_route_unreachable"
    end
    nodeCount = nodeCount + #nodes
    if nodeCount > maximum then return false, "navgraph_route_limit" end
    for index, node in ipairs(measured and nodes or {}) do
      if index > 1 or #positions == 0 then positions[#positions + 1] = adapter.nodePosition(node) end
    end
    return true
  end
  -- A circuit is measured lap by lap, so the approach to it is not part of it.
  local ok, reason = leg(start, waypoints[1], not loop)
  local reached = {math.max(1, #positions)}
  for index = 2, #waypoints do
    if ok then ok, reason = leg(waypoints[index - 1], waypoints[index], true) end
    reached[index] = #positions
  end
  if ok and loop then ok, reason = leg(waypoints[#waypoints], waypoints[1], true) end
  if not ok then return nil, reason end
  local targets = util.deepCopy(waypoints)
  if loop then targets[#targets + 1] = waypoints[1] end
  return {
    targets = targets, positions = positions, loop = loop,
    -- Per waypoint: index in positions where it is reached, and in points.
    reached = reached, pointIndex = pointIndex,
  }
end

-- The user points still to visit after a pause, a recovery or a stop. A
-- circuit keeps every point but starts at the next one.
local function remaining(points, planned, track)
  local first
  for waypoint, index in ipairs(planned.reached) do
    if (track.offsets[index] or 0) > track.distance + 0.01 then first = planned.pointIndex[waypoint]; break end
  end
  local result = {}
  if not first then
    if planned.loop then return util.deepCopy(points) end
    return {util.deepCopy(points[#points])}
  end
  for index = first, #points do result[#result + 1] = util.deepCopy(points[index]) end
  if planned.loop then
    for index = 1, first - 1 do result[#result + 1] = util.deepCopy(points[index]) end
  end
  return result
end

M.point = point
M.create = create
M.addPoint = addPoint
M.removeLast = removeLast
M.clear = clear
M.reverse = reverse
M.nearestNode = nearestNode
M.plan = plan
M.remaining = remaining

return M
