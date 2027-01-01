-- Water Zones rendering (presentation-only; never touches simulation state).
-- Draws 2 tight WA-style wave rows at a 0.75x size ratio right on the
-- waterline, terrain-occluded translucent body & pixel-accurate edge fills
-- inside Band::Worms (occluding worms/objects/wdrown behind solid terrain),
-- a non-occluding back wave in Band::Ground, next-respaw-zone-style wdrown
-- sink animation (10-frame ping-pong at 25 fps), crisp monochrome bubbles
-- drawn in front of the water body, and splash droplets.

local water_theme = require("lib/water_theme")

local math_floor = math.floor
local math_min = math.min
local math_max = math.max
local math_abs = math.abs

local M = {}

local WAVE_SPR = "sprites/water_wave.png"
local FILL_SPR = "sprites/water_fill.png"
local GLOB_SPR = "sprites/water_glob.png"
local BUBBLE_SPR = "sprites/water_bubble.png"
local CASCADE_SPR = "sprites/water_cascade.png"
local CIRCLE_SPR = "sprites/water_circle.png"
local STOCK_SPRITES = { "wdrown", "wfdrown" }

local CASCADE_FRAMES = 8
local CASCADE_SPEED = 0.42                    -- animation frames per sim frame

-- WA wave texture scaled by 0.75x (2 tight rows right on the waterline).
local SCALE = 0.75
local TILE_W = math.floor(64 * SCALE + 0.5)   -- 48 px
local TILE_H = math.floor(21 * SCALE + 0.5)   -- 16 px
local WAVE_SPEED = 0x7AE / 65536              -- cycles per sim frame
local WAVE_FRAMES = 16
local BODY_PAD = 4                            -- fallback pad for spans without pad_l_px/pad_r_px
local WAVE_BODY_INSET = 16                    -- match TILE_H: zero-overlap butt-joint under wave

-- Exact wdrown animation constants (from next-respaw-zone respawn_points.lua).
local WDROWN_FRAMES = 10
local WDROWN_PERIOD = 2 * (WDROWN_FRAMES - 1) -- 18
local WDROWN_FPS = 25

-- Theme tints are resolved via lib/water_theme.lua (normal WA blue default).
local MAX_BODY_BOXES = 4096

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
    sprites = { WAVE_SPR, FILL_SPR, GLOB_SPR, BUBBLE_SPR, CASCADE_SPR, CIRCLE_SPR },
    wa_sprites = STOCK_SPRITES,
  })
end

