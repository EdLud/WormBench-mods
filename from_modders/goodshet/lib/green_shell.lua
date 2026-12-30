-- Shared Green Shell actor runtime for GoodShet (weapon + map object).
-- Slides along terrain, climbs small steps, bounces off walls and oil drums,
-- knocks mines up and away like worms, ignores crates, never explodes, and stops spinning after a bounce limit or spin timer.
-- Can be woken by hits/blasts or worms stepping on or touching it; the worm that wakes
-- it takes no damage, and jumping on top bounces the worm with a small hop while giving
-- the shell a little hop.

local M = {}

local ART = "sprites/green_shell/"
local SND = "sounds/green_shell/"
M.SHEET = ART .. "grenn_shell.png"
M.HOLD_SHEET = ART .. "hold.png"
M.SILENT_SHEET = ART .. "silent.png"
M.ICON = ART .. "icon.png"
M.SOUND_BOUNCE = SND .. "bounce.wav"
M.SOUND_HIT = SND .. "hit.wav"

local SHELL_RADIUS = 10
local SHELL_SPEED = 5.5
local SHELL_FRAMES = 6
local ANIM_STEP = 0.4
local STEP_HEIGHT = 10
local MAX_FALL = 14
local HIT_COOLDOWN = 12
local WAKE_GRACE_TICKS = 18
local HIT_SOUND_COOLDOWN = 8
local HIT_DAMAGE = 35
local HIT_PUSH_X = 6.5
local HIT_PUSH_Y = -4.5
local WORM_HIT_X = 16
local WORM_HIT_Y = 18
local WORM_QUERY_R = 26
local STOMP_OFFSET_Y = 5
local WORM_HOP_VY = -5.2 -- smaller than trampoline.lua's -(7 + 1..2)
local SHELL_HOP_VY = -3.5
local BLAST_FORCE = 1.0
local GUN_FORCE = 0.7
local LANDING_BOUNCE_MIN_VY = 3.5
local LANDING_BOUNCE_KEEP = 0.25
local CEILING_BOUNCE_KEEP = 0.3
local SOUND_SPLASH = 57
local EDGE = 32000
local MOVE_EPS = 1 / 1024

local SOLID = { "terrain", "oil" }
local TERRAIN_ONLY = { "terrain" }
local DEAD_STATES = { dying = true, drowning = true, dead = true }
local AIRBORNE_HOP_STATES = { jumping = true, jump_falling = true }
local HIT_STATES = { hit = true, blasted = true, tumbling = true }
local SHELL_HIT_BY = {
  worms = false,
  mines = false,
  missiles = true,
  arrows = true,
  actors = true,
  bullets = true,
  melee = true,
  fire = true,
  dragon_ball = true,
  blasts = true,
}

local function clamp_int(v, fallback, lo, hi)
  local n = tonumber(v)
  if n == nil then n = fallback end
  n = math.floor(n)
  if n < lo then return lo end
  if n > hi then return hi end
  return n
end

local function place(a, s, x, y)
  a.x, a.y, a.vx, a.vy = x, y, 0, 0
  s.placed_x, s.placed_y, s.placed_vx, s.placed_vy = x, y, 0, 0
end

local function moved_externally(a, s)
  local px = s.placed_x
  if px == nil then return false end
  local x, y, vx, vy = a.x, a.y, a.vx, a.vy
  if math.abs(x - px) > MOVE_EPS or math.abs(y - s.placed_y) > MOVE_EPS
      or math.abs(vx - s.placed_vx) > MOVE_EPS or math.abs(vy - s.placed_vy) > MOVE_EPS then
    s.placed_x = nil
    return true, x, y, vx, vy
  end
  return false
end

local function clear_y(x, y)
  for up = 0, 2 * SHELL_RADIUS do
    if not wa.world.collides({ x = x, y = y - up, radius = SHELL_RADIUS, with = TERRAIN_ONLY }) then
      return y - up
    end
  end
  return y
