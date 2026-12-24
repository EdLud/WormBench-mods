-- Reusable portal pairs.

local default_velocity = require("lib/portal_velocity")
local Network = {}
Network.__index = Network
local OFFSET = { {0,1}, {-1,1}, {-1,0}, {-1,-1}, {0,-1}, {1,-1}, {1,0}, {1,1} }
local function trunc(x) return x >= 0 and math.floor(x) or -math.floor(-x) end

local function direction(nx, ny)
  if ny >= 0.95 then return 1 end
  if nx < 0 and ny > 0.25 and ny < 0.97 then return 2 end
  if nx <= -0.90 then return 3 end
  if nx < 0 and ny < -0.20 and ny > -0.97 then return 4 end
  if ny <= -0.97 then return 5 end
  if nx > 0 and ny < -0.20 and ny > -0.97 then return 6 end
  if nx >= 0.97 then return 7 end
  if nx > 0 and ny > 0.25 and ny < 0.97 then return 8 end
  -- The sliver between 7 and 8 (nx just under 0.97, ny just under 0.25).
  if nx > 0 and ny > -0.20 and ny <= 0.25 then return 7 end
end
local function inside(p, x, y)
  return x > p.x - p.w / 2 and x < p.x + p.w / 2
     and y > p.y - p.h / 2 and y < p.y + p.h / 2
end
-- The part lo..hi of the move still inside the box along one axis, or nil once none is.
local function slab(lo, hi, a, v, centre, size)
  local left, right = centre - size / 2, centre + size / 2
  if v == 0 then
    if a <= left or a >= right then return nil end
    return lo, hi
  end
  local t0, t1 = (left - a) / v, (right - a) / v
  if t0 > t1 then t0, t1 = t1, t0 end
  lo, hi = math.max(lo, t0), math.min(hi, t1)
  if lo >= hi then return nil end
  return lo, hi
end
local function crossing(p, x, y, vx, vy)
  if inside(p, x, y) then return 0 end
  local lo, hi = slab(0, 1, x, vx, p.x, p.w)
  if not lo then return nil end
  lo = slab(lo, hi, y, vy, p.y, p.h)
  if not lo then return nil end
  return lo < 1 and lo or nil
end
-- "kind:id", made once a body: every body is looked up every frame it moves.
local keys = {}
local function identity(body)
  local kind = body.kind or "worm"
  local by_id = keys[kind]
  if not by_id then by_id = {}; keys[kind] = by_id end
  local id = body.id
  local key = by_id[id]
  if not key then key = kind .. ":" .. tostring(id); by_id[id] = key end
  return key
end

function Network.new(options)
  options = options or {}
  return setmetatable({ pairs = {}, order = {}, last_exit = {}, age = 0,
    width = (options.width or 40), height = (options.height or 50),
    offset = (options.offset or 10),
    velocity = options.velocity or default_velocity,
    clearance = options.clearance,
    on_transport = options.on_transport,
    grace = options.grace or 150,
  }, Network)
end

function Network:place(group, colour, x, y, nx, ny, team_colour)
  local dir = direction(nx, ny)
  if not dir then return nil end
  assert(colour == 1 or colour == 2)
  local pair = self.pairs[group] or { active = true }
  local other = pair[3 - colour]
  if other and math.abs(x - other.x) < other.w / 2 + 10
    and math.abs(y - other.y) < other.h / 2 + 10 then return nil end
  local fresh = pair[colour] == nil
  local p = pair[colour] or {}
  p.group, p.colour, p.team_colour = group, colour, team_colour
  p.x, p.y = x + OFFSET[dir][1] * self.offset, y + OFFSET[dir][2] * self.offset
  p.draw_x, p.draw_y, p.dir, p.nx, p.ny = x, y, dir, nx, ny
  p.w, p.h = self.width, self.height
  p.exit_x, p.exit_y = p.x, p.y
  if dir == 2 or dir == 4 or dir == 6 or dir == 8 then
    p.exit_x = p.x + OFFSET[dir][1] * (p.w / 2 - 5)
    p.exit_y = trunc(p.y + OFFSET[dir][2] * p.h / 6)
  end
  pair[colour] = p
  if not self.pairs[group] then
    self.pairs[group] = pair
    local order = self.order
    order[#order + 1] = group
    table.sort(order)
  end
  return p, fresh
end

-- The groups with a pair, in order: wa.sorted(self.pairs), kept as pairs are placed.
function Network:groups() return self.order end

-- Whether a pair carries what goes in: both ends placed, not closed, not down from an EMP.
function Network:open(pair)
  return pair.active and not pair.emp and pair[1] ~= nil and pair[2] ~= nil
end
-- The portal `body` came out of, while it's still in it: that one won't send it until it leaves.
function Network:held(body)
  local last = self.last_exit[identity(body)]
  return last and inside(last, body.x, body.y) and last or nil
end
function Network:active(group, on)
  local pair = self.pairs[group]
  if pair then pair.active = on ~= false end
end
-- The EMP: the pairs there are now stop carrying anything (true) until electronics come back (false).
function Network:emp(off)
  for _, group in ipairs(self.order) do
    local pair = self.pairs[group]
    if off then pair.emp = true else pair.emp = nil end
  end
end
function Network:turn_start()
  for _, group in ipairs(self.order) do
    local pair = self.pairs[group]
    pair.active, pair.ended_at = true, nil
  end
end
function Network:turn_end()
  for _, group in ipairs(self.order) do
    local pair = self.pairs[group]
    pair.ended_at = self.age
    if self.grace == 0 then pair.active = false end
  end
end
function Network:tick()
  self.age = self.age + 1
  for _, group in ipairs(self.order) do
    local pair = self.pairs[group]
    if pair.ended_at and self.age - pair.ended_at > self.grace then pair.active = false end
  end
end
function Network:move(body)
  local kind = body.kind or "worm"
  if kind == "worm" and (body.hp <= 0 or body.taken) then return false end
  local key = identity(body)
  local x, y, vx, vy = body.x, body.y, body.vx, body.vy
  local last = self.last_exit[key]
  if last then
    if inside(last, x, y) then return false end
    self.last_exit[key] = nil
  end
  local entry, exit, best
  for _, group in ipairs(self.order) do
    local pair = self.pairs[group]
    if self:open(pair) then
      for colour = 1, 2 do
        local p = pair[colour]
        local t = crossing(p, x, y, vx, vy)
        if t and (not best or t < best) then entry, exit, best = p, pair[3-colour], t end
      end
    end
  end
  if not entry then return false end
  if best > 0 then
    local hit = wa.land.trace(x, y, x + vx * best, y + vy * best)
    if hit and hit.hit then return false end
  end
  local tx, ty = exit.exit_x, exit.exit_y
  if self.clearance then
    tx, ty = self.clearance(body, exit)
    if not tx then return false end
  elseif not body:fits(tx, ty, "terrain") then
    wa.land.cut({x = tx, y = ty, shape = "circle", radius = 15})
    if not body:fits(tx, ty, "terrain") then return false end
  end
  local nvx, nvy, facing = self.velocity(kind, entry.dir, exit.dir, vx, vy, body.facing)
  local spec = { x = tx, y = ty, vx = nvx, vy = nvy }
  if kind == "worm" then spec.facing = facing end
  if not body:warp(spec) then return false end
  self.last_exit[key] = exit
  if self.on_transport then self.on_transport(body, entry, exit) end
  return true
end
Network.direction, Network.inside, Network.crossing = direction, inside, crossing
return Network
