-- Plain Lua harness for lib/bee.lua's map bees (spawn.bee): a patrol flies its
-- points in order around the land, a carry takes the worm whose turn it is to
-- its drop point and flies back. Run from anywhere:
--   lua tests/from_modders/roaming_bees/test_map_bees.lua
local HERE = arg[0]:match("^(.*[/\\])") or ""
local PACK_ROOT = HERE .. "../../../from_modders/roaming_bees/"
local land_mock = dofile(HERE .. "land_mock.lua")

local frame = 0
local actors, worms, objects = {}, {}, {}
local on = { turn_start = {}, turn_end = {} }
local logs = {}
local wa = {
  random = function(lo) return lo end,
  math = { cos = math.cos, sin = math.sin, atan = function(y, x) return math.atan(y, x or 1) end },
  log = function(msg) logs[#logs + 1] = msg end,
  sound = { play = function() end },
  assets = { load = function() end },
  on = {
    turn_start = function(f) on.turn_start[#on.turn_start + 1] = f end,
    turn_end = function(f) on.turn_end[#on.turn_end + 1] = f end,
  },
  map = { objects = function(kind)
    local out = {}
    for _, o in ipairs(objects) do
      if o.type == kind then out[#out + 1] = o end
    end
    return out
  end },
  world = {
    frame = function() return frame end,
    water = function() return 1500 end,
    size = function() return { w = 4000, h = 1600 } end,
  },
  land = {},
  worms = { all = function() return worms end },
  actors = {
    all = function() return actors end,
    -- WA's movement is modelled as the speed the brain asks for.
    spawn = function(spec)
      local a = { id = #actors + 1, x = spec.x, y = spec.y, vx = spec.vx, vy = spec.vy,
        facing = 1, on = spec.on }
      function a:fits() return true end
      function a:in_water() return false end
      function a:gfx(t) if t.angle then self.angle = t.angle end end
      function a:frame() end
      function a:sleep() end
      function a:explode() self.burst = true end
      function a:remove() end
      actors[#actors + 1] = a
      return a
    end,
  },
}
local land = land_mock.new()
land_mock.install(wa, land)
local env = setmetatable({ wa = wa }, { __index = _G })
-- The wf.sdk modules the pack takes (its dependency), from their own folder.
local SDK = { ["wf-lib/map_clear"] = HERE .. "../../../sdk/map_clear.lua",
  ["wf-lib/map_shapes"] = HERE .. "../../../sdk/map_shapes.lua" }
env.require = function(name) return assert(loadfile(SDK[name] or (PACK_ROOT .. name .. ".lua"), "t", env))() end
local bee = env.require("lib/bee")

local function check(what, ok, detail)
  if not ok then error("FAIL: " .. what .. (detail and ("   [" .. tostring(detail) .. "]") or ""), 2) end
  print("  ok   " .. what)
end

-- A worm the engine's verbs act on: a taken worm stays where it's carried,
-- a released one is WA's again. It fits wherever the land leaves room for
-- its 9 x 16 body.
local function worm(id, team, x, y, turn)
  local w = { id = id, kind = "worm", team = team, hp = 100, x = x, y = y, vx = 0, vy = 0,
    state = "standing", taken = false, turn = turn or false, facing = 1, takes = {} }
  function w:fits(fx, fy) return not land.collides({ x = fx, y = fy, radius = 8 }) end
  function w:take(opts)
    self.taken = true
    self.takes[#self.takes + 1] = opts
    return true
  end
  function w:carry(cx, cy)
    if not self.taken then return false end
    self.x, self.y = cx, cy
    return true
  end
  function w:release(vx, vy)
    self.taken, self.vx, self.vy, self.state = false, vx, vy, "falling"
    return true
  end
  return w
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

local function turn_start(w)
  for _, f in ipairs(on.turn_start) do f({ worm = w }) end
end

local function turn_end()
  for _, f in ipairs(on.turn_end) do f() end
end

-- A fresh match: the module, its handlers and actors anew, the map's bees placed at the first turn.
local function match(objs, ws, rects)
  actors, worms, objects, logs = {}, ws, objs, {}
  on.turn_start, on.turn_end = {}, {}
  frame = frame + 1000
  land = land_mock.new(rects)
  land_mock.install(wa, land)
  bee = env.require("lib/bee")
  bee.install_map()
  turn_start(ws[1])
end

local function bee_object(mode, x, y, params)
  params = params or {}
  params.mode = mode
  params.health = params.health or 25
  params.speed_pct = params.speed_pct or 100
  params.attack = params.attack or "carry"
  params.route_end = params.route_end or "loop"
  params.drop = params.drop or { x = x + 200, y = y }
  return { index = 1, type = "spawn.bee", name = "Bee1", x = x, y = y, params = params }
end

local function logged(text)
  for _, l in ipairs(logs) do
    if l:find(text, 1, true) then return true end
  end
  return false
end

print("map bees: object clearers")
do
  local function clearer(bees)
    return { index = 2, type = "core.object_clearer", name = "", x = 500, y = 500, params = { shape = "rectangle",
      size = { x1 = 400, y1 = 400, x2 = 600, y2 = 600 }, bees = bees } }
  end
  local w = worm(1, 1, 2000, 1000, true)
  match({ bee_object("roam", 500, 500), clearer(true) }, { w })
  check("a bee in a clearer isn't placed", #actors == 0 and logged("Bee1 is in an object clearer"))
  match({ bee_object("roam", 500, 500), clearer(false) }, { w })
  check("one that leaves bees keeps it", #actors == 1)
  match({ bee_object("roam", 700, 500), clearer(true) }, { w })
  check("a bee outside it is placed", #actors == 1)
end

print("map bees: patrol")
do
  -- A wall between its place and its first point, with a 40 px gap level
  -- with them and a 160 px one 320 px above; its second point above its place.
  local rects = {
    { 900, 0, 960, 799 }, { 900, 960, 960, 1179 }, { 900, 1220, 960, 1600 },
  }
  match({ bee_object("patrol", 700, 1200, { route = { { x = 1200, y = 1200 }, { x = 700, y = 1000 } } }) },
    { worm(1, 1, 3900, 1450, true) }, rects)
  local a = actors[1]
  check("placed at its place at the first turn", a and a.x == 700 and a.y == 1200)
  local reached, order = {}, { 3 } -- it starts at its place
  local through, nearest = nil, math.huge
  local px = a.x
  for _ = 1, 3000 do
    step(1)
    if (px - 930) * (a.x - 930) <= 0 and not through then through = a.y end
    px = a.x
    nearest = math.min(nearest, land.distance(a.x, a.y))
    for i, p in ipairs({ { 1200, 1200 }, { 700, 1000 }, { 700, 1200 } }) do
      local d = math.sqrt((a.x - p[1]) ^ 2 + (a.y - p[2]) ^ 2)
      if d < 20 and order[#order] ~= i then
        order[#order + 1] = i
        reached[i] = true
      end
    end
  end
  check("reaches its first point", reached[1], table.concat(order, " "))
  check("through the wide gap, not the narrow one", through and through > 800 and through < 960, through)
  check("its body never in the land", nearest > 8, nearest)
  check("then its second point and back to its place, in order",
    order[2] == 1 and order[3] == 2 and order[4] == 3, table.concat(order, " "))
  check("and round again", order[5] == 1, table.concat(order, " "))
end

print("map bees: patrol back and forth")
do
  match({ bee_object("patrol", 700, 1200, { route_end = "back and forth",
    route = { { x = 1000, y = 1200 }, { x = 1300, y = 1200 } } }) }, { worm(1, 1, 3900, 1450, true) })
  local a, order = actors[1], { 3 }
  for _ = 1, 2000 do
    step(1)
    for i, x in ipairs({ 1000, 1300, 700 }) do
      if math.abs(a.x - x) < 15 and math.abs(a.y - 1200) < 15 and order[#order] ~= i then order[#order + 1] = i end
    end
  end
  check("flies its points back the other way at the last", table.concat(order, " "):find("^3 1 2 1 3 1 2") ~= nil,
    table.concat(order, " "))
end

print("map bees: a patrol with no points")
do
  match({ bee_object("patrol", 700, 1200, { route = {} }) }, { worm(1, 1, 3900, 1450, true) })
  step(300)
  local a = actors[1]
  check("logged", logged("patrols with no points"))
  check("stays at its place", math.abs(a.x - 700) < 10 and math.abs(a.y - 1200) < 10, a.x .. "," .. a.y)
end

print("map bees: carry")
do
  -- A floor at 1300, the bee 30 px above it, its drop point 400 px right.
  local floor = { { 0, 1300, 4000, 1600 } }
  local rider = worm(1, 1, 1000, 1292, true)
  local other = worm(2, 2, 1100, 1292)
  match({ bee_object("carry", 1000, 1262, { drop = { x = 1400, y = 1290 } }) }, { rider, other }, floor)
  local a = actors[1]
  step(60)
  check("a worm beside it as its turn starts isn't taken", not rider.taken)
  check("waiting, it keeps level", (a.angle or 0) == 0)
  -- The other team's worm walks under it on another's turn.
  other.x = 1000
  rider.x = 1200
  step(30)
  check("nor a worm whose turn it isn't", not other.taken)
  other.x = 1100
  rider.x = 1005
  step(2)
  check("the worm whose turn it is is taken once it comes back", rider.taken)
  check("with the turn clock running", rider.takes[1] and rider.takes[1].turn == "run")
  local below, released, tilted = true, nil, false
  for i = 1, 1000 do
    step(1)
    if rider.taken and (rider.y < a.y or math.abs(rider.x - a.x) > 12) then below = false end
    tilted = tilted or (a.angle or 0) ~= 0
    if not rider.taken then released = i break end
  end
  check("it tilts the way it flies once it has the worm", tilted)
  check("carried under the bee", below)
  check("let go at its drop point", released and math.abs(rider.x - 1400) <= 12 and math.abs(rider.y - 1290) <= 12,
    released and (rider.x .. "," .. rider.y))
  check("falling as WA's again", rider.state == "falling")
  -- Level again within the turn it takes to ease back (4 degrees a frame), and level all the way home.
  step(20)
  local level, faced = true, {}
  for _ = 1, 380 do
    step(1)
    level = level and (a.angle or 0) == 0
    faced[a.facing] = true
  end
  check("flying back it keeps level", level)
  check("looking the way it flies, home to the left", faced[-1] and not faced[1])
  check("the bee flies back to its place", math.abs(a.x - 1000) < 16 and math.abs(a.y - 1262) < 24, a.x .. "," .. a.y)
  check("leaving the worm where it was let go", math.abs(rider.x - 1400) <= 12)
  check("unhurt", not a.burst)

  -- The worm walks back under it: taken again.
  rider.x, rider.y, rider.state = 1000, 1292, "walking"
  step(2)
  check("taken again when it comes back", rider.taken)

  -- A hit WA takes it with: the bee flies back without it.
  rider.taken, rider.state = false, "blasted"
  step(400)
  check("a worm WA takes back is left, the bee back at its place",
    math.abs(a.x - 1000) < 16 and math.abs(a.y - 1262) < 24, a.x .. "," .. a.y)

  -- Turns: a new turn's worm beside it must step away first; between turns, nobody.
  turn_end()
  rider.state = "standing"
  rider.x, rider.y = 1000, 1292
  step(10)
  check("nobody is taken between turns", not rider.taken)
  turn_start(rider)
  step(10)
  check("nor at once at the next turn's start", not rider.taken)
end

print("map bees: a carry hums")
do
  -- A carry's flight with the worm, counting buzzes and following its hum.
  local function ride(with_loop)
    local buzzes, hum = 0, nil
    wa.sound.play = function(_, snd)
      if type(snd) == "string" and snd:find("bzz", 1, true) then buzzes = buzzes + 1 end
    end
    wa.sound.loop = with_loop and function(target, path, opts)
      hum = { target = target, path = path, volume = opts.volume, pitch = opts.pitch, top = 0,
        pitches = {}, stopped = false }
      function hum:set(t)
        self.volume, self.pitch = t.volume or self.volume, t.pitch or self.pitch
      end
      function hum:stop() self.stopped = true end
      return hum
    end or nil
    local floor = { { 0, 1300, 4000, 1600 } }
    local rider = worm(1, 1, 1200, 1292, true)
    match({ bee_object("carry", 1000, 1262, { drop = { x = 1400, y = 1290 } }) }, { rider }, floor)
    local a = actors[1]
    step(60)
    local waiting = hum and hum.volume
    rider.x = 1005
    for _ = 1, 400 do
      step(1)
      if hum then
        hum.top = math.max(hum.top, hum.volume)
        hum.pitches[#hum.pitches + 1] = hum.pitch
      end
    end
    return a, buzzes, hum, waiting, rider
  end

  local a, buzzes, hum, waiting = ride(true)
  check("hums at the bee, bzz5", hum and hum.target == a and hum.path:find("bzz5.wav", 1, true) ~= nil)
  check("no buzzes while it hums", buzzes == 0, buzzes)
  check("near silent while it waits", waiting < 0.05, waiting)
  check("loud as it flies with the worm", hum.top > 0.9, hum.top)
  local lo, hi = math.huge, 0
  for _, p in ipairs(hum.pitches) do lo, hi = math.min(lo, p), math.max(hi, p) end
  check("its pitch moves, a little", hi > lo and lo >= 0.95 and hi <= 1.06, lo .. ".." .. hi)
  a.on.hit(a, { kind = "blast", damage = 1000, vx = 0, vy = 0 })
  step(1)
  check("the hum stops as it bursts", hum.stopped)

  local _, old_buzzes, none = ride(false)
  check("a DLL without wa.sound.loop keeps the buzzes", none == nil and old_buzzes > 0, old_buzzes)
  wa.sound.play, wa.sound.loop = function() end, nil
end

print("map bees: a carry that goes for no worm")
do
  local floor = { { 0, 1300, 4000, 1600 } }
  local foe = worm(2, 2, 1150, 1292)
  foe.vx = 1 -- moving: a roaming bee would go for it
  match({ bee_object("carry", 1000, 1262, { drop = { x = 1400, y = 1290 } }) }, { worm(1, 1, 3900, 1292, true), foe }, floor)
  local a = actors[1]
  step(200)
  check("doesn't chase a worm moving near it", math.abs(a.x - 1000) < 16, a.x)
  a.on.touched(a, { other = foe })
  check("nor sting one it touches", not a.burst and not foe.taken)
  a.on.hit(a, { kind = "px.stone.hit", damage = 1, vx = 0, vy = 0 })
  step(200)
  check("nor get angry with a stone", math.abs(a.x - 1000) < 16 and not a.burst, a.x)
end

print("map bees: carry with nowhere to go")
do
  match({ bee_object("carry", 1000, 1262, { drop = { x = 1000, y = 1262 } }) }, { worm(1, 1, 3900, 1292, true) })
  check("a drop point on its own place is logged", logged("drop point is its own place"))
end

print("map bees: a carry looks for its way once a turn")
do
  -- A wall from the floor to the sky between its place and its drop point.
  local rects = { { 0, 1300, 4000, 1600 }, { 1200, -1000, 1260, 1299 } }
  local rider = worm(1, 1, 600, 1292, true)
  match({ bee_object("carry", 1000, 1262, { drop = { x = 1400, y = 1290 } }) }, { rider }, rects)
  step(100)
  check("no way through the wall is logged", logged("finds no way to its drop point"))
  table.remove(rects) -- blown away mid-turn
  step(1000)
  rider.x = 1005
  step(2)
  check("the way it opens isn't seen until the next turn", not rider.taken)
  turn_end()
  rider.x = 600
  turn_start(rider)
  step(100)
  rider.x = 1005
  step(2)
  check("the next turn's search finds it", rider.taken)
end

print("all map bee checks passed")
