-- Armor Vest: takes part of the damage from hits and explosions for the rest of the round.

local ID = "px.armor_vest"
local ART = "sprites/armor_vest/"
local EQUIP = "sounds/armor_vest/equip.wav"
local LOOK = { color = 0xB8D0FF, glow = 0.7, glow_color = 0x3C8CFF } -- the wearer, in blue

local weapon = {
  definition = {
    copy_from = "stock.double_turn_time",
    name = "Armor Vest",
    panel_icon = ART .. "icon.png",
    handling = { remember_selection = false, ends_turn = false, retreat = 3000 },
    utility = { effect = "scripted" },
    sounds = { EQUIP },
  },
  requires = { "lib/turn_controls" },
}

local let_through = 0.5 -- the part of the damage the wearer still takes

function weapon.setup()
  wa.assets.load{ wa_sprites = { "worm" }, worm_glow = true }
  local icon = require("lib/utility_icon")
  local worn = {} -- worm id -> the part of a health point its hits so far left over

  require("lib/turn_controls").register(ID, {
    fire = function(worm)
      if worn[worm.id] then
        require("lib/weapon_hint").notice(worm, "This worm already wears an Armor Vest.")
        return "eat"
      end
      worn[worm.id] = 0
      worm.tint = LOOK
      icon.on(ID, worm)
      wa.sound.play(worm, EQUIP)
    end,
  })
  require("lib/turn_controls").setup()

  -- Whole points only; the rest carries over, so a flame's single points are halved too.
  local function left(id, amount)
    local owed = worn[id] + amount * let_through
    local taken = math.floor(owed)
    worn[id] = owed - taken
    return taken
  end

  wa.on.hurt(function(hit)
    local w = hit.worm
    if hit.phase ~= "pre" or not w or not worn[w.id] or hit.expected == 0 then return end
    if hit.kind == "poison" or hit.kind == "nonlethal" then return end
    if hit.kind == "blast" then
      hit.damage = left(w.id, hit.damage)
    elseif hit.kind == "percent" then
      hit.amount = math.ceil(hit.amount * let_through)
    else
      hit.amount = left(w.id, hit.amount)
    end
  end)

  wa.on.death(function(ev)
    local w = ev.victim
    if not w or not worn[w.id] then return end
    worn[w.id] = nil
    w.tint = nil
    icon.off(ID, w)
  end)
end

function weapon.configure(ctx)
  let_through = 1 - (ctx.option("reduction") or 50) / 100
end

return weapon
