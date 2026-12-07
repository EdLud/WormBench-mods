-- Sticky Bomb: a grenade that sticks where it lands, then explodes.

local weapon = {}
local ID = "px.sticky_bomb"

weapon.record = {
  missile = {
    action = "none",
    burst = "nothing", -- its bit is launched by the pack (setup), not burst by WA
    countdown = 0,
    ends_on_contact = {
      arrows = true,
      canisters = true,
      crates = true,
      land = true,
      mines = true,
      objects = true,
      water = true,
      worms = true,
      worms_frozen = true,
    },
    explosion = {
      bias = 0,
      power = 0,
      push_pct = 0,
    },
    explosion_sound = {
      sound = 39,
    },
    fuse = 2000000,
    sprite = 0,
  },
  -- The bit the pack launches where the bomb hits. WA bursting it itself
  -- placed it where the bomb burst, against the land, and refused it at
  -- some angles, setting it off at once (2026-12-07 replays).
  clusters = {
    bit = {
      action = "dig",
      animation = 1,
      countdown = 4000,
      dig = {
        dive_sprite = "sprites/sticky_bomb/bomb.png",
        sprite_1 = "sprites/sticky_bomb/bomb.png",
        sprite_2 = "sprites/sticky_bomb/bomb.png",
        sprite_3 = "sprites/sticky_bomb/bomb.png",
      },
      ends_on_contact = {
        water = true,
      },
      explosion = {
        power = 55,
        push_pct = 60,
      },
      explosion_sound = {
        enabled = true,
      },
      flight_sound = 56,
      fuse = 4000,
      gravity_pct = 100,
      sprite_count = 1,
      trail = {
        bubbles_per_second = 12.5,
        power = 50,
        speed = 50,
        sprite = 80,
      },
    },
    count = 1,
  },
}

weapon.missile_sprite = {
    sheet = "sprites/sticky_bomb/bomb.png", frames = 1,
    spin = true, -- its record's WAT_Rotation
    first_sprite = 0, -- the bomb flies with no stock sprite; its bit keeps the cluster sheet
  }

-- The bit as the match built it (its art as the match's sprite ids), every
-- field but the count, which only a burst has.
local function copy(t)
  local out = {}
  for k, v in pairs(t) do out[k] = type(v) == "table" and copy(v) or v end
  return out
end

local function bit_missile()
  local bit = copy(wa.weapons.data(ID).clusters.bit)
  bit.sprite_count = nil
  return bit
end

-- WA refuses a bit that starts within 10 pixels of land, setting it off at
-- once; one pixel more clears it. Searched back along the bomb's flight, 2
-- pixels at a time, up to 40. Made, it is moved to where the bomb hit, SINK
-- pixels on into the land: WA checks the land only as it makes it.
local CLEARANCE, STEP, REACH, SINK = 11, 2, 40, 2

-- Where to launch the bit: the nearest clear point behind the hit, along the
-- way the bomb came, or nil in a gap too narrow for it.
local function clear_behind(h)
  local speed = math.sqrt(h.vx * h.vx + h.vy * h.vy)
  if speed == 0 then return nil end
  local bx, by = -h.vx / speed, -h.vy / speed
  for back = 0, REACH, STEP do
    local x, y = h.x + bx * back, h.y + by * back
    if not wa.world.collides({ x = x, y = y, radius = CLEARANCE, with = { "terrain" } }) then
      return x, y
    end
  end
end

function weapon.setup()
  local hits, bits, missile, launching = {}, {}, nil, false
  weapon.on_explode = function(ev)
    if launching then return end -- a bit refused as it was launched
    if bits[ev.missile] then
      bits[ev.missile] = nil
      return
    end
    hits[#hits + 1] = { x = ev.x, y = ev.y, vx = ev.vx or 0, vy = ev.vy or 0, owner = ev.worm }
  end
  -- The bit flies on from there into what the bomb hit and sticks there.
  wa.on.worm_message(function(worm)
    if #hits == 0 then return end
    missile = missile or bit_missile()
    for _, h in ipairs(hits) do
      local x, y = clear_behind(h)
      if x then
        launching = true
        local ok, id = pcall(wa.weapons.launch, {
          weapon = ID, owner = h.owner or worm, x = x, y = y, vx = h.vx, vy = h.vy, missile = missile,
        })
        launching = false
        if ok and id then
          bits[id] = true
          local speed = math.sqrt(h.vx * h.vx + h.vy * h.vy)
          for _, m in ipairs(wa.missiles.all()) do
            if m.id == id then
              m:warp({ x = h.x + h.vx / speed * SINK, y = h.y + h.vy / speed * SINK, vx = 0, vy = 0 })
            end
          end
        elseif not ok then
          wa.log("sticky bomb: " .. tostring(id))
        end
      end
    end
    hits = {}
  end, { msgs = { wa.msg.FRAME_FINISH } })
end

function weapon.definition()
  local sdk = require("wf-lib/holds")
  local PX_POSTURE, PX_HANDS = sdk.PX_POSTURE, sdk.PX_HANDS
  return require("lib/weapon").merge(weapon.record, {
    copy_from = "stock.grenade",
    name = "Sticky Bomb",
    panel_icon = "sprites/sticky_bomb/sbico.png",
    hold_as = "stock.grenade",
    cluster_sprite = "sprites/sticky_bomb/bomb.png",
    on_explode = function(ev) if weapon.on_explode then weapon.on_explode(ev) end end,
    worm_sprites = PX_POSTURE,
        sprites = { "sprites/px_hold/sticky_bomb.png", "sprites/sticky_bomb/bomb.png" },
    params = { gpu_prefix = "sprites/" },
    hold = { -- Sticky Bomb (sb_script)
        thrown = true,
        sheet = "sprites/px_hold/sticky_bomb.png", hand_type = 1, hand_radius = 24,
        hand_rotation = 1.0, hand_radial_rotation = 1.05, hand_scale = 0.8,
        weap_rotation = 0.5, weap_radial_rotation = 0.9, weap_radius = 10,
        hand = PX_HANDS[1],
    },
  })
end

return weapon