end

local function bounce_worm(w)
  if AIRBORNE_HOP_STATES[w.state] or HIT_STATES[w.state] then
    w.vy = WORM_HOP_VY
  elseif not w:release(w.vx, WORM_HOP_VY) then
    w.vy = WORM_HOP_VY
  end
end

local function play_sound(target, path)
  if not target then return end
  if target.kind == "actor" and not target.alive then return end
  wa.sound.play(target, path)
end

local function stop_spinning(s)
  s.spinning = false
  s.vx = 0
  s.bounces = 0
  s.spin_ticks = 0
  s.wake_age = 0
  s.waker_id = nil
  s.anim_frame = 0
  if s.actor and s.actor.alive then
    s.actor:frame(0)
  end
end

local function wake(s, dir, waker)
  if dir and dir ~= 0 then
    s.dir = dir > 0 and 1 or -1
  end
  s.spinning = true
  s.bounces = 0
  s.spin_ticks = 0
  s.wake_age = 0
  s.vx = s.dir * SHELL_SPEED
  if waker then
    s.waker_id = waker.id
    s.cooldown_until[waker.id] = s.tick + HIT_COOLDOWN
  end
end

local function take_hit(s, hit)
  local k = hit.kind == "blast" and BLAST_FORCE or GUN_FORCE
  local hvx = (hit.vx or 0) * k
  local hvy = (hit.vy or 0) * k
  local dir = s.dir
  if math.abs(hvx) > 0.15 then
    dir = hvx > 0 and 1 or -1
  elseif hit.x and math.abs(hit.x - s.x) > 1 then
    dir = s.x >= hit.x and 1 or -1
  end
  local was_spinning = s.spinning
  -- Fire ticks every frame; keep direction and hop only when waking or struck hard.
  if hit.kind == "fire" and was_spinning then
    s.spin_ticks = 0
  else
    wake(s, dir, nil)
  end
  if hvy < -0.2 then
    s.vy = math.max(-10, math.min(s.vy + hvy, hvy))
    s.grounded = false
  elseif hvy > 0.2 then
    s.vy = math.min(MAX_FALL, s.vy + hvy)
    s.grounded = false
  end
  if s.hit_sound_cd <= 0 and (not was_spinning or hit.kind ~= "fire") then
    s.hit_sound_cd = HIT_SOUND_COOLDOWN
    play_sound(s.actor, M.SOUND_BOUNCE)
  end
end

local function step_horizontal(s, a)
  local dx = s.dir * SHELL_SPEED
  local res = wa.world.trace({
    x0 = s.x,
    y0 = s.y,
    x1 = s.x + dx,
    y1 = s.y,
    radius = SHELL_RADIUS,
    with = SOLID,
  })

  if not res then
    s.x = s.x + dx
    return
  end

  if res.starts_solid then
    for dy = 1, STEP_HEIGHT do
      if not wa.world.collides({ x = s.x + dx, y = s.y - dy, radius = SHELL_RADIUS, with = SOLID }) then
        s.x = s.x + dx
        s.y = s.y - dy
        return
      end
    end
    if res.left_x and res.left_y then
      s.x, s.y = res.left_x, res.left_y
    end
  else
    local climbed = false
    if res.obj == nil then
      local tx = s.x + dx
      for dy = 1, STEP_HEIGHT do
        if not wa.world.collides({ x = tx, y = s.y - dy, radius = SHELL_RADIUS, with = SOLID }) then
          s.x = tx
          s.y = s.y - dy
          climbed = true
          break
        end
      end
    end
    if climbed then return end
    s.x = res.x
  end

  -- Real wall or oil drum: reverse direction, play sound, and count bounce.
  s.dir = -s.dir
  s.vx = s.dir * SHELL_SPEED
  s.bounces = s.bounces + 1
  play_sound(a, M.SOUND_BOUNCE)
  if s.bounces >= s.max_bounces then
    stop_spinning(s)
  end
