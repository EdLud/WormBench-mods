-- Bowling Ball Strike: drops three bowling balls that roll and crush what they hit.

local weapon = {}

weapon.record = {
  handling = {
    ends_turn = true,
  },
}

function weapon.definition()
  local shared = require("lib/shared")
  local fires = shared.fires
  return require("lib/weapon").merge(weapon.record, {
    wep = "weps/sheep_strike.wep",
    panel_icon = "sprites/bowling_ball/strike_icon.png",
    sprites = { "sprites/bowling_ball/ball.png", "sprites/bowling_ball/glow.png", "sprites/bowling_ball/spark.png",
          "sprites/bowling_ball/sheen.png" },
    params = { gpu_prefix = "sprites/bowling_ball/" },
    on_select = { cursor = true },
    on_click = function(ev) fires.bowling_strike(ev) end,
  })
end

weapon.requires = { "lib/bowling_balls" }

function weapon.setup()
  local shared = require("lib/shared")
  local fires = shared.fires
  local balls = require("lib/bowling_balls")
  local RADIUS, INERTIA_Y = balls.RADIUS, balls.INERTIA_Y
  local spawn_ball = shared.spawn_bowling_ball

  local STRIKE_BALLS = 3
  local STRIKE_SPACING = 48
  local STRIKE_SPEED = 5
  local STRIKE_Y = -128 -- PX's PlaneAppearYOffset
  local PLANE = "airjetb"
  local PLANE_SOUND = 52 -- WA's air strike sound (its Sound)
  local PLANE_EDGE = 16 -- PX's PlaneAppearXOffset
  local rider_art = require("lib/rider_art")
  -- After 1.0.0 the plane is drawn in wa.on.draw and its sound is a voice at
  -- the plane; on 1.0.0 it's an actor.
  local drawn = rider_art.sized()
  local planes = {} -- strikes in flight, in the order they started

  local function drift(y0, y1, vx)
    local g = wa.world.gravity()
    if g <= 0 then return 0 end
    local x, y, vy, lvy = 0, y0, 0, 0
    for _ = 1, 3000 do
      if y >= y1 then break end
      local vy2 = vy + g
      x, y = x + vx, y + vy2
      vy = vy2 + INERTIA_Y * (vy2 - lvy)
      lvy = vy
    end
    return x
  end

  fires.bowling_strike = function(ev)
    local dir = (ev.vx or 0) < 0 and -1 or 1
    local y0 = STRIKE_Y
    local back = drift(y0, ev.y - RADIUS, STRIKE_SPEED * dir)
    local drops = {}
    for i = 1, STRIKE_BALLS do
      drops[i] = ev.x - back + (i - (STRIKE_BALLS + 1) / 2) * STRIKE_SPACING * dir
    end
    local width = wa.world.size().w
    local lead = 0
    while (dir > 0 and drops[1] - lead * STRIKE_SPACING > -PLANE_EDGE)
      or (dir < 0 and drops[1] + lead * STRIKE_SPACING < width + PLANE_EDGE) do
      lead = lead + 1
    end
    local x0 = drops[1] - lead * STRIKE_SPACING * dir
    if drawn then
      planes[#planes + 1] = { worm = ev.worm, drops = drops, lead = lead, dir = dir, step = 0, x0 = x0,
        x = x0, px = x0, y = y0, width = width, voice = wa.sound.play({ x = x0, y = y0 }, PLANE_SOUND) }
      return
    end
    local step = 0
    local plane = wa.actors.spawn({
      sprite = PLANE, x = x0, y = y0, owner = ev.worm,
      on = function(a)
        local k = step - lead + 1
        if k >= 1 and k <= STRIKE_BALLS then
          spawn_ball(ev.worm, drops[k], y0, STRIKE_SPEED * dir, 0)
        end
        step = step + 1
        a.x, a.y, a.vx, a.vy = x0 + step * STRIKE_SPACING * dir, y0, 0, 0
        if (dir > 0 and a.x > width + PLANE_EDGE) or (dir < 0 and a.x < -PLANE_EDGE) then
          a:remove()
        end
      end,
    })
    plane.facing = -dir
    wa.sound.play(plane, PLANE_SOUND)
  end

  if not drawn then return end
  wa.assets.load{ wa_sprites = { PLANE } }

  -- A ball at each drop point the plane passes, then on to the next point;
  -- false once it has left the map.
  local function fly(p)
    local k = p.step - p.lead + 1
    if k >= 1 and k <= STRIKE_BALLS then
      spawn_ball(p.worm, p.drops[k], p.y, STRIKE_SPEED * p.dir, 0)
    end
    p.step = p.step + 1
    p.px, p.x = p.x, p.x0 + p.step * STRIKE_SPACING * p.dir
    return not ((p.dir > 0 and p.x > p.width + PLANE_EDGE) or (p.dir < 0 and p.x < -PLANE_EDGE))
  end

  wa.on.frame(function()
    local kept = 0
    for i = 1, #planes do
      local p = planes[i]
      planes[i] = nil
      if fly(p) then
        p.voice:move(p.x, p.y)
        kept = kept + 1
        planes[kept] = p
      end
    end
  end)

  local brush = wa.draw.brush{ sprite = PLANE, depth = wa.depth.BEHIND_TERRAIN }
  wa.on.draw(function()
    if #planes == 0 then return end
    local w, h, f = brush.width, brush.height, wa.draw.fraction()
    if not w then return end
    for i = 1, #planes do
      local p = planes[i]
      -- The stock sprite faces left: mirrored flying right.
      rider_art.draw(brush, nil, p.x + (p.x - p.px) * f, p.y, w, h, 0, 0, p.dir > 0)
    end
  end)
end

return weapon
