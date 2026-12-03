-- Maps may deal: a map's deal (wa.map.deal) gives every team its weapons at the start of the match.
-- "replace" starts every other placed weapon at 0; "add" adds to what the profile gives.

return {
  install = function(ctx)
    local deal = wa.map.deal()
    if not deal then return end
    local placed = wa.sorted(ctx.weapons)
    for _, id in ipairs(wa.sorted(deal.weapons)) do
      if not ctx.weapons[id] then
        wa.log("Maps may deal: the map deals " .. id .. ", which this profile doesn't place; left out")
      end
    end

    local dealt = false
    wa.on.turn_start(function()
      if dealt then return end
      dealt = true
      -- One worm of each ammo row: ammo belongs to the row, not the worm.
      local rows = {}
      for _, worm in ipairs(wa.worms.all()) do
        if rows[worm.ammo_group] == nil then rows[worm.ammo_group] = worm end
      end
      for _, row in ipairs(wa.sorted(rows)) do
        local worm = rows[row]
        for _, id in ipairs(placed) do
          local n = deal.weapons[id]
          if n == nil then
            if deal.mode == "replace" then worm:ammo(id, { set = 0 }) end
          elseif deal.mode == "add" then
            local have = worm:ammo(id)
            if n < 0 then
              worm:ammo(id, { set = -1 })
            elseif have >= 0 then
              worm:ammo(id, { set = have + n })
            end
          else
            worm:ammo(id, { set = n })
          end
        end
      end
    end)
  end,
}
