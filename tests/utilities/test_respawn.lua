-- Respawn (features/respawn.lua) against a mock match: dead worms come back after their team's turns in their
-- colour's respawn zones, a team with no worm left sits out behind a hidden placeholder, surrendered teams stay out.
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
local worms, objects, on, spawned, surrendered, full_teams, next_id, holes, logs, graves, next_grave, clock, cpu_held

-- Land below GROUND, except in the holes (x ranges blown away down past the water).
local function hole_at(x)
  for _, h in ipairs(holes) do if x >= h[1] and x <= h[2] then return true end end
  return false
end
local function solid(x, y) return y >= GROUND and not hole_at(x) end

local function new_worm(id, team, alliance, x, hp, name)
  local w = { id = id, team = team, alliance = alliance, hp = hp or 100, x = x, y = GROUND - 8, name = name or ("W" .. id),
    facing = 1, visible = true, selectable = true, collision_mask = 7, gravity = 1, wind = 1, state = "standing", turn = false }
  function w:fits(px, py)
    for cx = px - 4, px + 4 do
      for cy = py - 8, py + 7 do
        if solid(cx, cy) then return false end
      end
    end
    return true
  end
  function w:warp(s) self.x, self.y, self.vx, self.vy = s.x, s.y, s.vx, s.vy; return true end
  function w:set_state(state) self.state = state end
  function w:heal(n) self.hp = self.hp + n; return self.hp end
  function w:clear_keys() end
  function w:hit(h)
    self.hp = self.hp - h.amount
    if self.hp <= 0 then on.death({ victim = self }) end
  end
  worms[#worms + 1] = w
  return w
end

wa = {
  sorted = function(t)
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys)
    return keys
  end,
  msg = { FIRE_WEAPON = 1, RELEASE_WEAPON = 2, JUMP = 3, JUMP_UP = 4 },
  cpu = {
    level = function(team) return team == 2 and 3 or nil end,
    hold = function(team, mode) cpu_held[team] = mode end,
  },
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
  world = { water = function() return 900 end, size = function() return { w = 2000, h = 1000 } end,
    turn_clock = function() return clock end, set_turn_clock = function(ms) clock = ms end },
  land = { column = function(x, y0, y1)
    if y1 < GROUND or hole_at(x) then return {} end
    return { math.max(y0, GROUND), y1 }
  end },
  on = setmetatable({}, { __index = function(_, name) return function(fn) on[name] = fn end end }),
}

local function reset()
  worms, objects, on, spawned, surrendered, full_teams, next_id, holes, logs = {}, {}, {}, {}, {}, {}, 100, {}, {}
  graves, next_grave = {}, 1000
  clock, cpu_held = 45000, {}
end

local function install(delay)
  local chunk = assert(loadfile(root .. "features/respawn.lua"))
  chunk()({ option = function(key) if key == "delay" then return delay end end })
end

local function turn(w)
  clock = 45000
  for _, o in ipairs(worms) do o.turn = o == w end
  on.turn_start({ worm = w })
end
local function end_turn()
  for _, o in ipairs(worms) do o.turn = false end
  on.turn_end({})
end

