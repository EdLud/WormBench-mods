-- Agility steers the turn's worm, and a worm a pack steers with worm:input (Mind Control's).
-- From the mods root: lua tests/utilities/test_agility.lua
local root = (arg[0]:match("^(.*[/\\])") or "") .. "../../utilities/"

local failed = 0
local function check(name, ok, detail)
  if ok then print("  ok   " .. name); return end
  failed = failed + 1
  print("  FAIL " .. name .. (detail ~= nil and ("   [" .. tostring(detail) .. "]") or ""))
end

local hook
wa = {
  msg = { FRAME_FINISH = 1 },
  world = { gravity = function() return 0.1 end },
  on = { worm_message = function(f) hook = f end },
}
package.loaded["wf-lib/own_time"] = { frames = function() return 1 end }
assert(loadfile(root .. "features/agility.lua"))()

local function worm(turn, state, keys)
  return { turn = turn, state = state, keys = keys, vx = 0, vy = 0 }
end

local a = worm(true, "jumping", { left = true })
hook(a)
check("the turn's worm in the air is steered", a.vx < 0, a.vx)

local b = worm(false, "jumping", { right = true })
hook(b)
check("a worm steered through worm:input is steered too", b.vx > 0, b.vx)

local c = worm(false, "jumping", {})
hook(c)
check("a worm nobody steers isn't", c.vx == 0 and c.vy == 0)

local d = worm(false, "standing", { left = true })
hook(d)
check("not on the ground", d.vx == 0)

if failed > 0 then
  print(failed .. " check(s) failed")
  os.exit(1)
end
print("Agility: ok")
