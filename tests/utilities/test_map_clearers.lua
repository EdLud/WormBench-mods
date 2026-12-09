-- Object clearers (features/clearers.lua, wf.sdk's map_clear.lua) against a mock match: WA's mines and oil
-- drums in a clearer go, those outside stay, until the first turn has started.
-- From the mods root: lua tests/utilities/test_map_clearers.lua
local here = arg[0]:match("^(.*[/\\])") or ""
local root = here .. "../../utilities/"
package.path = root .. "?.lua;" .. package.path
package.preload["wf-lib/map_shapes"] = function() return dofile(here .. "../../sdk/map_shapes.lua") end
package.preload["wf-lib/map_clear"] = function() return dofile(here .. "../../sdk/map_clear.lua") end

local failed = 0
local function check(name, ok, detail)
  if ok then return end
  failed = failed + 1
  print("  FAIL " .. name .. (detail ~= nil and ("   [" .. tostring(detail) .. "]") or ""))
end

local clearers, mines, drums, on, logs

local function body(list, x, y)
  local b = { x = x, y = y }
  function b:remove()
    for i, o in ipairs(list) do
      if o == self then
        table.remove(list, i)
        self.removed = true
        return true
      end
    end
    return false
  end
  list[#list + 1] = b
  return b
end

local function clearer(params, x, y)
  params.mines = params.mines ~= false
  params.drums = params.drums ~= false
  params.sentries, params.bees, params.magnets = true, true, true
  clearers[#clearers + 1] = { type = "core.object_clearer", name = "", x = x or 0, y = y or 0, params = params }
end

local function rect(x1, y1, x2, y2, params)
  params = params or {}
  params.shape, params.size = "rectangle", { x1 = x1, y1 = y1, x2 = x2, y2 = y2 }
  clearer(params, (x1 + x2) // 2, (y1 + y2) // 2)
end

wa = {
  log = function(s) logs[#logs + 1] = s end,
  map = { objects = function(kind) return kind == "core.object_clearer" and clearers or {} end },
  mines = { all = function() return { table.unpack(mines) } end },
  oil = { all = function() return { table.unpack(drums) } end },
  on = {
    turn_start = function(fn) on.turn_start[#on.turn_start + 1] = fn end,
    frame = function(fn) on.frame[#on.frame + 1] = fn end,
  },
}

local feature = assert(loadfile(root .. "features/clearers.lua"))()

local function reset()
  clearers, mines, drums, logs = {}, {}, {}, {}
  on = { turn_start = {}, frame = {} }
end
local function frame() for _, fn in ipairs(on.frame) do fn() end end
local function turn_start() for _, fn in ipairs(on.turn_start) do fn({}) end end

-- A rectangle takes the mines and drums in it, not those outside; nothing blows up, it logs what went.
reset()
rect(100, 400, 400, 500)
local inside, outside = body(mines, 250, 495), body(mines, 450, 495)
local drum = body(drums, 120, 490)
feature.install()
frame()
check("mine inside removed", inside.removed)
check("mine outside kept", not outside.removed)
check("drum inside removed", drum.removed)
check("logged", logs[1] == "Object clearers: removed 1 mines, 1 oil drums", logs[1])

-- A clearer that leaves mines keeps them, and still takes drums.
reset()
rect(100, 400, 400, 500, { mines = false })
local kept, gone = body(mines, 250, 495), body(drums, 250, 495)
feature.install()
frame()
check("mines off: mine kept", not kept.removed)
check("mines off: drum removed", gone.removed)

-- A circle and an outline cover only what's in them.
reset()
clearer({ shape = "circle", radius = 50 }, 300, 300)
clearer({ shape = "outline", outline = { { x = 600, y = 200 }, { x = 700, y = 300 }, { x = 600, y = 300 } } })
local c_in, c_out = body(mines, 330, 330), body(mines, 345, 345)
local o_in, o_out = body(mines, 620, 290), body(mines, 690, 220)
feature.install()
frame()
check("circle: in", c_in.removed)
check("circle: corner of its box out", not c_out.removed)
check("outline: in", o_in.removed)
check("outline: corner of its box out", not o_out.removed)

-- It keeps clearing until the first turn has started, then stops.
reset()
rect(100, 400, 400, 500)
feature.install()
frame()
local late = body(mines, 200, 495)
frame()
check("a mine there before the turn starts goes", late.removed)
local at_turn = body(mines, 200, 495)
turn_start()
check("one there at the first turn start goes", at_turn.removed)
local after = body(mines, 200, 495)
frame()
check("one on the first turn's frame goes", after.removed)
local later = body(mines, 200, 495)
frame()
turn_start()
check("one after that stays", not later.removed)

-- A map with no clearers hooks nothing; clear on its own (a spawn zone's call) removes nothing.
reset()
body(mines, 200, 495)
feature.install()
check("no clearers: no hooks", #on.frame == 0 and #on.turn_start == 0)
feature.clear()
check("no clearers: nothing removed", #mines == 1 and #logs == 0)

if failed > 0 then
  print(failed .. " failed")
  os.exit(1)
end
print("map clearers: ok")
