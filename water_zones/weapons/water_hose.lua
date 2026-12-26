-- Water Hose: pressurized stream of water droplets that fill craters and merge into pools.

local runtime = require("lib/fluid_runtime")

local GLOB_SPEED = 11.5
local GLOB_VOLUME = 12 -- 0.75 of an 8x8 cell per droplet

return {
  defaults = {
    ammo = { round_start = 3 },
  },
  install = function()
    runtime.ensure_installed()
    wa.weapons.replace({
      copy_from = "stock.minigun",
      name = "Water Hose",
      panel_icon = "sprites/ico_water_hose.png",
      gun = {
        bullets = 24,
        damage = 0,
        shot_interval_ms = 55,
        spread_deg = 8,
      },
      on_fire = function(fire)
        local vx = (fire.vx or 0) * GLOB_SPEED
        local vy = (fire.vy or 0) * GLOB_SPEED
        runtime.spawn_glob({
          kind = "glob",
          x = fire.x,
          y = fire.y,
          vx = vx,
          vy = vy,
          vol = GLOB_VOLUME,
          size = 7,
          wind_mul = 0.25,
          max_age = 220,
        })
      end,
    })
  end,
}
