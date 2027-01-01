-- Worm-safe automatic natural basin detector & filler.
-- Runs once after worms are placed (first turn_start). Single bottom-up pass
-- finds sealed pockets above WA's bottom sea, caps or skips any basin that
-- touches a living worm's safety envelope, and fills selected basins settled.

local M = {}

local CELL = 8
local MIN_BASIN_CELLS = 16
local MIN_BASIN_ROWS = 2
local WORM_PAD_X = 16
local WORM_PAD_TOP = 16
local WORM_PAD_BOT = 24

-- Pure detection routine: takes a fluid_grid whose solid[] is already scanned,
-- a list of worm positions ({ { x = ..., y = ... }, ... }), mode
-- ("low" | "medium" | "high"), and deterministic rng() returning [0, 1).
-- Returns number of basins filled and total cells filled.
function M.auto_fill(grid, worms, mode, rng)
  if not mode or mode == "off" then return 0, 0 end
  local cols, rows = grid.cols, grid.rows
  local solid = grid.solid
  local sea_row = math.min(rows - 1, math.floor((grid.sea_y - 1) / CELL))
  if sea_row < 1 then return 0, 0 end

  -- 1. Bottom-up containment pass: an air run [rx0..rx1] is contained iff both
  --    ends hit solid walls (not map edges) and every cell beneath is solid or contained.
  --    Leave tables sparse (nil = falsy) to avoid pre-zeroing millions of cells on mega-maps.
  local contained = {}

  for cy = sea_row, 0, -1 do
    local base = cy * cols
    local below_base = (cy + 1) * cols
    local cx = 0
    while cx < cols do
      if solid[base + cx + 1] == 0 then
        local rx0 = cx
        while cx < cols and solid[base + cx + 1] == 0 do
          cx = cx + 1
        end
        local rx1 = cx - 1
        if rx0 > 0 and rx1 < cols - 1 then
          local supported = true
          if cy >= sea_row then
            supported = false
          else
            for x = rx0, rx1 do
              local bi = below_base + x + 1
              if solid[bi] ~= 1 and contained[bi] ~= 1 then
                supported = false
                break
              end
            end
          end
          if supported then
            for x = rx0, rx1 do
              contained[base + x + 1] = 1
            end
          end
        end
      else
        cx = cx + 1
      end
    end
  end

  -- 2. Connected components over contained cells.
  local label = {}
  local basins = {}
  local q = {}

  for cy = 0, sea_row do
    local base = cy * cols
    for cx = 0, cols - 1 do
      local start_i = base + cx + 1
      if contained[start_i] == 1 and not label[start_i] then
        local bid = #basins + 1
        local b = {
          id = bid,
          min_cx = cx,
          max_cx = cx,
          min_cy = cy,
          max_cy = cy,
          cells = {},
          open_top = false,
          fill_top = cy,
        }
        label[start_i] = bid
        local head, tail = 1, 1
        q[tail] = start_i
        tail = tail + 1

        while head < tail do
          local ci = q[head]
          head = head + 1
          local ccy = (ci - 1) // cols
          local ccx = (ci - 1) % cols
          b.cells[#b.cells + 1] = ci
          if ccx < b.min_cx then b.min_cx = ccx end
          if ccx > b.max_cx then b.max_cx = ccx end
          if ccy < b.min_cy then b.min_cy = ccy end
          if ccy > b.max_cy then b.max_cy = ccy end

          if ccy == 0 or (solid[ci - cols] == 0 and contained[ci - cols] ~= 1) then
            b.open_top = true
          end

          -- 4-connected neighbors.
          if ccx > 0 then
            local ni = ci - 1
            if contained[ni] == 1 and not label[ni] then label[ni] = bid; q[tail] = ni; tail = tail + 1 end
          end
          if ccx + 1 < cols then
            local ni = ci + 1
            if contained[ni] == 1 and not label[ni] then label[ni] = bid; q[tail] = ni; tail = tail + 1 end
          end
          if ccy > 0 then
            local ni = ci - cols
            if contained[ni] == 1 and not label[ni] then label[ni] = bid; q[tail] = ni; tail = tail + 1 end
          end
          if ccy < sea_row then
            local ni = ci + cols
            if contained[ni] == 1 and not label[ni] then label[ni] = bid; q[tail] = ni; tail = tail + 1 end
          end
        end

        basins[bid] = b
      end
    end
  end

  -- 3. Apply worm safety caps: never submerge any living worm.
  if worms then
    for i = 1, #worms do
      local wm = worms[i]
      if wm and wm.x and wm.y then
        local cx0 = math.max(0, math.floor((wm.x - WORM_PAD_X) / CELL))
        local cx1 = math.min(cols - 1, math.floor((wm.x + WORM_PAD_X) / CELL))
        local cy0 = math.max(0, math.floor((wm.y - WORM_PAD_TOP) / CELL))
        local cy1 = math.min(sea_row, math.floor((wm.y + WORM_PAD_BOT) / CELL))
        local safe_row = math.floor((wm.y + WORM_PAD_BOT) / CELL) + 1
        for cy = cy0, cy1 do
          local base = cy * cols
          for cx = cx0, cx1 do
            local bid = label[base + cx + 1]
            if bid then
              local b = basins[bid]
              if safe_row > b.fill_top then
                b.fill_top = safe_row
              end
            end
          end
        end
      end
    end
  end

  -- 4. Filter eligible basins and sort deterministically.
  local eligible = {}
  for i = 1, #basins do
    local b = basins[i]
    local raw_depth = b.max_cy - b.min_cy + 1
    if #b.cells >= MIN_BASIN_CELLS and raw_depth >= MIN_BASIN_ROWS and b.open_top then
      -- Target ~85% of the basin's depth, never rising above worm safety cap.
      local target_top = b.min_cy + math.max(1, math.floor(raw_depth * 0.15))
      if target_top < b.fill_top then target_top = b.fill_top end
      local capped_depth = b.max_cy - target_top + 1
      if capped_depth >= MIN_BASIN_ROWS then
        b.target_top = target_top
        eligible[#eligible + 1] = b
      end
    end
  end

  table.sort(eligible, function(a, b)
    if a.min_cy ~= b.min_cy then return a.min_cy < b.min_cy end
    return a.min_cx < b.min_cx
  end)

  if #eligible == 0 then return 0, 0 end

  -- 5. Pick subset according to mode.
  local share = (mode == "low" and 0.35) or (mode == "medium" and 0.65) or 1.0
  local chosen = {}
  if share >= 1.0 or #eligible == 1 then
    chosen = eligible
  else
    local want = math.max(1, math.floor(#eligible * share + 0.5))
    -- Deterministic Fisher-Yates using supplied rng (wa.random in-game).
    local pool = {}
    for i = 1, #eligible do pool[i] = eligible[i] end
    for i = #pool, 2, -1 do
      local r = rng and rng() or 0.5
      local j = math.floor(r * i) + 1
      if j < 1 then j = 1 elseif j > i then j = i end
      pool[i], pool[j] = pool[j], pool[i]
    end
    for i = 1, want do
      chosen[i] = pool[i]
    end
  end

  -- 6. Fill chosen basins settled (no active rows needed — 100% contained).
  --    Mark dirty chunks by basin bounding box and leave geometry rebuild to
  --    water_render:draw()'s budgeted on-screen-first rebuild.
  local filled_basins = 0
  local filled_cells = 0
  local max_lvl = grid.MAX_LVL
  local level = grid.level
  local has_rect_dirty = (grid.mark_dirty_rect ~= nil)

  for i = 1, #chosen do
    local b = chosen[i]
    local target_top = b.target_top
    local placed = 0
    for k = 1, #b.cells do
      local ci = b.cells[k]
      local cy = (ci - 1) // cols
      if cy >= target_top then
        level[ci] = max_lvl
        if not has_rect_dirty then
          grid:mark_dirty(cy, (ci - 1) % cols)
        end
        placed = placed + 1
      end
    end
    if placed > 0 then
      if has_rect_dirty then
        grid:mark_dirty_rect(b.min_cx, target_top, b.max_cx, b.max_cy)
      end
      filled_basins = filled_basins + 1
      filled_cells = filled_cells + placed
    end
  end

  return filled_basins, filled_cells
end

return M
