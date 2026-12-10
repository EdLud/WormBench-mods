-- Kill the King rules against a mock match: Auto KTK's king of land, then px.ports' ktk.control
-- with the Kings a map places (lib/king.lua).
-- From the mods root: lua tests/px/test_kill_the_king.lua
local here = arg[0]:match("^(.*[/\\])") or ""
local MODS = here .. "../../"

local failed = 0
local function check(name, ok, detail)
  if ok then return end
  failed = failed + 1
  print("  FAIL " .. name .. (detail ~= nil and ("   [" .. tostring(detail) .. "]") or ""))
end

-- Land: solid below GROUND, with pixels cut away or filled in over it.
local GROUND = 500
local W, H = 2000, 1000
local land, stamps, worms, surrendered, sounds, on, frame, clock, lines

local function solid(x, y)
  if x < 0 or x >= W or y < 0 or y >= H then return false end
  local v = land[x * H + y]
  if v == nil then return y >= GROUND end
  return v
end

local function fill(x0, y0, w, h, v)
  for x = x0, x0 + w - 1 do
    for y = y0, y0 + h - 1 do land[x * H + y] = v end
  end
end

local function cut(cx, cy, r)
  for x = cx - r, cx + r do
    for y = cy - r, cy + r do
      if (x - cx) * (x - cx) + (y - cy) * (y - cy) <= r * r then land[x * H + y] = false end
    end
  end
end

local function reset()
  land, stamps, worms, surrendered, sounds, on, lines = {}, {}, {}, {}, {}, {}, {}
  frame, clock = 0, 45000
end

