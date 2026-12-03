-- Map saws: the teamless saws a map's layer places (wa.map), as Random saws seeds its own.

local saw = require("lib/saw")

return {
  install = function(ctx)
    local saws = wa.map.objects("px.saw")
    if #saws == 0 then return end
    saw.install(ctx)
    local placed = false
    wa.on.turn_start(function()
      if placed then return end
      placed = true
      for _, o in ipairs(saws) do
        local made = saw.spawn{
          x = o.x, y = o.y, size = o.params.size / 100, team = nil,
          depth = o.params.behind and wa.depth.BEHIND_TERRAIN + 2 or wa.depth.OBJECTS + 1,
          electric = o.params.electric,
        }
        if not made then wa.log("Map saws: " .. o.name .. " at " .. o.x .. ", " .. o.y .. " wasn't placed") end
      end
    end)
  end,
}
