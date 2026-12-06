-- Map zones: areas a map's layer places (wa.map) that change how things move in them.
--
-- - A gravity zone (px.gravity_zone) keeps a share of the world's gravity: less makes things float, more pulls
--   them down harder. A blue field whose motes rise when it's lighter than the world and fall when it's heavier.
--   A worm keeps that share of its own gravity (worm.gravity): Wings, with none, feel nothing.
-- - A wind zone (px.wind_zone) pushes along its direction: drawn with the Helicopter's dash streaks. Its air also
--   reaches the bowling balls that read the Fans' (lib/airflow).
--
-- The vehicles that take their worm and move it themselves (the Hang-Glider, the Hot Air Balloon) read both with
-- M.gravity and M.wind, as the push on the worm never reaches them.
--
-- A zone is a circle, a rectangle or an outline (wf-lib/map_shapes), the outline to follow an irregular cavern.
-- Everything it draws sits behind the land.
--
-- They move worms in the air, and missiles and mines (through object:impulse). A standing worm stays put, and so does
-- a mine or missile lying on land: WA lets a body rest only once both its speeds are 0 with land below it, and a
-- zone pulling on one there keeps it bouncing in place (in a 200% zone the pull passes the 0.4 px/frame below which
-- WA stops a bounce), so the turn never ends, or the first one never starts. A zone that would lift it still does.

local shapes = require("wf-lib/map_shapes")

local M = {}

local HELI = "sprites/helicopter/"
local STREAK = HELI .. "dash_line.png"
local MOTE = "sprites/map_zones/mote.png"

local GRAVITY_TINT = 0x3A7BFF
local MOTE_TINT = 0x9CC4FF

-- The worm states WA flies a worm in: only these feel a zone.
local AIRBORNE = {
  jumping = true, jump_falling = true, falling = true, tumbling = true, hit = true, blasted = true,
  parachuting = true, jetpacking = true, roping = true, bungee = true, after_rope = true, skimming = true,
}

local function inside(z, x, y)
  return shapes.inside(z.shape, x, y)
end

-- A mine or missile on land: a circle of 3 px two pixels under its centre meets it, as it does under every
-- mine lying still or bouncing in place.
local GROUND = { x = 0, y = 0, radius = 3, with = { "terrain" } }
local function lying(body)
  GROUND.x, GROUND.y = body.x, body.y + 2
  return wa.world.collides(GROUND)
end

-- A zone from its map object: its shape, and a gravity's share or a wind's way and push.
local function zone(o, kind)
  local s = shapes.of(o, "rectangle")
  local z = { kind = kind, shape = s, x1 = s.x1, y1 = s.y1, x2 = s.x2, y2 = s.y2, w = s.w, h = s.h, cx = s.cx, cy = s.cy }
  if kind == "gravity" then
    z.keep = o.params.gravity_pct / 100
  else
    local r = o.params.direction * math.pi / 180
    z.dx, z.dy = wa.math.cos(r), wa.math.sin(r)
    z.push = o.params.strength_pct / 100
    -- Its extent along the wind and across it, for the streaks and the Fans' air.
    z.len = math.abs(z.w * z.dx) + math.abs(z.h * z.dy)
    z.across = math.abs(z.w * z.dy) + math.abs(z.h * z.dx)
  end
  -- How far its drawing reaches past its centre on each axis: the motes wobble 4 px sideways and are up to 11 px
  -- wide; a streak runs along the wind over `len` and across it over `across`, waving 6 px past it.
  if kind == "gravity" then
    z.reach_x, z.reach_y = z.w / 2 + 10, z.h / 2 + 10
  else
    local ax, ay = math.abs(z.dx), math.abs(z.dy)
    local side = z.across / 2 + 8
    z.reach_x, z.reach_y = ax * z.len / 2 + ay * side, ay * z.len / 2 + ax * side
  end
  return z
end

-- The push a zone gives at (x, y), pixels/frame², from the world's gravity `g`.
local function accel(z, g)
  if z.kind == "gravity" then return 0, -g * (1 - z.keep) end
  return g * z.push * z.dx, g * z.push * z.dy
end

-- This match's gravity and wind zones, for M.gravity and M.wind.
local gravities, winds = {}, {}

-- A small hash, the same on every machine: where the i-th mote or streak sits.
local function hash(i, salt)
  local h = (i * 2654435761 + salt * 40503) % 4294967296
  h = ((h ~ (h >> 15)) * 2246822519) % 4294967296
  return (h % 100000) / 100000
