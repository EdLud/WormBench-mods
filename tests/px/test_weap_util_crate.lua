-- Weap/Util Crate: the Weapon Crate's record and art, a weapon or a utility crate at even odds.
-- From the mods root: lua tests/px/test_weap_util_crate.lua
local root = HIGHLANDER_ROOT or ((arg[0]:match("^(.*[/\\])") or "") .. "../../px/")
package.path = root .. "?.lua;" .. package.path

local failed = 0
local function check(ok, what, detail)
  if ok then print("  ok   " .. what); return end
  failed = failed + 1
  print("  FAIL " .. what .. (detail ~= nil and ("   [" .. tostring(detail) .. "]") or ""))
end

local spawned, draws = {}, { 1, 2 }
wa = {
  random = function(a, b)
    assert(a == 1 and b == 2, "PX's RandomInt(1, 2)")
    return table.remove(draws, 1)
  end,
  crates = { spawn = function(spec) spawned[#spawned + 1] = spec; return {} end },
}
require("lib/shared").fires = {}

local crate = require("weapons/weap_util_crate")
local base = require("weapons/weapon_crate")
local d, b = crate.definition(), base.definition()
check(d.wep == b.wep and d.handling.ends_turn == b.handling.ends_turn and d.worm_sprites.wdynlnk == b.worm_sprites.wdynlnk,
  "the Weapon Crate's record and art")
check(d.panel_icon == "sprites/weap_util_crate/icon.png", "PX's KTK icon")

crate.setup()
local worm = { x = 300, y = 200, facing = -1 }
d.on_fire({ worm = worm })
d.on_fire({ worm = worm })
check(spawned[1].kind == "weapon" and spawned[2].kind == "utility", "a weapon crate on 1, a utility crate on 2",
  tostring(spawned[1].kind) .. " " .. tostring(spawned[2].kind))
check(spawned[1].x == 260 and spawned[1].y == 200 and spawned[1].drop == "teleport" and spawned[1].contents == nil,
  "40 px in front, teleported in, its contents WA's pick")

if failed > 0 then
  print(failed .. " check(s) failed")
  os.exit(1)
end
print("Weap/Util Crate: ok")
