local holds = require("wf-lib/holds")
local scripts = require("wf-lib/wfws_scripts")
local actor = require("wf-lib/wfws_actor")

return {
  defaults = {
    ammo = { round_start = 3 },
    after_use = "retreat",
  },

  install = function(ctx)
    local ACTOR = {
      weapon = ctx.id,
      speed = 4,
      standoff = 16,
      sprite = "sprites/battering_ram/body.png",
      frames = 8,
      fps = 15,
      feet_y = 44,
      cell_h = 60,
      origin = "bottom",
      loop = true,
      physics = "gravity",
      gravity = 1,
      persist = true,
      drown = true,
      grab = true,
      body = {
        shape = "worm",
        layer = "object",
        hits = { land = true, objects = true },
        hit_by = "all",
      },
      planter_ignore = true,
      hp = 50,
      explode = { damage = 65, id = 100, native = true },
      ai = {
        mode = "walk",
        walk_every = { min = 30, max = 300 },
        walk_duration = { min = 40, max = 100 },
        walk_speed = 3,
        step_height = 10,
        direction = "weighted",
        right_bias = 50,
        on_wall = "jump",
        jump_angle_deg = 60,
        jump_speed = 4.8,
        edge_jump_angle_deg = 48,
        edge_jump_speed = 5.52,
      },
      art = {
        rot = "upright",
        states = {
          idle = { sprite = "sprites/battering_ram_actor/actor_idle.png", frames = 1, fps = 15, feet_y = 43, cell_h = 60 },
        },
        offset_y = 9,
      },
      sounds = {
        jump = 50,
      },
    }

    local AURA
    ACTOR.on_spawn = function(a, s, ev)
      local worm = ev and ev.worm
      if AURA then AURA.attach_actor(a, worm) end
    end

    wa.weapons.replace{
      name = "Battering Ram Actor",
      copy_from = "stock.cluster_bomb",
      panel_icon = "sprites/battering_ram_actor/icon.png",
      cluster_sprite = "sprites/battering_ram/bit.png",
      sprites = { "sprites/battering_ram/hold.png", "sprites/battering_ram/body.png", "sprites/battering_ram_actor/actor_idle.png" },
      handling = {
        remember_selection = true,
        available_in_caves = true,
        ends_turn = true,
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
      on_fire = function(ev)
        -- Persistent Lua actor base (`wf-lib/wfws_actor`).
        actor.spawn(ACTOR, ev)
      end,
    }
    -- Contact aura (`wf-lib/wfws_scripts`): damages and shoves nearby targets.
    AURA = scripts.contact_aura{
      weapon = ctx.id,
      mine_only = true,
      radius = 10,
      damage = 0,
      push = 2.32,
      lift = 0.4,
      interval = 2,
      hit_cooldown = 1,
      oil = false,
      only_when_moving = true,
    }

  end,
}
