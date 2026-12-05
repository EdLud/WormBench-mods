-- Climb against PX's climb_script: Shift grips a wall in reach, Up climbs it.
-- From the mods root: lua tests/px/test_climb.lua
local root = HIGHLANDER_ROOT or ((arg[0]:match("^(.*[/\\])") or "") .. "../../px/")
package.path = root .. "?.lua;" .. package.path

local failed = 0
local function check(ok, what, detail)
  if ok then print("  ok   " .. what); return end
  failed = failed + 1
  print("  FAIL " .. what .. (detail ~= nil and ("   [" .. tostring(detail) .. "]") or ""))
end
local function near(a, b) return math.abs(a - b) < 1e-6 end

-- The land: a wall from x 120 right, its top at y 120, and the ground from y 210 down.
local WALL_X, WALL_TOP, GROUND = 120, 120, 210
local function solid(x, y)
  x, y = math.floor(x), math.floor(y)
  return (x >= WALL_X and y >= WALL_TOP) or y >= GROUND
end

local hooks, starts, ends, draws, hints = {}, {}, {}, {}, {}
local sounds, quads, tray = {}, {}, {}
local keys, frame = {}, 0
local worm = { id = 1, x = 105, y = 203, vx = 0, vy = 0, facing = -1, state = "standing", turn = true,
  weapon = "px.climb", alliance = 0, hp = 100, body_visible = true, taken = false, held = 3 }
local released
function worm:fits(x, y, mode)
  assert(mode == "terrain", "a taken worm has no land bit: fits must test the terrain")
  for px = math.floor(x) - 4, math.floor(x) + 4 do
    for py = math.floor(y) - 9, math.floor(y) + 6 do
      if solid(px, py) then return false end
    end
  end
  return true
end
function worm:take(spec) self.taken = true; self.take_spec = spec; return true end
function worm:carry(x, y) assert(self.taken); self.x, self.y = x, y; return true end
function worm:release(vx, vy) self.taken = false; released = { vx, vy }; return true end
function worm:ammo(_, n) if n then self.held = self.held + n end; return self.held end

