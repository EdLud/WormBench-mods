-- From the repository root: lua mods/utilities/test_cpu_teams.lua
local root = UTILITIES_ROOT or "mods/utilities/"
local sdk = root .. "../sdk/"
local aim = assert(loadfile(sdk .. "cpu/aim.lua", "t", _G))()
local kinds = assert(loadfile(sdk .. "cpu/kinds.lua", "t", _G))()

-- A flat floor at y = 500 and, when asked, a wall at x = 350 with no top.
local FLOOR = 500
local function land(wall)
  return function(x0, y0, x1, y1)
    if wall and (x0 - 350) * (x1 - 350) <= 0 and x0 ~= x1 then
      local y = y0 + (y1 - y0) * (350 - x0) / (x1 - x0)
      return 350, y
    end
    if y1 >= FLOOR then
      local x = y1 == y0 and x1 or x0 + (x1 - x0) * (FLOOR - y0) / (y1 - y0)
      return x, FLOOR
    end
    return nil
  end
end

local function env(wind)
  return { g = 0.2, w = wind or 0, water = 2000, left = -100, right = 3000 }
end

local function best(shot, e, from, to, trace)
  local found
  for _, case in ipairs(aim.cases(shot, from, to)) do
    local plan = aim.evaluate(shot, e, from, to, case, trace)
    if plan then
      plan.miss = math.sqrt((plan.x - to.x) ^ 2 + (plan.y - to.y) ^ 2)
      if not found or plan.miss < found.miss then found = plan end
    end
  end
  return found
end

local bazooka = { speed = 24, charged = true, gravity = 1, wind = 1, power = 50 }
local from, to = { x = 100, y = 490 }, { x = 700, y = 495 }

-- The aim and power a worm can give: whole aim steps, whole charging frames.
local facing, a, power, hold = aim.quantize(10, -10, 24, true)
assert(facing == 1, "right")
assert(math.abs(a / aim.AIM_STEP - math.floor(a / aim.AIM_STEP + 0.5)) < 1e-9, "a whole aim step")
assert(math.abs(a - 45) <= aim.AIM_STEP, "about 45 degrees")
assert(power == math.min(1, hold * aim.POWER_STEP), "power is its frames of charging")
assert(hold * aim.POWER_STEP >= math.sqrt(200) / 24, "never short of the speed asked")

-- Open ground: a hit within a few pixels, calm or windy.
for _, wind in ipairs({ 0, 0.03, -0.03 }) do
  local plan = assert(best(bazooka, env(wind), from, to, land(false)), "a shot in wind " .. wind)
  assert(plan.miss < 12, ("lands near the target in wind %s, missed by %.1f"):format(wind, plan.miss))
  assert(plan.facing == 1 and plan.power > 0 and plan.power <= 1)
end

-- Behind a wall up to the sky nothing reaches it.
local walled = best(bazooka, env(0), from, to, land(true))
assert(not walled or walled.miss > 100, "a wall to the sky stops every path")

-- A wall with a gap above (y < 300 open): lobbed over.
local function low_wall(x0, y0, x1, y1)
  if (x0 - 350) * (x1 - 350) <= 0 and x0 ~= x1 then
    local y = y0 + (y1 - y0) * (350 - x0) / (x1 - x0)
    if y >= 300 then return 350, y end
  end
  return land(false)(x0, y0, x1, y1)
end
local over = assert(best(bazooka, env(0), from, to, low_wall), "a path over the wall")
assert(over.miss < 12, ("lobbed over, missed by %.1f"):format(over.miss))
assert(over.aim > 30, "lobbed high")

-- A grenade: each fuse a case, the plan carries the fuse it was solved for.
local grenade = { speed = 24, charged = true, gravity = 1, wind = 1, fuse = 150, power = 50 }
local g = assert(best(grenade, env(0), from, { x = 400, y = 480 }, land(false)), "a grenade shot")
assert(g.fuse and g.fuse >= 1 and g.fuse <= 5, "a fuse to set")
assert(g.miss < 25, ("the grenade ends near the target, missed by %.1f"):format(g.miss))

-- Fixed power: angles only, the hold a tap.
local mortar = { speed = 24, charged = false, gravity = 1, wind = 1, power = 30 }
local m = assert(best(mortar, env(0), from, { x = 1500, y = 495 }, land(false)), "a fixed-power shot")
assert(m.hold == 1 and m.power == 1)

-- Out of reach (full power carries 24^2 / 0.4 = 1440 pixels on the level): nothing.
local heavy = env(0)
heavy.g = 0.4
assert(not best(bazooka, heavy, from, { x = 2000, y = 495 }, land(false)), "too far for full power")

-- Kinds from the record.
local function data(as, type_, subtype, missile)
  return { fires = { as = as, type = type_, subtype = subtype }, missile = missile }
end
assert(kinds.classify(data("missile", 1, 3)) == "throw", "Bazooka")
assert(kinds.classify(data("missile", 2, 0)) == "drop", "Dynamite")
assert(kinds.classify(data("mine", 2, 0)) == "drop", "Mine")
assert(kinds.classify(data("gun", 1, 4)) == "gun", "Shotgun")
assert(kinds.classify(data("arrow", 1, 10)) == "gun", "Longbow")
assert(kinds.classify(data("spray", 1, 9)) == "spray", "Flame Thrower")
assert(kinds.classify(data("strike", 3, 0)) == "strike", "Air Strike")
assert(kinds.classify(data("special", 4, 1)) == "melee", "Fire Punch")
assert(kinds.classify(data("special", 4, 23)) == nil, "Jet Pack has no shot")
assert(kinds.classify(data("special", 4, 4)) == nil, "Kamikaze isn't fired")
assert(kinds.classify(nil) == nil)

