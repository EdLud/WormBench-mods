-- wf-lib/cpu/kinds: how a computer team's worm fires a weapon, from its
-- record, for packs that play computer teams' turns (Core utilities' CPU
-- teams).
--
-- `wa.weapons.data(id)` gives the record's family (`fires.as`), its fire
-- type and the special's subtype. A weapon of a kind left out here is never
-- fired by a computer team: ropes, tools, utilities, vehicles, Teleport,
-- Kamikaze, Armageddon and the like have no shot to aim.

local M = {}

-- Special weapons whose hit is the worm's own, next to its target: Fire
-- Punch (1), Baseball Bat (2), Dragon Ball (3), Prod (9), Battle Axe (18).
local MELEE = { [1] = true, [2] = true, [3] = true, [9] = true, [18] = true }

-- "throw": launched or thrown, aimed by power and angle (Bazooka, Grenade).
-- "drop": placed at the worm (Dynamite, Mine, Sheep): only next to a target.
-- "gun": a straight shot (Shotgun, Uzi, Longbow).
-- "spray": a short straight shot (Flame Thrower).
-- "strike": a click over the target (Air Strike).
-- "melee": a hit next to the worm (Fire Punch).
-- nil: no shot the add-on can aim.
function M.classify(data)
  local fires = data and data.fires
  if type(fires) ~= "table" then return nil end
  local as = fires.as
  if as == "missile" then
    if fires.type == 2 then return "drop" end
    return "throw"
  elseif as == "mine" then
    return "drop"
  elseif as == "gun" or as == "arrow" then
    return "gun"
  elseif as == "spray" then
    return "spray"
  elseif as == "strike" then
    return "strike"
  elseif as == "special" and MELEE[fires.subtype] then
    return "melee"
  end
  return nil
end

-- The launch of a "throw" weapon: its speed at full power, in pixels a
-- frame (WA's 24 at 100%, `release_weapon` 0x51C540), whether it charges,
-- its gravity and wind as factors, and its fuse in frames when it bounces
-- until the fuse ends it (a Grenade) rather than bursting on impact.
function M.launch(data)
  local fires = data.fires or {}
  local missile = data.missile or {}
  local speed = 24 * (missile.speed_pct or 100) / 100
  local preset = fires.launch_power_pct
  local charged = preset == nil or preset == "charged" or preset == 0
  if not charged then speed = speed * preset / 100 end
  local bounces = missile.action == "bounce" or missile.action == 2
  local fuse = missile.fuse
  return {
    speed = speed,
    charged = charged,
    gravity = (missile.gravity_pct or 100) / 100,
    wind = (missile.wind_pct or 100) / 100,
    fuse = bounces and type(fuse) == "number" and fuse > 0 and math.floor(fuse / 20 + 0.5) or nil,
    power = missile.explosion and missile.explosion.power or 30,
  }
end

return M
