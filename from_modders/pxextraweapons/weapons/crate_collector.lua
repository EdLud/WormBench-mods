local holds = require("wf-lib/holds")
local sb = require("wf-lib/wfws_sprite_builder")

return {
  defaults = {
    ammo = { round_start = 3 },
    after_use = "retreat",
  },

  install = function(ctx)
    wa.weapons.replace{
      name = "Crate Collector",
      wep = "weps/crate_collector/Crate_Collector_wep.wep",
      panel_icon = "sprites/crate_collector/icon.png",
      sprites = { "sprites/crate_collector/hold.png", "sprites/crate_collector/missile.png" },
      missile = {
        sprite = 0,
        animation = 0,
      },
      sheep = {
        flight_1 = 0,
        flight_2 = 0,
      },
      worm_sprites = holds.PX_POSTURE,
      hold = {
        sheet = "sprites/crate_collector/hold.png",
        weap_radius = 1,
        weap_rotation = 1,
        weap_radial_rotation = 1,
        weap_scale = 0.85,
        frames = 24,
        anim_speed = 0.6667,
        hand = holds.PX_HANDS[2],
        hand_type = 2,
        hand_radius = 10,
        hand_rotation = 1,
        hand_radial_rotation = -0.79,
        hand_size = 60,
        thrown = true,
      },
    }
    sb.flight(ctx, {
      weapon = ctx.id,
      sheet = "sprites/crate_collector/missile.png",
      anim = "roam",
      cyclical = 24,
      scale = 0.85,
      mirror = false,
    })
  end,
}
