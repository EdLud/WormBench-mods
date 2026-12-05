-- EMP Limited: electronics go down for 10 seconds, or until the next turn starts.

local emp = require("lib/emp")
local weapon = {}
local ID = "px.emp_limited"
local ART = "sprites/emp/"
local FLASH = ART .. "EMPFlash.png"
local SOUND = {
  emp1 = "sounds/emp/sndemp1.wav", emp2 = "sounds/emp/sndemp2.wav", circuit = "sounds/emp/empcircuit.wav",
  flash = "sounds/emp/sndempflash.wav", on = "sounds/emp/empturnon.wav",
}

local LIFE_MS = 10000
local WARN_MS = LIFE_MS - 3000
local JET_MS = 500 -- from then on the user's own jet pack fails
local SINK, SINK_MAX = 0.015, 5 -- pixels/frame per frame, and the top speed it sinks at

local pulse -- the EMP while electronics are down: { owner, x, y, at, last_vy }

local function worm_by_id(id)
  for _, w in ipairs(wa.worms.all()) do
    if w.id == id then return w end
  end
end

local function restore(sound_at)
  if not pulse then return end
  pulse = nil
  emp.set(false)
  if sound_at then wa.sound.play(sound_at, SOUND.on) end
end

local function fire(shot)
  local worm = shot.worm
  if pulse then
    -- Project X gives the shot back while one is still going.
    if worm:ammo(ID) >= 0 then worm:ammo(ID, 1) end
    wa.hud.message_top("EMP still active!")
    return
  end
  pulse = { owner = worm.id, x = worm.x, y = worm.y, at = wa.world.frame() }
  emp.set(true)
  if wa.world.frame() % 2 == 0 then
    wa.sound.play(worm, SOUND.emp1)
  else
    wa.sound.play(worm, SOUND.emp2)
    wa.sound.play(worm, SOUND.circuit)
  end
  wa.hud.message_top("EMP! Electronics are down")
end

weapon.definition = {
  copy_from = "stock.armageddon", name = "EMP Limited",
  panel_icon = ART .. "EMPicon1.png",
  handling = { remember_selection = false, retreat = 3000 },
  on_fire = fire,
  sprites = { FLASH },
  sounds = { SOUND.emp1, SOUND.emp2, SOUND.circuit, SOUND.flash, SOUND.on },
  params = { gpu_prefix = ART },
}

weapon.requires = { "lib/emp" }

-- WA's mines, as Project X's EMP: each stops counting, its fuse back, and its proximity goes off,
-- so no worm sets it off; the proximity comes back on for those it turned off.
local mines_off, reads_proximity = {}, nil

local function switch_mines(off)
  if not off then
    for _, m in ipairs(mines_off) do
      if m.proximity == false then m.proximity = true end -- a freed mine reads nil
    end
    mines_off = {}
    return
  end
  for _, m in ipairs(wa.mines.all()) do
    if reads_proximity == nil then
      local ok, on = pcall(function() return m.proximity end)
      reads_proximity = ok and type(on) == "boolean"
      if not reads_proximity then wa.log("EMP Limited: this DLL can't switch a mine's proximity, so mines stay on") end
    end
    if not reads_proximity then return end
    m:disarm()
    if m.proximity then
      m.proximity = false
      mines_off[#mines_off + 1] = m
    end
  end
end

function weapon.setup()
  local selected, turn_open = nil, false
  emp.register("mine", switch_mines)

  wa.on.turn_start(function()
    if turn_open then return end
    turn_open = true
    restore(nil)
  end)
  wa.on.turn_end(function() turn_open = false end)

  wa.on.frame(function()
    -- Taking the EMP out plays its charge-up, as Project X's M_SETWEAPON.
    for _, w in ipairs(wa.worms.all()) do
      if w.turn then
        if w.weapon == ID and selected ~= ID then wa.sound.play(w, SOUND.flash) end
        selected = w.weapon
        break
      end
    end

    if not pulse then return end
    local ms = (wa.world.frame() - pulse.at) * 20
    local owner = worm_by_id(pulse.owner)

    -- The user's jet pack loses its lift: no thrust up, a slow sink (Project X's EMPControls).
    if owner and owner.state == "jetpacking" and ms > JET_MS then
      local last = pulse.last_vy
      if last then
        local floor = last < SINK_MAX and math.min(last + SINK, SINK_MAX) or last
        if owner.vy < floor then owner.vy = floor end
      end
      pulse.last_vy = owner.vy
    else
      pulse.last_vy = nil
    end

    if ms == WARN_MS then wa.hud.message_top("Electronics come back in 3 seconds") end
    if ms >= LIFE_MS then restore(owner) end
  end)

  -- Project X's flash: a ring that bursts out from the user, then keeps widening as it fades.
  wa.on.draw(function()
    if not pulse then return end
    local n = wa.world.frame() - pulse.at
    local alpha = 255 - n
    if alpha <= 0 then return end
    local factor = 0.5 + 0.25 * math.min(n, 31) + 0.075 * math.max(0, n - 31)
    local r = 128 * factor
    local x, y = pulse.x, pulse.y
    wa.draw.quad{ sprite = FLASH, frame = 0, depth = wa.depth.EFFECTS,
      color = alpha * 0x1000000 + 0xD7D7D7,
      points = { { x - r, y - r }, { x + r, y - r }, { x + r, y + r }, { x - r, y + r } } }
  end)
end

return weapon
