-- Holy War's own scripts (scheme_holy_war): a Holy Hand Grenade for each turn,
-- Girder Starter-Packs gone after four rounds, a Girder each turn after six,
-- random earthquakes after eight, and a Teleport that rests two turns after
-- use. Lines down the top left count down to each of them.

local rules_window = require("lib/rules_window")

local holy_war = {}

local HOLY_GRENADE = "stock.holy_grenade"
local GIRDER = "stock.girder"
local GIRDER_PACK = "stock.girder_pack"
local TELEPORT = "stock.teleport"
local EARTHQUAKE = "stock.earthquake"
local UMBRELLA = "px.umbrella"

-- Rounds are turns ended over the sides at the start (WA's team colours):
-- a side that is wiped out still counts.
local PACKS_GONE = 4 -- rounds after which the Girder Starter-Packs are locked
local GIRDER_AFTER = 6 -- rounds after which each turn's end brings a Girder
local QUAKES_AFTER = 8 -- rounds after which each turn's start can bring an earthquake
local QUAKE_ODDS = 20 -- one turn in this many
local TELEPORT_REST = 2 -- turns
local SWITCH_TRIES = 250 -- frames to try handing the worm its Umbrella after a quake

local WARNING = "sounds/holy_war/quake_warning.wav"

local READY = { standing = true, walking = true, ready = true }

local RULES = {
  { "Holy War", color = "yellow" },
  { "You get a Holy Hand Grenade each turn and can stockpile the ones you don't use.", color = "cyan" },
  { "Every 10-20 seconds the wind changes.", color = "green" },
  { "No blocking!", color = "yellow" },
}

function holy_war.install(ctx)
  local placed = ctx.weapons
  rules_window.install(RULES)
  wa.assets.load({ sounds = { WARNING } })

  local sides = nil -- sides at the first turn
  local turns = 0 -- turns ended
  local in_turn = false
  local current = nil -- the turn's worm, Tab and Select Worm included
  local group = nil -- the turn's ammo row
  local quake = false -- an earthquake waits for the turn clock
  local switch_tries = 0 -- frames left to hand over the Umbrella
  local last_clock = nil

  local function rounds() return sides and turns // sides or 0 end

  -- Turns left until `at` turns have ended, counting the one in play.
  local function turns_to(at)
    local left = at - turns
    return left > 0 and left or nil
  end
  local function in_turns(n) return n == 1 and "1 turn" or n .. " turns" end

  -- The countdowns, for the placed weapons, from the first turn.
  local function status()
    local lines = {}
    if placed[GIRDER_PACK] then
      local left = turns_to(PACKS_GONE * sides)
      lines[#lines + 1] = left and "No Girder Starter-Pack in: " .. in_turns(left) or "Girder Starter-Packs: gone"
    end
    if placed[GIRDER] then
      local left = turns_to(GIRDER_AFTER * sides + 1)
      lines[#lines + 1] = left and "Girder grant in: " .. in_turns(left) or "Girder grant: every turn"
    end
    if placed[TELEPORT] and current and current.hp > 0 then
      local rest = current:delay(TELEPORT)
      lines[#lines + 1] = rest > 0 and "Teleport cooldown: " .. in_turns(rest)
        or rest < 0 and "Teleport cooldown: blocked" or "Teleport cooldown: ready"
    end
    if placed[EARTHQUAKE] then
      local left = turns_to(QUAKES_AFTER * sides)
      lines[#lines + 1] = left and "Random Earthquakes: " .. in_turns(left) or "Random Earthquakes: on"
    end
    return lines
  end

  -- One living worm per ammo row: the rows' ammo and delays are read and
  -- written through any of their worms.
  local function rows()
    local by_group, list = {}, {}
    for _, w in ipairs(wa.worms.all()) do
      if w.hp > 0 and not by_group[w.ammo_group] then
        by_group[w.ammo_group] = w
        list[#list + 1] = w
      end
    end
    return list, by_group
  end

  local function count_sides()
    local seen, n = {}, 0
    for _, w in ipairs(wa.worms.all()) do
      if not seen[w.alliance] then seen[w.alliance], n = true, n + 1 end
    end
    return math.max(n, 1)
  end

  wa.on.turn_start(function(ev)
    if ev.worm then current = ev.worm end
    if in_turn then return end -- a worm switch within the turn
    in_turn = true
    sides = sides or count_sides()
    group = ev.worm and ev.worm.ammo_group
    last_clock = nil
    quake = rounds() >= QUAKES_AFTER and placed[EARTHQUAKE] ~= nil and wa.random(1, QUAKE_ODDS) == 1
  end)

  wa.on.turn_end(function()
    in_turn, quake, switch_tries = false, false, 0
    turns = turns + 1
    local list, by_group = rows()
    local turn_row = group and by_group[group]
    group = nil
    if turn_row and placed[HOLY_GRENADE] then turn_row:ammo(HOLY_GRENADE, 1) end
    if rounds() >= PACKS_GONE and placed[GIRDER_PACK] then
      for _, w in ipairs(list) do
        if w:delay(GIRDER_PACK) ~= -1 then w:delay(GIRDER_PACK, -1) end
      end
    end
    -- From the first turn after GIRDER_AFTER rounds: PX's `loops > 6` waited a round more.
    if turns > GIRDER_AFTER * sides and turn_row and placed[GIRDER] then turn_row:ammo(GIRDER, 1) end
  end)

  -- In the rules window's font and colour, under any other pack's lines.
  if wa.hud and wa.hud.line and wa.on.hud then
    wa.on.hud(function()
      if not sides then return end
      for _, line in ipairs(status()) do wa.hud.line(line, { color = "cyan" }) end
    end)
  end

  -- The quake fires as the turn's worm firing the stock Earthquake, once
  -- the turn clock runs and the worm stands ready; the worm is then handed
  -- its Umbrella.
  local function shake(worm)
    if worm:equip(EARTHQUAKE) == 0 then return false end
    worm:input{ fire = "press" }
    worm:input{ fire = "release" }
    wa.sound.play(worm, WARNING)
    wa.hud.message_top("An earthquake is happening. Brace yourselves!")
    return true
  end

  local last_frame = nil
  wa.on.worm_message(function(worm, msg)
    if msg == wa.msg.WEAPON_RELEASED then
      if worm.turn and worm.weapon == TELEPORT then worm:delay(TELEPORT, TELEPORT_REST) end
      return
    end
    local frame = wa.world.frame()
    if frame == last_frame then return end
    last_frame = frame
    if not in_turn then return end
    local clock = wa.world.turn_clock()
    local running = last_clock ~= nil and clock < last_clock
    last_clock = clock
    local w = current
    if not (w and w.turn and w.hp > 0) then return end
    if quake and running and READY[w.state] then
      if shake(w) then
        quake = false
        switch_tries = placed[UMBRELLA] and SWITCH_TRIES or 0
      end
    elseif switch_tries > 0 then
      switch_tries = switch_tries - 1
      if READY[w.state] and w.weapon ~= UMBRELLA and w:equip(UMBRELLA) ~= 0 then switch_tries = 0 end
    end
  end, { msgs = { wa.msg.FRAME_FINISH, wa.msg.WEAPON_RELEASED } })
end

return holy_war
