-- KTK rules against a mock match: a Crate Collector at each turn's start until the attackers'
-- last 30 seconds, and the rules window at the first turn.
-- From the mods root: lua tests/px/test_ktk_rules.lua
local here = arg[0]:match("^(.*[/\\])") or ""
local PX = here .. "../../px/"
package.path = PX .. "?.lua;" .. package.path

local failed = 0
local function check(name, ok, detail)
  if ok then return end
  failed = failed + 1
  print("  FAIL " .. name .. (detail ~= nil and ("   [" .. tostring(detail) .. "]") or ""))
end

local CC = "px.extra_weapons.crate_collector"
local windows, starts, logs

local function worm(group)
  local w = { ammo_group = group, stock = {} }
  function w:ammo(weapon, n)
    if type(n) == "table" then self.stock[weapon] = n.set end
    return self.stock[weapon] or 0
  end
  return w
end

local function fresh(placed)
  windows, starts, logs = {}, {}, {}
  for name in pairs(package.loaded) do
    if name:match("^lib/") or name:match("^scheme/") then package.loaded[name] = nil end
  end
  wa = {
    log = function(line) logs[#logs + 1] = line end,
    hud = { window = function(spec)
      local w = { spec = spec, open = true }
      function w:close() self.open = false end
      windows[#windows + 1] = w
      return w
    end },
    world = { frame = function() return 0 end },
    on = setmetatable({}, { __index = function(_, name)
      return function(fn) if name == "turn_start" then starts[#starts + 1] = fn end end
    end }),
  }
  local chunk = assert(loadfile(PX .. "components/ktk_rules.lua"))
  chunk().install({ weapons = placed or { [CC] = true } })
end

local function turn(w)
  for _, fn in ipairs(starts) do fn({ worm = w }) end
end

local function clock(ms) require("lib/ktk_clock").set(function() return ms end) end

-- The rules window.
do
  fresh()
  check("nothing before the first turn", #windows == 0)
  turn(worm(0))
  check("the rules window opens at the first turn", #windows == 1 and windows[1].open)
  local lines = windows[1] and windows[1].spec.lines or {}
  check("a title and four rules", #lines == 5 and lines[1][1] == "KTK 3.3", #lines)
  check("attackers in red, defenders in blue",
    lines[2] and lines[2][1]:find("^Attackers %(red%)") and lines[2].color == "red"
      and lines[3] and lines[3][1]:find("^Defenders %(blue%)") and lines[3].color == "blue")
end

-- Each turn starts with one Crate Collector, used or not.
do
  fresh()
  clock(120000)
  local red, blue = worm(0), worm(1)
  turn(red)
  check("a turn starts with one", red:ammo(CC) == 1, red:ammo(CC))
  red.stock[CC] = 0
  turn(blue)
  check("only the turn's team gets one", blue:ammo(CC) == 1 and red:ammo(CC) == 0)
  turn(red)
  check("used, it's back next turn", red:ammo(CC) == 1)
end

-- With 30 seconds or less left no team gets a new one; an unused one stays.
do
  fresh()
  local red, blue = worm(0), worm(1)
  red.stock[CC], blue.stock[CC] = 0, 1
  clock(30000)
  turn(red)
  check("30 s left: none for a team that used its own", red:ammo(CC) == 0, red:ammo(CC))
  turn(blue)
  check("30 s left: an unused one stays", blue:ammo(CC) == 1)
  clock(30020)
  turn(red)
  check("30.02 s left: still handed out", red:ammo(CC) == 1)
end

-- No King on the map: one every turn.
do
  fresh()
  local red = worm(0)
  turn(red)
  check("no King: one every turn", red:ammo(CC) == 1)
end

-- Off the panel: the rules window still opens, nothing handed out.
do
  fresh({})
  turn(worm(0))
  local said = false
  for _, line in ipairs(logs) do said = said or line:find("^KTK rules: no Crate Collector") ~= nil end
  check("no Crate Collector: the window only, a log line", #starts == 1 and #windows == 1 and said)
end

if failed > 0 then
  print("KTK rules: " .. failed .. " failed")
  os.exit(1)
end
print("KTK rules: ok")
