-- Whether a fire message belongs to a tool, not the selected weapon. Just off the rope
-- (after_rope, 0x73) WA's StartFiring (0x51BEF8) throws the Ninja Rope again in a rope
-- chain, or fires nothing, whatever weapon is selected (a replay, 2026-12-03: two Siege
-- Ladders put down that way). In a jump or fall it fires the selected weapon only when
-- that is a utility or another special (fire type 2 or 4, 0x51B120), so a weapon that
-- isn't one passes `fires_in_air` false and is left alone there too. On the rope
-- itself Enter is the weapon's fire. A worm a pack holds is left to its holder (the
-- Swim Suit's swimmer fires with Enter).

local AIRBORNE = { jump_prepare = true, jumping = true, jump_falling = true, falling = true }

return function(worm, fires_in_air)
  if worm.taken then return false end
  if worm.state == "after_rope" then return true end
  return not fires_in_air and AIRBORNE[worm.state] == true
end
