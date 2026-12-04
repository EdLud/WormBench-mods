return {
  defaults = {
    ammo = { round_start = 3 },
    after_use = "retreat",
  },

  install = function(ctx)
    wa.weapons.replace{
      name = "Multi-Bolt Strike",
      wep = "weps/multi-bolt_strike/Multi-Bolt_Strike.wep",
      panel_icon = "sprites/multi-bolt_strike/icon.png",
      cluster_sprite = "sprites/arrow_strike/body.png",
      sprite = "sprites/multi-bolt_strike/body.png",
      missile = {
        trail = {
          sprite = "sprites/multi-bolt_strike/trail.png",
          power = 30,
          speed = 300,
          bubbles_per_second = 12.5,
        },
      },
      clusters = {
        bit = {
          trail = {
            sprite = "sprites/rebounder/trail.png",
          },
        },
      },
    }
  end,
}
