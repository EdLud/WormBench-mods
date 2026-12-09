-- Object clearers: the areas a map's layer keeps clear of hazards (core.object_clearer, wf-lib/map_clear).
-- The stock mines and oil drums there are removed, without a blast, before the spawn zones place worms
-- (features/map_spawns.lua calls clear first) and again on each frame until the first turn has started.
-- The sentries, bees, magnets and the map's own mines and drums that packs place at the first turn start
-- skip a clearer's area themselves.

local clearers = require("wf-lib/map_clear")

-- Removes the stock mines and oil drums in the clearers that clear them. Simulation callbacks only.
local function clear()
  local removed = {}
  for i, what in ipairs({ "mines", "drums" }) do
    removed[i] = 0
    local zones = clearers.zones(what)
    if #zones > 0 then
      for _, o in ipairs(what == "mines" and wa.mines.all() or wa.oil.all()) do
        if clearers.covers(zones, o.x, o.y) and o:remove() then removed[i] = removed[i] + 1 end
      end
    end
  end
  if removed[1] + removed[2] > 0 then
    wa.log(("Object clearers: removed %d mines, %d oil drums"):format(removed[1], removed[2]))
  end
end

return {
  clear = clear,
  -- From the add-on's install (features/map_clearers.lua).
  install = function()
    if #wa.map.objects(clearers.KIND) == 0 then return end
    -- WA has placed its objects by the first frame, and the first turn may start on that frame.
    local started, done = false, false
    wa.on.turn_start(function()
      if done then return end
      started = true
      clear()
    end)
    wa.on.frame(function()
      if done then return end
      clear()
      done = started
    end)
  end,
}
