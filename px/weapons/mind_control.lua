-- Mind Control: walk a glowing worm touching yours in front for some seconds, until Alt or a hurt worm.
-- Project X's Skin Changer (rafa``2), under a name of its own.

local weapon = {}
local ID = "px.mind_control"
local ART = "sprites/mind_control/"
local LOOK, IDLE = ART .. "look.png", ART .. "idle.png" -- Project X's wll and wil, facing left
local HEARTBEAT = "sounds/mind_control/heartbeat.wav"

local LOOK_FRAMES, IDLE_FRAMES = 16, 20
local LOOK_SPEED, IDLE_SPEED = 0.03, 0.02 -- of a strip a frame, as Project X's
local DELAY = 20 -- frames before the trance (Project X's 200, less 10 a frame)
local REACH, HALF = 26, 15 -- the box in front of the user that finds the worm
local BEAT_FIRST, BEAT_EVERY = 15, 250
local REFUSED = 120 -- WA's sound, four times, for a worm still reeling from a hit
local GONE = { drowning = true, dying = true, dead = true }
-- A hit worm's states, and a fall's: the spin with fall damage armed, a blast, getting up.
local KNOCKED = { hit = true, blasted = true, getting_up = true }
local SETTLED = { standing = true, walking = true, ready = true }
local MOVES = { "left", "right", "up", "down" }
local PURPLE = 0xB060FF
local GLOW = { color = 0xFFFFFF, glow = 0.7, glow_color = PURPLE } -- the controlled worm
local FRAMES_PER_SECOND = 50
local control_frames = 15 * FRAMES_PER_SECOND -- the `seconds` option

-- The link in progress: host (the user's worm, A) and client (the controlled one,
-- B) ids, its phase (delay, look, idle, back), the strip's place `pos` and direction,
-- frames since the trance began, and the frames of control left.
local link
-- Worms hurt and not back on their feet since: Project X's GotDamage, the damage
-- WA has yet to show. A worm in it can't be taken, and one taken loses control.
local reeling = {}

local function worm_by_id(id)
  for _, w in ipairs(wa.worms.all()) do
    if w.id == id then return w end
  end
end

-- Project X's SCFindTarget: the first other worm in the 26 by 30 box in front.
local function target_of(user)
  local x0 = user.facing > 0 and user.x or user.x - REACH
  for _, w in ipairs(wa.worms.all{ near = { user.x, user.y, REACH + HALF } }) do
    if w.id ~= user.id and w.hp > 0 and w.x >= x0 and w.x <= x0 + REACH
        and w.y >= user.y - HALF and w.y <= user.y + HALF then
      return w
    end
  end
end

local function show(host, on)
  host.body_visible = on
  host.hide_hud = not on and { labels = true, arrow = true } or false
end

local function finish(host)
  if host then
    if host.taken then host:release(0, 0) end
    show(host, true)
    wa.sound.play(host, HEARTBEAT)
    -- Kept selected, an empty Mind Control was lent a shot: it goes back.
    if link and link.ammo and host:ammo(ID) ~= link.ammo then host:ammo(ID, { set = link.ammo }) end
  end
  if link and link.glowing then
    local client = worm_by_id(link.client)
    if client then client.tint = link.tint end
  end
  link = nil
end

local function fire(shot)
  local user = shot.worm
  if link then return end
  local client = target_of(user)
  if not client then return end -- as Project X: the use is spent on nobody
  if reeling[client.id] or KNOCKED[client.state] then
    for _ = 1, 4 do wa.sound.play(user, REFUSED) end
    -- Project X gave it back to the target's team; it goes back to the user's.
    if user:ammo(ID) >= 0 then user:ammo(ID, 1) end
    return
  end
  link = { host = user.id, client = client.id, phase = "delay", wait = DELAY, pos = 0, dir = 1, age = 0 }
end

-- The user's worm hit, knocked or let go by the engine (a worm falling on it)
-- ends it at once; a hit or knocked controlled worm ends control at once, then
-- the trance turns back; so do Alt and the turn's last second.
local function ending(host, client)
  if link.host_hurt or KNOCKED[host.state] or not host.taken then return "host" end
  if not client or link.client_hurt or GONE[client.state] or KNOCKED[client.state] then return "client" end
  if wa.world.keys().alt or wa.world.turn_clock() <= 0 or link.left <= 0 then return "user" end
end

-- Keys reach the controlled worm only while nothing has ended control, checked as
-- they arrive: a knock this frame stops them this frame.
local function controlled(host)
  if not link or link.phase ~= "idle" then return nil end
  local client = worm_by_id(link.client)
  if not client or ending(host, client) then return nil end
  return client
end

local function step()
  local host, client = worm_by_id(link.host), worm_by_id(link.client)
  if not host or GONE[host.state] then finish(host); return end

  if link.phase == "delay" then
    link.wait = link.wait - 1
    if link.wait > 0 then return end
    if not client or link.client_hurt or KNOCKED[client.state] or not host:take{ turn = "run" } then
      finish(nil); return
    end
    show(host, false)
    link.phase, link.facing, link.left = "look", host.facing, control_frames
    link.tint, link.glowing = client.tint, true
    client.tint = GLOW
  end

  link.age = link.age + 1
  if link.age == BEAT_FIRST then wa.sound.play(host, HEARTBEAT) end

  if link.phase ~= "back" then
    local why = ending(host, client)
    if why == "host" then finish(host); return end
    if why then
      link.phase, link.pos, link.dir = "back", 1, -1
    end
  end

  if link.phase == "look" then
    link.pos = link.pos + LOOK_SPEED
    if link.pos > 1 then link.phase, link.pos, link.dir = "idle", 0, 1 end
  elseif link.phase == "idle" then
    link.left = link.left - 1
    link.pos = link.pos + IDLE_SPEED * link.dir
    if link.pos > 1 then link.pos, link.dir = 1, -1 elseif link.pos < 0 then link.pos, link.dir = 0, 1 end
    if link.age % BEAT_EVERY == 0 then wa.sound.play(host, HEARTBEAT) end
  else -- back
    link.pos = link.pos - LOOK_SPEED
    if link.pos < 0 then finish(host) end
  end
end

weapon.definition = {
  copy_from = "stock.prod", name = "Mind Control",
  panel_icon = ART .. "icon.png",
  handling = { remember_selection = false, ends_turn = false, retreat = 0 },
  on_fire = fire,
  sprites = { LOOK, IDLE },
  sounds = { HEARTBEAT },
  params = { gpu_prefix = ART },
}

function weapon.configure(ctx)
  control_frames = (ctx.option("seconds") or 15) * FRAMES_PER_SECOND
end

function weapon.setup()
  wa.assets.load{ wa_sprites = { "worm" }, worm_glow = true } -- the controlled worm's glow
  wa.on.hurt(function(hit)
    local w = hit.worm
    if not w or hit.phase ~= "post" or hit.kind == "poison" then return end
    if (hit.lost or 0) <= 0 and (hit.expected or 0) <= 0 then return end
    reeling[w.id] = true
    if link and w.id == link.client then link.client_hurt = true end
    if link and w.id == link.host then link.host_hurt = true end
  end)
  wa.on.turn_end(function()
    if link then finish(worm_by_id(link.host)) end
  end)

  wa.on.frame(function()
    -- Back on its feet: WA has shown its damage, and it can be taken again.
    for _, id in ipairs(wa.sorted(reeling)) do
      local w = worm_by_id(id)
      if not w or SETTLED[w.state] then reeling[id] = nil end
    end
    if link then step() end
  end)

  -- The user's keys go to the worm it controls. The engine clears a held worm's
  -- arrow keys at its FRAME_FINISH, after this hook, so they are read here; its
  -- facing is held, as WA would turn it. Enter and Backspace jump and backflip.
  wa.on.worm_message(function(worm, msg)
    if not link or worm.id ~= link.host then return end
    if msg == wa.msg.FRAME_FINISH then
      -- WA hands the user's worm back the weapon it held before Mind Control (its
      -- crosshair and HUD with it): Mind Control stays selected while it lasts.
      if worm.weapon ~= ID then
        if not link.ammo then link.ammo = worm:ammo(ID) end
        worm:equip(ID)
      end
      if link.phase == "delay" then return end
      worm.facing = link.facing
      local client = controlled(worm)
      if not client then return end
      local keys = worm.keys
      for _, key in ipairs(MOVES) do
        if keys[key] then client:input{ key = key } end
      end
      return
    end
    if link.phase == "delay" then return end
    local client = controlled(worm)
    if client then client:input{ key = msg == wa.msg.JUMP and "jump" or "backflip" } end
    return "eat"
  end, { msgs = { wa.msg.FRAME_FINISH, wa.msg.JUMP, wa.msg.JUMP_UP } })

  -- The tooltip: where every weapon's is, the engine moving it up over the control bar's
  -- band (wa.hud.reserve); a DLL without the band has it over the bar, as the Helicopter's.
  local reserves = wa.hud and wa.hud.reserve ~= nil
  require("lib/weapon_hint").hint(ID, function()
    if link and link.phase ~= "delay" then return "Mind Control\nAlt: let go" end
  end, { y = not reserves and -77 or nil })

  -- The control left, of the `seconds` option: the Helicopter's dash bar (WA's wind
  -- bar's size and look), in the controlled worm's glow. Right over the wind bar in a band
  -- it reserves, glow and all; a DLL without the band has it over the utility tray's place.
  local BAR_W, BAR_H, BAR_RIGHT, BAR_BOTTOM, GLOW = 181, 17, 9, 56, 6
  local BLACK, LINE = 0xFF000000, 0xFFFCFEFC
  local function rect(x, y, w, h, color) wa.hud.rect({ x = x, y = y, w = w, h = h, color = color }) end
  wa.on.hud(function()
    if not link or link.phase == "delay" then return end
    wa.panel.close() -- the user's team picks no weapon meanwhile, as Project X's
    local sw, sh = wa.hud.size()
    if sw <= 0 then return end
    local x = sw - BAR_RIGHT - BAR_W
    local y = reserves and wa.hud.reserve(BAR_H + 2 * GLOW) + GLOW or sh - BAR_BOTTOM - BAR_H
    for i = 3, 1, -1 do -- the glow: purple, fading out over GLOW pixels
      rect(x - 2 * i, y - 2 * i, BAR_W + 4 * i, BAR_H + 4 * i, (0x48 - 0x10 * i) * 0x1000000 + PURPLE)
    end
    rect(x + 1, y + 1, BAR_W - 2, BAR_H - 2, BLACK)
    rect(x + 1, y, BAR_W - 2, 1, LINE)
    rect(x + 1, y + BAR_H - 1, BAR_W - 2, 1, LINE)
    rect(x, y + 1, 1, BAR_H - 2, LINE)
    rect(x + BAR_W - 1, y + 1, 1, BAR_H - 2, LINE)
    rect(x + 2, y + 2, BAR_W - 4, BAR_H - 4, 0xE03A2058)
    local left = math.max(0, math.min(1, link.left / control_frames))
    local w = math.floor((BAR_W - 4) * left + 0.5)
    if w > 0 then rect(x + 2, y + 2, w, BAR_H - 4, 0xFF000000 + PURPLE) end
  end)

  local rider_art = require("lib/rider_art")
  local tint_ok = rider_art.supports_tint()
  wa.on.draw(function()
    if not link or link.phase == "delay" then return end
    local host = worm_by_id(link.host)
    if not host then return end
    local sheet, frames = LOOK, LOOK_FRAMES
    if link.phase == "idle" then sheet, frames = IDLE, IDLE_FRAMES end
    local frame = math.min(frames - 1, math.max(0, math.floor(link.pos * frames)))
    local x, y, h = host.x, host.y, 30
    local l = link.facing > 0 and h or -h -- the art faces left: mirrored facing right
    local q = { sprite = sheet, frame = frame, depth = wa.depth.WORMS,
      points = { { x + l, y - h }, { x - l, y - h }, { x - l, y + h }, { x + l, y + h } } }
    if tint_ok then q.visibility, q.tint = host, true end
    wa.draw.quad(q)
  end)
end

return weapon