local launch = kinds.launch({ fires = { launch_power_pct = "charged" },
  missile = { action = "bounce", fuse = 3000, gravity_pct = 100, wind_pct = 50, explosion = { power = 50 } } })
assert(launch.charged and launch.speed == 24 and launch.fuse == 150 and launch.wind == 0.5 and launch.power == 50)
local preset = kinds.launch({ fires = { launch_power_pct = 50 }, missile = { action = "none" } })
assert(not preset.charged and preset.speed == 12 and preset.fuse == nil)

-- A computer team's turn, against a fake wa: WA's AI idles, the add-on
-- takes over, aims the Bazooka at the enemy and fires it.
do
  local handlers, holds, inputs, equipped, logs = {}, {}, {}, {}, {}
  local seed = 7
  local function worm(id, team, alliance, x, y)
    local w = { id = id, team = team, alliance = alliance, x = x, y = y, hp = 100, state = "standing",
      turn = false, facing = 1, aim_target = 0, shots_used = 0, shots = 1, weapon = nil }
    function w:ammo(weapon) return weapon == "stock.bazooka" and -1 or 0 end
    function w:delay() return 0 end
    function w:equip(weapon) equipped[#equipped + 1] = weapon; self.weapon = weapon; return -1 end
    function w:input(t) inputs[#inputs + 1] = t end
    return w
  end
  local me, foe = worm(1, 2, 1, 100, 490), worm(2, 1, 0, 700, 495)
  local worms = { me, foe }
  local clock = 45000
  local env = setmetatable({}, { __index = _G })
  env.require = function(name)
    local path = assert(name:match("^wf%-lib/(.*)$"), name)
    return assert(loadfile(sdk .. path .. ".lua", "t", env))()
  end
  env.wa = {
    on = setmetatable({}, { __index = function(_, k) return function(fn) handlers[k] = fn end end }),
    cpu = {
      level = function(team) return team == 2 and 5 or nil end,
      hold = function(team, mode) holds[#holds + 1] = { team, mode } end,
      held = function() return false end,
    },
    worms = { all = function() return worms end },
    weapons = { data = function(id)
      if id == "stock.bazooka" then
        return { fires = { as = "missile", type = 1, subtype = 3, launch_power_pct = "charged" },
          missile = { action = "none", gravity_pct = 100, wind_pct = 100, explosion = { power = 50 } } }
      end
      return { fires = { as = "special", type = 4, subtype = 23 } }
    end },
    land = { trace = land(false) },
    world = {
      gravity = function() return 0.2 end, wind = function() return 0 end,
      water = function() return 2000 end, size = function() return { w = 2000, h = 600 } end,
      sky = function() return -500 end, turn_clock = function() return clock end,
    },
    random = function(a, b) seed = (seed * 1103515245 + 12345) % 2147483648; return a + seed % (b - a + 1) end,
    log = function(line) logs[#logs + 1] = line end,
  }
  local install = assert(loadfile(root .. "features/cpu_teams.lua", "t", env))()
  install({
    option = function(key) assert(key == "wait"); return 2 end,
    placed = { { id = "stock.jet_pack", options = {} }, { id = "stock.bazooka", options = {} },
      { id = "px.kept_out", options = { cpu = false } } },
  })
  -- WA's StartTurn reaches every worm, the turn's first.
  local function start_turn(turn_worm)
    for _, w in ipairs(worms) do w.turn = w == turn_worm end
    handlers.turn_start({ worm = turn_worm })
    for _, w in ipairs(worms) do
      if w ~= turn_worm then handlers.turn_start({ worm = w }) end
    end
  end
  start_turn(me)
  assert(#holds == 1 and holds[1][1] == 2 and holds[1][2] == "skip", "WA's AI plays until it would skip")
  local frames = 0
  while #inputs == 0 or not inputs[#inputs].fire or inputs[#inputs].fire ~= "release" do
    handlers.frame()
    frames = frames + 1
    assert(frames < 600, "fired within the turn: " .. table.concat(logs, " | "))
  end
  assert(holds[2][2] == true, "WA's AI stopped once idle")
  assert(frames >= 100, "WA's AI had its idle time first")
  assert(equipped[1] == "stock.bazooka", "the one weapon with a shot")
  assert(me.facing == 1, "faces the enemy")
  local aimed, pressed
  for _, t in ipairs(inputs) do
    if t.aim then aimed = t.aim end
    if t.fire == "press" then pressed = true end
  end
  assert(aimed and aimed > 0 and aimed < 90 and pressed, "aimed up and fired")
  -- A team WA's AI is shooting for is left alone.
  holds, inputs, equipped = {}, {}, {}
  start_turn(me)
  me.state = "charging"
  for _ = 1, 300 do handlers.frame() end
  assert(#holds == 1 and #equipped == 0, "WA's own shot stands")
  me.state = "standing"
  -- A player's team is never touched.
  holds = {}
  start_turn(foe)
  assert(#holds == 0)
end

print("cpu teams: ok")
