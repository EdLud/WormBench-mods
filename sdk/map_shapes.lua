-- Map shapes: the circle, rectangle or outline a map object covers (wa.map), for the kinds that take a shape
-- (zones, dark spots). Where it is, whether a point is in it, and drawing it with a soft edge.
--
-- A kind with a shape declares a `shape` choice ("circle", "rectangle", "outline") and the field each uses:
-- `radius` (a radius), `size` (an area) and `outline` (a path). The map app shows only the one in use.
--
--   local shapes = require("wf-lib/map_shapes")
--   local s = shapes.of(o, "rectangle")         -- at install
--   shapes.load_art()                           -- at install, once something draws one
--   if shapes.inside(s, x, y) then ... end      -- any callback
--   local paint = shapes.painter(wa.depth.BEHIND_TERRAIN)
--   paint(s, 0x383A7BFF)                        -- in wa.on.draw

local M = {}

local ART = "wf-lib/px/sprites/map_shapes/"
M.FIELD = ART .. "field.png" -- white, its outer quarter fading: the fill and the soft edge
local FEATHER = 12 -- the soft edge, pixels: inside a rectangle or circle, outside an outline
local ROUND = 64 -- a circle's sides

-- Whether (x, y) is in the polygon `poly` (a list of { x, y }): even-odd, a ray to the right.
function M.in_polygon(poly, x, y)
  local inside, j = false, #poly
  for i = 1, #poly do
    local a, b = poly[i], poly[j]
    if (a.y > y) ~= (b.y > y) and x < (b.x - a.x) * (y - a.y) / (b.y - a.y) + a.x then inside = not inside end
    j = i
  end
  return inside
end

-- Twice the polygon's signed area: positive when its corners run clockwise on screen (y down).
function M.area2(poly)
  local s, j = 0, #poly
  for i = 1, #poly do
    s = s + (poly[j].x * poly[i].y - poly[i].x * poly[j].y)
    j = i
  end
  return s
end

