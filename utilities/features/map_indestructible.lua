-- Indestructible zones: map land a map's layer keeps from being destroyed (core.indestructible_zone, wa.map).

local shapes = require("wf-lib/map_shapes")

return {
  install = function()
    local objects = wa.map.objects("core.indestructible_zone")
    if #objects == 0 then return end
    if not wa.land.set_indestructible then
      wa.log("Indestructible zones: this WormBench can't keep land from being destroyed; the zones do nothing")
      return
    end
    local covered = 0
    for _, o in ipairs(objects) do
      local s = shapes.of(o, "rectangle")
      local spec
      if s.kind == "circle" then
        spec = { shape = "circle", x = s.cx, y = s.cy, radius = s.r }
      elseif s.kind == "rect" then
        spec = { shape = "rectangle", x1 = s.x1, y1 = s.y1, x2 = s.x2, y2 = s.y2 }
      else
        spec = { shape = "outline", points = s.poly }
      end
      covered = covered + wa.land.set_indestructible(spec)
    end
    wa.log(("Indestructible zones: %d, covering %d pixels"):format(#objects, covered))
  end,
}
