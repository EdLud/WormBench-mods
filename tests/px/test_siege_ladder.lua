-- Siege Ladder against PX's stepladder_script: put down one per worm, climbed with
-- the arrows, hung on in WA's own states with gravity off, broken by blasts and shots.
-- From the mods root: lua tests/px/test_siege_ladder.lua
local root = HIGHLANDER_ROOT or ((arg[0]:match("^(.*[/\\])") or "") .. "../../px/")
package.path = root .. "?.lua;" .. package.path

local failed = 0
local function check(ok, what, detail)
  if ok then print("  ok   " .. what); return end
  failed = failed + 1
  print("  FAIL " .. what .. (detail ~= nil and ("   [" .. tostring(detail) .. "]") or ""))
end
local function near(a, b) return math.abs(a - b) < 1e-6 end

local hooks, draws, sounds, boxes, quads, hints = {}, {}, {}, {}, {}, {}
local actors, tops, frame_hooks = {}, {}, {}
local keys, frame = {}, 0
local cleared = 0

local function new_worm(id, team, alliance, x, y)
  local w = { id = id, team = team, alliance = alliance, x = x, y = y, vx = 0, vy = 0, gravity = 1,
    facing = 1, state = "standing", turn = false, hp = 100, taken = false, weapon = "px.siege_ladder" }
  function w:set_state(s) self.state = s; return true end
  function w:clear_keys() cleared = cleared + 1 end
  function w:fits(_, y) return y + 6 < 297 end -- the ground: 297 down
  return w
end
local worm = new_worm(1, 1, 0, 100, 200)
worm.turn = true
local other = new_worm(2, 2, 1, 400, 200)
local worms = { worm, other }

