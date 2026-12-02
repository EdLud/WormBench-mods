-- Plain Lua harness for the Keeper Bee launcher's options: Bee speed and Bee
-- attack reach the bee it fires, and their defaults keep the old bee.
--   lua tests/from_modders/roaming_bees/test_keeper_options.lua
local HERE = arg[0]:match("^(.*[/\\])") or ""
local PACK_ROOT = HERE .. "../../../from_modders/roaming_bees/"
local land_mock = dofile(HERE .. "land_mock.lua")

local function check(what, ok, detail)
  if not ok then error("FAIL: " .. what .. (detail and ("   [" .. tostring(detail) .. "]") or ""), 2) end
  print("  ok   " .. what)
end

-- A fresh bee module and match; `options` as the profile gives them.
local function match(options)
  local frame, actors, worms, weapon = 0, {}, {}, nil
  local wa = {
    random = function(lo) return lo end,
    math = { cos = math.cos, sin = math.sin, atan = function(y, x) return math.atan(y, x or 1) end },
    log = function() end,
    sound = { play = function() end },
    assets = { load = function() end },
    on = { draw = function() end },
    draw = { quad = function() end, brush = function() return { boxes = function() end } end },
    weapons = { replace = function(spec) weapon = spec end },
    world = {
      frame = function() return frame end,
      water = function() return 10000 end,
      size = function() return { w = 4000, h = 2000 } end,
    },
    land = {},
    worms = {
      all = function() return worms end,
      nearest = function() return worms[1] end,
    },
    actors = {
      all = function() return actors end,
      spawn = function(spec)
        local a = { id = #actors + 1, x = spec.x, y = spec.y, vx = spec.vx, vy = spec.vy,
          facing = 1, on = spec.on }
        for _, m in ipairs({ "gfx", "frame", "sleep", "remove" }) do a[m] = function() end end
        function a:fits() return true end
        function a:in_water() return false end
        function a:explode() self.burst = true end
        actors[#actors + 1] = a
        return a
      end,
    },
  }
  land_mock.install(wa, land_mock.new())
  local env = setmetatable({ wa = wa }, { __index = _G })
  env.require = function(name) return assert(loadfile(PACK_ROOT .. name .. ".lua", "t", env))() end
  local bee = env.require("lib/bee")
  bee.install_weapon({ option = function(key) return options[key] end })

  local function worm(id, team, x)
    local w = { id = id, kind = "worm", team = team, hp = 100, x = x, y = 500, vx = 0, vy = 0,
      state = "idle", taken = false, turn = false }
    function w:fits() return true end
    function w:take() self.taken = true; return true end
    function w:carry() return true end
    function w:release() self.taken = false end
    return w
  end
  local thrower, enemy = worm(1, 1, 1000), worm(2, 2, 1200)
  thrower.turn = true
  worms[1], worms[2] = thrower, enemy
  weapon.on_fire({ worm = thrower, x = 1000, y = 480 })
  local a = actors[1]

  -- After its launch tumble, back at the launch point, still: the enemy
  -- walks, so the bee picks it; the fastest it flies, and what it did on
  -- reaching it.
  for _ = 1, 60 do
    frame = frame + 1
    a.on.frame(a, { slept = 0 })
    a.x, a.y = a.x + a.vx, a.y + a.vy
  end
  a.x, a.y, a.vx, a.vy = 1000, 480, 0, 0
  enemy.state, enemy.vx = "walking", 0.01
  local fastest = 0
  for _ = 1, 300 do
    frame = frame + 1
    if not a.burst then
      a.on.frame(a, { slept = 0 })
      a.x, a.y = a.x + a.vx, a.y + a.vy
      fastest = math.max(fastest, math.sqrt(a.vx * a.vx + a.vy * a.vy))
    end
    if a.burst or enemy.taken then break end
  end
  return { fastest = fastest, carried = enemy.taken, burst = a.burst }
end

print("keeper bee: its options")
do
  local default = match({ bee_health = 25, bee_speed = 100, bee_attack = "carry" })
  check("by default it lifts the worm it reaches", default.carried, default.fastest)
  local sting = match({ bee_health = 25, bee_speed = 100, bee_attack = "sting" })
  check("Bee attack sting: it bursts on reaching the worm instead",
    sting.burst and not sting.carried)
  local fast = match({ bee_health = 25, bee_speed = 200, bee_attack = "carry" })
  check("Bee speed 200 %: it chases faster than at 100 %",
    fast.fastest > default.fastest * 1.4, string.format("%.2f against %.2f", fast.fastest, default.fastest))
  check("and the default chase is the old one (7.4 a frame at most)",
    default.fastest <= 3.7 * 2 + 0.01, default.fastest)
end

print("all keeper bee option checks passed")
