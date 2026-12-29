-- Dice of Doom: the roll, death on 1 to 4 and WA's own Double Damage on 5 and 6.
-- From the mods root: lua tests/px/test_dice_of_doom.lua
local root = HIGHLANDER_ROOT or ((arg[0]:match("^(.*[/\\])") or "") .. "../../px/")
package.path = root .. "?.lua;" .. package.path

local failed = 0
local function check(what, ok, detail)
  if ok then print("  ok   " .. what); return end
  failed = failed + 1
  print("  FAIL " .. what .. (detail ~= nil and ("   [" .. tostring(detail) .. "]") or ""))
end

local hooks, now, face, drawn, w, dice, notices, logs, busy, doubled, ID
ID = "px.dice_of_doom"

local function send(worm, msg)
  local out
  for _, h in ipairs(hooks.message) do
    for _, m in ipairs(h.msgs) do if m == msg then out = h.f(worm, msg) or out end end
  end
  return out
end
-- WA's fire key: the message, then WA's own use unless a hook ate it.
local function space(worm)
  if busy then return end
  if send(worm, wa.msg.FIRE_WEAPON) == "eat" then return "eat" end
  if worm.weapon == ID then doubled = doubled + 1; worm.stock = worm.stock - 1; worm.weapon = nil end
end

local function new_match(roll)
  hooks, now, face, notices, logs, busy, doubled = { message = {}, finish = {} }, 100, roll, {}, {}, false, 0
  for name in pairs(package.loaded) do
    if name:match("^lib/") or name:match("^weapons/") then package.loaded[name] = nil end
  end
  package.loaded["lib/weapon_hint"] = {
    register = function() end, notice = function(_, text) notices[#notices + 1] = text end,
  }
  wa = {
    depth = { FRONT = 0x10000 },
    msg = { FRAME_FINISH = 2, FIRE_WEAPON = 0x26 },
    random = function() return face end,
    log = function(l) logs[#logs + 1] = l end,
    world = { keys = function() return {} end, frame = function() return now end },
    sound = { play = function() end },
    worms = { all = function() return { w } end },
    on = {
      worm_message = function(f, o) hooks.message[#hooks.message + 1] = { f = f, msgs = o.msgs } end,
      turn_start = function() end, turn_end = function(f) table.insert(hooks.finish, f) end,
    },
  }
  drawn = dofile(root .. "../tests/draw_mock.lua")(wa, root)
  dice = require("weapons/dice_of_doom")
  w = { id = 7, x = 300, y = 200, hp = 80, turn = true, weapon = ID, stock = 1 }
  function w:ammo(_, n) if n then self.stock = self.stock + n end; return self.stock end
  function w:equip(id) self.weapon = id; return 1 end
  function w:hit(h) self.hp = self.hp - h.amount end
  function w:die() self.died = true end
  function w:input(k) if k.fire == "press" then space(self) end end
  dice.setup()
end
local function frames(n) for _ = 1, n do now = now + 1; send(w, wa.msg.FRAME_FINISH) end end

new_match(3)
check("the record is WA's Double Damage", dice.definition.copy_from == "stock.damage_x2" and dice.definition.utility.effect == "damage_x2")
check("nothing drawn before a roll", #drawn() == 0)
check("Space rolls, no unit spent yet", space(w) == "eat" and w.stock == 1)
local quads = drawn()
check("the faces roll over the worm", #quads == 1 and (quads[1].points[1][2] + quads[1].points[3][2]) / 2 == 120)
check("a second Space does nothing", space(w) == "eat")
w.weapon = "stock.bazooka"
check("nor does another weapon while it rolls", space(w) == "eat")
frames(49)
check("alive while it rolls", w.hp == 80 and not w.died)
frames(1)
check("a 3 kills the worm and spends the unit", w.hp == 0 and w.died and w.stock == 0 and doubled == 0)
check("the 3 shows", drawn()[1].frame == 2, drawn()[1].frame)
check("and it's told", notices[1] == "You rolled 3. Too bad!", notices[1])
now = now + 200
check("gone after a while", #drawn() == 0)

for _, roll in ipairs({ 1, 4 }) do
  new_match(roll); space(w); frames(50)
  check("a " .. roll .. " kills", w.died)
end
for _, roll in ipairs({ 5, 6 }) do
  new_match(roll); space(w); frames(50)
  check("a " .. roll .. " is WA's Double Damage, a unit spent", doubled == 1 and w.stock == 0 and w.hp == 80, doubled)
  frames(60)
  check("once", doubled == 1)
end

new_match(6); space(w); w.weapon = "stock.bazooka"; busy = true; frames(60)
check("a worm in the air waits for it", doubled == 0)
busy = false; frames(1)
check("and gets it on its feet, the Dice selected again", doubled == 1)
w.weapon = "stock.bazooka"
check("other weapons fire again", space(w) == nil)

new_match(6); space(w); busy = true; frames(200)
check("given up after 100 frames, the unit kept", doubled == 0 and w.stock == 1 and #logs == 1)
busy = false; w.weapon = ID
check("and it rolls again", space(w) == "eat")

new_match(2); space(w); frames(10)
for _, f in ipairs(hooks.finish) do f() end
frames(60)
check("the turn over mid-roll: nothing happens", w.hp == 80 and w.stock == 1)

if failed > 0 then print(failed .. " check(s) failed"); os.exit(1) end
print("Dice of Doom: ok")
