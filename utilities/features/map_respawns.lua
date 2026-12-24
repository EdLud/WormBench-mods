-- Respawn points: the areas a map's layer places (core.respawn_point), features/respawn_points.lua's.

return {
  install = function(ctx)
    return require("features/respawn_points").install(ctx)
  end,
}
