-- Random Trap Crate: a worm that reaches the crate sets the mine off, however fast it comes.
-- From the mods root: lua tests/px/test_random_trap_crate.lua
local root = HIGHLANDER_ROOT or ((arg[0]:match("^(.*[/\\])") or "") .. "../../px/")
package.path = root .. "?.lua;" .. package.path

local failed = 0
local function check(ok, what)
  print((ok and "  ok   " or "  FAIL ") .. what)
  if not ok then failed = failed + 1 end
end

local frame, tick, banners, crate, mine, worms = 0, nil, 0, nil, nil, {}
wa = {
  msg = { FRAME_FINISH = 2 },
  random = function(a) return a end,
  on = { worm_message = function(f) tick = f end },
  hud = { message_top = function() banners = banners + 1 end },
  worms = { all = function() return worms end },
  land = { trace = function() end },
  world = {
    frame = function() return frame end,
    size = function() return { w = 1000, h = 600 } end,
    water = function() return 500 end,
    trace = function(t) if t.with[2] == nil then return { hit = true, y = 100 } end end,
  },
  crates = { spawn = function(s) 
    crate = { x = s.x, y = s.y, alive = true }
    function crate:hit() self.hits = (self.hits or 0) + 1 end
    return crate
  end },
  mines = { spawn = function()
    mine = { alive = true }
    function mine:warp(to) self.x, self.y = to.x, to.y end
    function mine:arm(ms) self.armed = ms end
    function mine:remove() self.alive, self.removed = false, true end
    return mine
  end },
}

local weapon = require("weapons/random_trap_crate")
-- A trap with its crate at 300, 200 and one worm.
local function trap(worm)
  worms, banners = { worm }, 0
  weapon.setup()
  weapon.definition().on_fire({ worm = worm })
  crate.x, crate.y = 300, 200
end
local function step() frame = frame + 1; tick() end
local function worm(x, y, state, vx) return { x = x, y = y, vx = vx or 0, vy = 0, state = state or "walking" } end

trap(worm(257, 200)); step()
check(not mine.armed and mine.alive and mine.x == 300, "a worm 43 px away: the mine waits on the crate")
worms[1].x = 258; step()
check(mine.armed == 0 and crate.hits == 1, "42 px: mine and crate go off at once")
mine.alive = false; step()
check(banners == 1, "one banner")
step()
check(banners == 1, "and no second one")

trap(worm(250, 200, "roping")); step()
check(mine.armed == 0, "a roping worm sets it off from 50 px")

trap(worm(241, 200, "falling", 8)); step()
check(not mine.armed, "a falling worm three steps away: not yet")
worms[1].x = 242; step()
check(mine.armed == 0, "two steps away: it explodes before the worm touches the crate")

trap(worm(150, 200, "roping", 40)); step()
check(not mine.armed, "a fast worm still out of reach")
crate.alive = false; worms[1].x = 380; step()
check(mine.armed == 0 and not mine.removed, "it took the crate within one step: the mine goes off")
worms[1].x = 600; step()
check(mine.alive, "the armed mine stays until it explodes, the worm long gone")

trap(worm(100, 200)); step()
crate.alive = false; step()
check(mine.removed and banners == 0, "a crate destroyed with no worm near takes its mine along")

trap(worm(300, 200)); crate.y = 520; step()
check(not mine.armed, "a sunken trap stays quiet")

if failed > 0 then print(failed .. " check(s) failed"); os.exit(1) end
print("Random Trap Crate: ok")
