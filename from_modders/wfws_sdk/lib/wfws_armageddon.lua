-- wfws_armageddon.lua -- Lockstep Lua Armageddon takeover module for WFWS.
--
-- Pure data at load time: zero `wa` reads until `M.install(ctx, spec)`,
-- `M.fire(ev)`, or registered runtime callbacks run. Every simulation
-- decision derives strictly from `wa.world.frame()`, `wa.world`, `wa.random`,
-- and `wa.math` without `pairs` iteration order or wall-clock timing.
--
-- Supports three weighted payload kinds (up to 3 slots by convention, any
-- number supported in Lua):
--   - "missile": launches `ctx.id` (own `projectile`), a sibling bundle weapon
--     (declared in `mod.toml` `launches`), or a stock missile donor via
--     `wa.weapons.launch`.
--   - "mine": Minegeddon via `wa.mines.spawn`, including WormBench 1.1
--     `triggered` and `terrain_keep_speed_pct` fields plus post-spawn gravity
--     and wind factors.
--   - "beam": orbital sky beams fired through `wfws_firing.beam` with
--     `detached = true`, `live_aim = false`, and `spare_shooter = false`
--     (`hurts_owner = true`). Traces from the sky spawnpoint down to
--     `wa.world.water()` (up to 8 attempts to guarantee a hit) and places the
--     origin so `penetration_pct` (default 50%) of the beam's range extends
--     past the impact point. Queues shots FIFO when active beams reach
--     `max_concurrent_beams` (default 24).

local firing = require("wf-lib/wfws_firing")

local M = {}

local DEG2RAD = math.pi / 180
local MAX_RETRIES = 25
local MAX_TRACE_ATTEMPTS = 8
local DEFAULT_MAX_CONCURRENT_BEAMS = 24
local CAMERA_PRIORITY = 6

local registry = {}
local active_rains = {}
local rain_order = {}
local hooks_installed = false

local function opt(v, fallback)
  if v ~= nil then return v end
  return fallback
end

local function clamp(n, lo, hi)
  if n < lo then return lo end
  if n > hi then return hi end
  return n
end

local function now_frame()
  return (wa and wa.world and wa.world.frame and wa.world.frame()) or 0
end

local function worm_alive(w)
  return w ~= nil and (w.hp == nil or w.hp > 0)
end

local function shallow_copy(src)
  if type(src) ~= "table" then return {} end
  local out = {}
  local k = next(src)
  while k ~= nil do
    local v = src[k]
    if type(v) == "table" then
      out[k] = shallow_copy(v)
    else
      out[k] = v
    end
    k = next(src, k)
  end
  return out
end

local function normalize_payload(raw, fallback_weapon)
  if type(raw) ~= "table" then return nil end
  local kind = opt(raw.kind, "missile")
  if kind ~= "missile" and kind ~= "mine" and kind ~= "beam" then
    kind = "missile"
  end
  local weight = math.max(0, math.floor(tonumber(raw.weight) or 0))
  if weight <= 0 then return nil end
  local entry = {
    kind = kind,
    weight = weight,
    weapon = raw.weapon or fallback_weapon,
    speed_scale = tonumber(raw.speed_scale) or 1,
    missile = type(raw.missile) == "table" and shallow_copy(raw.missile) or nil,
    clusters = type(raw.clusters) == "table" and shallow_copy(raw.clusters) or nil,
    mine = type(raw.mine) == "table" and shallow_copy(raw.mine) or nil,
    beam = type(raw.beam) == "table" and shallow_copy(raw.beam) or nil,
    sequence_mode = raw.sequence_mode == "capped" and "capped" or "ignore",
    max_sequence = clamp(math.floor(tonumber(raw.max_sequence) or 1), 1, 5),
    seq_interval_ms = math.max(20, math.floor(tonumber(raw.seq_interval_ms) or 80)),
    seq_spread_deg = math.max(0, tonumber(raw.seq_spread_deg) or 0),
    penetration_pct = clamp(tonumber(raw.penetration_pct) or 50, 0, 100),
  }
  return entry
end

