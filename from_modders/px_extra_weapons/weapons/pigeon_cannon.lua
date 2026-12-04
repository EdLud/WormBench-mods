local holds = require("wf-lib/holds")
local sb = require("wf-lib/wfws_sprite_builder")

return {
  defaults = {
    ammo = { round_start = 3 },
    after_use = "retreat",
  },

  install = function(ctx)
    wa.weapons.replace{
      name = "Pigeon Cannon",
      wep = "weps/pigeon_cannon/Pigeon_Cannon_wep.wep",
      panel_icon = "sprites/pigeon_cannon/icon.png",
      sprites = { "sprites/pigeon_cannon/hold.png", "sprites/pigeon_cannon/missile.png" },
      missile = {
        sprite = 0,
        animation = 0,
        trail = {
          sprite = "sprites/pigeon_cannon/trail.png",
          power = 30,
          speed = 180,
          bubbles_per_second = 12.5,
        },
      },
      worm_sprites = holds.PX_POSTURE,
      hold = {
        sheet = "sprites/pigeon_cannon/hold.png",
        weap_radius = 0,
        weap_rotation = 1,
        weap_radial_rotation = 1,
        weap_scale = 1,
        frames = 4,
        anim_speed = 2.5,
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
      sheet = "sprites/pigeon_cannon/missile.png",
      anim = "track",
      cyclical = 4,
    })
  end,
}
