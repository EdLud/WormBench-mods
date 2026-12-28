-- Map flames (lib/map_flames.lua) against a mocked WA: a map's flame drops one instant, unspreading flame of no team
-- a random gap after the last, counting only on frames the turn clock counts down; a longest gap of 0 keeps it
-- steady, one below the shortest drops nothing, and a coloured flame is tinted.
--
--   lua mods/tests/px/test_map_flames.lua        (from the engine repo root)
local root = HIGHLANDER_ROOT or ((arg[0]:match("^(.*[/\\])") or "") .. "../../px/")
package.path = root .. "?.lua;" .. package.path

local failed = 0
local function check(name, ok, detail)
  if ok then print("  ok   " .. name) return end
  failed = failed + 1
  print("  FAIL " .. name .. (detail ~= nil and ("   [" .. tostring(detail) .. "]") or ""))
end

local fires, actors, logs, rolls = {}, {}, {}, {}
local frame_fn
local clock = 45000
wa = {
  log = function(s) logs[#logs + 1] = s end,
  on = { frame = function(f) frame_fn = f end },
  world = { turn_clock = function() return clock end },
  -- The middle of the range, so a gap's length is known; every roll is noted.
  random = function(lo, hi)
    rolls[#rolls + 1] = { lo, hi }
    return (lo + hi) // 2
  end,
  actors = { spawn = function(spec)
    local a = { alive = true, spec = spec }
    actors[#actors + 1] = a
    return a
  end },
  fire = { spawn = function(spec) fires[#fires + 1] = spec return #fires end },
}

local function object(name, x, y, params) return { name = name, type = "px.flame", x = x, y = y, params = params } end
local flames = require("lib/map_flames")
flames.install({
  object("Steady", 100, 200, { gap_min = 1000, gap_max = 0, tinted = false, colour = 0x40A0FF }),
  object("Random", 300, 50, { gap_min = 200, gap_max = 600, tinted = true, colour = 0x4BE14B }),
  object("Wrong", 500, 60, { gap_min = 800, gap_max = 400, tinted = false, colour = 0 }),
})

check("a longest gap below the shortest is logged and drops nothing",
  logs[1] and logs[1]:find("Wrong", 1, true) and logs[1]:find("no flames", 1, true), logs[1])

-- Runs `n` frames; `counting` says whether the turn clock goes down on them.
local function run(n, counting)
  for _ = 1, n do
    if counting then clock = clock - 20 end
    frame_fn()
  end
end

run(100, false)
check("nothing while the turn clock stands still", #fires == 0, #fires)

local function at(x) local n = 0 for _, f in ipairs(fires) do if f.x == x then n = n + 1 end end return n end

run(49, true)
check("the steady flame: none before its 50 frames", at(100) == 0, at(100))
run(1, true)
check("the steady flame: one at 50 frames (1000 ms)", at(100) == 1, at(100))
check("the random flame: a gap of 10 to 30 frames, 20 rolled", rolls[2] and rolls[2][1] == 10 and rolls[2][2] == 30
  and at(300) == 2, at(300))

local f = fires[1]
check("one instant flame that never spreads", f.count == 0 and f.damage == 0 and f.decay_mode == "instant"
  and f.duration == 1500, f.decay_mode)
check("dropped from rest at its place", f.vx == 0 and f.vy == 0)
check("it never moves the camera", f.camera == false, f.camera)
check("no team's: an actor of no team owns it", #actors == 1 and actors[1].spec.owner == "none"
  and f.owner == actors[1])
local tinted, plain
for _, g in ipairs(fires) do
  if g.x == 300 then tinted = g end
  if g.x == 100 then plain = g end
end
check("the coloured flame is tinted, the other not", tinted.tint == 0x4BE14B and plain.tint == nil, tinted.tint)

local before = #fires
run(200, false)
check("the gaps stand still while the clock does", #fires == before, #fires)
run(1, true) -- the clock moves again from where it stood
check("they go on from where they stopped", #fires == before)
run(49, true)
check("the steady flame keeps its 50 frames", at(100) == 2, at(100))

actors[1].alive = false
run(50, true)
check("a new owner when the old one is gone", #actors == 2, #actors)

if failed > 0 then
  print(failed .. " check(s) failed")
  os.exit(1)
end
print("Map flames: ok")