wa = {
  msg = { FRAME_FINISH = 2, FIRE_WEAPON = 0x26 },
  depth = { WORMS = 100, OBJECTS = 200, TERRAIN = 300 },
  world = { keys = function() return keys end, frame = function() return frame end },
  worms = { all = function() return worms end },
  sound = { play = function(_, s) sounds[#sounds + 1] = s end },
  actors = { spawn = function(spec)
    local a = { x = spec.x, y = spec.y, alive = true, spec = spec, ignoring = {} }
    function a:remove() self.alive = false end
    function a:in_water() return self.wet == true end
    function a:explode(e) self.exploded = e end
    function a:collision_ignore(w, on) self.ignoring[w.id] = on; return true end
    function a:gfx(g) self.gfx_spec = g end
    function a:fits(_, y) return y < 297 end -- the ground, as the worms'
    function a:warp(p) self.x, self.y = p.x or self.x, p.y or self.y end
    assert(not (spec.body.mask and spec.body.shape), "a sprite-shaped body can't also stamp a mask")
    -- The engine stamps only a body something can hit.
    assert(not (spec.body.mask and type(spec.body.hit_by) == "table" and next(spec.body.hit_by) == nil),
      "a mask with hit_by = {} is never stamped")
    if spec.sprite and spec.sprite:find("top.png") then tops[#tops + 1] = a else actors[#actors + 1] = a end
    return a
  end },
  draw = { brush = function(spec)
    return {
      box = function(_, x, y, w, h, angle, f, color)
        boxes[#boxes + 1] = { sprite = spec.sprite, depth = spec.depth, x = x, y = y, w = w, h = h, color = color }
      end,
      boxes = function(_, list, n)
        for i = 0, (n or #list // 7) - 1 do
          local b = table.move(list, i * 7 + 1, i * 7 + 7, 1, {})
          boxes[#boxes + 1] = { sprite = spec.sprite, depth = spec.depth, x = b[1], y = b[2], w = b[3], h = b[4],
            frame = b[6], color = b[7] }
        end
      end,
      quads = function(_, list, n, vis)
        quads[#quads + 1] = { sprite = spec.sprite, frame = list[9], vis = vis, left = list[1], right = list[3] }
      end,
    }
  end },
  hud = { message_top = function(t) hints[#hints + 1] = t end },
  on = {
    worm_message = function(f, o) hooks[#hooks + 1] = { f = f, msgs = o.msgs } end,
    turn_start = function() end, turn_end = function() end,
    draw = function(f) draws[#draws + 1] = f end,
    frame = function(f) frame_hooks[#frame_hooks + 1] = f end,
  },
}
dofile(root .. "../tests/tooltip_mock.lua")(root)

local function send(w, msg)
  local out
  for _, h in ipairs(hooks) do
    for _, m in ipairs(h.msgs) do
      if m == msg then out = h.f(w, msg) or out end
    end
  end
  return out
end
-- WA's step, as far as the ladder needs it (seen in replays): a falling or sliding
-- worm moves by its speed and gravity; at rest with gravity off, a falling one
-- stands up where it is, a sliding one gets up.
local got_up = 0
local function step(n)
  for _ = 1, n or 1 do
    frame = frame + 1
    for _, f in ipairs(frame_hooks) do f() end
    for _, w in ipairs(worms) do
      if w.state == "falling" or w.state == "tumbling" then
        if w.vx == 0 and w.vy == 0 and w.gravity == 0 then
          if w.state == "tumbling" then got_up = got_up + 1 end
          w.state = w.state == "falling" and "standing" or "getting_up"
        else
          w.vy = w.vy + 0.1 * w.gravity
          w.x, w.y = w.x + w.vx, w.y + w.vy
        end
      end
      send(w, wa.msg.FRAME_FINISH)
    end
  end
end
local function draw()
  boxes, quads = {}, {}
  for _, f in ipairs(draws) do f() end
end

local ladder = require("weapons/siege_ladder")
ladder.setup()
local shared = require("lib/shared")

local d = ladder.definition
check(d.copy_from == "stock.double_turn_time" and d.utility.effect == "scripted" and d.handling.ends_turn == false,
  "a scripted utility that leaves the turn going")

-- Space: put down 20 px in front, 30 up, with its sound; WA fires the utility itself.
check(send(worm, wa.msg.FIRE_WEAPON) == nil, "Space: WA's own fire goes on (its ammo, delay and after-use)")
local a = actors[1]
check(a and a.x == 120 and a.y == 170 and a.spec.gravity == 1 and a.spec.persist and a.spec.body.hits.land,
  "a ladder 20 px in front and 30 up, falling to the ground, kept between turns")
check(sounds[#sounds]:find("ladder.wav"), "PX's sound")
step()
check(hints[#hints] and hints[#hints]:find("Shift"), "its hint names the keys", hints[#hints])

-- A second: the worm's first goes, with WA's sound 21.
send(worm, wa.msg.FIRE_WEAPON)
check(not a.alive and not tops[1].alive and actors[2].alive and sounds[#sounds] == 21,
  "one ladder a worm: the earlier one goes, its top too, with WA's sound 21")
a = actors[2]
a.x, a.y = 120, 300 -- landed: its foot at 300, the ladder up to 178
local top = tops[2]
check(top and top.spec.body.mask.worms and top.spec.body.mask.only_worms and not top.spec.body.mask.weapons and top.spec.gravity == 0
  and top.spec.grab == false, "its top: land for worms alone, staying where the ladder puts it")
check(top.gfx_spec and top.gfx_spec.tint == 0 and top.gfx_spec.blend == "add", "and drawn as nothing")

-- Off the ladder, nothing changes.
step()
check(worm.gravity == 1 and not shared.on_ladder(worm), "off the ladder: WA's gravity")
check(not _G.wf_fast_aim_off["px.siege_ladder"](worm), "off the ladder: Fast aim works")

-- On it, standing: gravity off.
worm.x, worm.y = 118, 290
step()
check(shared.on_ladder(worm) and worm.gravity == 0, "on the ladder, standing: gravity off")
check(_G.wf_fast_aim_off["px.siege_ladder"](worm), "on the ladder: Shift aims at WA's speed, Fast aim off")

-- Climbing goes in strokes of the sound's 13 frames, each ending on a rung. The
-- test ladder's rungs: 187.5 + 12k (its top 182).
local function plays()
  local n = 0
  for _, x in ipairs(sounds) do if x == "sounds/siege_ladder/climb.wav" then n = n + 1 end end
  return n
end
local before = plays()

-- Up from rest at 290: into WA's fall, the keys WA's no more, to the rung at 283.5
-- (the nearer one at least 6 px up), slow, then a fast pull after the sound's hit.
keys = { up = true }
cleared = 0
local speeds = {}
for i = 1, 13 do
  step()
  speeds[i] = -worm.vy
  if i == 1 then check(worm.state == "falling" and cleared == 1, "Up: into WA's fall, the keys kept from WA") end
end
check(plays() == before + 1, "a stroke: one climbing sound")
check(speeds[2] < speeds[5] and speeds[6] > 2 * speeds[3] and speeds[7] > speeds[12], "slow reach, fast pull, settling",
  table.concat(speeds, " "))
step()
check(near(worm.y, 283.5), "on the next rung up", worm.y)
check(top.ignoring[worm.id] == true, "climbing up from below: the top lets it through")
step(13)
check(plays() == before + 3 and near(worm.y, 271.5), "held: the next stroke, one rung (12 px), and a sound each (the third begun)", worm.y)

-- Let go mid-stroke: the stroke runs out to its rung, and WA stands the worm up there.
step(3)
keys = {}
step(12)
check(near(worm.y, 259.5) and plays() == before + 3, "let go mid-stroke: it still ends on its rung", worm.y)
step(2)
check(worm.state == "standing" and worm.vy == 0 and worm.gravity == 0 and got_up == 0,
  "standing on the ladder, gravity off, no getting up")
local y0 = worm.y
step(10)
check(near(worm.y, y0), "and it stays there")

-- The hands go on stroke to stroke: at a stroke's hit (frame 4) the reaching hand is at
-- the top (frame 3 or 9).
keys = { up = true }
step(5)
draw()
check(quads[1] and (quads[1].frame == 3 or quads[1].frame == 9), "the hands: reaching hand at the top at the hit",
  quads[1] and quads[1].frame)
step(9)
keys = {}
step(14)

-- Shift + Up aims: WA's keys, no climbing.
keys = { shift = true, up = true }
cleared = 0
local n = plays()
step()
check(worm.state == "standing" and cleared == 0 and plays() == n, "Shift + Up: WA aims, no climbing")

-- Down: a stroke down to the next rung.
keys = { down = true }
y0 = worm.y
step(14)
check(near(worm.y, y0 + 12), "Down: a rung down", worm.y - y0)
keys = {}
step(14)

-- To the top: no higher than one rung over its top rung (175.5), and no stroke once there.
keys = { up = true }
step(200)
check(near(worm.y, 175.5), "up to one over the top rung", worm.y)
check(top.x == 120 and top.y == 184, "the top from the ladder's top edge (182) down, following it", top.y)
n = plays()
step(30)
check(plays() == n and near(worm.y, 175.5), "at the top: no more strokes")
check(not top.ignoring[worm.id], "standing on the top: it holds the worm, to walk along it")
keys = {}
step(3)
keys = { left = true }
cleared = 0
step(3)
check(plays() == n and cleared == 0 and worm.vx == 0, "at the top: Left is WA's, to walk off, no stroke")
-- WA walks it off, it drops as it goes: still not caught by the ladder (a replay, 2026-12-03).
worm.state, worm.y, worm.vy = "falling", worm.y + 0.72, 0.48
step()
check(plays() == n and cleared == 0 and worm.gravity == 1 and worm.vy > 0,
  "walking off the top, dropping: not caught again, its gravity back", worm.gravity)
worm.state, worm.y, worm.vx, worm.vy = "standing", 175.5, 0, 0
keys = {}
step(2)
keys = { down = true }
step()
check(plays() == n + 1 and worm.vy > 0, "at the top: Down climbs")
check(top.ignoring[worm.id] == true, "climbing down: the top lets it through")
keys = {}
step(14)

-- Jumping up off the ladder's side under its top: the top lets the worm on through while any
-- of it is under the top, and holds it again once it's past (in two replays, 2026-12-20 and
-- 12-21, the top came back with the worm's middle off the ladder and caught it by the head).
worm.x, worm.y, worm.vx, worm.vy, worm.state = 118, 210, 0, 0, "standing"
step()
check(top.ignoring[worm.id] == true, "standing on the ladder under its top: the top lets it through")
worm.state, worm.x, worm.y, worm.vx, worm.vy = "jumping", 136, 195, 2.25, -2.7
step()
check(not shared.on_ladder(worm) and top.ignoring[worm.id] == true,
  "jumped off the side, its middle off the ladder, its body still under the top: let through")
worm.x, worm.y = 141, 190
step()
check(not top.ignoring[worm.id], "past the top's end: the top holds it again")
worm.x, worm.y, worm.vx, worm.vy, worm.state = 136, 195, 0, 0, "standing"
step()
check(not top.ignoring[worm.id], "a worm not let through doesn't get through beside the ladder")
worm.x, worm.state = 118, "standing"
step(2)

-- Left: Project X's 0.02 a frame, the worm facing left, with the sound and the hands.
keys = { left = true }
worm.y, worm.vx, worm.vy, worm.state = 250, 0, 0, "standing"
n = plays()
step()
check(near(worm.vx, -0.02) and worm.facing == -1 and plays() == n + 1, "Left: 0.02 a frame, facing left, a stroke's sound")

-- Drawn: the ladder in the team's colour behind the worms, the climber's hands over it.
draw()
local rungs = {}
for _, b in ipairs(boxes) do if b.sprite:find("rungs") then rungs[#rungs + 1] = b end end
local lb, top_rung = rungs[1], rungs[10]
check(#rungs == 10 and lb.color == 0xFFD28080 and lb.depth == wa.depth.TERRAIN and lb.w == 30 and lb.h == 12
  and near(lb.y, 302 - 6) and lb.frame == 0, "the ladder, red team's tint, behind the terrain, its feet on the ground")
check(top_rung.frame == 9 and near(top_rung.y, 302 - 120 + 6) and top_rung.x == lb.x,
  "ten rungs up from the foot, each its own frame of Project X's art")
check(#quads == 1 and quads[1].sprite:find("hands") and quads[1].vis == worm, "PX's hands over the climbing worm")
keys = {}
step(15)

-- On the ground, only Up climbs: Down, Left and Right are WA's.
keys = { left = true, down = true }
worm.x, worm.y, worm.vx, worm.vy, worm.state = 118, 291, 0, 0, "standing"
cleared = 0
step()
check(worm.state == "standing" and worm.vx == 0 and cleared == 0, "on the ground: Left and Down are WA's")
keys = { up = true }
step()
check(worm.state == "falling" and worm.vy < 0, "on the ground: Up climbs")
keys = {}
step(16)
check(worm.state == "standing" and got_up == 0, "stopped again, standing")

-- Mid-shot, the arrows don't climb.
keys = { up = true }
worm.state, worm.vx, worm.vy = "charging", 0, 0
step()
check(worm.state == "charging" and worm.vy == 0 and worm.gravity == 0, "charging: no climbing, still hung")
-- Out of its control, Up doesn't catch it (in a replay, 2026-12-10, Up ended a Kamikaze's
-- flight on a ladder and the worm lived).
local hung_y = worm.y
for _, state in ipairs({ "kamikaze", "hit", "blasted", "tumbling", "skimming", "getting_up", "after_rope" }) do
  worm.state, worm.y, worm.vx, worm.vy = state, hung_y, 0, 1.5
  step()
  check(worm.state == state and worm.vy >= 1.5, state .. ": no climbing", worm.state .. " " .. worm.vy)
end
worm.y = hung_y

-- Out of the ladder: its own gravity back (a Small Worm's three quarters).
keys = {}
worm.state = "standing"
worm.x = 200
step()
worm.x, worm.y = 118, 290
worm.gravity = 0.75
step()
worm.x = 200
step()
check(near(worm.gravity, 0.75), "off it: the gravity it had back, not a flat 1", worm.gravity)
-- Another mod's gravity, set while the ladder holds the worm (the Helicopter's 1 as its
-- flight ends), is the one it gets back, not the one before.
worm.x, worm.gravity = 118, 0.2
step()
worm.gravity = 1
step()
worm.x = 200
step()
check(near(worm.gravity, 1), "off it: a gravity set while it hung is the one given back", worm.gravity)

-- On a rope, a worm isn't on it.
worm.x, worm.state = 118, "roping"
check(not shared.on_ladder(worm), "roping: not on the ladder")
worm.state = "standing"

-- Jumping into the ladder from beside it, the worm grabs it (in a replay, 2026-12-13, it
-- passed through, or hit the wall behind it and bounced back).
keys = {}
worm.x, worm.y, worm.vx, worm.vy, worm.gravity = 80, 291, 0, 0, 1
step()
worm.state, worm.vx, worm.vy = "jumping", 2.25, -1.5
worm.x, worm.y = 100, 260
step()
check(worm.state == "jumping" and worm.gravity == 1, "jumping beside the ladder: its own jump")
worm.x = 106
step()
check(worm.state == "falling" and worm.vx == 0 and worm.vy == 0 and worm.gravity == 0, "jumping into it: grabs it")
step()
check(worm.state == "standing" and worm.x == 106 and worm.y == 260 and worm.gravity == 0,
  "and hangs where it grabbed it")
worm.state, worm.vx, worm.vy = "jumping", -2.25, -1.5
step()
check(worm.state == "jumping" and worm.vx == -2.25 and worm.gravity == 1, "jumping off it: not grabbed again")
worm.x, worm.y = 90, 260
step()
worm.x = 106
step()
check(worm.state == "falling" and worm.vx == 0, "back into it from beside: grabbed again")
step()
-- Over its top, the worm lands on the top instead.
worm.x, worm.y, worm.state, worm.vx, worm.vy = 90, 172, "jumping", 2.25, 1
step()
worm.x = 106
step()
check(worm.state == "jumping" and worm.vy == 1, "jumping in over its top: not grabbed, to land on it")
-- Only the turn's worm grabs.
other.x, other.y, other.state = 80, 260, "falling"
step()
other.x, other.vx, other.vy = 106, 1, 1
send(other, wa.msg.FRAME_FINISH)
check(other.state == "falling" and other.vx == 1, "another worm falling into it: not grabbed")
other.x, other.y, other.state, other.vx, other.vy = 400, 200, "standing", 0, 0
worm.x, worm.y, worm.state, worm.vx, worm.vy = 118, 290, "standing", 0, 0
step()

-- Damage: its team's arrows don't count; a blast by distance from its foot; it bursts at 0.
local hit = a.spec.on.hit
hit(a, { kind = "arrow", team = 1, damage = 20, x = 120, y = 250 })
hit(a, { kind = "bullet", team = 2, damage = 10, x = 120, y = 250 })
check(a.alive and not a.exploded, "own team's arrows pass, another's shots wear it")
-- WA's blast hits the ladder that set it off, still alive until a:remove (in a
-- replay, 2026-12-05, each burst set off the next and WA hung).
local bursts, explode = 0, a.explode
function a:explode(e)
  explode(self, e)
  bursts = bursts + 1
  if bursts < 10 then hit(self, { kind = "blast", power = e.damage, x = self.x, y = self.y + 1 }) end
end
hit(a, { kind = "blast", power = 30, x = 120, y = 300 - 30 }) -- 1 - 900 / 3600: 22
check(not a.alive and a.exploded and a.exploded.damage == 25, "a blast finishes it: it bursts (PX's ExpDamage 25)")
check(bursts == 1, "it bursts once: its own blast doesn't set it off again", bursts)
worm.x, worm.y, worm.gravity = 118, 290, 0
worm.state = "standing"
step()
check(not shared.on_ladder(worm), "gone, nobody's on it")
check(not tops[2].alive, "its top goes with it")

-- Just off the rope WA sends Space as a fire too, and throws the rope again: no ladder
-- then (a replay, 2026-12-03). In a jump WA fires the ladder itself, as any utility
-- (0x51B120), so it goes down. On the rope, Enter is the weapon's fire.
local spawned = #actors
worm.taken, worm.state = false, "after_rope"
check(send(worm, wa.msg.FIRE_WEAPON) == nil and #actors == spawned, "Space just off the rope: the rope's, no ladder")
worm.state = "jumping"
send(worm, wa.msg.FIRE_WEAPON)
check(#actors == spawned + 1, "in a jump: WA fires it, a ladder")
worm.state = "roping"
send(worm, wa.msg.FIRE_WEAPON)
check(#actors == spawned + 2, "Enter on the rope: a ladder")

-- A worm flying its own way past a ladder isn't on it: Up is its own (in a replay,
-- 2026-12-10, a Helicopter flying up past a map's ladder was put into a climb).
local pilot = new_worm(4, 1, 0, 120, 250)
for _, state in ipairs({ "jetpacking", "parachuting", "bungee" }) do
  pilot.state = state
  check(not shared.on_ladder(pilot), state .. ": not on the ladder it passes")
end

-- A map's ladders (lib/map_props.lua): no team's, untinted, and no sound as they come.
local n_sounds, n_actors = #sounds, #actors
local stood = shared.map_ladder(500, 300, true, false)
local hung = shared.map_ladder(700, 100, false, true)
local sa, ha = stood.actor, hung.actor
check(#sounds == n_sounds and #actors == n_actors + 2, "map ladders: placed without a sound")
check(sa.spec.owner == "none" and stood.top.spec.owner == "none" and stood.team == nil,
  "map ladders: no team's, the top too")
check(sa.y == 296 and sa.spec.gravity == 1 and stood.top.y == 296 + 2 - 120 + 2,
  "a standing one with its foot in the land: lifted out of it, then falling onto it", sa.y)
check(ha.y == 100 and ha.spec.gravity == 0, "a hanging one stays where it's put", ha.y)
draw()
local untinted = 0
for _, b in ipairs(boxes) do
  if b.sprite:find("rungs") and b.x == 500 and b.color == 0xFFFFFFFF then untinted = untinted + 1 end
end
check(untinted == 10, "map ladders: in the art's own colours, a Siege Ladder's ten rungs when the map says none")
sa.spec.on.hit(sa, { kind = "arrow", team = 1, damage = 20, x = 500, y = 290 })
check(stood.health == 10, "map ladders: every team's arrows wear it", stood.health)
ha.spec.on.hit(ha, { kind = "blast", power = 100, x = 700, y = 100 })
ha.spec.on.hit(ha, { kind = "bullet", damage = 100, x = 700, y = 100 })
check(ha.alive and not ha.exploded and hung.health == 30, "an unbreakable one takes nothing")
local hanger = new_worm(3, 3, 2, 700, 60)
check(shared.on_ladder(hanger), "a worm on a hanging ladder is on it")
worm.x, worm.y, worm.state, worm.taken = 100, 200, "standing", false
send(worm, wa.msg.FIRE_WEAPON)
check(sa.alive and ha.alive, "a worm's own Siege Ladder leaves the map's alone")

-- WormBench 1.0.0 doesn't drown an actor with a brain: one in the water goes, its top with it.
local sunk = shared.map_ladder(1300, 100, false, false)
sunk.actor.wet = true
step()
check(not sunk.actor.alive and not sunk.top.alive, "a ladder in the water goes, its top too")
check(sa.alive and ha.alive, "and only that one")

-- A map's ladder as long as its length: its top, its hold and its last rung go with it.
local short = shared.map_ladder(900, 400, false, false, 3)
local tall = shared.map_ladder(1100, 290, false, false, 30)
check(short.top.y == 400 + 2 - 36 + 2 and tall.top.y == 290 + 2 - 360 + 2, "a ladder's top: its length over its foot",
  short.top.y)
draw()
local short_rungs, tall_frames = 0, {}
for _, b in ipairs(boxes) do
  if b.sprite:find("rungs") and b.x == 900 then short_rungs = short_rungs + 1 end
  if b.sprite:find("rungs") and b.x == 1100 then tall_frames[#tall_frames + 1] = b.frame end
end
check(short_rungs == 3 and #tall_frames == 30, "drawn a rung a step", short_rungs)
check(tall_frames[11] == 0 and tall_frames[30] == 9, "past ten rungs the art's frames come round again")
local climber = new_worm(5, 4, 3, 1100, 290 - 340)
check(shared.on_ladder(climber), "a worm near a tall ladder's top is on it")
climber.y = 290 + 2 - 360 - 11
check(not shared.on_ladder(climber), "and one more than 10 px over it isn't")
climber.y = 400 - 200
climber.x = 900
check(not shared.on_ladder(climber), "a short ladder holds nobody far above its top")
-- Its rungs: -62.5 + 12k, the 30th at 285.5. Down from the 29th reaches it, and no further.
worm.x, worm.y, worm.vx, worm.vy, worm.state, worm.taken = 1100, 273.5, 0, 0, "standing", false
keys = {}
step(2)
keys = { down = true }
step(14)
check(near(worm.y, 285.5), "Down on a tall ladder: to its last rung, its thirtieth", worm.y)
step(28)
check(near(worm.y, 285.5), "and no further", worm.y)
keys = {}
step(2)

if failed > 0 then
  print(failed .. " check(s) failed")
  os.exit(1)
end
print("Siege Ladder: ok")
