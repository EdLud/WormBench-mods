local sb = require("wf-lib/wfws_sprite_builder")
-- PX's 32 stamp orientations: frame 0 points up, clockwise.
-- A builder-drawn round bursts at the angle it was drawn at; a
-- native one only has its velocity.
local function stamp_orientation(vx, vy, deg)
  if deg then return math.floor(deg / 11.25 + 0.5) % 32 end
  local function trunc(n) return n < 0 and math.ceil(n) or math.floor(n) end
  if vx == 0 then return vy > 0 and 16 or 0 end
  if vy == 0 then return vx > 0 and 8 or 24 end
  if vx > 0 and vy < 0 then return math.min(trunc(3 * vx / -vy), 7) end
  if vx > 0 then return math.min(trunc(8 + 3 * vy / vx), 15) end
  if vy > 0 then return math.min(trunc(16 + 3 * -vx / vy), 23) end
  return math.min(trunc(24 + 3 * -vy / -vx), 31)
end
-- A worm inside the stamp would be sealed into the land.
local STAMP_CLEAR = 16
local function stamp_clear(x, y)
  for _, w in ipairs(wa.worms.all()) do
    if math.abs(w.x - x) < STAMP_CLEAR and math.abs(w.y - y) < STAMP_CLEAR then
      return false
    end
  end
  return true
end
-- Damage instead of a blast (PX's javelin): the round pierces what it hits.
local STAMP_HIT = { damage = 10, radius = 20, impulse = 0.25, kind = "arrow", spare_shooter = true }
local function stamp_hit(ev)
  local vx, vy = ev.vx or 0, ev.vy or 0
  local mine = ev.worm and ev.worm.id
  local scan = STAMP_HIT.radius + 16
  for _, o in ipairs(wa.world.electrical_nearby(ev.x, ev.y, scan, false)) do
    local worm = o.kind == "worm"
    if (worm or o.kind == "mine" or o.kind == "crate" or o.kind == "oil")
      and not (worm and STAMP_HIT.spare_shooter and mine and o.id == mine)
      and math.abs(o.x - ev.x) < STAMP_HIT.radius
      and math.abs(o.y - ev.y) < STAMP_HIT.radius then
      if worm then
        o:hit{ amount = STAMP_HIT.damage, vx = vx * STAMP_HIT.impulse,
                 vy = vy * STAMP_HIT.impulse, kind = STAMP_HIT.kind }
      else
        o:hit(STAMP_HIT.damage, vx * STAMP_HIT.impulse, vy * STAMP_HIT.impulse,
          STAMP_HIT.kind)
      end
      return true
    end
  end
  return false
end
local trail = require("wf-lib/effects/trail")
local fx = require("wf-lib/effects/px_effects")
local blast = require("wf-lib/effects/custom_explosion")

return {
  defaults = {
    ammo = { round_start = 9 },
    crate = { chance_pct = 15, type = "weapon" },
    after_use = "retreat",
  },

  install = function(ctx)
    fx.install{ trail = true, depth = { burst = wa.depth.FRONT } }
    wa.weapons.replace{
      name = "Banana Zook",
      copy_from = "stock.bazooka",
      panel_icon = "sprites/banana_z/icon.png",
      sprites = { "sprites/banana_z/missile.png", trail.BEAM, trail.GLOW, "sprites/banana_z/stamp.png" },
      sounds = { "sounds/banana_z/explosion.wav" },
      missile = {
        explosion = {
          power = 0,
          push_pct = 0,
        },
        gravity_pct = 40,
        wind_pct = 50,
        explosion_sound = {
          sound = 56,
          before = 1,
        },
        sprite = 0,
        animation = 0,
        speed_pct = 95,
        action = "none",
      },
      fires = {
        launch_power_pct = 38,
      },
      -- Explosion hook: merged custom WAV + impact damage + terrain stamp.
      on_explode = { on = function(ev)
        if ev.worm then wa.sound.play(ev.worm, "sounds/banana_z/explosion.wav", 8) end
        if stamp_hit(ev) then return end -- a hit means no stamp: the round pierced it
        if stamp_clear(ev.x, ev.y) then
          wa.land.stamp{
            sprite = "sprites/banana_z/stamp.png",
            frame = stamp_orientation(ev.vx or 0, ev.vy or 0, sb.heading and sb.heading(ev.missile)),
            x = ev.x, y = ev.y,
            buried = { soften = 3, blend = "mix" },
            true_colour = true,
          }
        end
      end },
    }
    sb.flight(ctx, {
      weapon = ctx.id,
      sheet = "sprites/banana_z/missile.png",
      anim = "track",
      scale = 1.5,
    })
    local TRAIL = {
      max = 12, every = 1, vanish = 1,
      core_w = 5,
      glow_w = 12,
      r = 252, g = 255, b = 92,
    }
    -- The driver needs an owner: whose turn it is, else any living worm.
    local function trail_worm()
      local first
      for _, w in ipairs(wa.worms.all()) do
        if w.turn then return w end
        if not first and w.hp > 0 then first = w end
      end
      return first
    end
    local trailed = {}
    local function trail_live()
      local live = false
      for i = #trailed, 1, -1 do
        if trail.has(trailed[i]) then
          live = true
        else
          table.remove(trailed, i)
        end
      end
      return live
    end
    local function trail_is_bit(m)
      local role = sb.role and sb.role(m.id)
      if role ~= nil then return role ~= "main" end
      return trail_live()
    end
    local seen = {}
    wa.on.missile_frame(function(m)
      if m.weapon ~= ctx.id or m.phase ~= "pre" then return end
      if seen[m.id] then return end
      if sb.role and sb.role(m.id) == nil then return end
      seen[m.id] = true
      if trail_is_bit(m) then return end
      if trail.add(m.id, trail_worm(), TRAIL) then
        trailed[#trailed + 1] = m.id
      end
    end)

  end,
}
