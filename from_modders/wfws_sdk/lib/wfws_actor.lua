-- wfws_actor: shared WormBench API 5 runtime for Actor Base entities,
-- projectile/persistent presets, state-driven actor sprites (including native
-- WA stock sprites via wa_sprites and smooth turn_rate), sound states, and
-- lockstep patrol / aggro / engagement AI.

local M = {}

local PI = math.pi
local TWO_PI = PI * 2
local RAD_TO_DEG = 180 / PI
local DEG_TO_RAD = PI / 180

M.TEAM_TINTS = {
  [0] = 0xFF6447,
  [1] = 0x4764FF,
  [2] = 0x47FF64,
  [3] = 0xE6E647,
  [4] = 0xE647E6,
  [5] = 0x47E6E6,
}

local MOVING_WORM_STATES = {
  walking = true,
  jumping = true,
  jump_prepare = true,
  jump_falling = true,
  falling = true,
  firing = true,
  charging = true,
  roping = true,
  rope_firing = true,
  after_rope = true,
  jetpacking = true,
  parachuting = true,
  bungee = true,
  tumbling = true,
  blasted = true,
  hit = true,
  skimming = true,
  drilling = true,
  punching = true,
  torching = true,
  kamikaze = true,
}

local PRESETS = {
  sentry = {
    gravity = 1,
    persist = true,
    drown = true,
    grab = true,
    origin = "bottom",
    hp = 50,
    team_tint = true,
    planter_ignore_ticks = 20,
    body = { layer = "object", shape = "worm", hits = { land = true, objects = true }, hit_by = "all" },
  },
  walker = {
    gravity = 1,
    persist = true,
    drown = true,
    grab = true,
    origin = "center",
    hp = 40,
    team_tint = true,
    planter_ignore_ticks = 20,
    body = { layer = "object", shape = "worm", hits = { land = true, objects = true }, hit_by = "all" },
    ai = {
      mode = "walk",
      walk_every = { min = 35, max = 100 },
      walk_duration = { min = 30, max = 80 },
      walk_speed = 2,
      step_height = 4,
      direction = "weighted",
      right_bias = 50,
      on_wall = "jump",
      jump_angle_deg = 25,
      jump_speed = 6,
      edge_jump_angle_deg = 0,
      edge_jump_speed = 0,
      sense_every = 5,
      detect_radius = 220,
      aggro_on = "moved",
      max_home_dist = 360,
      max_chase_dist = 420,
      max_chase_ticks = 180,
      giveup_cooldown = 120,
      rehome_after_ticks = 250,
    },
  },
  drone = {
    gravity = 0,
    persist = true,
    drown = true,
    grab = "projectile",
    origin = "center",
    hp = 25,
    team_tint = true,
    planter_ignore_ticks = 20,
    body = { layer = "object", shape = "worm", hits = { land = true, worms = true }, hit_by = "all" },
    ai = {
      mode = "fly",
      move_every = { min = 20, max = 55 },
      move_duration = { min = 30, max = 70 },
      speed_x = 2.6,
      speed_y = 2.0,
      dir_x = "weighted",
      right_bias = 50,
      dir_y = "weighted",
      up_bias = 45,
      up_weight = 0.72,
      down_weight = 1.15,
      damping = 0.94,
      hover_bob = 0.3,
      water_clearance = 28,
      on_wall = "turn",
      sense_every = 5,
      detect_radius = 235,
      aggro_on = "moved",
      max_home_dist = 410,
      max_chase_dist = 440,
      max_chase_ticks = 150,
      giveup_cooldown = 150,
      rehome_after_ticks = 250,
      engage = {
        mode = "orbit",
        orbit_radius = 34,
        orbit_speed = 3.2,
        orbit_ticks = 100,
        then_explode = true,
      },
    },
  },
  mine_deployable = {
    gravity = 1,
    persist = true,
    drown = false,
    grab = true,
    origin = "center",
    hp = 0,
    planter_ignore_ticks = 20,
    body = { physics = "mine", layer = "object", shape = "missile", hits = { land = true, worms = true, objects = true }, hit_by = "all" },
  },
  prop = {
    gravity = 1,
    persist = true,
    drown = false,
    grab = false,
    origin = "bottom",
    hp = 80,
    body = { layer = "object", shape = "worm", hits = { land = true, objects = true }, hit_by = "all", mask = true },
  },
  missile = {
    gravity = 1,
    persist = false,
    drown = true,
    grab = "projectile",
    origin = "center",
    hp = 0,
    body = { physics = "mine", layer = "missile", shape = "missile", hits = { land = true, worms = true, objects = true, crates = true, mines = true }, hit_by = "all" },
    bounce = { restitution = 0.65, friction = 0.93, max = 0, sides = 15 },
  },
  grenade = {
    gravity = 1,
    persist = false,
    drown = true,
    grab = "projectile",
    origin = "center",
    hp = 0,
    fuse_ms = 3000,
    body = { physics = "mine", layer = "missile", shape = "missile", hits = { land = true, objects = true }, hit_by = "all" },
    bounce = { restitution = 0.55, friction = 0.90, max = 0, sides = 15 },
    explode = { damage = 50, push = 5, id = 100 },
  },
  mine = {
    gravity = 1,
    persist = true,
    drown = false,
    grab = true,
    origin = "center",
    hp = 0,
    fuse_ms = 0,
    body = { physics = "mine", layer = "object", shape = "missile", hits = { land = true, objects = true }, hit_by = "all" },
    bounce = { restitution = 0.25, friction = 0.85, max = 0, sides = 15 },
    explode = { damage = 45, push = 5, id = 100 },
  },
  burning_sheep = {
    gravity = 1,
    persist = false,
    drown = true,
    grab = "projectile",
    origin = "center",
    hp = 0,
    fuse_ms = 9000,
    body = { physics = "mine", layer = "missile", shape = "missile", hits = { land = true, objects = true, worms = true }, hit_by = "all" },
    bounce = { restitution = 0.50, friction = 0.30, max = 2, sides = 15 },
    explode = { damage = 50, push = 5, id = 100, fire = { count = 8, duration = 4000, up_power = 100, damage = 20 } },
  },
  dud_mine = {
    gravity = 1,
    persist = true,
    drown = false,
    grab = true,
    origin = "center",
    hp = 0,
    armed = false,
    body = { physics = "mine", layer = "object", shape = "missile", hits = { land = true, objects = true }, hit_by = "all" },
    bounce = { restitution = 0.25, friction = 0.85, max = 0, sides = 15 },
  },
}

local ACTORS = {}
local ACTOR_IDS = {}
local BRUSHES = {}
local DRAW_HOOKED = false
local CLEANUP_HOOKED = false
local REGISTERED_STOCK_SPRITES = {}

