-- Tetris Builder: draws Tetris pieces into the land, one a click: 1 to 7 choose one, Left and Right turn it.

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
local CANT_FIRE = 120 -- the stock sound for a refused shot
local ON_TOOL = { roping = true, bungee = true, parachuting = true, jetpacking = true }
-- On its feet, between clicks included: here Left and Right turn the piece, and the worm stays where it is.
local BUILDING = { standing = true, walking = true, ready = true, prefiring = true, firing = true, fired = true }
local GHOST = 0xFF505050 -- the piece at the cursor, added to what's behind it

-- This turn's: the piece chosen, the way round it is, and whether the theme has played.
local piece, way, theme_played = PIECES[1], 1, false
local aim -- { x, y, left, right }: the cursor and the piece's room, nil while the weapon isn't out
local placed = 0 -- the last shot of this use that has its piece
local left_held, right_held = true, true -- a key held as the weapon comes out is no press

local function reset()
  piece, way, theme_played, aim = PIECES[1], 1, false, nil
  placed, left_held, right_held = 0, true, true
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
  local p, worm = piece[way], ev.worm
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

-- The click never reaches WA (eat_fire), which hides its cursor. The piece lands at once; the shot goes on
-- to WA without its wind-up, so WA still counts the shots, takes the ammo and ends the turn.
local function click(ev)
  local worm = ev.worm
  if not worm.turn or worm.hp <= 0 or worm.weapon ~= ID then return end
  if ON_TOOL[worm.state] then wa.sound.play(worm, CANT_FIRE) return end
  if worm.state ~= "ready" then return end
  worm:input{ click = { x = ev.x // 1, y = ev.y // 1 }, fire = "press" }
  if worm.state ~= "prefiring" then return end
  worm.windup, placed = 0, worm.shots_used
  place(ev)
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
  eat_fire = true,
  on_click = click,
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
    if not out(worm) then aim, left_held, right_held = nil, true, true; return end
    if worm.state == "ready" then
      placed = 0
    elseif worm.state == "prefiring" and worm.shots_used ~= placed then
      -- Another add-on's shot (CPU teams), sent to the worm past the click.
      worm.windup, placed = 0, worm.shots_used
      local at = worm.target
      if at then place{ worm = worm, x = at.x, y = at.y } end
    end
    if keys then
      for _, p in ipairs(PIECES) do
        if keys.pressed_now(p.key) then
          piece, way = p, 1
          wa.sound.play(worm, PICK)
          break
        end
      end
    end
    local held = wa.world.keys()
    local building = BUILDING[worm.state]
    local turn = (held.right and not right_held and 1 or 0) - (held.left and not left_held and 1 or 0)
    left_held, right_held = held.left, held.right
    if building and (held.left or held.right) then worm:clear_keys() end -- before WA walks the worm
    if building and turn ~= 0 and piece.ways > 1 then
      way = (way - 1 + turn) % piece.ways + 1
      wa.sound.play(worm, PICK)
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
    return "Piece: " .. piece.name .. (keys and "\n1 to 7: choose a piece" or "") .. "\nLeft and Right: turn it"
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
