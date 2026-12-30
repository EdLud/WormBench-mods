-- wfws_scripts.lua: modular gameplay helpers for WormBench 1.0 RC3 (API 5).
--
-- Pure data and functions at load: `wa` is touched only inside public setup
-- calls and callbacks. Zero `pairs()` in simulation code (deterministic lockstep).

local M = {}

local DEFAULT_HALF = 10
local DEFAULT_FORCE = 0.6 * math.sqrt(15)
local PI = 3.141592653589793
local MAX_BEAMS = 64
local BODY_RADIUS = {
  worm = 6,
  mine = 5,
  crate = 9,
  oil = 9,
  actor = 8,
}

local function clamp_num(v, lo, hi, fb)
  local n = tonumber(v)
  if n == nil then return fb end
  if n < lo then return lo end
  if n > hi then return hi end
  return n
end

local function clamp_int(v, lo, hi, fb)
  local n = tonumber(v)
  if n == nil then return fb end
  n = math.floor(n + 0.5)
  if n < lo then return lo end
  if n > hi then return hi end
  return n
end

local function beam_hash01(x)
  local s = math.floor(math.abs(x) * 1000003) % 65521
  s = (s * 48271) % 2147483647
  s = (s * 48271) % 2147483647
  return (s % 20001) / 10000 - 1
end

local function beam_kinks(seed, n, out)
  local vals = out or {}
  local prev = 0
  for i = 1, n do
    local r = beam_hash01(seed + i * 0.6180339887)
    local v = r * 0.58 + prev * 0.42
    if v > 1 then v = 1 elseif v < -1 then v = -1 end
    vals[i] = v
    prev = v
  end
  for i = n + 1, #vals do vals[i] = nil end
  vals[1] = 0
  vals[n] = 0
  return vals
end

-- Additive blending ignores alpha, so fades scale R/G/B and keep alpha at 255.
local function tint_argb(f, r, g, b)
  if f < 0 then f = 0 elseif f > 1 then f = 1 end
  local rr = math.floor(r * f)
  local gg = math.floor(g * f)
  local bb = math.floor(b * f)
  if rr < 0 then rr = 0 elseif rr > 255 then rr = 255 end
  if gg < 0 then gg = 0 elseif gg > 255 then gg = 255 end
  if bb < 0 then bb = 0 elseif bb > 255 then bb = 255 end
  return (255 << 24) | (rr << 16) | (gg << 8) | bb
end

local function resolve_depth(band)
  local d = wa and wa.depth
  if type(band) == "number" then return band end
  if d then
    if band == "BEHIND" then return d.BEHIND or d.OBJECTS or 0xE0000 end
    if band == "OBJECTS" and d.OBJECTS ~= nil then return d.OBJECTS end
    if band == "WORMS" and d.WORMS ~= nil then return d.WORMS end
    if band == "BEHIND_TERRAIN" and d.BEHIND_TERRAIN ~= nil then return d.BEHIND_TERRAIN end
    if band == "EFFECTS" and d.EFFECTS ~= nil then return d.EFFECTS end
    if band == "FRONT" and d.FRONT ~= nil then return d.FRONT end
    if d.FRONT ~= nil then return d.FRONT end
  end
  return 0x10000
end

local function frame_now()
  return (wa and wa.world and wa.world.frame and wa.world.frame()) or 0
end

local function make_stale_gc(last_seen, forget_fn, max_age)
  local tick_count = 0
  local age = max_age or 1500
  return function(now)
    tick_count = tick_count + 1
    if tick_count % 256 ~= 0 then return end
    local k = next(last_seen)
    while k ~= nil do
      local nxt = next(last_seen, k)
      if now - last_seen[k] > age then
        forget_fn(k)
      end
      k = nxt
    end
  end
end

local function turn_worm()
  if not (wa and wa.worms and wa.worms.all) then return nil end
  local all = wa.worms.all()
  if not all then return nil end
  for _, w in ipairs(all) do
    if w.turn then return w end
  end
  return nil
end

local function matching_worm(candidate)
  if type(candidate) ~= "table" and type(candidate) ~= "userdata" then return nil end
  local cid = candidate.id
  if cid == nil or cid == 0 then return nil end
  if not (wa and wa.worms and wa.worms.all) then return nil end
  local all = wa.worms.all()
  if not all then return nil end
  for _, w in ipairs(all) do
    if w.id == cid then return w end
  end
  return nil
end

local function living_worm()
  if not (wa and wa.worms and wa.worms.all) then return nil end
  local all = wa.worms.all()
  if not all then return nil end
  local first
  for _, w in ipairs(all) do
    if w.turn then return w end
    if not first and (w.hp == nil or w.hp > 0) then first = w end
  end
  return first
end

-- Bulldozer-style Minkowski box push: expands a square box (+/- half) around
-- the missile by each body's collision radius (`body_r`) and computes directional
-- knockback impulse (`force`) plus optional vertical lift (`lift`).
local function push_of(mx, my, ox, oy, half, body_r, force, lift)
  if mx == nil or my == nil or ox == nil or oy == nil then return nil end
  local dx, dy = ox - mx, oy - my
  local rx = math.max(0, math.abs(dx) - half)
  local ry = math.max(0, math.abs(dy) - half)
  if rx * rx + ry * ry > body_r * body_r then return nil end
  local d = math.sqrt(dx * dx + dy * dy)
  local vx, vy = 0, -lift
  if d > 1e-6 then
    vx = force * dx / d
    vy = force * dy / d - lift
  end
  return vx, vy
end

local function is_callable(v)
  if type(v) == "function" then return true end
  if (type(v) == "table" or type(v) == "userdata") and type(getmetatable) == "function" then
    local mt = getmetatable(v)
    return type(mt) == "table" and mt.__call ~= nil
  end
  return false
end

