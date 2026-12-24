-- Panel highlight: a small green square in the corner of each weapon on the panel
-- that doesn't end the turn, and a key above the panel, both fading in as it opens.

local GREEN = 0x00FF00
local FADE = 0.25 -- seconds
local MARK = 6 -- the green square, pixels
local EDGE = 1 -- the black round it, pixels
local KEY_ROW = 18 -- the key text's top, pixels above the panel
local KEY_DROP = 4 -- centres the key's square on its text, pixels
local KEY_TEXT = " = sdet"

local continues = {} -- [weapon id] = true when using it doesn't end the turn

local function keeps_turn(id)
  local known = continues[id]
  if known == nil then
    local ok, data = pcall(wa.weapons.data, id)
    if not (ok and data and data.handling) then return false end
    local ends = data.handling.ends_turn
    known = ends == false or ends == 0
    continues[id] = known
  end
  return known
end

-- The green square with its top left at x, y, on black.
local function mark(x, y, alpha)
  local solid = math.floor(alpha * 255) * 0x1000000
  local back = MARK + 2 * EDGE
  wa.hud.rect{ x = x - EDGE, y = y - EDGE, w = back, h = back, color = solid }
  wa.hud.rect{ x = x, y = y, w = MARK, h = MARK, color = solid + GREEN }
end

return function()
  if not wa.panel.stock then
    wa.log("panel highlight: this WormBench has no wa.panel.stock; off")
    return
  end
  wa.on.hud(function()
    local panel = wa.panel.stock()
    if not panel then return end
    local alpha = math.min(1, panel.opened / FADE)
    local left
    for _, cell in ipairs(panel.cells) do
      if not left or cell.x < left then left = cell.x end
      if keeps_turn(cell.weapon) then
        local corner = cell.size - MARK
        mark(cell.x + corner, cell.y + corner, alpha)
      end
    end
    if not left then return end
    local top = panel.y - KEY_ROW
    mark(left, top + KEY_DROP, alpha)
    wa.hud.text{ text = KEY_TEXT, x = left + MARK + 2, y = top, alpha = alpha }
  end)
end
