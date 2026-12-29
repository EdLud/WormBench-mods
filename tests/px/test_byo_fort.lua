-- BYO Fort rules: Tetris Builders by the number of teams, and the line down the middle.
-- From the mods root: lua tests/px/test_byo_fort.lua
local here = arg[0]:match("^(.*[/\\])") or ""
local PX = HIGHLANDER_ROOT or here .. "../../px/"
package.path = PX .. "?.lua;" .. package.path

local failed = 0
local function check(what, ok, detail)
  if ok then print("  ok   " .. what); return end
  failed = failed + 1
  print("  FAIL " .. what .. (detail ~= nil and ("   [" .. tostring(detail) .. "]") or ""))
end

local TB = "px.tetris_builder"
local drawn, hooks, worms, now, clock, notices, windows, cuts, ammo

local function add(id, team, side, x)
  local w = { id = id, team = team, ammo_group = side, x = x, y = 300, hp = 100, state = "standing" }
  function w:ammo(_, n) ammo[self.ammo_group] = n.set end
  function w:fits() return not self.buried end
  function w:warp(t) self.x, self.y, self.vx, self.warps = t.x, t.y, t.vx, (self.warps or 0) + 1; return true end
  function w:set_state(s) self.state = s end
  function w:release() self.taken = false end
  worms[#worms + 1] = w
  return w
end

local function fresh(placed)
  hooks, worms, now, clock, notices, windows, cuts, ammo = {}, {}, 0, 30000, 0, 0, 0, {}
  for name in pairs(package.loaded) do
    if name:match("^lib/") or name:match("^scheme/") or name:match("^wf%-lib/") then package.loaded[name] = nil end
  end
  package.loaded["lib/rules_window"] = { install = function() windows = windows + 1 end }
  package.loaded["lib/weapon_hint"] = { notice = function() notices = notices + 1 end }
  package.loaded["wf-lib/map_shapes"] = { FIELD = "field", load_art = function() end }
  wa = {
    log = function() end,
    depth = { BEHIND_TERRAIN = 1 },
    sorted = function(t)
      local k = {}
      for key in pairs(t) do k[#k + 1] = key end
      table.sort(k)
      return k
    end,
    worms = { all = function() return worms end },
    land = { cut = function() cuts = cuts + 1 end },
    world = {
      size = function() return { w = 2000, h = 700 } end, frame = function() return now end,
      turn_clock = function() return clock end, set_turn_clock = function(ms) clock = ms end,
    },
    on = setmetatable({}, { __index = function(_, name)
      return function(f) hooks[name] = hooks[name] or {}; table.insert(hooks[name], f) end
    end }),
  }
  drawn = dofile(PX .. "../tests/draw_mock.lua")(wa, PX)
  dofile(PX .. "components/byo_fort.lua").install({ weapons = placed or { [TB] = {} } })
end
local function fire(name, ev) for _, f in ipairs(hooks[name] or {}) do f(ev or {}) end end
local function frame() now = now + 1; fire("frame") end
local function turn(w)
  for _, o in ipairs(worms) do o.turn = o == w end
  clock = 30000
  fire("turn_start", { worm = w })
  frame()
end
local function move(w, x, state) w.x, w.state = x, state or "walking"; frame() end

print("byo fort: the Tetris Builders")
for _, case in ipairs({ { 1, 2, 5 }, { 2, 2, 5 }, { 3, 3, 4 } }) do
  fresh()
  for i = 1, case[1] do add(i, i, 0, 100); add(i + 10, i + 3, 1, 1900) end
  turn(worms[1])
  local rules = require("lib/builder_rules")
  check(("%d against %d: %d a side, %d pieces each"):format(case[1], case[1], case[2], case[3]),
    ammo[0] == case[2] and ammo[1] == case[2] and rules.pieces == case[3] and rules.own_half, ammo[0])
end
ammo[0] = 0
turn(worms[1])
check("dealt once", ammo[0] == 0)
check("with the rules window", windows == 1)
fresh({}); add(1, 1, 0, 100); turn(worms[1])
check("no Tetris Builder on the panel: none handed out", ammo[0] == nil)

print("byo fort: the line")
local quads = drawn()
check("drawn down the middle, the whole map high",
  #quads == 2 and quads[2].points[1][1] == 999 and quads[2].points[1][2] == 0 and quads[2].points[3][2] == 700)
local function start()
  fresh()
  local w = add(1, 1, 0, 900)
  local other = add(2, 2, 1, 1900)
  turn(w)
  return w, other
end

local w, other = start()
move(w, 950); move(w, 996)
check("up to the line it walks", w.x == 996 and not w.warps)
move(w, 999)
check("on the line it goes back to where it last stood", w.x == 900 and notices == 1, w.x)
check("its turn still on for that frame", clock == 30000)
frame()
check("then it stands and its turn is over", w.state == "standing" and w.x == 900 and clock == 0)

w = start()
move(w, 960, "roping"); move(w, 1015, "roping")
check("a fast rope can't skip the line", w.x == 900)

w = start()
move(w, 1500, "teleporting"); move(w, 1500, "standing")
check("a teleport passes", w.x == 1500 and clock == 30000)
move(w, 1020); move(w, 990)
check("and the line holds from the other side, back to the new place", w.x == 1500, w.x)

w = start()
move(w, 990, "blasted"); move(w, 1010, "blasted"); move(w, 1040, "falling")
check("a worm that lost control passes", w.x == 1040 and clock == 30000)
move(w, 1040, "standing"); move(w, 1000)
check("back in control, it doesn't", w.x == 1040 and notices == 1)

w = start()
move(w, 990, "blasted"); move(w, 1000, "blasted"); move(w, 1000, "standing")
check("one that comes to rest on the line stays", w.x == 1000 and not w.warps)
move(w, 1002); move(w, 1010)
check("and walks off it", w.x == 1010 and not w.warps)

w, other = start()
move(other, 1000, "walking"); move(other, 900, "walking")
check("only the turn's worm", other.x == 900 and not other.warps)
fire("turn_end")
move(w, 1000)
check("and only in its turn", w.x == 1000)

w = start()
w.buried = true
move(w, 950); move(w, 1000)
check("a place built over since gets a shaft", cuts == 3 and w.x == 900, cuts)

w = start()
w.taken = true
move(w, 950, "falling"); move(w, 1000, "falling")
check("a worm on a vehicle is let go", w.taken == false and w.x == 900)

if failed > 0 then print(failed .. " check(s) failed"); os.exit(1) end
print("BYO Fort: ok")
