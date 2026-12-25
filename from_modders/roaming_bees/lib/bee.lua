-- Keeper Bee: PX's bee AI, shared by the launcher and the map swarm.

local M = {}

local health_label = require("lib/health_label")
local path = require("lib/bee_path")

M.DEBUG = false

-- What a bee loads and draws, named under this pack's asset namespace so a
-- bee spawned by another pack's code (px.ports' Bee drum) finds it here too.
local NS = "wf-lib/bees/"
M.SPRITE = NS .. "sprites/bee_flight.png"
M.BODY_MASK = NS .. "sprites/bee/bee_mask.png"
M.SOUNDS = {
  NS .. "sounds/bzz1.wav",
  NS .. "sounds/bzz2.wav",
  NS .. "sounds/bzz3.wav",
  NS .. "sounds/bzz4.wav",
}
-- A carrying map bee's hum, looped (see `hum`), in place of the buzzes.
M.HUM = NS .. "sounds/bzz5.wav"
M.HAT = NS .. "sprites/gray_hat.png"
M.ANGRY_GLOW = NS .. "sprites/angry_glow.png"

M.WORM_SPRITES = {
  weaponlnk = "sprites/aim_p_muitb55w.gif",
  weaponlnku = "sprites/aim_u_muitb55w.gif",
  weaponlnkd = "sprites/aim_d_muitb55w.gif",
  wthrow = "sprites/draw_p_muitb55w.gif",
  wthrowu = "sprites/draw_u_muitb55w.gif",
  wthrowd = "sprites/draw_d_muitb55w.gif",
}

local BEE_SPAWN_QUANTITY  = 4
local BEE_SPAWN_TRIES_PER_SLICE = 250
local SPAWN_TOP_MARGIN_PX = 100 -- don't probe within this far of the map's ceiling
local swarmPlanted        = false

local SENSOR_RADIUS_PX  = 235
local CONTACT_RADIUS_PX = 34
local CHASE_SPEED       = (3.7)
local CHASE_STRENGTH    = 0.14
local CHASE_STEER_EVERY = 1
local ROAM_SPEED        = (0.6)
local ROAM_SPEED_BASE   = 0.12
local ROAM_COOLDOWN_MIN = 10
local ROAM_COOLDOWN_MAX = 32
local ROT_SMOOTH_DEG    = 4
local ROAM_STRENGTH     = 0.10
local ROAM_STEER_EVERY  = 1
local BONK_LIMIT        = 4
local SPIN_FRAMES       = 20
local MAX_HP            = 25
local ROAM_RANGE_X      = 55
local ROAM_RANGE_Y      = 110
local ROAM_ARRIVE_PX    = 20
-- A roam point the bee gets no ROAM_STALL_PX nearer to in ROAM_STALL_FRAMES
-- is given up: the land it keeps its 15 px from can hold it off one for good.
local ROAM_STALL_FRAMES = 100
local ROAM_STALL_PX     = 6
local BEE_RADIUS_PX     = 4
local CORNER_BUFFER_PX  = 2
local HOMING_MAX_DIST_PX = 440
local HOMING_MAX_DURATION = 150
local ROAM_MAX_DIST_PX   = 410
local LOOKOUT_COOLDOWN_GIVEUP  = 150
local LOOKOUT_COOLDOWN_TIMEOUT = 200

local ROAM_FAIL_THRESHOLD  = 10
local ROAM_FAIL_SCALE      = 0.5
local CLIP_FRAMES_LIMIT    = 6
local UNBURY_MAX_RADIUS_PX = 150 -- how far out the search for a free spot goes

local SPAWN_CLEAR_RADIUS_PX = 7
local SPEED_SCALE = 2.0
local BUMP_LOOKOUT_FRAMES = 45

local ROAM_SLOWDOWN_RADIUS_PX = 60
local ROAM_SLOWDOWN_MIN_FRAC  = 0.35

-- An idle bee (roaming, no worm within LOD_RADIUS_PX) sleeps (`a:sleep`) for
-- LOD_EVERY - 1 frames after each think: the engine doesn't call it, WA
-- moves it at the speed it was given, and its next call catches up the
-- flaps and turns it slept through. A worm coming within LOD_RADIUS_PX, a
-- hit, a touch, a bump or a target picked for it wakes it at once.
local LOD_RADIUS_PX = 600
local LOD_EVERY = 3
-- Per-frame factors applied over the frames one think covers (1 to LOD_EVERY).
local ROAM_DAMP = { 0.75, 0.75 * 0.75, 0.75 * 0.75 * 0.75 }
-- Speed a hit's spin keeps each frame: a knocked bee drifts a few lengths
-- of its push (about 95 px off a full-power stone), not across the map.
local KNOCK_DRAG = 0.85

