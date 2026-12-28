-- Checkpoints: gates a map's layer places (core.checkpoint, wa.map) that the turn's worm passes in their
-- order, and the respawn zones (core.respawn_zone) a worm goes back to when it loses control after passing one.
--
-- A checkpoint is passed when the worm whose turn it is touches it while it has control: its middle, or a
-- point 6 px from it up, down, left or right, along its path that frame. Checkpoints go by their number: a
-- worm passes number 2 only once number 1 is passed for it, and several checkpoints with one number are a
-- fork, any one of them will do. Whose pass it is is the checkpoint's own: All worms (one worm passing it
-- passes it for every worm), Each worm, or Each coalition (one worm passes it for its team colour).
--
-- A worm loses control by WA's rule (TurnManager 0x56044C: its hit, blasted or skimming state, or damage this
-- turn), on a hard landing (getting up), or on reaching the water. Once it has passed a checkpoint with a
-- respawn zone, it goes to the zone of the last one it passed on the frame it loses control (the frame
-- before it would reach the water). It passes nothing more and can't lose control again until it is back on
-- its feet. It arrives still, and on the next frame (WA's turn has seen the loss of control by then) it
-- stands through WA's SetState, out of WA's hit state: no bounce, slide or fall damage. Only the turn's worm,
-- from its turn's start until the next turn starts.
--
-- A back-to-checkpoint zone (core.back_to_checkpoint) sends the turn's worm that comes into it to a respawn zone, in
-- the same window and the same way, without taking its control: to the zone of the checkpoint it names, or with
-- none named, of the last checkpoint the worm passed (nowhere before it has passed one). A worm on a vehicle a mod
-- holds (the Hang-Glider, the Hot Air Balloon) is let go first. It keeps its turn.
--
-- The checkpoints glow behind the land, blue while the turn's worm has them to pass and green once passed;
-- the next one to pass pulses. A back-to-checkpoint zone glows in its colour (wf-lib/zone_glow), flashing when it
-- sends a worm back.

local shapes = require("wf-lib/map_shapes")
local glow = require("wf-lib/zone_glow")
local floor = require("features/map_floor")

local FACING = { left = -1, right = 1 }
local SCOPE = { ["All worms"] = "all", ["Each worm"] = "worm", ["Each coalition"] = "coalition" }

local REACH = 6 -- a worm's radius
local STRIDE = 4 -- pixels between the points tested along a worm's path in a frame
local JUMP = 60 -- a move longer than this in a frame is a teleport: only where it lands counts
local FLASH = 25 -- frames a pass lights the checkpoint up for
local BLUE, GREEN = 0x3C8CFF, 0x3CE064

-- WA's loss of control (0x5226B0's byte table: hit, blasted, skimming) and a hard landing.
local LOST = { hit = true, blasted = true, skimming = true, getting_up = true }
-- Back on its feet.
local SETTLED = { standing = true, walking = true, ready = true }
-- A worm WA is killing feels nothing.
local GONE = { dying = true, drowning = true, dead = true }

local function touches(c, x, y)
  local s = c.shape
  if x < s.x1 - REACH or x >= s.x2 + REACH or y < s.y1 - REACH or y >= s.y2 + REACH then return false end
  local inside = shapes.inside
  return inside(s, x, y) or inside(s, x - REACH, y) or inside(s, x + REACH, y)
    or inside(s, x, y - REACH) or inside(s, x, y + REACH)
end

-- Who a checkpoint's pass belongs to, for worm w.
local function key(c, w)
  if c.scope == "worm" then return w.id end
  if c.scope == "coalition" then return "c" .. w.alliance end
  return "all"
end

local M = {}

