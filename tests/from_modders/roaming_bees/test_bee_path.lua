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
local function new_land(rects, objects)
  land_mock.install(wa, land_mock.new(rects, objects))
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

-- Where the way from (sx, sy) crosses x.
local function crossing(sx, sy, p, x)
  local px, py = sx, sy
  for i = 1, #p.x do
    local nx, ny = p.x[i], p.y[i]
    if (px - x) * (nx - x) <= 0 and px ~= nx then return py + (ny - py) * (x - px) / (nx - px) end
    px, py = nx, ny
  end
end

local function search_kind(sx, sy, tx, ty, kind)
  local job = path.start(sx, sy, tx, ty, kind)
  local frames = 0
  repeat
    frame, frames = frame + 1, frames + 1
  until path.run(job, 100000) or frames > 1000
  return job, frames
end

print("bee path: a route by the widest gap")
do
  -- A wall from top to bottom with a 40 px gap level with bee and point and a
  -- 160 px one 320 px above them: 300 px further that way.
  new_land({
    { 900, 0, 960, 799 }, { 900, 960, 960, 1179 }, { 900, 1220, 960, 1600 },
  })
  local angry = search(700, 1200, 1200, 1200)
  local y = angry.path and crossing(700, 1200, angry.path, 930)
  check("an angry bee takes the narrow gap, the short way", y and y > 1179 and y < 1220, y)
  local route, frames = search_kind(700, 1200, 1200, 1200, path.ROUTE)
  y = route.path and crossing(700, 1200, route.path, 930)
  check("a route takes the wide one", y and y > 800 and y < 960, y)
  check("through its middle", y and math.abs(y - 880) <= 24, y)
  local p = route.path
  local dx, dy = p.x[#p.x] - 1200, p.y[#p.y] - 1200
  check("and ends within 24 px of its point", dx * dx + dy * dy <= 24 * 24)
  check("in a few frames' slices", frames <= 20, frames)

  -- The wide gap 1000 px away instead: the narrow one is taken after all.
  new_land({
    { 900, 0, 960, 159 }, { 900, 320, 960, 1179 }, { 900, 1220, 960, 1600 },
  })
  route = search_kind(700, 1200, 1200, 1200, path.ROUTE)
  y = route.path and crossing(700, 1200, route.path, 930)
  check("but not a wide gap far out of the way", y and y > 1179 and y < 1220, y)
end

print("bee path: a ride")
do
  -- The 26 px slot a bee squeezes through: no room for a worm under it.
  new_land({
    { 900, 0, 960, 1186 }, { 900, 1213, 960, 1600 },
  })
  local ride = search_kind(700, 1200, 1200, 1200, path.RIDE)
  check("a bee with a worm finds no way through a slot only it fits", ride.done and ride.path == nil)
  local route = search_kind(700, 1200, 1200, 1200, path.ROUTE)
  check("a bee alone squeezes through on its route", route.path ~= nil)

  -- A 60 px gap: room for both.
  new_land({
    { 900, 0, 960, 1169 }, { 900, 1230, 960, 1600 },
  })
  ride = search_kind(700, 1200, 1200, 1200, path.RIDE)
  check("a 60 px gap lets a bee and its worm through", ride.path ~= nil)
  check("their middle 18 px clear of the land all the way", ride.path and flyable(700, 1200, ride.path, path.CLEAR_PX - 1))

  -- A corridor 43 px tall: no room for 18 px all round their middle, but a
  -- bee over a worm (36 px) fits along it.
  new_land({ { 0, 0, 2000, 1178 }, { 0, 1222, 2000, 1600 } })
  ride = search_kind(300, 1200, 1500, 1200, path.RIDE)
  check("a corridor 43 px tall lets a bee and its worm through", ride.path ~= nil)
  local fits = ride.path ~= nil
  for i = 1, ride.path and #ride.path.x or 0 do
    local x, y = ride.path.x[i], ride.path.y[i]
    fits = fits and path.clear_at(x, y - 9, path.FIT_PX) and path.clear_at(x, y + 9, path.FIT_PX)
  end
  check("each point of it with room for both", fits)
end

print("bee path: a ride round an oil drum")
do
  -- An open sky with a drum (WA's circle of 9) on the straight way, level
  -- with the worm's middle 9 px below the ride's.
  new_land({}, { { x = 950, y = 1209, r = 9, kind = "oil" } })
  local ride = search_kind(700, 1200, 1200, 1200, path.RIDE)
  local clear = ride.path ~= nil
  local x, y = 700, 1200
  for i = 1, ride.path and #ride.path.x or 0 do
    local nx, ny = ride.path.x[i], ride.path.y[i]
    clear = clear and path.clear_line(x, y + 9, nx, ny + 9, path.FIT_PX, path.RIDE_WITH)
    x, y = nx, ny
  end
  check("a ride keeps its worm clear of an oil drum", clear)
  local route = search_kind(700, 1200, 1200, 1200, path.ROUTE)
  check("a bee alone flies its route as if it weren't there (WA bumps it round)",
    route.path and #route.path.x <= 2, route.path and #route.path.x)
end

print("all bee path checks passed")
