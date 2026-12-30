-- Object Phaser: throws a void orb (javelin/standard gravity) that grabs the first
-- actor, oil drum, or mine it hits, precalculates a vertical drop straight down
-- through solid ground onto the floor of the first gap where it fits (or straight
-- into water), plays a dark-void implosion + subterranean dark-beam warp + glitch
-- re-materialization, and releases it there.

local SPR_DIR = "sprites/object_phaser/"
local SND_DIR = "sounds/object_phaser/"

local SPR_ICON = SPR_DIR .. "icon.png"
local SPR_ORB = SPR_DIR .. "orb.png"
local SPR_GLOW = SPR_DIR .. "void_glow.png"
local SPR_VORTEX = SPR_DIR .. "vortex.png"
local SPR_RIPPLE = SPR_DIR .. "ripple_ring.png"
local SPR_BEAM = SPR_DIR .. "dark_beam.png"
local SPR_SPARK = SPR_DIR .. "spark.png"
local SPR_GLITCH = SPR_DIR .. "glitch_bar.png"

local SND_THROW = SND_DIR .. "throw.wav"
local SND_GRAB = SND_DIR .. "grab.wav"
local SND_PHASE = SND_DIR .. "phase.wav"
local SND_EMERGE = SND_DIR .. "emerge.wav"

local STAGE1_END = 28 -- Grab & black-hole implosion
local STAGE2_END = 61 -- Subterranean dark beam travels from start to dest
local STAGE3_END = 86 -- Destination portal opens, object restores at frame 69
local RESTORE_FRAME = 69

local RAY_STEP = 4
local RAY_MIN_DIST = 12

local function argb(a, r, g, b)
  a = math.max(0, math.min(255, math.floor(a + 0.5)))
  r = math.max(0, math.min(255, math.floor(r + 0.5)))
  g = math.max(0, math.min(255, math.floor(g + 0.5)))
  b = math.max(0, math.min(255, math.floor(b + 0.5)))
  return (a << 24) | (r << 16) | (g << 8) | b
end

local function clamp01(t)
  if t < 0 then return 0 elseif t > 1 then return 1 end
  return t
end

local function lerp(a, b, t)
  return a + (b - a) * t
end


local function ease_in_out(t)
  t = clamp01(t)
  if t < 0.5 then return 4 * t * t * t end
  local f = -2 * t + 2
  return 1 - (f * f * f) * 0.5
end

local function rot_quad(cx, cy, half_w, half_h, angle)
  local c, s = math.cos(angle), math.sin(angle)
  local dx1, dy1 = -half_w * c + half_h * s, -half_w * s - half_h * c
  local dx2, dy2 =  half_w * c + half_h * s,  half_w * s - half_h * c
  return {
    { x = cx + dx1, y = cy + dy1 },
    { x = cx + dx2, y = cy + dy2 },
    { x = cx - dx1, y = cy - dy1 },
    { x = cx - dx2, y = cy - dy2 },
  }
end

local function fits_at(target, x, y)
  local ok, res = pcall(function() return target:fits(x, y) end)
  return ok and res == true
end

local function is_solid(x, y)
  if not (wa.land and wa.land.solid) then return false end
  return wa.land.solid(math.floor(x + 0.5), math.floor(y + 0.5)) == true
end

local function safe_get(obj, key, fallback)
  local ok, v = pcall(function() return obj[key] end)
  if ok and v ~= nil then return v end
  return fallback
end

local function safe_set(obj, key, val)
  pcall(function() obj[key] = val end)
end

local function play_sound(x, y, path)
  if wa.sound and wa.sound.play then
    pcall(wa.sound.play, { x = x, y = y }, path)
  end
end

