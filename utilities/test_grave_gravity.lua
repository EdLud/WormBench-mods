-- From the repository root: lua mods/utilities/test_grave_gravity.lua
local root = UTILITIES_ROOT or "mods/utilities/"
local move
local env = setmetatable({}, { __index = _G })
env.wa = {
  on = {
    body_move = function(fn, opts)
      assert(opts.kinds[1] == "grave" and #opts.kinds == 1, "graves only")
      move = fn
    end,
  },
  world = { gravity = function() return 0.24 end },
}
local install = assert(loadfile(root .. "features/grave_gravity.lua", "t", env))()
install(100)

-- WA's step for a grave under RubberWorm gravity 0: no gravity of its own, a floor at y = 100, bounce 0.6, and a
-- bounce under 0.4 px/frame stops it. A settled grave isn't stepped until a warp wakes it.
local FLOOR = 100
local function grave(id, y, vy)
  local g = { id = id, x = 10, y = y, vx = 0, vy = vy, settled = false, warps = 0 }
  function g:warp(t)
    self.x, self.y, self.vy, self.settled, self.warps = t.x, t.y, t.vy or self.vy, false, self.warps + 1
  end
  return g
end
local function step(g)
  move(g)
  if g.settled then return end
  local y = g.y + g.vy
  if y >= FLOOR then
    local out = -g.vy * 0.6
    g.y, g.vy = FLOOR, math.abs(out) < 0.4 and 0 or out
    if g.vy == 0 then g.settled = true end
  else
    g.y = y
  end
end

-- A grave hanging still in the air falls and comes to rest on the floor.
local hanging = grave(300, 0, 0)
for _ = 1, 200 do step(hanging) end
assert(hanging.y == FLOOR and hanging.vy == 0, "the still grave in the air fell to the floor")
local warps = hanging.warps
for _ = 1, 100 do step(hanging) end
assert(hanging.warps == warps and hanging.vy == 0, "once the floor holds it, it gets no more pull")

-- One thrown up falls back: the pull slows it on the way up.
local thrown = grave(301, 90, -2)
step(thrown)
assert(math.abs(thrown.vy - -1.76) < 1e-9, "pulled down by the match's gravity each frame")
for _ = 1, 200 do step(thrown) end
assert(thrown.y == FLOOR and thrown.vy == 0, "and it rests")

-- A grave lying on the floor is nudged once, then left.
local lying = grave(302, FLOOR, 0)
lying.settled = true
for _ = 1, 50 do step(lying) end
assert(lying.warps == 1 and lying.y == FLOOR, "one nudge, then it's left alone")

-- A grave that never comes to rest gets no more pull after 250 frames.
local stuck = grave(303, 50, 0.5)
for _ = 1, 250 do
  stuck.vy = 0.5
  move(stuck)
  assert(stuck.vy == 0.5 + 0.24, "pulled for 250 frames")
end
stuck.vy = 0.5
move(stuck)
assert(stuck.vy == 0.5, "then left to WA")
print("Grave gravity: graves fall, rest, and stop being pulled: PASS")
