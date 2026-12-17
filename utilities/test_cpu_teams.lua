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

-- A computer team's turn, against a fake wa: WA's AI is held from the
-- start, the add-on fires 1 to 3 weapons with pauses between, then passes.
do
  local handlers, holds, inputs, equipped, logs = {}, {}, {}, {}, {}
  local picked_at, now, refuse_until = {}, 0, 0
  local seed = 7
  local function worm(id, team, alliance, x, y)
    local w = { id = id, team = team, alliance = alliance, x = x, y = y, hp = 100, state = "standing",
      turn = false, facing = 1, aim_target = 0, shots_used = 0, shots = 1, weapon = nil }
    function w:ammo(weapon)
      return (weapon == "stock.bazooka" or weapon == "px.twin" or weapon == "px.twin_shot"
        or weapon == "px.strike") and -1 or 0
    end
    function w:delay() return 0 end
    function w:equip(weapon, opts)
      assert(opts and opts.instant == false, "picked as a player picks, not instantly")
      if self.shots_used > 0 then return 0 end -- WA refuses a pick mid-use
      if now < refuse_until then return 0 end -- and while a blast settles
      equipped[#equipped + 1] = weapon; picked_at[#picked_at + 1] = now; self.weapon = weapon
      self.shots = weapon == "px.twin_shot" and 2 or 1
      return -1
    end
    function w:input(t)
      inputs[#inputs + 1] = t
      if t.fire == "release" then
        self.shots_used = self.shots_used + 1
        if self.shots_used >= self.shots then self.shots_used = 0 end
      end
    end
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
      if id == "px.strike" then return { fires = { as = "strike", type = 3 } } end
      if id == "stock.bazooka" or id == "px.twin" or id == "px.twin_shot" then
        return { fires = { as = "missile", type = 1, subtype = 3, launch_power_pct = "charged" },
          missile = { action = "none", gravity_pct = 100, wind_pct = 100, explosion = { power = 50 } } }
      end
      return { fires = { as = "special", type = 4, subtype = 23 } }
    end },
    -- As wa.land.trace gives it: a table, or nil.
    land = { trace = function(...)
      local x, y = land(false)(...)
      return x and { x = x, y = y, hit = true } or nil
    end },
    world = {
      gravity = function() return 0.2 end, wind = function() return 0 end,
      water = function() return 2000 end, size = function() return { w = 2000, h = 600 } end,
      sky = function() return -500 end, turn_clock = function() return clock end,
      set_turn_clock = function(ms) clock = ms end,
    },
    random = function(a, b) seed = (seed * 1103515245 + 12345) % 2147483648; return a + seed % (b - a + 1) end,
    log = function(line) logs[#logs + 1] = line end,
  }
  local install = assert(loadfile(root .. "features/cpu_teams.lua", "t", env))()
  install({
    option = function(key) error("no option " .. key) end,
    placed = { { id = "stock.jet_pack", options = {} }, { id = "stock.bazooka", options = {} },
      { id = "px.kept_out", options = { cpu = false } } },
  })
  -- WA's StartTurn reaches the turn's team (a computer team's every worm)
  -- before the turn's worm is marked.
  local mate = worm(3, 2, 1, 50, 490)
  local function start_turn(turn_worm)
    for _, w in ipairs(worms) do w.turn = false end
    handlers.turn_start({ worm = turn_worm })
    if turn_worm.team == mate.team then handlers.turn_start({ worm = mate }) end
    turn_worm.turn = true
  end
  -- One whole turn (the clock run out ends it): the frames each weapon was
  -- fired on, the weapons, and the frame the turn was passed on.
  local function play_turn(turn_worm, each_frame)
    handlers.turn_end()
    holds, inputs, equipped, picked_at, clock = {}, {}, {}, {}, 45000
    turn_worm.state = "ready"
    start_turn(turn_worm)
    local fired, passed = {}, nil
    for frame = 1, 2000 do
      now = frame
      if each_frame then each_frame(frame) end
      local before = #inputs
      handlers.frame()
      for i = before + 1, #inputs do
        if inputs[i].fire == "press" then fired[#fired + 1] = frame end
      end
      if clock == 0 then passed = frame; break end
    end
    return fired, equipped, passed
  end

  local fired, weapons, passed = play_turn(me)
  for _, h in ipairs(holds) do assert(h[1] == 2 and h[2] == true, "only the computer team, held") end
  assert(#holds >= 1, "WA's AI held from the start")
  assert(#fired >= 1 and #fired <= 3, "1 to 3 weapons, fired " .. #fired .. ": " .. table.concat(logs, " | "))
  assert(picked_at[1] >= 50 and picked_at[1] < 60, "picked a second into the turn, at " .. picked_at[1])
  for i = 1, #fired do
    assert(fired[i] - picked_at[i] >= 75, "taken out and aimed before the fire, " .. fired[i] - picked_at[i])
  end
  for i = 2, #fired do
    local gap = picked_at[i] - fired[i - 1]
    assert(gap >= 50 and gap <= 5 * 50 + 200, "1 to 5 s between weapons, " .. gap)
  end
  assert(passed and passed - fired[#fired] >= 50, "a pause, then the turn passed")
  for _, id in ipairs(weapons) do assert(id == "stock.bazooka", "the one weapon with a shot: " .. id) end
  assert(me.facing == 1, "faces the enemy")
  local aimed
  for _, t in ipairs(inputs) do if t.aim then aimed = t.aim end end
  assert(aimed and aimed > 0 and aimed < 90, "aimed up")

  -- Over some turns every count of weapons comes up.
  local counts = {}
  for _ = 1, 20 do counts[#play_turn(me)] = true end
  assert(counts[1] and counts[2] and counts[3], "1, 2 and 3 weapons all rolled")

  -- Knocked off its feet: the next weapon waits until the worm stands ready.
  local down_from, up_at
  repeat
    fired = play_turn(me, function(frame)
      if not down_from and #inputs > 0 and inputs[#inputs].fire == "release" then
        down_from, up_at = frame, frame + 400
      end
      if down_from and frame < up_at then me.state = "blasted" else me.state = "ready" end
    end)
    if #fired < 2 then down_from = nil end
  until #fired >= 2
  assert(fired[2] >= up_at + 25, "fired after the worm stood ready again, " .. fired[2] .. " vs " .. up_at)
  me.state = "ready"

  -- WA takes no pick for a while (a blast settling): the pick waits and
  -- the weapon is still fired.
  local refused_from
  local turns = 0
  fired = {}
  while #fired < 2 do
    refused_from, refuse_until = nil, 0
    fired = play_turn(me, function(frame)
      if not refused_from and #inputs > 0 and inputs[#inputs].fire == "release" then
        refused_from, refuse_until = frame, frame + 500
      end
    end)
    turns = turns + 1
    assert(turns < 20, "a turn of two weapons")
  end
  assert(fired[2] >= refuse_until, "fired once WA took the pick, " .. fired[2] .. " vs " .. refuse_until)
  refuse_until = 0

  -- Two weapons with a shot: each turn's pick is random, not the better one.
  handlers = {}
  install({
    option = function(key) error("no option " .. key) end,
    placed = { { id = "stock.bazooka", options = {} }, { id = "px.twin", options = {} } },
  })
  local picked = {}
  for _ = 1, 8 do
    local _, w = play_turn(me)
    for _, id in ipairs(w) do picked[id] = true end
  end
  assert(picked["stock.bazooka"] and picked["px.twin"], "both weapons picked over the turns")

  -- A weapon of two shots fires both, the second without a new pick.
  handlers = {}
  install({
    option = function(key) error("no option " .. key) end,
    placed = { { id = "px.twin_shot", options = {} } },
  })
  local presses, picks = play_turn(me)
  assert(#presses == 2 * #picks, "two shots for each pick: " .. #presses .. " for " .. #picks)

  -- Land over the whole map: nothing has a clear shot, so the strike is
  -- fired through the land at the enemy rather than the turn passed.
  handlers = {}
  install({
    option = function(key) error("no option " .. key) end,
    placed = { { id = "stock.bazooka", options = {} }, { id = "px.strike", options = {} } },
  })
  local open_land = env.wa.land.trace
  env.wa.land.trace = function(x0, y0, x1, y1) return { x = x0, y = math.max(y0, 40), hit = true } end
  local roofed, roof_picks = play_turn(me)
  env.wa.land.trace = open_land
  assert(#roofed >= 1 and roof_picks[1] == "px.strike", "a strike through the land: " .. table.concat(logs, " | "))
  local clicked
  for _, t in ipairs(inputs) do if t.click then clicked = t.click end end
  assert(clicked and clicked.x == foe.x, "its click on the enemy")

  -- A player's team is never touched.
  handlers.turn_end()
  holds, clock = {}, 45000
  start_turn(foe)
  assert(#holds == 0)
  for _ = 1, 300 do handlers.frame() end
  assert(#holds == 0 and clock ~= 0, "nor its turn passed")
end

print("cpu teams: ok")
