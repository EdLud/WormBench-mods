-- Climb: switched on for the turn, a worm holding Shift grips the wall beside it and climbs it.
-- Project X's Climb (utility_climb).

local ID = "px.climb"
local ART, SND = "sprites/climb/", "sounds/climb/"
local MASK, CLAW = ART .. "maska.png", ART .. "claw.png" -- Project X's art, facing left
local ON_SOUND, OFF_SOUND = SND .. "climb_on.wav", SND .. "climb_off.wav"
local PICKS = { SND .. "pick1.wav", SND .. "pick2.wav", SND .. "pick3.wav", SND .. "pick4.wav", SND .. "pick5.wav" }

-- Project X's probes: lines 20 px out from the worm's middle, ending 6 px above
-- and below it. A wall they reach on a side is one the worm can grip.
local REACH, SPREAD = 20, 6
local PULL, SIDE, UP = 0.5, 0.5, 1.33 -- px a frame: into the wall, away from it, up it
local LEDGE_VX, LEDGE_VY = 1, -1.5 -- climbed past the top: a hop onto the ledge
local OVERHANG = 3 -- climbing, it leans out this far round a bulge in the wall
local PICK_EVERY = 50 -- frames between the pick sounds while it holds a wall
-- The claws: 6 frames over 36 game frames, the far claw 8 frames ahead.
local CLAW_CYCLE, CLAW_FRAMES, CLAW_LEAD = 36, 6, 8
local MASK_W, MASK_H, CLAW_SIZE = 27, 37, 15
-- What a worm grips from: its feet, or the air under its own control. A worm
-- knocked flying stays WA's.
local GRIP = {
  standing = true, walking = true, ready = true, jump_prepare = true, jumping = true,
  jump_falling = true, falling = true, parachuting = true, after_rope = true,
}

local weapon = {
  defaults = { instant_use = "auto_use" },
  definition = {
    copy_from = "stock.double_turn_time",
    name = "Climb",
    panel_icon = ART .. "climb_ico.png",
    handling = { remember_selection = false, ends_turn = false, retreat = 3000 },
    utility = { effect = "scripted" },
    sprites = { MASK, CLAW },
    sounds = { ON_SOUND, OFF_SOUND, PICKS[1], PICKS[2], PICKS[3], PICKS[4], PICKS[5] },
    params = { gpu_prefix = ART },
  },
  requires = { "lib/turn_controls" },
}


-- A wall within reach on side `dir` (1 right, -1 left).
local function wall(x, y, dir)
  local x0, y0, x1 = x // 1, y // 1, (x + REACH * dir) // 1
  return wa.land.trace(x0, y0, x1, y0 - SPREAD) ~= nil or wa.land.trace(x0, y0, x1, y0 + SPREAD) ~= nil
end

