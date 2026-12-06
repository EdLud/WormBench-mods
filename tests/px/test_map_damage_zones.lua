-- Damage zones (lib/map_damage_zones.lua) against a mocked WA: a worm coming in is hurt and thrown, a set number of
-- times a turn, and one already in a zone is left alone until it has left.
--
--   lua mods/tests/px/test_map_damage_zones.lua        (from the engine repo root)
local root = HIGHLANDER_ROOT or ((arg[0]:match("^(.*[/\\])") or "") .. "../../px/")
package.path = root .. "?.lua;" .. package.path
package.preload["wf-lib/map_shapes"] = function() return dofile(root .. "../sdk/map_shapes.lua") end
package.preload["wf-lib/zone_glow"] = function() return dofile(root .. "../sdk/zone_glow.lua") end

local failed = 0
local function check(name, ok, detail)
  if ok then print("  ok   " .. name) return end
  failed = failed + 1
  print("  FAIL " .. name .. (detail ~= nil and ("   [" .. tostring(detail) .. "]") or ""))
end
local function near(a, b) return math.abs(a - b) < 1e-9 end

local loads, turn_start, frame = {}, {}, {}
local worms, crates = {}, {}
local pick = "low" -- what wa.random returns: its lowest or highest
local now = 0
wa = {
  log = function() end,
  assets = { load = function(spec) loads[#loads + 1] = spec end },
  math = { cos = math.cos, sin = math.sin },
  random = function(a, b) return pick == "low" and a or b end,
  on = {
    turn_start = function(f) turn_start[#turn_start + 1] = f end,
    frame = function(f) frame[#frame + 1] = f end,
  },
  worms = { all = function() return worms end },
  crates = { all = function() return crates end },
  world = { frame = function() return now end },
  depth = { BEHIND_TERRAIN = 2 },
}

local function area(x, y, w, h)
  return { x1 = x - w // 2, y1 = y - h // 2, x2 = x - w // 2 + w, y2 = y - h // 2 + h, w = w, h = h }
end
local function object(x, y, extra)
  local p = { size = area(x, y, 200, 100), shape = "rectangle", direction = 270, spread = 90, speed_min = 200,
    speed_max = 400, damage = 10, pushes = 2, colour = 0xFF3030 }
  for k, v in pairs(extra or {}) do p[k] = v end
  return { name = "Zone", x = x, y = y, params = p }
end

local function worm(id, x, y)
  local w = { id = id, x = x, y = y, state = "standing", hits = {} }
  function w:hit(h) self.hits[#self.hits + 1] = h end
  return w
end
local function step()
  now = now + 1
  for _, f in ipairs(frame) do f() end
end
local function new_turn()
  for _, f in ipairs(turn_start) do f() end
end

local dz = require("lib/map_damage_zones")
check("no zones, nothing installed", dz.install({}) == nil and #frame == 0 and #loads == 0)

local zones = dz.install({ object(500, 500) })
local z = zones[1]
check("the shapes' and the mote's art load", #loads == 2 and loads[1].sprites[1] == "wf-lib/px/sprites/map_shapes/field.png"
  and loads[2].sprites[1] == "wf-lib/px/sprites/map_shapes/mote.png")

-- Placed in the zone before the first turn: in it, not coming in.
local placed = worm(1, 500, 500)
local walker = worm(2, 300, 500)
worms = { placed, walker }
step()
new_turn()
step()
check("a worm in the zone when the turn starts isn't thrown", #placed.hits == 0)

-- Touching: 6 px of reach past the edge (the zone runs x 400..600).
walker.x = 393
step()
check("7 px short of the edge, untouched", #walker.hits == 0)
walker.x = 395
step()
local h = walker.hits[1]
check("5 px short of the edge, it touches and is thrown", #walker.hits == 1)
-- wa.random at its lowest: 45 degrees left of up, at 200 px/s = 4 px/frame.
local r = (270 - 45) * math.pi / 180
check("it loses the zone's damage", h and h.amount == 10)
check("thrown at the slowest speed, the spread's one end", h and near(h.vx, 4 * math.cos(r)) and near(h.vy, 4 * math.sin(r)),
  h and (h.vx .. "," .. h.vy))
step()
check("still in it, no second throw", #walker.hits == 1)

pick = "high"
local th, tv = dz.throw(z)
r = (270 + 45) * math.pi / 180
check("the spread's other end at the fastest speed", near(th, 8 * math.cos(r)) and near(tv, 8 * math.sin(r)))

-- The placed worm leaves and comes back: the zone's second throw of the turn.
placed.x = 700
step()
placed.x = 500
step()
check("a worm that left and came back is thrown", #placed.hits == 1)
check("two throws spend the zone", z.left == 0)

local late = worm(3, 300, 500)
worms[#worms + 1] = late
step()
late.x = 500
step()
check("a spent zone throws no one", #late.hits == 0)
new_turn()
step()
check("next turn, a worm that came in while it was spent isn't thrown yet", #late.hits == 0)
late.x = 300
step()
late.x = 500
step()
check("once it has left and comes back, it is", #late.hits == 1)

local dead = worm(4, 300, 500)
dead.state = "dead"
worms[#worms + 1] = dead
step()
dead.x = 500
step()
check("a dead worm is never thrown", #dead.hits == 0)

-- Two zones over each other: one throw a frame.
frame, turn_start = {}, {}
loads = {}
local both = dz.install({ object(500, 500), object(520, 500, { direction = 0 }) })
check("the art loads once a component", #loads == 0)
local w = worm(5, 300, 500)
worms = { w }
step()
new_turn()
w.x = 510
step()
check("coming into two zones at once is one throw", #w.hits == 1 and both[1].left == 1 and both[2].left == 2)
check("the other zone counts it as in", both[2].inside[5] == true)

-- Crates burst on touching a zone, spent or not, and cost no throw.
local function crate(id, x, y)
  local c = { id = id, x = x, y = y, hits = {} }
  function c:hit(damage, vx, vy) self.hits[#self.hits + 1] = { damage, vx, vy } end
  return c
end
frame, turn_start = {}, {}
local cz = dz.install({ object(500, 500, { pushes = 1, damage = 0 }) })[1]
worms = {}
local far, edge = crate(300, 389, 500), crate(301, 300, 500)
crates = { far, edge }
step()
new_turn()
step()
check("a crate 11 px short of the edge stays", #far.hits == 0)
edge.x = 392
step()
check("8 px short of the edge, it bursts", #edge.hits == 1 and edge.hits[1][1] == 1)
check("a crate costs no throw", cz.left == 1)
step()
check("it is hit once", #edge.hits == 1)
cz.left = 0
far.x = 500
step()
check("a spent zone still bursts crates", #far.hits == 1)
crates = {}

local circle = dz.install({ object(100, 100, { shape = "circle", radius = 30 }) })[1]
check("a circle zone's reach is round", dz.touches(circle, 100 + 35, 100) and not dz.touches(circle, 100 + 26, 100 + 26))

if failed > 0 then
  print(failed .. " failed")
  os.exit(1)
end
print("all ok")
