-- Gravity Columns + Symmetric Span Relaxation fluid grid.
-- Pure deterministic integer simulation on flat 1D arrays (zero per-cell tables,
-- zero math.random, zero unordered iteration). Settled pools sleep at 0 CPU cost.

local M = {}

local CELL = 8
local CHUNK_SHIFT = 5
local CHUNK_SIZE = 32    -- 32x32 cells = 256x256 px spatial chunks
local MAX_LVL = 16       -- 1 unit = 0.5 px in an 8x8 cell
local MIN_DRAW_LVL = 2   -- 1 px minimum to render as a body/surface
local SOLID_THRESHOLD = 6 -- out of 16 samples in a 4x4 subgrid (37.5%)
local SURFACE_MERGE_DELTA = 2 -- px tolerance when merging adjacent wave spans
local MIN_WAVE_SPAN_W = 24    -- 3 cells minimum width before drawing a wave top
local MIN_WAVE_DEPTH = 10     -- px minimum column depth before drawing a wave top
local WAVE_BODY_INSET = 16    -- match water_render.lua TILE_H: zero-overlap butt-joint under wave
local SEA_DRAIN_DELAY = 4     -- brief surface contact (~0.08 s) before sea absorbs
local SEA_DRAIN_RATE = 2      -- units/frame washed into the sea per cell
local SEA_DRAIN_STACKED_RATE = 4 -- faster drain when water is stacked above
local SEA_RISE_INTERVAL = 2   -- frames from one rise of the sea to the next
local MOVING_WATER_THRESH = 2 -- |fx| + |fy| threshold for moving water

M.CELL = CELL
M.MAX_LVL = MAX_LVL
M.MIN_DRAW_LVL = MIN_DRAW_LVL

