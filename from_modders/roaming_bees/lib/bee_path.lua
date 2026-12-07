-- Ways through the land for a flying bee: A* over 16 px cells. A cell is
-- open when the bee's body fits there (a circle of 9 px clear of land), at
-- its centre or 6 px off it, so a gap from about 24 px wide is found however
-- it lines up with the cells. One costs more when land is within 10 px of
-- the body (a circle of 18), so a path keeps its distance where it can and
-- squeezes through where it must. A search runs a slice a frame, every bee's
-- together, and gives the same path on every machine.
--
-- A route (a map bee's patrol or carry, `P.start(..., P.ROUTE)` or
-- `P.RIDE`) goes by the widest openings: an open cell costs more the less
-- room it has (18, 28, 40 or 56 px clear), so the way keeps to the middle of
-- a cave and takes a wide gap over a narrow one unless that is far shorter.
-- A ride (a bee with a worm under it, searched for their middle) passes a
-- cell only where both fit, clear of the land, oil drums and mines (WA moves
-- the bee round a drum, but not the worm it carries): the bee's 9 px circle
-- 9 px above the middle, the worm's 9 px below, the middle up to 8 px off the
-- cell's centre; a tight
-- cell (any the bee fits) only near its start, since a carrying bee waits low
-- enough for a worm on the floor to reach it.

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

