-- Ways through the land for a flying bee: A* over 16 px cells. A cell is
-- open when the bee's body fits there (a circle of 9 px clear of land), at
-- its centre or 6 px off it, so a gap from about 24 px wide is found however
-- it lines up with the cells. One costs more when land is within 10 px of
-- the body (a circle of 18), so a path keeps its distance where it can and
-- squeezes through where it must. A search runs a slice a frame, every bee's
-- together, and gives the same path on every machine.

local P = {}

local CELL = 16
local HALF = CELL / 2
P.FIT_PX = 9 -- the bee's body (8) and a pixel
P.CLEAR_PX = 18 -- the body and a path's 10 px margin
local TIGHT_COST = 4 -- a cell nearer land than that, against an open one
local WEIGHT = 1.2 -- leans the search toward the worm: a fair path, found sooner
local GOAL_PX = 32 -- a path ends this near the worm (a bee reaches at 34)
local MAX_CELLS = 12000 -- a search that looks at more finds no way
local FRAME_BUDGET = 400 -- cells searched a frame, every search together
local CACHE_FRAMES = 100 -- the land changes: cells are looked at afresh this often
local SKY_PX = 256 -- above an open map's top, a path may fly over it
local WATER_GAP_PX = 24 -- and stays this far above the water

-- What a cell is: BLOCKED, OPEN (clear at its centre), or tight with the
-- body fitting at its centre (TIGHT) or at one of OFFSETS (TIGHT + n).
local BLOCKED, OPEN, TIGHT = 0, 1, 2
local OFFSETS = { { 0, -6 }, { 0, 6 }, { -6, 0 }, { 6, 0 } }
-- Land this near a cell's centre is inside every body that fits 6 px off it.
local CORE_PX = 3
local ROW = 4096 -- cells a row in a key: more than any map's width needs
local ROW_OFFSET = 64 -- rows above the map's top a key can name

local cells, cacheFrame = {}, nil
local budgetFrame, budget = nil, 0
local CIRCLE = { x = 0, y = 0, radius = 0 }
local LINE = { x0 = 0, y0 = 0, x1 = 0, y1 = 0, radius = 0 }

local function key(i, j) return (j + ROW_OFFSET) * ROW + i end

-- Whether a circle of `radius` at (x, y) is clear of land.
function P.clear_at(x, y, radius)
  CIRCLE.x, CIRCLE.y, CIRCLE.radius = x, y, radius
  return not wa.world.collides(CIRCLE)
end

-- Whether a circle of `radius` flies from one point to the other clear of land.
function P.clear_line(x0, y0, x1, y1, radius)
  LINE.x0, LINE.y0, LINE.x1, LINE.y1, LINE.radius = x0, y0, x1, y1, radius
  return wa.world.trace(LINE) == nil
end

-- This frame's cells, looked at afresh every CACHE_FRAMES frames.
local function freshen()
  local frame = wa.world.frame() or 0
  if not cacheFrame or frame - cacheFrame >= CACHE_FRAMES or frame < cacheFrame then
    cells, cacheFrame = {}, frame
  end
  if budgetFrame ~= frame then budgetFrame, budget = frame, FRAME_BUDGET end
end

local function cellAt(i, j, b)
  if i < 0 or i > b.imax or j < b.jmin or j > b.jmax then return BLOCKED end
  local k = key(i, j)
  local c = cells[k]
  if c then return c end
  local x, y = i * CELL + HALF, j * CELL + HALF
  if P.clear_at(x, y, P.CLEAR_PX) then
    c = OPEN
  elseif P.clear_at(x, y, P.FIT_PX) then
    c = TIGHT
  else
    c = BLOCKED
    if P.clear_at(x, y, CORE_PX) then
      for n = 1, #OFFSETS do
        if P.clear_at(x + OFFSETS[n][1], y + OFFSETS[n][2], P.FIT_PX) then
          c = TIGHT + n
          break
        end
      end
    end
  end
  cells[k] = c
  return c
end

-- Where the bee flies through cell (i, j): where its body fits.
local function spot(i, j, b)
  local x, y = i * CELL + HALF, j * CELL + HALF
  local c = cellAt(i, j, b)
  if c > TIGHT then
    local o = OFFSETS[c - TIGHT]
    x, y = x + o[1], y + o[2]
  end
  return x, y
end

