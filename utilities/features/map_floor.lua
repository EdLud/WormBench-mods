-- The floor of a map's rectangle zone where worms can stand: spawn zones (map_spawns.lua), respawn zones
-- (respawn.lua) and checkpoints' respawns (map_checkpoints.lua) put worms there.
--
--   local floor = require("features/map_floor")
--   local spots = floor.spots(z, worm, wa.world.water(), wa.map.objects("px.king"))
--   local taken = floor.pick(z, spots, n)              -- up to n spots side by side
--   local spot = floor.free(z, spots, others)          -- the first spot clear of `others` ({ x, y } each)
--
-- `z` is { x1, y1, x2, y2 }; a spot is { x, y }, a worm's middle.

local M = {}

local STEP = 2 -- pixels between the columns scanned for floor
local HALF = 5 -- half a worm's width: the worm's collision shape is 9 by 16
M.APART = 20 -- pixels between two worms' middles: a worm's width and a 10 pixel gap
local CLIMB = 32 -- how far above the land a worm may stand before the column is too low for one
local TALL = 16 -- a worm's height: a floor this far below the zone's bottom edge still has its worms in the zone
-- A King (px.king, lib/king.lua) stands with its feet on its place, 41 pixels wide and 67 high: no worm
-- starts within 10 pixels of it.
local KING_HALF, KING_H, KING_GAP = 21, 67, 10

-- The lowest row above the land starting at row `top` where `probe` fits, in column x, or nil when a
-- worm has no room there.
local function stand(probe, x, top)
  for y = top - 1, top - CLIMB, -1 do
    if probe:fits(x, y, "terrain") then return y end
  end
end

local function near_king(x, y, kings)
  for _, k in ipairs(kings) do
    if math.abs(x - k.x) < KING_HALF + HALF + KING_GAP and y > k.y - KING_H - 16 - KING_GAP
      and y < k.y + 16 + KING_GAP then
      return true
    end
  end
  return false
end

-- Every spot in the zone a worm can stand on: a floor with the worm's body at least partly inside the
-- zone (an author draws its bottom edge on the floor line, or just above it), above the water, clear of
-- the Kings. `probe` is a worm, whose shape tests the room.
function M.spots(z, probe, water, kings)
  local out = {}
  local y1 = math.floor(z.y1)
  for x = math.ceil(z.x1) + HALF, math.floor(z.x2) - HALF, STEP do
    local runs = wa.land.column(x, y1, math.floor(z.y2) + TALL)
    for i = 1, #runs, 2 do
      local top = runs[i]
      if top > y1 and top < water then
        local y = stand(probe, x, top)
        if y and not near_king(x, y, kings) then out[#out + 1] = { x = x, y = y } end
      end
    end
  end
  -- From the zone's middle outward.
  local cx, cy = (z.x1 + z.x2) // 2, (z.y1 + z.y2) // 2
  table.sort(out, function(a, b)
    local da, db = math.abs(a.x - cx), math.abs(b.x - cx)
    if da ~= db then return da < db end
    da, db = math.abs(a.y - cy), math.abs(b.y - cy)
    if da ~= db then return da < db end
    if a.x ~= b.x then return a.x < b.x end
    return a.y < b.y
  end)
  return out
end

local function clear(s, taken)
  for _, t in ipairs(taken) do
    if math.abs(s.x - t.x) < M.APART and math.abs(s.y - t.y) < M.APART then return false end
  end
  return true
end

-- Up to n spots side by side, from the middle outward, each at least APART from those taken.
function M.pick(z, spots, n)
  local taken = {}
  for _, s in ipairs(spots) do
    if #taken == n then break end
    if clear(s, taken) then taken[#taken + 1] = s end
  end
  return taken
end

-- The spot nearest the middle at least APART from every one of `others`, else the middle one; nil
-- when the zone has no floor.
function M.free(z, spots, others)
  for _, s in ipairs(spots) do
    if clear(s, others) then return s end
  end
  return spots[1]
end

return M
