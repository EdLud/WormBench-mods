-- Kill the King: the attackers must destroy the defenders' King before their time runs out.
-- The map places the Kings (px.king objects, lib/king.lua); each King names its defenders and
-- attackers by colour and holds the attack time. A colour whose King falls surrenders, and so
-- does a colour whose attack time runs out.

local SOUND_MINUTE = "sounds/kill_the_king/1_minute_remains.wav"
local SOUND_30 = "sounds/kill_the_king/30_seconds_remain.wav"

local MS_PER_FRAME = 20
local FACING = { left = -1, right = 1 }
-- The King's colour choices, as worm.alliance (PX picks the sides by colour, not by team).
local COLOUR = { Red = 0, Blue = 1, Green = 2, Yellow = 3, Purple = 4, Cyan = 5 }
local NAME = { [0] = "Red", "Blue", "Green", "Yellow", "Purple", "Cyan" }
local CLEANED = { mine = true, oil = true, crate = true }

return function(ctx)
  local function option(key, fallback)
    local value = ctx and ctx.option and ctx.option(key)
    if value == nil then return fallback end
    return value
  end
  local show_timer = option("show_timer", true)
  local show_king_hp = option("show_king_hp", true)

  local objects = wa.map.objects("px.king")
  if #objects == 0 then
    wa.log("Kill the King: the map places no King, so there's nothing to defend")
    return
  end

  local king = require("lib/king")
  king.install()
  wa.assets.load({ sounds = { SOUND_MINUTE, SOUND_30 } })

  -- One clock per attacking colour, from the first King it attacks.
  local clocks, order = {}, {}
  for _, o in ipairs(objects) do
    local p = o.params
    local attackers, defenders = COLOUR[p.attackers], COLOUR[p.defenders]
    if attackers == defenders then
      wa.log(string.format("Kill the King: %s attacks its own King %s; it plays without a clock", p.attackers, o.name))
    elseif not clocks[attackers] then
      clocks[attackers] = {
        ms = p.attack_seconds * 1000,
        gain = p.timer_mode == "Defenders add time" and p.defender_gain_ms or 0,
        defenders = { [defenders] = true },
      }
      order[#order + 1] = attackers
    else
      local c = clocks[attackers]
      c.defenders[defenders] = true
      if c.ms ~= p.attack_seconds * 1000 then
        wa.log(string.format("Kill the King: %s's time comes from its first King; %s's %d s is left out",
          p.attackers, o.name, p.attack_seconds))
      end
    end
  end

  local out = {}          -- colours that surrendered
  local lost = {}         -- text lines: who lost and why
  local turn_worm, last_clock = nil, nil
  local placed = false

  local function surrender(alliance, reason)
    if out[alliance] then return end
    out[alliance] = true
    local line = string.format("%s loses: %s", NAME[alliance], reason)
    lost[#lost + 1] = line
    wa.log("Kill the King: " .. line)
    local teams = {}
    for _, w in ipairs(wa.worms.all()) do
      if w.alliance == alliance then teams[w.team] = true end
    end
    for _, team in ipairs(wa.sorted(teams)) do wa.teams.surrender(team) end
  end

  king.on_fall(function(k, cause)
    surrender(k.alliance, string.format("its King %s", cause == "drowned" and "drowned" or "was destroyed"))
  end)

  -- Project X's ObjectCleaner: no mines, oil drums or crates near a King at the start.
  local function clean(o)
    local radius = o.params.clear_radius
    if radius <= 0 or not wa.world.electrical_nearby then return end
    for _, obj in ipairs(wa.world.electrical_nearby(o.x, o.y, radius, false)) do
      if CLEANED[obj.kind] and obj.remove then pcall(obj.remove, obj) end
    end
  end

  local function place()
    local middle = wa.world.size().w / 2
    local playing = {}
    for _, w in ipairs(wa.worms.all()) do playing[w.alliance] = true end
    for _, o in ipairs(objects) do
      local p = o.params
      for _, side in ipairs({ p.defenders, p.attackers }) do
        if not playing[COLOUR[side]] then
          wa.log(string.format("Kill the King: no %s team plays, so %s's %s side is empty", side, o.name, side))
        end
      end
      clean(o)
      king.spawn({
        name = o.name, x = o.x, y = o.y, alliance = COLOUR[p.defenders], health = p.health,
        facing = FACING[p.facing] or (o.x < middle and 1 or -1),
      })
    end
  end

  -- PX's IsTimerActive: the clock counts only while WA's turn clock runs.
  local function tick()
    local clock = turn_worm and wa.world.turn_clock()
    local running = clock ~= nil and last_clock ~= nil and clock < last_clock
    last_clock = clock
    if not running then return end
    local side = turn_worm.alliance
    local c = clocks[side]
    if c and not out[side] then
      local before = c.ms
      c.ms = math.max(0, c.ms - MS_PER_FRAME)
      if before > 60000 and c.ms <= 60000 then wa.sound.play(turn_worm, SOUND_MINUTE) end
      if before > 30000 and c.ms <= 30000 then wa.sound.play(turn_worm, SOUND_30) end
      if c.ms == 0 then surrender(side, "its attack time ran out") end
      return
    end
    for _, attackers in ipairs(order) do
      local other = clocks[attackers]
      if other.gain > 0 and other.defenders[side] and not out[attackers] then
        other.ms = other.ms + other.gain
      end
    end
  end

  wa.on.turn_start(function(event)
    turn_worm, last_clock = event.worm, nil
    if not placed then
      placed = true
      place()
    end
  end)
  wa.on.turn_end(function() turn_worm, last_clock = nil, nil end)

  wa.on.frame(function()
    if not placed then return end
    king.frame()
    tick()
  end)

  local function clock_text(ms)
    local seconds = ms // 1000
    return string.format("%02d:%02d", seconds // 60, seconds % 60)
  end

  wa.on.hud(function()
    if not placed then return end
    if show_timer then
      for _, attackers in ipairs(order) do
        if not out[attackers] then
          wa.hud.line(string.format("%s's attack time: %s", NAME[attackers], clock_text(clocks[attackers].ms)))
        end
      end
    end
    if show_king_hp then
      for _, k in ipairs(king.all()) do
        if k.alive then
          wa.hud.line(string.format("%s King: %d/%d", NAME[k.alliance], k.health, k.max))
        end
      end
    end
    for _, line in ipairs(lost) do wa.hud.line(line) end
  end)
end
