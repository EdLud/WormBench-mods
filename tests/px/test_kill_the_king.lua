-- Kill the King rules, px.ports' ktk.control and Auto KTK's, against a mock match.
-- From the mods root: lua tests/px/test_kill_the_king.lua
local here = arg[0]:match("^(.*[/\\])") or ""
local MODS = here .. "../../"

local failed = 0
local function check(name, ok, detail)
  if ok then return end
  failed = failed + 1
  print("  FAIL " .. name .. (detail ~= nil and ("   [" .. tostring(detail) .. "]") or ""))
end

-- Land: solid below GROUND, with pixels cut away or filled in over it.
local GROUND = 500
local W, H = 2000, 1000
local land, stamps, worms, surrendered, sounds, on, frame, clock, lines

local function solid(x, y)
  if x < 0 or x >= W or y < 0 or y >= H then return false end
  local v = land[x * H + y]
  if v == nil then return y >= GROUND end
  return v
end

local function fill(x0, y0, w, h, v)
  for x = x0, x0 + w - 1 do
    for y = y0, y0 + h - 1 do land[x * H + y] = v end
  end
end

local function cut(cx, cy, r)
  for x = cx - r, cx + r do
    for y = cy - r, cy + r do
      if (x - cx) * (x - cx) + (y - cy) * (y - cy) <= r * r then land[x * H + y] = false end
    end
  end
end

local function reset()
  land, stamps, worms, surrendered, sounds, on, lines = {}, {}, {}, {}, {}, {}, {}
  frame, clock = 0, 45000
end

wa = {
  log = function() end,
  random = function(a) return a end,
  sorted = function(t)
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys)
    return keys
  end,
  assets = { load = function() end },
  sound = { play = function(target, sound) sounds[#sounds + 1] = { target = target, sound = sound } end },
  teams = { surrender = function(team) surrendered[#surrendered + 1] = team; return true end },
  worms = { all = function()
    local alive = {}
    for _, w in ipairs(worms) do if w.hp > 0 then alive[#alive + 1] = w end end
    return alive
  end },
  world = {
    frame = function() return frame end,
    turn_clock = function() return clock end,
    size = function() return { w = W, h = H } end,
    water = function() return nil end,
    electrical_nearby = function() return {} end,
  },
  land = {
    solid = solid,
    trace = function(x0, y0, x1, y1)
      local step = y1 >= y0 and 1 or -1
      for y = y0, y1, step do
        if solid(x0, y) then return { x = x0, y = y } end
      end
      return nil
    end,
    cut = function(spec) cut(spec.x, spec.y, spec.radius) end,
    stamp = function(spec)
      -- Centred on (x, y), as the engine stamps; the small king's art is 25 wide.
      local big = spec.sprite:find("big") ~= nil
      local w, h = big and 40 or 25, big and 80 or 40
      local b = { x = spec.x - w // 2, y = spec.y - h // 2, w = w, h = h }
      stamps[#stamps + 1] = b
      fill(b.x, b.y, b.w, b.h, true)
    end,
  },
  hud = { line = function(text) lines[#lines + 1] = text end },
  on = setmetatable({}, { __index = function(_, name)
    return function(fn) on[name] = fn end
  end }),
}

local function worm(id, team, alliance)
  local w = { id = id, team = team, alliance = alliance, hp = 100, x = 0, y = 0 }
  function w:warp(spec) self.x, self.y = spec.x, spec.y; return true end
  worms[#worms + 1] = w
  return w
end

-- Blue team 1 defends; red teams 2 and 3 attack (team index isn't colour).
local function teams()
  return worm(16, 1, 1), worm(32, 2, 0), worm(48, 3, 0)
end

local function install(path, options)
  local chunk = assert(loadfile(path))
  chunk()({ option = function(key) return options[key] end })
end

local function step(n, running)
  for _ = 1, n or 1 do
    frame = frame + 1
    if running then clock = clock - 20 end
    on.frame()
  end
end

local function turn(w) on.turn_start({ worm = w }) end

local function king_box()
  -- ktk.control's box is the options'; Auto KTK's is the stamp.
  return stamps[1] or { x = 100, y = GROUND, w = 30, h = 40 }
end

local function cases(name, path, options)
  local function fresh(extra)
    reset()
    local blue, red, red2 = teams()
    local opts = {}
    for k, v in pairs(options) do opts[k] = v end
    for k, v in pairs(extra or {}) do opts[k] = v end
    install(path, opts)
    step(6) -- Auto KTK lays out the round on frame 5
    return blue, red, red2
  end

  -- The timer runs only while the clock does, on a red team's turn.
  do
    local blue, red = fresh({ attack_time_seconds = 61 })
    turn(red)
    step(10, false)
    check(name .. ": no tick with the clock stopped", #sounds == 0 and #surrendered == 0)
    step(51, true)
    check(name .. ": 1 minute line on team 2 (red)", #sounds == 1 and sounds[1].sound:find("1_minute"), #sounds)
    turn(blue)
    step(2000, true)
    check(name .. ": blue turn costs no attack time", #sounds == 1 and #surrendered == 0, #sounds)
    turn(red)
    step(1500, true)
    check(name .. ": 30 seconds line", #sounds == 2 and sounds[2].sound:find("30_seconds"), #sounds)
    step(1500, true)
    check(name .. ": both red teams surrender at 0:00",
      #surrendered == 2 and surrendered[1] == 2 and surrendered[2] == 3, table.concat(surrendered, ","))
  end

  -- Land added inside the box doesn't raise the HP shown (PX counts only losses);
  -- losing 70% of the king makes blue surrender.
  local function hp()
    lines = {}
    on.hud()
    for _, line in ipairs(lines) do
      local v = line:match("HP: (%d+)%%")
      if v then return tonumber(v) end
    end
  end
  do
    fresh()
    local b = king_box()
    local cx, cy = b.x + b.w // 2, b.y + b.h // 2
    check(name .. ": full HP at the start", hp() == 100, hp())
    cut(b.x + 3, b.y + 3, 3) -- the art's top-left corner is the king's too
    step(1)
    check(name .. ": the king box covers the art", hp() < 100, hp())
    cut(cx, cy, 6)
    step(1)
    local hurt = hp()
    check(name .. ": a hit takes HP", hurt and hurt < 100, hurt)
    fill(b.x, b.y, b.w, b.h, true) -- a Girder over the king
    step(1)
    check(name .. ": a Girder doesn't heal the HP shown", hp() == hurt, hp())
    check(name .. ": no surrender while most of the king stands", #surrendered == 0)
    cut(cx, cy, 80)
    step(1)
    check(name .. ": blue surrenders when the king falls",
      #surrendered == 1 and surrendered[1] == 1, table.concat(surrendered, ","))
  end
end

cases("ktk.control", MODS .. "px/components/kill_the_king.lua",
  { king1_x = 100, king1_y = GROUND, king_width = 30, king_height = 40 })
cases("Auto KTK", MODS .. "from_modders/px_auto_ktk/components/auto_ktk.lua",
  { allow_carve = true, move_worms = true })

if failed > 0 then
  print(failed .. " Kill the King check(s) failed")
  os.exit(1)
end
print("Kill the King: ok")