-- Precalculate the first gap straight below `target` where its hitbox fits,
-- floored onto the solid ground beneath that gap (or into the water if none):
-- 1) Ray trace straight down at x = sx until passing through solid ground.
-- 2) Find the first open spot where `not solid` and `target:fits(sx, py)`.
-- 3) Walk downward until the object rests on the floor of that gap.
-- 4) If no floor or fitting gap exists above water, phase into the water anyway.
local function find_phase_destination(target, sx, sy)
  local sz = (wa.world and wa.world.size and wa.world.size()) or { w = 1920, h = 696 }
  local h = sz.h or 696
  local water = wa.world and wa.world.water and wa.world.water() or nil
  local water_cap = water or (h + 64)
  local y_end = water and (water - 4) or (h + 64)

  local entered = false
  local py = sy + RAY_MIN_DIST
  while py <= y_end do
    local solid = is_solid(sx, py)
    if solid then entered = true end
    if entered and not solid and fits_at(target, sx, py) then
      -- Floor the object inside this gap: walk down by RAY_STEP, then 1 px.
      local fy = py
      while fy + RAY_STEP < water_cap and fits_at(target, sx, fy + RAY_STEP) do
        fy = fy + RAY_STEP
      end
      while fy + 1 < water_cap and fits_at(target, sx, fy + 1) do
        fy = fy + 1
      end
      if water and fy + 1 >= water then
        return { x = sx, y = water + 6, into_water = true }
      end
      return { x = sx, y = fy, into_water = false }
    end
    py = py + RAY_STEP
  end

  -- No fitting gap above water -> phase straight into the water anyway.
  return { x = sx, y = (water or h) + 6, into_water = true }
end

local function list_safe(ns)
  if not (ns and ns.all) then return {} end
  local ok, items = pcall(ns.all)
  if ok and type(items) == "table" then return items end
  return {}
end