end

-- At install: `gravity` and `wind` are wa.map.objects of the two kinds;
-- `heli` whether the Helicopter is placed, whose claim loads the streak.
-- Returns the zones, nil without any.
function M.install(gravity, wind, heli)
  local zones = {}
  gravities, winds = {}, {}
  for _, o in ipairs(gravity) do
    zones[#zones + 1] = zone(o, "gravity")
    gravities[#gravities + 1] = zones[#zones]
  end
  for _, o in ipairs(wind) do
    zones[#zones + 1] = zone(o, "wind")
    winds[#winds + 1] = zones[#zones]
  end
  if #zones == 0 then return nil end
  if #gravity > 0 then
    shapes.load_art()
    wa.assets.load({ sprites = { MOTE }, gpu_prefix = "sprites/map_zones/" })
  end
  if #wind > 0 and not heli then wa.assets.load({ sprites = { STREAK }, gpu_prefix = HELI }) end

  -- The Fans' air, for the bowling balls: a column along each wind zone, its foot at the upwind edge,
  -- from the first turn, when the world's gravity is the match's.
  local airflow, blowing = require("lib/airflow"), false
  wa.on.turn_start(function()
    if blowing then return end
    blowing = true
    for _, z in ipairs(zones) do
      if z.kind == "wind" then
        airflow.add({ x = z.cx - z.dx * z.len / 2, y = z.cy - z.dy * z.len / 2, dx = z.dx, dy = z.dy,
          reach = z.len, half_width = z.across / 2, power = wa.world.gravity() * z.push, on = true, zone = true })
      end
    end
  end)

  wa.on.body_move(function(body)
    local kind = body.kind or "worm"
    if kind == "worm" and not AIRBORNE[body.state] then return end
    local x, y = body.x, body.y
    local g, ax, ay = wa.world.gravity(), 0, 0
    for _, z in ipairs(zones) do
      if inside(z, x, y) then
        local zx, zy = accel(z, g)
        if z.kind == "gravity" and kind == "worm" then zy = zy * body.gravity end
        ax, ay = ax + zx, ay + zy
      end
    end
    if ax == 0 and ay == 0 then return end
    if kind ~= "worm" and g + ay >= 0 and lying(body) then return end
    if kind == "worm" then
      body.vx, body.vy = body.vx + ax, body.vy + ay
    else
      body:impulse(ax, ay)
    end
  end, { kinds = { "worm", "missile", "mine" } })

  if wa.on.draw then
    -- Everything a zone draws sits behind the land, as the sky's own things do.
    local DEPTH = wa.depth.BEHIND_TERRAIN
    local paint = shapes.painter(DEPTH)
    local mote -- a brush, made at the first draw
    local ribbon = { sprite = STREAK, blend = "alpha", depth = DEPTH, points = {} }
    local POINTS = 8
    -- Each point's place along its streak, and its fade toward the ends.
    local AT, BULGE = {}, {}
    for j = 1, POINTS do
      AT[j] = (j - 1) / (POINTS - 1)
      BULGE[j] = math.sin(math.pi * AT[j])
      ribbon.points[j] = { x = 0, y = 0, width = 1.5, color = 0, u = AT[j] }
    end

    -- A wind zone's streaks, worked out once: their length, speed, start, place across the wind and wave.
    local function streaks(z, i)
      local list = {}
      for k = 1, math.max(4, math.min(80, math.floor(z.w * z.h / 9000))) do
        local length = 40 + 40 * hash(k, i + 3)
        list[k] = {
          length = length,
          speed = (2 + 4 * hash(k, i + 5)) * (0.5 + z.push),
          loop = z.len + length,
          start = hash(k, i + 11) * (z.len + length),
          side = (hash(k, i + 17) - 0.5) * z.across,
          wave = 6 * hash(k, i + 23),
        }
      end
      return list
    end
    for i, z in ipairs(zones) do
      if z.kind == "wind" then z.streaks = streaks(z, i) end
    end

    local function draw_gravity(z, i, now)
      paint(z.shape, (0x38 << 24) | GRAVITY_TINT)
      local n = math.max(6, math.min(120, math.floor(z.w * z.h / 6000)))
      -- Rising when lighter than the world, falling when heavier, faster the further from it.
      local pull = z.keep - 1
      local drift = math.max(0.2, math.min(3, math.abs(pull) * 2))
      for k = 1, n do
        local speed = (0.15 + 0.35 * hash(k, i)) * drift
        local travel = (hash(k, i + 7) * z.h + now * speed) % z.h
        local y = pull > 0 and z.y1 + travel or z.y2 - travel
        local x = z.x1 + hash(k, i + 13) * z.w + 4 * math.sin(now * 0.02 + k)
        local fade = math.min(1, (z.y2 - y) / 40, (y - z.y1) / 40)
        if fade > 0 and inside(z, x, y) then
          local size = 5 + 6 * hash(k, i + 19)
          mote:box(x, y, size, size, 0, 0, (math.floor(0xA0 * fade) << 24) | MOTE_TINT)
        end
      end
    end

    -- `l, t, r, b`: the part of the world on screen.
    local function draw_wind(z, now, l, t, r, b)
      local ax, ay, cx, cy = z.dx, z.dy, -z.dy, z.dx -- along the wind, and across it
      local x0, y0 = z.cx - ax * z.len / 2, z.cy - ay * z.len / 2 -- where the wind comes in
      local rect = z.shape.kind == "rect"
      for k, st in ipairs(z.streaks) do
        local length = st.length
        local start = (st.start + now * st.speed) % st.loop - length
        -- Only the streaks the screen shows: the box round its two ends, its wave and width past them.
        local sx, sy = x0 + cx * st.side, y0 + cy * st.side
        local ex, ey = sx + ax * (start + length), sy + ay * (start + length)
        sx, sy = sx + ax * start, sy + ay * start
        local reach = st.wave + 2
        if math.min(sx, ex) - reach < r and math.max(sx, ex) + reach > l
            and math.min(sy, ey) - reach < b and math.max(sy, ey) + reach > t then
          for j = 1, POINTS do
            local along = start + length * AT[j]
            local off = st.side + st.wave * math.sin(along * 0.04 + k)
            local fade = math.max(0, math.min(1, along / 30, (z.len - along) / 30)) * BULGE[j]
            local p = ribbon.points[j]
            p.x = z.cx + ax * (along - z.len / 2) + cx * off
            p.y = z.cy + ay * (along - z.len / 2) + cy * off
            if not rect and not inside(z, p.x, p.y) then fade = 0 end
            p.color = (math.floor(200 * fade) << 24) | 0xFFFFFF
          end
          wa.draw.ribbon(ribbon)
        end
      end
    end

    wa.on.draw(function()
      if not mote and #gravity > 0 then mote = wa.draw.brush({ sprite = MOTE, blend = "add", depth = DEPTH }) end
      -- Only the zones the screen shows: a map can have many, most of them out of sight.
      local v = wa.world.view()
      if v.w <= 0 or v.h <= 0 then return end
      local zoom = v.zoom > 0 and v.zoom or 1
      local hw, hh = v.w / zoom / 2, v.h / zoom / 2
      local now = wa.world.frame() + wa.draw.fraction()
      for i, z in ipairs(zones) do
        if math.abs(z.cx - v.cx) < hw + z.reach_x and math.abs(z.cy - v.cy) < hh + z.reach_y then
          if z.kind == "gravity" then
            draw_gravity(z, i, now)
          else
            draw_wind(z, now, v.cx - hw, v.cy - hh, v.cx + hw, v.cy + hh)
          end
        end
      end
    end)
  end
  return zones
end

-- The share of gravity the gravity zones at (x, y) keep, 1 outside them: for a vehicle that takes its worm and
-- moves it itself, to scale its own gravity by.
function M.gravity(x, y)
  local keep = 1
  for _, z in ipairs(gravities) do
    if inside(z, x, y) then keep = keep + z.keep - 1 end
  end
  return keep
end

-- The wind zones' push at (x, y), pixels/frame² on each axis, as a worm in the air there gets it: for such a
-- vehicle too.
function M.wind(x, y)
  local ax, ay = 0, 0
  if #winds == 0 then return ax, ay end
  local g = wa.world.gravity()
  for _, z in ipairs(winds) do
    if inside(z, x, y) then
      local zx, zy = accel(z, g)
      ax, ay = ax + zx, ay + zy
    end
  end
  return ax, ay
end

M.inside, M.accel, M.triangles = inside, accel, shapes.triangles
return M
