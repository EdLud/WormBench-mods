-- The SDK's custom explosion in a Water Zones pool. Run from the mods folder:
--   lua tests/sdk/test_custom_explosion.lua
local ROOT = (arg[0]:match("^(.*[/\\])") or "") .. "../../"

local blast, crater, burst, dosed
local function worm(id, x) return { id = id, x = x, y = 0, hp = 100, poison = function(w) dosed[w.id] = true end } end
local worms = { worm(1, 20), worm(2, 60) }
local wa = {
  worms = { all = function() return worms end },
  world = { blast = function(o) blast = o; return 1 end },
}
local fx = { crater = function(o) crater = o end, burst = function(o) burst = o end }
local M = assert(loadfile(ROOT .. "sdk/effects/custom_explosion.lua", "t", setmetatable({ wa = wa }, { __index = _G })))()

local function go(o)
  blast, crater, burst, dosed = nil, nil, nil, {}
  o.x, o.y, o.fx = 0, 0, fx
  M.explode(o)
end

local function all(damage, radius, hole, effect)
  assert(blast.damage == damage and blast.radius == radius and blast.push_pct == 80, "blast")
  assert(crater.radius == hole and burst.radius == effect, "hole " .. crater.radius .. " effect " .. burst.radius)
end

go{ damage = 50, push = 80 }
all(50, 104, 50, 26)

wa._wf_water = {}
go{ damage = 50, push = 80 }
all(50, 104, 50, 26) -- a Water Zones without `muffle`

local asked
wa._wf_water.muffle = function(x, y, power) asked = { x, y, power }; return 0.5 end
go{ damage = 50, push = 80 }
all(25, 52, 25, 13)
assert(asked[1] == 0 and asked[2] == 0 and asked[3] == 50)
go{ damage = 50, push = 80, effect = { radius = 40 } }
assert(burst.radius == 20, "its own effect's radius shrinks too")

-- A poison cloud's dose reaches what the cloud covers, no further.
go{ damage = 0, poison = 5, effect = { radius = 80 }, destroy = false }
assert(dosed[1] and not dosed[2] and not blast)
wa._wf_water.muffle = function() return nil end
go{ damage = 0, poison = 5, effect = { radius = 80 }, destroy = false }
assert(dosed[1] and dosed[2], "dry")

print("custom explosion: weaker and smaller under water, unchanged in the dry")
