-- Neutral sentries and turrets: each kind's turret weapon and its fixed settings, for Hazardous Sentries and the Cursor.

local kinds = {}

-- These copies have fixed settings; the weapons' options don't reach them.
local PYRO = { health = 50, fire_rate = 400, fire_increase_pct = 12 }
local function pyro(ammo)
  local settings = { ammo = ammo }
  for k, v in pairs(PYRO) do settings[k] = v end
  return settings
end
kinds.LIST = {
  { key = "sentry_gun_share", name = "Sentry Gun", id = "px.sentry_gun", settings = { health = 50, ammo = 20, damage = 2, push_pct = 100 } },
  { key = "sentry_laser_share", name = "Sentry Laser", id = "px.sentry_laser", settings = { health = 35 } },
  { key = "petrol_turret_share", name = "Petrol Turret", id = "px.petrol_turret", settings = pyro(3) },
  { key = "flame_turret_share", name = "Flame Turret", id = "px.flame_turret", settings = pyro(6) },
  { key = "mine_turret_share", name = "Mine Turret", id = "px.mine_turret", settings = pyro(3) },
  { key = "auto_ballista_share", name = "Auto Ballista", id = "px.auto_ballista", settings = pyro(3) },
}
kinds.BY_ID = {}
for _, kind in ipairs(kinds.LIST) do kinds.BY_ID[kind.id] = kind end

local SHARED_OPTIONS = { tracking_pct = true, aim_ahead = true } -- one setting for every kind

-- The art and sounds of the kind's weapon, which only a placed weapon's claim loads.
function kinds.load_assets(kind, placed)
  if placed then return end
  local spec = require(require("weapons/index")[kind.id]).definition()
  if spec.sprites or spec.sounds then
    wa.assets.load({ sprites = spec.sprites, sounds = spec.sounds,
      gpu_prefix = spec.params and spec.params.gpu_prefix })
  end
end

-- A neutral copy of the kind's turret: `shared(key)` returns tracking_pct and
-- aim_ahead, `owner` names it in errors and `name` in the log.
function kinds.build(kind, shared, owner, name)
  local module = require(require("weapons/index")[kind.id])
  local t = require("lib/shared").hazard_turrets[kind.id](name)
  module.set_options(t, function(key)
    if SHARED_OPTIONS[key] then return shared(key) end
    local value = kind.settings[key]
    if value == nil then error(owner .. ": no " .. kind.name .. " setting " .. key) end
    return value
  end)
  return t
end

return kinds
