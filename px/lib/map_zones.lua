-- Map zones: areas a map's layer places (wa.map) that change how things move in them.
--
-- - A gravity zone (px.gravity_zone) keeps a share of the world's gravity: less makes things float, more pulls
--   them down harder. A blue field whose motes rise when it's lighter than the world and fall when it's heavier.
-- - A wind zone (px.wind_zone) pushes along its direction: drawn with the Helicopter's dash streaks. Its air also
--   reaches the vehicles and bowling balls that read the Fans' (lib/airflow).
--
-- A zone is its rectangle (`size`), or with `shape = "outline"` the polygon its `outline` corners make, to follow an
-- irregular cavern. Both draw behind the land.
--
-- They move worms in the air, missiles and mines. A standing worm stays put, and mines and missiles are pushed with
-- object:impulse, which WA doesn't wait on, so a zone never holds a turn from ending.

local M = {}

local ZONES = "sprites/map_zones/"
local FIELD, MOTE = ZONES .. "field.png", ZONES .. "mote.png"
local HELI = "sprites/helicopter/"
local STREAK = HELI .. "dash_line.png"

local GRAVITY_TINT = 0x3A7BFF
local MOTE_TINT = 0x9CC4FF

-- The worm states WA flies a worm in: only these feel a zone.
local AIRBORNE = {
  jumping = true, jump_falling = true, falling = true, tumbling = true, hit = true, blasted = true,
  parachuting = true, jetpacking = true, roping = true, bungee = true, after_rope = true, skimming = true,
}

-- Whether (x, y) is in the polygon `poly` (a list of { x, y }): even-odd, a ray to the right.
local function in_polygon(poly, x, y)
  local inside, j = false, #poly
  for i = 1, #poly do
    local a, b = poly[i], poly[j]
    if (a.y > y) ~= (b.y > y) and x < (b.x - a.x) * (y - a.y) / (b.y - a.y) + a.x then inside = not inside end
    j = i
  end
  return inside
end

local function inside(z, x, y)
  if x < z.x1 or x >= z.x2 or y < z.y1 or y >= z.y2 then return false end
  return not z.poly or in_polygon(z.poly, x, y)
end

-- Twice the polygon's signed area: positive when its corners run clockwise on screen (y down).
local function area2(poly)
  local s, j = 0, #poly
  for i = 1, #poly do
    s = s + (poly[j].x * poly[i].y - poly[i].x * poly[j].y)
    j = i
  end
  return s
end

-- The polygon cut into triangles (ear clipping), as lists of three corners. A polygon whose
-- edges cross gives what it can.
local function triangles(poly)
  local idx = {}
  for i = 1, #poly do idx[i] = i end
  local cw = area2(poly) > 0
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

-- A zone from its map object: its rectangle or outline, and a wind's way and push.
local function zone(o, kind)
  local a = o.params.size
  local z = { kind = kind, x1 = a.x1, y1 = a.y1, x2 = a.x2, y2 = a.y2 }
  local outline = o.params.outline or {}
  if o.params.shape == "outline" then
    if #outline >= 3 then
      z.poly = outline
      z.x1, z.y1, z.x2, z.y2 = math.huge, math.huge, -math.huge, -math.huge
      for _, p in ipairs(outline) do
        z.x1, z.y1 = math.min(z.x1, p.x), math.min(z.y1, p.y)
        z.x2, z.y2 = math.max(z.x2, p.x), math.max(z.y2, p.y)
      end
    else
      wa.log("Map zones: " .. o.name .. " has fewer than 3 outline corners; its rectangle is used")
    end
  end
  z.w, z.h = z.x2 - z.x1, z.y2 - z.y1
  z.cx, z.cy = z.x1 + z.w / 2, z.y1 + z.h / 2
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
  return z
end

-- The push a zone gives at (x, y), pixels/frame², from the world's gravity `g`.
local function accel(z, g)
  if z.kind == "gravity" then return 0, -g * (1 - z.keep) end
  return g * z.push * z.dx, g * z.push * z.dy
