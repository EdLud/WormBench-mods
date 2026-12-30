local holds = require("wf-lib/holds")

return {
  defaults = {
    ammo = { round_start = 3 },
    after_use = "retreat",
  },

  install = function(ctx)
    wa.weapons.replace{
      name = "Trollface",
      copy_from = "stock.mortar",
      panel_icon = "sprites/trollface/icon.png",
      cluster_sprite = "sprites/trollface/body.png",
      sprite = "sprites/trollface/body.png",
      sprites = { "sprites/trollface/hold.png" },
      handling = {
        remember_selection = true,
        available_in_caves = true,
        ends_turn = true,
        retreat = 5000,
      },
      missile = {
        explosion = {
          power = 30,
          variation = 15,
        },
        fuse = 8000,
        sprite = 34464,
        animation = 1,
        random_motion = 400,
        ends_on_contact = {  },
        trail = {
          sprite = 131,
          power = 0,
          speed = 100,
          bubbles_per_second = 12.5,
        },
        bounce = {
          bounciness = 80,
          terrain_keep_speed_pct = 100,
          max_bounces = 15,
          sound = 154,
          explosion = {
            push_pct = 30,
            power = 30,
            variation = 15,
          },
          hits = { land = true, worms_normal = true, worms_acting = true, worms_jumping = true, worms_roping = true, worms_frozen = true, mines = true, crates = true, donor_cards = true, missiles = true, objects = true, water = true },
        },
        burst = "clusters",
      },
      clusters = {
        count = 1,
        angle = 0,
        spread = 0,
        power_variation_pct = 0,
        bit = {
          sprite = 34464,
          animation = 1,
          trail = {
            sprite = 131,
            power = 0,
          },
          explosion = {
            power = 30,
            variation = 15,
          },
          gravity_pct = 500,
          ends_on_contact = {  },
          bounce = {
            bounciness = 40,
            terrain_keep_speed_pct = 100,
            sound = 154,
            max_bounces = 5,
            explosion = {
              power = 25,
              push_pct = 25,
            },
            hits = { land = true, worms_normal = true, worms_acting = true, worms_jumping = true, worms_roping = true, worms_frozen = true, mines = true, crates = true, donor_cards = true, objects = true, water = true },
          },
        },
      },
      fires = {
        launch_power_pct = 40,
      },
      worm_sprites = holds.PX_POSTURE,
      hold = {
        sheet = "sprites/trollface/hold.png",
        weap_radius = 12,
        weap_rotation = -1,
        weap_radial_rotation = 0.9,
        weap_scale = 1,
        hand = holds.PX_HANDS[1],
        hand_type = 1,
        hand_radius = 24,
        hand_rotation = 1,
        hand_radial_rotation = 1,
        hand_size = 60,
        hand_scale = 0.8,
        keep_while_firing = true,
        put_away = true,
      },
    }
  end,
}
