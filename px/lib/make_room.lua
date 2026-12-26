-- Room for what stamped land would bury: worms keep the air they had, objects get holes.

local room = {}

local HOLE = 8 -- each of the four holes around a covered mine, crate or drum

-- WA's worm shape is 9x16 with its hotspot at (4, 9); one more column for its
-- sub-pixel shift, and 4 pixels of headroom above it.
local LEFT, RIGHT, TOP, BOTTOM = -4, 5, -13, 6
local BOX_PIXELS = (RIGHT - LEFT + 1) * (BOTTOM - TOP + 1)

-- Project X cuts four small holes at each corner of a covered object, so the land buries nothing.
local function free(x, y)
  for _, d in ipairs({ { -5, 5 }, { -5, -5 }, { 5, 5 }, { 5, -5 } }) do
    wa.land.cut{ x = x + d[1], y = y + d[2], shape = "circle", radius = HOLE }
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

-- Before the stamp: what is within half_w and half_h of x, y.
function room.covered(x, y, half_w, half_h)
  local c = { x = x, y = y, half_w = half_w, half_h = half_h, air = {} }
  c.near = { near = { x, y, math.sqrt(half_w * half_w + half_h * half_h) + 1 } }
  function c.has(obj)
    return math.abs(obj.x - x) <= half_w and math.abs(obj.y - y) <= half_h
  end
  for _, w in ipairs(wa.worms.all(c.near)) do
    if w.hp > 0 and c.has(w) then c.air[#c.air + 1] = worm_air(w) end
  end
  return c
end

-- After the stamp. pixel: a one-pixel sheet to cut with; box: a solid 10x20
-- sheet that cuts a worm's whole box at once where all of it was air.
function room.clear(c, pixel, box)
  for _, air in ipairs(c.air) do
    if box and #air == BOX_PIXELS * 2 then
      wa.land.cut{ x = air.worm_x + 1, y = air.worm_y - 3, shape = "sprite", sprite = box, frame = 0 }
    else
      for i = 1, #air, 2 do
        local px, py = air[i], air[i + 1]
        if wa.land.solid(px, py) then wa.land.cut{ x = px, y = py, shape = "sprite", sprite = pixel, frame = 0 } end
      end
    end
  end
  for _, list in ipairs({ wa.mines.all(c.near), wa.crates.all(c.near), wa.oil.all(c.near) }) do
    for _, obj in ipairs(list) do
      if c.has(obj) then free(obj.x // 1, obj.y // 1) end
    end
  end
end

return room
