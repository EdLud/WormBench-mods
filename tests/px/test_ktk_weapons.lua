-- Smoke Grenade, Friendly Mine, EMP Limited and Shield Gun against a mock match.
-- From the mods root: lua tests/px/test_ktk_weapons.lua
local root = HIGHLANDER_ROOT or ((arg[0]:match("^(.*[/\\])") or "") .. "../../px/")
package.path = root .. "?.lua;" .. package.path

local failed = 0
local function check(name, ok, detail)
  if ok then print("  ok   " .. name); return end
  failed = failed + 1
  print("  FAIL " .. name .. (detail ~= nil and ("   [" .. tostring(detail) .. "]") or ""))
end

package.loaded["wf-lib/holds"] = { PX_POSTURE = {} }
local bursts = {}
package.loaded["wf-lib/effects/px_effects"] = { install = function() end, burst = function(o) bursts[#bursts + 1] = o end }
package.loaded["wf-lib/effects/trail"] = { BEAM = "wf-lib/px/sprites/px_effects/beam.png", GLOW = "wf-lib/px/sprites/px_effects/beam_glow.png" }
package.preload["wf-lib/px_hold_art"] = function() return dofile(root .. "../sdk/px_hold_art.lua") end

local on = { frame = {}, turn_start = {}, turn_end = {}, draw = {}, worm_message = {}, hurt = {}, hud = {} }
local frame = 0
local worms, mines, actors = {}, {}, {}
local sounds, messages, stamps, cuts, quads, armed, poisoned = {}, {}, {}, {}, {}, {}, 0
local drawn
local world_keys = {}
local stamp_hook, cut_hook, solid_hook -- the Shield Gun's land model

-- As the engine: `near = { x, y, r }`, by position.
local function within(list, spec)
  if not (spec and spec.near) then return list end
  local out, n = {}, spec.near
  for i, name in ipairs({ "x", "y", "r" }) do
    assert(type(n[i]) == "number", "near = { x, y, r } wants " .. name .. ", a number")
  end
  for _, o in ipairs(list) do
    if (o.x - n[1]) ^ 2 + (o.y - n[2]) ^ 2 <= n[3] * n[3] then out[#out + 1] = o end
  end
  return out
end
local function lister(t) return function(spec) return within(t, spec) end end

wa = {
  msg = { TURN_STARTED = 2, JUMP = 0x24, JUMP_UP = 0x25, FRAME_FINISH = 1 },
  assets = { load = function() end },
  depth = { OBJECTS = 1, EFFECTS = 2, TERRAIN = 3 },
  log = function() end,
  random = function(a, b) return (a + b) // 2 end,
  sorted = function(t)
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys)
    return keys
  end,
  sound = { play = function(target, sound) sounds[#sounds + 1] = { target = target, sound = sound } end },
  hud = { message_top = function(text) messages[#messages + 1] = text end },
  world = {
    frame = function() return frame end,
    keys = function() return world_keys end,
    turn_clock = function() return 30000 end,
  },
  panel = { close = function() return true end },
  worms = { all = lister(worms) },
  mines = {
    all = lister(mines),
    spawn = function(spec)
      local m = { id = 500 + #mines, x = spec.x, y = spec.y, fuse = spec.fuse, alliance = spec.owner.alliance, spec = spec }
      function m:arm(ms) armed[#armed + 1] = { id = self.id, ms = ms }; self.fuse = ms - 20 end
      mines[#mines + 1] = m
      return m
    end,
  },
  crates = { all = lister({}) }, oil = { all = lister({}) },
  actors = {
    spawn = function(spec)
      local a = { id = 900 + #actors, spec = spec }
      function a:remove() self.id = 0 end
      actors[#actors + 1] = a
      return a
    end,
  },
  land = {
    stamp = function(spec) stamps[#stamps + 1] = spec; if stamp_hook then stamp_hook(spec) end end,
    cut = function(spec) cuts[#cuts + 1] = spec; if cut_hook then cut_hook(spec) end end,
    solid = function(x, y) return solid_hook and solid_hook(x, y) or false end,
  },
  draw = {
    quad = function(q) quads[#quads + 1] = q end,
    brush = function(spec) return {
      boxes = function(_, list, n)
        drawn = { list = list, n = n }
        quads[#quads + 1] = { sprite = spec.sprite, depth = spec.depth, list = list, n = n }
      end,
      box = function(_, x, y, w, h, angle, f)
        quads[#quads + 1] = { sprite = spec.sprite, depth = spec.depth, blend = spec.blend, box = { x, y, w, h, angle, f },
          points = { { x - w / 2, y - h / 2 }, { x + w / 2, y - h / 2 }, { x + w / 2, y + h / 2 }, { x - w / 2, y + h / 2 } } }
      end,
    } end,
    random = function() return 0.5 end,
  },
  on = {},
}
for name, hooks in pairs(on) do wa.on[name] = function(f) hooks[#hooks + 1] = f end end
local function run(name, ...) for _, f in ipairs(on[name]) do f(...) end end
local function step(n) for _ = 1, n or 1 do frame = frame + 1; run("frame") end end

local function worm(id, alliance, x, y)
  local w = { id = id, team = alliance + 1, alliance = alliance, x = x, y = y, vx = 0, vy = 0, hp = 100,
    state = "standing", ammo_held = 2 }
  function w:poison() poisoned = poisoned + 1 end
  function w:ammo(_, n)
    if type(n) == "table" then self.ammo_held = n.set elseif n then self.ammo_held = self.ammo_held + n end
    return self.ammo_held
  end
  function w:equip(id)
    if self.ammo_held == 0 then self.ammo_held = 1 end -- WA lends an empty weapon a shot
    self.weapon = id
    return self.ammo_held
  end
  w.facing, w.keys, w.inputs = 1, {}, {}
  function w:take() self.taken = true; return true end
  function w:release() self.taken = false end
  function w:input(spec) self.inputs[#self.inputs + 1] = spec.key end
  worms[#worms + 1] = w
  return w
end

-- Smoke Grenade: grey puffs, 8 every 7 frames, and nobody poisoned.
do
  local cloud = require("lib/poison_cloud")
  cloud.setup()
  local smoke = require("weapons/smoke_grenade")
  local victim = worm(16, 1, 100, 100)
  smoke.definition.on_explode({ x = 100, y = 100, worm = victim })
  local a = actors[#actors]
  for _ = 1, 15 do a.spec.on(a) end
  run("draw")
  check("smoke: 8 puffs on frames 0, 7 and 14", drawn and drawn.n == 24, drawn and drawn.n)
  check("smoke: grey and Project X's size (2 against the Toxic Grenade's 0.75)",
    drawn and drawn.list[7] % 0x1000000 == 0x808080 and drawn.list[3] >= 60, drawn and drawn.list[3])
  check("smoke: the cloud poisons nobody", poisoned == 0, poisoned)
end

-- Friendly Mine: armed after 2 seconds, set off by an enemy within 40 px only.
do
  worms = {}
  wa.worms.all = lister(worms)
  local fm = require("weapons/friendly_mine")
  fm.setup()
  local own = worm(32, 0, 200, 300)
  fm.definition.on_fire({ worm = own, vx = 3, vy = -9 }) -- WA's launch speed for the record
  local mine = mines[#mines]
  check("mine: dropped with the worm's speed, not thrown", mine.spec.vx == 0 and mine.spec.vy == 0,
    tostring(mine.spec.vx) .. "," .. tostring(mine.spec.vy))
  check("mine: WA's own trigger reaches nobody (radius 1)", mine.spec.radius == 1, mine.spec.radius)
  check("mine: 3-second fuse, 2-second arming", mine.spec.fuse == 3000 and mine.spec.arm == 2000)
  local enemy = worm(48, 1, 230, 300)
  step(50)
  check("mine: still arming at 1 second", #armed == 0, #armed)
  enemy.state = "frozen"
  step(60)
  check("mine: a frozen enemy doesn't set it off", #armed == 0, #armed)
  enemy.state, enemy.x = "standing", 250
  step(1)
  check("mine: an enemy 50 px away doesn't", #armed == 0, #armed)
  own.x = 205
  step(1)
  check("mine: its own team doesn't", #armed == 0, #armed)
  enemy.x = 230
  step(1)
  check("mine: an enemy within 40 px does, once", #armed == 1 and armed[1].ms == 3000, #armed)
  check("mine: with WA's mine tick", sounds[#sounds].sound == 88, sounds[#sounds].sound)
  step(5)
  check("mine: not set off again", #armed == 1, #armed)
  local tinted
  run("draw")
  for _, q in ipairs(quads) do if q.blend == "add" then tinted = q.color end end
  check("mine: drawn in its team's colour (red)", tinted == 0xFFB40000, tinted and string.format("%X", tinted))
end

-- A map's friendly mine (lib/map_hazards.lua): no team's, armed at once, sparing the colour it was given, its random
-- fuse rolled when it's set off.
do
  worms, armed, quads = {}, {}, {}
  wa.worms.all = lister(worms)
  local fm = require("weapons/friendly_mine")
  local mine = wa.mines.spawn({ owner = "none", x = 600, y = 300, fuse = 0, damage = 50, radius = 1 })
  mine.fuse = -1
  fm.watch(mine, 1, -1)
  local blue = worm(64, 1, 610, 300)
  step(1)
  check("map mine: armed at once, its own colour doesn't set it off", #armed == 0, #armed)
  local red = worm(80, 0, 630, 300)
  step(1)
  check("map mine: another colour does, with a fuse rolled 0 to 2999 ms", #armed == 1 and armed[1].ms == 1499,
    armed[1] and armed[1].ms)
  local tinted
  run("draw")
  for _, q in ipairs(quads) do if q.blend == "add" then tinted = q.color end end
  check("map mine: drawn in the colour it spares (blue)", tinted == 0xFF0000B4, tinted and string.format("%X", tinted))
  blue.hp, red.hp = 0, 0
end

-- EMP Limited: what registered goes off, comes back after 10 seconds or at the next turn.
do
  worms, sounds, messages = {}, {}, {}
  wa.worms.all = lister(worms)
  local emp = require("lib/emp")
  local switched = {}
  emp.register("probe", function(off) switched[#switched + 1] = off end)
  local weapon = require("weapons/emp_limited")
  weapon.setup()
  -- WA's mines, as the engine's: a counting one, a quiet one, one a pack had turned off.
  local function mine(proximity, counting)
    return { x = 0, y = 0, proximity = proximity, counting = counting,
      disarm = function(self) local was = self.counting; self.counting = false; return was end }
  end
  mines = { mine(true, true), mine(true, false), mine(false, false) }
  wa.mines.all = lister(mines)
  local user = worm(64, 2, 400, 400)
  user.turn, user.weapon = true, "px.emp_limited"
  step(1)
  check("emp: taking it out plays its charge-up", sounds[#sounds] and sounds[#sounds].sound:find("sndempflash"))
  weapon.definition.on_fire({ worm = user })
  check("emp: electronics go down", emp.down() and switched[1] == true)
  check("emp: every mine stops counting, its proximity off",
    not mines[1].counting and not mines[1].proximity and not mines[2].proximity and not mines[3].proximity)
  check("emp: with its message", messages[#messages] == "EMP! Electronics are down", messages[#messages])
  weapon.definition.on_fire({ worm = user })
  check("emp: a second one while it runs is given back", user.ammo_held == 3 and messages[#messages] == "EMP still active!",
    user.ammo_held)
  -- The user's jet pack: no lift from 0.5 s, a slow sink.
  user.state = "jetpacking"
  step(30)
  user.vy = -2 -- WA's thrust up
  step(1)
  check("emp: the user's jet pack can't climb", user.vy > 0, user.vy)
  user.state = "standing"
  step(350 - 31)
  check("emp: 3-second warning at 7 seconds", messages[#messages] == "Electronics come back in 3 seconds",
    messages[#messages])
  step(150)
  check("emp: back after 10 seconds", not emp.down() and switched[2] == false, #switched)
  check("emp: the mines it turned off sense again, not the one already off",
    mines[1].proximity and mines[2].proximity and not mines[3].proximity and not mines[1].counting)
  check("emp: with the turn-on sound", sounds[#sounds].sound:find("empturnon"))
  weapon.definition.on_fire({ worm = user })
  run("turn_end")
  run("turn_start", { worm = user })
  check("emp: the next turn brings electronics back", not emp.down() and switched[4] == false, #switched)
end

-- Automatic Shotgun: the gun stays drawn through every round of the burst.
do
  worms, quads = {}, {}
  wa.worms.all = lister(worms)
  wa.math = { sin = math.sin, cos = math.cos }
  wa.weapons = { hold_sheet = function() end }
  require("weapons/automatic_shotgun").setup()
  local w = worm(128, 0, 300, 300)
  w.turn, w.weapon, w.aim, w.facing, w.visible, w.body_visible = true, "px.automatic_shotgun", 0.5, 1, true, true
  local seen = {}
  for _, state in ipairs({ "firing", "fired", "ready", "firing", "fired" }) do
    w.state, quads = state, {}
    run("draw")
    local mine = "-"
    for _, q in ipairs(quads) do
      if q.sprite:find("automatic_shotgun", 1, true) then mine = q.sprite:match("[^/]+$") end
    end
    seen[#seen + 1] = mine
  end
  check("shotgun: drawn in each firing pose, the engine's in the aim between",
    table.concat(seen, " ") == "firing.png hold.png - firing.png hold.png", table.concat(seen, " "))
end

-- Shield Gun: a centred disc of land that leaves out a covered worm's box and 4 pixels above it.
do
  worms, mines, cuts, stamps = {}, {}, {}, {}
  wa.worms.all, wa.mines.all = lister(worms), lister(mines)
  local land = {}
  local function key(x, y) return x * 10000 + y end
  solid_hook = function(x, y) return land[key(x, y)] == true end
  local function ring_radius(dx, dy) return math.sqrt((dx + 0.5) ^ 2 + (dy + 0.5) ^ 2) end
  stamp_hook = function(spec) -- shield.png, centred: pixel centres between radius 35 and 50
    for dx = -50, 49 do
      for dy = -50, 49 do
        local r = ring_radius(dx, dy)
        if r > 35 and r <= 50 then land[key(spec.x + dx, spec.y + dy)] = true end
      end
    end
  end
  cut_hook = function(spec) if spec.shape == "sprite" then land[key(spec.x, spec.y)] = nil end end
  land[key(530, 520 - 12)] = true -- the land already over the worm's head stays
  local shield = require("weapons/shield_gun")
  local shooter = worm(80, 0, 0, 0)
  worm(96, 1, 530, 520)
  worm(112, 1, 700, 500)
  shield.definition.on_explode({ x = 500.6, y = 500.2, worm = shooter })
  check("shield: stamped centred on the burst, in its own colours",
    #stamps == 1 and stamps[1].x == 500 and stamps[1].y == 500 and stamps[1].true_colour == true)
  -- Near the map's top, it goes down until it fits: no land is above the top row.
  shield.definition.on_explode({ x = 300.2, y = 12.7, worm = shooter })
  check("shield: at the map's top, down till it fits (its middle 50 px down)", stamps[2] and stamps[2].y == 50, stamps[2] and stamps[2].y)
  check("shield: and its ring bursts there", bursts[#bursts].y == 50)
  table.remove(stamps, 2)
  table.remove(bursts)
  local trapped, kept = 0, 0
  for x = 530 - 4, 530 + 5 do
    for y = 520 - 13, 520 + 6 do
      if land[key(x, y)] then
        if x == 530 and y == 508 then kept = kept + 1 else trapped = trapped + 1 end
      end
    end
  end
  check("shield: no shield in the covered worm's box or the 4 pixels above it", trapped == 0, trapped)
  check("shield: land that was already there stays", kept == 1)
  check("shield: the rest of the ring stands", land[key(530, 520 + 8)] and land[key(542, 500)] and land[key(500, 458)])
  check("shield: no blast of its own", shield.definition.missile.explosion.power == 0)
  local ring = bursts[#bursts]
  check("shield: PX's purple ring bursts from it (CEffectManager type 4)", ring and ring.x == 500 and ring.r == 70
    and ring.g == 10 and ring.b == 180 and ring.radius == 13 and ring.segments == 30 and ring.core == 30
    and ring.thickness == 13 and ring.fade == 0.5 and ring.rebuffer == false)
  -- Aiming, the gun sheds sparks of its bullet, as PX's DoAnimParticleEffects.
  wa.math = wa.math or { sin = math.sin, cos = math.cos }
  wa.world.wind = function() return 0 end
  wa.world.gravity = function() return 0.02 end
  wa.world.water = function() return 2000 end
  wa.depth.EFFECTS = wa.depth.EFFECTS or 2
  shield.setup()
  local aimer = worm(81, 0, 300, 300)
  aimer.turn, aimer.weapon, aimer.aiming, aimer.aim, aimer.facing = true, "px.shield_gun", true, 0.5, 1
  for _, f in ipairs(on.worm_message) do f(aimer, wa.msg.FRAME_FINISH) end
  step(1)
  quads = {}
  run("draw")
  local spark
  for _, q in ipairs(quads) do if q.sprite and q.sprite:find("shield_gun_bullet") then spark = q end end
  check("shield: aiming sheds an added spark of the bullet", spark and spark.blend == "add")
  local cx = spark and (spark.points[1][1] + spark.points[3][1]) / 2
  check("shield: in front of the worm", cx and cx > 300, cx)
  -- The glow, which land can't hold, is drawn on the land: a frame for each edge pixel of
  -- the ring, the glow along its ray, while that pixel is land.
  local glow = require("lib/shield_glow")
  local frames = #glow.places // 4
  local function edge(k) return glow.places[k * 4 - 3], glow.places[k * 4 - 2] end
  local function lit()
    local out, n = {}, 0
    for _, q in ipairs(quads) do
      if q.sprite and q.sprite:find("shield_glow") and q.depth == wa.depth.TERRAIN - 1 then
        for i = 0, q.n - 1 do
          local f = q.list[i * 7 + 6] + 1
          if q.list[i * 7 + 1] - glow.places[f * 4 - 1] == 500 and q.list[i * 7 + 2] - glow.places[f * 4] == 500
              and q.list[i * 7 + 3] == glow.size then
            out[f], n = true, n + 1
          end
        end
      end
    end
    return out, n
  end
  local function expected()
    local want, n = {}, 0
    for k = 1, frames do
      local ex, ey = edge(k)
      if land[key(500 + ex, 500 + ey)] then want[k], n = true, n + 1 end
    end
    return want, n
  end
  local function same(a, b)
    for k = 1, frames do if (a[k] or false) ~= (b[k] or false) then return false end end
    return true
  end
  local shown, n = lit()
  local want, wanted = expected()
  check("shield: the glow beyond every edge pixel of the ring", n > 400 and same(shown, want), n)
  check("shield: none beyond the edge the covered worm's hole took", wanted < frames, frames - wanted)
  -- A blast nibbles the ring's outer edge, up and to the right: the outer glow goes
  -- there, the inner glow stays.
  for dx = -50, 49 do
    for dy = -50, 49 do
      local r, a = ring_radius(dx, dy), math.deg(math.atan(dy + 0.5, dx + 0.5))
      if r > 47 and a > -60 and a < -20 then land[key(500 + dx, 500 + dy)] = nil end
    end
  end
  step(5)
  quads = {}
  run("draw")
  shown = lit()
  local outer_gone, inner_kept = 0, 0
  for k = 1, frames do
    local ex, ey = edge(k)
    local a = math.deg(math.atan(ey + 0.5, ex + 0.5))
    if a > -55 and a < -25 then
      if ring_radius(ex, ey) > 42 then
        if not shown[k] then outer_gone = outer_gone + 1 end
      elseif shown[k] then
        inner_kept = inner_kept + 1
      end
    end
  end
  want = expected()
  check("shield: a blast on the outer edge takes the outer glow there", outer_gone > 10 and same(shown, want), outer_gone)
  check("shield: and leaves the inner glow behind it", inner_kept > 5, inner_kept)
  for k, v in pairs(land) do if v then land[k] = nil end end
  step(5)
  quads = {}
  run("draw")
  check("shield: gone with its ring", select(2, lit()) == 0)
  stamp_hook, cut_hook, solid_hook = nil, nil, nil
end

-- Mind Control (Project X's Skin Changer): the worm touching the user's front walks with the user's keys.
do
  worms, sounds = {}, {}
  wa.worms.all = lister(worms)
  local hints, rects = {}, {}
  package.loaded["lib/weapon_hint"] = { hint = function(id, reader, opts) hints[id] = { reader = reader, opts = opts } end }
  wa.hud.rect = function(r) rects[#rects + 1] = r end
  wa.hud.size = function() return 1280, 720 end
  local mc = require("weapons/mind_control")
  mc.setup()
  local message = on.worm_message[#on.worm_message]
  local user = worm(144, 0, 100, 100)
  local behind = worm(160, 1, 80, 100)
  local front = worm(176, 1, 120, 104)
  -- A worm still reeling from a hit is refused, and the use given back.
  run("hurt", { phase = "post", worm = front, lost = 5, kind = "blast" })
  front.state = "blasted"
  mc.definition.on_fire({ worm = user })
  local refusals = 0
  for _, snd in ipairs(sounds) do if snd.sound == 120 then refusals = refusals + 1 end end
  check("mind: a worm reeling from a hit is refused with four sounds", refusals == 4, refusals)
  check("mind: and the use is given back", user.ammo_held == 3, user.ammo_held)
  -- Back on its feet, the same turn, it can be taken (round of 2026-11-29: refused all turn).
  front.state = "standing"
  step(1)
  mc.definition.on_fire({ worm = user })
  step(19)
  check("mind: back on its feet it can be taken, 20 frames before the trance", not user.taken)
  step(1)
  check("mind: the user's worm is held and hidden, labels and arrow too",
    user.taken and user.body_visible == false and user.hide_hud and user.hide_hud.labels)
  run("draw")
  check("mind: the trance is drawn in its place", quads[#quads].sprite:find("mind_control/look"), quads[#quads].sprite)
  check("mind: the controlled worm glows", front.tint and front.tint.glow_color ~= nil)
  -- The user's keys reach the hook at its FRAME_FINISH, before the engine clears them.
  local function frame_with(keys)
    user.keys = keys
    message(user, wa.msg.FRAME_FINISH)
    step(1)
  end
  for _ = 1, 30 do frame_with({ left = true }) end
  check("mind: no control while the trance begins", #front.inputs == 0 and #behind.inputs == 0, #front.inputs)
  for _ = 1, 10 do frame_with({ left = true }) end
  check("mind: then the worm in front walks with the user's keys", front.inputs[#front.inputs] == "left", #front.inputs)
  check("mind: not the one behind", #behind.inputs == 0)
  user.facing = -1 -- WA turns the held worm on Left
  frame_with({ left = true })
  check("mind: the user's worm keeps facing the way it did", user.facing == 1, user.facing)
  check("mind: Enter is its jump, eaten from the user", message(user, wa.msg.JUMP) == "eat" and front.inputs[#front.inputs] == "jump")
  -- The HUD: the control bar with a purple glow, and the tooltip over it.
  rects = {}
  run("hud")
  local glow = false
  for _, r in ipairs(rects) do if r.color % 0x1000000 == 0xB060FF and r.color < 0xFF000000 then glow = true end end
  check("mind: a control bar on the HUD, glowing purple", #rects > 5 and glow, #rects)
  check("mind: its tooltip over the bar", hints["px.mind_control"] and hints["px.mind_control"].reader() ~= nil
    and hints["px.mind_control"].opts.y == -77)
  -- A fall's spin on the controlled worm: control goes that frame.
  front.state = "hit"
  local before = #front.inputs
  frame_with({ left = true })
  check("mind: a controlled worm knocked by a fall loses control at once", #front.inputs == before, #front.inputs - before)
  front.state = "standing"
  user.keys = {}
  step(40)
  check("mind: then the trance turns back and lets go", not user.taken and user.body_visible == true, user.taken)
  check("mind: and its glow goes", front.tint == nil)
  -- Alt lets go too.
  mc.definition.on_fire({ worm = user })
  step(60)
  world_keys.alt = true
  step(1)
  world_keys.alt = false
  before = #front.inputs
  for _ = 1, 40 do frame_with({ left = true }) end
  check("mind: Alt lets go after the look back", not user.taken and user.body_visible == true, user.taken)
  check("mind: no keys reach it once let go", #front.inputs == before, #front.inputs - before)
  -- The engine lets the user's worm go when a worm falls on it: it ends at once (2026-11-29: both walked).
  mc.definition.on_fire({ worm = user })
  step(60)
  user.taken = false
  user.state = "getting_up"
  before = #front.inputs
  frame_with({ left = true })
  check("mind: the user's worm knocked loose ends it at once, shown again", user.body_visible == true and #front.inputs == before)
  user.state = "standing"
  -- WA hands the user's worm back its earlier weapon after the use: Mind Control
  -- stays selected (round of 2026-11-30: the Gravity Gun's crosshair and HUD came
  -- back), and the shot WA lends an empty one is taken back when it ends.
  user.ammo_held, user.weapon = 0, "px.gravity_gun"
  mc.definition.on_fire({ worm = user })
  message(user, wa.msg.FRAME_FINISH)
  check("mind: WA's switch back to the earlier weapon is undone", user.weapon == "px.mind_control", user.weapon)
  step(60)
  world_keys.alt = true
  step(1)
  world_keys.alt = false
  step(40)
  check("mind: the lent shot is taken back when it ends", user.ammo_held == 0 and not user.taken, user.ammo_held)
  user.ammo_held = 2
  -- The `seconds` option: control lasts that long, and the bar counts it down.
  mc.configure({ option = function(key) assert(key == "seconds"); return 2 end })
  mc.definition.on_fire({ worm = user })
  step(20 + 34 + 50) -- the delay, the look-in, one second of control
  local function fill()
    rects = {}
    run("hud")
    for _, r in ipairs(rects) do if r.color == 0xFF000000 + 0xB060FF then return r.w end end
    return 0
  end
  local half = fill()
  check("mind: the bar shows the control left, half after one of two seconds", half > 80 and half < 95, half)
  step(51)
  check("mind: after the set seconds control ends and the trance turns back", user.taken and fill() == 0 or not user.taken, fill())
  step(40)
  check("mind: and lets go", not user.taken and user.body_visible == true, user.taken)
  mc.configure({ option = function() return 15 end })
  -- The user's worm hit while in the trance: it ends at once.
  mc.definition.on_fire({ worm = user })
  step(25)
  run("hurt", { phase = "post", worm = user, lost = 10, kind = "blast" })
  step(1)
  check("mind: a hit on the user's worm ends it at once", not user.taken and user.body_visible == true)
end

if failed > 0 then
  print(failed .. " check(s) failed")
  os.exit(1)
end
print("KTK weapons: ok")
