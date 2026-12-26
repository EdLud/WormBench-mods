-- WASD Shooter: a utility; Space lifts the worm off, WASD nudges it around, the mouse aims and fires bazooka shells.

-- Speeds are pixels a frame, times are frames (50 a second).
local NUDGE_EVERY = 6 -- between two nudges of a held key
local NUDGE_SIDE, NUDGE_UP, NUDGE_DOWN = 1.3, 2.6, 1.5
local MAX_SPEED = 7
local AIR_DRAG, GROUND_DRAG = 0.97, 0.8
local STEP = 2 -- pixels moved between two land checks
local CLIMB = 3 -- pixels of slope a sideways move steps up
local EDGE = 6 -- pixels kept from the map's sides

local SHOT_EVERY = 12
local SHOT_SPEED = 24 -- a fully charged bazooka
local MUZZLE = 12 -- pixels from the worm's middle
local SHOT_SOUND = 75 -- the stock rocket release
local START_SOUND = 76 -- the stock Super Sheep's take-off

local ART = "sprites/wasd_shooter/"
local BORDERS = { "red", "blue", "green", "yellow", "purple", "cyan" }
local HELP = {
  { "WASD Shooter", color = "yellow" },
  "W A S D: fly",
  "Mouse: aim",
  "Hold left mouse button: fire",
  "Space: stop flying",
}

local CROSSHAIRS = { "crshairr", "crshairb", "crshairg", "crshairy", "crshairp", "crshairc" }
local CAN_START = {
  standing = true, walking = true, ready = true, jump_prepare = true, jumping = true,
  jump_falling = true, falling = true, after_rope = true,
}

local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end

