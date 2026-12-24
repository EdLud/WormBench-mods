-- Let each zero-HP victim die without waiting for the battlefield.

local ok_mr, map_respawns = pcall(require, "features/respawn_points")
if not ok_mr then map_respawns = nil end

return function(mode)
  local in_flight = mode == "in_flight"
  wa.on.worm_message(function(worm)
    if not worm.turn and worm.hp == 0 then
      if map_respawns and map_respawns.manages(worm) then return end
      if not (in_flight and worm:die()) then
        worm:die{ settled = true }
      end
    end
  end, { msgs = { wa.msg.FRAME_FINISH } })
end
