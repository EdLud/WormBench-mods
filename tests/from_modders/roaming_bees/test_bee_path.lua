-- Plain Lua harness for lib/bee_path.lua: an angry bee's way through the land.
--   lua tests/from_modders/roaming_bees/test_bee_path.lua
local HERE = arg[0]:match("^(.*[/\\])") or ""
local PACK_ROOT = HERE .. "../../../from_modders/roaming_bees/"
local land_mock = dofile(HERE .. "land_mock.lua")

local frame = 0
local wa = {
  world = {
    frame = function() return frame end,
    water = function() return 1500 end,
    size = function() return { w = 2000, h = 1600 } end,
    cavern = function() return true end,
  },
  land = {},
}
local env = setmetatable({ wa = wa }, { __index = _G })
local path = assert(loadfile(PACK_ROOT .. "lib/bee_path.lua", "t", env))()

local function check(what, ok, detail)
  if not ok then error("FAIL: " .. what .. (detail and ("   [" .. tostring(detail) .. "]") or ""), 2) end
  print("  ok   " .. what)
end

-- New land, and time enough since the last for the cells to be looked at
-- afresh (the pathfinder keeps them 100 frames).
local function new_land(rects)
  land_mock.install(wa, land_mock.new(rects))
  frame = frame + 200
end

local function search(sx, sy, tx, ty)
  local job = path.start(sx, sy, tx, ty)
  local frames = 0
  repeat
    frame, frames = frame + 1, frames + 1
  until path.run(job, 100000) or frames > 1000
  return job, frames
end

-- Every leg of the way, from the start, flown by the bee's body.
local function flyable(sx, sy, p, radius)
  local x, y = sx, sy
  for i = 1, #p.x do
    if not path.clear_line(x, y, p.x[i], p.y[i], radius) then return false, i end
    x, y = p.x[i], p.y[i]
  end
  return true
end

-- The nearest any leg comes to the land, by the radius it still clears.
local function clearance(sx, sy, p)
  for r = 30, 0, -1 do
    if flyable(sx, sy, p, r) then return r end
  end
  return -1
end

print("bee path: around the land")
do
  -- A wall from the ceiling to 200 px above the floor, between bee and worm.
  new_land({
    { 0, 1400, 2000, 1600 }, -- floor
    { 900, 0, 960, 1200 }, -- wall
  })
  local job, frames = search(400, 1300, 1500, 1300)
  check("finds a way under the wall", job.path ~= nil, frames)
  local p = job.path
  local dx, dy = p.x[#p.x] - 1500, p.y[#p.y] - 1300
  check("that ends within reach of the worm", dx * dx + dy * dy <= 32 * 32)
  check("every leg of it flown clear of the land", flyable(400, 1300, p, path.FIT_PX))
  check("keeping its 10 px where the gap is wide", clearance(400, 1300, p) >= path.CLEAR_PX - 8,
    clearance(400, 1300, p))
  check("in a few frames' slices", frames <= 10, frames)
end

print("bee path: no way")
do
  -- The worm sealed in a box.
  new_land({
    { 1300, 1100, 1700, 1140 }, { 1300, 1460, 1700, 1500 },
    { 1300, 1100, 1340, 1500 }, { 1660, 1100, 1700, 1500 },
  })
  local job, frames = search(400, 1300, 1500, 1300)
  check("a worm sealed in finds no way, and the search ends", job.done and job.path == nil, frames)
  check("after at most 12000 cells", job.looked <= 12000, job.looked)

  local a = path.start(400, 1300, 1500, 1300)
  frame = frame + 1
  path.run(a, 300)
  local b = path.start(400, 1300, 1500, 1300)
  path.run(b, 300)
  check("two searches share 400 cells a frame", a.looked == 300 and b.looked == 100,
    a.looked .. " + " .. b.looked)
end

print("bee path: a narrow gap")
do
  -- A wall from top to bottom with a 26 px slot (tighter than the 36 the bee
  -- keeps clear in), its middle 1199.5: no cell's centre is near it.
  new_land({
    { 900, 0, 960, 1186 }, { 900, 1213, 960, 1600 },
  })
  local job = search(700, 1200, 1200, 1200)
  check("squeezes through a slot its body fits", job.path ~= nil)
  check("flown clear of the land", job.path and flyable(700, 1200, job.path, path.FIT_PX - 1))
end

print("all bee path checks passed")
