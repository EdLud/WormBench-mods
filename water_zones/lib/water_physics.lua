-- Water Zones physics: skimming, underwater drag (falling, wading, the rope
-- and the jet pack included), weaker explosions, native worm drowning
-- (immediate silent bottom-warp to WA's damage::drown() paired with an
-- invisible sink actor matching next-respaw-zone's wdrown animation), and
-- full-depth sinking + near-bottom despawn of crates, mines, oil drums,
-- graves, missiles, and arrows.

local M = {}

local WATER_MASK = 0x400000
local SOUND_SPLASH = 57
local SOUND_SPLISH = 58
local DRAG = 0xCCCC / 65536     -- WA exact 0.8
local SINK_ACC = 19660 / 65536  -- WA exact ~0.3 px/frame (terminal 1.5 px/frame)
local WORM_DROWN_DEPTH = 13     -- px below grid surface before worms drown
local MIN_WORM_POOL_DEPTH = 22  -- px minimum column depth so shallow puddles never drown worms
local MIN_DROWN_DEPTH = 10      -- px below surface before resting objects despawn
local TALL_WATER_HEIGHT = 48    -- px minimum pool height for instant drown (open calm water)
local SINK_CLEARANCE = 24       -- px minimum open water below worm for instant drown
local INSTA_DROWN_DEPTH = 16    -- px minimum depth below surface for instant drown
local MAX_BREATH = 300          -- integer breath scale (LCM of 2s and 3s drain at 50 fps)
local BREATH_DRAIN_NORMAL = 3   -- 100 frames = 2.0 s
local BREATH_DRAIN_ROPE = 2     -- 150 frames = 3.0 s
local BREATH_RECOVER = 6        -- 50 frames = 1.0 s full recovery
local SINK_SPEED = 1.5          -- px/frame: where DRAG and SINK_ACC balance
local RISE_DRAG = 0.96          -- a worm moving up: a jump still gets it out of a pool
local ROPE_DRAG = 0.96          -- a swing under water dies down
local FEET = 6                  -- px below a worm's middle: wading starts here
local WADE_DEPTH = 3            -- px of water over the feet that slow a walk
local WADE_PACE = 0.75          -- of its own speed, a walking worm in up to its middle
local WALK_PACE = 0.5           -- a walking worm in over its middle
local ROPE_PACE = 0.5           -- a worm on the rope: its swing and its reeling
local BLAST_DEPTH = 16          -- px below the surface where an explosion is weakest
local BLAST_CUT = 0.5           -- of its power, taken off there
local OBJ_FLOW_X = 0.08
local OBJ_FLOW_Y = 0.07
local OBJ_FLOW_CAP = 4.5
local OBJ_SURGE_THRESH = 3
local WORM_FLOW_X = 0.04
local WORM_FLOW_Y = 0.03
local WORM_AIR_CAP = 3.0
local WORM_PROD_X = 0.35
local WORM_PROD_MAX_X = 2.0
local WORM_PROD_VY = -1.4
local WORM_GROUND_SURGE = 2
local WORM_PROD_COOLDOWN = 18
local FLOOR_SINK_FRAMES = 15    -- brief bubbling before a flooded resting object despawns
local MAX_SINK_AGE = 55
local MAX_SINK_DIST = 96

local IN_DEATH = { dying = true, drowning = true, dead = true }
local KEEP_UNDERWATER = { mine = true, oil = true, crate = true }
local GROUNDED = {
  standing = true, walking = true, ready = true, charging = true,
  prefiring = true, firing = true, fired = true, getting_up = true,
  jump_prepare = true, drilling = true, torching = true,
}
local NO_WARP_STATES = {
  roping = true, bungee = true, teleporting = true,
  drilling = true, torching = true, kamikaze = true,
}
-- In the air by its speed alone. The parachute has its own slow fall.
local FALLS = {
  jumping = true, jump_falling = true, falling = true, tumbling = true,
  hit = true, blasted = true, after_rope = true,
}
local AIR_PUSH_STATES = {
  jumping = true, jump_falling = true, falling = true, tumbling = true,
  hit = true, blasted = true, parachuting = true, after_rope = true, skimming = true,
}

local function clamp(v, lo, hi)
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

-- `v` with the flow's push, which carries nothing past `lim`: what is
-- already faster keeps its speed, for the drag to take.
local function flow_push(v, push, lim)
  local to = v + push
  if to > lim then return math.max(lim, math.min(v, to)) end
  if to < -lim then return math.min(-lim, math.max(v, to)) end
  return to
end

-- How far in the water a body `depth` below the surface is, 0 to 1: the drag
-- grows with it, so nothing stops dead at the surface.
local function immersion(depth)
  return clamp(depth / WORM_DROWN_DEPTH, 0, 1)
end

local function fits_surface(body, x, surf_y)
  if body.fits then
    return body:fits(x, surf_y - 1, "terrain")
  end
  return not wa.land.solid(x, surf_y - 2)
end

local function should_instadrown(worm, surf_y, depth, bot_y, is_moving)
  local st = worm.state
  if st == "bungee" or st == "roping" or st == "jetpacking" then return false end
  if is_moving then return false end
  if GROUNDED[st] then return false end
  if (bot_y - surf_y) < TALL_WATER_HEIGHT or (bot_y - worm.y) < SINK_CLEARANCE or depth < INSTA_DROWN_DEPTH then
    return false
  end
  if wa.land and wa.land.trace and wa.land.trace(worm.x, worm.y, worm.x, worm.y + SINK_CLEARANCE) then
    return false
  end
  return true
end

function M.new(grid)
  local p = {
    grid = grid,
    MAX_BREATH = MAX_BREATH,
    submerged = {},      -- object.id -> { orig_g, orig_w, frames, entered_on_floor }
    stepped_frame = {},  -- object.id -> last sim frame processed (avoids double-stepping)
    drowned_ids = {},    -- worm.id -> true (cleared if worm disappears/revives cleanly)
    breath = {},         -- worm.id -> remaining breath in [1..MAX_BREATH]
    worm_was_wet = {},   -- worm.id -> true while inside water (allows multi-hop skipping)
    last_prod = {},      -- worm.id -> last sim frame prodded by moving water
    pace = {},           -- worm.id -> the time_scale the water gave it
    stalled = {},        -- worm.id -> true while the water holds its jet pack
    drowning = {},       -- active wdrown sink actor records
    cues = {},           -- cosmetic cues drained by water_render
    _keep_skim_ctrl = nil,
    _seen_worms = {},
    _seen_objs = {},
    _obj_lists = nil,
    _last_sizzle = -10,
    _sizzle_x = 0,
    _sizzle_y = 0,
    _fire_pred = nil,
  }

  p._fire_pred = function(fx, fy)
    local wet, surf_y = grid:sample(fx, fy)
    if not wet then
      wet, surf_y = grid:sample(fx, fy + 2)
    end
    if not wet then return false end
    p._sizzle_x = fx
    p._sizzle_y = surf_y or fy
    p:push_splash(fx, surf_y or fy, 2, 0.35)
    p:push_bubble(fx, fy, surf_y or fy)
    return true
  end

  local function push_cue(c)
    if #p.cues < 256 then
      p.cues[#p.cues + 1] = c
    end
  end

  function p:push_splash(x, y, count, power)
    push_cue({ kind = "splash", x = x, y = y, count = count or 8, power = power or 1.0 })
  end

  function p:push_bubble(x, y, surface_y)
    push_cue({ kind = "bubble", x = x, y = y, surface_y = surface_y or 0 })
  end

  function p:take_cues()
    if #p.cues == 0 then return nil end
    local out = p.cues
    p.cues = {}
    return out
  end

  local function keep_skim_control()
    if p._keep_skim_ctrl == nil then
      local ok, val = pcall(function() return wa.scheme.keep_control_after_skimming end)
      p._keep_skim_ctrl = ok and (val == true or val == 1) or false
    end
    return p._keep_skim_ctrl
  end

  local function step_sink_rec(rec)
    rec.age = rec.age + 1
    rec.prev_x, rec.prev_y = rec.x, rec.y
    rec.vx = rec.vx * DRAG
    rec.vy = rec.vy * DRAG + SINK_ACC
    local nx = rec.x + rec.vx
    local ny = rec.y + rec.vy
    if wa.land.solid(nx, rec.y) then
      rec.vx = 0
      nx = rec.x
    end
    rec.x, rec.y = nx, ny
    if rec.age % 4 == 0 then
      p:push_bubble(rec.x + rec.facing * 3, rec.y - 5, rec.surface_y)
    end
    if rec.age >= rec.max_age or rec.y >= rec.bot_y + 22 or rec.y >= rec.surface_y + MAX_SINK_DIST then
      rec.done = true
      return true
    end
    return false
  end

  local function spawn_sink_actor(x, y, vx, vy, facing, frozen, surface_y, bot_y)
    local start_y = math.max(y, surface_y)
    local rec = {
      x = x,
      y = start_y,
      prev_x = x,
      prev_y = start_y,
      vx = (vx or 0) * DRAG,
      vy = math.max(0, (vy or 0) * DRAG + SINK_ACC),
      facing = (facing and facing < 0) and -1 or 1,
      frozen = frozen,
      surface_y = surface_y,
      bot_y = bot_y or (surface_y + 64),
      age = 0,
      max_age = MAX_SINK_AGE,
      done = false,
      has_actor = false,
    }
    if wa.actors and wa.actors.spawn then
      local a = wa.actors.spawn({
        owner = "none",
        sprite = false,
        x = rec.x,
        y = rec.y,
        vx = 0,
        vy = 0,
        gravity = 0,
        persist = true,
        grab = false,
        on = {
          frame = function(self)
            if rec.done then
              if self.remove then self:remove() end
              return
            end
            local finished = step_sink_rec(rec)
            if self.warp then
              self:warp({ x = rec.x, y = rec.y })
            elseif self.move then
              self:move(rec.x - (self.x or rec.x), rec.y - (self.y or rec.y))
            end
            if finished and self.remove then
              self:remove()
            end
          end,
        },
      })
      if a then
        a.camera = 9
        rec.has_actor = true
      end
    end
    p.drowning[#p.drowning + 1] = rec
    return rec
  end

  -- The water slows a walk and the rope by the worm's own time: WA moves a
  -- walking worm from place to place and winds the rope in by its length, so
  -- its speed slows neither. A time_scale from elsewhere (Bullet Time) stays.
  local function set_pace(worm, pace)
    local id = worm.id
    local mine = p.pace[id]
    if pace == 1 and not mine then return end
    local now = worm.time_scale or 1
    if now ~= 1 and now ~= mine then
      p.pace[id] = nil
      return
    end
    if now ~= pace then worm.time_scale = pace end
    p.pace[id] = pace ~= 1 and pace or nil
  end

  local function pace_in(state, wet, depth, x, y)
    if state == "roping" then return wet and ROPE_PACE or 1 end
    if state ~= "walking" then return 1 end
    if wet then return WALK_PACE end
    local feet, _, over = grid:sample(x, y + FEET)
    return feet and over >= WADE_DEPTH and WADE_PACE or 1
  end

  -- In the water WA's jet pack gives no thrust and burns no fuel: the worm
  -- sinks to the floor. WA keeps a landed jet pack on: Space takes it off, and
  -- the worm can walk or jump out.
  local function stall(worm, on)
    if on == (p.stalled[worm.id] or false) then return end
    worm:jetpack_steer(on)
    p.stalled[worm.id] = on or nil
  end

  -- Nothing of the water's on a worm that is dying, taken, or suited.
  local function let_go(worm)
    set_pace(worm, 1)
    stall(worm, false)
  end

  -- What the water's hold on any other worm comes to, each frame, dry or not.
  local function hold(worm, wet, depth, pool)
    set_pace(worm, pace_in(worm.state, wet, depth, worm.x, worm.y))
    stall(worm, wet and worm.state == "jetpacking"
      and depth >= WORM_DROWN_DEPTH and pool >= MIN_WORM_POOL_DEPTH or false)
  end

  -- One frame of the water's drag on a worm's speed. WA adds its gravity to
  -- `vy` after this, so it is taken off first: the worm ends at SINK_SPEED.
  local function dragged(worm, vx, vy, depth)
    local k = immersion(depth)
    local gravity = wa.world.gravity() * (worm.gravity or 1)
    local drag = vy < 0 and RISE_DRAG or DRAG
    return vx * (1 - (1 - DRAG) * k), vy * (1 - (1 - drag) * k) + (SINK_ACC - gravity) * k
  end

  local function drown_worm(worm, surface_y, bot_y)
    if not worm or not worm.id or worm.id == 0 then return false end
    if IN_DEATH[worm.state] or p.drowned_ids[worm.id] then return false end
    local mask = worm.collision_mask
    if mask and (mask & WATER_MASK) == 0 then return false end

    let_go(worm)
    p.drowned_ids[worm.id] = true
    p.submerged[worm.id] = nil
    p.breath[worm.id] = nil
    p.worm_was_wet[worm.id] = nil
    p.last_prod[worm.id] = nil

    local x, y = worm.x, worm.y
    local vx, vy = worm.vx or 0, worm.vy or 0
    local facing = worm.facing or 1
    local frozen = (worm.state == "frozen")

    wa.sound.play({ x = x, y = surface_y }, SOUND_SPLASH)
    p:push_splash(x, surface_y, 14, 1.15)
    spawn_sink_actor(x, y, vx, vy, facing, frozen, surface_y, bot_y)

    -- Immediately trigger native WA drowning (0 extra verbs, bypasses God Worms,
    -- leaves no grave, plays native drowning banner & ends the active turn cleanly).
    worm.visible = false
    worm.camera = false
    if mask and (mask & WATER_MASK) ~= 0 then
      worm.collision_mask = mask & ~WATER_MASK
    end
    if worm.taken then
      worm:release(0, 2, { tumble = true })
    end
    local kill_y = (wa.world.water() or 696) + 500
    worm:warp({ x = x, y = kill_y, vx = 0, vy = 2 })
    return true
  end

  local function despawn_object(body, kind, x)
    if not body:remove() then
      -- Crates aren't supported by object:remove(); hide and warp silently below WA's sea
      -- so WA triggers native despawn_supply_crate without exploding or stalling.
      if kind == "crate" then
        body.visible = false
      end
      body.camera = false
      body:warp({ x = x, y = (wa.world.water() or 696) + 500, vx = 0, vy = 2 })
    end
  end

  local function step_object(body, frame)
    if not body or not body.alive then return end
    local kind = body.kind or "object"
    if kind == "missile" and body.weapon == "stock.aqua_sheep" then return end
    local id = body.id
    if not id or id == 0 then return end
    if p.stepped_frame[id] == frame then return end
    p.stepped_frame[id] = frame

    local x, y = body.x, body.y
    local wet, surf_y, depth, bot_y, fx, fy, is_moving = grid:sample(x, y)
    local st = p.submerged[id]
    if not wet then
      if st then
        -- Left water (e.g. pond drained out or knocked dry): restore original gravity & wind.
        if st.g_zeroed ~= false then
          if st.orig_g ~= nil then body.gravity = st.orig_g end
          if st.orig_w ~= nil then body.wind = st.orig_w end
        end
        p.submerged[id] = nil
      end
      return
    end

    local vx = body.vx or 0
    local vy = body.vy or 0

    -- WA-faithful skimming on first entry (objects/missiles use horizontal multiplier 1.0: |vx| > 3 * |vy|).
    if not st and vy > 0 and math.abs(vx) > 6.0 and math.abs(vy) < 8.0 and math.abs(vx) > 3.0 * math.abs(vy) then
      if fits_surface(body, x, surf_y) then
        body:warp({ x = x, y = surf_y - 1, vx = vx * 0.8, vy = -math.abs(vy) })
        wa.sound.play(body, SOUND_SPLISH)
        p:push_splash(x, surf_y, 7, 0.9)
        return
      end
    end

    -- Same 70% submerge tolerance as worms so shallow puddles/skimming edges don't sink or despawn objects.
    local submerged = (depth >= WORM_DROWN_DEPTH) and ((bot_y - surf_y) >= MIN_WORM_POOL_DEPTH)
    if not submerged then
      -- Shallow or barely in: its own gravity, and drag on what is past the
      -- sinking speed. What rests is left alone, or it would never settle.
      local k = immersion(depth)
      local sink = vy > SINK_SPEED and vy - (vy - SINK_SPEED) * (1 - DRAG) * k or vy
      if vx ~= 0 or sink ~= vy then
        body:warp({ x = x, y = y, vx = vx * (1 - (1 - DRAG) * k), vy = sink })
      end
      if st then
        if st.g_zeroed ~= false then
          if st.orig_g ~= nil then body.gravity = st.orig_g end
          if st.orig_w ~= nil then body.wind = st.orig_w end
        end
        p.submerged[id] = nil
      end
      return
    end

    local on_floor = (y >= bot_y - 6) or wa.land.solid(x, y + 6)
    local keep = KEEP_UNDERWATER[kind]

    if not st then
      st = {
        orig_g = body.gravity,
        orig_w = body.wind,
        frames = 0,
        entered_on_floor = on_floor,
        g_zeroed = false,
      }
      if not keep or not on_floor then
        -- Zero native gravity/wind while sinking so WA doesn't double-accelerate on top
        -- of our exact underwater velocity step (0.8 * vy + 0.3).
        if st.orig_g ~= nil then body.gravity = 0 end
        if st.orig_w ~= nil then body.wind = 0 end
        st.g_zeroed = true
        wa.sound.play(body, SOUND_SPLASH)
        p:push_splash(x, surf_y, 8, 0.85)
      end
      p.submerged[id] = st
    end

    st.frames = st.frames + 1

    if keep then
      -- Mines, oil drums, and crates stay alive underwater (dampened by wa.on.explosion).
      local fvx, fvy = fx or 0, fy or 0
      if not on_floor then
        if not st.g_zeroed then
          if st.orig_g ~= nil then body.gravity = 0 end
          if st.orig_w ~= nil then body.wind = 0 end
          st.g_zeroed = true
        end
        if (frame + id) % 8 == 0 then
          p:push_bubble(x, y, surf_y)
        end
        local nvx = flow_push(vx * DRAG, fvx * OBJ_FLOW_X, OBJ_FLOW_CAP)
        local nvy = flow_push(vy * DRAG + SINK_ACC, math.max(0, fvy) * OBJ_FLOW_Y, OBJ_FLOW_CAP)
        body:warp({ x = x, y = y, vx = nvx, vy = nvy })
      else
        if st.g_zeroed then
          if st.orig_g ~= nil then body.gravity = st.orig_g end
          if st.orig_w ~= nil then body.wind = st.orig_w end
          st.g_zeroed = false
        end
        if is_moving and (math.abs(fvx) + math.abs(fvy)) >= OBJ_SURGE_THRESH then
          local nvx = flow_push(vx * DRAG, fvx * OBJ_FLOW_X, OBJ_FLOW_CAP)
          local nvy = flow_push(vy * DRAG + SINK_ACC, math.max(0, fvy) * OBJ_FLOW_Y, OBJ_FLOW_CAP)
          if kind == "mine" and body.impulse then
            body:impulse(fvx * OBJ_FLOW_X, -0.4 + math.max(0, fvy) * OBJ_FLOW_Y * 0.5)
          else
            body:warp({ x = x, y = y, vx = nvx, vy = math.min(nvy, -0.5) })
          end
        elseif math.abs(vx) > 0.25 or math.abs(vy) > 0.25 then
          body:warp({ x = x, y = y, vx = vx * DRAG, vy = vy * DRAG })
        end
      end
      return
    end

    if (frame + id) % 8 == 0 then
      p:push_bubble(x, y, surf_y)
    end

    -- Sink all the way down and despawn graves/missiles/arrows near the bottom.
    if st.entered_on_floor then
      -- Resting object flooded by auto_fill/hose/balloon: let it bubble briefly before vanishing.
      if st.frames >= FLOOR_SINK_FRAMES then
        p.submerged[id] = nil
        p.stepped_frame[id] = nil
        despawn_object(body, kind, x)
        return
      end
    elseif on_floor then
      p.submerged[id] = nil
      p.stepped_frame[id] = nil
      despawn_object(body, kind, x)
      return
    end

    -- Apply WA underwater drag, sinking speed, and moving-water flow push.
    local fvx, fvy = fx or 0, fy or 0
    local nvx = flow_push(vx * DRAG, fvx * OBJ_FLOW_X, OBJ_FLOW_CAP)
    local nvy = flow_push(vy * DRAG + SINK_ACC, math.max(0, fvy) * OBJ_FLOW_Y, OBJ_FLOW_CAP)
    if st.entered_on_floor and is_moving and (math.abs(fvx) + math.abs(fvy)) >= OBJ_SURGE_THRESH then
      if (kind == "mine" or kind == "missile") and body.impulse then
        body:impulse(fvx * OBJ_FLOW_X, -0.4 + math.max(0, fvy) * OBJ_FLOW_Y * 0.5)
      else
        body:warp({ x = x, y = y, vx = nvx, vy = math.min(nvy, -0.5) })
      end
    else
      body:warp({ x = x, y = y, vx = nvx, vy = nvy })
    end
  end

  function p:on_body_move(body)
    if not body then return end
    local kind = body.kind or "worm"
    local id = body.id
    if not id or id == 0 then return end

    -- NOTE: WormHandle has NO `.alive` field! Only ActorHandle and WorldHandle do.
    if kind == "worm" then
      local mask = body.collision_mask
      if IN_DEATH[body.state] or p.drowned_ids[id] or (mask and (mask & WATER_MASK) == 0) then
        let_go(body)
        return
      end

      local x, y = body.x, body.y
      local wet, surf_y, depth, bot_y, fx, fy, is_moving = grid:sample(x, y)
      if body.taken then
        let_go(body)
      else
        hold(body, wet, depth, wet and bot_y - surf_y)
      end
      if not wet then
        p.worm_was_wet[id] = nil
        return
      end

      local vx = body.vx or 0
      local vy = body.vy or 0
      -- WA-faithful worm bounce/skimming on first water entry (multiplier 2.0: 2*|vx| > 3*|vy|).
      if not p.worm_was_wet[id] and not body.taken and body.state ~= "roping" and body.state ~= "bungee"
        and body.state ~= "jetpacking"
        and vy > 0 and math.abs(vx) > 6.0 and math.abs(vy) < 8.0 and math.abs(vx) > 1.5 * math.abs(vy) then
        if fits_surface(body, x, surf_y) then
          body:warp({ x = x, y = surf_y - 1, vx = vx * 0.8, vy = -math.abs(vy) })
          wa.sound.play(body, SOUND_SPLISH)
          p:push_splash(x, surf_y, 7, 0.9)
          if not keep_skim_control() and body.state ~= "frozen" then
            body:set_state("tumbling")
          end
          return
        end
      end

      p.worm_was_wet[id] = true

      if not body.taken then
        if FALLS[body.state] or p.stalled[id] then
          vx, vy = dragged(body, vx, vy, depth)
          body.vx, body.vy = vx, vy
        elseif body.state == "roping" then
          local k = 1 - (1 - ROPE_DRAG) * immersion(depth)
          vx, vy = vx * k, vy * k
          body.vx, body.vy = vx, vy
        end
      end

      -- Push airborne worms gently while water is actively moving (never fight held/rope/bungee tools).
      -- Grounded worms are prodded in step_frame() after g:step() updates flow_vx/flow_vy.
      local fvx, fvy = fx or 0, fy or 0
      if is_moving and not body.taken and not NO_WARP_STATES[body.state] and (fvx ~= 0 or fvy ~= 0) then
        if AIR_PUSH_STATES[body.state] then
          vx = flow_push(vx, fvx * WORM_FLOW_X, WORM_AIR_CAP)
          vy = flow_push(vy, math.max(0, fvy) * WORM_FLOW_Y, WORM_AIR_CAP)
          body.vx, body.vy = vx, vy
        end
      end

      if depth >= WORM_DROWN_DEPTH and (bot_y - surf_y) >= MIN_WORM_POOL_DEPTH
        and should_instadrown(body, surf_y, depth, bot_y, is_moving) then
        drown_worm(body, surf_y, bot_y)
      end
      return
    end

    step_object(body, wa.world.frame() or 0)
  end

  function p:step_frame()
    local frame = wa.world.frame() or 0

    -- 1. Scan all living worms for breath meter, bungee immunity, rope 3s meter,
    --    and tall-calm-water instant drown.
    local worms = wa.worms.all()
    local seen_worms = p._seen_worms
    for k in pairs(seen_worms) do seen_worms[k] = nil end
    for i = 1, #worms do
      local w = worms[i]
      local id = w.id
      if id and id ~= 0 then
        seen_worms[id] = true
        -- WA may stop moving a worm whose walk or flight ended in the water.
        if p.pace[id] and w.state ~= "walking" and w.state ~= "roping" then set_pace(w, 1) end
        if p.stalled[id] and w.state ~= "jetpacking" then stall(w, false) end
        if not IN_DEATH[w.state] and not p.drowned_ids[id] then
          local mask = w.collision_mask
          if not mask or (mask & WATER_MASK) ~= 0 then
            local wet, surf_y, depth, bot_y, fx, fy, is_moving = grid:sample(w.x, w.y)
            if not wet then
              p.worm_was_wet[id] = nil
            end
            -- Grounded worm prod tumble on steady flowing water (runs after g:step()
            -- updates fresh flow_vx/flow_vy, with a feet fallback for slope cascades).
            if not w.taken and GROUNDED[w.state] and w.state ~= "frozen" and not NO_WARP_STATES[w.state]
              and (frame - (p.last_prod[id] or -100)) >= WORM_PROD_COOLDOWN then
              local p_wet, p_fx, p_fy, p_mov = wet, fx or 0, fy or 0, is_moving
              if not p_wet or (math.abs(p_fx) + math.abs(p_fy)) < WORM_GROUND_SURGE then
                local fwet, _, _, _, ffx, ffy, fmov = grid:sample(w.x, w.y + 5)
                if fwet and ((ffx or 0) ~= 0 or (ffy or 0) ~= 0 or fmov) then
                  p_wet = true
                  p_fx = ffx or 0
                  p_fy = ffy or 0
                  p_mov = fmov
                end
              end
              local fmag = math.abs(p_fx) + math.abs(p_fy)
              if p_wet and (p_mov or fmag >= WORM_GROUND_SURGE)
                and (math.abs(p_fx) >= WORM_GROUND_SURGE or p_fy >= WORM_GROUND_SURGE + 1 or fmag >= 3) then
                local pvx = clamp(p_fx * WORM_PROD_X, -WORM_PROD_MAX_X, WORM_PROD_MAX_X)
                if math.abs(pvx) < 0.85 then
                  local sol_dl = wa.land.solid(w.x - 6, w.y + 6)
                  local sol_dr = wa.land.solid(w.x + 6, w.y + 6)
                  if not sol_dl and sol_dr then
                    pvx = -1.3
                  elseif sol_dl and not sol_dr then
                    pvx = 1.3
                  elseif p_fx < 0 then
                    pvx = -1.0
                  elseif p_fx > 0 then
                    pvx = 1.0
                  else
                    pvx = (w.facing or 1) * 1.0
                  end
                end
                if w.hit then
                  w:hit({ amount = 0, vx = pvx, vy = WORM_PROD_VY, kind = "prod" })
                else
                  w:warp({ x = w.x, y = w.y, vx = pvx, vy = WORM_PROD_VY })
                end
                p.last_prod[id] = frame
              end
            end
            local submerged = wet and depth >= WORM_DROWN_DEPTH and (bot_y - surf_y) >= MIN_WORM_POOL_DEPTH
            if w.state == "bungee" then
              if submerged and (frame + id) % 10 == 0 then
                p:push_bubble(w.x, w.y - 6, surf_y)
              end
              if p.breath[id] then
                local b = p.breath[id] + BREATH_RECOVER
                if b >= MAX_BREATH then
                  p.breath[id] = nil
                else
                  p.breath[id] = b
                end
              end
            elseif submerged then
              if should_instadrown(w, surf_y, depth, bot_y, is_moving) then
                drown_worm(w, surf_y, bot_y)
              else
                local drain = (w.state == "roping") and BREATH_DRAIN_ROPE or BREATH_DRAIN_NORMAL
                local b = (p.breath[id] or MAX_BREATH) - drain
                if b <= 0 then
                  p.breath[id] = nil
                  drown_worm(w, surf_y, bot_y)
                else
                  p.breath[id] = b
                  local iv = (b < 105) and 4 or 8
                  if (frame + id) % iv == 0 then
                    p:push_bubble(w.x, w.y - 6, surf_y)
                  end
                end
              end
            elseif p.breath[id] then
              local b = p.breath[id] + BREATH_RECOVER
              if b >= MAX_BREATH then
                p.breath[id] = nil
              else
                p.breath[id] = b
              end
            end
          else
            p.breath[id] = nil
            p.worm_was_wet[id] = nil
          end
        end
      end
    end
    for id in pairs(p.drowned_ids) do
      if not seen_worms[id] then
        p.drowned_ids[id] = nil
      end
    end
    for id in pairs(p.breath) do
      if not seen_worms[id] then
        p.breath[id] = nil
      end
    end
    for id in pairs(p.pace) do
      if not seen_worms[id] then
        p.pace[id] = nil
      end
    end
    for id in pairs(p.stalled) do
      if not seen_worms[id] then
        p.stalled[id] = nil
      end
    end
    for id in pairs(p.worm_was_wet) do
      if not seen_worms[id] then
        p.worm_was_wet[id] = nil
      end
    end
    for id in pairs(p.last_prod) do
      if not seen_worms[id] then
        p.last_prod[id] = nil
      end
    end

    -- 2. Scan resting/sleeping non-worm objects so flooded hazards also sink & despawn.
    local seen_objs = p._seen_objs
    for k in pairs(seen_objs) do seen_objs[k] = nil end
    local lists = p._obj_lists
    if not lists then
      lists = { wa.mines, wa.crates, wa.oil, wa.graves }
      p._obj_lists = lists
    end
    for li = 1, #lists do
      local mod = lists[li]
      if mod and mod.all then
        local objs = mod.all()
        for i = 1, #objs do
          local obj = objs[i]
          if obj and obj.alive and obj.id and obj.id ~= 0 then
            seen_objs[obj.id] = true
            step_object(obj, frame)
          end
        end
      end
    end
    -- Clean stale entries for objects removed externally (exploded, picked up, etc.).
    for id in pairs(p.submerged) do
      if not seen_objs[id] and p.stepped_frame[id] ~= frame then
        p.submerged[id] = nil
      end
    end
    for id, f in pairs(p.stepped_frame) do
      if f ~= frame then
        p.stepped_frame[id] = nil
      end
    end

    -- 3. Extinguish any live flames touching water.
    if wa.fire and wa.fire.extinguish then
      local put_out = wa.fire.extinguish(p._fire_pred)
      if put_out and put_out > 0 and frame - p._last_sizzle >= 6 then
        p._last_sizzle = frame
        wa.sound.play({ x = p._sizzle_x, y = p._sizzle_y }, SOUND_SPLISH)
      end
    end

    -- 4. Step fallback sink records (when actor pool was full) and prune finished ones.
    local i = 1
    while i <= #p.drowning do
      local rec = p.drowning[i]
      if not rec.done and not rec.has_actor then
        step_sink_rec(rec)
      end
      if rec.done then
        p.drowning[i] = p.drowning[#p.drowning]
        p.drowning[#p.drowning] = nil
      else
        i = i + 1
      end
    end
  end

  -- What is left of the power of an explosion at (x, y), 0 to 1, or nil in
  -- the dry: less the deeper it is, down to 1 - BLAST_CUT. It splashes and
  -- bubbles. WA sets some of its explosions a little under what goes off
  -- (16 pixels for a mine and an oil drum), so one inside the floor of a
  -- pool counts as in it.
  function p:muffle(x, y, power)
    local wet, surf_y, depth = grid:sample(x, y)
    if not wet and wa.land.solid(x, y) then
      for _ = 1, 2 do
        y = y - 8
        wet, surf_y, depth = grid:sample(x, y)
        if wet then break end
      end
    end
    if not wet then return nil end
    local size = clamp(power / 50, 0.2, 2)
    p:push_splash(x, surf_y, math.floor(8 + 8 * size), 0.8 + 0.4 * size)
    for i = 1, math.floor(4 * size) do
      p:push_bubble(x + (i % 3 - 1) * 5 * i, math.max(surf_y + 2, y - 3 * i), surf_y)
    end
    return 1 - BLAST_CUT * clamp(depth / BLAST_DEPTH, 0, 1)
  end

  function p:on_turn_end()
    -- Real worms already drowned natively; sink actors finish cleanly on their own.
  end

  return p
end

return M
