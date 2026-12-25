-- Capture the Flag: the flags and bases a map places (px.flag, px.flag_base), their rules and their look.
--
-- A team's flag (Project X's CTF) belongs to a team colour and starts on the floor under its place, its
-- home. A worm of another colour that touches it takes it; a worm of its own colour that touches it
-- after a carrier dropped it sends it home. A carrier dying drops it where it was, and a flag in the
-- water goes home. A carrier scores by reaching a base of its own colour while every flag of its colour
-- is at home: the flag's colour surrenders.
--
-- The neutral flag (wkFOW's CTF) belongs to no one. Only the worm whose turn it is takes it, even from
-- its carrier by touching the carrier. Bringing it into a base of the carrier's colour wins: every
-- other colour surrenders.
--
-- A flag falls when the land under it goes; it isn't pushed by blasts. Art: tools/make_flag_art.py.

local shapes = require("wf-lib/map_shapes")
local glow = require("wf-lib/zone_glow")

local M = {}

local ART = "sprites/ctf/"
M.SOUND_TAKEN = "sounds/ctf/flag_taken.wav"
M.SOUND_RETURNED = "sounds/ctf/flag_returned.wav"

-- The map's colour choices, as worm.alliance.
M.COLOUR = { Red = 0, Blue = 1, Green = 2, Yellow = 3, Purple = 4, Cyan = 5 }
M.NAME = { [0] = "Red", "Blue", "Green", "Yellow", "Purple", "Cyan" }
local SHEET = { neutral = ART .. "flag_neutral.png" }
for i = 0, 5 do SHEET[i] = ART .. "flag_" .. M.NAME[i]:lower() .. ".png" end
-- A base's glow, by colour.
local GLOW_RGB = { [0] = 0xFF3030, 0x3050FF, 0x30E040, 0xFFE030, 0xD040FF, 0x30E0E0 }

-- The sheet: 30 frames of 40x60, the cloth right of the pole, the pole's foot at (9, 56).
local W, H, FRAMES = 40, 60, 30
local FOOT_X, FOOT_Y = 9, 56
local ANIM = 5 -- game frames a sheet frame shows: 10 a second

local TOUCH_X = 14      -- a worm's middle this near the pole across touches it
local TOUCH_UP = 50     -- ... and from this far above the foot
local TOUCH_DOWN = 8    -- ... to this far below it
local STEAL_REACH = 20  -- the turn's worm this near the neutral flag's carrier takes it
local SETTLE = 400      -- a flag placed in the air drops at most this far to its floor
local MAX_FALL = 12     -- pixels a frame
local CHECK_EVERY = 5   -- a resting flag looks for the land under it this often
local LIFT = 30         -- a flag dropped inside the land rises out of it by at most this much

local flags, bases, out = {}, {}, {}
local carrying = {}   -- worm id -> the flag it carries
local on_event = {}   -- listeners: fn(kind, info)

local function emit(kind, info)
  for _, fn in ipairs(on_event) do fn(kind, info) end
end

-- `fn(kind, info)` hears what happens, with `info.flag`: "taken" (`worm`), "dropped", "home" (`why`, and
-- `worm` when one returned it), "captured" (`worm`, `loser`) and "won" (`worm`, `winner`).
function M.on(fn) on_event[#on_event + 1] = fn end

function M.flags() return flags end
function M.bases() return bases end
function M.out() return out end
function M.carried_by(worm) return carrying[worm.id] end

-- The name a flag goes by in messages: "Blue's flag" or "the flag".
function M.flag_name(f)
  if f.team == nil then return "the flag" end
  return M.NAME[f.team] .. "'s flag"
end

local function solid(x, y)
  return wa.land.solid(math.floor(x), math.floor(y))
end

-- Land under the pole's foot (its three columns).
local function standing(x, y)
  return solid(x - 1, y + 1) or solid(x, y + 1) or solid(x + 1, y + 1)
end

local function in_water(y)
  local water = wa.world.water()
  return water ~= nil and y >= water
end

local function off_map(x, y)
  local size = wa.world.size()
  return x < 0 or x >= size.w or y >= size.h
end

-- Reads the map's objects; call while the components install. False when there are no flags.
function M.install(flag_objects, base_objects)
  flags, bases, out, carrying = {}, {}, {}, {}
  for i, o in ipairs(flag_objects) do
    local team = M.COLOUR[o.params.team] -- nil: neutral
    flags[#flags + 1] = {
      index = i, name = o.name, team = team, x = o.x, y = o.y, home_x = o.x, home_y = o.y,
      vy = 0, state = "home", resting = false, check = 0, carrier = nil,
    }
  end
  for _, o in ipairs(base_objects) do
    local team = M.COLOUR[o.params.team]
    if team ~= nil then
      local b = { name = o.name, team = team, shape = shapes.of(o, "rectangle") }
      b.zone = glow.zone(b.shape, GLOW_RGB[team], 270)
      bases[#bases + 1] = b
    end
  end
  if #flags == 0 then return false end
  local sprites = { SHEET.neutral }
  for i = 0, 5 do sprites[#sprites + 1] = SHEET[i] end
  wa.assets.load({ sprites = sprites, sounds = { M.SOUND_TAKEN, M.SOUND_RETURNED }, gpu_prefix = ART })
  glow.load()
  local zones = {}
  for _, b in ipairs(bases) do zones[#zones + 1] = b.zone end
  glow.draw(zones, function(z)
    for _, b in ipairs(bases) do
      if b.zone == z then return out[b.team] or not M.can_score(b.team) end
    end
    return false
  end)
  return true
end

-- Drops each flag to the floor under its place: its home from now on.
function M.settle()
  for _, f in ipairs(flags) do
    local y = f.home_y
    for _ = 1, SETTLE do
      if standing(f.home_x, y) or in_water(y) or off_map(f.home_x, y) then break end
      y = y + 1
    end
    if standing(f.home_x, y) then
      f.home_y, f.y, f.resting = y, y, true
    else
      wa.log(string.format("Capture the Flag: %s has no floor under it; it falls from its place", f.name ~= "" and f.name or M.flag_name(f)))
    end
  end
end

-- Whether a colour's carrier may score: every flag of its colour is at home.
function M.can_score(alliance)
  for _, f in ipairs(flags) do
    if f.team == alliance and f.state ~= "home" and f.state ~= "gone" then return false end
  end
  return true
end

-- `why`: "returned" (by `worm`, of its own colour), "water" or "buried".
local function go_home(f, why, worm)
  if f.carrier then carrying[f.carrier] = nil end
  f.state, f.carrier = "home", nil
  f.x, f.y, f.vy, f.resting, f.check = f.home_x, f.home_y, 0, false, 0
  emit("home", { flag = f, why = why, worm = worm })
end

local function drop(f, x, y)
  if f.carrier then carrying[f.carrier] = nil end
  f.carrier = nil
  if in_water(y) or off_map(x, y) then
    go_home(f, "water")
    return
  end
  -- Out of the land, if the carrier was in it.
  local lifted = 0
  while solid(x, y) and lifted < LIFT do
    y, lifted = y - 1, lifted + 1
  end
  if solid(x, y) then
    go_home(f, "buried")
    return
  end
  f.state, f.x, f.y, f.vy, f.resting, f.check = "away", x, y, 0, false, 0
  emit("dropped", { flag = f })
end

local function take(f, worm)
  if f.carrier then carrying[f.carrier] = nil end
  f.state, f.carrier, f.resting = "carried", worm.id, false
  f.x, f.y = worm.x, worm.y
  carrying[worm.id] = f
  emit("taken", { flag = f, worm = worm })
end

local function touches(f, worm)
  local dy = worm.y - f.y
  return math.abs(worm.x - f.x) <= TOUCH_X and dy >= -TOUCH_UP and dy <= TOUCH_DOWN
end

-- A flag on the ground falls while nothing holds it up, and goes home in the water.
local function fall(f)
  if f.floating then
    if f.state ~= "home" then f.floating = false else return end
  end
  if f.resting then
    f.check = f.check + 1
    if f.check < CHECK_EVERY then return end
    f.check = 0
    if standing(f.x, f.y) then return end
    f.resting = false
  end
  f.vy = math.min(MAX_FALL, f.vy + wa.world.gravity())
  local steps = math.max(1, math.ceil(f.vy))
  local step = f.vy / steps
  for _ = 1, steps do
    if standing(f.x, f.y) then
      f.vy, f.resting, f.y = 0, true, math.floor(f.y)
      return
    end
    f.y = f.y + step
    if in_water(f.y) or off_map(f.x, f.y) then
      if f.state == "home" then
        -- Its home's floor is gone: it stays at home, in the air, rather than going home again and again.
        f.x, f.y, f.vy, f.resting, f.floating = f.home_x, f.home_y, 0, true, true
        wa.log(string.format("Capture the Flag: the floor under %s's home is gone; it stays there", M.flag_name(f)))
      else
        go_home(f, "water")
      end
      return
    end
  end
end

-- Takes a colour out: its teams surrender, its flags go, its carriers drop what they hold.
function M.knock_out(alliance)
  if out[alliance] then return end
  out[alliance] = true
  local teams = {}
  for _, w in ipairs(wa.worms.all()) do
    if w.alliance == alliance then
      teams[w.team] = true
      local f = carrying[w.id]
      if f then drop(f, w.x, w.y) end
    end
  end
  for _, team in ipairs(wa.sorted(teams)) do wa.teams.surrender(team) end
  for _, f in ipairs(flags) do
    if f.team == alliance and f.state ~= "gone" then
      if f.carrier then carrying[f.carrier] = nil end
      f.state, f.carrier = "gone", nil
    end
  end
end

local function base_of(worm)
  for _, b in ipairs(bases) do
    if b.team == worm.alliance and shapes.inside(b.shape, worm.x, worm.y) then return b end
  end
end

local function score(f, worm, b)
  f.state, f.carrier = "gone", nil
  carrying[worm.id] = nil
  b.zone.flash = wa.world.frame()
  if f.team ~= nil then
    emit("captured", { flag = f, worm = worm, loser = f.team })
    M.knock_out(f.team)
  else
    emit("won", { flag = f, worm = worm, winner = worm.alliance })
    local playing = {}
    for _, w in ipairs(wa.worms.all()) do playing[w.alliance] = true end
    for _, a in ipairs(wa.sorted(playing)) do
      if a ~= worm.alliance then M.knock_out(a) end
    end
  end
end

-- One simulation frame of the rules. `turn_worm` is the worm whose turn it is, or nil.
function M.frame(turn_worm)
  local living, by_id = wa.worms.all(), {}
  for _, w in ipairs(living) do by_id[w.id] = w end

  -- Carriers: follow them, drop the flag when they're gone.
  for _, f in ipairs(flags) do
    if f.state == "carried" then
      local w = by_id[f.carrier]
      if not w or w.hp <= 0 or out[w.alliance] then
        drop(f, f.x, f.y)
      else
        f.x, f.y = w.x, w.y
        if in_water(w.y) then drop(f, w.x, w.y) end -- a sinking carrier: the flag goes home
      end
    end
  end

  for _, f in ipairs(flags) do
    if f.state == "home" or f.state == "away" then
      fall(f)
    end
    if f.state == "home" or f.state == "away" then
      if f.team == nil then
        local w = turn_worm and by_id[turn_worm.id]
        if w and w.hp > 0 and not out[w.alliance] and not carrying[w.id] and touches(f, w) then take(f, w) end
      else
        for _, w in ipairs(living) do
          if w.hp > 0 and touches(f, w) then
            if w.alliance == f.team then
              if f.state == "away" then go_home(f, "returned", w) end
            elseif not out[w.alliance] and not carrying[w.id] then
              take(f, w)
              break
            end
          end
        end
      end
    elseif f.state == "carried" and f.team == nil and turn_worm then
      -- The turn's worm takes the neutral flag off its carrier by touching the carrier.
      local w, holder = by_id[turn_worm.id], by_id[f.carrier]
      if w and holder and w.id ~= holder.id and w.alliance ~= holder.alliance and w.hp > 0
          and not carrying[w.id] then
        local dx, dy = w.x - holder.x, w.y - holder.y
        if dx * dx + dy * dy <= STEAL_REACH * STEAL_REACH then take(f, w) end
      end
    end
  end

  -- Carriers in their own base score while their own flags are at home.
  for _, f in ipairs(flags) do
    if f.state == "carried" then
      local w = by_id[f.carrier]
      local b = w and base_of(w)
      if b and M.can_score(w.alliance) then score(f, w, b) end
    end
  end
end

-- Drawing: one brush a sheet. A flag on the ground stands on its foot; a carried one is held behind
-- its carrier, the cloth trailing. Both draw behind worms, in front of the land.
local BATCH
local REACH = 80

if wa.on and wa.on.draw then
  wa.on.draw(function()
    if #flags == 0 then return end
    if not BATCH then
      local turret = require("lib/turret")
      local depth = wa.depth.TERRAIN - 1
      BATCH = { neutral = turret.batch(SHEET.neutral, depth, nil, true) }
      for i = 0, 5 do BATCH[i] = turret.batch(SHEET[i], depth, nil, true) end
      BATCH.on_screen = turret.on_screen
    end
    local left, top, right, bottom = BATCH.on_screen(REACH)
    local now = wa.world.frame()
    local worms
    for _, f in ipairs(flags) do
      local x, y, mirror, carrier = f.x, f.y, false, nil
      local show = f.state ~= "gone"
      if f.state == "carried" then
        if not worms then
          worms = {}
          for _, w in ipairs(wa.worms.all()) do worms[w.id] = w end
        end
        local w = worms[f.carrier]
        if w then
          local facing = w.facing or 1
          x, y, mirror, carrier = w.x - 5 * facing, w.y - 4, facing == 1, w
        end
      end
      if show and (not left or (x >= left and x <= right and y >= top and y <= bottom)) then
        local sheet = BATCH[f.team == nil and "neutral" or f.team]
        local cx = mirror and (x + FOOT_X - W / 2) or (x - FOOT_X + W / 2)
        local frame = (now // ANIM + f.index * 7) % FRAMES
        sheet:put(cx, y - FOOT_Y + H / 2, mirror and -W or W, H, 0, frame, 0xFFFFFFFF, carrier)
      end
    end
    BATCH.neutral:flush()
    for i = 0, 5 do BATCH[i]:flush() end
  end)
end

return M
