-- WASD Shooter (stuffs/weapons/wasd_shooter.lua) against a mocked WA: starting and stopping, nudges, land, shells.
-- From the mods root: lua tests/stuffs/test_wasd_shooter.lua
local root = ((arg[0]:match("^(.*[/\\])") or "") .. "../../stuffs/")

local failed = 0
local function check(name, ok, detail)
  if ok then print("  ok   " .. name) return end
  failed = failed + 1
  print("  FAIL " .. name .. (detail ~= nil and ("   [" .. tostring(detail) .. "]") or ""))
end

local ID = "eule.wasd_shooter"
local M
local function setup()
  M = { frame = 0, keys = {}, pointer = { x = 500, y = 300, down = false }, shots = {}, sounds = {},
    cursors = 0, looks = 0, floor = 400, wall = 2000 }
  local function add(k) return function(f) M[k] = f end end
  wa = {
    log = print,
    msg = { FRAME_FINISH = 2 },
    world = {
      keys = function() return M.keys end, frame = function() return M.frame end,
      pointer = function() return M.pointer end, size = function() return { w = 1000, h = 600 } end,
      sky = function() return -500 end, water = function() return 560 end, gravity = function() return 0.24 end,
      view = function() return { cx = 500, cy = 300, w = 800, h = 600, zoom = M.zoom or 1 } end,
    },
    camera = { look = function(_, _, o) M.looks = M.looks + 1; assert(o.priority == 0 and o.owner == M.worm) end },
    cursor = { spawn = function(s)
      M.cursors, M.sprite = M.cursors + 1, s.sprite
      return { remove = function() M.cursors = M.cursors - 1 end }
    end },
    hud = { rect = function(r) M.rects[#M.rects + 1] = r end, sprite = function(i) M.icon = i end, window = function(s)
      M.help, M.windows = s, (M.windows or 0) + 1
      return { close = function() M.windows = M.windows - 1 end }
    end },
    sound = { play = function(_, id) M.sounds[#M.sounds + 1] = id end },
    weapons = { visual = function(id) assert(id == ID); return { sprite = "icon.png", frame = 0, width = 32, height = 32 } end,
      replace = function(s) M.claim = s end, launch = function(s)
      if M.pool_full then error("pool full") end
      M.shots[#M.shots + 1] = s
      return #M.shots
    end },
    worms = { all = function() return { M.worm } end },
    on = { worm_message = add("message"), turn_start = add("turn_start"), turn_retreat = add("retreat"),
      turn_end = add("turn_end"), draw = add("draw"), hud = add("hud") },
  }
  local w = { id = 1, x = 300, y = 391, vx = 0, vy = 0, hp = 100, alliance = 1, turn = true, weapon = ID,
    facing = 1, state = "ready", taken = false, gravity = 1 }
  function w:take(o) assert(o.turn == "freeze"); self.taken = true; return true end
  function w:carry(x, y) assert(self.taken); self.x, self.y = x, y; return true end
  function w:release(vx, vy) self.taken = false; M.released = { vx, vy }; return true end
  function w:fits(x, y, mode) assert(mode == "terrain"); return y + 8 < M.floor and x + 4 < M.wall end
  M.worm = w
  local weapon = dofile(root .. "weapons/wasd_shooter.lua")
  weapon.install({ id = ID })
  M.turn_start({ worm = w })
  M.defaults = weapon.defaults
end
local function step(n, keys)
  if keys then M.keys = keys end
  for _ = 1, n or 1 do M.frame = M.frame + 1; M.message(M.worm) end
end
local function fly() step(1, {}); step(1, { space = true }); step(1, {}) end

setup()
check("infinite ammo", M.defaults.ammo.round_start == -1)
step(3, { space = true })
check("a Space held over from the pick starts nothing", not M.worm.taken)
check("no crosshair, help or sound before Space", M.cursors == 0 and not M.help and #M.sounds == 0)
M.pointer.down = true
step(20, {})
check("no shells before Space", #M.shots == 0)
M.pointer.down = false
step(1, { space = true })
check("Space takes the worm", M.worm.taken)
check("the crosshair shows in the team's colour", M.cursors == 1 and M.sprite == "crshairb", M.sprite)
check("it sounds once", #M.sounds == 1 and M.sounds[1] == 76)
check("the help opens in the team's colour", M.windows == 1 and M.help.border == "blue" and #M.help.lines == 5)
step(5)
check("a held Space doesn't switch it off", M.worm.taken)
step(30, {})
check("without keys it rests on the ground", M.worm.y > 385 and M.worm.y + 8 < 400, M.worm.y)
check("the camera is asked to keep the worm", M.looks > 0)

local y = M.worm.y
step(1, { jump = true })
local tap = M.worm.y
check("W nudges it up at once", tap < y, tap)
step(60, {})
check("one nudge falls back", M.worm.y > y - 3, M.worm.y)
step(60, { jump = true })
check("held, W climbs", M.worm.y < y - 100, M.worm.y)
local x = M.worm.x
step(20, { jump = true, right = true })
check("D goes right", M.worm.x > x + 20, M.worm.x - x)
x = M.worm.x
step(60, { jump = true, left = true })
check("A goes left", M.worm.x < x, M.worm.x - x)

setup(); fly(); M.wall = 340
step(80, { right = true, jump = true })
check("a wall stops it", M.worm.x + 4 < 340 and M.worm.x > 330, M.worm.x)
setup(); fly()
step(400, { right = true, jump = true })
check("it stays on the map", M.worm.x <= 994 and M.worm.y >= -500, M.worm.x .. "," .. M.worm.y)

setup(); fly()
M.pointer = { x = M.worm.x - 300, y = M.worm.y - 400, down = true }
step(1)
local s = M.shots[1]
check("the button fires a stock shell", s and s.weapon == "stock.bazooka" and s.owner == M.worm)
check("at full charge, toward the crosshair", s and math.abs(math.sqrt(s.vx ^ 2 + s.vy ^ 2) - 24) < 1e-6
  and math.abs(s.vx / s.vy - 0.75) < 0.01, s and s.vx .. "," .. s.vy)
check("the worm faces the crosshair", M.worm.facing == -1)
step(48)
check("held, it keeps firing", #M.shots == 5, #M.shots)
M.pool_full = true
step(20)
check("a refused shell doesn't stop it", M.worm.taken and #M.shots == 5)
M.pool_full, M.pointer.down = false, false
step(20)
check("let go, it stops firing", #M.shots == 5)
M.pointer = { x = M.worm.x, y = M.worm.y, down = true }
step(1)
check("the crosshair on the worm still fires", #M.shots == 6 and M.shots[6].vx == -24)

setup(); fly(); step(20, { jump = true })
step(1, { space = true })
check("Space again lets it go with its speed", not M.worm.taken and M.released[2] < 0, M.released[2])
check("the crosshair and the help go with it", M.cursors == 0 and M.windows == 0)
step(1, {}); step(1, { space = true })
check("Space starts it again", M.worm.taken and M.cursors == 1 and M.windows == 1)

setup(); fly(); M.worm.weapon = "stock.bazooka"; step(1)
check("switching weapons mid-flight lets it go", not M.worm.taken and M.cursors == 0 and M.windows == 0)
setup(); fly(); M.worm.taken = false; M.released = nil; step(1)
check("knocked loose, WA keeps it", M.released == nil and not M.worm.taken and M.cursors == 0 and M.windows == 0)
setup(); fly(); M.floor = 2000; step(200)
check("the water gets it", not M.worm.taken)
setup(); fly(); M.retreat({})
check("the retreat ends the flight", not M.worm.taken and M.cursors == 0)
step(1, { space = true })
check("no flight in the retreat", not M.worm.taken and M.cursors == 0)
setup(); M.worm.state = "roping"; fly()
check("no flight from the rope", not M.worm.taken)

-- The icon over the worm holding it: its middle, or nil.
local function icon(frames)
  M.frame = M.frame + (frames or 0)
  M.rects, M.icon = {}, nil
  M.draw(); M.hud()
  local r = M.rects[2]
  if r then return r.x + r.w / 2, r.y + r.h / 2, r.w, r.color end
  assert(not M.icon)
end
setup()
check("the icon grows from nothing", icon() == nil)
local _, _, half = icon(5)
check("half its size after 5 frames", half == 14 and M.icon.part.w == 10, half)
local ix, iy, full, border = icon(5)
check("then WA's place and size", ix == 220 and iy == 363 and full == 28, tostring(ix) .. "," .. tostring(iy))
check("the middle of the icon in it", M.icon.part.x == 4 and M.icon.part.w == 24 and M.icon.x == ix - 12 and M.icon.y == iy - 12)
local _, _, _, later = icon(25)
check("its border blinks", border ~= later)
M.worm.facing = -1
local turning = icon(1)
check("it slides as the worm turns", turning < 220 and turning > 180, turning)
check("to the other side", icon(100) == 180)
M.zoom = 2
local zx, zy = icon()
check("zoomed in, it stays clear of the worm", zx == -26 and zy == 440, tostring(zx) .. "," .. tostring(zy))
M.zoom, M.worm.state = 1, "walking"
check("none while it walks", icon() == nil)
M.worm.state = "ready"; icon()
check("back once it stands", icon(10) ~= nil)
fly()
check("none in flight", icon(10) == nil)
step(1, { space = true }); icon()
check("back after the flight", icon(10) ~= nil)
M.worm.weapon = "stock.bazooka"
check("none for another weapon", icon() == nil)
M.worm.weapon = ID; M.retreat({})
check("none in the retreat", icon(10) == nil)

setup(); fly(); M.worm = { id = 2, turn = false, hp = 100 }; M.turn_end({})
check("a worm gone mid-flight leaves nothing behind", M.cursors == 0 and M.windows == 0)

print(failed == 0 and "all passed" or (failed .. " failed"))
os.exit(failed == 0 and 0 or 1)
