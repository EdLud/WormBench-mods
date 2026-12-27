-- The Black Hole drum's vortex (lib/vortex.lua) against a mocked WA: the pull,
-- the burst, the sounds it eats and how it is drawn.
--
--   lua mods/tests/px/test_vortex.lua        (from the engine repo root)
local root = HIGHLANDER_ROOT or ((arg[0]:match("^(.*[/\\])") or "") .. "../../px/")
package.path = root .. "?.lua;" .. package.path

local failed = 0
local function check(name, ok, detail)
  if ok then
    print("  ok   " .. name)
    return
  end
  failed = failed + 1
  print("  FAIL " .. name .. (detail ~= nil and ("   [" .. tostring(detail) .. "]") or ""))
end

local M
local function mock()
  M = { worms = {}, mines = {}, crates = {}, oil = {}, actors = {}, blasts = {}, ripples = {}, sounds = {},
    quads = {}, fields = {}, bursts = {}, frame = 0, hooks = {} }
  package.loaded["wf-lib/effects/trail"] = { BEAM = "wf-lib/px/beam", GLOW = "wf-lib/px/glow" }
  package.loaded["wf-lib/effects/px_effects"] = {
    SPARK = "wf-lib/px/spark", BLOB = "wf-lib/px/blob", SMOKE = "wf-lib/px/smoke",
    install = function(o) M.fx = o end,
    burst = function(o) M.bursts[#M.bursts + 1] = o end,
  }
  package.loaded["lib/vortex"] = nil
  wa = {
    log = function() end,
    msg = { HIT = 0x4B, IMPACT = 0x76 },
    depth = { FRONT = 7 },
    math = { sin = math.sin, cos = math.cos },
    random = function(lo) return lo end,
    world = {
      frame = function() return M.frame end,
      collides = function() return false end,
      blast = function(spec) M.blasts[#M.blasts + 1] = spec end,
    },
    worms = { all = function() return M.worms end },
    mines = { all = function() return M.mines end },
    crates = { all = function() return M.crates end },
    oil = { all = function() return M.oil end },
    actors = { spawn = function(spec)
      if spec.owner == nil then error("spawn needs an owner worm or actor", 2) end
      local a = { spec = spec, x = spec.x, y = spec.y }
      function a:remove() self.dead = true end
      M.actors[#M.actors + 1] = a
      return a
    end },
    magnetism = { field = function(spec) M.fields[#M.fields + 1] = spec; return spec end },
    sound = { play = function(target, s, p)
      -- A DLL up to 1.0.0 plays only from a body, and refuses a point.
      if M.bodies_only and target.spec == nil then error("not a body") end
      M.sounds[#M.sounds + 1] = { target, s, p }
    end },
    view = { ripple = function(r) M.ripples[#M.ripples + 1] = r end },
    draw = { quad = function(q) M.quads[#M.quads + 1] = q end, fraction = function() return 0 end },
    on = {
      hurt = function(f) M.hooks.hurt = f end,
      worm_message = function(f, o) M.hooks.message, M.hooks.message_msgs = f, o.msgs end,
      turn_end = function(f) M.hooks.turn_end = f end,
      draw = function(f) M.hooks.draw = f end,
    },
  }
  dofile(root .. "../tests/brush_mock.lua")(wa)
  local vortex = require("lib/vortex")
  vortex.install()
  return vortex
end

local function worm(id, x, y)
  local w = { kind = "worm", id = id, x = x, y = y, vx = 0, vy = 0, hp = 100 }
  function w:fits() return true end
  function w:release(vx, vy, o) self.released = { vx, vy, o } end
  M.worms[#M.worms + 1] = w
  return w
end

-- One sim frame: every live actor's frame callback, and the bodies move as WA moves them.
local function step()
  M.frame = M.frame + 1
  for _, a in ipairs(M.actors) do
    if not a.dead and a.spec.on and a.spec.on.frame then a.spec.on.frame(a) end
  end
  for _, list in ipairs({ M.worms, M.mines }) do
    for _, b in ipairs(list) do b.x, b.y = b.x + b.vx, b.y + b.vy end
  end
end

print("vortex: the animation")
do
  local vortex = mock()
  check("the rip opens over cells 0..3", vortex.cell(0) == 0 and vortex.cell(19) == 3)
  check("then the steady vortex loops over 4..8", vortex.cell(20) == 4 and vortex.cell(44) == 8 and vortex.cell(45) == 4)
  check("and the burst cell lands with the blast", vortex.cell(vortex.BLAST_AT) == 19, vortex.cell(vortex.BLAST_AT))
end

print("vortex: the pull")
do
  local vortex = mock()
  local owner = worm(1, 0, 0)
  local near = worm(2, 600, 300)
  local far = worm(3, 700, 300)
  local mine = { id = 9, x = 500, y = 200, vx = 0, vy = 0 }
  M.mines[1] = mine
  local v = vortex.start(500, 300, owner)
  check("a hole, the owner's", v and #M.actors == 1 and M.actors[1].spec.owner == owner)
  check("the next turn waits for the burst", M.actors[1].spec.holds_turn == true)
  check("the void sound plays at once, at the hole", M.sounds[1] and M.sounds[1][2] == "sounds/oil_drums/black_hole.wav"
    and M.sounds[1][1].x == 500 and M.sounds[1][1].y == 300 and M.sounds[1][3] == 10)
  check("an attract field of half the grenade's reach", M.fields[1] and M.fields[1].range == 175
    and M.fields[1].polarity == "attract" and M.fields[1].native == false)
  for _ = 1, 60 do step() end
  check("a worm within 175 px is pulled in", near.x < 600 - 40, near.x)
  check("one past it stays", far.x == 700 and far.vx == 0, far.x)
  check("a mine is pulled too", mine.y > 240, mine.y)
  for _ = 1, 200 do step() end
  check("then pinned at the centre", math.abs(near.x - 500) <= 14 and math.abs(near.y - 300) <= 14,
    near.x .. "," .. near.y)
  check("a ring pulses while it pulls", #M.ripples > 3, #M.ripples)
end

print("vortex: the pull eats the pain voices")
do
  local vortex = mock()
  local near = worm(2, 600, 300)
  local far = worm(3, 900, 300)
  vortex.start(500, 300, near)
  check("a fall hurt within reach is eaten", M.hooks.hurt({ phase = "pre", kind = "fall", worm = near }) == "eat")
  check("a blast goes through", M.hooks.hurt({ phase = "pre", kind = "blast", worm = near }) == nil)
  check("out of reach, nothing eaten", M.hooks.hurt({ phase = "pre", kind = "fall", worm = far }) == nil)
  check("WA's hit and impact notices too", M.hooks.message(near) == "eat" and M.hooks.message_msgs[1] == 0x4B
    and M.hooks.message_msgs[2] == 0x76)
end

print("vortex: the burst")
do
  local vortex = mock()
  local owner = worm(1, 0, 0)
  local held = worm(2, 520, 300)
  local crate = { id = 4, x = 480, y = 300, vx = 0, vy = 0 }
  M.crates[1] = crate
  vortex.start(500, 300, owner)
  for _ = 1, vortex.BLAST_AT - 1 do step() end
  check("no blast before the sound's bang", #M.blasts == 0)
  step()
  local b = M.blasts[1]
  check("half the grenade's blast: 25 damage, 50 px, a 50 px hole, no push", b and b.damage == 25
    and b.radius == 50 and b.terrain_radius == 50 and b.push_pct == 0 and b.owner == owner)
  check("what it held thrown out, worms by WA's fling", held.released and held.released[3].tumble
    and crate.vx ~= 0)
  local r = held.released
  local speed = math.sqrt(r[1] ^ 2 + r[2] ^ 2)
  check("at half the grenade's speed (~7.5 px a frame)", speed > 5 and speed < 10, speed)
  check("the field flips to repel", M.fields[1].polarity == "repel")
  check("the purple burst, in front", M.bursts[1] and M.bursts[1].radius == 35 and M.fx.depth.burst == 7)
  check("a hurt after the burst isn't eaten", M.hooks.hurt({ phase = "pre", kind = "fall", worm = held }) == nil)
  for _ = 1, 4 do step() end
  check("the hole goes 4 frames on", M.actors[1].dead and #vortex.vortices == 0)
end

print("vortex: a DLL that plays sounds only from a body")
do
  local vortex = mock()
  M.bodies_only = true
  local owner = worm(1, 0, 0)
  vortex.start(500, 300, owner)
  local speaker = M.actors[2]
  check("a hidden speaker at the hole plays the sound", speaker and speaker.spec.x == 500 and speaker.spec.y == 300
    and M.sounds[1] and M.sounds[1][1] == speaker and M.sounds[1][2] == "sounds/oil_drums/black_hole.wav")
end

print("vortex: no team's")
do
  local vortex = mock()
  M.bodies_only = true
  vortex.start(500, 300, nil)
  check("its actors are no team's", M.actors[1].spec.owner == "none" and M.actors[2].spec.owner == "none")
  for _ = 1, vortex.BLAST_AT do step() end
  check("and its blast is neutral", M.blasts[1] and M.blasts[1].owner == nil)
end

print("vortex: drawing")
do
  local vortex = mock()
  vortex.start(500, 300, nil)
  for _ = 1, 25 do step() end
  M.quads = {}
  M.hooks.draw()
  local q = M.quads[1]
  check("the hole drawn at its own 95 px, in front, at its cell", q and q.sprite == vortex.SHEET
    and q.depth == 7 and (q.points[2][1] - q.points[1][1]) == 95 and q.frame == vortex.cell(25))
  for _ = 26, vortex.BLAST_AT do step() end
  M.quads = {}
  M.hooks.draw()
  check("gone with the blast", #M.quads == 0, #M.quads)
end

if failed > 0 then error(failed .. " FAILED") end
print("The Black Hole drum's vortex: pull, burst and drawing: ALL PASS")
