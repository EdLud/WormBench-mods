-- Map portals (lib/map_portals.lua) against a mocked WA: the pairs a map's links make, and where they open.
--
--   lua mods/tests/px/test_map_portals.lua        (from the engine repo root)
local root = HIGHLANDER_ROOT or ((arg[0]:match("^(.*[/\\])") or "") .. "../../px/")
package.path = root .. "?.lua;" .. package.path

local failed = 0
local function check(name, ok, detail)
  if ok then print("  ok   " .. name) return end
  failed = failed + 1
  print("  FAIL " .. name .. (detail ~= nil and ("   [" .. tostring(detail) .. "]") or ""))
end

local logs, loads, hooks = {}, {}, { turn_start = {}, frame = {} }
local function sorted(t)
  local keys = {}
  for k in pairs(t) do keys[#keys + 1] = k end
  table.sort(keys)
  return keys
end
wa = {
  log = function(s) logs[#logs + 1] = s end,
  assets = { load = function(spec) loads[#loads + 1] = spec end },
  sound = { play = function() end },
  math = { cos = math.cos, sin = math.sin, atan = math.atan },
  sorted = sorted,
  on = {
    turn_start = function(f) table.insert(hooks.turn_start, f) end,
    frame = function(f) table.insert(hooks.frame, f) end,
    body_move = function() end,
  },
  world = { gravity = function() return 0.1 end },
}

local function portal(index, name, link, x, y, facing)
  return { index = index, type = "px.portal", name = name, x = x, y = y, params = { link = link, facing = facing } }
end
local map = {
  portal(1, "A", "B", 100, 400, 270),
  portal(2, "B", "A", 900, 200, 90),
  portal(3, "C", "A", 500, 500, 270),
  portal(4, "D", "", 600, 500, 270),
  portal(5, "E", "F", 50, 300, 0),
  portal(6, "F", "", 1200, 300, 180),
}

local mp = require("lib/map_portals")
local pairs_list = mp.pairs_of(map)
check("two pairs: A and B, E and F (F names no one, E names it)", #pairs_list == 2
  and pairs_list[1][1].name == "A" and pairs_list[1][2].name == "B"
  and pairs_list[2][1].name == "E" and pairs_list[2][2].name == "F", #pairs_list)
check("C and D are left out and logged", #logs == 2, table.concat(logs, " | "))

local net = mp.install(map, false)
check("the art loads when the Portal Gun isn't placed", #loads == 1 and loads[1].gpu_prefix == "sprites/portal_gun/")
check("nothing opens before the first turn", next(net.pairs) == nil)
for _, f in ipairs(hooks.turn_start) do f() end
local a, b = net.pairs[1][1], net.pairs[1][2]
check("A opens orange up out of the floor", a.dir == 5 and a.draw_x == 100 and a.draw_y == 400, a.dir)
check("B opens blue down out of the ceiling", b.dir == 1 and b.colour == 2, b.dir)
local e = net.pairs[2][1]
check("E opens right out of a wall", e.dir == 7, e.dir)
check("the pairs are open", net.pairs[1].active and net.pairs[2].active)
for _, f in ipairs(hooks.frame) do f() end
check("the network ticks", net.age == 1, net.age)

logs, loads = {}, {}
check("no pairs, no network", mp.install({ portal(1, "A", "", 1, 1, 270) }, false) == nil and #loads == 0)
check("the Portal Gun's claim loads the art when it's placed", mp.install(map, true) ~= nil and #loads == 0)

if failed > 0 then error(failed .. " map portal checks failed") end
print("map portals: all checks passed")
