-- Cursor (components/cursor.lua, lib/cursor.lua, lib/drag.lua) against a mocked WA: the HUD
-- list, + and -, the digit picks, the held magnet, mines, the click modes, the toss and the grab.
--
--   lua mods/tests/px/test_cursor.lua        (from the engine repo root)
local root = HIGHLANDER_ROOT or ((arg[0]:match("^(.*[/\\])") or "") .. "../../px/")
package.path = root .. "?.lua;" .. package.path

local failed = 0
local function check(name, ok, detail)
  if ok then print("  ok   " .. name) return end
  failed = failed + 1
  print("  FAIL " .. name .. (detail ~= nil and ("   [" .. tostring(detail) .. "]") or ""))
end

local MODULES = { "components/cursor", "lib/cursor", "lib/drag", "lib/shared" }

local M, hooks
local function solid(x, y) return M.wall and x >= M.wall end

local function new_worm(id, x, y)
  local w = { id = id, x = x, y = y, vx = 0, vy = 0, hp = 100, alliance = 4, turn = false, kind = "worm",
    weapon = "stock.bazooka", taken = false }
  function w:take(spec) self.taken = true; M.takes[#M.takes + 1] = spec; return true end
  function w:carry(cx, cy) assert(self.taken, "carry needs take"); self.x, self.y = cx, cy; return true end
  function w:release(vx, vy) self.taken = false; self.vx, self.vy = vx, vy; return true end
  function w:fits(fx, fy, mode) -- WA's 9x16 worm shape, hotspot (4, 9)
    assert(mode == "terrain")
    for dy = -9, 6 do for dx = -4, 4 do if solid(fx + dx, fy + dy) then return false end end end
    return true
  end
  function w:freeze() self.frozen = true end
  function w:hit(n) self.hp = self.hp - n end
  return w
end

local function setup(colours)
  for _, name in ipairs(MODULES) do package.loaded[name] = nil end
  M = { frame = 0, pointer = { x = 50, y = 50, down = false }, keys = {}, texts = {}, fields = {},
    fires = {}, mines = {}, drums = {}, arcs = {}, clouds = {}, balls = {}, takes = {}, sounds = {},
    loads = {}, built = {}, spawned = {}, rings = 0, map_mines = {}, colours = colours, next_id = 100 }
  hooks = { start = {}, stop = {}, frame = {}, draw = {}, hud = {} }
  wa = {
    log = function() end,
    msg = { FRAME_FINISH = 2 },
    depth = { OBJECTS = 100 },
    world = {
      keys = function() return M.keys end,
      frame = function() return M.frame end,
      pointer = function() return M.pointer end,
      size = function() return { w = 1000, h = 600 } end,
      sky = function() return -500 end,
      water = function() return 560 end,
      collides = function(spec)
        for dy = -spec.radius, spec.radius do
          for dx = -spec.radius, spec.radius do
            if dx * dx + dy * dy <= spec.radius ^ 2 and solid(spec.x + dx, spec.y + dy) then return true end
          end
        end
        return false
      end,
    },
    hud = {
      window = function(spec)
        M.window = spec
        M.texts[#M.texts + 1] = spec.text
        local w = { open = true }
        function w:set(t)
          for k, v in pairs(t) do M.window[k] = v end
          M.texts[#M.texts + 1] = t.text
          return true
        end
        function w:close() self.open = false; M.window = nil; return true end
        return w
      end,
      size = function() return 1280, 768 end,
      text = function(t) M.about[#M.about + 1] = t end,
    },
    weapons = { replace = function(spec) M.weapon = spec end },
    cursor = { spawn = function(spec)
      local store = { id = 7, x = spec.x, y = spec.y, on = spec.on, grab = true, kind = "actor" }
      local a = setmetatable({}, {
        __index = store,
        __newindex = function(_, k, v)
          if k == "light" then
            if type(v) == "table" and v.color and not M.colours then error("light: unknown key color") end
            M.light = v
          else store[k] = v end
        end,
      })
      function store.remove() store.dead = true end
      M.actor = a
      return a
    end },
    magnetism = { field = function(spec)
      function spec:remove() self.removed = true end
      M.fields[#M.fields + 1] = spec
      return spec
    end },
    fire = { spawn = function(spec) M.fires[#M.fires + 1] = spec end },
    mines = { spawn = function(spec) M.mines[#M.mines + 1] = spec end, all = function() return M.map_mines end },
    oil = { all = function() return {} end },
    crates = { all = function() return {} end },
    actors = { all = function() return { M.actor } end },
    graves = { all = function() return {} end },
    worms = { all = function() return M.worms end },
    sound = { play = function(_, id) M.sounds[#M.sounds + 1] = id end },
    assets = { load = function(spec) M.loads[#M.loads + 1] = spec end },
    draw = { quad = function() end },
    on = {
      turn_start = function(f) hooks.start[#hooks.start + 1] = f end,
      turn_end = function(f) hooks.stop[#hooks.stop + 1] = f end,
      worm_message = function(f) hooks.frame[#hooks.frame + 1] = f end,
      draw = function(f) hooks.draw[#hooks.draw + 1] = f end,
      hud = function(f) hooks.hud[#hooks.hud + 1] = f end,
    },
  }
  package.loaded["components/loader"] = {
    also = function(path) M.also = (M.also or 0) + 1; assert(path) end,
    place = function() return {} end, load = function() end,
  }
  package.loaded["weapons/index"] = setmetatable({}, { __index = function(_, id) return "weapons/" .. id end })
  package.loaded["lib/hazard_kinds"] = {
    BY_ID = setmetatable({}, { __index = function(_, id) return { id = id } end }),
    load_assets = function() end,
    build = function(kind, option, owner, name)
      M.built[#M.built + 1] = { id = kind.id, name = name, tracking = option("tracking_pct"), owner = owner }
      return { spawn_neutral = function(x, y, facing) M.spawned[#M.spawned + 1] = { kind.id, x, y, facing } end }
    end,
  }
  package.loaded["lib/magnet"] = {
    sprites = { "ring_in.png", "ring_out.png", "magnetsparks.png" },
    draw_rings = function() M.rings = M.rings + 1 end,
  }
  package.loaded["lib/oil_drums"] = {
    install = function() end, load_assets = function() end,
    spawn = function(kind, x, y) M.drums[#M.drums + 1] = { kind, x, y } end,
  }
  package.loaded["lib/electrical"] = { context = function()
    return { grenade_arc = function(ev) M.arcs[#M.arcs + 1] = ev end }
  end }
  package.loaded["lib/poison_cloud"] = { release = function(spec) M.clouds[#M.clouds + 1] = spec end }
  local shared = require("lib/shared")
  shared.bowling_balls = {}
  shared.bowling_ball_clear_y = function(_, y) return y - 3 end
  shared.spawn_bowling_ball = function(owner, x, y, vx, vy, spare)
    M.next_id = M.next_id + 1
    local ball = { id = M.next_id, kind = "actor", x = x, y = y + 4, vx = vx, vy = vy, alive = true,
      owner = owner, spare = spare, grab = "projectile" }
    M.balls[#M.balls + 1] = ball
    shared.bowling_balls[ball.id] = {}
    return ball, {}
  end
  M.worm = new_worm(17, 400, 300)
  M.worm.turn, M.worm.weapon = true, "cursors.cursor"
  M.worms = { M.worm }
  local weapon = assert(loadfile(root .. "components/cursor.lua"))()
  weapon.install({ id = "cursors.cursor", weapons = {} })
  M.weapon.on_select.on({ worm = M.worm, x = 50, y = 50 })
end

-- A frame: the cursor's actor follows the pointer and runs, then the turn's worm.
local function tick(n)
  for _ = 1, n or 1 do
    M.frame = M.frame + 1
    local a = M.actor
    if a and not a.dead then
      a.x, a.y = M.pointer.x, M.pointer.y
      a.on(a)
    end
    for _, f in ipairs(hooks.frame) do f(M.worm, 2) end
  end
end
local function key(name, value) M.keys[name] = value; tick(); M.keys[name] = nil; tick() end
local function digit(n) M.keys.digit = n; tick(); M.keys.digit = nil; tick() end
local function click(x, y) M.weapon.on_click({ worm = M.worm, x = x, y = y }) end
local function hud() return M.texts[#M.texts] end
-- What the HUD draws over the picker this frame: its lines' texts, and the calls.
local function about()
  M.about = {}
  for _, f in ipairs(hooks.hud) do f() end
  local texts = {}
  for i, t in ipairs(M.about) do texts[i] = t.text end
  return texts, M.about
end
local function lines(text)
  local out = {}
  for line in (text .. "\n"):gmatch("(.-)\n") do out[#out + 1] = line end
  return out
end
local function press() M.pointer.down = true; tick() end
local function lift() M.pointer.down = false; tick() end
local function to_mode(name)
  for _ = 1, 14 do
    if hud():find("> " .. name, 1, true) then return end
    key("plus_key", true)
  end
  error("no mode " .. name)
end

print("Cursor: the HUD list")
setup(true)
tick(4)
local l = lines(hud())
check("the picker: the fourteen modes alone", #l == 14, #l)
check("> marks the mode in use, its name alone", l[1] == "> Light", l[1])
check("the others are indented", l[2] == "   Magnet attract" and l[14] == "   Grab", l[2])
check("a smaller font, bottom right, for the worm's coalition", M.window.font == "standard"
  and M.window.align == "bottom_right" and M.window.y == -57 and M.window.to == "coalition"
  and M.window.alliance == 4 and M.window.border == "purple")
local said, calls = about()
check("over it, without a box: the hint, the pick and the keys", said[1] == "terrain-blocked light"
  and said[2] == "Colour: 1 White (1-5)" and said[3] == "+/- switch mode" and #said == 3, said[2])
-- 14 lines at 15 pixels and 6 of box make the picker 216 high, its top 768 - 57 - 216 up;
-- the keys line's letters end 4 over it.
check("right-aligned with the picker, just over its top", calls[3].y == 768 - 57 - 216 - 4 - 13
  and calls[1].y == calls[3].y - 30 and calls[1].x == 1280 - 11 and calls[1].align == "right", calls[3].y)
check("the white light as before", M.light.circle == 300 and M.light.color == nil and M.light.seen_by == "owner")
check("assets loaded once, the rings and the ball among them", #M.loads == 1 and #M.loads[1].sprites == 8)
check("six neutral turret copies, each named for the Cursor", #M.built == 6 and M.built[1].id == "px.sentry_gun"
  and M.built[2].id == "px.sentry_laser" and M.built[3].id == "px.auto_ballista"
  and M.built[6].name == "cursor_petrol_turret" and M.built[1].tracking == 100, M.built[6] and M.built[6].name)

print("Cursor: light colours")
digit(2)
check("2 is red, drawn without fog as well", M.light.color == 0xFF4030 and M.light.without_fog == true)
check("the pick line follows", about()[2] == "Colour: 2 Red (1-5)", about()[2])
digit(9)
check("a digit past the range changes nothing", M.light.color == 0xFF4030)
digit(1)
check("1 is white again", M.light.color == nil)
setup(false)
tick(4)
digit(3)
check("an older WormBench: the light stays white", M.light and M.light.color == nil)
check("and the HUD says why", about()[1] == "colours need a newer WormBench", about()[1])

print("Cursor: + and -")
setup(true)
tick(4)
key("minus_key", true)
check("- from the first mode goes to the last", lines(hud())[14] == "> Grab"
  and about()[1] == "hold to drag a worm or an object, let go to throw it")
check("no pick line: two lines over the same picker", #about() == 2 and #lines(hud()) == 14
  and select(2, about())[2].y == 768 - 57 - 216 - 4 - 13)
M.keys.plus_key = true; tick(5)
check("a held + switches once", lines(hud())[1]:sub(1, 2) == "> ")
M.keys.plus_key = nil; tick()
key("plus_key", true)
check("then the next press goes on", lines(hud())[2]:sub(1, 2) == "> ", lines(hud())[2])
check("the light goes with its mode", M.light == false)

print("Cursor: the magnets")
local field = M.fields[#M.fields]
check("a field, off until the pointer is down", field and field.enabled == false and field.polarity == "attract")
check("strength 3 is the old one", field.strength == 14000 and field.max_force == 12)
press(); tick(3)
check("pressed: on", field.enabled == true)
key("minus_key", true); key("plus_key", true)
field = M.fields[#M.fields]
tick(10)
check("a press held over from switching is no press", field.enabled == false)
lift(); press()
check("pressed again: on", field.enabled == true)
for _, f in ipairs(hooks.draw) do f() end
check("its rings drawn while on", M.rings == 1)
digit(5)
check("5 is four times as strong", field.strength == 56000 and field.max_force == 48)
lift()
for _, f in ipairs(hooks.draw) do f() end
check("released: off, no rings", field.enabled == false and M.rings == 1)
key("plus_key", true)
check("repel: a new field, the old one removed", field.removed and M.fields[#M.fields].polarity == "repel")
check("each magnet keeps its own strength", M.fields[#M.fields].strength == 14000)

print("Cursor: mines")
to_mode("Mine")
check("the fuse line", about()[2] == "Fuse: 3 s (0-5)", about()[2])
digit(0)
lift(); press(); tick(50)
check("a mine at the press, then one every half second", #M.mines == 3, #M.mines)
check("the fuse picked, in ms", M.mines[1].fuse == 0 and M.mines[1].owner == M.worm)
lift(); tick(30)
check("none once released", #M.mines == 3)

print("Cursor: clicks")
to_mode("Oil drum")
digit(8)
click(120, 80)
check("8 is the Nuke Barrel", M.drums[1] and M.drums[1][1] == "nuke" and M.drums[1][2] == 120)
digit(1)
click(130, 80)
check("1 is a plain drum", M.drums[2][1] == "stock")
M.wall = 300
click(305, 80)
check("not in land", #M.drums == 2 and M.sounds[#M.sounds] == 120)
to_mode("Sentry")
digit(2)
click(100, 200)
check("2 is the Sentry Laser, facing the middle", M.spawned[1] and M.spawned[1][1] == "px.sentry_laser"
  and M.spawned[1][4] == 1)
to_mode("Zap")
check("no pick line for Zap", #lines(hud()) == 14 and lines(hud())[11] == "> Zap")
click(90, 90)
check("one arc, sparing the cursor's worm", #M.arcs == 1 and M.arcs[1].worm == M.worm and M.arcs[1].x == 90)
to_mode("Poison")
click(80, 70)
check("the Toxic Grenade's cloud", #M.clouds == 1 and M.clouds[1].turns == 4 and M.clouds[1].poison == 2)
to_mode("Bowling ball")
click(60, 70)
check("1 drops a ball, clear of the land", #M.balls == 1 and M.balls[1].y == 70 - 3 + 4 and M.balls[1].spare == 50)

print("Cursor: the toss")
digit(2)
check("the toss hint", lines(hud())[13] == "> Bowling ball"
  and about()[1] == "hold to carry a ball, let go to throw it", about()[1])
M.pointer.x, M.pointer.y = 200, 100
lift(); press()
local ball = M.balls[2]
check("a press takes a ball out", ball and ball.vx == 0)
for i = 1, 10 do M.pointer.x = 200 + 20 * i; tick() end
check("carried, but never into the wall", ball.x <= 300 - 17 and ball.x >= 280, ball.x)
check("held still", ball.vx == 0 and ball.vy == 0)
M.pointer.x = 150; tick(); tick()
lift()
check("let go, it's thrown", ball.vx < 0 and ball.vx >= -12.001, ball.vx)

print("Cursor: grab")
to_mode("Grab")
local other = new_worm(18, 240, 120)
M.worms[#M.worms + 1] = other
M.pointer.x, M.pointer.y = 245, 120
lift(); press()
check("the worm under the pointer is taken, the turn going on", other.taken and M.takes[1].turn == "run")
for i = 1, 8 do M.pointer.x = 245 + 15 * i; tick() end
check("dragged up to the wall, not into it", other.x + 4 < 300 and other.x > 280, other.x)
check("it fits where it is", other:fits(other.x, other.y, "terrain"))
M.pointer.y = 60; tick(3)
check("it slides along the wall", other.y < 100, other.y)
M.pointer.x = 100; tick(); tick()
lift()
check("let go: thrown at the drag's speed", not other.taken and other.vx < 0 and other.vx >= -12.001, other.vx)
local mine = { id = 30, kind = "mine", x = 500, y = 200, vx = 0, vy = 0, alive = true }
function mine:fits(fx) return not solid(fx + 5, 0) end
M.map_mines = { mine }
M.pointer.x, M.pointer.y = 505, 205
press()
M.pointer.x = 520; tick(2)
check("no worm there: the mine is dragged", mine.x == 515 and mine.vx == 0, mine.x)
lift()
check("and thrown", mine.vx > 0)
M.pointer.x, M.pointer.y = 50, 50
press()
check("the cursor never grabs itself", #M.takes == 1)
lift()

print("Cursor: the turn ends")
press()
M.pointer.x, M.pointer.y = 515, 205
lift(); press()
for _, f in ipairs(hooks.stop) do f() end
check("the cursor goes", M.actor.dead)
check("what it held is let go", mine.vx == 0 and mine.alive)
check("the picker and its text go with the turn", M.window == nil and #about() == 0)

print("Drag: a body that starts in land")
local drag = require("lib/drag")
M.wall = 100
local d = drag.new(110, 50, function(x) return x < 100 end)
check("starts buried", d.free == false)
drag.follow(d, 50, 50)
check("moves out freely, then fits", d.free == true and d.x == 50, d.x)
drag.follow(d, 150, 50)
check("and is held by the wall from then on", d.x < 100, d.x)

if failed > 0 then
  print(failed .. " FAILED")
  os.exit(1)
end
print("Cursor: HUD list, + and -, picks, magnets, mines, clicks, toss, grab and drag: ALL PASS")
