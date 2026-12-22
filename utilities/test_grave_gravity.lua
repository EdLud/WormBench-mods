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
}
assert(loadfile(root .. "features/grave_gravity.lua", "t", env))()()

-- A grave that counts writes, its normal_gravity as the engine reads it.
local function grave(normal)
  local writes = 0
  return setmetatable({}, {
    __index = function(_, key) assert(key == "normal_gravity", key) return normal end,
    __newindex = function(_, key, v)
      assert(key == "normal_gravity" and v == true, key)
      normal, writes = v, writes + 1
    end,
  }), function() return writes end
end

local floating, writes = grave(false)
for _ = 1, 3 do move(floating) end
assert(floating.normal_gravity and writes() == 1, "set once, before its first step")

local falling, untouched = grave(true)
move(falling)
assert(untouched() == 0, "a grave on normal gravity is left alone")
print("Grave gravity: graves fall by normal gravity: PASS")
