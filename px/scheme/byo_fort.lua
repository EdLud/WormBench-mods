-- BYO Fort's rules: each side builds on its own half of the map, and the turn's worm can't cross the middle.

local rules_window = require("lib/rules_window")
local builder = require("lib/builder_rules")
local room = require("lib/make_room")
local shapes = require("wf-lib/map_shapes")

local BUILDER = "px.tetris_builder"
-- Up to 2 against 2, and with more teams than that: Tetris Builders a side, and pieces a use.
local FEW_TEAMS = 4
local FEW = { builders = 2, pieces = 5 }
local MANY = { builders = 3, pieces = 4 }

local NEAR = 2 -- pixels either side of the line that count as on it
local JUMP = 60 -- a longer move in a frame is a teleport, which may pass the line
local RESTING = { standing = true, ready = true }
local IN_CONTROL = {
  standing = true, walking = true, ready = true, jumping = true,
  roping = true, bungee = true, parachuting = true, jetpacking = true,
}
-- A worm in these has lost control: the line lets it pass.
local LOST = { hit = true, blasted = true, skimming = true, tumbling = true, getting_up = true, frozen = true }
local GONE = { dying = true, drowning = true, dead = true }

local RULES = {
  { "BYO Fort", color = "yellow" },
  { "Build your own fort: start with your Tetris Builders.", color = "cyan" },
  { "1 to 7 choose a piece, Left and Right turn it, a click places it on your half of the map.", color = "green" },
  { "Don't cross the middle: your worm goes back and loses its turn.", color = "red" },
}

local fort = {}

-- Each ammo row's Tetris Builders, by the number of teams.
local function deal(ctx)
  local teams, rows, count = {}, {}, 0
  for _, w in ipairs(wa.worms.all()) do
    if w.hp > 0 then
      if not teams[w.team] then teams[w.team], count = true, count + 1 end
      rows[w.ammo_group] = rows[w.ammo_group] or w
    end
  end
  local share = count <= FEW_TEAMS and FEW or MANY
  builder.pieces = share.pieces
  if not (ctx.weapons and ctx.weapons[BUILDER]) then
    wa.log("BYO Fort: no Tetris Builder on the panel, so none is handed out")
    return
  end
  for _, group in ipairs(wa.sorted(rows)) do rows[group]:ammo(BUILDER, { set = share.builders }) end
  wa.log(string.format("BYO Fort: %d teams, %d Tetris Builders a side with %d pieces each", count, share.builders, share.pieces))
end

function fort.install(ctx)
  builder.own_half = true
  rules_window.install(RULES)
  local notice = require("lib/weapon_hint").notice

  local dealt, in_turn = false, false
  local rest = {} -- worm id -> { x, y } where it last stood still, off the line
  local last -- the turn's worm a frame ago: { id, x, on, lost }
  local back -- { worm, frame, x, y }: the worm just sent back, stood still a frame later

  local function middle() return wa.world.size().w / 2 end
  local function on_line(x) return math.abs(x - middle()) <= NEAR end

  wa.on.turn_start(function()
    if not dealt then
      dealt = true
      deal(ctx)
    end
    in_turn, last = true, nil
  end)
  wa.on.turn_end(function() in_turn = false end)

  local function send_back(w)
    local at = rest[w.id]
    if not at then return end
    if w.taken then w:release(0, 0) end
    if not w:fits(at.x, at.y, "terrain") then room.shaft(at.x // 1, at.y // 1) end -- built over since
    if not w:warp{ x = at.x, y = at.y, vx = 0, vy = 0 } then return end
    back = { worm = w.id, frame = wa.world.frame(), x = at.x, y = at.y }
    notice(w, "Don't cross the line!")
    wa.log(string.format("BYO Fort: worm %d crossed the middle, back to %.0f,%.0f, its turn over", w.id, at.x, at.y))
  end

  wa.on.frame(function()
    local turn
    for _, w in ipairs(wa.worms.all()) do
      if RESTING[w.state] and not on_line(w.x) then rest[w.id] = { x = w.x, y = w.y } end
      if w.turn then turn = w end
      if back and back.worm == w.id and wa.world.frame() > back.frame then
        if not GONE[w.state] then
          w:warp{ x = back.x, y = back.y, vx = 0, vy = 0 }
          if w.state ~= "standing" then w:set_state("standing") end
        end
        if in_turn and w.turn and wa.world.turn_clock() > 0 then wa.world.set_turn_clock(0) end
        back, last = nil, nil
        return
      end
    end
    if not in_turn or not turn or turn.hp <= 0 or GONE[turn.state] or back then
      last = nil
      return
    end

    local now = { id = turn.id, x = turn.x, on = on_line(turn.x) }
    local before = last and last.id == turn.id and last or now
    now.lost = LOST[turn.state] or before.lost and not IN_CONTROL[turn.state]
    last = now
    if now.lost or before.on or math.abs(now.x - before.x) > JUMP or turn.state == "teleporting" then return end
    local mid = middle()
    if now.on or (before.x < mid) ~= (now.x < mid) then send_back(turn) end
  end)

  if not wa.on.draw then return end
  shapes.load_art()
  local line = wa.draw.brush{ sprite = shapes.FIELD, depth = wa.depth.BEHIND_TERRAIN, uv = { 0.45, 0.45, 0.55, 0.55 } }
  wa.on.draw(function()
    local size = wa.world.size()
    local x, y = size.w / 2, size.h / 2
    line:box(x, y, 10, size.h, 0, 0, 0x30FFFFFF)
    line:box(x, y, 2, size.h, 0, 0, 0xC0FFFFFF)
  end)
end

return fort
