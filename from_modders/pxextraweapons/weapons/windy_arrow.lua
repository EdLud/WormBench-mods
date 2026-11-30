local holds = require("wf-lib/holds")
local sb = require("wf-lib/wfws_sprite_builder")

return {
  defaults = {
    ammo = { round_start = 3 },
    after_use = "retreat",
  },

  install = function(ctx)
    wa.weapons.replace{
      name = "Windy Arrow",
      wep = "weps/windy_arrow/Windy_Arrow.wep",
      panel_icon = "sprites/windy_arrow/icon.png",
      sprites = { "sprites/windy_arrow/hold.png", "sprites/windy_arrow/missile.png" },
      missile = {
        sprite = 0,
        animation = 0,
        trail = {
          sprite = "sprites/homing_arrow/trail_main.png",
          power = 25,
          speed = 300,
          bubbles_per_second = 12.5,
        },
      },
      worm_sprites = holds.PX_POSTURE,
      hold = {
        sheet = "sprites/windy_arrow/hold.png",
        weap_radius = 0,
        weap_rotation = 1,
        weap_radial_rotation = 1,
        weap_scale = 1,
        frames = 8,
        anim_speed = 1.25,
        hand = holds.PX_HANDS[2],
        hand_type = 2,
        hand_radius = 0.01,
        hand_rotation = 1,
        hand_radial_rotation = 1,
        hand_size = 60,
        draw_hand = false,
        thrown = true,
      },
    }
    sb.flight(ctx, {
      weapon = ctx.id,
      sheet = "sprites/windy_arrow/missile.png",
      anim = "track",
      cyclical = 8,
      pingpong = true,
    })
  end,
}
