-- Map props: the ladders and trampolines a map's layer places (wa.map), no team's, at the first turn start.
-- A ladder is the Siege Ladder's (weapons/siege_ladder.lua), a trampoline the Trampoline's (weapons/trampoline.lua).

local M = {}

-- From the add-on's install, once the loader has set up the Siege Ladder and Trampoline modules the map needs;
-- `placed` is the profile's placed weapons.
function M.install(ladders, trampolines, placed)
  if #ladders + #trampolines == 0 then return end
  local hazards = require("lib/map_hazards")
  -- Art loads only while the components install.
  if #ladders > 0 then hazards.weapon_art("px.siege_ladder", placed) end
  if #trampolines > 0 then hazards.weapon_art("px.trampoline", placed) end

  local done = false
  wa.on.turn_start(function()
    if done then return end
    done = true
    local shared = require("lib/shared")
    for _, o in ipairs(ladders) do
      shared.map_ladder(o.x, o.y, not o.params.hangs, not o.params.breakable, o.params.length // 12)
    end
    local trampoline = require("weapons/trampoline")
    for _, o in ipairs(trampolines) do
      trampoline.map_trampoline(o.x, o.y, not o.params.breakable)
    end
    wa.log(("Map props: %d ladders, %d trampolines"):format(#ladders, #trampolines))
  end)
end

return M
