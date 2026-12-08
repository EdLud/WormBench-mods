-- Grave gravity: graves are pulled down by a share of the match's gravity, on top of what WA gives them.
--
-- RubberWorm gravity takes WA's gravity off graves. At strength 0 a grave keeps the speed it had, drifting up or
-- down until bounces slow it under WA's 0.4 px/frame cutoff, and the turn waits for it the whole time.
--
-- A moving grave gets the pull each frame. A still one gets one nudge down: if WA leaves it where it was, land or
-- an object holds it, and it gets no more pull until something moves it. A grave pulled for GIVE_UP frames without
-- coming to rest gets no more either, so one bouncing in place can't keep the turn waiting.

local GIVE_UP = 250 -- frames

return function(pct)
  local share = pct / 100
  local pulled, nudged = {}, {}
  wa.on.body_move(function(grave)
    local id, x, y = grave.id, grave.x, grave.y
    local still = grave.vx == 0 and grave.vy == 0
    local at = nudged[id]
    if still and at and at.x == x and at.y == y then
      pulled[id] = nil
      return
    end
    nudged[id] = nil
    local frames = (pulled[id] or 0) + 1
    pulled[id] = frames
    if frames > GIVE_UP then return end
    local pull = wa.world.gravity() * share
    if still then
      -- WA steps no body it counts as settled; a warp makes it move again.
      nudged[id] = { x = x, y = y }
      grave:warp{ x = x, y = y, vy = pull }
    else
      grave.vy = grave.vy + pull
    end
  end, { kinds = { "grave" } })
end