function M.new(grid, physics, projectiles, theme)
  theme = theme or water_theme.resolve()
  local r = {
    grid = grid,
    physics = physics,
    projectiles = projectiles,
    theme = theme,
    -- Presentation-only particles (use wa.draw.random() only).
    splashes = {},
    bubbles = {},
    max_splashes = 192,
    max_bubbles = 96,
    -- Reusable flat brush lists (zero per-frame table churn).
    _body_list = {},
    _body_list2 = {},
    _wf_list = {},
    _casc_quads = {},
    _cap_quads = {},
    _circ_boxes = {},
    _miter_lx = {},
    _miter_ly = {},
    _miter_rx = {},
    _miter_ry = {},
    _wb_list = {},
    _wf_wave_list = {},
    _splash_list = {},
    _bar_list = {},
    _bubble_list = {},
    _last_frame = -1,
    -- Reusable single quad spec for partial wave edge tiles (zero table allocs).
    _qpts = { { 0, 0 }, { 0, 0 }, { 0, 0 }, { 0, 0 } },
    _quv = { 0, 0, 1, 1 },
    _qspec = nil,
    -- Lazily created brushes & per-chunk kept handles on first draw call.
    _fill_back = nil,
    _has_keep = false,
    _chunk_kept = {},
    _kept_buf = {},
    _fill_wf = nil,
    _cascade_brush = nil,
    _circle_brush = nil,
    _wave_back_brush = nil,
    _wave_front_brush = nil,
    _glob_front = nil,
    _bar_brush = nil,
    _wdrown_l = nil,
    _wdrown_r = nil,
    _wfdrown_l = nil,
    _wfdrown_r = nil,
    _bub_brush = nil,
  }
  r._qspec = {
    points = r._qpts,
    uv = r._quv,
    sprite = WAVE_SPR,
    frame = 0,
    color = 0,
    blend = "alpha",
    depth = 0,
    occluded_by = nil,
  }

  local function ensure_brushes()
    if r._fill_back then return end
    local water_z = wa.depth.FRONT + 10
    local occ_terrain = { "terrain" }
    -- Band::Worms layering (higher depth draws further back, lower nearer):
    --   wdrown/wfdrown (+5) -> body & edge fills (+2) -> waterfall (+1) -> single wave (+0) -> bubbles (-2).
    r._fill_back = wa.draw.brush({ sprite = FILL_SPR, blend = "alpha", depth = water_z + 2, occluded_by = occ_terrain })
    local ok_keep, has_keep = pcall(function() return r._fill_back.keep ~= nil end)
    r._has_keep = (ok_keep and has_keep == true)
    r._fill_wf = wa.draw.brush({ sprite = FILL_SPR, blend = "alpha", depth = water_z + 1, occluded_by = occ_terrain })
    r._cascade_brush = wa.draw.brush({ sprite = CASCADE_SPR, blend = "alpha", depth = water_z + 1, occluded_by = occ_terrain })
    r._circle_brush = wa.draw.brush({ sprite = CIRCLE_SPR, blend = "alpha", depth = water_z + 1, occluded_by = occ_terrain })
    r._wave_back_brush = wa.draw.brush({ sprite = WAVE_SPR, blend = "alpha", depth = water_z, occluded_by = occ_terrain })
    r._wave_front_brush = wa.draw.brush({ sprite = WAVE_SPR, blend = "alpha", depth = water_z, occluded_by = occ_terrain, uv = { 0, 0, 1, 0.75 } })
    r._glob_front = wa.draw.brush({ sprite = GLOB_SPR, blend = "alpha", depth = wa.depth.FRONT - 1, occluded_by = occ_terrain })
    r._bar_brush = wa.draw.brush({ sprite = FILL_SPR, blend = "alpha", depth = wa.depth.FRONT + 2 })
    -- Stock WA worm sprites face left (-1) unmirrored; mirror UVs horizontally for right (+1).
    -- Drawn behind the translucent water body & front wave so submerged sinking reads naturally.
    r._wdrown_l = wa.draw.brush({ sprite = "wdrown", blend = "alpha", depth = water_z + 5, occluded_by = occ_terrain })
    r._wdrown_r = wa.draw.brush({ sprite = "wdrown", blend = "alpha", depth = water_z + 5, occluded_by = occ_terrain, uv = { 1, 0, 0, 1 } })
    r._wfdrown_l = wa.draw.brush({ sprite = "wfdrown", blend = "alpha", depth = water_z + 5, occluded_by = occ_terrain })
    r._wfdrown_r = wa.draw.brush({ sprite = "wfdrown", blend = "alpha", depth = water_z + 5, occluded_by = occ_terrain, uv = { 1, 0, 0, 1 } })
    r._bub_brush = wa.draw.brush({ sprite = BUBBLE_SPR, blend = "alpha", depth = water_z - 2, occluded_by = occ_terrain })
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

  local function draw_wave_band(bx1, bx2, by0, by1, y_top, frame_idx, shift, color, view_l, view_r, view_t, view_b, depth, occluded, box_list, box_cnt, brush_v1, ext_l, ext_r)
    local sx1 = (bx1 < view_l) and view_l or bx1
    local sx2 = (bx2 > view_r) and view_r or bx2
    if sx2 <= sx1 or by1 <= by0 or by1 < view_t or by0 > view_b then return box_cnt end

    local v0 = (by0 - y_top) / TILE_H
    if v0 < 0 then v0 = 0 elseif v0 > 1 then v0 = 1 end
    local v1 = (by1 - y_top) / TILE_H
    if v1 < 0 then v1 = 0 elseif v1 > 1 then v1 = 1 end
    if v1 <= v0 + 1e-4 then return box_cnt end

    local full_v = (v0 <= 1e-4 and math_abs(v1 - (brush_v1 or 1.0)) <= 1e-3)
    local lim_l = bx1 - (ext_l or 0)
    local lim_r = bx2 + (ext_r or 0)
    local qpts = r._qpts
    local quv = r._quv
    local qspec = r._qspec
    qspec.frame = frame_idx
    qspec.color = color
    qspec.depth = depth
    qspec.occluded_by = occluded

    local x = math_floor((sx1 + shift) / TILE_W) * TILE_W - shift
    while x < sx2 do
      local tx1 = x
      local tx2 = x + TILE_W
      if full_v and tx1 >= lim_l and tx2 <= lim_r and box_cnt < 4096 then
        box_cnt = box_cnt + 1
        local o = (box_cnt - 1) * 7
        box_list[o + 1] = (tx1 + tx2) * 0.5
        box_list[o + 2] = (by0 + by1) * 0.5
        box_list[o + 3] = TILE_W
        box_list[o + 4] = by1 - by0
        box_list[o + 5] = 0
        box_list[o + 6] = frame_idx
        box_list[o + 7] = color
      else
        local cx1 = (tx1 < sx1) and sx1 or tx1
        local cx2 = (tx2 > sx2) and sx2 or tx2
        if cx2 > cx1 then
          local u0 = (cx1 - tx1) / TILE_W
          if u0 < 0 then u0 = 0 elseif u0 > 1 then u0 = 1 end
          local u1 = (cx2 - tx1) / TILE_W
          if u1 < 0 then u1 = 0 elseif u1 > 1 then u1 = 1 end
          if u1 > u0 + 1e-4 then
            if full_v and u0 <= 1e-4 and u1 >= 1.0 - 1e-4 and box_cnt < 4096 then
              box_cnt = box_cnt + 1
              local o = (box_cnt - 1) * 7
              box_list[o + 1] = (cx1 + cx2) * 0.5
              box_list[o + 2] = (by0 + by1) * 0.5
              box_list[o + 3] = cx2 - cx1
              box_list[o + 4] = by1 - by0
              box_list[o + 5] = 0
              box_list[o + 6] = frame_idx
              box_list[o + 7] = color
            else
              qpts[1][1] = cx1; qpts[1][2] = by0
              qpts[2][1] = cx2; qpts[2][2] = by0
              qpts[3][1] = cx2; qpts[3][2] = by1
              qpts[4][1] = cx1; qpts[4][2] = by1
              quv[1] = u0; quv[2] = v0; quv[3] = u1; quv[4] = v1
              wa.draw.quad(qspec)
            end
          end
        end
      end
      x = x + TILE_W
    end
    return box_cnt
  end

  local function draw_wave_row(span, y_offset, phase_offset, phase, color, view_l, view_r, view_t, view_b, sea_y, depth, occluded, cam_cx, parallax_factor, box_list, box_cnt, brush_v1)
    local y_top = span.y + y_offset
    local bot_limit = math_min(sea_y, (span.max_bot_y or sea_y) + (span.pad_b and BODY_PAD or 0))
    if span.floor_occluded then
      bot_limit = math_min(sea_y, math_max(bot_limit, span.y + WAVE_BODY_INSET))
    end
    local y_bot = math_min(bot_limit, y_top + TILE_H)
    if y_bot <= y_top or y_bot < view_t or y_top > view_b then return box_cnt end

    local row_phase = (phase + phase_offset) % 1.0
    if row_phase < 0 then row_phase = row_phase + 1.0 end
    local frame_idx = math_floor(row_phase * WAVE_FRAMES) % WAVE_FRAMES

    local shift = ((row_phase * TILE_W) + (cam_cx * parallax_factor)) % TILE_W
    if shift < 0 then shift = shift + TILE_W end

    local strips = span.strips
    if strips and #strips > 0 then
      if #strips == 1 then
        local st = strips[1]
        local sy0 = math_max(y_top, span.y + st.dy0)
        local sy1 = math_min(y_bot, span.y + st.dy1)
        return draw_wave_band(st.x1, st.x2, sy0, sy1, y_top, frame_idx, shift, color, view_l, view_r, view_t, view_b, depth, occluded, box_list, box_cnt, brush_v1, span.solid_ext_l or 0, span.solid_ext_r or 0)
      end
      local ix1 = span.inner_x1
      local ix2 = span.inner_x2
      if span.strips_contiguous and ix1 and ix2 and ix2 > ix1 then
        local mid_y0 = math_max(y_top, span.y + strips[1].dy0)
        local mid_y1 = math_min(y_bot, span.y + strips[#strips].dy1)
        box_cnt = draw_wave_band(ix1, ix2, mid_y0, mid_y1, y_top, frame_idx, shift, color, view_l, view_r, view_t, view_b, depth, occluded, box_list, box_cnt, brush_v1, 0, 0)
        for i = 1, #strips do
          local st = strips[i]
          local sy0 = math_max(y_top, span.y + st.dy0)
          local sy1 = math_min(y_bot, span.y + st.dy1)
          if sy1 > sy0 then
            if st.x1 < ix1 then
              box_cnt = draw_wave_band(st.x1, ix1, sy0, sy1, y_top, frame_idx, shift, color, view_l, view_r, view_t, view_b, depth, occluded, box_list, box_cnt, brush_v1, 0, 0)
            end
            if st.x2 > ix2 then
              box_cnt = draw_wave_band(ix2, st.x2, sy0, sy1, y_top, frame_idx, shift, color, view_l, view_r, view_t, view_b, depth, occluded, box_list, box_cnt, brush_v1, 0, 0)
            end
          end
        end
      else
        for i = 1, #strips do
          local st = strips[i]
          local sy0 = math_max(y_top, span.y + st.dy0)
          local sy1 = math_min(y_bot, span.y + st.dy1)
          if sy1 > sy0 then
            box_cnt = draw_wave_band(st.x1, st.x2, sy0, sy1, y_top, frame_idx, shift, color, view_l, view_r, view_t, view_b, depth, occluded, box_list, box_cnt, brush_v1, 0, 0)
          end
        end
      end
      return box_cnt
    end

    local pad_l = (span.pad_l_px ~= nil) and span.pad_l_px or (span.pad_l and BODY_PAD or 0)
    local pad_r = (span.pad_r_px ~= nil) and span.pad_r_px or (span.pad_r and BODY_PAD or 0)
    return draw_wave_band(span.x1 - pad_l, span.x2 + pad_r, y_top, y_bot, y_top, frame_idx, shift, color, view_l, view_r, view_t, view_b, depth, occluded, box_list, box_cnt, brush_v1, 0, 0)
  end

  function r:draw()
    local v = wa.world.view()
    if not v or v.w <= 0 or v.h <= 0 then return end
    if not r._wa_theme_checked and r.theme == water_theme.THEMES.normal and wa.world.water_theme then
      local wc = wa.world.water_theme()
      if wc then
        r._wa_theme_checked = true
        r.theme = water_theme.from_wa(wc)
        if wa._wf_water then
          wa._wf_water.theme = r.theme
        end
      end
    end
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

    -- Rebuild dirty chunks progressively (up to 24 visible + up to 8 off-screen)
    -- so even zooming out on a mega-map stays smooth and within the step budget.
    if grid.has_dirty then
      grid:rebuild_geometry(view_l, view_t, view_r, view_b, 8, 24)
    end

    local water_z = wa.depth.FRONT + 10
    local occ_terrain = { "terrain" }
    local theme = r.theme
    local body_col = theme.body
    local wf_col = theme.waterfall
    local casc_frame = math_floor(now * CASCADE_SPEED) % CASCADE_FRAMES
    local math_sqrt = math.sqrt

    local wet_chunks = grid.wet_chunks
    local active_stamp = grid.chunk_active_stamp or 0
    local has_keep = r._has_keep
    local chunk_kept = r._chunk_kept
    local kept_buf = r._kept_buf
    local body_list = r._body_list
    local wb_list = r._wb_list
    local casc_quads = r._casc_quads
    local cap_quads = r._cap_quads
    local circ_boxes = r._circ_boxes
    local mlx = r._miter_lx
    local mly = r._miter_ly
    local mrx = r._miter_rx
    local mry = r._miter_ry

    local wb_cnt = 0
    local bcnt = 0
    local qcnt = 0
    local cap_cnt = 0
    local ccnt = 0

    -- Clear kept handles belonging to chunks that have completely drained.
    if has_keep then
      local g_chunks = grid.chunks
      for cid, entry in pairs(chunk_kept) do
        local ck = g_chunks[cid]
        if (not ck or not ck.has_water) and entry.active then
          entry.handle:clear()
          entry.active = false
          entry.ver = -1
        end
      end
    end

    -- 1-3. Frustum-culled per-chunk rendering with per-chunk brush:keep() so
    --      sleeping chunks stay cached on GPU even when another chunk flows.
    for ci = 1, #wet_chunks do
      local ck = wet_chunks[ci]
      local ck_active = (ck.active_stamp == active_stamp and active_stamp > 0)
      local in_view = (ck.x2 >= view_l and ck.x1 <= view_r and ck.y2 >= view_t and ck.y1 <= view_b)

      -- Translucent body + border edge fills: kept per chunk when sleeping.
      if has_keep and not ck_active then
        local entry = chunk_kept[ck.id]
        local cver = ck.geom_version or 0
        if not entry or not entry.active or entry.ver ~= cver or entry.sea_y ~= sea_y or entry.col ~= body_col then
          local kc = 0
          local rects = ck.body_rects
          for i = 1, #rects do
            local rc = rects[i]
            local ry1 = rc.y1
            local ry2 = (rc.y2 < sea_y) and rc.y2 or sea_y
            if ry2 > ry1 and kc < MAX_BODY_BOXES then
              kc = kc + 1
              local o = (kc - 1) * 7
              local rx1, rx2 = rc.x1, rc.x2
              kept_buf[o + 1] = (rx1 + rx2) * 0.5
              kept_buf[o + 2] = (ry1 + ry2) * 0.5
              kept_buf[o + 3] = rx2 - rx1
              kept_buf[o + 4] = ry2 - ry1
              kept_buf[o + 5] = 0
              kept_buf[o + 6] = 0
              kept_buf[o + 7] = body_col
            end
          end
          local edges = ck.edge_rects
          for i = 1, #edges do
            local rc = edges[i]
            local ry1 = rc.y1
            local ry2 = (rc.y2 < sea_y) and rc.y2 or sea_y
            if ry2 > ry1 and kc < MAX_BODY_BOXES then
              kc = kc + 1
              local o = (kc - 1) * 7
              local rx1, rx2 = rc.x1, rc.x2
              kept_buf[o + 1] = (rx1 + rx2) * 0.5
              kept_buf[o + 2] = (ry1 + ry2) * 0.5
              kept_buf[o + 3] = rx2 - rx1
              kept_buf[o + 4] = ry2 - ry1
              kept_buf[o + 5] = 0
              kept_buf[o + 6] = 0
              kept_buf[o + 7] = body_col
            end
          end
          if kc > 0 then
            if not entry then
              entry = { handle = r._fill_back:keep(), ver = -1, sea_y = -1, col = -1, active = false }
              chunk_kept[ck.id] = entry
            end
            entry.handle:boxes(kept_buf, kc)
            entry.active = true
            entry.ver = cver
            entry.sea_y = sea_y
            entry.col = body_col
          elseif entry then
            if entry.active then entry.handle:clear() end
            entry.active = false
            entry.ver = cver
            entry.sea_y = sea_y
            entry.col = body_col
          end
        end
      else
        if has_keep then
          local entry = chunk_kept[ck.id]
          if entry and entry.active then
            entry.handle:clear()
            entry.active = false
          end
        end
        if in_view then
          local rects = ck.body_rects
          for i = 1, #rects do
            local rc = rects[i]
            local rx1, rx2 = rc.x1, rc.x2
            local ry1 = rc.y1
            local ry2 = (rc.y2 < sea_y) and rc.y2 or sea_y
            if rx2 >= view_l and rx1 <= view_r and ry2 >= view_t and ry1 <= view_b and ry2 > ry1 then
              if bcnt >= MAX_BODY_BOXES then
                r._fill_back:boxes(body_list, bcnt)
                bcnt = 0
              end
              bcnt = bcnt + 1
              local o = (bcnt - 1) * 7
              body_list[o + 1] = (rx1 + rx2) * 0.5
              body_list[o + 2] = (ry1 + ry2) * 0.5
              body_list[o + 3] = rx2 - rx1
              body_list[o + 4] = ry2 - ry1
              body_list[o + 5] = 0
              body_list[o + 6] = 0
              body_list[o + 7] = body_col
            end
          end
          local edges = ck.edge_rects
          for i = 1, #edges do
            local rc = edges[i]
            local rx1, rx2 = rc.x1, rc.x2
            local ry1 = rc.y1
            local ry2 = (rc.y2 < sea_y) and rc.y2 or sea_y
            if rx2 >= view_l and rx1 <= view_r and ry2 >= view_t and ry1 <= view_b and ry2 > ry1 then
              if bcnt >= MAX_BODY_BOXES then
                r._fill_back:boxes(body_list, bcnt)
                bcnt = 0
              end
              bcnt = bcnt + 1
              local o = (bcnt - 1) * 7
              body_list[o + 1] = (rx1 + rx2) * 0.5
              body_list[o + 2] = (ry1 + ry2) * 0.5
              body_list[o + 3] = rx2 - rx1
              body_list[o + 4] = ry2 - ry1
              body_list[o + 5] = 0
              body_list[o + 6] = 0
              body_list[o + 7] = body_col
            end
          end
        end
      end

      if in_view then
        -- Waves
        local spans = ck.surface_spans
        for i = 1, #spans do
          local sp = spans[i]
          if sp.x2 >= view_l and sp.x1 <= view_r and sp.y >= view_t - 32 and sp.y <= view_b + 32 then
            wb_cnt = draw_wave_row(sp, 0, 0.35, phase, theme.wave_front, view_l, view_r, view_t, view_b, sea_y, water_z, occ_terrain, v.cx, 0.04, wb_list, wb_cnt, 1.0)
          end
        end

        -- Mitered cascade ribbons & hemisphere caps (seamless across chunk borders)
        local chains = ck.cascade_chains
        for i = 1, #chains do
          local ch = chains[i]
          local n = ch.n
          if n and n >= 2 and ch.max_x >= view_l and ch.min_x <= view_r and ch.max_y >= view_t and ch.min_y <= view_b then
            local xs = ch.xs
            local ys = ch.ys
            local ws = ch.ws

            local t0x, t0y = ch.head_tx, ch.head_ty
            if not t0x then
              t0x, t0y = 0, 1
              local dx = xs[2] - xs[1]
              local dy = ys[2] - ys[1]
              local len = math_sqrt(dx * dx + dy * dy)
              if len > 1e-4 then
                t0x = dx / len
                t0y = dy / len
              end
            end
            do
              local nx = -t0y
              local ny = t0x
              local hw = ws[1] * 0.5
              mlx[1] = xs[1] + nx * hw
              mly[1] = ys[1] + ny * hw
              mrx[1] = xs[1] - nx * hw
              mry[1] = ys[1] - ny * hw
            end

            for k = 2, n - 1 do
              local dx1 = xs[k] - xs[k - 1]
              local dy1 = ys[k] - ys[k - 1]
              local l1 = math_sqrt(dx1 * dx1 + dy1 * dy1)
              local t1x, t1y = 0, 1
              if l1 > 1e-4 then t1x, t1y = dx1 / l1, dy1 / l1 end

              local dx2 = xs[k + 1] - xs[k]
              local dy2 = ys[k + 1] - ys[k]
              local l2 = math_sqrt(dx2 * dx2 + dy2 * dy2)
              local t2x, t2y = t1x, t1y
              if l2 > 1e-4 then t2x, t2y = dx2 / l2, dy2 / l2 end

              local n1x, n1y = -t1y, t1x
              local n2x, n2y = -t2y, t2x
              local mx = n1x + n2x
              local my = n1y + n2y
              local ml = math_sqrt(mx * mx + my * my)
              local hw = ws[k] * 0.5
              local nx, ny, eff_hw
              if ml > 1e-4 then
                nx = mx / ml
                ny = my / ml
                local dot = nx * n1x + ny * n1y
                if dot < 0.45 then dot = 0.45 end
                local scale = 1.0 / dot
                if scale > 1.5 then scale = 1.5 end
                eff_hw = hw * scale
              else
                nx, ny, eff_hw = n1x, n1y, hw
              end
              mlx[k] = xs[k] + nx * eff_hw
              mly[k] = ys[k] + ny * eff_hw
              mrx[k] = xs[k] - nx * eff_hw
              mry[k] = ys[k] - ny * eff_hw
            end

            local tnx, tny = ch.tail_tx, ch.tail_ty
            if not tnx then
              tnx, tny = t0x, t0y
              local dx = xs[n] - xs[n - 1]
              local dy = ys[n] - ys[n - 1]
              local len = math_sqrt(dx * dx + dy * dy)
              if len > 1e-4 then
                tnx = dx / len
                tny = dy / len
              end
            end
            do
              local nx = -tny
              local ny = tnx
              local hw = ws[n] * 0.5
              mlx[n] = xs[n] + nx * hw
              mly[n] = ys[n] + ny * hw
              mrx[n] = xs[n] - nx * hw
              mry[n] = ys[n] - ny * hw
            end

            for k = 1, n - 1 do
              if qcnt >= MAX_BODY_BOXES then
                r._cascade_brush:quads(casc_quads, qcnt)
                qcnt = 0
              end
              qcnt = qcnt + 1
              local o = (qcnt - 1) * 10
              casc_quads[o + 1] = mlx[k]
              casc_quads[o + 2] = mly[k]
              casc_quads[o + 3] = mrx[k]
              casc_quads[o + 4] = mry[k]
              casc_quads[o + 5] = mrx[k + 1]
              casc_quads[o + 6] = mry[k + 1]
              casc_quads[o + 7] = mlx[k + 1]
              casc_quads[o + 8] = mly[k + 1]
              casc_quads[o + 9] = casc_frame
              casc_quads[o + 10] = wf_col
            end

            if ch.head_cap then
              if cap_cnt >= MAX_BODY_BOXES then
                r._circle_brush:quads(cap_quads, cap_cnt)
                cap_cnt = 0
              end
              local hwc = ws[1] * 0.5
              cap_cnt = cap_cnt + 1
              local o = (cap_cnt - 1) * 10
              cap_quads[o + 1] = mrx[1]
              cap_quads[o + 2] = mry[1]
              cap_quads[o + 3] = mlx[1]
              cap_quads[o + 4] = mly[1]
              cap_quads[o + 5] = mlx[1] - t0x * hwc
              cap_quads[o + 6] = mly[1] - t0y * hwc
              cap_quads[o + 7] = mrx[1] - t0x * hwc
              cap_quads[o + 8] = mry[1] - t0y * hwc
              cap_quads[o + 9] = 1
              cap_quads[o + 10] = wf_col
            end

            if ch.tail_cap then
              if cap_cnt >= MAX_BODY_BOXES then
                r._circle_brush:quads(cap_quads, cap_cnt)
                cap_cnt = 0
              end
              local hwc = ws[n] * 0.5
              cap_cnt = cap_cnt + 1
              local o = (cap_cnt - 1) * 10
              cap_quads[o + 1] = mlx[n]
              cap_quads[o + 2] = mly[n]
              cap_quads[o + 3] = mrx[n]
              cap_quads[o + 4] = mry[n]
              cap_quads[o + 5] = mrx[n] + tnx * hwc
              cap_quads[o + 6] = mry[n] + tny * hwc
              cap_quads[o + 7] = mlx[n] + tnx * hwc
              cap_quads[o + 8] = mly[n] + tny * hwc
              cap_quads[o + 9] = 1
              cap_quads[o + 10] = wf_col
            end
          end
        end

        -- Isolated droplet circles
        local drops = ck.droplet_circles
        for i = 1, #drops do
          local d = drops[i]
          local rad = d.r
          if d.x + rad >= view_l and d.x - rad <= view_r and d.y + rad >= view_t and d.y - rad <= view_b then
            if ccnt >= MAX_BODY_BOXES then
              r._circle_brush:boxes(circ_boxes, ccnt)
              ccnt = 0
            end
            ccnt = ccnt + 1
            local o = (ccnt - 1) * 7
            local diam = rad * 2
            circ_boxes[o + 1] = d.x
            circ_boxes[o + 2] = d.y
            circ_boxes[o + 3] = diam
            circ_boxes[o + 4] = diam
            circ_boxes[o + 5] = 0
            circ_boxes[o + 6] = 0
            circ_boxes[o + 7] = wf_col
          end
        end
      end
    end

    if wb_cnt > 0 then
      r._wave_back_brush:boxes(wb_list, wb_cnt)
    end
    if bcnt > 0 then
      r._fill_back:boxes(body_list, bcnt)
    end
    if qcnt > 0 then
      r._cascade_brush:quads(casc_quads, qcnt)
    end
    if cap_cnt > 0 then
      r._circle_brush:quads(cap_quads, cap_cnt)
    end
    if ccnt > 0 then
      r._circle_brush:boxes(circ_boxes, ccnt)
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

    local bl_bub = r._bubble_list
    local bub_cnt = 0
    local bub_col = theme.bubble or 0xF0D8F0FF
    for i = 1, #r.bubbles do
      local b = r.bubbles[i]
      local bx = b.x + math.sin(b.age * 0.14 + b.sway) * 2.2
      if bx >= view_l and bx <= view_r and b.y >= view_t and b.y <= view_b and bub_cnt < 4096 then
        bub_cnt = bub_cnt + 1
        local o = (bub_cnt - 1) * 7
        bl_bub[o + 1] = bx
        bl_bub[o + 2] = b.y
        bl_bub[o + 3] = 12
        bl_bub[o + 4] = 12
        bl_bub[o + 5] = 0
        bl_bub[o + 6] = b.size_idx - 1
        bl_bub[o + 7] = bub_col
      end
    end
    if bub_cnt > 0 then
      r._bub_brush:boxes(bl_bub, bub_cnt)
    end

    -- 6. Second (front) wave row disabled to avoid alpha overlap;
    --    the single wave row at step 1 renders at water_z using theme.wave_front.
    --[[
    local wfw_list = r._wf_wave_list
    local wfw_cnt = 0
    for i = 1, #spans do
      local sp = spans[i]
      if sp.x2 >= view_l and sp.x1 <= view_r and sp.y >= view_t - 32 and sp.y <= view_b + 32 then
        wfw_cnt = draw_wave_row(sp, 4, 0.0, phase, theme.wave_front, view_l, view_r, view_t, view_b, sea_y, water_z, occ_terrain, v.cx, -0.04, wfw_list, wfw_cnt, 0.75)
      end
    end
    if wfw_cnt > 0 then
      r._wave_front_brush:boxes(wfw_list, wfw_cnt)
    end
    ]]

    -- 7. Flying weapon water globs & splash droplets.
    if projectiles then
      projectiles:draw(r._glob_front, frac, view_l, view_r, view_t, view_b, theme)
    end
    local sl = r._splash_list
    local scnt = 0
    local splash_rgb = theme.splash_rgb or 0x80D0FF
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
        sl[o + 7] = (a << 24) | splash_rgb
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
