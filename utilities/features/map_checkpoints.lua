-- Checkpoints: the gates a map's layer places (core.checkpoint), their respawn zones (core.respawn_zone) and the
-- zones that send a worm back (core.back_to_checkpoint), features/checkpoints.lua's.

return {
  install = function()
    require("features/checkpoints").install(wa.map.objects("core.checkpoint"), wa.map.objects("core.respawn_zone"),
      wa.map.objects("core.back_to_checkpoint"))
  end,
}
