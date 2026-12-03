-- Map zones (lib/map_zones.lua) against a mocked WA: low gravity and wind push what's in the air inside them.
--
--   lua mods/tests/px/test_map_zones.lua        (from the engine repo root)
local root = HIGHLANDER_ROOT or ((arg[0]:match("^(.*[/\\])") or "") .. "../../px/")
package.path = root .. "?.lua;" .. package.path

local failed = 0
local function check(name, ok, detail)
  if ok then print("  ok   " .. name) return end
  failed = failed + 1
  print("  FAIL " .. name .. (detail ~= nil and ("   [" .. tostring(detail) .. "]") or ""))
end
local function near(a, b) return math.abs(a - b) < 1e-9 end

local G = 0.02
local loads, hooks, move, kinds = {}, { turn_start = {} }, nil, nil
wa = {
  log = function() end,
  assets = { load = function(spec) loads[#loads + 1] = spec end },
  math = { cos = math.cos, sin = math.sin },
  on = {
    turn_start = function(f) table.insert(hooks.turn_start, f) end,
    body_move = function(f, opts) move, kinds = f, opts.kinds end,
  },
  world = { gravity = function() return G end },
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
check("the field, mote and streak art load", #loads == 2 and loads[2].sprites[1] == "sprites/helicopter/dash_line.png")
check("worms, missiles and mines only", table.concat(kinds, ",") == "worm,missile,mine")

local function worm(x, y, state) return { kind = "worm", x = x, y = y, vx = 1, vy = 0, state = state } end
local w = worm(200, 200, "falling")
move(w)
check("a falling worm in low gravity loses 70% of gravity", near(w.vy, -G * 0.7) and w.vx == 1, w.vy)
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

check("no air column before the first turn", airflow.push(600, 240) == 0)
for _, f in ipairs(hooks.turn_start) do f() end
local fx, fy = airflow.push(600, 240)
check("the wind blows the Fans' air up through the zone", fy < 0 and math.abs(fx) < 1e-9, fy)

loads = {}
check("no zones, nothing installed", require("lib/map_zones").install({}, {}, false) == nil and #loads == 0)
require("lib/map_zones").install({}, wind, true)
check("the Helicopter's claim loads the streak when it's placed", #loads == 0)

if failed > 0 then error(failed .. " map zone checks failed") end
print("map zones: all checks passed")
