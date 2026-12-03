-- Medkit against PX's Medkit 25: a health crate of the option's size on the worm, taken at once.
-- From the mods root: lua tests/px/test_medkit.lua
local root = HIGHLANDER_ROOT or ((arg[0]:match("^(.*[/\\])") or "") .. "../../px/")
package.path = root .. "?.lua;" .. package.path

local failed = 0
local function check(ok, what, detail)
  if ok then print("  ok   " .. what); return end
  failed = failed + 1
  print("  FAIL " .. what .. (detail ~= nil and ("   [" .. tostring(detail) .. "]") or ""))
end

local hooks, spawned, inputs = {}, {}, {}
local worm = { id = 1, x = 300, y = 200, facing = -1, turn = true, hp = 100, weapon = "px.medkit", taken = false }
function worm:input(spec) inputs[#inputs + 1] = spec.key end

wa = {
  msg = { FRAME_FINISH = 2, FIRE_WEAPON = 0x26 },
  world = { keys = function() return {} end },
  crates = { spawn = function(spec)
    local c = { spec = spec, alive = true }
    spawned[#spawned + 1] = c
    return c
  end },
  log = function() end,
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

-- Space: WA fires the utility itself; a health crate of the option's size on the worm.
check(send(wa.msg.FIRE_WEAPON) == nil, "Space: WA's own fire goes on (its ammo, delay and after-use)")
local c = spawned[1]
check(c and c.spec.kind == "health" and c.spec.health == 40 and c.spec.x == 300 and c.spec.y == 200
  and c.spec.drop == "none", "a health crate of the `health` option on the worm, no drop")
check(c and c.camera == false, "the camera stays put")

-- Its own facing key makes WA take it; once taken, no more keys.
send(wa.msg.FRAME_FINISH)
check(inputs[1] == "face_left" and #inputs == 1, "its own facing key, so WA takes it")
c.alive = false
send(wa.msg.FRAME_FINISH)
send(wa.msg.FRAME_FINISH)
check(#inputs == 1, "taken: no more keys")

-- Left untaken, the key stops after 5 frames, the crate left for anyone.
inputs = {}
send(wa.msg.FIRE_WEAPON)
for _ = 1, 10 do send(wa.msg.FRAME_FINISH) end
check(#inputs == 5 and spawned[2].alive, "untaken: 5 tries, then the crate is left", #inputs)

-- Without the option, 25 (PX's Medkit 25).
package.loaded["weapons/medkit"] = nil
hooks, spawned = {}, {}
package.loaded["lib/turn_controls"] = nil
medkit = require("weapons/medkit")
medkit.configure({ option = function() return nil end })
medkit.setup()
send(wa.msg.FIRE_WEAPON)
check(spawned[1] and spawned[1].spec.health == 25, "no option: 25")

if failed > 0 then
  print(failed .. " check(s) failed")
  os.exit(1)
end
print("Medkit: ok")
