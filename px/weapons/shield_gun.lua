-- Shield Gun: fires a shot that raises a 100-pixel disc of land where it bursts, leaving the worms it covers free.

local holds = require("wf-lib/holds")
local fx = require("wf-lib/effects/px_effects")
local trail = require("wf-lib/effects/trail")
local glow = require("lib/shield_glow")
local weapon = {}
local ART = "sprites/shield_gun/"
local SHIELD = ART .. "shield.png" -- the land: Project X's ring, 15 pixels thick, blue to pink
-- Its glow, which land can't hold: Project X's fade inside the ring in pink, and the
-- same fade outward from the rim in blue, drawn on the land. Each edge pixel of the
-- ring has a frame, the glow along its ray, shown while that pixel is land.
local GLOW = ART .. "shield_glow.png"
local CHECK_EVERY = 5 -- frames between looks at the rings
local WHITE = 0xFFFFFFFF
local SHIELDS_MAX = 32
local WOOSH = "sounds/shield_gun/shield_woosh.wav"

local BOX = 55 -- Project X frees what is within 55 px each way of the burst
-- No land is above the map's top row, so a shield crossing it is cut off there: it goes
-- down until it fits, its middle 50 px (its half) below the top. Project X's was cut off.
local HALF = 50
local HOLE = 8 -- each of the four holes around a covered mine, crate or drum
local PIXEL = ART .. "pixel.png" -- a one-pixel cut

-- WA's worm shape is 9x16 with its hotspot at (4, 9); one more column for its
-- sub-pixel shift, and 4 pixels of headroom above it.
local WORM_LEFT, WORM_RIGHT, WORM_TOP, WORM_BOTTOM = -4, 5, -13, 6

