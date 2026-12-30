local map_actor = require("wf-lib/map_actor")
local shell = require("lib/green_shell")

local KIND = "neat.goodshet.green_shell.map"

return {
  install = function()
    local objects = (wa.map and wa.map.objects and wa.map.objects(KIND)) or {}
    if #objects == 0 then return end

    wa.assets.load{
      sprites = { shell.SHEET },
      sounds = { shell.SOUND_BOUNCE, shell.SOUND_HIT },
    }

    map_actor.install{
      kind = KIND,
      label = "Green Shell",
      default_team = "Neutral",
      default_facing = "auto",
      spawn = function(inst)
        return shell.spawn{
          owner = inst.owner or "none",
          x = inst.x,
          y = inst.y,
          vx = 0,
          vy = 0,
          facing = inst.facing,
          spinning = false,
          max_bounces = inst.params.max_bounces,
          spin_seconds = inst.params.spin_seconds,
        }
      end,
    }
  end,
}
