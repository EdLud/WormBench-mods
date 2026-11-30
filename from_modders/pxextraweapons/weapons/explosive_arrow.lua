local holds = require("wf-lib/holds")
local sb = require("wf-lib/wfws_sprite_builder")

return {
  defaults = {
    ammo = { round_start = 3 },
    after_use = "retreat",
  },

  install = function(ctx)
    wa.weapons.replace{
      name = "Explosive Arrow",
      wep = "weps/explosive_arrow/Explosive_Arrow.wep",
      panel_icon = "sprites/explosive_arrow/icon.png",
      sprites = { "sprites/explosive_arrow/hold.png", "sprites/explosive_arrow/missile.png" },
      missile = {
        sprite = 0,
        animation = 0,
        trail = {
          sprite = "sprites/cluster_frag/trail.png",
          power = 25,
          speed = 235,
          bubbles_per_second = 12.5,
        },
      },
      worm_sprites = holds.PX_POSTURE,
      hold = {
        sheet = "sprites/explosive_arrow/hold.png",
        weap_radius = -1,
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
      sheet = "sprites/explosive_arrow/missile.png",
      anim = "track",
    })
  end,
}
