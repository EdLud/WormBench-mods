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
    if band == "BEHIND" and d.BEHIND ~= nil then return d.BEHIND end
    if band == "OBJECTS" and d.OBJECTS ~= nil then return d.OBJECTS end
    if band == "EFFECTS" and d.EFFECTS ~= nil then return d.EFFECTS end
    if band == "FRONT" and d.FRONT ~= nil then return d.FRONT end
    if d.FRONT ~= nil then return d.FRONT end
  end
  return 0x10000
end

local function frame_now()
  return (wa and wa.world and wa.world.frame and wa.world.frame()) or 0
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
              rc = math.floor(180 + 75 * math.sin(rad))
              gc = math.floor(180 + 75 * math.sin(rad + 2.0943951))
              bc = math.floor(180 + 75 * math.sin(rad + 4.1887902))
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
                off = math.sin(t * PI) * b_bulge * head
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
  local classified = {}
  local hit_stamp = {}
  local main_seen = {}
  local claimed_mines = {}
  local tick_count = 0

  local function forget_source(key)
    first_frame[key] = nil
    last_tick_frame[key] = nil
    last_seen[key] = nil
    classified[key] = nil
    hit_stamp[key] = nil
    main_seen[key] = nil
  end

  local function gc_stale(now)
    tick_count = tick_count + 1
    if tick_count % 256 ~= 0 then return end
    local k = next(last_seen)
    while k ~= nil do
      local nxt = next(last_seen, k)
      if now - last_seen[k] > 1500 then
        forget_source(k)
      end
      k = nxt
    end
  end

  local function is_missile_allowed(m, now)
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

  local function scan_aura(source_id, mx, my, owner_worm, self_mine_id, now, self_actor_id)
    last_seen[source_id] = now
    gc_stale(now)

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
          if a and a.x ~= nil and a.y ~= nil and a.hit ~= nil and not a.dead and a.solid ~= false and a.visible ~= false and not (self_actor_id ~= nil and a.id == self_actor_id) then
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
      scan_aura(mid, m.x, m.y, nil, nil, now)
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
        scan_aura("mine:" .. tostring(mine_id), found.x, found.y, real_owner, mine_id, frame_now(), a.id)
      end,
    })
  end

  return handle
end

return M
