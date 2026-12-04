return {
  defaults = {
    ammo = { round_start = -1 },
    after_use = "retreat",
  },

  install = function(ctx)
    wa.weapons.replace{
      name = "GravNade",
      wep = "weps/gravnade/GravNade_wep.wep",
      panel_icon = "sprites/gravnade/icon.png",
      missile = {
        gravity_pct = 200,
      },
    }
  end,
}
