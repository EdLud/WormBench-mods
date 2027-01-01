-- Map portals: the portal pairs a map's layer places (wa.map), always open, with the Portal Gun's network and art.
-- Each px.portal names its partner (`link`); the first of a pair in the map's order is orange, the other blue.
-- The line between a pair (lib/portal_line.lua) is hidden when either portal has `line` off.

local M = {}

local ART = "sprites/portal_gun/"
local SPRITES = { ART .. "portal_orange.png", ART .. "portal_blue.png", ART .. "portal_glow.png",
  ART .. "portal_black_mask.png", ART .. "lightning_glow.png" }
local TELEPORT = "sounds/portal_teleport.wav"

-- The pairs of `portals`: { a, b } in the map's order, each portal in one pair at most.
local function pairs_of(portals)
  local by_name, used, out = {}, {}, {}
  for _, o in ipairs(portals) do
    if o.name ~= "" then by_name[o.name] = o end
  end
  for _, o in ipairs(portals) do
    local other = by_name[o.params.link]
    if other and other ~= o and not used[o.index] and not used[other.index] then
      used[o.index], used[other.index] = true, true
      out[#out + 1] = { o, other }
    end
  end
  -- Once every pair is made: a portal that names no partner can be named by a later one.
  for _, o in ipairs(portals) do
    if not used[o.index] then
      local name, other = o.name ~= "" and o.name or "a portal", by_name[o.params.link]
      if other and other ~= o then
        wa.log("Map portals: " .. name .. "'s partner " .. other.name .. " is in another pair already; left out")
      else
        wa.log("Map portals: " .. name .. " has no partner on the map; left out")
      end
    end
  end
  return out
end

local function normal(o)
  local a = o.params.facing * math.pi / 180
  return wa.math.cos(a), wa.math.sin(a)
end

-- At install: `portals` are wa.map.objects("px.portal"); `gun` whether the
-- Portal Gun is placed, whose claim loads the art then. Returns the network,
-- nil without a pair.
function M.install(portals, gun)
  local pairs_list = pairs_of(portals)
  if #pairs_list == 0 then return nil end
  if not gun then
    wa.assets.load({ sprites = SPRITES, sounds = { TELEPORT }, gpu_prefix = ART })
  end
  local Portals, Effects = require("lib/portals"), require("lib/portal_effects")
  local effects = Effects.new()
  local network = Portals.new({ on_transport = function(body, entry)
    effects:transport(entry)
    if (body.kind or "worm") == "worm" then wa.sound.play(body, TELEPORT) end
  end })
  require("lib/emp").register("map_portal", function(off) network:emp(off) end)

  local placed = false
  wa.on.turn_start(function()
    if not placed then
      placed = true
      for group, pair in ipairs(pairs_list) do
        for colour = 1, 2 do
          local o = pair[colour]
          local nx, ny = normal(o)
          if not network:place(group, colour, o.x, o.y, nx, ny) then
            wa.log("Map portals: " .. o.name .. " at " .. o.x .. ", " .. o.y .. " couldn't be placed")
          end
        end
      end
    end
    network:turn_start()
  end)
  wa.on.frame(function()
    if not placed then return end
    network:tick()
    effects:tick(wa.world.gravity())
    for _, group in ipairs(network:groups()) do
      local pair = network.pairs[group]
      if pair.active and pair[1] and pair[2] and network.age % 500 ~= 0 then
        for colour = 1, 2 do effects:ambient(pair[colour]) end
      end
    end
  end)
  wa.on.body_move(function(body) if placed then network:move(body) end end,
    { kinds = { "worm", "missile", "mine", "crate", "oil", "grave", "arrow" } })

  if wa.on.draw then
    local brushes = {}
    local function quad(sprite, x, y, w, h, angle, colour, blend, depth, frame, visibility)
      blend, depth = blend or "alpha", depth or wa.depth.OBJECTS
      local by_sheet = brushes[sprite]
      if not by_sheet then by_sheet = {}; brushes[sprite] = by_sheet end
      local key = depth * 2 + (blend == "add" and 1 or 0)
      local brush = by_sheet[key]
      if not brush then
        brush = wa.draw.brush{ sprite = ART .. sprite, blend = blend, depth = depth }
        by_sheet[key] = brush
      end
      brush:box(x, y, w, h, angle or 0, frame or 0, colour, visibility)
    end
    local hidden, lines = {}, false
    for group, pair in ipairs(pairs_list) do
      hidden[group] = pair[1].params.line == false or pair[2].params.line == false
      lines = lines or not hidden[group]
    end
    local draw_lines = lines and wa.draw.ribbon and require("lib/portal_line").portals(network, hidden)
    wa.on.draw(function()
      if draw_lines then draw_lines() end
      for _, pair in pairs(network.pairs) do
        for colour = 1, 2 do
          local p = pair[colour]
          if p then
            local angle = math.pi / 2 - wa.math.atan(p.nx, p.ny)
            quad(colour == 1 and "portal_orange.png" or "portal_blue.png", p.draw_x, p.draw_y,
              40, 100, angle, 0xFFFFFFFF, "add")
            quad("portal_black_mask.png", p.draw_x - (p.x - p.draw_x) * 2, p.draw_y - (p.y - p.draw_y) * 2,
              12.5, 12.5, 0, (135 << 24) | 0xFFFFFF, "alpha", wa.depth.OBJECTS - 1, (network.age // 50) % 2)
          end
        end
      end
      effects:draw(quad)
    end)
  end
  return network
end

M.pairs_of = pairs_of
return M
