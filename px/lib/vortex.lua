-- The Black Hole drum's vortex: the black hole of the Vortex Grenade
-- (wfws.vortex, made in the WFWS weapon editor), at half its size, reach and
-- strength.
--
-- The hole opens where the drum bursts and starts the void sound. It drags
-- every worm, mine, crate and oil drum within REACH toward its centre (slowly
-- at first, then faster) and pins them there. The sound's explosion is at
-- about 6.65 s; the collapse is timed to reach the burst cell on that frame,
-- and the blast lands with it, throwing everything held out in a ring.
--
-- The strip is one vertical PNG, 20 cells of 95x95 at 10 fps: cells 0..3 are
-- the rip opening, 4..8 the steady vortex (looped for the long hold), 9..19
-- the collapse, the buildup and the burst.

local trail = require("wf-lib/effects/trail")
local fx = require("wf-lib/effects/px_effects")

local M = {}

M.SHEET = "sprites/oil_drums/black_hole_vortex.png"
M.SOUND = "sounds/oil_drums/black_hole.wav"
M.SPRITES = { M.SHEET, trail.BEAM, trail.GLOW, fx.SPARK, fx.BLOB, fx.SMOKE }
M.SOUNDS = { M.SOUND }

local SIZE = 95            -- px: one cell, drawn at its own size
local FRAMES = 20          -- cells in the strip
local FRAME_SIM = 5        -- sim frames per cell (50 fps / 10)
local OPEN = 4             -- cells 0..3: the rip opening
local LOOP_FROM, LOOP_TO = 4, 8
local CLOSE_FROM = 9

-- The void clip peaks (its explosion) at 6.65 s: the burst cell and the blast
-- land on that frame.
M.BLAST_AT = 333           -- 6.66 s
local CLOSE_START = M.BLAST_AT - (FRAMES - 1 - CLOSE_FROM) * FRAME_SIM
-- The field is flipped to repel for the burst; the invisible source lingers a
-- few frames so it can push the self-moving objects it was holding.
local END_AT = M.BLAST_AT + 4

M.REACH = 175              -- px: worms and objects within this are pulled in
local CAPTURE = 14         -- px: at the centre they are pinned
local SPEED_MIN = 1.5      -- px/frame at the edge (beats gravity and friction)
local SPEED_MAX = 3.0      -- px/frame near the centre: it accelerates inward
local TURN_RATE = 0.25     -- per frame: how fast velocity turns toward the pull

M.DAMAGE = 25
local PUSH = 75            -- the outward fling's strength (75 -> ~7.5 px/frame)
local TERRAIN = 50
local BLAST_RADIUS = 50

local SUCK_PULSE = 30      -- sim frames between rings (1.2 s)
local SUCK_RIPPLE = { amplitude = 4, wavelength = 60, speed = 300, duration_ms = 900, falloff = 65 }
local OPEN_RIPPLE = { amplitude = 7, wavelength = 40, speed = 100, duration_ms = 700, falloff = 60 }

-- Live holes, oldest first: { x, y, age, owner, actor, field, blasted }.
local vortices = {}
M.vortices = vortices

-- Animation cell at `age` sim frames.
local OPEN_SIM = OPEN * FRAME_SIM
local LOOP_N = LOOP_TO - LOOP_FROM + 1
function M.cell(age)
  if age < OPEN_SIM then
    return math.min(OPEN - 1, math.floor(age / FRAME_SIM))
  elseif age < CLOSE_START then
    return LOOP_FROM + math.floor((age - OPEN_SIM) / FRAME_SIM) % LOOP_N
  end
  return math.min(FRAMES - 1, CLOSE_FROM + math.floor((age - CLOSE_START) / FRAME_SIM))
end

local function ripple(x, y, o)
  if not (wa.view and wa.view.ripple) then return end
  wa.view.ripple{ x = x, y = y, amplitude = o.amplitude, wavelength = o.wavelength,
    speed = o.speed, duration_ms = o.duration_ms, falloff = o.falloff }
end

local function inside(v, b)
  local dx, dy = v.x - b.x, v.y - b.y
  return dx * dx + dy * dy <= M.REACH * M.REACH
end

-- Is the body within reach of a hole still pulling?
local function held(b)
  for i = 1, #vortices do
    local v = vortices[i]
    if v.age < M.BLAST_AT and inside(v, b) then return true end
  end
  return false
end

-- The pull fan: a body WA holds still (grounded or wedged) is stepped along
-- the clear direction that gets it closest, so it climbs bumps and slopes.
local FAN = {}
local prev_x, prev_y = {}, {}

