-- Map teleports (lib/map_teleports.lua) against a mocked WA: the links a map's teleports make, who goes
-- through, where they come out, and the shine.
--
--   lua mods/tests/px/test_map_teleports.lua        (from the engine repo root)
local root = HIGHLANDER_ROOT or ((arg[0]:match("^(.*[/\\])") or "") .. "../../px/")
package.path = root .. "?.lua;" .. package.path

local failed = 0
local function check(name, ok, detail)
  if ok then print("  ok   " .. name) return end
  failed = failed + 1
  print("  FAIL " .. name .. (detail ~= nil and ("   [" .. tostring(detail) .. "]") or ""))
end

local logs, loads, cuts, quads, dings = {}, {}, {}, {}, {}
local hooks, move_kinds
local floor_y = 1000 -- the land's top, everywhere
local blocked = {}   -- "x,y" -> true: a body doesn't fit there until a hole is cut
local function reset()
  logs, loads, cuts, quads, dings = {}, {}, {}, {}, {}
  hooks = { turn_start = {}, frame = {}, draw = {}, body_move = {} }
end
reset()
wa = {
  log = function(s) logs[#logs + 1] = s end,
  assets = { load = function(spec) loads[#loads + 1] = spec end },
  sound = { play = function(at, path) dings[#dings + 1] = { x = at.x, y = at.y, path = path } end },
  on = {
    turn_start = function(f) table.insert(hooks.turn_start, f) end,
    frame = function(f) table.insert(hooks.frame, f) end,
    draw = function(f) table.insert(hooks.draw, f) end,
    body_move = function(f, opts) table.insert(hooks.body_move, f); move_kinds = opts.kinds end,
  },
  land = {
    trace = function(x0, y0, x1, y1)
      local lo, hi = math.min(y0, y1), math.max(y0, y1)
      if floor_y >= lo and floor_y <= hi then return { x = x0, y = floor_y, hit = true } end
    end,
    cut = function(spec)
      cuts[#cuts + 1] = spec
      blocked[spec.x .. "," .. spec.y] = nil
    end,
  },
  draw = {
    random = function() return 0.5 end,
    quad = function(spec) quads[#quads + 1] = spec end,
  },
  depth = { BEHIND_TERRAIN = 0x190000 },
}

-- A px.teleport: its place is the middle of its area.
local function teleport(index, name, link, x, y, w, h, extra)
  local p = { link = link, side = "right", exit_only = false, missiles = true, any_worm = false, shine = true,
    colour = 0x40A0FF }
  for k, v in pairs(extra or {}) do p[k] = v end
  p.size = { x1 = x - w // 2, y1 = y - h // 2, x2 = x - w // 2 + w, y2 = y - h // 2 + h, w = w, h = h }
  return { index = index, type = "px.teleport", name = name, x = x, y = y, params = p }
end

local function body(id, x, y, extra)
  local b = { id = id, x = x, y = y, vx = 0, vy = 0, hp = 100, facing = 1, turn = true }
  for k, v in pairs(extra or {}) do b[k] = v end
  function b:fits(tx, ty) return not blocked[tx .. "," .. ty] end
  function b:warp(spec)
    self.warped = spec
    self.x, self.y = spec.x, spec.y
    if spec.vx then self.vx = spec.vx end
    if spec.facing then self.facing = spec.facing end
    return true
  end
  return b
end

local function move(b)
  for _, f in ipairs(hooks.body_move) do f(b) end
end

local mt = require("lib/map_teleports")

-- Links: A and B name each other; C and D both name E, which names no one; F names a teleport that
-- isn't there; G is exit-only and H sends to it; I is on its own.
local map = {
  teleport(1, "A", "B", 100, 990, 30, 20),
  teleport(2, "B", "A", 300, 990, 30, 20, { side = "left" }),
  teleport(3, "C", "E", 500, 990, 30, 20),
  teleport(4, "D", "E", 600, 990, 30, 20),
  teleport(5, "E", "", 700, 990, 30, 20),
  teleport(6, "F", "Nope", 800, 990, 30, 20),
  teleport(7, "G", "", 900, 990, 30, 20, { exit_only = true }),
  teleport(8, "H", "G", 1000, 990, 30, 20),
  teleport(9, "I", "", 1100, 990, 30, 20),
}
local list = mt.install(map)
local by = {}
for _, t in ipairs(list) do by[t.name] = t end
check("A sends to B and B to A", by.A.target == by.B and by.B.target == by.A)
check("C and D send to E", by.C.target == by.E and by.D.target == by.E)
check("E sends back to D, the last on the map that names it", by.E.target == by.D)
check("H sends to G; G is exit-only and sends nowhere", by.H.target == by.G and by.G.target == nil)
check("F sends nowhere", by.F.target == nil)
local logged = table.concat(logs, " | ")
check("F's missing target is logged", logged:find("F sends to Nope, which isn't a teleport on the map", 1, true), logged)
check("F and I, linked to nothing, are logged", logged:find("F sends nowhere and nothing sends to it", 1, true)
  and logged:find("I sends nowhere and nothing sends to it", 1, true), logged)
check("worms and missiles are watched", move_kinds and #move_kinds == 2)

-- Where a body comes out: a third of the width from the middle on the side it opens to, at mid-height.
check("B (opens left) lets out a third across", by.B.exit_x == 285 + 10 and by.B.exit_y == 990, by.B.exit_x)
check("A (opens right) lets out two thirds across", by.A.exit_x == 85 + 20, by.A.exit_x)

-- The turn's worm walks into A and comes out of B; A and B open different ways, so it keeps going.
local w = body(1, 100, 990, { vx = 1 })
move(w)
check("the turn's worm comes out of B", w.x == 295 and w.y == 990, w.x .. "," .. w.y)
check("between ends opening different ways it keeps its speed and facing", w.warped.vx == nil and w.facing == 1)
check("the trip dings at A, where it went in", #dings == 1 and dings[1].x == 100 and dings[1].y == 990
  and dings[1].path == "sounds/personal_invisibility/ding.wav", #dings)
move(w)
check("it isn't sent back while it's still in B", w.x == 295 and #dings == 1)
w.x = 400
move(w)
w.x = 300
move(w)
check("once it left B, coming back sends it to A", w.x == 105, w.x)

-- C and E open the same way: a worm going through turns round.
local v = body(2, 500, 990, { vx = 2, facing = 1 })
move(v)
check("from C it comes out of E", v.x == 685 + 20, v.x)
check("between ends opening the same way it turns round", v.vx == -2 and v.facing == -1, v.vx .. " " .. v.facing)

-- Only the turn's worm goes, unless the teleport sends any worm.
local idle = body(3, 100, 990, { turn = false })
move(idle)
check("a worm whose turn it isn't stays", idle.x == 100)
local dead = body(4, 100, 990, { hp = 0 })
move(dead)
check("a dead worm stays", dead.x == 100)

-- Missiles go through, and come out on the far side if their move this frame crosses in.
local m = body(300, 60, 990, { kind = "missile", vx = 30, turn = nil })
move(m)
check("a missile crossing into A this frame comes out of B", m.x == 295, m.x)

-- A blocked exit: a hole is cut there first.
blocked["295,990"] = true
local u = body(5, 100, 990)
move(u)
check("a hole of radius 15 is cut where the body doesn't fit", #cuts == 1 and cuts[1].radius == 15 and u.x == 295)
local before = #dings
local stuck = body(7, 100, 990)
blocked["295,990"], stuck.fits = true, function() return false end
move(stuck)
check("a body that still doesn't fit stays, and nothing dings", stuck.x == 100 and #dings == before)
blocked["295,990"] = nil

-- A turn's worm that starts its turn in a teleport goes only after it has left.
local s = body(6, 1000, 990)
for _, f in ipairs(hooks.turn_start) do f({ worm = s }) end
move(s)
check("a worm starting its turn in H stays", s.x == 1000)
s.x = 1050
move(s)
s.x = 1000
move(s)
check("after leaving H and coming back it goes to G", s.x == 885 + 20, s.x)

-- The shine: on the floor under each linked teleport's middle, as wide as it is, flickering.
for _, f in ipairs(hooks.frame) do f() end
for _, f in ipairs(hooks.draw) do f() end
check("the ding and the shine's sheet load", #loads == 2 and loads[1].sounds[1] == "sounds/personal_invisibility/ding.wav"
  and loads[2].sprites[1] == "sprites/map_teleports/shine.png")
check("every linked teleport shines, F and I don't", #quads == 7, #quads)
local q = quads[1]
check("A's shine is its width, 20 px tall, its bottom 2 px into the floor",
  q.points[1][1] == 85 and q.points[2][1] == 115 and q.points[3][2] == 1002 and q.points[1][2] == 982,
  q.points[1][1] .. " " .. q.points[3][2])
check("the top fades out, the bottom is its colour at 0xA0 plus the flicker",
  q.colors[1] == 0x0040A0FF and q.colors[3] == ((0xA0 + 12) << 24 | 0x40A0FF), string.format("%08X", q.colors[3]))

-- No floor within 40 px: no shine.
reset()
local high = mt.install({ teleport(1, "A", "B", 100, 500, 30, 20), teleport(2, "B", "", 300, 500, 30, 20, { shine = false }) })
for _, f in ipairs(hooks.frame) do f() end
for _, f in ipairs(hooks.draw) do f() end
check("a teleport with no floor under it doesn't shine, nor one with its shine off", #quads == 0, #quads)
check("B sends back to A", high[2].target == high[1])
check("one teleport that sends missiles has them watched", (function()
  reset()
  mt.install({ teleport(1, "A", "B", 1, 1, 9, 9, { missiles = false }), teleport(2, "B", "", 50, 1, 9, 9) })
  return #move_kinds == 2
end)())
reset()
mt.install({ teleport(1, "A", "B", 1, 1, 9, 9, { missiles = false }), teleport(2, "B", "", 50, 1, 9, 9, { missiles = false }) })
check("no teleport sends missiles: only worms are watched", #move_kinds == 1 and move_kinds[1] == "worm")
reset()
check("no teleports, nothing installed", mt.install({}) == nil and #hooks.body_move == 0)

if failed > 0 then error(failed .. " map teleport checks failed") end
print("map teleports: all checks passed")
