-- Medkit against PX's Medkit 25: the option's health, a cure and a sound for the worm that uses it.
-- From the mods root: lua tests/px/test_medkit.lua
local root = HIGHLANDER_ROOT or ((arg[0]:match("^(.*[/\\])") or "") .. "../../px/")
package.path = root .. "?.lua;" .. package.path

local failed = 0
local function check(ok, what, detail)
  if ok then print("  ok   " .. what); return end
  failed = failed + 1
  print("  FAIL " .. what .. (detail ~= nil and ("   [" .. tostring(detail) .. "]") or ""))
end

local hooks, healed, cures, sounds = {}, {}, {}, {}
local worm = { id = 1, x = 300, y = 200, facing = -1, turn = true, hp = 100, weapon = "px.medkit", taken = false }
function worm:heal(n) healed[#healed + 1] = n; self.hp = self.hp + n; return self.hp end
function worm:cure(opts) cures[#cures + 1] = opts; return true end

wa = {
  msg = { FRAME_FINISH = 2, FIRE_WEAPON = 0x26 },
  world = { keys = function() return {} end },
  log = function() end,
  sound = { play = function(target, name) sounds[#sounds + 1] = { target = target, name = name } end },
  on = {
    worm_message = function(f, o) hooks[#hooks + 1] = { f = f, msgs = o.msgs } end,
    turn_start = function() end, turn_end = function() end,
  },
}
local function send(msg)
  local out
  for _, h in ipairs(hooks) do
    for _, m in ipairs(h.msgs) do
      if m == msg then out = h.f(worm, msg) or out end
    end
  end
  return out
end

local medkit = require("weapons/medkit")
medkit.configure({ option = function(k) if k == "health" then return 40 end end })
medkit.setup()

local d = medkit.definition
check(d.copy_from == "stock.double_turn_time" and d.utility.effect == "scripted" and d.handling.ends_turn == false,
  "a scripted utility that leaves the turn going")

-- Space: WA fires the utility itself; the worm gets the option's health and is cured.
check(send(wa.msg.FIRE_WEAPON) == nil, "Space: WA's own fire goes on (its ammo, delay and after-use)")
check(#healed == 1 and healed[1] == 40 and worm.hp == 140, "the `health` option added", healed[1])
check(#cures == 1 and cures[1].animation == true, "cured, with WA's cure look")
check(#sounds == 1 and sounds[1].target == worm and sounds[1].name == "speech/Collect",
  "the worm says Collect, as for a health crate")

-- In a jump or fall WA fires the utility; just off the rope Space throws the rope again.
worm.state = "jump_falling"
send(wa.msg.FIRE_WEAPON)
check(#healed == 2 and #cures == 2, "used in mid-air: healed and cured", #healed)
worm.state = "after_rope"
send(wa.msg.FIRE_WEAPON)
check(#healed == 2 and #cures == 2, "just off the rope: the rope's fire, not the Medkit's", #healed)
worm.state = nil

-- Without the option, 25 (PX's Medkit 25).
package.loaded["weapons/medkit"] = nil
package.loaded["lib/turn_controls"] = nil
hooks, healed = {}, {}
medkit = require("weapons/medkit")
medkit.configure({ option = function() return nil end })
medkit.setup()
send(wa.msg.FIRE_WEAPON)
check(healed[1] == 25, "no option: 25")

if failed > 0 then
  print(failed .. " check(s) failed")
  os.exit(1)
end
print("Medkit: ok")
