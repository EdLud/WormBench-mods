-- Drink Water: hydrates a worm so it swells slightly larger, takes on a
-- subtle 15% blue tint, and floats/paddles slowly in water (nerfed Swim Suit).

local runtime = require("lib/fluid_runtime")

local ID = "water.drink_water"
local BODY_SCALE = { scale = 1.25, y = 2 }
local BLUE_TINT = { color = 0xD8EAFF, blend = "multiply" } -- ~15% blue tint

local WATER_MASK = 0x400000
local FLOAT_CAP_X = 1.5     -- ~1/3 of Swim Suit's speed
local FLOAT_CAP_Y = 1.1
local FLOAT_PUSH_X = 0.065
local FLOAT_PUSH_Y = 0.055
local FLOAT_DRAG = 1.08
local FLOAT_STILL = 0.04
local BUOYANCY = 0.08       -- gentle upward pull back toward the surface
local MAX_DEPTH = 60        -- much shallower than Swim Suit's 180 px
local KNOCK_SCALE = 0.45
local HALF_W, HALF_H = 4, 6
local SOUND_PLOP = 56
local SOUND_SPLASH = 57
local KNOCKED = { tumbling = true, hit = true, blasted = true }

local EXIT_REACH = 8
local exit_offsets = {}
for dy = -EXIT_REACH, EXIT_REACH do
  for dx = -EXIT_REACH, EXIT_REACH do
    local d = dx * dx + dy * dy
    if d > 0 and d <= EXIT_REACH * EXIT_REACH then
      exit_offsets[#exit_offsets + 1] = { dx = dx, dy = dy, d = d }
    end
  end
end
table.sort(exit_offsets, function(a, b)
  if a.d ~= b.d then return a.d < b.d end
  if a.dy ~= b.dy then return a.dy < b.dy end
  return a.dx < b.dx
end)

local function water_at(x, y)
  local sea = wa.world.water()
  if y >= sea then
    return true, sea, true, y - sea, nil
  end
  local ext = wa._wf_water
  if ext and ext.sample then
    local wet, surf_y, depth, bot_y = ext.sample(x, y)
    if wet then
      return true, surf_y, false, depth or 0, bot_y
    end
  end
  return false, sea, false, 0, nil
end

local function enters_water(x, y)
  local wet, surf_y, is_sea, depth, bot_y = water_at(x, y)
  if not wet then return false end
  if is_sea then return true, surf_y, true end
  local ext = wa._wf_water
  local min_d = (ext and ext.worm_swim_depth) or 2
  local min_pool = (ext and ext.min_swim_pool) or 16
  if depth >= min_d and (not bot_y or (bot_y - surf_y) >= min_pool) then
    return true, surf_y, false
  end
  return false
end

local function blocked(x, y)
  return wa.land.solid(x - HALF_W, y) or wa.land.solid(x + HALF_W, y)
    or wa.land.solid(x, y - HALF_H) or wa.land.solid(x, y + HALF_H)
end

local function exit_spot(worm, x, y)
  if worm:fits(x, y, "terrain") then return x, y end
  local fx, fy = math.floor(x), math.floor(y)
  for _, o in ipairs(exit_offsets) do
    local nx, ny = fx + o.dx, fy + o.dy
    if not water_at(nx, ny) and worm:fits(nx, ny, "terrain") and not wa.land.trace(x, y, nx, ny) then
      return nx, ny
    end
  end
end

local function push_axis(v, dir, step, cap)
  if dir > 0 then
    return (v < cap) and math.min(cap, v + step) or cap
  end
  return (v > -cap) and math.max(-cap, v - step) or -cap
end

return {
  defaults = {
    ammo = { round_start = 2 },
    crate = { type = "utility" },
  },
  install = function()
    runtime.ensure_installed()
    local hydrated = {} -- worm.id -> state

    local function clear_worm(worm, s, sink)
      hydrated[worm.id] = nil
      pcall(function() worm.body_scale = nil end)
      pcall(function() worm.tint = nil end)
      if s and s.tray then
        pcall(function() s.tray:remove() end)
      end
      if sink and worm.taken then
        worm:release(s.vx or 0, s.vy or 0, { tumble = true })
      end
      pcall(function() worm.collision_mask = worm.collision_mask | WATER_MASK end)
    end

    local function activate(worm)
      if not worm or worm.hp <= 0 then return end
      local s = hydrated[worm.id]
      if not s then
        s = {
          floating = false,
          x = worm.x,
          y = worm.y,
          vx = 0,
          vy = 0,
          px = 0,
          py = 0,
          bob = 0,
          knocked = false,
          tray = nil,
        }
        hydrated[worm.id] = s
      end
      pcall(function() worm.body_scale = BODY_SCALE end)
      pcall(function() worm.tint = BLUE_TINT end)
      pcall(function() worm.collision_mask = worm.collision_mask & ~WATER_MASK end)
      if not s.tray and wa.hud and wa.hud.utilities and wa.hud.utilities.add then
        local ok, handle = pcall(wa.hud.utilities.add, { weapon = ID, worm = worm })
        if ok then s.tray = handle end
      end
      wa.sound.play(worm, SOUND_PLOP)
    end

    wa.weapons.replace({
      copy_from = "stock.laser_sight",
      name = "Drink Water",
      panel_icon = "sprites/ico_drink_water.png",
      handling = {
        remember_selection = false,
        ends_turn = false,
      },
      utility = {
        effect = "scripted",
      },
      on_fire = function(ev)
        activate(ev.worm)
      end,
    })

    wa.on.worm_message(function(worm)
      local s = hydrated[worm.id]
      if not s then return end
      if worm.hp <= 0 then
        clear_worm(worm, s, false)
        return
      end

      -- Keep the water-drown bit cleared while hydrated.
      if (worm.collision_mask & WATER_MASK) ~= 0 then
        pcall(function() worm.collision_mask = worm.collision_mask & ~WATER_MASK end)
      end

      -- Enter floating mode on touching sea or a Water Zone pool.
      if not s.floating and worm.state ~= "teleporting" and enters_water(worm.x, worm.y) then
        s.floating = true
        s.x, s.y = worm.x, worm.y
        s.vx = math.max(-FLOAT_CAP_X, math.min(worm.vx or 0, FLOAT_CAP_X))
        s.vy = math.max(-FLOAT_CAP_Y, math.min(worm.vy or 0, FLOAT_CAP_Y))
        s.px, s.py, s.knocked = 0, 0, false
        if blocked(s.x, s.y) and wa.land.solid(s.x, s.y + HALF_H)
          and not blocked(s.x, s.y - 2) and water_at(s.x, s.y - 2) then
          s.y = s.y - 2
        end
        if worm.state == "roping" or worm.state == "bungee" then
          worm:release(s.vx, s.vy)
        end
        worm:take({ turn = "run", fire_as = "bungee" })
        wa.sound.play(worm, SOUND_SPLASH)
        return
      end

      if not s.floating then return end

      -- Handle blast knockback while floating.
      if not worm.taken and KNOCKED[worm.state] then
        worm:take({ turn = "run", fire_as = "bungee" })
        s.px = s.px + (worm.vx or 0) * KNOCK_SCALE
        s.py = s.py + (worm.vy or 0) * KNOCK_SCALE
        s.knocked = true
      elseif s.knocked and worm.taken then
        s.knocked = false
        if KNOCKED[worm.state] then
          worm:release(0, 0)
          worm:take({ turn = "run", fire_as = "bungee" })
        end
      end

      if not worm.taken then
        s.floating = false
        s.px, s.py, s.knocked = 0, 0, false
        return
      end

      local vx, vy = s.vx, s.vy
      local prev_x, prev_y = s.x, s.y
      local wet, surf_y, is_sea = water_at(prev_x, prev_y)

      local up, down, left, right = false, false, false, false
      if worm.turn then
        local k = worm.keys
        up, down, left, right = k.up, k.down, k.left, k.right
      end

      if up == down then vy = vy / FLOAT_DRAG end
      if left == right then vx = vx / FLOAT_DRAG end
      if up then vy = push_axis(vy, -1, FLOAT_PUSH_Y, FLOAT_CAP_Y) end
      if down then vy = push_axis(vy, 1, FLOAT_PUSH_Y * 0.75, FLOAT_CAP_Y * 0.75) end
      if left then
        if not wa.world.keys().shift then worm.facing = -1 end
        vx = push_axis(vx, -1, FLOAT_PUSH_X, FLOAT_CAP_X)
      end
      if right then
        if not wa.world.keys().shift then worm.facing = 1 end
        vx = push_axis(vx, 1, FLOAT_PUSH_X, FLOAT_CAP_X)
      end

      -- Natural buoyancy pulls a water-filled worm gently back up to the surface.
      if wet and surf_y then
        s.bob = s.bob + 0.08
        local target_y = surf_y + 2 + math.sin(s.bob) * 1.2
        if not down and s.y > target_y then
          vy = math.max(-FLOAT_CAP_Y, vy - BUOYANCY)
        elseif not up and not down and s.y < target_y - 1 then
          vy = math.min(FLOAT_CAP_Y * 0.5, vy + BUOYANCY * 0.35)
        end
      end

      local stuck = blocked(s.x, s.y)
      local dx = vx + s.px
      local nx = s.x + dx
      local bx = (not stuck and blocked(nx, s.y))
        or (stuck and (wa.land.solid(nx, s.y)
          or (dx > 0 and wa.land.solid(nx + HALF_W, s.y))
          or (dx < 0 and wa.land.solid(nx - HALF_W, s.y))))
      if bx then vx, s.px = 0, 0 else s.x = nx end

      local dy = vy + s.py
      local ny = s.y + dy
      local by = (not stuck and blocked(s.x, ny))
        or (stuck and (wa.land.solid(s.x, ny)
          or (dy > 0 and wa.land.solid(s.x, ny + HALF_H))
          or (dy < 0 and wa.land.solid(s.x, ny - HALF_H))))
      if by then vy, s.py = 0, 0 else s.y = ny end

      s.vx, s.vy = vx, vy
      s.px, s.py = s.px / FLOAT_DRAG, s.py / FLOAT_DRAG
      if math.abs(s.px) < FLOAT_STILL then s.px = 0 end
      if math.abs(s.py) < FLOAT_STILL then s.py = 0 end

      -- Leaving water onto dry land/shore.
      if not water_at(s.x, s.y) then
        local ox, oy = exit_spot(worm, s.x, s.y)
        if ox then
          s.floating = false
          s.px, s.py, s.knocked = 0, 0, false
          worm.x, worm.y = ox, oy
          worm:release(vx + s.px, vy + s.py, { landed = true })
          wa.sound.play(worm, SOUND_PLOP)
          return
        elseif is_sea then
          s.y, s.vy, s.py = wa.world.water(), 0, 0
        else
          s.x, s.y, s.vx, s.vy, s.px, s.py = prev_x, prev_y, 0, 0, 0, 0
        end
      end

      worm:carry(s.x, s.y)

      -- Nerfed depth limit: pushed too far under the sea and they still drown.
      local sea = wa.world.water()
      if s.y > sea + MAX_DEPTH then
        clear_worm(worm, s, true)
      end
    end, { msgs = { wa.msg.FRAME_FINISH } })
  end,
}
