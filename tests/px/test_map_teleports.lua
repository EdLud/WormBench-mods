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
local function solid(x, y) return y >= floor_y end
local blocked = {}   -- "x,y" -> true: a body doesn't fit there until a hole is cut
local now = 0        -- wa.world.frame()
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
      local n = math.max(1, math.ceil(math.max(math.abs(x1 - x0), math.abs(y1 - y0))))
      for i = 0, n do
        local x, y = math.floor(x0 + (x1 - x0) * i / n), math.floor(y0 + (y1 - y0) * i / n)
        if solid(x, y) then return { x = x, y = y, hit = true } end
      end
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
  world = { frame = function() return now end },
}

-- A px.teleport: its place is the middle of its area.
local function teleport(index, name, link, x, y, w, h, extra)
  local p = { link = link, side = "up", exit_only = false, missiles = true, any_worm = false, shine = true,
    colour = 0x40A0FF }
  for k, v in pairs(extra or {}) do p[k] = v end
  p.size = { x1 = x - w // 2, y1 = y - h // 2, x2 = x - w // 2 + w, y2 = y - h // 2 + h, w = w, h = h }
  return { index = index, type = "px.teleport", name = name, x = x, y = y, params = p }
end

local function body(id, x, y, extra)
  local b = { id = id, x = x, y = y, vx = 0, vy = 0, hp = 100, facing = 1, turn = true }
  for k, v in pairs(extra or {}) do b[k] = v end
  function b:fits(tx, ty) return not blocked[tx .. "," .. ty] end
  function b:set_state(name) self.state = name end
  function b:warp(spec)
    self.warped = spec
    self.x, self.y = spec.x, spec.y
    if spec.vx then self.vx = spec.vx end
    if spec.vy then self.vy = spec.vy end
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
  teleport(2, "B", "A", 300, 990, 30, 20, { side = "right" }),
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

-- Where a body comes out: a third of the way in from the side it opens to.
check("B (opens right) lets out a third in from its right, at mid-height", by.B.exit_x == 285 + 20 and by.B.exit_y == 990,
  by.B.exit_x)
check("A (opens up) lets out a third down from its top, at mid-width", by.A.exit_x == 100 and by.A.exit_y == 980 + 6,
  by.A.exit_x .. "," .. by.A.exit_y)

-- The turn's worm walks into A and comes out of B; A and B open different ways, so it keeps going.
local w = body(1, 100, 990, { vx = 1 })
move(w)
check("the turn's worm comes out of B", w.x == 305 and w.y == 990, w.x .. "," .. w.y)
check("between ends opening different ways it keeps its speed and facing", w.warped.vx == nil and w.facing == 1)
check("the trip dings at A, where it went in", #dings == 1 and dings[1].x == 100 and dings[1].y == 990
  and dings[1].path == "sounds/personal_invisibility/ding.wav", #dings)
move(w)
check("it isn't sent back while it's still in B", w.x == 305 and #dings == 1)
w.x = 400
move(w)
w.x = 300
now = now + 49
move(w)
check("within a second of coming out it isn't sent again", w.x == 300 and #dings == 1, w.x)
now = now + 1
move(w)
check("once it left B, coming back after a second sends it to A", w.x == 100 and w.y == 986, w.x .. "," .. w.y)

-- C and E both open up: a body going through has its upward speed reversed.
local v = body(2, 500, 990, { vx = 2, vy = 3, facing = 1 })
move(v)
check("from C it comes out of E", v.x == 700 and v.y == 986, v.x .. "," .. v.y)
check("between ends both opening up its fall turns round, its speed across and facing kept",
  v.vy == -3 and v.vx == 2 and v.facing == 1, v.vx .. " " .. v.vy .. " " .. v.facing)

-- A walking worm leaves WA's walk before it is moved, or the walk puts it back at the x it latched.
local walker = body(8, 100, 990, { state = "walking" })
function walker:warp(spec)
  self.warped_as = self.state
  self.x, self.y = spec.x, spec.y
  return true
end
move(walker)
check("a walking worm is falling when it comes out", walker.warped_as == "falling" and walker.x == 305,
  tostring(walker.warped_as))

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
check("a missile crossing into A this frame comes out of B", m.x == 305, m.x)

-- A blocked exit: a hole is cut there first.
blocked["305,990"] = true
local u = body(5, 100, 990)
move(u)
check("a hole of radius 15 is cut where the body doesn't fit", #cuts == 1 and cuts[1].radius == 15 and u.x == 305)
local before = #dings
local stuck = body(7, 100, 990)
blocked["305,990"], stuck.fits = true, function() return false end
move(stuck)
check("a body that still doesn't fit stays, and nothing dings", stuck.x == 100 and #dings == before)
blocked["305,990"] = nil

-- A turn's worm that starts its turn in a teleport goes only after it has left.
local s = body(6, 1000, 990)
for _, f in ipairs(hooks.turn_start) do f({ worm = s }) end
move(s)
check("a worm starting its turn in H stays", s.x == 1000)
s.x = 1050
move(s)
s.x = 1000
move(s)
check("after leaving H and coming back it goes to G", s.x == 900 and s.y == 986, s.x .. "," .. s.y)

-- The shine: on the floor under each linked teleport that opens up, as wide as it is, flickering.
for _, f in ipairs(hooks.frame) do f() end
for _, f in ipairs(hooks.draw) do f() end
check("the ding and the shine's sheet load", #loads == 2 and loads[1].sounds[1] == "sounds/personal_invisibility/ding.wav"
  and loads[2].sprites[1] == "sprites/map_teleports/shine.png")
check("every linked teleport shines, B (opening right, no wall on its left) on its own edge; F and I don't", #quads == 7, #quads)
local q = quads[1]
check("A's shine is its width, 20 px tall, its bottom 2 px into the floor",
  q.points[1][1] == 85 and q.points[2][1] == 115 and q.points[3][2] == 1002 and q.points[1][2] == 982,
  q.points[1][1] .. " " .. q.points[3][2])
check("the top fades out, the bottom is its colour at 0xA0 plus the flicker",
  q.colors[1] == 0x0040A0FF and q.colors[3] == ((0xA0 + 12) << 24 | 0x40A0FF), string.format("%08X", q.colors[3]))

-- No floor within 40 px: the shine is on the teleport's own edge, and logged.
reset()
local high = mt.install({ teleport(1, "A", "B", 100, 500, 30, 20), teleport(2, "B", "", 300, 500, 30, 20, { shine = false }) })
for _, f in ipairs(hooks.frame) do f() end
for _, f in ipairs(hooks.draw) do f() end
check("a teleport with no floor under it shines on its own bottom edge; one with its shine off doesn't", #quads == 1
  and quads[1].points[1][1] == 85 and quads[1].points[1][2] == 490 and quads[1].points[3][1] == 115
  and quads[1].points[3][2] == 510 and quads[1].colors[1] >> 24 == 0 and quads[1].colors[3] >> 24 > 0, #quads)
local no_land = table.concat(logs, " | ")
check("the log names it, and not the one with its shine off",
  no_land:find("A opens up and has no land within 40 px", 1, true) and not no_land:find("B opens", 1, true), no_land)
check("its line ends on that edge", high[1].draw_x == 100 and high[1].draw_y == 510, high[1].draw_y)
check("B sends back to A", high[2].target == high[1])

-- The shine on a ceiling or a wall: a cave whose ceiling is y 400 and walls x 100 and 500.
solid = function(x, y) return y <= 400 or x <= 100 or x >= 500 or y >= floor_y end
reset()
mt.install({
  teleport(1, "Ceiling", "Left", 300, 420, 30, 20, { side = "down" }),
  teleport(2, "Left", "Right", 120, 600, 20, 30, { side = "right" }),
  teleport(3, "Right", "Ceiling", 480, 600, 20, 30, { side = "left" }),
  teleport(4, "Far", "Ceiling", 300, 600, 30, 20, { side = "right" }),
})
for _, f in ipairs(hooks.frame) do f() end
for _, f in ipairs(hooks.draw) do f() end
check("all four shine", #quads == 4, #quads)
local lit, faint = (0xA0 + 12) << 24 | 0x40A0FF, 0x0040A0FF
local function band(q, x1, y1, x2, y2, c1, c2, c3, c4)
  local p, c = q.points, q.colors
  return p[1][1] == x1 and p[1][2] == y1 and p[2][1] == x2 and p[2][2] == y1 and p[3][1] == x2 and p[3][2] == y2
    and p[4][1] == x1 and p[4][2] == y2 and c[1] == c1 and c[2] == c2 and c[3] == c3 and c[4] == c4
end
local function show(q)
  return string.format("%s,%s %s,%s", q.points[1][1], q.points[1][2], q.points[3][1], q.points[3][2])
end
check("opening down, on the ceiling: its width, 2 px into the land, fading out 20 px down",
  band(quads[1], 285, 398, 315, 418, lit, lit, faint, faint), show(quads[1]))
check("opening right, on the left wall: its height, 2 px into the land, fading out 20 px right",
  band(quads[2], 98, 585, 118, 615, lit, faint, faint, lit), show(quads[2]))
check("opening left, on the right wall: fading out 20 px left",
  band(quads[3], 482, 585, 502, 615, faint, lit, lit, faint), show(quads[3]))
check("opening right with no wall within 40 px: on its own left edge, fading out 20 px right",
  band(quads[4], 285, 590, 305, 610, lit, faint, faint, lit), show(quads[4]))

-- The other two sides without land: the top edge and the right edge.
solid = function() return false end
reset()
mt.install({
  teleport(1, "Down", "Out", 300, 420, 30, 20, { side = "down" }),
  teleport(2, "Out", "Down", 480, 600, 20, 30, { side = "left" }),
})
for _, f in ipairs(hooks.frame) do f() end
for _, f in ipairs(hooks.draw) do f() end
check("opening down with no ceiling: on its own top edge, fading out 20 px down",
  band(quads[1], 285, 410, 315, 430, lit, lit, faint, faint), show(quads[1]))
check("opening left with no wall: on its own right edge, fading out 20 px left",
  band(quads[2], 470, 585, 490, 615, faint, lit, lit, faint), show(quads[2]))
solid = function(x, y) return y >= floor_y end

-- Opening up or down: out a third of its height from the middle, at mid-width.
reset()
local ups = mt.install({
  teleport(1, "U", "V", 100, 500, 30, 30, { side = "up" }),
  teleport(2, "V", "U", 300, 500, 30, 30, { side = "up" }),
  teleport(3, "D", "U", 500, 500, 30, 30, { side = "down" }),
  teleport(4, "R", "U", 700, 500, 30, 30, { side = "right" }),
  teleport(5, "P", "Q", 900, 500, 30, 30, { side = "left" }),
  teleport(6, "Q", "P", 1100, 500, 30, 30, { side = "left" }),
})
check("opening up lets out a third of its height above the middle", ups[1].exit_x == 100 and ups[1].exit_y == 495,
  ups[1].exit_x .. "," .. ups[1].exit_y)
check("opening down lets out a third below", ups[3].exit_x == 500 and ups[3].exit_y == 505, ups[3].exit_y)
local f = body(20, 300, 500, { vx = 1, vy = 3 })
move(f)
check("between ends opening up it turns its fall round, keeping its speed across and facing",
  f.x == 100 and f.y == 495 and f.vy == -3 and f.vx == 1 and f.facing == 1, f.vx .. " " .. f.vy .. " " .. f.facing)
local g = body(21, 500, 500, { vx = 1, vy = 3 })
move(g)
check("between ends opening down and up it keeps its speed", g.y == 495 and g.vy == 3 and g.warped.vy == nil)
local r = body(22, 700, 500, { vx = 2, vy = 3 })
move(r)
check("between ends opening right and up it keeps its speed", r.vx == 2 and r.vy == 3 and r.facing == 1)
local l = body(23, 900, 500, { vx = 2, vy = 3 })
move(l)
check("between ends both opening left it comes out a third in from Q's left and turns round",
  l.x == 1085 + 10 and l.y == 500 and l.vx == -2 and l.facing == -1 and l.vy == 3, l.x .. " " .. l.vx .. " " .. l.facing)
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

-- The line to where a teleport sends the turn's worm, near one.
do
  reset()
  local ribbons = {}
  wa.depth.OBJECTS = 0xE0000
  wa.draw.fraction = function() return 0 end
  wa.draw.ribbon = function(r)
    local a, b = r.points[2], r.points[#r.points - 1]
    ribbons[#ribbons + 1] = { x1 = a.x, y1 = a.y, x2 = b.x, y2 = b.y, c1 = a.color & 0xFFFFFF, c2 = b.color & 0xFFFFFF, alpha = a.color >> 24 }
  end
  local worm = body(40, 0, 500)
  wa.worms = { all = function() return { worm } end }
  mt.install({
    teleport(1, "A", "B", 200, 500, 30, 20),                                -- A and B: each other's
    teleport(2, "B", "A", 600, 500, 30, 20, { colour = 0xFF0000 }),
    teleport(3, "One", "Out", 1000, 500, 30, 20),                           -- one way
    teleport(4, "Out", "", 1400, 500, 30, 20, { exit_only = true }),
    teleport(5, "Hidden", "A", 1800, 500, 30, 20, { shine = false }),       -- doesn't show itself
  })
  check("the line's glow loads", loads[2] and loads[2].sprites[1] == "sprites/map_sentry/glow.png")
  -- What's drawn once the line has settled with the worm at x.
  local function at(x, y)
    worm.x, worm.y = x, y or 500
    for _ = 1, 10 do
      now, ribbons = now + 1, {}
      for _, f in ipairs(hooks.draw) do f() end
    end
    return ribbons
  end
  check("no line over 50 px from the opening", #at(134) == 0)
  local far, near = at(140)[1], at(180)[1]
  check("within 50 px the line runs from A to B, brighter nearer", far and near and near.x1 == 200 and near.x2 == 600
    and near.alpha > far.alpha)
  check("each end has its teleport's colour", near and near.c1 == 0x40A0FF and near.c2 == 0xFF0000)
  check("from B back to A it's the same one line", #at(620) == 2 and ribbons[1].x1 == 200 and ribbons[1].x2 == 600)
  check("with no land found it runs from the bottom edge", ribbons[1].y1 == 510 and ribbons[1].y2 == 510, ribbons[1].y1)
  check("a one-way teleport has it at the way in", #at(990) == 2 and ribbons[1].x2 == 1400)
  check("and not at the way out", #at(1390) == 0)
  check("a teleport that doesn't shine isn't given away", #at(1800) == 0)
  at(0)
  worm.x = 200
  move(worm)
  check("none for a second after a trip, nor while still in the exit", worm.x == 600 and #at(600, worm.y) == 0)
  now = now + 50
  check("still none in the exit after the second", #at(600, worm.y) == 0)
  check("back once the worm is out of it", #at(620) == 2)
  reset()
  mt.install({
    teleport(1, "A", "B", 200, 970, 200, 40), -- its bottom edge is 10 px above the floor
    teleport(2, "B", "A", 600, 990, 30, 20),
  })
  for _, f in ipairs(hooks.frame) do f() end
  worm.id = 41
  check("over land it runs from the middle of the shine, on the land", #at(200, 970) == 2 and ribbons[1].x1 == 200
    and ribbons[1].y1 == floor_y and ribbons[1].y2 == floor_y, ribbons[1] and ribbons[1].y1)
  worm.turn = false
  check("only for the worm whose turn it is", #at(200) == 0)
  worm.turn = true
  for off = 1, 2 do
    reset()
    worm.id = 41 + off
    mt.install({
      teleport(1, "A", "B", 200, 500, 30, 20, { line = off ~= 1 }),
      teleport(2, "B", "A", 600, 500, 30, 20, { line = off ~= 2 }),
      teleport(3, "C", "D", 1000, 500, 30, 20),
      teleport(4, "D", "C", 1400, 500, 30, 20),
    })
    check("line off on one teleport hides it at both", #at(180) == 0 and #at(620) == 0)
    check("and leaves the other pair's", #at(980) == 2)
  end
end

if failed > 0 then error(failed .. " map teleport checks failed") end
print("map teleports: all checks passed")
