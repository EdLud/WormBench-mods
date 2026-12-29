-- Tetris Builder: draws Tetris pieces into the land, one a click: 1 to 7 choose one, Shift turns it.

local room = require("lib/make_room")
local rules = require("lib/builder_rules")
local weapon = {}
local ID = "px.tetris_builder"
local ART = "sprites/tetris_builder/"
local SOUNDS = "sounds/tetris_builder/"

-- In the keys' order, 1 to 7: the size in pixels as a piece comes up, and the ways round that differ.
local PIECES = {
  { name = "I", w = 60, h = 240, ways = 2 },
  { name = "J", w = 120, h = 180, ways = 4 },
  { name = "L", w = 120, h = 180, ways = 4 },
  { name = "O", w = 120, h = 120, ways = 1 },
  { name = "S", w = 180, h = 120, ways = 2 },
  { name = "T", w = 180, h = 120, ways = 4 },
  { name = "Z", w = 180, h = 120, ways = 2 },
}
local TURN = "shift"

-- Each piece's ways round, clockwise: { sheet, w, h }.
local sheets = {}
for i, p in ipairs(PIECES) do
  p.key = tostring(i)
  for turn = 0, p.ways - 1 do
    local lying = turn % 2 == 1
    p[turn + 1] = {
      sheet = ART .. p.name:lower() .. "_" .. turn .. ".png",
      w = lying and p.h or p.w, h = lying and p.w or p.h,
    }
    sheets[#sheets + 1] = p[turn + 1].sheet
  end
end

local LANDED = { SOUNDS .. "landed_1.wav", SOUNDS .. "landed_2.wav" }
local THEME = SOUNDS .. "theme.wav"
local PICK = 92 -- a stock sound
local PIECE_MS = 10000 -- the turn clock after each piece
local GHOST = 0xFF505050 -- the piece at the cursor, added to what's behind it

-- This turn's: the piece chosen, the way round it is, and whether the theme has played.
local piece, way, theme_played = PIECES[1], 1, false
local aim -- { x, y, left, right }: the cursor and the piece's room, nil while the weapon isn't out
-- WA fires a while after the click it counts: `clicked` is the piece as it was at that click, so choosing
-- the next one meanwhile doesn't change it.
local clicked, clicks = nil, 0

local function reset()
  piece, way, theme_played, aim = PIECES[1], 1, false, nil
  clicked, clicks = nil, 0
end

-- Where a worm may build: the whole map, or its own half (lib/builder_rules).
local function room_of(worm)
  local w = wa.world.size().w // 1
  if not rules.own_half then return 0, w end
  if worm.x < w / 2 then return 0, w // 2 end
  return w // 2, w
end

-- The piece's middle for a cursor at x, y: the whole piece stays on the map, between left and right.
local function on_map(p, x, y, left, right)
  local h = wa.world.size().h // 1
  x = math.max(math.min(x // 1, right - p.w // 2), left + p.w // 2)
  y = math.max(math.min(y // 1, h - p.h // 2), p.h // 2)
  return x, y
end

local function place(ev)
  local p, worm = clicked or piece[way], ev.worm
  clicked = nil
  local x, y = on_map(p, ev.x, ev.y, room_of(worm))
  local covered = room.covered(x, y, p.w // 2, p.h // 2, true)
  wa.land.stamp{ sprite = p.sheet, frame = 0, x = x, y = y, true_colour = true }
  room.clear_shafts(covered)
  wa.sound.play(worm, LANDED[wa.random(1, 2)])
  if not theme_played then
    theme_played = true
    wa.sound.play(worm, THEME)
  end
  wa.world.set_turn_clock(PIECE_MS)
end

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
  sprites = sheets,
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
    keys.watch(TURN)
  end

  local function out(worm) return worm.turn and worm.hp > 0 and worm.weapon == ID end

  wa.on.worm_message(function(worm)
    if not worm.turn then return end
    if not out(worm) then aim = nil; return end
    local used = worm.shots_used or 0
    if used > clicks then clicked = piece[way] end
    clicks = used
    if keys then
      for _, p in ipairs(PIECES) do
        if keys.pressed_now(p.key) then
          piece, way = p, 1
          wa.sound.play(worm, PICK)
          break
        end
      end
      if keys.pressed_now(TURN) and piece.ways > 1 then
        way = way % piece.ways + 1
        wa.sound.play(worm, PICK)
      end
    end
    -- A rule set's own number of pieces, before the use's first click.
    if rules.pieces and worm.shots_used == 0 and worm.shots ~= rules.pieces then worm.shots = rules.pieces end
    local at = wa.world.pointer()
    local left, right = room_of(worm)
    aim = { x = at.x, y = at.y, left = left, right = right }
  end, { msgs = { wa.msg.FRAME_FINISH } })
  wa.on.turn_start(reset)
  wa.on.turn_end(reset)

  require("lib/weapon_hint").register(ID, function()
    return "Piece: " .. piece.name .. (keys and "\n1 to 7: choose a piece\nShift: turn it" or "")
  end)

  local brushes = {}
  for _, sheet in ipairs(sheets) do
    brushes[sheet] = wa.draw.brush{ sprite = sheet, blend = "add", color = GHOST, depth = wa.depth.FRONT - 1 }
  end
  wa.on.draw(function()
    if not aim then return end
    local p = piece[way]
    local x, y = on_map(p, aim.x, aim.y, aim.left, aim.right)
    brushes[p.sheet]:box(x, y, p.w, p.h)
  end)
end

return weapon
