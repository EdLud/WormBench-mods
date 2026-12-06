-- Checkpoints: the gates a map's layer places (core.checkpoint) and their respawn zones (core.respawn_zone),
-- features/checkpoints.lua's.

return {
  install = function()
    require("features/checkpoints").install(wa.map.objects("core.checkpoint"), wa.map.objects("core.respawn_zone"))
  end,
}
