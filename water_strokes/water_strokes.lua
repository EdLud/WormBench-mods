-- Water Strokes add-on (WormForge 1.1.0 compatible): places map-authored
-- water zones and optionally auto-fills natural basins with worm-safe ponds.

local runtime = require("lib/fluid_runtime")

return {
  install = function(ctx)
    local zones = {}
    if wa.map and wa.map.objects then
      local stroke_zones = wa.map.objects("water.stroke_zone") or {}
      for i = 1, #stroke_zones do
        zones[#zones + 1] = stroke_zones[i]
      end
      local legacy_zones = wa.map.objects("water.zone") or {}
      for i = 1, #legacy_zones do
        zones[#zones + 1] = legacy_zones[i]
      end
    end
    runtime.ensure_installed({
      zones = zones,
      auto_fill = ctx.option("auto_fill"),
      drain_speed = ctx.option("drain_speed"),
    })
  end,
}
