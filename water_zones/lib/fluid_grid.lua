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
    has_dirty = false,
    max_active_cells = max_active_cells,
    relax_sweeps = relax_sweeps,
    cavern = opts.cavern == true,
    -- Merged render & physics geometry (rebuilt only when rows change)
    body_rects = {},
    edge_rects = {},
    surface_spans = {},
    waterfall_rects = {},
    edge_settled = false,
    -- Land query callbacks
    land_solid = opts.land_solid or function(x, y) return wa.land.solid(x, y) end,
    land_column = opts.land_column or (wa and wa.land and wa.land.column) or nil,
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
    _sub_sol = {},
    _sub_vis = {},
    _sub_q = {},
    _sub_ceil = {},
    _prev_edge_row = {},
    _curr_edge_row = {},
  }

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

    -- Clear rows we're about to fill from columns.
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

    local displaced = {}
    for cy = cy0, cy1 do
      local base = cy * cols
      for cx = cx0, cx1 do
        local i = base + cx + 1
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

    local body_rects = {}
    local surface_spans = {}
    local waterfall_rects = {}
    local prev_runs = g._prev_runs
    local next_runs = g._next_runs
    local wf_prev = g._wf_prev
    local wf_next = g._wf_next
    for k in pairs(prev_runs) do prev_runs[k] = nil end
    for k in pairs(wf_prev) do wf_prev[k] = nil end

    local sea_y = g.sea_y
    local col_surfs = g._col_surfs
    local inset_y = g._inset_y
    local fx_y = g._fx_y
    local active_chains = g._active_chains
    local next_chains = g._next_chains
    local cell_btop = g._cell_btop
    local row_exp = g._row_exp
    local row_cand = g._row_cand
    local row_top = g._row_top
    for k in pairs(col_surfs) do col_surfs[k] = nil end
    for k in pairs(inset_y) do inset_y[k] = nil end
    for k in pairs(fx_y) do fx_y[k] = nil end
    for k in pairs(active_chains) do active_chains[k] = nil end
    for k in pairs(next_chains) do next_chains[k] = nil end
    for k in pairs(cell_btop) do cell_btop[k] = nil end

    local land_fn = g.land_solid

    local function col_water_info(scx, scy, top_y, is_last_row)
      local bot_y = math.min(sea_y, (scy + 1) * CELL)
      local hit_floor = is_last_row
      local dy = scy + 1
      while dy < rows and dy * CELL < sea_y do
        local di = dy * cols + scx + 1
        local ds = solid[di]
        if ds == -1 then ds = ensure_solid(scx, dy) end
        if ds == 1 then
          bot_y = dy * CELL
          hit_floor = true
          break
        end
        if level[di] < MIN_DRAW_LVL then
          break
        end
        bot_y = math.min(sea_y, (dy + 1) * CELL)
        dy = dy + 1
      end
      if not hit_floor and (dy >= rows or bot_y >= sea_y) then
        hit_floor = true
      end
      return bot_y, bot_y - top_y, hit_floor
    end

    -- Pass A: Fixed open-surface detection.
    --   * Rejects coarse-solid ceilings when adjacent water sits higher on the row above
    --     (eliminates false waves under curved underwater cave ceilings).
    --   * Probes 4 pixel points at top_y - 1 for remaining solid-above cells (keeps floating
    --     specks and waterline overhangs exposed).
    --   * Propagates exposure horizontally along the row from direct air-above cells.
    for cy = 0, rows - 1 do
      row_dirty[cy] = false
      local y0 = cy * CELL
      if y0 >= sea_y then break end
      local base = cy * cols
      local above_base = (cy - 1) * cols
      local below_base = (cy + 1) * cols
      local is_last_row = (cy + 1 >= rows) or ((cy + 1) * CELL >= sea_y)
      local any_exp = false
      local any_cand = false
      for cx = 0, cols - 1 do
        row_exp[cx] = false
        row_cand[cx] = false
        row_top[cx] = -1
        local i = base + cx + 1
        local lv = level[i]
        if lv >= MIN_DRAW_LVL then
          local has_below_open = false
          if not is_last_row then
            local bi = below_base + cx + 1
            local bs = solid[bi]
            if bs == -1 then bs = ensure_solid(cx, cy + 1) end
            if bs == 0 and level[bi] < MAX_LVL then
              has_below_open = true
            end
          end
          if not has_below_open then
            local top_y = (lv >= MAX_LVL) and y0 or (y0 + CELL - math.floor(lv * CELL / MAX_LVL))
            row_top[cx] = top_y
            if cy == 0 then
              row_exp[cx] = true
              any_exp = true
            else
              local ai = above_base + cx + 1
              local as = solid[ai]
              if as == -1 then as = ensure_solid(cx, cy - 1) end
              if as == 0 then
                if level[ai] < MIN_DRAW_LVL then
                  row_exp[cx] = true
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
                  -- Rule 2: Probe 4 pixels at py = top_y - 1 for open air.
                  local py = top_y - 1
                  local has_air = false
                  if py < 0 then
                    has_air = true
                  else
                    local bx = cx * CELL
                    if not land_fn(bx, py) then
                      has_air = true
                    else
                      local px = bx + 2
                      if px < w and not land_fn(px, py) then
                        has_air = true
                      else
                        px = bx + 5
                        if px < w and not land_fn(px, py) then
                          has_air = true
                        else
                          px = bx + 7
                          if px < w and not land_fn(px, py) then
                            has_air = true
                          end
                        end
                      end
                    end
                  end
                  if has_air then
                    row_cand[cx] = true
                    any_cand = true
                  end
                end
              end
            end
          end
        end
      end

      -- Rule 3: Propagate exposure horizontally through valid air-probed candidates.
      if any_exp and any_cand then
        for cx = 1, cols - 1 do
          if row_cand[cx] and row_exp[cx - 1] then
            row_exp[cx] = true
          end
        end
        for cx = cols - 2, 0, -1 do
          if row_cand[cx] and row_exp[cx + 1] then
            row_exp[cx] = true
          end
        end
      end

      if any_exp then
        for cx = 0, cols - 1 do
          if row_exp[cx] then
            local top_y = row_top[cx]
            local c_bot, c_depth, c_floor = col_water_info(cx, cy, top_y, is_last_row)
            local list = col_surfs[cx]
            if not list then
              list = {}
              col_surfs[cx] = list
            end
            list[#list + 1] = {
              cx = cx,
              cy = cy,
              top_y = top_y,
              bot_y = c_bot,
              depth = c_depth,
              pad_l = (cx > 0 and solid[base + cx] == 1),
              pad_r = (cx + 1 < cols and solid[base + cx + 2] == 1),
              pad_b = c_floor,
            }
          end
        end
      end
    end

    -- Pass B: Group into cross-row horizontally connected chains, emit surface_spans
    --         with per-scanline wall-clipped strips (1px settled, 2px moving) and
    --         record per-cell wave-ceiling insets.
    local wave_step = (not g:is_active()) and 1 or 2
    local function finish_span_group(cells, s_idx, e_idx, sp_y, sp_pad_l, sp_pad_r, sp_pad_b, sp_max_depth, sp_max_bot)
      local first = cells[s_idx]
      local last = cells[e_idx]
      local sp_x1 = first.cx * CELL
      local sp_x2 = math.min(w, (last.cx + 1) * CELL)
      local pad_l_px = 0
      local pad_r_px = 0

      -- Per-scanline wall-clipping across the wave height so thin sloped walls never leak.
      local bot_limit = math.min(sea_y, h, (sp_max_bot or sea_y) + (sp_pad_b and 4 or 0))
      local wave_h = math.min(WAVE_BODY_INSET, math.max(0, bot_limit - sp_y))
      local limit_l = sp_pad_l and math.max(0, sp_x1 - CELL) or sp_x1
      local limit_r = sp_pad_r and math.min(w, sp_x2 + CELL) or sp_x2
      local prev_lx = math.min(sp_x2 - 1, sp_x1 + CELL)
      local prev_rx = math.max(sp_x1, sp_x2 - CELL)
      local strips = {}
      local inner_x1 = limit_l
      local inner_x2 = limit_r
      local last_st = nil
      local contiguous = true
      for dy = 0, wave_h - 1, wave_step do
        local py = sp_y + dy
        local dy1 = math.min(wave_h, dy + wave_step)
        if py >= 0 and py < h and py < sea_y then
          local seed_l = math.min(sp_x2 - 1, prev_lx + 4)
          while seed_l < sp_x2 and land_fn(seed_l, py) do
            seed_l = seed_l + 1
          end
          local seed_r = math.max(sp_x1, prev_rx - 4)
          while seed_r >= sp_x1 and land_fn(seed_r, py) do
            seed_r = seed_r - 1
          end
          if seed_l < sp_x2 and seed_r >= sp_x1 then
            local lx = seed_l
            while lx > limit_l and not land_fn(lx - 1, py) do
              lx = lx - 1
            end
            local rx = seed_r + 1
            while rx < limit_r and not land_fn(rx, py) do
              rx = rx + 1
            end
            prev_lx = lx
            prev_rx = rx
            if rx > lx then
              if lx > inner_x1 then inner_x1 = lx end
              if rx < inner_x2 then inner_x2 = rx end
              if last_st and last_st.x1 == lx and last_st.x2 == rx and last_st.dy1 == dy then
                last_st.dy1 = dy1
              else
                if last_st and last_st.dy1 ~= dy then contiguous = false end
                last_st = { dy0 = dy, dy1 = dy1, x1 = lx, x2 = rx }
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
      if #strips > 0 then
        pad_l_px = math.max(0, sp_x1 - strips[1].x1)
        pad_r_px = math.max(0, strips[1].x2 - sp_x2)
      end

      surface_spans[#surface_spans + 1] = {
        x1 = sp_x1,
        x2 = sp_x2,
        y = sp_y,
        pad_l = sp_pad_l,
        pad_r = sp_pad_r,
        pad_l_px = pad_l_px,
        pad_r_px = pad_r_px,
        pad_b = sp_pad_b,
        max_depth = sp_max_depth,
        max_bot_y = sp_max_bot,
        strips = strips,
        inner_x1 = inner_x1,
        inner_x2 = inner_x2,
        strips_contiguous = contiguous,
      }
      local body_ins = sp_y + WAVE_BODY_INSET
      local fx_ins = sp_y + 4
      for k = s_idx, e_idx do
        local e = cells[k]
        local ci = e.cy * cols + e.cx + 1
        local prev_b = inset_y[ci]
        if not prev_b or body_ins > prev_b then inset_y[ci] = body_ins end
        local prev_f = fx_y[ci]
        if not prev_f or fx_ins > prev_f then fx_y[ci] = fx_ins end
        -- Propagate inset down up to 2 rows (16 px) so body_rects never overlap the wave.
        for dcy = 1, 2 do
          local ncy = e.cy + dcy
          if ncy >= rows or ncy * CELL >= sea_y then break end
          local bi = ncy * cols + e.cx + 1
          if solid[bi] ~= 0 or level[bi] < MIN_DRAW_LVL then break end
          local pbb = inset_y[bi]
          if not pbb or body_ins > pbb then inset_y[bi] = body_ins end
          local pbf = fx_y[bi]
          if not pbf or fx_ins > pbf then fx_y[bi] = fx_ins end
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
        if math.abs(e.top_y - sp_y) <= SURFACE_MERGE_DELTA then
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
      for k in pairs(next_chains) do next_chains[k] = nil end
      local list = col_surfs[cx]
      if list then
        for li = 1, #list do
          local e = list[li]
          local best_idx = nil
          local best_dist = CELL + 1
          for ai = 1, #active_chains do
            local ch = active_chains[ai]
            if ch and math.abs(e.cy - ch.last_cy) <= 1 then
              local dy = math.abs(e.top_y - ch.last_y)
              if dy <= CELL and dy < best_dist then
                best_dist = dy
                best_idx = ai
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
            next_chains[#next_chains + 1] = {
              cells = { e },
              count = 1,
              last_cy = e.cy,
              last_y = e.top_y,
              max_depth = e.depth,
            }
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
    --         and separate falling waterfall columns.
    for cy = 0, rows - 1 do
      local y0 = cy * CELL
      if y0 >= sea_y then break end
      local base = cy * cols
      local below_base = (cy + 1) * cols
      local is_last_row = (cy + 1 >= rows) or ((cy + 1) * CELL >= sea_y)

      for k in pairs(next_runs) do next_runs[k] = nil end
      for k in pairs(wf_next) do wf_next[k] = nil end

      local row_y2 = math.min(sea_y, y0 + CELL)
      local cx = 0
      while cx < cols do
        local i = base + cx + 1
        local lv = level[i]
        if lv >= MIN_DRAW_LVL then
          local has_below_open = false
          if not is_last_row then
            local bi = below_base + cx + 1
            local bs = solid[bi]
            if bs == -1 then bs = ensure_solid(cx, cy + 1) end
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
              local r = {
                x1 = cx * CELL,
                y1 = y0,
                x2 = math.min(w, (cx + 1) * CELL),
                y2 = row_y2,
                lvl = lv,
              }
              waterfall_rects[#waterfall_rects + 1] = r
              wf_next[cx] = r
            end
            cx = cx + 1
          else
            local raw_top = (lv >= MAX_LVL) and y0 or (y0 + CELL - math.floor(lv * CELL / MAX_LVL))
            local ins = inset_y[i]
            local btop = (ins and ins > raw_top) and ins or raw_top
            if btop >= row_y2 then
              -- Entire slice sits inside the wave ceiling: keep body invisible, only waves draw here.
              cx = cx + 1
            else
              cell_btop[i] = btop
              local fins = fx_y[i]
              local fx_top = (fins and fins > raw_top) and fins or raw_top
              local can_extend = (lv >= MAX_LVL)
              local top_flush = (lv >= MAX_LVL and btop == y0 and fx_top == y0)
              local rx0 = cx
              local pad_b = is_last_row or (ensure_solid(cx, cy + 1) == 1)
              cx = cx + 1
              while cx < cols do
                local i2 = base + cx + 1
                local lv2 = level[i2]
                if lv2 < MIN_DRAW_LVL then break end
                local below_open2 = false
                if not is_last_row then
                  local bi2 = below_base + cx + 1
                  local bs2 = solid[bi2]
                  if bs2 == -1 then bs2 = ensure_solid(cx, cy + 1) end
                  if bs2 == 0 and level[bi2] < MAX_LVL then
                    below_open2 = true
                  end
                end
                if below_open2 then break end
                local raw_top2 = (lv2 >= MAX_LVL) and y0 or (y0 + CELL - math.floor(lv2 * CELL / MAX_LVL))
                local ins2 = inset_y[i2]
                local btop2 = (ins2 and ins2 > raw_top2) and ins2 or raw_top2
                if btop2 >= row_y2 then break end
                cell_btop[i2] = btop2
                local fins2 = fx_y[i2]
                local fx_top2 = (fins2 and fins2 > raw_top2) and fins2 or raw_top2
                local can_extend2 = (lv2 >= MAX_LVL)
                local top_flush2 = (lv2 >= MAX_LVL and btop2 == y0 and fx_top2 == y0)
                if btop2 ~= btop or fx_top2 ~= fx_top or can_extend2 ~= can_extend or top_flush2 ~= top_flush then break end
                if is_last_row or ensure_solid(cx, cy + 1) == 1 then
                  pad_b = true
                end
                cx = cx + 1
              end
              local rx1 = cx - 1
              local pad_l = (rx0 > 0 and solid[base + rx0] == 1)
              local pad_r = (rx1 + 1 < cols and solid[base + rx1 + 2] == 1)
              local key = ((rx0 * 65536 + rx1) * 4) + (pad_l and 1 or 0) + (pad_r and 2 or 0)
              local prev = prev_runs[key]
              if prev and top_flush and prev.full and prev.y2 == y0 then
                prev.y2 = row_y2
                prev.pad_b = pad_b
                next_runs[key] = prev
              else
                local rect = {
                  x1 = rx0 * CELL,
                  y1 = btop,
                  fx_y1 = fx_top,
                  x2 = math.min(w, (rx1 + 1) * CELL),
                  y2 = row_y2,
                  full = can_extend,
                  pad_l = pad_l,
                  pad_r = pad_r,
                  pad_b = pad_b,
                  has_wave = (ins ~= nil),
                }
                body_rects[#body_rects + 1] = rect
                if can_extend then
                  next_runs[key] = rect
                end
              end
            end
          end
        else
          cx = cx + 1
        end
      end

      g._prev_runs, g._next_runs = next_runs, prev_runs
      prev_runs, next_runs = g._prev_runs, g._next_runs
      g._wf_prev, g._wf_next = wf_next, wf_prev
      wf_prev, wf_next = g._wf_prev, g._wf_next
    end

    -- Pass D: Exact zero-overlap pixel-marching border fill strictly inside
    --         solid == 1 cells adjacent to non-falling water (1x1 settled, 2x2 moving).
    local edge_rects = {}
    local step = (not g:is_active()) and 1 or 2
    local n = CELL / step
    local b_stamp = g._border_stamp_id + 1
    g._border_stamp_id = b_stamp
    local border_stamp = g._border_stamp
    local border_list = g._border_list
    local bl_len = 0

    local function push_border(sx, sy)
      if sx < 0 or sx >= cols or sy < 0 or sy >= rows or sy * CELL >= sea_y then return end
      local si = sy * cols + sx + 1
      if border_stamp[si] == b_stamp then return end
      local s = solid[si]
      if s == -1 then s = ensure_solid(sx, sy) end
      if s ~= 1 then return end
      border_stamp[si] = b_stamp
      bl_len = bl_len + 1
      border_list[bl_len] = sx
      bl_len = bl_len + 1
      border_list[bl_len] = sy
    end

    for ci in pairs(cell_btop) do
      local z = ci - 1
      local cy = math.floor(z / cols)
      local cx = z - cy * cols
      push_border(cx - 1, cy)
      push_border(cx + 1, cy)
      push_border(cx, cy - 1)
      push_border(cx, cy + 1)
    end

    local sub_sol = g._sub_sol
    local sub_vis = g._sub_vis
    local sub_q = g._sub_q
    local sub_ceil = g._sub_ceil
    local prev_er = g._prev_edge_row
    local curr_er = g._curr_edge_row
    local total_sub = n * n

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
        local clamp_y
        if w_up or w_down then
          clamp_y = by
        else
          clamp_y = math.min(left_btop or (by + CELL), right_btop or (by + CELL))
        end

        -- Sample n x n solid subgrid inside border cell (sx, sy).
        for ly = 0, n - 1 do
          local py = by + ly * step
          local off = ly * n
          for lx = 0, n - 1 do
            local px = bx + lx * step
            local si = off + lx + 1
            sub_vis[si] = 0
            if py < 0 or py >= sea_y or py >= h or px < 0 or (px >= w and g.cavern) then
              sub_sol[si] = 1
            elseif px >= w then
              sub_sol[si] = 1
            elseif land_fn(px, py) then
              sub_sol[si] = 1
            else
              sub_sol[si] = 0
            end
          end
        end

        local pure_down = w_down and (not w_up) and (not w_left) and (not w_right)
        if pure_down then
          local solid_above = (sy > 0 and ensure_solid(sx, sy - 1) == 1)
          for lx = 0, n - 1 do
            local min_ky = n
            for ky = 0, n - 1 do
              if sub_sol[ky * n + lx + 1] == 1 then
                min_ky = ky
                break
              end
            end
            if min_ky == n and solid_above then
              min_ky = 0
            end
            sub_ceil[lx] = min_ky
          end
        end

        -- Seed BFS queue strictly from open-air edge pixels touching water neighbors.
        local qh, qt = 1, 0
        local function seed(lx, ly)
          local si = ly * n + lx + 1
          if sub_sol[si] ~= 0 or sub_vis[si] ~= 0 then return end
          local py = by + ly * step
          if py < clamp_y then return end
          if pure_down and ly < sub_ceil[lx] then return end
          sub_vis[si] = 1
          qt = qt + 1
          sub_q[qt] = si - 1
        end

        if w_up then
          for lx = 0, n - 1 do seed(lx, 0) end
        end
        if w_down then
          local ly = n - 1
          for lx = 0, n - 1 do seed(lx, ly) end
        end
        if w_left then
          for ly = 0, n - 1 do
            if by + ly * step >= left_btop then seed(0, ly) end
          end
        end
        if w_right then
          local lx = n - 1
          for ly = 0, n - 1 do
            if by + ly * step >= right_btop then seed(lx, ly) end
          end
        end

        -- 4-connected BFS strictly inside [0..n-1] x [0..n-1].
        while qh <= qt do
          local z = sub_q[qh]
          qh = qh + 1
          local ly = math.floor(z / n)
          local lx = z - ly * n

          if lx > 0 then
            local ni = z
            if sub_sol[ni] == 0 and sub_vis[ni] == 0 then
              if not pure_down or ly >= sub_ceil[lx - 1] then
                sub_vis[ni] = 1; qt = qt + 1; sub_q[qt] = z - 1
              end
            end
          end
          if lx + 1 < n then
            local ni = z + 2
            if sub_sol[ni] == 0 and sub_vis[ni] == 0 then
              if not pure_down or ly >= sub_ceil[lx + 1] then
                sub_vis[ni] = 1; qt = qt + 1; sub_q[qt] = z + 1
              end
            end
          end
          if ly > 0 then
            local py_up = by + (ly - 1) * step
            if py_up >= clamp_y and (not pure_down or (ly - 1) >= sub_ceil[lx]) then
              local ni = z - n + 1
              if sub_sol[ni] == 0 and sub_vis[ni] == 0 then
                sub_vis[ni] = 1; qt = qt + 1; sub_q[qt] = z - n
              end
            end
          end
          if ly + 1 < n then
            local ni = z + n + 1
            if sub_sol[ni] == 0 and sub_vis[ni] == 0 then
              if not pure_down or (ly + 1) >= sub_ceil[lx] then
                sub_vis[ni] = 1; qt = qt + 1; sub_q[qt] = z + n
              end
            end
          end
        end

        if qt > 0 then
          -- Horizontal RLE + vertical merging within this border cell.
          for k in pairs(prev_er) do prev_er[k] = nil end
          for ly = 0, n - 1 do
            for k in pairs(curr_er) do curr_er[k] = nil end
            local off = ly * n
            local y1 = by + ly * step
            local y2 = math.min(sea_y, y1 + step)
            local lx = 0
            while lx < n do
              if sub_vis[off + lx + 1] == 1 then
                local rx0 = lx
                lx = lx + 1
                while lx < n and sub_vis[off + lx + 1] == 1 do
                  lx = lx + 1
                end
                local rx1 = lx - 1
                local x1 = bx + rx0 * step
                local x2 = math.min(w, bx + (rx1 + 1) * step)
                if x2 > x1 and y2 > y1 then
                  local key = rx0 * 16 + rx1
                  local pr = prev_er[key]
                  if pr and pr.y2 == y1 then
                    pr.y2 = y2
                    curr_er[key] = pr
                  else
                    local r = { x1 = x1, y1 = y1, x2 = x2, y2 = y2 }
                    edge_rects[#edge_rects + 1] = r
                    curr_er[key] = r
                  end
                end
              else
                lx = lx + 1
              end
            end
            prev_er, curr_er = curr_er, prev_er
          end
          g._prev_edge_row, g._curr_edge_row = prev_er, curr_er
        end
      end
    end

    g.body_rects = body_rects
    g.edge_rects = edge_rects
    g.surface_spans = surface_spans
    g.waterfall_rects = waterfall_rects
    if not g:is_active() then
      g.edge_settled = true
    end
  end

  -- The sea rose from `from_y` to `to_y`: the land it covers is washed away,
  -- and pools it covers are part of it.
  local function sea_rose(from_y, to_y)
    local cy0 = math.max(0, math.floor((to_y - 1) / CELL))
    local cy1 = math.min(rows - 1, math.floor((from_y - 1) / CELL))
    for cy = cy0, cy1 do
      local base = cy * cols
      local submerged = cy * CELL >= to_y
      local opened, wet = false, false
      for i = base + 1, base + cols do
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
  function g:step(frame, sea_y, on_sea_drain)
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
      if not g.edge_settled then
        g.edge_settled = true
        g.has_dirty = true
      end
      if g.has_dirty then g:rebuild_geometry() end
      return 0
    end

    local sea_limit = g.sea_y
    local processed = 0
    local budget = g.max_active_cells
    local sweeps = g.relax_sweeps
    local row_buf = g._row_buf
    local left_first = ((frame or 0) & 1) == 0

    for cy = max_y, min_y, -1 do
      if row_active[cy] then
        if processed >= budget then break end
        row_active[cy] = false

        local base = cy * cols
        local below_base = (cy + 1) * cols
        local row_bottom_px = (cy + 1) * CELL
        local row_changed = false
        local row_needs_wake = false
        local below_sea = (cy * CELL >= sea_limit)
        local is_sea_row = (not below_sea) and ((row_bottom_px >= sea_limit) or (cy + 1 >= rows))

        -- Pass 1: Vertical gravity drop (WA's sea supports stacking from above).
        local has_water = false
        local col_start = left_first and 0 or (cols - 1)
        local col_end = left_first and (cols - 1) or 0
        local col_step = left_first and 1 or -1

        for cx = col_start, col_end, col_step do
          local i = base + cx + 1
          local lv = level[i]
          if lv > 0 and static_cell[i] == 0 then
            processed = processed + 1
            if below_sea then
              level[i] = 0
              lv = 0
              row_changed = true
              mark_dirty(cy)
              if is_sea_row then sea_cd[cx] = 0 end
            elseif not is_sea_row and ensure_solid(cx, cy + 1) == 0 then
              local bi = below_base + cx + 1
              if static_cell[bi] == 0 then
                local blv = level[bi]
                local room = MAX_LVL - blv
                if room > 0 then
                  local amt = (lv < room) and lv or room
                  level[i] = lv - amt
                  level[bi] = blv + amt
                  lv = lv - amt
                  flow_vy[i] = flow_vy[i] + amt
                  flow_vy[bi] = flow_vy[bi] + amt
                  row_had_flow[cy] = true
                  row_had_flow[cy + 1] = true
                  g.has_flow = true
                  row_changed = true
                  mark_dirty(cy)
                  mark_dirty(cy + 1)
                  wake_row(cy + 1)
                  if cy > 0 then wake_row(cy - 1) end
                end
              end
            end
            if lv > 0 then has_water = true end
          elseif is_sea_row then
            sea_cd[cx] = 0
          end
        end

        if is_sea_row and not has_water then
          for cx = 0, cols - 1 do sea_cd[cx] = 0 end
        end

        -- Pass 2: Horizontal span relaxation over contiguous open runs on row cy.
        if has_water and not below_sea then
          local cx = 0
          while cx < cols do
            if ensure_solid(cx, cy) == 0 and static_cell[base + cx + 1] == 0 then
              local rx0 = cx
              local run_has_water = false
              local run_total = 0
              local run_min = MAX_LVL
              local run_max = 0
              local supported = true
              local has_drop = false

              while cx < cols do
                local i = base + cx + 1
                if ensure_solid(cx, cy) ~= 0 or static_cell[i] ~= 0 then break end
                local lv = level[i]
                if lv > 0 then run_has_water = true end
                run_total = run_total + lv
                if lv < run_min then run_min = lv end
                if lv > run_max then run_max = lv end
                if not is_sea_row and ensure_solid(cx, cy + 1) == 0 and level[below_base + cx + 1] < MAX_LVL then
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
                      row_changed = true
                      mark_dirty(cy)
                      if cy > 0 then wake_row(cy - 1) end
                      if level[i] > 0 then row_needs_wake = true end
                    end
                  elseif supported and run_total <= 1 then
                    level[base + rx0 + 1] = 0
                    if is_sea_row then sea_cd[rx0] = 0 end
                    row_changed = true
                    mark_dirty(cy)
                  elseif has_drop then
                    row_needs_wake = true
                  end
                elseif supported and (run_max - run_min) <= 2 then
                  -- Fast flat-pool snap & sleep: distribute exact mass evenly with
                  -- deterministic center remainder and put the entire run to sleep.
                  local q = run_total // rlen
                  local rem = run_total % rlen
                  local center_start = rx0 + ((rlen - rem) // 2)
                  local center_end = center_start + rem - 1
                  local snapped = false
                  for k = rx0, rx1 do
                    local target = q + ((k >= center_start and k <= center_end) and 1 or 0)
                    local i = base + k + 1
                    if level[i] ~= target then
                      level[i] = target
                      snapped = true
                    end
                  end
                  if snapped then
                    row_changed = true
                    mark_dirty(cy)
                  end
                else
                  -- Copy run into scratch buffer.
                  for k = 1, rlen do
                    row_buf[k] = level[base + rx0 + k]
                  end

                  local max_flow = (sweeps >= 3) and 6 or 4
                  local run_moved = false

                  if supported then
                    -- Case 1: Clamped Prefix-Sum Flux (never deadlocks on 16,15,14,...,1 ramps!).
                    local q = run_total // rlen
                    local rem = run_total % rlen
                    local center_start = (rlen - rem) // 2 + 1
                    local center_end = center_start + rem - 1
                    local flux = g._flux
                    local cum = 0
                    for k = 1, rlen - 1 do
                      local target_k = q + ((k >= center_start and k <= center_end) and 1 or 0)
                      cum = cum + (row_buf[k] - target_k)
                      if cum > max_flow then
                        flux[k] = max_flow
                      elseif cum < -max_flow then
                        flux[k] = -max_flow
                      else
                        flux[k] = cum
                      end
                    end

                    local ks = left_first and 1 or (rlen - 1)
                    local ke = left_first and (rlen - 1) or 1
                    local kstep = left_first and 1 or -1
                    for k = ks, ke, kstep do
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
                      elseif f < 0 then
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
                  else
                    -- Case 2: Nearest-Drop-Off Drain (pulls water cleanly toward breach from both sides).
                    local is_drop = g._is_drop
                    local dist_l = g._dist_l
                    local dist_r = g._dist_r
                    local INF = rlen + 100
                    for k = 1, rlen do
                      local x = rx0 + k - 1
                      local d = (ensure_solid(x, cy + 1) == 0 and level[below_base + x + 1] < MAX_LVL)
                      if (edge_l and k == 1) or (edge_r and k == rlen) then
                        d = true
                      end
                      is_drop[k] = d
                      if d then
                        dist_l[k] = 0
                      elseif k > 1 then
                        dist_l[k] = dist_l[k - 1] + 1
                      else
                        dist_l[k] = INF
                      end
                    end
                    for k = rlen, 1, -1 do
                      if is_drop[k] then
                        dist_r[k] = 0
                      elseif k < rlen then
                        dist_r[k] = dist_r[k + 1] + 1
                      else
                        dist_r[k] = INF
                      end
                    end

                    -- Move water toward its nearest drop-off in flow order (left-moving L->R, right-moving R->L).
                    for k = 2, rlen do
                      local v = row_buf[k]
                      if v > 0 and not is_drop[k] then
                        local dl, dr = dist_l[k], dist_r[k]
                        local go_left = (dl < dr) or (dl == dr and ((frame + k) & 1) == 0)
                        if go_left then
                          local dst = row_buf[k - 1]
                          local room = MAX_LVL - dst
                          if room > 0 then
                            local mv = v
                            if mv > max_flow then mv = max_flow end
                            if mv > room then mv = room end
                            row_buf[k] = v - mv
                            row_buf[k - 1] = dst + mv
                            local fi = base + rx0 + k
                            flow_vx[fi] = flow_vx[fi] - mv
                            flow_vx[fi - 1] = flow_vx[fi - 1] - mv
                            row_had_flow[cy] = true
                            g.has_flow = true
                            run_moved = true
                          end
                        end
                      end
                    end
                    for k = rlen - 1, 1, -1 do
                      local v = row_buf[k]
                      if v > 0 and not is_drop[k] then
                        local dl, dr = dist_l[k], dist_r[k]
                        local go_right = (dr < dl) or (dl == dr and ((frame + k) & 1) == 1)
                        if go_right then
                          local dst = row_buf[k + 1]
                          local room = MAX_LVL - dst
                          if room > 0 then
                            local mv = v
                            if mv > max_flow then mv = max_flow end
                            if mv > room then mv = room end
                            row_buf[k] = v - mv
                            row_buf[k + 1] = dst + mv
                            local fi = base + rx0 + k
                            flow_vx[fi] = flow_vx[fi] + mv
                            flow_vx[fi + 1] = flow_vx[fi + 1] + mv
                            row_had_flow[cy] = true
                            g.has_flow = true
                            run_moved = true
                          end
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
                  end

                  if run_moved then
                    row_changed = true
                    mark_dirty(cy)
                    local new_min, new_max = MAX_LVL, 0
                    for k = 1, rlen do
                      local v = row_buf[k]
                      local x = rx0 + k - 1
                      level[base + x + 1] = v
                      if v < new_min then new_min = v end
                      if v > new_max then new_max = v end
                      -- Wake below if water sits above an open cell.
                      if v > 0 and ensure_solid(x, cy + 1) == 0 and level[below_base + x + 1] < MAX_LVL then
                        wake_row(cy + 1)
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
                            row_changed = true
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
                              row_changed = true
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
              cx = cx + 1
            end
          end
        end

        if row_changed or row_needs_wake then
          if row_needs_wake then
            wake_row(cy)
          end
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

    if g.has_dirty then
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
