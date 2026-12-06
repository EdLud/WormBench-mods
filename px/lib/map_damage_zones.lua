-- Damage zones: areas a map's layer places (wa.map, px.damage_zone) that throw a worm out the moment it touches them.
--
-- A worm that comes into one takes the zone's damage and is thrown its way, give or take half its spread, at a speed
-- between its slowest and fastest, both picked at random (wa.random: the same on every machine). After its pushes
-- for the turn it goes dim and leaves worms alone until the next turn starts.
--
-- Only coming in throws a worm: one already in the zone (it ended its turn there, came in while the zone was spent,
-- or was thrown and landed back in it) is left alone until it has left. A worm touches a zone when its middle, or a
-- point 6 px from it up, down, left or right, is in it.
--
-- The hit is no team's (wa.on.frame). Its damage and the worm's loss of control are WA's, as for any other hit.
-- It glows in its colour behind the land, motes drifting the way it throws.

local shapes = require("wf-lib/map_shapes")

local M = {}

local MOTE = "sprites/map_zones/mote.png"
local FPS = 50 -- WA's frames a second: the speeds are pixels a second
local REACH = 6 -- a worm's radius
local FLASH = 25 -- frames a throw lights the zone up for

-- A worm WA is killing feels nothing.
local GONE = { dying = true, drowning = true, dead = true }

local function touches(z, x, y)
  local s = z.shape
  if x < s.x1 - REACH or x >= s.x2 + REACH or y < s.y1 - REACH or y >= s.y2 + REACH then return false end
  local inside = shapes.inside
  return inside(s, x, y) or inside(s, x - REACH, y) or inside(s, x + REACH, y)
    or inside(s, x, y - REACH) or inside(s, x, y + REACH)
end

local function zone(o)
  local p = o.params
  local s = shapes.of(o, "rectangle")
  local slow, fast = math.min(p.speed_min, p.speed_max), math.max(p.speed_min, p.speed_max)
  local r = p.direction * math.pi / 180
  local z = {
    name = o.name, shape = s, direction = p.direction, spread = p.spread, slowest = slow / FPS, fastest = fast / FPS,
    damage = p.damage, pushes = p.pushes, left = p.pushes, colour = p.colour & 0xFFFFFF,
    inside = {}, -- worm id -> true while it touches the zone
    flash = nil, -- the frame of its last throw
    dx = wa.math.cos(r), dy = wa.math.sin(r),
  }
  -- Its extent along its way and across it, for the motes.
  z.len = math.abs(s.w * z.dx) + math.abs(s.h * z.dy)
  z.across = math.abs(s.w * z.dy) + math.abs(s.h * z.dx)
  return z
end

-- The throw: its way and speed picked at random, in pixels/frame.
local function throw(z)
  local deg = z.direction
  if z.spread > 0 then deg = deg + wa.random(0, z.spread * 10) / 10 - z.spread / 2 end
  local speed = z.slowest
  if z.fastest > z.slowest then speed = speed + (z.fastest - z.slowest) * wa.random(0, 1000) / 1000 end
  local r = deg * math.pi / 180
  return speed * wa.math.cos(r), speed * wa.math.sin(r)
end

-- A small hash, the same on every machine: where the i-th mote sits.
local function hash(i, salt)
  local h = (i * 2654435761 + salt * 40503) % 4294967296
  h = ((h ~ (h >> 15)) * 2246822519) % 4294967296
  return (h % 100000) / 100000
end

-- At install: `objects` are wa.map.objects("px.damage_zone"); `loaded` whether the gravity zones have loaded the
-- shapes' and the mote's art already. Returns the zones, nil without any.
function M.install(objects, loaded)
  if #objects == 0 then return nil end
  local zones = {}
  for _, o in ipairs(objects) do zones[#zones + 1] = zone(o) end
  if not loaded then
    shapes.load_art()
    wa.assets.load({ sprites = { MOTE }, gpu_prefix = "sprites/map_zones/" })
  end

  -- Worms already in a zone before the first turn (placed there) count as in it, not as coming in.
  local started = false
  wa.on.turn_start(function()
    started = true
    for _, z in ipairs(zones) do z.left = z.pushes end
  end)

  wa.on.frame(function()
    local worms = wa.worms.all()
    local thrown = {} -- one throw a worm a frame, where zones overlap
    for _, z in ipairs(zones) do
      local inside = z.inside
      for _, w in ipairs(worms) do
        local id = w.id
        if GONE[w.state] or not touches(z, w.x, w.y) then
          inside[id] = nil
        elseif not inside[id] then
          inside[id] = true
          if started and z.left > 0 and not thrown[id] then
            thrown[id] = true
            local vx, vy = throw(z)
            w:hit{ amount = z.damage, vx = vx, vy = vy }
            z.left = z.left - 1
            z.flash = wa.world.frame()
          end
        end
      end
    end
  end)

  if wa.on.draw then
    -- Added light behind the land, as the sky's own things are drawn.
    local DEPTH = wa.depth.BEHIND_TERRAIN
    local paint = shapes.painter(DEPTH, "add")
    local mote -- a brush, made at the first draw

    local function draw(z, i, now)
      local live = z.left > 0
      -- A slow pulse while it can throw, dim once it's spent, bright for a moment after each throw.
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
      if not mote then mote = wa.draw.brush({ sprite = MOTE, blend = "add", depth = DEPTH }) end
      -- Only the zones the screen shows.
      local v = wa.world.view()
      if v.w <= 0 or v.h <= 0 then return end
      local zoom = v.zoom > 0 and v.zoom or 1
      local hw, hh = v.w / zoom / 2, v.h / zoom / 2
      local now = wa.world.frame() + wa.draw.fraction()
      for i, z in ipairs(zones) do
        local s = z.shape
        if math.abs(s.cx - v.cx) < hw + s.w / 2 + 10 and math.abs(s.cy - v.cy) < hh + s.h / 2 + 10 then draw(z, i, now) end
      end
    end)
  end
  return zones
end

M.touches, M.throw = touches, throw
return M