return {
  defaults = { ammo = { round_start = -1 }, delay = 0 },

  install = function(ctx)
    local flight -- { id, x, y, vx, vy, held, next_shot, crosshair, help }
    local space_held = true
    local over = false -- the turn is in its retreat or done

    local function selected(worm)
      return worm.turn and worm.hp > 0 and worm.weapon == ctx.id and not over
    end

    local function start(worm)
      if worm.taken or not CAN_START[worm.state] then return end
      if not worm:take{ turn = "freeze" } then return end
      wa.sound.play(worm, START_SOUND)
      flight = {
        id = worm.id, x = worm.x, y = worm.y, vx = worm.vx, vy = worm.vy, held = {},
        next_shot = wa.world.frame(),
        crosshair = wa.cursor.spawn{ owner = worm, sprite = CROSSHAIRS[worm.alliance + 1] or CROSSHAIRS[1] },
        help = wa.hud.window{
          lines = HELP, font = "medium", x = -10, y = -57, align = "bottom_right", -- over the utility tray
          border = BORDERS[worm.alliance + 1] or "grey", to = "coalition", alliance = worm.alliance,
        },
      }
    end

    -- `worm` is nil when the flight's worm is gone.
    local function stop(worm)
      local f = flight
      flight = nil
      f.crosshair:remove()
      f.help:close()
      if worm and worm.taken then worm:release(f.vx, f.vy) end
    end

    -- True on the frame a key goes down and every NUDGE_EVERY frames while it's held.
    local function nudges(f, name, down)
      local n = down and (f.held[name] or 0) + 1 or 0
      f.held[name] = n
      return n > 0 and (n - 1) % NUDGE_EVERY == 0
    end

    local function steer(f)
      local keys = wa.world.keys() -- WASD and the arrow keys; W is `jump`
      if nudges(f, "left", keys.left) then f.vx = f.vx - NUDGE_SIDE end
      if nudges(f, "right", keys.right) then f.vx = f.vx + NUDGE_SIDE end
      if nudges(f, "up", keys.jump or keys.up) then f.vy = f.vy - NUDGE_UP end
      if nudges(f, "down", keys.down) then f.vy = f.vy + NUDGE_DOWN end
    end

    local function move(worm, f)
      f.vx = clamp(f.vx * AIR_DRAG, -MAX_SPEED, MAX_SPEED)
      f.vy = clamp(f.vy * AIR_DRAG + wa.world.gravity() * (worm.gravity or 1), -MAX_SPEED, MAX_SPEED)

      local buried = not worm:fits(f.x, f.y, "terrain") -- it moves freely until it's out
      local function fits(x, y) return buried or worm:fits(x, y, "terrain") end

      local left, right, top = EDGE, wa.world.size().w - EDGE, wa.world.sky()
      local steps = math.max(1, math.ceil(math.max(math.abs(f.vx), math.abs(f.vy)) / STEP))
      for _ = 1, steps do
        local x = clamp(f.x + f.vx / steps, left, right)
        if fits(x, f.y) then
          f.x = x
        else
          local climbed = false
          for up = 1, CLIMB do
            if fits(x, f.y - up) then
              f.x, f.y, climbed = x, f.y - up, true
              break
            end
          end
          if not climbed then f.vx = 0 end
        end
        local y = math.max(f.y + f.vy / steps, top)
        if fits(f.x, y) then
          f.y = y
        else
          if f.vy > 0 then f.vx = f.vx * GROUND_DRAG end
          f.vy = 0
        end
      end
      worm:carry(f.x, f.y)
    end

    local function shoot(worm, f)
      local aim = wa.world.pointer()
      local dx, dy = aim.x - f.x, aim.y - f.y
      if dx ~= 0 then worm.facing = dx < 0 and -1 or 1 end
      local now = wa.world.frame()
      if not aim.down or now < f.next_shot then return end
      local d = math.sqrt(dx * dx + dy * dy)
      if d < 1 then dx, dy, d = worm.facing, 0, 1 end
      dx, dy = dx / d, dy / d
      f.next_shot = now + SHOT_EVERY
      local ok, err = pcall(wa.weapons.launch, {
        weapon = "stock.bazooka", owner = worm,
        x = f.x + dx * MUZZLE, y = f.y + dy * MUZZLE,
        vx = dx * SHOT_SPEED, vy = dy * SHOT_SPEED,
      })
      if ok then wa.sound.play(worm, SHOT_SOUND) else wa.log("WASD Shooter: no shell: " .. tostring(err)) end
    end

    wa.weapons.replace{
      copy_from = "stock.teleport", -- its cursor, unseen, is what the mouse moves
      name = "WASD Shooter",
      panel_icon = ART .. "icon.png",
      is_weapon = true,
      eat_fire = true,
      click_finish = false,
      handling = { ends_turn = false, remember_selection = true },
      on_select = { cursor = true },
      -- Held as the Dynamite, whose take-out sheets are the stock utilities' here.
      hold_as = "stock.dynamite",
      worm_sprites = {
        wdynlnk = ART .. "pick_p.png", wdynlnku = ART .. "pick_u.png", wdynlnkd = ART .. "pick_d.png",
      },
      params = { gpu_prefix = ART },
    }

    wa.on.worm_message(function(worm)
      if flight and flight.id == worm.id and (not worm.taken or not selected(worm)) then
        stop(worm) -- a hit knocked it loose, or the weapon or the turn is gone
      end
      if not selected(worm) then return end
      local f = flight

      local space = wa.world.keys().space or false
      local pressed = space and not space_held
      space_held = space
      if pressed then
        if f then stop(worm) else start(worm) end
        return
      end
      if not f then return end

      steer(f)
      move(worm, f)
      if f.y >= wa.world.water() then return stop(worm) end
      shoot(worm, f)
      wa.camera.look(f.x, f.y, { priority = 0, owner = worm }) -- the cursor's own priority: both stay in view
    end, { msgs = { wa.msg.FRAME_FINISH } })

    local function finish()
      over = true
      for _, worm in ipairs(wa.worms.all()) do
        if flight and flight.id == worm.id then stop(worm) end
      end
      if flight then stop() end
    end
    wa.on.turn_retreat(finish)
    wa.on.turn_end(finish)
    wa.on.turn_start(function()
      finish()
      over, space_held = false, true
    end)
  end,
}
