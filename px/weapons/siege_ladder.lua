-- Siege Ladder: a ladder in front of the worm, one per worm, to climb and to hang on, aim and fire from.
-- Project X's Siege ladder (utility_ladder).

local ID = "px.siege_ladder"
local ART, SND = "sprites/siege_ladder/", "sounds/siege_ladder/"
-- The ladder's rungs, a frame each (30 x 12: the rung and its rails), from the foot up: a
-- ladder of n rungs draws frames 0 to n - 1, round the ten again past them, so the Siege
-- Ladder's ten are Project X's stepladder as it was.
local RUNG_ART, HANDS, FOOT = ART .. "rungs.png", ART .. "hands.png", ART .. "foot.png"
local RUNG_FRAMES = 10
-- Its top, land for worms alone: a worm stands and walks on it, and steps off its
-- ends. The worm climbing through it, or setting off down from it, passes it.
local TOP = ART .. "top.png"
local FEET = 6 -- px from a worm's middle to its lowest row (WA's 9x16 shape)
local HALF_WIDTH = 5 -- half that shape's width, a pixel to spare
-- The strip's middle below the ladder's top edge: its rows are the edge and the two
-- under it (in a replay, 1 put them a pixel above, and the worm stepped up).
local TOP_MIDDLE = 2
local PLACED = SND .. "ladder.wav"
-- Climbing goes in strokes: one play of the climbing sound, half the hands' cycle, one
-- rung. Its frames are the sound's length at 50 a second (0.262 s): change them with
-- the file. A stroke always runs to its end, the worm on a rung.
local CLIMBING, STROKE = SND .. "climb.wav", 13
-- How far a stroke goes each frame, as shares of its rung: the hand reaches slowly,
-- grabs at the sound's hit (frame 4), pulls fast, and settles.
local PULL = { 0.15, 0.2, 0.25, 0.3, 0.9, 1.6, 1.9, 1.7, 1.2, 0.7, 0.35, 0.2, 0.1 }
local PULL_SUM = 0
for _, w in ipairs(PULL) do PULL_SUM = PULL_SUM + w end
-- px between the rungs; the top one's middle below the ladder's top edge; a Siege Ladder's rungs
local RUNG, FIRST_RUNG, RUNGS = 12, 5.5, 10
local SHORTEST = 6 -- a stroke from rest reaches the rung after a nearer one
-- The hands: 6 of their 12 frames a stroke, the reaching hand at the top (frame 3)
-- at the hit.
local HANDS_LEAD = 2.5
local REMOVED = 21 -- WA's sound for the worm's earlier ladder going

local AHEAD, ABOVE = 20, 30 -- where it's put down: 20 px in front of the worm, 30 up
local W = 30 -- the ladder's width; a worm within it, or up to 10 px over its top, is on it
local OVER = 10
local SINK = 2 -- its feet, a little into the ground
local LIFT = 16 -- the most a map's ladder is lifted out of the land it's placed in
local HEALTH, BREAK_DAMAGE, BREAK_ID = 30, 25, 100 -- Project X's health and ExpDamage
-- Along the ladder, Project X's: px a frame added each frame a key is held, up to the most.
local SIDE, MOST = 0.02, 2
-- Project X's hands over a climbing worm, 12 frames at 0.8 (Project X's took 60
-- game frames for them).
local HANDS_FRAMES, HANDS_SIZE = 12, 32
-- WA's six team colours, each channel at least half: Project X's tint.
local TINT = { [0] = 0xFFD28080, 0xFF8080DC, 0xFF80DC80, 0xFFFADC80, 0xFFDC80DC, 0xFF80E6E6 }
-- The states a worm on a ladder hangs in, gravity off (Project X's list).
local HANGS = {
  standing = true, ready = true, jump_prepare = true, charging = true, prefiring = true,
  firing = true, fired = true, teleporting = true,
}
-- The states the arrows climb from: the worm standing, walking, jumping or falling in its
-- own control. Never mid-shot, nor flying out of control: in a replay, 2026-12-10, Up on a
-- ladder ended a Kamikaze's flight and the worm lived. Not off a rope either: WA counts
-- that landing as a loss of control.
local CLIMBS = {
  standing = true, walking = true, ready = true, jump_prepare = true, jumping = true,
  jump_falling = true, falling = true,
}
-- A worm on a rope, or flying its own way (a jet pack, the Helicopter, a parachute, a bungee),
-- isn't on a ladder it passes: Up is its own then (in a replay, 2026-12-10, a Helicopter
-- flying up past a ladder was put into a climb, which ended the flight).
local PASSES = { roping = true, jetpacking = true, parachuting = true, bungee = true }
-- The states a worm grabs a ladder from as it jumps or falls into it, in its own control.
-- Without grabbing, a jumping worm passed through the ladder, or hit the wall behind it
-- and bounced back (a replay, 2026-12-13).
local GRABS = { jumping = true, jump_falling = true, falling = true }
-- Climbing, the worm is in WA's fall (Project X's slide, WS_SLIDING, looked less
-- like climbing). Let go, its speed goes and WA stands it up where it is (replay
-- tests, 2026-12-03).
local CLIMB = "falling"

