-- Glow: a faint white glow over settled snow, on the top pixel of each column of lying snow and on each frost spot.
local settle = require("lib/settle")

local glow = {}

local SIZE = 5 -- pixels across the glow round a single pixel; a 2x2 square's is one more
local ALPHA = 0x38 -- of one pixel's glow, added over the land, so faint
local CELL = 4 -- frost spots glow together by square of this many pixels
local REBUILDS = 2 -- changed chunks on screen built again a frame at most; the others wait their turn

-- Fewer, bigger boxes give the same light: a box's alpha is scaled so that it adds as much as the single glows it
-- stands for (light = alpha x area).
local function colour(glows, w, h)
  return math.min(0xFF, ALPHA * glows * SIZE * SIZE // (w * h)) << 24 | 0xFFFFFF
end

-- The glow's boxes of chunk c of the map, from the snow as the simulation left it, where its land is still there:
-- x, y, w, h, angle, frame, colour. Two neighbouring columns whose tops are level or a pixel apart glow as one box;
-- frost glows as one box per cell of the map that has frost, on the cell's first spot. Each box's centre pixel is
-- snow or frost, so the engine hides the box once that land is gone (on_land).
local cells, firsts = {}, {}
function glow.boxes(s, c, list)
  local solid = wa.land.solid
  local cols = s.cols
  local n = 0
  local function box(x, y, w, h, glows)
    list[n + 1], list[n + 2], list[n + 3], list[n + 4] = x, y, w, h
    list[n + 5], list[n + 6], list[n + 7] = 0, 0, colour(glows, w, h)
    n = n + 7
  end
  local function top(x)
    local col = cols[x]
    if col and col.depth > 0 and solid(x, col.top) then return col.top end
  end
  for x = c * settle.CHUNK, (c + 1) * settle.CHUNK - 1, 2 do
    local a, b = top(x), top(x + 1)
    if a and b and (a - b <= 1 and b - a <= 1) then
      local h = SIZE + (a ~= b and 1 or 0)
      box(x + 1, (a + b) / 2 + 0.5, SIZE + 1, h, 2)
    else
      if a then box(x + 0.5, a + 0.5, SIZE, SIZE, 1) end
      if b then box(x + 1.5, b + 0.5, SIZE, SIZE, 1) end
    end
  end
  local order = {}
  for _, spot in ipairs(s.chunks[c] or {}) do
    if solid(spot.x, spot.y) then
      local key = (spot.y // CELL) * 65536 + spot.x // CELL
      local had = cells[key]
      if not had then
        order[#order + 1] = key
        firsts[key] = spot
      end
      cells[key] = (had or 0) + spot.w * spot.w
    end
  end
  local size = CELL + SIZE - 1
  for _, key in ipairs(order) do
    local spot = firsts[key]
    box(spot.x + spot.w / 2, spot.y + spot.w / 2, size, size, cells[key])
    cells[key], firsts[key] = nil, nil
  end
  return n // 7
end

-- With snow in play, the draw for one frame: each chunk on screen whose snow changed is built again (a few a frame,
-- in turn) into its kept boxes, which the engine then draws every frame without the add-on, and hides where the land
-- under a box goes.
-- Only on a DLL with kept boxes (brush:keep): one that draws WA's frame and ours in one pass on the graphics card,
-- where the ground band costs no more than its boxes. A 1.0 DLL builds the band from full-screen copies each frame:
-- no glow.
function glow.install(W)
  if not W.kinds.snow then return nil end
  -- On the ground: in front of the land, behind the worms and what WA draws over it.
  local brush = wa.draw.brush{ sprite = W.keys["sprites/glow.png"], blend = "add", depth = wa.depth.TERRAIN - 1 }
  local ok, keeps = pcall(function() return brush.keep ~= nil end)
  if not (ok and keeps) then return nil end
  local kept, seen = {}, {}
  local list = {}
  local turn = 0
  return function(st)
    local s = settle.state
    if not s then return end
    local pad = SIZE + 1
    local c0, c1 = math.floor(st.left - pad) // settle.CHUNK, math.floor(st.right + pad) // settle.CHUNK
    local span = c1 - c0 + 1
    turn = turn + 1
    local budget = REBUILDS
    for i = 0, span - 1 do
      if budget == 0 then break end
      local c = c0 + (turn + i) % span
      local changes = s.changes[c] or 0
      if seen[c] ~= changes then
        budget = budget - 1
        kept[c] = kept[c] or brush:keep{ on_land = true }
        kept[c]:boxes(list, glow.boxes(s, c, list))
        seen[c] = changes
      end
    end
  end
end

return glow
