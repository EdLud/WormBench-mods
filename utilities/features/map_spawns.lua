-- Spawn zones: where each colour's worms start (core.spawn_zone, wa.map). The map turns Manual Worm Placement
-- off (the kind's places_worms), so WA places the worms first and they move into their zones on the first
-- frame. A colour with zones of its own shares its worms out evenly between them; the others go to the All
-- zones, and a colour with neither stays where WA put it. In a zone, worms stand side by side on its floor,
-- the first in the middle; once its floor is full, the rest stack on the spots taken (WA lets worms overlap).

local floor = require("features/map_floor")

local COLOUR = { Red = 0, Blue = 1, Green = 2, Yellow = 3, Purple = 4, Cyan = 5 }
local FACING = { left = -1, right = 1 }
local SETS = { 0, 1, 2, 3, 4, 5, "all" } -- the colours' zones by worm.alliance, then the All zones

return {
  install = function()
    local objects = wa.map.objects("core.spawn_zone")
    if #objects == 0 then return end
    if not wa.land.column then
      wa.log("Spawn zones: this WormBench can't read the land's columns; the worms stay where WA put them")
      return
    end

    local sets = {}
    for _, o in ipairs(objects) do
      local a = o.params.size
      local key = COLOUR[o.params.team] or "all"
      sets[key] = sets[key] or {}
      table.insert(sets[key], {
        name = o.name ~= "" and o.name or o.type,
        x1 = a.x1, y1 = a.y1, x2 = a.x2, y2 = a.y2,
        facing = FACING[o.params.facing] or 1,
        worms = {},
      })
    end

    local function place()
      local worms = {}
      for _, w in ipairs(wa.worms.all()) do
        if w.hp > 0 then worms[#worms + 1] = w end
      end
      if #worms == 0 then return end

      -- One count a set of zones, so its zones get worms in turn and each colour's worms spread over them.
      local counts = {}
      for _, w in ipairs(worms) do
        local key = sets[w.alliance] and w.alliance or (sets.all and "all")
        if key then
          local set = sets[key]
          local n = counts[key] or 0
          counts[key] = n + 1
          table.insert(set[n % #set + 1].worms, w)
        end
      end

      local water = wa.world.water()
      local kings = wa.map.objects("px.king")
      for _, key in ipairs(SETS) do
        for _, z in ipairs(sets[key] or {}) do
          local n = #z.worms
          if n > 0 then
            local spots = floor.pick(z, floor.spots(z, z.worms[1], water, kings), n)
            if #spots == 0 then
              wa.log("Spawn zones: " .. z.name .. " has no floor a worm can stand on; its worms stay where WA put them")
            else
              for i, w in ipairs(z.worms) do
                local s = spots[(i - 1) % #spots + 1]
                w:warp({ x = s.x, y = s.y, vx = 0, vy = 0, facing = z.facing })
              end
              wa.log(string.format("Spawn zones: %s places %d worms on %d spots", z.name, n, #spots))
            end
          end
        end
      end
    end

    -- The automatic placement is done by the first frame; the first turn may start on that frame too.
    -- The map's object clearers empty their areas first (features/clearers.lua).
    local clear = require("features/clearers").clear
    local placed = false
    local function once()
      if placed then return end
      placed = true
      clear()
      place()
    end
    wa.on.turn_start(once)
    wa.on.frame(once)
  end,
}
