-- Magnetic Missile: a magnet fired like a bazooka; it sticks where it hits the land nose first.

local magnet = require("lib/magnet")
local weapon = {}

weapon.requires = { "lib/magnet" }

local ID = "px.magnetic_missile"
local ART = "sprites/magnetic_missile/"
local BEAM = "sprites/px_effects/beam.png"

weapon.definition = {
  wep = "weps/barrel_launcher.wep",
  name = "Magnetic Missile",
  panel_icon = ART .. "ico_magmissile.png",
  sprites = { ART .. "magmissile.png", ART .. "magmissile2.png", BEAM, table.unpack(magnet.sprites) },
  -- Its polarity is the Electromagnet's too, whose worm sprites follow this toggle.
  worm_sprites_toggle = { key = "plus_key", off_key = "minus_key", worm_sprites = {} },
  params = { gpu_prefix = "sprites/" },
  on_fire = function(fire) require("lib/shared").fires.magnetic_missile(fire) end,
}

function weapon.setup()
  local shared = require("lib/shared")
  local TURNS, HEALTH = 3, 20
  local BOOM = { id = 100, damage = 40, below = false }
  local FIELD = { range = 120, strength = 12000, max_force = 12, attract_softening = 20, repel_softening = 10 }
  local RING = { max = 60, speed = 0.8, gap = 23, cycle = 69 }
  local BEHIND = 14 -- the field sits this far behind the nose
  local AHEAD = 8 -- land this far ahead of its centre holds it
  local BOUNCE_SPEED, PUNCH_SPEED, PUNCH, PUNCH_DAMAGE = 5, 0.5, 0.3, 5
  local WORM_PUNCH = 0.5 -- a worm takes half the punch PX gave it
  local SENTRY_PUNCHES = 2 -- Project X punched a sentry for as long as it stayed in the way
  local WEDGED = 12 -- a sentry wedged in a corner, or a worm pinned under the missile, lets it go after this many bumps
  local STICK_SOUND, PUNCH_SOUND = 28, 101
  local SINK, SUNK = 1 / 2, 200
  -- Project X throws at the charge x 20 pixels/frame; WA's shot is the charge x 24.
  local SPEED = 20 / 24
  local FLYING, STUCK, LOOSE = 0, 1, 2
  local PUSHED_BY = { mines = 0, missiles = 0 }

  magnet.toggle_with(ID)

  local turrets = require("lib/turret")

  local function sq(v) return v * v end

  local function land_ahead(m)
    local dx, dy = wa.math.cos(m.angle), wa.math.sin(m.angle)
    local hit = wa.world.trace({ x0 = m.x, y0 = m.y, x1 = m.x + dx * AHEAD, y1 = m.y + dy * AHEAD,
      with = { "terrain" } })
    return hit ~= nil
  end

  local function stick(m, a)
    m.phase, m.ax, m.ay = STUCK, m.x, m.y
    m.ignore_damage = false
    a.gravity = 0
    a:warp({ x = m.x, y = m.y, vx = 0, vy = 0 })
    wa.sound.play(a, STICK_SOUND)
  end

  local function loosen(m, a)
    m.phase, m.ignore_damage = LOOSE, false
    a.gravity = 1
  end

  -- The punch lifts what it hits, more the faster it flies, and the missile flies on underneath.
  local function punch_of(vx, vy, speed)
    return vx * PUNCH, (vy - speed) * PUNCH
  end

  local function let_through(m, a, worm)
    if a:collision_ignore(worm, true) then m.passing[#m.passing + 1] = { worm = worm, id = worm.id } end
  end

  -- A worm's shots pass through what the worm passes through, so once the missile stops flying,
  -- each worm it let through meets it again as soon as it is clear of the missile's body.
  local function end_passage(m, a)
    if m.phase == FLYING or #m.passing == 0 then return end
    local near = {}
    for _, w in ipairs(wa.worms.all{ near = { m.x, m.y, 24 } }) do
      if math.abs(w.x - m.x) <= 9 and w.y - m.y >= -10 and w.y - m.y <= 13 then near[w.id] = true end
    end
    for i = #m.passing, 1, -1 do
      local p = m.passing[i]
      if not near[p.id] then
        a:collision_ignore(p.worm, false)
        table.remove(m.passing, i)
      end
    end
  end

  -- Once per worm, as WA's hit takes a worm out of the way of Project X's missile. The worm
  -- passes through the missile from then on, but WA still stops the missile on the worm.
  local function punch_worm(m, a, worm, vx, vy)
    worm:hit({ amount = PUNCH_DAMAGE, vx = vx * WORM_PUNCH, vy = vy * WORM_PUNCH })
    let_through(m, a, worm)
    m.lifted[worm.id] = 0
  end

  -- The missile's movement passes through a worm it starts inside, so a worm it's fired into
  -- point blank takes the punch as the missile leaves the launcher. The missile's body is WA's
  -- mine shape, 3 pixels either side of its centre and 2 above and below; a worm's reaches 4
  -- either side, 9 above and 6 below.
  local function point_blank(m, a, firer)
    local speed = math.sqrt(sq(m.vx) + sq(m.vy))
    if speed <= PUNCH_SPEED then return end
    local x, y = math.floor(m.x), math.floor(m.y)
    local vx, vy = punch_of(m.vx, m.vy, speed)
    local punched = false
    for _, w in ipairs(wa.worms.all{ near = { m.x, m.y, 18 } }) do
      local dx, dy = math.floor(w.x) - x, math.floor(w.y) - y
      if w.id ~= firer.id and math.abs(dx) <= 7 and dy >= -8 and dy <= 11 then
        punch_worm(m, a, w, vx, vy)
        punched = true
      end
    end
    if punched then wa.sound.play(a, PUNCH_SOUND) end
  end

  -- The field sits behind the nose, and the art points up: a quarter turn on from the way it flies.
  local function pose(m, a)
    m.field_x = m.x - wa.math.cos(m.angle) * BEHIND
    m.field_y = m.y - wa.math.sin(m.angle) * BEHIND
    m.field:move(m.field_x, m.field_y)
    a:gfx({ angle = (math.deg(m.angle) + 90) % 360, depth = wa.depth.OBJECTS })
  end

  local function contact(m, a, ev)
    if m.phase ~= FLYING then return end
    local speed = math.sqrt(sq(ev.vx) + sq(ev.vy))
    if ev.other == "land" then
      -- This frame already moved and turned the missile the way the land sent it off. Whether it
      -- sticks depends on where it met the land and the angle it flew in at, and it stays so.
      local x, y, angle = m.x, m.y, m.angle
      m.x, m.y = ev.x, ev.y
      if speed > 0 then m.angle = wa.math.atan(ev.vy, ev.vx) end
      if land_ahead(m) then
        stick(m, a)
        pose(m, a)
        return
      end
      m.x, m.y, m.angle = x, y, angle
      if speed <= BOUNCE_SPEED then loosen(m, a) end
      return
    end
    local kind = ev.other.kind
    local sentry = kind == "actor" and turrets.of(ev.other)
    if speed <= PUNCH_SPEED or not (kind == "worm" or sentry) then
      loosen(m, a)
      return
    end
    local vx, vy = punch_of(ev.vx, ev.vy, speed)
    local bumps = kind == "worm" and m.lifted[ev.other.id]
    if bumps then
      -- A worm it already lifted is still in its way, held on the ground under it: the missile
      -- tries to fly on and drops after a few bumps. It never settles on top otherwise, and
      -- WA waits for it at the turn's end for ever.
      if bumps >= WEDGED then loosen(m, a); return end
      m.lifted[ev.other.id] = bumps + 1
    elseif kind == "worm" then
      punch_worm(m, a, ev.other, vx, vy)
      wa.sound.play(a, PUNCH_SOUND)
    else
      -- A sentry stays in the way and is punched again as the missile catches up with it, so it
      -- flies off hard, as players know it.
      local n = (m.punched[ev.other.id] or 0) + 1
      m.punched[ev.other.id] = n
      if n > WEDGED then loosen(m, a); return end -- wedged
      if n <= SENTRY_PUNCHES then
        turrets.projectile_hit(sentry, PUNCH_DAMAGE, vx, vy, a.id)
        wa.sound.play(a, PUNCH_SOUND)
      end
    end
    a:warp({ x = ev.x, y = ev.y, vx = ev.vx, vy = ev.vy }) -- it flies on through
  end

  local function hit(m, a, event)
    if not m.alive then return end -- its own blast, as it explodes
    if m.phase == STUCK then
      local melee = event.kind ~= "blast" and event.kind ~= "bullet" and event.kind ~= "fire"
      if melee or not land_ahead(m) then loosen(m, a) end
    end
    magnet.hit(m, a, event)
  end

  local function frame(m, a)
    m.age = m.age + 1
    if m.phase == STUCK then a:warp({ x = m.ax, y = m.ay, vx = 0, vy = 0 }) end
    if not m.sinking then m.x, m.y, m.vx, m.vy = a.x, a.y, a.vx, a.vy end
    if m.y >= wa.world.water() then
      magnet.discharge(m)
      if not m.sinking then m.sinking = true; a.hits = {} end
      m.vx, m.vy, m.y = 0, 0, m.y + SINK
      a:warp({ x = m.x, y = m.y, vx = 0, vy = 0 })
      if m.y >= wa.world.water() + SUNK then
        magnet.remove(m)
        a:remove()
        return
      end
    end
    if m.health <= 0 then
      magnet.trigger_mines(m)
      magnet.remove(m)
      a:explode(BOOM)
      a:remove()
      return
    end
    if m.phase == FLYING then
      if m.vx ~= 0 or m.vy ~= 0 then m.angle = wa.math.atan(m.vy, m.vx) end
      if m.trail then m.trail:push(m.x, m.y) end
    else
      if m.trail then m.trail:finish(); m.trail = nil end
      if m.phase == LOOSE then
        local speed = math.sqrt(sq(m.vx) + sq(m.vy))
        m.angle = m.angle + (m.vx < 0 and -1 or 1) * math.min(0.5, 0.04 * speed)
      end
    end
    end_passage(m, a)
    pose(m, a)
    if m.turns > 0 then
      m.field.native = not (m.ended_at and m.age - m.ended_at >= 300)
      magnet.trigger_mines(m)
      m.spark = (m.spark + 0.02) % 1.4
    end
  end

  shared.fires.magnetic_missile = function(fire)
    local worm = fire.worm
    local pol = magnet.polarity(worm)
    local m = { pol = pol, turns = TURNS, health = HEALTH, phase = FLYING, ignore_damage = true, punched = {}, lifted = {}, passing = {},
      x = fire.x, y = fire.y, vx = worm.vx + fire.vx * SPEED, vy = worm.vy + fire.vy * SPEED }
    m.angle = wa.math.atan(m.vy, m.vx)
    local a = wa.actors.spawn({
      sprite = ART .. (pol < 0 and "magmissile.png" or "magmissile2.png"),
      x = m.x, y = m.y, vx = m.vx, vy = m.vy, owner = worm,
      body = { physics = "mine", pushed_by = PUSHED_BY },
      on = {
        frame = function(actor) frame(m, actor) end,
        hit = function(actor, event) hit(m, actor, event) end,
        contact = function(actor, ev) contact(m, actor, ev) end,
      },
    })
    let_through(m, a, worm)
    point_blank(m, a, worm)
    m.a, m.team = a, worm.team
    magnet.add(m, { range = FIELD.range, strength = FIELD.strength, max_force = FIELD.max_force,
      attract_softening = FIELD.attract_softening, repel_softening = FIELD.repel_softening,
      at = { m.x, m.y } }, RING)
    m.trail = wa.draw.trail and wa.draw.trail({ sprite = BEAM, width = 6, max = 15,
      color = pol < 0 and 0xFFC83C3C or 0xFF3C50BE, blend = "add" })
  end

  require("lib/weapon_hint").register(ID, function(worm)
    return magnet.polarity(worm) < 0 and "Magnetic Missile: ATTRACT\n- to repel"
      or "Magnetic Missile: REPEL\n+ to attract"
  end)
end

return weapon
