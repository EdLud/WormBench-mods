local holds = require("wf-lib/holds")
local sb = require("wf-lib/wfws_sprite_builder")

return {
  defaults = {
    ammo = { round_start = 3 },
    after_use = "retreat",
  },

  install = function(ctx)
    wa.weapons.replace{
      name = "Cluster Frag",
      wep = "weps/cluster_frag/Cluster_Frag_wep.wep",
      panel_icon = "sprites/cluster_frag/icon.png",
      sprites = { "sprites/cluster_frag/hold.png", "sprites/cluster_frag/bit_flight.png" },
      missile = {
        sprite = 0,
        animation = 0,
        trail = {
          sprite = "sprites/cluster_frag/trail.png",
          power = 10,
          speed = 250,
          bubbles_per_second = 12.5,
        },
      },
      clusters = {
        bit = {
          sprite = 34464,
          sprite_count = 1,
          trail = {
            sprite = "sprites/cluster_frag/trail.png",
          },
        },
      },
      worm_sprites = holds.PX_POSTURE,
      hold = {
        sheet = "sprites/cluster_frag/hold.png",
        weap_radius = 5,
        weap_rotation = 0.5,
        weap_radial_rotation = 1,
        weap_scale = 1,
        hand = holds.PX_HANDS[2],
        hand_type = 2,
        hand_radius = 10,
        hand_rotation = 1,
        hand_radial_rotation = -0.9,
        hand_size = 60,
        thrown = true,
      },
    }
    sb.flight(ctx, {
      weapon = ctx.id,
      sheet = "sprites/cluster_frag/hold.png",
      anim = "rotation",
      bits = {
        sheet = "sprites/cluster_frag/bit_flight.png",
        anim = "track",
        cyclical = 32,
      },
    })
  end,
}
