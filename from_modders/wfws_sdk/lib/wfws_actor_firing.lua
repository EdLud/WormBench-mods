-- wfws_actor_firing: lockstep weapon-firing runtime for WormBench Actor Base
-- entities. Supports Armageddon-style payload references (bundle missiles,
-- bundle detached beams, stock projectiles, thrown mines, flame bursts),
-- Pyroman-style discrete ballistic solving with wind/gravity and terrain arc
-- clearance, sequential bursts, cooldowns, turn-based ammo resets, neutral
-- owner fallback, and movement gating (`move_while_firing`, `require_grounded`).
--
-- Pure data at module load time (zero top-level `wa.*` calls).

local M = {}

local PI = math.pi
local RAD_TO_DEG = 180 / PI
local DEG_TO_RAD = PI / 180

local REGISTERED_ACTORS = {}
local REGISTERED_IDS = {}
local TURN_HOOKED = false

local function clamp(v, lo, hi)
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

local function normalize_deg(d)
  local r = (d + 180) % 360 - 180
  if r <= -180 then r = r + 360 end
  return r
end

local function ensure_turn_hook()
  if TURN_HOOKED or not wa or not wa.on or not wa.on.turn_start then return end
  TURN_HOOKED = true
  wa.on.turn_start(function()
    for i = #REGISTERED_IDS, 1, -1 do
      local id = REGISTERED_IDS[i]
      local st = REGISTERED_ACTORS[id]
      if not st or st.done or not st.actor or st.actor.alive == false then
        REGISTERED_ACTORS[id] = nil
        REGISTERED_IDS[i] = REGISTERED_IDS[#REGISTERED_IDS]
        REGISTERED_IDS[#REGISTERED_IDS] = nil
      else
        st.turn_shots_used = 0
        st.fire_empty_played = false
        st.turn_disabled = false
        st.fire_had_target = false
        st.fire_detect_until = nil
      end
    end
  end)
end

function M.register(a, st)
  if not a or a.id == nil or not st then return end
  ensure_turn_hook()
  if REGISTERED_ACTORS[a.id] == nil then
    REGISTERED_IDS[#REGISTERED_IDS + 1] = a.id
  end
  REGISTERED_ACTORS[a.id] = st
  if st.turn_shots_used == nil then st.turn_shots_used = 0 end
  if st.volleys_fired == nil then st.volleys_fired = 0 end
  if st.fire_phase == nil then st.fire_phase = "idle" end
  if st.fire_slot_cursor == nil then st.fire_slot_cursor = 0 end
  if st.fire_cooldown_until == nil then st.fire_cooldown_until = 0 end
  if st.fire_next_shot_frame == nil then st.fire_next_shot_frame = 0 end
end

function M.unregister(id)
  if id == nil or REGISTERED_ACTORS[id] == nil then return end
  REGISTERED_ACTORS[id] = nil
  for i = #REGISTERED_IDS, 1, -1 do
    if REGISTERED_IDS[i] == id then
      REGISTERED_IDS[i] = REGISTERED_IDS[#REGISTERED_IDS]
      REGISTERED_IDS[#REGISTERED_IDS] = nil
      break
    end
  end
end

-- `wa.weapons.launch` refuses `owner == "none"`, so map-placed / neutral
-- turrets resolve a valid living worm handle (Pyroman GetCurrentWorm style).
function M.resolve_launch_owner(st)
  local o = st and st.owner
  if o ~= nil and o ~= "none" and type(o) ~= "string" and o.id ~= nil then
    if o.alive ~= false and (o.hp == nil or o.hp > 0) then
      return o
    end
  end
  if not wa or not wa.worms or not wa.worms.all then return nil end
  local worms = wa.worms.all()
  local allied = nil
  local turn_w = nil
  local any_w = nil
  for i = 1, #worms do
    local w = worms[i]
    if w and w.id ~= nil and w.alive ~= false and (w.hp == nil or w.hp > 0) then
      if any_w == nil then any_w = w end
      if w.turn == true and turn_w == nil then turn_w = w end
      if st and st.alliance ~= nil and st.alliance >= 0 and w.alliance == st.alliance and allied == nil then
        allied = w
      end
    end
  end
  return allied or turn_w or any_w
end

local function has_los(x1, y1, x2, y2)
  if wa and wa.land and wa.land.trace then
    return wa.land.trace(x1, y1, x2, y2) == nil
  end
  if wa and wa.world and wa.world.trace then
    local hit = wa.world.trace({ x0 = x1, y0 = y1, x1 = x2, y1 = y2, radius = 0, with = { "terrain" } })
    return not (hit and hit.hit ~= false)
  end
  return true
end

local function active_on_ok(st, fcfg)
  local gate = fcfg.active_on or "always"
  if gate == "always" then return true end
  local owner = st.owner
  local is_own_turn = owner ~= nil and owner ~= "none" and type(owner) ~= "string" and owner.turn == true
  if gate == "own_turn" then
    return is_own_turn
  elseif gate == "enemy_turn" then
    return not is_own_turn
  elseif gate == "after_retreat" then
    if st.fire_armed_retreat then return true end
    if not is_own_turn then
      st.fire_armed_retreat = true
      return true
    end
    return false
  end
  return true
end

-- Compute the head pivot world position and barrel tip muzzle position.
function M.muzzle_pos(a, st)
  local ax, ay = a.x or 0, a.y or 0
  local facing = (st.facing or 1) < 0 and -1 or 1
  local head = st.spec and st.spec.head
  local fcfg = st.spec and st.spec.firing
  if type(head) == "table" and head.enabled ~= false then
    local art = st.spec and st.spec.art
    local base_ox = (type(art) == "table" and tonumber(art.offset_x)) or 0
    local base_oy = (type(art) == "table" and tonumber(art.offset_y)) or 0
    local hox = tonumber(head.offset_x) or 0
    local hoy = tonumber(head.offset_y) or 0
    if head.mirror_offset ~= false then hox = hox * facing end
    local px = ax + base_ox + hox
    local py = ay + base_oy + hoy
    local ang_rad = (st.head_angle_deg or (facing < 0 and 180 or 0)) * DEG_TO_RAD
    local reach = (tonumber(head.pivot_radius) or 0) + (tonumber(head.muzzle_length) or 0)
    return px + wa.math.cos(ang_rad) * reach, py + wa.math.sin(ang_rad) * reach, ang_rad
  end
  local mx = ax + ((fcfg and tonumber(fcfg.muzzle_offset_x)) or 0) * facing
  local my = ay + ((fcfg and tonumber(fcfg.muzzle_offset_y)) or 0)
  local ang_rad = (st.aim_target_deg or (facing < 0 and 180 or 0)) * DEG_TO_RAD
  return mx, my, ang_rad
end

-- Elevation clamp check relative to horizontal (0 deg right, 180 deg left,
-- negative deg = up, positive deg = down in screen coords).
function M.angle_within_head_clamp(world_deg, head_cfg, facing)
  if type(head_cfg) ~= "table" or head_cfg.enabled == false then return true end
  local up_lim = math.abs(tonumber(head_cfg.clamp_up_deg) or 90)
  local dn_lim = math.abs(tonumber(head_cfg.clamp_down_deg) or 90)
  local d = normalize_deg(world_deg)
  local elev = 0
  if facing < 0 then
    -- Mirror across vertical axis so 180/-180 maps to 0.
    if d >= 0 then
      elev = 180 - d
    else
      elev = -180 - d
    end
  else
    elev = d
  end
  -- Screen Y is down, so negative elev is aiming UP.
  return elev >= -up_lim - 0.01 and elev <= dn_lim + 0.01
end

function M.clamp_head_angle(world_deg, head_cfg, facing)
  local d = normalize_deg(world_deg)
  if type(head_cfg) ~= "table" or head_cfg.enabled == false then return d end
  local up_lim = math.abs(tonumber(head_cfg.clamp_up_deg) or 90)
  local dn_lim = math.abs(tonumber(head_cfg.clamp_down_deg) or 90)
  if facing < 0 then
    local elev
    if d >= 0 then elev = 180 - d else elev = -180 - d end
    local ce = clamp(elev, -up_lim, dn_lim)
    if ce >= 0 then
      return normalize_deg(180 - ce)
    end
    return normalize_deg(-180 - ce)
  end
  return clamp(d, -up_lim, dn_lim)
end

local function arc_is_clear(mx, my, vx, vy, g, w, T)
  if not wa or not wa.land or not wa.land.trace then return true end
  local segs = math.min(8, math.max(4, math.floor(T / 12)))
  local t_start = math.min(3, T * 0.1)
  local t_end = math.max(t_start + 1, T - 3)
  local dt = (t_end - t_start) / segs
  local function pos_at(t)
    return mx + vx * t + 0.5 * w * t * (t + 1),
           my + vy * t + 0.5 * g * t * (t + 1)
  end
  local px, py = pos_at(t_start)
  for s = 1, segs do
    local t = t_start + dt * s
    local nx, ny = pos_at(t)
    if wa.land.trace(px, py, nx, ny) ~= nil then
      return false
    end
    px, py = nx, ny
  end
  return true
end

-- Exact discrete WA ballistic kinematics solver:
--   x(T) = x0 + vx * T + 0.5 * w * T * (T + 1)
--   y(T) = y0 + vy * T + 0.5 * g * T * (T + 1)
function M.solve_ballistic(mx, my, tx, ty, tvx, tvy, slot, fcfg, head_cfg)
  local g_base = (wa and wa.world and wa.world.gravity and wa.world.gravity()) or 0.24
  local w_base = (wa and wa.world and wa.world.wind and wa.world.wind()) or 0
  local g = g_base * (slot.gravity_factor ~= nil and tonumber(slot.gravity_factor) or 1)
  local w = w_base * (slot.wind_factor ~= nil and tonumber(slot.wind_factor) or 0)
  local min_spd = math.max(0.5, tonumber(slot.min_speed) or 6)
  local max_spd = math.max(min_spd, tonumber(slot.max_speed) or 22)
  local lead = clamp(tonumber(fcfg and fcfg.lead_factor) or 0, 0, 1)
  local check_arc = (not fcfg) or fcfg.check_terrain_arc ~= false
  local arc_pref = (fcfg and fcfg.arc_pref) or "auto"

  local t_start, t_end, t_step = 10, 150, 4
  if arc_pref == "high" then
    t_start, t_end, t_step = 150, 10, -4
  end

  local fallback_clear = nil
  local best = nil
  for T = t_start, t_end, t_step do
    local ptx = tx + (tvx or 0) * T * lead
    local pty = ty + (tvy or 0) * T * lead
    local half = 0.5 * T * (T + 1)
    local vx = (ptx - mx - w * half) / T
    local vy = (pty - my - g * half) / T
    local spd = math.sqrt(vx * vx + vy * vy)
    if spd >= min_spd and spd <= max_spd then
      local ang_rad = wa.math.atan(vy, vx)
      local ang_deg = ang_rad * RAD_TO_DEG
      local facing = (ptx - mx) < 0 and -1 or 1
      if M.angle_within_head_clamp(ang_deg, head_cfg, facing) then
        if not check_arc or arc_is_clear(mx, my, vx, vy, g, w, T) then
          best = {
            vx = vx,
            vy = vy,
            dx = vx / spd,
            dy = vy / spd,
            speed = spd,
            T = T,
            angle_rad = ang_rad,
            angle_deg = ang_deg,
            ok = true,
          }
          if arc_pref == "high" or arc_pref == "low" or arc_pref == "auto" then
            return best
          end
        elseif fallback_clear == nil then
          fallback_clear = {
            vx = vx,
            vy = vy,
            dx = vx / spd,
            dy = vy / spd,
            speed = spd,
            T = T,
            angle_rad = ang_rad,
            angle_deg = ang_deg,
            ok = true,
          }
        end
      end
    end
  end
  return best or (not check_arc and fallback_clear) or nil
end

function M.solve_direct(mx, my, tx, ty, tvx, tvy, slot, fcfg, head_cfg)
  local spd = math.max(1, tonumber(slot.max_speed) or 20)
  local lead = clamp(tonumber(fcfg and fcfg.lead_factor) or 0, 0, 1)
  local dx0, dy0 = tx - mx, ty - my
  local dist0 = math.sqrt(dx0 * dx0 + dy0 * dy0)
  local T = dist0 / spd
  local ptx = tx + (tvx or 0) * T * lead
  local pty = ty + (tvy or 0) * T * lead
  local dx, dy = ptx - mx, pty - my
  local dist = math.sqrt(dx * dx + dy * dy)
  if dist < 0.001 then return nil end
  local ndx, ndy = dx / dist, dy / dist
  local ang_rad = wa.math.atan(ndy, ndx)
  local ang_deg = ang_rad * RAD_TO_DEG
  local facing = ndx < 0 and -1 or 1
  if not M.angle_within_head_clamp(ang_deg, head_cfg, facing) then
    return nil
  end
  if fcfg and fcfg.los == true and not has_los(mx, my, ptx, pty) then
    return nil
  end
  return {
    vx = ndx * spd,
    vy = ndy * spd,
    dx = ndx,
    dy = ndy,
    speed = spd,
    T = math.max(1, math.floor(T + 0.5)),
    angle_rad = ang_rad,
    angle_deg = ang_deg,
    ok = true,
  }
end

local function worm_by_id(id)
  if id == nil or not wa or not wa.worms or not wa.worms.all then return nil end
  local worms = wa.worms.all()
  for i = 1, #worms do
    if worms[i].id == id then return worms[i] end
  end
  return nil
end

local function valid_target(w, ax, ay, st, fcfg)
  if not w or w.id == nil or w.alive == false or (w.hp or 0) <= 0 or w.visible == false then
    return false
  end
  if not fcfg.friendly_fire and st.alliance ~= nil and st.alliance >= 0 and w.alliance == st.alliance then
    return false
  end
  local dx, dy = (w.x or 0) - ax, (w.y or 0) - ay
  local d2 = dx * dx + dy * dy
  local min_r = tonumber(fcfg.min_range) or 0
  local max_r = tonumber(fcfg.max_range) or 420
  if d2 < min_r * min_r or d2 > max_r * max_r then
    return false
  end
  if fcfg.aggro_on == "turn_owner" and w.turn ~= true then
    return false
  end
  return true
end

local function pick_target(a, st, fcfg, now)
  local ax, ay = a.x or 0, a.y or 0
  -- Prefer the AI's locked target if valid and within firing range.
  local ai_target = worm_by_id(st.target_id)
  if ai_target and valid_target(ai_target, ax, ay, st, fcfg) then
    if fcfg.los ~= true or has_los(ax, ay, ai_target.x or 0, ai_target.y or 0) then
      return ai_target
    end
  end
  local cached = worm_by_id(st.fire_target_id)
  local sense_every = math.max(1, math.floor(tonumber(fcfg.sense_every) or 6))
  if cached and valid_target(cached, ax, ay, st, fcfg) and ((now + (a.id or 0)) % sense_every ~= 0) then
    return cached
  end
  if not wa or not wa.worms or not wa.worms.all then return nil end
  local worms = wa.worms.all()
  local prio = fcfg.target_priority or "nearest"
  local best = nil
  local best_score = math.huge
  for i = 1, #worms do
    local w = worms[i]
    if valid_target(w, ax, ay, st, fcfg) then
      if fcfg.los ~= true or has_los(ax, ay, w.x or 0, w.y or 0) then
        local dx, dy = (w.x or 0) - ax, (w.y or 0) - ay
        local score = dx * dx + dy * dy
        if prio == "lowest_hp" then
          score = (w.hp or 9999) * 100000 + score * 0.001
        elseif prio == "turn_worm" then
          score = (w.turn == true and 0 or 10000000) + score
        end
        if score < best_score then
          best = w
          best_score = score
        end
      end
    end
  end
  st.fire_target_id = best and best.id or nil
  return best
end

local function select_payload_slot(st, fcfg)
  local payloads = fcfg.payloads
  if type(payloads) ~= "table" or #payloads == 0 then return nil end
  if #payloads == 1 then return payloads[1] end
  if fcfg.slot_selection == "cycle" then
    st.fire_slot_cursor = (st.fire_slot_cursor or 0) + 1
    local idx = ((st.fire_slot_cursor - 1) % #payloads) + 1
    return payloads[idx]
  end
  local total = 0
  for i = 1, #payloads do
    local w = math.max(0, tonumber(payloads[i].weight) or 0)
    total = total + w
  end
  if total <= 0 then return payloads[1] end
  local r = (wa.random(0, 999999) / 1000000) * total
  local acc = 0
  for i = 1, #payloads do
    acc = acc + math.max(0, tonumber(payloads[i].weight) or 0)
    if r < acc then return payloads[i] end
  end
  return payloads[#payloads]
end

local function rotate_vec(vx, vy, rad)
  local c = wa.math.cos(rad)
  local s = wa.math.sin(rad)
  return vx * c - vy * s, vx * s + vy * c
end

local DEFAULT_FUSE_MS = {
  ["stock.grenade"] = 3000,
  ["stock.cluster_bomb"] = 3000,
  ["stock.banana_bomb"] = 3000,
  ["stock.holy_hand_grenade"] = 3000,
}

-- Compute radial hitbox clearance from the actor's center so launched
-- projectiles and mines spawn outside the actor's own collision body.
function M.hitbox_clearance(a, st)
  local fcfg = st and st.spec and st.spec.firing
  if type(fcfg) == "table" and tonumber(fcfg.muzzle_clearance) ~= nil and tonumber(fcfg.muzzle_clearance) >= 0 then
    return tonumber(fcfg.muzzle_clearance)
  end
  local body = st and st.spec and st.spec.body
  if type(body) ~= "table" or body.shape == nil or body.shape == "none" or body.shape == false then
    return 0
  end
  if body.shape == "missile" then
    return 12
  end
  if body.shape == "worm" then
    return 22
  end
  local cw = tonumber(st.spec.cell_w) or 32
  local ch = tonumber(st.spec.cell_h) or 32
  local sc = tonumber(st.spec.scale) or 1
  return clamp(math.max(cw, ch) * sc * 0.5 + 10, 18, 64)
end

-- Start at M.muzzle_pos and push forward along (dx, dy) to clear the actor's
-- own collision circle, stopping 2 px before solid terrain if a wall blocks it.
function M.launch_pos(a, st, dx, dy)
  local mx, my, ang_rad = M.muzzle_pos(a, st)
  local clearance = M.hitbox_clearance(a, st)
  if clearance <= 0 or dx == nil or dy == nil then
    return mx, my, ang_rad
  end
  local ax, ay = a.x or 0, a.y or 0
  local ox, oy = mx - ax, my - ay
  local c = ox * ox + oy * oy - clearance * clearance
  if c >= 0 then
    return mx, my, ang_rad
  end
  local len = math.sqrt(dx * dx + dy * dy)
  if len < 0.0001 then
    return mx, my, ang_rad
  end
  local ndx, ndy = dx / len, dy / len
  local b = ox * ndx + oy * ndy
  local disc = b * b - c
  local push = -b + math.sqrt(disc > 0 and disc or 0)
  if push <= 0 then
    return mx, my, ang_rad
  end
  local cx = mx + ndx * push
  local cy = my + ndy * push
  if wa and wa.land and wa.land.trace then
    local hit = wa.land.trace(mx, my, cx, cy)
    if hit ~= nil and hit.x ~= nil and hit.y ~= nil then
      local hx, hy = hit.x - mx, hit.y - my
      local hd = math.sqrt(hx * hx + hy * hy)
      if hd > 2 then
        return mx + ndx * (hd - 2), my + ndy * (hd - 2), ang_rad
      end
      return mx, my, ang_rad
    end
  end
  return cx, cy, ang_rad
end

local function fire_one_shot(a, st, slot, fcfg, sol)
  local owner = M.resolve_launch_owner(st)
  local pellets = math.max(1, math.floor(tonumber(fcfg.pellets) or 1))
  local spread_deg = math.max(0, tonumber(fcfg.spread_deg) or 0)
  local kind = slot.kind or "missile"
  local launched_any = false

  for _ = 1, pellets do
    local jitter_deg = 0
    if spread_deg > 0 then
      jitter_deg = (wa.random(-1000, 1000) / 1000) * (spread_deg * 0.5)
    end
    local jitter_rad = jitter_deg * DEG_TO_RAD
    local svx, svy = rotate_vec(sol.vx, sol.vy, jitter_rad)
    local sdx, sdy = rotate_vec(sol.dx, sol.dy, jitter_rad)

    if kind == "beam" and type(slot.beam_spec) == "table" then
      local mx, my = M.muzzle_pos(a, st)
      local ok_req, firing_mod = pcall(require, "wf-lib/wfws_firing")
      if ok_req and firing_mod and firing_mod.beam then
        local bspec = {}
        for k, v in next, slot.beam_spec do bspec[k] = v end
        bspec.detached = true
        bspec.ignore_actor_id = a.id
        local ok_b = pcall(firing_mod.beam, {
          x = mx,
          y = my,
          vx = sdx,
          vy = sdy,
          owner_actor = a,
          ignore_actor_id = a.id,
          worm = owner,
        }, bspec)
        if ok_b then launched_any = true end
      end
    elseif kind == "mine" and wa and wa.mines and wa.mines.spawn then
      local mx, my = M.launch_pos(a, st, sdx, sdy)
      local mr = type(slot.mine_rules) == "table" and slot.mine_rules or {}
      local fuse_ms = tonumber(slot.override_fuse or mr.fuse)
      if slot.auto_fuse and sol.T then
        fuse_ms = math.max(200, math.floor(sol.T * 20 + (tonumber(slot.fuse_pad_ms) or 100)))
      end
      local spec = {
        x = mx,
        y = my,
        vx = svx,
        vy = svy,
        owner = owner or a,
      }
      if fuse_ms ~= nil then spec.fuse = fuse_ms end
      if mr.arm ~= nil then spec.arm = mr.arm end
      if mr.damage ~= nil then spec.damage = mr.damage end
      if mr.radius ~= nil then spec.radius = mr.radius end
      if mr.dud_proof ~= nil then spec.dud_proof = mr.dud_proof == true end
      if mr.triggered ~= nil then spec.triggered = mr.triggered == true end
      if mr.terrain_keep_speed_pct ~= nil then spec.terrain_keep_speed_pct = mr.terrain_keep_speed_pct end
      local ok_m = pcall(wa.mines.spawn, spec)
      if ok_m then launched_any = true end
    elseif kind == "flame" and wa and wa.fire and wa.fire.spawn then
      local mx, my = M.launch_pos(a, st, sdx, sdy)
      local ok_f = pcall(wa.fire.spawn, {
        owner = owner or a,
        x = mx,
        y = my,
        vx = svx,
        vy = svy,
        count = math.max(1, math.floor(tonumber(slot.flame_count) or 3)),
        duration = math.max(200, math.floor(tonumber(slot.flame_duration) or 2500)),
        damage = math.max(0, math.floor(tonumber(slot.flame_damage) or 15)),
      })
      if ok_f then launched_any = true end
    elseif wa and wa.weapons and wa.weapons.launch and owner ~= nil and slot.weapon ~= nil and slot.weapon ~= "" then
      local mx, my = M.launch_pos(a, st, sdx, sdy)
      local fuse_ms = tonumber(slot.override_fuse)
      if slot.auto_fuse and sol.T then
        fuse_ms = math.max(200, math.floor(sol.T * 20 + (tonumber(slot.fuse_pad_ms) or 100)))
      elseif fuse_ms == nil and DEFAULT_FUSE_MS[slot.weapon] ~= nil then
        fuse_ms = DEFAULT_FUSE_MS[slot.weapon]
      end
      local launch_spec = {
        weapon = slot.weapon,
        owner = owner,
        x = mx,
        y = my,
        vx = svx,
        vy = svy,
      }
      if fuse_ms ~= nil or slot.override_power ~= nil then
        local mpatch = {}
        if fuse_ms ~= nil then mpatch.fuse = math.floor(fuse_ms) end
        if slot.override_power ~= nil then
          mpatch.explosion = { power = math.floor(tonumber(slot.override_power)) }
        end
        launch_spec.missile = mpatch
      end
      local ok_l = pcall(wa.weapons.launch, launch_spec)
      if ok_l then launched_any = true end
    end
  end

  return launched_any
end

local function solve_for_slot(a, st, target, slot, fcfg)
  local ax, ay = a.x or 0, a.y or 0
  local tx, ty = target.x or 0, target.y or 0
  local tvx, tvy = target.vx or 0, target.vy or 0
  local head = st.spec and st.spec.head
  if slot.kind == "beam" or fcfg.aim_mode == "direct" then
    local mx, my
    if slot.kind == "beam" then
      mx, my = M.muzzle_pos(a, st)
    else
      mx, my = M.launch_pos(a, st, tx - ax, ty - ay)
    end
    return M.solve_direct(mx, my, tx, ty, tvx, tvy, slot, fcfg, head)
  end
  local mx, my = M.launch_pos(a, st, tx - ax, ty - ay)
  return M.solve_ballistic(mx, my, tx, ty, tvx, tvy, slot, fcfg, head)
end

-- Run one 50 Hz lockstep firing tick. Returns `pause_move` boolean telling
-- `wfws_actor.lua` whether locomotion should pause during windup/burst.
function M.step(a, st, now, is_grounded_fn, play_sound_fn, set_ai_state_fn, actor_die_fn, on_detect_fn)
  local fcfg = st.spec and st.spec.firing
  if type(fcfg) ~= "table" or fcfg.enabled == false then
    return false
  end
  -- Keep head pointed toward idle rest angle when inactive.
  local head = st.spec and st.spec.head
  local rest_deg = (type(head) == "table" and tonumber(head.rest_angle_deg)) or 0
  local facing = (st.facing or 1) < 0 and -1 or 1
  local rest_world = facing < 0 and normalize_deg(180 - rest_deg) or rest_deg

  if st.turn_disabled == true then
    st.fire_phase = "idle"
    st.firing_busy = false
    st.fire_detect_until = nil
    st.fire_had_target = false
    st.aim_target_deg = rest_world
    return false
  end

  local ax, ay = a.x or 0, a.y or 0
  local is_fly_actor = (tonumber(st.spec.gravity) or 1) == 0
    or (st.ai and (st.ai.mode == "fly" or (st.ai.mode == "walk_fly" and st.aggro_flying)))
  local grounded = is_fly_actor or (is_grounded_fn and is_grounded_fn(a, ax, ay, st, now) == true)

  local ammo_cap = math.max(0, math.floor(tonumber(fcfg.ammo_per_turn) or 0))
  local max_volleys = math.max(0, math.floor(tonumber(fcfg.max_volleys) or 0))
  local can_ammo = (ammo_cap == 0 or (st.turn_shots_used or 0) < ammo_cap)
    and (max_volleys == 0 or (st.volleys_fired or 0) < max_volleys)

  local phase = st.fire_phase or "idle"

  if not active_on_ok(st, fcfg) then
    st.fire_phase = "idle"
    st.firing_busy = false
    st.fire_detect_until = nil
    st.fire_had_target = false
    st.aim_target_deg = rest_world
    return false
  end

  if phase == "cooldown" then
    if now >= (st.fire_cooldown_until or 0) then
      st.fire_phase = "idle"
    end
    st.firing_busy = false
    -- Keep tracking active target during cooldown if one is present.
    local t = worm_by_id(st.fire_target_id or st.target_id)
    if t and valid_target(t, ax, ay, st, fcfg) then
      local mx, my = M.muzzle_pos(a, st)
      st.aim_target_deg = wa.math.atan((t.y or 0) - my, (t.x or 0) - mx) * RAD_TO_DEG
    else
      st.aim_target_deg = rest_world
    end
    return false
  end

  if phase == "idle" then
    st.firing_busy = false
    if not can_ammo then
      local has_empty_snd = fcfg.empty_sound ~= nil and fcfg.empty_sound ~= ""
      if max_volleys > 0 and (st.volleys_fired or 0) >= max_volleys and fcfg.die_when_empty then
        if not st.fire_empty_played and has_empty_snd and play_sound_fn then
          play_sound_fn(a, fcfg.empty_sound, 8)
          st.fire_empty_played = true
        end
        if actor_die_fn then actor_die_fn(a, st) end
        return false
      end
      if not st.fire_empty_played and has_empty_snd and play_sound_fn and pick_target(a, st, fcfg, now) then
        play_sound_fn(a, fcfg.empty_sound, 8)
        st.fire_empty_played = true
      end
      st.fire_had_target = false
      st.fire_detect_until = nil
      st.aim_target_deg = rest_world
      return false
    end
    if fcfg.require_grounded and not grounded then
      return false
    end
    local target = pick_target(a, st, fcfg, now)
    if not target then
      st.fire_had_target = false
      st.fire_detect_until = nil
      st.aim_target_deg = rest_world
      return false
    end
    if not st.fire_had_target then
      st.fire_had_target = true
      if on_detect_fn then on_detect_fn(a, st, now) end
      local detect_ticks = math.max(0, math.floor((tonumber(fcfg.detect_delay_ms) or 0) / 20 + 0.5))
      if detect_ticks > 0 then
        local tx = target.x or 0
        if math.abs(tx - ax) > 1 then
          st.facing = tx >= ax and 1 or -1
          a.facing = st.facing
        end
        local mx, my = M.muzzle_pos(a, st)
        st.fire_target_id = target.id
        st.aim_target_deg = wa.math.atan((target.y or 0) - my, tx - mx) * RAD_TO_DEG
        st.fire_phase = "detect_delay"
        st.fire_detect_until = now + detect_ticks
        st.firing_busy = true
        return fcfg.move_while_firing ~= "continue"
      end
    end
    local slot = select_payload_slot(st, fcfg)
    if not slot then return false end
    local sol = solve_for_slot(a, st, target, slot, fcfg)
    if not sol then
      st.aim_target_deg = wa.math.atan((target.y or 0) - ay, (target.x or 0) - ax) * RAD_TO_DEG
      return false
    end
    -- Face the target so head clamp and mirrored offsets match.
    local tx = target.x or 0
    if math.abs(tx - ax) > 1 then
      st.facing = tx >= ax and 1 or -1
      a.facing = st.facing
    end
    st.fire_slot = slot
    st.fire_solution = sol
    st.fire_target_id = target.id
    st.aim_target_deg = sol.angle_deg
    st.burst_shots_left = math.max(1, math.floor(tonumber(fcfg.burst_count) or 1))
    local windup = math.max(0, math.floor(tonumber(fcfg.windup_ticks) or 0))
    if windup > 0 then
      st.fire_phase = "windup"
      st.fire_windup_until = now + windup
      st.firing_busy = true
      if play_sound_fn then play_sound_fn(a, fcfg.charge_sound, 8) end
      if set_ai_state_fn and st.draw_art and st.draw_art.states and st.draw_art.states.fire then
        set_ai_state_fn(st, "fire", now)
      end
      return fcfg.move_while_firing ~= "continue"
    end
    st.fire_phase = "burst"
    st.fire_next_shot_frame = now
    st.firing_busy = true
    return fcfg.move_while_firing ~= "continue"
  end

  if phase == "detect_delay" then
    st.firing_busy = true
    if fcfg.require_grounded and not grounded then
      st.fire_phase = "idle"
      st.fire_detect_until = nil
      st.fire_had_target = false
      st.firing_busy = false
      return false
    end
    local target = worm_by_id(st.fire_target_id)
    if not (target and valid_target(target, ax, ay, st, fcfg)) then
      target = pick_target(a, st, fcfg, now)
    end
    if not target then
      st.fire_phase = "idle"
      st.fire_detect_until = nil
      st.fire_had_target = false
      st.firing_busy = false
      st.aim_target_deg = rest_world
      return false
    end
    local tx = target.x or 0
    if math.abs(tx - ax) > 1 then
      st.facing = tx >= ax and 1 or -1
      a.facing = st.facing
    end
    st.fire_target_id = target.id
    local mx, my = M.muzzle_pos(a, st)
    st.aim_target_deg = wa.math.atan((target.y or 0) - my, tx - mx) * RAD_TO_DEG
    if now >= (st.fire_detect_until or 0) then
      st.fire_detect_until = nil
      local slot = select_payload_slot(st, fcfg)
      if not slot then
        st.fire_phase = "idle"
        st.firing_busy = false
        return false
      end
      local sol = solve_for_slot(a, st, target, slot, fcfg)
      if not sol then
        st.fire_phase = "idle"
        st.firing_busy = false
        return false
      end
      st.fire_slot = slot
      st.fire_solution = sol
      st.aim_target_deg = sol.angle_deg
      st.burst_shots_left = math.max(1, math.floor(tonumber(fcfg.burst_count) or 1))
      local windup = math.max(0, math.floor(tonumber(fcfg.windup_ticks) or 0))
      if windup > 0 then
        st.fire_phase = "windup"
        st.fire_windup_until = now + windup
        if play_sound_fn then play_sound_fn(a, fcfg.charge_sound, 8) end
        if set_ai_state_fn and st.draw_art and st.draw_art.states and st.draw_art.states.fire then
          set_ai_state_fn(st, "fire", now)
        end
        return fcfg.move_while_firing ~= "continue"
      end
      st.fire_phase = "burst"
      st.fire_next_shot_frame = now
      return fcfg.move_while_firing ~= "continue"
    end
    return fcfg.move_while_firing ~= "continue"
  end

  if phase == "windup" then
    st.firing_busy = true
    if fcfg.require_grounded and not grounded then
      st.fire_phase = "idle"
      st.firing_busy = false
      return false
    end
    local target = worm_by_id(st.fire_target_id)
    local slot = st.fire_slot
    if target and slot and valid_target(target, ax, ay, st, fcfg) then
      local tx = target.x or 0
      if math.abs(tx - ax) > 1 then
        st.facing = tx >= ax and 1 or -1
        a.facing = st.facing
      end
      local sol = solve_for_slot(a, st, target, slot, fcfg)
      if sol then
        st.fire_solution = sol
        st.aim_target_deg = sol.angle_deg
      end
    end
    if now >= (st.fire_windup_until or 0) then
      st.fire_phase = "burst"
      st.fire_next_shot_frame = now
    end
    return fcfg.move_while_firing ~= "continue"
  end

  if phase == "burst" then
    st.firing_busy = true
    if fcfg.require_grounded and not grounded then
      st.fire_phase = "cooldown"
      st.fire_cooldown_until = now + math.max(1, math.floor(tonumber(fcfg.cooldown_ticks) or 90))
      st.firing_busy = false
      return false
    end
    if now >= (st.fire_next_shot_frame or 0) then
      local slot = st.fire_slot
      local sol = st.fire_solution
      local target = worm_by_id(st.fire_target_id)
      if slot and fcfg.reaim_each_shot ~= false then
        if not (target and valid_target(target, ax, ay, st, fcfg)) then
          target = pick_target(a, st, fcfg, now)
        end
        local updated = nil
        if target then
          local tx = target.x or 0
          if math.abs(tx - ax) > 1 then
            st.facing = tx >= ax and 1 or -1
            a.facing = st.facing
          end
          updated = solve_for_slot(a, st, target, slot, fcfg)
        end
        if updated then
          sol = updated
          st.fire_target_id = target.id
          st.fire_solution = sol
          st.aim_target_deg = sol.angle_deg
        else
          st.turn_shots_used = (st.turn_shots_used or 0) + 1
          st.volleys_fired = (st.volleys_fired or 0) + 1
          st.fire_phase = "cooldown"
          st.fire_cooldown_until = now + math.max(0, math.floor(tonumber(fcfg.cooldown_ticks) or 90))
          st.firing_busy = false
          if max_volleys > 0 and (st.volleys_fired or 0) >= max_volleys and fcfg.die_when_empty then
            if actor_die_fn then actor_die_fn(a, st) end
          end
          return false
        end
      end
      local int_ticks = math.max(1, math.floor((tonumber(fcfg.burst_interval_ms) or 120) / 20 + 0.5))
      if slot and sol then
        fire_one_shot(a, st, slot, fcfg, sol)
        if play_sound_fn then play_sound_fn(a, fcfg.fire_sound, 8) end
        st.fire_anim_start = now
        st.fire_anim_until = now + math.max(8, int_ticks)
        if set_ai_state_fn and st.draw_art and st.draw_art.states and st.draw_art.states.fire then
          set_ai_state_fn(st, "fire", now)
        end
      end
      st.burst_shots_left = (st.burst_shots_left or 1) - 1
      if st.burst_shots_left <= 0 then
        st.turn_shots_used = (st.turn_shots_used or 0) + 1
        st.volleys_fired = (st.volleys_fired or 0) + 1
        st.fire_phase = "cooldown"
        st.fire_cooldown_until = now + math.max(0, math.floor(tonumber(fcfg.cooldown_ticks) or 90))
        st.firing_busy = false
        if max_volleys > 0 and (st.volleys_fired or 0) >= max_volleys and fcfg.die_when_empty then
          if actor_die_fn then actor_die_fn(a, st) end
        end
        return false
      end
      st.fire_next_shot_frame = now + int_ticks
    end
    return fcfg.move_while_firing ~= "continue"
  end

  return false
end

return M
