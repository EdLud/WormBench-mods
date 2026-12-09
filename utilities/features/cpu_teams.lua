-- CPU teams: a computer team fires the profile's weapons.
--
-- WA's AI plays a computer team's turn first: it thinks, walks and
-- fires WA's weapons as ever. It only knows WA's weapons, so when it
-- would skip the turn, or has stood idle for the set time without shooting,
-- this add-on stops it (`wa.cpu.hold`) and plays the rest of the turn:
-- it tries the team's weapons in a random order, aims each at the nearest
-- enemies with a path search (wf.sdk's wf-lib/cpu/aim) and fires the first
-- that would hit, else the best it found. A weaker team aims worse.

local kinds = require("wf-lib/cpu/kinds")
local aim = require("wf-lib/cpu/aim")

local FPS = 50
local TRACES_PER_FRAME = 300 -- land traces the search spends a frame
local THINK = 6 * FPS -- frames the search may take before it shoots its best
local LOW_CLOCK = 8000 -- ms: take over by then whatever WA's AI does
local TARGETS = 3 -- nearest enemies tried with each weapon
local GOOD = 20 -- a shot this good is fired without looking further
-- Aim (degrees) and power error at strength 1; none at 5.
local NOISE = { aim = 6, power = 0.12 }
local GUN_RANGE, SPRAY_RANGE = 700, 70
local DROP_REACH = { x = 40, y = 30 }
local MELEE_REACH = { x = 24, y = 16 }

local SHOOTING = { charging = true, prefiring = true, firing = true, fired = true }
local MOVING = { walking = true, jump_prepare = true, jumping = true, jump_falling = true, falling = true }

local function live_worms()
  local out = {}
  for _, w in ipairs(wa.worms.all()) do
    if w.hp > 0 and w.state ~= "dying" and w.state ~= "drowning" and w.state ~= "dead" then
      out[#out + 1] = w
    end
  end
  return out
end

local function distance(a, b)
  local dx, dy = a.x - b.x, a.y - b.y
  return math.sqrt(dx * dx + dy * dy)
end

-- Damage a blast of `power` at (x, y) would do, enemies less twice the
-- worm's own side (the worm itself too).
local function blast_score(worms, alliance, x, y, power)
  local radius, score = math.max(power, 20), 0
  for _, w in ipairs(worms) do
    local d = distance(w, { x = x, y = y })
    if d < radius then
      local hurt = power * (1 - d / radius)
      score = score + (w.alliance == alliance and -2 * hurt or hurt)
    end
  end
  return score
end

-- Whether a friend stands within `r` of the target: a shot there is skipped.
local function friend_near(worms, me, target, r)
  for _, w in ipairs(worms) do
    if w.alliance == me.alliance and distance(w, target) < r then return true end
  end
  return false
end

return function(ctx)
  if not wa.cpu then
    wa.log("CPU teams: this WormBench can't play computer teams' turns (no wa.cpu); WA's AI plays them")
    return
  end
  local wait = ctx.option("wait") * FPS

  -- The placed weapons the add-on may fire, in the profile's order.
  local choice = {}
  local placed = {}
  for _, w in ipairs(ctx.placed or {}) do
    placed[#placed + 1] = w.id
    choice[w.id] = not (w.options and w.options.cpu == false)
  end
  local data_of = {}
  local function kind_of(id)
    local known = data_of[id]
    if known == nil then
      local ok, data = pcall(wa.weapons.data, id)
      known = ok and data and { data = data, kind = kinds.classify(data) } or false
      data_of[id] = known
    end
    if not known or not choice[id] then return nil end
    return known.kind, known.data
  end

  local turn -- this turn's play, nil unless a computer team has it

  local function the_worm(t)
    for _, w in ipairs(wa.worms.all()) do
      if w.turn and w.team == t.team then return w end
    end
    return nil
  end

  -- Every worm gets WA's StartTurn; only the one whose turn it is counts.
  wa.on.turn_start(function(event)
    local worm = event.worm
    if not worm or not worm.turn then return end
    turn = nil
    local level = wa.cpu.level(worm.team)
    if not level then return end
    wa.cpu.hold(worm.team, "skip")
    turn = { team = worm.team, level = level, phase = "watch", idle = 0,
      x = worm.x, y = worm.y, aim = worm.aim_target }
  end)
  wa.on.turn_retreat(function() turn = nil end)
  wa.on.turn_end(function() turn = nil end)

  -- The shot search: each weapon in turn, against each near enemy.
  local function start_search(t, worm)
    local worms = live_worms()
    local enemies = {}
    for _, w in ipairs(worms) do
      if w.alliance ~= worm.alliance then enemies[#enemies + 1] = w end
    end
    table.sort(enemies, function(a, b)
      local da, db = distance(a, worm), distance(b, worm)
      if da ~= db then return da < db end
      return a.id < b.id
    end)
    local weapons = {}
    for _, id in ipairs(placed) do
      local kind = kind_of(id)
      local ammo = kind and worm:ammo(id) or 0
      if kind and ammo ~= 0 and worm:delay(id) == 0 then weapons[#weapons + 1] = id end
    end
    for i = #weapons, 2, -1 do -- shuffled the same on every machine
      local j = wa.random(1, i)
      weapons[i], weapons[j] = weapons[j], weapons[i]
    end
    local size = wa.world.size()
    t.search = {
      worms = worms, enemies = enemies, weapons = weapons, w = 1, e = 1, c = 1,
      env = { g = wa.world.gravity(), w = wa.world.wind(), water = wa.world.water(),
        left = -100, right = size.w + 100, traces = 0 },
      started = 0,
    }
    t.best = nil
    t.phase = "think"
    wa.log(string.format("CPU teams: team %d takes over with %d weapons and %d enemies", t.team, #weapons, #enemies))
  end

  local function consider(t, plan)
    if plan and plan.score > 0 and (not t.best or plan.score > t.best.score) then t.best = plan end
  end

  -- A plan for a weapon that isn't aimed by a path: a gun, strike, drop or
  -- melee hit at the target, or nil.
  local function direct(kind, data, worm, target, s)
    local dx, dy = target.x - worm.x, target.y - worm.y
    local facing = dx >= 0 and 1 or -1
    if kind == "gun" or kind == "spray" then
      local d = math.sqrt(dx * dx + dy * dy)
      if d > (kind == "gun" and GUN_RANGE or SPRAY_RANGE) then return nil end
      s.env.traces = s.env.traces + 1
      if wa.land.trace(worm.x, worm.y, target.x, target.y) then return nil end
      local a = math.deg(math.atan(-dy, math.abs(dx)))
      return { facing = facing, aim = a, hold = 1, score = 25, x = target.x, y = target.y }
    elseif kind == "strike" then
      s.env.traces = s.env.traces + 1
      if wa.land.trace(target.x, wa.world.sky(), target.x, target.y - 12) then return nil end
      if friend_near(s.worms, worm, target, 60) then return nil end
      return { facing = facing, aim = 0, hold = 1, score = 30, click = true, x = target.x, y = target.y }
    elseif kind == "drop" or kind == "melee" then
      local reach = kind == "drop" and DROP_REACH or MELEE_REACH
      if math.abs(dx) > reach.x or math.abs(dy) > reach.y then return nil end
      return { facing = facing, aim = 0, hold = 1, score = kind == "drop" and 40 or 30, x = target.x, y = target.y }
    end
    return nil
  end

  -- Spend this frame's traces on the search; true once it has a shot to
  -- fire or nothing more to try.
  local function search_step(t, worm)
    local s = t.search
    s.started = s.started + 1
    local budget = s.env.traces + TRACES_PER_FRAME
    while s.w <= #s.weapons and s.env.traces < budget do
      local id = s.weapons[s.w]
      local kind, data = kind_of(id)
      local target = s.enemies[s.e]
      if not target then
        s.w, s.e, s.c = s.w + 1, 1, 1
      elseif kind == "throw" then
        local shot = s.shot_for == id and s.shot or kinds.launch(data)
        s.shot, s.shot_for = shot, id
        local cases = s.cases_for == (id .. "/" .. s.e) and s.cases or aim.cases(shot, worm, target)
        s.cases, s.cases_for = cases, id .. "/" .. s.e
        local case = cases[s.c]
        if case then
          local plan = aim.evaluate(shot, s.env, worm, target, case, wa.land.trace)
          if plan then
            plan.score = blast_score(s.worms, worm.alliance, plan.x, plan.y, shot.power)
            plan.weapon, plan.target = id, target
            consider(t, plan)
          end
          s.c = s.c + 1
        else
          s.e, s.c = s.e + 1, 1
          if s.e > math.min(TARGETS, #s.enemies) then s.w, s.e = s.w + 1, 1 end
          if t.best and t.best.weapon == id and t.best.score >= GOOD then return true end
        end
      else
        local plan = direct(kind, data, worm, target, s)
        if plan then
          plan.weapon, plan.target = id, target
          consider(t, plan)
        end
        s.e = s.e + 1
        if s.e > math.min(TARGETS, #s.enemies) then
          s.w, s.e = s.w + 1, 1
          if t.best and t.best.weapon == id and t.best.score >= GOOD then return true end
        end
      end
    end
    return s.w > #s.weapons or s.started >= THINK or wa.world.turn_clock() < LOW_CLOCK / 2
  end

  -- A weaker team's error, the same on every machine.
  local function with_noise(t, plan)
    local k = (5 - t.level) / 4
    if k <= 0 then return end
    local function spread() return (wa.random(0, 2000) - 1000) / 1000 * k end
    plan.aim = math.max(-90, math.min(90, plan.aim + spread() * NOISE.aim))
    if plan.power then
      local power = math.max(0.05, math.min(1, plan.power * (1 + spread() * NOISE.power)))
      plan.hold = math.max(1, math.ceil(power / aim.POWER_STEP))
    end
  end

  local function act_step(t, worm)
    local p = t.plan
    t.step = t.step + 1
    if t.step == 1 then
      if worm:equip(p.weapon) == 0 then
        wa.log("CPU teams: " .. p.weapon .. " can't be selected now")
        t.phase = "done"
      end
    elseif t.step == 2 then
      worm.facing = p.facing
      worm:input{ aim = p.aim, fuse = p.fuse }
      local click = worm.click
      if click == "strike" or click == "homing" or p.click then
        worm:input{ click = { x = p.target.x, y = p.target.y } }
      end
    elseif t.step == 3 then
      worm:input{ fire = "press" }
      t.release_at = t.step + p.hold
    elseif t.step == t.release_at then
      worm:input{ fire = "release" }
      t.shots = (t.shots or 0) + 1
      t.again_at = t.step + 40
    elseif t.again_at and t.step >= t.again_at then
      -- A weapon of several shots (the Shotgun) waits for the next.
      local used, shots = worm.shots_used or 0, worm.shots or 1
      if used > 0 and used < shots and t.shots < 8 and not SHOOTING[worm.state] then
        t.step, t.again_at = 1, nil
      else
        t.phase = "done"
      end
    end
  end

  local function fallback(t, worm)
    for _, id in ipairs({ "stock.skip_go" }) do
      if worm:ammo(id) ~= 0 then
        t.plan = { weapon = id, facing = worm.facing, aim = 0, hold = 1, target = worm }
        t.phase, t.step = "act", 0
        return
      end
    end
    t.phase = "done"
  end

  wa.on.frame(function()
    local t = turn
    if not t or t.phase == "done" then return end
    local worm = the_worm(t)
    if not worm then return end

    if t.phase == "watch" then
      if SHOOTING[worm.state] then
        t.phase = "done" -- WA's AI shoots one of its weapons
        return
      end
      local moved = worm.x ~= t.x or worm.y ~= t.y or worm.aim_target ~= t.aim or MOVING[worm.state]
      t.x, t.y, t.aim = worm.x, worm.y, worm.aim_target
      t.idle = moved and 0 or t.idle + 1
      if wa.cpu.held(t.team) or t.idle >= wait or wa.world.turn_clock() < LOW_CLOCK then
        wa.cpu.hold(t.team, true)
        start_search(t, worm)
      end
      return
    end

    if t.phase == "think" then
      if not search_step(t, worm) then return end
      if not t.best then
        wa.log(string.format("CPU teams: team %d found no shot", t.team))
        fallback(t, worm)
        return
      end
      t.plan, t.phase, t.step = t.best, "act", 0
      with_noise(t, t.plan)
      wa.log(string.format("CPU teams: team %d fires %s at (%d, %d), score %.0f",
        t.team, t.plan.weapon, math.floor(t.plan.x), math.floor(t.plan.y), t.plan.score))
      return
    end

    if t.phase == "act" then act_step(t, worm) end
  end)
end
