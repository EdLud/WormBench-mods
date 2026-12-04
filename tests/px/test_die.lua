-- Die against PX's weapon_die and script_safe_kamikaze: with Ctrl, the worm dies at once.
-- From the mods root: lua tests/px/test_die.lua
local root = HIGHLANDER_ROOT or ((arg[0]:match("^(.*[/\\])") or "") .. "../../px/")
package.path = root .. "?.lua;" .. package.path

local failed = 0
local function check(ok, what, detail)
  if ok then print("  ok   " .. what); return end
  failed = failed + 1
  print("  FAIL " .. what .. (detail ~= nil and ("   [" .. tostring(detail) .. "]") or ""))
end

local hooks, notices, keys = {}, {}, {}
local worm = { id = 1, hp = 80, state = "ready", turn = true, weapon = "px.die", taken = false, held = 3, alliance = 0 }
local died, hit
function worm:ammo(_, n) if n then self.held = self.held + n end; return self.held end
function worm:hit(spec) hit = spec; self.hp = self.hp - spec.amount; return true end
function worm:die() died = self.hp == 0; self.state = "dying"; return true end

wa = {
  msg = { FRAME_FINISH = 2, FIRE_WEAPON = 0x26 },
  world = { keys = function() return keys end },
  hud = { message_top = function(t) notices[#notices + 1] = t end },
  on = {
    worm_message = function(f, o) hooks[#hooks + 1] = { f = f, msgs = o.msgs } end,
    turn_start = function() end, turn_end = function() end,
  },
}
dofile(root .. "../tests/tooltip_mock.lua")(root)
local function send(msg)
  local out
  for _, h in ipairs(hooks) do
    for _, m in ipairs(h.msgs) do
      if m == msg then out = h.f(worm, msg) or out end
    end
  end
  return out
end

local die = require("weapons/die")
die.setup()

check(send(wa.msg.FIRE_WEAPON) == "eat" and worm.hp == 80 and worm.held == 3 and not died,
  "Space alone: nothing, no unit spent (PX's safe kamikaze)")
check(notices[#notices] and notices[#notices]:find("Ctrl"), "it says to hold Ctrl", notices[#notices])

keys = { ctrl = true }
check(send(wa.msg.FIRE_WEAPON) == "eat" and worm.held == 2, "Ctrl + Space: a unit spent, WA's fire eaten")
check(hit and hit.amount == 80 and hit.react == false and worm.hp == 0 and died, "a hit for all its health, then WA's death")
hit = nil
check(send(wa.msg.FIRE_WEAPON) == "eat" and worm.held == 2 and hit == nil,
  "pressed again while it dies: nothing, no unit spent (a replay, 2026-12-04)")

if failed > 0 then
  print(failed .. " check(s) failed")
  os.exit(1)
end
print("Die: ok")
