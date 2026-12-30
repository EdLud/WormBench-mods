local holds = require("wf-lib/holds")
local scripts = require("wf-lib/wfws_scripts")
local actor = require("wf-lib/wfws_actor")
local map_actor = require("wf-lib/map_actor")

return {
  install = function(ctx)
    wa.assets.load{ sprites = { "sprites/battering_ram/body.png", "sprites/battering_ram_actor/actor_idle.png" } }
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

    map_actor.install{
      kind = "neat.goodshet.battering_ram_actor.map",
      label = "Battering Ram Actor",
      default_health = 50,
      default_team = "Neutral",
      default_facing = "auto",
      spawn = function(inst)
        return actor.spawn(ACTOR, {
          map = true,
          x = inst.x, y = inst.y, vx = 0, vy = 0,
          facing = inst.facing,
          worm = inst.owner,
          owner = inst.owner or "none",
          alliance = inst.alliance,
          team = inst.team,
          hp = inst.health,
        })
      end,
    }
  end,
}
