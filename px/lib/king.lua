-- The King of Kill the King: WA's crowned worm on its throne, an actor with health. Blasts, guns,
-- fire and hits hurt and push it; it falls, slides to a stop and drowns, throne and worm as one.
-- Worms stand on it and the Ninja Rope holds to it while it rests: a second actor, drawn as
-- nothing, stamps its outline into the land (the Siege Ladder's top). The stamp is WA's land to
-- the body too, which can't move inside it, so it comes only once the King is still and goes
-- before anything moves it; while it rests, the King checks that real land still holds it up.
-- Art: tools/make_king_art.py.

local art = require("lib/king_art")
local turret = require("lib/turret")
local health_label = require("lib/sentry_health")
local electrical = require("lib/electrical")

local M = {}

local ART = "sprites/king/"
-- By worm.alliance, 0..5: the cap's colour.
M.COLOURS = { [0] = "red", "blue", "green", "yellow", "purple", "cyan" }
local SHEET = {}
for i = 0, 5 do SHEET[i] = ART .. "king_" .. M.COLOURS[i] .. ".png" end
local CRACKS = ART .. "cracks.png"
local GLOW = ART .. "glow.png"
local OUTLINE = { [-1] = ART .. "outline_left.png", [1] = ART .. "outline_right.png" }
local CLEAR = ART .. "clear.png" -- the outline's widest box, solid

local GLOW_RGB = 0xFFC832 -- gold
local ANIM_FRAMES = 2     -- game frames a sheet frame shows (WA's idle runs at 25 a second)
local KICK = 0.6          -- share of a hit's push the King takes: a throne is heavy
local CONTACT = 0.2       -- share of a projectile's speed it takes when one runs into it
local SLIDE_FRICTION = 0.2
local FALL_SAFE = 6       -- landing faster than this (pixels a frame) hurts
local FALL_DAMAGE = 8     -- health a pixel a frame over FALL_SAFE
local BOOM = { damage = 20, id = 100 }
local STILL_FRAMES = 3     -- frames still on the ground before the stamp comes
local CHECK_EVERY = 5     -- a resting King looks for the land under it this often
local WORM_REACH = 10     -- a worm this near the outline's box when the stamp comes passes through it
local ZAP_DAMAGE = 12     -- a Tazer or Electric Grenade arc, as it hurts a sentry, crate or drum
local LIGHTNING_HEAL = 25 -- a Lightning Strike heals the King as it heals a worm
local BEAM_RADIUS = 23    -- the Lightning beam stops this near the King's middle
-- A stage's cracks show from this share of health down (tools/make_king_art.py draws 3).
local CRACK_AT = { 0.75, 0.5, 0.25 }

local kings, by_id = {}, {}
local falls = {}
local installed = false

-- Loads the art; call while the components install.
function M.install()
  if installed then return end
  installed = true
  health_label.install()
  local sprites = { CRACKS, GLOW, OUTLINE[-1], OUTLINE[1], CLEAR }
  for i = 0, 5 do sprites[#sprites + 1] = SHEET[i] end
  wa.assets.load({ sprites = sprites, gpu_prefix = ART })
  M.register_electrical()
end

-- `fn(king, cause)` runs once when a King falls: cause "destroyed" or "drowned"
-- (in the water, or gone from the map).
function M.on_fall(fn) falls[#falls + 1] = fn end

function M.all() return kings end

-- The crack stage health leaves: 0 (none) to 3.
function M.stage(king)
  local share = king.health / king.max
  local stage = 0
  for i, at in ipairs(CRACK_AT) do
    if share <= at then stage = i end
  end
  return stage
end

local function fall(king, cause)
  if not king.alive then return end
  king.alive, king.cause = false, cause
  by_id[king.body.id] = nil
  M.unstamp(king)
  if king.body.alive then
    if cause == "destroyed" then king.body:explode(BOOM) end
    king.body:remove()
  end
  wa.log(string.format("King %s (%s) %s at %.0f,%.0f", king.name, M.COLOURS[king.alliance], cause, king.x, king.y))
  for _, fn in ipairs(falls) do fn(king, cause) end
end

local function hurt(king, damage)
  if damage <= 0 or not king.alive then return end
  king.health = math.max(0, king.health - damage)
  if king.health <= 0 then fall(king, "destroyed") end
end

local function push(king, a, vx, vy)
  M.unstamp(king)
  king.still = 0
  king.vx, king.vy = a.vx + vx, a.vy + vy
  a:warp({ x = a.x, y = a.y, vx = king.vx, vy = king.vy })
  if vy < 0 then king.planted = false end
end

local function hit(a, ev)
  local king = by_id[a.id]
  if not king then return end
  hurt(king, math.max(0, ev.damage or 0))
  if king.alive then push(king, a, (ev.vx or 0) * KICK, (ev.vy or 0) * KICK) end
end

-- Worms meet the stamp, not the body; only what flies into the King moves it.
local function touched(a, ev)
  local king = by_id[a.id]
  if not king or not ev.other or ev.other.kind == "worm" then return end
  push(king, a, (ev.vx or 0) * CONTACT, (ev.vy or 0) * CONTACT)
end

-- The outline's box in the world: left, top, right, bottom.
local function box(king)
  local left = king.x - (king.facing == 1 and art.feet_x.right or art.feet_x.left)
  local top = king.y - art.feet_y
  return left, top + art.top, left + art.w, top + art.h
end

local function overlaps(king, w)
  local left, top, right, bottom = box(king)
  return w.x >= left - WORM_REACH and w.x <= right + WORM_REACH
    and w.y >= top - WORM_REACH and w.y <= bottom + WORM_REACH
end

-- The stamp: land for worms and ropes over the resting King. A worm already inside passes
-- through it until it's clear, as a sentry's planter does.
local function stamp(king)
  local ok, s = pcall(wa.actors.spawn, {
    -- The engine stamps only a body something can hit: melee alone, which does nothing.
    sprite = OUTLINE[king.facing], x = king.x, y = king.y, origin = "bottom", owner = "none",
    persist = true, gravity = 0, grab = false,
    body = { hit_by = { melee = true }, mask = { worms = true, rope = true } },
    on = { hit = function() end },
  })
  if not ok or not s then
    wa.log("King " .. tostring(king.name) .. ": no land to stand on (" .. tostring(s) .. ")")
    return
  end
  s:gfx({ blend = "add", tint = 0 })
  king.stamp, king.passing = s, {}
  for _, w in ipairs(wa.worms.all()) do
    if overlaps(king, w) and s:collision_ignore(w, true) then king.passing[w.id] = w end
  end
  if not king.rested then
    king.rested = true
    wa.log(string.format("King %s rests at %.0f,%.0f", king.name, king.x, king.y))
  end
end

function M.unstamp(king)
  local s = king.stamp
  if not s then return end
  king.stamp, king.passing = nil, nil
  pcall(s.remove, s)
end

local function end_passages(king)
  for id, w in pairs(king.passing) do
    if w.hp <= 0 or not overlaps(king, w) then
      king.passing[id] = nil
      if king.stamp then king.stamp:collision_ignore(w, false) end
    end
  end
end

-- Real land under the feet, not the King's own stamp.
local function supported(king)
  local span = king.facing == 1 and art.feet_span.right or art.feet_span.left
  local y = math.floor(king.y) + 1
  return wa.world.trace({ x0 = king.x + span[1], y0 = y, x1 = king.x + span[2], y1 = y, radius = 0,
    with = { "terrain" }, ignore = { king.stamp } }) ~= nil
end

local function brain(a, ev)
  local king = by_id[a.id]
  if not king then return end
  if a:in_water() then fall(king, "drowned"); return end
  if king.stamp then
    -- At rest inside its stamp: WA can't move it, so look for the land under it.
    if not supported(king) then
      M.unstamp(king)
      king.planted, king.still = false, 0
    else
      end_passages(king)
      if a.sleep then a:sleep(CHECK_EVERY) end
      return
    end
  end
  local falling = king.vy
  king.x, king.y, king.vx, king.vy = a.x, a.y, a.vx, a.vy
  local planted = king.vy == 0 and a:on_feet()
  if planted and not king.planted and falling > FALL_SAFE then
    hurt(king, math.floor((falling - FALL_SAFE) * FALL_DAMAGE + 0.5))
    if not king.alive then return end
  end
  king.planted = planted
  if planted and king.vx ~= 0 then
    local vx = king.vx
    if math.abs(vx) <= SLIDE_FRICTION then vx = 0
    elseif vx > 0 then vx = vx - SLIDE_FRICTION
    else vx = vx + SLIDE_FRICTION end
    king.vx, a.vx = vx, vx
  end
  if planted and king.vx == 0 then
    king.still = king.still + 1 + (ev and ev.slept or 0)
    if king.still >= STILL_FRAMES then stamp(king) end
  else
    king.still = 0
  end
end

-- Call every frame (wa.on.frame): a King the engine freed (off the map) has fallen.
function M.frame()
  for _, king in ipairs(kings) do
    if king.alive and not king.body.alive then fall(king, "drowned") end
  end
end

-- Electric weapons (lib/electrical): an arc links to a King and hurts it, a Lightning Strike
-- heals it. Arcs slide along the King's land 10 pixels out and never reach its middle, so it is
-- also a target at its top and sides; one bolt or arc counts once a King a frame.
local function once(king, what)
  local frame = wa.world.frame()
  if king[what] == frame then return false end
  king[what] = frame
  return true
end

function M.register_electrical()
  electrical.register({
    kind = "king",
    targets = function()
      local out = {}
      for _, king in ipairs(kings) do
        if king.alive then
          local left, top, right, bottom = box(king)
          local mx, my, id = (left + right) / 2, (top + bottom) / 2, king.body.id
          out[#out + 1] = { id = id, x = mx, y = my, radius = BEAM_RADIUS, king = king }
          out[#out + 1] = { id = id, x = mx, y = top, radius = 9, king = king }
          out[#out + 1] = { id = id, x = left, y = my, radius = 9, king = king }
          out[#out + 1] = { id = id, x = right, y = my, radius = 9, king = king }
        end
      end
      return out
    end,
    zap = function(obj, side)
      local king = obj.king
      if not king.alive or not once(king, "zapped") then return end
      hurt(king, ZAP_DAMAGE)
      if king.alive then push(king, king.body, side * 1.2 * KICK, -4 * KICK) end
    end,
    strike = function(obj)
      local king = obj.king
      if not king.alive or not once(king, "struck") then return end
      king.health = king.health + LIGHTNING_HEAL -- past its starting health too, as a worm
    end,
  })
end

-- A King standing at x, y (its feet), its cap the defenders' colour. The land in its widest box
-- goes first, so it starts free of the land it was placed in.
-- spec: { name, x, y, alliance = 0..5, facing = -1 | 1, health }
function M.spawn(spec)
  local facing = spec.facing == 1 and 1 or -1
  local clear = facing == 1 and art.clear.right or art.clear.left
  wa.land.cut({ x = spec.x + clear[1], y = spec.y + clear[2], shape = "sprite", sprite = CLEAR })
  local body = wa.actors.spawn({
    sprite = false, x = spec.x, y = spec.y, origin = "bottom", owner = "none", persist = true,
    gravity = 1, grab = false,
    -- Land only: its own stamp has a native body at its feet too.
    body = { shape = OUTLINE[facing], hits = { land = true }, hit_by = "all" },
    on = { frame = brain, hit = hit, touched = touched },
  })
  local king = {
    name = spec.name, alliance = spec.alliance, facing = facing, body = body,
    health = spec.health, max = spec.health, alive = true,
    x = body.x, y = body.y, vx = 0, vy = 0, planted = false, still = 0,
  }
  kings[#kings + 1] = king
  by_id[body.id] = king
  return king
end

-- Drawing: one brush a sheet, the glow behind, the cracks and health in front.
local D = wa.depth and wa.depth.OBJECTS or 0
local GLOW_BATCH = turret.batch(GLOW, D + 1, "add")
local BATCH = {}
for i = 0, 5 do BATCH[i] = turret.batch(SHEET[i], D, nil, true) end
local CRACK_BATCH = turret.batch(CRACKS, D - 1, nil, true)
local LABELS = turret.batch(health_label.SHEET, D - 2)
local REACH = 100

local function glow_colour(frame)
  -- A slow pulse, 0.65..1 of full strength.
  local phase = (frame % 150) / 150
  local strength = 0.825 + 0.175 * math.sin(phase * 2 * math.pi)
  return (math.floor(strength * 255) << 24) | GLOW_RGB
end

if wa.on and wa.on.draw then
  wa.on.draw(function()
    if #kings == 0 then return end
    local left, top, right, bottom = turret.on_screen(REACH)
    local frame = wa.world.frame()
    local sheet_frame = (frame // ANIM_FRAMES) % art.frames
    local glow = glow_colour(frame)
    for _, king in ipairs(kings) do
      local x, y = king.x, king.y
      if king.alive and (not left or (x >= left and x <= right and y >= top and y <= bottom)) then
        local f = king.facing
        local feet = f == 1 and art.feet_x.right or art.feet_x.left
        local cx = x - feet + art.w / 2
        local cy = y - art.feet_y + art.h / 2
        local w = art.w * -f -- the art faces left
        GLOW_BATCH:put(cx, cy, w * (art.w + 16) / art.w, art.h + 16, 0, 0, glow)
        BATCH[king.alliance]:put(cx, cy, w, art.h, 0, sheet_frame, 0xFFFFFFFF, king.body)
        local stage = M.stage(king)
        if stage > 0 then
          CRACK_BATCH:put(cx, cy, w, art.h, 0, (stage - 1) * art.frames + sheet_frame, 0xFFFFFFFF, king.body)
        end
        health_label.add(LABELS, king.health, king.max, x, y - art.feet_y + art.top - 2)
      end
    end
    GLOW_BATCH:flush()
    for i = 0, 5 do BATCH[i]:flush() end
    CRACK_BATCH:flush()
    LABELS:flush()
  end)
end

return M
