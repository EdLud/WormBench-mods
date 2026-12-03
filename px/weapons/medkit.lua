-- Medkit: heals the worm and cures its poison, through a health crate it takes at once.
-- Project X's Medkit 25 (utility_all_medkits).

local ID = "px.medkit"
local ART = "sprites/medkit/"
-- Project X set the worm's health and cleared its poison; WA's health crate does both,
-- with its own sound and number. A crate on a standing worm waits for the worm to act:
-- its own facing key is what makes WA take it (a replay test, 2026-12-03).
local TRIES = 5 -- frames of that key before the crate is left for anyone

local weapon = {
  definition = {
    copy_from = "stock.double_turn_time",
    name = "Medkit",
    panel_icon = ART .. "icon.png",
    handling = { remember_selection = false, ends_turn = false, retreat = 3000 },
    utility = { effect = "scripted" },
  },
  requires = { "lib/turn_controls" },
}

local health = 25 -- the `health` option

function weapon.setup()
  local pending = {} -- worm id -> { crate, tries left }

  require("lib/turn_controls").register(ID, {
    -- WA fires the utility itself: its ammo, delay and after-use.
    fire = function(worm)
      local ok, crate = pcall(wa.crates.spawn, { x = worm.x, y = worm.y, kind = "health", health = health, drop = "none" })
      if not ok then
        wa.log("Medkit: no health crate: " .. tostring(crate))
        return
      end
      if crate then crate.camera = false end
      pending[worm.id] = { crate = crate, tries = TRIES }
    end,
  })
  require("lib/turn_controls").setup()

  wa.on.worm_message(function(worm)
    local p = pending[worm.id]
    if not p then return end
    local ok, alive = pcall(function() return p.crate and p.crate.alive end)
    if not (ok and alive) or p.tries <= 0 then
      pending[worm.id] = nil
      return
    end
    p.tries = p.tries - 1
    worm:input({ key = worm.facing > 0 and "face_right" or "face_left" })
  end, { msgs = { wa.msg.FRAME_FINISH } })
end

function weapon.configure(ctx)
  health = ctx.option("health") or 25
end

return weapon
