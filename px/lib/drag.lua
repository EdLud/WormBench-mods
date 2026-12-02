-- Drag: moves a held body toward a point without passing through land, and the speed it's let go at.

local drag = {}

local STEP = 2 -- pixels per axis per step, under any body's width
local REACH = 192 -- pixels a frame at most
local HISTORY = 4 -- frames the toss speed is measured over
local MAX_TOSS = 12 -- pixels a frame

local function clamp(v, lo, hi)
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

-- A drag of a body at x, y; `fits(x, y)` returns whether the body may be there.
-- A body that starts in land moves freely until it first fits.
function drag.new(x, y, fits)
  return { x = x, y = y, fits = fits, free = fits(x, y), trail = { { x, y } } }
end

-- Moves the drag toward tx, ty, sliding along walls and stopping where it
-- can't go on; returns its new x, y.
function drag.follow(d, tx, ty)
  local size = wa.world.size()
  tx = clamp(tx, 6, size.w - 6)
  ty = clamp(ty, wa.world.sky(), wa.world.water() - 8)
  local x0, y0 = d.x, d.y
  local dx, dy = tx - x0, ty - y0
  local dist = math.sqrt(dx * dx + dy * dy)
  if dist > REACH then dx, dy, dist = dx * REACH / dist, dy * REACH / dist, REACH end
  local steps = math.ceil(dist / STEP)
  local x, y = x0, y0
  for i = 1, steps do
    local sx = clamp(x0 + dx * i / steps - x, -STEP, STEP)
    local sy = clamp(y0 + dy * i / steps - y, -STEP, STEP)
    if not d.free then
      x, y = x + sx, y + sy
      d.free = d.fits(x, y)
    elseif d.fits(x + sx, y + sy) then
      x, y = x + sx, y + sy
    elseif sx ~= 0 and d.fits(x + sx, y) then
      x = x + sx
    elseif sy ~= 0 and d.fits(x, y + sy) then
      y = y + sy
    else
      break
    end
  end
  d.x, d.y = x, y
  local trail = d.trail
  trail[#trail + 1] = { x, y }
  if #trail > HISTORY + 1 then table.remove(trail, 1) end
  return x, y
end

-- The speed to let the body go at: its move over the last frames, capped.
function drag.toss(d)
  local trail = d.trail
  local first, last = trail[1], trail[#trail]
  local frames = #trail - 1
  if frames < 1 then return 0, 0 end
  local vx, vy = (last[1] - first[1]) / frames, (last[2] - first[2]) / frames
  local speed = math.sqrt(vx * vx + vy * vy)
  if speed > MAX_TOSS then vx, vy = vx * MAX_TOSS / speed, vy * MAX_TOSS / speed end
  return vx, vy
end

return drag
