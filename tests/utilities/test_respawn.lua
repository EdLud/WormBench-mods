-- Respawn (features/respawn.lua) against a mock match: dead worms come back after their team's turns, a team
-- whose last worm dies gets one back at once, surrendered teams stay out.
-- From the mods root: lua tests/utilities/test_respawn.lua
local here = arg[0]:match("^(.*[/\\])") or ""
local root = here .. "../../utilities/"
package.path = root .. "?.lua;" .. package.path

local failed = 0
local function check(name, ok, detail)
  if ok then return end
  failed = failed + 1
  print("  FAIL " .. name .. (detail ~= nil and ("   [" .. tostring(detail) .. "]") or ""))
end

local GROUND = 500
local worms, objects, on, spawned, surrendered, full_teams, next_id, holes, logs, graves, next_grave

-- Land below GROUND, except in the holes (x ranges blown away down past the water).
local function hole_at(x)
  for _, h in ipairs(holes) do if x >= h[1] and x <= h[2] then return true end end
  return false
end
local function solid(x, y) return y >= GROUND and not hole_at(x) end

local function new_worm(id, team, alliance, x, hp, name)
  local w = { id = id, team = team, alliance = alliance, hp = hp or 100, x = x, y = GROUND - 8, name = name or ("W" .. id) }
  function w:fits(px, py)
    for cx = px - 4, px + 4 do
      for cy = py - 8, py + 7 do
        if solid(cx, cy) then return false end
      end
    end
    return true
  end
  worms[#worms + 1] = w
  return w
end

wa = {
  log = function(text) logs[#logs + 1] = text end,
  map = { objects = function(kind) return objects[kind] or {} end },
  worms = {
    all = function()
      local out = {}
      for _, w in ipairs(worms) do if w.alive ~= false then out[#out + 1] = w end end
      return out
    end,
    spawn = function(spec)
      if full_teams[spec.team] then error("no place") end
      next_id = next_id + 1
      local team_alliance
      for _, w in ipairs(worms) do if w.team == spec.team then team_alliance = w.alliance end end
      local w = new_worm(next_id, spec.team, team_alliance, spec.x, spec.health, spec.name)
      w.y = spec.y
      spawned[#spawned + 1] = w
      return w
    end,
  },
  teams = { surrendered = function(team) return surrendered[team] end },
  graves = { all = function()
    local out = {}
    for _, g in ipairs(graves) do if not g.gone then out[#out + 1] = g end end
    return out
  end },
  world = { water = function() return 900 end, size = function() return { w = 2000, h = 1000 } end },
  land = { column = function(x, y0, y1)
    if y1 < GROUND or hole_at(x) then return {} end
    return { math.max(y0, GROUND), y1 }
  end },
  on = setmetatable({}, { __index = function(_, name) return function(fn) on[name] = fn end end }),
}

local function reset()
  worms, objects, on, spawned, surrendered, full_teams, next_id, holes, logs = {}, {}, {}, {}, {}, {}, 100, {}, {}
  graves, next_grave = {}, 1000
end

local function install(delay)
  local chunk = assert(loadfile(root .. "features/respawn.lua"))
  chunk()({ option = function(key) if key == "delay" then return delay end end })
end

local function turn(w)
  on.turn_start({ worm = w })
end
local function end_turn() on.turn_end({}) end

local function die(w)
  w.hp = 0
  on.death({ victim = w })
end

-- WA's grave for a dead worm, once its death is over.
local function grave_of(w)
  next_grave = next_grave + 1
  local g = { id = next_grave, worm_id = w.id, x = w.x, y = w.y }
  function g:remove() self.gone = true; return true end
  graves[#graves + 1] = g
  w.alive = false
  return g
end

-- A grave revived: the grave goes, its worm lives again with the same id.
local function revive(g)
  g.gone = true
  return new_worm(g.worm_id, math.floor(g.worm_id / 16), 0, g.x)
end

-- 1. Delay 1: back after its team's next turn, at its start, with its health and name.
reset()
local a1, a2 = new_worm(17, 1, 0, 100, 150, "Boggy"), new_worm(18, 1, 0, 200)
local b1 = new_worm(33, 2, 1, 1500)
install(1)
turn(a1)
a1.x = 700
die(a1)
end_turn()
check("delay: nothing back at once while the team has a worm", #spawned == 0)
turn(b1); end_turn()
turn(a2); end_turn()
check("delay: not back at its team's first turn", #spawned == 0)
turn(b1); end_turn()
turn(a2)
check("delay: back at its team's second turn", #spawned == 1)
local back = spawned[1]
check("delay: where it started", back and back.x == 100, back and back.x)
check("delay: with the health it started with", back and back.hp == 150, back and back.hp)
check("delay: with its name", back and back.name == "Boggy")

-- 2. Delay 0: back at its team's next turn; a worm switch within a turn doesn't count.
reset()
a1, a2 = new_worm(17, 1, 0, 100), new_worm(18, 1, 0, 200)
b1 = new_worm(33, 2, 1, 1500)
install(0)
turn(a1)
die(a1)
turn(a2) -- Tab within the same turn
check("switch: a worm switch isn't a new turn", #spawned == 0)
end_turn()
turn(b1); end_turn()
turn(a2)
check("zero: back at its team's next turn", #spawned == 1)

-- 3. The team's last worm dies: one comes back at once; the other waits for its turns.
reset()
a1, a2 = new_worm(17, 1, 0, 100), new_worm(18, 1, 0, 200)
b1 = new_worm(33, 2, 1, 1500)
install(2)
turn(b1)
die(a1)
check("last: one dead worm of two waits", #spawned == 0)
die(a2)
check("last: the team's last worm brings one back at once", #spawned == 1 and spawned[1].team == 1)
check("last: the first to die comes back first", spawned[1] and spawned[1].x == 100, spawned[1] and spawned[1].x)

-- 4. No place yet: it keeps trying each frame.
reset()
a1 = new_worm(17, 1, 0, 100)
b1 = new_worm(33, 2, 1, 1500)
install(1)
turn(b1)
full_teams[1] = true
die(a1)
check("place: refused while WA has no place", #spawned == 0)
on.frame()
check("place: still refused", #spawned == 0)
full_teams[1] = nil
on.frame()
check("place: back once a place frees", #spawned == 1)

-- 5. A surrendered team stays out.
reset()
a1, a2 = new_worm(17, 1, 0, 100), new_worm(18, 1, 0, 200)
b1 = new_worm(33, 2, 1, 1500)
install(0)
turn(a1)
surrendered[1] = true
die(a1); die(a2)
on.frame()
check("surrender: no worm back for a team that surrendered", #spawned == 0)

-- 6. With a spawn zone of its colour, it comes back there, clear of the others.
reset()
a1, a2 = new_worm(17, 1, 0, 100), new_worm(18, 1, 0, 200)
b1 = new_worm(33, 2, 1, 1500)
objects["core.spawn_zone"] = { { type = "core.spawn_zone", name = "RedSpawn", x = 1000, y = 480,
  params = { team = "Red", size = { x1 = 960, y1 = 460, x2 = 1040, y2 = 500 }, facing = "right" } } }
install(0)
turn(a1)
die(a1)
end_turn()
turn(b1); end_turn()
turn(a2)
check("zone: back in its colour's spawn zone", spawned[1] and spawned[1].x >= 960 and spawned[1].x <= 1040,
  spawned[1] and spawned[1].x)

-- 7. No ground left where a worm started: it stays dead; the team's next dead worm, with ground, comes back.
reset()
a1, a2 = new_worm(17, 1, 0, 100), new_worm(18, 1, 0, 300)
b1 = new_worm(33, 2, 1, 1500)
install(1)
turn(b1)
holes = { { 80, 120 } }
die(a1)
die(a2)
check("ground: the worm with no ground left stays dead", #spawned == 1 and spawned[1].x == 300,
  spawned[1] and spawned[1].x)
local said = false
for _, l in ipairs(logs) do if l:find("no ground left") then said = true end end
check("ground: the log says why", said)

-- 8. The at-once comeback drowns before the next turn: the team's dead worms stay dead (no loop).
reset()
a1, a2 = new_worm(17, 1, 0, 100), new_worm(18, 1, 0, 300)
local a3 = new_worm(19, 1, 0, 500)
b1 = new_worm(33, 2, 1, 1500)
install(0)
turn(b1)
die(a1); die(a2); die(a3)
check("loop: one back at once", #spawned == 1)
die(spawned[1])
on.frame(); on.frame()
check("loop: no second comeback in the same turn", #spawned == 1, #spawned)
end_turn()
turn(b1)
on.frame()
check("loop: the team stays out at the next turn", #spawned == 1, #spawned)

-- 9. A new turn gives the team its at-once comeback again.
reset()
a1, a2 = new_worm(17, 1, 0, 100), new_worm(18, 1, 0, 300)
b1 = new_worm(33, 2, 1, 1500)
install(3)
turn(b1)
die(a1); die(a2)
check("again: one back at once", #spawned == 1)
end_turn()
turn(spawned[1]); end_turn()
die(spawned[1])
check("again: back at once in a later turn", #spawned == 2, #spawned)

-- 10. A worm that comes back takes its grave away.
reset()
a1, a2 = new_worm(17, 1, 0, 100), new_worm(18, 1, 0, 300)
b1 = new_worm(33, 2, 1, 1500)
install(0)
turn(b1)
die(a1)
local g1 = grave_of(a1)
on.frame()
check("grave: stays while the worm waits", not g1.gone)
end_turn()
turn(a2)
check("grave: back at its team's turn", #spawned == 1)
check("grave: its grave goes with it", g1.gone)

-- 11. Back at once before its grave is made: the grave goes as soon as it comes.
reset()
a1 = new_worm(17, 1, 0, 100)
b1 = new_worm(33, 2, 1, 1500)
install(2)
turn(b1)
die(a1)
check("late grave: back at once", #spawned == 1)
local g2 = grave_of(a1)
on.frame()
check("late grave: the grave goes when it comes", g2.gone)

-- 12. Revived at its grave: it doesn't come back a second time.
reset()
a1, a2 = new_worm(17, 1, 0, 100), new_worm(18, 1, 0, 300)
b1 = new_worm(33, 2, 1, 1500)
install(0)
turn(b1)
die(a1)
local g3 = grave_of(a1)
on.frame()
revive(g3)
on.frame()
end_turn()
turn(a2)
check("revive: no respawn for a worm revived at its grave", #spawned == 0, #spawned)
said = false
for _, l in ipairs(logs) do if l:find("revived at its grave") then said = true end end
check("revive: the log says why", said)

-- 13. A grave gone some other way (sunk) doesn't stop the worm coming back.
reset()
a1, a2 = new_worm(17, 1, 0, 100), new_worm(18, 1, 0, 300)
b1 = new_worm(33, 2, 1, 1500)
install(0)
turn(b1)
die(a1)
local g4 = grave_of(a1)
on.frame()
g4.gone = true
on.frame()
end_turn()
turn(a2)
check("sunk grave: still comes back", #spawned == 1, #spawned)

if failed > 0 then
  print(failed .. " failed")
  os.exit(1)
end
print("respawn: ok")