end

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
  for _, o in ipairs(gravity) do zones[#zones + 1] = zone(o, "gravity") end
  for _, o in ipairs(wind) do zones[#zones + 1] = zone(o, "wind") end
  if #zones == 0 then return nil end
  if #gravity > 0 then wa.assets.load({ sprites = { FIELD, MOTE }, gpu_prefix = ZONES }) end
  if #wind > 0 and not heli then wa.assets.load({ sprites = { STREAK }, gpu_prefix = HELI }) end

  -- The Fans' air: a column along each wind zone, its foot at the upwind edge,
  -- from the first turn, when the world's gravity is the match's.
  local airflow, blowing = require("lib/airflow"), false
  wa.on.turn_start(function()
    if blowing then return end
    blowing = true
    for _, z in ipairs(zones) do
      if z.kind == "wind" then
        airflow.add({ x = z.cx - z.dx * z.len / 2, y = z.cy - z.dy * z.len / 2, dx = z.dx, dy = z.dy,
          reach = z.len, half_width = z.across / 2, power = wa.world.gravity() * z.push, on = true })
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
        ax, ay = ax + zx, ay + zy
      end
    end
    if ax == 0 and ay == 0 then return end
    if kind == "worm" then
      body.vx, body.vy = body.vx + ax, body.vy + ay
    else
      body:impulse(ax, ay)
    end
  end, { kinds = { "worm", "missile", "mine" } })

  if wa.on.draw then
    -- Everything a zone draws sits behind the land, as the sky's own things do.
    local DEPTH = wa.depth.BEHIND_TERRAIN
    local FEATHER = 12 -- an outline's soft edge, pixels
    local field, mote, fill, edge -- brushes, made at the first draw
    local ribbon = { sprite = STREAK, blend = "alpha", depth = DEPTH, points = {} }

    -- An outline zone's fill (its triangles, as quads whose last corner repeats the third) and
    -- its soft edge (a strip out from each side), in brush:quads' lists of ten numbers.
    for _, z in ipairs(zones) do
      if z.poly and z.kind == "gravity" then
        local colour = (0x38 << 24) | GRAVITY_TINT
        z.fill = {}
        for _, t in ipairs(triangles(z.poly)) do
          local a, b, c = t[1], t[2], t[3]
          for _, n in ipairs({ a.x, a.y, b.x, b.y, c.x, c.y, c.x, c.y, 0, colour }) do z.fill[#z.fill + 1] = n end
        end
        -- The edge strip goes outward: to the left of each side for a clockwise outline.
        local turn = area2(z.poly) > 0 and 1 or -1
        z.edge = {}
        for i = 1, #z.poly do
          local p, q = z.poly[i], z.poly[i % #z.poly + 1]
          local dx, dy = q.x - p.x, q.y - p.y
          local len = math.sqrt(dx * dx + dy * dy)
          if len > 0 then
            local nx, ny = dy / len * turn * FEATHER, -dx / len * turn * FEATHER
            for _, n in ipairs({ p.x + nx, p.y + ny, q.x + nx, q.y + ny, q.x, q.y, p.x, p.y, 0, colour }) do
              z.edge[#z.edge + 1] = n
            end
          end
        end
      end
    end
    local POINTS = 8
    for j = 1, POINTS do ribbon.points[j] = { x = 0, y = 0, width = 1.5, color = 0, u = (j - 1) / (POINTS - 1) } end

    local function draw_gravity(z, i, now)
      if z.poly then
        fill:quads(z.fill)
        edge:quads(z.edge)
      else
        field:box(z.cx, z.cy, z.w, z.h, 0, 0, (0x38 << 24) | GRAVITY_TINT)
      end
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
        if fade > 0 and (not z.poly or in_polygon(z.poly, x, y)) then
          local size = 5 + 6 * hash(k, i + 19)
          mote:box(x, y, size, size, 0, 0, (math.floor(0xA0 * fade) << 24) | MOTE_TINT)
        end
      end
    end

    local function draw_wind(z, i, now)
      local ax, ay, cx, cy = z.dx, z.dy, -z.dy, z.dx -- along the wind, and across it
      local n = math.max(4, math.min(80, math.floor(z.w * z.h / 9000)))
      for k = 1, n do
        local length = 40 + 40 * hash(k, i + 3)
        local speed = (2 + 4 * hash(k, i + 5)) * (0.5 + z.push)
        local loop = z.len + length
        local start = (hash(k, i + 11) * loop + now * speed) % loop - length
        local side = (hash(k, i + 17) - 0.5) * z.across
        local wave = 6 * hash(k, i + 23)
        for j = 1, POINTS do
          local t = (j - 1) / (POINTS - 1)
          local along = start + length * t
          local off = side + wave * math.sin(along * 0.04 + k)
          local fade = math.max(0, math.min(1, along / 30, (z.len - along) / 30)) * math.sin(math.pi * t)
          local p = ribbon.points[j]
          p.x = z.cx + ax * (along - z.len / 2) + cx * off
          p.y = z.cy + ay * (along - z.len / 2) + cy * off
          if z.poly and not in_polygon(z.poly, p.x, p.y) then fade = 0 end
          p.color = (math.floor(200 * fade) << 24) | 0xFFFFFF
        end
        wa.draw.ribbon(ribbon)
      end
    end

    wa.on.draw(function()
      if not field and #gravity > 0 then
        field = wa.draw.brush({ sprite = FIELD, blend = "alpha", depth = DEPTH })
        mote = wa.draw.brush({ sprite = MOTE, blend = "add", depth = DEPTH })
        -- The field sheet's solid middle for the fill; its fading top quarter for the edge,
        -- the strip's outer side at its clear top row.
        fill = wa.draw.brush({ sprite = FIELD, blend = "alpha", depth = DEPTH, uv = { 0.45, 0.45, 0.55, 0.55 } })
        edge = wa.draw.brush({ sprite = FIELD, blend = "alpha", depth = DEPTH, uv = { 0.45, 0, 0.55, 0.25 } })
      end
      local now = wa.world.frame() + wa.draw.fraction()
      for i, z in ipairs(zones) do
        if z.kind == "gravity" then draw_gravity(z, i, now) else draw_wind(z, i, now) end
      end
    end)
  end
  return zones
end

M.inside, M.accel, M.triangles = inside, accel, triangles
return M
