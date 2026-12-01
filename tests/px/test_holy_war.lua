-- From the mods root: lua tests/px/test_holy_war.lua
local root = HIGHLANDER_ROOT or ((arg[0]:match("^(.*[/\\])") or "") .. "../../px/")
package.path = root .. "?.lua;" .. package.path

local failed = 0
local function check(name, ok, detail)
  if ok then return end
  failed = failed + 1
  print("  FAIL " .. name .. (detail ~= nil and ("   [" .. tostring(detail) .. "]") or ""))
end

local frame, clock, rolls, worms, banners, windows, sounds, loaded = 0, 45000, {}, {}, {}, {}, {}, nil
local on
local lines, line_colour = {}, nil
-- wa.random takes its answers from `rolls` in turn (then the highest).
wa = {
  msg = { FRAME_FINISH = 1, WEAPON_RELEASED = 2 },
  log = function() end,
  random = function(a, b)
    local r = table.remove(rolls, 1)
    return r and math.min(b, math.max(a, r)) or b
  end,
  worms = { all = function()
    local alive = {}
    for _, w in ipairs(worms) do if w.hp > 0 then alive[#alive + 1] = w end end
    return alive
  end },
  world = {
    frame = function() return frame end,
    turn_clock = function() return clock end,
  },
  assets = { load = function(spec) loaded = spec end },
  sound = { play = function(target, sound) sounds[#sounds + 1] = { target = target, sound = sound } end },
  panel = { stock = function() return nil end, close = function() return true end },
  hud = {
    message_top = function(t) banners[#banners + 1] = t end,
    line = function(text, opts) lines[#lines + 1] = text; line_colour = opts and opts.color end,
    key = function() return false end,
    text = function() end,
    window = function(spec)
      local w = { spec = spec, open = true }
      function w:close() self.open = false end
      function w:is_open() return self.open end
      windows[#windows + 1] = w
      return w
    end,
  },
  on = {},
}
on = { turn_start = {}, turn_end = {}, worm_message = {}, hud = {}, draw = {} }
for name, list in pairs(on) do wa.on[name] = function(f) list[#list + 1] = f end end
local function fire(name, ...) for _, f in ipairs(on[name]) do f(...) end end

-- Ammo and delays per ammo row, as WA keeps them.
local ammo, delays = {}, {}
local function row(t, group) t[group] = t[group] or {} return t[group] end
local function worm(id, team, alliance)
  local w = { id = id, team = team, alliance = alliance, ammo_group = team, hp = 100, turn = false,
    state = "standing", weapon = nil, inputs = {}, refuse = false }
  function w:ammo(weapon, change)
    local r = row(ammo, self.ammo_group)
    if change == nil then return r[weapon] or 0 end
    if type(change) == "table" then r[weapon] = change.set
    elseif (r[weapon] or 0) ~= -1 then r[weapon] = (r[weapon] or 0) + change end
  end
  function w:delay(weapon, turns)
    local r = row(delays, self.ammo_group)
    if turns == nil then return r[weapon] or 0 end
    r[weapon] = turns
  end
  -- As WA's selection: one shot of a weapon with no ammo, refused while a use runs.
  function w:equip(weapon)
    if self.refuse then return 0 end
    self.weapon = weapon
    local n = self:ammo(weapon)
    return n == 0 and 1 or n
  end
  function w:input(t) self.inputs[#self.inputs + 1] = t.fire end
  return w
end

local PLACED = {}
for _, id in ipairs({
  "stock.holy_grenade", "stock.girder", "stock.girder_pack", "stock.teleport", "stock.earthquake", "px.umbrella",
}) do PLACED[id] = {} end

require("scheme/holy_war").install({ weapons = PLACED })

local function step()
  frame = frame + 1
  for _, w in ipairs(worms) do
    if w.turn then fire("worm_message", w, wa.msg.FRAME_FINISH) end
  end
end
-- A turn: its start, frames with the turn clock held (the hot seat), then running.
local function turn(w, running)
  for _, o in ipairs(worms) do o.turn = o == w end
  clock = 45000
  fire("turn_start", { worm = w })
  step()
  step()
  for _ = 1, running or 2 do
    clock = clock - 20
    step()
  end
end
local function finish(w)
  fire("turn_end", { worm = w })
  w.turn = false
end
local function round(...)
  for _, w in ipairs({ ... }) do turn(w) finish(w) end
end
-- One HUD frame's lines, joined.
local function hud()
  lines = {}
  for _, f in ipairs(on.hud) do f() end
  return table.concat(lines, " | ")
end

-- Two sides: team 1 (alliance 0), teams 2 and 3 allied (alliance 1).
worms = { worm(1, 1, 0), worm(17, 2, 1), worm(33, 3, 1) }
local a, b, c = worms[1], worms[2], worms[3]
for _, w in ipairs(worms) do w:ammo("stock.girder_pack", { set = -1 }) end

check("no countdowns before the first turn", hud() == "", hud())
turn(a)
check("the countdowns from the first turn", hud() == "No Girder Starter-Pack in: 8 turns | Girder grant in: 13 turns"
  .. " | Teleport cooldown: ready | Random Earthquakes: 16 turns", hud())
check("in the rules window's colour", line_colour == "cyan", line_colour)
check("the rules window opens at the first turn", #windows == 1 and windows[1].open)
check("the warning sound loads, and no logo", loaded and loaded.sounds[1] == "sounds/holy_war/quake_warning.wav"
  and loaded.sprites == nil)
check("no Holy Hand Grenade on the first turn", a:ammo("stock.holy_grenade") == 0)
finish(a)
check("a Holy Hand Grenade comes at the turn's end", a:ammo("stock.holy_grenade") == 1)
check("only the turn's team gets it", b:ammo("stock.holy_grenade") == 0 and c:ammo("stock.holy_grenade") == 0)

-- A worm switch within the turn (Tab) is no new turn: the grenade goes to the turn's row once.
turn(b)
fire("turn_start", { worm = b })
finish(b)
check("a worm switch gives no second grenade", b:ammo("stock.holy_grenade") == 1, b:ammo("stock.holy_grenade"))

-- Unused grenades stockpile.
round(c, a)
check("unused grenades stockpile", a:ammo("stock.holy_grenade") == 2, a:ammo("stock.holy_grenade"))

-- The Teleport rests two turns after use, on its own row only.
turn(b)
b.weapon = "stock.teleport"
fire("worm_message", b, wa.msg.WEAPON_RELEASED)
check("a used Teleport rests 2 turns", b:delay("stock.teleport") == 2)
check("the turn's team's Teleport counts down", hud():find("Teleport cooldown: 2 turns", 1, true) ~= nil, hud())
finish(b)
check("other rows keep their Teleport", a:delay("stock.teleport") == 0 and c:delay("stock.teleport") == 0)

-- Rounds are turns ended over the 2 sides; 5 turns so far.
round(c, a) -- 7 turns
check("Girder Starter-Packs stay before 4 rounds", a:delay("stock.girder_pack") == 0)
check("a turn left counts as one", hud():find("No Girder Starter-Pack in: 1 turn |", 1, true) ~= nil, hud())
round(b) -- 8 turns: 4 rounds
check("Girder Starter-Packs go after 4 rounds", a:delay("stock.girder_pack") == -1
  and b:delay("stock.girder_pack") == -1 and c:delay("stock.girder_pack") == -1)
check("the line says they are gone", hud():find("Girder Starter-Packs: gone", 1, true) ~= nil, hud())

round(c, a, b, c) -- 12 turns: 6 rounds
check("no Girder through 6 rounds", a:ammo("stock.girder") + b:ammo("stock.girder") + c:ammo("stock.girder") == 0)
check("a Girder at this turn's end", hud():find("Girder grant in: 1 turn |", 1, true) ~= nil, hud())
round(a) -- 13 turns
check("a Girder at the end of the first turn after 6 rounds", a:ammo("stock.girder") == 1, a:ammo("stock.girder"))
round(b)
check("a Girder each turn", b:ammo("stock.girder") == 1 and c:ammo("stock.girder") == 0)
check("the line says a Girder comes each turn", hud():find("Girder grant: every turn", 1, true) ~= nil, hud())

round(c) -- 15 turns
check("no earthquake through 8 rounds", #a.inputs + #b.inputs + #c.inputs == 0 and #sounds == 0)
check("earthquakes a turn away", hud():find("Random Earthquakes: 1 turn", 1, true) ~= nil, hud())
round(a) -- 16 turns: 8 rounds
check("earthquakes on after 8 rounds", hud():find("Random Earthquakes: on", 1, true) ~= nil, hud())
check("the rules make no announcements", #banners == 0, banners[1])

-- A miss: no quake.
rolls = { 7 }
turn(c)
check("a missed roll fires nothing", #c.inputs == 0)
finish(c)

-- A hit waits for the turn clock and a ready worm.
rolls = { 1 }
for _, o in ipairs(worms) do o.turn = o == a end
clock = 45000
fire("turn_start", { worm = a })
step()
step()
check("no quake while the turn clock stands", #a.inputs == 0)
a.state = "jumping"
clock = clock - 20
step()
check("no quake while the worm jumps", #a.inputs == 0)
a.state = "standing"
clock = clock - 20
step()
check("the quake fires the Earthquake", a.inputs[1] == "press" and a.inputs[2] == "release", a.weapon)
check("the warning plays", #sounds == 1 and sounds[1].sound == "sounds/holy_war/quake_warning.wav")
check("only once a turn", #a.inputs == 2)
a.refuse = true
clock = clock - 20
step()
check("the Umbrella waits while WA refuses", a.weapon == "stock.earthquake")
a.refuse = false
clock = clock - 20
step()
check("then the worm holds the Umbrella", a.weapon == "px.umbrella", a.weapon)
finish(a)
check("nothing is drawn", #on.draw == 0)

if failed > 0 then
  print(failed .. " Holy War check(s) failed")
  os.exit(1)
end
print("Holy War: all checks passed")
