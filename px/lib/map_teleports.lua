-- Map teleports: the px.teleport areas a map's layer places (wa.map), Project X's map teleports.
--
-- A teleport is a rectangle. The worm whose turn it is goes through when its middle comes in (any worm, with
-- `any_worm`; missiles too, with `missiles`) and comes out of the teleport it sends to, a third of the way in
-- from the side that one opens to (up from a floor, down from a ceiling, left or right from a wall). A hole of
-- radius 15 is cut there when the body doesn't fit. Going between two teleports that open the same way left or
-- right turns a worm round and reverses its sideways speed; the same way up or down reverses its upward speed.
-- Each trip dings at the teleport the body went into. A body that comes out isn't sent again for a second, nor
-- until it has left that teleport, and nor is a turn's worm that starts its turn in one.
--
-- A teleport sends to the one its `link` names; one that names none sends back to the last teleport on the map
-- that names it, and an exit-only one sends nowhere. A linked teleport shines on the land behind it, opposite
-- the side it opens to (within 40 px of its middle), along that side of it: its colour fading out 20 px away
-- from the land, flickering. With no land there it shines on its own edge on that side, as the Map Editor draws
-- it, and the log names it. A line shows the worm whose turn it is where a teleport that shines sends it, as it comes
-- near one (lib/portal_line.lua), from the middle of its shine, unless either teleport has `line` off.

local crossing = require("lib/portals").crossing

local M = {}

local ART = "sprites/map_teleports/"
local SHINE = ART .. "shine.png" -- white
local DING = "sounds/personal_invisibility/ding.wav"
local HOLE = 15
local FLOOR_REACH = 40
local SHINE_HEIGHT = 20
local GRACE = 50 -- frames (a second) after a trip before the body is sent again

-- Opens to: the axis a body comes out along and the way along it.
local OPENS = { right = { "x", 1 }, left = { "x", -1 }, down = { "y", 1 }, up = { "y", -1 } }

