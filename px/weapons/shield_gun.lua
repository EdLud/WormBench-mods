-- Shield Gun: fires a shot that raises a 100-pixel disc of land where it bursts, leaving the worms it covers free.

local holds = require("wf-lib/holds")
local weapon = {}
local ART = "sprites/shield_gun/"
local SHIELD = ART .. "shield.png"
local WOOSH = "sounds/shield_gun/shield_woosh.wav"

local BOX = 55 -- Project X frees what is within 55 px each way of the burst
local HOLE = 8 -- each of the four holes around a covered mine, crate or drum
local PIXEL = ART .. "pixel.png" -- a one-pixel cut

-- WA's worm shape is 9x16 with its hotspot at (4, 9); one more column for its
-- sub-pixel shift, and 4 pixels of headroom above it.
local WORM_LEFT, WORM_RIGHT, WORM_TOP, WORM_BOTTOM = -4, 5, -13, 6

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
  local x, y = ev.x // 1, ev.y // 1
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
  if ev.worm then wa.sound.play(ev.worm, WOOSH) end
end

weapon.definition = {
  copy_from = "stock.bazooka",
  name = "Shield Gun",
  panel_icon = ART .. "shield_gun_ico.png",
  sprite = "grenade",
  on_explode = raise,
  worm_sprites = holds.PX_POSTURE,
  sprites = { SHIELD, PIXEL, ART .. "shield_gun_aiming.png", ART .. "shield_gun_bullet.png" },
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

return weapon
