-- For pack tests: `wa.on.draw` handlers kept and `wa.draw.quad` captured,
-- with `wa.draw.brush` over it (brush_mock.lua). Returns `drawn()`, which
-- runs the handlers as one rendered frame and returns the quads drawn, each
-- with `mirrored` (its corners run the other way round, as an actor with
-- facing -1 is drawn) and `angle` (degrees clockwise, 0..360, as an actor's
-- `gfx` angle). Call after `wa` is set up:
--   local drawn = dofile(root .. "../tests/draw_mock.lua")(wa, root)
return function(wa, root)
  local handlers, quads = {}, {}
  wa.on = wa.on or {}
  wa.on.draw = function(f) handlers[#handlers + 1] = f end
  wa.draw = wa.draw or {}
  wa.draw.quad = function(q)
    local p1, p2, p4 = q.points[1], q.points[2], q.points[4]
    local ax, ay, dx, dy = p2[1] - p1[1], p2[2] - p1[2], p4[1] - p1[1], p4[2] - p1[2]
    q.mirrored = ax * dy - ay * dx < 0
    q.angle = (math.deg(math.atan(dy, dx)) - 90) % 360
    quads[#quads + 1] = q
  end
  dofile(root .. "../tests/brush_mock.lua")(wa)
  return function()
    quads = {}
    for _, f in ipairs(handlers) do f() end
    return quads
  end
end
