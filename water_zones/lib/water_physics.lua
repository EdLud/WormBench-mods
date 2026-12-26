-- Water Zones physics: skimming, underwater drag, native worm drowning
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
local FLOOR_SINK_FRAMES = 15    -- brief bubbling before a flooded resting object despawns
local MAX_SINK_AGE = 55
local MAX_SINK_DIST = 96

local IN_DEATH = { dying = true, drowning = true, dead = true }

function M.new(grid)
  local p = {
    grid = grid,
    submerged = {},      -- object.id -> { orig_g, orig_w, frames, entered_on_floor }
    stepped_frame = {},  -- object.id -> last sim frame processed (avoids double-stepping)
    drowned_ids = {},    -- worm.id -> true (cleared if worm disappears/revives cleanly)
    drowning = {},       -- active wdrown sink actor records
    cues = {},           -- cosmetic cues drained by water_render
    _keep_skim_ctrl = nil,
  }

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

  local function drown_worm(worm, surface_y, bot_y)
    if not worm or not worm.id or worm.id == 0 then return false end
    if IN_DEATH[worm.state] or p.drowned_ids[worm.id] then return false end
    local mask = worm.collision_mask
    if mask and (mask & WATER_MASK) == 0 then return false end

    p.drowned_ids[worm.id] = true
    p.submerged[worm.id] = nil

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
    local wet, surf_y, _, bot_y = grid:sample(x, y)
    local st = p.submerged[id]
    if not wet then
      if st then
        -- Left water (e.g. pond drained out or knocked dry): restore original gravity & wind.
        if st.orig_g ~= nil then body.gravity = st.orig_g end
        if st.orig_w ~= nil then body.wind = st.orig_w end
        p.submerged[id] = nil
      end
      return
    end

    local vx = body.vx or 0
    local vy = body.vy or 0

    -- Skimming on first entry (1:1 WA physics math).
    if not st and math.abs(vx) > 6.0 and math.abs(vy) < 8.0 and math.abs(vx) > 1.5 * math.abs(vy) then
      if not wa.land.solid(x, surf_y - 2) then
        body:warp({ x = x, y = surf_y - 1, vx = vx * 0.8, vy = -math.abs(vy) })
        wa.sound.play(body, SOUND_SPLISH)
        p:push_splash(x, surf_y, 7, 0.9)
        return
      end
    end

    if not st then
      st = {
        orig_g = body.gravity,
        orig_w = body.wind,
        frames = 0,
        entered_on_floor = wa.land.solid(x, y + 6),
      }
      -- Zero native gravity/wind while submerged so WA doesn't double-accelerate on top
      -- of our exact underwater velocity step (0.8 * vy + 0.3).
      if st.orig_g ~= nil then body.gravity = 0 end
      if st.orig_w ~= nil then body.wind = 0 end
      p.submerged[id] = st
      wa.sound.play(body, SOUND_SPLASH)
      p:push_splash(x, surf_y, 8, 0.85)
    end

    st.frames = st.frames + 1

    if (frame + id) % 8 == 0 then
      p:push_bubble(x, y, surf_y)
    end

    -- Sink all the way down and despawn ONLY near the bottom of the pond.
    local near_bottom = (y >= bot_y - 6) or wa.land.solid(x, y + 6)
    if st.entered_on_floor then
      -- Resting object flooded by auto_fill/hose/balloon: ignore shallow splashes
      -- and let it bubble briefly before vanishing.
      if (bot_y - surf_y) >= MIN_DROWN_DEPTH and st.frames >= FLOOR_SINK_FRAMES then
        p.submerged[id] = nil
        p.stepped_frame[id] = nil
        despawn_object(body, kind, x)
        return
      end
    elseif near_bottom then
      p.submerged[id] = nil
      p.stepped_frame[id] = nil
      despawn_object(body, kind, x)
      return
    end

    -- Apply WA underwater drag and sinking speed.
    body:warp({ x = x, y = y, vx = vx * DRAG, vy = vy * DRAG + SINK_ACC })
  end

  function p:on_body_move(body)
    if not body then return end
    local kind = body.kind or "worm"
    local id = body.id
    if not id or id == 0 then return end

    -- NOTE: WormHandle has NO `.alive` field! Only ActorHandle and WorldHandle do.
    if kind == "worm" then
      if IN_DEATH[body.state] or p.drowned_ids[id] then return end
      local mask = body.collision_mask
      if mask and (mask & WATER_MASK) == 0 then return end

      local x, y = body.x, body.y
      local wet, surf_y, depth, bot_y = grid:sample(x, y)
      if not wet then return end

      local vx = body.vx or 0
      local vy = body.vy or 0
      if depth >= 2 and depth < WORM_DROWN_DEPTH + 4
        and math.abs(vx) > 6.0 and math.abs(vy) < 8.0 and math.abs(vx) > 1.5 * math.abs(vy) then
        if not wa.land.solid(x, surf_y - 2) then
          body:warp({ x = x, y = surf_y + 2, vx = vx * 0.8, vy = -math.abs(vy) })
          wa.sound.play(body, SOUND_SPLISH)
          p:push_splash(x, surf_y, 7, 0.9)
          if not keep_skim_control() then
            body:set_state("tumbling")
          end
          return
        end
      end

      if depth >= WORM_DROWN_DEPTH and (bot_y - surf_y) >= MIN_WORM_POOL_DEPTH then
        drown_worm(body, surf_y, bot_y)
      end
      return
    end

    step_object(body, wa.world.frame() or 0)
  end

  function p:step_frame()
    local frame = wa.world.frame() or 0

    -- 1. Scan all living worms so resting/walking/teleported worms also drown.
    local worms = wa.worms.all()
    local seen_worms = {}
    for i = 1, #worms do
      local w = worms[i]
      local id = w.id
      if id and id ~= 0 then
        seen_worms[id] = true
        if not IN_DEATH[w.state] and not p.drowned_ids[id] then
          local mask = w.collision_mask
          if not mask or (mask & WATER_MASK) ~= 0 then
            local wet, surf_y, depth, bot_y = grid:sample(w.x, w.y)
            if wet and depth >= WORM_DROWN_DEPTH and (bot_y - surf_y) >= MIN_WORM_POOL_DEPTH then
              drown_worm(w, surf_y, bot_y)
            end
          end
        end
      end
    end
    for id in pairs(p.drowned_ids) do
      if not seen_worms[id] then
        p.drowned_ids[id] = nil
      end
    end

    -- 2. Scan resting/sleeping non-worm objects so flooded hazards also sink & despawn.
    local seen_objs = {}
    local lists = { wa.mines, wa.crates, wa.oil, wa.graves }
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

    -- 3. Step fallback sink records (when actor pool was full) and prune finished ones.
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

  function p:on_turn_end()
    -- Real worms already drowned natively; sink actors finish cleanly on their own.
  end

  return p
end

return M
