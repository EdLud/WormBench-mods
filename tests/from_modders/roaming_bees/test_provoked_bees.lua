-- Plain Lua harness for lib/bee.lua: a bee hit by a stone goes after the worm
-- nearest it, of any team; no other hit angers it. Run from anywhere:
--   lua tests/from_modders/roaming_bees/test_provoked_bees.lua
-- Every worm stands still, so no bee picks one by itself: only a hit sends it.
-- Each hit arrives on a handle that refuses writes, as one from inside another
-- pack's call on the bee does.
local PACK_ROOT = (arg[0]:match("^(.*[/\\])") or "") .. "../../../from_modders/roaming_bees/"

local frame = 0
local actors, worms = {}, {}
local wa = {
  random = function(lo) return lo end,
  math = { cos = math.cos, sin = math.sin, atan = function(y, x) return math.atan(y, x or 1) end },
  log = function() end,
  sound = { play = function() end },
  world = {
    frame = function() return frame end,
    water = function() return 10000 end,
    size = function() return { w = 4000, h = 2000 } end,
  },
  land = { trace = function() return nil end, solid = function() return false end },
  worms = { all = function() return worms end },
  actors = {
    all = function() return actors end,
    -- WA's movement is modelled as the speed the brain asks for.
    spawn = function(spec)
      local a = { id = #actors + 1, x = spec.x, y = spec.y, vx = spec.vx, vy = spec.vy,
        facing = 1, on = spec.on }
      function a:fits() return true end
      function a:in_water() return false end
      function a:gfx() end
      function a:frame() end
      function a:sleep() end
      -- A bee that reaches its worm bursts there: it stays where it burst.
      function a:explode() self.burst = true end
      function a:remove() end
      actors[#actors + 1] = a
      return a
    end,
  },
}
local land_mock = dofile((arg[0]:match("^(.*[/\\])") or "") .. "land_mock.lua")
local sky = land_mock.new()
land_mock.install(wa, sky)
local env = setmetatable({ wa = wa }, { __index = _G })
env.require = function(name) return assert(loadfile(PACK_ROOT .. name .. ".lua", "t", env))() end
local bee = env.require("lib/bee")

local STONE = "px.stone.hit" -- the kind a stone's hit on a bee carries

local function check(what, ok, detail)
  if not ok then error("FAIL: " .. what .. (detail and ("   [" .. tostring(detail) .. "]") or ""), 2) end
  print("  ok   " .. what)
end

local function worm(id, team, x, turn, y)
  -- No room to be carried off: a bee that reaches the worm bursts.
  return { id = id, kind = "worm", team = team, hp = 100, x = x, y = y or 500, vx = 0, vy = 0,
    state = "idle", taken = false, turn = turn or false, fits = function() return false end }
end

local function step(n)
  for _ = 1, n do
    frame = frame + 1
    for _, a in ipairs(actors) do
      if not a.burst then
        a.on.frame(a, { slept = 0 })
        a.x, a.y = a.x + a.vx, a.y + a.vy
      end
    end
  end
end

-- A fresh bee at x 1000; after its spawn tumble, a hit from `team`, then how
-- far it has gone 40 frames later (120 when the hit spins it first), and the
-- farthest it got.
local function after_hit(opts, team, damage, push, kind)
  actors, frame = {}, 0
  local owner = worms[1]
  local a = assert(bee.spawn_actor({ x = 1000, y = 500, owner = owner, rogue = opts.rogue, team = opts.team }))
  step(60)
  a.x, a.y, a.vx, a.vy = 1000, 500, 0, 0
  -- As a stone's `bee:hit` delivers it: the handle is borrowed, so the
  -- engine refuses a write to it (mlua's "error mutably borrowing userdata").
  local borrowed = setmetatable({}, { __index = a,
    __newindex = function() error("error mutably borrowing userdata") end })
  a.on.hit(borrowed, { kind = kind or STONE, damage = damage or 0, vx = push or 0, vy = 0, team = team })
  local farthest = 0
  for _ = 1, damage and damage > 0 and 120 or 40 do
    step(1)
    if math.abs(a.x - 1000) > math.abs(farthest) then farthest = a.x - 1000 end
  end
  return a.x - 1000, farthest
end

print("bee: provoked by a stone")
do
  -- Worm 1 (team 1, its turn) 300 px left of the bee, worm 2 (team 2) 250 px
  -- right, worm 3 (team 2) 900 px right.
  worms = { worm(1, 1, 700, true), worm(2, 2, 1250), worm(3, 2, 1900) }
  local dx = after_hit({ rogue = true }, 1)
  check("a stone thrown by team 1 sends it after the nearest worm, team 2's", dx > 20, dx)
  dx = after_hit({ rogue = true }, 2)
  check("and one thrown by team 2 after the same worm, its own thrower's teammate", dx > 20, dx)
  dx = after_hit({ rogue = true }, 2, 5)
  check("still after it once the hit's spin is over", dx > 20, dx)
  dx = after_hit({ rogue = true }, 0)
  check("a stone whose thrower is gone angers it as well", dx > 20, dx)
  dx = after_hit({ rogue = false, team = 2 }, 2)
  check("a keeper bee goes after its own team's worm when that's the nearest", dx > 20, dx)

  worms[2].hp = 0
  dx = after_hit({ rogue = true }, 2)
  check("the nearest living worm: past a dead one", dx < -20, dx)
  worms[2].hp = 100

  local pushed = after_hit({ rogue = true }, 0, nil, 4, "bullet")
  check("a push still lands, on its next think", pushed > 20, pushed)

  -- A full-power stone: 25.5 a frame, half as the push, 1.5 times that on a bee.
  local _, knocked = after_hit({ rogue = true }, 0, 25, 25.5 / 2, "bullet")
  check("a hit's spin slows it: a full-power knock takes it under 100 px",
    knocked > 40 and knocked < 100, knocked)

  local quiet = after_hit({ rogue = true }, 2, nil, nil, "bullet")
  check("a bullet doesn't anger it", math.abs(quiet) < 20, quiet)
  quiet = after_hit({ rogue = true }, 2, nil, nil, "prod")
  check("nor a Prod's hit", math.abs(quiet) < 20, quiet)
end

-- A bee at (x, y) over `land`, hit by `team` (damage 5, push vx/vy), then run
-- until it bursts or `frames` pass: the bee, the frame it burst, the nearest
-- its centre came to the land, and that distance at the end.
local function angry_run(x, y, team, frames, land, vx, vy, kind)
  -- Time moves on, as in a match: the pathfinder's cells, kept 100 frames,
  -- are looked at afresh over the new land.
  actors, frame = {}, frame + 1000
  land = land or sky
  land_mock.install(wa, sky)
  local a = assert(bee.spawn_actor({ x = x, y = y, owner = worms[1], rogue = true }))
  step(60)
  land_mock.install(wa, land)
  a.x, a.y, a.vx, a.vy = x, y, 0, 0
  a.on.hit(a, { kind = kind or STONE, damage = 5, vx = vx or 0, vy = vy or 0, team = team })
  local nearest = land.distance(a.x, a.y)
  for i = 1, frames do
    step(1)
    nearest = math.min(nearest, land.distance(a.x, a.y))
    if a.burst then return a, i, nearest, land.distance(a.x, a.y) end
  end
  land_mock.install(wa, sky)
  return a, nil, nearest, land.distance(a.x, a.y)
end

print("bee: angry")
do
  worms = { worm(1, 1, 2600, true), worm(2, 2, 3990, false, 1990) }
  local a, burst = angry_run(1000, 500, 1, 600)
  check("flies at its worm far past a chase's 440 px (1600 px) and reaches it",
    burst and math.abs(a.x - 2600) < 40, burst or a.x)

  -- A wall from above the sky to 100 px over the floor, the worm behind it
  -- level with the bee: the way round is 400 px down and back up.
  local walled = land_mock.new({ { 0, 800, 4000, 900 }, { 1350, -400, 1420, 700 } })
  worms = { worm(1, 1, 1800, true, 300), worm(2, 2, 3990, false, 1990) }
  local nearest
  a, burst, nearest = angry_run(1000, 300, 1, 900, walled)
  check("finds its way under the wall to the worm behind it",
    burst and math.abs(a.x - 1800) < 40, burst or (a.x .. "," .. a.y))
  check("its body never in the land on the way", nearest > 8, nearest)
  land_mock.install(wa, sky)

  worms = { worm(1, 1, 3200, true), worm(2, 2, 3990, false, 1990) }
  actors, frame = {}, 0
  a = assert(bee.spawn_actor({ x = 1000, y = 500, owner = worms[1], rogue = true }))
  step(60)
  a.x, a.y, a.vx, a.vy = 1000, 500, 0, 0
  a.on.hit(a, { kind = kind or STONE, damage = 5, vx = 0, vy = 0, team = 1 })
  step(60)
  worms[1].hp = 0
  step(90)
  check("calms down once its worm is dead", not a.burst
    and math.abs(a.vx) + math.abs(a.vy) < 3, math.abs(a.vx) + math.abs(a.vy))

  -- A worm too far to reach in 5 seconds.
  worms = { worm(1, 1, 3900, true), worm(2, 2, 3990, false, 100) }
  worms[1].y = 1900
  actors, frame = {}, 0
  a = assert(bee.spawn_actor({ x = 300, y = 300, owner = worms[1], rogue = true }))
  step(60)
  a.x, a.y, a.vx, a.vy = 300, 300, 0, 0
  a.on.hit(a, { kind = STONE, damage = 5, vx = 0, vy = 0, team = 1 })
  step(240)
  local before = math.abs(a.vx) + math.abs(a.vy)
  step(60)
  check("still flying at it just under 5 seconds on", before > 5, before)
  check("calm again after 5 seconds", not a.burst
    and math.abs(a.vx) + math.abs(a.vy) < 3, math.abs(a.vx) + math.abs(a.vy))
end

print("bee: angry at a worm it can't reach")
do
  -- Replay 2026-12-02 14.56.32: a worm in a pocket under the floor, 125 px
  -- below the bee, with no way to it. The bee flew straight at it and sat
  -- pressed against the land until its anger ran out. Now it calms down.
  local floor = land_mock.new({ { 0, 360, 4000, 900 } })
  worms = { worm(1, 1, 1200, true, 456), worm(2, 2, 3990, false, 100) }
  local a, burst, nearest = angry_run(1180, 331, 1, 250, floor)
  check("it doesn't reach the worm", not burst)
  check("nor go down at it: it keeps its 15 px from the floor", nearest >= 15, nearest)
end

print("bee: 15 px from the land")
do
  -- A floor 40 px under the bee, a knock of 8 px a frame straight at it.
  worms = { worm(1, 1, 3200, true), worm(2, 2, 400) }
  local floor = land_mock.new({ { 0, 540, 4000, 700 } })
  local _, _, nearest, last = angry_run(1000, 500, 0, 120, floor, 0, 8 / 1.5, "bullet")
  check("a knock at the land never puts its body in it", nearest > 8, nearest)
  check("and it gets its 15 px back", last >= 8 + 15 - 1, last)

  -- A bee at rest 20 px over a floor (12 px between body and land), with no
  -- roam point it can reach: it moves off on its own to keep its 15 px.
  local low = land_mock.new({ { 0, 520, 4000, 700 } })
  land_mock.install(wa, low)
  actors, frame = {}, 0
  local a = assert(bee.spawn_actor({ x = 1000, y = 500, owner = worms[1], rogue = true }))
  step(60)
  a.x, a.y, a.vx, a.vy = 1000, 500, 0, 0
  step(60)
  check("a bee at rest near the land backs off to 15 px", low.distance(a.x, a.y) >= 8 + 15 - 1,
    low.distance(a.x, a.y))
  land_mock.install(wa, sky)
end

print("bee: roaming")
do
  -- Every draw at its top: the bee roams 55 px left and 110 px up of where it
  -- started, at (945, 390). On its way there, land appears over that point
  -- (5 px inside it): held off 23 px, the bee can never get within the 20 px
  -- that count as arriving (the replay of 2026-12-02 09.32.19: bees 303 and
  -- 306 hovered so all match).
  local draw = wa.random
  wa.random = function(_, hi) return hi end
  worms = { worm(1, 1, 3900, false, 1900) }
  land_mock.install(wa, sky)
  actors, frame = {}, 0
  local a = assert(bee.spawn_actor({ x = 1000, y = 500, owner = worms[1], rogue = true }))
  local over = land_mock.new({ { 900, 330, 1000, 395 } })
  step(300)
  land_mock.install(wa, over)
  step(300)
  local moved = 0
  for _ = 1, 100 do
    local x, y = a.x, a.y
    step(1)
    moved = moved + math.abs(a.x - x) + math.abs(a.y - y)
  end
  check("a roam point it can't reach is given up: it comes to rest elsewhere",
    moved < 1 and over.distance(a.x, a.y) > 30, string.format("%.1f px moved, %.0f from the land", moved, over.distance(a.x, a.y)))
  wa.random = draw
  land_mock.install(wa, sky)
end

print("bee: a Bee drum's grace")
do
  -- A blast that would kill it, `after` frames past its spawn: whether it
  -- burst within 200 frames.
  local function blasted(grace, after)
    actors, frame = {}, 0
    worms = { worm(1, 1, 3500) }
    local a = assert(bee.spawn_actor({ x = 1000, y = 500, owner = worms[1], rogue = true, grace = grace }))
    step(after)
    a.on.hit(a, { kind = "blast", damage = 1000, vx = 6, vy = -6, team = 1 })
    step(200)
    return a.burst == true
  end
  check("a blast in its first second passes it by", not blasted(50, 1))
  check("and the frame its grace ends, reaches it", blasted(50, 50))
  check("a bee spawned without one is hit at once", blasted(nil, 1))
end

print("all provoked-bee checks passed")
