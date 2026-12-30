local holds = require("wf-lib/holds")
local scripts = require("wf-lib/wfws_scripts")

return {
  defaults = {
    ammo = { round_start = 3 },
    after_use = "retreat",
  },

  install = function(ctx)
    wa.weapons.replace{
      name = "Battering Ram",
      copy_from = "stock.cluster_bomb",
      panel_icon = "sprites/battering_ram/icon.png",
      cluster_sprite = "sprites/battering_ram/bit.png",
      sprite = "sprites/battering_ram/body.png",
      sprites = { "sprites/battering_ram/hold.png" },
      handling = {
        remember_selection = true,
        available_in_caves = true,
        ends_turn = true,
      },
      missile = {
        explosion = {
          power = 65,
          push_pct = 110,
          bias = 40,
        },
        fuse = 20000,
        explode_on_space = true,
        sprite = 34464,
        animation = 6,
        random_motion = 25,
        alarm_worms = false,
        ends_on_contact = { water = true },
        trail = {
          sprite = 80,
          power = 20,
          speed = 90,
          bubbles_per_second = 12.5,
        },
        flight_sound = 50,
        action = "roam",
        roam = {
          walk_speed = 3,
          step_height = 10,
          terrain_offset = -10,
          hits = { land = true, worms_frozen = true, crates = true, donor_cards = true, objects = true, water = true, worms = true },
          flight_hits = { land = true, worms_frozen = true, crates = true, donor_cards = true, objects = true, water = true, worms_frozen_moving = true, worms = true },
          edge_jump = {
            angle_deg = 48,
            speed = 5.52,
            sound = 50,
          },
          jump = {
            angle_deg = 60,
            speed = 4.8,
            sound = 50,
          },
          gas = {
            start_delay_ms = 0,
            poison_power = 0,
            animal_sprite = 0,
          },
        },
        burst = "clusters",
      },
      clusters = {
        count = 1,
        spread = 90,
        launch_power_pct = 60,
        power_variation_pct = 100,
        bit = {
          sprite = 34464,
          trail = {
            sprite = 131,
            speed = 240,
          },
          explosion = {
            power = 0,
            push_pct = 0,
          },
          gravity_pct = 150,
          fuse = 2000,
          explosion_sound = {
            enabled = true,
            sound = 115,
            before = 1,
          },
          ends_on_contact = { water = true },
          bounce = {
            bounciness = 30,
            terrain_keep_speed_pct = 101,
            sound = 108,
            contact_sides = 0,
            max_bounces = 200,
            hits = { land = true, worms_normal = true, worms_acting = true, worms_frozen = true, crates = true, donor_cards = true, objects = true, water = true },
          },
        },
      },
      fires = {
        subtype = 0,
        launch_power_pct = 5,
      },
      worm_sprites = holds.PX_POSTURE,
      hold = {
        sheet = "sprites/battering_ram/hold.png",
        weap_radius = -11,
        weap_rotation = 0.5,
        weap_radial_rotation = 0,
        weap_scale = 1,
        frames = 8,
        anim_speed = 1.4167,
        hand = holds.PX_HANDS[1],
        hand_type = 1,
        hand_radius = -18,
        hand_rotation = 5,
        hand_radial_rotation = 0,
        hand_size = 60,
        hand_scale = 1.1,
        thrown = true,
      },
    }
    -- Contact aura (`wf-lib/wfws_scripts`): damages and shoves nearby targets.
    scripts.contact_aura{
      weapon = ctx.id,
      target = "main",
      radius = 10,
      damage = 0,
      push = 2.32,
      lift = 0.4,
      interval = 2,
      hit_cooldown = 1,
      oil = false,
    }

  end,
}
