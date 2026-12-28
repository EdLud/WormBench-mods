-- Gravity Columns + Symmetric Span Relaxation fluid grid.
-- Pure deterministic integer simulation on flat 1D arrays (zero per-cell tables,
-- zero math.random, zero unordered iteration). Settled pools sleep at 0 CPU cost.

local M = {}

local CELL = 8
local MAX_LVL = 16       -- 1 unit = 0.5 px in an 8x8 cell
local MIN_DRAW_LVL = 2   -- 1 px minimum to render as a body/surface
local SOLID_THRESHOLD = 6 -- out of 16 samples in a 4x4 subgrid (37.5%)
local SURFACE_MERGE_DELTA = 2 -- px tolerance when merging adjacent wave spans
local MIN_WAVE_SPAN_W = 24    -- 3 cells minimum width before drawing a wave top
local MIN_WAVE_DEPTH = 10     -- px minimum column depth before drawing a wave top
local WAVE_BODY_INSET = 16    -- match water_render.lua TILE_H: zero-overlap butt-joint under wave
local SEA_SHALLOW_LVL = 8     -- 4 px: thin layer on WA sea absorbs after cooldown
local SEA_WIDE_RUN = 28       -- 224 px wide: wide shallow sea stretch absorbs
local SEA_DRAIN_DELAY = 25    -- 0.5 s cooldown before shallow/edge sea drain
local SEA_DRAIN_INTERVAL = 4  -- 1 unit every 4 frames after cooldown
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
  for cy = 0, rows - 1 do
    row_active[cy] = false
    row_dirty[cy] = false
    row_had_flow[cy] = false
  end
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
    has_flow = false,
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
  }

  local col_free_row_init = g._col_free_row
  for cx = 0, cols - 1 do
    col_free_row_init[cx] = 0
  end

  local function idx(cx, cy)
    return cy * cols + cx + 1
  end

  local function wake_row(cy)
    if cy < 0 or cy >= rows then return end
    g.edge_settled = false
    if not row_active[cy] then
      row_active[cy] = true
      if cy < g.active_min_y then g.active_min_y = cy end
      if cy > g.active_max_y then g.active_max_y = cy end
    end
  end

  local function mark_dirty(cy)
    if cy < 0 or cy >= rows then return end
    row_dirty[cy] = true
    g.has_dirty = true
    g.edge_settled = false
    if cy < g.wet_min_y then g.wet_min_y = cy end
    if cy > g.wet_max_y then g.wet_max_y = cy end
  end

  local function sample_cell(cx, cy)
    if cx < 0 or cx >= cols or cy < 0 or cy >= rows then return 1 end
    local bx, by = cx * CELL, cy * CELL
    local hits = 0
    local fn = g.land_solid
    for sy = 1, 7, 2 do
      local py = by + sy
      if py >= h then
        return 1
      else
        local row_hits = 0
        for sx = 1, 7, 2 do
          local px = bx + sx
          if px >= w then
            if g.cavern then row_hits = row_hits + 1 end
          elseif fn(px, py) then
            row_hits = row_hits + 1
          end
        end
        -- A full horizontal girder flange/rail spanning the cell always seals it.
        if row_hits == 4 then return 1 end
        hits = hits + row_hits
      end
      if hits >= SOLID_THRESHOLD then return 1 end
    end
    return 0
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

  function g:wake_row(cy)
    wake_row(cy)
  end

  function g:mark_dirty(cy)
    mark_dirty(cy)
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
      mark_dirty(cy)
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
      -- Pack 4 row-hit counts (4 bits each) per cell so a full horizontal rail
      -- (any nibble == 4) marks the cell solid identically to sample_cell().
      local counts = {}
      for cx = 0, cols - 1 do
        for cy = 0, max_cy do counts[cy] = 0 end
        local bx = cx * CELL
        for sx = 1, 7, 2 do
          local px = bx + sx
          if px >= w then
            if g.cavern then
              for cy = 0, max_cy do counts[cy] = counts[cy] + 0x1111 end
            end
          else
            local spans = g.land_column(px, 0, max_y)
            if spans then
              for k = 1, #spans, 2 do
                local top = spans[k]
                local bot = spans[k + 1]
                local sy_start = top
                if sy_start < 1 then sy_start = 1 end
                if (sy_start & 1) == 0 then sy_start = sy_start + 1 end
                for py = sy_start, bot, 2 do
                  local cy = py >> 3
                  if cy <= max_cy then
                    local r = (py & 7) >> 1
                    counts[cy] = counts[cy] + (1 << (r * 4))
                  end
                end
              end
            end
          end
        end
        for cy = 0, max_cy do
          local v = counts[cy]
          if v ~= 0 then
            local n0 = v & 0xF
            local n1 = (v >> 4) & 0xF
            local n2 = (v >> 8) & 0xF
            local n3 = (v >> 12) & 0xF
            if n0 == 4 or n1 == 4 or n2 == 4 or n3 == 4 or (n0 + n1 + n2 + n3) >= SOLID_THRESHOLD then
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
        mark_dirty(scy)
        wake_row(scy)
        if scy + 1 < rows then wake_row(scy + 1) end
        if scy - 1 >= 0 then wake_row(scy - 1) end
        if amount == 0 then return 0 end
      end
    end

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
          mark_dirty(cy)
          wake_row(cy)
          if cy + 1 < rows then wake_row(cy + 1) end
          if cy - 1 >= 0 then wake_row(cy - 1) end
          if amount == 0 then break end
        end
      end

      -- Once inside open air, NEVER cross solid walls/girders into another cavity.
      -- Stepping through solid is allowed only while escaping a solid seed (girder placement).
      local allow_solid = (cur_solid == 1) and ((math.abs(cx - scx) + math.abs(cy - scy)) <= 3)

      -- Expand neighbors: prefer up, left, right, then down.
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
        if mark[ni] ~= stamp and (allow_solid or ensure_solid(cx - 1, cy) == 0) then
          mark[ni] = stamp
          q[tail] = ni
          tail = tail + 1
        end
      end
      if cx + 1 < cols then
        local ni = ci + 1
        if mark[ni] ~= stamp and (allow_solid or ensure_solid(cx + 1, cy) == 0) then
          mark[ni] = stamp
          q[tail] = ni
          tail = tail + 1
        end
      end
      if cy + 1 < rows then
        local ni = ci + cols
        if mark[ni] ~= stamp and (allow_solid or ensure_solid(cx, cy + 1) == 0) then
          mark[ni] = stamp
          q[tail] = ni
          tail = tail + 1
        end
      end
    end

    return amount
  end

  -- Handle terrain changes from wa.on.land_change(ev).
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
          -- Hole opened: wake surrounding rows so water falls into it.
          wake_row(cy - 1)
          wake_row(cy)
          wake_row(cy + 1)
          mark_dirty(cy)
          if cy > 0 then mark_dirty(cy - 1) end
        elseif old == 0 and now == 1 then
          local v = level[i]
          if v > 0 and static_cell[i] == 0 then
            level[i] = 0
            mark_dirty(cy)
            displaced[#displaced + 1] = cx
            displaced[#displaced + 1] = cy
            displaced[#displaced + 1] = v
          else
            mark_dirty(cy)
          end
        elseif old == -1 and now == 0 then
          if cy > 0 and level[(cy - 1) * cols + cx + 1] > 0 then
            wake_row(cy - 1)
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
      local base = cy * cols
      for cx = cx0, cx1 do
        local px = cx * CELL + 4
        if shapes_mod.inside(shape, px, py) and ensure_solid(cx, cy) == 0 then
          local i = base + cx + 1
          level[i] = MAX_LVL
          static_cell[i] = is_static and 1 or 0
          row_changed = true
          filled = filled + 1
        end
      end
      if row_changed then
        mark_dirty(cy)
        if not is_static then
          wake_row(cy)
        end
      end
    end
    return filled
  end

  -- Rebuild compact merged render geometry ONLY for rows modified since last build.
  -- Actually rebuilds the full merged arrays only when `g.has_dirty` is true
  -- (a few hundred integer ops on typical maps, 0 ops when ponds are sleeping).
  function g:rebuild_geometry()
    if not g.has_dirty then return end
    g.has_dirty = false

    local body_rects = g.body_rects
    for i = 1, #body_rects do body_rects[i] = nil end
    local body_pool = g._body_pool
    local body_used = 0
    local surface_spans = g.surface_spans
    for i = 1, #surface_spans do surface_spans[i] = nil end
    local span_pool = g._span_pool
    local span_used = 0
    local strip_pool = g._strip_pool
    local strip_used = 0
    local strips_arr_pool = g._strips_arr_pool
    local strips_arr_used = 0
    local cs_pool = g._cs_pool
    local cs_used = 0
    local col_surf_lists = g._col_surf_lists
    local chain_pool = g._chain_pool
    local chain_used = 0
    local waterfall_rects = g.waterfall_rects
    for i = 1, #waterfall_rects do waterfall_rects[i] = nil end
    local wf_pool = g._wf_pool
    local wf_used = 0
    local edge_rects = g.edge_rects
    for i = 1, #edge_rects do edge_rects[i] = nil end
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

    local sea_y = g.sea_y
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

    local scan_min_y = (g.wet_min_y > 0) and g.wet_min_y or 0
    local scan_max_y = (g.wet_max_y < rows - 1) and g.wet_max_y or (rows - 1)
    if scan_min_y > scan_max_y then
      g._col_surf_n = 0
      g._inset_n = 0
      g._fx_n = 0
      g._btop_n = 0
      g._prev_run_n = 0
      g._wf_prev_n = 0
      g.geom_version = g.geom_version + 1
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
      for cx = 0, cols - 1 do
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
      local first = cells[s_idx]
      local last = cells[e_idx]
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
        -- Propagate inset down up to 2 rows (16 px) so body_rects never overlap the wave.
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
          finish_span_group(cells, s_idx, k - 1, sp_y, sp_pad_l, sp_pad_r, sp_pad_b, sp_max_depth, sp_max_bot)
          s_idx = k
          sp_y = e.top_y
          sp_pad_l = e.pad_l
          sp_pad_r = e.pad_r
          sp_pad_b = e.pad_b
          sp_max_depth = e.depth
          sp_max_bot = e.bot_y
        end
      end
      finish_span_group(cells, s_idx, n, sp_y, sp_pad_l, sp_pad_r, sp_pad_b, sp_max_depth, sp_max_bot)
    end

    for cx = 0, cols - 1 do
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

    -- Pass C: Build non-falling body rectangles with exact per-cell wave-ceiling insets
    --         and separate falling waterfall columns (zero pairs(), wet-span only).
    if found_min_y <= found_max_y then
    for cy = found_min_y, found_max_y do
      local y0 = cy * CELL
      if y0 >= sea_y then break end
      local wmin = row_wmin[cy]
      local wmax = row_wmax[cy]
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
            local has_below_open = false
            if not is_last_row then
              local bi = below_base + cx + 1
              local bs = solid[bi]
              if bs == -1 then bs = read_solid(cx, cy + 1) end
              if bs == 0 and level[bi] < MAX_LVL then
                has_below_open = true
              end
            end

            if has_below_open then
              local wf = wf_prev[cx]
              if wf then
                wf.y2 = row_y2
                if lv > wf.lvl then wf.lvl = lv end
                wf_next[cx] = wf
              else
                wf_used = wf_used + 1
                local r = wf_pool[wf_used]
                if not r then
                  r = {}
                  wf_pool[wf_used] = r
                end
                local rx2 = (cx + 1) * CELL
                if rx2 > w then rx2 = w end
                r.x1 = cx * CELL
                r.y1 = y0
                r.x2 = rx2
                r.y2 = row_y2
                r.lvl = lv
                waterfall_rects[#waterfall_rects + 1] = r
                wf_next[cx] = r
              end
              wf_next_n = wf_next_n + 1
              wf_next_keys[wf_next_n] = cx
              cx = cx + 1
            else
              local raw_top = (lv >= MAX_LVL) and y0 or (y0 + CELL - (lv >> 1))
              local ins = inset_y[i]
              local btop = (ins and ins > raw_top) and ins or raw_top
              if btop >= row_y2 then
                -- Entire slice sits inside the wave ceiling: keep body invisible, only waves draw here.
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
                  if lv2 < MIN_DRAW_LVL then break end
                  local below_open2 = false
                  if not is_last_row then
                    local bi2 = below_base + cx + 1
                    local bs2 = solid[bi2]
                    if bs2 == -1 then bs2 = read_solid(cx, cy + 1) end
                    if bs2 == 0 and level[bi2] < MAX_LVL then
                      below_open2 = true
                    end
                  end
                  if below_open2 then break end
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
                local pad_l = false
                if rx0 > 0 then
                  local ls = solid[base + rx0]
                  if ls == -1 then ls = read_solid(rx0 - 1, cy) end
                  pad_l = (ls == 1)
                end
                local pad_r = false
                if rx1 + 1 < cols then
                  local rs = solid[base + rx1 + 2]
                  if rs == -1 then rs = read_solid(rx1 + 1, cy) end
                  pad_r = (rs == 1)
                end
                local key = ((rx0 * 65536 + rx1) * 4) + (pad_l and 1 or 0) + (pad_r and 2 or 0)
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
                  local rx2 = (rx1 + 1) * CELL
                  if rx2 > w then rx2 = w end
                  rect.x1 = rx0 * CELL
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
    end
    end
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
      local bx = sx * CELL
      local by = sy * CELL
      local row_base = sy * cols

      local w_up = (sy > 0) and (cell_btop[row_base - cols + sx + 1] ~= nil)
      local w_down = false
      if sy + 1 < rows and (sy + 1) * CELL < sea_y then
        local di = row_base + cols + sx + 1
        if cell_btop[di] ~= nil and inset_y[di] == nil and level[di] >= MAX_LVL then
          w_down = true
        end
      end
      local left_btop = (sx > 0) and cell_btop[row_base + sx] or nil
      local right_btop = (sx + 1 < cols) and cell_btop[row_base + sx + 2] or nil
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
        local ckey = (mver << 19)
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
          if w_up or w_down then
            clamp_y = by
          else
            local l = left_btop or (by + CELL)
            local r = right_btop or (by + CELL)
            clamp_y = (l < r) and l or r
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
          if w_up then vis = vis | 0xFF end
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

    g.geom_version = g.geom_version + 1
    if not g:is_active() then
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
      for cy = 0, rows - 1 do
        if row_had_flow[cy] then
          row_had_flow[cy] = false
          local base = cy * cols
          for cx = 0, cols - 1 do
            local i = base + cx + 1
            flow_vx[i] = 0
            flow_vy[i] = 0
          end
        end
      end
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

    -- Pass 1: Vertical gravity ONLY (no budget cutoff).
    -- Walking bottom-to-top while dynamically reading g.active_min_y lets a
    -- breach wake and drop the entire column up to the pond surface in one
    -- frame (no floating upper water bands, no air pockets inside deep ponds).
    local cy = max_y
    while cy >= g.active_min_y do
      if row_active[cy] then
        local base = cy * cols
        local below_base = (cy + 1) * cols
        local row_bottom_px = (cy + 1) * CELL
        local below_sea = (cy * CELL >= sea_limit)
        local is_sea_row = (not below_sea) and ((row_bottom_px >= sea_limit) or (cy + 1 >= rows))
        local col_start = left_first and 0 or (cols - 1)
        local col_end = left_first and (cols - 1) or 0
        local col_step = left_first and 1 or -1

        for cx = col_start, col_end, col_step do
          local i = base + cx + 1
          local lv = level[i]
          if lv > 0 and static_cell[i] == 0 then
            if below_sea then
              level[i] = 0
              mark_dirty(cy)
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
                  row_had_flow[cy] = true
                  row_had_flow[cy + 1] = true
                  g.has_flow = true
                  mark_dirty(cy)
                  mark_dirty(cy + 1)
                  wake_row(cy + 1)
                  if cy > 0 then wake_row(cy - 1) end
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
    -- woken during Pass 1). Zero per-row closures; scans only [scan_c0..scan_c1].
    for cy = g.active_max_y, g.active_min_y, -1 do
      if row_active[cy] then
        row_active[cy] = false

        local base = cy * cols
        local below_base = (cy + 1) * cols
        local row_bottom_px = (cy + 1) * CELL
        local row_needs_wake = false
        local below_sea = (cy * CELL >= sea_limit)
        local is_sea_row = (not below_sea) and ((row_bottom_px >= sea_limit) or (cy + 1 >= rows))

        local wet_c0, wet_c1 = cols, -1
        for cx = 0, cols - 1 do
          local i = base + cx + 1
          if level[i] > 0 and static_cell[i] == 0 then
            if cx < wet_c0 then wet_c0 = cx end
            wet_c1 = cx
          end
        end

        if is_sea_row and wet_c0 > wet_c1 then
          for cx = 0, cols - 1 do sea_cd[cx] = 0 end
        end

        -- Horizontal span relaxation over contiguous open runs on row cy.
        -- Purely airborne free-falling cells (neither supported nor touching a
        -- supported open neighbor) are skipped so waterfalls drop straight down
        -- instead of spreading diagonally across open sky.
        if wet_c0 <= wet_c1 and not below_sea then
          local scan_c0, scan_c1
          if is_sea_row then
            scan_c0, scan_c1 = 0, cols - 1
            for x = 0, cols - 1 do
              local i = base + x + 1
              local s = solid[i]
              if s == -1 then s = ensure_solid(x, cy) end
              row_open[x] = (s == 0 and static_cell[i] == 0) and 1 or 0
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
                  if level[base + cx + 1] > 0 then row_needs_wake = true end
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
                      flow_vx[i] = flow_vx[i] + (edge_r and spill or -spill)
                      row_had_flow[cy] = true
                      g.has_flow = true
                      mark_dirty(cy)
                      if cy > 0 then wake_row(cy - 1) end
                      if level[i] > 0 then row_needs_wake = true end
                    end
                  elseif supported and run_total <= 1 then
                    level[base + rx0 + 1] = 0
                    if is_sea_row then sea_cd[rx0] = 0 end
                    mark_dirty(cy)
                  elseif has_drop then
                    row_needs_wake = true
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
                    mark_dirty(cy)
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
                        row_had_flow[cy] = true
                        g.has_flow = true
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
                        row_had_flow[cy] = true
                        g.has_flow = true
                        run_moved = true
                      end
                    end
                  end

                  -- Spill water off open map edges on non-sea rows (never pool against an invisible wall).
                  if edge_l and row_buf[1] > 0 then
                    local spill = (row_buf[1] < max_flow) and row_buf[1] or max_flow
                    row_buf[1] = row_buf[1] - spill
                    local fi = base + rx0 + 1
                    flow_vx[fi] = flow_vx[fi] - spill
                    row_had_flow[cy] = true
                    g.has_flow = true
                    run_moved = true
                  end
                  if edge_r and row_buf[rlen] > 0 then
                    local spill = (row_buf[rlen] < max_flow) and row_buf[rlen] or max_flow
                    row_buf[rlen] = row_buf[rlen] - spill
                    local fi = base + rx0 + rlen
                    flow_vx[fi] = flow_vx[fi] + spill
                    row_had_flow[cy] = true
                    g.has_flow = true
                    run_moved = true
                  end

                  if run_moved then
                    mark_dirty(cy)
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
                          wake_row(cy + 1)
                        end
                      end
                    end
                    if cy > 0 then wake_row(cy - 1) end
                    if (new_max - new_min) > 2 or not supported then
                      row_needs_wake = true
                    end
                  elseif has_drop then
                    row_needs_wake = true
                  end
                end

                -- On WA's bottom sea row: keep deep walled-in stacks, absorb thin
                -- shallow layers or open map-edge spills back into the sea after a cooldown.
                if is_sea_row then
                  local cur_max, cur_total = 0, 0
                  local stacked_above = false
                  for k = rx0, rx1 do
                    local v = level[base + k + 1]
                    cur_total = cur_total + v
                    if v > cur_max then cur_max = v end
                    if cy > 0 and level[(cy - 1) * cols + k + 1] > 0 then
                      stacked_above = true
                    end
                  end
                  if cur_total > 0 then
                    local at_map_edge = (rx0 == 0) or (rx1 == cols - 1)
                    local too_shallow = (not stacked_above)
                      and (cur_max <= SEA_SHALLOW_LVL or (rlen >= SEA_WIDE_RUN and cur_total < rlen * 12))
                    if too_shallow then
                      row_needs_wake = true
                      local splashed = false
                      for k = rx0, rx1 do
                        local i = base + k + 1
                        local v = level[i]
                        if v > 0 then
                          local cd = sea_cd[k] + 1
                          sea_cd[k] = cd
                          if cd >= SEA_DRAIN_DELAY and (cd - SEA_DRAIN_DELAY) % SEA_DRAIN_INTERVAL == 0 then
                            level[i] = v - 1
                            g.sea_volume_acc = g.sea_volume_acc + 1
                            mark_dirty(cy)
                            if not splashed and on_sea_drain then
                              splashed = true
                              on_sea_drain(k * CELL + 4, sea_limit)
                            end
                          end
                        else
                          sea_cd[k] = 0
                        end
                      end
                    elseif at_map_edge then
                      row_needs_wake = true
                      local splashed = false
                      for k = rx0, rx1 do
                        if k == 0 or k == cols - 1 then
                          local i = base + k + 1
                          local v = level[i]
                          if v > 0 then
                            local cd = sea_cd[k] + 1
                            sea_cd[k] = cd
                            if cd >= SEA_DRAIN_DELAY and (cd - SEA_DRAIN_DELAY) % SEA_DRAIN_INTERVAL == 0 then
                              local drop = stacked_above and 2 or 1
                              if drop > v then drop = v end
                              level[i] = v - drop
                              g.sea_volume_acc = g.sea_volume_acc + drop
                              mark_dirty(cy)
                              if cy > 0 then wake_row(cy - 1) end
                              if not splashed and on_sea_drain then
                                splashed = true
                                on_sea_drain(k * CELL + 4, sea_limit)
                              end
                            end
                          else
                            sea_cd[k] = 0
                          end
                        else
                          sea_cd[k] = 0
                        end
                      end
                    else
                      for k = rx0, rx1 do sea_cd[k] = 0 end
                    end
                  else
                    for k = rx0, rx1 do sea_cd[k] = 0 end
                  end
                end
              elseif is_sea_row then
                for k = rx0, rx1 do sea_cd[k] = 0 end
              end
            else
              if st == 2 and level[base + cx + 1] > 0 then
                row_needs_wake = true
              end
              cx = cx + 1
            end
          end
        end

        if row_needs_wake then
          wake_row(cy)
        end
      end
    end

    -- Tighten active [min_y, max_y] bounds so settled grids cost O(1).
    local nmin, nmax = rows, -1
    for cy = 0, rows - 1 do
      if row_active[cy] then
        if cy < nmin then nmin = cy end
        if cy > nmax then nmax = cy end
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
