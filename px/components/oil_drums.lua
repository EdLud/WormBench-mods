-- Project X oil drums: Project X's special oil drums, plus the Black Hole and
-- Bee drums, dealt to the map's drums by each kind's share.

return {
  install = function(ctx)
    local loader = require("components/loader")
    loader.also("lib/electrical")
    loader.also("weapons/nuke_rocket")
    loader.load(loader.place(ctx))
    local drums = require("lib/oil_drums")
    drums.load_assets()
    local shares = {}
    for _, kind in ipairs(drums.DEAL) do shares[kind] = ctx.option(kind .. "_share") end
    drums.install({ deal = true, shares = shares })
  end,
}