end

local function step_vertical(s)
  s.vy = math.min(MAX_FALL, s.vy + wa.world.gravity())
  if s.vy == 0 then
    s.grounded = wa.world.collides({
      x = s.x,
      y = s.y + 1,
      radius = SHELL_RADIUS,
      with = SOLID,
    }) and true or false
    return
  end

  local vres = wa.world.trace({
    x0 = s.x,
    y0 = s.y,
    x1 = s.x,
    y1 = s.y + s.vy,
    radius = SHELL_RADIUS,
    with = SOLID,
  })

  if not vres then
    s.y = s.y + s.vy
    s.grounded = false
  elseif vres.hit then
    s.y = vres.y
    if s.vy > 0 then
      if s.spinning and s.vy > LANDING_BOUNCE_MIN_VY then
        s.vy = -s.vy * LANDING_BOUNCE_KEEP
        s.grounded = false
      else
        s.vy = 0
        s.grounded = true
      end
    else
      s.vy = -s.vy * CEILING_BOUNCE_KEEP
      s.grounded = false
    end
  else
    local freed = false
    for dy = 1, 4 do
      if not wa.world.collides({ x = s.x, y = s.y - dy, radius = SHELL_RADIUS, with = SOLID }) then
        s.y = s.y - dy
        freed = true
        break
      end
    end
    if freed then
      s.grounded = true
    end
    s.vy = 0
  end
end

local function handle_worms(s, a)
  local worms = wa.worms.all({ near = { s.x, s.y, WORM_QUERY_R } })
  for _, w in ipairs(worms) do
    if w.hp > 0 and not DEAD_STATES[w.state] and not w.taken then
      local adx = math.abs(w.x - s.x)
      local ady = math.abs(w.y - s.y)
      if adx < WORM_HIT_X and ady < WORM_HIT_Y then
        local cd_ok = s.tick >= (s.cooldown_until[w.id] or 0)
        local is_stomp = (w.y < s.y - STOMP_OFFSET_Y) and (w.vy >= 0)

        if is_stomp then
          if cd_ok then
            s.cooldown_until[w.id] = s.tick + HIT_COOLDOWN
            local push_dir = (w.x <= s.x) and 1 or -1
            if not s.spinning then
              wake(s, push_dir, w)
            end
            s.vy = SHELL_HOP_VY
            s.grounded = false
            bounce_worm(w)
            play_sound(a, M.SOUND_BOUNCE)
          end
        elseif not s.spinning and cd_ok then
          -- Stopped shell woken from the side: no damage to the waker.
          local push_dir
          if math.abs(w.x - s.x) > 1 then
            push_dir = (w.x < s.x) and 1 or -1
          else
            push_dir = (w.facing and w.facing ~= 0) and w.facing or s.dir
          end
          wake(s, push_dir, w)
          play_sound(a, M.SOUND_BOUNCE)
        elseif cd_ok then
          local is_protected_waker = (s.waker_id == w.id)
            and (s.bounces == 0)
            and (s.wake_age < WAKE_GRACE_TICKS)
          if not is_protected_waker then
            s.cooldown_until[w.id] = s.tick + HIT_COOLDOWN
            w.vx = s.dir * HIT_PUSH_X
            w.vy = HIT_PUSH_Y
            w:hit(HIT_DAMAGE)
            play_sound(w, M.SOUND_HIT)
          end
        end
      end
    end
  end
end

local function handle_mines(s, a)
  if not s.spinning then return end
  local mines = wa.mines.all({ near = { s.x, s.y, WORM_QUERY_R } })
  for _, mine in ipairs(mines) do
    if mine.alive ~= false then
      local adx = math.abs(mine.x - s.x)
      local ady = math.abs(mine.y - s.y)
      if adx < WORM_HIT_X and ady < WORM_HIT_Y then
        local id = mine.id or 0
        local cd_ok = (id == 0) or (s.tick >= (s.cooldown_until[id] or 0))
        if cd_ok then
          if id ~= 0 then
            s.cooldown_until[id] = s.tick + HIT_COOLDOWN
          end
          mine:impulse(s.dir * HIT_PUSH_X, HIT_PUSH_Y)
          play_sound(a, M.SOUND_HIT)
        end
      end
    end
  end
