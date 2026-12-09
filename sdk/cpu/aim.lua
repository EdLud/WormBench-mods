-- wf-lib/cpu/aim: the path search for a launched or thrown weapon, for
-- packs that play computer teams' turns (Core utilities' CPU teams).
--
-- The same idea as WA's AI (0x54BFD0): for a flight time, solve the
-- launch speed that lands on the target under constant gravity and wind,
-- turn it into the aim and power a worm can give it, and fly that path
-- frame by frame against the land. Pure functions: the land is the `trace`
-- passed in (`wa.land.trace` in a match), so a test can give its own.

local M = {}

M.AIM_STEP = 180 / 128 -- degrees WA's aim moves a frame
M.POWER_STEP = 0x369 / 65536 -- power a frame of charging adds (0x5177C4)
local SEGMENT = 2 -- frames a land trace covers

local function round(x)
  return math.floor(x + 0.5)
end

-- The aim and power a worm can give, nearest to a launch speed (vx, vy):
-- WA's aim is in steps of AIM_STEP, its power in frames of charging.
function M.quantize(vx, vy, top_speed, charged)
  local facing = vx >= 0 and 1 or -1
  local aim = math.deg(math.atan(-vy, math.abs(vx)))
  aim = math.max(-90, math.min(90, round(aim / M.AIM_STEP) * M.AIM_STEP))
  local hold, power = 1, 1
  if charged then
    local wanted = math.sqrt(vx * vx + vy * vy) / top_speed
    hold = math.max(1, math.ceil(wanted / M.POWER_STEP - 1e-9))
    power = math.min(1, hold * M.POWER_STEP)
  end
  return facing, aim, power, hold
end

-- The launch speed for an aim (degrees, up from level, the way `facing`
-- points) and a power.
function M.velocity(facing, aim, power, top_speed)
  local s, a = power * top_speed, math.rad(aim)
  return facing * s * math.cos(a), -s * math.sin(a)
end

-- Fly from (x, y) for at most `frames`, speed added before each move as
-- WA's gravity is. Returns where it ends, after how many frames, whether it
-- met the land there, or nil when it leaves the map or reaches the water.
function M.fly(env, x, y, vx, vy, ax, ay, frames, trace)
  local sx, sy = x, y
  for n = 1, frames do
    vx, vy = vx + ax, vy + ay
    x, y = x + vx, y + vy
    if y >= env.water or x < env.left or x > env.right then
      return nil
    end
    if n % SEGMENT == 0 or n == frames then
      env.traces = (env.traces or 0) + 1
      local hx, hy = trace(sx, sy, x, y)
      if hx then return hx, hy, n, true end
      sx, sy = x, y
    end
  end
  return x, y, frames, false
end

-- The ways to try a shot: flight times for a charged launch (each fuse for
-- one that bounces until its fuse), angles for one of fixed power.
function M.cases(shot, from, to)
  local out = {}
  if not shot.charged then
    for aim = -80, 85, 4 * M.AIM_STEP do out[#out + 1] = { angle = aim } end
    return out
  end
  if shot.fuse then
    for fuse = 1, 5 do out[#out + 1] = { n = 50 * fuse, fuse = fuse } end
    return out
  end
  local dx, dy = to.x - from.x, to.y - from.y
  local first = math.max(4, math.floor(math.sqrt(dx * dx + dy * dy) / shot.speed))
  for n = first, math.min(first + 200, 300), 6 do out[#out + 1] = { n = n } end
  return out
end

-- One case: the shot a worm can give for it and where it ends (x, y), or
-- nil when it can't reach or is lost. `env`: g and w (gravity and wind, px
-- a frame squared), water, left, right.
function M.evaluate(shot, env, from, to, case, trace)
  local ax, ay = env.w * shot.wind, env.g * shot.gravity
  local facing, aim, power, hold
  if case.angle then
    facing = to.x >= from.x and 1 or -1
    aim, power, hold = case.angle, 1, 1
  else
    local n = case.n
    local vx = (to.x - from.x - ax * n * (n + 1) / 2) / n
    local vy = (to.y - from.y - ay * n * (n + 1) / 2) / n
    if math.sqrt(vx * vx + vy * vy) > shot.speed * 1.001 then return nil end
    facing, aim, power, hold = M.quantize(vx, vy, shot.speed, true)
    if power < 0.05 then return nil end
  end
  local vx, vy = M.velocity(facing, aim, power, shot.speed)
  local limit = shot.fuse and 50 * (case.fuse or 3) or (case.n or 200) + 100
  local x, y, n, hit = M.fly(env, from.x, from.y, vx, vy, ax, ay, limit, trace)
  if not x then return nil end
  if not shot.fuse and not hit then return nil end
  return { facing = facing, aim = aim, power = power, hold = hold, fuse = case.fuse, x = x, y = y, frames = n }
end

return M
