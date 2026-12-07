-- lua mods/tests/px/test_sprite_builder.lua
-- The sprite builder's flight art: drawn at its sheet's size where brushes
-- know it (the DLL after 1.0.0), an actor per missile on 1.0.0.
local root = HIGHLANDER_ROOT or ((arg[0]:match("^(.*[/\\])") or "") .. "../../px/")
package.path = root .. "?.lua;" .. root .. "../sdk/?.lua;" .. package.path
package.loaded["holds"] = { PX_POSTURE = {}, PX_HANDS = {} }

local function check(what, ok, detail)
  if not ok then error("FAIL: " .. what .. (detail and ("   [" .. tostring(detail) .. "]") or ""), 2) end
  print("  ok   " .. what)
end

local missile_hooks, frame_hooks, spawned, fraction, drawn

-- `sized`: whether the DLL's brushes take `glow` and know their size.
local function new_match(sized)
  missile_hooks, frame_hooks, spawned, fraction = {}, {}, {}, 0
  wa = {
    depth = { OBJECTS = 0xE0000 },
    math = { atan = function(y, x) return math.atan(y, x) end },
    log = function(s) error(s) end,
    worms = { all = function() return { { id = 1, turn = true } } end },
    on = {
      missile_frame = function(f) missile_hooks[#missile_hooks + 1] = f end,
      frame = function(f) frame_hooks[#frame_hooks + 1] = f end,
    },
    actors = {
      spawn = function(spec)
        local a = { sprite = spec.sprite, owner = spec.owner }
        function a:frame(i) self.shown = i end
        function a:gfx(g) for k, v in pairs(g) do self[k] = v end end
        spawned[#spawned + 1] = a
        return a
      end,
    },
  }
  drawn = dofile(root .. "../tests/draw_mock.lua")(wa, root)
  wa.draw.fraction = function() return fraction end
  wa.draw.sheet_size = function() return 40, 20 end
  if not sized then
    local brush = wa.draw.brush
    wa.draw.brush = function(spec)
      assert(spec.glow == nil, "unknown field glow")
      local b = brush(spec)
      b.width, b.height = nil, nil
      return b
    end
  end
  package.loaded["px_sprite_builder"] = nil
  local sb = dofile(root .. "../sdk/px_sprite_builder.lua")
  sb.flight({}, { weapon = "px.blast_zone", sheet = "sprites/bullet.png", anim = "track", z = 5 })
end

local function missile(m)
  for _, f in ipairs(missile_hooks) do f(m) end
end

print("sprite builder: drawn at the sheet's size")
do
  new_match(true)
  local m = { id = 7, weapon = "px.blast_zone", phase = "pre", x = 100, y = 50, vx = 3, vy = 0, sprite = 9 }
  missile(m)
  check("WA's sprite hidden", m.sprite == 0)
  m.phase = "post"
  missile(m)
  local q = drawn()
  check("one quad, no actor", #q == 1 and #spawned == 0)
  local p = q[1].points
  check("at the missile, its sheet's 40 x 20",
    math.abs((p[1][1] + p[3][1]) / 2 - 100) < 1e-6 and math.abs((p[1][2] + p[3][2]) / 2 - 50) < 1e-6
    and math.abs(math.sqrt((p[2][1] - p[1][1]) ^ 2 + (p[2][2] - p[1][2]) ^ 2) - 40) < 1e-6
    and math.abs(math.sqrt((p[4][1] - p[1][1]) ^ 2 + (p[4][2] - p[1][2]) ^ 2) - 20) < 1e-6)
  check("flying right: turned to its flight, not mirrored", not q[1].mirrored
    and math.abs(q[1].angle - 90) < 1e-6, q[1].angle)
  m.x, m.vx = 96, -4
  missile(m)
  fraction = 0.25
  q = drawn()
  p = q[1].points
  check("moved on between frames by its last step", math.abs((p[1][1] + p[3][1]) / 2 - 95) < 1e-6)
  check("flying left: mirrored", q[1].mirrored)
  for _, f in ipairs(frame_hooks) do f() end
  check("still drawn while it flies", #drawn() == 1)
  for _, f in ipairs(frame_hooks) do f() end
  check("gone once a frame passes without it", #drawn() == 0)
end

print("sprite builder: an actor per missile on 1.0.0")
do
  new_match(false)
  local m = { id = 7, weapon = "px.blast_zone", phase = "post", x = 100, y = 50, vx = 3, vy = 0 }
  missile(m)
  check("an actor on the missile, nothing drawn", #spawned == 1 and #drawn() == 0
    and spawned[1].sprite == "sprites/bullet.png" and #frame_hooks == 0)
end

print("ALL PASS")
