-- Armor Vest: the part of the damage it takes, by kind of hit, for the round.
-- From the mods root: lua tests/px/test_armor_vest.lua
local root = HIGHLANDER_ROOT or ((arg[0]:match("^(.*[/\\])") or "") .. "../../px/")
package.path = root .. "?.lua;" .. package.path

local failed = 0
local function check(what, ok, detail)
  if ok then print("  ok   " .. what); return end
  failed = failed + 1
  print("  FAIL " .. what .. (detail ~= nil and ("   [" .. tostring(detail) .. "]") or ""))
end

local FIRE, hooks, notices, icons
local function new_match(reduction)
  hooks, notices, icons = { message = {}, hurt = {}, death = {} }, 0, {}
  for name in pairs(package.loaded) do
    if name:match("^lib/") or name:match("^weapons/") then package.loaded[name] = nil end
  end
  package.loaded["lib/weapon_hint"] = { register = function() end, notice = function() notices = notices + 1 end }
  package.loaded["lib/utility_icon"] = {
    on = function(id, w) icons[w.id] = id end, off = function(_, w) icons[w.id] = nil end,
  }
  wa = {
    msg = { FRAME_FINISH = 2, FIRE_WEAPON = 0x26 },
    world = { keys = function() return {} end },
    assets = { load = function() end },
    sound = { play = function() end },
    on = {
      worm_message = function(f, o) hooks.message[#hooks.message + 1] = { f = f, msgs = o.msgs } end,
      hurt = function(f) table.insert(hooks.hurt, f) end,
      death = function(f) table.insert(hooks.death, f) end,
      turn_start = function() end, turn_end = function() end,
    },
  }
  FIRE = wa.msg.FIRE_WEAPON
  local vest = require("weapons/armor_vest")
  vest.configure({ option = function(k) if k == "reduction" then return reduction end end })
  vest.setup()
  return { id = 1, hp = 100, turn = true, weapon = "px.armor_vest", x = 0, y = 0 }, vest
end
local function use(w)
  local out
  for _, h in ipairs(hooks.message) do
    for _, m in ipairs(h.msgs) do if m == FIRE then out = h.f(w, FIRE) or out end end
  end
  return out
end
local function hurt(w, hit)
  hit.worm, hit.phase = w, hit.phase or "pre"
  for _, f in ipairs(hooks.hurt) do f(hit) end
  return hit
end

local w, vest = new_match(50)
check("a scripted utility that leaves the turn going",
  vest.definition.utility.effect == "scripted" and vest.definition.handling.ends_turn == false)
check("unworn: the hit is left as it is", hurt(w, { kind = "blast", damage = 40, amount = 50, expected = 40 }).damage == 40)
check("the use spends a unit", use(w) == nil)
check("the wearer turns blue, with its icon in the tray", w.tint and w.tint.glow_color == 0x3C8CFF and icons[1] == "px.armor_vest")
check("a second one is refused and kept", use(w) == "eat" and notices == 1)

local blast = hurt(w, { kind = "blast", damage = 41, amount = 50, expected = 41 })
check("a blast: half, its power and push left alone", blast.damage == 20 and blast.amount == 50, blast.damage)
check("the odd half point carries over", hurt(w, { kind = "bullet", amount = 5, expected = 5 }).amount == 3)
local flames = 0
for _ = 1, 10 do flames = flames + hurt(w, { kind = "fire", amount = 1, expected = 1 }).amount end
check("ten flames of 1: 5", flames == 5, flames)
check("the Battle Axe's percentage too", hurt(w, { kind = "percent", amount = 50 }).amount == 25)
check("poison is not a hit", hurt(w, { kind = "poison", amount = 5 }).amount == 5)
check("nor is nonlethal damage", hurt(w, { kind = "nonlethal", amount = 5 }).amount == 5)
check("only before the hit", hurt(w, { kind = "blast", damage = 40, amount = 50, expected = 40, phase = "post" }).damage == 40)
check("another worm is not covered", hurt({ id = 2 }, { kind = "bullet", amount = 10, expected = 10 }).amount == 10)

for _, f in ipairs(hooks.death) do f({ victim = w }) end
check("gone with its worm", w.tint == nil and icons[1] == nil
  and hurt(w, { kind = "bullet", amount = 10, expected = 10 }).amount == 10)

w = new_match(75)
use(w)
check("the reduction option: 75% off", hurt(w, { kind = "bullet", amount = 40, expected = 40 }).amount == 10)

if failed > 0 then print(failed .. " check(s) failed"); os.exit(1) end
print("Armor Vest: ok")
