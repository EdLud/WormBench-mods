-- Live HP, originally by reddaz.

local ok_mr, map_respawns = pcall(require, "features/respawn_points")
if not ok_mr then map_respawns = nil end

local function can_show(worm)
  local ok, show = pcall(function() return worm.show_health end)
  return ok and show ~= nil
end

wa.on.hurt(function(hit)
  if hit.phase ~= "post" or hit.lost <= 0 then return end
  local worm = hit.worm
  if worm.turn or worm.hp < 0 then return end
  if map_respawns and (map_respawns.is_ghost(worm) or (worm.hp == 0 and map_respawns.manages(worm))) then
    return
  end
  if worm.hp == 0 and can_show(worm) then
    worm:show_health()
  else
    worm:commit_health()
  end
end)
