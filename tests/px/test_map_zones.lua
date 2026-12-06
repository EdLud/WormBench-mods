-- Map zones (lib/map_zones.lua) against a mocked WA: gravity and wind zones push what's in the air inside them.
--
--   lua mods/tests/px/test_map_zones.lua        (from the engine repo root)
local root = HIGHLANDER_ROOT or ((arg[0]:match("^(.*[/\\])") or "") .. "../../px/")
package.path = root .. "?.lua;" .. package.path
-- wf.sdk's shapes, as the bundle loader gives px.ports them.
package.preload["wf-lib/map_shapes"] = function() return dofile(root .. "../sdk/map_shapes.lua") end

local failed = 0
local function check(name, ok, detail)
  if ok then print("  ok   " .. name) return end
  failed = failed + 1
  print("  FAIL " .. name .. (detail ~= nil and ("   [" .. tostring(detail) .. "]") or ""))
end
local function near(a, b) return math.abs(a - b) < 1e-9 end

local G = 0.02
local loads, hooks, move, kinds = {}, { turn_start = {} }, nil, nil
local ground_y -- where the mocked land starts, nil for none
wa = {
  log = function() end,
  assets = { load = function(spec) loads[#loads + 1] = spec end },
  math = { cos = math.cos, sin = math.sin },
  on = {
    turn_start = function(f) table.insert(hooks.turn_start, f) end,
    body_move = function(f, opts) move, kinds = f, opts.kinds end,
  },
  world = {
    gravity = function() return G end,
    collides = function(c) return ground_y ~= nil and c.y + c.radius >= ground_y end,
  },
  depth = { OBJECTS = 5, BEHIND_TERRAIN = 2 },
}

local function area(x, y, w, h)
  return { x1 = x - w // 2, y1 = y - h // 2, x2 = x - w // 2 + w, y2 = y - h // 2 + h, w = w, h = h }
end
local gravity = { { params = { size = area(200, 200, 200, 200), gravity_pct = 30 } } }
local wind = { { params = { size = area(600, 200, 200, 100), direction = 270, strength_pct = 50 } } }

package.loaded["lib/airflow"] = nil
local airflow = require("lib/airflow")
local zones = require("lib/map_zones").install(gravity, wind, false)
check("two zones", #zones == 2)
check("the shapes', the mote's and the streak's art load", #loads == 3 and loads[1].sprites[1] == "wf-lib/px/sprites/map_shapes/field.png"
  and loads[2].sprites[1] == "sprites/map_zones/mote.png" and loads[3].sprites[1] == "sprites/helicopter/dash_line.png")
check("worms, missiles and mines only", table.concat(kinds, ",") == "worm,missile,mine")

local function worm(x, y, state) return { kind = "worm", x = x, y = y, vx = 1, vy = 0, state = state, gravity = 1 } end
local w = worm(200, 200, "falling")
move(w)
check("a falling worm in a 30% gravity zone loses 70% of gravity", near(w.vy, -G * 0.7) and w.vx == 1, w.vy)
local winged = worm(200, 200, "parachuting")
winged.gravity = 0
move(winged)
check("a worm with no gravity of its own (Wings) loses none", winged.vy == 0, winged.vy)
local heli = worm(200, 200, "jetpacking")
heli.gravity = 0.2
move(heli)
check("one with a fifth of it (the Helicopter) loses 70% of its fifth", near(heli.vy, -G * 0.7 * 0.2), heli.vy)
check("a vehicle that moves its worm itself keeps 30% there", near(require("lib/map_zones").gravity(200, 200), 0.3))
check("and all of it outside", require("lib/map_zones").gravity(900, 900) == 1)
local first = move -- installing another set registers its own hook
local heavy = require("lib/map_zones").install({ { params = { size = area(200, 200, 200, 200), gravity_pct = 200 } } }, {}, false)
local heavy_move = move
move = first
local hx, hy = require("lib/map_zones").accel(heavy[1], G)
check("a 200% gravity zone pulls down as hard again", hx == 0 and near(hy, G), hy)
local s = worm(200, 200, "standing")
move(s)
check("a standing worm stays put", s.vy == 0)
local o = worm(900, 900, "falling")
move(o)
check("outside every zone nothing changes", o.vy == 0 and o.vx == 1)

local pushed
local mine = { kind = "mine", x = 600, y = 200, vx = 0, vy = 0, impulse = function(_, dx, dy) pushed = { dx, dy } end }
move(mine)
check("a mine in the wind is pushed up through impulse", pushed and math.abs(pushed[1]) < 1e-9 and near(pushed[2], -G * 0.5),
  pushed and pushed[2])


-- A mine lying on land in a heavier zone would bounce in place for ever, and WA would wait on it.
local function mine_at(x, y)
  local m = { kind = "mine", x = x, y = y, vx = 0, vy = 0 }
  m.impulse = function(_, dx, dy) m.pushed = { dx, dy } end
  return m
end
local flying = mine_at(200, 200)
heavy_move(flying)
check("a mine in the air in a 200% zone is pulled down", flying.pushed and near(flying.pushed[2], G))
ground_y = 205
local lying = mine_at(200, 200)
heavy_move(lying)
check("a mine lying on land in a 200% zone is left alone", lying.pushed == nil)
local up = mine_at(600, 200)
move(up)
check("a mine lying on land in a wind weaker than gravity stays put", up.pushed == nil)
local lifted = mine_at(600, 200)
require("lib/map_zones").install({}, { { params = { size = area(600, 200, 200, 100), direction = 270, strength_pct = 150 } } }, false)
move(lifted)
check("a wind stronger than gravity lifts a lying mine", lifted.pushed and near(lifted.pushed[2], -G * 1.5))
ground_y = nil

check("no air column before the first turn", airflow.push(600, 240) == 0)
for _, f in ipairs(hooks.turn_start) do f() end
local fx, fy = airflow.push(600, 240)
check("the wind blows the Fans' air up through the zone", fy < 0 and math.abs(fx) < 1e-9, fy)
check("a wind zone's column lifts no vehicle: they read the zone itself", airflow.lift(600, 240) == 0)
local wx, wy = require("lib/map_zones").wind(600, 200)
check("a vehicle in the wind zone feels its push", math.abs(wx) < 1e-9 and near(wy, -G * 1.5), wy)
wx, wy = require("lib/map_zones").wind(900, 900)
check("and nothing outside it", wx == 0 and wy == 0)

-- An L-shaped outline, clockwise on screen: the cavern's bend.
local L = { { x = 0, y = 0 }, { x = 100, y = 0 }, { x = 100, y = 40 }, { x = 40, y = 40 }, { x = 40, y = 100 }, { x = 0, y = 100 } }
local zz = require("lib/map_zones")
local cave = zz.install({ { name = "Cave", params = { size = area(50, 50, 10, 10), gravity_pct = 0, shape = "outline", outline = L } } }, {}, false)[1]
check("an outline zone's box is its corners'", cave.x1 == 0 and cave.y1 == 0 and cave.x2 == 100 and cave.y2 == 100)
check("inside the L's arms", zz.inside(cave, 80, 20) and zz.inside(cave, 20, 80))
check("not in the L's missing corner", not zz.inside(cave, 80, 80))
local tris = zz.triangles(L)
check("six corners make four triangles", #tris == 4, #tris)
local covered = 0
for _, t in ipairs(tris) do
  local a, b, c = t[1], t[2], t[3]
  covered = covered + math.abs((b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)) / 2
end
check("the triangles cover the L exactly", covered == 100 * 40 + 40 * 60, covered)
local reversed = {}
for i = #L, 1, -1 do reversed[#reversed + 1] = L[i] end
check("an anticlockwise outline cuts the same", #zz.triangles(reversed) == 4)
local round = zz.install({ { name = "Round", x = 50, y = 50, params = { size = area(50, 50, 10, 10), radius = 30, gravity_pct = 0, shape = "circle", outline = L } } }, {}, false)[1]
check("a circle zone is its radius round its place", zz.inside(round, 50 + 29, 50) and not zz.inside(round, 50 + 22, 50 + 22))
local short = zz.install({ { name = "Short", params = { size = area(50, 50, 10, 10), gravity_pct = 0, shape = "outline", outline = { L[1], L[2] } } } }, {}, false)[1]
check("fewer than 3 corners falls back to the rectangle", not short.poly and short.x1 == 45)

-- Drawing: only the zones the screen shows draw anything, a big map's others nothing.
do
  local draws, drawn = {}, {}
  local view = { cx = 600, cy = 200, w = 640, h = 480, zoom = 1 }
  wa.on.draw = function(f) draws[#draws + 1] = f end
  wa.world.view = function() return view end
  wa.world.frame = function() return 100 end
  wa.draw = { fraction = function() return 0 end }
  dofile(root .. "../tests/brush_mock.lua")(wa)
  wa.draw.quad = function(q) drawn[#drawn + 1] = q.sprite end
  wa.draw.ribbon = function(r) drawn[#drawn + 1] = r.sprite end
  require("lib/map_zones").install(gravity, wind, false)
  local function frame(cx, cy)
    view.cx, view.cy, drawn = cx, cy, {}
    for _, f in ipairs(draws) do f() end
    local motes, streaks = 0, 0
    for _, s in ipairs(drawn) do
      if s == "sprites/map_zones/mote.png" then motes = motes + 1 end
      if s == "sprites/helicopter/dash_line.png" then streaks = streaks + 1 end
    end
    return motes, streaks, #drawn
  end
  local motes, streaks = frame(400, 200)
  check("both zones on screen draw motes and streaks", motes > 0 and streaks > 0, motes .. " " .. streaks)
  motes, streaks = frame(200 - 320 - 105, 200)
  check("the gravity zone at the screen's left edge still draws", motes > 0 and streaks == 0, motes .. " " .. streaks)
  local _, _, total = frame(5000, 3000)
  check("zones off screen draw nothing", total == 0, total)
  wa.on.draw, wa.draw, wa.world.view, wa.world.frame = nil, nil, nil, nil
end

loads = {}
check("no zones, nothing installed", require("lib/map_zones").install({}, {}, false) == nil and #loads == 0)
require("lib/map_zones").install({}, wind, true)
check("the Helicopter's claim loads the streak when it's placed", #loads == 0)

if failed > 0 then error(failed .. " map zone checks failed") end
print("map zones: all checks passed")
