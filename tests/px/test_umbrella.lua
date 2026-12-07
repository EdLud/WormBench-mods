-- lua mods/tests/px/test_umbrella.lua
-- Umbrella: WA's parachute, twice the wind, PX's umbrella drawn in the
-- worm's place from the opening to the pack-away.
local root = HIGHLANDER_ROOT or ((arg[0]:match("^(.*[/\\])") or "") .. "../../px/")
package.path = root .. "?.lua;" .. package.path

local handlers, drawn, worms
package.loaded["wf-lib/own_time"] = { frames = function() return 1 end }

local function check(what, ok, detail)
  if not ok then error("FAIL: " .. what .. (detail and ("   [" .. tostring(detail) .. "]") or ""), 2) end
  print("  ok   " .. what)
end

local function new_match()
  handlers, worms = {}, {}
  wa = {
    depth = { WORMS = 0xD0000 },
    msg = { FRAME_FINISH = 2, WEAPON_RELEASED = 0x49 },
    on = {
      worm_message = function(f, filter)
        local wants = {}
        for _, m in ipairs(filter.msgs) do wants[m] = true end
        handlers[#handlers + 1] = { f = f, wants = wants }
      end,
    },
    worms = { all = function() return worms end },
  }
  drawn = dofile(root .. "../tests/draw_mock.lua")(wa, root)
  package.loaded["lib/parachute"] = nil
  dofile(root .. "weapons/umbrella.lua").setup()
  worms[1] = { id = 17, x = 100, y = 50, facing = 1, state = "jumping", weapon = "px.umbrella", body_visible = true }
  return worms[1]
end

-- What's drawn in the worm's place this frame: one quad, or nil.
local function art()
  local quads = drawn()
  assert(#quads <= 1, "one sheet at a time")
  return quads[1]
end

local function message(w, msg)
  for _, h in ipairs(handlers) do
    if h.wants[msg] then h.f(w, msg) end
  end
end

local function wa_fires(w, state_after)
  w.state = "parachuting"
  message(w, wa.msg.WEAPON_RELEASED)
  w.state = state_after or "parachuting"
  message(w, wa.msg.FRAME_FINISH)
end

print("umbrella: the record")
do
  local d = dofile(root .. "weapons/umbrella.lua").definition()
  check("WA's parachute, blown twice as hard as the stock one",
    d.copy_from == "stock.parachute" and d.parachute.wind_pct == 200)
end

print("umbrella: opened, hanging, packed away")
do
  local w = new_match()
  message(w, wa.msg.FRAME_FINISH)
  check("nothing before WA fires it", art() == nil and w.body_visible)
  wa_fires(w)
  local open = art()
  check("opened: the umbrella opens in the worm's place, glowing as it does",
    open.sprite == "sprites/umbrella/open.png" and open.frame == 0 and open.glow and open.visibility == w
    and open.mirrored and w.body_visible == false)
  w.facing = -1
  for _ = 1, 33 do message(w, wa.msg.FRAME_FINISH) end
  open = art()
  check("its 17 frames at 25 a second, turned with the worm", open.frame == 16 and not open.mirrored
    and open.sprite == "sprites/umbrella/open.png", open.frame)
  local shown, hang = {}, nil
  for _ = 1, 52 do
    message(w, wa.msg.FRAME_FINISH)
    hang = art()
    shown[#shown + 1] = hang.frame
  end
  check("then it hangs, swinging back and forth", hang.sprite == "sprites/umbrella/hang.png"
    and shown[1] == 0 and shown[25] == 12 and shown[27] == 11 and shown[47] == 1 and shown[49] == 0,
    table.concat(shown, ","))
  w.state = "jump_falling"
  message(w, wa.msg.FRAME_FINISH)
  local pack = art()
  check("landed: packed away over WA's pack-away",
    pack.sprite == "sprites/umbrella/pack_away.png" and pack.frame == 0 and w.body_visible == false)
  for _ = 1, 11 do message(w, wa.msg.FRAME_FINISH) end
  check("6 frames, the last held", art().frame == 5, art().frame)
  w.state = "standing"
  message(w, wa.msg.FRAME_FINISH)
  message(w, wa.msg.FRAME_FINISH)
  check("standing after it: the worm shown again", art() == nil and w.body_visible == true)
  message(w, wa.msg.FRAME_FINISH)
  check("and nothing more drawn", art() == nil)
end

print("umbrella: a hard landing, closed in the air, another parachute")
do
  local w = new_match()
  wa_fires(w, "jump_falling")
  check("opened and landed at once: only the pack-away", art().sprite == "sprites/umbrella/pack_away.png")

  w = new_match()
  wa_fires(w)
  w.state = "falling" -- the jump key closed WA's parachute
  message(w, wa.msg.FRAME_FINISH)
  check("closed in the air: no pack-away, the worm shown", art() == nil and w.body_visible == true)
  wa_fires(w)
  check("opened again from the start", art().sprite == "sprites/umbrella/open.png" and art().frame == 0)

  w = new_match()
  w.weapon = "px.wings"
  wa_fires(w)
  check("another parachute's fire is not the umbrella's", art() == nil and w.body_visible)
end

print("ALL PASS")
