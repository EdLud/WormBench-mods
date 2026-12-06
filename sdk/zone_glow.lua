-- Zone glow: a map zone (wf-lib/map_shapes) drawn as light in its colour behind the land, with motes drifting one
-- way through it. It pulses slowly, flashes when the zone acts, and dims while it rests. px's damage zones and
-- Core utilities' back-to-checkpoint zones look this way.
--
--   local glow = require("wf-lib/zone_glow")
--   glow.load()                                   -- at install
--   local z = glow.zone(shape, 0xFF3030, 270)     -- at install: a shape, its colour, the motes' way in degrees
--   z.flash = wa.world.frame()                    -- in the simulation, when it acts
--   glow.draw(zones, function(z) return z.left == 0 end)  -- at install: draws them; the function says which rest

local shapes = require("wf-lib/map_shapes")

local M = {}

M.MOTE = "wf-lib/px/sprites/map_shapes/mote.png"
local FLASH = 25 -- frames an action lights the zone up for

-- A small hash, the same on every machine: where the i-th mote sits.
local function hash(i, salt)
  local h = (i * 2654435761 + salt * 40503) % 4294967296
  h = ((h ~ (h >> 15)) * 2246822519) % 4294967296
  return (h % 100000) / 100000
end

local loaded = false
function M.load()
  if loaded then return end
  loaded = true
  shapes.load_art()
  wa.assets.load({ sprites = { M.MOTE } })
end

-- A zone to draw: `s` its shape (shapes.of), `colour` 0xRRGGBB, `deg` the way its motes drift.
function M.zone(s, colour, deg)
  local r = deg * math.pi / 180
  local z = { shape = s, colour = colour & 0xFFFFFF, flash = nil, dx = wa.math.cos(r), dy = wa.math.sin(r) }
  -- Its extent along that way and across it.
  z.len = math.abs(s.w * z.dx) + math.abs(s.h * z.dy)
  z.across = math.abs(s.w * z.dy) + math.abs(s.h * z.dx)
  return z
end

-- Draws `zones` (M.zone's, with any fields of the caller's own) in wa.on.draw; `resting(z)` says which are dim.
function M.draw(zones, resting)
  if not wa.on.draw then return end
  local DEPTH = wa.depth.BEHIND_TERRAIN
  local paint = shapes.painter(DEPTH, "add")
  local mote -- a brush, made at the first draw

  local function one(z, i, now)
    local live = not (resting and resting(z))
    -- A slow pulse while it can act, dim while it rests, bright for a moment after it acts.
    local a = live and 0x38 + 0x14 * math.sin(now * 0.05 + i) or 0x14
    if z.flash then a = a + 0x90 * math.max(0, 1 - (now - z.flash) / FLASH) end
    a = math.floor(math.min(0xF8, a) / 8) * 8 -- in steps, so the painter rebuilds its quads rarely
    paint(z.shape, (a << 24) | z.colour)

    local s = z.shape
    local n = math.max(4, math.min(60, math.floor(s.w * s.h / 8000)))
    local speed = live and 1 or 0.25
    local ax, ay, cx, cy = z.dx, z.dy, -z.dy, z.dx -- along its way, and across it
    for k = 1, n do
      local along = (hash(k, i) * z.len + now * speed * (0.6 + 0.8 * hash(k, i + 5))) % z.len
      local side = (hash(k, i + 13) - 0.5) * z.across + 3 * math.sin(now * 0.03 + k)
      local x = s.cx + ax * (along - z.len / 2) + cx * side
      local y = s.cy + ay * (along - z.len / 2) + cy * side
      local fade = math.min(1, along / 30, (z.len - along) / 30)
      if fade > 0 and shapes.inside(s, x, y) then
        local size = 4 + 5 * hash(k, i + 19)
        local alpha = math.floor((live and 0xB0 or 0x40) * fade)
        mote:box(x, y, size, size, 0, 0, (alpha << 24) | z.colour)
      end
    end
  end

  wa.on.draw(function()
    if not mote then mote = wa.draw.brush({ sprite = M.MOTE, blend = "add", depth = DEPTH }) end
    -- Only the zones the screen shows.
    local v = wa.world.view()
    if v.w <= 0 or v.h <= 0 then return end
    local zoom = v.zoom > 0 and v.zoom or 1
    local hw, hh = v.w / zoom / 2, v.h / zoom / 2
    local now = wa.world.frame() + wa.draw.fraction()
    for i, z in ipairs(zones) do
      local s = z.shape
      if math.abs(s.cx - v.cx) < hw + s.w / 2 + 10 and math.abs(s.cy - v.cy) < hh + s.h / 2 + 10 then one(z, i, now) end
    end
  end)
end

return M