function weapon.setup()
  local icon = require("lib/utility_icon")
  local controls = require("lib/turn_controls")
  local shared = require("lib/shared")
  -- On a Siege Ladder, Shift aims: no gripping there (Project X's UsingLadder).
  local function on_ladder(worm) return shared.on_ladder ~= nil and shared.on_ladder(worm) end

  local enabled = {} -- worm id -> true: switched on this turn
  -- worm id -> the climb: where it holds the worm, whether it's going up,
  -- the frame it gripped, the frames to the next pick sound and which one.
  local climbing = {}

  local function let_go(worm, vx, vy)
    climbing[worm.id] = nil
    if worm.taken then worm:release(vx, vy) end
    worm.body_visible = true
  end

  local function switch_on(worm)
    enabled[worm.id] = true
    wa.sound.play(worm, ON_SOUND)
    icon.on(ID, worm)
  end

  local function switch_off(worm)
    enabled[worm.id] = nil
    wa.sound.play(worm, OFF_SOUND)
    icon.off(ID, worm)
    if climbing[worm.id] then let_go(worm, 0, 0) end
  end

  controls.register(ID, {
    fire = function(worm)
      if enabled[worm.id] then
        switch_off(worm)
      else
        switch_on(worm)
        worm:ammo(ID, -1)
      end
      return "eat"
    end,
    on = function(worm)
      if enabled[worm.id] then return false end
      switch_on(worm)
      return true
    end,
    finish = function()
      for _, worm in ipairs(wa.worms.all()) do
        if climbing[worm.id] then let_go(worm, 0, 0) end
        if enabled[worm.id] then wa.sound.play(worm, OFF_SOUND) end
      end
      enabled, climbing = {}, {}
      icon.off_all(ID)
    end,
    hint = function()
      return "Shift: grip a wall\nUp: climb"
    end,
  })
  controls.setup()

  -- One step of the climb: into the wall until it touches, away from it on the
  -- arrow that points away, up on Up. Down does nothing, as Project X's: let go
  -- of Shift to drop.
  local function climb(worm, c, keys, f)
    local x, y = c.x, c.y
    local away = (f > 0 and keys.left or f < 0 and keys.right) and true or false
    local dx, dy = 0, keys.up and -UP or 0
    if away then
      dx = -f * SIDE
    elseif worm:fits(x + f, y, "terrain") then
      dx = f * PULL
    end
    local nx, ny = x + dx, y + dy
    if not worm:fits(nx, ny, "terrain") then
      local leaned = false
      if dy ~= 0 then
        for k = 1, OVERHANG do
          if worm:fits(nx - f * k, ny, "terrain") then nx, leaned = nx - f * k, true; break end
        end
      end
      if not leaned then
        if worm:fits(x + dx, y, "terrain") then
          ny = y
        elseif worm:fits(x, y + dy, "terrain") then
          nx = x
        else
          nx, ny = x, y
        end
      end
    end
    c.x, c.y, c.rising = nx, ny, dy < 0
    worm:carry(nx, ny)
  end

  wa.on.worm_message(function(worm)
    local c = climbing[worm.id]
    if c and not worm.taken then -- WA knocked it loose
      climbing[worm.id], c = nil, nil
      worm.body_visible = true
    end
    local keys = wa.world.keys()
    if not (enabled[worm.id] and worm.turn and keys.shift and worm.hp > 0) then
      if c then let_go(worm, 0, 0) end
      return
    end
    if not c and (worm.taken or not GRIP[worm.state] or on_ladder(worm)) then return end

    local x, y = c and c.x or worm.x, c and c.y or worm.y
    local f = worm.facing >= 0 and 1 or -1
    if not wall(x, y, f) then
      if not wall(x, y, -f) then
        -- Past the top on Up: over onto the ledge; else the wall is gone.
        if c then
          if c.rising then let_go(worm, f * LEDGE_VX, LEDGE_VY) else let_go(worm, 0, 0) end
        end
        return
      end
      f = -f -- it turns to the wall
    end
    if c and y >= wa.world.water() then let_go(worm, 0, 0); return end

    if not c then
      if not worm:take{ turn = "run" } then return end
      c = { x = x, y = y, since = wa.world.frame(), pick_wait = 0, pick = 0 }
      climbing[worm.id] = c
      worm.body_visible = false
    end
    worm.facing = f
    climb(worm, c, keys, f)

    -- Against the wall, a pick sound once a second, each in turn.
    c.pick_wait = c.pick_wait - 1
    if c.pick_wait <= 0 and not worm:fits(c.x + f, c.y, "terrain") then
      c.pick_wait = PICK_EVERY
      c.pick = c.pick % #PICKS + 1
      wa.sound.play(worm, PICKS[c.pick])
    end
  end, { msgs = { wa.msg.FRAME_FINISH } })

  -- The climbing worm: Project X's masked body and its two claws on the wall,
  -- mirrored facing right, hidden where the worm is.
  local rider_art = require("lib/rider_art")
  local body = rider_art.brush{ sprite = MASK, depth = wa.depth.WORMS }
  local near_claw = rider_art.brush{ sprite = CLAW, depth = wa.depth.WORMS - 2 }
  local far_claw = rider_art.brush{ sprite = CLAW, depth = wa.depth.WORMS - 1 }
  local quad = {}
  local function draw(brush, worm, x, y, w, h, frame)
    local l, t = w / 2 * worm.facing, h / 2 -- the art faces left: its left edge on the facing side
    quad[1], quad[2], quad[3], quad[4] = x + l, y - t, x - l, y - t
    quad[5], quad[6], quad[7], quad[8] = x - l, y + t, x + l, y + t
    quad[9], quad[10] = frame, 0xFFFFFFFF
    brush:quads(quad, 1, worm)
  end
  wa.on.draw(function()
    for _, worm in ipairs(wa.worms.all()) do
      local c = climbing[worm.id]
      if c then
        local f, x, y = worm.facing, worm.x, worm.y
        local t = wa.world.frame() - c.since
        local step = CLAW_CYCLE // CLAW_FRAMES
        draw(body, worm, x + 2 * f, y + 4, MASK_W, MASK_H, 0)
        draw(far_claw, worm, x + 11 * f, y + 2, CLAW_SIZE * 1.4, CLAW_SIZE * 1.4, (t % CLAW_CYCLE) // step)
        draw(near_claw, worm, x + 15 * f, y + 4, CLAW_SIZE * 1.2, CLAW_SIZE * 1.2,
          ((t + CLAW_LEAD) % CLAW_CYCLE) // step)
      end
    end
  end)
end

function weapon.configure(ctx, spec)
  require("lib/turn_controls").configure(ID, ctx.data)
  -- Project X's worm: it pulls its mask on as it takes Climb out (WA's utility
  -- take-out, wutllnk) and holds it masked. A DLL that knows wutllnk also has
  -- wa.hud.reserve; on one without, the worm keeps WA's poses.
  if spec and wa.hud and wa.hud.reserve then
    spec.worm_sprites = {
      wutllnk = ART .. "climb_pick_p.png",
      wutllnku = ART .. "climb_pick_u.png",
      wutllnkd = ART .. "climb_pick_d.png",
      weaponlnk = ART .. "climb_aim_p.png",
      weaponlnku = ART .. "climb_aim_u.png",
      weaponlnkd = ART .. "climb_aim_d.png",
    }
  end
end

return weapon
