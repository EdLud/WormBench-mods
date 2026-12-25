-- px_sprite_builder.lua: PX's sprite builder, re-implemented for WormBench.

local shared = require("holds")

local M = {}

local ANIM_TYPE = {
  track = 2,
  rotation = 3,
  slow = 1,
  medium = 1,
  fast = 1,
  none = 5,
}
local ANIM_SPEED = { slow = 0.5, medium = 0.8, fast = 1.35 }

local function current_worm()
  for _, w in ipairs(wa.worms.all()) do
    if w.turn then return w end
  end
end

local function sign(n) return n > 0 and 1 or (n < 0 and -1 or 0) end

local sized
-- Whether brushes know their sheet's size (`brush.width`): the DLL after
-- 1.0.0, which also brought `glow`. There the art is drawn, not an actor.
local function drawn()
  if sized == nil then
    sized = pcall(wa.draw.brush, { sprite = "grenade", glow = true })
  end
  return sized
end

local tint_ok
local function supports_tint()
  if tint_ok == nil then
    tint_ok = wa.draw and wa.draw.brush and pcall(wa.draw.brush, { sprite = "grenade", tint = true }) or false
  end
  return tint_ok
end

local function make_tint_brush(sheet, depth)
  local spec = { sprite = sheet, depth = depth }
  if supports_tint() then
    spec.tint = true
    local ok, b = pcall(wa.draw.brush, spec)
    if ok then return b end
    spec.tint = nil
  end
  return wa.draw.brush(spec)
end

local function find_missile(id)
  if not (supports_tint() and wa.missiles and wa.missiles.all) then return nil end
  for _, ms in ipairs(wa.missiles.all()) do
    if ms.id == id then return ms end
  end
  return nil
end

local quad = {}

function M.cyclical_frame(phase, anim_speed, num_frames)
  if not phase then phase = 0.0 end
  local spd = (anim_speed or 1.0) * 30 / 1000
  phase = phase + spd
  if phase > 0.99 then phase = 0.0 end
  local frame = math.floor(phase * num_frames) % num_frames
  return frame, phase
end

function M.track_angle(vx, vy)
  return -wa.math.atan(vx, vy) - math.pi
end

function M.rotation_turn(prev_rot, vx, vy, spin)
  return (prev_rot or 0) + (spin or 1.0) * 0.5 * (vx * 0.15 + math.abs(vy) * 0.01 * sign(vx))
end

function M.spin_turn(prev_rot, vx, anim_speed)
  return (prev_rot or 0) + (anim_speed or 0.5) * 0.5 * sign(vx)
end

function M.flight(ctx, opts)
  if not opts or not opts.weapon or not opts.sheet then
    wa.log("px_sprite_builder.flight: weapon and sheet are required")
    return
  end

  local anim_type = ANIM_TYPE[opts.anim or "none"]
  local spin = opts.spin or 1.0
  local cyclical = opts.cyclical or 0
  local anim_speed = opts.anim_speed or 1.0
  local z = opts.z or 5.0
  local scale = opts.scale or 1.0
  local mirror = opts.mirror ~= false
  local owner = opts.owner
  local frame_fn = opts.frame_fn
  local turn_fn = opts.turn_fn

  local follow = {}
  local spin_ang = {}
  local cycl_phase = {}
  local brush = drawn() and make_tint_brush(opts.sheet, z)

  local function gone(id)
    return function(b)
      local f = follow[id]
      if f and f.seen then f.seen = false return end
      follow[id] = nil
      spin_ang[id] = nil
      cycl_phase[id] = nil
      b:remove()
    end
  end

  local function draw_as_px(m)
    if m.weapon ~= opts.weapon then return end
    if m.phase == "pre" then
      m.sprite = 0 -- hide WA's sprite; ours is drawn below
      return
    end
    local f = follow[m.id]
    if not f then
      if brush then
        f = { x = m.x, y = m.y }
      else
        f = { actor = wa.actors.spawn({
          sprite = opts.sheet, x = m.x, y = m.y,
          owner = owner or current_worm(), on = gone(m.id),
        }) }
      end
      follow[m.id] = f
    end
    f.seen = true
    local b = f.actor
    if b then
      b.x, b.y, b.vx, b.vy = m.x, m.y, 0, 0
    else
      f.px, f.py, f.x, f.y = f.x, f.y, m.x, m.y
    end

    local rot = 0
    if turn_fn then
      rot = turn_fn(m, spin_ang[m.id])
      spin_ang[m.id] = rot
    elseif anim_type == 2 then
      rot = M.track_angle(m.vx, m.vy)
    elseif anim_type == 3 then
      rot = M.rotation_turn(spin_ang[m.id], m.vx, m.vy, spin)
      spin_ang[m.id] = rot
    elseif anim_type == 1 then
      local spd = ANIM_SPEED[opts.anim] or 0.5
      rot = M.spin_turn(spin_ang[m.id], m.vx, spd)
      spin_ang[m.id] = rot
    end

    local frame = 0
    if frame_fn then
      frame = frame_fn(m)
    elseif cyclical and cyclical > 0 then
      frame, cycl_phase[m.id] = M.cyclical_frame(cycl_phase[m.id], anim_speed, cyclical)
    else
      cycl_phase[m.id] = nil
    end

    local facing = mirror and (m.vx < 0 and -1 or 1) or 1
    if not b then
      f.mirror, f.frame, f.rot = facing < 0, frame, rot
      return
    end
    b.facing = facing
    b:frame(frame)
    b:gfx({ angle = math.deg(rot) % 360, depth = z, scale = scale })
  end
  if not pcall(wa.on.missile_frame, draw_as_px, { weapons = { opts.weapon } }) then wa.on.missile_frame(draw_as_px) end
  if not brush then return end

  -- A missile WA didn't step this frame is gone, and its art with it.
  wa.on.frame(function()
    for id, f in pairs(follow) do
      if f.seen then
        f.seen = false
      else
        follow[id], spin_ang[id], cycl_phase[id] = nil, nil, nil
      end
    end
  end)

  -- Each missile's art at the sheet's size, moved on between frames as an
  -- actor would be; mirrored in place, as an actor with facing -1.
  wa.on.draw(function()
    local w, h = brush.width, brush.height
    if not w then return end
    local t = wa.draw.fraction()
    local hw, hh = w * scale / 2, h * scale / 2
    local want_vis = supports_tint()
    for id, f in pairs(follow) do
      if f.rot then
        local x, y = f.x + (f.x - f.px) * t, f.y + (f.y - f.py) * t
        local l, c, sn = f.mirror and -hw or hw, math.cos(f.rot), math.sin(f.rot)
        quad[1], quad[2] = x - l * c + hh * sn, y - l * sn - hh * c
        quad[3], quad[4] = x + l * c + hh * sn, y + l * sn - hh * c
        quad[5], quad[6] = x + l * c - hh * sn, y + l * sn + hh * c
        quad[7], quad[8] = x - l * c - hh * sn, y - l * sn + hh * c
        quad[9], quad[10] = f.frame, 0xFFFFFFFF
        if want_vis and not f.missile then f.missile = find_missile(id) end
        brush:quads(quad, 1, want_vis and f.missile or nil)
      end
    end
  end)
end

M.PX_POSTURE = shared.PX_POSTURE
M.PX_HANDS = shared.PX_HANDS

return M
