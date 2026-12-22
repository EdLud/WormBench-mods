-- Grave gravity: graves fall by normal gravity whatever the scheme's RubberWorm gravity.

return function()
  wa.on.body_move(function(grave)
    if not grave.normal_gravity then grave.normal_gravity = true end
  end, { kinds = { "grave" } })
end