local weapon = {
  definition = {
    copy_from = "stock.double_turn_time",
    name = "Siege Ladder",
    panel_icon = ART .. "stepladder_ico.png",
    handling = { remember_selection = false, ends_turn = false, retreat = 3000 },
    utility = { effect = "scripted" },
    sprites = { RUNG_ART, HANDS, TOP },
    sounds = { PLACED, CLIMBING },
    params = { gpu_prefix = ART },
  },
  requires = { "lib/turn_controls" },
}

function weapon.setup()
  -- The ladders: their actor, health, and the worm, team and colour that put them down.
  local ladders = {}
  local held = {} -- worm id -> its gravity before a ladder took it off
  local climbing = {} -- worm id -> true: moving on a ladder, or stopping
  -- worm id -> its stroke: frame (0..STROKE-1), direction (-1 up, 1 down, 0 along),
  -- distance, and how many it has made, for the hands.
  local strokes = {}
  local hands = {} -- worm id -> the hands' frame
  local made = {} -- worm id -> strokes made, so the hands go on from where they were
  -- worm id -> the ladder it last stood, walked or hung on (false: none), so a jump or a
  -- step off a ladder doesn't grab that ladder again.
  local left_from = {}

  -- From the worm, the distance to the rung a stroke ends on: the next one up or down
  -- at least SHORTEST away, no higher than one over the top, no lower than the last.
  local function stroke_length(worm, l, dir)
    local first = l.actor.y + SINK - l.h + FIRST_RUNG
    if dir < 0 then
      local k = math.floor((worm.y - SHORTEST - first) / RUNG)
      local target = math.max(first + RUNG * k, first - RUNG)
      return math.max(0, worm.y - target)
    end
    local k = math.ceil((worm.y + SHORTEST - first) / RUNG)
    local target = math.min(first + RUNG * k, first + RUNG * (l.rungs - 1))
    return math.max(0, target - worm.y)
  end

  local function ladder_at(worm)
    if worm.hp <= 0 or worm.taken or PASSES[worm.state] then return nil end
    for _, l in ipairs(ladders) do
      local a = l.actor
      if a.alive and math.abs(worm.x - a.x) <= W / 2
          and worm.y <= a.y + SINK and worm.y >= a.y + SINK - l.h - OVER then
        return l
      end
    end
  end
  require("lib/shared").on_ladder = function(worm) return ladder_at(worm) ~= nil end
  -- On a ladder, Shift aims at WA's speed: Core utilities' Fast aim reads this.
  _G.wf_fast_aim_off = _G.wf_fast_aim_off or {}
  _G.wf_fast_aim_off[ID] = function(worm) return ladder_at(worm) ~= nil end

  -- Project X's damage: a blast's by its distance from the ladder's foot, a shot's
  -- as it comes, but its own team's arrows. At 0 it bursts, once: its own blast hits
  -- it again before it is removed (in a replay, 2026-12-05, every blast set off
  -- the next and WA hung).
  local function hit(l, a, ev)
    if not a.alive or l.broken or l.unbreakable then return end
    local amount
    if ev.kind == "blast" then
      local p, dx, dy = ev.power or 0, ev.x - a.x, ev.y - a.y
      amount = p > 0 and math.floor((1 - (dx * dx + dy * dy) / (p * p * 4)) * p) or 0
    elseif ev.kind == "arrow" and l.team and ev.team == l.team then
      amount = 0
    else
      amount = ev.damage or 0
    end
    if amount <= 0 then return end
    l.health = l.health - amount
    if l.health <= 0 then
      l.broken = true
      a:explode({ damage = BREAK_DAMAGE, id = BREAK_ID })
      a:remove()
    end
  end

  -- A ladder of `rungs` with its foot at x, y. `owner` is the worm that put it down, or "none"
  -- for a map's: no team's, in the art's own colours. `gravity` 0 keeps it where it is.
  local function spawn(owner, x, y, gravity, unbreakable, rungs)
    local l = { health = HEALTH, unbreakable = unbreakable, rungs = rungs, h = RUNG * rungs }
    if owner ~= "none" then l.owner, l.team, l.alliance = owner.id, owner.team, owner.alliance end
    l.actor = wa.actors.spawn({
      sprite = false, owner = owner, x = x, y = y, vx = 0, vy = 0,
      origin = "center", persist = true, gravity = gravity, drown = true,
      body = { shape = FOOT, hits = { land = true }, hit_by = "all" },
      on = { hit = function(a, ev) hit(l, a, ev) end },
    })
    return l
  end

  -- Its top, once the foot is where it starts.
  local function add(l, owner)
    local edge = l.actor.y + SINK - l.h
    -- A stamping body takes its outline from its sprite, drawn as nothing (the saw's way).
    -- The engine stamps only a body something can hit: melee alone, which does nothing.
    local ok, top = pcall(wa.actors.spawn, {
      sprite = TOP, owner = owner, x = l.actor.x, y = edge + TOP_MIDDLE, origin = "center", persist = true,
      gravity = 0, grab = false, body = { hit_by = { melee = true }, mask = { worms = true, only_worms = true } },
      on = { hit = function() end },
    })
    if ok and top then
      top:gfx({ blend = "add", tint = 0 })
      l.top = top
    else
      wa.log("Siege Ladder: no top: " .. tostring(top))
    end
    l.passing = {} -- worm id -> true: let through the top
    ladders[#ladders + 1] = l
    return l
  end

  local function place(worm)
    wa.sound.play(worm, PLACED)
    for i = #ladders, 1, -1 do
      local l = ladders[i]
      if l.owner == worm.id then
        wa.sound.play(worm, REMOVED)
        if l.actor.alive then l.actor:remove() end
        if l.top and l.top.alive then l.top:remove() end
        table.remove(ladders, i)
      end
    end
    local f = worm.facing >= 0 and 1 or -1
    add(spawn(worm, worm.x + AHEAD * f, worm.y - ABOVE, 1, false, RUNGS), worm)
  end

  -- A map's ladder (lib/map_props.lua) of `rungs` (a Siege Ladder's 10 when nil), its foot on
  -- x, y: one that stands falls onto the land under it, lifted out of the land first when its
  -- foot is in it; one that hangs stays.
  require("lib/shared").map_ladder = function(x, y, stands, unbreakable, rungs)
    local l = spawn("none", x, y, stands and 1 or 0, unbreakable, rungs or RUNGS)
    local a = l.actor
    if stands then
      for up = 1, LIFT do
        if a:fits(a.x, a.y) then break end
        a:warp({ x = a.x, y = y - up })
      end
    end
    return add(l, "none")
  end

  -- A ladder that falls or slides takes its top with it, and one that's gone takes it away. One in
  -- the water goes: WormBench 1.0.0 doesn't drown an actor with a brain, and one left sinking fell on
  -- out of the world.
  wa.on.frame(function()
    for _, l in ipairs(ladders) do
      local a, top = l.actor, l.top
      if a.alive and a:in_water() then a:remove() end
      if top and top.alive then
        if a.alive then
          top.x, top.y = a.x, a.y + SINK - l.h + TOP_MIDDLE
        else
          top:remove()
        end
      end
    end
  end)

  local controls = require("lib/turn_controls")
  controls.register(ID, {
    fire = place, -- WA fires the utility itself: its ammo, delay and after-use
    hint = function() return "Space: put down\nUp/Down: climb\nShift: aim on it" end,
  })
  controls.setup()

  -- The turn's worm on a ladder climbs it with the arrows (Shift + Up/Down is WA's
  -- aiming; at either end Left and Right are WA's, to walk off); any worm on one hangs
  -- there in WA's state, gravity off.
  wa.on.worm_message(function(worm)
    for i = #ladders, 1, -1 do
      local l = ladders[i]
      if not l.actor.alive then
        if l.top and l.top.alive then l.top:remove() end
        table.remove(ladders, i)
      end
    end
    local l = ladder_at(worm)
    local across, up_down = false, false
    -- The turn's worm jumping or falling into a ladder, below its top, grabs it: it stops
    -- there as at a stroke's end, unless it set off from that ladder and hasn't left it yet.
    if GRABS[worm.state] and not climbing[worm.id] then
      if not l then
        left_from[worm.id] = false
      elseif worm.turn and left_from[worm.id] ~= l and worm.y + FEET > l.actor.y + SINK - l.h + 1 then
        worm:set_state(CLIMB)
        worm.vx, worm.vy = 0, 0
        climbing[worm.id] = true
        left_from[worm.id] = l
      end
    else
      left_from[worm.id] = l or false
    end
    local st = strokes[worm.id]
    if st and (not l or not worm.turn or not CLIMBS[worm.state] or st.t >= STROKE) then
      strokes[worm.id], st = nil, nil
    end
    if l and worm.turn and CLIMBS[worm.state] then
      local keys = wa.world.keys()
      -- On the top, Down climbs down through it.
      local on_top = math.abs(worm.y + FEET - (l.actor.y + SINK - l.h)) <= 2
      local grounded = not on_top and not worm:fits(worm.x, worm.y + 1, "terrain")
      -- At either end, only the arrow back along the ladder climbs: Left and Right
      -- are WA's, to walk off. Within a short stroke of an end counts, so a worm WA
      -- has begun walking off the top, dropping as it goes, isn't caught again.
      local up_left, down_left = stroke_length(worm, l, -1), stroke_length(worm, l, 1)
      local dir = 0
      if not keys.shift then
        if keys.up and up_left >= 0.5 then dir = -1
        elseif keys.down and not grounded and down_left >= 0.5 then dir = 1 end
      end
      local vx = worm.vx
      local end_of_ladder = grounded or up_left < SHORTEST or down_left < SHORTEST
      if keys.left and not end_of_ladder then
        across = true
        if vx > -MOST then vx = vx - SIDE end
        worm.facing = -1
      end
      if keys.right and not end_of_ladder then
        across = true
        if vx < MOST then vx = vx + SIDE end
        worm.facing = 1
      end
      local length = dir ~= 0 and stroke_length(worm, l, dir) or 0
      if not st and (dir ~= 0 or across) then
        st = { t = 0, dir = dir, length = length }
        strokes[worm.id] = st
        made[worm.id] = (made[worm.id] or 0) + 1
        wa.sound.play(worm, CLIMBING)
      end
      if st then
        if worm.state ~= CLIMB then worm:set_state(CLIMB) end
        if dir ~= 0 or across then worm:clear_keys() end
        worm.vx = across and vx or 0
        worm.vy = st.dir * st.length * PULL[st.t + 1] / PULL_SUM
        up_down = st.dir ~= 0
        climbing[worm.id] = true
        local phase = ((made[worm.id] - 1) * STROKE + st.t + HANDS_LEAD) * (HANDS_FRAMES / 2) / STROKE
        hands[worm.id] = math.floor(phase) % HANDS_FRAMES
        st.t = st.t + 1
      end
    end
    if climbing[worm.id] and worm.state ~= CLIMB then climbing[worm.id] = nil end

    -- Each ladder's top lets through a worm climbing on that ladder, or with its feet
    -- below the top; it holds the rest. A worm it lets through keeps going through while
    -- any of it is still under the top: in two replays, 2026-12-20 and 12-21, a worm
    -- jumping up off the ladder's side left it by its middle, and the top, back again,
    -- caught it by the head (it fell, or stuck in the top for good).
    for _, other in ipairs(ladders) do
      local top = other.top
      if top and top.alive then
        local under = worm.y + FEET > other.actor.y + SINK - other.h + 1
        local pass = other == l and (strokes[worm.id] ~= nil or under)
          or other.passing[worm.id] and under and math.abs(worm.x - other.actor.x) < W / 2 + HALF_WIDTH
          or false
        if (other.passing[worm.id] or false) ~= pass and top:collision_ignore(worm, pass) then
          other.passing[worm.id] = pass or nil
        end
      end
    end

    -- On the ladder, a worm that isn't climbing doesn't move.
    if l and (HANGS[worm.state] or climbing[worm.id]) then
      -- A gravity another mod set since, the frame it took it off (the Helicopter's 1 as its
      -- flight ends), is the one to give back.
      if held[worm.id] == nil or worm.gravity ~= 0 then held[worm.id] = worm.gravity end
      worm.gravity = 0
      if not across then worm.vx = 0 end
      if not up_down then worm.vy = 0 end
    elseif held[worm.id] ~= nil then
      worm.gravity = held[worm.id]
      held[worm.id] = nil
    end
  end, { msgs = { wa.msg.FRAME_FINISH } })

  -- The ladders in their team's colour, in front of every worm and its weapon, but hidden by
  -- the land and the sea (occluded_by); a climbing worm's hands over the ladder, mirrored
  -- facing right, hidden where the worm is. A DLL without occluded_by (it has no
  -- wa.hud.reserve either) draws the ladder behind the terrain, and so the worms.
  local rider_art = require("lib/rider_art")
  local tint_ok = rider_art.supports_tint()
  local over = wa.hud and wa.hud.reserve and { "terrain", "water" }
  local ladder_brush = rider_art.tint_brush{ sprite = RUNG_ART, depth = over and wa.depth.FRONT - 1 or wa.depth.TERRAIN,
    occluded_by = over or nil }
  local hands_brush = rider_art.brush{ sprite = HANDS, depth = over and wa.depth.FRONT - 2 or wa.depth.WORMS - 1,
    occluded_by = over or nil }
  local quad, rungs = {}, {}
  local MOST_BOXES = 4096 -- brush:boxes' most in one call
  wa.on.draw(function()
    -- Every ladder's rungs: batched when tint inheritance is unavailable,
    -- else flushed per ladder so each inherits its actor's `.tint`.
    local n = 0
    for _, l in ipairs(ladders) do
      local a = l.actor
      if a.alive then
        local colour = TINT[l.alliance] or 0xFFFFFFFF
        if tint_ok then n = 0 end
        for i = 0, l.rungs - 1 do
          if n == MOST_BOXES then
            ladder_brush:boxes(rungs, n, tint_ok and a or nil)
            n = 0
          end
          local at = n * 7
          rungs[at + 1], rungs[at + 2], rungs[at + 3], rungs[at + 4] = a.x, a.y + SINK - RUNG * (i + 0.5), W, RUNG
          rungs[at + 5], rungs[at + 6], rungs[at + 7] = 0, i % RUNG_FRAMES, colour
          n = n + 1
        end
        if tint_ok and n > 0 then
          ladder_brush:boxes(rungs, n, a)
          n = 0
        end
      end
    end
    if n > 0 then ladder_brush:boxes(rungs, n) end
    for _, worm in ipairs(wa.worms.all()) do
      if climbing[worm.id] then
        local x, y = worm.x + 2 * worm.facing, worm.y
        local l, t = HANDS_SIZE / 2 * worm.facing, HANDS_SIZE / 2
        quad[1], quad[2], quad[3], quad[4] = x + l, y - t, x - l, y - t
        quad[5], quad[6], quad[7], quad[8] = x - l, y + t, x + l, y + t
        quad[9] = hands[worm.id] or 0
        quad[10] = 0xFFFFFFFF
        hands_brush:quads(quad, 1, worm)
      end
    end
  end)
end

return weapon
