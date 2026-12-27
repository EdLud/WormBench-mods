-- Water Zones rendering (presentation-only; never touches simulation state).
-- Draws 2 tight WA-style wave rows at a 0.75x size ratio right on the
-- waterline, terrain-occluded translucent body & pixel-accurate edge fills
-- inside Band::Worms (occluding worms/objects/wdrown behind solid terrain),
-- a non-occluding back wave in Band::Ground, next-respaw-zone-style wdrown
-- sink animation (10-frame ping-pong at 25 fps), crisp monochrome bubbles
-- drawn in front of the water body, and splash droplets.

local water_theme = require("lib/water_theme")

local M = {}

local WAVE_SPR = "sprites/water_wave.png"
local FILL_SPR = "sprites/water_fill.png"
local GLOB_SPR = "sprites/water_glob.png"
local BUBBLE_SPR = "sprites/water_bubble.png"
local STOCK_SPRITES = { "wdrown", "wfdrown" }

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
    sprites = { WAVE_SPR, FILL_SPR, GLOB_SPR, BUBBLE_SPR },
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
    _wf_list = {},
    _splash_list = {},
    _bar_list = {},
    _bubble_list = {},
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
    _bub_brush = nil,
  }

  local function ensure_brushes()
    if r._fill_back then return end
    local water_z = wa.depth.FRONT + 10
    local occ_terrain = { "terrain" }
    -- Band::Worms layering (higher depth draws further back, lower nearer):
    --   wdrown/wfdrown (+5) -> body & edge fills (+2) -> waterfall (+1) -> front wave (+0) -> bubbles (-2).
    --   Back wave sits in Band::Ground (TERRAIN - 1) so it never occludes worms/objects.
    r._fill_back = wa.draw.brush({ sprite = FILL_SPR, blend = "alpha", depth = water_z + 2, occluded_by = occ_terrain })
    r._fill_wf = wa.draw.brush({ sprite = FILL_SPR, blend = "alpha", depth = water_z + 1, occluded_by = occ_terrain })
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

  local function draw_wave_band(bx1, bx2, by0, by1, y_top, frame_idx, shift, color, view_l, view_r, view_t, view_b, depth, occluded)
    local sx1 = (bx1 < view_l) and view_l or bx1
    local sx2 = (bx2 > view_r) and view_r or bx2
    if sx2 <= sx1 or by1 <= by0 or by1 < view_t or by0 > view_b then return end

    local v0 = clamp01((by0 - y_top) / TILE_H)
    local v1 = clamp01((by1 - y_top) / TILE_H)
    if v1 <= v0 + 1e-4 then return end

    local x = math.floor((sx1 + shift) / TILE_W) * TILE_W - shift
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
              { cx1, by0 },
              { cx2, by0 },
              { cx2, by1 },
              { cx1, by1 },
            },
            uv = { u0, v0, u1, v1 },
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

  local function draw_wave_row(span, y_offset, phase_offset, phase, color, view_l, view_r, view_t, view_b, sea_y, depth, occluded, cam_cx, parallax_factor)
    local y_top = span.y + y_offset
    local bot_limit = math.min(sea_y, (span.max_bot_y or sea_y) + (span.pad_b and BODY_PAD or 0))
    local y_bot = math.min(bot_limit, y_top + TILE_H)
    if y_bot <= y_top or y_bot < view_t or y_top > view_b then return end

    local row_phase = (phase + phase_offset) % 1.0
    if row_phase < 0 then row_phase = row_phase + 1.0 end
    local frame_idx = math.floor(row_phase * WAVE_FRAMES) % WAVE_FRAMES

    local shift = ((row_phase * TILE_W) + (cam_cx * parallax_factor)) % TILE_W
    if shift < 0 then shift = shift + TILE_W end

    local strips = span.strips
    if strips and #strips > 0 then
      if #strips == 1 then
        local st = strips[1]
        local sy0 = math.max(y_top, span.y + st.dy0)
        local sy1 = math.min(y_bot, span.y + st.dy1)
        draw_wave_band(st.x1, st.x2, sy0, sy1, y_top, frame_idx, shift, color, view_l, view_r, view_t, view_b, depth, occluded)
        return
      end
      local ix1 = span.inner_x1
      local ix2 = span.inner_x2
      if span.strips_contiguous and ix1 and ix2 and ix2 > ix1 then
        local mid_y0 = math.max(y_top, span.y + strips[1].dy0)
        local mid_y1 = math.min(y_bot, span.y + strips[#strips].dy1)
        draw_wave_band(ix1, ix2, mid_y0, mid_y1, y_top, frame_idx, shift, color, view_l, view_r, view_t, view_b, depth, occluded)
        for i = 1, #strips do
          local st = strips[i]
          local sy0 = math.max(y_top, span.y + st.dy0)
          local sy1 = math.min(y_bot, span.y + st.dy1)
          if sy1 > sy0 then
            if st.x1 < ix1 then
              draw_wave_band(st.x1, ix1, sy0, sy1, y_top, frame_idx, shift, color, view_l, view_r, view_t, view_b, depth, occluded)
            end
            if st.x2 > ix2 then
              draw_wave_band(ix2, st.x2, sy0, sy1, y_top, frame_idx, shift, color, view_l, view_r, view_t, view_b, depth, occluded)
            end
          end
        end
      else
        for i = 1, #strips do
          local st = strips[i]
          local sy0 = math.max(y_top, span.y + st.dy0)
          local sy1 = math.min(y_bot, span.y + st.dy1)
          if sy1 > sy0 then
            draw_wave_band(st.x1, st.x2, sy0, sy1, y_top, frame_idx, shift, color, view_l, view_r, view_t, view_b, depth, occluded)
          end
        end
      end
      return
    end

    local pad_l = (span.pad_l_px ~= nil) and span.pad_l_px or (span.pad_l and BODY_PAD or 0)
    local pad_r = (span.pad_r_px ~= nil) and span.pad_r_px or (span.pad_r and BODY_PAD or 0)
    draw_wave_band(span.x1 - pad_l, span.x2 + pad_r, y_top, y_bot, y_top, frame_idx, shift, color, view_l, view_r, view_t, view_b, depth, occluded)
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

    local water_z = wa.depth.FRONT + 10
    local back_wave_z = (wa.depth.TERRAIN or wa.depth.BEHIND_TERRAIN) - 1
    local occ_terrain = { "terrain" }
    local theme = r.theme

    -- 1. Back wave row (Band::Ground at TERRAIN - 1, occluded by solid terrain,
    --    never occludes worms or objects).
    local spans = grid.surface_spans
    for i = 1, #spans do
      local sp = spans[i]
      if sp.x2 >= view_l and sp.x1 <= view_r and sp.y >= view_t - 32 and sp.y <= view_b + 32 then
        draw_wave_row(sp, 0, 0.35, phase, theme.wave_back, view_l, view_r, view_t, view_b, sea_y, back_wave_z, occ_terrain, v.cx, 0.04)
      end
    end

    -- 2. Translucent body fills (zero overlap, exact cell bounds) + pixel-accurate
    --    border edge fills (1x1 settled / 2x2 moving) in Band::Worms.
    --    No wa.draw.fx pass is needed: the translucent body naturally tints &
    --    occludes submerged worms, objects, and wdrown without tinting bubbles.
    local rects = grid.body_rects
    local edges = grid.edge_rects
    local body_list = r._body_list
    local bcnt = 0
    local body_col = theme.body
    for i = 1, #rects do
      local rc = rects[i]
      local rx1 = rc.x1
      local rx2 = rc.x2
      local ry1 = rc.y1
      local ry2 = math.min(sea_y, rc.y2)
      if rx2 >= view_l and rx1 <= view_r and ry2 >= view_t and ry1 <= view_b and ry2 > ry1 and bcnt < MAX_BODY_BOXES then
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
    if edges then
      for i = 1, #edges do
        local rc = edges[i]
        local rx1 = rc.x1
        local rx2 = rc.x2
        local ry1 = rc.y1
        local ry2 = math.min(sea_y, rc.y2)
        if rx2 >= view_l and rx1 <= view_r and ry2 >= view_t and ry1 <= view_b and ry2 > ry1 and bcnt < MAX_BODY_BOXES then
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
    if bcnt > 0 then
      r._fill_back:boxes(body_list, bcnt)
    end

    -- 3. Falling waterfall columns (Band::Worms at water_z + 1, terrain-occluded).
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
        wf_list[o + 7] = theme.waterfall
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

    -- 6. Front wave row (Band::Worms at water_z, terrain-occluded),
    --    tightly seated at span.y + 4 below the back wave.
    for i = 1, #spans do
      local sp = spans[i]
      if sp.x2 >= view_l and sp.x1 <= view_r and sp.y >= view_t - 32 and sp.y <= view_b + 32 then
        draw_wave_row(sp, 4, 0.0, phase, theme.wave_front, view_l, view_r, view_t, view_b, sea_y, water_z, occ_terrain, v.cx, -0.04)
      end
    end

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
