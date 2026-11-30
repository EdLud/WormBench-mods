return {
  defaults = {
    ammo = { round_start = 3 },
    after_use = "retreat",
  },

  install = function(ctx)
    wa.weapons.replace{
      name = "Remote Roller Strike",
      wep = "weps/remote_roller_strike/Remote_Roller_Strike_wep.wep",
      panel_icon = "sprites/remote_roller_strike/icon.png",
      cluster_sprite = "sprites/remote_roller_strike/bit.png",
      sprite = "sprites/remote_roller_strike/body.png",
      plane = "sprites/remote_roller_strike/plane.png",
      missile = {
        ends_on_contact = { water = true },
        trail = {
          sprite = "sprites/remote_roller_strike/trail.png",
          power = 15,
          speed = 50,
          bubbles_per_second = 12.5,
        },
        impact_particles = false,
        burst = "clusters",
      },
      clusters = {
        bit = {
          sprite = 0,
          animation = 0,
          trail = {
            sprite = "sprites/remote_roller_strike/trail.png",
            power = 15,
            speed = 50,
          },
        },
      },
    }
  end,
}
