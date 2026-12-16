-- Medkit: heals the worm and cures its poison.
-- Project X's Medkit 25 (utility_all_medkits).

local ID = "px.medkit"
local ART = "sprites/medkit/"

local weapon = {
  definition = {
    copy_from = "stock.double_turn_time",
    name = "Medkit",
    panel_icon = ART .. "icon.png",
    handling = { remember_selection = false, ends_turn = false, retreat = 3000 },
    utility = { effect = "scripted" },
  },
  requires = { "lib/turn_controls" },
}

local health = 25 -- the `health` option

function weapon.setup()
  require("lib/turn_controls").register(ID, {
    -- WA fires the utility itself: its ammo, delay and after-use.
    -- Project X added the health and cleared the poison of this worm alone. The worm
    -- says "Collect" in its team's voice, as WA has it on a health crate (0x50176F).
    fire = function(worm)
      worm:heal(health)
      worm:cure{ animation = true }
      wa.sound.play(worm, "speech/Collect")
    end,
  })
  require("lib/turn_controls").setup()
end

function weapon.configure(ctx)
  health = ctx.option("health") or 25
end

return weapon
