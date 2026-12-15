-- Crate spawns (features/map_crates.lua) against a mock match: crates by id, a counted wa.random.
-- From the mods root: lua tests/utilities/test_map_crates.lua
local root = (arg[0]:match("^(.*[/\\])") or "") .. "../../utilities/"
package.path = root .. "?.lua;" .. package.path

local failed = 0
local function check(name, ok, detail)
  if ok then return end
  failed = failed + 1
  print("  FAIL " .. name .. (detail ~= nil and ("   [" .. tostring(detail) .. "]") or ""))
end

local objects, crates, spawned, hooks, logs, frame, rolls, empty

local function point(name, params)
  local p = {
    weapon = 50, health = 30, utility = 20, heal = 25, turn_start = true, every = 0, stack = false, drop = "parachute",
  }
  for k, v in pairs(params or {}) do p[k] = v end
  objects[#objects + 1] = { type = "core.crate_spawn", name = name, x = 100 * (#objects + 1), y = 50, params = p }
end

local function setup()
  objects, crates, spawned, hooks, logs, frame, rolls, empty = {}, {}, {}, {}, {}, 0, {}, {}
  local next_id = 256
  _G.wa = {
    log = function(s) logs[#logs + 1] = s end,
    random = function(a, b)
      local r = table.remove(rolls, 1) or a
      assert(r >= a and r <= b, "roll out of range")
      return r
    end,
    map = { objects = function(kind) assert(kind == "core.crate_spawn") return objects end },
    crates = {
      all = function()
        local out = {}
        for _, c in ipairs(crates) do out[#out + 1] = c end
        return out
      end,
      spawn = function(s)
        if empty[s.kind] then error("crates.spawn: the crate deck holds no " .. s.kind .. " crate") end
        next_id = next_id + 1
        local c = { id = next_id, x = s.x, y = s.y, kind = s.kind, health = s.health, drop = s.drop }
        crates[#crates + 1] = c
        spawned[#spawned + 1] = c
        return c
      end,
    },
    world = { frame = function() return frame end },
    on = {
      turn_start = function(f) hooks.turn_start = hooks.turn_start or {} table.insert(hooks.turn_start, f) end,
      turn_end = function(f) hooks.turn_end = hooks.turn_end or {} table.insert(hooks.turn_end, f) end,
      frame = function(f) hooks.frame = f end,
    },
  }
  package.loaded["features/map_crates"] = nil
end

local function install() require("features/map_crates").install() end
local function turn() for _, f in ipairs(hooks.turn_start) do f() end end
local function turn_end() for _, f in ipairs(hooks.turn_end or {}) do f() end end
local function frames(n)
  for _ = 1, n do
    frame = frame + 1
    if hooks.frame then hooks.frame() end
  end
end
local function pick(c)
  for i, x in ipairs(crates) do
    if x == c then table.remove(crates, i) return end
  end
end

-- No points: nothing is hooked.
setup()
install()
check("no points: no hooks", hooks.turn_start == nil and hooks.frame == nil)

-- Turn start, no stacking: a second turn drops nothing while the first crate lies there.
setup()
point("A")
install()
check("turn only: no frame hook", hooks.frame == nil and hooks.turn_end == nil)
turn()
check("turn: one crate", #spawned == 1, #spawned)
check("turn: at the point", spawned[1].x == 100 and spawned[1].y == 50)
check("turn: parachute", spawned[1].drop == "chute", spawned[1].drop)
turn()
check("turn: no second while the first lies there", #spawned == 1, #spawned)
pick(spawned[1])
turn()
check("turn: another once picked", #spawned == 2, #spawned)

-- Stacking drops every turn.
setup()
point("A", { stack = true, drop = "teleport" })
install()
turn() turn() turn()
check("stack: three crates", #spawned == 3, #spawned)
check("stack: teleport", spawned[1].drop == "teleport")

-- Shares: the roll walks weapon, health, utility.
setup()
point("A", { stack = true, heal = 70 })
install()
rolls = { 1, 50, 51, 80, 81, 100 }
for _ = 1, 6 do turn() end
local kinds = {}
for i, c in ipairs(spawned) do kinds[i] = c.kind end
check("shares: kinds", table.concat(kinds, ",") == "weapon,weapon,health,health,utility,utility", table.concat(kinds, ","))
check("shares: health crate heals", spawned[3].health == 70 and spawned[1].health == nil)

-- A zero share is never drawn.
setup()
point("A", { stack = true, weapon = 0, health = 0, utility = 5 })
install()
rolls = { 1, 5 }
turn() turn()
check("zero share: only utility", spawned[1].kind == "utility" and spawned[2].kind == "utility")

-- The clock: 1000 ms is 50 frames.
setup()
point("A", { turn_start = false, every = 1000, stack = true })
install()
turn()
check("clock: no turn drop", #spawned == 0, #spawned)
frames(49)
check("clock: none before 50 frames", #spawned == 0, #spawned)
frames(1)
check("clock: one at 50 frames", #spawned == 1, #spawned)
frames(100)
check("clock stacking: three at 150 frames", #spawned == 3, #spawned)

-- The clock stands still from the end of a turn's retreat to the next turn's start, and before the first turn.
setup()
point("A", { turn_start = false, every = 600, stack = true }) -- 30 frames
install()
frames(100)
check("clock between turns: none before the first turn", #spawned == 0, #spawned)
turn()
frames(20)
turn_end()
frames(500)
check("clock between turns: none while WA settles", #spawned == 0, #spawned)
turn()
frames(9)
check("clock between turns: counts on from where it stopped", #spawned == 0, #spawned)
frames(1)
check("clock between turns: one 30 turn frames in", #spawned == 1, #spawned)

-- The clock without stacking stands still while its crate lies there, and counts from its pickup.
setup()
point("A", { turn_start = false, every = 200 }) -- 10 frames
install()
turn()
frames(10)
check("clock wait: first", #spawned == 1, #spawned)
frames(40)
check("clock wait: none while it lies there", #spawned == 1, #spawned)
pick(spawned[1])
frames(5) -- frame 55: the look that sees it gone, and the clock's first frame
frames(8)
check("clock wait: not yet", #spawned == 1, #spawned)
frames(1)
check("clock wait: the 10th frame from the look", #spawned == 2, #spawned)

-- A kind the deck has none of is skipped and logged once; the point keeps dropping the others.
setup()
point("A", { stack = true, weapon = 1, health = 0, utility = 1 })
install()
empty.utility = true
rolls = { 2, 2, 1 }
turn() turn() turn()
check("empty deck: only the weapon crate", #spawned == 1 and spawned[1].kind == "weapon", #spawned)
local refused = 0
for _, l in ipairs(logs) do if l:find("drops no utility crate") then refused = refused + 1 end end
check("empty deck: logged once", refused == 1, refused)

-- An author's empty point is logged and drops nothing.
setup()
point("NoShare", { weapon = 0, health = 0, utility = 0 })
point("NoWhen", { turn_start = false, every = 0 })
install()
check("empty points: no hooks", hooks.turn_start == nil)
check("empty points: logged", #logs == 2 and logs[1]:find("NoShare") and logs[2]:find("NoWhen"), table.concat(logs, " | "))

if failed == 0 then print("map_crates: ok") else print("map_crates: " .. failed .. " failed") os.exit(1) end