local function ensure_cleanup_hook()
  if CLEANUP_HOOKED or not wa or not wa.on or not wa.on.turn_start then return end
  CLEANUP_HOOKED = true
  wa.on.turn_start(function()
    for i = #ACTOR_IDS, 1, -1 do
      local id = ACTOR_IDS[i]
      local st = ACTORS[id]
      if not st or st.done or not st.actor or st.actor.alive == false then
        ACTORS[id] = nil
        ACTOR_IDS[i] = ACTOR_IDS[#ACTOR_IDS]
        ACTOR_IDS[#ACTOR_IDS] = nil
      else
        st.turn_disabled = false
      end
    end
  end)
end

local function clone_val(v)
  if type(v) ~= "table" then return v end
  local out = {}
  for k, item in next, v do
    out[k] = clone_val(item)
  end
  return out
end

local function deep_merge(base, patch)
  if type(patch) ~= "table" then return clone_val(base) end
  local out = type(base) == "table" and clone_val(base) or {}
  for k, v in next, patch do
    if type(v) == "table" and type(out[k]) == "table" then
      out[k] = deep_merge(out[k], v)
    else
      out[k] = clone_val(v)
    end
  end
  return out
end

function M.preset(name)
  local p = PRESETS[name]
  if not p then return nil end
  return clone_val(p)
end

function M.extend(base, patch)
  local b = type(base) == "string" and (M.preset(base) or {}) or (type(base) == "table" and base or {})
  return deep_merge(b, patch)
end

function M.state(a_or_id)
  if type(a_or_id) == "number" then return ACTORS[a_or_id] end
  if a_or_id ~= nil and a_or_id.id ~= nil then return ACTORS[a_or_id.id] end
  return nil
end

local function is_stock_sprite_name(s)
  if type(s) ~= "string" or s == "" then return false end
  if string.find(s, "/", 1, true) or string.find(s, "\\", 1, true) then return false end
  if string.find(s, ".", 1, true) then return false end
  return true
end

-- Collect bare Gfx.dir sprite names from spec.art.states and pre-load via wa.assets.load.
-- Safe inside component install(ctx).
function M.register_assets(spec)
  if type(spec) ~= "table" then return end
  local art = type(spec.art) == "table" and spec.art or nil
  local head = type(spec.head) == "table" and spec.head.enabled ~= false and spec.head or nil
  if not art and not head then return end
  local list = {}
  local seen = {}
  local function add_name(s)
    if is_stock_sprite_name(s) and not seen[s] and not REGISTERED_STOCK_SPRITES[s] then
      seen[s] = true
      REGISTERED_STOCK_SPRITES[s] = true
      list[#list + 1] = s
    end
  end
  if is_stock_sprite_name(spec.sprite) then add_name(spec.sprite) end
  if art and type(art.states) == "table" then
    for _, st in next, art.states do
      if type(st) == "string" then
        add_name(st)
      elseif type(st) == "table" then
        add_name(st.sprite or st.sheet)
      end
    end
  end
  if head then
    add_name(head.sprite)
    add_name(head.fire_sprite)
  end
  if #list > 0 and wa and wa.assets and wa.assets.load then
    wa.assets.load({ wa_sprites = list })
  end
end

local function play_sound(target, snd, priority)
  if not target or not wa or not wa.sound or not wa.sound.play then return end
  if snd == nil or snd == 0 or snd == "" or snd == false then return end
  local path = type(snd) == "table" and (snd.path or snd.id) or snd
  local prio = type(snd) == "table" and (tonumber(snd.priority) or priority or 8) or (priority or 8)
  if type(path) == "number" and path > 0 then
    wa.sound.play(target, path, prio)
  elseif type(path) == "string" and path ~= "" then
    wa.sound.play(target, path, prio)
  end
end

local function rand_range(r, def_lo, def_hi)
  if type(r) == "number" then return math.max(0, math.floor(r)) end
  if type(r) == "table" then
    local lo = math.floor(tonumber(r.min or r[1] or def_lo) or def_lo)
    local hi = math.floor(tonumber(r.max or r[2] or lo) or lo)
    if hi < lo then hi = lo end
    if lo == hi then return lo end
    return wa.random(lo, hi)
  end
  if def_hi and def_hi > def_lo then return wa.random(def_lo, def_hi) end
  return def_lo
end

local function clamp(v, lo, hi)
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

local function short_arc(cur_deg, target_deg)
  return (target_deg - cur_deg + 180) % 360 - 180
end

local function normalize_art_state(entry, fallback)
  if type(entry) == "string" then
    local same = entry == fallback.sprite
    return {
      sprite = entry,
      frames = same and (fallback.frames or 1) or 1,
      fps = same and (fallback.fps or 12) or 12,
      scale = 1,
      feet_y = same and fallback.feet_y or nil,
      cell_h = same and fallback.cell_h or nil,
    }
  elseif type(entry) == "table" then
    local custom_sprite = entry.sprite or entry.sheet
    local same = (custom_sprite == nil) or (custom_sprite == fallback.sprite)
    return {
      sprite = custom_sprite or fallback.sprite,
      frames = math.max(1, math.floor(tonumber(entry.frames) or (same and fallback.frames) or 1)),
      fps = math.max(1, tonumber(entry.fps) or (same and fallback.fps) or 12),
      scale = tonumber(entry.scale) or 1,
      width = tonumber(entry.width),
      height = tonumber(entry.height),
      offset_x = tonumber(entry.offset_x),
      offset_y = tonumber(entry.offset_y),
      rotation_deg = tonumber(entry.rotation_deg),
      feet_y = tonumber(entry.feet_y) or (same and fallback.feet_y) or nil,
      cell_h = tonumber(entry.cell_h) or (same and fallback.cell_h) or nil,
      loop = entry.loop,
    }
  end
  return nil
end

local function art_uses_lua_draw(spec)
  if type(spec.head) == "table" and spec.head.enabled ~= false then return true end
  if type(spec.art) ~= "table" then return false end
  local art = spec.art
  if type(art.states) == "table" and next(art.states) ~= nil then return true end
  if art.rot and art.rot ~= "upright" then return true end
  if art.turn_rate ~= nil and (tonumber(art.turn_rate) or 1.0) < 0.999 then return true end
  if (tonumber(art.offset_x) or 0) ~= 0 or (tonumber(art.offset_y) or 0) ~= 0 then return true end
  if (tonumber(art.rotation_deg) or 0) ~= 0 then return true end
  return false
end

local function normalize_deg(d)
  local r = (d + 180) % 360 - 180
  if r <= -180 then r = r + 360 end
  return r
end

local function clamp_head_deg(world_deg, head, facing)
  local d = normalize_deg(world_deg)
  local up_lim = math.abs(tonumber(head.clamp_up_deg) or 90)
  local dn_lim = math.abs(tonumber(head.clamp_down_deg) or 90)
  if facing < 0 then
    local elev = d >= 0 and (180 - d) or (-180 - d)
    local ce = clamp(elev, -up_lim, dn_lim)
    return ce >= 0 and normalize_deg(180 - ce) or normalize_deg(-180 - ce)
  end
  return clamp(d, -up_lim, dn_lim)
end

local tint_ok
local function supports_tint()
  if tint_ok == nil then
    tint_ok = wa and wa.draw and wa.draw.brush and pcall(wa.draw.brush, { sprite = "grenade", tint = true }) or false
  end
  return tint_ok
end

local function draw_actor_head(a, st, draw_x, draw_y, now, frac)
  local head = st.head
  if not head then return end
  local is_firing = st.fire_anim_until ~= nil and now < st.fire_anim_until and head.fire_brush ~= nil
  local brush = is_firing and head.fire_brush or head.brush
  if not brush then return end
  local frames = is_firing and math.max(1, head.fire_frames or 1) or math.max(1, head.frames or 1)
  local fps = is_firing and math.max(1, head.fire_fps or 18) or math.max(1, head.fps or 12)
  local do_loop = is_firing and (head.fire_loop == true) or (not is_firing and head.loop ~= false)
  local t0 = is_firing and (st.fire_anim_start or now) or (st.spawn_frame or 0)
  local elapsed = math.max(0, now - t0)
  local frame = 0
  if frames > 1 then
    local raw = math.floor((elapsed / 50) * fps)
    frame = not do_loop and math.min(frames - 1, raw) or (raw % frames)
  end
  local sc = tonumber(head.scale) or 1
  local bw = (head.width or (type(brush.width) == "number" and brush.width) or 32) * sc
  local bh = (head.height or (type(brush.height) == "number" and brush.height) or 32) * sc
  local facing = (st.facing or 1) < 0 and -1 or 1
  local base_ox = (st.draw_art and tonumber(st.draw_art.offset_x)) or 0
  local base_oy = (st.draw_art and tonumber(st.draw_art.offset_y)) or 0
  local hox = tonumber(head.offset_x) or 0
  local hoy = tonumber(head.offset_y) or 0
  if head.mirror_offset ~= false then hox = hox * facing end
  local cur_deg = st.head_angle_deg or (facing < 0 and 180 or 0)
  local prev_deg = st.prev_head_angle_deg
  local aim_deg = prev_deg ~= nil and (prev_deg + short_arc(prev_deg, cur_deg) * frac) or cur_deg
  local aim_rad = aim_deg * DEG_TO_RAD
  local pr = tonumber(head.pivot_radius) or 0
  local hx = draw_x + base_ox + hox + wa.math.cos(aim_rad) * pr
  local hy = draw_y + base_oy + hoy + wa.math.sin(aim_rad) * pr
  local flip_y = head.flip_with_facing ~= false and (wa.math.cos(aim_rad) < 0)
  local art_off_rad = (tonumber(head.rotation_deg) or 0) * DEG_TO_RAD * (flip_y and -1 or 1)
  local draw_h = flip_y and -bh or bh
  local col = st.head_tint and (0xFF000000 + st.head_tint) or 0xFFFFFFFF
  brush:box(hx, hy, bw, draw_h, aim_rad + art_off_rad, frame, col, supports_tint() and a or nil)
end

-- Resolve a brush under the current running mod so relative sprite paths
-- belong to the spawning bundle (wa.draw.brush captures running_id).
local function get_brush(sprite, owner_key)
  if type(sprite) ~= "string" or sprite == "" then return nil end
  local key = (owner_key or (wa and wa._mod) or "") .. "|" .. sprite
  local b = BRUSHES[key]
  if b ~= nil then return b end
  if not wa or not wa.draw or not wa.draw.brush then return nil end
  local spec = { sprite = sprite }
  if supports_tint() then
    spec.tint = true
    local ok, created = pcall(wa.draw.brush, spec)
    if ok and created then
      BRUSHES[key] = created
      return created
    end
    spec.tint = nil
  end
  local ok, created = pcall(wa.draw.brush, spec)
  if ok and created then
    BRUSHES[key] = created
    return created
  end
  return nil
end

local function ensure_draw_hook()
  if DRAW_HOOKED or not wa or not wa.on or not wa.on.draw then return end
  DRAW_HOOKED = true
  wa.on.draw(function()
    local now = (wa.world and wa.world.frame and wa.world.frame()) or 0
    local frac = (wa.draw and wa.draw.fraction and wa.draw.fraction()) or 0
    for i = #ACTOR_IDS, 1, -1 do
      local id = ACTOR_IDS[i]
      local st = ACTORS[id]
      if st and not st.done and st.actor and st.actor.alive ~= false and st.draw_art then
        local a = st.actor
        local da = st.draw_art
        local is_hurt = st.hurt_until ~= nil and now < st.hurt_until and da.states.hurt ~= nil
        local mode = is_hurt and "hurt" or (st.ai_state or "idle")
        local has_main = da.fallback ~= nil and type(da.fallback.sprite) == "string" and da.fallback.sprite ~= ""
        local ast = da.states[mode]
        if not ast then
          if has_main then
            -- When the actor has a main sprite, optional state overrides only
            -- replace the states they belong to; every other state falls back
            -- to the main sprite instead of being hijacked by `idle`.
            if mode == "chase" or mode == "orbit" or mode == "dive" or mode == "alert" then
              local flying = st.ai and (st.ai.mode == "fly" or (st.ai.mode == "walk_fly" and st.aggro_flying))
              ast = da.states.angry or da.states.chase or (flying and da.states.fly or da.states.walk) or da.fallback
            else
              ast = da.fallback
            end
          else
            -- State-only actor (no main sprite): fall back across related states.
            if mode == "chase" or mode == "orbit" or mode == "dive" or mode == "alert" then
              ast = da.states.angry or da.states.chase or da.states.fly or da.states.walk or da.states.idle
            elseif mode == "jump" then
              ast = da.states.jump or da.states.walk or da.states.idle
            elseif mode == "walk" or mode == "fly" then
              ast = da.states[mode] or da.states.idle
            elseif mode == "hurt" then
              ast = da.states.hurt or da.states.idle
            else
              ast = da.states.idle
            end
          end
        end
        ast = ast or da.fallback
        if ast and type(ast.sprite) == "string" and ast.sprite ~= "" then
          local brush = ast.brush or get_brush(ast.sprite, st.mod_id)
          if brush then
            local frames = math.max(1, ast.frames or 1)
            local fps = math.max(1, ast.fps or 12)
            local anim_t0 = is_hurt and (st.hurt_start or now) or (st.anim_start or 0)
            local elapsed = math.max(0, now - anim_t0)
            local frame = 0
            if frames > 1 then
              local raw = math.floor((elapsed / 50) * fps)
              local do_loop = ast.loop ~= nil and ast.loop or (mode ~= "jump")
              frame = not do_loop and math.min(frames - 1, raw) or (raw % frames)
            end
            local sc = (ast.scale or 1) * (st.spec.scale or 1)
            local bw = (ast.width or (type(brush.width) == "number" and brush.width) or st.spec.cell_w or 60) * sc
            local bh = (ast.height or (type(brush.height) == "number" and brush.height) or st.spec.cell_h or 60) * sc
            local facing = st.facing < 0 and -1 or 1
            local faces_left
            if type(ast.faces_left) == "boolean" then
              faces_left = ast.faces_left
            elseif type(da.faces_left) == "boolean" then
              faces_left = da.faces_left
            else
              faces_left = is_stock_sprite_name(ast.sprite)
            end
            local draw_sign = faces_left and -facing or facing
            local col = 0xFFFFFFFF
            if st.tint then
              col = 0xFF000000 + st.tint
            end
            local cur_ang = st.angle or 0
            local prev_ang = st.prev_draw_angle
            local interp_ang = prev_ang ~= nil and (prev_ang + short_arc(prev_ang, cur_ang) * frac) or cur_ang
            local drawn_deg = interp_ang
            if da.rot == "roam" and facing < 0 then
              drawn_deg = -drawn_deg
            elseif da.rot == "direction" and facing < 0 then
              drawn_deg = 180 - drawn_deg
            end
            local base_rot = ast.rotation_deg ~= nil and tonumber(ast.rotation_deg) or (tonumber(da.rotation_deg) or 0)
            drawn_deg = drawn_deg + (base_rot or 0) * facing
            local ox = ast.offset_x ~= nil and tonumber(ast.offset_x) or (tonumber(da.offset_x) or 0)
            local oy = ast.offset_y ~= nil and tonumber(ast.offset_y) or (tonumber(da.offset_y) or 0)
            if da.origin == "bottom" and not is_stock_sprite_name(ast.sprite) then
              local fy = tonumber(ast.feet_y) or (brush.feet_y and tonumber(brush.feet_y)) or nil
              local ch = tonumber(ast.cell_h) or (type(brush.height) == "number" and brush.height) or st.spec.cell_h
              if fy ~= nil and ch ~= nil and ch > 0 then
                oy = oy - ((fy / ch) - 0.5) * bh
              else
                oy = oy - bh * 0.5
              end
            end
            local ax, ay = a.x or 0, a.y or 0
            local raw_x, raw_y = st.last_frame_x, st.last_frame_y
            local px, py = st.prev_draw_x, st.prev_draw_y
            local draw_x, draw_y = ax, ay
            -- The engine already interpolates a physical actor's x/y during
            -- draw (render_motion). Only smooth here when it is not moving the
            -- read position (a Lua step with vx/vy cleared), or the sprite
            -- would be interpolated twice and lag a frame behind.
            local engine_moves = raw_x == nil or raw_y == nil
              or math.abs(ax - raw_x) > 0.001 or math.abs(ay - raw_y) > 0.001
            if not engine_moves and frac > 0 and px ~= nil and py ~= nil
              and math.abs(raw_x - px) <= 48 and math.abs(raw_y - py) <= 48 then
              draw_x = px + (raw_x - px) * frac
              draw_y = py + (raw_y - py) * frac
            end
            if st.head and st.head.layer == "back" then
              draw_actor_head(a, st, draw_x, draw_y, now, frac)
            end
            brush:box(draw_x + ox, draw_y + oy, bw * draw_sign, bh, drawn_deg * DEG_TO_RAD, frame, col, supports_tint() and a or nil)
            if st.head and st.head.layer ~= "back" then
              draw_actor_head(a, st, draw_x, draw_y, now, frac)
            end
          end
        elseif st.head then
          local ax, ay = a.x or 0, a.y or 0
          draw_actor_head(a, st, ax, ay, now, frac)
        end
      end
    end
  end)
end

local FIRING_MOD = nil
local function get_firing_mod()
  if FIRING_MOD == false then return nil end
  if FIRING_MOD ~= nil then return FIRING_MOD end
  local ok, mod = pcall(require, "wf-lib/wfws_actor_firing")
  if ok and mod then
    FIRING_MOD = mod
    return mod
  end
  FIRING_MOD = false
  return nil
end

local function unregister_actor(id)
  if FIRING_MOD and FIRING_MOD.unregister then
    FIRING_MOD.unregister(id)
  end
  local st = ACTORS[id]
  if not st then return end
  ACTORS[id] = nil
  for i = #ACTOR_IDS, 1, -1 do
    if ACTOR_IDS[i] == id then
      ACTOR_IDS[i] = ACTOR_IDS[#ACTOR_IDS]
      ACTOR_IDS[#ACTOR_IDS] = nil
      break
    end
  end
end

local function actor_die(a, st)
  if not st or st.done then return end
  st.done = true
  local spec = st.spec
  local x, y = a.x or 0, a.y or 0
  local owner = (st.owner and st.owner ~= "none") and st.owner or a
  local snd = type(spec.sounds) == "table" and spec.sounds.die or nil
  play_sound(a, snd, 9)
  if type(spec.on_die) == "function" then
    pcall(spec.on_die, a, st)
  end
  local exp = spec.explode
  if type(spec.on_explode_fx) == "function" then
    pcall(spec.on_explode_fx, x, y, a, owner)
  elseif type(exp) == "table" and exp.damage and exp.damage > 0 then
    if exp.native and a.explode then
      pcall(a.explode, a, { damage = exp.damage, id = exp.id or 100 })
    elseif wa and wa.world and wa.world.explode then
      pcall(wa.world.explode, {
        x = x,
        y = y,
        owner = owner,
        damage = exp.damage,
        id = exp.id or 100,
      })
    elseif a.explode then
      pcall(a.explode, a, { damage = exp.damage, id = exp.id or 100 })
    end
  end
  if type(exp) == "table" and type(exp.fire) == "table" and wa and wa.fire and wa.fire.spawn then
    local fire = exp.fire
    pcall(wa.fire.spawn, {
      owner = a,
      x = x,
      y = y,
      count = fire.count or 8,
      duration = fire.duration or 4000,
      up_power = fire.up_power or 100,
      damage = fire.damage or 20,
    })
  end
  unregister_actor(a.id)
  if a.remove then pcall(a.remove, a) end
end

local function worm_by_id(id)
  if id == nil or not wa.worms or not wa.worms.all then return nil end
  local worms = wa.worms.all()
  for i = 1, #worms do
    if worms[i].id == id then return worms[i] end
  end
  return nil
end

local function has_los(x1, y1, x2, y2)
  if wa and wa.land and wa.land.trace then
    return wa.land.trace(x1, y1, x2, y2) == nil
  end
  if not wa or not wa.world or not wa.world.trace then return true end
  local hit = wa.world.trace({ x0 = x1, y0 = y1, x1 = x2, y1 = y2, radius = 0, with = { "terrain" } })
  return not (hit and hit.hit ~= false)
end

local function find_damage_attacker(ax, ay, hit, st, agg)
  if hit and hit.attacker and hit.attacker.id ~= nil then
    return hit.attacker.id
  end
  if not wa or not wa.worms or not wa.worms.all then return nil end
  local worms = wa.worms.all()
  local allow_friend = agg and agg.friendly_fire == true
  local ref_x = (hit and tonumber(hit.x)) or ax
  local ref_y = (hit and tonumber(hit.y)) or ay
  local hit_team = hit and tonumber(hit.team)
  local best_team_id, best_team_d2 = nil, math.huge
  local turn_enemy_id = nil
  local best_any_id, best_any_d2 = nil, math.huge

  for i = 1, #worms do
    local w = worms[i]
    if w and (w.hp or 0) > 0 and w.visible ~= false then
      local enemy = allow_friend or (st.alliance == nil or st.alliance < 0 or w.alliance ~= st.alliance)
      if enemy then
        local dx, dy = (w.x or 0) - ref_x, (w.y or 0) - ref_y
        local d2 = dx * dx + dy * dy
        if hit_team ~= nil and hit_team >= 0 and w.team == hit_team then
          if w.turn == true then
            return w.id
          end
          if d2 < best_team_d2 then
            best_team_d2 = d2
            best_team_id = w.id
          end
        end
        if w.turn == true then
          turn_enemy_id = w.id
        end
        if d2 < best_any_d2 then
          best_any_d2 = d2
          best_any_id = w.id
        end
      end
    end
  end

  return best_team_id or turn_enemy_id or best_any_id
end

local function worm_moved(w, st)
  if w.state ~= nil and MOVING_WORM_STATES[w.state] then return true end
  if math.abs(w.vx or 0) > 0.05 or math.abs(w.vy or 0) > 0.05 then return true end
  if st and st.seen_worms then
    local prev = st.seen_worms[w.id]
    local wx, wy = w.x or 0, w.y or 0
    st.seen_worms[w.id] = { x = wx, y = wy }
    if prev then
      local dx, dy = wx - prev.x, wy - prev.y
      if dx * dx + dy * dy >= 1.0 then return true end
    end
  end
  return false
end

local function ai_active(st)
  local ai = st.ai
  if not ai or ai.mode == "none" or not ai.mode then return false end
  local gate = ai.active_on or "always"
  if gate == "always" then return true end
  local owner = st.owner
  if gate == "enemy_turn" then
    return not (owner and owner ~= "none" and owner.turn == true)
  elseif gate == "own_turn" then
    return owner and owner ~= "none" and owner.turn == true
  elseif gate == "after_retreat" then
    if st.armed_retreat then return true end
    if not owner or owner == "none" or owner.turn ~= true then
      st.armed_retreat = true
      return true
    end
    return false
  end
  return true
end

local function pick_dir(kind, right_bias)
  if kind == "left" then return -1 end
  if kind == "right" then return 1 end
  if kind == "weighted" then
    local bias = clamp(tonumber(right_bias) or 50, 0, 100)
    return wa.random(1, 100) <= bias and 1 or -1
  end
  return wa.random(0, 1) == 0 and -1 or 1
end

local function pick_dir_y(kind, up_bias)
  if kind == "up" then return -1 end
  if kind == "down" then return 1 end
  if kind == "hover" then return 0 end
  if kind == "weighted" then
    local bias = clamp(tonumber(up_bias) or 50, 0, 100)
    return wa.random(1, 100) <= bias and -1 or 1
  end
  local r = wa.random(-1, 1)
  return r
end

local function set_ai_state(st, next_state, now)
  if st.ai_state == next_state then return end
  st.ai_state = next_state
  st.anim_start = now
end

local function alliance_turn_worm(st)
  if not st or st.alliance == nil or st.alliance < 0 then return nil end
  local owner = st.owner
  if owner and owner ~= "none" and owner.alive ~= false and owner.turn == true then
    return owner
  end
  if wa and wa.worms and wa.worms.all then
    local worms = wa.worms.all()
    for i = 1, #worms do
      local w = worms[i]
      if w and w.turn == true and (w.hp or 0) > 0 and w.alliance == st.alliance then
        return w
      end
    end
  end
  return nil
end

local function try_collect_crate(st, crate)
  if not st or not st.spec or st.spec.collects_crates ~= true then return false end
  if not crate or crate.kind ~= "crate" or crate.alive == false then return false end
  local recipient = alliance_turn_worm(st)
  if not recipient then return false end
  if crate.warp then
    pcall(crate.warp, crate, { x = recipient.x, y = recipient.y - 10 })
    return true
  end
  return false
end

local function object_blocked(a, st, x, y)
  if not (wa and wa.world and wa.world.collides) then return false end
  local body = st and st.spec and st.spec.body
  local hits = type(body) == "table" and type(body.hits) == "table" and body.hits or nil
  if not hits then return false end
  local collects = st and st.spec and st.spec.collects_crates == true
  local with_list = {}
  if hits.objects then with_list[#with_list + 1] = "oil" end
  if hits.crates and not collects then with_list[#with_list + 1] = "crates" end
  if hits.mines then with_list[#with_list + 1] = "mines" end
  if hits.worms then with_list[#with_list + 1] = "worms" end
  if hits.actors then with_list[#with_list + 1] = "actors" end
  local rad = (body.shape == "missile") and 4 or 7
  local ignore = a and { a } or nil
  if #with_list > 0 then
    local ok, hit = pcall(wa.world.collides, {
      x = x,
      y = y,
      radius = rad,
      with = with_list,
      ignore = ignore,
    })
    if ok and hit == true then return true end
  end
  if collects and hits.crates then
    local ok_c, hit_c = pcall(wa.world.collides, {
      x = x,
      y = y,
      radius = rad,
      with = { "crates" },
      ignore = ignore,
    })
    if ok_c and hit_c == true then
      local recipient = alliance_turn_worm(st)
      if recipient and wa.crates and wa.crates.all then
        local nearby = wa.crates.all({ near = { x, y, rad + 16 } })
        for i = 1, #nearby do
          try_collect_crate(st, nearby[i])
        end
        return false
      end
      return true
    end
  end
  return false
end

local function can_fit(a, x, y, st)
  if a.fits and not a:fits(x, y) then
    return false
  elseif not a.fits and wa and wa.land and wa.land.solid and wa.land.solid(x, y) then
    return false
  end
  if st and object_blocked(a, st, x, y) then
    return false
  end
  return true
end

-- Swept overhead clearance check so thin girders between y and y-height are caught.
local function ceiling_clear(a, cx, cy, height, st)
  local h = height or 44
  if wa and wa.land and wa.land.trace then
    if wa.land.trace(cx, cy - 4, cx, cy - h) ~= nil then
      return false
    end
  end
  if not can_fit(a, cx, cy - math.floor(h * 0.5), st) then
    return false
  end
  return can_fit(a, cx, cy - h, st)
end

local function is_grounded(a, ax, ay, st, now)
  if st and st.knockback_until and now ~= nil and now < st.knockback_until then
    return false
  end
  if math.abs(a.vy or 0) > 0.5 then
    return false
  end
  local supported = false
  if a.fits and not a:fits(ax, ay + 2) then
    supported = true
  elseif a.on_feet and a:on_feet() == true then
    supported = true
  elseif st and st.contact_support_frame and now ~= nil and (now - st.contact_support_frame) <= 2 then
    supported = true
  elseif st and object_blocked(a, st, ax, ay + 4) then
    supported = true
  elseif not a.fits and wa and wa.land and wa.land.solid and wa.land.solid(ax, ay + 12) == true then
    supported = true
  end
  if not supported then
    return false
  end
  -- Match WA's walking_shot physically_active wait: let landing/knockback slides
  -- settle instead of snapping vx to 0 immediately. Apply gentle ground drag for
  -- non-mine bodies (which have no native ground friction in WA).
  local vx = a.vx or 0
  if math.abs(vx) > 0.35 then
    local body = st and st.spec and st.spec.body
    if not (type(body) == "table" and body.physics == "mine") then
      a.vx = vx * 0.72
    end
    return false
  end
  return true
end

-- Derive motion state when AI is absent or gated off so assigning `art.states.idle`
-- only shows while actually settled rather than overriding the main sprite in flight.
local function sync_motion_state(a, st, now)
  local vx = a.vx or 0
  local vy = a.vy or 0
  local moving = math.abs(vx) > 0.15 or math.abs(vy) > 0.15
  local has_grav = (tonumber(st.spec.gravity) or 1) ~= 0
  if has_grav then
    local grounded = is_grounded(a, a.x or 0, a.y or 0, st, now)
    if not grounded or moving then
      set_ai_state(st, "jump", now)
    else
      set_ai_state(st, "idle", now)
    end
  else
    if moving then
      set_ai_state(st, "fly", now)
    else
      set_ai_state(st, "idle", now)
    end
  end
end

-- Direct position write avoids calling a:warp() every walk frame (which calls
-- render_motion::forget and breaks >50 Hz sub-tick interpolation).
local function move_actor_to(a, nx, ny, dir)
  a.x = nx
  a.y = ny
  a.vx = 0
  a.vy = 0
  a.facing = dir
end

local function jump_vel(ai, dir, is_edge)
  local ang_deg = is_edge and tonumber(ai.edge_jump_angle_deg) or tonumber(ai.jump_angle_deg)
  local spd = is_edge and tonumber(ai.edge_jump_speed) or tonumber(ai.jump_speed)
  if spd ~= nil and spd > 0 then
    local rad = (ang_deg or 25) * DEG_TO_RAD
    return wa.math.sin(rad) * spd * dir, -wa.math.cos(rad) * spd
  end
  if is_edge and (ai.edge_jump_vx ~= nil or ai.edge_jump_vy ~= nil) then
    return (tonumber(ai.edge_jump_vx) or 2.0) * dir, tonumber(ai.edge_jump_vy) or -4.8
  end
  return (tonumber(ai.jump_vx) or 2.0) * dir, tonumber(ai.jump_vy) or -4.8
end

local function do_walker_jump(a, st, ai, sounds, dir, is_edge, now, nx, ny, speed_mult, state_name)
  local jvx, jvy = jump_vel(ai, dir, is_edge)
  if speed_mult and speed_mult ~= 1 then
    jvx = jvx * speed_mult
    jvy = jvy * speed_mult
  end
  if nx ~= nil then a.x = nx end
  if ny ~= nil then a.y = ny end
  a.vx = jvx
  a.vy = jvy
  a.facing = dir
  st.facing = dir
  st.jump_cd = 12
  set_ai_state(st, state_name or "jump", now)
  if (st.jump_snd_cd or 0) <= 0 then
    play_sound(a, sounds.jump, 7)
    st.jump_snd_cd = 25
  end
end

-- WA-aligned single-frame slide_x step (matches wormhead collision.cc & walking_shot.cc):
-- climbs or descends at most `step_height` px per frame rather than per 1 px sub-step.
local function step_walk(a, st, dir, spd, ai, sounds, now, chasing, target_dy)
  local cx, cy = a.x or 0, a.y or 0
  local step_dx = clamp(tonumber(spd) or 2.0, 0.25, 6)
  local step_h = math.max(1, math.floor(tonumber(ai.step_height) or 4))
  local water_y = (wa.world and wa.world.water and wa.world.water()) or 99999
  local on_wall = ai.on_wall or "turn"
  local j_spd = tonumber(ai.jump_speed) or 0
  local start_y = cy
  local nx = cx + dir * step_dx

  if not can_fit(a, nx, cy, st) then
    local found_y = nil
    for dy = -1, -step_h, -1 do
      if can_fit(a, nx, cy + dy, st) then
        found_y = cy + dy
        break
      end
    end
    if found_y ~= nil then
      cx, cy = nx, found_y
      move_actor_to(a, cx, cy, dir)
      -- Steep-slope hop (matches WA walking_shot |y - start_y| >= climb_pixels)
      if math.abs(cy - start_y) >= step_h
        and (on_wall == "jump" or chasing)
        and j_spd > 0
        and (st.jump_cd or 0) <= 0
        and ceiling_clear(a, cx, cy, 44, st)
        and can_fit(a, cx + dir * 10, cy - 16, st) then
        do_walker_jump(a, st, ai, sounds, dir, false, now)
        return false
      end
    else
      if on_wall == "explode" then
        actor_die(a, st)
        return false
      elseif (on_wall == "jump" or chasing) and j_spd > 0 and (st.jump_cd or 0) <= 0 and ceiling_clear(a, cx, cy, 44, st) then
        if can_fit(a, cx + dir * 20, cy - 22, st) then
          do_walker_jump(a, st, ai, sounds, dir, false, now)
        else
          -- Tall wall ahead: reverse and hop away like WA Sheep instead of ramming it
          local rev = -dir
          st.facing = rev
          a.facing = rev
          if on_wall == "jump" then
            do_walker_jump(a, st, ai, sounds, rev, false, now)
          end
        end
      elseif on_wall == "stop" and not chasing then
        st.patrol_phase = "idle"
        st.patrol_left = rand_range(ai.walk_every, 40, 110)
        a.vx = 0
        set_ai_state(st, "idle", now)
      else
        st.facing = -dir
        a.facing = st.facing
      end
      return false
    end
  else
    local grounded_y = nil
    for dy = 1, step_h do
      if not can_fit(a, nx, cy + dy, st) then
        grounded_y = cy + dy - 1
        break
      end
    end
    if grounded_y ~= nil then
      cx, cy = nx, grounded_y
      move_actor_to(a, cx, cy, dir)
    else
      -- Stepped off a ledge (Slide::FALLING)
      if not chasing and (cy + 40) >= water_y then
        st.facing = -dir
        a.facing = st.facing
        return false
      end
      local ledge_mode = ai.ledge or "drop"
      if ledge_mode == "explode" then
        actor_die(a, st)
        return false
      elseif ledge_mode == "turn" and not chasing then
        st.facing = -dir
        a.facing = st.facing
        return false
      end
      local ej_spd = tonumber(ai.edge_jump_speed) or 0
      local should_edge_jump = ej_spd > 0
        or (ledge_mode == "jump" and j_spd > 0)
        or (chasing and (target_dy or 0) <= 12 and j_spd > 0)
      if should_edge_jump and (st.jump_cd or 0) <= 0 and ceiling_clear(a, cx, cy, 44, st) then
        do_walker_jump(a, st, ai, sounds, dir, ej_spd > 0, now, nx, cy)
        return false
      end
      -- Drop off ledge cleanly; non-zero vy wakes settled WA bodies without a:warp
      a.x = nx
      a.y = cy
      a.vx = dir * step_dx
      a.vy = 0.25
      a.facing = dir
      set_ai_state(st, "jump", now)
      return false
    end
  end

  -- Water-edge emergency hop (matches WA walking_shot water_y check)
  if cy >= water_y - 4
    and (on_wall == "jump" or chasing)
    and j_spd > 0
    and (st.jump_cd or 0) <= 0
    and ceiling_clear(a, cx, cy, 44, st) then
    do_walker_jump(a, st, ai, sounds, dir, false, now)
    return false
  end

  -- Proactive obstacle lookahead (matches WA walking_shot lookahead hop)
  if (chasing or on_wall == "jump") and j_spd > 0 and (st.jump_cd or 0) <= 0 then
    if not can_fit(a, cx + dir * 24, cy, st)
      and can_fit(a, cx + dir * 24, cy - 22, st)
      and ceiling_clear(a, cx, cy, 44, st) then
      do_walker_jump(a, st, ai, sounds, dir, false, now)
      return false
    end
  end

  return true
end

local function update_visual_angle(a, st)
  local da = st.draw_art
  if not da then return end
  local vx = a.vx or 0
  local vy = a.vy or 0
  if vx > 0.12 then
    st.facing = 1
  elseif vx < -0.12 then
    st.facing = -1
  end
  local target_deg = 0
  local is_walk_mode = st.ai and (st.ai.mode == "walk" or (st.ai.mode == "walk_fly" and not st.aggro_flying))
  if da.rot == "direction" then
    if vx ~= 0 or vy ~= 0 then
      target_deg = wa.math.atan(vy, math.abs(vx) + 0.001) * RAD_TO_DEG
    end
  elseif da.rot == "roam" then
    if (st.ai ~= nil and st.ai_state == "idle") or (is_walk_mode and st.ai_state ~= "jump") or (math.abs(vx) < 0.05 and math.abs(vy) < 0.05) then
      target_deg = 0
    elseif vx ~= 0 or vy ~= 0 then
      local raw = wa.math.atan(vy, math.abs(vx) + 0.001) * RAD_TO_DEG
      local up_lim = math.abs(da.tilt_up or 25)
      local dn_lim = math.abs(da.tilt_down or 25)
      target_deg = clamp(raw, -up_lim, dn_lim)
    end
  end
  st.target_angle = target_deg
  local rate = clamp(tonumber(da.turn_rate) or 1.0, 0.1, 1.0)
  if rate >= 0.999 then
    st.angle = target_deg
  else
    st.angle = (st.angle or 0) + short_arc(st.angle or 0, target_deg) * rate
  end
end

local function set_aggro_flight(a, st, active)
  if active then
    if not st.aggro_flying then
      st.aggro_flying = true
      st.settled = false
      pcall(function() a.gravity = 0 end)
      a.vy = math.min(a.vy or 0, -2.5)
    end
  else
    if st.aggro_flying then
      st.aggro_flying = false
      pcall(function() a.gravity = st.base_gravity or 1 end)
    end
  end
end

local function step_ai(a, st, now, on_detect_fn)
  local ai = st.ai
  if not ai or not ai_active(st) then
    if st.aggro_flying then set_aggro_flight(a, st, false) end
    sync_motion_state(a, st, now)
    return
  end

  local aggro = ai.aggro or ai
  local engage = ai.engage or ai
  local sounds = st.spec.sounds or {}
  local ax, ay = a.x or 0, a.y or 0

  if (st.lookout_cd or 0) > 0 then
    st.lookout_cd = st.lookout_cd - 1
  end
  if (st.jump_cd or 0) > 0 then
    st.jump_cd = st.jump_cd - 1
  end
  if (st.jump_snd_cd or 0) > 0 then
    st.jump_snd_cd = st.jump_snd_cd - 1
  end

  local max_home = tonumber(aggro.max_home_dist) or 0
  local max_chase = tonumber(aggro.max_chase_dist) or 0
  local max_chase_ticks = tonumber(aggro.max_chase_ticks) or 0
  local giveup_cd = tonumber(aggro.giveup_cooldown) or 150
  local rehome_ticks = tonumber(ai.rehome_after_ticks or aggro.rehome_after_ticks) or 0

  -- Validate current target
  local target = worm_by_id(st.target_id)
  if target and ((target.hp or 0) <= 0 or target.visible == false) then
    target = nil
    st.target_id = nil
    st.chase_ticks = 0
    st.orbit_ticks = 0
  end

  -- Check range limits if locked onto target
  if target then
    local dhx, dhy = ax - st.home_x, ay - st.home_y
    local dtx, dty = (target.x or 0) - ax, (target.y or 0) - ay
    local dist_home = math.sqrt(dhx * dhx + dhy * dhy)
    local dist_target = math.sqrt(dtx * dtx + dty * dty)
    st.chase_ticks = (st.chase_ticks or 0) + 1
    if (max_home > 0 and dist_home > max_home)
      or (max_chase > 0 and dist_target > max_chase)
      or (max_chase_ticks > 0 and st.chase_ticks > max_chase_ticks) then
      target = nil
      st.target_id = nil
      st.chase_ticks = 0
      st.orbit_ticks = 0
      st.lookout_cd = giveup_cd
    end
  end

  -- Rehome if stuck far from home for too long without a target
  if not target and rehome_ticks > 0 and max_home > 0 then
    local dhx, dhy = ax - st.home_x, ay - st.home_y
    if dhx * dhx + dhy * dhy > (max_home * 0.85) ^ 2 then
      st.rehome_ticks = (st.rehome_ticks or 0) + 1
      if st.rehome_ticks >= rehome_ticks then
        st.home_x, st.home_y = ax, ay
        st.rehome_ticks = 0
      end
    else
      st.rehome_ticks = 0
    end
  end

  -- Target sensor scan
  local detect_r = tonumber(aggro.detect_radius) or 0
  local sense_every = math.max(1, math.floor(tonumber(aggro.sense_every) or 5))
  if not target and (st.lookout_cd or 0) <= 0 and detect_r > 0 and ((now + (a.id or 0)) % sense_every == 0) then
    local worms = wa.worms and wa.worms.all and wa.worms.all() or {}
    local r2 = detect_r * detect_r
    local best = nil
    local best_d2 = r2 + 1
    local aggro_on = aggro.aggro_on or "always"
    local allow_friend = aggro.friendly_fire == true
    local use_los = aggro.los == true
    for i = 1, #worms do
      local w = worms[i]
      if w and (w.hp or 0) > 0 and w.visible ~= false then
        local enemy = allow_friend or (st.alliance == nil or st.alliance < 0 or w.alliance ~= st.alliance)
        if enemy then
          local dx, dy = (w.x or 0) - ax, (w.y or 0) - ay
          local d2 = dx * dx + dy * dy
          if d2 <= r2 and d2 < best_d2 then
            local ok = false
            if aggro_on == "always" then
              ok = true
            elseif aggro_on == "moved" then
              ok = worm_moved(w, st)
            elseif aggro_on == "turn_owner" then
              ok = w.turn == true
            end
            if ok and (not use_los or has_los(ax, ay, w.x or 0, w.y or 0)) then
              best = w
              best_d2 = d2
            end
          end
        end
      end
    end
    if best then
      st.target_id = best.id
      st.chase_ticks = 0
      st.orbit_ticks = 0
      st.alert_left = math.max(0, math.floor(tonumber(aggro.alert_ticks) or 0))
      target = best
      if on_detect_fn then
        on_detect_fn(a, st, now)
      else
        play_sound(a, sounds.detect, 9)
      end
    end
  end

  -- Alert telegraph pause before moving
  if target and (st.alert_left or 0) > 0 then
    st.alert_left = st.alert_left - 1
    set_ai_state(st, "alert", now)
    if ai.mode == "fly" then
      local damp = clamp(tonumber(ai.damping) or 0.94, 0.5, 1.0)
      a.vx = (a.vx or 0) * damp
      a.vy = (a.vy or 0) * damp
    else
      a.vx = (a.vx or 0) * 0.5
    end
    return
  end

  -- Engagement & pursuit
  if target then
    local tx, ty = target.x or 0, target.y or 0
    local dx, dy = tx - ax, ty - ay
    local dist = math.sqrt(dx * dx + dy * dy)
    local emode = engage.mode or "none"

    if emode == "explode" or (emode == "dive" and engage.then_explode ~= false) then
      local trig = tonumber(engage.trigger_radius) or 26
      if dist <= trig then
        actor_die(a, st)
        return
      end
    end

    local chase_every = math.max(1, math.floor(tonumber(sounds.chase_every) or 15))
    if sounds.chase and (st.chase_ticks % chase_every == 1) then
      play_sound(a, sounds.chase, 7)
    end

    if emode == "orbit" and dist <= (tonumber(engage.orbit_radius) or 36) * 1.75 then
      set_ai_state(st, "orbit", now)
      st.orbit_ticks = (st.orbit_ticks or 0) + 1
      local orb_r = tonumber(engage.orbit_radius) or 36
      local orb_spd = tonumber(engage.orbit_speed) or 3.2
      local orb_max = tonumber(engage.orbit_ticks) or 0
      if orb_max > 0 and st.orbit_ticks >= orb_max then
        if engage.then_explode ~= false then
          actor_die(a, st)
          return
        end
        st.target_id = nil
        st.orbit_ticks = 0
        st.lookout_cd = giveup_cd
        return
      end
      local inv = dist > 0.001 and (1 / dist) or 0
      local nx, ny = dx * inv, dy * inv
      local txv, tyv = -ny, nx
      local radial = clamp((dist - orb_r) * 0.08, -1.5, 1.5)
      if ai.mode == "fly" or ai.mode == "walk_fly" then
        if ai.mode == "walk_fly" then set_aggro_flight(a, st, true) end
        local up_w = tonumber(ai.up_weight) or 0.72
        local dn_w = tonumber(ai.down_weight) or 1.15
        local want_vx = txv * orb_spd + nx * radial * orb_spd
        local want_vy = tyv * orb_spd + ny * radial * orb_spd
        local y_w = want_vy < (a.vy or 0) and up_w or dn_w
        a.vx = (a.vx or 0) * 0.8 + want_vx * 0.2
        a.vy = (a.vy or 0) * 0.8 + want_vy * 0.2 * y_w
      else
        a.vx = (dx >= 0 and 1 or -1) * (tonumber(ai.walk_speed) or 1.8)
        st.facing = dx >= 0 and 1 or -1
      end
      return
    end

    if ai.mode == "walk" then
      local j_spd = tonumber(ai.jump_speed) or 0
      if not is_grounded(a, ax, ay, st, now) then
        if st.prev_x ~= nil and math.abs(ax - st.prev_x) < 0.35 and math.abs(ay - st.prev_y) < 0.35 and math.abs(a.vy or 0) < 0.35 then
          st.air_stall_ticks = (st.air_stall_ticks or 0) + 1
          if st.air_stall_ticks >= 6 and j_spd > 0 and (st.jump_cd or 0) <= 0 and ceiling_clear(a, ax, ay, 44, st) then
            do_walker_jump(a, st, ai, sounds, dx >= 0 and 1 or -1, false, now)
            st.air_stall_ticks = 0
          end
        else
          st.air_stall_ticks = 0
          set_ai_state(st, emode == "dive" and "dive" or "jump", now)
        end
        st.prev_x, st.prev_y = ax, ay
      else
        st.air_stall_ticks = 0
        st.prev_x, st.prev_y = ax, ay
        local dir = dx >= 0 and 1 or -1
        st.facing = dir
        if emode == "standoff" then
          local smax = tonumber(engage.standoff_max) or 160
          if dist <= smax then
            a.vx = 0
            a.facing = dir
            set_ai_state(st, st.firing_busy and st.draw_art and st.draw_art.states and st.draw_art.states.fire and "fire" or "idle", now)
            return
          end
        end
        local cs = tonumber(ai.chase_speed)
        local spd = (cs and cs > 0 and cs) or ((tonumber(ai.walk_speed) or 1.2) * (emode == "dive" and 1.55 or 1.35))
        if emode == "dive" and dist <= 160 and j_spd > 0 and (st.jump_cd or 0) <= 0 and ceiling_clear(a, ax, ay, 44, st) then
          do_walker_jump(a, st, ai, sounds, dir, false, now, nil, nil, 1.2, "dive")
        elseif dy < -26 and math.abs(dx) <= 140 and j_spd > 0 and (st.jump_cd or 0) <= 0 and ceiling_clear(a, ax, ay, 44, st) then
          do_walker_jump(a, st, ai, sounds, dir, false, now)
        else
          local stepped = step_walk(a, st, dir, spd, ai, sounds, now, true, dy)
          if stepped then
            set_ai_state(st, emode == "dive" and "dive" or "chase", now)
            local walk_snd_every = math.max(1, math.floor(tonumber(sounds.walk_every) or 14))
            if sounds.walk and (now % walk_snd_every == 0) then
              play_sound(a, sounds.walk, 6)
            end
          end
        end
      end
    elseif ai.mode == "fly" or ai.mode == "walk_fly" then
      if ai.mode == "walk_fly" then set_aggro_flight(a, st, true) end
      local is_dive = emode == "dive"
      local mult = is_dive and 1.85 or 1.35
      local cs = tonumber(ai.chase_speed)
      local spx = (cs and cs > 0 and cs) or (tonumber(ai.speed_x) or 2.8) * mult
      local spy = (cs and cs > 0 and cs) or (tonumber(ai.speed_y) or 2.2) * mult
      if emode == "standoff" then
        local smin = tonumber(engage.standoff_min) or 90
        local smax = tonumber(engage.standoff_max) or 160
        if dist >= smin and dist <= smax then
          a.vx = (a.vx or 0) * 0.88
          a.vy = (a.vy or 0) * 0.88
          set_ai_state(st, "chase", now)
          return
        elseif dist < smin then
          dx, dy = -dx, -dy
        end
      end
      set_ai_state(st, is_dive and "dive" or "chase", now)
      local inv = dist > 0.001 and (1 / dist) or 0
      local want_vx = dx * inv * spx
      local want_vy = dy * inv * spy
      local up_w = tonumber(ai.up_weight) or 0.72
      local dn_w = tonumber(ai.down_weight) or 1.15
      local damp = clamp(tonumber(ai.damping) or 0.94, 0.5, 1.0)
      local cg = tonumber(ai.chase_gain)
      local gain = (cg and cg > 0 and cg) or (is_dive and 2.2 or 1.6)
      local accel_y = (is_dive and want_vy > 0) and math.max(1.25, dn_w) or (want_vy < 0 and up_w or dn_w)
      a.vx = (a.vx or 0) * damp + want_vx * (1 - damp) * gain
      a.vy = (a.vy or 0) * damp + want_vy * (1 - damp) * gain * accel_y
      if dx ~= 0 then st.facing = dx >= 0 and 1 or -1 end
      local wy = wa.world and wa.world.water and wa.world.water()
      local clear = tonumber(ai.water_clearance) or 28
      if wy and ay > wy - clear and (a.vy or 0) > -0.5 then
        a.vy = math.min(a.vy or 0, -math.abs(spy) * 0.65)
      end
    end
    return
  end

  -- Patrol mode (no target)
  if ai.mode == "walk" or ai.mode == "walk_fly" then
    if ai.mode == "walk_fly" then set_aggro_flight(a, st, false) end
    st.patrol_left = (st.patrol_left or 0) - 1
    if not is_grounded(a, ax, ay, st, now) then
      local j_spd = tonumber(ai.jump_speed) or 0
      if st.prev_x ~= nil and math.abs(ax - st.prev_x) < 0.35 and math.abs(ay - st.prev_y) < 0.35 and math.abs(a.vy or 0) < 0.35 then
        st.air_stall_ticks = (st.air_stall_ticks or 0) + 1
        if st.air_stall_ticks >= 6 and (ai.on_wall or "turn") == "jump" and j_spd > 0 and (st.jump_cd or 0) <= 0 and ceiling_clear(a, ax, ay, 44, st) then
          do_walker_jump(a, st, ai, sounds, st.facing or 1, false, now)
          st.air_stall_ticks = 0
        end
      else
        st.air_stall_ticks = 0
        set_ai_state(st, "jump", now)
      end
      st.prev_x, st.prev_y = ax, ay
      return
    end
    st.air_stall_ticks = 0
    st.prev_x, st.prev_y = ax, ay
    if st.patrol_phase == "walk" then
      if st.patrol_left <= 0 then
        st.patrol_phase = "idle"
        st.patrol_left = rand_range(ai.walk_every, 40, 110)
        a.vx = 0
        set_ai_state(st, "idle", now)
      else
        local spd = tonumber(ai.walk_speed) or 1.2
        local stepped = step_walk(a, st, st.facing, spd, ai, sounds, now, false, 0)
        if stepped then
          set_ai_state(st, "walk", now)
          local walk_snd_every = math.max(1, math.floor(tonumber(sounds.walk_every) or 16))
          if sounds.walk and (st.patrol_left % walk_snd_every == 0) then
            play_sound(a, sounds.walk, 6)
          end
        end
      end
    else
      if st.patrol_left <= 0 then
        st.patrol_phase = "walk"
        st.patrol_left = rand_range(ai.walk_duration, 30, 90)
        st.facing = pick_dir(ai.direction or "weighted", ai.right_bias)
        a.facing = st.facing
        st.last_x = ax
        st.stuck_checks = 0
        set_ai_state(st, "walk", now)
      else
        a.vx = (a.vx or 0) * 0.5
        set_ai_state(st, "idle", now)
      end
    end
  elseif ai.mode == "fly" then
    local damp = clamp(tonumber(ai.damping) or 0.94, 0.5, 1.0)
    local up_w = tonumber(ai.up_weight) or 0.72
    local dn_w = tonumber(ai.down_weight) or 1.15
    local spx = tonumber(ai.speed_x) or 2.6
    local spy = tonumber(ai.speed_y) or 2.0
    local water_y = (wa.world and wa.world.water and wa.world.water()) or 99999
    local water_clear = tonumber(ai.water_clearance) or 28

    st.patrol_left = (st.patrol_left or 0) - 1
    if st.patrol_phase == "fly" then
      if st.patrol_left <= 0 then
        st.patrol_phase = "idle"
        st.patrol_left = rand_range(ai.move_every, 20, 60)
        set_ai_state(st, "idle", now)
      else
        set_ai_state(st, "fly", now)
        local dx_dir = st.fly_dir_x or 1
        local dy_dir = st.fly_dir_y or 0
        -- Pull gently back toward home_x/home_y if outside max_home
        if max_home > 0 then
          local dhx, dhy = st.home_x - ax, st.home_y - ay
          if dhx * dhx + dhy * dhy > (max_home * 0.85) ^ 2 then
            dx_dir = dhx >= 0 and 1 or -1
            dy_dir = dhy >= 0 and 1 or -1
          end
        end
        local want_vx = dx_dir * spx
        local want_vy = dy_dir * spy
        if ay > water_y - water_clear then
          want_vy = -math.abs(spy)
        end
        local y_w = want_vy < 0 and up_w or dn_w
        a.vx = (a.vx or 0) * damp + want_vx * (1 - damp) * 1.4
        a.vy = (a.vy or 0) * damp + want_vy * (1 - damp) * 1.4 * y_w
        if dx_dir ~= 0 then st.facing = dx_dir end
      end
    else
      if st.patrol_left <= 0 then
        st.patrol_phase = "fly"
        st.patrol_left = rand_range(ai.move_duration, 30, 70)
        st.fly_dir_x = pick_dir(ai.dir_x or ai.direction or "weighted", ai.right_bias)
        st.fly_dir_y = pick_dir_y(ai.dir_y or "weighted", ai.up_bias)
        st.facing = st.fly_dir_x
        set_ai_state(st, "fly", now)
      else
        set_ai_state(st, "idle", now)
        a.vx = (a.vx or 0) * damp
        local bob = tonumber(ai.hover_bob) or 0.3
        local bob_vy = bob > 0 and (wa.math.sin(now * 0.14) * bob) or 0
        if ay > water_y - water_clear then
          bob_vy = -1.0
        end
        a.vy = (a.vy or 0) * damp + bob_vy * 0.25
      end
    end
  end
end

local function unit_dir_from_ev(ev)
  local w = ev and ev.worm
  if ev and ev.vx ~= nil and ev.vy ~= nil then
    local len = math.sqrt(ev.vx * ev.vx + ev.vy * ev.vy)
    if len > 0.0001 then return ev.vx / len, ev.vy / len end
  end
  local aim = (w and w.aim) or 0.5
  local ang = (1 - aim) * PI
  if w and (w.facing or 1) < 0 then ang = TWO_PI - ang end
  return wa.math.sin(ang), -wa.math.cos(ang)
end

-- Deterministic PX CheckSpawnPoint port: expands concentric rings around
-- (spawn_x, spawn_y), testing the actor's exact hitbox (`a:fits`) and terrain
-- line of sight from (origin_x, origin_y) so actors never spawn inside land or
-- teleport across a thin wall.
function M.check_spawn_point(a, spawn_x, spawn_y, origin_x, origin_y, step_radius, radius_limit)
  local sx = tonumber(spawn_x) or 0
  local sy = tonumber(spawn_y) or 0
  local ox = origin_x ~= nil and tonumber(origin_x) or sx
  local oy = origin_y ~= nil and tonumber(origin_y) or sy
  local check_los = origin_x ~= nil and origin_y ~= nil
  local step_r = math.max(1, tonumber(step_radius) or 4)
  local limit = math.max(0, tonumber(radius_limit) or 36)

  local function pos_fits(tx, ty)
    if a and a.fits then
      return a:fits(tx, ty) == true
    end
    if wa and wa.land and wa.land.solid then
      return wa.land.solid(tx, ty) ~= true
    end
    return true
  end

  local function los_clear(tx, ty)
    if not check_los then return true end
    if tx == ox and ty == oy then return true end
    if wa and wa.land and wa.land.trace then
      return wa.land.trace(ox, oy, tx, ty) == nil
    end
    if wa and wa.world and wa.world.trace then
      return wa.world.trace({ x0 = ox, y0 = oy, x1 = tx, y1 = ty, radius = 0, with = { "terrain" } }) == nil
    end
    return true
  end

  local search_r = 0
  while search_r <= limit do
    local deg_step = search_r == 0 and 360 or math.max(15, math.floor(360 / math.max(1, search_r / 2)))
    local deg = 0
    while deg < 360 do
      local rad = deg * DEG_TO_RAD
      local tx = math.floor(sx + search_r * wa.math.cos(rad) + 0.5)
      local ty = math.floor(sy + search_r * wa.math.sin(rad) + 0.5)
      if pos_fits(tx, ty) and los_clear(tx, ty) then
        return true, tx, ty
      end
      deg = deg + deg_step
    end
    search_r = search_r + step_r
  end

  return false, sx, sy
end

local function normalize_grab(g)
  if g == nil or g == "object" then return true end
  if g == "none" then return false end
  return g
end

local function body_has_hits(body)
  if type(body) ~= "table" then return false end
  if body.shape == nil or body.shape == "none" or body.shape == false then return false end
  if type(body.hits) == "table" then
    for _, v in next, body.hits do
      if v == true then return true end
    end
    return false
  end
  return body.physics == "mine"
end

function M.spawn(spec, ev)
  if type(spec) ~= "table" then return nil end
  local cfg = spec.preset and M.extend(spec.preset, spec) or clone_val(spec)
  ev = ev or {}
  -- Map placement is an exact-coordinate mode: no firing worm aim, offsets,
  -- standoff, speed, planter collision-ignore, spawn nudge or ammo refund.
  local map_mode = ev.map == true
  local w = ev.worm or ((not map_mode) and cfg.owner ~= "none" and cfg.owner) or nil
  local now = (wa.world and wa.world.frame and wa.world.frame()) or 0
  local mod_id = (wa and wa._mod) or ""

  local dx, dy = 0, 0
  if not map_mode then dx, dy = unit_dir_from_ev(ev) end
  local off = (not map_mode and type(cfg.offset) == "table" and cfg.offset) or {}
  local standoff = map_mode and 0 or (tonumber(cfg.standoff) or 0)
  local sx = ev.x or ((not map_mode) and w and w.x) or cfg.x or 0
  local sy = ev.y or ((not map_mode) and w and w.y) or cfg.y or 0
  sx = sx + (tonumber(off.x) or 0) + standoff * dx
  sy = sy + (tonumber(off.y) or 0) + standoff * dy

  local spd = map_mode and 0 or (tonumber(cfg.speed) or 0)
  if not map_mode and cfg.scale_by_power and ev.power ~= nil then
    spd = spd * (tonumber(ev.power) or 1)
  end
  local vx, vy
  if map_mode then
    vx, vy = 0, 0
  else
    vx = ev.vx ~= nil and cfg.speed == nil and ev.vx or (spd * dx)
    vy = ev.vy ~= nil and cfg.speed == nil and ev.vy or (spd * dy)
  end

  local draw_art = nil
  local head_state = nil
  if art_uses_lua_draw(cfg) then
    local art_cfg = type(cfg.art) == "table" and cfg.art or {}
    local base_fb = {
      sprite = cfg.sprite,
      frames = math.max(1, math.floor(tonumber(cfg.frames) or 1)),
      fps = math.max(1, tonumber(cfg.fps) or 12),
      scale = 1,
      feet_y = tonumber(cfg.feet_y),
      cell_h = tonumber(cfg.cell_h),
      loop = cfg.loop ~= false,
    }
    if type(base_fb.sprite) == "string" and base_fb.sprite ~= "" then
      base_fb.brush = get_brush(base_fb.sprite, mod_id)
    end
    local mapped_states = {}
    if type(art_cfg.states) == "table" then
      for k, sspec in next, art_cfg.states do
        local norm = normalize_art_state(sspec, base_fb)
        if norm and type(norm.sprite) == "string" and norm.sprite ~= "" then
          norm.brush = get_brush(norm.sprite, mod_id)
        end
        mapped_states[k] = norm
      end
    end
    draw_art = {
      rot = art_cfg.rot or "upright",
      turn_rate = tonumber(art_cfg.turn_rate) or 1.0,
      tilt_up = tonumber(art_cfg.tilt_up) or 25,
      tilt_down = tonumber(art_cfg.tilt_down) or 25,
      origin = cfg.origin or "center",
      faces_left = art_cfg.faces_left,
      offset_x = tonumber(art_cfg.offset_x),
      offset_y = tonumber(art_cfg.offset_y),
      rotation_deg = tonumber(art_cfg.rotation_deg) or 0,
      states = mapped_states,
      fallback = base_fb,
    }
    if type(cfg.head) == "table" and cfg.head.enabled ~= false then
      head_state = clone_val(cfg.head)
      if type(head_state.sprite) == "string" and head_state.sprite ~= "" then
        head_state.brush = get_brush(head_state.sprite, mod_id)
      end
      if type(head_state.fire_sprite) == "string" and head_state.fire_sprite ~= "" then
        head_state.fire_brush = get_brush(head_state.fire_sprite, mod_id)
      end
    end
    ensure_draw_hook()
  end

  local owner = map_mode and (ev.owner ~= nil and ev.owner or (w or "none")) or (w or "none")
  local alliance = (w and w.alliance ~= nil) and w.alliance or -1
  if map_mode and ev.alliance ~= nil then
    alliance = tonumber(ev.alliance) or -1
  end
  local hp_value = map_mode and ev.hp ~= nil and tonumber(ev.hp) or tonumber(cfg.hp)
  if hp_value == nil then hp_value = 0 end
  local hp = math.max(0, math.floor(hp_value))
  local facing_value
  if map_mode then
    facing_value = tonumber(ev.facing) or 1
  else
    facing_value = (w and w.facing) or (dx < 0 and -1 or 1)
  end
  local st = {
    spec = cfg,
    mod_id = mod_id,
    owner = owner,
    alliance = alliance,
    team = map_mode and ev.team or nil,
    hp = hp,
    max_hp = hp,
    done = false,
    spawn_frame = now,
    home_x = sx,
    home_y = sy,
    prev_draw_x = sx,
    prev_draw_y = sy,
    last_frame_x = sx,
    last_frame_y = sy,
    prev_draw_angle = 0,
    facing = facing_value,
    angle = 0,
    target_angle = 0,
    ai = type(cfg.ai) == "table" and cfg.ai or nil,
    ai_state = (math.abs(vx) > 0.15 or math.abs(vy) > 0.15) and (((tonumber(cfg.gravity) or 1) ~= 0) and "jump" or "fly") or "idle",
    aggro_flying = false,
    base_gravity = cfg.gravity ~= nil and cfg.gravity or 1,
    patrol_phase = "idle",
    patrol_left = rand_range(cfg.ai and (cfg.ai.walk_every or cfg.ai.move_every), 15, 45),
    anim_start = now,
    seen_worms = {},
    draw_art = draw_art,
    head = head_state,
    head_tint = nil,
    head_angle_deg = facing_value < 0 and normalize_deg(180 - ((head_state and tonumber(head_state.rest_angle_deg)) or 0)) or ((head_state and tonumber(head_state.rest_angle_deg)) or 0),
    prev_head_angle_deg = nil,
    aim_target_deg = nil,
    tint = nil,
    bounces = 0,
    fuse_deadline = (tonumber(cfg.fuse_ms) or 0) > 0 and (now + math.ceil(tonumber(cfg.fuse_ms) / 20)) or nil,
    life_deadline = (tonumber(cfg.lifetime_ticks) or 0) > 0 and (now + math.floor(tonumber(cfg.lifetime_ticks))) or nil,
  }
  st.prev_head_angle_deg = st.head_angle_deg
  if cfg.team_tint and st.alliance >= 0 and M.TEAM_TINTS[st.alliance] then
    st.tint = M.TEAM_TINTS[st.alliance]
  end
  if head_state and head_state.team_tint == true and st.alliance >= 0 and M.TEAM_TINTS[st.alliance] then
    st.head_tint = M.TEAM_TINTS[st.alliance]
  end

  local spawn_sprite = false
  if not draw_art and cfg.sprite ~= nil then
    spawn_sprite = cfg.sprite
  end

  local spawn_spec = {
    x = sx,
    y = sy,
    vx = vx,
    vy = vy,
    sprite = spawn_sprite,
    frames = cfg.frames,
    fps = cfg.fps,
    loop = cfg.loop ~= false,
    origin = cfg.origin or "center",
    gravity = cfg.gravity ~= nil and cfg.gravity or 1,
    persist = cfg.persist == true,
    drown = cfg.drown ~= false,
    grab = normalize_grab(cfg.grab),
    owner = owner,
    body = cfg.body,
    on = {},
  }

  local sounds = cfg.sounds or {}
  local function trigger_enemy_detect_sounds(a, st_cur, cur)
    if st_cur.aggro_sound_frame == cur or st_cur.aggro_sound_at ~= nil then return end
    st_cur.aggro_sound_frame = cur
    local has_enemy_detect = sounds.enemy_detect ~= nil and sounds.enemy_detect ~= 0 and sounds.enemy_detect ~= "" and sounds.enemy_detect ~= false
    local has_detect = sounds.detect ~= nil and sounds.detect ~= 0 and sounds.detect ~= "" and sounds.detect ~= false
    if not st_cur.enemy_detect_played and has_enemy_detect then
      st_cur.enemy_detect_played = true
      play_sound(a, sounds.enemy_detect, 9)
      if has_detect then
        st_cur.aggro_sound_at = cur + 25
      end
    elseif has_detect then
      play_sound(a, sounds.detect, 9)
    end
  end
  local ignore_ticks = cfg.planter_ignore == false
    and 0
    or math.max(0, math.floor(tonumber(cfg.planter_ignore_ticks) or (cfg.planter_ignore and 20 or 0)))
  local ignore_until = ignore_ticks > 0 and (now + ignore_ticks) or 0

  spawn_spec.on.hit = function(a, hit)
    if st.done then return end
    local cur = (wa.world and wa.world.frame and wa.world.frame()) or now
    play_sound(a, sounds.hurt, 8)
    -- WormBench restores pre-hit vx/vy when on.hit is hooked, passing impulse on
    -- hit.vx / hit.vy for Lua to apply. Apply knockback unless disabled.
    if cfg.take_knockback ~= false and hit then
      local hvx = tonumber(hit.vx) or 0
      local hvy = tonumber(hit.vy) or 0
      if hvx ~= 0 or hvy ~= 0 then
        a.vx = (a.vx or 0) + hvx
        a.vy = (a.vy or 0) + hvy
        st.knockback_until = cur + 4
      end
    end
    if st.ai then
      local agg = st.ai.aggro or st.ai
      if agg.aggro_on == "damaged" then
        local attacker_id = find_damage_attacker(a.x or 0, a.y or 0, hit, st, agg)
        if attacker_id ~= nil then
          st.target_id = attacker_id
          st.chase_ticks = 0
          st.orbit_ticks = 0
        end
      end
    end
    if st.max_hp > 0 and hit and (tonumber(hit.damage) or 0) > 0 then
      st.hp = st.hp - math.floor(tonumber(hit.damage) or 0)
      if st.hp <= 0 then
        actor_die(a, st)
      else
        st.hurt_start = cur
        st.hurt_until = cur + 15
      end
    elseif cfg.explode_on_hit then
      actor_die(a, st)
    elseif hit and (tonumber(hit.damage) or 0) > 0 then
      st.hurt_start = cur
      st.hurt_until = cur + 15
    end
    if not st.done and cfg.stop_on_damage == true and hit and (tonumber(hit.damage) or 0) > 0 then
      st.turn_disabled = true
      st.target_id = nil
      st.chase_ticks = 0
      st.orbit_ticks = 0
      st.alert_left = 0
      st.aggro_sound_at = nil
      st.fire_phase = "idle"
      st.firing_busy = false
      st.fire_detect_until = nil
      st.fire_target_id = nil
      st.fire_had_target = false
      if st.aggro_flying then set_aggro_flight(a, st, false) end
    end
    if type(cfg.on_hit) == "function" and not st.done then
      cfg.on_hit(a, hit, st)
    end
  end

  spawn_spec.on.touched = function(a, tev)
    if st.done then return end
    local other = (type(tev) == "table" and tev.other) or tev
    if try_collect_crate(st, other) then return end
    if type(cfg.on_touched) == "function" then
      cfg.on_touched(a, tev, st)
    end
  end

  -- Only register on.contact when the body actually collides with something
  -- (WormBench rejects on.contact/on.bump if body.hits resolves to 0).
  if body_has_hits(cfg.body) then
    spawn_spec.on.contact = function(a, cev)
      if st.done then return end
      if cev and try_collect_crate(st, cev.other) then return end
      local cur = (wa.world and wa.world.frame and wa.world.frame()) or now
      if cev and (cev.ny or 0) < -0.25 then
        st.contact_support_frame = cur
      end
      if st.ai and (st.ai.mode == "walk" or (st.ai.mode == "walk_fly" and not st.aggro_flying)) and math.abs((cev and cev.nx) or 0) > 0.5
        and not (st.knockback_until and cur < st.knockback_until) then
        local on_wall = st.ai.on_wall or "turn"
        local j_spd = tonumber(st.ai.jump_speed) or 0
        local ax, ay = a.x or 0, a.y or 0
        if on_wall == "explode" then
          actor_die(a, st)
          return
        elseif on_wall == "jump" and j_spd > 0 and (st.jump_cd or 0) <= 0 and ceiling_clear(a, ax, ay, 44, st) then
          if can_fit(a, ax + st.facing * 20, ay - 22, st) then
            do_walker_jump(a, st, st.ai, sounds, st.facing, false, cur)
          else
            local rev = -st.facing
            do_walker_jump(a, st, st.ai, sounds, rev, false, cur)
          end
        elseif on_wall == "stop" then
          st.patrol_phase = "idle"
          st.patrol_left = rand_range(st.ai.walk_every, 40, 110)
          a.vx = 0
        else
          st.facing = -st.facing
          a.facing = st.facing
          a.vx = (tonumber(st.ai.walk_speed) or 1.6) * st.facing
        end
      elseif st.ai and (st.ai.mode == "fly" or (st.ai.mode == "walk_fly" and st.aggro_flying)) and cev then
        if math.abs(cev.nx or 0) > 0.3 then
          st.fly_dir_x = -(st.fly_dir_x or st.facing)
          a.vx = -(cev.vx or 0) * 0.5
        end
        if math.abs(cev.ny or 0) > 0.3 then
          st.fly_dir_y = cev.ny < 0 and -1 or 1
          a.vy = -(cev.vy or 0) * 0.5
        end
      end

      local bspec = cfg.bounce
      local did_default = false
      local function do_default_bounce()
        if did_default or not bspec then return end
        did_default = true
        if cev and cev.first then st.bounces = (st.bounces or 0) + 1 end
        local max_b = tonumber(bspec.max) or 0
        if max_b > 0 and (st.bounces or 0) >= max_b and type(cfg.explode) == "table" then
          actor_die(a, st)
          return
        end
        local r = tonumber(bspec.restitution) or 0.65
        local f = tonumber(bspec.friction) or 0.93
        if cev and (cev.nx or 0) ~= 0 then
          a.vx = -(cev.vx or 0) * r
          a.vy = (cev.vy or 0) * f
        elseif cev and (cev.ny or 0) ~= 0 then
          a.vy = -(cev.vy or 0) * r
          a.vx = (cev.vx or 0) * f
        end
      end

      if type(cfg.on_contact) == "function" then
        cfg.on_contact(a, cev, do_default_bounce, st)
        if bspec and not did_default and not st.done then
          do_default_bounce()
        end
      elseif bspec then
        do_default_bounce()
      end
    end
  end

  spawn_spec.on.frame = function(a)
    if st.done then return end
    local cur = (wa.world and wa.world.frame and wa.world.frame()) or now
    local prev_x = st.last_frame_x
    local prev_y = st.last_frame_y
    local prev_ang = st.angle or 0

    if st.ignore_until and cur >= st.ignore_until and a.collision_ignore then
      if type(a.collision_ignore) == "function" and st.owner and st.owner ~= "none" then
        pcall(a.collision_ignore, a, st.owner, false)
      else
        a.collision_ignore = false
      end
      st.ignore_until = nil
    end
    if st.fuse_deadline and cur >= st.fuse_deadline then
      actor_die(a, st)
      return
    end
    if st.life_deadline and cur >= st.life_deadline then
      actor_die(a, st)
      return
    end
    if cfg.drown ~= false and wa.world and wa.world.water then
      if (a.y or 0) >= wa.world.water() then
        unregister_actor(a.id)
        if a.remove then a:remove() end
        return
      end
    end
    if not st.done and not st.turn_disabled and st.aggro_sound_at ~= nil and cur >= st.aggro_sound_at then
      st.aggro_sound_at = nil
      play_sound(a, sounds.detect, 9)
    end
    local firing_pause = false
    if st.turn_disabled == true then
      st.firing_busy = false
      st.aim_target_deg = nil
      sync_motion_state(a, st, cur)
    else
      if type(cfg.firing) == "table" and cfg.firing.enabled ~= false then
        local fm = get_firing_mod()
        if fm and fm.step then
          firing_pause = fm.step(a, st, cur, is_grounded, play_sound, set_ai_state, actor_die, trigger_enemy_detect_sounds) == true
        end
      end
      if st.done then return end
      if firing_pause then
        local is_fly = st.ai and (st.ai.mode == "fly" or (st.ai.mode == "walk_fly" and st.aggro_flying))
        if is_fly then
          a.vx = (a.vx or 0) * 0.82
          a.vy = (a.vy or 0) * 0.82
        elseif is_grounded(a, a.x or 0, a.y or 0, st, cur) then
          a.vx = 0
        end
      elseif st.ai then
        step_ai(a, st, cur, trigger_enemy_detect_sounds)
      else
        sync_motion_state(a, st, cur)
        if cfg.sleep_idle and not st.ignore_until and a.sleep then
          if math.abs(a.vx or 0) < 0.05 and math.abs(a.vy or 0) < 0.05 then
            a:sleep(25, { near = 360 })
          end
        end
      end
    end
    if st.head and not st.done then
      st.prev_head_angle_deg = st.head_angle_deg
      local hmode = st.head.aim_mode or "firing"
      local facing = (st.facing or 1) < 0 and -1 or 1
      local rest_deg = tonumber(st.head.rest_angle_deg) or 0
      local desired = facing < 0 and normalize_deg(180 - rest_deg) or rest_deg
      if hmode == "firing" and st.aim_target_deg ~= nil then
        desired = st.aim_target_deg
      elseif hmode == "target" then
        local tid = st.fire_target_id or st.target_id
        local t = worm_by_id(tid)
        if t then
          local tx = t.x or 0
          local ax = a.x or 0
          if math.abs(tx - ax) > 1 then
            facing = tx >= ax and 1 or -1
            st.facing = facing
            a.facing = facing
          end
          desired = wa.math.atan((t.y or 0) - (a.y or 0), tx - ax) * RAD_TO_DEG
        end
      end
      desired = clamp_head_deg(desired, st.head, facing)
      local rate = clamp(tonumber(st.head.turn_rate) or 0.35, 0.05, 1.0)
      if rate >= 0.999 then
        st.head_angle_deg = desired
      else
        st.head_angle_deg = normalize_deg((st.head_angle_deg or desired) + short_arc(st.head_angle_deg or desired, desired) * rate)
      end
    end
    if st.draw_art and not st.done then
      update_visual_angle(a, st)
    end
    if type(cfg.on_frame) == "function" and not st.done then
      cfg.on_frame(a, st, cur)
    end
    if not st.done then
      local fx, fy = a.x or 0, a.y or 0
      st.prev_draw_x = prev_x ~= nil and prev_x or fx
      st.prev_draw_y = prev_y ~= nil and prev_y or fy
      st.last_frame_x = fx
      st.last_frame_y = fy
      st.prev_draw_angle = prev_ang
    end
  end

  if type(cfg.on) == "table" then
    for k, fn in next, cfg.on do
      if spawn_spec.on[k] == nil then
        if (k ~= "contact" and k ~= "bump") or body_has_hits(cfg.body) then
          spawn_spec.on[k] = fn
        end
      end
    end
  end

  local a = wa.actors.spawn(spawn_spec)
  if not a then return nil end

  local land_hits_on = type(cfg.body) == "table" and (type(cfg.body.hits) ~= "table" or cfg.body.hits.land ~= false)
  if not map_mode and cfg.check_spawn ~= false and land_hits_on then
    local origin_x = w and w ~= "none" and w.x or nil
    local origin_y = w and w ~= "none" and w.y or nil
    local ok_spot, rx, ry = M.check_spawn_point(
      a,
      sx,
      sy,
      origin_x,
      origin_y,
      cfg.spawn_check_step or 4,
      cfg.spawn_check_limit or 36
    )
    if not ok_spot then
      play_sound(w and w ~= "none" and w or a, cfg.reject_sound or 120, 9)
      local wid = cfg.weapon or (wa and wa._mod)
      if w and w ~= "none" and wid and w.ammo then
        pcall(w.ammo, w, wid, 1)
      end
      if a.remove then pcall(a.remove, a) end
      return nil
    elseif rx ~= sx or ry ~= sy then
      if a.warp then
        a:warp({ x = rx, y = ry, vx = vx, vy = vy, facing = st.facing })
      else
        a.x, a.y, a.vx, a.vy, a.facing = rx, ry, vx, vy, st.facing
      end
      st.home_x = rx
      st.home_y = ry
      st.prev_draw_x = rx
      st.prev_draw_y = ry
      st.last_frame_x = rx
      st.last_frame_y = ry
    end
  end

  if not map_mode and ignore_until > 0 and w and w ~= "none" then
    if type(a.collision_ignore) == "function" then
      pcall(a.collision_ignore, a, w, true)
    else
      a.collision_ignore = w
    end
    st.ignore_until = ignore_until
  end
  if a.facing ~= nil then
    a.facing = st.facing
  end
  if a.gfx then
    local gfx_opts = nil
    if st.tint then
      gfx_opts = gfx_opts or {}
      gfx_opts.tint = st.tint
    end
    local cfg_scale = tonumber(cfg.scale) or 1
    if not draw_art and math.abs(cfg_scale - 1) > 0.001 then
      gfx_opts = gfx_opts or {}
      gfx_opts.scale = cfg_scale
    end
    if gfx_opts then
      a:gfx(gfx_opts)
    end
  end
  st.actor = a
  ACTORS[a.id] = st
  ACTOR_IDS[#ACTOR_IDS + 1] = a.id
  ensure_cleanup_hook()
  if type(cfg.firing) == "table" and cfg.firing.enabled ~= false then
    local fm = get_firing_mod()
    if fm and fm.register then
      fm.register(a, st)
    end
  end

  if type(cfg.on_spawn) == "function" then
    cfg.on_spawn(a, st, ev)
  end

  return a
end

return M
