-- Source coalition colours.

local colours = {0xE62828, 0x0087E6, 0x63E63C, 0xE6E653, 0xAD45E6, 0x3EE6E6}
local M = {}

function M.colour(worm)
  return colours[(worm.alliance or 0) + 1] or 0xFFFFFF
end

-- A circle of light seen by its owner's side; `extra` adds keys (a free
-- light's place and owner).
function M.spec(radius, terrain_blocking, extra)
  local spec = {
    circle = radius,
    cone = {length = 0},
    shadow_cast = terrain_blocking ~= false,
    seen_by = "owner",
    discover = false,
  }
  for k, v in pairs(extra or {}) do spec[k] = v end
  return spec
end

function M.attach(actor, radius, terrain_blocking)
  actor.light = M.spec(radius, terrain_blocking)
end

return M