-- The polygon cut into triangles (ear clipping), as lists of three corners. A polygon whose
-- edges cross gives what it can.
function M.triangles(poly)
  local idx = {}
  for i = 1, #poly do idx[i] = i end
  local cw = M.area2(poly) > 0
  local function convex(a, b, c)
    local cross = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
    return cw and cross > 0 or (not cw and cross < 0)
  end
  local function contains(a, b, c, p)
    local d1 = (p.x - b.x) * (a.y - b.y) - (a.x - b.x) * (p.y - b.y)
    local d2 = (p.x - c.x) * (b.y - c.y) - (b.x - c.x) * (p.y - c.y)
    local d3 = (p.x - a.x) * (c.y - a.y) - (c.x - a.x) * (p.y - a.y)
    return not ((d1 < 0 or d2 < 0 or d3 < 0) and (d1 > 0 or d2 > 0 or d3 > 0))
  end
  local out, guard = {}, 0
  while #idx > 3 and guard < 10000 do
    guard = guard + 1
    local cut = false
    for k = 1, #idx do
      local ia, ib, ic = idx[(k - 2) % #idx + 1], idx[k], idx[k % #idx + 1]
      local a, b, c = poly[ia], poly[ib], poly[ic]
      if convex(a, b, c) then
        local ear = true
        for _, other in ipairs(idx) do
          if other ~= ia and other ~= ib and other ~= ic and contains(a, b, c, poly[other]) then ear = false; break end
        end
        if ear then
          out[#out + 1] = { a, b, c }
          table.remove(idx, k)
          cut = true
          break
        end
      end
    end
    if not cut then break end
  end
  if #idx == 3 then out[#out + 1] = { poly[idx[1]], poly[idx[2]], poly[idx[3]] } end
  return out
end

-- The shape a map object covers: { kind = "circle" | "rect" | "poly", x1, y1, x2, y2, w, h, cx, cy, r, poly }.
-- `fallback` is the kind's default shape, for an object whose shape field is missing; an outline of fewer
-- than 3 corners falls back to the rectangle, or the circle when there's no size.
function M.of(o, fallback)
  local p = o.params
  local shape = p.shape or fallback or "rectangle"
  local s
  if shape == "outline" and type(p.outline) == "table" and #p.outline >= 3 then
    s = { kind = "poly", poly = p.outline, x1 = math.huge, y1 = math.huge, x2 = -math.huge, y2 = -math.huge }
    for _, q in ipairs(p.outline) do
      s.x1, s.y1 = math.min(s.x1, q.x), math.min(s.y1, q.y)
      s.x2, s.y2 = math.max(s.x2, q.x), math.max(s.y2, q.y)
    end
  else
    if shape == "outline" then
      wa.log("Map shapes: " .. (o.name ~= "" and o.name or o.type) .. " has fewer than 3 outline corners")
      shape = p.size and "rectangle" or "circle"
    end
    if shape == "circle" or not p.size then
      local r = p.radius or 100
      s = { kind = "circle", r = r, x1 = o.x - r, y1 = o.y - r, x2 = o.x + r, y2 = o.y + r }
    else
      local a = p.size
      s = { kind = "rect", x1 = a.x1, y1 = a.y1, x2 = a.x2, y2 = a.y2 }
    end
  end
  s.w, s.h = s.x2 - s.x1, s.y2 - s.y1
  s.cx, s.cy = s.x1 + s.w / 2, s.y1 + s.h / 2
  if s.kind == "circle" then s.cx, s.cy = o.x, o.y end
  return s
end

function M.inside(s, x, y)
  if x < s.x1 or x >= s.x2 or y < s.y1 or y >= s.y2 then return false end
  if s.kind == "circle" then
    local dx, dy = x - s.cx, y - s.cy
    return dx * dx + dy * dy <= s.r * s.r
  end
  return s.kind == "rect" or M.in_polygon(s.poly, x, y)
end

-- Once per component: the kinds that draw shapes share it.
local loaded = false
function M.load_art()
  if loaded then return end
  loaded = true
  wa.assets.load({ sprites = { M.FIELD } })
end

-- A convex shape's fill and its soft edge inside it, in brush:quads' lists of ten numbers, for one colour:
-- `outer` the shape's corners in order and `inner` the same corners `FEATHER` in. The fill is a fan over
-- the inner corners, the edge a strip from each outer side to its inner one.
local function inset_lists(outer, inner, colour)
  local fill, edge = {}, {}
  for i = 2, #inner - 1 do
    local a, b, c = inner[1], inner[i], inner[i + 1]
    for _, n in ipairs({ a.x, a.y, b.x, b.y, c.x, c.y, c.x, c.y, 0, colour }) do fill[#fill + 1] = n end
  end
  for i = 1, #outer do
    local j = i % #outer + 1
    local p, q, pi, qi = outer[i], outer[j], inner[i], inner[j]
    for _, n in ipairs({ p.x, p.y, q.x, q.y, qi.x, qi.y, pi.x, pi.y, 0, colour }) do edge[#edge + 1] = n end
  end
  return fill, edge
end

-- A rectangle's or circle's corners and the same corners in by the soft edge (less on one too small for it).
local function insets(s)
  if s.kind == "rect" then
    local f = math.min(FEATHER, s.w / 2, s.h / 2)
    local function corners(d)
      return { { x = s.x1 + d, y = s.y1 + d }, { x = s.x2 - d, y = s.y1 + d },
        { x = s.x2 - d, y = s.y2 - d }, { x = s.x1 + d, y = s.y2 - d } }
    end
    return corners(0), corners(f)
  end
  local inner_r = s.r - math.min(FEATHER, s.r)
  local outer, inner = {}, {}
  for i = 1, ROUND do
    local a = (i - 1) * 2 * math.pi / ROUND
    local c, n = math.cos(a), math.sin(a)
    outer[i] = { x = s.cx + c * s.r, y = s.cy + n * s.r }
    inner[i] = { x = s.cx + c * inner_r, y = s.cy + n * inner_r }
  end
  return outer, inner
end

-- An outline's fill (its triangles, as quads whose last corner repeats the third) and its soft edge (a strip
-- out from each side), in brush:quads' lists of ten numbers, for one colour.
local function outline_lists(poly, colour)
  local fill = {}
  for _, t in ipairs(M.triangles(poly)) do
    local a, b, c = t[1], t[2], t[3]
    for _, n in ipairs({ a.x, a.y, b.x, b.y, c.x, c.y, c.x, c.y, 0, colour }) do fill[#fill + 1] = n end
  end
  -- Outward is to the left of each side for a clockwise outline.
  local turn = M.area2(poly) > 0 and 1 or -1
  local edge = {}
  for i = 1, #poly do
    local p, q = poly[i], poly[i % #poly + 1]
    local dx, dy = q.x - p.x, q.y - p.y
    local len = math.sqrt(dx * dx + dy * dy)
    if len > 0 then
      local nx, ny = dy / len * turn * FEATHER, -dx / len * turn * FEATHER
      for _, n in ipairs({ p.x + nx, p.y + ny, q.x + nx, q.y + ny, q.x, q.y, p.x, p.y, 0, colour }) do
        edge[#edge + 1] = n
      end
    end
  end
  return fill, edge
end

-- A function drawing shapes with a soft edge at `depth` (`blend`, "alpha" when left out): paint(s, 0xAARRGGBB).
-- Inside wa.on.draw only; its brushes are made at its first call.
function M.painter(depth, blend)
  blend = blend or "alpha"
  local fill, edge
  local cache = setmetatable({}, { __mode = "k" }) -- shape -> { colour, fill, edge }: drawing only
  return function(s, colour)
    if not fill then
      -- The field sheet's solid middle for the fill; its fading top quarter for the edge, each strip's
      -- outer side at its clear top row.
      fill = wa.draw.brush({ sprite = M.FIELD, blend = blend, depth = depth, uv = { 0.45, 0.45, 0.55, 0.55 } })
      edge = wa.draw.brush({ sprite = M.FIELD, blend = blend, depth = depth, uv = { 0.45, 0, 0.55, 0.25 } })
    end
    local c = cache[s]
    if not c or c.colour ~= colour then
      local f, e
      if s.kind == "poly" then
        f, e = outline_lists(s.poly, colour)
      else
        local outer, inner = insets(s)
        f, e = inset_lists(outer, inner, colour)
      end
      c = { colour = colour, fill = f, edge = e }
      cache[s] = c
    end
    fill:quads(c.fill)
    edge:quads(c.edge)
  end
end

return M
