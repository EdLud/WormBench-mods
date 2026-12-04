return {
  defaults = {
    ammo = { round_start = 3 },
    after_use = "retreat",
  },

  install = function(ctx)
    wa.weapons.replace{
      name = "WindNade",
      wep = "weps/windnade/WindNade_wep.wep",
      panel_icon = "sprites/windnade/icon.png",
    }
  end,
}
