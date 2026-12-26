-- Water Balloon: charged throwable that bursts into a splash of simulated water.

local runtime = require("lib/fluid_runtime")

local BALLOON_VOLUME = 48 * 16 -- ~48 full 8x8 cells (768 integer fluid units)

return {
  defaults = {
    ammo = { round_start = 4 },
  },
  install = function()
    runtime.ensure_installed()
    wa.weapons.replace({
      copy_from = "stock.grenade",
      name = "Water Balloon",
      panel_icon = "sprites/ico_water_balloon.png",
      hold_as = "stock.grenade",
      missile = {
        sprite = 0,
      },
      on_fire = function(fire)
        runtime.spawn_glob({
          kind = "balloon",
          x = fire.x,
          y = fire.y,
          vx = fire.vx or 0,
          vy = fire.vy or 0,
          vol = BALLOON_VOLUME,
          size = 13,
          wind_mul = 0.15,
          max_age = 300,
        })
      end,
    })
  end,
}
