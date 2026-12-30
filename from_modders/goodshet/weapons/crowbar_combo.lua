local holds = require("wf-lib/holds")
local sb = require("wf-lib/wfws_sprite_builder")

return {
  defaults = {
    ammo = { round_start = -1 },
  },

  install = function(ctx)
    local hold = sb.hold(ctx, {
      sheet = "sprites/crowbar_combo/hold.png",
      weap_radius = 8,
      weap_rotation = 0.444444,
      weap_radial_rotation = 1,
      weap_scale = 2.2,
      hand = holds.PX_HANDS[2],
      hand_type = 2,
      hand_radius = 9,
      hand_rotation = 2,
      hand_radial_rotation = 1,
      hand_size = 60,
      put_away = true,
      weapon = ctx.id,
      cell_w = 15,
      cell_h = 34,
      silent_sheet = "sprites/crowbar_combo/silent.png",
      hand_offset = { x = 5, y = 4 },
      aim_clamp = { up = 40, down = 40 },
      swing = {
        ticks = 84,
        on_fire = true,
        keys = {
          { t = 0, angle = 0, dx = 0, dy = 0, scale = 1, fade = false, ease = "out_quad" },
          { t = 5, angle = -35, dx = -1, dy = 1, scale = 1, ease = "in_quad" },
          { t = 10, angle = 40, dx = 1, dy = -1, scale = 1.05, fade = false, ease = "out_cubic" },
          { t = 16, angle = -50, dx = -1, dy = 1, scale = 1, ease = "in_quad" },
          { t = 21, angle = 55, dx = 1, dy = -1, scale = 1.1, fade = false, ease = "out_cubic" },
          { t = 26, angle = -65, dx = -1, dy = 1, scale = 1.05, ease = "in_quad" },
          { t = 30, angle = 70, dx = 2, dy = -1, scale = 1.15, fade = false, ease = "out_cubic" },
          { t = 34, angle = -80, dx = -2, dy = 1, scale = 1.1, ease = "in_quad" },
          { t = 37, angle = 85, dx = 2, dy = -2, scale = 1.2, ease = "out_cubic" },
          { t = 40, angle = -95, dx = -2, dy = 2, scale = 1.2, fade = false, ease = "in_quad" },
          { t = 46, angle = -130, dx = -3, dy = 2, scale = 1.4, fade = false, ease = "in_quad" },
          { t = 48, angle = -124, dx = -3, dy = 2, scale = 1.45, fade = false, ease = "out_quad" },
          { t = 50, angle = -134, dx = -3, dy = 2, scale = 1.4, fade = false, ease = "in_quad" },
          { t = 52, angle = -126, dx = -3, dy = 2, scale = 1.45, fade = false, ease = "out_quad" },
          { t = 54, angle = -136, dx = -3, dy = 3, scale = 1.4, fade = false, ease = "in_quad" },
          { t = 60, angle = 110, dx = 3, dy = -2, scale = 1.75, fade = false, ease = "out_cubic" },
          { t = 64, angle = 90, dx = 2, dy = -1, scale = 1.55, fade = false, ease = "out_quad" },
          { t = 68, angle = 105, dx = 2, dy = -2, scale = 1.65, fade = false, ease = "in_quad" },
          { t = 84, angle = 0, dx = 0, dy = 0, scale = 1, fade = false, ease = "out_quad" },
        },
        echo = { count = 7, every = 6, fade = 0.3, blend = "alpha" },
      },
      melee = {
        radius = 80,
        width = 18,
        follow_swing = false,
        hit_frame = 8,
        damage = 3,
        push = { x = 0, y = 0 },
        lift = 0.2,
        hits = {
          { frame = 8, damage = 3, lift = 0.2, vx = 0.2, vy = 0.2, wav = "sounds/crowbar_combo/melee_hit1.wav", priority = 10 },
          { frame = 21, damage = 4, lift = 0.4, vx = 0.2, vy = 0.2, wav = "sounds/crowbar_combo/melee_hit2.wav", priority = 10 },
          { frame = 38, damage = 5, lift = 0.6, vx = 0.2, vy = 0.2, wav = "sounds/crowbar_combo/melee_hit3.wav", priority = 10 },
          { frame = 40, damage = 6, lift = 0.8, vx = 0.2, vy = 0.2 },
          { frame = 60, damage = 30, lift = 9, vx = 12, vy = 8, wav = "sounds/crowbar_combo/melee_hit5.wav", priority = 10 },
        },
        hit_priority = 10,
        miss_sound = 96,
        log = true,
        hit = function(victim, vx, vy, hit) victim:hit{ amount = hit and hit.damage or 3, vx = vx, vy = vy } end,
      },
    })
    wa.weapons.replace{
      name = "Crowbar Combo",
      copy_from = "stock.handgun",
      panel_icon = "sprites/crowbar_combo/icon.png",
      sprites = { "sprites/crowbar_combo/hold.png" },
      params = { gpu_prefix = "sprites/" },
      sounds = { "sounds/crowbar_combo/melee_hit1.wav", "sounds/crowbar_combo/melee_hit2.wav", "sounds/crowbar_combo/melee_hit3.wav", "sounds/crowbar_combo/melee_hit5.wav" },
      handling = {
        retreat = 5000,
      },
      gun = {
        bullets = 1,
        shot_interval_ms = 0,
        damage = 0,
        hits = {},
        explosion = { push_pct = 0 },
        impact_effect = 0,
      },
      fires = { subtype = 9 },
      worm_sprites = holds.PX_POSTURE,
      hold = hold,
      on_fire = function(ev)
        -- Artificial gun melee trigger (`wf-lib/wfws_swing`): holds firing state across the swing clip.
        sb.swing_fire(ev)
      end,
    }
  end,
}