local function normalize_spec(weapon_id, raw)
  local r = raw or {}
  local angle_from = clamp(tonumber(opt(r.angle_from, -45)) or -45, -75, 75)
  local angle_to = clamp(tonumber(opt(r.angle_to, 45)) or 45, -75, 75)
  if angle_to < angle_from then
    angle_from, angle_to = angle_to, angle_from
  end

  local payloads = {}
  local cum_weights = {}
  local total_weight = 0
  if type(r.payloads) == "table" then
    for i = 1, #r.payloads do
      local p = normalize_payload(r.payloads[i], weapon_id)
      if p then
        payloads[#payloads + 1] = p
        total_weight = total_weight + p.weight
        cum_weights[#cum_weights + 1] = total_weight
      end
    end
  end
  if #payloads == 0 then
    local p = normalize_payload({ kind = "missile", weapon = weapon_id, weight = 100 }, weapon_id)
    payloads[1] = p
    total_weight = 100
    cum_weights[1] = 100
  end

  local max_beams = tonumber(r.max_concurrent_beams) or firing.ARMAGEDDON_MAX_BEAMS or DEFAULT_MAX_CONCURRENT_BEAMS
  if firing.MAX_BEAMS and max_beams > firing.MAX_BEAMS then
    max_beams = firing.MAX_BEAMS
  end
  max_beams = math.max(1, math.floor(max_beams))

  return {
    weapon = weapon_id,
    count = clamp(math.floor(tonumber(opt(r.count, 100)) or 100), 1, 300),
    interval_ms = clamp(math.floor(tonumber(opt(r.interval_ms, 166)) or 166), 20, 2000),
    interval_jitter_ms = clamp(math.floor(tonumber(opt(r.interval_jitter_ms, 100)) or 100), 0, 1000),
    start_delay_ms = math.max(0, math.floor(tonumber(opt(r.start_delay_ms, 0)) or 0)),
    spawn_height = clamp(tonumber(opt(r.spawn_height, 696)) or 696, 64, 1500),
    margin_x = math.max(0, math.floor(tonumber(opt(r.margin_x, 0)) or 0)),
    angle_from = angle_from,
    angle_to = angle_to,
    speed = clamp(tonumber(opt(r.speed, 20)) or 20, 1, 60),
    speed_variation = clamp(tonumber(opt(r.speed_variation, 4)) or 4, 0, 30),
    sound_id = opt(r.sound_id, 44),
    sound_chance_pct = clamp(tonumber(opt(r.sound_chance_pct, 50)) or 50, 0, 100),
    focus_camera = opt(r.focus_camera, true) ~= false,
    camera_shake = opt(r.camera_shake, true) ~= false,
    camera_shake_px = clamp(tonumber(opt(r.camera_shake_px, 14)) or 14, 1, 48),
    stop_on_turn_end = opt(r.stop_on_turn_end, false) == true,
    max_concurrent_beams = max_beams,
    payloads = payloads,
    cum_weights = cum_weights,
    total_weight = total_weight,
  }
end

local function pick_payload(spec)
  local list = spec.payloads
  if #list == 1 then return list[1] end
  local roll = wa.random(1, spec.total_weight)
  local cum = spec.cum_weights
  for i = 1, #cum do
    if roll <= cum[i] then
      return list[i]
    end
  end
  return list[#list]
end

local function roll_sound_chance(spec)
  local pct = spec.sound_chance_pct
  if pct <= 0 then return false end
  if pct >= 100 then return true end
  return wa.random(0, 99) < pct
end

local function play_drop_sound(spec, x, y)
  local snd = spec.sound_id
  if snd == nil or snd == false or snd == 0 or snd == "" then return end
  if not roll_sound_chance(spec) then return end
  if wa.sound and wa.sound.play then
    pcall(wa.sound.play, { x = x, y = y }, snd, 6)
  elseif wa.sound and wa.sound.play_at then
    pcall(wa.sound.play_at, x, y, snd, 6)
  end
end

local function remove_rain(st, clear_beams)
  if st.done then return end
  st.done = true
  if st.actor then
    pcall(function() st.actor.camera = nil end)
    pcall(function() st.actor:remove() end)
    st.actor = nil
  end
  if clear_beams and firing.clear_detached then
    firing.clear_detached(st.weapon)
  end
  if active_rains[st.weapon] == st then
    active_rains[st.weapon] = nil
  end
  for i = #rain_order, 1, -1 do
    if rain_order[i] == st then
      table.remove(rain_order, i)
      break
    end
  end
end

local function ensure_hooks()
  if hooks_installed then return end
  hooks_installed = true
  if wa.on and wa.on.turn_end then
    wa.on.turn_end(function()
      for i = #rain_order, 1, -1 do
        local st = rain_order[i]
        if st and st.spec.stop_on_turn_end then
          remove_rain(st, true)
        end
      end
    end)
  end
end

local function sample_trajectory(spec, map_w, speed_scale)
  local frac = wa.random(0, 10000) / 10000
  local deg = spec.angle_from + (spec.angle_to - spec.angle_from) * frac
  local rad = deg * DEG2RAD
  local dx = wa.math.sin(rad)
  local dy = wa.math.cos(rad)
  if dy < 0.05 then dy = 0.05 end
  local spd_frac = wa.random(0, 10000) / 10000
  local spd = (spec.speed + spd_frac * spec.speed_variation) * (speed_scale or 1)
  local vx = dx * spd
  local vy = dy * spd
  local mx = spec.margin_x
  local hi = math.max(mx, map_w - 1 - mx)
  local target_x = hi > mx and wa.random(mx, hi) or mx
  local sy = -spec.spawn_height
  local sx = target_x - spec.spawn_height * (vx / vy)
  return sx, sy, vx, vy, dx, dy
end

local function drain_beam_queue(st, now)
  local q = st.beam_queue
  local cap = st.spec.max_concurrent_beams
  while #q > 0 do
    local head = q[1]
    if head.due_frame > now then
      break
    end
    local active = firing.active_beam_count and firing.active_beam_count() or 0
    if active >= cap then
      break
    end
    table.remove(q, 1)
    -- Dampen sky beam impact sound up to 50% according to concurrent active beams.
    head.spec.impact_sound_damp = math.min(0.5, 0.5 * (active / math.max(1, cap)))
    pcall(firing.beam, head.ev, head.spec)
  end
end

local function enqueue_beam_drop(st, payload, map_w, map_h, now)
  local water_y = map_h
  if wa.world and wa.world.water then
    local ok, wy = pcall(wa.world.water)
    if ok and type(wy) == "number" then
      water_y = wy
    end
  end

  local beam_cfg = payload.beam or {}
  local range = tonumber(beam_cfg.range) or 350
  local pen = (payload.penetration_pct or 50) / 100

  local last_sx, last_sy, last_dx, last_dy = 0, -st.spec.spawn_height, 0, 1
  local ox, oy, dx, dy = nil, nil, 0, 1

  for _ = 1, MAX_TRACE_ATTEMPTS do
    local sx, sy, _, _, sdx, sdy = sample_trajectory(st.spec, map_w, payload.speed_scale)
    last_sx, last_sy, last_dx, last_dy = sx, sy, sdx, sdy
    local t_water = (water_y - sy) / sdy
    if t_water > 0 and wa.world and wa.world.trace then
      local x1 = sx + sdx * t_water
      local y1 = water_y
      local ok, hit = pcall(wa.world.trace, {
        x0 = sx,
        y0 = sy,
        x1 = x1,
        y1 = y1,
        with = { "terrain", "worms", "oil", "mines", "crates", "actors" },
      })
      if not ok and wa.land and wa.land.trace then
        ok, hit = pcall(wa.land.trace, sx, sy, x1, y1)
      end
      if ok and hit and hit.hit ~= false and not hit.starts_solid and hit.x ~= nil and hit.y ~= nil then
        local cand_x = hit.x - sdx * range * pen
        local cand_y = hit.y - sdy * range * pen
        if wa.land and wa.land.solid then
          local ok_s, solid = pcall(wa.land.solid, cand_x, cand_y)
          if ok_s and solid then
            -- Overhang or cavern ceiling above the impact: start in open sky instead.
            ox, oy = sx, sy
          else
            ox, oy = cand_x, cand_y
          end
        else
          ox, oy = cand_x, cand_y
        end
        dx, dy = sdx, sdy
        break
      end
    end
  end

  if ox == nil then
    ox, oy, dx, dy = last_sx, last_sy, last_dx, last_dy
  end

  local shots = 1
  if payload.sequence_mode == "capped" then
    shots = math.min(5, math.max(1, payload.max_sequence or 1))
  end
  local seq_frames = math.max(1, math.floor((payload.seq_interval_ms or 80) / 20 + 0.5))
  local spread_rad = (payload.seq_spread_deg or 0) * DEG2RAD
  local owner = worm_alive(st.owner) and st.owner or nil
  local play_spawn_and_fire = roll_sound_chance(st.spec)

  for i = 1, shots do
    local sdx, sdy = dx, dy
    if spread_rad > 0 and i > 1 then
      local jitter = (wa.random(0, 10000) / 10000 - 0.5) * spread_rad
      local c = wa.math.cos(jitter)
      local s = wa.math.sin(jitter)
      sdx = dx * c - dy * s
      sdy = dx * s + dy * c
    end

    local sky_spec = shallow_copy(beam_cfg)
    sky_spec.weapon = payload.weapon or st.weapon
    sky_spec.rain_weapon = st.weapon
    sky_spec.detached = true
    sky_spec.live_aim = false
    sky_spec.spare_shooter = false
    sky_spec.owner = owner
    if not play_spawn_and_fire then
      sky_spec.charge_sound = nil
      sky_spec.sound = nil
    end

    local sky_ev = {
      worm = owner,
      owner_actor = st.actor,
      x = ox,
      y = oy,
      vx = sdx,
      vy = sdy,
      weapon = payload.weapon or st.weapon,
    }

    st.beam_queue[#st.beam_queue + 1] = {
      due_frame = now + (i - 1) * seq_frames,
      ev = sky_ev,
      spec = sky_spec,
    }
  end

  return true
end

local function spawn_missile_drop(st, payload, map_w)
  if not (wa.weapons and wa.weapons.launch) then return false end
  local sx, sy, vx, vy = sample_trajectory(st.spec, map_w, payload.speed_scale)
  local owner = worm_alive(st.owner) and st.owner or st.actor
  local req = {
    weapon = payload.weapon or st.weapon,
    owner = owner,
    x = sx,
    y = sy,
    vx = vx,
    vy = vy,
  }
  if payload.missile then
    req.missile = shallow_copy(payload.missile)
  end
  if payload.clusters then
    req.clusters = shallow_copy(payload.clusters)
  end
  local ok, id = pcall(wa.weapons.launch, req)
  if ok and id ~= nil then
    play_drop_sound(st.spec, sx, sy)
    return true
  end
  return false
end

local function spawn_mine_drop(st, payload, map_w)
  if not (wa.mines and wa.mines.spawn) then return false end
  local sx, sy, vx, vy = sample_trajectory(st.spec, map_w, payload.speed_scale)
  local mr = payload.mine or {}
  local owner = worm_alive(st.owner) and st.owner or "none"
  local req = {
    owner = owner,
    x = sx,
    y = sy,
    vx = vx,
    vy = vy,
  }
  if mr.fuse ~= nil then req.fuse = mr.fuse end
  if mr.arm ~= nil then req.arm = mr.arm end
  if mr.damage ~= nil then req.damage = mr.damage end
  if mr.radius ~= nil then req.radius = mr.radius end
  if mr.dud_proof ~= nil then req.dud_proof = mr.dud_proof end
  if mr.triggered ~= nil then req.triggered = mr.triggered end
  if mr.terrain_keep_speed_pct ~= nil then req.terrain_keep_speed_pct = mr.terrain_keep_speed_pct end

  local ok, mine = pcall(wa.mines.spawn, req)
  if ok and mine ~= nil then
    if mr.gravity ~= nil then
      pcall(function() mine.gravity = mr.gravity end)
    end
    if mr.wind ~= nil then
      pcall(function() mine.wind = mr.wind end)
    end
    play_drop_sound(st.spec, sx, sy)
    return true
  end
  return false
end

local function step_rain(st)
  if st.done then return end
  local now = now_frame()
  local spec = st.spec
  local size = wa.world and wa.world.size and wa.world.size() or nil
  local map_w = (size and size.w) or 1920
  local map_h = (size and size.h) or 696

  drain_beam_queue(st, now)

  st.timer_ms = st.timer_ms - 20
  local spawned_this_tick = false
  while st.remaining > 0 and st.timer_ms <= 0 do
    local payload = st.pending_payload or pick_payload(spec)
    local ok = false
    if payload.kind == "beam" then
      ok = enqueue_beam_drop(st, payload, map_w, map_h, now)
      drain_beam_queue(st, now)
    elseif payload.kind == "mine" then
      ok = spawn_mine_drop(st, payload, map_w)
    else
      ok = spawn_missile_drop(st, payload, map_w)
    end

    if ok then
      st.pending_payload = nil
      st.retries = 0
      st.remaining = st.remaining - 1
      local jitter = spec.interval_jitter_ms > 0 and wa.random(0, spec.interval_jitter_ms - 1) or 0
      st.timer_ms = st.timer_ms + spec.interval_ms + jitter
      spawned_this_tick = true
    else
      st.pending_payload = payload
      st.retries = st.retries + 1
      if st.retries >= MAX_RETRIES then
        st.pending_payload = nil
        st.retries = 0
        st.remaining = st.remaining - 1
        local jitter = spec.interval_jitter_ms > 0 and wa.random(0, spec.interval_jitter_ms - 1) or 0
        st.timer_ms = st.timer_ms + spec.interval_ms + jitter
      else
        -- Retry on the next 20 ms tick without consuming more drops.
        st.timer_ms = 0
        break
      end
    end
  end

  if st.remaining <= 0 and #st.beam_queue == 0 then
    remove_rain(st, false)
  else
    if spec.camera_shake and wa.camera and wa.camera.look then
      local base_x = map_w * 0.5
      local base_y = map_h * 0.5
      if not spec.focus_camera then
        if worm_alive(st.owner) and st.owner.x ~= nil and st.owner.y ~= nil then
          st.cam_x = st.owner.x
          st.cam_y = st.owner.y
        end
        base_x = st.cam_x or base_x
        base_y = st.cam_y or base_y
      end
      local amp = spec.camera_shake_px or 14
      local ox = wa.random(-amp, amp)
      local oy = wa.random(-amp, amp)
      pcall(wa.camera.look, base_x + ox, base_y + oy, { fixed = true })
    elseif spawned_this_tick and spec.focus_camera and st.actor then
      pcall(function() st.actor.camera = CAMERA_PRIORITY end)
    end
  end
end

function M.install(ctx, raw_spec)
  local weapon_id = type(ctx) == "table" and ctx.id or tostring(ctx)
  registry[weapon_id] = normalize_spec(weapon_id, raw_spec)
  return registry[weapon_id]
end

function M.fire(ev)
  ev = ev or {}
  local weapon_id = ev.weapon
  local spec = weapon_id and registry[weapon_id] or nil
  if not spec then return nil end

  ensure_hooks()

  if active_rains[weapon_id] then
    remove_rain(active_rains[weapon_id], false)
  end

  local size = wa.world and wa.world.size and wa.world.size() or nil
  local map_w = (size and size.w) or 1920
  local map_h = (size and size.h) or 696
  local owner = ev.worm

  local st = {
    weapon = weapon_id,
    spec = spec,
    owner = owner,
    actor = nil,
    remaining = spec.count,
    timer_ms = spec.start_delay_ms,
    pending_payload = nil,
    retries = 0,
    beam_queue = {},
    cam_x = (not spec.focus_camera and worm_alive(owner) and tonumber(owner.x)) or (map_w * 0.5),
    cam_y = (not spec.focus_camera and worm_alive(owner) and tonumber(owner.y)) or (map_h * 0.5),
    done = false,
  }

  local spawn_owner = worm_alive(owner) and owner or "none"
  local actor = wa.actors.spawn({
    sprite = false,
    x = map_w * 0.5,
    y = map_h * 0.5,
    vx = 0,
    vy = 0,
    gravity = 0,
    persist = false,
    holds_turn = true,
    grab = false,
    owner = spawn_owner,
    on = function() step_rain(st) end,
  })
  st.actor = actor
  if spec.focus_camera and actor then
    pcall(function() actor.camera = CAMERA_PRIORITY end)
  end

  active_rains[weapon_id] = st
  rain_order[#rain_order + 1] = st
  return st
end

function M.reset()
  for i = #rain_order, 1, -1 do
    remove_rain(rain_order[i], true)
  end
end

return M