local function target_key(prefix, obj, fallback_idx)
  local id = obj and obj.id
  if id ~= nil then
    return prefix .. ":" .. tostring(id)
  end
  return prefix .. ":idx:" .. tostring(fallback_idx)
end

local function make_missile_role_filter(target_mode, role_fn)
  local classified = {}
  local main_seen = {}

  local function forget(id)
    classified[id] = nil
    main_seen[id] = nil
  end

  local function allow(m, now)
    if target_mode == "all" then return true end
    local mid = m.id
    local role = classified[mid]
    if role == nil then
      if role_fn then
        local r = role_fn(mid)
        if r == nil then return false end
        role = (r == "main") and "main" or "bit"
        classified[mid] = role
      elseif m.is_bit ~= nil then
        role = m.is_bit and "bit" or "main"
        classified[mid] = role
      else
        local other_main = false
        local mk = next(main_seen)
        while mk ~= nil do
          if mk ~= mid and (now - main_seen[mk]) <= 1 then
            other_main = true
            break
          end
          mk = next(main_seen, mk)
        end
        role = other_main and "bit" or "main"
        classified[mid] = role
      end
    end
    if role == "main" then
      main_seen[mid] = now
    end
    if target_mode == "main" then return role == "main" end
    return role == "bit"
  end

  return allow, forget
end