-- A bee hit by a stone (Project X's slingshot, px.stone) is angry with the
-- worm nearest it, friend or foe, whoever threw: after a short spin it flies
-- at that worm, around the land on a path (lib/bee_path.lua), until it
-- reaches it, the worm dies or ANGRY_FRAMES pass. No other hit angers it.
local ANGERED_BY = { ["px.stone.hit"] = true }
local ANGRY_FRAMES = 250 -- 5 seconds: then a living bee calms down
local ANGRY_SPEED = 4.4 -- against the chase's 3.7, before SPEED_SCALE
local ANGRY_STRENGTH = 0.22
local ANGRY_SPIN_FRAMES = 15
local ANGRY_SIGHT_EVERY = 4 -- frames between looks for a straight line to the worm
local ANGRY_SIGHT_PX = 7 -- that line's width: the body, a pixel spared
local ANGRY_REPATH_FRAMES = 150 -- a path is searched afresh this often
local ANGRY_REPATH_MOVED_PX = 64 -- or once the worm has moved this far from its end
local ANGRY_STUCK_FRAMES = 60 -- or when the bee hasn't got 8 px nearer in this long
local ANGRY_STUCK_PX = 8
local PATH_SLICE = 200 -- cells one bee's search looks at a frame
local WAYPOINT_PX = 14

-- A map bee (spawn.bee, M.install_map) roams as a swarm bee does, or flies a
-- route through the widest openings (lib/bee_path.lua's route search): a
-- patrol from point to point, which leaves its route for a worm as a roaming
-- bee leaves its roam and comes back to it, or a carry: it waits at its
-- place, takes the worm whose turn it is that comes near to its drop point,
-- lets it go there and flies back. A carrying bee goes for no worm.
-- (One table: the file is near Lua's 200 locals a chunk.)
local ROUTE = {
  SPEED = 1.5, -- before SPEED_SCALE: 3 px a frame
  RIDE_SPEED = 1.2, -- with a worm under it
  STRENGTH = 0.12,
  ARRIVE_PX = 16,
  SLOWDOWN_PX = 48,
  HOLD = 0.75, -- of its speed kept a frame while it waits or holds
  -- No waypoint passed and 8 px no nearer the next in this long: searched
  -- afresh (on the last stretch, after the path: as near as it gets).
  STUCK_FRAMES = 100,
  STUCK_PX = 8,
  RETRY_FRAMES = 100, -- after a search found no way
  HANG_PX = 18, -- a carried worm's middle below the bee's: the body's 8, half a worm's 16, 2 spare
  HANGS = { 18, 14, 10 }, -- nearer, where the worm doesn't fit at 18
  PICKUP_PX = 34, -- the worm whose turn it is this near a waiting bee is taken (a chase's reach)
  DROP_PX = 10, -- and let go this near the drop point
  LAG_FRAMES = 25, -- frames a worm can't follow its bee before it's let go
  -- What a worm may be doing as a bee takes it: on its feet, or in the air with control.
  RIDEABLE = { standing = true, walking = true, ready = true, jump_prepare = true,
    jumping = true, jump_falling = true, falling = true, after_rope = true },
}
local mapBee = {} -- the map bees' functions, below, and the turn as they see it

-- Every bee keeps 15 px between its body and the land as best it can, against
-- its own steering and against a knock: land within KEEP_CLEAR_PX of its
-- centre (the body's 8 and 15) brakes its speed toward the land and pushes it
-- away, harder within NEAR_LAND_PX. Its roam points have that room too. A
-- path (lib/bee_path.lua) keeps a margin of its own, 10 px.
local KEEP_CLEAR_PX = 23
local NEAR_LAND_PX = 12
local AVOID_BRAKE = 0.6 -- of its speed toward the land, taken off a frame
local AVOID_PUSH = 0.5 -- px/frame a frame, away from the land
local AVOID_PUSH_NEAR = 1.2
local AVOID_SOFT = 0.3 -- all of it, near the worm it's going for
local RING_X = { 1, 0.7071, 0, -0.7071, -1, -0.7071, 0, 0.7071 }
local RING_Y = { 0, 0.7071, 1, 0.7071, 0, -0.7071, -1, -0.7071 }
local ROAM_PULL = { 0.1, 1 - 0.9 * 0.9, 1 - 0.9 * 0.9 * 0.9 } -- ROAM_STRENGTH compounded

local BEE_FRAME_COUNT = 4
local BEE_FRAME_HOLD  = 5
local BEE_FRAME_HOLD_MIN = 2

local state = {}

local function log(msg)
  if M.DEBUG then wa.log(msg) end
end

local function deg(rad)
  return rad * (180 / math.pi)
end

local function rand(lo, hi)
  return wa.random(math.floor(lo), math.floor(hi))
end

local function shouldStop(s)
  return s.dead or s.freeMe or s.stopMe
end

-- The bee's position, speed and facing, read once a frame into its state
-- (s.x, s.y, s.vx, s.vy, s.facing). Each field read is a call into the
-- engine, and 250 bees reading them ~30 times a frame cost most of a frame.
local function readBody(a, s)
  s.x, s.y, s.vx, s.vy, s.facing = a.x, a.y, a.vx, a.vy, a.facing
  s.sped = false
end

-- A speed as the engine keeps a written one (16.16, ties away from zero),
-- so the copy reads as `a.vx` would after the write.
local function fixed(v)
  local n = v * 65536
  local whole = n >= 0 and math.floor(n) or math.ceil(n)
  local rest = n - whole
  if rest >= 0.5 then
    whole = whole + 1
  elseif rest <= -0.5 then
    whole = whole - 1
  end
  return whole / 65536
end

local function setSpeed(s, vx, vy)
  s.vx, s.vy, s.sped = fixed(vx), fixed(vy), true
end

-- The speed set this frame, to the engine: at the end of the frame, and
-- before the bee bursts.
local function writeSpeed(a, s)
  if s.sped then
    a.vx, a.vy = s.vx, s.vy
    s.sped = false
  end
end

local function face(a, s, facing)
  if facing ~= s.facing then
    a.facing = facing
    s.facing = facing
  end
end

-- The drawn angle, only when it changes.
local GFX = {}
local function turn(a, s, angle)
  if angle ~= s.drawnAngle then
    GFX.angle = angle
    a:gfx(GFX)
    s.drawnAngle = angle
  end
end

local function takeHit(a, s, damage, spin)
  if (damage or 0) <= 0 then return end
  s.hp = s.hp - damage
  if spin ~= false then
    s.spin = true
    s.spinN = (s.spinN or 0) + 8
    s.knocked = true
  end
  if s.hp <= 0 then s.dead = true; log("[BEE] dead: hp<=0 (damage)") end
end

-- Frames after one buzz in which no other bee buzzes: a swarm sounds like one
-- bee, not all of them at once. Under the 15 frames between a chasing bee's
-- buzzes, so a lone bee keeps its rhythm.
local BUZZ_GAP_FRAMES = 10
local lastBuzzFrame

-- `quiet`: the sound is still drawn, but not played.
local function playBuzz(target, quiet)
  if not target or #M.SOUNDS == 0 then return end
  local snd = M.SOUNDS[rand(1, #M.SOUNDS)] -- drawn even when muted: the game's RNG
  if quiet then return end
  local frame = wa.world.frame() or 0
  if lastBuzzFrame and frame >= lastBuzzFrame and frame - lastBuzzFrame < BUZZ_GAP_FRAMES then
    return
  end
  lastBuzzFrame = frame
  wa.sound.play(target, snd)
end

local function isClearOfTerrain(x, y, radiusPx)
  local r = math.max(math.floor(radiusPx or 0), SPAWN_CLEAR_RADIUS_PX)
  local cx, cy = math.floor(x), math.floor(y)
  local r2 = r * r
  for dy = -r, r do
    for dx = -r, r do
      if dx * dx + dy * dy <= r2 and wa.land.solid(cx + dx, cy + dy) then
        return false
      end
    end
  end
  return true
end

local function checkSpawnPoint(obj, x, y, targetX, targetY, maxRadius, clearRadius, strict)
  maxRadius = maxRadius or 50
  clearRadius = clearRadius or (BEE_RADIUS_PX + 1)
  local worm = wa.worms.nearest(obj)
  if obj and obj.kind ~= "worm" then obj = worm end

  local r = 0
  while r <= maxRadius do
    local step = (r == 0) and 360 or math.max(15, math.floor(360 / (r / 2) + 0.5))
    local angdeg = 0
    while angdeg < 360 do
      local rad = angdeg * math.pi / 180
      local tx = x + math.floor(r * wa.math.cos(rad))
      local ty = y + math.floor(r * wa.math.sin(rad))
      local fitsHere = false
      if obj and type(obj.fits) == "function" and obj.kind == "worm" then
        fitsHere = obj:fits(tx, ty)
      else
        fitsHere = true
      end
      if fitsHere then fitsHere = isClearOfTerrain(tx, ty, clearRadius) end
      if fitsHere then
        local hit = wa.land.trace(tx, ty, targetX, targetY)
        if not hit or not hit.hit then
          return tx, ty
        end
      end
      angdeg = angdeg + step
    end
    r = r + 4 -- Step outward cleanly in native units
  end
  if strict then return nil, nil end
  return targetX, targetY
end

local function roomClear(x, y, r)
  if wa.land.solid(x, y) then return false end
  for i = 0, 15 do
    local ang = i * math.pi / 8
    local c, sn = wa.math.cos(ang), wa.math.sin(ang)
    if wa.land.solid(math.floor(x + c * r + 0.5), math.floor(y + sn * r + 0.5)) then return false end
    if i % 2 == 0 and wa.land.solid(math.floor(x + c * r * 0.5 + 0.5), math.floor(y + sn * r * 0.5 + 0.5)) then return false end
  end
  return true
end

local ESCAPE_TRACE_PX = 18
local function hasEscapeRoom(x, y)
  local blockedN = 0
  for i = 0, 7 do
    local ang = i * math.pi / 4
    local hit = wa.land.trace(x, y, math.floor(x + wa.math.cos(ang) * ESCAPE_TRACE_PX + 0.5),
                                    math.floor(y + wa.math.sin(ang) * ESCAPE_TRACE_PX + 0.5))
    if hit and hit.hit then blockedN = blockedN + 1 end
  end
  return blockedN <= 1
end

-- Whether the worm can move from (fx, fy) to (tx, ty) without passing
-- through land: worm:carry is a teleport, so a spot that fits can still be
-- on the far side of a thin ledge. Steps of at most 2 px, the start left out.
local REACH_STEP_PX = 2
local function reachable(worm, fx, fy, tx, ty)
  local dx, dy = tx - fx, ty - fy
  local n = math.ceil(math.sqrt(dx * dx + dy * dy) / REACH_STEP_PX)
  for i = 1, n do
    if not worm:fits(fx + dx * i / n, fy + dy * i / n, "terrain") then return false end
  end
  return true
end

-- With `from` ({ x, y }), only a spot the worm can reach from there.
local function checkSpawnPointNoLOS(worm, x, y, maxRadiusPx, clearRadiusPx, from)
  maxRadiusPx = maxRadiusPx or 50
  clearRadiusPx = math.max(clearRadiusPx or 0, SPAWN_CLEAR_RADIUS_PX)
  local r = 0
  while r <= maxRadiusPx do
    local step = (r == 0) and 360 or math.max(15, (360 / (r / 2)))
    local angdeg = 0
    while angdeg < 360 do
      local rad = angdeg * math.pi / 180
      local tx = math.floor(x + r * wa.math.cos(rad) + 0.5)
      local ty = math.floor(y + r * wa.math.sin(rad) + 0.5)
      if roomClear(tx, ty, clearRadiusPx)
         and isClearOfTerrain(tx, ty, BEE_RADIUS_PX + 1)
         and hasEscapeRoom(tx, ty)
         and (not worm or worm:fits(tx, ty))
         and (not from or reachable(worm, from.x, from.y, tx, ty)) then
        return tx, ty
      end
      angdeg = angdeg + step
    end
    r = r + 3
  end
  return nil, nil
end
local function steer(s, tx, ty, speed, strength)
  speed = speed * SPEED_SCALE
  local dx, dy = tx - s.x, ty - s.y
  local dist = math.sqrt(dx * dx + dy * dy)
  if dist > 0 then dx, dy = dx / dist, dy / dist end
  local wantVx = dx * speed
  local wantVy = dy * speed
  setSpeed(s, s.vx + (wantVx - s.vx) * strength, s.vy + (wantVy - s.vy) * strength)
end

local function distPx(s, tx, ty)
  local dx, dy = (tx - s.x), (ty - s.y)
  return math.sqrt(dx * dx + dy * dy)
end

local POINT = { x = 0, y = 0, radius = 0 }
local function landAt(x, y)
  POINT.x, POINT.y = math.floor(x + 0.5), math.floor(y + 0.5)
  return (wa.world.collides(POINT))
end

-- The 15 px a bee keeps from the land: one look at the circle it keeps clear,
-- and only with land in it, which way the land is. `soft` near the worm it's
-- going for, which may stand on the ground.
local function keepClear(s, soft)
  if path.clear_at(s.x, s.y, KEEP_CLEAR_PX) then return end
  local ax, ay, near = 0, 0, false
  for i = 1, 8 do
    local dx, dy = RING_X[i], RING_Y[i]
    if landAt(s.x + dx * NEAR_LAND_PX, s.y + dy * NEAR_LAND_PX) then
      ax, ay, near = ax - 2 * dx, ay - 2 * dy, true
    elseif landAt(s.x + dx * KEEP_CLEAR_PX, s.y + dy * KEEP_CLEAR_PX) then
      ax, ay = ax - dx, ay - dy
    end
  end
  local len = math.sqrt(ax * ax + ay * ay)
  if len == 0 then return end -- land all round, or between the looks
  local nx, ny = ax / len, ay / len
  local scale = soft and AVOID_SOFT or 1
  local vx, vy = s.vx, s.vy
  local toward = -(vx * nx + vy * ny)
  if toward > 0 then
    local cut = toward * AVOID_BRAKE * scale
    vx, vy = vx + nx * cut, vy + ny * cut
  end
  local push = (near and AVOID_PUSH_NEAR or AVOID_PUSH) * scale
  setSpeed(s, vx + nx * push, vy + ny * push)
end

local function isThereLandThere(x, y, tx, ty)
  local hit = wa.land.trace(x, y, tx, ty)
  return hit and hit.hit
end

local SENSOR_RADIUS_SQ = SENSOR_RADIUS_PX * SENSOR_RADIUS_PX
local targetFrame = nil
local wormsById = {}
-- This frame's moving worms, read once for every bee: { worm, x, y, team }.
local candidates = {}
local candidateCount = 0
-- Every living worm's position this frame, flat: x1, y1, x2, y2, ...
local wormSpots = {}
local wormSpotCount = 0

local function closestEnemy(s, x, y)
  local best, bestDist2
  for i = 1, candidateCount do
    local c = candidates[i]
    if s.rogue or c.team ~= s.team then
      local dx, dy = c.x - x, c.y - y
      local d2 = dx * dx + dy * dy
      if d2 <= SENSOR_RADIUS_SQ and (not bestDist2 or d2 < bestDist2) then
        if not isThereLandThere(x, y, c.x, c.y) then
          best, bestDist2 = c.worm, d2
        end
      end
    end
  end
  return best
end

local KNOCKED = {
  blasted = true, tumbling = true,
  jumping = true,
  parachuting = true,
}

-- Ends a bee's sleep (`a:sleep`): the engine calls it on the next frame.
local function wake(a, s)
  if s.asleep then
    a:sleep(0)
    s.asleep = false
  end
end

local function refreshTargets()
  local frame = wa.world.frame() or 0
  if targetFrame == frame then return end
  -- frames since the last refresh: more than 1 when every bee slept through some
  local gap = targetFrame and frame - targetFrame or 1
  targetFrame = frame
 
  local worms = wa.worms.all()
  candidateCount = 0
  wormSpotCount = 0
  wormsById = {}
  mapBee.turnId = nil
  for i = 1, #worms do
    local w = worms[i]
    wormsById[w.id] = w
    if w.turn and mapBee.turnOpen then mapBee.turnId = w.id end
    if w.hp > 0 then
      wormSpots[wormSpotCount * 2 + 1], wormSpots[wormSpotCount * 2 + 2] = w.x, w.y
      wormSpotCount = wormSpotCount + 1
    end
    local knocked = KNOCKED[w.state or ""] or false
    local moving = w.vx ~= 0 or w.vy ~= 0 or w.state == "walking" or knocked
    if w.hp > 0 and not w.taken and moving then
      candidateCount = candidateCount + 1
      local c = candidates[candidateCount]
      if not c then
        c = {}
        candidates[candidateCount] = c
      end
      c.worm, c.x, c.y, c.team = w, w.x, w.y, w.team
    end
  end

  for _, a in ipairs(wa.actors.all()) do
    local s = state[a.id]
    if s and not s.dead and not s.freeMe and not s.stopMe
        and not s.spin and not s.softSpin and not s.angryId and not s.passive then
      if (s.lookoutCooldown or 0) > 0 then
        s.lookoutCooldown = math.max(0, s.lookoutCooldown - gap)
      end
      local target = s.targetId and wormsById[s.targetId]
      if target and (target.hp <= 0 or target.taken
          or (not s.rogue and target.team == s.team)) then
        target = nil
        s.targetId = nil
      end
      if not target and (s.lookoutCooldown or 0) <= 0 then
        target = candidateCount > 0 and closestEnemy(s, a.x, a.y) or nil
        s.targetId = target and target.id or nil
      end
      if s.targetId then wake(a, s) end
    end
  end
end

local function wormById(id)
  if not id then return nil end
  return wormsById[id]
end

local function randomizeSpeed()
  local randspeed = wa.random(1, 7)
  return (ROAM_SPEED_BASE * randspeed)
end

local function tryFindPath(a, s, scale)
  local rangeX = (ROAM_RANGE_X * scale)
  local rangeY = (ROAM_RANGE_Y * scale)

  local fx = rand(-rangeX, rangeX)
  local fy = rand(-rangeY, rangeY)
  local tx, ty = s.startX - fx, s.startY - fy
  
  local waterY = math.floor(wa.world.water())
  if ty > waterY - 14 then ty  = waterY -15 end
  -- A point the bee can keep its 15 px at; after failing to find one for a
  -- while (a narrow cave), one its body fits at.
  local room = (s.roamFailStreak or 0) < ROAM_FAIL_THRESHOLD and KEEP_CLEAR_PX or path.FIT_PX
  if not path.clear_at(tx, ty, room) then
    return nil, nil
  end
  if not isThereLandThere(s.x, s.y, tx, ty) then
    return tx, ty
  end
  return nil, nil
end

local function pickRoamPoint(a, s)
  s.roamFailStreak = s.roamFailStreak or 0
  local shrink = s.roamFailStreak >= ROAM_FAIL_THRESHOLD
  local scale1 = shrink and (1.0 * ROAM_FAIL_SCALE) or 1.0
  local scale2 = shrink and (0.78 * ROAM_FAIL_SCALE) or 0.78

  local tx, ty = tryFindPath(a, s, scale1)
  if tx then
    s.arriveX, s.arriveY, s.roamBest = tx, ty, nil
    s.roamSpeed = randomizeSpeed()
    s.roamFailStreak = 0
    return true
  end

  tx, ty = tryFindPath(a, s, scale2)
  if tx then
    s.arriveX, s.arriveY, s.roamBest = tx, ty, nil
    s.roamSpeed = randomizeSpeed()
    s.roamFailStreak = 0
    return true
  end

  s.roamFailStreak = s.roamFailStreak + 1
  return false
end

local function letGo(s, vx, vy)
  if s.rider then mapBee.dropRider(s, vx or 0, vy or 0) end
  local st = s.sting
  s.sting = nil
  if st and st.worm and st.worm.taken then
    if st.worm.state == "frozen" then
      st.worm:release(vx or 0, vy or -2.9, { tumble = false})
      st.worm:freeze()
    else
      st.worm:release(vx or 0, vy or -4, { tumble = true})
    end
  end
end

local function detonate(a, s)
  letGo(s, s.vx, s.vy)
  writeSpeed(a, s)
  wa.sound.play(a,54)
  -- Forgotten before the blast: the blast hits this bee too, and its hit
  -- handler can't write `a` while `a:explode` holds it.
  state[s.id] = nil
  a:explode({ damage = s.supercharged and 55 or 40, id = 100 })
  a:remove()
end

local STING_MIN    = 39
local STING_FRAMES = STING_MIN + 20
local STING_LIFT_PX = 3.0
local STING_GAP_PX = 18 -- worm above the stinger
local STING_DRIFT_PX = 37 -- total sideways drift, random each sting
local STING_ANGLE = 90 -- head down, tail (the sting) up at the worm

local STING_RESCUE_PX = 24
local STING_GAPS = { STING_GAP_PX, 12, 6, 0 }

local function stingSpot(s, worm)
  for i = 1, #STING_GAPS do
    local y = s.y - STING_GAPS[i]
    if worm:fits(s.x, y) and reachable(worm, worm.x, worm.y, s.x, y) then
      return s.x, y
    end
  end
  return nil, nil
end

local function startSting(a, s, worm)
  if not worm or worm.hp <= 0 then return false end
  local cx, cy = stingSpot(s, worm)
  if not cx then return false end
  if not worm:take({ turn = "run" }) then return false end
  wa.sound.play(worm,87)
  wa.sound.play(worm,33)
  local facing = s.facing < 0 and -1 or 1
  local angle = STING_ANGLE * facing
  s.sting = {
    worm = worm,
    ticks = 0,
    angle = angle,
    vx = rand(-STING_DRIFT_PX, STING_DRIFT_PX) / STING_FRAMES,
  }
  s.targetId = nil
  s.homingDuration = 0
  s.rot, s.gfxAngle = angle, angle
  turn(a, s, angle)
  setSpeed(s, s.sting.vx, -STING_LIFT_PX)
  worm:carry(cx, cy)
  return true
end

local function stingTick(a, s)
  local st = s.sting
  local w = st.worm
  st.ticks = st.ticks + 1

  if not w or not w.taken or w.hp <= 0 or st.ticks >= STING_FRAMES then
    letGo(s, s.vx, s.vy)
    detonate(a, s)
    return
  end
 
  setSpeed(s, st.vx, -STING_LIFT_PX)
  turn(a, s, st.angle)
  s.gfxAngle = st.angle
 
  local cx, cy = stingSpot(s, w)
  if not cx then
    cx, cy = checkSpawnPointNoLOS(w, s.x, s.y - STING_GAP_PX, STING_RESCUE_PX, 10,
                                  { x = w.x, y = w.y })
  end
  if not cx or not w:carry(cx, cy) then
    letGo(s, s.vx, s.vy)
    detonate(a, s)
  end
end

local function updateAnim(a, s)
  local speedPx = (math.abs(s.vx) + math.abs(s.vy))
  local hold = math.max(BEE_FRAME_HOLD_MIN, BEE_FRAME_HOLD - (speedPx / 2))
  s.animTick = (s.animTick or 0) + 1
  if s.animTick >= hold then
    s.animTick = 0
    s.sprnum = (s.sprnum % BEE_FRAME_COUNT) + 1
    a:frame(s.sprnum - 1)
  end
end

-- The bee's whole body (a 16 px disc) against the land, saws' outlines
-- included: a spot whose centre is clear can still hold the rim in land,
-- and WA then refuses every move the bee makes.
local function findFreeSpot(a, x, y, maxRadius)
  local r = 0
  while r <= maxRadius do
    local step = (r == 0) and 360 or math.max(15, math.floor(360 / (r / 2) + 0.5))
    local angdeg = 0
    while angdeg < 360 do
      local rad = angdeg * math.pi / 180
      local tx = x + math.floor(r * wa.math.cos(rad))
      local ty = y + math.floor(r * wa.math.sin(rad))
      if a:fits(tx, ty) then
        return tx, ty
      end
      angdeg = angdeg + step
    end
    r = r + 3
  end
  return nil, nil
end

local function unbury(a, s)
  local tx, ty = findFreeSpot(a, s.x, s.y, UNBURY_MAX_RADIUS_PX)
  if not tx then tx, ty = s.lastSafeX, s.lastSafeY end
  a.x, a.y = tx, ty
  s.x, s.y = a.x, a.y
  setSpeed(s, 0, 0)
  s.clipFrames, s.bonk, s.targetId, s.arriveX = 0, 0, nil, nil 
  s.desiredAngle = 0
  s.roamCooldown = rand(ROAM_COOLDOWN_MIN, ROAM_COOLDOWN_MAX)
  s.lastSafeX, s.lastSafeY = tx, ty
  log("[BEE] unburied to " .. tostring(tx) .. "," .. tostring(ty))
end

local function checkClipping(a, s)
  local fits = a:fits(s.x, s.y)
  if s.bonk == 0 and s.clipFrames < 1 and fits then
    s.lastSafeX, s.lastSafeY = s.x, s.y
  end
  if s.bonk > 0 and (s.ticks or 0) % 10 == 0 then
    s.bonk = s.bonk - 1
  end

  if not fits then
    s.clipFrames = (s.clipFrames or 0) + 1
    if s.clipFrames > CLIP_FRAMES_LIMIT then
      unbury(a, s)
      return
    end
  else
    s.clipFrames = 0
  end
end

local TEAM_COLOUR = {
  [0] = 0xFFFF7066, -- red
  [1] = 0xFF4D6AFF, -- blue
  [2] = 0xFF7CF78C, -- green
  [3] = 0xFFFFF7AB, -- yellow
  [4] = 0xFFAF83E6, -- purple
  [5] = 0xFF47FFFF, -- cyan
}

local HAT_HALF_W, HAT_HALF_H = 20, 16
local HAT_DEPTH = 0x18FFFF
local function hatY(s)
  return (s.sprnum == 1) and -1 or 0
end

local HAT = { blend = "alpha", depth = HAT_DEPTH, points = { {}, {}, {}, {} } }
local hatHooked = false
local tint_ok
local function supports_tint()
  if tint_ok == nil then
    tint_ok = wa.draw and wa.draw.brush and pcall(wa.draw.brush, { sprite = "grenade", tint = true }) or false
  end
  return tint_ok
end

local HAT_STOP_DIFF = 4
local HAT_REGROW_FRAMES = 130
local HAT_DROP_FRAMES = 110
local hatDrops = {}

local function hatCorner(t, cx, cy, cos, sin, lx, ly)
  t.x = cx + lx * cos - ly * sin
  t.y = cy + lx * sin + ly * cos
end

local HEALTH_DEPTH = HAT_DEPTH - 1

-- An angry bee glows red behind its body (bees draw at 0x190000), pulsing.
local GLOW_DEPTH = 0x190001
local GLOW_HALF_PX = 22
local GLOW_PULSE_FRAMES = 24
local GLOW = { blend = "add", depth = GLOW_DEPTH, points = { {}, {}, {}, {} } }

local function drawGlow(x, y)
  local t = ((wa.world.frame() or 0) % GLOW_PULSE_FRAMES) / GLOW_PULSE_FRAMES
  local k = 0.75 + 0.25 * math.cos(t * 2 * math.pi)
  local r, g = math.floor(255 * k), math.floor(40 * k)
  GLOW.sprite = M.ANGRY_GLOW
  GLOW.color = 0xFF000000 | (r << 16) | (g << 8)
  local p = GLOW.points
  p[1].x, p[1].y = x - GLOW_HALF_PX, y - GLOW_HALF_PX
  p[2].x, p[2].y = x + GLOW_HALF_PX, y - GLOW_HALF_PX
  p[3].x, p[3].y = x + GLOW_HALF_PX, y + GLOW_HALF_PX
  p[4].x, p[4].y = x - GLOW_HALF_PX, y + GLOW_HALF_PX
  wa.draw.quad(GLOW)
end
local HEALTH_ABOVE_PX = 12 -- the digits' bottom above the bee's centre

local REACH_PX = 40 -- a label or hat showing past the screen's edge
local ON_SCREEN = { near = { 0, 0, 0 } }

-- Only the bees the screen shows.
local function drawHats()
  local v = wa.world.view()
  if v.w <= 0 or v.h <= 0 then return end
  local zoom = v.zoom > 0 and v.zoom or 1
  local hw, hh = v.w / zoom / 2 + REACH_PX, v.h / zoom / 2 + REACH_PX
  local near = ON_SCREEN.near
  near[1], near[2], near[3] = v.cx, v.cy, math.sqrt(hw * hw + hh * hh)
  health_label.start(HEALTH_DEPTH)
  for _, a in ipairs(wa.actors.all(ON_SCREEN)) do
    local s = state[a.id]
    local x, y
    if s and s.hp > 0 and not s.inWater then
      x, y = a.x, a.y
      health_label.add(s.hp, s.maxHp, x, y - HEALTH_ABOVE_PX)
      if s.angryId then drawGlow(x, y) end
    end
    if s and not s.rogue and (s.hatLost or 0) <= 0 then
      if not x then x, y = a.x, a.y end
      local cx, cy = x, y + hatY(s)
      local rad = (s.gfxAngle or 0) * (math.pi / 180)
      local cos, sin = wa.math.cos(rad), wa.math.sin(rad)
      local p = HAT.points
      if a.facing < 0 then
        hatCorner(p[1], cx, cy, cos, sin, HAT_HALF_W, -HAT_HALF_H)
        hatCorner(p[2], cx, cy, cos, sin, -HAT_HALF_W, -HAT_HALF_H)
        hatCorner(p[3], cx, cy, cos, sin, -HAT_HALF_W, HAT_HALF_H)
        hatCorner(p[4], cx, cy, cos, sin, HAT_HALF_W, HAT_HALF_H)
      else
        hatCorner(p[1], cx, cy, cos, sin, -HAT_HALF_W, -HAT_HALF_H)
        hatCorner(p[2], cx, cy, cos, sin, HAT_HALF_W, -HAT_HALF_H)
        hatCorner(p[3], cx, cy, cos, sin, HAT_HALF_W, HAT_HALF_H)
        hatCorner(p[4], cx, cy, cos, sin, -HAT_HALF_W, HAT_HALF_H)
      end
      HAT.sprite = M.HAT
      HAT.color = TEAM_COLOUR[s.colour] or 0xFFFFFFFF
      if supports_tint() then
        HAT.visibility, HAT.tint = a, true
      else
        HAT.visibility, HAT.tint = nil, nil
      end
      wa.draw.quad(HAT)
    end
  end
  health_label.finish()
end

local function hatDropTick(h)
  local d = hatDrops[h.id]
  if not d then return end
  d.age = d.age + 1
  d.rot = d.rot + d.spin
  h:gfx{ angle = d.rot }
  if d.age >= HAT_DROP_FRAMES or h:in_water() then
    hatDrops[h.id] = nil
    h:remove()
  end
end

local function speedPx(s)
  return math.abs(s.vx) + math.abs(s.vy)
end

local function dropHat(a, s)
  s.hatLost = HAT_REGROW_FRAMES
  local h = wa.actors.spawn({
    sprite = M.HAT,
    x = s.x,
    y = s.y + hatY(s),
    vx = s.vx * 0.4 + rand(-2, 2),
    vy = s.vy * 0.4 - rand(2, 4),
    origin = "center",
    owner = s.owner,
    body = { shape = M.HAT, hits = { land = true }, hit_by = {} },
    gravity = 1,
    drown = true,
    on = { frame = hatDropTick },
  })
  if not h then return end
  h:gfx{ angle = s.gfxAngle or 0 }
  h.facing = s.facing
  h:gfx{ depth = HAT_DEPTH }
  local colour = TEAM_COLOUR[s.colour]
  if colour then h:gfx{ tint = colour & 0x00FFFFFF } end
  hatDrops[h.id] = {
    rot = s.gfxAngle or 0,
    spin = rand(5, 9) * (s.facing < 0 and -1 or 1),
    age = 0,
  }
end

local function updateHat(a, s, step)
  if (s.hatLost or 0) > 0 then s.hatLost = s.hatLost - step end
  local speed = speedPx(s)
  if not s.rogue and not s.dead and not s.spin and not s.softSpin
      and (s.hatLost or 0) <= 0 and s.wasChasing
      and speed < (s.lastSpeed or speed) - HAT_STOP_DIFF then
    dropHat(a, s)
  end
  s.lastSpeed = speed
  s.wasChasing = s.targetId ~= nil or s.angryId ~= nil
end

local function installHat()
  if hatHooked then return end
  if not (wa.on and wa.on.draw and wa.draw and wa.draw.quad) then
    wa.log("Keeper Bee: this build has no wa.on.draw/wa.draw.quad")
    return
  end
  hatHooked = true
  wa.on.draw(drawHats)
end

local MAX_PITCH_DEG = 90 * 0.7

-- One frame of the bee turning toward its desired angle.
local function turnToward(a, s)
  s.desiredAngle = math.max(-MAX_PITCH_DEG, math.min(MAX_PITCH_DEG, s.desiredAngle or 0))

  if s.rot < s.desiredAngle then
    s.rot = math.min(s.rot + ROT_SMOOTH_DEG, s.desiredAngle)
  elseif s.rot > s.desiredAngle then
    s.rot = math.max(s.rot - ROT_SMOOTH_DEG, s.desiredAngle)
  end

  if s.facing < 0 then
    s.gfxAngle = -s.rot
  else
    s.gfxAngle = s.rot
  end
  turn(a, s, s.gfxAngle)
end

-- Whether the bee has got no ROAM_STALL_PX nearer its roam point in
-- ROAM_STALL_FRAMES.
local function roamStalled(s)
  local d = distPx(s, s.arriveX, s.arriveY)
  if not s.roamBest or d < s.roamBest - ROAM_STALL_PX then
    s.roamBest, s.roamBestAt = d, s.ticks
  end
  return s.ticks - s.roamBestAt >= ROAM_STALL_FRAMES
end

-- The anger is over (its worm reached or dead): the bee roams from here.
local function calmDown(s)
  s.angryId, s.path, s.pathJob, s.pathAt = nil, nil, nil, nil
  s.startX, s.startY, s.arriveX, s.arriveY = s.x, s.y, nil, nil
end

-- Where an angry bee out of sight of its worm flies next: along its path,
-- searched afresh as the worm moves or the bee gets stuck. It holds where it
-- is while its first search runs, not flying at the worm through the land.
-- Nil once a search finds no way to the worm: it can't get there.
local function followPath(s, tx, ty)
  local job = s.pathJob
  if job and path.run(job, PATH_SLICE) then
    s.pathJob = nil
    if not job.path then return nil end
    s.path, s.pathI, s.pathAt = job.path, 1, s.angryTicks
    s.pathGoalX, s.pathGoalY = job.tx, job.ty
  end

  local d = distPx(s, tx, ty)
  if not s.bestDist or d < s.bestDist - ANGRY_STUCK_PX then
    s.bestDist, s.bestAt = d, s.angryTicks
  end
  local p = s.path
  if not s.pathJob then
    local stale = not p or s.angryTicks - s.pathAt >= ANGRY_REPATH_FRAMES
      or math.abs(tx - s.pathGoalX) + math.abs(ty - s.pathGoalY) > ANGRY_REPATH_MOVED_PX
      or s.angryTicks - s.bestAt >= ANGRY_STUCK_FRAMES
    if stale then
      s.pathJob = path.start(s.x, s.y, tx, ty)
      s.bestDist, s.bestAt = d, s.angryTicks
    end
  end

  if not p then
    if s.pathAt then return tx, ty end -- its path ran out near the worm
    return s.x, s.y
  end
  local i, n = s.pathI, #p.x
  while i <= n and distPx(s, p.x[i], p.y[i]) < WAYPOINT_PX do i = i + 1 end
  -- Now and then, a waypoint skipped when the next one is in plain view.
  if i < n and s.angryTicks % 3 == 0
      and path.clear_line(s.x, s.y, p.x[i + 1], p.y[i + 1], ANGRY_SIGHT_PX) then
    i = i + 1
  end
  s.pathI = i
  if i > n then
    s.path = nil
    return tx, ty
  end
  return p.x[i], p.y[i]
end

-- One frame of an angry bee: true when it reached its worm (stinging or
-- bursting).
local function angryChase(a, s, foe, step)
  local tx, ty = foe.x, foe.y
  if distPx(s, tx, ty) <= CONTACT_RADIUS_PX then
    calmDown(s)
    if not s.burstOnReach and startSting(a, s, foe) then return true end
    s.dead = true; log("[BEE] dead: reached the worm it was angry with")
    detonate(a, s)
    return true
  end
  s.angryTicks = s.angryTicks + step
  if s.angryTicks >= s.nextSight then
    s.nextSight = s.angryTicks + ANGRY_SIGHT_EVERY
    s.sees = path.clear_line(s.x, s.y, tx, ty, ANGRY_SIGHT_PX)
  end
  local gx, gy = tx, ty
  if not s.sees then
    gx, gy = followPath(s, tx, ty)
    -- No way to the worm (replay 2026-12-02 14.56.32: one sealed under the
    -- floor, and the bee pressed into the land above it): it calms down.
    if not gx then
      log("[BEE] calm: no way to the worm it was angry with")
      calmDown(s)
      return false
    end
  end
  steer(s, gx, gy, ANGRY_SPEED * s.chaseScale, ANGRY_STRENGTH)
  if s.angryTicks % 10 < step then playBuzz(a) end
  if s.vx ~= 0 or s.vy ~= 0 then
    s.desiredAngle = deg(wa.math.atan(s.vy, math.abs(s.vx) + 0.001))
  end
  return false
end

-- A map bee's route (see ROUTE). Its points are in s.points (its place
-- first) for a patrol; s.home and s.drop for a carry, with s.phase "wait",
-- "ride" or "back".

-- Slows to a hover where it is.
function mapBee.hold(s)
  setSpeed(s, s.vx * ROUTE.HOLD, s.vy * ROUTE.HOLD)
  s.desiredAngle = 0
end

-- Flies at (x, y), slowing over the last ROUTE.SLOWDOWN_PX when it's the end
-- of the way (`last`). A carrying bee keeps level, looking left or right the
-- way it flies, until it takes a worm.
function mapBee.flyAt(s, x, y, speed, last)
  if last then
    local d = distPx(s, x, y)
    if d < ROUTE.SLOWDOWN_PX then speed = speed * math.max(0.25, d / ROUTE.SLOWDOWN_PX) end
  end
  steer(s, x, y, speed * s.chaseScale, ROUTE.STRENGTH)
  if s.home and not s.rider then
    s.desiredAngle = 0
  elseif s.vx ~= 0 or s.vy ~= 0 then
    s.desiredAngle = deg(wa.math.atan(s.vy, math.abs(s.vx) + 0.001))
  end
end

-- Where a bee on its way to (gx, gy) flies next, along a path through the
-- widest openings (searched as it sets off, and afresh when it makes no
-- headway): "fly" and the point; "search" while the search runs (it holds);
-- "none" when the search found no way; "near" when, past its path, it gets no
-- nearer (as near as the land lets it). `off`: the path is for the point this
-- far below the bee, a ride's middle.
function mapBee.next(s, gx, gy, kind, off)
  if s.rjob then
    if not path.run(s.rjob, PATH_SLICE) then return "search" end
    local job = s.rjob
    s.rjob = nil
    if not job.path then return "none" end
    s.rpath, s.rpathI, s.rbest = job.path, 1, nil
  end
  if not s.rpath then
    s.rjob = path.start(s.x, s.y + off, gx, gy + off, kind)
    return mapBee.next(s, gx, gy, kind, off)
  end
  local p, i = s.rpath, s.rpathI
  local n = #p.x
  local reach = math.max(WAYPOINT_PX, speedPx(s))
  while i <= n and distPx(s, p.x[i], p.y[i] - off) < reach do i = i + 1 end
  -- Now and then, a waypoint skipped when the next one is in plain view, as
  -- wide as the path keeps (riding, clear of drums and mines too).
  if i < n and s.ticks % 3 == 0 and path.clear_line(s.x, s.y + off, p.x[i + 1], p.y[i + 1], path.CLEAR_PX,
      kind == path.RIDE and path.RIDE_WITH or nil) then
    i = i + 1
  end
  if i ~= s.rpathI then s.rpathI, s.rbest = i, nil end
  local x, y = gx, gy
  if i <= n then x, y = p.x[i], p.y[i] - off end
  local d = distPx(s, x, y)
  if not s.rbest or d < s.rbest - ROUTE.STUCK_PX then
    s.rbest, s.rbestAt = d, s.ticks
  elseif s.ticks - s.rbestAt >= ROUTE.STUCK_FRAMES then
    s.rbest = nil
    if i > n then return "near" end
    s.rpath = nil
    return "search"
  end
  return "fly", x, y
end

-- The way is searched afresh from where the bee is.
function mapBee.lose(s)
  s.rpath, s.rjob, s.rbest = nil, nil, nil
end

function mapBee.patrol(a, s)
  if s.wait > 0 then
    s.wait = s.wait - 1
    mapBee.hold(s)
    return
  end
  local pt = s.points[s.leg]
  local status, x, y = "near"
  if distPx(s, pt.x, pt.y) >= ROUTE.ARRIVE_PX then
    status, x, y = mapBee.next(s, pt.x, pt.y, path.ROUTE, 0)
  end
  if status == "fly" then
    mapBee.flyAt(s, x, y, ROUTE.SPEED, x == pt.x and y == pt.y)
    return
  end
  mapBee.hold(s)
  if status == "search" then return end
  if status == "none" then
    if not s.unreachable[s.leg] then
      s.unreachable[s.leg] = true
      local what = s.leg == 1 and "its place" or ("its patrol point " .. (s.leg - 1))
      wa.log(("Map bees: %s finds no way to %s; it goes on to the next point"):format(s.name, what))
    end
    s.wait = ROUTE.RETRY_FRAMES
  else
    s.wait = rand(ROAM_COOLDOWN_MIN, ROAM_COOLDOWN_MAX)
  end
  -- The next point: round the loop, or back the way it came at either end.
  local n = #s.points
  if s.backAndForth and n > 2 then
    if s.leg + s.dir > n or s.leg + s.dir < 1 then s.dir = -s.dir end
    s.leg = s.leg + s.dir
  else
    s.leg = s.leg % n + 1
  end
  mapBee.lose(s)
end

-- Lets the carried worm go, falling as it was moving, with control.
function mapBee.dropRider(s, vx, vy)
  local w = s.rider
  s.rider = nil
  if w and w.taken then w:release(vx, vy) end
  s.phase = "back"
  mapBee.lose(s)
end

-- The carried worm, under the bee where it fits and can get to.
function mapBee.hang(s, w)
  if w.facing ~= s.facing then w.facing = s.facing end
  for _, gap in ipairs(ROUTE.HANGS) do
    local x, y = s.x, s.y + gap
    if w:fits(x, y) and reachable(w, w.x, w.y, x, y) then
      w:carry(x, y)
      s.lag = 0
      return true
    end
  end
  s.lag = s.lag + 1
  return s.lag <= ROUTE.LAG_FRAMES
end

function mapBee.ride(a, s)
  local w = s.rider
  if not w.taken or w.hp <= 0 then
    -- WA has it now: a hit, a blast, a teleport, its death or the turn's end.
    log("[BEE] map: lost its worm on the way")
    s.rider, s.phase = nil, "back"
    mapBee.lose(s)
    mapBee.hold(s)
    return
  end
  if not mapBee.hang(s, w) then
    wa.log(("Map bees: %s let its worm go: the worm couldn't follow it"):format(s.name))
    mapBee.dropRider(s, 0, 0)
    mapBee.hold(s)
    return
  end
  local dx, dy = w.x - s.drop.x, w.y - s.drop.y
  if dx * dx + dy * dy <= ROUTE.DROP_PX * ROUTE.DROP_PX then
    mapBee.dropRider(s, 0, 0)
    mapBee.hold(s)
    return
  end
  local gx, gy = s.drop.x, s.drop.y - ROUTE.HANG_PX
  local status, x, y = mapBee.next(s, gx, gy, path.RIDE, ROUTE.HANG_PX / 2)
  if status == "fly" then
    mapBee.flyAt(s, x, y, ROUTE.RIDE_SPEED, x == gx and y == gy)
  else
    mapBee.hold(s)
    if status == "near" then
      mapBee.dropRider(s, 0, 0)
    elseif status == "none" then
      wa.log(("Map bees: %s let its worm go: no way on to its drop point"):format(s.name))
      mapBee.dropRider(s, 0, 0)
    end
  end
  if s.ticks % 15 == 0 then playBuzz(a, s.hum ~= nil) end
end

-- A waiting bee's way to its drop point with a worm under it, from its place,
-- looked for afresh as each turn starts (the last one's way kept until the
-- search ends): none, and it takes no worm.
function mapBee.freshRide(s)
  local job = s.rideJob
  if job then
    if not path.run(job, PATH_SLICE) then return end
    s.rideJob, s.ridePath = nil, job.path
    if not job.path and not s.rideLogged then
      wa.log(("Map bees: %s finds no way to its drop point with a worm under it; it carries none until it does")
        :format(s.name))
    end
    s.rideLogged = not job.path
  elseif s.rideTurn ~= mapBee.turns then
    s.rideTurn = mapBee.turns
    local off = ROUTE.HANG_PX / 2
    s.rideJob = path.start(s.home.x, s.home.y + off, s.drop.x, s.drop.y - off, path.RIDE)
  end
end

function mapBee.carry(a, s)
  if s.phase == "ride" then return mapBee.ride(a, s) end
  local h = s.home
  if s.phase == "back" then
    local status, x, y = "near"
    if distPx(s, h.x, h.y) >= ROUTE.ARRIVE_PX then
      status, x, y = mapBee.next(s, h.x, h.y, path.ROUTE, 0)
    end
    if status == "fly" then
      mapBee.flyAt(s, x, y, ROUTE.SPEED, x == h.x and y == h.y)
      return
    end
    mapBee.hold(s)
    if status == "none" then
      if not s.homeLogged then
        s.homeLogged = true
        wa.log(("Map bees: %s finds no way back to its place"):format(s.name))
      end
      s.phase, s.retry = "lost", ROUTE.RETRY_FRAMES
    elseif status == "near" then
      s.phase, s.homeLogged = "wait", false
      mapBee.lose(s)
    end
    return
  end
  if s.phase == "lost" then
    mapBee.hold(s)
    s.retry = s.retry - 1
    if s.retry <= 0 then s.phase = "back"; mapBee.lose(s) end
    return
  end

  -- Waiting at its place: knocked away from it, it flies back first.
  if distPx(s, h.x, h.y) > ROUTE.SLOWDOWN_PX then
    s.phase = "back"
    mapBee.lose(s)
    return
  end
  -- Right on it, it hovers: steering there would turn it about every frame.
  if distPx(s, h.x, h.y) > 4 then mapBee.flyAt(s, h.x, h.y, ROUTE.SPEED, true) else mapBee.hold(s) end
  if not s.drop then return end
  mapBee.freshRide(s)
  local w = wormById(mapBee.turnId)
  if not w then return end
  local near = distPx(s, w.x, w.y) <= ROUTE.PICKUP_PX
  -- A worm beside it as its turn starts is taken only once it has stepped away and back.
  if s.turnSeen ~= mapBee.turns then
    s.turnSeen = mapBee.turns
    s.blockedId = near and w.id or nil
  end
  if s.blockedId == w.id then
    if not near then s.blockedId = nil end
    return
  end
  if near and s.ridePath and not w.taken and w.hp > 0 and ROUTE.RIDEABLE[w.state or ""]
      and w:take({ turn = "run" }) then
    s.rider, s.phase, s.lag = w, "ride", 0
    s.rpath, s.rpathI, s.rjob, s.rbest = s.ridePath, 1, nil, nil
    playBuzz(a, s.hum ~= nil)
    log("[BEE] map: took worm " .. tostring(w.id))
  end
end

-- One frame of a map bee on its route, with no worm to go for. Back from a
-- chase, a spin or anger, it searches its way afresh from where it is; the
-- chase it may start gives up 410 px from where it left its route, as a
-- roaming bee's from its start.
function mapBee.step(a, s)
  local frame = wa.world.frame() or 0
  if s.routeFrame and frame - s.routeFrame > 1 then mapBee.lose(s) end
  s.routeFrame = frame
  s.startX, s.startY = s.x, s.y
  if s.home then mapBee.carry(a, s) else mapBee.patrol(a, s) end
end

-- `s` holds the body this frame read (readBody); the frame hands its speed
-- back (writeSpeed). `step`: the frames since this bee last thought (more
-- than 1 for an idle bee, see LOD_EVERY).
local function think(a, s, step)
  if s.freeMe then
    letGo(s, 0, 0)
    state[s.id] = nil
    a:remove()
    return
  end

  if s.dead and not s.spin and not s.softSpin then
    if s.sting or s.rider then letGo(s, 0, 0) end
    s.spin = true
    s.spinN = 0
  end

  updateHat(a, s, step)

  s.inWater = a:in_water()
  if s.inWater then
    setSpeed(s, 0, 1.5) s.desiredAngle = 45
    if s.sting or s.rider then letGo(s, 0, 0) end
    dropHat(a, s)
    updateAnim(a, s)
    return
  end

  checkClipping(a, s)

  if s.sting then
    stingTick(a, s)
    return
  end

  -- A bee carrying a worm takes a hit without a spin: it holds on.
  if s.rider and not s.dead then s.spin, s.softSpin, s.knocked = false, false, false end

  if s.spin or s.softSpin then
    -- The spin a bee's launch starts on its first frame is silent: a swarm
    -- placed at the round's start would buzz all at once.
    -- A humming bee's hum follows the spin's speed instead.
    if s.spinN == 0 then playBuzz(a, s.launched or s.hum ~= nil) end
    s.rot = (s.rot + (s.dead and 9 or 7)) % 360
    turn(a, s, s.rot)
    s.gfxAngle = s.rot
    if s.knocked then
      local keep = KNOCK_DRAG ^ step
      setSpeed(s, s.vx * keep, s.vy * keep)
    end
    s.spinN = s.spinN + 1
    if s.spinN >= SPIN_FRAMES then
      if s.dead then
        detonate(a, s)
        return
      end
      s.spin, s.softSpin, s.spinN, s.knocked = false, false, 0, false
    end
    return
  end

  if shouldStop(s) then
    setSpeed(s, 0, 0)
    return
  end

  s.ticks = (s.ticks or 0) + step

  updateAnim(a, s)

  -- A carrying bee waiting at its place keeps the way it came in: settling there doesn't turn it about.
  if s.vx ~= 0 and s.phase ~= "wait" then
    face(a, s, s.vx > 0 and 1 or -1)
  end

  if s.angryId then
    local foe = wormById(s.angryId)
    if foe and foe.hp > 0 then
      s.roamCooldown = 0
      if not angryChase(a, s, foe, step) then turnToward(a, s) end
      return
    end
    calmDown(s)
  end

  local target = wormById(s.targetId)

  if target and (target.hp <= 0 or target.taken
      or (not s.rogue and target.team == s.team)) then
    target = nil
    s.targetId = nil
  end

  if target then
    s.roamCooldown = 0

    if distPx(s, s.startX, s.startY) > ROAM_MAX_DIST_PX then
      s.targetId = nil
      s.homingDuration = 0
      s.lookoutCooldown = LOOKOUT_COOLDOWN_GIVEUP
      s.spin, s.spinN = true, 0
      return
    end

    local tdist = distPx(s, target.x, target.y)
    if tdist > HOMING_MAX_DIST_PX then
      s.targetId = nil
      s.homingDuration = 0
      s.lookoutCooldown = LOOKOUT_COOLDOWN_GIVEUP
      s.spin, s.spinN = true, 0
      return
    end

    s.homingDuration = (s.homingDuration or 0) + 1
    if s.homingDuration > HOMING_MAX_DURATION then
      s.targetId = nil
      s.homingDuration = 0
      s.lookoutCooldown = LOOKOUT_COOLDOWN_TIMEOUT
      s.spin, s.spinN = true, 0
      return
    end

    s.chaseCD = (s.chaseCD or 0) - 1
    if s.chaseCD <= 0 then
      steer(s, target.x, target.y, CHASE_SPEED * s.chaseScale, CHASE_STRENGTH)
      s.chaseCD = CHASE_STEER_EVERY
    end

    if tdist <= CONTACT_RADIUS_PX then
      if not s.burstOnReach and startSting(a, s, target) then return end
      s.dead = true; log("[BEE] dead: reached target")
      detonate(a, s)
      return
    end

    if s.homingDuration % 15 == 0 then
      playBuzz(a)
    end

    local vxpx, vypx = s.vx, s.vy
    if vxpx ~= 0 or vypx ~= 0 then
      s.desiredAngle = deg(wa.math.atan(vypx, math.abs(vxpx) + 0.001))
    end
  elseif s.route then
    s.homingDuration = 0
    mapBee.step(a, s)
  else
    s.homingDuration = 0

    if (s.roamCooldown or 0) > 0 then
      s.roamCooldown = s.roamCooldown - step
      s.desiredAngle = 0
      setSpeed(s, s.vx * ROAM_DAMP[step], s.vy * ROAM_DAMP[step])
      if s.roamCooldown <= 0 then
        pickRoamPoint(a, s)
      end
    elseif not s.arriveX then
      pickRoamPoint(a, s)
    elseif distPx(s, s.arriveX, s.arriveY) < ROAM_ARRIVE_PX then
      s.roamCooldown = rand(ROAM_COOLDOWN_MIN, ROAM_COOLDOWN_MAX)
    elseif roamStalled(s) then
      s.arriveX, s.roamBest = nil, nil
      s.roamCooldown = rand(ROAM_COOLDOWN_MIN, ROAM_COOLDOWN_MAX)
    else
      s.roamCD = (s.roamCD or 0) - 1
      if s.roamCD <= 0 then
        local baseSpeed = s.roamSpeed or ROAM_SPEED
        local speed = baseSpeed
        local dist = distPx(s, s.arriveX, s.arriveY)
        if dist < ROAM_SLOWDOWN_RADIUS_PX then
          local frac = dist / ROAM_SLOWDOWN_RADIUS_PX
          if frac < ROAM_SLOWDOWN_MIN_FRAC then
            frac = ROAM_SLOWDOWN_MIN_FRAC
          end
          speed = baseSpeed * frac
        end
        steer(s, s.arriveX, s.arriveY, speed, step == 1 and ROAM_STRENGTH or ROAM_PULL[step])
        s.roamCD = ROAM_STEER_EVERY
      end
      local vxpx, vypx = s.vx, s.vy
      if vxpx ~= 0 or vypx ~= 0 then
        s.desiredAngle = deg(wa.math.atan(vypx, math.abs(vxpx) + 0.001))
      end
    end
  end

  turnToward(a, s)
end

-- A tool that picks things up (the Gravity Gun) moves the bee, and its own
-- steering takes it back. A throw is a rise in speed the steering never
-- makes in a frame: the bee tumbles away, as from a knock.
local THROWN_PX = 4

local function speedOf(s)
  local vx, vy = s.vx, s.vy
  return math.sqrt(vx * vx + vy * vy)
end

-- Whether no living worm is within LOD_RADIUS_PX of (x, y).
local function farFromWorms(x, y)
  local r2 = LOD_RADIUS_PX * LOD_RADIUS_PX
  for i = 0, wormSpotCount - 1 do
    local dx, dy = wormSpots[i * 2 + 1] - x, wormSpots[i * 2 + 2] - y
    if dx * dx + dy * dy < r2 then return false end
  end
  return true
end

-- Roaming with nothing to wake it: no target, not knocked, burst, stinging,
-- sinking, bumped or buried, and no route to fly.
local function idle(s)
  return not (s.targetId or s.angryId or s.spin or s.softSpin or s.dead or s.sting or s.freeMe
    or s.stopMe or s.inWater or s.route) and s.bonk == 0 and s.clipFrames == 0
end

-- Whether the bee is within reach of the worm it's going for: there it may
-- come nearer the land than its 15 px.
local function nearFoe(s)
  local w = wormById(s.angryId or s.targetId)
  return w ~= nil and distPx(s, w.x, w.y) < CONTACT_RADIUS_PX * 2
end

-- A carrying map bee hums all the while instead of buzzing: the louder the
-- faster it flies, silent as it hovers, a little higher as it speeds up. Full
-- volume at its flying speed. A DLL without wa.sound.loop keeps the buzzes.
ROUTE.HUM = { FADE_MS = 80, STOP_MS = 150, LOW = 0.95, RISE = 0.07 }

function mapBee.hum(a, s)
  local HUM = ROUTE.HUM
  if not s.home or not wa.sound.loop then return end
  if s.dead or s.inWater or state[s.id] ~= s then
    if s.hum then s.hum:stop({ fade_ms = HUM.STOP_MS }) end
    s.hum = nil
    return
  end
  local t = speedOf(s) / (ROUTE.SPEED * SPEED_SCALE * s.chaseScale)
  local v = math.min(1, t)
  v = v * (2 - v) -- quick to rise from a hover
  local pitch = HUM.LOW + HUM.RISE * math.min(1.5, t)
  if not s.hum then
    s.hum = wa.sound.loop(a, M.HUM, { volume = v, pitch = pitch, fade_ms = HUM.FADE_MS })
    s.humV, s.humP = v, pitch
  elseif math.abs(v - s.humV) > 0.01 or math.abs(pitch - s.humP) > 0.002 then
    s.hum:set({ volume = v, pitch = pitch, fade_ms = HUM.FADE_MS })
    s.humV, s.humP = v, pitch
  end
end

local function brain(a, s, ev)
  if not s or state[s.id] ~= s then return end
  s.asleep = false
  refreshTargets()
  local step = 1 + (ev and ev.slept or 0)
  for _ = 2, step do -- the frames it slept through flapped and turned
    updateAnim(a, s)
    turnToward(a, s)
  end
  readBody(a, s)
  if s.angryId and (wa.world.frame() or 0) >= s.angryUntil then calmDown(s) end
  if s.pushVx then
    setSpeed(s, s.vx + s.pushVx, s.vy + s.pushVy)
    s.pushVx, s.pushVy = nil, nil
  end
  if s.lastSpeed and not s.dead and not s.sting
      and speedOf(s) > s.lastSpeed + THROWN_PX then
    s.softSpin, s.spinN = true, 0
  end
  think(a, s, step)
  s.launched = nil
  mapBee.hum(a, s)
  if state[s.id] == s then
    -- A carrying bee keeps to its ride's path, which leaves the worm under it room.
    if not (s.sting or s.inWater or s.rider) then keepClear(s, nearFoe(s)) end
    writeSpeed(a, s)
    s.lastSpeed = speedOf(s)
    if idle(s) and farFromWorms(s.x, s.y) and a.sleep then
      a:sleep(LOD_EVERY - 1, { near = LOD_RADIUS_PX })
      s.asleep = true
    end
  end
end

-- The living worm nearest the bee, of any team; the first listed on a tie.
local function nearestWorm(a)
  local best, bestDist2
  for _, w in ipairs(wa.worms.all()) do
    if w.hp > 0 then
      local dx, dy = w.x - a.x, w.y - a.y
      local d2 = dx * dx + dy * dy
      if not bestDist2 or d2 < bestDist2 then best, bestDist2 = w, d2 end
    end
  end
  return best
end

-- A stone's hit makes the bee angry with the worm nearest it then, a keeper
-- bee's own team's as much as any; a new stone, with the one nearest then.
-- A carrying map bee goes for no worm, angry or not.
local function provoke(a, s)
  if s.dead or s.passive then return end
  local worm = nearestWorm(a)
  if not worm then return end
  s.angryId, s.targetId, s.homingDuration = worm.id, nil, 0
  s.angryUntil = (wa.world.frame() or 0) + ANGRY_FRAMES
  s.path, s.pathJob, s.pathAt = nil, nil, nil
  s.angryTicks, s.nextSight, s.sees = 0, 0, false
  s.bestDist, s.bestAt = nil, 0
  if not s.spin and not s.softSpin then
    s.spin, s.spinN = true, SPIN_FRAMES - ANGRY_SPIN_FRAMES
  end
  wake(a, s)
end

-- The push waits for the bee's next think: a hit can arrive inside another
-- pack's call on this same bee (a stone's `bee:hit`), where writing `a.vx`
-- is refused.
local function hurt(a, ev)
  local s = state[a.id]
  if not s then return end
  -- Fresh out of a Bee drum: what burst the drum (a chain of drums, a
  -- cluster's bomblets) passes it by.
  if s.graceUntil and (wa.world.frame() or 0) < s.graceUntil then return end
  ev = ev or {}
  takeHit(a, s, ev.damage, ev.kind ~= "blast")
  s.pushVx = (s.pushVx or 0) + (ev.vx or 0) * 1.5
  s.pushVy = (s.pushVy or 0) + (ev.vy or 0) * 1.5
  if ANGERED_BY[ev.kind] then provoke(a, s) end
end

local function isEnemyWorm(s, other)
  if type(other) ~= "userdata" then return false end
  if other.kind ~= "worm" then return false end
  if not other.hp or other.hp <= 0 then return false end
  return s.rogue or other.team ~= s.team
end

local function onContact(a, ev)
  local s = state[a.id]
  if not s or s.dead or s.sting or s.passive then return end
  local other = ev and ev.other
  -- An angry bee has eyes only for the worm it's angry with, of any team.
  if s.angryId and (type(other) ~= "userdata" or other.id ~= s.angryId) then return end
  if (s.angryId and other.hp > 0) or isEnemyWorm(s, other) then
    readBody(a, s)
    if not s.burstOnReach and not s.spin and not s.softSpin and startSting(a, s, other) then
      writeSpeed(a, s)
      log("[BEE] sting: enemy worm contact id=" .. tostring(a.id))
    else
      log("[BEE] detonate: enemy worm contact id=" .. tostring(a.id))
      detonate(a, s)
    end
  end
end

local function bump(a, ev)
  local s = state[a.id]
  if not s or s.dead then return end
  wake(a, s)
  s.bonk = s.bonk + 1
  local limit = BONK_LIMIT
  if s.bonk > limit then
    s.spin, s.bonk = false, 0
    s.arriveX = nil -- a fresh roam point on the next frame
  end
end

function M.spawn_actor(opts)
  opts = opts or {}
  local owner = opts.owner or (wa.worms.all and wa.worms.all()[1])

  log("[ACTOR SPAWN] Attempting spawn at X=" .. tostring(opts.x) .. " Y=" .. tostring(opts.y))
  if not owner then return nil end
  local s -- the bee's state, made once it is spawned
  local body = wa.actors.spawn({
    sprite  = opts.sprite or M.SPRITE,
    x       = opts.x,
    y       = opts.y,
    -- A launch, unless the caller gives its own speed (the Bee drum's is gentle).
    vx      = opts.vx or rand(-4, 4) * SPEED_SCALE,
    vy      = opts.vy or rand(-6, -3) * SPEED_SCALE,
    origin  = opts.origin or "center",
    owner   = owner,
    persist = opts.persist ~= false,
    body    = { shape = M.BODY_MASK, hits = { land = true, worms = true },
                hit_by = { fire = true, blasts = true, bullets = true, arrows = true,
                          missiles = true, mines = true, actors = true } },
    grab    = "projectile",
    on      = { frame = opts.brain or function(a, ev) brain(a, s, ev) end,
                hit = hurt, touched = onContact, contact = bump },
  })

  if body then
    log("[ACTOR SPAWN] Successfully spawned actor ID=" .. tostring(body.id) ..
        " (Rogue=" .. tostring(opts.rogue or false) .. ")")
    s = {
      id              = body.id,
      asleep          = false, -- idle, it asked the engine to skip its next frames
      rogue           = opts.rogue or false,
      team            = opts.team or (owner and owner.team) or -1,
      colour          = opts.colour
        or (owner and owner.kind == "worm" and owner.alliance) or nil,
      owner           = owner,
      hp              = opts.hp or MAX_HP,
      maxHp           = opts.hp or MAX_HP,
      chaseScale      = opts.chase_scale or 1, -- the chase's speed, a factor
      -- opts.grace: frames after its spawn in which no hit reaches it
      graceUntil      = opts.grace and (wa.world.frame() or 0) + opts.grace or nil,
      burstOnReach    = opts.attack == "sting", -- bursts on reaching a worm, no carry
      dead            = false,
      freeMe          = false,
      stopMe          = false,
      spin            = false,
      softSpin        = false,
      spinN           = -10,
      bonk            = 0,
      bonkhome        = 0, -- set by the original, read by nothing
      rot             = 0,
      gfxAngle        = 0, -- last angle handed to `a:angle`, for the hat
      hatLost         = 0, -- frames until the hat grows back
      lastSpeed       = 0,
      launched        = true, -- its first frame: no buzz for the spin its launch starts
      wasChasing      = false,
      supercharged    = false,
      startX          = opts.x,
      startY          = opts.y,
      arriveX         = opts.x,
      arriveY         = opts.y,
      lastSafeX       = opts.x,
      lastSafeY       = opts.y,
      roamCooldown    = 0,
      roamSpeed       = nil,
      desiredAngle    = 0,
      targetId        = nil,
      sprnum          = 1,
      animTick        = 0,
      roamFailStreak  = 0,
      clipFrames      = 0,
      homingDuration  = 0,
      lookoutCooldown = 0,
      ambientBuzzCD   = rand(30, 60), -- set by the original, read by nothing
    }
    state[body.id] = s
  else
    log("[ACTOR SPAWN ERROR] wa.actors.spawn returned nil!")
  end
  return body
end

-- `opts`: the swarm's settings for its bees: hp, chase_scale, attack.
function M.spawn_map_bees(quantity, ownerWorm, opts)
  opts = opts or {}
  quantity = math.max(1, math.floor(quantity or BEE_SPAWN_QUANTITY))
  if not ownerWorm then
    wa.log("[BEE SPAWN] no worm to seed from")
    return 0
  end

  local size = wa.world.size()
  local levelSX = math.floor(size.w)
  local waterY = math.floor(wa.world.water())
  if waterY <= 0 then waterY = math.floor(size.h) end
  local sliceWidth = math.floor(levelSX / quantity)
  local planted = 0
  -- The map's object clearers that clear bees (wf-lib/map_clear): no bee starts in one.
  local clearers = require("wf-lib/map_clear")
  local cleared = clearers.zones("bees")

  log("[BEE SPAWN] Starting slice spawner. Quantity=" .. tostring(quantity) ..
      " MapWidth=" .. tostring(levelSX) .. " WaterY=" .. tostring(waterY) ..
      " SliceWidth=" .. tostring(sliceWidth))

  for currentSlice = 0, quantity - 1 do
    local sliceAttempts = 0
    local spawnedInSlice = false

    local sliceStart = currentSlice * sliceWidth
    local sliceEnd = sliceStart + sliceWidth

    if sliceStart < 30 then sliceStart = 30 end
    if sliceEnd > levelSX - (30) then sliceEnd = levelSX - (30) end
    if sliceEnd < sliceStart then sliceEnd = sliceStart end

    while sliceAttempts < BEE_SPAWN_TRIES_PER_SLICE and not spawnedInSlice do
      sliceAttempts = sliceAttempts + 1

      local tryX = rand(sliceStart, sliceEnd)
      local tryY = rand(SPAWN_TOP_MARGIN_PX, math.max(SPAWN_TOP_MARGIN_PX + 1, (waterY) - 100))
      local traceEndY = waterY - (90)

      local hit = wa.land.trace(tryX, tryY, tryX, traceEndY)

      if hit and hit.hit and isClearOfTerrain(hit.x, hit.y - 8, 4) and ownerWorm:fits(hit.x, hit.y - 8) then
        local spawnX = hit.x
        local spawnY = hit.y - 8

        spawnX, spawnY = checkSpawnPointNoLOS(ownerWorm, spawnX, spawnY, 130, 14)
        if spawnX ~= nil and not clearers.covers(cleared, spawnX, spawnY) then
          M.spawn_actor({
            x     = spawnX,
            y     = spawnY,
            owner = ownerWorm,
            rogue = true,
            hp    = opts.hp,
            chase_scale = opts.chase_scale,
            attack = opts.attack,
          })
          spawnedInSlice = true
          planted = planted + 1
          log("[BEE SPAWN] Slice #" .. tostring(currentSlice) .. " SUCCESS on attempt #" .. tostring(sliceAttempts))
        end
      end
    end

    if not spawnedInSlice then
      log("[BEE SPAWN] Slice #" .. tostring(currentSlice) .. " FAILED to find valid terrain clearance!")
    end
  end

  wa.log(("[BEE SPAWN] %d/%d map bees placed"):format(planted, quantity))
  return planted
end

M.spawnRandomBees = M.spawn_map_bees

local function loadHealthLabel()
  wa.assets.load({ sprites = { health_label.SHEET }, gpu_prefix = NS .. "sprites/health/" })
end

-- For another pack's code: from its install, before it calls `spawn_actor`.
-- Loads the bee's art and buzzes for that pack and draws its bees' hats,
-- glows and health. Its bees are its own: they aren't the swarm's.
function M.install_spawner()
  wa.assets.load({ sprites = { M.SPRITE, M.HAT, M.ANGRY_GLOW }, sounds = M.SOUNDS,
                   gpu_prefix = NS .. "sprites/" })
  loadHealthLabel()
  installHat()
end

function M.install_weapon(ctx)
  local hp = ctx.option("bee_health")
  local chase_scale = ctx.option("bee_speed") / 100
  local attack = ctx.option("bee_attack")
  wa.assets.load({ sprites = { M.HAT, M.ANGRY_GLOW }, gpu_prefix = NS .. "sprites/" })
  loadHealthLabel()
  installHat()
  wa.weapons.replace({
    name      = "Keeper Bee",
    copy_from = "stock.bazooka",
    panel_icon = "sprites/beeico.png",
    is_weapon = true,
    sprites   = { M.SPRITE },
    worm_sprites = M.WORM_SPRITES,
    params    = { gpu_prefix = NS .. "sprites/" },
    sounds    = M.SOUNDS,
    on_fire = function(fire)
      local worm = fire.worm
      playBuzz(worm)

      local sx, sy = checkSpawnPoint(worm, fire.x, fire.y, worm.x, worm.y, 95, 14, true)
      if not sx then
        sx, sy = worm.x, worm.y - 5
      end

      M.spawn_actor({
        x     = sx,
        y     = sy,
        owner = worm,
        rogue = false,
        hp    = hp,
        chase_scale = chase_scale,
        attack = attack,
      })
    end,
  })
end

-- How many map bees a density from 0 to 100 asks for, by the map's area: at 100, 20 on a
-- 1920 x 696 map and 250 on a 7680 x 4176 one, in a straight line between them (10 at no area),
-- and no more than 250 past it. Integers only, the same on every machine.
local SMALL_AREA, LARGE_AREA = 1920 * 696, 7680 * 4176
local SMALL_BEES, LARGE_BEES = 20, 250
function M.bees_for_density(density, w, h)
  local area = math.min(w * h, LARGE_AREA)
  local span = LARGE_AREA - SMALL_AREA
  local at_100 = SMALL_BEES * span + (LARGE_BEES - SMALL_BEES) * (area - SMALL_AREA) -- x span
  return (density * at_100 + 50 * span) // (100 * span)
end

function M.install_swarm(ctx)
  wa.assets.load({ sprites = { M.SPRITE, M.HAT, M.ANGRY_GLOW }, sounds = M.SOUNDS,
                   gpu_prefix = NS .. "sprites/" })
  loadHealthLabel()
  installHat()

  local on = ctx.option("spawn_map_bees")
  local density = ctx.option("bee_density")
  local bees = {
    hp = ctx.option("bee_health"),
    chase_scale = ctx.option("bee_speed") / 100,
    attack = ctx.option("bee_attack"),
  }
  wa.log(("Keeper Bee swarm: %s, density %d, %d health, %d%% speed, %s")
    :format(on and "on" or "off", density, bees.hp, ctx.option("bee_speed"), bees.attack))
  if not on or density <= 0 then return end

  wa.on.turn_start(function(ev)
    if swarmPlanted then return end
    local size = wa.world.size()
    local amount = M.bees_for_density(density, size.w, size.h)
    if amount <= 0 then swarmPlanted = true; return end
    if M.spawn_map_bees(amount, ev.worm, bees) > 0 then swarmPlanted = true end
  end)
end

M.MAP_KIND = "spawn.bee"

-- One map bee, spawned at its place, its route set up. Its place and points
-- in the land, a patrol with no points and a carry whose drop point is its
-- own place are the map's to fix: logged, and flown as they are.
local function placeMapBee(o, owner)
  local p = o.params
  local name = o.name ~= "" and o.name or ("bee " .. o.index)
  local function inLand(x, y) return not path.clear_at(x, y, path.FIT_PX) end
  if inLand(o.x, o.y) then wa.log(("Map bees: %s is in the land"):format(name)) end
  local a = M.spawn_actor({ x = o.x, y = o.y, vx = 0, vy = 0, owner = owner, rogue = true,
    hp = p.health, chase_scale = p.speed_pct / 100, attack = p.attack })
  if not a then
    wa.log(("Map bees: %s couldn't be placed"):format(name))
    return nil
  end
  local s = state[a.id]
  s.name = name
  if p.mode == "patrol" then
    s.route, s.points, s.leg, s.dir, s.wait = true, { { x = o.x, y = o.y } }, 1, 1, 0
    s.backAndForth, s.unreachable = p.route_end == "back and forth", {}
    for i, pt in ipairs(p.route or {}) do
      s.points[i + 1] = { x = pt.x, y = pt.y }
      if inLand(pt.x, pt.y) then wa.log(("Map bees: %s's patrol point %d is in the land"):format(name, i)) end
    end
    if #s.points == 1 then
      wa.log(("Map bees: %s patrols with no points: it stays at its place"):format(name))
    else
      s.leg = 2
    end
  elseif p.mode == "carry" then
    s.route, s.passive, s.phase, s.lag = true, true, "wait", 0
    s.home = { x = o.x, y = o.y }
    local drop = p.drop
    if drop.x == o.x and drop.y == o.y then
      wa.log(("Map bees: %s's drop point is its own place: it carries no worm"):format(name))
    else
      s.drop = { x = drop.x, y = drop.y }
      if owner and not owner:fits(drop.x, drop.y) then
        wa.log(("Map bees: %s's drop point is in the land: a worm can't be let go there"):format(name))
      end
    end
  end
  return s
end

-- The bees a map's layer places (spawn.bee), no team's, at the first turn
-- start: roaming, patrolling or carrying, each with its own health, speed
-- and attack. A bee in one of the map's object clearers isn't placed.
function M.install_map()
  local clearers = require("wf-lib/map_clear")
  local cleared = clearers.zones("bees")
  local list = {}
  for _, o in ipairs(wa.map.objects(M.MAP_KIND)) do
    if clearers.covers(cleared, o.x, o.y) then
      wa.log(("Map bees: %s is in an object clearer, so it isn't placed"):format(o.name ~= "" and o.name or ("bee " .. o.index)))
    else
      list[#list + 1] = o
    end
  end
  if #list == 0 then return end
  local sounds = { M.HUM } -- a carrying bee's
  for _, snd in ipairs(M.SOUNDS) do sounds[#sounds + 1] = snd end
  wa.assets.load({ sprites = { M.SPRITE, M.HAT, M.ANGRY_GLOW }, sounds = sounds,
                   gpu_prefix = NS .. "sprites/" })
  loadHealthLabel()
  installHat()

  local placed = false
  mapBee.turns = 0
  wa.on.turn_start(function(ev)
    if mapBee.turnOpen then return end
    mapBee.turnOpen, mapBee.turns = true, mapBee.turns + 1
    if placed then return end
    placed = true
    local count = { roam = 0, patrol = 0, carry = 0 }
    for _, o in ipairs(list) do
      if placeMapBee(o, ev.worm) then count[o.params.mode] = (count[o.params.mode] or 0) + 1 end
    end
    wa.log(("Map bees: %d roaming, %d patrolling, %d carrying"):format(count.roam, count.patrol, count.carry))
  end)
  wa.on.turn_end(function() mapBee.turnOpen = false end)
end

return M
