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
-- A crate that touches a zone (9 px from its middle) bursts, as in a Blast Zone, even while the zone rests; it
-- costs no throw.
--
-- The hit is no team's (wa.on.frame). Its damage and the worm's loss of control are WA's, as for any other hit.
-- It glows in its colour behind the land, motes drifting the way it throws.

local shapes = require("wf-lib/map_shapes")
local glow = require("wf-lib/zone_glow")

local M = {}

local FPS = 50 -- WA's frames a second: the speeds are pixels a second
local REACH = 6 -- a worm's radius
local CRATE_REACH = 9 -- a crate's radius, as lib/px_zone's

-- A worm WA is killing feels nothing.
local GONE = { dying = true, drowning = true, dead = true }

local function touches(z, x, y, reach)
  reach = reach or REACH
  local s = z.shape
  if x < s.x1 - reach or x >= s.x2 + reach or y < s.y1 - reach or y >= s.y2 + reach then return false end
  local inside = shapes.inside
  return inside(s, x, y) or inside(s, x - reach, y) or inside(s, x + reach, y)
    or inside(s, x, y - reach) or inside(s, x, y + reach)
end

local function zone(o)
  local p = o.params
  -- Drawn by wf-lib/zone_glow, its motes drifting the way it throws.
  local z = glow.zone(shapes.of(o, "rectangle"), p.colour, p.direction)
  z.name, z.direction, z.spread, z.damage, z.pushes, z.left = o.name, p.direction, p.spread, p.damage, p.pushes, p.pushes
  z.slowest = math.min(p.speed_min, p.speed_max) / FPS
  z.fastest = math.max(p.speed_min, p.speed_max) / FPS
  z.inside = {} -- worm id -> true while it touches the zone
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

-- At install: `objects` are wa.map.objects("px.damage_zone"). Returns the zones, nil without any.
function M.install(objects)
  if #objects == 0 then return nil end
  local zones = {}
  for _, o in ipairs(objects) do zones[#zones + 1] = zone(o) end
  glow.load()

  -- Worms already in a zone before the first turn (placed there) count as in it, not as coming in.
  local started = false
  wa.on.turn_start(function()
    started = true
    for _, z in ipairs(zones) do z.left = z.pushes end
  end)

  local burst = {} -- crate id -> true once hit: it is bursting

  wa.on.frame(function()
    for _, c in ipairs(wa.crates.all()) do
      if not burst[c.id] then
        for _, z in ipairs(zones) do
          if touches(z, c.x, c.y, CRATE_REACH) then
            burst[c.id] = true
            -- WA bursts a crate whatever the damage (1..1000).
            c:hit(math.max(1, z.damage), 0, 0)
            z.flash = wa.world.frame()
            break
          end
        end
      end
    end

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

  glow.draw(zones, function(z) return z.left == 0 end)
  return zones
end

M.touches, M.throw = touches, throw
return M
