-- Map objects: the sentries, turrets, oil drums, magnets, mines, flames, ladders, trampolines, portals, teleports and
-- zones a map's layer places (wa.map). The sentries are neutral and grey like Hazardous Sentries', and go for every
-- team or one colour; the drums, magnets and mines are lib/map_hazards.lua's, the flames lib/map_flames.lua's, the
-- ladders and trampolines lib/map_props.lua's, the portals lib/map_portals.lua's, the teleports lib/map_teleports.lua's,
-- the zones lib/map_zones.lua's and lib/map_damage_zones.lua's. A sentry, drum, magnet or mine in one of the map's object clearers isn't placed.

local FACING = { left = -1, right = 1 }
local COLOUR = { Red = 0, Blue = 1, Green = 2, Yellow = 3, Purple = 4, Cyan = 5 } -- a sentry's targets, as worm.alliance

-- The objects in `list` outside the map's object clearers that clear `what` (wf-lib/map_clear).
local function outside(list, what)
  local clearers = require("wf-lib/map_clear")
  local zones = clearers.zones(what)
  if #zones == 0 then return list end
  local out = {}
  for _, o in ipairs(list) do
    if clearers.covers(zones, o.x, o.y) then
      wa.log("Map objects: " .. (o.name ~= "" and o.name or o.type) .. " is in an object clearer, so it isn't placed")
    else
      out[#out + 1] = o
    end
  end
  return out
end

return {
  install = function(ctx)
    local loader = require("components/loader")
    local index = require("weapons/index")
    local kinds = require("lib/hazard_kinds")
    local by_name = {}
    for _, kind in ipairs(kinds.LIST) do by_name[kind.name] = kind end

    local sentries = outside(wa.map.objects("px.sentry"), "sentries")
    local wanted = {}
    for _, o in ipairs(sentries) do
      local kind = by_name[o.params.kind]
      if kind and not wanted[kind.id] then
        wanted[kind.id] = true
        loader.also(index[kind.id])
      end
    end
    local hazards = require("lib/map_hazards")
    local drums = outside(wa.map.objects("px.oil_drum"), "drums")
    local magnets = outside(wa.map.objects("px.magnet"), "magnets")
    local mines = outside(wa.map.objects("px.mine"), "mines")
    if #drums > 0 then
      loader.also("lib/electrical")
      loader.also("weapons/nuke_rocket")
    end
    if #magnets > 0 then loader.also("weapons/electromagnet") end
    for _, o in ipairs(mines) do
      if hazards.friendly(o) then loader.also("weapons/friendly_mine"); break end
    end
    local ladders, trampolines = wa.map.objects("px.ladder"), wa.map.objects("px.trampoline")
    if #ladders > 0 then loader.also("weapons/siege_ladder") end
    if #trampolines > 0 then loader.also("weapons/trampoline") end
    loader.load(loader.place(ctx))
    hazards.install(drums, magnets, mines, ctx.weapons)
    require("lib/map_flames").install(wa.map.objects("px.flame"))
    require("lib/map_props").install(ladders, trampolines, ctx.weapons)
    require("lib/map_portals").install(wa.map.objects("px.portal"), ctx.weapons["px.portal_gun"] ~= nil)
    require("lib/map_teleports").install(wa.map.objects("px.teleport"))
    require("lib/map_zones").install(wa.map.objects("px.gravity_zone"), wa.map.objects("px.wind_zone"),
      ctx.weapons["px.helicopter"] ~= nil)
    require("lib/map_damage_zones").install(wa.map.objects("px.damage_zone"))
    if #sentries == 0 then return end

    -- One neutral copy per kind and settings, shared by the sentries that have them.
    local built, art = {}, {}
    local function turret(kind, o)
      local key = string.format("%s/%d/%s", kind.id, o.params.tracking_pct, tostring(o.params.aim_ahead))
      if not built[key] then
        if not art[kind.id] then
          art[kind.id] = true
          kinds.load_assets(kind, ctx.weapons[kind.id])
        end
        built[key] = kinds.build(kind, function(k) return o.params[k] end, "Map objects")
      end
      return built[key]
    end

    -- Built now: art loads only while the components install.
    local turrets, glow = {}, false
    for i, o in ipairs(sentries) do
      local kind = by_name[o.params.kind]
      glow = glow or COLOUR[o.params.targets] ~= nil
      if kind then
        turrets[i] = turret(kind, o)
      else
        wa.log("Map objects: " .. o.name .. " is a " .. tostring(o.params.kind) .. ", which isn't a sentry kind here")
      end
    end

    if glow then wa.assets.load({ sprites = { require("lib/turret").GLOW } }) end -- a sentry set to one colour's halo

    local placed = false
    wa.on.turn_start(function()
      if placed then return end
      placed = true
      local middle = wa.world.size().w / 2
      for i, o in ipairs(sentries) do
        if turrets[i] then
          turrets[i].spawn_neutral(o.x, o.y, FACING[o.params.facing] or (o.x < middle and 1 or -1), true,
            COLOUR[o.params.targets])
        end
      end
    end)
  end,
}