-- Velocity steering lets WA's physics do the work for anything moving
-- (terrain, gravity, knockback all native). A body that hasn't moved since the
-- last tick is stepped positionally; if no direction gets it closer it is
-- wedged, and a worm quivers so it isn't frozen on one frame.
local function pull(v, b)
  local is_worm = b.kind == "worm"
  local key = b.id and ((is_worm and "w" or "o") .. b.id)
  local dx, dy = v.x - b.x, v.y - b.y
  local d2 = dx * dx + dy * dy
  if d2 > M.REACH * M.REACH then
    if key then prev_x[key], prev_y[key] = nil, nil end
    return
  end
  local d = math.sqrt(d2)
  local speed = SPEED_MIN + (1 - d / M.REACH) * (SPEED_MAX - SPEED_MIN)
  local ux, uy = 0, 0
  if d > 0 then ux, uy = dx / d, dy / d end

  local stuck = false
  if key and prev_x[key] then
    local mx, my = b.x - prev_x[key], b.y - prev_y[key]
    local lim = speed * 0.35
    stuck = mx * mx + my * my < lim * lim
  end
  if key then prev_x[key], prev_y[key] = b.x, b.y end

  if d > CAPTURE and stuck then
    local step = math.min(2.0, speed)
    local best, bx, by, bvx, bvy = 0, nil, nil, nil, nil
    for i = 1, #FAN do
      local f = FAN[i]
      local rx, ry = ux * f.c - uy * f.s, ux * f.s + uy * f.c
      local px, py = b.x + rx * step, b.y + ry * step
      local ok
      if is_worm then
        ok = b:fits(px, py)
      else
        ok = not wa.world.collides{ x = px, y = py, radius = 5, with = { "terrain" }, ignore = { b } }
      end
      if ok then
        local prog = d2 - ((v.x - px) * (v.x - px) + (v.y - py) * (v.y - py))
        if prog > best then best, bx, by, bvx, bvy = prog, px, py, rx, ry end
      end
    end
    if bx then
      b.x, b.y = bx, by
      ux, uy = bvx, bvy
      if key then prev_x[key], prev_y[key] = bx, by end
    elseif is_worm then
      local q = (wa.world.frame() % 2 == 0) and 1.5 or -1.5
      local dirs = { { -uy, ux }, { uy, -ux }, { 0, -1 }, { 0, 1 }, { -ux, -uy } }
      local shook = false
      for i = 1, #dirs do
        local t = dirs[i]
        local px, py = b.x + t[1] * q, b.y + t[2] * q
        if b:fits(px, py) then
          b.x, b.y = px, py
          if key then prev_x[key], prev_y[key] = px, py end
          shook = true
          break
        end
      end
      if not shook then
        -- Even the shake is blocked: a tiny bob keeps it from freezing.
        b.y = b.y + q * 0.6
        if key then prev_x[key], prev_y[key] = b.x, b.y end
      end
    end
  end

  if stuck then
    -- Don't press a wedged body into the land (that reads as impacts); the
    -- positional step above moves it instead.
    b.vx, b.vy = 0, 0
  else
    local tvx, tvy = 0, 0
    if d > CAPTURE then tvx, tvy = ux * speed, uy * speed end
    b.vx = b.vx + (tvx - b.vx) * TURN_RATE
    b.vy = b.vy + (tvy - b.vy) * TURN_RATE
  end
end

