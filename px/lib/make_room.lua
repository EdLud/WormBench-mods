-- Room for what stamped land would bury: worms keep the air they had or get a shaft, objects get holes.

local room = {}

local HOLE = 8 -- each of the four holes around a covered mine, crate or drum

-- WA's worm shape is 9x16 with its hotspot at (4, 9); one more column for its
-- sub-pixel shift, and 4 pixels of headroom above it.
local LEFT, RIGHT, TOP, BOTTOM = -4, 5, -13, 6

-- Project X cuts four small holes at each corner of a covered object, so the land buries nothing.
local function free(x, y)
  for _, d in ipairs({ { -5, 5 }, { -5, -5 }, { 5, 5 }, { 5, -5 } }) do
    wa.land.cut{ x = x + d[1], y = y + d[2], shape = "circle", radius = HOLE }
  end
end

-- Room for a worm at x, y to stand and move: 24 pixels wide, 34 above its middle and 12 below.
function room.shaft(x, y)
  for _, rise in ipairs({ 0, 10, 22 }) do
    wa.land.cut({ x = x, y = y - rise, shape = "circle", radius = 12 })
  end
end

-- The air in a worm's box: the pixels the land must leave out.
local function worm_air(w)
  local wx, wy = w.x // 1, w.y // 1
  local out = { worm_x = wx, worm_y = wy }
  for y = wy + TOP, wy + BOTTOM do
    for x = wx + LEFT, wx + RIGHT do
      if not wa.land.solid(x, y) then out[#out + 1] = x; out[#out + 1] = y end
    end
  end
  return out
end

-- Before the stamp: what is within half_w and half_h of x, y. edges: also the worms
-- whose middle is outside but whose box reaches in.
function room.covered(x, y, half_w, half_h, edges)
  local c = { x = x, y = y, half_w = half_w, half_h = half_h, air = {} }
  local reach_w, reach_h = half_w, half_h
  if edges then reach_w, reach_h = half_w + RIGHT, half_h - TOP end
  c.near = { near = { x, y, math.sqrt(reach_w * reach_w + reach_h * reach_h) + 1 } }
  function c.has(obj)
    return math.abs(obj.x - x) <= half_w and math.abs(obj.y - y) <= half_h
  end
  for _, w in ipairs(wa.worms.all(c.near)) do
    if w.hp > 0 and math.abs(w.x - x) <= reach_w and math.abs(w.y - y) <= reach_h then c.air[#c.air + 1] = worm_air(w) end
  end
  return c
end

local function free_objects(c)
  for _, list in ipairs({ wa.mines.all(c.near), wa.crates.all(c.near), wa.oil.all(c.near) }) do
    for _, obj in ipairs(list) do
      if c.has(obj) then free(obj.x // 1, obj.y // 1) end
    end
  end
end

-- After the stamp: each worm's box is as it was. pixel: a one-pixel sheet to cut with.
function room.clear(c, pixel)
  for _, air in ipairs(c.air) do
    for i = 1, #air, 2 do
      local px, py = air[i], air[i + 1]
      if wa.land.solid(px, py) then wa.land.cut{ x = px, y = py, shape = "sprite", sprite = pixel, frame = 0 } end
    end
  end
  free_objects(c)
end

-- After the stamp, instead of clear: a shaft for each worm the new land reached.
function room.clear_shafts(c)
  local reached = {} -- all of them before the first cut, which can open the next worm's box
  for _, air in ipairs(c.air) do
    for i = 1, #air, 2 do
      if wa.land.solid(air[i], air[i + 1]) then reached[#reached + 1] = air; break end
    end
  end
  for _, air in ipairs(reached) do room.shaft(air.worm_x, air.worm_y) end
  free_objects(c)
end

return room