-- Raised shields: x, y, whether each glow frame's edge pixel is still land, and the
-- boxes that draw the lit ones (wa.draw.brush's seven numbers a box), with their count.
local shields = {}

local function edge_is_land(s, k)
  local p = glow.places
  return wa.land.solid(s.x + p[k * 4 - 3], s.y + p[k * 4 - 2])
end

local function draw_list(s)
  local list, n, p, size = {}, 0, glow.places, glow.size
  for k = 1, #s.lit do
    if s.lit[k] then
      local at = n * 7
      list[at + 1], list[at + 2] = s.x + p[k * 4 - 1], s.y + p[k * 4]
      list[at + 3], list[at + 4], list[at + 5], list[at + 6], list[at + 7] = size, size, 0, k - 1, WHITE
      n = n + 1
    end
  end
  s.list, s.count = list, n
end

-- An edge pixel blasted away takes the glow beyond it; a shield with none left is forgotten.
local function check_rings()
  for i = #shields, 1, -1 do
    local s, changed = shields[i], false
    for k = 1, #s.lit do
      if s.lit[k] and not edge_is_land(s, k) then s.lit[k], changed = false, true end
    end
    if changed then draw_list(s) end
    if s.count == 0 then table.remove(shields, i) end
  end
end

-- Project X cuts four small holes at each corner of a covered object, so the shield buries nothing.
local function free(x, y)
  for _, d in ipairs({ { -5, 5 }, { -5, -5 }, { 5, 5 }, { 5, -5 } }) do
    wa.land.cut{ x = x + d[1], y = y + d[2], shape = "circle", radius = HOLE }
  end
end

-- The air in a worm's box before the shield: the pixels the shield must leave out.
local function worm_air(w, out)
  local wx, wy = w.x // 1, w.y // 1
  for y = wy + WORM_TOP, wy + WORM_BOTTOM do
    for x = wx + WORM_LEFT, wx + WORM_RIGHT do
      if not wa.land.solid(x, y) then out[#out + 1] = x; out[#out + 1] = y end
    end
  end
end

local function raise(ev)
  local x, y = ev.x // 1, math.max(ev.y // 1, HALF)
  local near = { near = { x, y, BOX * 1.5 } }
  local function covered(obj)
    return math.abs(obj.x - x) <= BOX and math.abs(obj.y - y) <= BOX
  end
  local air = {}
  for _, w in ipairs(wa.worms.all(near)) do
    if w.hp > 0 and covered(w) then worm_air(w, air) end
  end
  wa.land.stamp{ sprite = SHIELD, frame = 0, x = x, y = y, true_colour = true }
  -- The shield never fills a worm's place: what was air there is cut back, one pixel at a time.
  for i = 1, #air, 2 do
    local px, py = air[i], air[i + 1]
    if wa.land.solid(px, py) then wa.land.cut{ x = px, y = py, shape = "sprite", sprite = PIXEL, frame = 0 } end
  end
  for _, list in ipairs({ wa.mines.all(near), wa.crates.all(near), wa.oil.all(near) }) do
    for _, obj in ipairs(list) do
      if covered(obj) then free(obj.x // 1, obj.y // 1) end
    end
  end
  -- Lit where the ring stands once it's up: none by the holes round worms and objects.
  local shield = { x = x, y = y, lit = {} }
  for k = 1, #glow.places // 4 do shield.lit[k] = edge_is_land(shield, k) end
  draw_list(shield)
  if #shields >= SHIELDS_MAX then table.remove(shields, 1) end
  shields[#shields + 1] = shield
  if ev.worm then wa.sound.play(ev.worm, WOOSH) end
  -- Project X's CEffectManager(this, x, y, 4, 30, 13, 0.001, 70, 10, 180), exploding,
  -- beam 30, glow 13, vanishing at 0.5: a purple ring that bursts out to the shield's rim.
  fx.burst{ x = x, y = y, radius = 13, segments = 30, noise = 0.001, r = 70, g = 10, b = 180,
    core = 30, thickness = 13, fade = 0.5, ellipse = { 1, 1 }, rebuffer = false, smoke = false,
    owner = ev.worm }
end

weapon.definition = {
  copy_from = "stock.bazooka",
  name = "Shield Gun",
  panel_icon = ART .. "shield_gun_ico.png",
  sprite = "grenade",
  on_explode = raise,
  worm_sprites = holds.PX_POSTURE,
  sprites = { SHIELD, GLOW, PIXEL, ART .. "shield_gun_aiming.png", ART .. "shield_gun_bullet.png", trail.BEAM, trail.GLOW },
  sounds = { WOOSH },
  params = { gpu_prefix = ART },
  hold = { sheet = ART .. "shield_gun_aiming.png", frames = 1, hand_rotation = 0.5, hand_radius = 4,
    hand_radial_rotation = 0, hand_type = 3, hand_scale = 0.8 },
  -- Project X's record: WA's Bazooka at a fixed full power, out of the wind, with no blast.
  fires = {
    launch_power_pct = 100,
    subtype = 11,
  },
  handling = {
    remember_selection = false,
    retreat = 3000,
  },
  missile = {
    flight_sound = 65598,
    wind_pct = 0,
    ends_on_contact = {
      crates = true,
      donor_cards = true,
      extra_bits = 1073741824,
      land = true,
      mines = true,
      objects = true,
      water = true,
      worms = true,
      worms_frozen = true,
    },
    explosion = {
      power = 0,
      push_pct = 0,
    },
    trail = {
      power = 20,
      speed = 300,
      sprite = 79,
    },
  },
}
weapon.missile_sprite = { sheet = ART .. "shield_gun_bullet.png", frames = 1, hide = true }

weapon.requires = { "lib/px_zone_fx" }

-- Aiming, the gun sheds sparks of its bullet: Project X's DoAnimParticleEffects
-- (Rad 7, RelX 15, RelY 5, 20 frames, alpha 150 to 30, size 0.5 to 0.2, rising).
function weapon.setup()
  fx.install{ trail = false }
  local sparks = require("lib/px_zone_fx")
  sparks.install()
  wa.on.worm_message(function(worm)
    if worm.turn and worm.weapon == "px.shield_gun" and worm.aiming then
      sparks.aim_sheet(worm, ART .. "shield_gun_bullet.png", 1, -8, 2)
    end
  end, { msgs = { wa.msg.FRAME_FINISH } })

  local frames = 0
  wa.on.frame(function()
    frames = frames + 1
    if #shields > 0 and frames % CHECK_EVERY == 0 then check_rings() end
  end)
  local brush = wa.draw.brush{ sprite = GLOW, depth = wa.depth.TERRAIN - 1 } -- on the land, under worms
  wa.on.draw(function()
    for _, s in ipairs(shields) do
      if s.count > 0 then brush:boxes(s.list, s.count) end
    end
  end)
end

return weapon