-- Everything within reach, worms first, then mines, crates and oil drums.
local function bodies_in(v)
  local out = {}
  for _, w in ipairs(wa.worms.all()) do
    if w.hp > 0 and inside(v, w) then out[#out + 1] = w end
  end
  for _, list in ipairs({ wa.mines.all(), wa.crates.all(), wa.oil.all() }) do
    for _, o in ipairs(list) do
      if inside(v, o) then out[#out + 1] = o end
    end
  end
  return out
end

-- Throw everything held outward in a ring: an even spread around the centre
-- with a little jitter and speed variation, a circle of debris.
local function scatter(v)
  local bodies = bodies_in(v)
  local n = #bodies
  if n == 0 then return end
  local base = wa.random(0, 3599) / 10 * math.pi / 180
  for i = 1, n do
    local b = bodies[i]
    local jitter = (wa.random(0, 300) - 150) / 10 * math.pi / 180
    local a = base + (i - 1) * 2 * math.pi / n + jitter
    local speed = (PUSH / 10) * (0.7 + wa.random(0, 60) / 100)
    local vx, vy = wa.math.cos(a) * speed, wa.math.sin(a) * speed
    if b.kind == "worm" then
      -- WA's fling, so a worm resting on the ground still comes out.
      b:release(vx, vy, { tumble = true })
    else
      b.vx, b.vy = vx, vy
    end
  end
end

-- The void sound at the hole. A DLL up to 1.0.0 plays only from a body: a
-- hidden speaker that frees itself once the clip has run (8.6 s, past the blast).
local SOUND_LIFE = 450
local function play_at(x, y, owner)
  if pcall(wa.sound.play, { x = x, y = y }, M.SOUND, 10) then return end
  local born = wa.world.frame()
  local a = wa.actors.spawn{
    sprite = false, visible = false, owner = owner or "none", x = x, y = y, persist = true,
    on = { frame = function(self)
      if wa.world.frame() - born >= SOUND_LIFE then self:remove() end
    end },
  }
  if a then wa.sound.play(a, M.SOUND, 10) end
end

local function finish(v)
  for i = #vortices, 1, -1 do
    if vortices[i] == v then
      table.remove(vortices, i)
      return
    end
  end
end

local function tick(v)
  v.age = v.age + 1
  -- Drag and pin until the frame it bursts; on that frame the blast's fling is
  -- left alone so it throws everything out.
  if v.age < M.BLAST_AT then
    for _, w in ipairs(wa.worms.all()) do
      if w.hp > 0 then pull(v, w) end
    end
    for _, list in ipairs({ wa.mines.all(), wa.crates.all(), wa.oil.all() }) do
      for _, o in ipairs(list) do pull(v, o) end
    end
    if v.age % SUCK_PULSE == 0 then ripple(v.x, v.y, SUCK_RIPPLE) end
  end
  if v.age == M.BLAST_AT and not v.blasted then
    v.blasted = true
    -- Damage and crater only; the outward fling is the ring below.
    wa.world.blast{
      x = v.x, y = v.y, owner = v.owner,
      damage = M.DAMAGE, radius = BLAST_RADIUS, push_pct = 0, terrain_radius = TERRAIN,
    }
    -- After the blast: a fling before it would be overwritten by its knockback.
    scatter(v)
    -- Flip the field for the burst, its source moved off the centre so the
    -- fling leaves in a random direction, as the ring does.
    if v.field then
      v.field.polarity = "repel"
      v.field.strength = 500000
      v.field.max_force = 15
      local ang = wa.random(0, 359) * math.pi / 180
      v.actor.x = v.x + wa.math.cos(ang) * 12
      v.actor.y = v.y + wa.math.sin(ang) * 12
    end
    fx.burst{
      x = v.x, y = v.y, owner = v.owner,
      radius = 35, r = 150, g = 90, b = 255, thickness = 17, noise = 2,
      duration = 12, fade = 0.72, grow = 1.9, live = 14, ellipse = { 1, 1 }, segments = 90,
      smoke = { count = 5, kinds = 2, r = 90, g = 60, b = 200 },
      rebuffer = false,
    }
    -- The shockwave, the blast's size.
    ripple(v.x, v.y, { amplitude = 19, wavelength = 90, speed = 450, duration_ms = 900, falloff = 45 })
  end
  if v.age >= END_AT then
    if v.actor then v.actor:remove() end
    v.actor = nil
    finish(v)
  end
end

-- Opens a hole at (x, y). `owner` is the worm the blast is credited to, or nil
-- for no team's.
function M.start(x, y, owner)
  local v = { x = x, y = y, age = 0, owner = owner }
  v.actor = wa.actors.spawn{
    sprite = false, owner = owner or "none", x = x, y = y, persist = true,
    holds_turn = true, -- the next turn waits for the burst
    on = { frame = function()
      if v.actor then tick(v) end
    end },
  }
  if not v.actor then return nil end
  vortices[#vortices + 1] = v
  -- A shared attract field, so objects that move themselves (the cannonball,
  -- the bowling balls) are dragged in too: they sample `wa.magnetism`.
  -- `native = false` leaves stock mines and missiles to `pull`, which moves
  -- them without a second force.
  v.field = wa.magnetism.field{
    source = v.actor, range = M.REACH, strength = 245000, max_force = 4,
    softening = 10, polarity = "attract", native = false,
  }
  play_at(x, y, owner)
  ripple(x, y, OPEN_RIPPLE)
  return v
end

local installed = false

-- From the add-on's install, after its assets (M.SPRITES, M.SOUNDS) load.
function M.install()
  if installed then return end
  installed = true
  for _, deg in ipairs({ 0, 20, -20, 40, -40, 60, -60, 75, -75 }) do
    local rad = deg * math.pi / 180
    FAN[#FAN + 1] = { c = wa.math.cos(rad), s = wa.math.sin(rad) }
  end

  -- The pull drags bodies in small steps, which can register as tiny fall or
  -- impact hurts; eat those so the worm's pain voice doesn't spam. Real blasts
  -- (the burst, a mine mid-suck) go through.
  wa.on.hurt(function(hit)
    if hit.phase ~= "pre" or hit.kind == "blast" then return end
    if hit.worm and held(hit.worm) then return "eat" end
  end)
  -- And the hit and impact notices WA would turn into a voice, until it bursts.
  wa.on.worm_message(function(worm)
    if held(worm) then return "eat" end
  end, { msgs = { wa.msg.HIT, wa.msg.IMPACT } })
  wa.on.turn_end(function()
    prev_x, prev_y = {}, {}
  end)

  -- The burst's animation, over the worms as the hole is.
  fx.install{ trail = false, depth = { burst = wa.depth.FRONT } }

  if wa.on.draw then
    local hole = wa.draw.brush{ sprite = M.SHEET, blend = "alpha", depth = wa.depth.FRONT }
    wa.on.draw(function()
      if #vortices == 0 then return end
      local frac = wa.draw.fraction and wa.draw.fraction() or 0
      for i = 1, #vortices do
        local v = vortices[i]
        if v.age < M.BLAST_AT then
          hole:box(v.x, v.y, SIZE, SIZE, 0, M.cell(v.age + frac), 0xFFFFFFFF)
        end
      end
    end)
  end
end

return M
