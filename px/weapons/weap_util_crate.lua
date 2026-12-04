-- Weap/Util Crate: the Weapon Crate's, but a weapon or a utility crate, at even odds.
-- Project X's Weap/Util Crate (utility_all_crates, KTK 3.3).

local weapon = {}
local base = require("weapons/weapon_crate")

weapon.record = base.record
weapon.defaults = base.defaults

-- The Weapon Crate's record and art, its own icon and fire.
function weapon.definition()
  local spec = base.definition()
  spec.panel_icon = "sprites/weap_util_crate/icon.png"
  spec.on_fire = function(fire) require("lib/shared").fires.weap_util_crate(fire) end
  return spec
end

function weapon.setup()
  local AHEAD = 40 -- px in front of the worm, as the Weapon Crate's

  -- Project X's RandomInt(1, 2): a weapon or a utility crate, its contents WA's pick.
  require("lib/shared").fires.weap_util_crate = function(fire)
    local worm = fire.worm
    local kind = wa.random(1, 2) == 1 and "weapon" or "utility"
    wa.crates.spawn({ x = worm.x + worm.facing * AHEAD, y = worm.y, kind = kind, drop = "teleport" })
  end
end

return weapon
