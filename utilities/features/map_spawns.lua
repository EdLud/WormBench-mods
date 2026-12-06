-- Spawn zones: where each colour's worms start (core.spawn_zone, wa.map). The map turns Manual Worm Placement
-- off (the kind's places_worms), so WA places the worms first and they move into their zones on the first
-- frame. A colour with zones of its own shares its worms out evenly between them; the others go to the All
-- zones, and a colour with neither stays where WA put it. In a zone, worms stand side by side on its floor,
-- the first in the middle; once its floor is full, the rest stack on the spots taken (WA lets worms overlap).

local COLOUR = { Red = 0, Blue = 1, Green = 2, Yellow = 3, Purple = 4, Cyan = 5 }
local FACING = { left = -1, right = 1 }
local SETS = { 0, 1, 2, 3, 4, 5, "all" } -- the colours' zones by worm.alliance, then the All zones

local STEP = 2 -- pixels between the columns scanned for floor
local HALF = 5 -- half a worm's width: the worm's collision shape is 9 by 16
local APART = 20 -- pixels between two worms' middles: a worm's width and a 10 pixel gap
local CLIMB = 32 -- how far above the land a worm may stand before the column is too low for one
local TALL = 16 -- a worm's height: a floor this far below the zone's bottom edge still has its worms in the zone
-- A King (px.king, lib/king.lua) stands with its feet on its place, 41 pixels wide and 67 high: no worm
-- starts within 10 pixels of it.
local KING_HALF, KING_H, KING_GAP = 21, 67, 10

-- The lowest row above the land starting at row `top` where `probe` fits, in column x, or nil when a
-- worm has no room there.
local function stand(probe, x, top)
  for y = top - 1, top - CLIMB, -1 do
    if probe:fits(x, y, "terrain") then return y end
  end
end

local function near_king(x, y, kings)
  for _, k in ipairs(kings) do
    if math.abs(x - k.x) < KING_HALF + HALF + KING_GAP and y > k.y - KING_H - 16 - KING_GAP
      and y < k.y + 16 + KING_GAP then
      return true
    end
  end
  return false
end

-- Every spot in the zone a worm can stand on: a floor with the worm's body at least partly inside the
-- zone (an author draws its bottom edge on the floor line, or just above it), above the water, clear of
-- the Kings.
local function floor(z, probe, water, kings)
  local out = {}
  local y1 = math.floor(z.y1)
  for x = math.ceil(z.x1) + HALF, math.floor(z.x2) - HALF, STEP do
    local runs = wa.land.column(x, y1, math.floor(z.y2) + TALL)
    for i = 1, #runs, 2 do
      local top = runs[i]
      if top > y1 and top < water then
        local y = stand(probe, x, top)
        if y and not near_king(x, y, kings) then out[#out + 1] = { x = x, y = y } end
      end
    end
  end
  return out
end

-- Up to n spots side by side: from the zone's middle outward, each at least APART from those taken.
local function pick(z, spots, n)
  local cx, cy = (z.x1 + z.x2) // 2, (z.y1 + z.y2) // 2
  table.sort(spots, function(a, b)
    local da, db = math.abs(a.x - cx), math.abs(b.x - cx)
    if da ~= db then return da < db end
    da, db = math.abs(a.y - cy), math.abs(b.y - cy)
    if da ~= db then return da < db end
    if a.x ~= b.x then return a.x < b.x end
    return a.y < b.y
  end)
  local taken = {}
  for _, s in ipairs(spots) do
    if #taken == n then break end
    local free = true
    for _, t in ipairs(taken) do
      if math.abs(s.x - t.x) < APART and math.abs(s.y - t.y) < APART then
        free = false
        break
      end
    end
    if free then taken[#taken + 1] = s end
  end
  return taken
end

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
            local spots = pick(z, floor(z, z.worms[1], water, kings), n)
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
    local placed = false
    local function once()
      if placed then return end
      placed = true
      place()
    end
    wa.on.turn_start(once)
    wa.on.frame(once)
  end,
}
