-- Checkpoints (features/checkpoints.lua) against a mock match: flat ground, worms 9 by 16 about their middle.
-- From the mods root: lua tests/utilities/test_map_checkpoints.lua
local here = arg[0]:match("^(.*[/\\])") or ""
local root = here .. "../../utilities/"
package.path = root .. "?.lua;" .. package.path
package.preload["wf-lib/map_shapes"] = function() return dofile(here .. "../../sdk/map_shapes.lua") end
package.preload["wf-lib/zone_glow"] = function() return dofile(here .. "../../sdk/zone_glow.lua") end

local failed = 0
local function check(name, ok, detail)
  if ok then return end
  failed = failed + 1
  print("  FAIL " .. name .. (detail ~= nil and ("   [" .. tostring(detail) .. "]") or ""))
end

local GROUND, WATER = 500, 900
local worms, on, logs, frame

local function worm(id, alliance, x)
  local w = { id = id, alliance = alliance, hp = 100, x = x or 50, y = GROUND - 8, vx = 0, vy = 0, facing = 1,
    state = "standing" }
  function w:fits(_, py, mode)
    assert(mode == "terrain")
    return py + 7 < GROUND
  end
  function w:warp(s)
    if self.state == "drowning" or self.state == "dying" or self.state == "dead" then return false end
    self.x, self.y, self.vx, self.vy, self.facing = s.x, s.y, s.vx, s.vy, s.facing or self.facing
    self.warped = (self.warped or 0) + 1
    return true
  end
  function w:set_state(name) self.state, self.set = name, name end
  function w:release(vx, vy)
    self.taken, self.released, self.state = false, { vx, vy }, "falling"
    return true
  end
  worms[#worms + 1] = w
  return w
end

wa = {
  log = function(s) logs[#logs + 1] = s end,
  map = { objects = function() return {} end },
  worms = { all = function() return worms end },
  world = { water = function() return WATER end, frame = function() return frame end },
  land = { column = function(_, y0, y1)
    if y1 < GROUND then return {} end
    return { math.max(y0, GROUND), y1 }
  end },
  assets = { load = function() end },
  math = { cos = math.cos, sin = math.sin },
  msg = { FRAME_FINISH = 2 },
  on = {},
}
for _, name in ipairs({ "turn_start", "turn_end", "hurt", "frame", "worm_message" }) do
  wa.on[name] = function(fn) on[name][#on[name] + 1] = fn end
end

local checkpoints = dofile(root .. "features/checkpoints.lua")

local function fire(name, ...)
  for _, fn in ipairs(on[name]) do fn(...) end
end

local function step()
  frame = frame + 1
  for _, w in ipairs(worms) do fire("worm_message", w, wa.msg.FRAME_FINISH) end
  fire("frame")
end

local function move(w, x, y)
  w.x, w.y = x, y or w.y
  step()
end

local objects
local function gate(name, x1, number, passed_by, respawn)
  objects.c[#objects.c + 1] = {
    type = "core.checkpoint", name = name, x = x1 + 5, y = 300,
    params = { size = { x1 = x1, y1 = 200, x2 = x1 + 10, y2 = GROUND }, shape = "rectangle", number = number,
      passed_by = passed_by or "Each worm", respawn = respawn or "" },
  }
end
local function respawn_zone(name, x1, facing)
  objects.r[#objects.r + 1] = {
    type = "core.respawn_zone", name = name, x = x1 + 50, y = 450,
    params = { size = { x1 = x1, y1 = 420, x2 = x1 + 100, y2 = GROUND - 2 }, facing = facing or "right" },
  }
end

local function back_zone(name, x1, checkpoint)
  objects.b[#objects.b + 1] = {
    type = "core.back_to_checkpoint", name = name, x = x1 + 20, y = 350,
    params = { size = { x1 = x1, y1 = 200, x2 = x1 + 40, y2 = GROUND }, shape = "rectangle", checkpoint = checkpoint or "",
      colour = 0xB45AFF },
  }
end

local function reset()
  worms, logs, frame, objects = {}, {}, 0, { c = {}, r = {}, b = {} }
  on = { turn_start = {}, turn_end = {}, hurt = {}, frame = {}, worm_message = {} }
end

local function start(w)
  local st = checkpoints.install(objects.c, objects.r, objects.b)
  fire("turn_start", { worm = w, active = w })
  return st
end

local function passed(st, name, k)
  for _, c in ipairs(st.list) do
    if c.name == name then return c.passed[k] ~= nil end
  end
end

-- In their numbers' order: 2 touched first counts for nothing.
reset()
gate("one", 200, 1)
gate("two", 400, 2)
local a, b = worm(1, 0, 100), nil
local st = start(a)
move(a, 405)
check("two before one", not passed(st, "two", 1))
move(a, 300)
move(a, 205)
check("one", passed(st, "one", 1))
move(a, 300)
move(a, 405)
check("then two", passed(st, "two", 1))

-- Along the path: a fast worm passes a thin gate between two frames; a teleport over it doesn't.
reset()
gate("thin", 200, 1)
a = worm(1, 0, 180)
st = start(a)
move(a, 230)
check("crossed in a frame", passed(st, "thin", 1))
reset()
gate("thin", 200, 1)
a = worm(1, 0, 150)
st = start(a)
move(a, 300)
check("teleported over", not passed(st, "thin", 1))

-- Whose pass: all worms, each worm, each coalition.
for _, case in ipairs({ { "All worms", true, true }, { "Each worm", false, false }, { "Each coalition", true, false } }) do
  reset()
  gate("g", 200, 1, case[1])
  gate("next", 400, 2, "Each worm")
  a = worm(1, 0, 100)
  local mate, foe = worm(2, 0, 100), worm(3, 1, 100)
  st = start(a)
  move(a, 205)
  fire("turn_end", { worm = a })
  fire("turn_start", { worm = mate, active = mate })
  move(mate, 405)
  check(case[1] .. ": the teammate may go on", passed(st, "next", 2) == case[2])
  fire("turn_start", { worm = foe, active = foe })
  move(foe, 405)
  check(case[1] .. ": the other colour may go on", passed(st, "next", 3) == case[3])
end

-- A fork: either number 1 opens number 2.
reset()
gate("left", 200, 1)
gate("right", 600, 1)
gate("on", 400, 2)
a = worm(1, 0, 650)
st = start(a)
move(a, 605)
move(a, 405)
check("fork", passed(st, "right", 1) and passed(st, "on", 1) and not passed(st, "left", 1))

-- A worm switch within the turn: the team's next worm passes it.
reset()
gate("g", 200, 1)
a = worm(1, 0, 100)
b = worm(2, 0, 100)
st = start(a)
a.turn = true
step()
a.turn, b.turn = false, true
move(b, 205)
check("worm switch", passed(st, "g", 2) and not passed(st, "g", 1))

-- Not after the turn's end.
reset()
gate("g", 200, 1)
a = worm(1, 0, 100)
st = start(a)
fire("turn_end", { worm = a })
move(a, 205)
check("turn over", not passed(st, "g", 1))

-- Hit after passing: on that frame it goes to the respawn zone, clear of the worm standing there; once only,
-- until it is back on its feet.
reset()
respawn_zone("R1", 700, "left")
gate("g", 200, 1, "Each worm", "R1")
a = worm(1, 0, 100)
local there = worm(2, 1, 749)
st = start(a)
move(a, 205)
a.state = "hit"
move(a, 260, 300)
check("respawned at once", a.warped == 1 and a.x >= 700 and a.x <= 800 and a.y == GROUND - 8 and a.facing == -1
  and a.vx == 0 and a.vy == 0, a.x .. "," .. a.y)
check("clear of the other worm", math.abs(a.x - there.x) >= 20, a.x)
check("WA's hit state kept for WA's turn to see", a.state == "hit" and a.set == nil)
local x, y = a.x, a.y
a.vx, a.vy = 3, -4 -- what WA's hit left in it
step()
check("then standing, still, on its spot", a.set == "standing" and a.vx == 0 and a.vy == 0 and a.x == x and a.y == y
  and a.facing == -1, a.set)
check("one respawn", a.warped == 2 and not st.out[1])
a.state = "blasted"
step()
check("again, back on its feet", a.warped == 3)

-- Damage this turn is losing control too; poison isn't.
reset()
respawn_zone("R1", 700)
gate("g", 200, 1, "Each worm", "R1")
a = worm(1, 0, 100)
st = start(a)
move(a, 205)
fire("hurt", { phase = "post", lost = 5, kind = "poison", worm = a })
move(a, 300)
check("poison", a.warped == nil)
fire("hurt", { phase = "post", lost = 5, kind = "bullet", worm = a })
step()
check("shot", a.warped == 1 and a.x >= 700)

-- Before any checkpoint there's nowhere to go.
reset()
respawn_zone("R1", 700)
gate("g", 200, 1, "Each worm", "R1")
a = worm(1, 0, 100)
st = start(a)
a.state = "blasted"
move(a, 150)
a.state = "standing"
move(a, 150)
check("no checkpoint yet", a.warped == nil and a.x == 150)

-- The last checkpoint passed: 2's zone, not 1's.
reset()
respawn_zone("R1", 700)
respawn_zone("R3", 1000)
gate("one", 200, 1, "Each worm", "R1")
gate("two", 400, 2, "Each worm", "R3")
a = worm(1, 0, 100)
st = start(a)
move(a, 205)
move(a, 300)
move(a, 405)
a.state = "skimming"
move(a, 450)
check("two's zone", a.x >= 1000 and a.x <= 1100, a.x)

-- A hard landing after the turn's end, while WA waits for the world to settle.
reset()
respawn_zone("R1", 700)
gate("g", 200, 1, "Each worm", "R1")
a = worm(1, 0, 100)
st = start(a)
move(a, 205)
fire("turn_end", { worm = a })
a.state = "getting_up"
move(a, 260)
check("hard landing", a.warped == 1 and a.x >= 700)

-- The water: caught before it drowns, unless it comes in fast and flat to skim.
reset()
respawn_zone("R1", 700)
gate("g", 200, 1, "Each worm", "R1")
a = worm(1, 0, 100)
st = start(a)
move(a, 205)
a.state, a.vx, a.vy = "falling", 0, 5
move(a, 300, WATER - 20)
check("above the water", a.warped == nil)
a.state, a.vx, a.vy = "falling", 1, 7
move(a, 300, WATER - 6)
check("caught", a.warped == 1 and a.y < WATER, a.y)
step()
check("standing in its zone", a.set == "standing" and a.vy == 0 and a.warped == 2, a.set)
a.state, a.vx, a.vy = "jump_falling", 9, 2
move(a, 300, WATER - 1)
check("left to skim", a.warped == 2)
check("logged", logs[#logs]:find("reached the water", 1, true) ~= nil, logs[#logs])

-- Another worm in the water is WA's.
reset()
respawn_zone("R1", 700)
gate("g", 200, 1, "All worms", "R1")
a = worm(1, 0, 100)
b = worm(2, 1, 100)
st = start(a)
move(a, 205)
b.vy = 5
move(b, 300, WATER - 2)
check("not the turn's worm", b.warped == nil)

-- A checkpoint naming no zone is logged, and its worms stay put.
reset()
respawn_zone("near", 300)
gate("g", 200, 1)
a = worm(1, 0, 100)
st = start(a)
check("no zone logged", logs[1] and logs[1]:find("names no checkpoint respawn", 1, true) ~= nil, logs[1])
move(a, 205)
a.state = "hit"
move(a, 260)
a.state = "standing"
move(a, 260)
check("no zone, no respawn", a.warped == nil and a.x == 260, a.x)

-- Checkpoints sharing a number are logged as a fork.
reset()
gate("g1", 200, 1)
gate("g2", 400, 1)
start(worm(1, 0, 100))
check("fork logged", logs[#logs] and logs[#logs]:find("2 checkpoints share 1 numbers", 1, true) ~= nil, logs[#logs])

-- A respawn naming no zone on the map is logged.
reset()
gate("g", 200, 1, "Each worm", "nowhere")
start(worm(1, 0, 100))
check("missing zone", logs[1] and logs[1]:find("nowhere", 1, true) ~= nil, logs[1])

-- Back to checkpoint: the last one passed, with no hit; the worm keeps its turn and stands there the next frame.
reset()
respawn_zone("R1", 700, "left")
gate("g", 200, 1, "Each worm", "R1")
back_zone("pit", 300)
a = worm(1, 0, 100)
st = start(a)
move(a, 205)
move(a, 280)
check("not there yet", a.warped == nil)
move(a, 310)
check("sent back", a.warped == 1 and a.x >= 700 and a.x <= 800 and a.facing == -1 and a.vx == 0, a.x)
check("its state is no hit", a.state == "standing" and a.set == nil)
check("logged", logs[#logs]:find("touched pit", 1, true) ~= nil, logs[#logs])
check("the zone flashes", st.backs[1].flash == frame)
step()
check("still on its spot the next frame", a.warped == 2)
fire("turn_end", { worm = a })
fire("turn_start", { worm = a, active = a })
move(a, 310)
check("again on the next turn", a.warped == 3)

-- Crossed between two frames, as a thin checkpoint is.
reset()
respawn_zone("R1", 700)
gate("g", 200, 1, "Each worm", "R1")
back_zone("pit", 300)
a = worm(1, 0, 100)
st = start(a)
move(a, 205)
move(a, 290)
move(a, 350)
check("crossed in a frame", a.warped == 1)

-- Before any checkpoint there's nowhere to go back to: it stays, logged once on coming in.
reset()
respawn_zone("R1", 700)
gate("g", 200, 1, "Each worm", "R1")
back_zone("pit", 300)
a = worm(1, 0, 100)
st = start(a)
move(a, 310)
move(a, 315)
check("nowhere yet", a.warped == nil and a.x == 315)
local told = 0
for _, l in ipairs(logs) do if l:find("before passing a checkpoint", 1, true) then told = told + 1 end end
check("logged once", told == 1, told)

-- Naming a checkpoint: its zone, passed or not, and several zones may name one.
reset()
respawn_zone("R1", 700)
respawn_zone("R2", 1000)
gate("one", 200, 1, "Each worm", "R1")
gate("two", 500, 2, "Each worm", "R2")
back_zone("pit", 300, "two")
back_zone("pit2", 600, "two")
a = worm(1, 0, 100)
st = start(a)
move(a, 205)
move(a, 310)
check("to the named one's zone", a.warped == 1 and a.x >= 1000 and a.x <= 1100, a.x)
step()
a.x = 590
step()
move(a, 610)
check("the second zone naming it too", a.warped == 3 and a.x >= 1000, a.x)

-- On a vehicle a mod holds: let go first.
reset()
respawn_zone("R1", 700)
gate("g", 200, 1, "Each worm", "R1")
back_zone("pit", 300)
a = worm(1, 0, 100)
st = start(a)
move(a, 205)
a.taken, a.state = true, "parachuting"
move(a, 310, 300)
check("let go, then sent back", a.released and a.released[1] == 0 and a.warped == 1 and a.x >= 700)

-- Only the turn's worm.
reset()
respawn_zone("R1", 700)
gate("g", 200, 1, "All worms", "R1")
back_zone("pit", 300)
a = worm(1, 0, 100)
b = worm(2, 1, 100)
st = start(a)
move(a, 205)
move(b, 310)
check("not the turn's worm", b.warped == nil)

-- Naming a checkpoint with no respawn zone is logged, and sends no worm back.
reset()
respawn_zone("R1", 700)
gate("bare", 200, 1)
back_zone("pit", 300, "bare")
a = worm(1, 0, 100)
st = start(a)
local said = false
for _, l in ipairs(logs) do if l:find("pit names checkpoint bare, which names no checkpoint respawn", 1, true) then said = true end end
check("bare checkpoint logged", said)
move(a, 205)
move(a, 310)
check("bare checkpoint, no send", a.warped == nil)

-- No checkpoints at all: logged, nothing installed.
reset()
back_zone("pit", 300)
check("no checkpoints", checkpoints.install(objects.c, objects.r, objects.b) == nil and #on.frame == 0
  and logs[1]:find("no checkpoints", 1, true) ~= nil)

if failed > 0 then
  print("map checkpoints: " .. failed .. " failed")
  os.exit(1)
end
print("map checkpoints: ok")
