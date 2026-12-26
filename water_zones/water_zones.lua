-- Water Zones add-on: places map-authored water.zone objects and optionally
-- auto-fills natural basins with worm-safe water ponds at match start.

local runtime = require("lib/fluid_runtime")

return {
  install = function(ctx)
    local zones = wa.map and wa.map.objects("water.zone") or {}
    runtime.ensure_installed({
      zones = zones,
      auto_fill = ctx.option("auto_fill"),
      drain_speed = ctx.option("drain_speed"),
    })
  end,
}
