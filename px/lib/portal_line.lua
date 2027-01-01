-- The line between two ends of a portal or teleport, showing the worm whose turn it is where the one it's near sends
-- it: the Portal Gun's pairs, a map's portals and a map's teleports.
--
-- It leaves each end straight out of the land and curves over to the other. It starts to show 50 pixels from an end's
-- opening and is brightest at it, each end in its own colour. An end that wouldn't send the worm (closed, or the one it
-- just came out of) shows no line. Drawing only.
--
-- A link is { end 1, end 2 }, each end with its opening's middle (x, y) and size (w, h), where on the land it's drawn
-- (draw_x, draw_y), which the line runs to, and the way out of the land there (nx, ny).

local M = {}

local REACH = 50 -- pixels from the opening where the line starts to show
local EASE = 1 / 8 -- the most its strength changes in a game frame, so a trip fades it out instead of cutting it
local ARCH = 30 -- about how high, in pixels, it rises out of an end before it turns to one straight behind the land
local STEPS = 40 -- the curve's sections
local HALO_WIDTH, HALO_ALPHA = 22, 0xC0
local CORE_WIDTH, CORE_ALPHA = 7, 0xF0
local PORTAL_COLOURS = { 0xFF7A10, 0x2878FF } -- orange, blue

-- White, its alpha a round glow: drawn over what's behind it, not added, so it shows on white land too.
local SPRITE = "sprites/map_sentry/glow.png"

-- The round glow pulled out into a beam: half of it past each end, as a round tip, and its middle stretched between
-- them. The middle's u grows a little along the line, because the engine draws nothing for a strip whose u doesn't.
local function strip(width)
  local points = { { x = 0, y = 0, width = width, u = 0, color = 0 } }
  for k = 0, STEPS do points[k + 2] = { x = 0, y = 0, width = width, u = 0.49 + 0.02 * k / STEPS, color = 0 } end
  points[STEPS + 3] = { x = 0, y = 0, width = width, u = 1, color = 0 }
  return { sprite = SPRITE, blend = "alpha", depth = wa.depth.OBJECTS + 1, points = points } -- just behind the portals
end

-- The colour `t` of the way from `a` to `b`.
local function mix(a, b, t)
  local out = 0
  for shift = 16, 0, -8 do
    local c, d = (a >> shift) & 0xFF, (b >> shift) & 0xFF
    out = out | (math.floor(c + (d - c) * t) << shift)
  end
  return out
end

-- The handle of the curve at end `p`, whose other end is (dx, dy) away: straight out of the land, and to the side as far
-- as the other end is behind the land, so the line turns round in a bow and doesn't fold back on itself.
local function handle_at(p, dx, dy, length, handle)
  local nx, ny = p.nx, p.ny
  local behind = math.max(0, -(dx * nx + dy * ny) / length) * 0.4 * handle
  if dy * nx - dx * ny < 0 then behind = -behind end
  return p.draw_x + nx * handle - ny * behind, p.draw_y + ny * handle + nx * behind
end

-- Lays the strips' middles along the curve from end `a` to end `b`: a cubic whose handles stand out of the land.
local function lay(strips, a, b)
  local x1, y1, x2, y2 = a.draw_x, a.draw_y, b.draw_x, b.draw_y
  local dx, dy = x2 - x1, y2 - y1
  local length = math.max(math.sqrt(dx * dx + dy * dy), 1)
  -- This long, the curve rises by ARCH whatever the distance.
  local handle = math.min(length / 2, math.sqrt(length * ARCH * 4 / 3))
  local ax, ay = handle_at(a, dx, dy, length, handle)
  local bx, by = handle_at(b, -dx, -dy, length, handle)
  for k = 0, STEPS do
    local t = k / STEPS
    local s = 1 - t
    local c1, ca, cb, c2 = s * s * s, 3 * s * s * t, 3 * s * t * t, t * t * t
    local x, y = c1 * x1 + ca * ax + cb * bx + c2 * x2, c1 * y1 + ca * ay + cb * by + c2 * y2
    for _, strip in ipairs(strips) do
      local p = strip.points[k + 2]
      p.x, p.y = x, y
    end
  end
  for _, strip in ipairs(strips) do
    local first, last, tip = strip.points[1], strip.points[STEPS + 3], strip.points[1].width / 2
    first.x, first.y = x1 - a.nx * tip, y1 - a.ny * tip
    last.x, last.y = x2 - b.nx * tip, y2 - b.ny * tip
  end
