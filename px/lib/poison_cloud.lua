-- A lingering cloud: puffs that drift, bounce off the land and poison the
-- worms they touch. The Toxic Grenade's cloud, the Poison Grenade's, and the
-- Smoke Grenade's, which poisons nobody.

local cloud = {}
local clouds = {}
local SMOKE = "sprites/toxic_grenade/smoke.png"
local FINISH_TURN = 55
local pending_end
local abs = math.abs

cloud.sprites = { SMOKE }

local function finish_candidate(confirmed)
  local ending = pending_end
  pending_end = nil
  if not ending then return end
  if not confirmed then
    for _, w in ipairs(wa.worms.all()) do if w.turn then return end end
  end
  for _, s in ipairs(ending) do s.turns = s.turns - 1 end
end
local function random_signed()
  return wa.random(-10000, 10000) / 10000
end

-- Puffs that ran out, reused for new ones. A puff lives about 5 seconds,
-- long enough for Lua's collector to count it as old, and old garbage
-- waits for a full collection. `spin` and `scale` are the puff's look,
-- picked when it's first drawn; the simulation never reads them.
local spare, spares = {}, 0

local function puff(x, y, speed)
  local p
  if spares > 0 then
    p = spare[spares]; spare[spares] = nil; spares = spares - 1
  else
    p = { x = 0, y = 0, age = 0, life = 0, vx = 0, vy = 0, spin = false, scale = false }
  end
  p.x, p.y, p.age = x, y, 0
  p.life = 240 + 40 * random_signed()
  p.vx = speed * random_signed()
  p.vy = speed * random_signed()
  p.spin, p.scale = false, false
  return p
end

local wx, wy, ww, wn = {}, {}, {}, nil
local function gather()
  wn = 0
  for _, w in ipairs(wa.worms.all()) do
    if w.hp > 0 then wn = wn + 1; wx[wn], wy[wn], ww[wn] = w.x, w.y, w end
  end
end

local function move(p, poison, random, solid)
  local x, y, vx, vy = p.x, p.y, p.vx, p.vy
  local age = p.age + 1
  p.age = age
  for _ = 1, 128 do
    if not solid(x + vx, y + vy) then break end
    if random(0, 1) == 0 then
      vx = vy * -0.94; vy = vx * 0.94
    else
      vx = vy * 0.94; vy = vx * -0.94
    end
    if abs(vx) < 0.1 and abs(vy) < 0.1 then break end
  end
  if poison > 0 and age % 8 == 0 then
    if not wn then gather() end
    for k = 1, wn do
      if abs(wx[k] - x) < 20 and abs(wy[k] - y) < 20 then ww[k]:poison(poison) end
    end
  end
  p.x, p.y = x + vx, y + vy
  p.vx = vx * 0.995 + 0.05 * (random(-10000, 10000) / 10000)
  p.vy = (vy - 0.02) * 0.995 + 0.05 * (random(-10000, 10000) / 10000)
end

-- A cloud at (x, y), its actor owned by `worm` (else the first worm).
-- `turns`: how many turn ends it keeps puffing, `count` puffs every `every`
-- frames (6 and 8); nil puffs nothing more. `puffs`: how many it starts with.
-- `speed`: a new puff's top speed each way (3). `poison`: what a touch
-- poisons by (0: nobody). `color`: 0xRRGGBB of the puffs. `size`: { from, to },
-- a puff's size at birth and at the end of its life (0.75, 1.75).
function cloud.release(spec)
  local owner
  for _, w in ipairs(wa.worms.all()) do
    owner = owner or w
    if spec.worm and w.id == spec.worm.id then owner = w; break end
  end
  if not owner then return end
  local size = spec.size or { 0.75, 1.75 }
  local s = { x = spec.x, y = spec.y, age = 0, turns = spec.turns or -1, puffs = {},
    poison = spec.poison or 2, color = spec.color or 0x80DC80,
    every = spec.every or 8, count = spec.count or 6, speed = spec.speed or 3,
    size_from = size[1], size_to = size[2] }
  for _ = 1, spec.puffs or 0 do s.puffs[#s.puffs + 1] = puff(s.x, s.y, s.speed) end
  local function step(a)
    finish_candidate(false)
    local puffs, random, solid = s.puffs, wa.random, wa.land.solid
    local n, kept = #puffs, 0
    wn = nil
    for i = 1, n do
      local p = puffs[i]
      move(p, s.poison, random, solid)
      if p.age <= p.life then
        kept = kept + 1; puffs[kept] = p
      else
        spares = spares + 1; spare[spares] = p
      end
    end
    for i = kept + 1, n do puffs[i] = nil end
    if s.turns >= 0 then
      if s.age % s.every == 0 then
        for _ = 1, s.count do puffs[#puffs + 1] = puff(s.x, s.y, s.speed) end
      end
      s.age = s.age + 1
    elseif #puffs == 0 then
      for i, c in ipairs(clouds) do if c == s then table.remove(clouds, i); break end end
      a:remove()
    end
  end
  s.actor = wa.actors.spawn{ sprite = false, owner = owner, x = s.x, y = s.y, persist = true, light = false, on = step }
  clouds[#clouds + 1] = s
end

function cloud.setup()
  wa.on.worm_message(function(_, msg)
    if msg == wa.msg.TURN_STARTED then
      finish_candidate(true)
    elseif not pending_end then
      pending_end = {}
      for _, s in ipairs(clouds) do pending_end[#pending_end + 1] = s end
    end
  end, { msgs = { FINISH_TURN, wa.msg.TURN_STARTED } })
  -- One brush and one list of boxes, refilled each frame: no tables made.
  local MAX = 4096 * 7
  -- Depth 0 and over the worms' labels: only fog and HUD items such as the crosshair cover a cloud.
  -- DLLs up to 1.0.0 lack `over_labels` and draw the labels over it.
  local ok, PUFF = pcall(wa.draw.brush, { sprite = SMOKE, depth = 0, over_labels = true })
  if not ok then PUFF = wa.draw.brush{ sprite = SMOKE, depth = 0 } end
  local list = {}
  wa.on.draw(function()
    if not clouds[1] then return end
    local floor = math.floor
    local n = 0
    for _, s in ipairs(clouds) do
      if s.actor.id ~= 0 then
        local puffs, color, from, to = s.puffs, s.color, s.size_from, s.size_to
        for i = 1, #puffs do
          local p = puffs[i]
          local spin, size = p.spin, p.scale
          if not spin then
            spin = wa.draw.random() * 6
            size = from + 0.1 * (wa.draw.random() * 2 - 1)
            p.spin, p.scale = spin, size
          end
          local age = p.age
          local t = age / p.life
          if t > 1 then t = 1 end
          local side = 32 * (size + (to - size) * t)
          list[n + 1], list[n + 2], list[n + 3], list[n + 4] = p.x, p.y, side, side
          list[n + 5], list[n + 6], list[n + 7] = spin + age * 0.05, 0, floor(255 - 220 * t) * 0x1000000 + color
          n = n + 7
          if n == MAX then PUFF:boxes(list, 4096); n = 0 end
        end
      end
    end
    if n > 0 then PUFF:boxes(list, n // 7) end
  end)
end

return cloud
