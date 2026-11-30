local holds = require("wf-lib/holds")
local sb = require("wf-lib/wfws_sprite_builder")

return {
  defaults = {
    ammo = { round_start = 3 },
    after_use = "retreat",
  },

  install = function(ctx)
    wa.weapons.replace{
      name = "Hand Grenade",
      wep = "weps/hand_grenade/hand_grenade_WEAP.wep",
      panel_icon = "sprites/hand_grenade/icon.png",
      sprites = { "sprites/hand_grenade/hold.png" },
      missile = {
        sprite = 0,
        animation = 0,
        trail = { sprite = 0 },
      },
      worm_sprites = holds.PX_POSTURE,
      hold = {
        sheet = "sprites/hand_grenade/hold.png",
        weap_radius = 6,
        weap_rotation = 0.333333,
        weap_radial_rotation = -0.84,
        weap_scale = 0.85,
        hand = holds.PX_HANDS[2],
        hand_type = 2,
        hand_radius = 10,
        hand_rotation = 1,
        hand_radial_rotation = 1,
        hand_size = 60,
        thrown = true,
      },
    }
    sb.flight(ctx, {
      weapon = ctx.id,
      sheet = "sprites/hand_grenade/hold.png",
      anim = "rotation",
    })
  end,
}