local function teleport(o)
  local p, a = o.params, o.params.size
  local open = OPENS[p.side] or OPENS.up
  local axis, way = open[1], open[2]
  local cx, cy = (a.x1 + a.x2) // 2, (a.y1 + a.y2) // 2
  local exit_x, exit_y = cx, cy
  if axis == "x" then exit_x = a.x1 + (a.w // 3) * (way > 0 and 2 or 1)
  else exit_y = a.y1 + (a.h // 3) * (way > 0 and 2 or 1) end
  -- Where the line to another teleport ends: the middle of the edge toward the land, then the land itself once found.
  local draw_x, draw_y = (a.x1 + a.x2) / 2, (a.y1 + a.y2) / 2
  if axis == "x" then draw_x = way > 0 and a.x1 or a.x2 else draw_y = way > 0 and a.y1 or a.y2 end
  return {
    draw_x = draw_x, draw_y = draw_y, nx = axis == "x" and way or 0, ny = axis == "y" and way or 0,
    index = o.index, named_as = o.name, name = o.name ~= "" and o.name or "a teleport", link = p.link or "",
    x = (a.x1 + a.x2) / 2, y = (a.y1 + a.y2) / 2, w = a.w, h = a.h, x1 = a.x1, y1 = a.y1, x2 = a.x2, y2 = a.y2,
    axis = axis, side = way, opens = OPENS[p.side] and p.side or "up", exit_x = exit_x, exit_y = exit_y,
    surface = axis == "x" and { -way, 0 } or { 0, -way }, -- toward the land behind it
    exit_only = p.exit_only == true, missiles = p.missiles ~= false, any_worm = p.any_worm == true,
    shine = p.shine ~= false and (p.colour or 0) & 0xFFFFFF or nil, line = p.line ~= false,
  }
end

-- Each teleport's target (`t.target`, nil when it sends nowhere) and whether it's linked at all.
local function link(list)
  local by_name, back = {}, {}
  for _, t in ipairs(list) do
    if t.named_as ~= "" and not by_name[t.named_as] then by_name[t.named_as] = t end
  end
  for _, t in ipairs(list) do
    if t.link ~= "" then
      local to = by_name[t.link]
      if to == nil then
        wa.log("Map teleports: " .. t.name .. " sends to " .. t.link .. ", which isn't a teleport on the map")
      elseif to == t then
        wa.log("Map teleports: " .. t.name .. " sends to itself")
      else
        t.named = to
        back[to] = t
      end
    end
  end
  for _, t in ipairs(list) do
    local to = t.named or (t.link == "" and back[t] or nil)
    if not t.exit_only then t.target = to end
    if to then
      t.linked, to.linked = true, true
    end
  end
  for _, t in ipairs(list) do
    if not t.linked then wa.log("Map teleports: " .. t.name .. " sends nowhere and nothing sends to it") end
  end
end

-- The lines' links: a teleport that sends and shines, and the one it sends to; two that send to each other share one.
-- `both` marks a link whose second end sends back along it. One with `line` off at either end is left out.
local function links(senders)
  local out, shared = {}, {}
  for _, t in ipairs(senders) do
    if t.shine and t.line and t.target.line and not shared[t] then
      local to = t.target
      local both = to.target == t and to.shine ~= nil
      if both then shared[to] = true end
      out[#out + 1] = { t, to, both = both }
    end
  end
  return out
end

-- At install: `objects` are wa.map.objects("px.teleport"). Returns the teleports, nil without any.
function M.install(objects)
  if #objects == 0 then return nil end
  local list = {}
  for i, o in ipairs(objects) do list[i] = teleport(o) end
  link(list)

  local senders, shining, missiles = {}, {}, false
  for _, t in ipairs(list) do
    if t.target then
      senders[#senders + 1] = t
      missiles = missiles or t.missiles
    end
    if t.linked and t.shine then shining[#shining + 1] = t end
  end

  -- Body id -> the teleport it isn't sent from until it has left it.
  local held = {}
  -- Body id -> the frame it last came out of a teleport.
  local came_out = {}
  local function inside(t, x, y)
    return x > t.x1 and x < t.x2 and y > t.y1 and y < t.y2
  end

  local function send(body, kind, from)
    local to = from.target
    local tx, ty = to.exit_x, to.exit_y
    if not body:fits(tx, ty, "terrain") then
      wa.land.cut({ x = tx, y = ty, shape = "circle", radius = HOLE })
      if not body:fits(tx, ty, "terrain") then
        held[body.id] = from
        return
      end
    end
    local spec = { x = tx, y = ty }
    if from.axis == to.axis and from.side == to.side then
      if from.axis == "x" then
        spec.vx = -body.vx
        if kind == "worm" then spec.facing = -body.facing end
      else
        spec.vy = -body.vy
      end
    end
    -- WA's walk puts a walking worm back at the x it latched, so it leaves its walk first.
    if kind == "worm" and body.state == "walking" then body:set_state("falling") end
    if body:warp(spec) then
      held[body.id] = to
      came_out[body.id] = wa.world.frame()
      wa.sound.play({ x = from.x, y = from.y }, DING)
    end
  end

  if #senders > 0 then
    wa.assets.load({ sounds = { DING } })
    wa.on.body_move(function(body)
      local kind = body.kind or "worm"
      if kind == "worm" and (body.hp <= 0 or body.taken) then return end
      local x, y = body.x, body.y
      local h = held[body.id]
      if h then
        if inside(h, x, y) then return end
        held[body.id] = nil
      end
      local out = came_out[body.id]
      if out then
        if wa.world.frame() - out < GRACE then return end
        came_out[body.id] = nil
      end
      local vx, vy = body.vx, body.vy
      local from, best
      for _, t in ipairs(senders) do
        local goes
        if kind == "worm" then goes = t.any_worm or body.turn else goes = t.missiles end
        if goes then
          local at = crossing(t, x, y, vx, vy)
          if at and (not best or at < best) then from, best = t, at end
        end
      end
      if not from then return end
      if best > 0 then
        local hit = wa.land.trace(x, y, x + vx * best, y + vy * best)
        if hit and hit.hit then return end
      end
      send(body, kind, from)
    end, { kinds = missiles and { "worm", "missile" } or { "worm" } })

    wa.on.turn_start(function(event)
      local w = event.worm
      if not w then return end
      for _, t in ipairs(senders) do
        if inside(t, w.x, w.y) then
          held[w.id] = t
          return
        end
      end
    end)
  end

  local lines = links(senders)
  if #lines > 0 and wa.on.draw and wa.draw.ribbon then
    local line = require("lib/portal_line")
    wa.on.draw(line.new(function() return lines end, function(l, i, worm)
      if i == 2 and not l.both then return false end
      local out = came_out[worm.id]
      if out and wa.world.frame() - out < GRACE then return false end
      return held[worm.id] ~= l[i] or not inside(l[i], worm.x, worm.y)
    end, function(l, i) return l[i].shine or l[1].shine end))
  end

  if #shining > 0 and wa.on.draw then
    wa.assets.load({ sprites = { SHINE }, gpu_prefix = ART })
    local traced = false
    wa.on.frame(function()
      if traced then return end
      traced = true
      for _, t in ipairs(shining) do
        local dx, dy = t.surface[1], t.surface[2]
        local hit = wa.land.trace(t.x, t.y, t.x + dx * FLOOR_REACH, t.y + dy * FLOOR_REACH)
        -- Where the shine starts: 2 px into the land, or the teleport's own edge without any.
        local into = 2
        if hit and hit.hit then
          if dx == 0 then t.draw_y = hit.y else t.draw_x = hit.x end
        else
          into = 0
          wa.log("Map teleports: " .. t.name .. " opens " .. t.opens .. " and has no land within " .. FLOOR_REACH
            .. " px of its middle on the other side; it shines on its own edge")
        end
        -- The band, clockwise from its top left, SHINE_HEIGHT out from where it starts.
        local x1, y1, x2, y2 = t.x1, t.y1, t.x2, t.y2
        if dx == 0 then
          local y = t.draw_y + into * dy
          y1, y2 = math.min(y, y - SHINE_HEIGHT * dy), math.max(y, y - SHINE_HEIGHT * dy)
        else
          local x = t.draw_x + into * dx
          x1, x2 = math.min(x, x - SHINE_HEIGHT * dx), math.max(x, x - SHINE_HEIGHT * dx)
        end
        t.band = { { x1, y1 }, { x2, y1 }, { x2, y2 }, { x1, y2 } }
        -- Which corners sit on the land.
        t.lit = { dx < 0 or dy < 0, dx > 0 or dy < 0, dx > 0 or dy > 0, dx < 0 or dy > 0 }
      end
    end)
    wa.on.draw(function()
      for _, t in ipairs(shining) do
        if t.band then
          local out = t.shine
          local on = ((0xA0 + math.floor(wa.draw.random() * 25)) << 24) | out
          local lit = t.lit
          wa.draw.quad({ sprite = SHINE, blend = "alpha", depth = wa.depth.BEHIND_TERRAIN, points = t.band,
            colors = { lit[1] and on or out, lit[2] and on or out, lit[3] and on or out, lit[4] and on or out } })
        end
      end
    end)
  end
  return list
end

M.link = link
return M
