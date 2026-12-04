-- Die: with Ctrl held, the worm dies at once, a worm at 0 HP; its death ends the turn.
-- Project X's Die (weapon_die), with script_safe_kamikaze's Ctrl.

local ID = "px.die"

local weapon = {
  definition = {
    copy_from = "stock.double_turn_time",
    name = "Die",
    panel_icon = "sprites/die/icon.png",
    handling = { remember_selection = false, ends_turn = false, retreat = 3000 },
    utility = { effect = "scripted" },
  },
  requires = { "lib/turn_controls" },
}

function weapon.setup()
  require("lib/turn_controls").register(ID, {
    -- Project X set the health to 0 and the worm into WA's death. Here a hit for all its
    -- health and worm:die: WA's death, blast and grave, and "loses turn by dying"
    -- (a replay test, 2026-12-04). Without Ctrl, nothing (script_safe_kamikaze; the
    -- Kamikaze Rocket's rule).
    fire = function(worm)
      if worm.hp <= 0 or worm.state == "dying" then return "eat" end -- dying already
      if not wa.world.keys().ctrl then
        require("lib/weapon_hint").notice(worm, "Hold Ctrl and press Space\nto use Die.")
        return "eat"
      end
      worm:ammo(ID, -1)
      worm:hit({ amount = worm.hp, react = false })
      worm:die()
      return "eat"
    end,
    hint = function() return "Ctrl + Space: die" end,
  })
  require("lib/turn_controls").setup()
end

return weapon