-- Contact Aura: per-tick proximity hit & knockback loop modelled after PX's
-- Bulldozer (without terrain digging), supporting worms, mines, crates, oil
-- drums, custom solid actors (magnets, turrets, etc.), optional native contact
-- explosion (`wa.world.explode` / `wa.world.blast`), hit-beam visuals, and
-- placed mines via `handle.attach_mine(x, y, owner)`.
function M.contact_aura(spec)
  if type(spec) ~= "table" then
    error("wfws_scripts.contact_aura: spec must be a table")
  end
  local weapon_id = spec.weapon
  if type(weapon_id) ~= "string" or weapon_id == "" then
    error("wfws_scripts.contact_aura: spec.weapon must be a non-empty string")
  end

  local half = tonumber(spec.radius)
  if half == nil or half < 0 then half = DEFAULT_HALF end
  local damage = math.max(0, math.min(10000, math.floor((tonumber(spec.damage) or 1) + 0.5)))
  local force = tonumber(spec.push)
  if force == nil then force = DEFAULT_FORCE end
  local lift = tonumber(spec.lift) or 0
  local interval = math.max(1, math.floor((tonumber(spec.interval) or 1) + 0.5))
  local cooldown = math.max(0, math.floor((tonumber(spec.hit_cooldown) or 0) + 0.5))

  local target_mode = spec.target or "main"
  if target_mode ~= "main" and target_mode ~= "bit" and target_mode ~= "all" then
    error("wfws_scripts.contact_aura: target must be 'main', 'bit', or 'all'")
  end

  local role_fn = is_callable(spec.role_fn) and spec.role_fn or nil
  local hit_worms = spec.worms ~= false
  local hit_mines = spec.mines ~= false
  local hit_crates = spec.crates ~= false
  local hit_oil = spec.oil ~= false
  local hit_actors = spec.actors ~= false
  local spare_shooter = spec.spare_shooter ~= false
  local only_when_moving = spec.only_when_moving == true
  local hit_kind = (type(spec.kind) == "string" and spec.kind ~= "") and spec.kind or nil
  local on_before_hit = is_callable(spec.on_before_hit) and spec.on_before_hit or nil
  local mine_only = spec.mine_only == true

  local r_worm = tonumber(spec.worm_radius) or BODY_RADIUS.worm
  local r_mine = tonumber(spec.mine_radius) or BODY_RADIUS.mine
  local r_crate = tonumber(spec.crate_radius) or BODY_RADIUS.crate
  local r_oil = tonumber(spec.oil_radius) or BODY_RADIUS.oil
  local r_actor = tonumber(spec.actor_radius) or BODY_RADIUS.actor

  -- Optional native explosion on contact
  local exp_spec = type(spec.explosion) == "table" and spec.explosion or nil
  local exp_mode, exp_at, exp_damage, exp_radius, exp_push_pct, exp_terrain_radius, exp_id, exp_below, exp_skip_hit
  if exp_spec then
    exp_mode = (exp_spec.mode == "blast") and "blast" or "explode"
    exp_at = (exp_spec.at == "source") and "source" or "target"
    exp_damage = clamp_int(exp_spec.damage, 0, 10000, exp_mode == "blast" and 15 or 25)
    exp_radius = clamp_num(exp_spec.radius, 1, 8192, 32)
    exp_push_pct = clamp_int(exp_spec.push_pct, 0, 1000, 100)
    exp_terrain_radius = clamp_int(exp_spec.terrain_radius, 0, 200, 0)
    exp_id = clamp_int(exp_spec.id, 0, 10000, 100)
    exp_below = exp_spec.below ~= false
    exp_skip_hit = exp_spec.skip_direct_hit == true
  end

  -- Optional hit-beam from aura source to struck target
  local beam_spec = type(spec.beam) == "table" and spec.beam or nil
  local b_sprite, b_glow_sprite, b_end_sprite, b_orb_sprite
  local b_path, b_points, b_noise, b_bulge, b_grow, b_hold, b_fade, b_total_life
  local b_core_w, b_glow_w, b_glow_alpha, b_r, b_g, b_b, b_rainbow, b_flicker, b_tip_orb, b_depth_band
  if beam_spec then
    b_sprite = (type(beam_spec.sprite) == "string" and beam_spec.sprite ~= "")
      and beam_spec.sprite or "wf-lib/wfws/sprites/beam.png"
    b_glow_sprite = (type(beam_spec.glow_sprite) == "string" and beam_spec.glow_sprite ~= "")
      and beam_spec.glow_sprite or "wf-lib/wfws/sprites/beam_glow.png"
    b_end_sprite = (type(beam_spec.end_sprite) == "string" and beam_spec.end_sprite ~= "")
      and beam_spec.end_sprite or nil
    b_orb_sprite = (type(beam_spec.orb_sprite) == "string" and beam_spec.orb_sprite ~= "")
      and beam_spec.orb_sprite or "wf-lib/wfws/sprites/beam_orb.png"
    b_path = (beam_spec.path == "straight" or beam_spec.path == "arc" or beam_spec.path == "jagged")
      and beam_spec.path or "jagged"
    b_points = clamp_int(beam_spec.points, 2, 32, 12)
    b_noise = clamp_num(beam_spec.noise, 0, 40, 10)
    b_bulge = clamp_num(beam_spec.bulge, -80, 80, 18)
    b_grow = clamp_int(beam_spec.grow, 0, 20, 2)
    b_hold = clamp_int(beam_spec.hold, 0, 40, 4)
    b_fade = clamp_int(beam_spec.fade, 1, 60, 10)
    b_total_life = b_grow + b_hold + b_fade
    b_core_w = clamp_num(beam_spec.core_w, 1, 30, 5)
    b_glow_w = clamp_num(beam_spec.glow_w, 0, 60, 14)
    b_glow_alpha = clamp_num(beam_spec.glow_alpha, 0, 1, 0.55)
    b_r = clamp_int(beam_spec.r, 0, 255, 90)
    b_g = clamp_int(beam_spec.g, 0, 255, 215)
    b_b = clamp_int(beam_spec.b, 0, 255, 255)
    b_rainbow = beam_spec.rainbow == true
    b_flicker = beam_spec.flicker ~= false
    b_tip_orb = beam_spec.tip_orb ~= false
    b_depth_band = type(beam_spec.depth) == "string" and beam_spec.depth or "FRONT"
  end

  -- Visual beam buffer (pruned on simulation writes only, read-only in draw)
  local active_beams = {}
  local beam_seq = 0

  local function push_hit_beam(x0, y0, x1, y1, now)
    if not beam_spec then return end
    local write_idx = 0
    for i = 1, #active_beams do
      local entry = active_beams[i]
      if (now - entry.born) < b_total_life then
        write_idx = write_idx + 1
        active_beams[write_idx] = entry
      end
    end
    for i = write_idx + 1, #active_beams do
      active_beams[i] = nil
    end
    if #active_beams >= MAX_BEAMS then
      for i = 1, #active_beams - 1 do
        active_beams[i] = active_beams[i + 1]
      end
      active_beams[#active_beams] = nil
    end
    beam_seq = beam_seq + 1
    active_beams[#active_beams + 1] = {
      x0 = x0,
      y0 = y0,
      x1 = x1,
      y1 = y1,
      born = now,
      seed = (beam_seq * 977 + now * 131) % 65521 + 1,
    }
  end

  if beam_spec and wa and wa.on and wa.on.draw then
    local glow_pts, core_pts = {}, {}
    for i = 1, 32 do
      glow_pts[i] = {}
      core_pts[i] = {}
    end
    local rib_spec = { blend = "add", points = {} }
    local orb_quad = { blend = "add", points = { {}, {}, {}, {} }, frame = 0 }
    local kink_buf = {}

    wa.on.draw(function()
      if #active_beams == 0 or not (wa.draw and wa.draw.ribbon) then return end
      local now = frame_now()
      local depth = resolve_depth(b_depth_band)
      local n = b_points

      for bi = 1, #active_beams do
        local b = active_beams[bi]
        local age = now - b.born
        if age >= 0 and age < b_total_life then
          local head = (b_grow <= 0) and 1.0 or math.min(1.0, (age + 1) / b_grow)
          local alpha = (age < b_grow + b_hold)
            and 1.0
            or math.max(0.0, 1.0 - (age - b_grow - b_hold) / b_fade)
          if b_flicker then
            local fl = 0.5 + 0.5 * beam_hash01(b.seed + age * 19)
            alpha = alpha * (0.70 + 0.30 * fl)
          end

          if alpha > 0.001 then
            local rc, gc, bc = b_r, b_g, b_b
            if b_rainbow then
              local rad = (((now * 0.03 + bi * 0.13) % 1) + 1) % 1 * (2 * PI)
              rc = math.floor(180 + 75 * wa.math.sin(rad))
              gc = math.floor(180 + 75 * wa.math.sin(rad + 2.0943951))
              bc = math.floor(180 + 75 * wa.math.sin(rad + 4.1887902))
            end

            local dx = b.x1 - b.x0
            local dy = b.y1 - b.y0
            local dist = math.sqrt(dx * dx + dy * dy)
            local ux = dist > 1e-6 and (dx / dist) or 1
            local uy = dist > 1e-6 and (dy / dist) or 0
            local nx, ny = -uy, ux

            if b_path == "jagged" then
              local step = b_flicker and math.floor(age / 2) or 0
              beam_kinks(b.seed + step * 97, n, kink_buf)
            end

            local hx = b.x0 + dx * head
            local hy = b.y0 + dy * head
            local glow_col = tint_argb(alpha * b_glow_alpha, rc, gc, bc)
            local core_col = tint_argb(alpha, rc, gc, bc)
            local width_scale = (age < b_grow + b_hold) and 1.0 or math.max(0.25, alpha)
            local cw = math.max(0.5, b_core_w * width_scale)
            local gw = math.max(0.5, b_glow_w * width_scale)

            for i = 1, n do
              local t = (i - 1) / (n - 1)
              local px = b.x0 + (hx - b.x0) * t
              local py = b.y0 + (hy - b.y0) * t
              local off = 0
              if b_path == "arc" then
                off = wa.math.sin(t * PI) * b_bulge * head
              elseif b_path == "jagged" then
                off = (kink_buf[i] or 0) * b_noise
              end
              px = px + nx * off
              py = py + ny * off

              local pc = core_pts[i]
              pc.x, pc.y, pc.width, pc.u, pc.color = px, py, cw, t, core_col
              if b_glow_w > 0 then
                local pg = glow_pts[i]
                pg.x, pg.y, pg.width, pg.u, pg.color = px, py, gw, t, glow_col
              end
            end

            local rp = rib_spec.points
            if b_glow_w > 0 then
              rib_spec.sprite = b_glow_sprite
              rib_spec.depth = depth
              for i = 1, n do rp[i] = glow_pts[i] end
              for i = n + 1, #rp do rp[i] = nil end
              pcall(wa.draw.ribbon, rib_spec)
            end

            if b_core_w > 0 then
              rib_spec.sprite = b_sprite
              rib_spec.depth = depth
              for i = 1, n do rp[i] = core_pts[i] end
              for i = n + 1, #rp do rp[i] = nil end
              pcall(wa.draw.ribbon, rib_spec)
            end

            if b_tip_orb and wa.draw.quad and b_orb_sprite then
              local orb_half = math.max(5, cw * 1.4)
              local qp = orb_quad.points
              qp[1].x, qp[1].y = hx - orb_half, hy - orb_half
              qp[2].x, qp[2].y = hx + orb_half, hy - orb_half
              qp[3].x, qp[3].y = hx + orb_half, hy + orb_half
              qp[4].x, qp[4].y = hx - orb_half, hy + orb_half
              orb_quad.sprite = b_orb_sprite
              orb_quad.color = core_col
              orb_quad.depth = depth
              pcall(wa.draw.quad, orb_quad)
            end
          end
        end
      end
    end)
  end

  -- Per-source tracking keyed by deterministic integer m.id or "mine:<id>"
  local first_frame = {}
  local last_tick_frame = {}
  local last_seen = {}
  local hit_stamp = {}
  local prev_pos = {}
  local claimed_mines = {}
  local allow_missile, forget_role = make_missile_role_filter(target_mode, role_fn)

  local function forget_source(key)
    first_frame[key] = nil
    last_tick_frame[key] = nil
    last_seen[key] = nil
    hit_stamp[key] = nil
    prev_pos[key] = nil
    forget_role(key)
  end

  local gc_stale = make_stale_gc(last_seen, forget_source, 1500)

  local function is_missile_allowed(m, now)
    return allow_missile(m, now)
  end

  local function can_hit(cd_map, key, now)
    if cooldown <= 0 or cd_map == nil then return true end
    local prev = cd_map[key]
    return prev == nil or (now - prev) >= cooldown
  end

  local function mark_hit(cd_map, key, now)
    if cooldown > 0 and cd_map ~= nil then
      cd_map[key] = now
    end
  end

  local function trigger_contact_fx(mx, my, tx, ty, blast_owner, now, target_obj, armed_before_hit)
    if exp_spec then
      local bx = (exp_at == "source") and mx or tx
      local by = (exp_at == "source") and my or ty
      if exp_mode == "blast" then
        if wa.world and wa.world.blast then
          if on_before_hit and not armed_before_hit then
            local before_target = (target_obj and (target_obj.hp ~= nil or target_obj.kind == "worm"))
              and target_obj
              or { kind = "worm", id = (target_obj and target_obj.id) or 0 }
            pcall(on_before_hit, before_target)
          end
          local blast_args = {
            owner = blast_owner,
            x = bx,
            y = by,
            damage = exp_damage,
            radius = exp_radius,
            push_pct = exp_push_pct,
            terrain_radius = exp_terrain_radius,
          }
          if hit_kind ~= nil and hit_kind ~= "blast" then
            blast_args.kind = hit_kind
          end
          pcall(wa.world.blast, blast_args)
        end
      else
        if wa.world and wa.world.explode then
          pcall(wa.world.explode, {
            owner = blast_owner,
            x = bx,
            y = by,
            damage = exp_damage,
            id = exp_id,
            below = exp_below,
          })
        end
      end
    end
    if beam_spec then
      push_hit_beam(mx, my, tx, ty, now)
    end
  end

  local function scan_aura(source_id, mx, my, owner_worm, self_mine_id, now, self_actor_id, svx, svy)
    last_seen[source_id] = now
    gc_stale(now)

    if only_when_moving then
      local prev = prev_pos[source_id]
      local is_moving = false
      if prev ~= nil and prev.frame ~= now then
        local dx = mx - prev.x
        local dy = my - prev.y
        if (dx * dx + dy * dy) > 0.01 then
          is_moving = true
        end
      end
      if not is_moving then
        local vx = tonumber(svx) or 0
        local vy = tonumber(svy) or 0
        if (vx * vx + vy * vy) > 0.01 then
          is_moving = true
        end
      end
      if prev == nil then
        prev_pos[source_id] = { x = mx, y = my, frame = now }
      elseif prev.frame ~= now then
        prev.x = mx
        prev.y = my
        prev.frame = now
      end
      if not is_moving then
        return
      end
    end

    if first_frame[source_id] == nil then
      first_frame[source_id] = now
    end
    if interval > 1 and ((now - first_frame[source_id]) % interval) ~= 0 then
      return
    end
    if last_tick_frame[source_id] == now then
      return
    end
    last_tick_frame[source_id] = now

    local cd_map = nil
    if cooldown > 0 then
      cd_map = hit_stamp[source_id]
      if cd_map == nil then
        cd_map = {}
        hit_stamp[source_id] = cd_map
      end
    end

    local shooter = matching_worm(owner_worm) or turn_worm()
    local spare_id = (spare_shooter and shooter and shooter.id ~= nil) and shooter.id or nil
    local blast_owner = (shooter and shooter.hp and shooter.hp > 0) and shooter or "none"

    if hit_worms and wa.worms and wa.worms.all then
      local worms = wa.worms.all()
      if worms then
        for idx, w in ipairs(worms) do
          if w.hp and w.hp > 0 and not (spare_id ~= nil and w.id == spare_id) then
            local key = target_key("w", w, idx)
            if can_hit(cd_map, key, now) then
              local vx, vy = push_of(mx, my, w.x, w.y, half, r_worm, force, lift)
              if vx ~= nil then
                local has_direct = damage > 0 or math.abs(vx) > 1e-6 or math.abs(vy) > 1e-6
                if has_direct or exp_spec or beam_spec then
                  local armed = false
                  if not exp_skip_hit and has_direct then
                    if on_before_hit then
                      pcall(on_before_hit, w)
                      armed = true
                    end
                    local spec_hit = { amount = damage, vx = vx, vy = vy }
                    if hit_kind ~= nil then spec_hit.kind = hit_kind end
                    w:hit(spec_hit)
                  end
                  trigger_contact_fx(mx, my, w.x, w.y, blast_owner, now, w, armed)
                  mark_hit(cd_map, key, now)
                end
              end
            end
          end
        end
      end
    end

    if hit_mines and wa.mines and wa.mines.all then
      local all = wa.mines.all()
      if all then
        for idx, o in ipairs(all) do
          if not (self_mine_id ~= nil and o.id == self_mine_id) then
            local key = target_key("mine", o, idx)
            if can_hit(cd_map, key, now) then
              local vx, vy = push_of(mx, my, o.x, o.y, half, r_mine, force, lift)
              if vx ~= nil then
                if not exp_skip_hit then
                  if on_before_hit then pcall(on_before_hit, o) end
                  o:hit(damage, vx, vy, hit_kind)
                end
                trigger_contact_fx(mx, my, o.x, o.y, blast_owner, now, o, false)
                mark_hit(cd_map, key, now)
              end
            end
          end
        end
      end
    end

    if hit_crates and wa.crates and wa.crates.all then
      local all = wa.crates.all()
      if all then
        for idx, o in ipairs(all) do
          local key = target_key("crate", o, idx)
          if can_hit(cd_map, key, now) then
            local vx, vy = push_of(mx, my, o.x, o.y, half, r_crate, force, lift)
            if vx ~= nil then
              if not exp_skip_hit then
                if on_before_hit then pcall(on_before_hit, o) end
                o:hit(damage, vx, vy, hit_kind)
              end
              trigger_contact_fx(mx, my, o.x, o.y, blast_owner, now, o, false)
              mark_hit(cd_map, key, now)
            end
          end
        end
      end
    end

    if hit_oil and wa.oil and wa.oil.all then
      local all = wa.oil.all()
      if all then
        for idx, o in ipairs(all) do
          local key = target_key("oil", o, idx)
          if can_hit(cd_map, key, now) then
            local vx, vy = push_of(mx, my, o.x, o.y, half, r_oil, force, lift)
            if vx ~= nil then
              if not exp_skip_hit then
                if on_before_hit then pcall(on_before_hit, o) end
                o:hit(damage, vx, vy, hit_kind)
              end
              trigger_contact_fx(mx, my, o.x, o.y, blast_owner, now, o, false)
              mark_hit(cd_map, key, now)
            end
          end
        end
      end
    end

    if hit_actors and wa.actors and wa.actors.all then
      local ok_list, all_actors = pcall(wa.actors.all, { near = { mx, my, half + r_actor + 8 } })
      if not ok_list or type(all_actors) ~= "table" then
        ok_list, all_actors = pcall(wa.actors.all)
      end
      if ok_list and all_actors then
        for idx, a in ipairs(all_actors) do
          if a and a.x ~= nil and a.y ~= nil and a.hit ~= nil and a.alive and a.visible ~= false and not (self_actor_id ~= nil and a.id == self_actor_id) then
            local key = target_key("actor", a, idx)
            if can_hit(cd_map, key, now) then
              local vx, vy = push_of(mx, my, a.x, a.y, half, r_actor, force, lift)
              if vx ~= nil then
                if exp_skip_hit then
                  local ok_hit, did_hit = pcall(a.hit, a, 0, 0, 0, hit_kind)
                  if ok_hit and did_hit ~= false then
                    trigger_contact_fx(mx, my, a.x, a.y, blast_owner, now, a, false)
                    mark_hit(cd_map, key, now)
                  end
                else
                  if on_before_hit then pcall(on_before_hit, a) end
                  local ok_hit, did_hit = pcall(a.hit, a, damage, vx, vy, hit_kind)
                  if ok_hit and did_hit ~= false then
                    trigger_contact_fx(mx, my, a.x, a.y, blast_owner, now, a, false)
                    mark_hit(cd_map, key, now)
                  end
                end
              end
            end
          end
        end
      end
    end
  end

  if not mine_only and wa and wa.on and wa.on.missile_frame then
    wa.on.missile_frame(function(m)
      if m.weapon ~= weapon_id or m.phase ~= "pre" then return end
      local mid = m.id
      if mid == nil or m.x == nil or m.y == nil then return end
      local now = frame_now()
      if not is_missile_allowed(m, now) then return end
      scan_aura(mid, m.x, m.y, nil, nil, now, nil, m.vx, m.vy)
    end, { weapons = { weapon_id }, phase = "pre" })
  end

  local handle = {}
  function handle.attach_mine(px, py, owner)
    if not (wa and wa.actors and wa.actors.spawn and wa.mines and wa.mines.all) then return end
    local mine_id = nil
    local latch_age = 0
    local ax, ay = tonumber(px) or 0, tonumber(py) or 0
    local real_owner = turn_worm() or matching_worm(owner)
    local spawn_owner = real_owner or living_worm() or "none"
    wa.actors.spawn({
      sprite = false,
      visible = false,
      x = 0,
      y = 0,
      gravity = 0,
      persist = true,
      drown = false,
      owner = spawn_owner,
      on = function(a)
        local mines = wa.mines.all()
        local found = nil
        if mine_id == nil then
          local best_d2 = nil
          local max_d2 = 32 * 32
          if mines then
            for _, m in ipairs(mines) do
              if m and m.id ~= nil and claimed_mines[m.id] == nil and m.x ~= nil and m.y ~= nil then
                local dx, dy = m.x - ax, m.y - ay
                local d2 = dx * dx + dy * dy
                if d2 <= max_d2 and (not best_d2 or d2 < best_d2 or (d2 == best_d2 and m.id > found.id)) then
                  best_d2 = d2
                  found = m
                end
              end
            end
          end
          if found and found.id ~= nil then
            mine_id = found.id
            claimed_mines[mine_id] = true
          else
            latch_age = latch_age + 1
            if latch_age > 30 then a:remove() end
            return
          end
        else
          if mines then
            for _, m in ipairs(mines) do
              if m and m.id == mine_id then
                found = m
                break
              end
            end
          end
          if not found then
            claimed_mines[mine_id] = nil
            forget_source("mine:" .. tostring(mine_id))
            a:remove()
            return
          end
        end
        scan_aura("mine:" .. tostring(mine_id), found.x, found.y, real_owner, mine_id, frame_now(), a.id, found.vx, found.vy)
      end,
    })
  end

  function handle.attach_actor(target_actor, owner)
    if not (target_actor and wa and wa.actors and wa.actors.spawn) then return end
    local aid = target_actor.id
    local real_owner = matching_worm(owner) or turn_worm()
    local spawn_owner = real_owner or living_worm() or "none"
    local src_key = "actor:" .. tostring(aid or frame_now())
    wa.actors.spawn({
      sprite = false,
      visible = false,
      x = 0,
      y = 0,
      gravity = 0,
      persist = true,
      drown = false,
      owner = spawn_owner,
      on = function(a)
        if target_actor.alive == false or target_actor.dead == true then
          forget_source(src_key)
          a:remove()
          return
        end
        scan_aura(src_key, target_actor.x, target_actor.y, real_owner, nil, frame_now(), aid, target_actor.vx, target_actor.vy)
      end,
    })
  end

  return handle
end

-- ---- Owner rides weapon & teleport landing -------------------------------
-- Shared lockstep terrain guards (adapted from PX's `tele_landing` 11x11 scan)
-- used on drop/dismount/teleport so worms do not finish buried inside land.
local function worm_by_id(id)
  if id == nil or id == 0 then return nil end
  if not (wa and wa.worms and wa.worms.all) then return nil end
  local all = wa.worms.all()
  if not all then return nil end
  for _, w in ipairs(all) do
    if w.id == id then return w end
  end
  return nil
end

local function worm_dead(w)
  if not w then return true end
  if w.hp ~= nil and w.hp <= 0 then return true end
  local st = w.state
  return st == "dying" or st == "drowning" or st == "dead"
end

local function above_water(y)
  local water = wa and wa.world and wa.world.water and wa.world.water() or nil
  if not water then return true end
  return y < water - 4
end

local function worm_fits_safe(w, x, y, mask_only)
  if not w or not w.fits then return true end
  if mask_only then
    return w:fits(x, y, mask_only)
  end
  return w:fits(x, y)
end

local function find_safe_landing(w, x, y, max_radius)
  if not w then return nil, nil end
  if above_water(y) and worm_fits_safe(w, x, y) then
    return x, y
  end
  local bx, by = math.floor(x), math.floor(y)
  -- PX's tele_landing 11x11 window around the target spot.
  for row = 0, 10 do
    for col = 0, 10 do
      local px = bx - 4 + col
      local py = by - 4 + row
      if above_water(py) and worm_fits_safe(w, px, py) then
        return px, py
      end
    end
  end
  -- Expanding radial fallback using lockstep wa.math trig.
  local cap = max_radius or 96
  local sin_fn = (wa and wa.math and wa.math.sin) or math.sin
  local cos_fn = (wa and wa.math and wa.math.cos) or math.cos
  for r = 8, cap, 4 do
    for step = 0, 15 do
      local rad = step * (PI / 8)
      local px = bx + math.floor(r * cos_fn(rad) + 0.5)
      local py = by + math.floor(r * sin_fn(rad) + 0.5)
      if above_water(py) and worm_fits_safe(w, px, py) then
        return px, py
      end
    end
  end
  return nil, nil
end

function M.owner_ride(opts)
  opts = opts or {}
  local weapon_id = opts.weapon
  local visible = opts.visible ~= false
  local ox = tonumber(opts.offset_x) or 0
  local oy = tonumber(opts.offset_y) or 0
  local terrain_guard = opts.terrain_guard ~= false
  local inherit_velocity = opts.inherit_velocity == true
  local dismount_key = type(opts.dismount_key) == "string" and opts.dismount_key ~= "" and opts.dismount_key
    or (opts.dismount_on_space == true and "space" or nil)
  local role_fn = type(opts.role_fn) == "function" and opts.role_fn or nil
  local is_bit = type(opts.is_bit) == "function" and opts.is_bit or nil
  local DISMOUNT_JUMP_VY = -4.0

  local ride = nil
  local saw_missiles = {}
  local last_end = nil

  local function restore_visible(w, cur)
    if cur and cur.hidden and w then
      pcall(function() w.visible = true end)
    end
  end

  local function end_ride(x, y, release_worm, reason)
    local cur = ride
    if not cur then return false end
    ride = nil
    local w = worm_by_id(cur.worm_id)
    if not w then return false end
    restore_visible(w, cur)
    if worm_dead(w) then return false end

    local bvx = cur.blast_vx ~= nil and cur.blast_vx or (tonumber(w.vx) or 0)
    local bvy = cur.blast_vy ~= nil and cur.blast_vy or (tonumber(w.vy) or 0)

    local tx = tonumber(x) or cur.last_safe_x
    local ty = tonumber(y) or cur.last_safe_y
    if reason == "explode" then
      last_end = { frame = frame_now(), x = tx, y = ty }
    end
    local lx, ly
    if terrain_guard then
      lx, ly = find_safe_landing(w, tx, ty, 96)
      if not lx then
        lx, ly = find_safe_landing(w, cur.last_safe_x, cur.last_safe_y, 96)
      end
      if not lx then
        lx = tx
        ly = above_water(ty) and ty or cur.last_safe_y
        if not worm_fits_safe(w, lx, ly) and wa and wa.land and wa.land.cut then
          pcall(wa.land.cut, { x = lx, y = ly, shape = "circle", radius = 16 })
        end
      end
    else
      lx, ly = tx, ty
    end

    if w.carry then
      w:carry(lx, ly)
    end
    if release_worm ~= false and w.release then
      if reason == "blast" then
        w:release(bvx, bvy, { tumble = true })
      elseif reason == "dismount" then
        if inherit_velocity then
          w:release(cur.last_vx or 0, cur.last_vy or 0)
        else
          w:release(0, DISMOUNT_JUMP_VY)
        end
      elseif inherit_velocity then
        w:release(cur.last_vx or 0, cur.last_vy or 0)
      else
        w:release(0, 0)
      end
    end
    return true
  end

  if wa and wa.on and wa.on.missile_frame and weapon_id then
    wa.on.missile_frame(function(m)
      if not m or m.weapon ~= weapon_id or m.phase ~= "post" then return end
      local mid = m.id
      if mid == nil then return end

      if not ride then
        if saw_missiles[mid] then return end
        if role_fn then
          local r = role_fn(mid)
          if r == nil then return end
          if r == "bit" then
            saw_missiles[mid] = true
            return
          end
        elseif is_bit then
          local b = is_bit(mid)
          if b == nil then return end
          if b == true then
            saw_missiles[mid] = true
            return
          end
        elseif m.is_bit == true then
          saw_missiles[mid] = true
          return
        elseif m.is_bit == nil and last_end ~= nil then
          local now = frame_now()
          if now - last_end.frame <= 8 then
            local dx = (tonumber(m.x) or 0) - last_end.x
            local dy = (tonumber(m.y) or 0) - last_end.y
            if dx * dx + dy * dy <= 4096 then
              saw_missiles[mid] = true
              return
            end
          end
        end
        local w = turn_worm()
        if not w or worm_dead(w) then return end
        if not (w.take and w:take({ turn = "run", fire = false })) then return end
        saw_missiles[mid] = true
        local hidden = false
        if not visible then
          pcall(function() w.visible = false end)
          hidden = true
        end
        local facing = (w.facing ~= nil and w.facing < 0) and -1 or 1
        ride = {
          worm_id = w.id,
          missile_id = mid,
          last_safe_x = tonumber(w.x) or tonumber(m.x) or 0,
          last_safe_y = tonumber(w.y) or tonumber(m.y) or 0,
          last_vx = tonumber(m.vx) or 0,
          last_vy = tonumber(m.vy) or 0,
          facing = facing,
          hidden = hidden,
          space_released = false,
          ticks = 0,
        }
      elseif mid ~= ride.missile_id then
        if role_fn == nil or role_fn(mid) ~= nil then
          saw_missiles[mid] = true
        end
        return
      end

      if not ride or mid ~= ride.missile_id then return end
      local w = worm_by_id(ride.worm_id)
      if not w or worm_dead(w) or w.taken == false then
        end_ride(m.x, m.y, false)
        return
      end

      ride.ticks = ride.ticks + 1
      ride.last_vx = tonumber(m.vx) or 0
      ride.last_vy = tonumber(m.vy) or 0
      if math.abs(ride.last_vx) > 0.05 then
        ride.facing = ride.last_vx < 0 and -1 or 1
      end

      if dismount_key and wa.world and wa.world.keys then
        local keys = wa.world.keys()
        if keys then
          local held = (dismount_key == "digit") and (keys.digit ~= nil) or (keys[dismount_key] and true or false)
          if not held then
            ride.space_released = true
          elseif ride.space_released then
            end_ride((tonumber(m.x) or ride.last_safe_x) + ox * ride.facing, (tonumber(m.y) or ride.last_safe_y) + oy, true, "dismount")
            return
          end
        end
      end

      local mx = tonumber(m.x) or ride.last_safe_x
      local my = tonumber(m.y) or ride.last_safe_y
      local tx = mx + ox * ride.facing
      local ty = my + oy

      if not above_water(ty) then
        if above_water(my) then
          tx, ty = mx, my
        else
          end_ride(ride.last_safe_x, ride.last_safe_y, true)
          return
        end
      end

      if not terrain_guard or worm_fits_safe(w, tx, ty) then
        ride.last_safe_x, ride.last_safe_y = tx, ty
      end
      if w.carry then w:carry(tx, ty) end
    end, { weapons = { weapon_id } })
  end

  if wa and wa.on and wa.on.worm_message and wa.msg and wa.msg.FRAME_FINISH then
    local last_ride_frame = -1
    wa.on.worm_message(function()
      if not ride then return end
      local now = frame_now()
      if now == last_ride_frame then return end
      last_ride_frame = now
      local w = worm_by_id(ride.worm_id)
      if not w or worm_dead(w) or w.taken == false then
        end_ride(ride.last_safe_x, ride.last_safe_y, false)
        return
      end
      if ride.ticks > 0 and wa.missiles and wa.missiles.all then
        local alive = false
        local list = wa.missiles.all()
        if list then
          for _, m in ipairs(list) do
            if m and m.id == ride.missile_id then
              alive = true
              break
            end
          end
        end
        if not alive then
          end_ride(ride.last_safe_x, ride.last_safe_y, true)
        end
      end
    end, { msgs = { wa.msg.FRAME_FINISH } })
  end

  if wa and wa.on then
    if wa.on.turn_end then
      wa.on.turn_end(function()
        if ride then end_ride(ride.last_safe_x, ride.last_safe_y, true) end
      end)
    end
    if wa.on.turn_cleanup then
      wa.on.turn_cleanup(function()
        if ride then end_ride(ride.last_safe_x, ride.last_safe_y, true) end
        saw_missiles = {}
        last_end = nil
      end)
    end
    if wa.on.death then
      wa.on.death(function(ev)
        if ride and ev and ev.victim and ev.victim.id == ride.worm_id then
          end_ride(ride.last_safe_x, ride.last_safe_y, false)
        end
      end)
    end
    if wa.on.hurt then
      wa.on.hurt(function(hit)
        if not ride or not hit or hit.phase ~= "post" then return end
        local w = hit.worm
        if not w or w.id ~= ride.worm_id then return end
        ride.blast_vx = tonumber(w.vx) or 0
        ride.blast_vy = tonumber(w.vy) or 0
        end_ride(w.x, w.y, true, "blast")
      end)
    end
  end

  local handle = {}
  function handle.on_explode(ev)
    if not ride then return false end
    if ev and ev.missile ~= nil and ev.missile ~= ride.missile_id then return false end
    local ex = (ev and tonumber(ev.x)) or ride.last_safe_x
    local ey = (ev and tonumber(ev.y)) or ride.last_safe_y
    return end_ride(ex + ox * ride.facing, ey + oy, true, "explode")
  end
  function handle.dismount()
    if not ride then return false end
    return end_ride(ride.last_safe_x, ride.last_safe_y, true, "dismount")
  end
  function handle.active()
    return ride ~= nil
  end
  return handle
end

function M.owner_teleport(opts)
  opts = opts or {}
  local ox = tonumber(opts.offset_x) or 0
  local oy = tonumber(opts.offset_y) or 0
  local terrain_guard = opts.terrain_guard ~= false
  local is_bit = type(opts.is_bit) == "function" and opts.is_bit or nil

  local handle = {}
  function handle.on_explode(ev)
    if not ev or ev.x == nil or ev.y == nil then return false end
    if is_bit and ev.missile ~= nil and is_bit(ev.missile) then return false end
    local w = matching_worm(ev.worm) or turn_worm()
    if not w or worm_dead(w) then return false end
    local facing = (w.facing ~= nil and w.facing < 0) and -1 or 1
    if ev.vx ~= nil and math.abs(tonumber(ev.vx) or 0) > 0.05 then
      facing = (tonumber(ev.vx) < 0) and -1 or 1
    end
    local tx = (tonumber(ev.x) or 0) + ox * facing
    local ty = (tonumber(ev.y) or 0) + oy
    local lx, ly = tx, ty
    if terrain_guard then
      lx, ly = find_safe_landing(w, tx, ty, 96)
      if not lx and (ox ~= 0 or oy ~= 0) then
        lx, ly = find_safe_landing(w, tonumber(ev.x) or 0, tonumber(ev.y) or 0, 96)
      end
      if not lx then return false end
    end
    if w.warp then
      return w:warp({ x = lx, y = ly })
    end
    return false
  end
  return handle
end

-- Dig Land Every: carves a circular tunnel every N physics frames along
-- matching projectiles (`main`, `bit`, or `all`).
function M.dig_land(spec)
  if type(spec) ~= "table" then
    error("wfws_scripts.dig_land: spec must be a table")
  end
  local weapon_id = spec.weapon
  if type(weapon_id) ~= "string" or weapon_id == "" then
    error("wfws_scripts.dig_land: spec.weapon must be a non-empty string")
  end
  local target_mode = spec.target or "main"
  if target_mode ~= "main" and target_mode ~= "bit" and target_mode ~= "all" then
    error("wfws_scripts.dig_land: target must be 'main', 'bit', or 'all'")
  end
  local radius = clamp_int(spec.radius, 1, 200, 14)
  local every = clamp_int(spec.every, 1, 250, 1)
  local delay = clamp_int(spec.delay, 0, 250, 0)
  local role_fn = is_callable(spec.role_fn) and spec.role_fn or nil

  local alive_ticks = {}
  local last_seen = {}
  local allow_missile, forget_role = make_missile_role_filter(target_mode, role_fn)

  local function forget_id(id)
    alive_ticks[id] = nil
    last_seen[id] = nil
    forget_role(id)
  end

  local gc_stale = make_stale_gc(last_seen, forget_id, 1500)

  if wa and wa.on and wa.on.missile_frame then
    wa.on.missile_frame(function(m)
      if not m or m.weapon ~= weapon_id or m.phase ~= "post" then return end
      local mid = m.id
      if mid == nil or m.x == nil or m.y == nil then return end
      local now = frame_now()
      gc_stale(now)
      last_seen[mid] = now
      if not allow_missile(m, now) then return end
      local ticks = (alive_ticks[mid] or 0) + 1
      alive_ticks[mid] = ticks
      if ticks <= delay or ((ticks - 1 - delay) % every ~= 0) then return end
      if not above_water(m.y) then return end
      if wa.land and wa.land.cut then
        pcall(wa.land.cut, { x = m.x, y = m.y, shape = "circle", radius = radius })
      end
    end, { weapons = { weapon_id }, phase = "post" })
  end

  return {
    forget = function(id)
      if id ~= nil then forget_id(id) end
    end,
  }
end

return M