return {
  defaults = {
    ammo = { round_start = 3 },
    crate = { chance_pct = 10, type = "weapon" },
    after_use = "retreat",
  },

  install = function(ctx)
    local active_phases = {} -- list of phase records
    local phasing_ids = {}   -- target id -> true
    local internal_ids = {}  -- orb / anchor actor ids -> true
    local fizzles = {}       -- visual-only void fizzles on land/water miss

    local function find_target(x0, y0, x1, y1)
      local dx, dy = x1 - x0, y1 - y0
      local dist = math.sqrt(dx * dx + dy * dy)
      local steps = math.max(1, math.ceil(dist / 6))

      local candidates = {}
      local function add_list(items, kind)
        for _, obj in ipairs(items) do
          local id = obj and obj.id
          if id and not internal_ids[id] and not phasing_ids[id] then
            if safe_get(obj, "alive", true) ~= false then
              if kind ~= "actor" or safe_get(obj, "visible", true) ~= false then
                local r = 16
                if kind == "oil" then
                  r = 18
                elseif kind == "mine" then
                  r = 14
                else
                  local aw = safe_get(obj, "width", 28)
                  local ah = safe_get(obj, "height", 28)
                  r = math.max(16, math.min(30, (aw + ah) * 0.35))
                end
                candidates[#candidates + 1] = { obj = obj, kind = kind, r = r }
              end
            end
          end
        end
      end

      add_list(list_safe(wa.oil), "oil")
      add_list(list_safe(wa.mines), "mine")
      add_list(list_safe(wa.actors), "actor")

      local best, best_d2
      for s = 0, steps do
        local t = s / steps
        local px, py = x0 + dx * t, y0 + dy * t
        for _, c in ipairs(candidates) do
          local ox, oy = c.obj.x, c.obj.y
          if ox and oy then
            local ex, ey = ox - px, oy - py
            local d2 = ex * ex + ey * ey
            if d2 <= c.r * c.r and (not best_d2 or d2 < best_d2) then
              best, best_d2 = c, d2
            end
          end
        end
        if best then return best.obj, best.kind end
      end
      return nil, nil
    end

    local function spawn_fizzle(x, y)
      local frame = (wa.world and wa.world.frame and wa.world.frame()) or 0
      fizzles[#fizzles + 1] = { x = x, y = y, born = frame, life = 28 }
    end

    local function start_phase(owner, target, kind)
      local sx, sy = target.x, target.y
      -- Precalculate destination BEFORE the animation starts playing.
      local dest = find_phase_destination(target, sx, sy)

      local orig_gravity = safe_get(target, "gravity", 1)
      local orig_wind = safe_get(target, "wind", 1)
      local orig_hits = (kind == "actor") and safe_get(target, "hits", nil) or nil

      local tid = target.id
      phasing_ids[tid] = true
      safe_set(target, "gravity", 0)
      safe_set(target, "wind", 0)
      if kind == "actor" then
        safe_set(target, "hits", {})
      end
      if target.warp then
        pcall(function() target:warp({ x = sx, y = sy, vx = 0, vy = 0 }) end)
      end

      local radius = (kind == "oil") and 24 or ((kind == "mine") and 18 or 26)
      local rec = {
        target = target,
        tid = tid,
        kind = kind,
        sx = sx, sy = sy,
        dx = dest.x, dy = dest.y,
        cur_x = sx, cur_y = sy,
        prev_x = sx, prev_y = sy,
        into_water = dest.into_water,
        orig_gravity = orig_gravity,
        orig_wind = orig_wind,
        orig_hits = orig_hits,
        radius = radius,
        age = 0,
        restored = false,
        done = false,
      }
      active_phases[#active_phases + 1] = rec

      play_sound(sx, sy, SND_GRAB)

      local anchor = wa.actors.spawn({
        owner = owner,
        sprite = false,
        x = sx, y = sy, vx = 0, vy = 0,
        gravity = 0,
        persist = true,
        grab = false,
        camera = 2,
        body = { shape = "missile", layer = "missile", hits = {}, hit_by = {} },
        on = {
          frame = function(self)
            if rec.done then
              internal_ids[self.id] = nil
              self:remove()
              return
            end
            rec.age = rec.age + 1
            local age = rec.age

            local target_alive = safe_get(target, "alive", true) ~= false

            -- Stage 1 (0..STAGE1_END): hold target at origin during black-hole grab.
            if age < STAGE1_END then
              rec.prev_x, rec.prev_y = rec.cur_x, rec.cur_y
              rec.cur_x, rec.cur_y = rec.sx, rec.sy
              if target_alive and target.warp then
                pcall(function() target:warp({ x = rec.sx, y = rec.sy, vx = 0, vy = 0 }) end)
              end
            elseif age == STAGE1_END then
              play_sound(rec.sx, rec.sy, SND_PHASE)
            end

            -- Stage 2 (STAGE1_END..STAGE2_END): glide anchor AND target smoothly through terrain.
            if age >= STAGE1_END and age <= STAGE2_END then
              local t = ease_in_out((age - STAGE1_END) / (STAGE2_END - STAGE1_END))
              local ax, ay = lerp(rec.sx, rec.dx, t), lerp(rec.sy, rec.dy, t)
              rec.prev_x, rec.prev_y = rec.cur_x, rec.cur_y
              rec.cur_x, rec.cur_y = ax, ay
              if self.warp then
                pcall(function() self:warp({ x = ax, y = ay, vx = 0, vy = 0 }) end)
              end
              if target_alive and target.warp then
                pcall(function() target:warp({ x = ax, y = ay, vx = 0, vy = 0 }) end)
              end
            end

            -- Stage 3 (STAGE2_END..STAGE3_END): hold at destination, then restore physics.
            if age == STAGE2_END then
              play_sound(rec.dx, rec.dy, SND_EMERGE)
            end
            if age > STAGE2_END and age < RESTORE_FRAME then
              rec.prev_x, rec.prev_y = rec.cur_x, rec.cur_y
              rec.cur_x, rec.cur_y = rec.dx, rec.dy
              if target_alive and target.warp then
                pcall(function() target:warp({ x = rec.dx, y = rec.dy, vx = 0, vy = 0 }) end)
              end
            end
            if age == RESTORE_FRAME and not rec.restored then
              rec.restored = true
              rec.prev_x, rec.prev_y = rec.dx, rec.dy
              rec.cur_x, rec.cur_y = rec.dx, rec.dy
              if rec.orig_hits ~= nil then
                safe_set(target, "hits", rec.orig_hits)
              end
              safe_set(target, "gravity", rec.orig_gravity)
              safe_set(target, "wind", rec.orig_wind)
              if target.warp and safe_get(target, "alive", true) ~= false then
                pcall(function()
                  target:warp({
                    x = rec.dx, y = rec.dy,
                    vx = 0, vy = rec.into_water and 2 or 0,
                  })
                end)
              end
              phasing_ids[rec.tid] = nil
            end

            if age >= STAGE3_END then
              if not rec.restored then
                rec.restored = true
                if rec.orig_hits ~= nil then
                  safe_set(target, "hits", rec.orig_hits)
                end
                safe_set(target, "gravity", rec.orig_gravity)
                safe_set(target, "wind", rec.orig_wind)
                phasing_ids[rec.tid] = nil
              end
              rec.done = true
              internal_ids[self.id] = nil
              self:remove()
            end
          end,
        },
      })
      if anchor and anchor.id then
        internal_ids[anchor.id] = true
      end
      return rec, dest
    end

    local function launch_orb(ev)
      local owner = ev.worm
      play_sound(ev.x, ev.y, SND_THROW)
      local orb_rec = {
        x = ev.x, y = ev.y,
        prev_x = ev.x, prev_y = ev.y,
        vx = ev.vx or 0, vy = ev.vy or 0,
        age = 0,
        done = false,
      }
      local orb = wa.actors.spawn({
        owner = owner,
        sprite = false,
        x = ev.x, y = ev.y,
        vx = ev.vx or 0, vy = ev.vy or 0,
        gravity = 1,
        drown = true,
        persist = true,
        grab = false,
        camera = 2,
        body = { shape = "missile", layer = "missile", hits = { land = true }, hit_by = {} },
        on = {
          frame = function(self, frame_ev)
            if orb_rec.done then
              internal_ids[self.id] = nil
              self:remove()
              return
            end
            orb_rec.age = orb_rec.age + 1
            orb_rec.prev_x, orb_rec.prev_y = orb_rec.x, orb_rec.y
            orb_rec.x, orb_rec.y = self.x, self.y
            orb_rec.vx, orb_rec.vy = self.vx or orb_rec.vx, self.vy or orb_rec.vy

            local target, kind = find_target(orb_rec.prev_x, orb_rec.prev_y, orb_rec.x, orb_rec.y)
            if target then
              orb_rec.done = true
              start_phase(owner, target, kind)
              internal_ids[self.id] = nil
              self:remove()
              return
            end

            if (frame_ev and (frame_ev.land or frame_ev.in_water))
              or (self.in_water and self:in_water())
              or orb_rec.age >= 400 then
              orb_rec.done = true
              spawn_fizzle(self.x, self.y)
              play_sound(self.x, self.y, SND_EMERGE)
              internal_ids[self.id] = nil
              self:remove()
            end
          end,
        },
      })
      if orb and orb.id then
        internal_ids[orb.id] = true
        orb_rec.actor = orb
        active_phases[#active_phases + 1] = { is_orb = true, orb = orb_rec }
      end
    end

    wa.weapons.replace({
      name = "Object Phaser",
      copy_from = "stock.bazooka",
      panel_icon = SPR_ICON,
      handling = {
        remember_selection = true,
        ends_turn = true,
      },
      missile = {
        sprite = 0,
        explosion = { power = 0, push_pct = 0, bias = 0 },
      },
      sprites = { SPR_ICON, SPR_ORB, SPR_GLOW, SPR_VORTEX, SPR_RIPPLE, SPR_BEAM, SPR_SPARK, SPR_GLITCH },
      sounds = { SND_THROW, SND_GRAB, SND_PHASE, SND_EMERGE },
      params = { gpu_prefix = SPR_DIR },
      on_fire = launch_orb,
    })

    if wa.on.draw and wa.draw and wa.draw.quad then
      local DEPTH_FRONT = (wa.depth and wa.depth.FRONT) or 0x10000
      local DEPTH_EFFECT = (wa.depth and wa.depth.EFFECTS) or 0xC0000

      local function drand()
        return (wa.draw.random and wa.draw.random()) or 0.5
      end

      -- Presentation-only digital glitch slices: dark void dropout bars + cyan/magenta RGB split pairs.
      local function draw_glitch_slices(x, y, radius, intensity, max_slices)
        if intensity <= 0.04 then return end
        local cap = max_slices or 6
        local count = math.max(1, math.min(cap, math.floor(4 + drand() * (cap - 3))))
        for i = 1, count do
          local ox = (drand() * 2 - 1) * radius * 0.95
          local oy = (drand() * 2 - 1) * radius * 1.15
          local hw = lerp(radius * 0.45, radius * 1.55, drand())
          local hh = lerp(1.5, 5.0, drand())
          local sx, sy = x + ox, y + oy
          if i % 2 == 1 then
            -- Dark void dropout tear.
            wa.draw.quad({
              points = rot_quad(sx, sy, hw, hh, 0),
              sprite = SPR_GLITCH,
              color = argb(215 * intensity, 8, 2, 16),
              blend = "alpha",
              depth = DEPTH_FRONT,
            })
          else
            -- Chromatic aberration cyan/magenta split pair.
            local split = lerp(3.0, 5.5, drand())
            wa.draw.quad({
              points = rot_quad(sx - split, sy, hw * 0.9, hh * 0.85, 0),
              sprite = SPR_GLITCH,
              color = argb(185 * intensity, 0, 240, 255),
              blend = "add",
              depth = DEPTH_FRONT,
            })
            wa.draw.quad({
              points = rot_quad(sx + split, sy, hw * 0.9, hh * 0.85, 0),
              sprite = SPR_GLITCH,
              color = argb(185 * intensity, 255, 40, 216),
              blend = "add",
              depth = DEPTH_FRONT,
            })
          end
        end
      end

      local function draw_portal(x, y, radius, age_f, intensity)
        if intensity <= 0.01 then return end
        -- Wide dark outer glow (alpha darkening halo).
        wa.draw.quad({
          points = rot_quad(x, y, radius * 2.1, radius * 2.1, 0),
          sprite = SPR_GLOW,
          color = argb(215 * intensity, 255, 255, 255),
          blend = "alpha",
          depth = DEPTH_FRONT,
        })
        -- Primary dark accretion swirl.
        wa.draw.quad({
          points = rot_quad(x, y, radius * 1.45, radius * 1.45, -age_f * 0.112),
          sprite = SPR_VORTEX,
          color = argb(240 * intensity, 255, 255, 255),
          blend = "alpha",
          depth = DEPTH_FRONT,
        })
        -- Counter-rotating additive violet photon swirl.
        wa.draw.quad({
          points = rot_quad(x, y, radius * 1.15, radius * 1.15, age_f * 0.168),
          sprite = SPR_VORTEX,
          color = argb(170 * intensity, 210, 120, 255),
          blend = "add",
          depth = DEPTH_FRONT,
        })
        -- Inward-imploding singularity ripple rings (collapse instead of expanding).
        for i = 0, 2 do
          local phase = ((age_f * 0.076 + i / 3) % 1)
          local inv = 1 - phase
          local rr = lerp(radius * 0.28, radius * 2.55, inv * inv)
          local ra = math.sin(phase * math.pi) * 235 * intensity
          wa.draw.quad({
            points = rot_quad(x, y, rr, rr, age_f * 0.064 + i * 2.1),
            sprite = SPR_RIPPLE,
            color = argb(ra, 225, 130, 255),
            blend = "alpha",
            depth = DEPTH_FRONT,
          })
        end
      end

      local function draw_shroud(x, y, radius, darkness)
        if darkness <= 0.01 then return end
        wa.draw.quad({
          points = rot_quad(x, y, radius * 1.55, radius * 1.55, 0),
          sprite = SPR_GLOW,
          color = argb(235 * darkness, 12, 4, 22),
          blend = "alpha",
          depth = DEPTH_FRONT,
        })
        wa.draw.quad({
          points = rot_quad(x, y, radius * 1.05, radius * 1.05, 0),
          sprite = SPR_GLOW,
          color = argb(245 * darkness, 0, 0, 0),
          blend = "alpha",
          depth = DEPTH_FRONT,
        })
      end

      local function draw_implode_motes(x, y, radius, age_f, intensity, seed)
        if intensity <= 0.01 then return end
        local count = 16
        for i = 1, count do
          local ph = ((age_f * 0.06 + i / count) % 1)
          local dist = lerp(radius * 2.7, radius * 0.12, ph * ph)
          local base_a = (i * 2.39996 + seed) + ph * 3.4
          local mx = x + math.cos(base_a) * dist
          local my = y + math.sin(base_a) * dist
          local sz = lerp(8, 3, ph)
          local ma = math.sin(ph * math.pi) * 240 * intensity
          wa.draw.quad({
            points = rot_quad(mx, my, sz, sz, base_a),
            sprite = SPR_SPARK,
            color = argb(ma, 195, 95, 255),
            blend = "add",
            depth = DEPTH_FRONT,
          })
        end
      end

      local function draw_dark_beam(x0, y0, x1, y1, progress, alpha_scale, age_f)
        if not wa.draw.ribbon or alpha_scale <= 0.01 then return end
        local dx, dy = x1 - x0, y1 - y0
        local len = math.sqrt(dx * dx + dy * dy)
        if len < 2 then return end
        local nx, ny = -dy / len, dx / len
        local segs = 14
        local head_t = clamp01(progress)

        local pts_outer, pts_core, pts_t1, pts_t2 = {}, {}, {}, {}
        for i = 0, segs do
          local f = i / segs
          local tt = f * head_t
          local bx = lerp(x0, x1, tt)
          local by = lerp(y0, y1, tt)
          local u = clamp01(f)
          local env = math.sin(f * math.pi)
          local end_fade = math.sqrt(env)
          local a_eff = alpha_scale * end_fade
          local w_outer = lerp(18, 52, env) * (0.85 + 0.15 * math.sin(age_f * 0.28 + f * 6))
          local w_core = lerp(10, 26, env)
          pts_outer[#pts_outer + 1] = { x = bx, y = by, width = w_outer, u = u, color = argb(190 * a_eff, 28, 8, 56) }
          pts_core[#pts_core + 1] = { x = bx, y = by, width = w_core, u = u, color = argb(245 * a_eff, 255, 255, 255) }

          local coil1 = math.sin(f * 10 - age_f * 0.36) * 14 * env
          local coil2 = math.sin(f * 10 - age_f * 0.36 + math.pi) * 14 * env
          pts_t1[#pts_t1 + 1] = { x = bx + nx * coil1, y = by + ny * coil1, width = 9 * env + 2, u = u, color = argb(200 * a_eff, 200, 90, 255) }
          pts_t2[#pts_t2 + 1] = { x = bx + nx * coil2, y = by + ny * coil2, width = 7 * env + 2, u = u, color = argb(185 * a_eff, 130, 60, 255) }
        end

        wa.draw.ribbon({ points = pts_outer, sprite = SPR_GLOW, blend = "alpha", depth = DEPTH_FRONT })
        wa.draw.ribbon({ points = pts_core, sprite = SPR_BEAM, blend = "alpha", depth = DEPTH_FRONT })
        wa.draw.ribbon({ points = pts_t1, sprite = SPR_BEAM, blend = "add", depth = DEPTH_FRONT })
        wa.draw.ribbon({ points = pts_t2, sprite = SPR_BEAM, blend = "add", depth = DEPTH_FRONT })

        -- Racing singularity packet at the beam head.
        local hx, hy = lerp(x0, x1, head_t), lerp(y0, y1, head_t)
        local orb_frame = math.floor(age_f * 0.28) % 8
        wa.draw.quad({
          points = rot_quad(hx, hy, 22, 22, age_f * 0.20),
          sprite = SPR_ORB,
          frame = orb_frame,
          color = argb(250 * alpha_scale, 255, 255, 255),
          blend = "alpha",
          depth = DEPTH_FRONT,
        })
      end

      wa.on.draw(function()
        if #active_phases == 0 and #fizzles == 0 then return end
        local frame = (wa.world and wa.world.frame and wa.world.frame()) or 0
        local frac = (wa.draw.fraction and wa.draw.fraction()) or 0

        local live = {}
        for _, entry in ipairs(active_phases) do
          if entry.is_orb then
            local o = entry.orb
            if not o.done then
              live[#live + 1] = entry
              local px, py = lerp(o.prev_x, o.x, frac), lerp(o.prev_y, o.y, frac)
              local af = o.age + frac
              -- Dark outer halo trailing the flying orb.
              wa.draw.quad({
                points = rot_quad(px, py, 28, 28, 0),
                sprite = SPR_GLOW,
                color = argb(190, 255, 255, 255),
                blend = "alpha",
                depth = DEPTH_EFFECT,
              })
              wa.draw.quad({
                points = rot_quad(px, py, 20, 20, af * 0.096),
                sprite = SPR_ORB,
                frame = math.floor(af * 0.256) % 8,
                color = 0xFFFFFFFF,
                blend = "alpha",
                depth = DEPTH_FRONT,
              })
              if drand() < 0.22 then
                draw_glitch_slices(px, py, 16, 0.55, 2)
              end
            end
          elseif not entry.done then
            live[#live + 1] = entry
            local af = entry.age + frac
            if af < STAGE1_END then
              local t = clamp01(af / STAGE1_END)
              draw_portal(entry.sx, entry.sy, entry.radius * lerp(0.85, 1.35, t), af, clamp01(t * 2.2))
              draw_shroud(entry.sx, entry.sy, entry.radius, clamp01(t * 1.4))
              draw_implode_motes(entry.sx, entry.sy, entry.radius, af, t, entry.tid * 0.37)
              -- Ramp glitch tears sharply as the singularity swallows the object at frame 22.
              draw_glitch_slices(entry.sx, entry.sy, entry.radius * lerp(0.75, 1.3, t), t * t, 7)
            elseif af < STAGE2_END then
              local t = clamp01((af - STAGE1_END) / (STAGE2_END - STAGE1_END))
              local beam_head = ease_in_out(t * 1.15)
              local beam_alpha = 1 - math.max(0, (t - 0.72) / 0.28)
              draw_portal(entry.sx, entry.sy, entry.radius * lerp(1.2, 0.45, t), af, 1 - t * 0.65)
              draw_dark_beam(entry.sx, entry.sy, entry.dx, entry.dy, beam_head, beam_alpha, af)
              -- Shroud and glitch ride directly on the moving object as it phases through terrain.
              local mx = lerp(entry.prev_x, entry.cur_x, frac)
              local my = lerp(entry.prev_y, entry.cur_y, frac)
              draw_shroud(mx, my, entry.radius * 0.9, 0.85)
              draw_glitch_slices(mx, my, entry.radius * 0.95, beam_alpha * 0.8, 4)
              draw_portal(entry.dx, entry.dy, entry.radius * lerp(0.35, 1.15, t), af, t)
            else
              local t = clamp01((af - STAGE2_END) / (STAGE3_END - STAGE2_END))
              local portal_int = clamp01(1 - math.max(0, (t - 0.45) / 0.55))
              draw_portal(entry.dx, entry.dy, entry.radius * lerp(1.25, 0.55, t), af, portal_int)
              if af < 84 then
                local shroud_fade = 1 - clamp01((af - RESTORE_FRAME) / 15)
                draw_shroud(entry.dx, entry.dy, entry.radius, shroud_fade)
              end
              -- Glitch burst peaking around RESTORE_FRAME (48..64) as the object re-materializes.
              if af < 81 then
                local dist_restore = math.abs(af - RESTORE_FRAME)
                local g_int = clamp01(1 - dist_restore / 12.5)
                draw_glitch_slices(entry.dx, entry.dy, entry.radius * 1.2, g_int, 7)
              end
              if af < RESTORE_FRAME then
                draw_implode_motes(entry.dx, entry.dy, entry.radius, af, portal_int, entry.tid * 0.73)
              else
                local ring_t = clamp01((af - RESTORE_FRAME) / 17.5)
                local rr = lerp(entry.radius * 0.4, entry.radius * 2.2, ring_t)
                wa.draw.quad({
                  points = rot_quad(entry.dx, entry.dy, rr, rr, af * 0.08),
                  sprite = SPR_RIPPLE,
                  color = argb((1 - ring_t) * 230, 220, 120, 255),
                  blend = "alpha",
                  depth = DEPTH_FRONT,
                })
              end
            end
          end
        end
        active_phases = live

        if #fizzles > 0 then
          local live_f = {}
          for _, fz in ipairs(fizzles) do
            local age = frame - fz.born + frac
            if age >= 0 and age < fz.life then
              live_f[#live_f + 1] = fz
              local t = age / fz.life
              local r = lerp(34, 6, t)
              wa.draw.quad({
                points = rot_quad(fz.x, fz.y, r, r, -age * 0.16),
                sprite = SPR_VORTEX,
                color = argb((1 - t) * 220, 255, 255, 255),
                blend = "alpha",
                depth = DEPTH_FRONT,
              })
              draw_glitch_slices(fz.x, fz.y, 20 * (1 - t * 0.5), (1 - t) * 0.65, 3)
            end
          end
          fizzles = live_f
        end
      end)
    end
  end,
}
