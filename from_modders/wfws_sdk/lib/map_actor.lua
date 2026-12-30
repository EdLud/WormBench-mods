-- Shared map-placement lifecycle for actor add-ons.
--
-- A map object kind declared in mod.toml (`[[components.map_objects]]`) is
-- spawned once at the first turn start from the map layer. This helper owns
-- that common path: read the enabled objects at install, leave out spots an
-- object clearer covers, resolve the standard `health`, `team` and `facing`
-- fields, clone nothing shared, and call the actor factory for each placement.
--
--   local map_actor = require("wf-lib/map_actor")
--   map_actor.install{
--     kind = "my.pack.turret",
--     label = "Turret",
--     clear_with = "sentries",          -- optional wf-lib/map_clear category
--     default_health = 100,
--     default_team = "Neutral",
--     default_facing = "auto",
--     spawn = function(inst)           -- exact x, y; no aim or speed drift
--       return actor.spawn(ACTOR, {
--         map = true, x = inst.x, y = inst.y, vx = 0, vy = 0,
--         facing = inst.facing, worm = inst.owner, owner = inst.owner or "none",
--         alliance = inst.alliance, team = inst.team, ally = inst.alliance,
--         hp = inst.health,
--       })
--     end,
--   }
--
-- A selected colour resolves the first living worm of that coalition by id.
-- With no living worm it logs once and places the object as Neutral, which
-- has owner "none", alliance -1 and no team tint. The engine derives an
-- actor's native owner from the worm handle, so if that worm later dies the
-- engine makes the actor ownerless; Lua state keeps the selected colour.

local M = {}

M.TEAM_ALLIANCE = {
  Neutral = -1,
  Red = 0,
  Blue = 1,
  Green = 2,
  Yellow = 3,
  Purple = 4,
  Cyan = 5,
}

local function label_of(desc, o)
  local name = o.name
  if type(name) ~= "string" or name == "" then
    name = tostring(o.index or "?")
  end
  local label = desc.label
  if type(label) ~= "string" or label == "" then label = desc.kind or "map object" end
  return label .. ": " .. name
end

local function params_of(o)
  local out = {}
  local p = type(o.params) == "table" and o.params or {}
  for k, v in next, p do out[k] = v end
  return out
end

local function living_worm_for(alliance)
  local best, best_id = nil, nil
  local worms = (wa.worms and wa.worms.all and wa.worms.all()) or {}
  for _, w in ipairs(worms) do
    local hp = tonumber(w.hp)
    local alive = hp == nil or hp > 0
    if alive and tonumber(w.alliance) == alliance then
      local id = tonumber(w.id) or 0
      if best_id == nil or id < best_id then
        best, best_id = w, id
      end
    end
  end
  return best
end

local function resolve_facing(value, x, mid)
  local f = tostring(value or "auto")
  if f == "left" then return -1 end
  if f == "right" then return 1 end
  -- Auto/middle looks toward the map's middle.
  if mid and mid > 0 then
    if x < mid then return 1 end
    return -1
  end
  return 1
end

-- Install one placement descriptor. Reads `wa.map.objects(kind)` once here and
-- registers a single first-turn handler, so later turn starts never respawn.
-- Returns the number of objects that will be placed.
function M.install(desc)
  if type(desc) ~= "table" or type(desc.kind) ~= "string" or desc.kind == "" then
    return 0
  end
  if type(desc.spawn) ~= "function" then
    wa.log(string.format("%s: map placement has no spawn function", desc.kind))
    return 0
  end

  local objects = (wa.map and wa.map.objects and wa.map.objects(desc.kind)) or {}
  local list = {}

  local clear_covers = nil
  local clear_with = desc.clear_with
  if type(clear_with) == "string" and clear_with ~= "" then
    local ok, clearers = pcall(require, "wf-lib/map_clear")
    if ok and type(clearers) == "table" and clearers.zones and clearers.covers then
      local zones = clearers.zones(clear_with)
      clear_covers = function(x, y) return clearers.covers(zones, x, y) end
    end
  end

  for _, o in ipairs(objects) do
    if o.enabled ~= false then
      if clear_covers and clear_covers(tonumber(o.x) or 0, tonumber(o.y) or 0) then
        wa.log(string.format("%s is in an object clearer, so it isn't placed", label_of(desc, o)))
      else
        list[#list + 1] = o
      end
    end
  end
  if #list == 0 then return 0 end

  local info = (wa.map and wa.map.info and wa.map.info()) or {}
  local mid = tonumber(info.w)
  if mid and mid > 0 then mid = mid * 0.5 else mid = nil end

  local warned_team = {}
  local placed = false

  wa.on.turn_start(function()
    if placed then return end
    placed = true
    for _, o in ipairs(list) do
      local p = params_of(o)
      local team_name = tostring(p.team or desc.default_team or "Neutral")
      local alliance = M.TEAM_ALLIANCE[team_name]
      if alliance == nil then alliance = -1 end
      local owner = nil
      if alliance >= 0 then
        owner = living_worm_for(alliance)
        if not owner then
          if not warned_team[team_name] then
            warned_team[team_name] = true
            wa.log(string.format(
              "%s: team %s has no living worm, so it is placed as Neutral",
              label_of(desc, o), team_name
            ))
          end
          team_name = "Neutral"
          alliance = -1
        end
      end

      local hp = tonumber(p.health)
      if hp == nil then hp = tonumber(desc.default_health) or 0 end
      hp = math.max(0, math.floor(hp))

      local x = tonumber(o.x) or 0
      local y = tonumber(o.y) or 0
      local facing = resolve_facing(p.facing or desc.default_facing, x, mid)

      local inst = {
        o = o,
        index = o.index,
        name = o.name,
        x = x,
        y = y,
        params = p,
        team = team_name,
        alliance = alliance,
        owner = owner,
        facing = facing,
        health = hp,
        label = label_of(desc, o),
      }
      local ok, a = pcall(desc.spawn, inst)
      if not ok or not a then
        local why = ok and "the actor factory returned nil" or tostring(a)
        wa.log(string.format("%s couldn't be placed (%s)", label_of(desc, o), why))
      elseif type(desc.on_placed) == "function" then
        pcall(desc.on_placed, a, inst)
      end
    end
  end)

  return #list
end

return M