local function zone(team, x1, x2, more)
  local params = { team = team, size = { x1 = x1, y1 = 460, x2 = x2, y2 = 500 }, facing = "right", delay = 0, health = 0 }
  for k, v in pairs(more or {}) do params[k] = v end
  return { type = "core.respawn_point", name = team .. x1, x = (x1 + x2) // 2, y = 480, params = params }
end
local function log_has(text)
  for _, l in ipairs(logs) do if l:find(text, 1, true) then return true end end
  return false
end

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

-- 3. The team's last worm dies: a hidden placeholder keeps the team in, ends its own turns, and turns into the
-- first worm to die once its turns are up.
reset()
a1, a2 = new_worm(17, 1, 0, 100, 150, "Boggy"), new_worm(18, 1, 0, 200)
b1 = new_worm(33, 2, 1, 1500)
install(1)
turn(b1)
die(a1)
check("last: no placeholder while the team has a worm", #spawned == 0)
die(a2)
local h = spawned[1]
check("last: a placeholder for the team", #spawned == 1 and h.team == 1)
check("last: off the map, hidden, at 1 HP", h.x == -1000 and h.y == -1000 and h.visible == false and h.camera == false and h.hp == 1)
check("last: passed over, out of reach", h.selectable == false and h.collision_mask == 0 and h.gravity == 0 and h.wind == 0)
check("last: nothing hurts it", on.hurt({ phase = "pre", worm = h, amount = 50 }) == "eat")
check("last: others are hurt as ever", on.hurt({ phase = "pre", worm = b1, amount = 50 }) == nil)
check("last: it can't fire", on.worm_message(h, 1) == "eat")
check("last: others can", on.worm_message(b1, 1) == nil)
on.frame()
check("last: one placeholder a team", #spawned == 1)
end_turn()
turn(h)
check("last: its turn ends at once", clock == 0 and h.visible == false)
end_turn()
turn(b1); end_turn()
turn(h)
check("last: it is the first worm to die, back", #spawned == 2 and h.x == 100 and h.name == "Boggy" and h.hp == 150)
check("last: seen, picked and hit again", h.visible and h.camera == nil and h.selectable and h.collision_mask == 7 and h.gravity == 1 and h.wind == 1)
check("last: it plays its turn", clock == 45000)
check("last: the second comes back beside it", spawned[2] and spawned[2].x == 200)
check("last: it can be hurt again", on.hurt({ phase = "pre", worm = h, amount = 50 }) == nil)

-- 3b. A computer team's placeholder holds WA's AI.
reset()
a1 = new_worm(17, 1, 0, 100)
b1 = new_worm(33, 2, 1, 1500)
install(1)
turn(a1)
die(b1)
end_turn()
turn(spawned[1])
check("cpu: held on the placeholder's turn", cpu_held[2] == true and clock == 0)

-- 3c. Every team wiped out at once: each keeps its place and comes back.
reset()
a1 = new_worm(17, 1, 0, 100)
b1 = new_worm(33, 2, 1, 1500)
objects["core.respawn_point"] = { zone("All", 960, 1040) }
install(1)
turn(a1)
die(a1); die(b1)
check("all: a placeholder each", #spawned == 2)
end_turn()
turn(spawned[1])
check("all: back in the zone", spawned[1].x >= 960 and spawned[1].x <= 1040 and spawned[1].visible, spawned[1].x)

-- 4. No place for the placeholder yet: it keeps trying each frame.
reset()
a1 = new_worm(17, 1, 0, 100)
b1 = new_worm(33, 2, 1, 1500)
install(1)
turn(b1)
full_teams[1] = true
die(a1)
on.frame()
check("place: none while WA has no place", #spawned == 0)
full_teams[1] = nil
on.frame()
check("place: made once a place frees", #spawned == 1)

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

-- 6. A respawn zone of its colour: back there, with its wait, health and facing. A spawn zone doesn't count.
reset()
a1, a2 = new_worm(17, 1, 0, 100), new_worm(18, 1, 0, 200)
b1 = new_worm(33, 2, 1, 1500)
local b2 = new_worm(34, 2, 1, 1600)
objects["core.respawn_point"] = { zone("Red", 960, 1040, { delay = 1, health = 75, facing = "left" }) }
objects["core.spawn_zone"] = { zone("Blue", 400, 500) }
install(0)
turn(a1)
die(a1); die(b1)
end_turn()
turn(b2)
check("zone: a colour without one comes back where it started", spawned[1] and spawned[1].x == 1500, spawned[1] and spawned[1].x)
end_turn()
turn(a2); end_turn()
check("zone: its own wait counts", #spawned == 1)
turn(b2); end_turn()
turn(a2)
local z1 = spawned[2]
check("zone: back in it", z1 and z1.x >= 960 and z1.x <= 1040, z1 and z1.x)
check("zone: with its health and facing", z1 and z1.hp == 75 and z1.facing == -1)

-- 6b. Several zones share a colour's worms; one without floor hands its worm to the next.
reset()
a1, a2 = new_worm(17, 1, 0, 100), new_worm(18, 1, 0, 200)
local a3 = new_worm(19, 1, 0, 300)
b1 = new_worm(33, 2, 1, 1500)
objects["core.respawn_point"] = { zone("Red", 600, 700), zone("Red", 960, 1040) }
install(0)
turn(b1)
die(a1); die(a2)
end_turn()
turn(a3)
check("share: one in each", #spawned == 2 and spawned[1].x < 700 and spawned[2].x > 960)
holes = { { 590, 710 } }
die(a3)
end_turn()
turn(spawned[1])
check("share: no floor in its zone, back in the other", #spawned == 3 and spawned[3].x > 960, spawned[3] and spawned[3].x)

-- 7. No ground left where a worm started: it stays dead; the team's next dead worm, with ground, comes back.
reset()
a1, a2 = new_worm(17, 1, 0, 100), new_worm(18, 1, 0, 300)
b1 = new_worm(33, 2, 1, 1500)
install(0)
turn(b1)
holes = { { 80, 120 } }
die(a1)
die(a2)
end_turn()
turn(spawned[1])
check("ground: the next worm takes the placeholder", #spawned == 1 and spawned[1].x == 300 and spawned[1].visible, spawned[1].x)
check("ground: the log says why", log_has("no ground left"))

-- 8. No worm left to come back: the placeholder dies, so WA counts the team out.
reset()
a1 = new_worm(17, 1, 0, 100)
b1 = new_worm(33, 2, 1, 1500)
install(0)
turn(b1)
holes = { { 80, 120 } }
die(a1)
end_turn()
h = spawned[1]
turn(h)
on.frame()
check("out: the placeholder dies", h.hp == 0)
h.alive = false
on.frame(); on.frame()
check("out: nothing comes back", #spawned == 1, #spawned)

-- 9. A team that surrenders with a placeholder keeps it: WA counts the team out by itself.
reset()
a1 = new_worm(17, 1, 0, 100)
b1 = new_worm(33, 2, 1, 1500)
install(0)
turn(b1)
die(a1)
surrendered[1] = true
on.frame()
check("surrender: the placeholder stays hidden", spawned[1].hp == 1 and spawned[1].visible == false)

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

-- 11. Back before its grave is made: the grave goes as soon as it comes.
reset()
a1 = new_worm(17, 1, 0, 100)
b1 = new_worm(33, 2, 1, 1500)
install(0)
turn(b1)
die(a1)
end_turn()
turn(spawned[1])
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
check("revive: the log says why", log_has("revived at its grave"))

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

-- 14. The last worm is revived at its grave while the placeholder stands in: the placeholder goes.
reset()
a1 = new_worm(17, 1, 0, 100)
b1 = new_worm(33, 2, 1, 1500)
install(1)
turn(b1)
die(a1)
local g5 = grave_of(a1)
on.frame()
revive(g5)
on.frame()
check("revive: the placeholder goes with nothing to wait for", spawned[1].hp == 0)

if failed > 0 then
  print(failed .. " failed")
  os.exit(1)
end
print("respawn: ok")
