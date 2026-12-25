-- rider_art.lua: art drawn over a worm or a shot from wa.on.draw, not as an actor.

local M = {}

local sized
-- Whether brushes take `glow` and know their sheet's size (`brush.width`,
-- `brush.height`): both came with the DLL after 1.0.0.
function M.sized()
  if sized == nil then
    sized = pcall(wa.draw.brush, { sprite = "grenade", glow = true })
  end
  return sized
end

local tint_ok
-- Whether brushes and quads accept `tint = true` and actor/object `visibility`.
function M.supports_tint()
  if tint_ok == nil then
    tint_ok = wa.draw and wa.draw.brush and pcall(wa.draw.brush, { sprite = "grenade", tint = true }) or false
  end
  return tint_ok
end

-- A brush whose draws glow as their worm's tint does, where the DLL has
-- `glow` (after 1.0.0); a plain brush on 1.0.0.
function M.brush(spec)
  spec.glow = true
  local ok, brush = pcall(wa.draw.brush, spec)
  if ok then return brush end
  spec.glow = nil
  return wa.draw.brush(spec)
end

-- A brush whose draws inherit full `.tint` (rgb/smooth_add/light/glow) from
-- their `visibility` entity, where the DLL supports `tint`; plain otherwise.
function M.tint_brush(spec)
  if M.supports_tint() then
    spec.tint = true
    local ok, brush = pcall(wa.draw.brush, spec)
    if ok then return brush end
    spec.tint = nil
  end
  return wa.draw.brush(spec)
end

local quad = {}

-- One frame of `brush`, a `w` x `h` cell centred on (x, y), turned `angle`
-- radians clockwise and, with `mirror`, mirrored in place (as an actor with
-- facing -1 is). Hidden and ghosted with `worm` (nil: by no worm), and
-- glowing with it when the brush does. `color` tints it (default white).
function M.draw(brush, worm, x, y, w, h, frame, angle, mirror, color)
  local l, t = (mirror and -w or w) / 2, h / 2
  local c, s = 1, 0
  if angle and angle ~= 0 then c, s = math.cos(angle), math.sin(angle) end
  quad[1], quad[2] = x - l * c + t * s, y - l * s - t * c
  quad[3], quad[4] = x + l * c + t * s, y + l * s - t * c
  quad[5], quad[6] = x + l * c - t * s, y + l * s + t * c
  quad[7], quad[8] = x - l * c - t * s, y - l * s + t * c
  quad[9], quad[10] = frame or 0, color or 0xFFFFFFFF
  brush:quads(quad, 1, worm)
end

return M
