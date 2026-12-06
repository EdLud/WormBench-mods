-- Map hazards (lib/map_hazards.lua) against a mocked WA: a map's oil drums, magnets and mines come at the first turn
-- start, a magnet loses its power after its turn cycles, and an electric mine bursts as the Electric Mine.
--
--   lua mods/tests/px/test_map_hazards.lua        (from the engine repo root)
local root = HIGHLANDER_ROOT or ((arg[0]:match("^(.*[/\\])") or "") .. "../../px/")
package.path = root .. "?.lua;" .. package.path

local failed = 0
local function check(name, ok, detail)
  if ok then print("  ok   " .. name) return end
  failed = failed + 1
  print("  FAIL " .. name .. (detail ~= nil and ("   [" .. tostring(detail) .. "]") or ""))
end

local drums, magnets, discharged, watched, sparks, bursts, loads = {}, {}, {}, {}, {}, {}, {}
package.loaded["lib/oil_drums"] = {
  load_assets = function() loads[#loads + 1] = "drums" end,
  install = function() end,
  spawn = function(kind, x, y) drums[#drums + 1] = { kind = kind, x = x, y = y } end,
}
package.loaded["lib/shared"] = {
  map_magnet = function(x, y, pol)
    local m = { x = x, y = y, pol = pol, alive = true, turns = 4 }
    magnets[#magnets + 1] = m
    return m
  end,
}
package.loaded["lib/magnet"] = { discharge = function(m) discharged[#discharged + 1] = m; m.turns = 0 end }
package.loaded["weapons/index"] = { ["px.electromagnet"] = "weapons/electromagnet", ["px.friendly_mine"] = "weapons/friendly_mine" }
package.loaded["weapons/electromagnet"] = { definition = function() return { sprites = { "magnet.png" } } end }
package.loaded["weapons/friendly_mine"] = {
  definition = { sprites = { "glow.png" } },
  watch = function(mine, friend, fuse) watched[#watched + 1] = { mine = mine, friend = friend, fuse = fuse } end,
}
package.loaded["wf-lib/effects/px_effects"] = {
  SPARK = "spark", BLOB = "blob", SMOKE = "smoke",
  install = function() end,
  mine = function(o) sparks[#sparks + 1] = o end,
}
package.loaded["wf-lib/effects/trail"] = { BEAM = "beam", GLOW = "glow" }
package.loaded["wf-lib/electric/damage"] = { taze = function() end }
package.loaded["wf-lib/electric/explosion"] = { electric = function(o) bursts[#bursts + 1] = o end }

local turn_start, turn_end, frame = {}, {}, {}
local mines = {}
wa = {
  log = function() end,
  assets = { load = function(spec) for _, s in ipairs(spec.sprites or {}) do loads[#loads + 1] = s end end },
  on = {
    turn_start = function(f) turn_start[#turn_start + 1] = f end,
    turn_end = function(f) turn_end[#turn_end + 1] = f end,
    frame = function(f) frame[#frame + 1] = f end,
  },
  mines = {
    all = function() return mines end,
    spawn = function(spec)
      local m = { id = 300 + #mines, x = spec.x, y = spec.y, fuse = spec.fuse, spec = spec }
      mines[#mines + 1] = m
      return m
    end,
  },
  world = { water = function() return 1000 end },
  depth = { FRONT = 9 },
  sorted = function(t)
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys)
    return keys
  end,
}

local function turn(team)
  for _, f in ipairs(turn_start) do f({ worm = { team = team } }) end
  for _, f in ipairs(turn_end) do f() end
end
local function object(x, y, params) return { name = "O", x = x, y = y, params = params } end
local function mine(x, y, extra)
  local p = { friendly = "Nobody", electric = false, fuse = "fixed", fuse_ms = 3000 }
  for k, v in pairs(extra or {}) do p[k] = v end
  return object(x, y, p)
end

local hazards = require("lib/map_hazards")
hazards.install(
  { object(100, 200, { kind = "Black Hole" }), object(150, 200, { kind = "Ice" }) },
  { object(400, 300, { polarity = "attract", cycles = 2 }), object(500, 300, { polarity = "repel", cycles = 0 }) },
  { mine(600, 100), mine(650, 100, { friendly = "Blue", fuse = "random" }), mine(700, 100, { electric = true, fuse_ms = 1000 }) },
  { ["px.friendly_mine"] = true })

local function loaded(name)
  for _, l in ipairs(loads) do if l == name then return true end end
  return false
end
check("art: the drums' and the magnet's; the drums' hold the sparks", loaded("drums") and loaded("magnet.png")
  and not loaded("spark"))
check("art: none for a placed Friendly Mine", not loaded("glow.png"))
check("nothing comes before the first turn", #drums == 0 and #magnets == 0 and #mines == 0)

turn(1)
check("drums: each its kind, on its place", #drums == 2 and drums[1].kind == "black_hole" and drums[2].kind == "icy"
  and drums[1].x == 100 and drums[1].y == 200, #drums)
check("magnets: attract is -1, repel 1", #magnets == 2 and magnets[1].pol == -1 and magnets[2].pol == 1)
check("mines: three, no team's", #mines == 3 and mines[1].spec.owner == "none")
check("a plain mine: WA's trigger, damage 50, its fuse", mines[1].spec.radius == nil and mines[1].spec.damage == 50
  and mines[1].fuse == 3000)
check("a random friendly mine: fuse -1, radius 1, watched for blue", mines[2].fuse == -1 and mines[2].spec.radius == 1
  and #watched == 1 and watched[1].mine == mines[2] and watched[1].friend == 1 and watched[1].fuse == -1)
check("an electric mine: no blast of its own, sparks on it", mines[3].spec.damage == 0 and mines[3].fuse == 1000
  and #sparks == 1 and sparks[1].x == 700)

turn(2)
turn(1) -- a cycle
check("magnets: on through the first cycle", #discharged == 0, #discharged)
turn(2)
turn(1) -- two
check("magnets: the 2-cycle one loses its power when the second ends", #discharged == 1 and discharged[1] == magnets[1],
  #discharged)
for _ = 1, 6 do turn(1); turn(2) end
check("magnets: once only, and 0 cycles keeps it on", #discharged == 1, #discharged)

for _, f in ipairs(turn_start) do f({ worm = { team = 1 } }) end
for _, f in ipairs(turn_start) do f({ worm = { team = 1 } }) end
for _, f in ipairs(turn_end) do f() end
check("no more drums, magnets or mines after the first turn", #drums == 2 and #magnets == 2 and #mines == 3)

-- The electric mine moves, then goes: it bursts where it was last seen; one gone in the water doesn't.
local function step() for _, f in ipairs(frame) do f() end end
mines[3].x, mines[3].y = 710, 140
step()
table.remove(mines, 3)
step()
check("electric mine: bursts as the Electric Mine where it was", #bursts == 1 and bursts[1].x == 710 and bursts[1].y == 140
  and bursts[1].damage == 56 and bursts[1].push == 112, #bursts)
step()
check("electric mine: once", #bursts == 1, #bursts)

package.loaded["lib/map_hazards"] = nil
mines, bursts = {}, {}
wa.mines.all = function() return mines end
loads = {}
local again = require("lib/map_hazards")
again.install({}, {}, { mine(300, 100, { electric = true }) }, {})
check("art: the sparks' own, with no drums", loaded("spark") and loaded("beam"))
turn(1)
local sunk = mines[#mines]
sunk.y = 1020
step()
for i = #mines, 1, -1 do if mines[i] == sunk then table.remove(mines, i) end end
step()
check("electric mine: none for one gone under the water", #bursts == 0, #bursts)

print(failed == 0 and "Map hazards: ok" or ("Map hazards: " .. failed .. " failed"))
if failed > 0 then error("map hazards: " .. failed .. " failed") end
