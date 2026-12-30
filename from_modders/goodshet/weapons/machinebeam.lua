local holds = require("wf-lib/holds")
local sb = require("wf-lib/wfws_sprite_builder")
local firing = require("wf-lib/wfws_firing")
local particle = require("wf-lib/wfws_trail")
local trail = require("wf-lib/effects/trail")
local fx = require("wf-lib/effects/px_effects")

return {
  defaults = {
    ammo = { round_start = 68 },
    crate = { chance_pct = 15, type = "weapon" },
    after_use = "retreat",
  },

  install = function(ctx)
    local MUZZLE_POOL = particle.create{
      sheet = fx.SMOKE,
      cell_w = 64, cell_h = 64,
      speed = 180,
      life = 8, life_jitter = 0.25,
      scale_start = 0.25, scale_end = 0.05,
      alpha_start = 1, alpha_end = 0,
      rotate = "random", spin_min = -6, spin_max = 6,
      gravity = 0, drag = 0.9,
      spread = 94, jitter = 1,
      r = 221, g = 29, b = 29,
      r_end = 49, g_end = 32, b_end = 32,
      blend = "add", depth = wa.depth.FRONT,
      max_particles = 64,
    }
    local MUZZLE_OPTS = { forward = 29, side = 0, lift = 0, count = 10, spread = 94, speed = 180 }
    local BEAM = {
      weapon = ctx.id,
      reach = "instant",
      live_aim = true,
      hold = 8,
      fade = 14,
      dissipate = "fade",
      look = "ribbon",
      path = "straight",
      points = 10,
      core0 = 10, core1 = 10,
      glow0 = 5, glow1 = 14,
      r = 138, g = 23, b = 10,
      flicker = 0.25,
      depth = wa.depth.FRONT,
      hits = "first",
      width = 10,
      hit_cooldown = 50,
      range = 700,
      damage = { 4, 7 },
      interact = "hit",
      push = 2.5,
      kind = "fire",
      sparks = true,
      standoff = 28,
      offset = { x = 0, y = -2 },
      sprite = "wf-lib/wfws/sprites/beam_soft.png",
      glow_sprite = "wf-lib/wfws/sprites/beam_glow_soft.png",
      end_sprite = "wf-lib/wfws/sprites/beam_end_soft.png",
      orb_sprite = "wf-lib/wfws/sprites/beam_orb_soft.png",
      on_discharge = function(w, b) sb.hold_trigger(w, "fire", 8, b and b.jitter_rad) end,
      on_end = function(w, _, interrupted) if interrupted then sb.hold_trigger(w, "stop") end end,
      pre_buffer = { show_beam = true, show_orb = true, orb_scale = 1.25, orb_motes = 8, range = 280, stop_on_terrain = true, reach = "grow", path = "jagged", noise = 14, points = 14, core_width = 3.5, tip_width = 1.5, glow_width = 11, end_width_scale = 1.4, r = 75, g = 1, b = 1, alpha_start = 0.45, alpha_end = 0.95, pulse = 0.2, flicker = 0.3, sprite = "wf-lib/wfws/sprites/beam.png", glow_sprite = "wf-lib/wfws/sprites/beam_glow.png", orb_sprite = "wf-lib/wfws/sprites/beam_orb.png" },
      impact_radius = 10,
      on_impact = function(ex, ey, w)
        fx.burst{
          x = ex, y = ey,
          radius = 10,
          r = 151, g = 23, b = 23,
          thickness = 30,
          noise = 0.1,
          duration = 10,
          fade = 0.7,
          grow = 0,
          live = 5,
          ellipse = { 1, 1 },
          segments = 20,
          smoke = false,
          rebuffer = false,
        }
      end,
    }

    local SEQ = {
      count = 25,
      intervals_ms = { 700, 650, 600, 550, 500, 450, 400, 350, 300, 200, 100, 50 },
      tail_frames = 8,
      spread_deg = 19,
      cancel_weapon = ctx.id,
      weapon = ctx.id,
      on_buffer = function(w, t) wa.sound.play(w, "sounds/machinebeam/beam_charge.wav", 8); firing.beam_buffer(w, t, BEAM); sb.hold_trigger(w, "buffer", t) end,
      sound = { path = "sounds/machinebeam/shot.wav" },
      on_shot = function(_, w) particle.trigger(MUZZLE_POOL, w, MUZZLE_OPTS) end,
      fire_fn = function(shot_ev) firing.beam(shot_ev, BEAM) end,
    }

    fx.install{ trail = false, depth = { burst = wa.depth.FRONT } }
    local hold = sb.hold(ctx, {
      sheet = "sprites/machinebeam/hold.png",
      weap_radius = -11,
      weap_rotation = 0.5,
      weap_radial_rotation = 1,
      weap_scale = 0.95,
      hand = holds.PX_HANDS[2],
      hand_type = 2,
      hand_radius = 10,
      hand_rotation = 0.5,
      hand_radial_rotation = 1,
      hand_size = 60,
      keep_while_firing = true,
      put_away = true,
      weapon = ctx.id,
      keep_firing = true,
      cell_w = 40,
      cell_h = 24,
      offset = { x = -1, y = 3 },
      silent_sheet = "sprites/crowbar_combo/silent.png",
      hand_offset = { x = -22, y = -6 },
      extra_hand = {
        radius = 3,
        rotation = 0.588889,
        radial_rotation = 1,
        scale = 1,
        size = 60,
        offset = { x = -3, y = -5 },
        fire_radius = 7,
      },
      fire = {
        sheet = "sprites/machinebeam/hold.png",
        cell_w = 40,
        cell_h = 24,
        scale = 0.95,
        ticks = 4,
        hide_main = true,
        weap_radius = -9,
        weap_rotation = 0.5,
        weap_radial_rotation = 1,
        hand = holds.PX_HANDS[2],
        hand_type = 2,
        hand_radius = 12,
        hand_rotation = 0.5,
        hand_radial_rotation = 1,
        hand_size = 60,
        hand_scale = 0.95,
      },
    })
    wa.weapons.replace{
      name = "Machine Beam",
      copy_from = "stock.handgun",
      panel_icon = "sprites/machinebeam/icon.png",
      sprites = { "sprites/machinebeam/hold.png", trail.BEAM, trail.GLOW, fx.SPARK, fx.BLOB, fx.SMOKE, "wf-lib/wfws/sprites/beam_soft.png", "wf-lib/wfws/sprites/beam_glow_soft.png", "wf-lib/wfws/sprites/beam_end_soft.png", "wf-lib/wfws/sprites/beam_orb_soft.png", "wf-lib/wfws/sprites/beam.png", "wf-lib/wfws/sprites/beam_glow.png", "wf-lib/wfws/sprites/beam_orb.png" },
      params = { gpu_prefix = "sprites/" },
      sounds = { "sounds/machinebeam/shot.wav", "sounds/machinebeam/beam_charge.wav" },
      gun = {
        bullets = 1,
        shot_interval_ms = 0,
        damage = 0,
        hits = {},
        explosion = { push_pct = 0 },
        impact_effect = 0,
      },
      fires = { subtype = 8 },
      worm_sprites = holds.PX_POSTURE,
      hold = hold,
      on_fire = function(ev)
        -- Custom-cadence sequencer (`wf-lib/wfws_firing`): buffer & per-shot schedule.
        firing.sequence(ev, SEQ)
      end,
    }
  end,
}