-- Create a new grid state. `land_solid(x, y)` and `land_column(x, y0, y1)` are
-- injected (defaulting to wa.land.*) so the solver can also run in standalone tests.
function M.new(w, h, sea_y, opts)
  opts = opts or {}
  local cols = math.max(1, math.ceil(w / CELL))
  local rows = math.max(1, math.ceil(h / CELL))
  local total = cols * rows

  local level = {}
  local solid = {}
  local static_cell = {}
  local flow_vx = {}
  local flow_vy = {}
  for i = 1, total do
    level[i] = 0
    solid[i] = -1
    static_cell[i] = 0
    flow_vx[i] = 0
    flow_vy[i] = 0
  end

  local row_active = {}
  local row_dirty = {}
  local row_had_flow = {}
  local row_act_c0 = {}
  local row_act_c1 = {}
  local row_flow_c0 = {}
  local row_flow_c1 = {}
  for cy = 0, rows - 1 do
    row_active[cy] = false
    row_dirty[cy] = false
    row_had_flow[cy] = false
    row_act_c0[cy] = cols
    row_act_c1[cy] = -1
    row_flow_c0[cy] = cols
    row_flow_c1[cy] = -1
  end
  local chunk_cols = math.max(1, (cols + CHUNK_SIZE - 1) >> CHUNK_SHIFT)
  local chunk_rows = math.max(1, (rows + CHUNK_SIZE - 1) >> CHUNK_SHIFT)
  local sea_cd = {}
  for cx = 0, cols - 1 do
    sea_cd[cx] = 0
  end

  local speed = opts.drain_speed or "normal"
  local max_active_cells = (speed == "fast") and 2000 or 1200
  local relax_sweeps = (speed == "fast") and 3 or 2

  local g = {
    CELL = CELL,
    MAX_LVL = MAX_LVL,
    MIN_DRAW_LVL = MIN_DRAW_LVL,
    w = w,
    h = h,
    sea_y = sea_y or h,
    cols = cols,
    rows = rows,
    total = total,
    level = level,
    solid = solid,
    static_cell = static_cell,
    flow_vx = flow_vx,
    flow_vy = flow_vy,
    row_active = row_active,
    row_dirty = row_dirty,
    row_had_flow = row_had_flow,
    row_act_c0 = row_act_c0,
    row_act_c1 = row_act_c1,
    row_flow_c0 = row_flow_c0,
    row_flow_c1 = row_flow_c1,
    flow_rows = {},
    flow_row_n = 0,
    has_flow = false,
    -- Terraria-style 32x32-cell spatial chunks (lazy allocation)
    CHUNK_SIZE = CHUNK_SIZE,
    chunk_cols = chunk_cols,
    chunk_rows = chunk_rows,
    num_chunks = chunk_cols * chunk_rows,
    chunks = {},
    wet_chunks = {},
    dirty_chunks = {},
    dirty_chunk_n = 0,
    chunk_active_stamp = 0,
    sea_cd = sea_cd,
    -- Units drained into the sea and not yet raised, and the units in 1 px of
    -- water across the whole map.
    sea_volume_acc = 0,
    sea_rise_threshold = opts.sea_rise_threshold or math.max(1, cols * MAX_LVL // CELL),
    sea_rise_interval = opts.sea_rise_interval or SEA_RISE_INTERVAL,
    sea_rise_max_per_step = opts.sea_rise_max_per_step or 1,
    sea_rise_cooldown = 0,
    active_min_y = rows,
    active_max_y = -1,
    wet_min_y = 0,
    wet_max_y = rows - 1,
    has_dirty = false,
    max_active_cells = max_active_cells,
    relax_sweeps = relax_sweeps,
    cavern = opts.cavern == true,
    -- Merged render & physics geometry (rebuilt only when rows change)
    body_rects = {},
    edge_rects = {},
    surface_spans = {},
    waterfall_rects = {},
    cascade_chains = {},
    droplet_circles = {},
    geom_version = 0,
    edge_settled = false,
    -- Land query callbacks
    land_solid = opts.land_solid or function(x, y) return wa.land.solid(x, y) end,
    land_column = opts.land_column or (wa and wa.land and wa.land.column) or nil,
    -- Per-cell 64-bit terrain pixel bitmask & border-fill caches
    _cell_mask = {},
    _mask_ver = {},
    _border_cache = {},
    _body_pool = {},
    _wf_pool = {},
    _span_pool = {},
    _strip_pool = {},
    _strips_arr_pool = {},
    _cs_pool = {},
    _col_surf_lists = {},
    _chain_pool = {},
    -- Scratch tables for zero-GC step & geometry rebuild
    _row_buf = {},
    _flux = {},
    _is_drop = {},
    _dist_l = {},
    _dist_r = {},
    _next_buf = {},
    _prev_runs = {},
    _next_runs = {},
    _wf_prev = {},
    _wf_next = {},
    _bfs_q = {},
    _bfs_mark = {},
    _bfs_stamp = 0,
    _col_surfs = {},
    _inset_y = {},
    _fx_y = {},
    _active_chains = {},
    _next_chains = {},
    _border_stamp = {},
    _border_stamp_id = 0,
    _border_list = {},
    _cell_btop = {},
    _row_exp = {},
    _row_cand = {},
    _row_top = {},
    _col_free_row = {},
    _free_stamp = 0,
    _row_open = {},
    _inset_keys = {},
    _inset_n = 0,
    _fx_keys = {},
    _fx_n = 0,
    _btop_keys = {},
    _btop_n = 0,
    _col_surf_keys = {},
    _col_surf_n = 0,
    _prev_run_keys = {},
    _next_run_keys = {},
    _prev_run_n = 0,
    _wf_prev_keys = {},
    _wf_next_keys = {},
    _wf_prev_n = 0,
    _prev_er_keys = {},
    _curr_er_keys = {},
    _prev_er_n = 0,
    _row_wmin = {},
    _row_wmax = {},
    _exp_stamp = 0,
    _cand_stamp = 0,
    _sub_sol = {},
    _sub_vis = {},
    _sub_q = {},
    _sub_ceil = {},
    _prev_edge_row = {},
    _curr_edge_row = {},
    -- Cascade & droplet recognition pools/scratch (zero per-frame GC)
    _stream_mark = {},
    _stream_stamp = 0,
    _slice_pool = {},
    _row_slices = {},
    _casc_chain_pool = {},
    _casc_active = {},
    _casc_next = {},
    _casc_claimed = {},
    _casc_sm_x = {},
    _casc_sm_y = {},
    _casc_sm_w = {},
    _drop_pool = {},
  }

  local col_free_row_init = g._col_free_row
  for cx = 0, cols - 1 do
    col_free_row_init[cx] = 0
  end

  local function idx(cx, cy)
    return cy * cols + cx + 1
  end

  local chunks = g.chunks
  local wet_chunks = g.wet_chunks
  local dirty_chunks = g.dirty_chunks
  local flow_rows = g.flow_rows

  local function get_or_create_chunk(ccx, ccy)
    local cid = ccy * chunk_cols + ccx + 1
    local ck = chunks[cid]
    if ck then return ck end
    local cx0 = ccx * CHUNK_SIZE
    local cy0 = ccy * CHUNK_SIZE
    local cx1 = cx0 + CHUNK_SIZE - 1
    if cx1 >= cols then cx1 = cols - 1 end
    local cy1 = cy0 + CHUNK_SIZE - 1
    if cy1 >= rows then cy1 = rows - 1 end
    local x2 = (cx1 + 1) * CELL
    if x2 > w then x2 = w end
    local y2 = (cy1 + 1) * CELL
    if y2 > h then y2 = h end
    ck = {
      id = cid,
      ccx = ccx,
      ccy = ccy,
      cx0 = cx0,
      cy0 = cy0,
      cx1 = cx1,
      cy1 = cy1,
      x1 = cx0 * CELL,
      y1 = cy0 * CELL,
      x2 = x2,
      y2 = y2,
      dirty = false,
      in_dirty = false,
      has_water = false,
      in_wet = false,
      wet_idx = 0,
      geom_version = 0,
      active_stamp = -1,
      body_rects = {},
      edge_rects = {},
      surface_spans = {},
      cascade_chains = {},
      droplet_circles = {},
      _body_pool = {},
      _span_pool = {},
      _strip_pool = {},
      _strips_arr_pool = {},
      _casc_pool = {},
      _drop_pool = {},
    }
    chunks[cid] = ck
    return ck
  end

  local function mark_chunk_dirty(ccx, ccy)
    if ccx < 0 or ccx >= chunk_cols or ccy < 0 or ccy >= chunk_rows then return end
    local ck = get_or_create_chunk(ccx, ccy)
    if not ck.dirty then
      ck.dirty = true
      g.has_dirty = true
      g.edge_settled = false
      if not ck.in_dirty then
        ck.in_dirty = true
        local dn = g.dirty_chunk_n + 1
        g.dirty_chunk_n = dn
        dirty_chunks[dn] = ck
      end
    end
  end

  local function mark_dirty_cell(cx, cy)
    if cx < 0 or cx >= cols or cy < 0 or cy >= rows then return end
    row_dirty[cy] = true
    if cy < g.wet_min_y then g.wet_min_y = cy end
    if cy > g.wet_max_y then g.wet_max_y = cy end
    local ccx = cx >> CHUNK_SHIFT
    local ccy = cy >> CHUNK_SHIFT
    local lx = cx & 31
    local ly = cy & 31
    mark_chunk_dirty(ccx, ccy)
    local dl = (lx <= 2) and (ccx > 0)
    local dr = (lx >= 29) and (ccx + 1 < chunk_cols)
    local du = (ly <= 2) and (ccy > 0)
    local dd = (ly >= 29) and (ccy + 1 < chunk_rows)
    if dl then mark_chunk_dirty(ccx - 1, ccy) end
    if dr then mark_chunk_dirty(ccx + 1, ccy) end
    if du then mark_chunk_dirty(ccx, ccy - 1) end
    if dd then mark_chunk_dirty(ccx, ccy + 1) end
    if dl and du then mark_chunk_dirty(ccx - 1, ccy - 1) end
    if dr and du then mark_chunk_dirty(ccx + 1, ccy - 1) end
    if dl and dd then mark_chunk_dirty(ccx - 1, ccy + 1) end
    if dr and dd then mark_chunk_dirty(ccx + 1, ccy + 1) end
  end

  local function mark_dirty_span(c0, c1, cy)
    if cy < 0 or cy >= rows then return end
    if c0 < 0 then c0 = 0 end
    if c1 >= cols then c1 = cols - 1 end
    if c0 > c1 then return end
    row_dirty[cy] = true
    if cy < g.wet_min_y then g.wet_min_y = cy end
    if cy > g.wet_max_y then g.wet_max_y = cy end
    local ccx0 = (c0 > 3) and ((c0 - 3) >> CHUNK_SHIFT) or 0
    local ccx1 = (c1 + 3) >> CHUNK_SHIFT
    if ccx1 >= chunk_cols then ccx1 = chunk_cols - 1 end
    local ccy0 = (cy > 2) and ((cy - 2) >> CHUNK_SHIFT) or 0
    local ccy1 = (cy + 2) >> CHUNK_SHIFT
    if ccy1 >= chunk_rows then ccy1 = chunk_rows - 1 end
    for ccy = ccy0, ccy1 do
      for ccx = ccx0, ccx1 do
        mark_chunk_dirty(ccx, ccy)
      end
    end
  end

  local function wake_span(c0, c1, cy)
    if cy < 0 or cy >= rows then return end
    local ac0 = c0 - 1
    if ac0 < 0 then ac0 = 0 end
    local ac1 = c1 + 1
    if ac1 >= cols then ac1 = cols - 1 end
    if ac0 > ac1 then return end
    g.edge_settled = false
    if not row_active[cy] then
      row_active[cy] = true
      row_act_c0[cy] = ac0
      row_act_c1[cy] = ac1
      if cy < g.active_min_y then g.active_min_y = cy end
      if cy > g.active_max_y then g.active_max_y = cy end
    else
      if ac0 < row_act_c0[cy] then row_act_c0[cy] = ac0 end
      if ac1 > row_act_c1[cy] then row_act_c1[cy] = ac1 end
    end
  end

  local function note_flow(cy, c0, c1)
    if not row_had_flow[cy] then
      row_had_flow[cy] = true
      local n = g.flow_row_n + 1
      g.flow_row_n = n
      flow_rows[n] = cy
      row_flow_c0[cy] = c0
      row_flow_c1[cy] = c1
    else
      if c0 < row_flow_c0[cy] then row_flow_c0[cy] = c0 end
      if c1 > row_flow_c1[cy] then row_flow_c1[cy] = c1 end
    end
    g.has_flow = true
  end

  local function wake_row(cy)
    wake_span(0, cols - 1, cy)
  end

  local function mark_dirty(cy, cx)
    if cx ~= nil then
      mark_dirty_cell(cx, cy)
    else
      mark_dirty_span(0, cols - 1, cy)
    end
  end

  -- A cell is solid if hits >= SOLID_THRESHOLD, or any full row, full column,
  -- or full diagonal of its 4x4 subgrid is sealed (so thin horizontal,
  -- vertical, and angled girders/javelins block water reliably).
  local function subgrid_solid(mask, hits)
    if hits >= SOLID_THRESHOLD then return 1 end
    if (mask & 0x000F) == 0x000F or (mask & 0x00F0) == 0x00F0
      or (mask & 0x0F00) == 0x0F00 or (mask & 0xF000) == 0xF000 then
      return 1
    end
    if (mask & 0x1111) == 0x1111 or (mask & 0x2222) == 0x2222
      or (mask & 0x4444) == 0x4444 or (mask & 0x8888) == 0x8888 then
      return 1
    end
    if (mask & 0x8421) == 0x8421 or (mask & 0x1248) == 0x1248 then
      return 1
    end
    return 0
  end

  local function sample_cell(cx, cy)
    if cx < 0 or cx >= cols or cy < 0 or cy >= rows then return 1 end
    local bx, by = cx * CELL, cy * CELL
    local mask = 0
    local hits = 0
    local fn = g.land_solid
    local r = 0
    for sy = 1, 7, 2 do
      local py = by + sy
      if py >= h then
        return 1
      end
      local row_shift = r * 4
      local c = 0
      for sx = 1, 7, 2 do
        local px = bx + sx
        if px >= w then
          if g.cavern then
            mask = mask | (1 << (row_shift + c))
            hits = hits + 1
          end
        elseif fn(px, py) then
          mask = mask | (1 << (row_shift + c))
          hits = hits + 1
        end
        c = c + 1
      end
      r = r + 1
    end
    return subgrid_solid(mask, hits)
  end

  local function ensure_solid(cx, cy)
    if cx < 0 or cx >= cols or cy < 0 or cy >= rows then return 1 end
    local i = cy * cols + cx + 1
    local s = solid[i]
    if s == -1 then
      s = sample_cell(cx, cy)
      solid[i] = s
    end
    return s
  end

  -- Read-only solid lookup so lazy rebuild_geometry() inside on.draw never
  -- mutates simulation state in solid[].
  local function read_solid(scx, scy)
    if scx < 0 or scx >= cols or scy < 0 or scy >= rows then return 1 end
    local s = solid[scy * cols + scx + 1]
    if s == -1 then return sample_cell(scx, scy) end
    return s
  end

  local cell_mask_ref = g._cell_mask
  local function get_cell_mask(scx, scy)
    if scx < 0 or scx >= cols or scy < 0 or scy >= rows then
      return -1
    end
    local si = scy * cols + scx + 1
    local m = cell_mask_ref[si]
    if m ~= nil then return m end
    local land_fn = g.land_solid
    local bx = scx * CELL
    local by = scy * CELL
    m = 0
    for ly = 0, 7 do
      local py = by + ly
      local rshift = ly * 8
      if py < 0 or py >= h then
        m = m | (0xFF << rshift)
      else
        for lx = 0, 7 do
          local px = bx + lx
          if px < 0 or px >= w or land_fn(px, py) then
            m = m | (1 << (rshift + lx))
          end
        end
      end
    end
    cell_mask_ref[si] = m
    return m
  end

  function g:idx(cx, cy)
    return idx(cx, cy)
  end

  function g:ensure_solid(cx, cy)
    return ensure_solid(cx, cy)
  end

  function g:sample_cell_live(cx, cy)
    if cx < 0 or cx >= cols or cy < 0 or cy >= rows then return 1 end
    return sample_cell(cx, cy)
  end

  function g:wake_row(cy, c0, c1)
    if c0 ~= nil then
      wake_span(c0, c1 or c0, cy)
    else
      wake_row(cy)
    end
  end

  function g:mark_dirty(cy, cx)
    mark_dirty(cy, cx)
  end

  function g:mark_dirty_rect(cx0, cy0, cx1, cy1)
    if cx0 < 0 then cx0 = 0 end
    if cy0 < 0 then cy0 = 0 end
    if cx1 >= cols then cx1 = cols - 1 end
    if cy1 >= rows then cy1 = rows - 1 end
    if cx0 > cx1 or cy0 > cy1 then return end
    if cy0 < g.wet_min_y then g.wet_min_y = cy0 end
    if cy1 > g.wet_max_y then g.wet_max_y = cy1 end
    local ccx0 = (cx0 > 3) and ((cx0 - 3) >> CHUNK_SHIFT) or 0
    local ccx1 = (cx1 + 3) >> CHUNK_SHIFT
    if ccx1 >= chunk_cols then ccx1 = chunk_cols - 1 end
    local ccy0 = (cy0 > 2) and ((cy0 - 2) >> CHUNK_SHIFT) or 0
    local ccy1 = (cy1 + 2) >> CHUNK_SHIFT
    if ccy1 >= chunk_rows then ccy1 = chunk_rows - 1 end
    for ccy = ccy0, ccy1 do
      for ccx = ccx0, ccx1 do
        mark_chunk_dirty(ccx, ccy)
      end
    end
  end

  function g:is_active()
    return g.active_min_y <= g.active_max_y
  end

  function g:set_cell(cx, cy, lvl, is_static)
    if cx < 0 or cx >= cols or cy < 0 or cy >= rows then return end
    if lvl < 0 then lvl = 0 elseif lvl > MAX_LVL then lvl = MAX_LVL end
    local i = cy * cols + cx + 1
    if level[i] ~= lvl then
      level[i] = lvl
      mark_dirty_cell(cx, cy)
    end
    if is_static ~= nil then
      static_cell[i] = is_static and 1 or 0
    end
  end

  -- Fast match-start terrain scan using wa.land.column when available.
  -- Populates solid[] for every cell above sea_y.
  function g:scan_all_solid()
    local max_y = math.min(h - 1, math.max(0, math.floor(g.sea_y)))
    local max_cy = math.min(rows - 1, math.floor(max_y / CELL))

    -- Clear rows we're about to fill from columns and invalidate pixel caches.
    local cm = g._cell_mask
    local bc = g._border_cache
    for k in pairs(cm) do cm[k] = nil end
    for k in pairs(bc) do bc[k] = nil end
    for cy = 0, rows - 1 do
      local base = cy * cols
      local val = (cy > max_cy) and 1 or 0
      for cx = 0, cols - 1 do
        solid[base + cx + 1] = val
      end
    end

    if g.land_column then
      -- Pack a 16-bit 4x4 subgrid mask per cell so scan_all_solid() matches
      -- sample_cell() identically (horizontal, vertical, and diagonal barriers).
      local masks = {}
      for cx = 0, cols - 1 do
        for cy = 0, max_cy do masks[cy] = 0 end
        local bx = cx * CELL
        local c = 0
        local max_py_lim = max_cy * 8 + 7
        for sx = 1, 7, 2 do
          local px = bx + sx
          local col_mask = 0x1111 << c
          if px >= w then
            if g.cavern then
              for cy = 0, max_cy do masks[cy] = masks[cy] | col_mask end
            end
          else
            local spans = g.land_column(px, 0, max_y)
            if spans then
              for k = 1, #spans, 2 do
                local sy_start = spans[k]
                local sy_end = spans[k + 1]
                if sy_start < 1 then sy_start = 1 end
                if (sy_start & 1) == 0 then sy_start = sy_start + 1 end
                if sy_end > max_py_lim then sy_end = max_py_lim end
                if sy_start <= sy_end then
                  local cy_top = sy_start >> 3
                  local cy_bot = sy_end >> 3
                  if cy_top == cy_bot then
                    local mk = masks[cy_top]
                    for py = sy_start, sy_end, 2 do
                      mk = mk | (1 << (((py & 7) >> 1) * 4 + c))
                    end
                    masks[cy_top] = mk
                  else
                    if (sy_start & 7) == 1 then
                      masks[cy_top] = masks[cy_top] | col_mask
                    else
                      local mk = masks[cy_top]
                      local top_end = cy_top * 8 + 7
                      for py = sy_start, top_end, 2 do
                        mk = mk | (1 << (((py & 7) >> 1) * 4 + c))
                      end
                      masks[cy_top] = mk
                    end
                    for cy = cy_top + 1, cy_bot - 1 do
                      masks[cy] = masks[cy] | col_mask
                    end
                    if (sy_end & 7) == 7 then
                      masks[cy_bot] = masks[cy_bot] | col_mask
                    else
                      local mk = masks[cy_bot]
                      local bot_start = cy_bot * 8 + 1
                      for py = bot_start, sy_end, 2 do
                        mk = mk | (1 << (((py & 7) >> 1) * 4 + c))
                      end
                      masks[cy_bot] = mk
                    end
                  end
                end
              end
            end
          end
          c = c + 1
        end
        for cy = 0, max_cy do
          local m = masks[cy]
          if m == 0xFFFF then
            solid[cy * cols + cx + 1] = 1
          elseif m ~= 0 then
            local hits = 0
            local tmp = m
            while tmp ~= 0 do
              tmp = tmp & (tmp - 1)
              hits = hits + 1
            end
            if subgrid_solid(m, hits) == 1 then
              solid[cy * cols + cx + 1] = 1
            end
          end
        end
      end
    else
      for cy = 0, max_cy do
        local base = cy * cols
        for cx = 0, cols - 1 do
          solid[base + cx + 1] = sample_cell(cx, cy)
        end
      end
    end
  end

  -- BFS outward from (cx, cy) to deposit `amount` units of fluid into open air
  -- cells, preferring upward and sideways first so displaced water rises cleanly.
  -- Returns leftover amount if completely boxed in.
  function g:deposit_near(scx, scy, amount)
    if amount <= 0 then return 0 end
    if scx < 0 then scx = 0 elseif scx >= cols then scx = cols - 1 end
    if scy < 0 then scy = 0 elseif scy >= rows then scy = rows - 1 end

    -- Fast path: target cell is open and can absorb all of it.
    if ensure_solid(scx, scy) == 0 then
      local si = scy * cols + scx + 1
      local room = MAX_LVL - level[si]
      if room > 0 then
        local put = (amount < room) and amount or room
        level[si] = level[si] + put
        amount = amount - put
        mark_dirty_cell(scx, scy)
        wake_span(scx, scx, scy)
        if scy + 1 < rows then wake_span(scx, scx, scy + 1) end
        if scy - 1 >= 0 then wake_span(scx, scx, scy - 1) end
        if amount == 0 then return 0 end
      end
    end

    local function run_bfs(allow_solid_down)
      g._bfs_stamp = g._bfs_stamp + 1
      local stamp = g._bfs_stamp
      local mark = g._bfs_mark
      local q = g._bfs_q
      local head, tail = 1, 1
      local start_i = scy * cols + scx + 1
      q[tail] = start_i
      mark[start_i] = stamp
      tail = tail + 1

      local visited = 0
      local max_visit = 512
      while head < tail and amount > 0 and visited < max_visit do
        local ci = q[head]
        head = head + 1
        visited = visited + 1
        local cy = (ci - 1) // cols
        local cx = (ci - 1) % cols
        local cur_solid = ensure_solid(cx, cy)

        if cur_solid == 0 and static_cell[ci] == 0 then
          local room = MAX_LVL - level[ci]
          if room > 0 then
            local put = (amount < room) and amount or room
            level[ci] = level[ci] + put
            amount = amount - put
            mark_dirty_cell(cx, cy)
            wake_span(cx, cx, cy)
            if cy + 1 < rows then wake_span(cx, cx, cy + 1) end
            if cy - 1 >= 0 then wake_span(cx, cx, cy - 1) end
            if amount == 0 then break end
          end
        end

        -- Once inside open air, NEVER cross solid walls/girders into another cavity.
        -- Stepping through solid is allowed only while escaping a solid seed (girder placement).
        local allow_solid = (cur_solid == 1) and ((math.abs(cx - scx) + math.abs(cy - scy)) <= 3)

        -- Expand neighbors: prefer up, left, right, then down.
        -- While escaping a solid seed, never tunnel sideways through solid (e.g. thin
        -- cup walls adjacent to a newly placed horizontal girder); only step into solid
        -- upward (Pass 1) or downward (Pass 2) to clear the girder's own thickness.
        if cy > 0 then
          local ni = ci - cols
          if mark[ni] ~= stamp and (allow_solid or ensure_solid(cx, cy - 1) == 0) then
            mark[ni] = stamp
            q[tail] = ni
            tail = tail + 1
          end
        end
        if cx > 0 then
          local ni = ci - 1
          if mark[ni] ~= stamp and ensure_solid(cx - 1, cy) == 0 then
            mark[ni] = stamp
            q[tail] = ni
            tail = tail + 1
          end
        end
        if cx + 1 < cols then
          local ni = ci + 1
          if mark[ni] ~= stamp and ensure_solid(cx + 1, cy) == 0 then
            mark[ni] = stamp
            q[tail] = ni
            tail = tail + 1
          end
        end
        if cy + 1 < rows then
          local ni = ci + cols
          local down_ok
          if cur_solid == 1 then
            down_ok = allow_solid and allow_solid_down
          else
            down_ok = (ensure_solid(cx, cy + 1) == 0)
          end
          if mark[ni] ~= stamp and down_ok then
            mark[ni] = stamp
            q[tail] = ni
            tail = tail + 1
          end
        end
      end
    end

    -- Pass 1: escape solid seeds upward/sideways only so newly placed horizontal
    -- girders/javelins never push displaced water underneath them.
    run_bfs(false)
    -- Pass 2: only if trapped with no reachable room above/sideways (e.g. against
    -- a solid ceiling), allow downward escape to preserve exact mass.
    if amount > 0 then
      run_bfs(true)
    end

    return amount
  end

  -- Handle terrain changes detected by lib/land_watcher.lua.
  -- Solid -> Air wakes adjacent wet cells to drain through the hole.
  -- Air -> Solid displaces trapped fluid upward/sideways without losing mass.
  function g:on_land_change(x0, y0, x1, y1)
    local cx0 = math.max(0, math.floor(x0 / CELL) - 1)
    local cy0 = math.max(0, math.floor(y0 / CELL) - 1)
    local cx1 = math.min(cols - 1, math.floor(x1 / CELL) + 1)
    local cy1 = math.min(rows - 1, math.floor(y1 / CELL) + 1)

    local cell_mask = g._cell_mask
    local mask_ver = g._mask_ver
    local border_cache = g._border_cache
    local displaced = {}
    for cy = cy0, cy1 do
      local base = cy * cols
      for cx = cx0, cx1 do
        local i = base + cx + 1
        cell_mask[i] = nil
        border_cache[i] = nil
        mask_ver[i] = (mask_ver[i] or 0) + 1
        local old = solid[i]
        local now = sample_cell(cx, cy)
        solid[i] = now
        if old == 1 and now == 0 then
          -- Hole opened: wake surrounding cells so water falls into it.
          wake_span(cx, cx, cy - 1)
          wake_span(cx, cx, cy)
          wake_span(cx, cx, cy + 1)
          mark_dirty_cell(cx, cy)
          if cy > 0 then mark_dirty_cell(cx, cy - 1) end
        elseif old == 0 and now == 1 then
          local v = level[i]
          if v > 0 and static_cell[i] == 0 then
            level[i] = 0
            mark_dirty_cell(cx, cy)
            displaced[#displaced + 1] = cx
            displaced[#displaced + 1] = cy
            displaced[#displaced + 1] = v
          else
            mark_dirty_cell(cx, cy)
          end
          if cy > 0 then wake_span(cx, cx, cy - 1) end
        elseif old == now and cy >= g.wet_min_y and cy <= g.wet_max_y then
          mark_dirty_cell(cx, cy)
        elseif old == -1 and now == 0 then
          if cy > 0 and level[(cy - 1) * cols + cx + 1] > 0 then
            wake_span(cx, cx, cy - 1)
          end
        end
      end
    end

    for k = 1, #displaced, 3 do
      g:deposit_near(displaced[k], displaced[k + 1], displaced[k + 2])
    end
  end

  -- Rasterize a shape (from wf-lib/map_shapes) into wet cells.
  -- `dynamic == false` locks cells so terrain breaks don't drain them.
  function g:fill_shape(shapes_mod, shape, dynamic)
    local cx0 = math.max(0, math.floor(shape.x1 / CELL))
    local cy0 = math.max(0, math.floor(shape.y1 / CELL))
    local cx1 = math.min(cols - 1, math.floor((shape.x2 - 1) / CELL))
    local cy1 = math.min(rows - 1, math.floor((shape.y2 - 1) / CELL))
    local is_static = (dynamic == false)
    local filled = 0
    for cy = cy0, cy1 do
      local py = cy * CELL + 4
      if py >= g.sea_y then break end
      local row_changed = false
      local rc0, rc1 = cols, -1
      local base = cy * cols
      for cx = cx0, cx1 do
        local px = cx * CELL + 4
        if shapes_mod.inside(shape, px, py) and ensure_solid(cx, cy) == 0 then
          local i = base + cx + 1
          level[i] = MAX_LVL
          static_cell[i] = is_static and 1 or 0
          row_changed = true
          if cx < rc0 then rc0 = cx end
          rc1 = cx
          filled = filled + 1
        end
      end
      if row_changed then
        mark_dirty_span(rc0, rc1, cy)
        if not is_static then
          wake_span(rc0, rc1, cy)
        end
      end
    end
    return filled
  end

  -- Rebuild compact merged render geometry for ONE 32x32 chunk `ck`, using a
  -- 3-col / 2-row read halo so waves, insets, borders and smoothed cascades
  -- match bit-identically across chunk boundaries.
  local function set_chunk_wet(ck, is_wet)
    if is_wet and not ck.in_wet then
      ck.in_wet = true
      local idx_w = #wet_chunks + 1
      ck.wet_idx = idx_w
      wet_chunks[idx_w] = ck
    elseif not is_wet and ck.in_wet then
      ck.in_wet = false
      local idx_w = ck.wet_idx
      local last_w = #wet_chunks
      if idx_w > 0 and idx_w <= last_w then
        local moved = wet_chunks[last_w]
        wet_chunks[last_w] = nil
        if idx_w < last_w then
          wet_chunks[idx_w] = moved
          moved.wet_idx = idx_w
        end
      end
      ck.wet_idx = 0
    end
  end

  local function rebuild_chunk(ck)
    local ck_cx0, ck_cy0 = ck.cx0, ck.cy0
    local ck_cx1, ck_cy1 = ck.cx1, ck.cy1
    local hx0 = (ck_cx0 > 3) and (ck_cx0 - 3) or 0
    local hx1 = (ck_cx1 + 3 < cols) and (ck_cx1 + 3) or (cols - 1)
    local hy0 = (ck_cy0 > 2) and (ck_cy0 - 2) or 0
    local hy1 = (ck_cy1 + 2 < rows) and (ck_cy1 + 2) or (rows - 1)
    local sea_y = g.sea_y

    local body_rects = ck.body_rects
    for i = 1, #body_rects do body_rects[i] = nil end
    local body_pool = ck._body_pool
    local body_used = 0
    local surface_spans = ck.surface_spans
    for i = 1, #surface_spans do surface_spans[i] = nil end
    local span_pool = ck._span_pool
    local span_used = 0
    local strip_pool = ck._strip_pool
    local strip_used = 0
    local strips_arr_pool = ck._strips_arr_pool
    local strips_arr_used = 0
    local cascade_chains = ck.cascade_chains
    for i = 1, #cascade_chains do cascade_chains[i] = nil end
    local casc_out_pool = ck._casc_pool
    local casc_out_used = 0
    local droplet_circles = ck.droplet_circles
    for i = 1, #droplet_circles do droplet_circles[i] = nil end
    local drop_pool = ck._drop_pool
    local drop_used = 0
    local edge_rects = ck.edge_rects
    for i = 1, #edge_rects do edge_rects[i] = nil end

    -- Fast empty-chunk check (chunk + 1-cell border halo for Pass D edge fills).
    local e_cx0 = (ck_cx0 > 0) and (ck_cx0 - 1) or 0
    local e_cx1 = (ck_cx1 + 1 < cols) and (ck_cx1 + 1) or (cols - 1)
    local e_cy0 = (ck_cy0 > 0) and (ck_cy0 - 1) or 0
    local e_cy1 = (ck_cy1 + 1 < rows) and (ck_cy1 + 1) or (rows - 1)
    local any_wet = false
    for cy = e_cy0, e_cy1 do
      if cy * CELL >= sea_y then break end
      local base = cy * cols
      for cx = e_cx0, e_cx1 do
        if level[base + cx + 1] >= MIN_DRAW_LVL then
          any_wet = true
          break
        end
      end
      if any_wet then break end
    end
    if not any_wet then
      ck.has_water = false
      set_chunk_wet(ck, false)
      ck.geom_version = ck.geom_version + 1
      return
    end

    local cs_pool = g._cs_pool
    local cs_used = 0
    local col_surf_lists = g._col_surf_lists
    local chain_pool = g._chain_pool
    local chain_used = 0
    local slice_pool = g._slice_pool
    local slice_used = 0
    local casc_chain_pool = g._casc_chain_pool
    local casc_chain_used = 0
    local prev_runs = g._prev_runs
    local next_runs = g._next_runs
    local prev_run_keys = g._prev_run_keys
    local next_run_keys = g._next_run_keys
    local prev_run_n = g._prev_run_n
    for k = 1, prev_run_n do prev_runs[prev_run_keys[k]] = nil end
    prev_run_n = 0
    local wf_prev = g._wf_prev
    local wf_next = g._wf_next
    local wf_prev_keys = g._wf_prev_keys
    local wf_next_keys = g._wf_next_keys
    local wf_prev_n = g._wf_prev_n
    for k = 1, wf_prev_n do wf_prev[wf_prev_keys[k]] = nil end
    wf_prev_n = 0

    local col_surfs = g._col_surfs
    local col_surf_keys = g._col_surf_keys
    local col_surf_n = g._col_surf_n
    for k = 1, col_surf_n do
      local key = col_surf_keys[k]
      local list = col_surfs[key]
      if list then
        for i = 1, #list do list[i] = nil end
        col_surfs[key] = nil
      end
    end
    col_surf_n = 0

    local inset_y = g._inset_y
    local inset_keys = g._inset_keys
    local inset_n = g._inset_n
    for k = 1, inset_n do inset_y[inset_keys[k]] = nil end
    inset_n = 0

    local fx_y = g._fx_y
    local fx_keys = g._fx_keys
    local fx_n = g._fx_n
    for k = 1, fx_n do fx_y[fx_keys[k]] = nil end
    fx_n = 0

    local active_chains = g._active_chains
    local next_chains = g._next_chains
    for k = 1, #active_chains do active_chains[k] = nil end
    for k = 1, #next_chains do next_chains[k] = nil end

    local cell_btop = g._cell_btop
    local btop_keys = g._btop_keys
    local btop_n = g._btop_n
    for k = 1, btop_n do cell_btop[btop_keys[k]] = nil end
    btop_n = 0

    local row_exp = g._row_exp
    local row_cand = g._row_cand
    local row_top = g._row_top
    local row_wmin = g._row_wmin
    local row_wmax = g._row_wmax
    local exp_stamp = g._exp_stamp
    local cand_stamp = g._cand_stamp

    local scan_min_y = hy0
    local scan_max_y = hy1
    if scan_min_y > scan_max_y then
      g._col_surf_n = 0
      g._inset_n = 0
      g._fx_n = 0
      g._btop_n = 0
      g._prev_run_n = 0
      g._wf_prev_n = 0
      ck.has_water = false
      set_chunk_wet(ck, false)
      ck.geom_version = ck.geom_version + 1
      return
    end

    local cell_mask = g._cell_mask
    local mask_ver = g._mask_ver
    local border_cache = g._border_cache

    local function col_water_info(scx, scy, top_y, is_last_row)
      local bot_y = (scy + 1) * CELL
      if bot_y > sea_y then bot_y = sea_y end
      local hit_floor = is_last_row
      local dy = scy + 1
      while dy < rows and dy * CELL < sea_y do
        local di = dy * cols + scx + 1
        local ds = solid[di]
        if ds == -1 then ds = read_solid(scx, dy) end
        if ds == 1 then
          bot_y = dy * CELL
          hit_floor = true
          break
        end
        if level[di] < MIN_DRAW_LVL then
          break
        end
        bot_y = (dy + 1) * CELL
        if bot_y > sea_y then bot_y = sea_y end
        dy = dy + 1
      end
      if not hit_floor and (dy >= rows or bot_y >= sea_y) then
        hit_floor = true
      end
      return bot_y, bot_y - top_y, hit_floor
    end

    -- Pass A: Fixed open-surface detection with stamped arrays and per-row wet bounds.
    local found_min_y = rows
    local found_max_y = -1
    for cy = scan_min_y, scan_max_y do
      row_dirty[cy] = false
      local y0 = cy * CELL
      if y0 >= sea_y then
        row_wmin[cy] = cols
        row_wmax[cy] = -1
        break
      end
      local base = cy * cols
      local above_base = (cy - 1) * cols
      local below_base = (cy + 1) * cols
      local is_last_row = (cy + 1 >= rows) or ((cy + 1) * CELL >= sea_y)
      local any_exp = false
      local any_cand = false
      local wmin = cols
      local wmax = -1
      exp_stamp = exp_stamp + 1
      cand_stamp = cand_stamp + 1
      for cx = hx0, hx1 do
        local i = base + cx + 1
        local lv = level[i]
        if lv >= MIN_DRAW_LVL then
          if cx < wmin then wmin = cx end
          wmax = cx
          local has_below_open = false
          if not is_last_row then
            local bi = below_base + cx + 1
            local bs = solid[bi]
            if bs == -1 then bs = read_solid(cx, cy + 1) end
            if bs == 0 and level[bi] < MAX_LVL then
              has_below_open = true
            end
          end
          if not has_below_open then
            local top_y = (lv >= MAX_LVL) and y0 or (y0 + CELL - (lv >> 1))
            row_top[cx] = top_y
            if cy == 0 then
              row_exp[cx] = exp_stamp
              any_exp = true
            else
              local ai = above_base + cx + 1
              local as = solid[ai]
              if as == -1 then as = read_solid(cx, cy - 1) end
              if as == 0 then
                if level[ai] < MIN_DRAW_LVL then
                  row_exp[cx] = exp_stamp
                  any_exp = true
                end
              else
                -- Rule 1: Reject submerged cave ceiling if water sits higher on either side.
                local side_water = false
                if cx > 0 and level[above_base + cx] >= MIN_DRAW_LVL then
                  side_water = true
                elseif cx + 1 < cols and level[above_base + cx + 2] >= MIN_DRAW_LVL then
                  side_water = true
                end
                if not side_water then
                  -- Rule 2: Probe 4 pixels at py = top_y - 1 for open air (via cached cell mask).
                  local py = top_y - 1
                  local has_air = false
                  if py < 0 then
                    has_air = true
                  else
                    local bx = cx * CELL
                    local rbase = (py >> 3) * cols
                    local m = cell_mask[rbase + cx + 1]
                    if m == nil then m = get_cell_mask(cx, py >> 3) end
                    local rsh = (py & 7) << 3
                    if ((m >> rsh) & 1) == 0 then
                      has_air = true
                    elseif bx + 2 < w and ((m >> (rsh + 2)) & 1) == 0 then
                      has_air = true
                    elseif bx + 5 < w and ((m >> (rsh + 5)) & 1) == 0 then
                      has_air = true
                    elseif bx + 7 < w and ((m >> (rsh + 7)) & 1) == 0 then
                      has_air = true
                    end
                  end
                  if has_air then
                    row_cand[cx] = cand_stamp
                    any_cand = true
                  end
                end
              end
            end
          end
        end
      end
      row_wmin[cy] = wmin
      row_wmax[cy] = wmax

      if wmin <= wmax then
        if cy < found_min_y then found_min_y = cy end
        if cy > found_max_y then found_max_y = cy end
      end

      -- Rule 3: Propagate exposure horizontally through valid air-probed candidates.
      if any_exp and any_cand then
        for cx = wmin + 1, wmax do
          if row_cand[cx] == cand_stamp and row_exp[cx - 1] == exp_stamp then
            row_exp[cx] = exp_stamp
          end
        end
        for cx = wmax - 1, wmin, -1 do
          if row_cand[cx] == cand_stamp and row_exp[cx + 1] == exp_stamp then
            row_exp[cx] = exp_stamp
          end
        end
      end

      if any_exp then
        for cx = wmin, wmax do
          if row_exp[cx] == exp_stamp then
            local top_y = row_top[cx]
            local c_bot, c_depth, c_floor = col_water_info(cx, cy, top_y, is_last_row)
            local list = col_surfs[cx]
            if not list then
              list = col_surf_lists[cx]
              if not list then
                list = {}
                col_surf_lists[cx] = list
              end
              col_surfs[cx] = list
              col_surf_n = col_surf_n + 1
              col_surf_keys[col_surf_n] = cx
            end
            cs_used = cs_used + 1
            local cs = cs_pool[cs_used]
            if not cs then
              cs = {}
              cs_pool[cs_used] = cs
            end
            cs.cx = cx
            cs.cy = cy
            cs.top_y = top_y
            cs.bot_y = c_bot
            cs.depth = c_depth
            local pl = false
            if cx > 0 then
              local ls = solid[base + cx]
              if ls == -1 then ls = read_solid(cx - 1, cy) end
              pl = (ls == 1)
            end
            local pr = false
            if cx + 1 < cols then
              local rs = solid[base + cx + 2]
              if rs == -1 then rs = read_solid(cx + 1, cy) end
              pr = (rs == 1)
            end
            cs.pad_l = pl
            cs.pad_r = pr
            cs.pad_b = c_floor
            list[#list + 1] = cs
          end
        end
      end
    end
    g.wet_min_y = found_min_y
    g.wet_max_y = found_max_y

    -- Pass B: Group into cross-row horizontally connected chains, emit surface_spans
    --         with 2px scanline wall-clipping (via cached cell masks) and thin-wall
    --         collapse so normal thick pond walls render in 1 single strip/box pass.
    local wave_step = 2
    local function finish_span_group(cells, s_idx, e_idx, sp_y, sp_pad_l, sp_pad_r, sp_pad_b, sp_max_depth, sp_max_bot)
      -- Always propagate inset_y / fx_y across the full halo span so chunk borders
      -- receive exact wave-ceiling insets from neighboring chunks above/beside.
      local body_ins = sp_y + WAVE_BODY_INSET
      local fx_ins = sp_y + 4
      for k = s_idx, e_idx do
        local e = cells[k]
        local ci = e.cy * cols + e.cx + 1
        local prev_b = inset_y[ci]
        if prev_b == nil then
          inset_n = inset_n + 1
          inset_keys[inset_n] = ci
          inset_y[ci] = body_ins
        elseif body_ins > prev_b then
          inset_y[ci] = body_ins
        end
        local prev_f = fx_y[ci]
        if prev_f == nil then
          fx_n = fx_n + 1
          fx_keys[fx_n] = ci
          fx_y[ci] = fx_ins
        elseif fx_ins > prev_f then
          fx_y[ci] = fx_ins
        end
        for dcy = 1, 2 do
          local ncy = e.cy + dcy
          if ncy >= rows or ncy * CELL >= sea_y then break end
          local bi = ncy * cols + e.cx + 1
          if solid[bi] ~= 0 or level[bi] < MIN_DRAW_LVL then break end
          local pbb = inset_y[bi]
          if pbb == nil then
            inset_n = inset_n + 1
            inset_keys[inset_n] = bi
            inset_y[bi] = body_ins
          elseif body_ins > pbb then
            inset_y[bi] = body_ins
          end
          local pbf = fx_y[bi]
          if pbf == nil then
            fx_n = fx_n + 1
            fx_keys[fx_n] = bi
            fx_y[bi] = fx_ins
          elseif fx_ins > pbf then
            fx_y[bi] = fx_ins
          end
        end
      end

      -- Clip emitted surface span strictly to this chunk's [ck_cx0..ck_cx1] x [ck_cy0..ck_cy1].
      local cs_idx, ce_idx = nil, nil
      for k = s_idx, e_idx do
        local e = cells[k]
        if e.cy >= ck_cy0 and e.cy <= ck_cy1 and e.cx >= ck_cx0 and e.cx <= ck_cx1 then
          if not cs_idx then cs_idx = k end
          ce_idx = k
        end
      end
      if not cs_idx then return end
      if cs_idx > s_idx then sp_pad_l = false end
      if ce_idx < e_idx then sp_pad_r = false end

      local first = cells[cs_idx]
      local last = cells[ce_idx]
      local sp_x1 = first.cx * CELL
      local sp_x2 = (last.cx + 1) * CELL
      if sp_x2 > w then sp_x2 = w end
      local pad_l_px = 0
      local pad_r_px = 0

      -- Per-scanline wall-clipping across the wave height so thin sloped walls never leak.
      local bot_limit = (sp_max_bot or sea_y) + (sp_pad_b and 4 or 0)
      if bot_limit > sea_y then bot_limit = sea_y end
      if bot_limit > h then bot_limit = h end
      local wave_h = bot_limit - sp_y
      if wave_h < 0 then wave_h = 0 elseif wave_h > WAVE_BODY_INSET then wave_h = WAVE_BODY_INSET end
      local limit_l = sp_pad_l and ((sp_x1 - CELL > 0) and (sp_x1 - CELL) or 0) or sp_x1
      local limit_r = sp_pad_r and ((sp_x2 + CELL < w) and (sp_x2 + CELL) or w) or sp_x2
      local prev_lx = (sp_x1 + CELL < sp_x2 - 1) and (sp_x1 + CELL) or (sp_x2 - 1)
      local prev_rx = (sp_x2 - CELL > sp_x1) and (sp_x2 - CELL) or sp_x1
      strips_arr_used = strips_arr_used + 1
      local strips = strips_arr_pool[strips_arr_used]
      if not strips then
        strips = {}
        strips_arr_pool[strips_arr_used] = strips
      else
        for i = 1, #strips do strips[i] = nil end
      end
      local inner_x1 = limit_l
      local inner_x2 = limit_r
      local min_lx = limit_r
      local max_rx = limit_l
      local last_st = nil
      local contiguous = true
      for dy = 0, wave_h - 1, wave_step do
        local py = sp_y + dy
        local dy1 = dy + wave_step
        if dy1 > wave_h then dy1 = wave_h end
        if py >= 0 and py < h and py < sea_y then
          local cy_m = py >> 3
          local rbase = cy_m * cols
          local rsh = (py & 7) << 3
          local seed_l = prev_lx + 4
          if seed_l > sp_x2 - 1 then seed_l = sp_x2 - 1 end
          while seed_l < sp_x2 do
            if seed_l < 0 or seed_l >= w then break end
            local cx_m = seed_l >> 3
            local m = cell_mask[rbase + cx_m + 1]
            if m == nil then m = get_cell_mask(cx_m, cy_m) end
            if ((m >> (rsh + (seed_l & 7))) & 1) == 0 then break end
            seed_l = seed_l + 1
          end
          local seed_r = prev_rx - 4
          if seed_r < sp_x1 then seed_r = sp_x1 end
          while seed_r >= sp_x1 do
            if seed_r < 0 or seed_r >= w then break end
            local cx_m = seed_r >> 3
            local m = cell_mask[rbase + cx_m + 1]
            if m == nil then m = get_cell_mask(cx_m, cy_m) end
            if ((m >> (rsh + (seed_r & 7))) & 1) == 0 then break end
            seed_r = seed_r - 1
          end
          if seed_l < sp_x2 and seed_r >= sp_x1 then
            local lx = seed_l
            while lx > limit_l do
              local px = lx - 1
              if px < 0 or px >= w then break end
              local cx_m = px >> 3
              local m = cell_mask[rbase + cx_m + 1]
              if m == nil then m = get_cell_mask(cx_m, cy_m) end
              if ((m >> (rsh + (px & 7))) & 1) ~= 0 then break end
              lx = px
            end
            local rx = seed_r + 1
            while rx < limit_r do
              if rx < 0 or rx >= w then break end
              local cx_m = rx >> 3
              local m = cell_mask[rbase + cx_m + 1]
              if m == nil then m = get_cell_mask(cx_m, cy_m) end
              if ((m >> (rsh + (rx & 7))) & 1) ~= 0 then break end
              rx = rx + 1
            end
            prev_lx = lx
            prev_rx = rx
            if rx > lx then
              if lx > inner_x1 then inner_x1 = lx end
              if rx < inner_x2 then inner_x2 = rx end
              if lx < min_lx then min_lx = lx end
              if rx > max_rx then max_rx = rx end
              if last_st and last_st.x1 == lx and last_st.x2 == rx and last_st.dy1 == dy then
                last_st.dy1 = dy1
              else
                if last_st and last_st.dy1 ~= dy then contiguous = false end
                strip_used = strip_used + 1
                last_st = strip_pool[strip_used]
                if not last_st then
                  last_st = {}
                  strip_pool[strip_used] = last_st
                end
                last_st.dy0 = dy
                last_st.dy1 = dy1
                last_st.x1 = lx
                last_st.x2 = rx
                strips[#strips + 1] = last_st
              end
            else
              if last_st then contiguous = false end
            end
          else
            if last_st then contiguous = false end
          end
        end
      end

      -- Thin-wall collapse: if no air pixel exists behind the wall band on the
      -- left or right side, terrain occlusion clips it pixel-perfectly in 1 strip.
      if #strips > 1 then
        local leak_l = false
        if min_lx < inner_x1 then
          for i = 1, #strips do
            local st = strips[i]
            if st.x1 > min_lx then
              for dy = st.dy0, st.dy1 - 1, wave_step do
                local py = sp_y + dy
                if py >= 0 and py < h and py < sea_y then
                  local cy_m = py >> 3
                  local rbase = cy_m * cols
                  local rsh = (py & 7) << 3
                  for px = min_lx, st.x1 - 1 do
                    if px >= 0 and px < w then
                      local cx_m = px >> 3
                      local m = cell_mask[rbase + cx_m + 1]
                      if m == nil then m = get_cell_mask(cx_m, cy_m) end
                      if ((m >> (rsh + (px & 7))) & 1) == 0 then
                        leak_l = true
                        break
                      end
                    end
                  end
                end
                if leak_l then break end
              end
            end
            if leak_l then break end
          end
        end
        local leak_r = false
        if max_rx > inner_x2 then
          for i = 1, #strips do
            local st = strips[i]
            if st.x2 < max_rx then
              for dy = st.dy0, st.dy1 - 1, wave_step do
                local py = sp_y + dy
                if py >= 0 and py < h and py < sea_y then
                  local cy_m = py >> 3
                  local rbase = cy_m * cols
                  local rsh = (py & 7) << 3
                  for px = st.x2, max_rx - 1 do
                    if px >= 0 and px < w then
                      local cx_m = px >> 3
                      local m = cell_mask[rbase + cx_m + 1]
                      if m == nil then m = get_cell_mask(cx_m, cy_m) end
                      if ((m >> (rsh + (px & 7))) & 1) == 0 then
                        leak_r = true
                        break
                      end
                    end
                  end
                end
                if leak_r then break end
              end
            end
            if leak_r then break end
          end
        end
        if not leak_l or not leak_r then
          local write_idx = 0
          local prev = nil
          for i = 1, #strips do
            local st = strips[i]
            if not leak_l then st.x1 = min_lx end
            if not leak_r then st.x2 = max_rx end
            if prev and prev.x1 == st.x1 and prev.x2 == st.x2 and prev.dy1 == st.dy0 then
              prev.dy1 = st.dy1
            else
              write_idx = write_idx + 1
              strips[write_idx] = st
              prev = st
            end
          end
          for i = write_idx + 1, #strips do
            strips[i] = nil
          end
          if not leak_l then inner_x1 = min_lx end
          if not leak_r then inner_x2 = max_rx end
        end
      end

      local floor_occluded = false
      local solid_ext_l = 0
      local solid_ext_r = 0
      if #strips == 1 then
        local st0 = strips[1]
        local bx1 = st0.x1
        local bx2 = st0.x2
        -- Thick-floor occlusion check: allows shallow puddles (10..15px) on
        -- solid rock to draw full-height tiles via brush:boxes() with terrain
        -- clipping and zero air-leak under thin girders.
        if wave_h < WAVE_BODY_INSET and sp_pad_b and (sp_y + WAVE_BODY_INSET <= sea_y) and (sp_y + WAVE_BODY_INSET <= h) then
          local all_solid = true
          for py = sp_y + wave_h, sp_y + WAVE_BODY_INSET - 1 do
            local cy_m = py >> 3
            local rbase = cy_m * cols
            local rsh = (py & 7) << 3
            for px = bx1, bx2 - 1 do
              if px >= 0 and px < w then
                local cx_m = px >> 3
                local m = cell_mask[rbase + cx_m + 1]
                if m == nil then m = get_cell_mask(cx_m, cy_m) end
                if ((m >> (rsh + (px & 7))) & 1) == 0 then
                  all_solid = false
                  break
                end
              end
            end
            if not all_solid then break end
          end
          if all_solid then
            floor_occluded = true
            st0.dy1 = WAVE_BODY_INSET
          end
        end
        -- Thick-wall horizontal extension (up to 48px = TILE_W): lets edge
        -- tiles batch into brush:boxes() when solid rock hides the overhang.
        local check_y1 = sp_y + st0.dy1
        if check_y1 > sea_y then check_y1 = sea_y end
        if check_y1 > h then check_y1 = h end
        for dx = 1, 48 do
          local px = bx1 - dx
          if px < 0 then break end
          local cx_m = px >> 3
          local lx_m = px & 7
          local ok = true
          for py = sp_y, check_y1 - 1 do
            if py >= 0 then
              local cy_m = py >> 3
              local m = cell_mask[cy_m * cols + cx_m + 1]
              if m == nil then m = get_cell_mask(cx_m, cy_m) end
              if ((m >> (((py & 7) << 3) + lx_m)) & 1) == 0 then
                ok = false
                break
              end
            end
          end
          if not ok then break end
          solid_ext_l = dx
        end
        for dx = 0, 47 do
          local px = bx2 + dx
          if px >= w then break end
          local cx_m = px >> 3
          local lx_m = px & 7
          local ok = true
          for py = sp_y, check_y1 - 1 do
            if py >= 0 then
              local cy_m = py >> 3
              local m = cell_mask[cy_m * cols + cx_m + 1]
              if m == nil then m = get_cell_mask(cx_m, cy_m) end
              if ((m >> (((py & 7) << 3) + lx_m)) & 1) == 0 then
                ok = false
                break
              end
            end
          end
          if not ok then break end
          solid_ext_r = dx + 1
        end
      end

      if #strips > 0 then
        local dxl = sp_x1 - strips[1].x1
        local dxr = strips[1].x2 - sp_x2
        pad_l_px = (dxl > 0) and dxl or 0
        pad_r_px = (dxr > 0) and dxr or 0
      end

      span_used = span_used + 1
      local sp = span_pool[span_used]
      if not sp then
        sp = {}
        span_pool[span_used] = sp
      end
      sp.x1 = sp_x1
      sp.x2 = sp_x2
      sp.y = sp_y
      sp.pad_l = sp_pad_l
      sp.pad_r = sp_pad_r
      sp.pad_l_px = pad_l_px
      sp.pad_r_px = pad_r_px
      sp.pad_b = sp_pad_b
      sp.max_depth = sp_max_depth
      sp.max_bot_y = sp_max_bot
      sp.strips = strips
      sp.inner_x1 = inner_x1
      sp.inner_x2 = inner_x2
      sp.strips_contiguous = contiguous
      sp.floor_occluded = floor_occluded
      sp.solid_ext_l = solid_ext_l
      sp.solid_ext_r = solid_ext_r
      surface_spans[#surface_spans + 1] = sp
    end

    local function finish_chain(ch)
      if ch.count * CELL < MIN_WAVE_SPAN_W or ch.max_depth < MIN_WAVE_DEPTH then
        return
      end
      local cells = ch.cells
      local n = #cells
      local s_idx = 1
      local e0 = cells[1]
      local sp_y = e0.top_y
      local sp_pad_l = e0.pad_l
      local sp_pad_r = e0.pad_r
      local sp_pad_b = e0.pad_b
      local sp_max_depth = e0.depth
      local sp_max_bot = e0.bot_y

      local groups_n = 0
      for k = 2, n do
        local e = cells[k]
        local dty = e.top_y - sp_y
        if dty < 0 then dty = -dty end
        if dty <= SURFACE_MERGE_DELTA then
          if e.top_y < sp_y then sp_y = e.top_y end
          sp_pad_r = e.pad_r
          if e.pad_b then sp_pad_b = true end
          if e.depth > sp_max_depth then sp_max_depth = e.depth end
          if e.bot_y > sp_max_bot then sp_max_bot = e.bot_y end
        else
          groups_n = groups_n + 1
          if (k - s_idx) * CELL >= 16 then
            finish_span_group(cells, s_idx, k - 1, sp_y, sp_pad_l, sp_pad_r, sp_pad_b, sp_max_depth, sp_max_bot)
          end
          s_idx = k
          sp_y = e.top_y
          sp_pad_l = e.pad_l
          sp_pad_r = e.pad_r
          sp_pad_b = e.pad_b
          sp_max_depth = e.depth
          sp_max_bot = e.bot_y
        end
      end
      if groups_n == 0 or (n - s_idx + 1) * CELL >= 16 then
        finish_span_group(cells, s_idx, n, sp_y, sp_pad_l, sp_pad_r, sp_pad_b, sp_max_depth, sp_max_bot)
      end
    end

    for cx = hx0, hx1 do
      for k = 1, #next_chains do next_chains[k] = nil end
      local list = col_surfs[cx]
      if list then
        for li = 1, #list do
          local e = list[li]
          local best_idx = nil
          local best_dist = CELL + 1
          for ai = 1, #active_chains do
            local ch = active_chains[ai]
            if ch then
              local dcy = e.cy - ch.last_cy
              if dcy < 0 then dcy = -dcy end
              if dcy <= 1 then
                local dy = e.top_y - ch.last_y
                if dy < 0 then dy = -dy end
                if dy <= CELL and dy < best_dist then
                  best_dist = dy
                  best_idx = ai
                end
              end
            end
          end
          if best_idx then
            local ch = active_chains[best_idx]
            active_chains[best_idx] = false
            ch.cells[#ch.cells + 1] = e
            ch.count = ch.count + 1
            ch.last_cy = e.cy
            ch.last_y = e.top_y
            if e.depth > ch.max_depth then ch.max_depth = e.depth end
            next_chains[#next_chains + 1] = ch
          else
            chain_used = chain_used + 1
            local ch = chain_pool[chain_used]
            if not ch then
              ch = { cells = {} }
              chain_pool[chain_used] = ch
            else
              local ccells = ch.cells
              for ci = 1, #ccells do ccells[ci] = nil end
            end
            ch.cells[1] = e
            ch.count = 1
            ch.last_cy = e.cy
            ch.last_y = e.top_y
            ch.max_depth = e.depth
            next_chains[#next_chains + 1] = ch
          end
        end
      end
      for ai = 1, #active_chains do
        local ch = active_chains[ai]
        if ch then finish_chain(ch) end
      end
      active_chains, next_chains = next_chains, active_chains
    end
    for ai = 1, #active_chains do
      local ch = active_chains[ai]
      if ch then finish_chain(ch) end
    end
    g._active_chains, g._next_chains = active_chains, next_chains

    -- Pass C-1: Classify stream / cascade / loose droplet cells (top-to-bottom).
    local stream_stamp = g._stream_stamp + 1
    g._stream_stamp = stream_stamp
    local stream_mark = g._stream_mark

    if found_min_y <= found_max_y then
      for cy = found_min_y, found_max_y do
        local y0 = cy * CELL
        if y0 >= sea_y then break end
        local wmin = row_wmin[cy]
        local wmax = row_wmax[cy]
        if wmin and wmax and wmin <= wmax then
          local base = cy * cols
          local above_base = (cy - 1) * cols
          local below_base = (cy + 1) * cols
          local is_last_row = (cy + 1 >= rows) or ((cy + 1) * CELL >= sea_y)
          local cx = wmin
          while cx <= wmax do
            local i0 = base + cx + 1
            local s0 = solid[i0]
            if s0 == -1 then s0 = read_solid(cx, cy) end
            if s0 == 0 and level[i0] >= MIN_DRAW_LVL then
              local rx0 = cx
              cx = cx + 1
              while cx <= wmax do
                local i2 = base + cx + 1
                local s2 = solid[i2]
                if s2 == -1 then s2 = read_solid(cx, cy) end
                if s2 ~= 0 or level[i2] < MIN_DRAW_LVL then break end
                cx = cx + 1
              end
              local rx1 = cx - 1
              local run_w = rx1 - rx0 + 1
              local sol_l = (rx0 == 0)
              if not sol_l then
                local ls = solid[base + rx0]
                if ls == -1 then ls = read_solid(rx0 - 1, cy) end
                sol_l = (ls == 1)
              end
              local sol_r = (rx1 == cols - 1)
              if not sol_r then
                local rs = solid[base + rx1 + 2]
                if rs == -1 then rs = read_solid(rx1 + 1, cy) end
                sol_r = (rs == 1)
              end
              local boxed = sol_l and sol_r

              for x = rx0, rx1 do
                local i = base + x + 1
                local lv = level[i]
                local has_below_open = false
                if not is_last_row then
                  local bi = below_base + x + 1
                  local bs = solid[bi]
                  if bs == -1 then bs = read_solid(x, cy + 1) end
                  if bs == 0 and level[bi] < MAX_LVL then
                    has_below_open = true
                  end
                end
                if has_below_open then
                  stream_mark[i] = stream_stamp
                elseif run_w <= 2 and inset_y[i] == nil then
                  if not boxed then
                    local has_slope_drop = false
                    if not is_last_row then
                      if x > 0 then
                        local bli = below_base + x
                        local bls = solid[bli]
                        if bls == -1 then bls = read_solid(x - 1, cy + 1) end
                        if bls == 0 and level[bli] < MAX_LVL then has_slope_drop = true end
                      end
                      if not has_slope_drop and x + 1 < cols then
                        local bri = below_base + x + 2
                        local brs = solid[bri]
                        if brs == -1 then brs = read_solid(x + 1, cy + 1) end
                        if brs == 0 and level[bri] < MAX_LVL then has_slope_drop = true end
                      end
                    end
                    local moving = (flow_vx[i] ~= 0) or (flow_vy[i] ~= 0)
                    local fed_from_above = (cy > 0 and stream_mark[above_base + x + 1] == stream_stamp)
                    local isolated_speck = (run_w == 1) and (cy == 0 or level[above_base + x + 1] < MIN_DRAW_LVL) and (lv < MAX_LVL)
                    if has_slope_drop or moving or fed_from_above or isolated_speck then
                      stream_mark[i] = stream_stamp
                    end
                  end
                elseif run_w >= 3 and inset_y[i] == nil and lv < MAX_LVL and (x == rx0 or x == rx1) then
                  if not is_last_row then
                    if x == rx0 and x > 0 and flow_vx[i] < 0 then
                      local ls = solid[base + x]
                      if ls == -1 then ls = read_solid(x - 1, cy) end
                      if ls == 0 then
                        local bli = below_base + x
                        local bls = solid[bli]
                        if bls == -1 then bls = read_solid(x - 1, cy + 1) end
                        if bls == 0 and level[bli] < MAX_LVL then
                          stream_mark[i] = stream_stamp
                        end
                      end
                    elseif x == rx1 and x + 1 < cols and flow_vx[i] > 0 then
                      local rs = solid[base + x + 2]
                      if rs == -1 then rs = read_solid(x + 1, cy) end
                      if rs == 0 then
                        local bri = below_base + x + 2
                        local brs = solid[bri]
                        if brs == -1 then brs = read_solid(x + 1, cy + 1) end
                        if brs == 0 and level[bri] < MAX_LVL then
                          stream_mark[i] = stream_stamp
                        end
                      end
                    end
                  end
                end
              end
            else
              cx = cx + 1
            end
          end
        end
      end
    end

    -- Pass C: Build non-stream body rectangles with exact per-cell wave-ceiling insets
    --         and gather contiguous stream slices per row for cascade chaining.
    local casc_active = g._casc_active
    local casc_next = g._casc_next
    local casc_claimed = g._casc_claimed
    local row_slices = g._row_slices
    local sm_x = g._casc_sm_x
    local sm_y = g._casc_sm_y
    local sm_w = g._casc_sm_w
    local casc_active_n = 0
    local casc_next_n = 0

    local function push_droplet(cx_owner, cy_owner, x, y, w_px, lvl)
      if cx_owner < ck_cx0 or cx_owner > ck_cx1 or cy_owner < ck_cy0 or cy_owner > ck_cy1 then return end
      drop_used = drop_used + 1
      local d = drop_pool[drop_used]
      if not d then
        d = {}
        drop_pool[drop_used] = d
      end
      local r = w_px * 0.52
      if r < 3.0 then r = 3.0 elseif r > 6.5 then r = 6.5 end
      d.x = x
      d.y = y
      d.r = r
      d.lvl = lvl
      droplet_circles[#droplet_circles + 1] = d
    end

    local function is_px_solid(px, py)
      if px < 0 or px >= w or py < 0 or py >= h then return false end
      local cx_m = px >> 3
      local cy_m = py >> 3
      local ci_m = cy_m * cols + cx_m + 1
      local m = cell_mask[ci_m]
      if m == nil then m = get_cell_mask(cx_m, cy_m) end
      return ((m >> (((py & 7) << 3) + (px & 7))) & 1) ~= 0
    end

    local function finalize_cascade_chain(ch)
      local xs = ch.xs
      local ys = ch.ys
      local ws = ch.ws
      local lvls = ch.lvls
      local cxs = ch.cxs
      local cys = ch.cys
      local n = ch.n
      local s0 = ch.first_slice
      local sn = ch.last_slice
      local s0_cx = (s0.cx0 + s0.cx1) >> 1
      local sn_cx = (sn.cx0 + sn.cx1) >> 1
      local head_cap = false
      local tail_cap = false

      if not ch.head_anchored then
        if s0.pool_l or s0.pool_r then
          local pcx = s0.pool_l and (s0.cx0 - 1) or (s0.cx1 + 1)
          local pi = s0.cy * cols + pcx + 1
          local py_top = s0.cy * CELL
          local plv = level[pi]
          local py_surf = cell_btop[pi] or ((plv >= MAX_LVL) and py_top or (py_top + CELL - (plv >> 1)))
          local py_bot = py_top + CELL
          local ax = s0.pool_l and (s0.cx0 * CELL - 5) or ((s0.cx1 + 1) * CELL + 5)
          local ay = s0.y_mid
          if ay < py_surf + 4 then ay = py_surf + 4 end
          if ay > py_bot - 1.5 then ay = py_bot - 1.5 end
          for k = n, 1, -1 do
            xs[k + 1] = xs[k]; ys[k + 1] = ys[k]; ws[k + 1] = ws[k]; lvls[k + 1] = lvls[k]
            cxs[k + 1] = cxs[k]; cys[k + 1] = cys[k]
          end
          xs[1] = ax; ys[1] = ay; ws[1] = s0.w_px; lvls[1] = s0.avg_lvl
          cxs[1] = s0_cx; cys[1] = s0.cy
          n = n + 1
          head_cap = false
        elseif s0.cy > 0 then
          local mid_cx = s0_cx
          local ai = (s0.cy - 1) * cols + mid_cx + 1
          local as = solid[ai]
          if as == -1 then as = read_solid(mid_cx, s0.cy - 1) end
          if as == 0 and level[ai] >= MIN_DRAW_LVL and stream_mark[ai] ~= stream_stamp then
            for k = n, 1, -1 do
              xs[k + 1] = xs[k]; ys[k + 1] = ys[k]; ws[k + 1] = ws[k]; lvls[k + 1] = lvls[k]
              cxs[k + 1] = cxs[k]; cys[k + 1] = cys[k]
            end
            xs[1] = s0.x_mid; ys[1] = s0.cy * CELL - 3; ws[1] = s0.w_px; lvls[1] = s0.avg_lvl
            cxs[1] = s0_cx; cys[1] = s0.cy
            n = n + 1
            head_cap = false
          else
            -- Check diagonal up-left / up-right for a feeding pond crest cell.
            local diag_pcx, diag_pi = nil, nil
            local pcy = s0.cy - 1
            if s0.cx0 > 0 then
              local dcx = s0.cx0 - 1
              local di = pcy * cols + dcx + 1
              local ds = solid[di]
              if ds == -1 then ds = read_solid(dcx, pcy) end
              if ds == 0 and level[di] >= MIN_DRAW_LVL and stream_mark[di] ~= stream_stamp then
                diag_pcx, diag_pi = dcx, di
              end
            end
            if not diag_pi and s0.cx1 + 1 < cols then
              local dcx = s0.cx1 + 1
              local di = pcy * cols + dcx + 1
              local ds = solid[di]
              if ds == -1 then ds = read_solid(dcx, pcy) end
              if ds == 0 and level[di] >= MIN_DRAW_LVL and stream_mark[di] ~= stream_stamp then
                diag_pcx, diag_pi = dcx, di
              end
            end
            if diag_pi then
              local py_top = pcy * CELL
              local plv = level[diag_pi]
              local py_surf = cell_btop[diag_pi] or ((plv >= MAX_LVL) and py_top or (py_top + CELL - (plv >> 1)))
              local py_bot = py_top + CELL
              local ax = (diag_pcx < s0.cx0) and (s0.cx0 * CELL - 4) or ((s0.cx1 + 1) * CELL + 4)
              local ay = py_surf + 4
              if ay > py_bot - 1.5 then ay = py_bot - 1.5 end
              for k = n, 1, -1 do
                xs[k + 1] = xs[k]; ys[k + 1] = ys[k]; ws[k + 1] = ws[k]; lvls[k + 1] = lvls[k]
                cxs[k + 1] = cxs[k]; cys[k + 1] = cys[k]
              end
              xs[1] = ax; ys[1] = ay; ws[1] = s0.w_px; lvls[1] = s0.avg_lvl
              cxs[1] = s0_cx; cys[1] = s0.cy
              n = n + 1
              head_cap = false
            else
              head_cap = true
            end
          end
        else
          head_cap = true
        end
      end

      if not ch.tail_anchored then
        local mid_cx = sn_cx
        if (sn.cy + 1) * CELL >= sea_y then
          n = n + 1
          xs[n] = sn.x_mid; ys[n] = sea_y + 1; ws[n] = sn.w_px; lvls[n] = sn.avg_lvl
          cxs[n] = sn_cx; cys[n] = sn.cy
          tail_cap = false
        elseif sn.cy + 1 < rows then
          local bi = (sn.cy + 1) * cols + mid_cx + 1
          local bs = solid[bi]
          if bs == -1 then bs = read_solid(mid_cx, sn.cy + 1) end
          if (bs == 0 and level[bi] >= MIN_DRAW_LVL and stream_mark[bi] ~= stream_stamp) or bs == 1 then
            n = n + 1
            xs[n] = sn.x_mid; ys[n] = (sn.cy + 1) * CELL + 3; ws[n] = sn.w_px; lvls[n] = sn.avg_lvl
            cxs[n] = sn_cx; cys[n] = sn.cy
            tail_cap = false
          else
            tail_cap = true
          end
        else
          tail_cap = false
        end
      end

      ch.n = n
      ch.head_cap = head_cap
      ch.tail_cap = tail_cap

      if ch.orig_slices == 1 then
        if n == 1 then
          push_droplet(s0_cx, s0.cy, s0.x_mid, s0.y_mid, s0.w_px, s0.avg_lvl)
          return
        end
        if head_cap and not ch.tail_anchored and n <= 2 then
          local dx = xs[2] - xs[1]
          local dy = ys[2] - ys[1]
          if dx * dx + dy * dy < 36.0 then
            push_droplet(s0_cx, s0.cy, s0.x_mid, s0.y_mid, s0.w_px, s0.avg_lvl)
            return
          end
        end
      end
      if n < 2 then
        push_droplet(s0_cx, s0.cy, s0.x_mid, s0.y_mid, s0.w_px, s0.avg_lvl)
        return
      end

      -- 1-pass 0.2/0.6/0.2 smoothing on interior vertices (endpoints pinned)
      -- so ribbons stay glued tightly to curved hillsides without stair-stepping.
      if n >= 3 then
        sm_x[1] = xs[1]; sm_y[1] = ys[1]; sm_w[1] = ws[1]
        sm_x[n] = xs[n]; sm_y[n] = ys[n]; sm_w[n] = ws[n]
        for k = 2, n - 1 do
          sm_x[k] = 0.2 * xs[k - 1] + 0.6 * xs[k] + 0.2 * xs[k + 1]
          sm_y[k] = 0.2 * ys[k - 1] + 0.6 * ys[k] + 0.2 * ys[k + 1]
          sm_w[k] = 0.2 * ws[k - 1] + 0.6 * ws[k] + 0.2 * ws[k + 1]
        end
        for k = 2, n - 1 do
          xs[k] = sm_x[k]; ys[k] = sm_y[k]; ws[k] = sm_w[k]
        end
      end

      -- Single-owner chunk partitioning: segment k -> k+1 belongs to ck iff
      -- vertex k's cell (cxs[k], cys[k]) lies inside [ck_cx0..ck_cx1] x [ck_cy0..ck_cy1].
      local k = 1
      while k <= n - 1 do
        local vx, vy = cxs[k], cys[k]
        if vx >= ck_cx0 and vx <= ck_cx1 and vy >= ck_cy0 and vy <= ck_cy1 then
          local sub_start = k
          local sub_end = k + 1
          while sub_end <= n - 1 do
            local vx2, vy2 = cxs[sub_end], cys[sub_end]
            if vx2 >= ck_cx0 and vx2 <= ck_cx1 and vy2 >= ck_cy0 and vy2 <= ck_cy1 then
              sub_end = sub_end + 1
            else
              break
            end
          end
          casc_out_used = casc_out_used + 1
          local out = casc_out_pool[casc_out_used]
          if not out then
            out = { xs = {}, ys = {}, ws = {}, lvls = {} }
            casc_out_pool[casc_out_used] = out
          end
          local oxs, oys, ows, olvls = out.xs, out.ys, out.ws, out.lvls
          local on = sub_end - sub_start + 1
          local min_x, max_x = xs[sub_start], xs[sub_start]
          local min_y, max_y = ys[sub_start], ys[sub_start]
          local max_w = ws[sub_start]
          for j = 1, on do
            local src = sub_start + j - 1
            local xk, yk, wk = xs[src], ys[src], ws[src]
            oxs[j] = xk; oys[j] = yk; ows[j] = wk; olvls[j] = lvls[src]
            if xk < min_x then min_x = xk elseif xk > max_x then max_x = xk end
            if yk < min_y then min_y = yk elseif yk > max_y then max_y = yk end
            if wk > max_w then max_w = wk end
          end
          local pad = max_w * 0.75 + 4
          out.n = on
          out.head_cap = (sub_start == 1) and head_cap or false
          out.tail_cap = (sub_end == n) and tail_cap or false
          out.head_tx, out.head_ty = nil, nil
          out.tail_tx, out.tail_ty = nil, nil
          if sub_start > 1 and sub_start < n then
            local dx = xs[sub_start + 1] - xs[sub_start - 1]
            local dy = ys[sub_start + 1] - ys[sub_start - 1]
            local len = math.sqrt(dx * dx + dy * dy)
            if len > 1e-4 then
              out.head_tx = dx / len
              out.head_ty = dy / len
            end
          end
          if sub_end > 1 and sub_end < n then
            local dx = xs[sub_end + 1] - xs[sub_end - 1]
            local dy = ys[sub_end + 1] - ys[sub_end - 1]
            local len = math.sqrt(dx * dx + dy * dy)
            if len > 1e-4 then
              out.tail_tx = dx / len
              out.tail_ty = dy / len
            end
          end
          out.min_x = min_x - pad
          out.max_x = max_x + pad
          out.min_y = min_y - pad
          out.max_y = max_y + pad
          cascade_chains[#cascade_chains + 1] = out
          k = sub_end + 1
        else
          k = k + 1
        end
      end
    end

    local function new_casc_chain(slice, head_anchored, parent_slice)
      casc_chain_used = casc_chain_used + 1
      local ch = casc_chain_pool[casc_chain_used]
      if not ch then
        ch = { xs = {}, ys = {}, ws = {}, lvls = {}, cxs = {}, cys = {} }
        casc_chain_pool[casc_chain_used] = ch
      end
      local xs, ys, ws, lvls, cxs, cys = ch.xs, ch.ys, ch.ws, ch.lvls, ch.cxs, ch.cys
      if parent_slice then
        xs[1] = parent_slice.x_mid
        ys[1] = parent_slice.y_mid
        ws[1] = parent_slice.w_px
        lvls[1] = parent_slice.avg_lvl
        cxs[1] = (parent_slice.cx0 + parent_slice.cx1) >> 1
        cys[1] = parent_slice.cy
        xs[2] = slice.x_mid
        ys[2] = slice.y_mid
        ws[2] = slice.w_px
        lvls[2] = slice.avg_lvl
        cxs[2] = (slice.cx0 + slice.cx1) >> 1
        cys[2] = slice.cy
        ch.n = 2
        ch.orig_slices = 2
        ch.first_slice = parent_slice
      else
        xs[1] = slice.x_mid
        ys[1] = slice.y_mid
        ws[1] = slice.w_px
        lvls[1] = slice.avg_lvl
        cxs[1] = (slice.cx0 + slice.cx1) >> 1
        cys[1] = slice.cy
        ch.n = 1
        ch.orig_slices = 1
        ch.first_slice = slice
      end
      ch.last_slice = slice
      ch.prev_slice = slice
      ch.head_anchored = head_anchored
      ch.tail_anchored = false
      ch.head_cap = false
      ch.tail_cap = false
      return ch
    end

    local MAX_SLICE_CELLS = 3
    if found_min_y <= found_max_y then
    for cy = found_min_y, found_max_y do
      local y0 = cy * CELL
      if y0 >= sea_y then break end
      local wmin = row_wmin[cy]
      local wmax = row_wmax[cy]
      local row_slice_n = 0
      if wmin and wmax and wmin <= wmax then
        local base = cy * cols
        local below_base = (cy + 1) * cols
        local is_last_row = (cy + 1 >= rows) or ((cy + 1) * CELL >= sea_y)
        local next_run_n = 0
        local wf_next_n = 0
        local row_y2 = y0 + CELL
        if row_y2 > sea_y then row_y2 = sea_y end
        local cx = wmin
        while cx <= wmax do
          local i = base + cx + 1
          local lv = level[i]
          if lv >= MIN_DRAW_LVL then
            if stream_mark[i] == stream_stamp then
              local sx0 = cx
              cx = cx + 1
              while cx <= wmax do
                local i2 = base + cx + 1
                if level[i2] < MIN_DRAW_LVL or stream_mark[i2] ~= stream_stamp then break end
                cx = cx + 1
              end
              local sx1 = cx - 1
              local run_len = sx1 - sx0 + 1
              local n_chunks = (run_len + MAX_SLICE_CELLS - 1) // MAX_SLICE_CELLS
              local base_sz = run_len // n_chunks
              local rem_sz = run_len - base_sz * n_chunks
              local cur_x = sx0
              for ci_idx = 1, n_chunks do
                local sz = base_sz + ((ci_idx <= rem_sz) and 1 or 0)
                local cx0 = cur_x
                local cx1 = cur_x + sz - 1
                cur_x = cur_x + sz
                local adj_l = (ci_idx > 1)
                local adj_r = (ci_idx < n_chunks)
                local sum_lvl = 0
                local any_open_below = false
                for x = cx0, cx1 do
                  local xi = base + x + 1
                  sum_lvl = sum_lvl + level[xi]
                  if not is_last_row and not any_open_below then
                    local bi = below_base + x + 1
                    local bs = solid[bi]
                    if bs == -1 then bs = read_solid(x, cy + 1) end
                    if bs == 0 and level[bi] < MAX_LVL then
                      any_open_below = true
                    end
                  end
                end
                local cnt = cx1 - cx0 + 1
                local avg_lvl = sum_lvl / cnt
                local x_mid = ((cx0 + cx1 + 1) * CELL) * 0.5
                local y_mid
                if any_open_below then
                  y_mid = y0 + CELL * 0.5
                else
                  local half_h = (avg_lvl * CELL) / (2 * MAX_LVL)
                  if half_h < 2.0 then half_h = 2.0 end
                  y_mid = y0 + CELL - half_h
                end
                local w_px
                if adj_l or adj_r then
                  w_px = cnt * CELL
                elseif cnt == 1 then
                  w_px = CELL * (0.82 + 0.35 * avg_lvl / MAX_LVL)
                  if w_px < 7.0 then w_px = 7.0 end
                else
                  w_px = cnt * CELL * (0.82 + 0.24 * avg_lvl / MAX_LVL)
                end

                if not adj_l and not adj_r then
                  -- Fast open-air skip: avoid 40-pixel probing when surrounding coarse cells are all open.
                  local near_sol = false
                  if (cx0 > 0 and read_solid(cx0 - 1, cy) == 1)
                    or (cx0 > 1 and read_solid(cx0 - 2, cy) == 1)
                    or (cx1 + 1 < cols and read_solid(cx1 + 1, cy) == 1)
                    or (cx1 + 2 < cols and read_solid(cx1 + 2, cy) == 1)
                    or (cy + 1 < rows and read_solid(cx0, cy + 1) == 1)
                    or (cy + 2 < rows and read_solid(cx0, cy + 2) == 1)
                    or (cnt > 1 and cy + 1 < rows and read_solid(cx1, cy + 1) == 1)
                    or (cnt > 1 and cy + 2 < rows and read_solid(cx1, cy + 2) == 1) then
                    near_sol = true
                  end
                  if near_sol then
                  -- Exact per-pixel terrain-surface snapping with 3.5px tuck so
                  -- GPU occluded_by={"terrain"} carves the ribbon flush to grass.
                  local px0 = math.floor(x_mid)
                  local py0 = math.floor(y_mid)
                  local wall_r, dr = nil, nil
                  for d = 1, 14 do
                    if is_px_solid(px0 + d, py0) then
                      wall_r = px0 + d
                      dr = d
                      break
                    end
                  end
                  local wall_l, dl = nil, nil
                  for d = 1, 14 do
                    if is_px_solid(px0 - d, py0) then
                      wall_l = px0 - d
                      dl = d
                      break
                    end
                  end
                  local wall_b, db = nil, nil
                  for d = 1, 12 do
                    if is_px_solid(px0, py0 + d) then
                      wall_b = py0 + d
                      db = d
                      break
                    end
                  end

                  if wall_l and wall_r and (wall_r - wall_l) <= w_px + 6 then
                    x_mid = (wall_l + wall_r) * 0.5
                    w_px = (wall_r - wall_l) + 4.0
                  elseif wall_r and (not wall_l or dr <= dl) then
                    w_px = w_px + 3.5
                    x_mid = wall_r + 3.5 - w_px * 0.5
                    if wall_b and db <= 10 then
                      local ny = y_mid + 1.5
                      local lim = wall_b + 1.0
                      y_mid = (ny < lim) and ny or lim
                    end
                  elseif wall_l then
                    w_px = w_px + 3.5
                    x_mid = wall_l - 3.5 + w_px * 0.5
                    if wall_b and db <= 10 then
                      local ny = y_mid + 1.5
                      local lim = wall_b + 1.0
                      y_mid = (ny < lim) and ny or lim
                    end
                  elseif wall_b then
                    w_px = w_px + 3.0
                    y_mid = wall_b + 3.0 - w_px * 0.5
                  end
                  end
                end

                local pool_l = false
                if not adj_l and cx0 > 0 then
                  local li = base + cx0
                  local ls = solid[li]
                  if ls == -1 then ls = read_solid(cx0 - 1, cy) end
                  pool_l = (ls == 0 and level[li] >= MIN_DRAW_LVL and stream_mark[li] ~= stream_stamp)
                end
                local pool_r = false
                if not adj_r and cx1 + 1 < cols then
                  local ri = base + cx1 + 2
                  local rs = solid[ri]
                  if rs == -1 then rs = read_solid(cx1 + 1, cy) end
                  pool_r = (rs == 0 and level[ri] >= MIN_DRAW_LVL and stream_mark[ri] ~= stream_stamp)
                end

                slice_used = slice_used + 1
                local sl = slice_pool[slice_used]
                if not sl then
                  sl = {}
                  slice_pool[slice_used] = sl
                end
                sl.cx0 = cx0; sl.cx1 = cx1; sl.cy = cy
                sl.cnt = cnt; sl.avg_lvl = avg_lvl
                sl.x_mid = x_mid; sl.y_mid = y_mid; sl.w_px = w_px
                sl.pool_l = pool_l; sl.pool_r = pool_r
                sl.any_open_below = any_open_below
                row_slice_n = row_slice_n + 1
                row_slices[row_slice_n] = sl
              end
            else
              local raw_top = (lv >= MAX_LVL) and y0 or (y0 + CELL - (lv >> 1))
              local ins = inset_y[i]
              local btop = (ins and ins > raw_top) and ins or raw_top
              if btop >= row_y2 then
                -- Entire slice sits inside the wave ceiling: keep body invisible, only waves draw here.
                -- Still record cell_btop when the wave ends at or inside the row directly below so
                -- Pass D fills solid==1 floor cells sitting right under the wave butt-joint.
                if btop < row_y2 + CELL then
                  if cell_btop[i] == nil then
                    btop_n = btop_n + 1
                    btop_keys[btop_n] = i
                  end
                  cell_btop[i] = btop
                end
                cx = cx + 1
              else
                if cell_btop[i] == nil then
                  btop_n = btop_n + 1
                  btop_keys[btop_n] = i
                end
                cell_btop[i] = btop
                local fins = fx_y[i]
                local fx_top = (fins and fins > raw_top) and fins or raw_top
                local can_extend = (lv >= MAX_LVL)
                local top_flush = (lv >= MAX_LVL and btop == y0 and fx_top == y0)
                local rx0 = cx
                local in_ck_y = (cy >= ck_cy0 and cy <= ck_cy1)
                local pad_b = is_last_row
                if not pad_b then
                  local bi = below_base + cx + 1
                  local bs = solid[bi]
                  if bs == -1 then bs = read_solid(cx, cy + 1) end
                  pad_b = (bs == 1)
                end
                cx = cx + 1
                while cx <= wmax do
                  local i2 = base + cx + 1
                  local lv2 = level[i2]
                  if lv2 < MIN_DRAW_LVL or stream_mark[i2] == stream_stamp then break end
                  local raw_top2 = (lv2 >= MAX_LVL) and y0 or (y0 + CELL - (lv2 >> 1))
                  local ins2 = inset_y[i2]
                  local btop2 = (ins2 and ins2 > raw_top2) and ins2 or raw_top2
                  if btop2 >= row_y2 then break end
                  local fins2 = fx_y[i2]
                  local fx_top2 = (fins2 and fins2 > raw_top2) and fins2 or raw_top2
                  local can_extend2 = (lv2 >= MAX_LVL)
                  local top_flush2 = (lv2 >= MAX_LVL and btop2 == y0 and fx_top2 == y0)
                  if btop2 ~= btop or fx_top2 ~= fx_top or can_extend2 ~= can_extend or top_flush2 ~= top_flush then break end
                  if cell_btop[i2] == nil then
                    btop_n = btop_n + 1
                    btop_keys[btop_n] = i2
                  end
                  cell_btop[i2] = btop2
                  if not pad_b then
                    local bi2 = below_base + cx + 1
                    local bs2 = solid[bi2]
                    if bs2 == -1 then bs2 = read_solid(cx, cy + 1) end
                    if bs2 == 1 then pad_b = true end
                  end
                  cx = cx + 1
                end
                local rx1 = cx - 1
                if in_ck_y then
                  local ex0 = (rx0 < ck_cx0) and ck_cx0 or rx0
                  local ex1 = (rx1 > ck_cx1) and ck_cx1 or rx1
                  if ex0 <= ex1 then
                    local pad_l = false
                    if ex0 > 0 and ex0 == rx0 then
                      local ls = solid[base + ex0]
                      if ls == -1 then ls = read_solid(ex0 - 1, cy) end
                      pad_l = (ls == 1)
                    end
                    local pad_r = false
                    if ex1 + 1 < cols and ex1 == rx1 then
                      local rs = solid[base + ex1 + 2]
                      if rs == -1 then rs = read_solid(ex1 + 1, cy) end
                      pad_r = (rs == 1)
                    end
                    local key = ((ex0 * 65536 + ex1) * 4) + (pad_l and 1 or 0) + (pad_r and 2 or 0)
                    local prev = prev_runs[key]
                    if prev and top_flush and prev.full and prev.y2 == y0 then
                      prev.y2 = row_y2
                      prev.pad_b = pad_b
                      next_runs[key] = prev
                      next_run_n = next_run_n + 1
                      next_run_keys[next_run_n] = key
                    else
                      body_used = body_used + 1
                      local rect = body_pool[body_used]
                      if not rect then
                        rect = {}
                        body_pool[body_used] = rect
                      end
                      local rx2 = (ex1 + 1) * CELL
                      if rx2 > w then rx2 = w end
                      rect.x1 = ex0 * CELL
                      rect.y1 = btop
                      rect.fx_y1 = fx_top
                      rect.x2 = rx2
                      rect.y2 = row_y2
                      rect.full = can_extend
                      rect.pad_l = pad_l
                      rect.pad_r = pad_r
                      rect.pad_b = pad_b
                      rect.has_wave = (ins ~= nil)
                      body_rects[#body_rects + 1] = rect
                      if can_extend then
                        next_runs[key] = rect
                        next_run_n = next_run_n + 1
                        next_run_keys[next_run_n] = key
                      end
                    end
                  end
                end
              end
            end
          else
            cx = cx + 1
          end
        end

        for k = 1, prev_run_n do prev_runs[prev_run_keys[k]] = nil end
        prev_runs, next_runs = next_runs, prev_runs
        prev_run_keys, next_run_keys = next_run_keys, prev_run_keys
        prev_run_n = next_run_n

        for k = 1, wf_prev_n do wf_prev[wf_prev_keys[k]] = nil end
        wf_prev, wf_next = wf_next, wf_prev
        wf_prev_keys, wf_next_keys = wf_next_keys, wf_prev_keys
        wf_prev_n = wf_next_n
      else
        for k = 1, prev_run_n do prev_runs[prev_run_keys[k]] = nil end
        prev_run_n = 0
        for k = 1, wf_prev_n do wf_prev[wf_prev_keys[k]] = nil end
        wf_prev_n = 0
      end

      -- Pass C-3: Link this row's stream slices to active cascade chains.
      for ai = 1, casc_active_n do
        local ch = casc_active[ai]
        ch.prev_slice = ch.last_slice
        casc_claimed[ai] = false
      end
      casc_next_n = 0
      for si = 1, row_slice_n do
        local sl = row_slices[si]
        local best_ai = nil
        local best_dx = 1e9
        for ai = 1, casc_active_n do
          if not casc_claimed[ai] then
            local ls = casc_active[ai].prev_slice
            if sl.cx0 <= ls.cx1 + 1 and sl.cx1 >= ls.cx0 - 1 then
              local dx = sl.x_mid - ls.x_mid
              if dx < 0 then dx = -dx end
              if dx < best_dx then
                best_dx = dx
                best_ai = ai
              end
            end
          end
        end
        if best_ai then
          casc_claimed[best_ai] = true
          local ch = casc_active[best_ai]
          local nn = ch.n + 1
          ch.n = nn
          ch.orig_slices = ch.orig_slices + 1
          ch.xs[nn] = sl.x_mid
          ch.ys[nn] = sl.y_mid
          ch.ws[nn] = sl.w_px
          ch.lvls[nn] = sl.avg_lvl
          ch.cxs[nn] = (sl.cx0 + sl.cx1) >> 1
          ch.cys[nn] = sl.cy
          ch.last_slice = sl
          casc_next_n = casc_next_n + 1
          casc_next[casc_next_n] = ch
        else
          -- Fork check: does this slice touch an already-claimed chain from row cy - 1?
          local parent_ai = nil
          local parent_dx = 1e9
          for ai = 1, casc_active_n do
            if casc_claimed[ai] then
              local ls = casc_active[ai].prev_slice
              if sl.cx0 <= ls.cx1 + 1 and sl.cx1 >= ls.cx0 - 1 then
                local dx = sl.x_mid - ls.x_mid
                if dx < 0 then dx = -dx end
                if dx < parent_dx then
                  parent_dx = dx
                  parent_ai = ai
                end
              end
            end
          end
          local ch
          if parent_ai then
            ch = new_casc_chain(sl, true, casc_active[parent_ai].prev_slice)
          else
            ch = new_casc_chain(sl, false, nil)
          end
          casc_next_n = casc_next_n + 1
          casc_next[casc_next_n] = ch
        end
      end
      -- Finalize unmatched chains (checking for merge into a slice on row cy).
      for ai = 1, casc_active_n do
        if not casc_claimed[ai] then
          local ch = casc_active[ai]
          local ls = ch.prev_slice
          local merge_sl = nil
          local merge_dx = 1e9
          for si = 1, row_slice_n do
            local sl = row_slices[si]
            if sl.cx0 <= ls.cx1 + 1 and sl.cx1 >= ls.cx0 - 1 then
              local dx = sl.x_mid - ls.x_mid
              if dx < 0 then dx = -dx end
              if dx < merge_dx then
                merge_dx = dx
                merge_sl = sl
              end
            end
          end
          if merge_sl then
            local nn = ch.n + 1
            ch.n = nn
            ch.xs[nn] = merge_sl.x_mid
            ch.ys[nn] = merge_sl.y_mid
            ch.ws[nn] = merge_sl.w_px
            ch.lvls[nn] = merge_sl.avg_lvl
            ch.cxs[nn] = (merge_sl.cx0 + merge_sl.cx1) >> 1
            ch.cys[nn] = merge_sl.cy
            ch.tail_anchored = true
          end
          finalize_cascade_chain(ch)
        end
      end
      casc_active, casc_next = casc_next, casc_active
      casc_active_n = casc_next_n
    end
    for ai = 1, casc_active_n do
      finalize_cascade_chain(casc_active[ai])
    end
    end
    g._casc_active, g._casc_next = casc_active, casc_next
    g._prev_runs, g._next_runs = prev_runs, next_runs
    g._prev_run_keys, g._next_run_keys = prev_run_keys, next_run_keys
    g._prev_run_n = prev_run_n
    g._wf_prev, g._wf_next = wf_prev, wf_next
    g._wf_prev_keys, g._wf_next_keys = wf_prev_keys, wf_next_keys
    g._wf_prev_n = wf_prev_n

    -- Pass D: Exact 64-bit bitboard flood-fill border fill strictly inside
    --         solid == 1 cells adjacent to non-falling water (always 1x1 exact,
    --         zero pairs(), zero push_border closure, cached entry reuse).
    local NOT_L = ~0x0101010101010101
    local NOT_R = ~0x8080808080808080
    local b_stamp = g._border_stamp_id + 1
    g._border_stamp_id = b_stamp
    local border_stamp = g._border_stamp
    local border_list = g._border_list
    local bl_len = 0

    for k = 1, btop_n do
      local ci = btop_keys[k]
      local z = ci - 1
      local cy = z // cols
      local cx = z - cy * cols
      local row_c = cy * cols
      local y_ok = (row_c // cols) * CELL < sea_y
      if y_ok then
        -- left
        if cx > 0 then
          local si = ci - 1
          if border_stamp[si] ~= b_stamp then
            local s = solid[si]
            if s == -1 then s = read_solid(cx - 1, cy) end
            if s == 1 then
              border_stamp[si] = b_stamp
              bl_len = bl_len + 1; border_list[bl_len] = cx - 1
              bl_len = bl_len + 1; border_list[bl_len] = cy
            end
          end
        end
        -- right
        if cx + 1 < cols then
          local si = ci + 1
          if border_stamp[si] ~= b_stamp then
            local s = solid[si]
            if s == -1 then s = read_solid(cx + 1, cy) end
            if s == 1 then
              border_stamp[si] = b_stamp
              bl_len = bl_len + 1; border_list[bl_len] = cx + 1
              bl_len = bl_len + 1; border_list[bl_len] = cy
            end
          end
        end
      end
      -- up
      if cy > 0 then
        local si = ci - cols
        if border_stamp[si] ~= b_stamp and (cy - 1) * CELL < sea_y then
          local s = solid[si]
          if s == -1 then s = read_solid(cx, cy - 1) end
          if s == 1 then
            border_stamp[si] = b_stamp
            bl_len = bl_len + 1; border_list[bl_len] = cx
            bl_len = bl_len + 1; border_list[bl_len] = cy - 1
          end
        end
      end
      -- down
      if cy + 1 < rows and (cy + 1) * CELL < sea_y then
        local si = ci + cols
        if border_stamp[si] ~= b_stamp then
          local s = solid[si]
          if s == -1 then s = read_solid(cx, cy + 1) end
          if s == 1 then
            border_stamp[si] = b_stamp
            bl_len = bl_len + 1; border_list[bl_len] = cx
            bl_len = bl_len + 1; border_list[bl_len] = cy + 1
          end
        end
      end
    end

    local prev_er = g._prev_edge_row
    local curr_er = g._curr_edge_row
    local prev_er_keys = g._prev_er_keys
    local curr_er_keys = g._curr_er_keys
    local prev_er_n = g._prev_er_n

    for bi = 1, bl_len, 2 do
      local sx = border_list[bi]
      local sy = border_list[bi + 1]
      if sx >= ck_cx0 and sx <= ck_cx1 and sy >= ck_cy0 and sy <= ck_cy1 then
      local bx = sx * CELL
      local by = sy * CELL
      local row_base = sy * cols

      local up_btop = (sy > 0) and cell_btop[row_base - cols + sx + 1] or nil
      local w_up = (up_btop ~= nil) and (up_btop < by + CELL)
      local w_down = false
      if sy + 1 < rows and (sy + 1) * CELL < sea_y then
        local di = row_base + cols + sx + 1
        if cell_btop[di] ~= nil and inset_y[di] == nil and level[di] >= MAX_LVL then
          w_down = true
        end
      end
      local left_btop = (sx > 0) and cell_btop[row_base + sx] or nil
      if left_btop and left_btop >= by + CELL then left_btop = nil end
      local right_btop = (sx + 1 < cols) and cell_btop[row_base + sx + 2] or nil
      if right_btop and right_btop >= by + CELL then right_btop = nil end
      local w_left = (left_btop ~= nil)
      local w_right = (right_btop ~= nil)

      if w_up or w_down or w_left or w_right then
        local si_cell = row_base + sx + 1
        local pure_down = w_down and (not w_up) and (not w_left) and (not w_right)
        local solid_above = false
        if pure_down and sy > 0 then
          local asi = row_base - cols + sx + 1
          local as = solid[asi]
          if as == -1 then as = read_solid(sx, sy - 1) end
          solid_above = (as == 1)
        end
        local up_k = (w_up and up_btop > by) and (up_btop - by) or 0
        local left_k = 0
        if left_btop then
          left_k = left_btop - by + 1
          if left_k < 1 then left_k = 1 elseif left_k > 15 then left_k = 15 end
        end
        local right_k = 0
        if right_btop then
          right_k = right_btop - by + 1
          if right_k < 1 then right_k = 1 elseif right_k > 15 then right_k = 15 end
        end
        local sea_clamp = (by + CELL > sea_y) and (sea_y - by) or CELL
        if sea_clamp < 0 then sea_clamp = 0 elseif sea_clamp > CELL then sea_clamp = CELL end
        local mver = mask_ver[si_cell] or 0
        local ckey = (mver << 22)
          | (up_k << 19)
          | (sea_clamp << 15)
          | ((w_up and 1 or 0) << 14)
          | ((w_down and 1 or 0) << 13)
          | ((solid_above and 1 or 0) << 12)
          | (left_k << 6)
          | right_k

        local cached = border_cache[si_cell]
        if cached and cached.key == ckey then
          local crects = cached.rects
          for ri = 1, #crects do
            edge_rects[#edge_rects + 1] = crects[ri]
          end
        else
          local clamp_y
          if w_down then
            clamp_y = by
          else
            local cy_min = by + CELL
            if w_up then
              local uy = (up_btop > by) and up_btop or by
              if uy < cy_min then cy_min = uy end
            end
            if left_btop and left_btop < cy_min then cy_min = left_btop end
            if right_btop and right_btop < cy_min then cy_min = right_btop end
            clamp_y = (cy_min < by) and by or cy_min
          end

          local cmask = cell_mask[si_cell]
          if cmask == nil then cmask = get_cell_mask(sx, sy) end
          local ry0 = clamp_y - by
          if ry0 < 0 then ry0 = 0 end
          local ry1 = sea_y - 1 - by
          if ry1 > CELL - 1 then ry1 = CELL - 1 end
          local rx1_max = w - 1 - bx
          if rx1_max > CELL - 1 then rx1_max = CELL - 1 end
          local clamp_mask = 0
          if ry0 <= ry1 and rx1_max >= 0 then
            local col_bits = (rx1_max == 7) and 0xFF or ((1 << (rx1_max + 1)) - 1)
            for ly = ry0, ry1 do
              clamp_mask = clamp_mask | (col_bits << (ly << 3))
            end
          end

          local raw_air = (~cmask) & clamp_mask
          local air = raw_air
          if pure_down and not solid_above then
            local c = cmask
            c = c | (c << 8)
            c = c | (c << 16)
            c = c | (c << 32)
            air = air & c
          end

          local vis = 0
          if w_up then vis = vis | (0xFF << (up_k << 3)) end
          if w_down then vis = vis | 0xFF00000000000000 end
          if w_left then
            local lrow = left_btop - by
            if lrow < 0 then lrow = 0 end
            if lrow < CELL then
              vis = vis | (0x0101010101010101 << (lrow << 3))
            end
          end
          if w_right then
            local rrow = right_btop - by
            if rrow < 0 then rrow = 0 end
            if rrow < CELL then
              vis = vis | (0x8080808080808080 << (rrow << 3))
            end
          end
          vis = vis & air

          if vis ~= 0 then
            for _ = 1, 14 do
              local nxt = (vis | (vis >> 8) | (vis << 8) | ((vis & NOT_L) >> 1) | ((vis & NOT_R) << 1)) & air
              if nxt == vis then break end
              vis = nxt
            end
          end

          local cell_rects
          if cached then
            cached.key = ckey
            cell_rects = cached.rects
          else
            cell_rects = {}
            border_cache[si_cell] = { key = ckey, rects = cell_rects }
          end
          local cr_len = 0

          if vis ~= 0 then
            if vis == raw_air then
              local x2 = bx + CELL
              if x2 > w then x2 = w end
              local y2 = by + CELL
              if y2 > sea_y then y2 = sea_y end
              if x2 > bx and y2 > clamp_y then
                cr_len = 1
                local r = cell_rects[1]
                if not r then
                  r = {}
                  cell_rects[1] = r
                end
                r.x1 = bx; r.y1 = clamp_y; r.x2 = x2; r.y2 = y2
                edge_rects[#edge_rects + 1] = r
              end
            else
              -- Thin wall / girder: exact 1x1 horizontally + vertically RLE-merged rects.
              for k = 1, prev_er_n do prev_er[prev_er_keys[k]] = nil end
              prev_er_n = 0
              for ly = 0, 7 do
                local row_bits = (vis >> (ly << 3)) & 0xFF
                if row_bits ~= 0 then
                  local curr_er_n = 0
                  local y1 = by + ly
                  local y2 = y1 + 1
                  if y2 > sea_y then y2 = sea_y end
                  local lx = 0
                  while lx < 8 do
                    if ((row_bits >> lx) & 1) ~= 0 then
                      local rx0 = lx
                      lx = lx + 1
                      while lx < 8 and ((row_bits >> lx) & 1) ~= 0 do
                        lx = lx + 1
                      end
                      local rx1 = lx - 1
                      local x1 = bx + rx0
                      local x2 = bx + rx1 + 1
                      if x2 > w then x2 = w end
                      if x2 > x1 and y2 > y1 then
                        local key = rx0 * 16 + rx1
                        local pr = prev_er[key]
                        if pr and pr.y2 == y1 then
                          pr.y2 = y2
                          curr_er[key] = pr
                        else
                          cr_len = cr_len + 1
                          local r = cell_rects[cr_len]
                          if not r then
                            r = {}
                            cell_rects[cr_len] = r
                          end
                          r.x1 = x1; r.y1 = y1; r.x2 = x2; r.y2 = y2
                          edge_rects[#edge_rects + 1] = r
                          curr_er[key] = r
                        end
                        curr_er_n = curr_er_n + 1
                        curr_er_keys[curr_er_n] = key
                      end
                    else
                      lx = lx + 1
                    end
                  end
                  for k = 1, prev_er_n do prev_er[prev_er_keys[k]] = nil end
                  prev_er, curr_er = curr_er, prev_er
                  prev_er_keys, curr_er_keys = curr_er_keys, prev_er_keys
                  prev_er_n = curr_er_n
                else
                  for k = 1, prev_er_n do prev_er[prev_er_keys[k]] = nil end
                  prev_er_n = 0
                end
              end
            end
          end
          for ri = cr_len + 1, #cell_rects do cell_rects[ri] = nil end
        end
      end
      end
    end
    for k = 1, prev_er_n do prev_er[prev_er_keys[k]] = nil end
    g._prev_edge_row, g._curr_edge_row = prev_er, curr_er
    g._prev_er_keys, g._curr_er_keys = prev_er_keys, curr_er_keys
    g._prev_er_n = 0
    g._col_surf_n = col_surf_n
    g._inset_n = inset_n
    g._fx_n = fx_n
    g._btop_n = btop_n
    g._exp_stamp = exp_stamp
    g._cand_stamp = cand_stamp

    local has_w = (#body_rects > 0 or #edge_rects > 0 or #surface_spans > 0 or #cascade_chains > 0 or #droplet_circles > 0)
    ck.has_water = has_w
    set_chunk_wet(ck, has_w)
    ck.geom_version = ck.geom_version + 1
  end

  -- Public geometry rebuild: rebuilds ONLY dirty 32x32 chunks.
  -- When `budget` is given with a view rect, prioritizes visible dirty chunks
  -- up to `max_total` and rebuilds at most `budget` off-screen dirty chunks.
  function g:rebuild_geometry(view_l, view_t, view_r, view_b, budget, max_total)
    if not g.has_dirty then return end

    -- Fallback for tests/callers that mutate g.level[] and set g.has_dirty = true
    -- without going through mark_dirty_cell / mark_dirty_span.
    if g.dirty_chunk_n == 0 then
      local y0 = (g.wet_min_y > 0) and g.wet_min_y or 0
      local y1 = (g.wet_max_y < rows - 1) and g.wet_max_y or (rows - 1)
      local ccy0 = y0 >> CHUNK_SHIFT
      local ccy1 = y1 >> CHUNK_SHIFT
      if ccy0 < 0 then ccy0 = 0 end
      if ccy1 >= chunk_rows then ccy1 = chunk_rows - 1 end
      for ccy = ccy0, ccy1 do
        for ccx = 0, chunk_cols - 1 do
          mark_chunk_dirty(ccx, ccy)
        end
      end
    end

    local dn = g.dirty_chunk_n
    if not budget or not view_l or dn <= budget then
      for i = 1, dn do
        local ck = dirty_chunks[i]
        dirty_chunks[i] = nil
        if ck then
          ck.in_dirty = false
          if ck.dirty then
            ck.dirty = false
            rebuild_chunk(ck)
          end
        end
      end
      g.dirty_chunk_n = 0
      g.has_dirty = false
    else
      local limit = max_total or math.max(32, budget * 2)
      local total_done = 0
      local off_done = 0
      local remain = 0
      -- Pass 1: rebuild visible dirty chunks first (up to `limit`).
      for i = 1, dn do
        local ck = dirty_chunks[i]
        dirty_chunks[i] = nil
        if ck then
          local in_view = (ck.x2 >= view_l and ck.x1 <= view_r and ck.y2 >= view_t and ck.y1 <= view_b)
          if in_view and total_done < limit then
            ck.in_dirty = false
            if ck.dirty then
              ck.dirty = false
              rebuild_chunk(ck)
              total_done = total_done + 1
            end
          else
            remain = remain + 1
            dirty_chunks[remain] = ck
          end
        end
      end
      -- Pass 2: rebuild up to `budget` off-screen dirty chunks while under `limit`.
      if off_done < budget and total_done < limit and remain > 0 then
        local rn = remain
        remain = 0
        for i = 1, rn do
          local ck = dirty_chunks[i]
          dirty_chunks[i] = nil
          if ck then
            if off_done < budget and total_done < limit then
              ck.in_dirty = false
              if ck.dirty then
                ck.dirty = false
                rebuild_chunk(ck)
                off_done = off_done + 1
                total_done = total_done + 1
              end
            else
              remain = remain + 1
              dirty_chunks[remain] = ck
            end
          end
        end
      end
      g.dirty_chunk_n = remain
      g.has_dirty = (remain > 0)
    end

    -- Sync flat top-level arrays on small/normal maps for backwards compatibility.
    if g.num_chunks <= 32 then
      local br = g.body_rects; for i = 1, #br do br[i] = nil end
      local er = g.edge_rects; for i = 1, #er do er[i] = nil end
      local ss = g.surface_spans; for i = 1, #ss do ss[i] = nil end
      local cc = g.cascade_chains; for i = 1, #cc do cc[i] = nil end
      local dc = g.droplet_circles; for i = 1, #dc do dc[i] = nil end
      local wfr = g.waterfall_rects; for i = 1, #wfr do wfr[i] = nil end
      for ci = 1, #wet_chunks do
        local ck = wet_chunks[ci]
        local t
        t = ck.body_rects; for j = 1, #t do br[#br + 1] = t[j] end
        t = ck.edge_rects; for j = 1, #t do er[#er + 1] = t[j] end
        t = ck.surface_spans; for j = 1, #t do ss[#ss + 1] = t[j] end
        t = ck.cascade_chains; for j = 1, #t do cc[#cc + 1] = t[j] end
        t = ck.droplet_circles; for j = 1, #t do dc[#dc + 1] = t[j] end
      end
    end

    g.geom_version = g.geom_version + 1
    if not g:is_active() and not g.has_dirty then
      g.edge_settled = true
    end
  end

  -- The sea rose from `from_y` to `to_y`: the land it covers is washed away,
  -- and pools it covers are part of it.
  local function sea_rose(from_y, to_y)
    local cy0 = math.max(0, math.floor((to_y - 1) / CELL))
    local cy1 = math.min(rows - 1, math.floor((from_y - 1) / CELL))
    local cell_mask = g._cell_mask
    local mask_ver = g._mask_ver
    local border_cache = g._border_cache
    for cy = cy0, cy1 do
      local base = cy * cols
      local submerged = cy * CELL >= to_y
      local opened, wet = false, false
      for i = base + 1, base + cols do
        cell_mask[i] = nil
        border_cache[i] = nil
        mask_ver[i] = (mask_ver[i] or 0) + 1
        if solid[i] == 1 and (submerged or sample_cell(i - base - 1, cy) == 0) then
          solid[i] = 0
          opened = true
        end
        if level[i] > 0 then
          wet = true
          if submerged then level[i] = 0 end
        end
        if submerged then static_cell[i] = 0 end
      end
      if opened then
        wake_row(cy - 1)
        mark_dirty(cy - 1)
      end
      if opened or wet then
        wake_row(cy)
        mark_dirty(cy)
      end
    end
  end

  -- Pixels to raise the sea by this frame, for the water drained into it.
  function g:consume_sea_rise()
    if g.sea_rise_cooldown > 0 then
      g.sea_rise_cooldown = g.sea_rise_cooldown - 1
      return 0
    end
    local px = math.min(g.sea_volume_acc // g.sea_rise_threshold, g.sea_rise_max_per_step)
    if px > 0 then
      g.sea_volume_acc = g.sea_volume_acc - px * g.sea_rise_threshold
      g.sea_rise_cooldown = g.sea_rise_interval - 1
    end
    return px
  end

  -- One deterministic simulation step:
  --   1) Gravity columns bottom-to-top
  --   2) Symmetric horizontal span relaxation with flat-pool snap & sleep
  function g:step(frame, sea_y, on_sea_drain, defer_geom)
    if sea_y and sea_y > 0 then
      local from_y = g.sea_y
      g.sea_y = sea_y
      if sea_y < from_y then sea_rose(from_y, sea_y) end
    end
    local max_y = g.active_max_y
    local min_y = g.active_min_y
    if g.has_flow then
      g.has_flow = false
      local fn = g.flow_row_n
      for k = 1, fn do
        local fcy = flow_rows[k]
        flow_rows[k] = nil
        if row_had_flow[fcy] then
          row_had_flow[fcy] = false
          local fc0 = row_flow_c0[fcy]
          local fc1 = row_flow_c1[fcy]
          row_flow_c0[fcy] = cols
          row_flow_c1[fcy] = -1
          local base = fcy * cols
          for cx = fc0, fc1 do
            local i = base + cx + 1
            flow_vx[i] = 0
            flow_vy[i] = 0
          end
        end
      end
      g.flow_row_n = 0
    end
    if min_y > max_y then
      if not defer_geom and g.has_dirty then g:rebuild_geometry() end
      return 0
    end

    local sea_limit = g.sea_y
    local sweeps = g.relax_sweeps
    local row_buf = g._row_buf
    local left_first = ((frame or 0) & 1) == 0
    local free_base = g._free_stamp + rows + 2
    g._free_stamp = free_base
    local col_free_row = g._col_free_row
    local row_open = g._row_open

    -- Pass 1: Vertical gravity ONLY (no budget cutoff), over active X-bounds.
    local cy = max_y
    while cy >= g.active_min_y do
      if row_active[cy] then
        local base = cy * cols
        local below_base = (cy + 1) * cols
        local row_bottom_px = (cy + 1) * CELL
        local below_sea = (cy * CELL >= sea_limit)
        local is_sea_row = (not below_sea) and ((row_bottom_px >= sea_limit) or (cy + 1 >= rows))
        local ac0 = row_act_c0[cy]
        local ac1 = row_act_c1[cy]
        local col_start = left_first and ac0 or ac1
        local col_end = left_first and ac1 or ac0
        local col_step = left_first and 1 or -1

        for cx = col_start, col_end, col_step do
          local i = base + cx + 1
          local lv = level[i]
          if lv > 0 and static_cell[i] == 0 then
            if below_sea then
              level[i] = 0
              g.sea_volume_acc = g.sea_volume_acc + lv
              mark_dirty_cell(cx, cy)
              if is_sea_row then sea_cd[cx] = 0 end
            elseif not is_sea_row then
              local bi = below_base + cx + 1
              local bs = solid[bi]
              if bs == -1 then bs = ensure_solid(cx, cy + 1) end
              if bs == 0 and static_cell[bi] == 0 then
                local blv = level[bi]
                local room = MAX_LVL - blv
                if room > 0 then
                  local amt = (lv < room) and lv or room
                  level[i] = lv - amt
                  level[bi] = blv + amt
                  flow_vy[i] = flow_vy[i] + amt
                  flow_vy[bi] = flow_vy[bi] + amt
                  note_flow(cy, cx, cx)
                  note_flow(cy + 1, cx, cx)
                  mark_dirty_cell(cx, cy)
                  mark_dirty_cell(cx, cy + 1)
                  wake_span(cx, cx, cy + 1)
                  if cy > 0 then wake_span(cx, cx, cy - 1) end
                end
              end
            end
          elseif is_sea_row then
            sea_cd[cx] = 0
          end
        end
      end
      cy = cy - 1
    end

    -- Pass 2: Horizontal relaxation across all active rows (including rows
    -- woken during Pass 1), restricted to each row's active X-bounds.
    for cy = g.active_max_y, g.active_min_y, -1 do
      if row_active[cy] then
        local ac0 = row_act_c0[cy]
        local ac1 = row_act_c1[cy]
        row_active[cy] = false
        row_act_c0[cy] = cols
        row_act_c1[cy] = -1

        local base = cy * cols
        local below_base = (cy + 1) * cols
        local row_bottom_px = (cy + 1) * CELL
        local wake_c0, wake_c1 = cols, -1
        local below_sea = (cy * CELL >= sea_limit)
        local is_sea_row = (not below_sea) and ((row_bottom_px >= sea_limit) or (cy + 1 >= rows))

        local wet_c0, wet_c1 = cols, -1
        for cx = ac0, ac1 do
          local i = base + cx + 1
          if level[i] > 0 and static_cell[i] == 0 then
            if cx < wet_c0 then wet_c0 = cx end
            wet_c1 = cx
          end
        end

        if is_sea_row and wet_c0 > wet_c1 then
          for cx = ac0, ac1 do sea_cd[cx] = 0 end
        end

        -- Horizontal span relaxation over contiguous open runs on row cy.
        -- Purely airborne free-falling cells (neither supported nor touching a
        -- supported open neighbor) are skipped so waterfalls drop straight down
        -- instead of spreading diagonally across open sky.
        if wet_c0 <= wet_c1 and not below_sea then
          local scan_c0, scan_c1
          if is_sea_row then
            scan_c0, scan_c1 = wet_c0, wet_c1
            for x = wet_c0, wet_c1 do
              local i = base + x + 1
              local s = solid[i]
              if s == -1 then s = ensure_solid(x, cy) end
              row_open[x] = (s == 0 and static_cell[i] == 0) and 1 or 0
            end
            for x = wet_c0 - 1, 0, -1 do
              local i = base + x + 1
              local s = solid[i]
              if s == -1 then s = ensure_solid(x, cy) end
              if s == 0 and static_cell[i] == 0 then
                row_open[x] = 1
                scan_c0 = x
              else
                row_open[x] = 0
                break
              end
            end
            for x = wet_c1 + 1, cols - 1 do
              local i = base + x + 1
              local s = solid[i]
              if s == -1 then s = ensure_solid(x, cy) end
              if s == 0 and static_cell[i] == 0 then
                row_open[x] = 1
                scan_c1 = x
              else
                row_open[x] = 0
                break
              end
            end
          else
            local cur_tag = free_base + cy
            local below_tag = free_base + cy + 1
            for x = wet_c0, wet_c1 do
              local i = base + x + 1
              local st = 0
              local s = solid[i]
              if s == -1 then s = ensure_solid(x, cy) end
              if s == 0 and static_cell[i] == 0 then
                local bi = below_base + x + 1
                local bs = solid[bi]
                if bs == -1 then bs = ensure_solid(x, cy + 1) end
                if bs == 0 and static_cell[bi] == 0 and (level[bi] < MAX_LVL or col_free_row[x] == below_tag) then
                  col_free_row[x] = cur_tag
                  st = 2
                else
                  st = 1
                end
              end
              row_open[x] = st
            end
            scan_c0 = wet_c0
            local prev_st = row_open[wet_c0]
            if prev_st ~= 0 then
              for x = wet_c0 - 1, 0, -1 do
                local i = base + x + 1
                local st = 0
                local s = solid[i]
                if s == -1 then s = ensure_solid(x, cy) end
                if s == 0 and static_cell[i] == 0 then
                  local bi = below_base + x + 1
                  local bs = solid[bi]
                  if bs == -1 then bs = ensure_solid(x, cy + 1) end
                  if bs == 0 and static_cell[bi] == 0 and (level[bi] < MAX_LVL or col_free_row[x] == below_tag) then
                    col_free_row[x] = cur_tag
                    st = 2
                  else
                    st = 1
                  end
                end
                row_open[x] = st
                if st == 0 or (st == 2 and prev_st == 2) then break end
                scan_c0 = x
                prev_st = st
              end
            end
            scan_c1 = wet_c1
            prev_st = row_open[wet_c1]
            if prev_st ~= 0 then
              for x = wet_c1 + 1, cols - 1 do
                local i = base + x + 1
                local st = 0
                local s = solid[i]
                if s == -1 then s = ensure_solid(x, cy) end
                if s == 0 and static_cell[i] == 0 then
                  local bi = below_base + x + 1
                  local bs = solid[bi]
                  if bs == -1 then bs = ensure_solid(x, cy + 1) end
                  if bs == 0 and static_cell[bi] == 0 and (level[bi] < MAX_LVL or col_free_row[x] == below_tag) then
                    col_free_row[x] = cur_tag
                    st = 2
                  else
                    st = 1
                  end
                end
                row_open[x] = st
                if st == 0 or (st == 2 and prev_st == 2) then break end
                scan_c1 = x
                prev_st = st
              end
            end
          end

          local cx = scan_c0
          while cx <= scan_c1 do
            local st = row_open[cx]
            local can_enter = (st == 1) or (st == 2 and ((cx > scan_c0 and row_open[cx - 1] == 1) or (cx < scan_c1 and row_open[cx + 1] == 1)))
            if can_enter then
              local rx0 = cx
              local run_has_water = false
              local run_total = 0
              local run_min = MAX_LVL
              local run_max = 0
              local supported = true
              local has_drop = false

              while cx <= scan_c1 do
                local rst = row_open[cx]
                if rst == 0 then break end
                if rst == 2 and not ((cx > scan_c0 and row_open[cx - 1] == 1) or (cx < scan_c1 and row_open[cx + 1] == 1)) then
                  if level[base + cx + 1] > 0 then
                    if cx < wake_c0 then wake_c0 = cx end
                    if cx > wake_c1 then wake_c1 = cx end
                  end
                  break
                end
                local lv = level[base + cx + 1]
                if lv > 0 then run_has_water = true end
                run_total = run_total + lv
                if lv < run_min then run_min = lv end
                if lv > run_max then run_max = lv end
                if rst == 2 then
                  supported = false
                  if lv > 0 then has_drop = true end
                end
                cx = cx + 1
              end
              local rx1 = cx - 1
              local rlen = rx1 - rx0 + 1
              local edge_l = (not is_sea_row) and (not g.cavern) and (rx0 == 0)
              local edge_r = (not is_sea_row) and (not g.cavern) and (rx1 == cols - 1)
              if edge_l or edge_r then
                supported = false
                has_drop = true
              end

              if run_has_water and rlen >= 1 then
                if rlen == 1 then
                  -- Isolated 0.5px speck cleanup or spill off open map edge.
                  if edge_l or edge_r then
                    local i = base + rx0 + 1
                    local v = level[i]
                    local max_flow = (sweeps >= 3) and 6 or 4
                    local spill = (v < max_flow) and v or max_flow
                    if spill > 0 then
                      level[i] = v - spill
                      g.sea_volume_acc = g.sea_volume_acc + spill
                      flow_vx[i] = flow_vx[i] + (edge_r and spill or -spill)
                      note_flow(cy, rx0, rx0)
                      mark_dirty_cell(rx0, cy)
                      if cy > 0 then wake_span(rx0, rx0, cy - 1) end
                      if level[i] > 0 then
                        if rx0 < wake_c0 then wake_c0 = rx0 end
                        if rx0 > wake_c1 then wake_c1 = rx0 end
                      end
                    end
                  elseif supported and run_total <= 1 then
                    level[base + rx0 + 1] = 0
                    if is_sea_row then
                      g.sea_volume_acc = g.sea_volume_acc + run_total
                      sea_cd[rx0] = 0
                    end
                    mark_dirty_cell(rx0, cy)
                  elseif has_drop then
                    if rx0 < wake_c0 then wake_c0 = rx0 end
                    if rx0 > wake_c1 then wake_c1 = rx0 end
                  end
                elseif supported and (run_max - run_min) <= 2 then
                  -- Fast flat-pool snap & sleep: distribute exact mass evenly with
                  -- uniform Bresenham target (matching prefix-sum flux) and sleep.
                  local half_r = rlen // 2
                  local prev_t = 0
                  local snapped = false
                  for k = 1, rlen do
                    local cur_t = (run_total * k + half_r) // rlen
                    local target = cur_t - prev_t
                    prev_t = cur_t
                    local i = base + rx0 + k
                    if level[i] ~= target then
                      level[i] = target
                      snapped = true
                    end
                  end
                  if snapped then
                    mark_dirty_span(rx0, rx1, cy)
                  end
                else
                  -- Unified Drop-Aware Bresenham Prefix-Sum Flux (both supported
                  -- and draining runs). Moves mass smoothly toward equilibrium or
                  -- drop-offs in two directional sweeps without teleporting water
                  -- from outer walls or eating long ponds inward block-by-block.
                  for k = 1, rlen do
                    row_buf[k] = level[base + rx0 + k]
                  end

                  local max_flow = (sweeps >= 3) and 6 or 4
                  local run_moved = false
                  local is_drop = g._is_drop
                  local flux = g._flux

                  local drop_cnt = 0
                  for k = 1, rlen do
                    local x = rx0 + k - 1
                    local d = (row_open[x] == 2) or (edge_l and k == 1) or (edge_r and k == rlen)
                    is_drop[k] = d
                    if d then drop_cnt = drop_cnt + 1 end
                  end

                  local rest_cnt = rlen - drop_cnt
                  local dcap = drop_cnt * MAX_LVL
                  local drop_total = (drop_cnt > 0) and ((run_total < dcap) and run_total or dcap) or 0
                  local rest_total = run_total - drop_total
                  local half_d = drop_cnt // 2
                  local half_n = rest_cnt // 2

                  local actual_cum = 0
                  local d_seen = 0
                  local n_seen = 0
                  for k = 1, rlen - 1 do
                    actual_cum = actual_cum + row_buf[k]
                    if is_drop[k] then
                      d_seen = d_seen + 1
                    else
                      n_seen = n_seen + 1
                    end
                    local target_drop_cum = (drop_cnt > 0) and ((drop_total * d_seen + half_d) // drop_cnt) or 0
                    local target_rest_cum = (rest_cnt > 0) and ((rest_total * n_seen + half_n) // rest_cnt) or 0
                    local cum = actual_cum - (target_drop_cum + target_rest_cum)
                    if cum > max_flow then
                      flux[k] = max_flow
                    elseif cum < -max_flow then
                      flux[k] = -max_flow
                    else
                      flux[k] = cum
                    end
                  end

                  -- Sweep 1 (f > 0, flowing right): right-to-left opens room first.
                  for k = rlen - 1, 1, -1 do
                    local f = flux[k]
                    if f > 0 then
                      local a, b = row_buf[k], row_buf[k + 1]
                      local cap = MAX_LVL - b
                      if f > a then f = a end
                      if f > cap then f = cap end
                      if f > 0 then
                        row_buf[k] = a - f
                        row_buf[k + 1] = b + f
                        local fi = base + rx0 + k
                        flow_vx[fi] = flow_vx[fi] + f
                        flow_vx[fi + 1] = flow_vx[fi + 1] + f
                        note_flow(cy, rx0, rx1)
                        run_moved = true
                      end
                    end
                  end

                  -- Sweep 2 (f < 0, flowing left): left-to-right opens room first.
                  for k = 1, rlen - 1 do
                    local f = flux[k]
                    if f < 0 then
                      local a, b = row_buf[k], row_buf[k + 1]
                      local m = -f
                      local cap = MAX_LVL - a
                      if m > b then m = b end
                      if m > cap then m = cap end
                      if m > 0 then
                        row_buf[k] = a + m
                        row_buf[k + 1] = b - m
                        local fi = base + rx0 + k
                        flow_vx[fi] = flow_vx[fi] - m
                        flow_vx[fi + 1] = flow_vx[fi + 1] - m
                        note_flow(cy, rx0, rx1)
                        run_moved = true
                      end
                    end
                  end

                  -- Spill water off open map edges on non-sea rows (never pool against an invisible wall).
                  if edge_l and row_buf[1] > 0 then
                    local spill = (row_buf[1] < max_flow) and row_buf[1] or max_flow
                    row_buf[1] = row_buf[1] - spill
                    g.sea_volume_acc = g.sea_volume_acc + spill
                    local fi = base + rx0 + 1
                    flow_vx[fi] = flow_vx[fi] - spill
                    note_flow(cy, rx0, rx0)
                    run_moved = true
                  end
                  if edge_r and row_buf[rlen] > 0 then
                    local spill = (row_buf[rlen] < max_flow) and row_buf[rlen] or max_flow
                    row_buf[rlen] = row_buf[rlen] - spill
                    g.sea_volume_acc = g.sea_volume_acc + spill
                    local fi = base + rx0 + rlen
                    flow_vx[fi] = flow_vx[fi] + spill
                    note_flow(cy, rx1, rx1)
                    run_moved = true
                  end

                  if run_moved then
                    mark_dirty_span(rx0, rx1, cy)
                    local new_min, new_max = MAX_LVL, 0
                    for k = 1, rlen do
                      local v = row_buf[k]
                      local x = rx0 + k - 1
                      level[base + x + 1] = v
                      if v < new_min then new_min = v end
                      if v > new_max then new_max = v end
                      -- Wake below if water sits above an open cell.
                      if v > 0 and not is_sea_row then
                        local bi = below_base + x + 1
                        local bs = solid[bi]
                        if bs == -1 then bs = ensure_solid(x, cy + 1) end
                        if bs == 0 and level[bi] < MAX_LVL then
                          wake_span(x, x, cy + 1)
                        end
                      end
                    end
                    if cy > 0 then wake_span(rx0, rx1, cy - 1) end
                    if (new_max - new_min) > 2 or not supported then
                      if rx0 < wake_c0 then wake_c0 = rx0 end
                      if rx1 > wake_c1 then wake_c1 = rx1 end
                    end
                  elseif has_drop then
                    if rx0 < wake_c0 then wake_c0 = rx0 end
                    if rx1 > wake_c1 then wake_c1 = rx1 end
                  end
                end

                -- On WA's bottom sea row: smoothly wash all movable water into the
                -- sea and credit g.sea_volume_acc so WA's sea rises visibly.
                if is_sea_row then
                  local splashed = false
                  local above_base = (cy - 1) * cols
                  for k = rx0, rx1 do
                    local i = base + k + 1
                    local v = level[i]
                    if v > 0 and static_cell[i] == 0 then
                      if k < wake_c0 then wake_c0 = k end
                      if k > wake_c1 then wake_c1 = k end
                      local cd = sea_cd[k] + 1
                      sea_cd[k] = cd
                      if cd >= SEA_DRAIN_DELAY then
                        local stacked = (cy > 0 and level[above_base + k + 1] > 0)
                        local rate = stacked and SEA_DRAIN_STACKED_RATE or SEA_DRAIN_RATE
                        local drop = (v < rate) and v or rate
                        level[i] = v - drop
                        g.sea_volume_acc = g.sea_volume_acc + drop
                        mark_dirty_cell(k, cy)
                        if cy > 0 then wake_span(k, k, cy - 1) end
                        if not splashed and on_sea_drain then
                          splashed = true
                          on_sea_drain(k * CELL + 4, sea_limit)
                        end
                      end
                    else
                      sea_cd[k] = 0
                    end
                  end
                end
              elseif is_sea_row then
                for k = rx0, rx1 do sea_cd[k] = 0 end
              end
            else
              if st == 2 and level[base + cx + 1] > 0 then
                if cx < wake_c0 then wake_c0 = cx end
                if cx > wake_c1 then wake_c1 = cx end
              end
              cx = cx + 1
            end
          end
        end

        if wake_c0 <= wake_c1 then
          wake_span(wake_c0, wake_c1, cy)
        end
      end
    end

    -- Tighten active [min_y, max_y] bounds and stamp active chunks (scanning
    -- only the active row window, never 0..rows-1).
    local act_stamp = g.chunk_active_stamp + 1
    g.chunk_active_stamp = act_stamp
    local scan_a0 = (min_y < g.active_min_y) and min_y or g.active_min_y
    local scan_a1 = (max_y > g.active_max_y) and max_y or g.active_max_y
    if scan_a0 < 0 then scan_a0 = 0 end
    if scan_a1 >= rows then scan_a1 = rows - 1 end
    local nmin, nmax = rows, -1
    for cy = scan_a0, scan_a1 do
      if row_active[cy] then
        if cy < nmin then nmin = cy end
        if cy > nmax then nmax = cy end
        local ccy = cy >> CHUNK_SHIFT
        local ccx0 = row_act_c0[cy] >> CHUNK_SHIFT
        local ccx1 = row_act_c1[cy] >> CHUNK_SHIFT
        if ccx0 < 0 then ccx0 = 0 end
        if ccx1 >= chunk_cols then ccx1 = chunk_cols - 1 end
        for ccx = ccx0, ccx1 do
          local ck = get_or_create_chunk(ccx, ccy)
          ck.active_stamp = act_stamp
        end
      end
    end
    g.active_min_y = nmin
    g.active_max_y = nmax

    if not defer_geom and g.has_dirty then
      g:rebuild_geometry()
    end
    return processed
  end

  -- O(1) water query at world pixel (x, y) for drowning, skimming & projectile hits.
  -- Returns: is_wet, surface_y, depth_below_surface, bottom_y, fx, fy, is_moving
  function g:sample(x, y)
    if x < 0 or x >= w or y < 0 or y >= g.sea_y then
      return false
    end
    local cx = math.floor(x / CELL)
    local cy = math.floor(y / CELL)
    if cx < 0 or cx >= cols or cy < 0 or cy >= rows then
      return false
    end
    local scx, scy = cx, cy
    local i = cy * cols + cx + 1
    local lv = level[i]
    local floor_border = false
    if lv < MIN_DRAW_LVL then
      -- Open air pixels inside a coarse 8x8 solid border cell are painted with
      -- BODY_PAD = 4 px in water_render.lua; treat them as wet when adjacent to
      -- a wet neighbor so swimmers touching sloped floors/walls stay submerged.
      if solid[i] ~= 1 or g.land_solid(x, y) then
        return false
      end
      local matched = false
      if cy > 0 and (y - cy * CELL) < 4 then
        local ai = (cy - 1) * cols + cx + 1
        if level[ai] >= MIN_DRAW_LVL then
          scx, scy, i, lv = cx, cy - 1, ai, level[ai]
          floor_border = true
          matched = true
        end
      end
      if not matched and cx > 0 and (x - cx * CELL) < 4 then
        local li = cy * cols + cx
        local llv = level[li]
        if llv >= MIN_DRAW_LVL then
          local lsurf = cy * CELL + CELL - (llv * CELL / MAX_LVL)
          if y >= lsurf then
            scx, scy, i, lv = cx - 1, cy, li, llv
            matched = true
          end
        end
      end
      if not matched and cx + 1 < cols and ((cx + 1) * CELL - x) <= 4 then
        local ri = cy * cols + cx + 2
        local rlv = level[ri]
        if rlv >= MIN_DRAW_LVL then
          local rsurf = cy * CELL + CELL - (rlv * CELL / MAX_LVL)
          if y >= rsurf then
            scx, scy, i, lv = cx + 1, cy, ri, rlv
            matched = true
          end
        end
      end
      if not matched then
        return false
      end
    end
    local cell_top = scy * CELL
    local cell_surf = cell_top + CELL - (lv * CELL / MAX_LVL)
    if not floor_border and y < cell_surf then
      return false
    end

    -- Walk upward a few cells to find the top surface of this water column.
    local surf_y = cell_surf
    local uy = scy - 1
    local steps = 0
    while uy >= 0 and steps < 24 do
      local ui = uy * cols + scx + 1
      local ulv = level[ui]
      if ulv < MIN_DRAW_LVL then break end
      surf_y = uy * CELL + CELL - (ulv * CELL / MAX_LVL)
      if ulv < MAX_LVL then break end
      uy = uy - 1
      steps = steps + 1
    end

    -- Walk downward to find the floor of this water column.
    local bot_y
    if floor_border then
      bot_y = math.min(g.sea_y, math.max(math.floor(y) + 1, cy * CELL + 4))
    else
      bot_y = math.min(g.sea_y, (scy + 1) * CELL)
      local dy = scy + 1
      steps = 0
      while dy < rows and steps < 24 do
        local di = dy * cols + scx + 1
        if solid[di] == 1 then
          bot_y = dy * CELL
          break
        end
        if level[di] < MIN_DRAW_LVL then break end
        bot_y = math.min(g.sea_y, (dy + 1) * CELL)
        dy = dy + 1
        steps = steps + 1
      end
    end

    local fx = flow_vx[i] or 0
    local fy = flow_vy[i] or 0
    local is_falling = (scy + 1 < rows) and ((scy + 1) * CELL < g.sea_y)
      and (solid[i + cols] == 0) and (level[i + cols] < MAX_LVL)
    local is_moving = is_falling or ((math.abs(fx) + math.abs(fy)) >= MOVING_WATER_THRESH)

    return true, surf_y, y - surf_y, bot_y, fx, fy, is_moving
  end

  -- Exact sum of integer fluid units across the whole grid (for invariant tests).
  function g:count_fluid()
    local total_lv = 0
    for i = 1, total do
      total_lv = total_lv + level[i]
    end
    return total_lv
  end

  return g
end

return M
