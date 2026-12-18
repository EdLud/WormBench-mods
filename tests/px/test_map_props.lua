-- Map props (lib/map_props.lua) against a mocked WA: a map's ladders and trampolines come at the first turn start,
-- no team's, with the art of the weapons the profile doesn't place; a map's trampoline stands on its place.
--
--   lua mods/tests/px/test_map_props.lua        (from the engine repo root)
local root = HIGHLANDER_ROOT or ((arg[0]:match("^(.*[/\\])") or "") .. "../../px/")
package.path = root .. "?.lua;" .. package.path

local failed = 0
local function check(name, ok, detail)
  if ok then print("  ok   " .. name) return end
  failed = failed + 1
  print("  FAIL " .. name .. (detail ~= nil and ("   [" .. tostring(detail) .. "]") or ""))
end

local ladders, arts, actors, sounds = {}, {}, {}, {}
package.loaded["lib/shared"] = {
  current_worm = function() return nil end,
  map_ladder = function(x, y, stands, unbreakable, rungs)
    ladders[#ladders + 1] = { x = x, y = y, stands = stands, unbreakable = unbreakable, rungs = rungs }
  end,
}
package.loaded["lib/map_hazards"] = { weapon_art = function(id, placed) if not placed[id] then arts[#arts + 1] = id end end }

local GROUND = 300
local turn_start = {}
wa = {
  log = function() end,
  on = { turn_start = function(f) turn_start[#turn_start + 1] = f end },
  sound = { play = function(_, s) sounds[#sounds + 1] = s end },
  actors = { spawn = function(spec)
    local a = { x = spec.x, y = spec.y, alive = true, spec = spec }
    -- The trampoline's 12 px body, its middle 6 above its bottom.
    function a:fits(_, y) return y + 6 <= GROUND end
    function a:warp(p) self.x, self.y = p.x or self.x, p.y or self.y end
    actors[#actors + 1] = a
    return a
  end },
}

local function object(x, y, params) return { name = "O", x = x, y = y, params = params } end
local props = require("lib/map_props")
props.install(
  { object(100, 200, { hangs = false, breakable = true, length = 120 }),
    object(300, 50, { hangs = true, breakable = false, length = 36 }) },
  { object(500, GROUND, { breakable = true }), object(600, 120, { breakable = false }) },
  { ["px.siege_ladder"] = true })

check("art: the Trampoline's, not the placed Siege Ladder's", #arts == 1 and arts[1] == "px.trampoline", arts[1])
check("nothing comes before the first turn", #ladders == 0 and #actors == 0)

for _, f in ipairs(turn_start) do f({}) end
check("ladders: on their places, standing or hanging", #ladders == 2 and ladders[1].x == 100 and ladders[1].y == 200
  and ladders[1].stands and not ladders[2].stands)
check("ladders: breakable unless the map says not", not ladders[1].unbreakable and ladders[2].unbreakable)
check("ladders: a rung every 12 pixels of their length", ladders[1].rungs == 10 and ladders[2].rungs == 3
  and math.type(ladders[2].rungs) == "integer", ladders[2].rungs)

local t1, t2 = actors[1], actors[2]
check("trampolines: two, no team's, still", #actors == 2 and t1.spec.owner == "none" and t1.spec.vx == 0
  and t1.spec.vy == 0 and t1.spec.gravity == 1)
check("a trampoline on the floor line: its bottom on it, lifted out of the land", t1.x == 500 and t1.y + 6 == GROUND,
  t1.y)
check("one in the air: its bottom on its place, to fall from there", t2.y + 6 == 120, t2.y)
check("no sound as they're placed", #sounds == 0, #sounds)

t2.spec.on.hit(t2, { damage = 100 })
check("an unbreakable trampoline takes no damage", t2.alive and not t2.exploded)
local boom
function t1:explode(e) boom = e end
function t1:remove() self.alive = false end
t1.spec.on.hit(t1, { damage = 100 })
check("a breakable one breaks as the weapon's does", not t1.alive and boom and boom.damage == 10)

-- A missile that burst on it is handed over as a snapshot: no x, alive false.
local touched = pcall(t2.spec.on.touched, t2, { other = { kind = "missile", id = 900, alive = false } })
check("a source destroyed in the collision throws nothing and doesn't error", touched and #sounds == 0, #sounds)

-- A brain's actor isn't drowned by the engine: a sinking one fell on past the 16.16 range and broke every draw.
function t2:in_water() return true end
function t2:remove() self.alive = false end
t2.spec.on.frame(t2)
check("one in the water goes", not t2.alive)

for _, f in ipairs(turn_start) do f({}) end
check("once only", #ladders == 2 and #actors == 2)

if failed > 0 then
  print(failed .. " check(s) failed")
  os.exit(1)
end
print("Map props: ok")