end

function M.spawn(opts)
  local owner = opts.owner
  local vx = opts.vx or 0
  local vy = opts.vy or 0
  local dir = opts.facing
  if not dir or dir == 0 then
    dir = (vx ~= 0 and (vx > 0 and 1 or -1)) or (owner and owner ~= "none" and owner.facing) or 1
  else
    dir = dir > 0 and 1 or -1
  end
  local spinning = opts.spinning ~= false
  local max_bounces = clamp_int(opts.max_bounces, 6, 1, 50)
  local spin_seconds = clamp_int(opts.spin_seconds, 15, 1, 60)
  local spin_limit = spin_seconds * 50

  local sx, sy = opts.x, clear_y(opts.x, opts.y)
  local waker_id = (spinning and owner and owner ~= "none") and owner.id or nil
  local s = {
    x = sx,
    y = sy,
    vx = spinning and (dir * SHELL_SPEED) or 0,
    vy = vy * 0.35,
    dir = dir,
    spinning = spinning,
    grounded = false,
    bounces = 0,
    spin_ticks = 0,
    wake_age = 0,
    tick = 0,
    hit_sound_cd = 0,
    anim_frame = 0,
    max_bounces = max_bounces,
    spin_limit = spin_limit,
    waker_id = waker_id,
    cooldown_until = {},
  }
  if waker_id then
    s.cooldown_until[waker_id] = HIT_COOLDOWN
  end

  local a = wa.actors.spawn({
    sprite = M.SHEET,
    x = sx,
    y = sy,
    vx = 0,
    vy = 0,
    origin = "center",
    owner = owner or "none",
    gravity = 0,
    persist = true,
    drown = true,
    grab = "projectile",
    body = {
      shape = "sprite",
      layer = "object",
      hits = {},
      hit_by = SHELL_HIT_BY,
    },
    on = {
      hit = function(_, hit)
        take_hit(s, hit)
      end,
      frame = function(actor)
        s.tick = s.tick + 1
        if s.hit_sound_cd > 0 then
          s.hit_sound_cd = s.hit_sound_cd - 1
        end

        if actor:in_water() or s.y >= wa.world.water() then
          wa.sound.play(actor, SOUND_SPLASH)
          actor:remove()
          return
        end

        if math.abs(s.x) > EDGE or math.abs(s.y) > EDGE then
          actor:remove()
          return
        end

        local moved, mx, my, mvx, mvy = moved_externally(actor, s)
        if moved then
          s.x, s.y = mx, my
          local mdir = math.abs(mvx) > 0.2 and (mvx > 0 and 1 or -1) or s.dir
          wake(s, mdir, nil)
          s.vy = mvy
          s.grounded = false
        end

        if s.spinning then
          s.spin_ticks = s.spin_ticks + 1
          s.wake_age = s.wake_age + 1
          if s.spin_ticks >= s.spin_limit then
            stop_spinning(s)
          else
            step_horizontal(s, actor)
          end
        end

        step_vertical(s)
        handle_worms(s, actor)
        handle_mines(s, actor)

        if s.spinning then
          s.anim_frame = (s.anim_frame + ANIM_STEP) % SHELL_FRAMES
          actor:frame(math.floor(s.anim_frame))
        else
          actor:frame(0)
        end

        place(actor, s, s.x, s.y)
        actor.facing = s.dir
        actor:gfx({ depth = wa.depth.OBJECTS })
      end,
    },
  })
  s.actor = a
  place(a, s, sx, sy)
  a.facing = s.dir
  a:frame(0)
  a:gfx({ depth = wa.depth.OBJECTS })
  return a, s
end

return M
