-- Water Air Strike: WFWS airstrike takeover dropping 5 blue-tinted stock
-- air strike missiles with reduced damage that pour simulated water on impact.

local runtime = require("lib/fluid_runtime")
local airstrike = require("wf-lib/wfws_airstrike")

local ID = "water.air_strike"
local STRIKE_VOLUME = 18 * 16 -- 288 fluid units (~3/8 of a Water Balloon per missile)
local MISSILE_TINT = 0x3C90FF
local SOUND_SPLASH = 57

return {
  defaults = {
    ammo = { round_start = 2 },
    delay = 0,
  },
  install = function(ctx)
    runtime.ensure_installed()
    local tinted = {}

    local function tint_missile(id)
      if not id or tinted[id] then return end
      if wa.missiles and wa.missiles.all then
        for _, ms in ipairs(wa.missiles.all()) do
          if ms.id == id then
            tinted[id] = true
            pcall(function() ms.tint = MISSILE_TINT end)
            return
          end
        end
      end
    end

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
      effects = {
        on_release = function(_, id)
          tint_missile(id)
        end,
      },
    })

    local function on_missile(m)
      if m.weapon == ID and not tinted[m.id] then
        tint_missile(m.id)
      end
    end
    if not pcall(wa.on.missile_frame, on_missile, { weapons = { ID }, phase = "pre" }) then
      wa.on.missile_frame(on_missile)
    end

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
          wind_pct = 100,
          gravity_pct = 100,
          explosion = {
            power = 15,
            push_pct = 85,
          },
        },
      },
      on_explode = function(ev)
        if ev.missile then tinted[ev.missile] = nil end
        runtime.deposit(ev.x, ev.y - 4, STRIKE_VOLUME, 0, -1)
        runtime.splash(ev.x, ev.y - 2, 14, 1.1)
        wa.sound.play({ x = ev.x, y = ev.y }, SOUND_SPLASH)
      end,
    })
  end,
}
