-- Hazardous Sentries: neutral sentries and turrets placed on the map at the start of each round.

-- The kind of the next hazard, by the shares: drawn only when more than one has a share.
local function next_hazard(hazards, total)
  if #hazards == 1 then return hazards[1] end
  local r = wa.random(1, total)
  for _, h in ipairs(hazards) do
    if r <= h.upto then return h end
  end
end

return {
  install = function(ctx)
    local loader = require("components/loader")
    local index = require("weapons/index")
    local kinds = require("lib/hazard_kinds")
    local density = ctx.option("density")
    local wanted = {}
    for _, kind in ipairs(kinds.LIST) do
      if density > 0 and ctx.option(kind.key) > 0 then
        wanted[#wanted + 1] = kind
        loader.also(index[kind.id])
      end
    end
    loader.load(loader.place(ctx))
    if #wanted == 0 then return end

    local spot = require("lib/hazard_spot")
    local hazards, total = {}, 0
    for _, kind in ipairs(wanted) do
      kinds.load_assets(kind, ctx.weapons[kind.id])
      local t = kinds.build(kind, ctx.option, "Hazardous Sentries")
      total = total + ctx.option(kind.key)
      hazards[#hazards + 1] = { t = t, kind = kind, upto = total }
    end

    local placed = false
    wa.on.turn_start(function()
      if placed then return end
      placed = true
      local ground = spot.ground()
      local clear = require("wf-lib/map_clear").zones("sentries")
      if #clear > 0 then ground = spot.outside(ground, clear) end
      local count = spot.count(density)
      local taken = {}
      local middle = wa.world.size().w / 2
      local made = 0
      while made < count do
        local h = next_hazard(hazards, total)
        local x, y = spot.find(ground, taken)
        if not x then break end
        h.t.spawn_neutral(x, y, x < middle and 1 or -1, true) -- facing the middle of the map
        made = made + 1
      end
      if made < count then
        wa.log(string.format("Hazardous Sentries: room for %d of %d", made, count))
      end
    end)
  end,
}
