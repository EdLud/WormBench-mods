-- Spawn zones (features/map_spawns.lua) against a mock match: flat ground, worms 9 by 16 about their middle.
-- From the mods root: lua tests/utilities/test_map_spawns.lua
local here = arg[0]:match("^(.*[/\\])") or ""
local root = here .. "../../utilities/"
package.path = root .. "?.lua;" .. package.path
package.preload["wf-lib/map_shapes"] = function() return dofile(here .. "../../sdk/map_shapes.lua") end
package.preload["wf-lib/map_clear"] = function() return dofile(here .. "../../sdk/map_clear.lua") end

local failed = 0
local function check(name, ok, detail)
  if ok then return end
  failed = failed + 1
  print("  FAIL " .. name .. (detail ~= nil and ("   [" .. tostring(detail) .. "]") or ""))
end

local GROUND, WATER = 500, 900
local land, worms, objects, hooks, logs

local function solid(x, y)
  local v = land[x .. "," .. y]
  if v ~= nil then return v end
  return y >= GROUND
end

-- A shelf: land filled in from (x0, y0), w by h.
local function shelf(x0, y0, w, h)
  for x = x0, x0 + w - 1 do
    for y = y0, y0 + h - 1 do land[x .. "," .. y] = true end
  end
end

local function worm(id, alliance, x)
  local w = { id = id, alliance = alliance, hp = 100, x = x or 50, y = GROUND - 8, facing = 1 }
  function w:fits(px, py, mode)
    assert(mode == "terrain")
    for cx = px - 4, px + 4 do
      for cy = py - 8, py + 7 do
        if solid(cx, cy) then return false end
      end
    end
    return true
  end
  function w:warp(s)
    self.x, self.y, self.facing = s.x, s.y, s.facing
    return true
  end
  worms[#worms + 1] = w
  return w
end

local function zone(team, x1, y1, x2, y2, facing)
  objects[#objects + 1] = {
    type = "core.spawn_zone", name = team .. #objects, x = (x1 + x2) // 2, y = (y1 + y2) // 2,
    params = { size = { x1 = x1, y1 = y1, x2 = x2, y2 = y2 }, team = team, facing = facing or "right" },
  }
end

local kings, clear_zones, mines = {}, {}, {}

wa = {
  log = function(s) logs[#logs + 1] = s end,
  map = { objects = function(kind)
    if kind == "core.spawn_zone" then return objects end
    if kind == "px.king" then return kings end
    if kind == "core.object_clearer" then return clear_zones end
    return {}
  end },
  mines = { all = function() return mines end },
  oil = { all = function() return {} end },
  worms = { all = function() return worms end },
  world = { water = function() return WATER end },
  land = { column = function(x, y0, y1)
    local out, inside = {}, false
    for y = y0, y1 do
      local s = solid(x, y)
      if s and not inside then out[#out + 1] = y end
      if not s and inside then out[#out + 1] = y - 1 end
      inside = s
    end
    if inside then out[#out + 1] = y1 end
    return out
  end },
  on = {
    turn_start = function(fn) hooks[#hooks + 1] = fn end,
    frame = function(fn) hooks[#hooks + 1] = fn end,
  },
}

local feature = assert(loadfile(root .. "features/map_spawns.lua"))()

local function reset()
  land, worms, objects, hooks, logs, kings, clear_zones, mines = {}, {}, {}, {}, {}, {}, {}, {}
end

local function run()
  feature.install()
  for _, fn in ipairs(hooks) do fn() end
  for _, fn in ipairs(hooks) do fn() end -- the second frame moves nothing
end

local function xs(list)
  local out = {}
  for _, w in ipairs(list) do out[#out + 1] = w.x end
  table.sort(out)
  return table.concat(out, " ")
end

-- Side by side on the floor, the first in the middle, 20 pixels apart, facing the zone's way.
reset()
zone("Red", 100, 400, 400, 520, "left")
local a, b, c = worm(1, 0), worm(2, 0), worm(3, 0)
run()
check("middle first", a.x == 249 and a.y == GROUND - 8, a.x .. "," .. a.y)
check("side by side", xs({ a, b, c }) == "229 249 269", xs({ a, b, c }))
check("facing", a.facing == -1 and c.facing == -1)

-- A zone drawn down to the floor line, or a little above it, still finds the floor.
for _, gap in ipairs({ 1, 2, 15 }) do
  reset()
  zone("Red", 100, 400, 186, GROUND - gap, "right")
  local d = worm(1, 0, 700)
  run()
  check("floor " .. gap .. " below the zone", d.x >= 100 and d.x <= 186 and d.y == GROUND - 8, d.x .. "," .. d.y)
end
reset()
zone("Red", 100, 400, 186, GROUND - 17)
local far = worm(1, 0, 700)
run()
check("floor a worm's height below the zone", far.x == 700, far.x)

-- A colour's worms share its zones out evenly; another colour uses the All zone; one with neither stays.
reset()
zone("Red", 100, 400, 300, 520)
zone("Red", 600, 400, 800, 520)
zone("All", 1000, 400, 1200, 520)
local red = {}
for i = 1, 5 do red[i] = worm(i, 0) end
local blue1, blue2 = worm(6, 1), worm(7, 1)
run()
local left, right = {}, {}
for _, w in ipairs(red) do
  if w.x < 400 then left[#left + 1] = w elseif w.x >= 600 and w.x <= 800 then right[#right + 1] = w end
end
check("evenly", #left == 3 and #right == 2, #left .. "/" .. #right)
check("all zone", blue1.x >= 1000 and blue1.x <= 1200 and blue2.x >= 1000 and blue2.x <= 1200, xs({ blue1, blue2 }))
reset()
zone("Red", 100, 400, 300, 520)
local green = worm(1, 2, 700)
run()
check("no zone for green", green.x == 700)

-- The All zones spread each colour over them too.
reset()
zone("All", 100, 400, 300, 520)
zone("All", 600, 400, 800, 520)
local r1, r2, b1, b2 = worm(1, 0), worm(2, 0), worm(3, 1), worm(4, 1)
run()
check("red spread", (r1.x < 400) ~= (r2.x < 400))
check("blue spread", (b1.x < 400) ~= (b2.x < 400))

-- A narrow zone stacks the worms that don't fit side by side.
reset()
zone("Blue", 100, 400, 150, 520)
local s = {}
for i = 1, 5 do s[i] = worm(i, 1) end
run()
check("three side by side", xs({ s[1], s[2], s[3] }) == "105 125 145", xs(s))
check("stacked", s[4].x == s[1].x and s[5].x == s[2].x and s[4].y == s[1].y, xs(s))

-- No worm starts where a King stands.
reset()
zone("Red", 200, 400, 300, 520)
kings[1] = { x = 250, y = GROUND - 1, params = {} }
local k = worm(1, 0)
run()
check("clear of the King", math.abs(k.x - 250) >= 36, k.x)

-- An object clearer over the zone takes its mines before any worm moves in (features/clearers.lua).
reset()
zone("Red", 100, 400, 400, 520)
clear_zones[1] = { type = "core.object_clearer", name = "", x = 250, y = 460, params = { shape = "rectangle",
  size = { x1 = 100, y1 = 400, x2 = 400, y2 = 520 }, mines = true, drums = true } }
local mover = worm(1, 0, 700)
local worm_at_clear
mines[1] = { x = 249, y = GROUND - 4, remove = function()
  worm_at_clear = mover.x
  table.remove(mines, 1)
  return true
end }
run()
check("mine cleared before the worms are placed", worm_at_clear == 700 and #mines == 0, worm_at_clear)
check("then the worm placed", mover.x == 249, mover.x)

-- A shelf in the zone is a floor too; under the water isn't.
reset()
shelf(240, 450, 20, 50)
zone("Red", 200, 400, 300, 520)
local top = worm(1, 0)
run()
check("on the shelf", top.y == 450 - 8 and top.x >= 245 and top.x <= 255, top.x .. "," .. top.y)
reset()
WATER = 480
zone("Red", 100, 400, 400, 520)
local wet = worm(1, 0, 700)
run()
check("not under water", wet.x == 700 and #logs == 1, logs[1])
WATER = 900

-- A zone in the air with no floor leaves its worms.
reset()
zone("Red", 100, 100, 400, 200)
local air = worm(1, 0, 700)
run()
check("no floor", air.x == 700 and logs[1] and logs[1]:find("no floor"), logs[1])

if failed > 0 then
  print(failed .. " failed")
  os.exit(1)
end
print("map spawns: ok")
