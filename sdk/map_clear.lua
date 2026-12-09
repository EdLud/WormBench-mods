-- Object clearers: the areas a map's layer keeps clear of hazards from the start (core.object_clearer, wa.map),
-- so the worms a spawn zone places there don't start next to a mine. Utilities' features/clearers.lua
-- removes the stock mines and oil drums there before the spawn zones place worms; a pack that places hazards
-- of its own at the start leaves out the spots a clearer covers.
--
--   local clearers = require("wf-lib/map_clear")
--   local zones = clearers.zones("sentries")      -- at install: the clearers that clear sentries
--   if clearers.covers(zones, x, y) then ... end  -- any callback
--
-- What a clearer clears is one of its fields: "mines", "drums", "sentries", "bees" or "magnets".

local shapes = require("wf-lib/map_shapes")

local M = {}

M.KIND = "core.object_clearer"

-- The shapes of the map's clearers that clear `what`; an empty list on a map without clearers.
function M.zones(what)
  local out = {}
  if not (wa.map and wa.map.objects) then return out end
  for _, o in ipairs(wa.map.objects(M.KIND)) do
    if o.params[what] then out[#out + 1] = shapes.of(o, "rectangle") end
  end
  return out
end

-- Whether (x, y) is in any of `zones`.
function M.covers(zones, x, y)
  for i = 1, #zones do
    if shapes.inside(zones[i], x, y) then return true end
  end
  return false
end

return M
