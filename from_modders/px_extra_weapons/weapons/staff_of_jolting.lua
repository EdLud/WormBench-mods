local holds = require("wf-lib/holds")
local sb = require("wf-lib/wfws_sprite_builder")

return {
  defaults = {
    ammo = { round_start = 3 },
    after_use = "retreat",
  },

  install = function(ctx)
    wa.weapons.replace{
      name = "Staff of Jolting",
      wep = "weps/staff_of_jolting/Staff_of_Jolting_wep.wep",
      panel_icon = "sprites/staff_of_jolting/icon.png",
      sprites = { "sprites/staff_of_jolting/hold.png", "sprites/staff_of_jolting/missile.png", "sprites/staff_of_jolting/bit_flight.png" },
      missile = {
        sprite = 0,
        animation = 0,
        trail = {
          sprite = "sprites/staff_of_jolting/trail.png",
          power = 40,
          speed = 200,
          bubbles_per_second = 12.5,
        },
      },
      clusters = {
        bit = {
          sprite = 34464,
          sprite_count = 1,
          trail = {
            sprite = "sprites/staff_of_jolting/bit_trail.png",
          },
        },
      },
      worm_sprites = holds.PX_POSTURE,
      hold = {
        sheet = "sprites/staff_of_jolting/hold.png",
        weap_radius = 0,
        weap_rotation = 1,
        weap_radial_rotation = 1,
        weap_scale = 1,
        frames = 6,
        anim_speed = 1.6667,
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
      sheet = "sprites/staff_of_jolting/missile.png",
      anim = "track",
      cyclical = 20,
      bits = {
        sheet = "sprites/staff_of_jolting/bit_flight.png",
        anim = "track",
        cyclical = 4,
        pingpong = true,
      },
    })
  end,
}
