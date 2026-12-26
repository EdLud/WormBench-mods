-- Water Zones rendering (presentation-only; never touches simulation state).
-- Draws 2 tight WA-style wave rows at a 0.75x size ratio right on the
-- waterline, terrain-occluded deep body fills, next-respaw-zone-style wdrown
-- sink animation (10-frame ping-pong at 25 fps), rising WA bubbles, splash
-- droplets, and DX9 water tinting via wa.draw.fx (affects = { "objects" }).

local M = {}

local WAVE_SPR = "sprites/water_wave.png"
local FILL_SPR = "sprites/water_fill.png"
local GLOB_SPR = "sprites/water_glob.png"
local STOCK_SPRITES = { "wdrown", "wfdrown", "bubble1", "bubble2", "bubble3", "bubble4" }

-- WA wave texture scaled by 0.75x (2 tight rows right on the waterline).
local SCALE = 0.75
local TILE_W = math.floor(64 * SCALE + 0.5)   -- 48 px
local TILE_H = math.floor(21 * SCALE + 0.5)   -- 16 px
local WAVE_SPEED = 0x7AE / 65536              -- cycles per sim frame
local WAVE_FRAMES = 16
local BODY_PAD = 4                            -- pad into bordering solid land for exact 1px mask edges
local WAVE_BODY_INSET = 6                     -- inset opaque body fill under wave crests so troughs stay clean

-- Exact wdrown animation constants (from next-respaw-zone respawn_points.lua).
local WDROWN_FRAMES = 10
local WDROWN_PERIOD = 2 * (WDROWN_FRAMES - 1) -- 18
local WDROWN_FPS = 25

-- Normal WA blue water colors & DX9 tint.
-- Opaque body matches WA's fill.img behind objects: silky-smooth flat blue with zero seam lines.
local BODY_COLOR = 0xFF183E9E
local WATERFALL_COLOR = 0xE0245CC8
local FX_TINT_COLOR = 0x2864CC
local FX_TINT_STRENGTH = 0.55
local MAX_FX_RECTS = 64

local art_loaded = false

local function clamp01(v)
  if v < 0 then return 0 end
  if v > 1 then return 1 end
  return v
end

local function lerp(a, b, t)
  return a + (b - a) * t
end

function M.load_art()
  if art_loaded then return end
  art_loaded = true
  wa.assets.load({
    sprites = { WAVE_SPR, FILL_SPR, GLOB_SPR },
    wa_sprites = STOCK_SPRITES,
  })
end

