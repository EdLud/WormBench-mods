-- Land for the bee harnesses: solid rectangles { x0, y0, x1, y1 } (pixels,
-- inclusive), and the engine's circle queries over them: `wa.world.collides`
-- and `wa.world.trace` (a sweep in 1 px steps), `wa.land.solid`/`trace`.
-- `objects`: circles { x, y, r, kind } ("oil", "mines"), met only by a
-- query whose `with` names their kind, as the engine's are.
local M = {}

function M.new(rects, objects)
  local land = { rects = rects or {}, objects = objects or {} }

  local function names(with, kind)
    for _, w in ipairs(with) do
      if w == kind then return true end
    end
    return false
  end

  local function overlaps(x, y, r, with)
    for _, o in ipairs(with and land.objects or {}) do
      if names(with, o.kind) and (x - o.x) ^ 2 + (y - o.y) ^ 2 <= (r + o.r) ^ 2 then return true end
    end
    if with and not names(with, "terrain") then return false end
    for _, b in ipairs(land.rects) do
      local cx = math.max(b[1], math.min(x, b[3]))
      local cy = math.max(b[2], math.min(y, b[4]))
      local dx, dy = x - cx, y - cy
      if dx * dx + dy * dy <= r * r then return true end
    end
    return false
  end

  local function sweep(x0, y0, x1, y1, r, with)
    local dx, dy = x1 - x0, y1 - y0
    local n = math.max(1, math.ceil(math.sqrt(dx * dx + dy * dy)))
    for i = 0, n do
      local x, y = x0 + dx * i / n, y0 + dy * i / n
      if overlaps(x, y, r, with) then return { hit = true, x = x, y = y, starts_solid = i == 0 } end
    end
    return nil
  end

  -- How far (x, y) is from the nearest land.
  land.distance = function(x, y)
    local best = math.huge
    for _, b in ipairs(land.rects) do
      local cx = math.max(b[1], math.min(x, b[3]))
      local cy = math.max(b[2], math.min(y, b[4]))
      best = math.min(best, math.sqrt((x - cx) ^ 2 + (y - cy) ^ 2))
    end
    return best
  end

  land.collides = function(q) return overlaps(q.x, q.y, q.radius or 0, q.with) end
  land.trace = function(q) return sweep(q.x0, q.y0, q.x1, q.y1, q.radius or 0, q.with) end
  land.solid = function(x, y) return overlaps(x, y, 0) end
  land.line = function(x0, y0, x1, y1) return sweep(x0, y0, x1, y1, 0) end
  return land
end

-- Puts `land`'s queries into a harness's `wa` table.
function M.install(wa, land)
  wa.world.collides = land.collides
  wa.world.trace = land.trace
  wa.world.cavern = wa.world.cavern or function() return false end
  wa.land.solid = land.solid
  wa.land.trace = land.line
end

return M
