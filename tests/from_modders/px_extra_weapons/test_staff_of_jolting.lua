-- lua mods/tests/from_modders/px_extra_weapons/test_staff_of_jolting.lua
-- Staff of Jolting: a point-blank shot pushes the sentry it bursts on.
local here = arg[0]:match("^(.*[/\\])") or ""

local claim, on_frame
package.loaded["wf-lib/holds"] = { PX_HANDS = {} }
package.loaded["wf-lib/wfws_sprite_builder"] = { flight = function() end }
local hits, touching, radius = {}, true, nil
local sentry = { hit = function(_, damage, vx, vy) hits[#hits + 1] = { damage, vx, vy } end }
wa = {
  weapons = { replace = function(spec) claim = spec end },
  on = { missile_frame = function(fn) on_frame = fn end },
  world = { collides = function(q)
    radius = q.radius
    if touching then return true, sentry end
    return false
  end },
}
dofile(here .. "../../../from_modders/px_extra_weapons/weapons/staff_of_jolting.lua").install({ id = "staff" })

claim.on_explode({ missile = 306, x = 392, y = 151, vx = 20, vy = -4, is_bit = false })
assert(#hits == 1 and hits[1][1] == 0 and hits[1][2] == 5 and hits[1][3] == -1 and radius == 5,
  "bursting before it moved, it gives the sentry a quarter of its speed and no damage")

claim.on_explode({ missile = 307, x = 392, y = 151, vx = 20, vy = 0, is_bit = true })
assert(#hits == 1, "its bits don't")

on_frame({ id = 308, is_bit = false })
claim.on_explode({ missile = 308, x = 392, y = 151, vx = 20, vy = 0, is_bit = false })
assert(#hits == 1, "one that flew has pushed the sentry by running into it")

touching = false
claim.on_explode({ missile = 309, x = 392, y = 151, vx = 20, vy = 0, is_bit = false })
assert(#hits == 1, "with no sentry at the burst, nothing")
print("staff of jolting: ALL PASS")
