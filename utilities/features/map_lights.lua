-- Map lights: the lights and dark spots a map's layer places (wa.map).
-- A light shows in the fog of war. A round dark spot darkens its circle through the fog renderer, with or
-- without fog; a rectangle or outline (wf-lib/map_shapes) is drawn dark over its area, worms included.

local shapes = require("wf-lib/map_shapes")

return {
  install = function(ctx)
    local lights, darks = wa.map.objects("core.light"), wa.map.objects("core.darkness")
    if #lights + #darks == 0 then return end
    local drawn = {} -- the dark spots that aren't circles: { shape, colour }
    for _, o in ipairs(darks) do
      local s = shapes.of(o, "circle")
      if s.kind ~= "circle" then drawn[#drawn + 1] = { shape = s, colour = o.params.strength << 24 } end
    end
    if #drawn > 0 then
      shapes.load_art()
      local paint
      wa.on.draw(function()
        paint = paint or shapes.painter(wa.depth.FRONT)
        for _, d in ipairs(drawn) do paint(d.shape, d.colour) end
      end)
    end

    local made = false
    wa.on.turn_start(function()
      if made then return end
      made = true
      for _, o in ipairs(lights) do
        wa.fog.light({ x = o.x, y = o.y, circle = o.params.radius, seen_by = "everyone", discover = false })
      end
      for _, o in ipairs(darks) do
        if shapes.of(o, "circle").kind == "circle" then
          wa.fog.light({ x = o.x, y = o.y, mode = "dark", circle = o.params.radius, strength = o.params.strength,
            seen_by = "everyone", without_fog = true })
        end
      end
    end)
  end,
}