-- The searches: an angry bee's (nil), a route's and a ride's.
P.ROUTE, P.RIDE = "route", "ride"
-- Room past an open cell's 18 px a route tells apart, widest last, and what a
-- step costs by it: tight 16, open 5.5, then 2.8, 1.7 and 1, about (56 / r)^1.5.
local WIDE_PX = { 28, 40, 56 }
local ROUTE_COST = { 5.5, 2.8, 1.7, 1 }
local ROUTE_TIGHT_COST = 16
local ROUTE_GOAL_PX = 24 -- a route's path ends this near its point
local RIDE_GOAL_PX = 40 -- a ride's, whose point may be too near the floor for both
local RIDE_START_PX = 48 -- a ride passes tight cells this near its start
local PAIR_PX = 9 -- a ride's bee and worm, each a circle this far above and below its middle
P.RIDE_WITH = { "terrain", "oil", "mines" } -- what a ride keeps its worm clear of
-- Where a ride's middle may sit in a cell that isn't open, from its centre.
local RIDE_OFFSETS = { { 0, 0 }, { 0, -4 }, { 0, 4 }, { 0, -8 }, { 0, 8 }, { -6, 0 }, { 6, 0 } }
-- A route across a wide map with many floors looks at over 100,000 cells
-- (Portrait Gallery's floor to roof: 104,000); a search holds about 200
-- bytes a cell.
local ROUTE_MAX_CELLS = 150000
local ROUTE_BUDGET = 400 -- cells a frame, every route search together

-- What a cell is: BLOCKED, OPEN (clear at its centre), or tight with the
-- body fitting at its centre (TIGHT) or at one of OFFSETS (TIGHT + n).
local BLOCKED, OPEN, TIGHT = 0, 1, 2
local OFFSETS = { { 0, -6 }, { 0, 6 }, { -6, 0 }, { 6, 0 } }
-- Land this near a cell's centre is inside every body that fits 6 px off it.
local CORE_PX = 3
local ROW = 4096 -- cells a row in a key: more than any map's width needs
local ROW_OFFSET = 64 -- rows above the map's top a key can name

local cells, cacheFrame = {}, nil
local wide = {} -- an open cell's room past 18 px: 0, or 1..3 for WIDE_PX's
local rides = {} -- where a ride's middle fits in a cell that isn't open: an offset, or false
local budgetFrame, budget, routeBudget = nil, 0, 0
local CIRCLE = { x = 0, y = 0, radius = 0 }
local LINE = { x0 = 0, y0 = 0, x1 = 0, y1 = 0, radius = 0 }

local function key(i, j) return (j + ROW_OFFSET) * ROW + i end

-- Whether a circle of `radius` at (x, y) is clear of land, or of what
-- `with` names (wa.world.collides').
function P.clear_at(x, y, radius, with)
  CIRCLE.x, CIRCLE.y, CIRCLE.radius, CIRCLE.with = x, y, radius, with
  return not wa.world.collides(CIRCLE)
end

-- Whether a circle of `radius` flies from one point to the other clear of
-- land, or of what `with` names.
function P.clear_line(x0, y0, x1, y1, radius, with)
  LINE.x0, LINE.y0, LINE.x1, LINE.y1, LINE.radius, LINE.with = x0, y0, x1, y1, radius, with
  return wa.world.trace(LINE) == nil
end

-- This frame's cells, looked at afresh every CACHE_FRAMES frames.
local function freshen()
  local frame = wa.world.frame() or 0
  if not cacheFrame or frame - cacheFrame >= CACHE_FRAMES or frame < cacheFrame then
    cells, wide, rides, cacheFrame = {}, {}, {}, frame
  end
  if budgetFrame ~= frame then budgetFrame, budget, routeBudget = frame, FRAME_BUDGET, ROUTE_BUDGET end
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

-- Where a ride's bee and worm fit in cell (i, j): its offset in
-- RIDE_OFFSETS, or nil.
local function rideFit(i, j)
  local k = key(i, j)
  local r = rides[k]
  if r == nil then
    r = false
    local x, y = i * CELL + HALF, j * CELL + HALF
    for n = 1, #RIDE_OFFSETS do
      local o = RIDE_OFFSETS[n]
      local mx, my = x + o[1], y + o[2]
      if P.clear_at(mx, my - PAIR_PX, P.FIT_PX, P.RIDE_WITH) and P.clear_at(mx, my + PAIR_PX, P.FIT_PX, P.RIDE_WITH) then
        r = n
        break
      end
    end
    rides[k] = r
  end
  return r or nil
end

-- Whether a ride may pass tight cell (i, j): near where it starts.
local function nearStart(job, i, j)
  local dx, dy = i * CELL + HALF - job.sx, j * CELL + HALF - job.sy
  return dx * dx + dy * dy <= RIDE_START_PX * RIDE_START_PX
end

-- What a step into cell (i, j), of kind `c`, costs `job`; nil where it can't go.
local function stepCost(job, i, j, c)
  local kind = job.kind
  if not kind then return c == OPEN and 1 or TIGHT_COST end
  if kind == P.RIDE and not rideFit(i, j) then
    return nearStart(job, i, j) and ROUTE_TIGHT_COST or nil
  end
  if c ~= OPEN then return ROUTE_TIGHT_COST end
  local k = key(i, j)
  local w = wide[k]
  if not w then
    local x, y = i * CELL + HALF, j * CELL + HALF
    w = 0
    for n = #WIDE_PX, 1, -1 do
      if P.clear_at(x, y, WIDE_PX[n]) then w = n break end
    end
    wide[k] = w
  end
  return ROUTE_COST[w + 1]
end

-- Whether `job` may pass cell (i, j), of kind `c`.
local function passable(job, i, j, c)
  return c ~= BLOCKED and (job.kind ~= P.RIDE or rideFit(i, j) or nearStart(job, i, j))
end

-- Where the bee flies through cell (i, j): where its body fits, or riding,
-- where its middle and the worm's fit.
local function spot(i, j, b, kind)
  local x, y = i * CELL + HALF, j * CELL + HALF
  local c = cellAt(i, j, b)
  local r = kind == P.RIDE and rideFit(i, j)
  if r then
    local o = RIDE_OFFSETS[r]
    x, y = x + o[1], y + o[2]
  elseif c > TIGHT then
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
      xs[#xs + 1], ys[#ys + 1] = spot(here % ROW, here // ROW - ROW_OFFSET, job.b, job.kind)
    end
  end
  return { x = xs, y = ys }
end

-- A search from (sx, sy) to within GOAL_PX of (tx, ty): an angry bee's, or
-- with `kind` P.ROUTE or P.RIDE a route's (see the top). Run it with P.run;
-- once `done`, `path` holds the way ({ x = {...}, y = {...} }) or is nil.
function P.start(sx, sy, tx, ty, kind)
  freshen()
  local b = bounds()
  local si, sj = math.floor(sx / CELL), math.floor(sy / CELL)
  local job = {
    b = b, tx = tx, ty = ty, ti = math.floor(tx / CELL), tj = math.floor(ty / CELL),
    hk = {}, hf = {}, hs = {}, n = 0, seq = 0,
    g = {}, from = {}, closed = {}, looked = 0,
    start = key(si, sj), done = false, kind = kind, sx = sx, sy = sy,
    goal = kind == P.RIDE and RIDE_GOAL_PX or kind and ROUTE_GOAL_PX or GOAL_PX,
    max = kind and ROUTE_MAX_CELLS or MAX_CELLS,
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
  local kind = job.kind
  limit = math.min(limit, kind and routeBudget or budget)
  local b, g, from, closed = job.b, job.g, job.from, job.closed
  local tx, ty, ti, tj = job.tx, job.ty, job.ti, job.tj
  local goal2 = job.goal * job.goal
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
      if job.looked >= job.max then job.done = true break end
      local gk = g[k]
      for d = 1, 8 do
        local st = STEPS[d]
        local di, dj = st[1], st[2]
        local ni, nj = i + di, j + dj
        local c = cellAt(ni, nj, b)
        local cost = c ~= BLOCKED and stepCost(job, ni, nj, c)
        -- A diagonal step never cuts a corner of land (or, riding, of a tight cell).
        if cost and (di == 0 or dj == 0
            or (passable(job, i + di, j, cellAt(i + di, j, b)) and passable(job, i, j + dj, cellAt(i, j + dj, b)))) then
          local nk = key(ni, nj)
          if not closed[nk] then
            local ng = gk + st[3] * cost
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
  if kind then routeBudget = routeBudget - looked else budget = budget - looked end
  return job.done
end

return P