function M.new(grid, physics, projectiles)
  local r = {
    grid = grid,
    physics = physics,
    projectiles = projectiles,
    -- Presentation-only particles (use wa.draw.random() only).
    splashes = {},
    bubbles = {},
    max_splashes = 192,
    max_bubbles = 96,
    -- Reusable flat brush lists (zero per-frame table churn).
    _body_list = {},
    _wf_list = {},
    _splash_list = {},
    _bar_list = {},
    _bubble_lists = { {}, {}, {}, {} },
    _last_frame = -1,
    -- Lazily created brushes on first draw call.
    _fill_back = nil,
    _fill_wf = nil,
    _glob_front = nil,
    _bar_brush = nil,
    _wdrown_l = nil,
    _wdrown_r = nil,
    _wfdrown_l = nil,
    _wfdrown_r = nil,
    _bub_brushes = nil,
  }

  local function ensure_brushes()
    if r._fill_back then return end
    r._fill_back = wa.draw.brush({ sprite = FILL_SPR, blend = "alpha", depth = wa.depth.BEHIND_TERRAIN })
    r._fill_wf = wa.draw.brush({ sprite = FILL_SPR, blend = "alpha", depth = wa.depth.BEHIND_TERRAIN })
    r._glob_front = wa.draw.brush({ sprite = GLOB_SPR, blend = "alpha", depth = wa.depth.FRONT - 1, occluded_by = { "terrain" } })
    r._bar_brush = wa.draw.brush({ sprite = FILL_SPR, blend = "alpha", depth = wa.depth.FRONT + 2 })
    -- Stock WA worm sprites face left (-1) unmirrored; mirror UVs horizontally for right (+1).
    -- Drawn in Band::Worms with terrain occlusion so fx_worms tints them underwater and the
    -- pond floor cleanly swallows them as they sink.
    r._wdrown_l = wa.draw.brush({ sprite = "wdrown", blend = "alpha", depth = wa.depth.FRONT, occluded_by = { "terrain" } })
    r._wdrown_r = wa.draw.brush({ sprite = "wdrown", blend = "alpha", depth = wa.depth.FRONT, occluded_by = { "terrain" }, uv = { 1, 0, 0, 1 } })
    r._wfdrown_l = wa.draw.brush({ sprite = "wfdrown", blend = "alpha", depth = wa.depth.FRONT, occluded_by = { "terrain" } })
    r._wfdrown_r = wa.draw.brush({ sprite = "wfdrown", blend = "alpha", depth = wa.depth.FRONT, occluded_by = { "terrain" }, uv = { 1, 0, 0, 1 } })
    r._bub_brushes = {
      wa.draw.brush({ sprite = "bubble1", blend = "alpha", depth = wa.depth.FRONT, occluded_by = { "terrain" } }),
      wa.draw.brush({ sprite = "bubble2", blend = "alpha", depth = wa.depth.FRONT, occluded_by = { "terrain" } }),
      wa.draw.brush({ sprite = "bubble3", blend = "alpha", depth = wa.depth.FRONT, occluded_by = { "terrain" } }),
      wa.draw.brush({ sprite = "bubble4", blend = "alpha", depth = wa.depth.FRONT, occluded_by = { "terrain" } }),
    }
  end

  local function drain_cues()
    -- Pull simulation-generated splash/bubble cues (never mutating sim state).
    local cues = physics:take_cues()
    if not cues then return end
    for i = 1, #cues do
      local c = cues[i]
      if c.kind == "splash" then
        local count = c.count or 8
        local power = c.power or 1.0
        for _ = 1, count do
          if #r.splashes >= r.max_splashes then break end
          local ang = (wa.draw.random() - 0.5) * 2.2
          local spd = (1.5 + wa.draw.random() * 3.5) * power
          r.splashes[#r.splashes + 1] = {
            x = c.x + (wa.draw.random() - 0.5) * 10,
            y = c.y,
            vx = math.sin(ang) * spd,
            vy = -math.abs(math.cos(ang)) * spd * 1.1 - 1.2,
            life = 14 + math.floor(wa.draw.random() * 18),
            age = 0,
            size = 3 + wa.draw.random() * 4,
          }
        end
      elseif c.kind == "bubble" then
        if #r.bubbles < r.max_bubbles then
          r.bubbles[#r.bubbles + 1] = {
            x = c.x + (wa.draw.random() - 0.5) * 6,
            y = c.y,
            vy = -(0.6 + wa.draw.random() * 0.8),
            sway = wa.draw.random() * 6.283,
            surface_y = c.surface_y or 0,
            size_idx = math.floor(wa.draw.random() * 4) + 1,
            age = 0,
            life = 55 + math.floor(wa.draw.random() * 45),
          }
        end
      end
    end
  end

  local function step_particles(dt_frames)
    if dt_frames <= 0 then return end
    local i = 1
    while i <= #r.splashes do
      local p = r.splashes[i]
      p.age = p.age + dt_frames
      if p.age >= p.life then
        r.splashes[i] = r.splashes[#r.splashes]
        r.splashes[#r.splashes] = nil
      else
        p.vy = p.vy + 0.24 * dt_frames
        p.x = p.x + p.vx * dt_frames
        p.y = p.y + p.vy * dt_frames
        i = i + 1
      end
    end
    i = 1
    while i <= #r.bubbles do
      local b = r.bubbles[i]
      b.age = b.age + dt_frames
      b.y = b.y + b.vy * dt_frames
      if b.age >= b.life or b.y <= b.surface_y then
        r.bubbles[i] = r.bubbles[#r.bubbles]
        r.bubbles[#r.bubbles] = nil
      else
        i = i + 1
      end
    end
  end

  local function draw_wave_row(span, y_offset, phase_offset, phase, color, view_l, view_r, view_t, view_b, sea_y, depth, occluded, cam_cx, parallax_factor)
    local y_top = span.y + y_offset
    local bot_limit = math.min(sea_y, (span.max_bot_y or sea_y) + (span.pad_b and BODY_PAD or 0))
    local y_bot = math.min(bot_limit, y_top + TILE_H)
    if y_bot <= y_top or y_bot < view_t or y_top > view_b then return end

    local sx1 = math.max(view_l, span.x1 - (span.pad_l and BODY_PAD or 0))
    local sx2 = math.min(view_r, span.x2 + (span.pad_r and BODY_PAD or 0))
    if sx2 <= sx1 then return end

    local row_phase = (phase + phase_offset) % 1.0
    if row_phase < 0 then row_phase = row_phase + 1.0 end
    local frame_idx = math.floor(row_phase * WAVE_FRAMES) % WAVE_FRAMES

    local shift = ((row_phase * TILE_W) + (cam_cx * parallax_factor)) % TILE_W
    if shift < 0 then shift = shift + TILE_W end

    local v_bot = clamp01((y_bot - y_top) / TILE_H)
    if v_bot <= 1e-4 then return end

    local start_x = math.floor((sx1 + shift) / TILE_W) * TILE_W - shift
    local x = start_x
    while x < sx2 do
      local tx1 = x
      local tx2 = x + TILE_W
      local cx1 = (tx1 < sx1) and sx1 or tx1
      local cx2 = (tx2 > sx2) and sx2 or tx2
      if cx2 > cx1 then
        local u0 = clamp01((cx1 - tx1) / TILE_W)
        local u1 = clamp01((cx2 - tx1) / TILE_W)
        if u1 > u0 + 1e-4 then
          wa.draw.quad({
            points = {
              { cx1, y_top },
              { cx2, y_top },
              { cx2, y_bot },
              { cx1, y_bot },
            },
            uv = { u0, 0, u1, v_bot },
            sprite = WAVE_SPR,
            frame = frame_idx,
            color = color,
            blend = "alpha",
            depth = depth,
            occluded_by = occluded,
          })
        end
      end
      x = x + TILE_W
    end
  end

  function r:draw()
    local v = wa.world.view()
    if not v or v.w <= 0 or v.h <= 0 then return end
    ensure_brushes()
    drain_cues()

    local frac = wa.draw.fraction()
    local now = wa.world.frame() + frac
    local dt = (r._last_frame < 0) and 1.0 or math.max(0, math.min(4, now - r._last_frame))
    r._last_frame = now
    step_particles(dt)

    local zoom = (v.zoom and v.zoom > 0) and v.zoom or 1
    local hw = v.w / zoom / 2
    local hh = v.h / zoom / 2
    local view_l = v.cx - hw - 16
    local view_r = v.cx + hw + 16
    local view_t = v.cy - hh - 32
    local view_b = v.cy + hh + 32
    local sea_y = wa.world.water()
    local phase = (now * WAVE_SPEED) % 1.0

    local back_depth = wa.depth.BEHIND_TERRAIN
    local front_depth = wa.depth.FRONT - 1
    local front_occ = { "terrain" }

    -- 1. Single back wave row (Band::Back, top edge strictly capped at span.y).
    local spans = grid.surface_spans
    for i = 1, #spans do
      local sp = spans[i]
      if sp.x2 >= view_l and sp.x1 <= view_r and sp.y >= view_t - 32 and sp.y <= view_b + 32 then
        draw_wave_row(sp, 0, 0.35, phase, 0xE8C8DEFF, view_l, view_r, view_t, view_b, sea_y, back_depth, nil, v.cx, 0.04)
      end
    end

    -- 2. Merged maximal deep water body fills: opaque, zero vertical overlap,
    --    padded strictly into bordering solid rock for exact 1px terrain mask edges.
    local rects = grid.body_rects
    local body_list = r._body_list
    local bcnt = 0
    local fx_count = 0
    local can_fx = (wa.draw.fx ~= nil)
    for i = 1, #rects do
      local rc = rects[i]
      local rx1 = rc.x1 - (rc.pad_l and BODY_PAD or 0)
      local rx2 = rc.x2 + (rc.pad_r and BODY_PAD or 0)
      local ry1 = rc.y1 + (rc.has_wave and WAVE_BODY_INSET or 0)
      local ry2 = math.min(sea_y, rc.y2 + (rc.pad_b and BODY_PAD or 0))
      if rx2 >= view_l and rx1 <= view_r and ry2 >= view_t and ry1 <= view_b and ry2 > ry1 then
        if bcnt < 4096 then
          bcnt = bcnt + 1
          local o = (bcnt - 1) * 7
          body_list[o + 1] = (rx1 + rx2) * 0.5
          body_list[o + 2] = (ry1 + ry2) * 0.5
          body_list[o + 3] = rx2 - rx1
          body_list[o + 4] = ry2 - ry1
          body_list[o + 5] = 0
          body_list[o + 6] = 0
          body_list[o + 7] = BODY_COLOR
        end
        -- 3. DX9 tint over submerged WA objects & Band::Worms sprites (not front wave).
        if can_fx and fx_count < MAX_FX_RECTS then
          local fx1 = math.max(view_l, rc.x1)
          local fx2 = math.min(view_r, rc.x2)
          local fy1 = math.max(view_t, rc.y1 + (rc.has_wave and 4 or 0))
          local fy2 = math.min(math.min(view_b, sea_y), rc.y2)
          if fx2 > fx1 and fy2 > fy1 then
            fx_count = fx_count + 1
            wa.draw.fx({
              kind = "tint",
              color = FX_TINT_COLOR,
              strength = FX_TINT_STRENGTH,
              affects = { "objects" },
              x = (fx1 + fx2) * 0.5,
              y = (fy1 + fy2) * 0.5,
              width = fx2 - fx1,
              height = fy2 - fy1,
            })
          end
        end
      end
    end
    if bcnt > 0 then
      r._fill_back:boxes(body_list, bcnt)
    end

    -- 4. Falling waterfall columns (Band::Back, terrain-occluded, exact width with zero rungs).
    local wfs = grid.waterfall_rects
    local wf_list = r._wf_list
    local wcnt = 0
    for i = 1, #wfs do
      local wf = wfs[i]
      if wf.x2 >= view_l and wf.x1 <= view_r and wf.y2 >= view_t and wf.y1 <= view_b and wcnt < 4096 then
        wcnt = wcnt + 1
        local o = (wcnt - 1) * 7
        local w_px = (wf.x2 - wf.x1) * (0.55 + 0.45 * (wf.lvl or 8) / grid.MAX_LVL)
        local cx = (wf.x1 + wf.x2) * 0.5 + math.sin(now * 0.35 + i) * 0.4
        wf_list[o + 1] = cx
        wf_list[o + 2] = (wf.y1 + wf.y2) * 0.5
        wf_list[o + 3] = math.min(wf.x2 - wf.x1, w_px)
        wf_list[o + 4] = wf.y2 - wf.y1
        wf_list[o + 5] = 0
        wf_list[o + 6] = 0
        wf_list[o + 7] = WATERFALL_COLOR
      end
    end
    if wcnt > 0 then
      r._fill_wf:boxes(wf_list, wcnt)
    end

    -- 5. Band::Worms: wdrown/wfdrown sink actors (exact next-respaw-zone ping-pong) & bubbles.
    local drowning = physics.drowning
    for i = 1, #drowning do
      local d = drowning[i]
      if not d.done then
        local px = lerp(d.prev_x, d.x, frac)
        local py = lerp(d.prev_y, d.y, frac)
        if px >= view_l - 48 and px <= view_r + 48 and py >= view_t - 48 and py <= view_b + 48 then
          local brush
          local frame
          if d.frozen then
            brush = (d.facing > 0) and r._wfdrown_r or r._wfdrown_l
            frame = 0
          else
            brush = (d.facing > 0) and r._wdrown_r or r._wdrown_l
            local step = math.floor((d.age + frac) * WDROWN_FPS / 50) % WDROWN_PERIOD
            frame = (step < WDROWN_FRAMES) and step or (WDROWN_PERIOD - step)
          end
          local bw = brush.width or 60
          local bh = brush.height or 60
          local fade_left = (d.max_age or 55) - d.age
          local alpha = (fade_left < 12) and math.max(0, math.min(255, math.floor(fade_left / 12 * 255))) or 255
          local col = (alpha << 24) | 0xFFFFFF
          brush:box(px, py, bw, bh, 0, frame, col)
        end
      end
    end

    local b_lists = r._bubble_lists
    local b_counts = { 0, 0, 0, 0 }
    for i = 1, #r.bubbles do
      local b = r.bubbles[i]
      local bx = b.x + math.sin(b.age * 0.14 + b.sway) * 2.2
      if bx >= view_l and bx <= view_r and b.y >= view_t and b.y <= view_b then
        local k = b.size_idx
        local n = b_counts[k] + 1
        b_counts[k] = n
        local o = (n - 1) * 7
        local br = r._bub_brushes[k]
        local bl = b_lists[k]
        bl[o + 1] = bx
        bl[o + 2] = b.y
        bl[o + 3] = br.width or 8
        bl[o + 4] = br.height or 8
        bl[o + 5] = 0
        bl[o + 6] = 0
        bl[o + 7] = 0xE8FFFFFF
      end
    end
    for k = 1, 4 do
      if b_counts[k] > 0 then
        r._bub_brushes[k]:boxes(b_lists[k], b_counts[k])
      end
    end

    -- 6. Single front wave row (Band::Front, depth = FRONT - 1, occluded_by = { "terrain" }),
    --    tightly seated at span.y + 4 below the back wave. Never double-tinted by fx_worms.
    for i = 1, #spans do
      local sp = spans[i]
      if sp.x2 >= view_l and sp.x1 <= view_r and sp.y >= view_t - 32 and sp.y <= view_b + 32 then
        draw_wave_row(sp, 4, 0.0, phase, 0xFFFFFFFF, view_l, view_r, view_t, view_b, sea_y, front_depth, front_occ, v.cx, -0.04)
      end
    end

    -- 7. Flying weapon water globs & splash droplets.
    if projectiles then
      projectiles:draw(r._glob_front, frac, view_l, view_r, view_t, view_b)
    end
    local sl = r._splash_list
    local scnt = 0
    for i = 1, #r.splashes do
      local p = r.splashes[i]
      if p.x >= view_l and p.x <= view_r and p.y >= view_t and p.y <= view_b and scnt < 4096 then
        scnt = scnt + 1
        local o = (scnt - 1) * 7
        local a = math.max(0, math.min(255, math.floor((1.0 - p.age / p.life) * 235)))
        sl[o + 1] = p.x
        sl[o + 2] = p.y
        sl[o + 3] = p.size
        sl[o + 4] = p.size
        sl[o + 5] = 0
        sl[o + 6] = 0
        sl[o + 7] = (a << 24) | 0xA0DCFF
      end
    end
    if scnt > 0 then
      r._glob_front:boxes(sl, scnt)
    end

    -- 8. Breath meters for submerged worms that haven't drowned yet.
    local breath = physics.breath
    if breath and next(breath) ~= nil and wa.worms and wa.worms.all then
      local bl = r._bar_list
      local bcnt = 0
      local max_b = physics.MAX_BREATH or 300
      local worms = wa.worms.all()
      for i = 1, #worms do
        local w = worms[i]
        local b = w and breath[w.id]
        if b and w.visible ~= false and bcnt + 3 <= 256 then
          local wx, wy = w.x, w.y - 17
          if wx >= view_l and wx <= view_r and wy >= view_t and wy <= view_b then
            local bf = math.max(0, math.min(1, b / max_b))
            local fw = math.max(1, 22 * bf)
            local fill_col
            if bf > 0.5 then
              fill_col = 0xFF40D8FF
            elseif bf > 0.25 then
              fill_col = 0xFFFFC830
            else
              fill_col = (math.floor(now * 0.25) % 2 == 0) and 0xFFFF3838 or 0xFFFF8888
            end
            -- Outer dark border (24x6)
            local o = bcnt * 7
            bl[o + 1] = wx; bl[o + 2] = wy; bl[o + 3] = 24; bl[o + 4] = 6; bl[o + 5] = 0; bl[o + 6] = 0; bl[o + 7] = 0xD8081020
            -- Inner dark track (22x4)
            o = o + 7
            bl[o + 1] = wx; bl[o + 2] = wy; bl[o + 3] = 22; bl[o + 4] = 4; bl[o + 5] = 0; bl[o + 6] = 0; bl[o + 7] = 0xD814243A
            -- Remaining breath fill
            o = o + 7
            bl[o + 1] = wx - 11 + fw * 0.5; bl[o + 2] = wy; bl[o + 3] = fw; bl[o + 4] = 4; bl[o + 5] = 0; bl[o + 6] = 0; bl[o + 7] = fill_col
            bcnt = bcnt + 3
          end
        end
      end
      if bcnt > 0 then
        r._bar_brush:boxes(bl, bcnt)
      end
    end
  end

  return r
end

return M