-- At install: `checkpoints` are wa.map.objects("core.checkpoint"), `respawns` wa.map.objects("core.respawn_zone"),
-- `backs` wa.map.objects("core.back_to_checkpoint"). Returns the state the hooks share (the tests read it), nil
-- without checkpoints.
function M.install(checkpoints, respawns, backs)
  backs = backs or {}
  if #checkpoints == 0 then
    if #backs > 0 then
      wa.log(string.format("Checkpoints: %d back-to-checkpoint zones on a map with no checkpoints; they send no worm back", #backs))
    end
    return nil
  end

  local zones = {}
  for _, o in ipairs(respawns) do
    local a = o.params.size
    if o.name ~= "" then
      zones[o.name] = { name = o.name, x1 = a.x1, y1 = a.y1, x2 = a.x2, y2 = a.y2, facing = FACING[o.params.facing] or 1 }
    end
  end

  local list, numbers, seen, named = {}, {}, {}, {}
  for _, o in ipairs(checkpoints) do
    local p = o.params
    local c = {
      name = o.name ~= "" and o.name or o.type, shape = shapes.of(o, "rectangle"), number = p.number,
      scope = SCOPE[p.passed_by] or "all", respawn = zones[p.respawn],
      passed = {}, -- key -> the frame it was passed
      flash = nil,
    }
    if p.respawn ~= "" and not c.respawn then
      wa.log("Checkpoints: " .. c.name .. " names checkpoint respawn " .. p.respawn .. ", which isn't on the map")
    elseif p.respawn == "" then
      wa.log("Checkpoints: " .. c.name .. " names no checkpoint respawn; a worm that loses control after it stays put")
    end
    list[#list + 1] = c
    if o.name ~= "" then named[o.name] = c end
    if not seen[c.number] then
      seen[c.number] = true
      numbers[#numbers + 1] = c.number
    end
  end
  table.sort(numbers)
  if #numbers < #list then
    wa.log(string.format("Checkpoints: %d checkpoints share %d numbers; those sharing one are a fork, any one of them will do",
      #list, #numbers))
  end

  -- The back-to-checkpoint zones, drawn by wf-lib/zone_glow, their motes rising.
  local back_list = {}
  for _, o in ipairs(backs) do
    local b = glow.zone(shapes.of(o, "rectangle"), o.params.colour, 270)
    b.name = o.name ~= "" and o.name or o.type
    b.inside = {} -- worm id -> true while it touches the zone
    local link = o.params.checkpoint
    if link ~= "" then
      b.checkpoint = named[link]
      if not b.checkpoint then
        b.nowhere = true
        wa.log("Checkpoints: " .. b.name .. " names checkpoint " .. link .. ", which isn't on the map; it sends no worm back")
      elseif not b.checkpoint.respawn then
        b.nowhere = true
        wa.log("Checkpoints: " .. b.name .. " names checkpoint " .. link .. ", which names no checkpoint respawn; it sends no worm back")
      end
    end
    back_list[#back_list + 1] = b
  end

  local st = {
    list = list,
    backs = back_list,
    turn = nil, -- the id of the worm whose turn it is, until the next turn starts
    active = false, -- its turn is running (it may pass checkpoints)
    hurt = {}, -- worm id -> true when it took damage since the last frame
    out = {}, -- worm id -> true once it has lost control, until it is on its feet again
    calm = {}, -- worm id -> { frame, state }: the state it takes after a respawn, the frame after
    last = {}, -- worm id -> { x, y } where it was last frame
  }

  -- Whether number n is passed for w: any checkpoint with that number.
  local function done(w, n)
    for _, c in ipairs(list) do
      if c.number == n and c.passed[key(c, w)] then return true end
    end
    return false
  end

  -- Whether w may pass c: every lower number passed for it.
  local function open(w, c)
    for _, n in ipairs(numbers) do
      if n >= c.number then return true end
      if not done(w, n) then return false end
    end
    return true
  end

  -- The respawn zone of the last checkpoint passed for w that has one: the highest number, then the latest.
  local function respawn_of(w)
    local best
    for _, c in ipairs(list) do
      local at = c.respawn and c.passed[key(c, w)]
      if at and (not best or c.number > best.number or (c.number == best.number and at > best.passed[key(best, w)])) then
        best = c
      end
    end
    return best and best.respawn, best
  end

  local function worm_by_id(id)
    for _, w in ipairs(wa.worms.all()) do
      if w.id == id then return w end
    end
  end

  -- Puts w on the zone's floor, clear of the other worms there, else in its middle.
  local function respawn(w, z, why)
    local others = {}
    for _, o in ipairs(wa.worms.all()) do
      if o.id ~= w.id and o.hp > 0 then others[#others + 1] = { x = o.x, y = o.y } end
    end
    local s = floor.free(z, floor.spots(z, w, wa.world.water(), wa.map.objects("px.king")), others)
    local state = "standing"
    if not s then
      wa.log("Checkpoints: checkpoint respawn " .. z.name .. " has no floor a worm can stand on; the worm goes to its middle")
      s, state = { x = (z.x1 + z.x2) // 2, y = (z.y1 + z.y2) // 2 }, "falling"
    end
    if w:warp({ x = s.x, y = s.y, vx = 0, vy = 0, facing = z.facing }) then
      st.out[w.id], st.last[w.id] = true, { x = s.x, y = s.y }
      st.calm[w.id] = { frame = wa.world.frame(), x = s.x, y = s.y, state = state }
      wa.log(string.format("Checkpoints: worm %d %s, back to %s at %.0f,%.0f", w.id, why, z.name, s.x, s.y))
    end
  end

  -- The points along w's path from `from` this frame, or only where it landed after a teleport.
  local function path(from, w)
    local dx, dy = w.x - from.x, w.y - from.y
    local len = math.sqrt(dx * dx + dy * dy)
    if len > JUMP then return { { x = w.x, y = w.y } } end
    local n, points = math.max(1, math.ceil(len / STRIDE)), {}
    for i = 1, n do points[i] = { x = from.x + dx * i / n, y = from.y + dy * i / n } end
    return points
  end

  -- Where a back-to-checkpoint zone sends w: its checkpoint's respawn zone, else the last one w passed.
  local function back_to(b, w)
    if b.checkpoint then return b.checkpoint.respawn end
    if b.nowhere then return nil end
    return (respawn_of(w))
  end

  -- A back-to-checkpoint zone w comes into along `points`: back it goes. Whether it went.
  local function sent_back(w, points)
    for _, b in ipairs(back_list) do
      local was = b.inside[w.id]
      b.inside[w.id] = touches(b, w.x, w.y) or nil
      if not was then
        local came = false
        for _, p in ipairs(points) do
          if touches(b, p.x, p.y) then came = true; break end
        end
        if came then
          local z = back_to(b, w)
          if z then
            b.flash, b.inside[w.id] = wa.world.frame(), nil
            if w.taken then w:release(0, 0) end
            respawn(w, z, "touched " .. b.name)
            return true
          end
          if not b.nowhere then
            wa.log(string.format("Checkpoints: worm %d touched %s before passing a checkpoint; it stays", w.id, b.name))
          end
        end
      end
    end
    return false
  end

  -- Each checkpoint w may pass and touches at (x, y), passed.
  local function pass_at(w, x, y)
    for _, c in ipairs(list) do
      local k = key(c, w)
      if not c.passed[k] and not done(w, c.number) and open(w, c) and touches(c, x, y) then
        c.passed[k] = wa.world.frame()
        c.flash = c.passed[k]
        wa.log(string.format("Checkpoints: worm %d passes %s (%d)", w.id, c.name, c.number))
      end
    end
  end

  wa.on.turn_start(function(event)
    st.hurt, st.out, st.calm = {}, {}, {}
    st.turn, st.active = event.worm and event.worm.id, event.worm ~= nil
    if event.worm then st.last[event.worm.id] = { x = event.worm.x, y = event.worm.y } end
  end)

  wa.on.turn_end(function()
    st.active = false
  end)

  -- Damage this turn: WA's other half of losing control. Poison comes at the turns' ends.
  wa.on.hurt(function(hit)
    if hit.phase == "post" and hit.lost > 0 and hit.kind ~= "poison" and st.active and hit.worm.id == st.turn then
      st.hurt[st.turn] = true
    end
  end)

  wa.on.frame(function()
    -- A worm switch within the turn hands it to the team's next worm.
    if st.active then
      for _, o in ipairs(wa.worms.all()) do
        if o.turn and o.id ~= st.turn then
          st.turn, st.last[o.id] = o.id, { x = o.x, y = o.y }
          break
        end
      end
    end
    local w = st.turn and worm_by_id(st.turn)
    if not w or GONE[w.state] then return end
    -- The frame after a respawn: still, on its spot, out of WA's hit state.
    local calm = st.calm[w.id]
    if calm and wa.world.frame() > calm.frame then
      st.calm[w.id] = nil
      w:warp({ x = calm.x, y = calm.y, vx = 0, vy = 0 })
      if w.state ~= calm.state then w:set_state(calm.state) end
    end
    local hurt = st.hurt[w.id]
    st.hurt[w.id] = nil
    -- WA's frame has just taken its control (the hit, blast or damage came this frame): straight back,
    -- before it flies.
    if not st.out[w.id] and (LOST[w.state] or hurt) then
      st.out[w.id] = true
      local z = respawn_of(w)
      if z then respawn(w, z, "lost control") end
    end
    if st.out[w.id] then
      if SETTLED[w.state] then st.out[w.id] = nil end
      st.last[w.id] = { x = w.x, y = w.y }
      return
    end
    -- Along its path this frame, or only where it landed after a teleport.
    local points = path(st.last[w.id] or { x = w.x, y = w.y }, w)
    if #back_list > 0 and sent_back(w, points) then return end
    if st.active then
      for _, p in ipairs(points) do pass_at(w, p.x, p.y) end
    end
    st.last[w.id] = { x = w.x, y = w.y }
  end)

  -- The water: caught the frame before WA would drown it. One coming in fast and flat skims (WA's rule,
  -- wa.on.skim): WA keeps it or takes its control as the scheme says.
  wa.on.worm_message(function(w)
    if w.id ~= st.turn or GONE[w.state] then return end
    if w.y + math.max(0, w.vy) + 1 < wa.world.water() then return end
    local across, down = math.abs(w.vx), w.vy
    if across > 6 and down < 8 and across > 1.5 * math.abs(down) then return end
    local z = respawn_of(w)
    if z then respawn(w, z, "reached the water") end
  end, { msgs = { wa.msg.FRAME_FINISH } })

  shapes.load_art()
  if #back_list > 0 then
    glow.load()
    glow.draw(back_list)
  end
  if wa.on.draw then
    local paint = shapes.painter(wa.depth.BEHIND_TERRAIN)
    wa.on.draw(function()
      local v = wa.world.view()
      if v.w <= 0 or v.h <= 0 then return end
      local zoom = v.zoom > 0 and v.zoom or 1
      local hw, hh = v.w / zoom / 2, v.h / zoom / 2
      local now = wa.world.frame() + wa.draw.fraction()
      local viewer = st.turn and worm_by_id(st.turn)
      for i, c in ipairs(list) do
        local s = c.shape
        if math.abs(s.cx - v.cx) < hw + s.w / 2 + 10 and math.abs(s.cy - v.cy) < hh + s.h / 2 + 10 then
          local passed = viewer and done(viewer, c.number)
          local a = 0x48
          -- The next one to pass pulses.
          local next = viewer and open(viewer, c) or not viewer and c.number == numbers[1]
          if not passed and next then a = 0x60 + 0x28 * math.sin(now * 0.08 + i) end
          if c.flash then a = a + 0x80 * math.max(0, 1 - (now - c.flash) / FLASH) end
          a = math.floor(math.min(0xF0, a) / 8) * 8 -- in steps, so the painter rebuilds its quads rarely
          paint(s, (a << 24) | (passed and GREEN or BLUE))
        end
      end
    end)
  end
  return st
end

M.touches = touches
return M
