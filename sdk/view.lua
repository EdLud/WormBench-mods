-- This machine's camera as a world box, for draw code that skips what's off
-- screen. Draw and HUD callbacks only: every peer's view differs.

local view = {}

-- left, top, right, bottom of what the screen shows, grown by `margin` world
-- pixels on every side; nil before the first frame or on a DLL without
-- wa.world.view, where the caller draws everything.
function view.box(margin)
  local v = wa.world.view and wa.world.view()
  if not v or v.w <= 0 or v.h <= 0 then return nil end
  local zoom = v.zoom > 0 and v.zoom or 1
  local hw, hh = v.w / zoom / 2 + margin, v.h / zoom / 2 + margin
  return v.cx - hw, v.cy - hh, v.cx + hw, v.cy + hh
end

return view
