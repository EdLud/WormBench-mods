-- Object clearers: the areas a map's layer keeps clear of hazards (core.object_clearer), features/clearers.lua's.

return {
  install = function()
    require("features/clearers").install()
  end,
}
