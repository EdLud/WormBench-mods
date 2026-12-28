-- Map flames: the flames a map's layer places (px.flame, wa.map). Each drops one of WA's flames at its place, of the
-- kind the Flamethrower, a Napalm Strike and an oil drum leave (decay_mode "instant"), again and again: the next a
-- random gap after the last, from its shortest gap to its longest. A flame never spreads (damage 0) and is no
-- team's, and never moves the camera.
--
-- The gaps count only on frames the turn clock counts down. WA stops that clock whenever it waits for everything to
-- come to rest (after a shot, a hit, a retreat, the end of a turn), and a flame dropping meanwhile would keep it
-- waiting for ever.

local M = {}

local FRAME_MS = 20 -- WA's simulation runs 50 frames a second
-- One flame as the Fire Cluster Bomb's (its record's fire: 1500 ms, instant), dropped from rest.
local FLAME = { vx = 0, vy = 0, count = 0, duration = 1500, up_power = 100, damage = 0, decay_mode = "instant" }

local function frames(ms) return math.max(1, (ms + FRAME_MS - 1) // FRAME_MS) end

-- From the add-on's install: `list` is the map's px.flame objects.
function M.install(list)
  local burners = {}
  for _, o in ipairs(list) do
    local p = o.params
    local name = o.name ~= "" and o.name or o.type
    if p.gap_max ~= 0 and p.gap_max < p.gap_min then
      wa.log(("Map flames: %s has a longest gap (%d ms) below its shortest (%d ms); it drops no flames")
        :format(name, p.gap_max, p.gap_min))
    else
      local lo = frames(p.gap_min)
      local hi = p.gap_max == 0 and lo or frames(p.gap_max)
      burners[#burners + 1] = { x = o.x, y = o.y, lo = lo, hi = hi, left = nil, tint = p.tinted and p.colour or nil }
    end
  end
  if #burners == 0 then return end
  wa.log(("Map flames: %d"):format(#burners))

  local owner -- an actor of no team, so the flames are no team's
  local last -- the turn clock last frame
  wa.on.frame(function()
    local clock = wa.world.turn_clock()
    local counting = last ~= nil and clock < last
    last = clock
    if not counting then return end
    for _, b in ipairs(burners) do
      if not b.left then b.left = wa.random(b.lo, b.hi) end
      b.left = b.left - 1
      if b.left <= 0 then
        b.left = wa.random(b.lo, b.hi)
        if not (owner and owner.alive) then
          owner = wa.actors.spawn({ owner = "none", sprite = false, x = b.x, y = b.y })
        end
        wa.fire.spawn({ owner = owner, x = b.x, y = b.y, vx = FLAME.vx, vy = FLAME.vy, count = FLAME.count,
          duration = FLAME.duration, up_power = FLAME.up_power, damage = FLAME.damage,
          decay_mode = FLAME.decay_mode, tint = b.tint, camera = false })
      end
    end
  end)
end

return M
