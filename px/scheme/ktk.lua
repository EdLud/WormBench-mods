-- KTK 3.3's rules: one Crate Collector at each turn's start until the attackers have 30 seconds
-- left, and the rules at the first turn and with Shift + T.

local clock = require("lib/ktk_clock")
local rules_window = require("lib/rules_window")

local CRATE_COLLECTOR = "px.extra_weapons.crate_collector"
local REFILL_ABOVE_MS = 30000

local RULES = {
  { "KTK 3.3", color = "purple" },
  { "Attackers (red): destroy opposing team or their king before timer runs out", color = "red" },
  { "Defenders (blue): Keep your king safe, when timer runs out - attackers die.", color = "blue" },
  { "Crate collector each turn - take a crate, but don't waste time.", color = "green" },
  { "Turrets are very valuable, their strategic placement can alter the game at any moment.", color = "yellow" },
}

local ktk = {}

function ktk.install(ctx)
  rules_window.install(RULES)

  if not (ctx.weapons and ctx.weapons[CRATE_COLLECTOR]) then
    wa.log("KTK rules: no Crate Collector on the panel, so none is handed out")
    return
  end
  -- An unused one stays the team's once the refills stop.
  wa.on.turn_start(function(ev)
    local left = clock.left()
    if ev.worm and (left == nil or left > REFILL_ABOVE_MS) then
      ev.worm:ammo(CRATE_COLLECTOR, { set = 1 })
    end
  end)
end

return ktk
