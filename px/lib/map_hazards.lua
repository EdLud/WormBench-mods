-- Map hazards: the oil drums, magnets and mines a map's layer places (wa.map), no team's, at the first turn start.
-- A drum is one of lib/oil_drums.lua's kinds, a magnet the Electromagnet's (weapons/electromagnet.lua) until its
-- turn cycles run out, a friendly mine the Friendly Mine's (weapons/friendly_mine.lua), and an electric mine bursts
-- as px.electric's Electric Mine.

local M = {}

M.DRUMS = { Explosive = "explosive", Napalm = "napalm", Nuke = "nuke", Cluster = "cluster", Ice = "icy",
  Electric = "electric", Mines = "mine", Teleport = "teleport", ["Black Hole"] = "black_hole", Bee = "bee",
  Water = "water" }
local COLOUR = { Red = 0, Blue = 1, Green = 2, Yellow = 3, Purple = 4, Cyan = 5 }

-- The Electric Mine's burst (px.electric's weapons/electric_mine.lua): its 45 damage and 90 push, scaled by 1.25.
local ELECTRIC_DAMAGE, ELECTRIC_PUSH = 56, 112
local CLAIM = 16 -- pixels from the mine's place to the mine its sparks follow

function M.friendly(o) return COLOUR[o.params.friendly] ~= nil end

-- The art of weapon `id`, which only a placed weapon's claim loads (lib/map_props.lua's too).
local function weapon_art(id, placed)
  if placed[id] then return end
  local spec = require(require("weapons/index")[id]).definition
  if type(spec) == "function" then spec = spec() end
  wa.assets.load({ sprites = spec.sprites, sounds = spec.sounds, gpu_prefix = spec.params and spec.params.gpu_prefix })
end
M.weapon_art = weapon_art

-- From the add-on's install, once the loader has set up the electromagnet, Friendly Mine, Nuke Rocket and
-- lib/electrical modules the map needs; `placed` is the profile's placed weapons.
function M.install(drums, magnets, mines, placed)
  if #drums + #magnets + #mines == 0 then return end
  local shared = require("lib/shared")
  local oil = require("lib/oil_drums")
  local magnet = require("lib/magnet")
  local friendly = require("weapons/friendly_mine")

  -- Art loads only while the components install.
  if #drums > 0 then
    oil.load_assets()
    oil.install()
  end
  if #magnets > 0 then weapon_art("px.electromagnet", placed) end
  local any_friendly, any_electric = false, false
  for _, o in ipairs(mines) do
    any_friendly = any_friendly or M.friendly(o)
    any_electric = any_electric or o.params.electric
  end
  if any_friendly then weapon_art("px.friendly_mine", placed) end

  local charged = {} -- electric mine id -> { x, y }, where it was last frame
  local fx, zap, explosion
  if any_electric then
    fx = require("wf-lib/effects/px_effects")
    local trail = require("wf-lib/effects/trail")
    zap = require("wf-lib/electric/damage")
    explosion = require("wf-lib/electric/explosion")
    -- The drums' art holds these already (lib/vortex.lua's).
    if #drums == 0 then wa.assets.load({ sprites = { fx.SPARK, fx.BLOB, fx.SMOKE, trail.BEAM, trail.GLOW } }) end
    fx.install({ trail = true })

    -- A mine gone above the water burst: its blast was nothing (damage 0), this is the Electric Mine's.
    wa.on.frame(function()
      if next(charged) == nil then return end
      local live = {}
      for _, mine in ipairs(wa.mines.all()) do
        local c = charged[mine.id]
        if c then
          c.x, c.y = mine.x, mine.y
          live[mine.id] = true
        end
      end
      local water = wa.world.water()
      for _, id in ipairs(wa.sorted(charged)) do
        if not live[id] then
          local c = charged[id]
          charged[id] = nil
          if not water or water <= 0 or c.y < water then
            explosion.electric({ x = c.x, y = c.y, damage = ELECTRIC_DAMAGE, push = ELECTRIC_PUSH,
              zap = zap, fx = fx, effect = { depth = wa.depth.FRONT } })
          end
        end
      end
    end)
  end

  -- A friendly mine has WA's proximity check out of reach (radius 1): the Friendly Mine's checks by colour.
  local function lay(o)
    local p = o.params
    local friend = COLOUR[p.friendly]
    local fuse = p.fuse == "random" and -1 or p.fuse_ms
    local mine = wa.mines.spawn({ owner = "none", x = o.x, y = o.y, fuse = math.max(fuse, 0),
      damage = p.electric and 0 or 50, radius = friend and 1 or nil })
    if not mine then
      wa.log("Map hazards: no room for mine " .. tostring(o.name))
      return
    end
    if fuse < 0 then mine.fuse = -1 end
    if friend then friendly.watch(mine, friend, fuse) end
    if p.electric then
      charged[mine.id] = { x = mine.x, y = mine.y }
      fx.mine({ x = mine.x, y = mine.y, radius = CLAIM })
    end
  end

  -- Each magnet with turn cycles set loses its power when that many have passed: a cycle ends when a team
  -- whose turn it was in it has its turn again.
  local timed = {}
  local seen, cycles = {}, 0
  local placed_once, turn_open = false, false
  wa.on.turn_start(function(event)
    if turn_open then return end
    turn_open = true
    if not placed_once then
      placed_once = true
      for _, o in ipairs(drums) do oil.spawn(M.DRUMS[o.params.kind], o.x, o.y) end
      for _, o in ipairs(magnets) do
        local m = shared.map_magnet(o.x, o.y, o.params.polarity == "repel" and 1 or -1)
        if o.params.cycles > 0 then timed[#timed + 1] = { m = m, cycles = o.params.cycles } end
      end
      for _, o in ipairs(mines) do lay(o) end
      wa.log(("Map hazards: %d oil drums, %d magnets, %d mines"):format(#drums, #magnets, #mines))
    end
    local team = event.worm and event.worm.team
    if not team then return end
    if seen[team] then
      cycles, seen = cycles + 1, {}
    end
    seen[team] = true
    for i = #timed, 1, -1 do
      local t = timed[i]
      if cycles >= t.cycles then
        table.remove(timed, i)
        if t.m.alive then
          magnet.discharge(t.m)
          t.m.emp_turns = nil -- so the end of an EMP that switched it off leaves it off
          wa.log(("Map hazards: a magnet lost its power after %d turn cycles"):format(t.cycles))
        end
      end
    end
  end)
  wa.on.turn_end(function() turn_open = false end)
end

return M
