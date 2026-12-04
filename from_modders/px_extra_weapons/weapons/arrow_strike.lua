return {
  defaults = {
    ammo = { round_start = 1 },
    after_use = "retreat",
  },

  install = function(ctx)
    wa.weapons.replace{
      name = "Exp. Arrow Strike",
      wep = "weps/arrow_strike/Exp._Arrow_Strike.wep",
      panel_icon = "sprites/arrow_strike/icon.png",
      sprite = "sprites/arrow_strike/body.png",
      missile = {
        trail = {
          sprite = "sprites/cluster_frag/trail.png",
          power = 20,
          speed = 400,
          bubbles_per_second = 12.5,
        },
      },
    }
  end,
}
