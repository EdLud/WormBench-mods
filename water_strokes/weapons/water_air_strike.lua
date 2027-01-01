-- Water Air Strike: WFWS airstrike takeover dropping 5 stock air strike
-- missiles with reduced damage that pour simulated water on impact.

local runtime = require("lib/fluid_runtime")
local airstrike = require("wf-lib/wfws_airstrike")

local ID = "water.strokes.air_strike"
local STRIKE_VOLUME = 18 * 16 -- 288 fluid units (~3/8 of a Water Balloon per missile)
local SOUND_SPLASH = 57

return {
  defaults = {
    ammo = { round_start = 2 },
    delay = 0,
  },
  install = function(ctx)
    runtime.ensure_installed()

    local air = airstrike.install(ctx or { id = ID }, {
      weapon = ID,
      direction = "arrows",
      entry = { mode = "offmap" },
      plane = { sprite = "airjetg" },
      speed = { cruise = 16 },
      release = {
        mode = "drop",
        pattern = "sequential",
        count = 5,
        spacing = 32,
        lead = true,
      },
      payload = {
        kind = "missile",
        weapon = ID,
        inherit_vx = 0.25,
        vx = 1.5,
        vy = 0,
        gravity_pct = 100,
      },
    })

    wa.weapons.replace({
      copy_from = "stock.air_strike",
      name = "Water Air Strike",
      panel_icon = "sprites/ico_water_air_strike.png",
      handling = { ends_turn = true },
      on_click = function(ev)
        air.strike(ev)
      end,
      projectile = {
        copy_from = "stock.bazooka",
        missile = {
          sprite = "airmisl",
          wind_pct = 0,
          gravity_pct = 100,
          explosion = {
            power = 15,
            push_pct = 85,
          },
        },
      },
      on_explode = function(ev)
        runtime.deposit(ev.x, ev.y - 4, STRIKE_VOLUME, 0, -1)
        runtime.splash(ev.x, ev.y - 2, 14, 1.1)
        wa.sound.play({ x = ev.x, y = ev.y }, SOUND_SPLASH)
      end,
    })
  end,
}
