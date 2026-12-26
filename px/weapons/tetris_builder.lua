-- Tetris Builder: draws Tetris pieces into the land, one a click, chosen with 1 to 0.

local room = require("lib/make_room")
local weapon = {}
local ID = "px.tetris_builder"
local ART = "sprites/tetris_builder/"
local SOUNDS = "sounds/tetris_builder/"

-- In the keys' order, 1 to 0, with each sheet's size in pixels.
local PIECES = {
  { key = "1", name = "I", sheet = ART .. "i.png", w = 60, h = 240 },
  { key = "2", name = "J", sheet = ART .. "j.png", w = 120, h = 180 },
  { key = "3", name = "J", sheet = ART .. "j2.png", w = 180, h = 120 },
  { key = "4", name = "L", sheet = ART .. "l2.png", w = 120, h = 180 },
  { key = "5", name = "L", sheet = ART .. "l.png", w = 180, h = 120 },
  { key = "6", name = "O", sheet = ART .. "o.png", w = 120, h = 120 },
  { key = "7", name = "Z", sheet = ART .. "z.png", w = 180, h = 120 },
  { key = "8", name = "T", sheet = ART .. "t.png", w = 180, h = 120 },
  { key = "9", name = "T", sheet = ART .. "t2.png", w = 180, h = 120 },
  { key = "0", name = "S", sheet = ART .. "s.png", w = 180, h = 120 },
}
local PIXEL, WORM_BOX = ART .. "pixel.png", ART .. "worm_box.png" -- cuts only
local LANDED = { SOUNDS .. "landed_1.wav", SOUNDS .. "landed_2.wav" }
local THEME = SOUNDS .. "theme.wav"
local PICK = 92 -- a stock sound
local PIECE_MS = 10000 -- the turn clock after each piece
local GHOST = 0xFF505050 -- the piece at the cursor, added to what's behind it

local piece, theme_played = PIECES[1], false -- this turn's
local aim -- { x, y }: where the piece at the cursor is, nil while the weapon isn't out

local function reset()
  piece, theme_played, aim = PIECES[1], false, nil
end

-- The piece's middle for a cursor at x, y: the whole piece stays on the map.
local function on_map(p, x, y)
  local size = wa.world.size()
  x = math.max(math.min(x // 1, size.w // 1 - p.w // 2), p.w // 2)
  y = math.max(math.min(y // 1, size.h // 1 - p.h // 2), p.h // 2)
  return x, y
end

local function place(ev)
  local p, worm = piece, ev.worm
  local x, y = on_map(p, ev.x, ev.y)
  local covered = room.covered(x, y, p.w // 2, p.h // 2)
  wa.land.stamp{ sprite = p.sheet, frame = 0, x = x, y = y, true_colour = true }
  room.clear(covered, PIXEL, WORM_BOX)
  wa.sound.play(worm, LANDED[wa.random(1, 2)])
  if not theme_played then
    theme_played = true
    wa.sound.play(worm, THEME)
  end
  wa.world.set_turn_clock(PIECE_MS)
end

local sprites = { PIXEL, WORM_BOX }
for _, p in ipairs(PIECES) do sprites[#sprites + 1] = p.sheet end

weapon.definition = {
  wep = "weps/tetris_builder.wep",
  name = "Tetris Builder",
  panel_icon = ART .. "icon.png",
  handling = {
    shots = 4,
    ends_turn = true,
    remember_selection = true,
    retreat = 5000,
  },
  sprites = sprites,
  sounds = { LANDED[1], LANDED[2], THEME },
  params = { gpu_prefix = ART },
  on_select = { cursor = true },
  on_click = place,
  click_finish = false, -- WA ends the use itself after its last shot
}

weapon.defaults = {
  mid_air = false,
}

function weapon.setup()
  reset()
  -- The 1.0.0 DLL has no key watching: only the first piece there.
  local keys = wa.keys
  if keys then
    for _, p in ipairs(PIECES) do keys.watch(p.key) end
  end

  local function out(worm) return worm.turn and worm.hp > 0 and worm.weapon == ID end

  wa.on.worm_message(function(worm)
    if not worm.turn then return end
    if not out(worm) then aim = nil; return end
    if keys then
      for _, p in ipairs(PIECES) do
        if keys.pressed_now(p.key) then
          piece = p
          wa.sound.play(worm, PICK)
          break
        end
      end
    end
    local at = wa.world.pointer()
    aim = { x = at.x, y = at.y }
  end, { msgs = { wa.msg.FRAME_FINISH } })
  wa.on.turn_start(reset)
  wa.on.turn_end(reset)

  require("lib/weapon_hint").register(ID, function()
    return "Piece: " .. piece.name .. (keys and "\n1 to 0: choose a piece" or "")
  end)

  local brushes = {}
  for _, p in ipairs(PIECES) do
    brushes[p] = wa.draw.brush{ sprite = p.sheet, blend = "add", color = GHOST, depth = wa.depth.FRONT - 1 }
  end
  wa.on.draw(function()
    if not aim then return end
    local x, y = on_map(piece, aim.x, aim.y)
    brushes[piece]:box(x, y, piece.w, piece.h)
  end)
end

return weapon
