-- Whether a fire message belongs to a tool, not the selected weapon: in mid-air WA sends
-- one only in a rope chain, for the Ninja Rope thrown again (Space after letting go), and
-- fires the rope, whatever weapon is selected (a replay, 2026-12-03: two Siege Ladders
-- put down that way). On the rope itself Enter is the weapon's fire. A worm a pack holds
-- is left to its holder (the Swim Suit's swimmer fires with Enter).

local AIRBORNE = { jump_prepare = true, jumping = true, jump_falling = true, falling = true, after_rope = true }

return function(worm)
  return not worm.taken and AIRBORNE[worm.state] == true
end
