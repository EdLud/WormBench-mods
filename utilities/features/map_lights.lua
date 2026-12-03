-- Map lights: the lights and dark spots a map's layer places (wa.map), drawn by the fog renderer.
-- A light shows in the fog of war; a dark spot darkens its circle with or without fog.

return {
  install = function(ctx)
    local lights, darks = wa.map.objects("core.light"), wa.map.objects("core.darkness")
    if #lights + #darks == 0 then return end
    local made = false
    wa.on.turn_start(function()
      if made then return end
      made = true
      for _, o in ipairs(lights) do
        wa.fog.light({ x = o.x, y = o.y, circle = o.params.radius, seen_by = "everyone", discover = false })
      end
      for _, o in ipairs(darks) do
        wa.fog.light({ x = o.x, y = o.y, mode = "dark", circle = o.params.radius, strength = o.params.strength,
          seen_by = "everyone", without_fog = true })
      end
    end)
  end,
}
