local ACTORS = {
  require("lib/goodshet_map/battering_ram_actor"),
}

return {
  install = function(ctx)
    for _, mod in ipairs(ACTORS) do
      mod.install(ctx)
    end
  end,
}
