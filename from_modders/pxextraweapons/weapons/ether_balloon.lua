local holds = require("wf-lib/holds")
local sb = require("wf-lib/wfws_sprite_builder")

return {
  defaults = {
    ammo = { round_start = 3 },
    after_use = "retreat",
  },

  install = function(ctx)
    wa.weapons.replace{
      name = "Ether Balloon",
      wep = "weps/ether_balloon/Ether_Balloon_wep.wep",
      panel_icon = "sprites/ether_balloon/icon.png",
      sprites = { "sprites/ether_balloon/hold.png", "sprites/ether_balloon/missile.png" },
      missile = {
        gravity_pct = -15,
        fuse = 0,
        countdown = 5000,
        sprite = 0,
        animation = 0,
        random_motion = 0,
      },
      fires = {
        launch_power_pct = 15,
      },
      worm_sprites = holds.PX_POSTURE,
      hold = {
        sheet = "sprites/ether_balloon/hold.png",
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
      sheet = "sprites/ether_balloon/missile.png",
      anim = "track",
      cyclical = 16,
      pingpong = true,
    })
  end,
}