wa = {
  msg = { FRAME_FINISH = 2, FIRE_WEAPON = 0x26 },
  depth = { WORMS = 100 },
  world = {
    keys = function() return keys end,
    frame = function() return frame end,
    water = function() return 2000 end,
  },
  worms = { all = function() return { worm } end },
  land = {
    trace = function(x0, y0, x1, y1)
      local n = math.max(math.abs(x1 - x0), math.abs(y1 - y0))
      for i = 0, n do
        local x, y = x0 + (x1 - x0) * i / n, y0 + (y1 - y0) * i / n
        if solid(x, y) then return { x = x, y = y, hit = true } end
      end
    end,
  },
  sound = { play = function(_, s) sounds[#sounds + 1] = s end },
  draw = { brush = function(spec)
    return { quads = function(_, list, n, vis)
      quads[#quads + 1] = { sprite = spec.sprite, depth = spec.depth, frame = list[9], vis = vis,
        x = (list[1] + list[3]) / 2, y = (list[2] + list[6]) / 2, left = list[1], right = list[3] }
    end }
  end },
  hud = {
    message_top = function(t) hints[#hints + 1] = t end,
    utilities = { add = function(spec)
      local k = spec.weapon .. " " .. spec.worm.id
      tray[k] = true
      return { is_open = function() return tray[k] == true end, remove = function() tray[k] = nil end }
    end },
  },
  on = {
    worm_message = function(f, o) hooks[#hooks + 1] = { f = f, msgs = o.msgs } end,
    turn_start = function(f) starts[#starts + 1] = f end,
    turn_end = function(f) ends[#ends + 1] = f end,
    draw = function(f) draws[#draws + 1] = f end,
  },
}
dofile(root .. "../tests/tooltip_mock.lua")(root)

local function send(msg)
  local out
  for _, h in ipairs(hooks) do
    for _, m in ipairs(h.msgs) do
      if m == msg then out = h.f(worm, msg) or out end
    end
  end
  return out
end
local function step(n)
  for _ = 1, n or 1 do frame = frame + 1; send(wa.msg.FRAME_FINISH) end
end
local function draw()
  quads = {}
  for _, f in ipairs(draws) do f() end
end

local climb = require("weapons/climb")
climb.setup()
climb.configure({ data = { instant_use = "auto_use", auto_use = true }, option = function() end })

local d = climb.definition
check(d.copy_from == "stock.double_turn_time" and d.utility.effect == "scripted" and d.handling.ends_turn == false,
  "a scripted utility that leaves the turn going")
check(climb.defaults.instant_use == "auto_use", "an instant-use utility with Auto-Use")

-- Off, Shift does nothing.
keys = { shift = true }
step()
check(not worm.taken, "switched off, Shift grips nothing")

-- Space switches it on: a unit spent, its sound, its tray icon, the fire eaten.
keys = {}
check(send(wa.msg.FIRE_WEAPON) == "eat", "Space switches it on, WA's fire eaten")
check(worm.held == 2 and sounds[#sounds]:find("climb_on") and tray["px.climb 1"],
  "a unit spent, PX's sound, its tray icon")
step()
check(hints[#hints] and hints[#hints]:find("Shift"), "its hint names the keys", hints[#hints])

-- Away from any wall, Shift does nothing.
worm.x = 60
keys = { shift = true }
step()
check(not worm.taken, "out of reach of a wall, nothing to grip")

-- Facing away from a wall 15 px off, Shift grips it: the worm turns to it and is pulled in.
worm.x = 105
step()
check(worm.taken and worm.facing == 1 and worm.take_spec.turn == "run", "Shift in reach of a wall: gripped, turned to it")
check(not worm.body_visible, "the stock worm hidden")
for _ = 1, 40 do step() end
check(worm.x > 112 and not worm:fits(worm.x + 1, worm.y, "terrain"), "pulled in till it touches the wall", worm.x)
check(sounds[#sounds]:find("pick"), "a pick sound against the wall")

-- Drawn: the masked body and two claws, mirrored facing right, hidden with the worm.
draw()
check(#quads == 3, "body and two claws drawn", #quads)
local body = quads[1]
check(body.sprite:find("maska") and near(body.x, worm.x + 2) and near(body.y, worm.y + 4) and body.left > body.right,
  "PX's body 2 px into the wall, mirrored facing right")
check(quads[2].sprite:find("claw") and quads[3].depth < quads[2].depth and quads[1].vis == worm,
  "the claws in front of it, hidden where the worm is")

-- Down holds it (PX), Up climbs 1.33 a frame.
local y0 = worm.y
keys = { shift = true, down = true }
step(10)
check(near(worm.y, y0) and worm.taken, "Down does nothing on the wall, as PX's")
keys = { shift = true, up = true }
step(10)
check(near(worm.y, y0 - 13.3), "Up climbs 1.33 px a frame", worm.y - y0)

-- Away from the wall: 0.5 a frame; let go of the arrow and it's pulled back.
local x0 = worm.x
keys = { shift = true, left = true }
step(4)
check(near(worm.x, x0 - 2), "the arrow away from the wall moves it off 0.5 px a frame", worm.x - x0)
keys = { shift = true }
step(10)
check(near(worm.x, x0), "and it's pulled back to the wall", worm.x - x0)

-- Letting go of Shift drops it.
keys = {}
step()
check(not worm.taken and released[1] == 0 and released[2] == 0 and worm.body_visible, "Shift let go: dropped, itself again")

-- Over the top: climbing past the wall's top hops it onto the ledge.
keys = { shift = true, up = true }
worm.state = "falling"
local hopped
for _ = 1, 200 do
  step()
  if not worm.taken then hopped = released; break end
end
check(hopped and hopped[1] > 0 and hopped[2] < 0, "climbed past the top: a hop onto the ledge")
check(worm.y < WALL_TOP + 6, "let go only once past the top", worm.y)

-- On a Siege Ladder, Shift aims: no grip there.
worm.x, worm.y, worm.state = 105, 180, "standing"
require("lib/shared").on_ladder = function() return true end
step()
check(not worm.taken, "on a Siege Ladder: no grip")
require("lib/shared").on_ladder = nil

-- Knocked flying, a worm can't grip.
worm.x, worm.y, worm.state = 105, 180, "blasted"
step()
check(not worm.taken, "a worm knocked flying stays WA's")

-- WA knocking a climbing worm loose: the art goes with it.
worm.state = "jumping"
step()
check(worm.taken, "gripped again from a jump")
worm.taken = false
keys = {}
step()
check(worm.body_visible, "knocked loose: itself again")

-- Space again switches it off, for free; the turn's end does too.
keys = { shift = true }
step()
check(worm.taken, "gripping")
check(send(wa.msg.FIRE_WEAPON) == "eat" and worm.held == 2 and not tray["px.climb 1"] and not worm.taken,
  "Space again: off for free, its icon gone, the worm let go")
worm.state = "standing" -- Space sends no fire in mid-air, but in a rope chain
send(wa.msg.FIRE_WEAPON)
step()
check(worm.taken, "on again: gripping")
for _, f in ipairs(ends) do f() end
check(not worm.taken and not tray["px.climb 1"] and sounds[#sounds]:find("climb_off"), "the turn's end: let go, off, PX's off sound")
step()
check(not worm.taken, "off after the turn")

-- Auto-Use: on at the turn's start, a unit spent.
local held = worm.held
for _, f in ipairs(starts) do f({ worm = worm }) end
check(worm.held == held - 1 and tray["px.climb 1"], "Auto-Use: on at the turn's start, a unit spent")

-- Project X's mask-on take-out and masked hold, on a DLL that has wa.hud.reserve.
local spec = {}
climb.configure({ data = {}, option = function() end }, spec)
check(spec.worm_sprites == nil, "no worm sheets on a DLL without wutllnk")
local hud = wa.hud
wa.hud = setmetatable({ reserve = function() end }, { __index = hud })
climb.configure({ data = {}, option = function() end }, spec)
wa.hud = hud
check(spec.worm_sprites and spec.worm_sprites.wutllnk == "sprites/climb/climb_pick_p.png"
  and spec.worm_sprites.wutllnkd == "sprites/climb/climb_pick_d.png"
  and spec.worm_sprites.weaponlnku == "sprites/climb/climb_aim_u.png", "its take-out and hold on the next DLL")

if failed > 0 then
  print(failed .. " check(s) failed")
  os.exit(1)
end
print("Climb: ok")
