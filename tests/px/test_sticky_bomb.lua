-- lua mods/tests/px/test_sticky_bomb.lua
-- Sticky Bomb: its bit is launched by the pack at the nearest point behind the
-- hit with room for it, never where WA would refuse it.
local root = HIGHLANDER_ROOT or ((arg[0]:match("^(.*[/\\])") or "") .. "../../px/")
package.path = root .. "?.lua;" .. package.path
package.loaded["wf-lib/holds"] = { PX_POSTURE = {}, PX_HANDS = { {}, {}, {} } }

local function check(what, ok, detail)
  if not ok then error("FAIL: " .. what .. (detail and ("   [" .. tostring(detail) .. "]") or ""), 2) end
  print("  ok   " .. what)
end

local FINISH = 2
local hook, launched, ground, ceiling, next_id, refuse, missiles
local worm = { id = 17 }

local function new_match()
  hook, launched, ground, ceiling, next_id, refuse = nil, {}, nil, nil, 500, false
  wa = {
    msg = { FRAME_FINISH = FINISH },
    on = { worm_message = function(f) hook = f end },
    log = function() end,
    -- Land below `ground` and above `ceiling` (each nil: none), as circles meet it.
    world = { collides = function(s)
      return (ground and s.y + s.radius >= ground) or (ceiling and s.y - s.radius <= ceiling) or false
    end },
    weapons = {
      data = function(id)
        assert(id == "px.sticky_bomb")
        return { clusters = { bit = { action = "dig", countdown = 4000, sprite = 806, sprite_count = 1,
          dig = { dive_sprite = 806, sprite_1 = 806, sprite_2 = 806, sprite_3 = 806, sound = 12 },
          explosion = { power = 55, push_pct = 60 }, ends_on_contact = { water = true } } } }
      end,
      launch = function(spec)
        launched[#launched + 1] = spec
        if refuse then
          weapon.definition().on_explode({ missile = 999, x = spec.x, y = spec.y })
          return nil
        end
        next_id = next_id + 1
        local m = { id = next_id, x = spec.x, y = spec.y, vx = spec.vx, vy = spec.vy }
        function m:warp(w) for k, v in pairs(w) do self[k] = v end end
        missiles[#missiles + 1] = m
        return next_id
      end,
    },
  }
  missiles = {}
  wa.missiles = { all = function() return missiles end }
  weapon = dofile(root .. "weapons/sticky_bomb.lua")
  weapon.setup()
end

local function hit(x, y, vx, vy, id)
  weapon.definition().on_explode({ missile = id or 300, x = x, y = y, vx = vx, vy = vy, worm = worm })
  hook(worm, FINISH)
end

print("sticky bomb: the record")
do
  new_match()
  local d = weapon.definition()
  check("WA bursts nothing: the pack launches the bit", d.missile.burst == "nothing" and d.clusters.bit.action == "dig")
end

print("sticky bomb: its bit, launched with room")
do
  new_match()
  ground = 100
  hit(200, 100, 3, 4)
  local l = launched[1]
  check("one bit, from the bomb's weapon, for its thrower", #launched == 1 and l.weapon == "px.sticky_bomb" and l.owner == worm)
  check("behind the hit along the bomb's flight, with 11 pixels of air", l.y + 11 < ground and l.x < 200
    and math.abs((200 - l.x) / (100 - l.y) - 3 / 4) < 1e-9, l.x .. "," .. l.y)
  check("as near as that allows: one step closer would touch", l.y + 11 + 2 * 4 / 5 >= ground)
  check("flying on as the bomb did", l.vx == 3 and l.vy == 4)
  check("the bit as the match built it, but the burst's count", l.missile.action == "dig" and l.missile.sprite == 806
    and l.missile.dig.sprite_2 == 806 and l.missile.dig.sound == 12 and l.missile.explosion.power == 55
    and l.missile.sprite_count == nil)
  local b = missiles[1]
  check("made, it is moved to where the bomb hit, 2 pixels on into the land, at rest",
    math.abs(b.x - 201.2) < 1e-9 and math.abs(b.y - 101.6) < 1e-9 and b.vx == 0 and b.vy == 0, b.x .. "," .. b.y)
  hook(worm, FINISH)
  check("once", #launched == 1)
  weapon.definition().on_explode({ missile = 501, x = 200, y = 90 })
  hook(worm, FINISH)
  check("the bit's own blast launches nothing", #launched == 1)
end

print("sticky bomb: no room, refused")
do
  new_match()
  ground, ceiling = 100, 80
  hit(200, 100, 3, 4)
  check("a gap too narrow for it: no bit, nothing set off", #launched == 0)
  ceiling = nil
  refuse = true
  hit(200, 100, 3, 4)
  check("a bit WA refuses as it is launched is not a new hit", #launched == 1)
  refuse = false
  hook(worm, FINISH)
  check("and nothing launched after it", #launched == 1)
end

print("ALL PASS")
