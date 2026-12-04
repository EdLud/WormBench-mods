local holds = require("wf-lib/holds")
local sb = require("wf-lib/wfws_sprite_builder")

return {
  defaults = {
    ammo = { round_start = 3 },
    after_use = "retreat",
  },

  install = function(ctx)
    wa.weapons.replace{
      name = "Homing Arrow",
      wep = "weps/homing_arrow/Homing_Arrow.wep",
      panel_icon = "sprites/homing_arrow/icon.png",
      sprites = { "sprites/homing_arrow/hold.png", "sprites/explosive_arrow/missile.png", "sprites/homing_arrow/trail_main.png" },
      missile = {
        sprite = 0,
        animation = 0,
        trail = { sprite = 0 },
        homing = {
          kind = "lock",
          arm = 500,
          time = 2000,
          sprite = 0,
          animation = 0,
          trail = {
            sprite = 0,
          },
        },
      },
      worm_sprites = holds.PX_POSTURE,
      hold = {
        sheet = "sprites/homing_arrow/hold.png",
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
      sheet = "sprites/explosive_arrow/missile.png",
      anim = "track",
      trail = {
        sheet = "sprites/homing_arrow/trail_main.png",
        cell_w = 20, cell_h = 20, frames = 8,
        play_mode = "lifetime", fps = 15,
        power = 25, speed = 235, bubbles = 0,
        life = 24, life_jitter = 0,
        scale_start = 1, scale_end = 0.15,
        alpha_start = 0.9, alpha_end = 0,
        rotate = "random", spin_min = 0, spin_max = 0,
        gravity = -0.04, drag = 0.94,
        spread = 28, jitter = 0, inherit_vel = 0.15,
        offset_x = 0, offset_y = -6,
        r = 255, g = 255, b = 255,
        rainbow = false,
        hide_native_trail = true,
        blend = "alpha", depth = wa.depth.EFFECTS,
        max_particles = 160,
      },
    })
  end,
}
