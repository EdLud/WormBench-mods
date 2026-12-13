-- Capture the Flag (px.ports ctf.control, lib/ctf.lua) against a mock match: team flags by Project X's
-- rules, the neutral flag by wkFOW's.
-- From the mods root: lua tests/px/test_capture_the_flag.lua
local here = arg[0]:match("^(.*[/\\])") or ""
local PX = here .. "../../px/"
local SDK = here .. "../../sdk/"

local failed = 0
local function check(name, ok, detail)
  if ok then return end
  failed = failed + 1
  print("  FAIL " .. name .. (detail ~= nil and ("   [" .. tostring(detail) .. "]") or ""))
end

-- Land: solid below GROUND, with holes cut into it.
local GROUND = 500
local W, H = 2000, 1000
local land, worms, surrendered, sounds, banners, on, frame, water, lines, objects

local function solid(x, y)
  if x < 0 or x >= W or y < 0 or y >= H then return false end
  local v = land[x * H + y]
  if v == nil then return y >= GROUND end
  return v
end

local function hole(x0, y0, w, h)
  for x = x0, x0 + w - 1 do
    for y = y0, y0 + h - 1 do land[x * H + y] = false end
  end
end

wa = {
  log = function() end,
  sorted = function(t)
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys)
    return keys
  end,
  math = { cos = math.cos, sin = math.sin },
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
    size = function() return { w = W, h = H } end,
    water = function() return water end,
    gravity = function() return 0.25 end,
  },
  land = { solid = solid },
  map = { objects = function(kind) return objects[kind] or {} end },
  hud = {
    line = function(text) lines[#lines + 1] = text end,
    message_top = function(text) banners[#banners + 1] = text; return true end,
  },
  msg = { FIRE_WEAPON = 0x26 },
  depth = { TERRAIN = 0x180000, BEHIND_TERRAIN = 0x180001 },
  on = setmetatable({}, { __index = function(_, name)
    return function(fn, opts) on[name] = fn end
  end }),
}

package.path = PX .. "?.lua;" .. package.path
package.preload["wf-lib/map_shapes"] = function() return dofile(SDK .. "map_shapes.lua") end
package.preload["wf-lib/zone_glow"] = function() return dofile(SDK .. "zone_glow.lua") end

local function reset()
  land, worms, surrendered, sounds, banners, on, lines = {}, {}, {}, {}, {}, {}, {}
  frame, water, objects = 0, nil, {}
  for name in pairs(package.loaded) do
    if name:match("^lib/") then package.loaded[name] = nil end
  end
end

-- A worm standing on the ground at x (its middle 10 above its feet).
local function worm(id, team, alliance, x)
  local w = { id = id, team = team, alliance = alliance, hp = 100, x = x, y = GROUND - 10,
    name = "Worm" .. id, weapon = "stock.bazooka" }
  worms[#worms + 1] = w
  return w
end

local function flag(team, x, y, name)
  return { type = "px.flag", name = name or "", x = x, y = y or GROUND - 1, params = { team = team } }
end

local function base(team, x, name)
  return { type = "px.flag_base", name = name or "", x = x, y = GROUND - 25,
    params = { team = team, shape = "rectangle", size = { x1 = x - 30, y1 = GROUND - 50, x2 = x + 30, y2 = GROUND } } }
end

local function install(options)
  options = options or {}
  local chunk = assert(loadfile(PX .. "components/capture_the_flag.lua"))
  chunk()({ option = function(key) return options[key] end })
end

local function step(n)
  for _ = 1, n or 1 do
    frame = frame + 1
    on.frame()
  end
end

local function turn(w) on.turn_start({ worm = w }) end

local function has(list, value)
  for _, v in ipairs(list) do if v == value then return true end end
  return false
end

-- wa.map gives an area as the world rectangle it covers.

-- Red (team 1) and Blue (team 2), their flags on their bases at either end.
local function two_teams()
  objects = {
    ["px.flag"] = { flag("Red", 100, nil, "RedFlag"), flag("Blue", 1900, nil, "BlueFlag") },
    ["px.flag_base"] = { base("Red", 100), base("Blue", 1900) },
  }
  local red, blue = worm(16, 1, 0, 300), worm(32, 2, 1, 1700)
  install()
  turn(red)
  return red, blue, require("lib/ctf")
end

local function flag_of(ctf, team)
  for _, f in ipairs(ctf.flags()) do if f.team == team then return f end end
end

-- 1. A flag settles onto the floor under its place.
reset()
objects = { ["px.flag"] = { flag("Red", 100, 300) }, ["px.flag_base"] = { base("Red", 100) } }
worm(16, 1, 0, 300)
install()
turn(worms[1])
local ctf = require("lib/ctf")
check("settle: the flag stands on the floor", ctf.flags()[1].y == GROUND - 1, ctf.flags()[1].y)
check("settle: that is its home", ctf.flags()[1].home_y == GROUND - 1)

-- 2. Taking the enemy flag, carrying it home and scoring.
reset()
local red, blue
red, blue, ctf = two_teams()
local blue_flag = flag_of(ctf, 1)
red.x = 1900; step()
check("take: Red's worm carries Blue's flag", blue_flag.state == "carried" and blue_flag.carrier == red.id, blue_flag.state)
check("take: the sound plays", #sounds == 1 and sounds[1].sound:find("flag_taken") ~= nil)
check("take: the banner says so", has(banners, "Red has Blue's flag"))
red.x = 1000; step()
check("carry: the flag follows its carrier", blue_flag.x == 1000)
red.x = 100; step()
check("score: Blue's flag is gone", blue_flag.state == "gone", blue_flag.state)
check("score: Blue surrenders", #surrendered == 1 and surrendered[1] == 2, table.concat(surrendered, ","))
check("score: the HUD says who lost", (function() on.hud(); return has(lines, "Blue loses: Red captured its flag") end)())

-- 3. No score while your own flag is away.
reset()
red, blue, ctf = two_teams()
blue_flag = flag_of(ctf, 1)
local red_flag = flag_of(ctf, 0)
red.x = 1900; step()
blue.x = 100; step()
check("away: Blue carries Red's flag", red_flag.state == "carried")
red.x = 100; step()
check("away: Red can't score while its flag is away", blue_flag.state == "carried" and #surrendered == 0)
check("away: Red's base dims", not ctf.can_score(0))

-- 4. A dying carrier drops the flag; its own team returns it by touching it.
reset()
red, blue, ctf = two_teams()
blue_flag = flag_of(ctf, 1)
red.x = 1500; step()
red.x = 1500 -- not near the flag's home
check("drop: precondition", blue_flag.state == "home")
red.x = 1900; step()
red.x = 1500; step()
red.hp = 0; step()
check("drop: the flag lies where the carrier was", blue_flag.state == "away" and blue_flag.x == 1500, blue_flag.state)
check("drop: it falls to the floor", (function() step(40); return blue_flag.y == GROUND - 1 and blue_flag.resting end)(), blue_flag.y)
blue.x = 1500; step()
check("return: Blue's worm sends it home", blue_flag.state == "home" and blue_flag.x == 1900, blue_flag.state)
check("return: the banner says so", has(banners, "Blue's flag is back home"))

-- 5. A defender touching its own flag at home does nothing; a carrier takes only one flag.
reset()
objects = {
  ["px.flag"] = { flag("Blue", 1900), flag("Green", 1000) },
  ["px.flag_base"] = { base("Red", 100) },
}
red = worm(16, 1, 0, 1900); blue = worm(32, 2, 1, 1880); worm(48, 3, 2, 300)
install()
turn(red)
ctf = require("lib/ctf")
step()
check("one flag: Red takes Blue's", flag_of(ctf, 1).carrier == red.id)
red.x = 1000; step()
check("one flag: Red can't take Green's too", flag_of(ctf, 2).state == "home")

-- 6. A flag in the water goes home.
reset()
red, blue, ctf = two_teams()
blue_flag = flag_of(ctf, 1)
red.x = 1900; step()
red.y = 900; water = 800; step()
check("water: a sinking carrier's flag goes home", blue_flag.state == "home" and blue_flag.x == 1900, blue_flag.state)

-- 7. The land under a dropped flag goes: it falls.
reset()
red, blue, ctf = two_teams()
blue_flag = flag_of(ctf, 1)
red.x = 1900; step()
red.x = 1200; step()
red.hp = 0; step(30)
local was = blue_flag.y
hole(1190, GROUND, 20, 60)
step(60)
check("fall: the flag falls into the hole", blue_flag.y == GROUND + 59 and blue_flag.resting, string.format("%s -> %s", was, blue_flag.y))

-- 8. The neutral flag: only the turn's worm takes it, it can be stolen, and delivering it wins.
reset()
objects = {
  ["px.flag"] = { flag("Neutral", 1000) },
  ["px.flag_base"] = { base("Red", 100), base("Blue", 1900) },
}
red = worm(16, 1, 0, 300); blue = worm(32, 2, 1, 1000)
install()
turn(red)
ctf = require("lib/ctf")
local neutral = ctf.flags()[1]
step()
check("neutral: a worm whose turn it isn't doesn't take it", neutral.state == "home")
turn(blue); step()
check("neutral: the turn's worm takes it", neutral.carrier == blue.id)
red.x = 1010; turn(red); step()
check("neutral: the turn's worm takes it off the carrier", neutral.carrier == red.id)
red.x = 100; step()
check("neutral: delivering it wins", neutral.state == "gone" and #surrendered == 1 and surrendered[1] == 2,
  table.concat(surrendered, ","))
check("neutral: the banner names the winner", has(banners, "Red wins: it brought the flag home"))

-- 9. The Ninja Rope is eaten for a carrier only.
reset()
red, blue, ctf = two_teams()
red.weapon = "stock.ninja_rope"
check("rope: a worm without a flag fires it", on.worm_message(red, wa.msg.FIRE_WEAPON) == nil)
red.x = 1900; step()
check("rope: a carrier can't", on.worm_message(red, wa.msg.FIRE_WEAPON) == "eat")
red.weapon = "stock.bazooka"
check("rope: other weapons fire", on.worm_message(red, wa.msg.FIRE_WEAPON) == nil)

-- 10. Three teams: a capture knocks out one colour; the carriers of the colour that's out drop.
reset()
objects = {
  ["px.flag"] = { flag("Red", 100), flag("Blue", 1900), flag("Green", 1000) },
  ["px.flag_base"] = { base("Red", 100), base("Blue", 1900), base("Green", 1000) },
}
red = worm(16, 1, 0, 300); blue = worm(32, 2, 1, 1700); local green = worm(48, 3, 2, 800)
install()
turn(red)
ctf = require("lib/ctf")
green.x = 1900; step()
check("three: Green carries Blue's flag", flag_of(ctf, 1).carrier == green.id)
green.x = 600
red.x = 1900 -- Blue's flag isn't there to take
blue.x = 1000; step()
check("three: Blue carries Green's flag", flag_of(ctf, 2).carrier == blue.id)
blue.x = 1900; step()
check("three: Blue can't score while Green holds its flag", flag_of(ctf, 2).state == "carried")
-- Red captures Green's flag... Green holds Blue's flag: that flag drops.
reset()
objects = {
  ["px.flag"] = { flag("Red", 100), flag("Blue", 1900), flag("Green", 1000) },
  ["px.flag_base"] = { base("Red", 100), base("Blue", 1900), base("Green", 1000) },
}
red = worm(16, 1, 0, 1000); blue = worm(32, 2, 1, 1700); green = worm(48, 3, 2, 1900)
install()
turn(red)
ctf = require("lib/ctf")
step()
check("three: Red takes Green's flag, Green takes Blue's", flag_of(ctf, 2).carrier == red.id and flag_of(ctf, 1).carrier == green.id)
green.x = 700
red.x = 100; step()
check("three: Green is out", ctf.out()[2] and has(surrendered, 3) and not has(surrendered, 2))
check("three: Green's carrier dropped Blue's flag", flag_of(ctf, 1).state == "away" and flag_of(ctf, 1).x == 700, flag_of(ctf, 1).state)

-- 11. A map with no flag plays nothing.
reset()
objects = { ["px.flag_base"] = { base("Red", 100) } }
install()
check("no flag: no frame handler", on.frame == nil)

if failed > 0 then
  print(failed .. " failed")
  os.exit(1)
end
print("capture the flag: ok")
