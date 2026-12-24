-- Progress of one vehicle along a planned polyline. Progress only moves
-- forward and only inside a window ahead of the last known point, so a route
-- that crosses itself or ends where it began is not mistaken for finished.
local M = {}

local MAX_LATERAL = 40
local BASE_WINDOW = 40

local function distance(a, b)
  local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
  return math.sqrt(dx * dx + dy * dy + dz * dz)
end

-- closed: the last point connects back to the first (a circuit).
local function create(points, closed)
  local track = {points = {}, offsets = {}, length = 0, distance = 0, laps = 0, closed = closed == true}
  for _, point in ipairs(type(points) == "table" and points or {}) do track.points[#track.points + 1] = point end
  if track.closed and #track.points > 1 and distance(track.points[1], track.points[#track.points]) > 0.01 then
    track.points[#track.points + 1] = track.points[1]
  end
  for index, point in ipairs(track.points) do
    if index > 1 then track.length = track.length + distance(track.points[index - 1], point) end
    track.offsets[index] = track.length
  end
  track.closed = track.closed and track.length > 0
  return track
end

-- Nearest point on the segments between two path offsets.
local function project(track, position, from, to)
  local bestOffset, bestLateral
  for index = 1, #track.points - 1 do
    local startOffset, endOffset = track.offsets[index], track.offsets[index + 1]
    if startOffset > to then break end
    if endOffset >= from and endOffset > startOffset then
      local a, b, length = track.points[index], track.points[index + 1], endOffset - startOffset
      local along = ((position.x - a.x) * (b.x - a.x) + (position.y - a.y) * (b.y - a.y)
        + (position.z - a.z) * (b.z - a.z)) / length
      local offset = math.min(to, endOffset, math.max(from, startOffset, startOffset + along))
      local t = (offset - startOffset) / length
      local lateral = distance(position, {
        x = a.x + (b.x - a.x) * t, y = a.y + (b.y - a.y) * t, z = a.z + (b.z - a.z) * t,
      })
      -- Prefer the earlier point when two are equally close.
      if not bestLateral or lateral < bestLateral - 0.5 then bestOffset, bestLateral = offset, lateral end
    end
  end
  return bestOffset, bestLateral
end

-- Returns true when the vehicle advanced.
local function advance(track, position)
  local moved = track.lastPosition and distance(track.lastPosition, position) or 0
  track.lastPosition = {x = position.x, y = position.y, z = position.z}
  if track.length <= 0 then return false end
  local window = BASE_WINDOW + moved * 2
  if track.closed then window = math.min(window, track.length * 0.5) end
  local limit = track.distance + window
  local offset, lateral = project(track, position, track.distance, math.min(limit, track.length))
  if track.closed and limit > track.length then
    local wrapped, wrappedLateral = project(track, position, 0, limit - track.length)
    if wrapped and (not lateral or wrappedLateral < lateral - 0.5) then
      offset, lateral = wrapped + track.length, wrappedLateral
    end
  end
  if not offset or lateral > MAX_LATERAL or offset <= track.distance then return false end
  if offset >= track.length and track.closed then
    track.laps, offset = track.laps + 1, offset - track.length
  end
  track.distance = offset
  return true
end

local function fraction(track)
  return track.length > 0 and math.max(0, math.min(1, track.distance / track.length)) or 0
end

-- Index of the first point still ahead of the vehicle.
local function nextIndex(track)
  for index, offset in ipairs(track.offsets) do
    if offset > track.distance + 0.01 then return index end
  end
  return #track.points
end

M.create = create
M.advance = advance
M.fraction = fraction
M.nextIndex = nextIndex
M.pointDistance = distance

return M
