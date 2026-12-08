-- From the repository root: lua mods/utilities/test_worm_glow.lua
local path = "mods/utilities/features/worm_glow.lua"

local function run(pad, light)
  local hooks, worms, loaded, lights = {}, {}, nil, {}
  local env = setmetatable({ wa = {
    on = setmetatable({}, { __index = function(_, name)
      assert(name == "draw", name)
      return function(fn) hooks[name] = fn end
    end }),
    assets = { load = function(spec) loaded = spec end },
    worms = { all = function() return worms end },
    fog = { light = function(spec)
      local l = { spec = spec, x = spec.x, y = spec.y }
      function l:move(x, y) self.x, self.y = x, y end
      function l:remove() self.removed = true end
      lights[#lights + 1] = l
      return l
    end },
    sorted = function(t)
      local keys = {}
      for k in pairs(t) do keys[#keys + 1] = k end
      table.sort(keys)
      return keys
    end,
  } }, { __index = _G })
  local install = assert(loadfile(path, "t", env))()
  local options = { strength = 40, radius = 5, pad = pad or 0, gain = 250, red = 255, green = 128, blue = 0,
    poison_green = true, poison_light = light or 0 }
  install({ option = function(key) return assert(options[key] ~= nil and options[key], key) end })
  return { hooks = hooks, worms = worms, loaded = loaded, lights = lights }
end

-- WA's poses loaded with the match, and the glow's shape: pad 0 leaves it
-- to the engine (twice the radius and one).
local on = run()
assert(on.loaded.wa_sprites[1] == "worm")
local shape = on.loaded.worm_glow
assert(shape.radius == 5 and shape.pad == nil and shape.gain == 2.5)
assert(run(9).loaded.worm_glow.pad == 9)

-- Every untinted worm glows white; a pack's own tint is kept.
local plain, zombie = { id = 1 }, { id = 2, tint = 0x60FF60 }
on.worms[1], on.worms[2] = plain, zombie
on.hooks.draw()
assert(plain.tint.color == 0xFFFFFF and plain.tint.glow == 0.4)
assert(plain.tint.glow_color == 0xFF8000, "the glow in the options' colour, the body WA's")
assert(zombie.tint == 0x60FF60, "a pack's own tint is kept")
-- Cleared by its pack, the worm glows again.
zombie.tint = nil
on.hooks.draw()
assert(zombie.tint.glow == 0.4)

-- Poisoned, the glow turns green and back once the poison's gone; a pack's tint stays.
plain.poisoned = true
on.hooks.draw()
assert(plain.tint.glow_color == 0x60FF60 and plain.tint.color == 0xFFFFFF and plain.tint.glow == 0.4)
plain.poisoned = false
on.hooks.draw()
assert(plain.tint.glow_color == 0xFF8000)
zombie.tint, zombie.poisoned = 0x60FF60, true
on.hooks.draw()
assert(zombie.tint == 0x60FF60, "a pack's own tint is kept while poisoned")
assert(#on.lights == 0, "no light unless asked for")

-- The green light: made when the worm is poisoned, following it, gone with the poison.
local lit = run(0, 80)
local worm = { id = 7, x = 100, y = 200, poisoned = true }
lit.worms[1] = worm
lit.hooks.draw()
local light = assert(lit.lights[1])
assert(light.spec.circle == 80 and light.spec.color == 0x90FF90 and light.spec.without_fog)
worm.x = 130
lit.hooks.draw()
assert(light.x == 130 and #lit.lights == 1)
worm.poisoned = false
lit.hooks.draw()
assert(light.removed)
print("worm glow: ok")
