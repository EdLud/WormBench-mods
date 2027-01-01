-- Water Balloon: charged throwable that bursts into a splash of simulated water.

local runtime = require("lib/fluid_runtime")
local holds = require("wf-lib/holds")

local BALLOON_VOLUME = 48 * 16 -- ~48 full 8x8 cells (768 integer fluid units)
local HOLD_SPRITE = "sprites/water_balloon.png"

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
      worm_sprites = holds.PX_POSTURE,
      sprites = { HOLD_SPRITE },
      hold = {
        thrown = true,
        sheet = HOLD_SPRITE,
        hand = holds.PX_HANDS[1],
        hand_radius = 15,
        hand_scale = 0.8,
        weap_rotation = 0.5,
        weap_radius = 9,
      },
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
