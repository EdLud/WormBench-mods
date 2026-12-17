-- CPU teams: a computer team fires the profile's weapons.
--
-- WA's AI only knows WA's weapons and would pick the same few every turn,
-- so this add-on holds it from the turn's start (`wa.cpu.hold`) and plays
-- the turn itself. It rolls 1 to 3 weapons for the turn. For each, after a
-- pause (a second before the first, 1 to 5 between) and once the worm
-- stands ready, it shuffles the team's weapons, aims each in that order at
-- the nearest enemies with a path search (wf.sdk's wf-lib/cpu/aim) and
-- fires the first that has a shot, at its best. After the last it pauses
-- once more and passes the turn. Only the scheme's "shot doesn't end turn"
-- lets a second weapon follow; without it WA ends the turn after the first.
-- A weaker team aims worse.

local kinds = require("wf-lib/cpu/kinds")
local aim = require("wf-lib/cpu/aim")

local FPS = 50
local TRACES_PER_FRAME = 300 -- land traces the search spends a frame
local MAX_WEAPONS = 3 -- a turn fires 1 to this many weapons
local GAP = { min = FPS, max = 5 * FPS } -- frames between them
local CALM = FPS / 2 -- frames the worm stands ready before it aims
local DRAW = FPS -- frames WA gets to put a weapon away and take the next out
local SWING = FPS / 2 -- frames the crosshair gets to swing to the aim
local THINK = 6 * FPS -- frames the search may take before it shoots its best
local LOW_CLOCK = 8000 -- ms: no more pauses once the clock is this low
local TARGETS = 3 -- nearest enemies tried with each weapon
-- Aim (degrees) and power error at strength 1; none at 5.
local NOISE = { aim = 6, power = 0.12 }
local GUN_RANGE, SPRAY_RANGE = 700, 70
local DROP_REACH = { x = 40, y = 30 }
local MELEE_REACH = { x = 24, y = 16 }

local SHOOTING = { charging = true, prefiring = true, firing = true, fired = true }
local READY = { ready = true, standing = true }

local function live_worms()
  local out = {}
  for _, w in ipairs(wa.worms.all()) do
    if w.hp > 0 and w.state ~= "dying" and w.state ~= "drowning" and w.state ~= "dead" then
      out[#out + 1] = w
    end
  end
  return out
end

-- wa.land.trace as the path search reads it: where the line meets the
-- land, as two numbers, or nil.
local function land_hit(x0, y0, x1, y1)
  local hit = wa.land.trace(x0, y0, x1, y1)
  if hit then return hit.x, hit.y end
  return nil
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

  -- A pause of `frames`, then until the worm has stood ready a moment.
  local function pause(t, frames)
    t.phase, t.frames, t.wait, t.calm = "wait", 0, frames, 0
  end

  -- WA sends StartTurn to the turn's team, a computer team's every worm,
  -- before it marks the turn's worm (`worm.turn` is still false here): the
  -- team is enough, and the worm is found once the turn runs.
  wa.on.turn_start(function(event)
    local worm = event.worm
    if not worm then return end
    local level = wa.cpu.level(worm.team)
    if not level then
      turn = nil
      return
    end
    wa.cpu.hold(worm.team, true)
    if turn and turn.team == worm.team then return end
    turn = { team = worm.team, level = level, fired = 0, weapons = wa.random(1, MAX_WEAPONS) }
    pause(turn, FPS)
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
    wa.log(string.format("CPU teams: team %d aims weapon %d of %d from %d, at %d enemies",
      t.team, t.fired + 1, t.weapons, #weapons, #enemies))
  end

  local function consider(t, plan)
    if plan and plan.score > 0 and (not t.best or plan.score > t.best.score) then t.best = plan end
  end

  -- A plan for weapon `id` when it isn't aimed by a path: a gun, strike,
  -- drop or melee hit at the target, or nil. A strike with land over the
  -- target is kept as the search's blind one instead.
  local function direct(id, kind, data, worm, target, s)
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
      if friend_near(s.worms, worm, target, 60) then return nil end
      local plan = { facing = facing, aim = 0, hold = 1, score = 30, click = true, x = target.x, y = target.y }
      s.env.traces = s.env.traces + 1
      if wa.land.trace(target.x, wa.world.sky(), target.x, target.y - 12) then
        -- Land over the target: no clear shot, but one to fire should
        -- nothing else have one (it digs, and some strikes go through).
        plan.weapon, plan.target = id, target
        s.blind = s.blind or plan
        return nil
      end
      return plan
    elseif kind == "drop" or kind == "melee" then
      local reach = kind == "drop" and DROP_REACH or MELEE_REACH
      if math.abs(dx) > reach.x or math.abs(dy) > reach.y then return nil end
      return { facing = facing, aim = 0, hold = 1, score = kind == "drop" and 40 or 30, x = target.x, y = target.y }
    end
    return nil
  end

  -- Spend this frame's traces on the search; true once a weapon has a shot
  -- (the shuffled order picks it, not the score) or nothing more to try.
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
          local plan = aim.evaluate(shot, s.env, worm, target, case, land_hit)
          if plan then
            plan.score = blast_score(s.worms, worm.alliance, plan.x, plan.y, shot.power)
            plan.weapon, plan.target = id, target
            consider(t, plan)
          end
          s.c = s.c + 1
        else
          s.e, s.c = s.e + 1, 1
          if s.e > math.min(TARGETS, #s.enemies) then
            s.w, s.e = s.w + 1, 1
            if t.best then return true end
          end
        end
      else
        local plan = direct(id, kind, data, worm, target, s)
        if plan then
          plan.weapon, plan.target = id, target
          consider(t, plan)
        end
        s.e = s.e + 1
        if s.e > math.min(TARGETS, #s.enemies) then
          s.w, s.e = s.w + 1, 1
          if t.best then return true end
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

  -- Plays the plan as a player would, a frame at a time: turn and pick the
  -- weapon, let WA put the last one away and take this one out, aim, let
  -- the crosshair swing round, fire. "between" once the weapon is fired
  -- (all its shots, for one of several) or can't be.
  local function act_step(t, worm)
    local p = t.plan
    if t.wait > 0 then
      t.wait = t.wait - 1
      return
    end
    if t.stage == "pick" then
      worm.facing = p.facing
      -- As a player picks: WA puts the last weapon away (the rope the turn
      -- starts with), takes this one out and shows its name.
      if worm:equip(p.weapon, { instant = false }) == 0 then
        -- WA takes no pick while a blast settles (the worm's own, with
        -- "loss of control doesn't end turn"): asked again every frame. A
        -- worm knocked about meanwhile is aimed afresh once it stands.
        t.tries = t.tries + 1
        if t.tries == 2 * FPS then
          wa.log("CPU teams: " .. p.weapon .. " waits for WA to take a pick")
        end
        if not READY[worm.state] then
          pause(t, 0)
        elseif wa.world.turn_clock() < LOW_CLOCK / 2 then
          wa.log("CPU teams: " .. p.weapon .. " can't be selected now")
          t.phase = "between"
        end
        return
      end
      t.stage, t.wait = "aim", DRAW
    elseif t.stage == "aim" then
      worm.facing = p.facing
      worm:input{ aim = p.aim, fuse = p.fuse }
      local click = worm.click
      if click == "strike" or click == "homing" or p.click then
        worm:input{ click = { x = p.target.x, y = p.target.y } }
      end
      t.stage, t.wait = "press", SWING
    elseif t.stage == "press" then
      worm:input{ fire = "press" }
      t.stage, t.wait = "release", p.hold - 1
    elseif t.stage == "release" then
      worm:input{ fire = "release" }
      t.presses = t.presses + 1
      t.stage, t.wait = "again", 40
    elseif t.stage == "again" then
      -- A weapon of several shots (the Shotgun) waits for the next; WA
      -- refuses a new pick mid-use, so it is aimed and fired again.
      local used, shots = worm.shots_used or 0, worm.shots or 1
      if used > 0 and used < shots and t.presses < 8 and not SHOOTING[worm.state] then
        t.stage = "aim"
      else
        t.phase = "between"
      end
    end
  end

  local function act(t, plan)
    t.plan, t.phase, t.stage, t.wait, t.tries, t.presses = plan, "act", "pick", 0, 0, 0
  end

  -- The turn is over: Skip Go when the team has it, else the clock runs out.
  local function pass(t, worm)
    wa.log(string.format("CPU teams: team %d passes after %d of %d weapons", t.team, t.fired, t.weapons))
    if worm:ammo("stock.skip_go") ~= 0 then
      act(t, { weapon = "stock.skip_go", facing = worm.facing, aim = 0, hold = 1, target = worm })
      t.passing = true
    else
      wa.world.set_turn_clock(0)
      t.phase = "done"
    end
  end

  wa.on.frame(function()
    local t = turn
    if not t or t.phase == "done" then return end
    local worm = the_worm(t)
    if not worm then return end

    if t.phase == "wait" then
      t.frames = t.frames + 1
      t.calm = READY[worm.state] and t.calm + 1 or 0
      local hurry = wa.world.turn_clock() < LOW_CLOCK
      if (t.frames < t.wait and not hurry) or t.calm < CALM then return end
      if t.fired >= t.weapons then pass(t, worm) else start_search(t, worm) end
      return
    end

    if t.phase == "think" then
      if not search_step(t, worm) then return end
      local blind = not t.best and t.search.blind
      if blind then
        -- No clear shot anywhere: the first strike in the shuffled order
        -- at its enemy, through the land over it, rather than no weapon.
        t.best = blind
        wa.log(string.format("CPU teams: team %d has no clear shot, strikes through the land", t.team))
      elseif not t.best then
        wa.log(string.format("CPU teams: team %d found no shot", t.team))
        pass(t, worm)
        return
      end
      act(t, t.best)
      with_noise(t, t.plan)
      wa.log(string.format("CPU teams: team %d fires %s at (%d, %d), score %.0f",
        t.team, t.plan.weapon, math.floor(t.plan.x), math.floor(t.plan.y), t.plan.score))
      return
    end

    if t.phase == "act" then act_step(t, worm) end

    if t.phase == "between" then
      if t.passing then
        t.phase = "done"
        return
      end
      -- With the scheme's "shot doesn't end turn" the turn goes on to the
      -- next weapon; without it WA ends the turn and this is never reached.
      t.fired = t.fired + 1
      pause(t, wa.random(GAP.min, GAP.max))
    end
  end)
end
