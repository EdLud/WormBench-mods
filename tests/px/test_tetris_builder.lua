-- lua mods/tests/px/test_tetris_builder.lua
-- Tetris Builder: the pieces and their keys, the ghost at the cursor, what a
-- click draws, and the room it leaves worms and objects.
local root = HIGHLANDER_ROOT or ((arg[0]:match("^(.*[/\\])") or "") .. "../../px/")
package.path = root .. "?.lua;" .. package.path

local function check(what, ok, detail)
  if not ok then error("FAIL: " .. what .. (detail ~= nil and ("   [" .. tostring(detail) .. "]") or ""), 2) end
  print("  ok   " .. what)
end

local ID = "px.tetris_builder"
local LEVEL = { w = 1920, h = 696 }
local handlers, drawn, hint, down, watched, sounds, clock, arrows, sent, worms, mines, crates, oil, land, cuts, stamps, cursor

local function key(x, y) return x * 10000 + y end

local function png_size(path)
  local f = assert(io.open(root .. path, "rb"), path)
  local w, h = string.unpack(">I4I4", f:read(24), 17)
  f:close()
  return w, h
end

local function near(list)
  return function(spec)
    local out = {}
    for _, o in ipairs(list) do
      local n = spec.near
      if (o.x - n[1]) ^ 2 + (o.y - n[2]) ^ 2 <= n[3] ^ 2 then out[#out + 1] = o end
    end
    return out
  end
end

local function rectangle(x, y, w, h, value)
  for px = x - w // 2, x - w // 2 + w - 1 do
    for py = y - h // 2, y - h // 2 + h - 1 do land[key(px, py)] = value end
  end
end

local function new_match(without_keys)
  handlers = { turn_start = {}, turn_end = {}, message = {} }
  down, watched, sounds, cuts, stamps, land, clock = {}, {}, {}, {}, {}, {}, nil
  worms, mines, crates, oil, cursor = {}, {}, {}, {}, { x = 900, y = 300 }
  arrows, sent = {}, {}
  wa = {
    depth = { FRONT = 0x10000 },
    msg = { FRAME_FINISH = 2 },
    random = function(a) return a end,
    on = {
      worm_message = function(f) table.insert(handlers.message, f) end,
      turn_start = function(f) table.insert(handlers.turn_start, f) end,
      turn_end = function(f) table.insert(handlers.turn_end, f) end,
    },
    sound = { play = function(_, sound) sounds[#sounds + 1] = sound end },
    keys = not without_keys and {
      watch = function(k) watched[#watched + 1] = k end,
      pressed_now = function(k) return down[k] == true end,
    } or nil,
    world = {
      size = function() return LEVEL end,
      pointer = function() return cursor end,
      keys = function() return { left = arrows.left == true, right = arrows.right == true } end,
      set_turn_clock = function(ms) clock = ms end,
    },
    worms = { all = near(worms) }, mines = { all = near(mines) },
    crates = { all = near(crates) }, oil = { all = near(oil) },
    land = {
      solid = function(x, y) return land[key(x, y)] == true end,
      stamp = function(s)
        stamps[#stamps + 1] = s
        local w, h = png_size(s.sprite)
        rectangle(s.x, s.y, w, h, true)
      end,
      cut = function(c)
        cuts[#cuts + 1] = c
        if c.shape == "sprite" then
          local w, h = png_size(c.sprite)
          rectangle(c.x, c.y, w, h, nil)
        else
          for x = c.x // 1 - c.radius, c.x // 1 + c.radius do
            for y = c.y // 1 - c.radius, c.y // 1 + c.radius do
              if (x - c.x) ^ 2 + (y - c.y) ^ 2 <= c.radius ^ 2 then land[key(x, y)] = nil end
            end
          end
        end
      end,
    },
  }
  drawn = dofile(root .. "../tests/draw_mock.lua")(wa, root)
  package.loaded["lib/builder_rules"] = nil
  package.loaded["lib/make_room"], package.loaded["lib/weapon_hint"] = nil, {
    register = function(id, reader) assert(id == ID); hint = reader end,
  }
  local weapon = dofile(root .. "weapons/tetris_builder.lua")
  weapon.setup()
  local w = { id = 17, x = 100, y = 600, hp = 100, turn = true, weapon = ID, alliance = 0, state = "ready" }
  -- WA's fire: refused in a jump, else the wind-up, over by the next click.
  function w:input(spec)
    sent[#sent + 1] = spec
    if self.state == "ready" then self.state, self.shots_used = "prefiring", (self.shots_used or 0) + 1 end
  end
  function w:clear_keys() self.cleared = (self.cleared or 0) + 1 end
  local on_click = weapon.definition.on_click
  weapon.definition.on_click = function(ev)
    on_click(ev)
    if ev.worm.state == "prefiring" then ev.worm.state = "ready" end
  end
  worms[1] = w
  return weapon, w
end

local function frame(w) for _, f in ipairs(handlers.message) do f(w, wa.msg.FRAME_FINISH) end end
local function press(w, k) down[k] = true; frame(w); down[k] = nil end
local function arrow(w, k) arrows[k] = true; frame(w); arrows[k] = nil; frame(w) end
local function count(sound)
  local n = 0
  for _, s in ipairs(sounds) do if s == sound then n = n + 1 end end
  return n
end

print("tetris builder: the record")
do
  local weapon = new_match()
  local d = weapon.definition
  check("four pieces a use, then the turn ends", d.handling.shots == 4 and d.handling.ends_turn and d.handling.retreat == 5000)
  check("the click comes to the pack, WA's cursor hidden", d.eat_fire == true and d.on_select.cursor == true)
  check("refused on the rope, bungee, parachute and jet pack", weapon.defaults.mid_air == false)
  local f = assert(io.open(root .. d.wep, "rb")); local bytes = f:read("a"); f:close()
  check("Project X's record: a click weapon (type 3), four shots",
    string.unpack("<i4", bytes, 5 + 0x30) == 3 and string.unpack("<i4", bytes, 5 + 0x14) == 4)
end

print("tetris builder: pieces, keys and the ghost")
do
  local _, w = new_match()
  check("1 to 7 are watched", table.concat(watched) == "1234567", table.concat(watched))
  check("nothing drawn before the weapon is out", #drawn() == 0)
  frame(w)
  local manifest = assert(io.open(root .. "mod.toml", "rb")); local toml = manifest:read("a"); manifest:close()
  local names = {}
  local seen = {}
  for k in ("1234567"):gmatch(".") do
    press(w, k)
    local quads = drawn()
    assert(#quads == 1, "one ghost")
    local q = quads[1]
    local pw, ph = png_size(q.sprite)
    assert(q.points[2][1] - q.points[1][1] == pw and q.points[3][2] - q.points[2][2] == ph, q.sprite .. ": drawn at its own size")
    assert(pw <= 256 and ph <= 256, q.sprite .. ": a stamp is at most 256 pixels")
    if ph > pw and ph % pw == 0 then
      assert(toml:find('[sprites."' .. q.sprite .. '"]\nframes = 1', 1, true), q.sprite .. ": sliced into square cells")
    end
    assert(q.blend == "add" and not seen[q.sprite], "each key its own piece")
    seen[q.sprite] = true
    names[#names + 1] = hint():match("Piece: (%u)")
  end
  check("each key shows its own piece at its size", table.concat(names) == "IJLOSTZ", table.concat(names))
  check("with a sound", count(92) == 7, count(92))
  w.weapon = "stock.bazooka"; frame(w)
  check("put away: no ghost", #drawn() == 0)
  press(w, "1")
  check("and the keys choose nothing", hint():match("Piece: (%u)") == "Z" and count(92) == 7)
end

print("tetris builder: Left and Right turn the piece")
do
  local weapon, w = new_match()
  frame(w)
  local WAYS = { I = 2, J = 4, L = 4, O = 1, S = 2, T = 4, Z = 2 }
  for k in ("1234567"):gmatch(".") do
    press(w, k)
    local name = hint():match("Piece: (%u)")
    local first = drawn()[1]
    local fw, fh = png_size(first.sprite)
    local seen = { [first.sprite] = true }
    for turn = 1, WAYS[name] - 1 do
      arrow(w, "right")
      local q = drawn()[1]
      local pw, ph = png_size(q.sprite)
      assert(not seen[q.sprite], name .. ": a new way round")
      seen[q.sprite] = true
      assert(turn % 2 == 0 and pw == fw and ph == fh or turn % 2 == 1 and pw == fh and ph == fw, name .. ": turned")
      assert(q.points[2][1] - q.points[1][1] == pw and q.points[3][2] - q.points[2][2] == ph, name .. ": at its own size")
    end
    arrow(w, "right")
    assert(drawn()[1].sprite == first.sprite, name .. ": back round to the first")
  end
  check("each piece goes round clockwise and comes back", true)
  press(w, "2"); arrow(w, "left")
  check("Left turns it the other way", drawn()[1].sprite:find("/j_3.png", 1, true) ~= nil, drawn()[1].sprite)
  arrow(w, "right")
  check("and Right back", drawn()[1].sprite:find("/j_0.png", 1, true) ~= nil)
  arrows.right = true; frame(w); frame(w); frame(w); arrows.right = nil; frame(w)
  check("a held key turns it once", drawn()[1].sprite:find("/j_1.png", 1, true) ~= nil, drawn()[1].sprite)
  w.weapon = "stock.bazooka"; arrows.right = true; frame(w); w.weapon = ID; frame(w); arrows.right = nil; frame(w)
  check("a key held as the weapon comes out doesn't", drawn()[1].sprite:find("/j_1.png", 1, true) ~= nil)
  press(w, "2"); arrow(w, "right")
  weapon.definition.on_click{ worm = w, x = 500, y = 300 }
  check("a turned piece is placed as shown", stamps[1].sprite:find("/j_1.png", 1, true) ~= nil, stamps[1].sprite)
  frame(w)
  check("and stays that way round for the next", drawn()[1].sprite:find("/j_1.png", 1, true) ~= nil)
  w.cleared = 0; frame(w)
  check("no key, nothing cleared", w.cleared == 0)
  arrows.left = true; frame(w); frame(w); arrows.left = nil; frame(w)
  check("a held key never walks the worm", w.cleared == 2, w.cleared)
  w.state, w.cleared = "roping", 0
  local before = drawn()[1].sprite
  arrow(w, "right"); arrow(w, "left"); arrow(w, "left")
  check("on the rope the keys are WA's: no turn, nothing cleared", drawn()[1].sprite == before and w.cleared == 0)
  w.state = "ready"
  press(w, "3")
  check("another piece comes up its first way round", drawn()[1].sprite:find("/l_0.png", 1, true) ~= nil)
end

print("tetris builder: a rule set's half and pieces")
do
  local weapon, w = new_match()
  local rules = require("lib/builder_rules")
  w.shots, w.shots_used = 4, 0
  frame(w)
  check("without a rule set the Shots setting counts", w.shots == 4)
  rules.own_half, rules.pieces = true, 5
  frame(w)
  check("the rule set's pieces per use", w.shots == 5)
  w.shots, w.shots_used = 5, 2; rules.pieces = 4; frame(w)
  check("not changed once the use is under way", w.shots == 5)
  press(w, "4")
  cursor.x = 1500; frame(w)
  check("from the left half the piece stops at the middle", drawn()[1].points[2][1] == LEVEL.w / 2, drawn()[1].points[2][1])
  w.shots_used = 3; frame(w)
  weapon.definition.on_click{ worm = w, x = 1500, y = 300 }
  check("and is placed there", stamps[1].x == LEVEL.w / 2 - 60, stamps[1].x)
  w.x = 1800; cursor.x = 100; frame(w)
  check("from the right half too", drawn()[1].points[1][1] == LEVEL.w / 2)
  w.shots_used = 4; frame(w)
  weapon.definition.on_click{ worm = w, x = 100, y = 300 }
  check("placed there as well", stamps[2].x == LEVEL.w / 2 + 60)
end

print("tetris builder: clicks")
do
  local weapon, w = new_match()
  frame(w); press(w, "4")
  weapon.definition.on_click{ worm = w, x = 500.7, y = 300.2 }
  local s = stamps[1]
  check("drawn into the land centred on the click, in its own colours",
    s.sprite:find("/o_0.png", 1, true) and s.x == 500 and s.y == 300 and s.true_colour == true)
  check("ten seconds for the next piece", clock == 10000)
  check("it lands with the theme", count("sounds/tetris_builder/landed_1.wav") == 1 and count("sounds/tetris_builder/theme.wav") == 1)
  weapon.definition.on_click{ worm = w, x = 500, y = 420 }
  check("the piece stays chosen, the theme plays once a turn",
    stamps[2].sprite == s.sprite and count("sounds/tetris_builder/theme.wav") == 1)
  weapon.definition.on_click{ worm = w, x = 2, y = 5000 }
  check("a piece stays whole on the map", stamps[3].x == 60 and stamps[3].y == LEVEL.h - 60)
  cursor.x, cursor.y = 5000, -50; frame(w)
  local q = drawn()[1]
  check("its ghost too", q.points[3][1] == LEVEL.w and q.points[1][2] == 0)
  for _, f in ipairs(handlers.turn_end) do f() end
  check("the turn over: no ghost, the I again", #drawn() == 0 and hint():match("Piece: (%u)") == "I")
  weapon.definition.on_click{ worm = w, x = 500, y = 300 }
  check("and the theme again", count("sounds/tetris_builder/theme.wav") == 2)
end

print("tetris builder: the shot goes on to WA")
do
  local weapon, w = new_match()
  frame(w)
  weapon.definition.on_click{ worm = w, x = 500, y = 300 }
  check("the click and the fire, without a wind-up",
    #sent == 1 and sent[1].fire == "press" and sent[1].click.x == 500 and sent[1].click.y == 300 and w.windup == 0)
  check("the piece lands on the click", #stamps == 1)
  w.windup, w.state, clock = nil, "firing", nil
  weapon.definition.on_click{ worm = w, x = 500, y = 500 }
  check("a click during the shot does nothing", #sent == 1 and #stamps == 1)
  w.state = "roping"
  weapon.definition.on_click{ worm = w, x = 500, y = 500 }
  check("on the rope: refused with a sound, Space isn't sent", #sent == 1 and #stamps == 1 and count(120) == 1)
  w.state, w.input = "ready", function() end
  weapon.definition.on_click{ worm = w, x = 500, y = 500 }
  check("a shot WA refuses places nothing", #stamps == 1 and clock == nil and w.windup == nil)
  w.state, w.shots_used, w.target = "prefiring", w.shots_used + 1, { x = 900, y = 400 }; frame(w); frame(w)
  check("a shot sent straight to the worm places one piece at its target",
    #stamps == 2 and stamps[2].x == 900 and stamps[2].y == 400 and w.windup == 0)
end

print("tetris builder: room for what it covers")
do
  local weapon, w = new_match()
  frame(w); press(w, "4") -- the O: 440 to 559 by 240 to 359
  worms[2] = { id = 18, x = 510.5, y = 310.5, hp = 50 }
  worms[3] = { id = 19, x = 563, y = 280, hp = 50 } -- its middle outside, its side in the piece
  worms[4] = { id = 20, x = 470, y = 370, hp = 50 } -- below it, its head in the piece
  worms[5] = { id = 21, x = 700, y = 300, hp = 50 }
  worms[6] = { id = 22, x = 460, y = 233, hp = 50 } -- standing where the piece's top will be
  worms[7] = { id = 23, x = 530, y = 260, hp = 0 }
  mines[1] = { x = 540, y = 345 }
  weapon.definition.on_click{ worm = w, x = 500, y = 300 }
  local shafts, holes = {}, 0
  for _, c in ipairs(cuts) do
    assert(c.shape == "circle")
    if c.radius == 12 then shafts[#shafts + 1] = ("%d,%d"):format(c.x, c.y) else holes = holes + 1 end
  end
  check("each worm it touches gets the Super Tele's shaft, the others nothing",
    table.concat(shafts, " ") == "510,310 510,300 510,288 563,280 563,270 563,258 470,370 470,360 470,348",
    table.concat(shafts, " "))
  local buried = 0
  for _, c in ipairs({ worms[2], worms[3], worms[4] }) do
    for x = c.x // 1 - 4, c.x // 1 + 4 do
      for y = c.y // 1 - 9, c.y // 1 + 6 do
        if land[key(x, y)] then buried = buried + 1 end
      end
    end
  end
  check("none of a worm's shape is left in land", buried == 0, buried)
  check("the piece stands around the shaft", land[key(497, 310)] and land[key(523, 310)] and land[key(510, 275)] and land[key(510, 323)])
  check("four holes round the mine", holes == 4)
end

print("tetris builder: a worm in a piece's empty corner")
do
  local weapon, w = new_match()
  worms[2] = { id = 18, x = 450, y = 250, hp = 50 }
  local stamp = wa.land.stamp
  wa.land.stamp = function(s) stamp(s); rectangle(450, 250, 40, 60, nil) end
  frame(w); press(w, "4")
  weapon.definition.on_click{ worm = w, x = 500, y = 300 }
  check("no land there, no shaft", #cuts == 0, #cuts)
end

print("tetris builder: the 1.0.0 DLL")
do
  local weapon, w = new_match(true)
  frame(w)
  check("without key watching it places the first piece", hint() == "Piece: I\nLeft and Right: turn it", hint())
  weapon.definition.on_click{ worm = w, x = 500, y = 300 }
  check("and still works", stamps[1].sprite:find("/i_0.png", 1, true) ~= nil)
end
