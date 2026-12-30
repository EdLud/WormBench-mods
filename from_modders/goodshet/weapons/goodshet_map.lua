local ACTORS = {
  require("lib/goodshet_map/battering_ram_actor"),
  require("lib/goodshet_map/green_shell"),
}

return {
  install = function(ctx)
    for _, mod in ipairs(ACTORS) do
      mod.install(ctx)
    end
  end,
}