wa = {
  log = function() end,
  random = function(a) return a end,
  sorted = function(t)
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys)
    return keys
  end,
  assets = { load = function() end },
  sound = { play = function(target, sound) sounds[#sounds + 1] = { target = target, sound = sound } end },
  teams = { surrender = function(team) surrendered[#surrendered + 1] = team; return true end },
  worms = { all = function()
    local alive = {}
    for _, w in ipairs(worms) do if w.hp > 0 then alive[#alive + 1] = w end end
    return alive
  end },
  world = {
    frame = function() return frame end,
    turn_clock = function() return clock end,
    size = function() return { w = W, h = H } end,
    water = function() return nil end,
    electrical_nearby = function() return {} end,
  },
  land = {
    solid = solid,
    trace = function(x0, y0, x1, y1)
      local step = y1 >= y0 and 1 or -1
      for y = y0, y1, step do
        if solid(x0, y) then return { x = x0, y = y } end
      end
      return nil
    end,
    cut = function(spec) cut(spec.x, spec.y, spec.radius) end,
    stamp = function(spec)
      -- Centred on (x, y), as the engine stamps; the small king's art is 25 wide.
      local big = spec.sprite:find("big") ~= nil
      local w, h = big and 40 or 25, big and 80 or 40
      local b = { x = spec.x - w // 2, y = spec.y - h // 2, w = w, h = h }
      stamps[#stamps + 1] = b
      fill(b.x, b.y, b.w, b.h, true)
    end,
  },
  hud = { line = function(text) lines[#lines + 1] = text end },
  on = setmetatable({}, { __index = function(_, name)
    return function(fn) on[name] = fn end
  end }),
}

local function worm(id, team, alliance)
  local w = { id = id, team = team, alliance = alliance, hp = 100, x = 0, y = 0 }
  function w:warp(spec) self.x, self.y = spec.x, spec.y; return true end
  worms[#worms + 1] = w
  return w
end

-- Blue team 1 defends; red teams 2 and 3 attack (team index isn't colour).
local function teams()
  return worm(16, 1, 1), worm(32, 2, 0), worm(48, 3, 0)
end

local function install(path, options)
  local chunk = assert(loadfile(path))
  chunk()({ option = function(key) return options[key] end })
end

local function step(n, running)
  for _ = 1, n or 1 do
    frame = frame + 1
    if running then clock = clock - 20 end
    on.frame()
  end
end

local function turn(w) on.turn_start({ worm = w }) end

local function king_box()
  -- ktk.control's box is the options'; Auto KTK's is the stamp.
  return stamps[1] or { x = 100, y = GROUND, w = 30, h = 40 }
end

local function cases(name, path, options)
  local function fresh(extra)
    reset()
    local blue, red, red2 = teams()
    local opts = {}
    for k, v in pairs(options) do opts[k] = v end
    for k, v in pairs(extra or {}) do opts[k] = v end
    install(path, opts)
    step(6) -- Auto KTK lays out the round on frame 5
    return blue, red, red2
  end

  -- The timer runs only while the clock does, on a red team's turn.
  do
    local blue, red = fresh({ attack_time_seconds = 61 })
    turn(red)
    step(10, false)
    check(name .. ": no tick with the clock stopped", #sounds == 0 and #surrendered == 0)
    step(51, true)
    check(name .. ": 1 minute line on team 2 (red)", #sounds == 1 and sounds[1].sound:find("1_minute"), #sounds)
    turn(blue)
    step(2000, true)
    check(name .. ": blue turn costs no attack time", #sounds == 1 and #surrendered == 0, #sounds)
    turn(red)
    step(1500, true)
    check(name .. ": 30 seconds line", #sounds == 2 and sounds[2].sound:find("30_seconds"), #sounds)
    step(1500, true)
    check(name .. ": both red teams surrender at 0:00",
      #surrendered == 2 and surrendered[1] == 2 and surrendered[2] == 3, table.concat(surrendered, ","))
  end

  -- Land added inside the box doesn't raise the HP shown (PX counts only losses);
  -- losing 70% of the king makes blue surrender.
  local function hp()
    lines = {}
    on.hud()
    for _, line in ipairs(lines) do
      local v = line:match("HP: (%d+)%%")
      if v then return tonumber(v) end
    end
  end
  do
    fresh()
    local b = king_box()
    local cx, cy = b.x + b.w // 2, b.y + b.h // 2
    check(name .. ": full HP at the start", hp() == 100, hp())
    cut(b.x + 3, b.y + 3, 3) -- the art's top-left corner is the king's too
    step(1)
    check(name .. ": the king box covers the art", hp() < 100, hp())
    cut(cx, cy, 6)
    step(1)
    local hurt = hp()
    check(name .. ": a hit takes HP", hurt and hurt < 100, hurt)
    fill(b.x, b.y, b.w, b.h, true) -- a Girder over the king
    step(1)
    check(name .. ": a Girder doesn't heal the HP shown", hp() == hurt, hp())
    check(name .. ": no surrender while most of the king stands", #surrendered == 0)
    cut(cx, cy, 80)
    step(1)
    check(name .. ": blue surrenders when the king falls",
      #surrendered == 1 and surrendered[1] == 1, table.concat(surrendered, ","))
  end
end

cases("Auto KTK", MODS .. "from_modders/px_auto_ktk/components/auto_ktk.lua",
  { allow_carve = true, move_worms = true })

-- ktk.control: the map's Kings.
local PX = MODS .. "px/"
package.path = PX .. "?.lua;" .. package.path
local art = dofile(PX .. "lib/king_art.lua")

local actors, quads, frames, draws, hud, cuts, objects, traces
-- Whether real land lies under a King's feet, as wa.world.trace sees it past the King's stamp.
local ground_under
local function map_reset(placed)
  reset()
  actors, quads, frames, draws, hud, cuts, traces = {}, {}, {}, {}, {}, {}, {}
  ground_under = true
  objects = placed
  for name in pairs(package.loaded) do
    if name:match("^lib/") then package.loaded[name] = nil end
  end
  local next_id = 256
  wa.depth = { OBJECTS = 200 }
  wa.map = { objects = function(kind)
    local out = {}
    for _, o in ipairs(objects) do if o.type == kind then out[#out + 1] = o end end
    return out
  end }
  wa.world.view = function() return nil end
  wa.world.trace = function(spec)
    traces[#traces + 1] = spec
    return ground_under and { hit = true, x = spec.x0, y = spec.y0 } or nil
  end
  wa.land.cut = function(spec) cuts[#cuts + 1] = spec end
  wa.actors = { spawn = function(spec)
    next_id = next_id + 1
    local a = { id = next_id, x = spec.x, y = spec.y, vx = 0, vy = 0, alive = true, spec = spec,
      grounded = true, wet = false }
    function a:warp(w) self.x, self.y, self.vx, self.vy = w.x, w.y, w.vx or self.vx, w.vy or self.vy; return true end
    function a:in_water() return self.wet end
    function a:on_feet() return self.grounded end
    function a:sleep(n) self.slept = n end
    function a:explode(e) self.exploded = e end
    function a:remove() self.alive = false end
    function a:gfx(g) self.look = g end
    a.passing = {}
    function a:collision_ignore(w, on) self.passing[w.id] = on or nil; return true end
    assert(not (spec.body.mask and spec.body.shape), "a sprite-shaped body can't also stamp a mask")
    actors[#actors + 1] = a
    return a
  end }
  wa.draw = { quad = function(q) quads[#quads + 1] = q end }
  dofile(MODS .. "tests/brush_mock.lua")(wa)
  wa.hud.line = function(text) hud[#hud + 1] = text end
  wa.on = setmetatable({}, { __index = function(_, name)
    return function(fn)
      if name == "frame" then frames[#frames + 1] = fn
      elseif name == "draw" then draws[#draws + 1] = fn
      else on[name] = fn end
    end
  end })
end

local function king_object(name, x, y, params)
  local p = { defenders = "Blue", attackers = "Red", health = 200, attack_seconds = 300,
    timer_mode = "Attack only", defender_gain_ms = 5, facing = "middle" }
  for k, v in pairs(params or {}) do p[k] = v end
  return { type = "px.king", name = name, x = x, y = y, params = p }
end

local function map_install(placed, options)
  map_reset(placed)
  local blue, red, red2 = teams()
  local chunk = assert(loadfile(PX .. "components/kill_the_king.lua"))
  chunk()({ option = function(key) return (options or {})[key] end })
  return blue, red, red2
end

-- A game frame: each live actor's brain, then the add-ons' frame hooks.
local function map_step(n, running)
  for _ = 1, n or 1 do
    frame = frame + 1
    if running then clock = clock - 20 end
    for _, a in ipairs(actors) do
      if a.alive and a.spec.on and a.spec.on.frame then a.spec.on.frame(a, {}) end
    end
    for _, fn in ipairs(frames) do fn() end
  end
end

local function bodies()
  local out = {}
  for _, a in ipairs(actors) do if a.spec.body.shape then out[#out + 1] = a end end
  return out
end
-- The live stamp over a body, if it has one.
local function stamp_of(body)
  for _, a in ipairs(actors) do
    if a.alive and a.spec.body.mask and a.spec.x == body.x and a.spec.y == body.y then return a end
  end
end
local function hit(a, damage, vx, vy) a.spec.on.hit(a, { damage = damage, vx = vx or 0, vy = vy or 0 }) end
local function hud_lines()
  hud = {}
  on.hud()
  return table.concat(hud, "\n")
end
local function draw()
  quads = {}
  for _, fn in ipairs(draws) do fn() end
end
local function quads_of(sheet)
  local out = {}
  for _, q in ipairs(quads) do if q.sprite:find(sheet, 1, true) then out[#out + 1] = q end end
  return out
end

-- Placed at the first turn: a body that falls, and the land worms stand on once it rests.
do
  local blue, red = map_install({ king_object("King1", 300, 480), king_object("King2", 1700, 480, { facing = "left" }) })
  check("King: nothing before the first turn", #actors == 0)
  turn(red)
  local b = bodies()
  check("King: one body a King", #b == 2, #b)
  local s = b[1].spec
  check("King: a falling, ungrabbable body facing the middle, colliding with land only",
    s.gravity == 1 and s.grab == false and s.origin == "bottom" and s.body.shape:find("outline_right")
      and s.body.hits.land and not s.body.hits.objects, s.body.shape)
  check("King: the second faces left as its object says", b[2].spec.body.shape:find("outline_left"))
  check("King: no stamp while it may still move", stamp_of(b[1]) == nil)
  turn(red)
  check("King: placed once", #bodies() == 2)
  -- In the air: no stamp, no land check, no sleep.
  b[1].grounded = false
  map_step(5)
  check("King: none in the air", stamp_of(b[1]) == nil and not b[1].slept)
  -- Landed and still for 3 frames: the stamp comes, and a worm inside passes through it.
  b[1].x, b[1].y, b[1].grounded = 320, 490, true
  blue.x, blue.y = 325, 470
  red.x, red.y = 600, 480
  map_step(2)
  check("King: not stamped before it's still", stamp_of(b[1]) == nil)
  map_step(1)
  local st = stamp_of(b[1])
  check("King: a stamp worms stand on and ropes hold to, where it rests",
    st and st.spec.body.mask.worms and st.spec.body.mask.rope and not st.spec.body.mask.weapons
      and st.spec.body.hit_by.melee and st.spec.gravity == 0 and st.spec.x == 320 and st.spec.y == 490,
    st and st.spec.sprite)
  check("King: the stamp is drawn as nothing", st and st.look and st.look.tint == 0)
  check("King: the worm inside passes through, the one away doesn't", st and st.passing[blue.id] and not st.passing[red.id])
  -- Resting: looks for real land under it, past its own stamp, and sleeps between looks.
  traces = {}
  map_step(1)
  local t = traces[1]
  check("King: the land check ignores its own stamp, along its feet",
    t and t.ignore[1] == st and t.y0 == 491 and t.x0 == 320 + art.feet_span.right[1] and t.x1 == 320 + art.feet_span.right[2],
    t and (t.x0 .. ".." .. t.x1 .. " y " .. t.y0))
  check("King: sleeps between looks", b[1].slept == 5, b[1].slept)
  blue.x = 500
  map_step(1)
  check("King: the worm's passage ends once it's clear", not st.passing[blue.id])
  -- The land under it goes (no hit): the stamp goes, and WA lets it fall.
  ground_under = false
  map_step(1)
  check("King: no land under it, the stamp goes", not st.alive and stamp_of(b[1]) == nil)
  -- Drawn with its feet on the body's place: the cell's middle less the feet.
  draw()
  local k = quads_of("king_blue.png")
  check("King: drawn in the defenders' colour", #k == 2, #k)
  local q = k[1]
  local cx = (q.points[1][1] + q.points[3][1]) / 2
  local cy = (q.points[1][2] + q.points[3][2]) / 2
  check("King: its feet on its place, facing right mirrored",
    math.abs(cx - (320 - art.feet_x.right + art.w / 2)) < 1e-6 and math.abs(cy - (490 - art.feet_y + art.h / 2)) < 1e-6
      and q.points[1][1] > q.points[2][1], cx .. "," .. cy)
  check("King: a gold glow added behind", #quads_of("glow.png") == 2 and quads_of("glow.png")[1].blend == "add"
    and quads_of("glow.png")[1].depth > q.depth)
  check("King: no cracks at full health", #quads_of("cracks.png") == 0)
  check("King: health over it", #quads_of("digits.png") > 0)
end

-- Damage: cracks by stage, a push, the King's fall and the defenders' surrender.
do
  local _, red = map_install({ king_object("King1", 300, 480, { health = 100 }) })
  turn(red)
  local body = bodies()[1]
  body.x = 300.37 -- WA's positions are fractions: the log of its fall once broke on one
  map_step(3)
  local st = stamp_of(body)
  check("King: resting, stamped", st ~= nil)
  hit(body, 30, 2, -3)
  check("King: a hit takes its damage", hud_lines():find("Blue King: 70/100", 1, true), hud_lines())
  check("King: a hit lifts the stamp before WA moves it", st and not st.alive)
  check("King: a hit pushes it, less than a light body", math.abs(body.vx - 1.2) < 1e-9 and math.abs(body.vy + 1.8) < 1e-9,
    body.vx .. "," .. body.vy)
  draw()
  local c = quads_of("cracks.png")
  check("King: stage 1 cracks under 75%", #c == 1 and c[1].frame < art.frames, c[1] and c[1].frame)
  hit(body, 30)
  draw()
  c = quads_of("cracks.png")
  check("King: stage 2 cracks under 50%", c[1].frame >= art.frames and c[1].frame < 2 * art.frames,
    c[1].frame)
  check("King: no surrender while it stands", #surrendered == 0)
  hit(body, 50)
  check("King: destroyed, it bursts and goes", body.exploded and not body.alive and stamp_of(body) == nil)
  check("King: blue surrenders when its King falls", #surrendered == 1 and surrendered[1] == 1,
    table.concat(surrendered, ","))
  check("King: the loss on the HUD", hud_lines():find("Blue loses", 1, true), hud_lines())
  hit(body, 50)
  check("King: falls once", #surrendered == 1)
end

-- Electric weapons: an arc hurts a King, Lightning heals it, each once a frame.
do
  local _, red = map_install({ king_object("King1", 300, 480, { health = 100 }) })
  turn(red)
  local body = bodies()[1]
  map_step(3)
  check("King: resting before the zap", stamp_of(body) ~= nil)
  local electrical = require("lib/electrical")
  local targets = electrical.special_targets()
  check("King: an electrical target at its middle, top and sides", #targets == 4 and targets[1].kind == "king"
    and targets[1].radius > targets[2].radius, #targets)
  local left, right = targets[3].x, targets[4].x
  check("King: its side points span its box", left < body.x and right > body.x and targets[2].y < targets[1].y)
  check("King: found again by its key", electrical.special("king:" .. body.id) ~= nil)
  local st = stamp_of(body)
  targets[1].provider.zap(targets[1], 1)
  targets[2].provider.zap(targets[2], 1)
  check("King: an arc hurts it once a frame", hud_lines():find("Blue King: 88/100", 1, true), hud_lines())
  check("King: and knocks it, lifting the stamp", st and not st.alive and body.vy < 0 and body.vx > 0, body.vx)
  hit(body, 50)
  frame = frame + 1
  for _, t in ipairs(electrical.special_targets()) do t.provider.strike(t, 0) end
  check("King: Lightning heals it 25, once a bolt", hud_lines():find("Blue King: 63/100", 1, true), hud_lines())
  for _ = 1, 2 do
    frame = frame + 1
    targets = electrical.special_targets()
    targets[1].provider.strike(targets[1], 0)
  end
  check("King: past its starting health, as a worm", hud_lines():find("Blue King: 113/100", 1, true), hud_lines())
  draw()
  check("King: no cracks above its starting health", #quads_of("cracks.png") == 0)
  hit(body, 500)
  check("King: a fallen King is no target", #electrical.special_targets() == 0)
end

-- Falling: a hard landing hurts, sliding stops, water drowns it.
do
  local _, red = map_install({ king_object("King1", 300, 480) })
  turn(red)
  local body = bodies()[1]
  body.grounded, body.vy = false, 10
  map_step(1)
  body.grounded, body.vy = true, 0
  map_step(1)
  check("King: a hard landing hurts", hud_lines():find("Blue King: 168/200", 1, true), hud_lines())
  body.vy, body.vx = 0, 0.5
  map_step(1)
  check("King: friction slows a slide", math.abs(body.vx - 0.3) < 1e-9, body.vx)
  map_step(2)
  check("King: and stops it", body.vx == 0, body.vx)
  map_step(4)
  check("King: still, it stamps and sleeps", stamp_of(body) ~= nil and body.slept and body.slept > 0)
  body.wet = true
  map_step(1)
  check("King: drowned, blue surrenders", #surrendered == 1 and surrendered[1] == 1 and not body.alive)
end

-- A King the engine freed (off the map) has fallen too.
do
  local _, red = map_install({ king_object("King1", 300, 480) })
  turn(red)
  bodies()[1].alive = false
  map_step(1)
  check("King: gone from the map, blue surrenders", #surrendered == 1 and surrendered[1] == 1)
end

-- The attackers' clock: only while their turn clock runs; both red teams surrender at 0.
do
  local blue, red = map_install({ king_object("King1", 300, 480, { attack_seconds = 61 }) })
  turn(red)
  map_step(10, false)
  check("King: no tick with the clock stopped", #sounds == 0 and hud_lines():find("Red's attack time: 01:01", 1, true),
    hud_lines())
  map_step(51, true)
  check("King: 1 minute line", #sounds == 1 and sounds[1].sound:find("1_minute"), #sounds)
  local ktk_clock = require("lib/ktk_clock")
  check("King: the KTK rules read the attack time left", ktk_clock.left() == 59980, ktk_clock.left())
  turn(blue)
  map_step(2000, true)
  check("King: a blue turn costs no attack time", #sounds == 1 and #surrendered == 0)
  turn(red)
  map_step(1500, true)
  check("King: 30 seconds line", #sounds == 2 and sounds[2].sound:find("30_seconds"), #sounds)
  map_step(1500, true)
  check("King: both red teams surrender at 0:00",
    #surrendered == 2 and surrendered[1] == 2 and surrendered[2] == 3, table.concat(surrendered, ","))
  check("King: the clock leaves the HUD", not hud_lines():find("Red's attack time", 1, true), hud_lines())
  check("King: no attack time left to read once red is out", ktk_clock.left() == nil, ktk_clock.left())
end

-- Defenders add time: each frame of a blue turn gives red time back.
do
  local blue = map_install({ king_object("King1", 300, 480,
    { attack_seconds = 60, timer_mode = "Defenders add time", defender_gain_ms = 1000 }) })
  turn(blue)
  map_step(61, true)
  check("King: blue's turn adds to red's time", hud_lines():find("Red's attack time: 02:00", 1, true), hud_lines())
end

-- Two Kings: each side defends one and attacks the other, each with its own clock.
do
  local blue, red = map_install({
    king_object("King1", 300, 480, { defenders = "Red", attackers = "Blue", attack_seconds = 120 }),
    king_object("King2", 1700, 480, { defenders = "Blue", attackers = "Red", attack_seconds = 240 }),
  })
  turn(red)
  local lines = hud_lines()
  check("King: a clock per attacking colour", lines:find("Blue's attack time: 02:00", 1, true)
    and lines:find("Red's attack time: 04:00", 1, true), lines)
  check("King: each King in its colour", lines:find("Red King: 200/200", 1, true)
    and lines:find("Blue King: 200/200", 1, true), lines)
  draw()
  check("King: drawn in each colour", #quads_of("king_red.png") == 1 and #quads_of("king_blue.png") == 1)
  map_step(51, true)
  check("King: only red's clock runs on red's turn", hud_lines():find("Red's attack time: 03:59", 1, true)
    and hud_lines():find("Blue's attack time: 02:00", 1, true), hud_lines())
  check("King: the KTK rules read the least attack time", require("lib/ktk_clock").left() == 120000)
  hit(bodies()[1], 500)
  check("King: red's King falls, red surrenders, blue doesn't",
    #surrendered == 2 and surrendered[1] == 2 and surrendered[2] == 3, table.concat(surrendered, ","))
end

-- Placed in land: before the King comes, the land in the outline's widest box goes, its bottom
-- row the feet's, its top the outline's, mirrored facing each way.
do
  local _, red = map_install({ king_object("King1", 300, 480, { facing = "right" }),
    king_object("King2", 1700, 480, { facing = "left" }) })
  wa.land.cut = function(spec)
    spec.actors = #actors
    cuts[#cuts + 1] = spec
  end
  turn(red)
  local png = assert(io.open(PX .. "sprites/king/clear.png", "rb"))
  local cw, ch = string.unpack(">I4>I4", png:read("a"), 17)
  png:close()
  -- The cut's box from the King's feet: left, top, right, bottom (a cut centres the frame).
  local function box(c, x, y)
    local left, top = c.x - cw // 2 - x, c.y - ch // 2 - y
    return left, top, left + cw - 1, top + ch - 1
  end
  check("King: one land cut a King, each before its body",
    #cuts == 2 and cuts[1].actors == 0 and cuts[2].actors == 1, #cuts)
  local rl, rt, rr, rb = box(cuts[1], 300, 480)
  local ll, lt, lr, lb = box(cuts[2], 1700, 480)
  check("King: the cut is the clear sprite's",
    cuts[1].shape == "sprite" and cuts[1].sprite:find("king/clear.png", 1, true), cuts[1].sprite)
  check("King: the box runs from the outline's top row to the feet's",
    rt == art.top - art.feet_y and rb == 0 and lt == rt and lb == 0, string.format("%d..%d", rt, rb))
  check("King: the box holds the feet and fits the cell",
    rl <= art.feet_span.right[1] and rr >= art.feet_span.right[2] and cw <= art.w,
    string.format("%d..%d", rl, rr))
  -- Mirrored in the art's cell, as the drawing is (the feet's middle rounds down either way).
  local fl, fr = art.feet_x.left, art.feet_x.right
  check("King: facing left, the box is the right one mirrored",
    ll + fl == art.w - 1 - (rr + fr) and lr + fl == art.w - 1 - (rl + fr),
    string.format("%d..%d vs %d..%d", ll, lr, rl, rr))
end

-- No King on the map: the add-on does nothing.
do
  map_install({})
  check("King: no King, no hooks", #frames == 0 and on.turn_start == nil and on.hud == nil)
end

if failed > 0 then
  print(failed .. " Kill the King check(s) failed")
  os.exit(1)
end
print("Kill the King: ok")
