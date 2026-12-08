-- Worm glow: a soft glow round every worm, green while it's poisoned.

local POISON_GLOW = 0x60FF60 -- Specialists' zombie green
local POISON_LIGHT = 0x90FF90 -- paler: a light multiplies what it falls on

return function(ctx)
  local pad = ctx.option("pad")
  wa.assets.load({
    wa_sprites = { "worm" },
    worm_glow = {
      radius = ctx.option("radius"),
      pad = pad > 0 and pad or nil,
      gain = ctx.option("gain") / 100,
    },
  })
  local colour = ctx.option("red") * 65536 + ctx.option("green") * 256 + ctx.option("blue")
  local strength = ctx.option("strength") / 100
  local tint = { color = 0xFFFFFF, glow = strength, glow_color = colour }
  local green = ctx.option("poison_green")
  local sick = green and { color = 0xFFFFFF, glow = strength, glow_color = POISON_GLOW } or tint
  local light_radius = ctx.option("poison_light")

  -- worm.poisoned needs a WormBench newer than 1.0.0.
  local can_read
  local function poisoned(worm)
    if can_read == nil then can_read = pcall(function() return worm.poisoned end) end
    return can_read and worm.poisoned
  end

  local set = {} -- worm id -> the glow colour this add-on gave it
  local lights = {} -- worm id -> { handle, x, y }
  wa.on.draw(function()
    local seen = {}
    for _, worm in ipairs(wa.worms.all()) do
      local id, sick_now = worm.id, poisoned(worm)
      local want = sick_now and sick or tint
      local now = worm.tint
      -- Another mod's tint is kept.
      local ours = set[id] ~= nil and type(now) == "table" and now.glow_color == set[id]
      if now == nil or (ours and set[id] ~= want.glow_color) then
        worm.tint = want
        set[id] = want.glow_color
      elseif not ours then
        set[id] = nil
      end
      if light_radius > 0 and sick_now then
        seen[id] = true
        local l = lights[id]
        if not l then
          lights[id] = { handle = wa.fog.light({ x = worm.x, y = worm.y, mode = "light", circle = light_radius,
            cone = { length = 0 }, shadow_cast = true, seen_by = "everyone", discover = false,
            color = POISON_LIGHT, without_fog = true }), x = worm.x, y = worm.y }
        elseif l.x ~= worm.x or l.y ~= worm.y then
          l.handle:move(worm.x, worm.y)
          l.x, l.y = worm.x, worm.y
        end
      end
    end
    for _, id in ipairs(wa.sorted(lights)) do
      if not seen[id] then
        lights[id].handle:remove()
        lights[id] = nil
      end
    end
  end)
end