end

-- Draws a strip in `c1` at the one end and `c2` at the other.
local function paint(strip, c1, c2, alpha, worm)
  local top = math.floor(alpha) << 24
  local points = strip.points
  for k = 0, STEPS do points[k + 2].color = top | mix(c1, c2, k / STEPS) end
  points[1].color, points[STEPS + 3].color = top | c1, top | c2
  strip.visibility = worm -- hidden from those WA hides the worm from
  wa.draw.ribbon(strip)
end

-- How near (x, y) is to p's opening: 1 in it, down to 0 at REACH pixels from it.
local function nearness(p, x, y)
  local dx = math.max(math.abs(x - p.x) - p.w / 2, 0)
  local dy = math.max(math.abs(y - p.y) - p.h / 2, 0)
  return math.max(1 - math.sqrt(dx * dx + dy * dy) / REACH, 0)
end

local function turn_worm()
  for _, w in ipairs(wa.worms.all()) do
    if w.turn then return w end
  end
end

-- At install: loads the line's art and returns the function that draws the lines, for wa.on.draw. `links()` lists the
-- links, the same table for the same link each time; `sends(link, i, worm)` says whether end `i` would send the worm;
-- `colour(link, i)` is end `i`'s 0xRRGGBB.
function M.new(links, sends, colour)
  wa.assets.load({ sprites = { SPRITE } })
  local halo, core = strip(HALO_WIDTH), strip(CORE_WIDTH)
  local strips = { halo, core }
  local shown, shown_for, last = {}, nil, 0 -- link -> its line's strength, the worm's id, and when it last drew

  local function draw(link, strength, worm)
    local c1, c2 = colour(link, 1), colour(link, 2)
    lay(strips, link[1], link[2])
    paint(halo, c1, c2, HALO_ALPHA * strength, worm)
    paint(core, mix(c1, 0xFFFFFF, 0.6), mix(c2, 0xFFFFFF, 0.6), CORE_ALPHA * strength, worm)
  end

  return function()
    local list = links()
    if #list == 0 then return end
    local worm = turn_worm()
    if not worm then shown_for = nil return end
    local now = wa.world.frame() + wa.draw.fraction()
    if shown_for ~= worm.id then shown, shown_for, last = {}, worm.id, now end
    local step = math.max(now - last, 0) * EASE
    last = now
    local x, y = worm.x, worm.y
    local travels = worm.hp > 0 and not worm.taken
    for _, link in ipairs(list) do
      local target = 0
      for i = 1, travels and 2 or 0 do
        local near = nearness(link[i], x, y)
        if near > target and sends(link, i, worm) then target = near end
      end
      local strength = shown[link] or 0
      if target > 0 or strength > 0 then
        strength = strength + math.max(-step, math.min(step, target - strength))
        shown[link] = strength
        if strength > 0 then draw(link, strength, worm) end
      end
    end
  end
end

-- The same for a portal network (lib/portals.lua): its complete pairs, orange to blue, without the groups in `hidden`.
function M.portals(network, hidden)
  local list = {}
  return M.new(function()
    local n = 0
    for _, group in ipairs(network:groups()) do
      local pair = network.pairs[group]
      if pair[1] and pair[2] and not (hidden and hidden[group]) then
        n = n + 1
        list[n] = pair
      end
    end
    for i = #list, n + 1, -1 do list[i] = nil end
    return list
  end, function(pair, i, worm)
    return network:open(pair) and network:held(worm) ~= pair[i]
  end, function(_, i) return PORTAL_COLOURS[i] end)
end

return M
