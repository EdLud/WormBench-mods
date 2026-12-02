-- Highlander: what its modules share, one table per match.

local shared = {
  hazard_turrets = {}, -- weapon id -> a builder of a neutral copy of that turret, its log name optional
}

return shared