local function bounds()
  local size = wa.world.size()
  local top = wa.world.cavern() and 0 or -SKY_PX
  local water = math.floor(wa.world.water())
  local bottom = (water > 0 and water or size.h) - WATER_GAP_PX
  return { imax = (size.w - 1) // CELL, jmin = top // CELL, jmax = bottom // CELL - 1 }
end

-- Octile distance in cells: straight steps 1, diagonal ones 1.4142.
local function octile(i, j, ti, tj)
  local di, dj = math.abs(i - ti), math.abs(j - tj)
  if di < dj then di, dj = dj, di end
  return di + 0.4142 * dj
end

-- The open cells as a binary heap on f, ties to the earlier pushed: the
-- same order on every machine.
local function push(job, k, f)
  local hk, hf, hs = job.hk, job.hf, job.hs
  job.seq = job.seq + 1
  local s = job.seq
  local n = job.n + 1
  job.n = n
  while n > 1 do
    local p = n // 2
    local pf = hf[p]
    if pf < f or (pf == f and hs[p] < s) then break end
    hk[n], hf[n], hs[n] = hk[p], pf, hs[p]
    n = p
  end
  hk[n], hf[n], hs[n] = k, f, s
end

local function pop(job)
  local n = job.n
  if n == 0 then return nil end
  local hk, hf, hs = job.hk, job.hf, job.hs
  local top = hk[1]
  local k, f, s = hk[n], hf[n], hs[n]
  hk[n], hf[n], hs[n] = nil, nil, nil
  n = n - 1
  job.n = n
  if n > 0 then
    local i = 1
    while true do
      local c = i * 2
      if c > n then break end
      if c < n and (hf[c + 1] < hf[c] or (hf[c + 1] == hf[c] and hs[c + 1] < hs[c])) then
        c = c + 1
      end
      if hf[c] > f or (hf[c] == f and hs[c] > s) then break end
      hk[i], hf[i], hs[i] = hk[c], hf[c], hs[c]
      i = c
    end
    hk[i], hf[i], hs[i] = k, f, s
  end
  return top
end

-- The cells from the start to `k` as points, the start left out: only where
-- the way turns, and its end.
local function build(job, k)
  local keys = {}
  while k and k ~= job.start do
    keys[#keys + 1] = k
    k = job.from[k]
  end
  keys[#keys + 1] = job.start
  local xs, ys = {}, {}
  for n = #keys - 1, 1, -1 do
    local prev, here, after = keys[n + 1], keys[n], keys[n - 1]
    local keep = not after
    if after then
      local turnsI = (here % ROW - prev % ROW) ~= (after % ROW - here % ROW)
      local turnsJ = (here // ROW - prev // ROW) ~= (after // ROW - here // ROW)
      keep = turnsI or turnsJ
    end
    if keep then
      xs[#xs + 1], ys[#ys + 1] = spot(here % ROW, here // ROW - ROW_OFFSET, job.b)
    end
  end
  return { x = xs, y = ys }
end

-- A search from (sx, sy) to within GOAL_PX of (tx, ty). Run it with P.run;
-- once `done`, `path` holds the way ({ x = {...}, y = {...} }) or is nil.
function P.start(sx, sy, tx, ty)
  freshen()
  local b = bounds()
  local si, sj = math.floor(sx / CELL), math.floor(sy / CELL)
  local job = {
    b = b, tx = tx, ty = ty, ti = math.floor(tx / CELL), tj = math.floor(ty / CELL),
    hk = {}, hf = {}, hs = {}, n = 0, seq = 0,
    g = {}, from = {}, closed = {}, looked = 0,
    start = key(si, sj), done = false,
  }
  job.g[job.start] = 0
  push(job, job.start, WEIGHT * octile(si, sj, job.ti, job.tj))
  return job
end

local STEPS = {
  { 1, 0, 1 }, { -1, 0, 1 }, { 0, 1, 1 }, { 0, -1, 1 },
  { 1, 1, 1.4142 }, { 1, -1, 1.4142 }, { -1, 1, 1.4142 }, { -1, -1, 1.4142 },
}

-- Looks at up to `limit` more cells of the search, within this frame's
-- budget. True once it's done.
function P.run(job, limit)
  if job.done then return true end
  freshen()
  limit = math.min(limit, budget)
  local b, g, from, closed = job.b, job.g, job.from, job.closed
  local tx, ty, ti, tj = job.tx, job.ty, job.ti, job.tj
  local goal2 = GOAL_PX * GOAL_PX
  local looked = 0
  while looked < limit do
    local k = pop(job)
    if not k then job.done = true break end
    if not closed[k] then
      closed[k] = true
      looked = looked + 1
      job.looked = job.looked + 1
      local i, j = k % ROW, k // ROW - ROW_OFFSET
      local dx, dy = i * CELL + HALF - tx, j * CELL + HALF - ty
      if dx * dx + dy * dy <= goal2 then
        job.path, job.done = build(job, k), true
        break
      end
      if job.looked >= MAX_CELLS then job.done = true break end
      local gk = g[k]
      for d = 1, 8 do
        local st = STEPS[d]
        local di, dj = st[1], st[2]
        local ni, nj = i + di, j + dj
        local c = cellAt(ni, nj, b)
        -- A diagonal step never cuts a corner of land.
        if c ~= BLOCKED and (di == 0 or dj == 0
            or (cellAt(i + di, j, b) ~= BLOCKED and cellAt(i, j + dj, b) ~= BLOCKED)) then
          local nk = key(ni, nj)
          if not closed[nk] then
            local ng = gk + st[3] * (c == OPEN and 1 or TIGHT_COST)
            local old = g[nk]
            if not old or ng < old then
              g[nk], from[nk] = ng, k
              push(job, nk, ng + WEIGHT * octile(ni, nj, ti, tj))
            end
          end
        end
      end
    end
  end
  budget = budget - looked
  return job.done
end

return P
