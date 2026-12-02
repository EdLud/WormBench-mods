-- Cursor: a land cursor with fourteen modes listed on the HUD; + and - switch the mode, the digit keys pick within it.

local cursor = require("lib/cursor")
local drag = require("lib/drag")

local LIGHT, ATTRACT, REPEL, REVIVE, FREEZE, FIRE, HURT = 1, 2, 3, 4, 5, 6, 7
local MINE, DRUM, SENTRY, ZAP, POISON, BALL, GRAB = 8, 9, 10, 11, 12, 13, 14

local COLOURS = { false, 0xFF4030, 0x40FF50, 0x4070FF, 0xFFB030 }
local STRENGTHS = { 0.25, 0.5, 1, 2, 4 } -- of the field's strength 14000 and max force 12
local DRUMS = { "stock", "cluster", "electric", "explosive", "icy", "mine", "napalm", "nuke", "teleport", "black_hole", "bee" }
local SENTRIES = { "px.sentry_gun", "px.sentry_laser", "px.auto_ballista", "px.flame_turret",
  "px.mine_turret", "px.petrol_turret" }
local RING = { max = 210, speed = 1.4, gap = 65, cycle = 195 } -- the electromagnet's rings, sized for a 300-pixel field
local RAINBOW = { 0xFF2A2A, 0xFF8C1A, 0xFFE81A, 0x3CFF4A, 0x2E8CFF, 0x8A3CFF, 0xFF3CD2 }
local MINE_EVERY = 25 -- frames: half a second
local BALL_SPARE = 50 -- frames the ball can't hurt its thrower
local BALL_DROP = 4 -- pixels from a ball's centre down to its actor
local NO_ROOM = 120 -- the stock sound for a refused placement
-- The HUD, in the standard font: a line is 13 pixels of ink, 15 with the gap
-- under it; a box adds its padding and border, 6 more.
local PICKER_LINE, PICKER_PAD = 15, 6
local PICKER_Y, PICKER_RIGHT = -57, 10 -- bottom right, 4 over the utility tray
local ABOUT_LINE, ABOUT_INK, ABOUT_GAP = 15, 13, 4
local BORDERS = { "red", "blue", "green", "yellow", "purple", "cyan" }

local MODES = {
  { name = "Light", hint = "terrain-blocked light",
    pick = { label = "Colour", first = 1, default = 1, names = { "White", "Red", "Green", "Blue", "Amber" } } },
  { name = "Magnet attract", hint = "hold to pull mines and missiles",
    pick = { label = "Strength", first = 1, last = 5, default = 3 } },
  { name = "Magnet repel", hint = "hold to push mines and missiles",
    pick = { label = "Strength", first = 1, last = 5, default = 3 } },
  { name = "Revive", hint = "click a gravestone" },
  { name = "Freeze", hint = "click a worm" },
  { name = "Fire", hint = "hold for rainbow fire" },
  { name = "Hurt", hint = "click a worm: 10 HP damage" },
  { name = "Mine", hint = "hold for a mine every half second",
    pick = { label = "Fuse", first = 0, last = 5, default = 3, unit = " s" } },
  { name = "Oil drum", hint = "click to drop a drum",
    pick = { label = "Drum", first = 1, default = 1, names = { "Oil Drum", "Cluster Barrel", "Electric Barrel",
      "Explosive Barrel", "Ice Barrel", "Mines Barrel", "Napalm Barrel", "Nuke Barrel", "Teleport Barrel",
      "Black Hole Barrel", "Bee Barrel" } } },
  { name = "Sentry", hint = "click to drop a neutral sentry",
    pick = { label = "Sentry", first = 1, default = 1, names = { "Sentry Gun", "Sentry Laser", "Auto Ballista",
      "Flame Turret", "Mine Turret", "Petrol Turret" } } },
  { name = "Zap", hint = "click for an electric arc" },
  { name = "Poison", hint = "click for a poison cloud" },
  { name = "Bowling ball", hints = { "click to drop a ball", "hold to carry a ball, let go to throw it" },
    pick = { label = "Ball", first = 1, default = 1, names = { "Drop", "Toss" } } },
  { name = "Grab", hint = "hold to drag a worm or an object, let go to throw it" },
}
for _, m in ipairs(MODES) do
  if m.pick and m.pick.names then m.pick.last = m.pick.first + #m.pick.names - 1 end
end

local function picked(memory, mode)
  local p = MODES[mode].pick
  return p and (memory.picks[mode] or p.default)
end

return {
  defaults = { ammo = { round_start = -1 }, delay = 0 },
  install = function(ctx)
    local loader = require("components/loader")
    local index = require("weapons/index")
    local kinds = require("lib/hazard_kinds")
    for _, path in ipairs({ "lib/electrical", "lib/poison_cloud", "lib/bowling_balls", "weapons/nuke_rocket" }) do
      loader.also(path)
    end
    for _, id in ipairs(SENTRIES) do loader.also(index[id]) end
    loader.load(loader.place(ctx))

    local shared = require("lib/shared")
    local magnet = require("lib/magnet")
    local drums = require("lib/oil_drums")
    drums.install({})
    drums.load_assets() -- the drums' art and the electric arc's
    local sprites = { "sprites/toxic_grenade/smoke.png",
      "sprites/bowling_ball/ball.png", "sprites/bowling_ball/glow.png",
      "sprites/bowling_ball/spark.png", "sprites/bowling_ball/sheen.png" }
    for _, path in ipairs(magnet.sprites) do sprites[#sprites + 1] = path end
    wa.assets.load({ sprites = sprites })
    local turrets = {}
    for i, id in ipairs(SENTRIES) do
      local kind = kinds.BY_ID[id]
      kinds.load_assets(kind, ctx.weapons[id])
      turrets[i] = kinds.build(kind, function(key) return key == "tracking_pct" and 100 or false end,
        "Cursor", (id:gsub("^px%.", "cursor_")))
    end

    local remembered = {} -- worm id -> { mode, picks = { mode -> digit } }, per worm
    local memory, mode -- the cursor's worm's
    local field, field_on, rings
    local plus_held, minus_held, last_digit = false, false, nil
    local next_fire, colour, next_mine = 0, 0, 0
    local toss, hold -- a ball carried, a worm or object dragged
    local colour_lights -- nil until a coloured light is tried: whether this WormBench draws them
    local ctl

    local function light_spec(tint)
      local spec = { mode = "light", circle = 300, cone = { length = 0 },
        shadow_cast = true, seen_by = "owner", discover = false }
      if tint then spec.color, spec.without_fog = tint, true end
      return spec
    end
    local function set_light(a)
      local tint = COLOURS[picked(memory, LIGHT)]
      if tint and colour_lights ~= false then
        if pcall(function() a.light = light_spec(tint) end) then
          colour_lights = true
          return
        end
        colour_lights = false
      end
      a.light = light_spec()
    end

    local function set_strength()
      local f = STRENGTHS[picked(memory, mode)]
      field.strength, field.max_force = 14000 * f, 12 * f
    end

    local function let_go()
      if toss then
        if toss.a.alive then toss.a.vx, toss.a.vy = drag.toss(toss.d) end
        toss = nil
      end
      if hold then
        local obj, vx, vy = hold.obj, drag.toss(hold.d)
        if hold.worm then
          if obj.taken then obj:release(vx, vy) end
        elseif obj.alive then
          obj.vx, obj.vy = vx, vy
        end
        hold = nil
      end
    end

    local function clear(a)
      let_go()
      if field then field:remove(); field = nil end
      rings = nil
      if a then a.light = false end
    end
    local function apply(a)
      clear(a)
      if mode == LIGHT then
        set_light(a)
      elseif mode == ATTRACT or mode == REPEL then
        field = wa.magnetism.field{
          source = a, range = 300, strength = 14000, max_force = 12, enabled = false,
          polarity = mode == ATTRACT and "attract" or "repel",
          softening = mode == ATTRACT and 10 or 5,
        }
        field_on = false
        set_strength()
        rings = { on = false, x = a.x, y = a.y, age = 0, spark = 0, pol = mode == ATTRACT and -1 or 1 }
      end
    end

    local function in_land(x, y, r)
      return wa.world.collides({ x = x, y = y, radius = r, with = { "terrain" } })
    end
    local function ball_fits(x, y) return not in_land(x, y, 16) end

    local function spawn_mine(a, worm)
      if in_land(a.x, a.y, 5) then return end
      wa.mines.spawn({ owner = worm, x = a.x, y = a.y, fuse = picked(memory, MINE) * 1000,
        arm = 1000, damage = 50, radius = 48 })
    end

    -- The nearest worm under the pointer, else the nearest object.
    local function grab(a)
      local x, y = a.x, a.y
      local w = cursor.nearest(wa.worms.all(), x, y, function(o) return o.hp > 0 and not o.taken end)
      if w then
        if not w:take({ turn = "run" }) then return end
        hold = { obj = w, worm = true, ox = w.x - x, oy = w.y - y,
          d = drag.new(w.x, w.y, function(px, py) return w:fits(px, py, "terrain") end) }
        return
      end
      local near = { near = { x, y, 32 } }
      local objects = {}
      for _, list in ipairs({ wa.mines.all(near), wa.oil.all(near), wa.crates.all(near), wa.actors.all(near) }) do
        for _, o in ipairs(list) do objects[#objects + 1] = o end
      end
      local o = cursor.nearest(objects, x, y, function(o)
        if o.kind ~= "actor" then return o.alive end
        return o.id ~= a.id and (o.grab == true or o.grab == "projectile")
      end)
      if not o then return end
      local fits = function(px, py) return o:fits(px, py) end
      if o.kind == "actor" and shared.bowling_balls and shared.bowling_balls[o.id] then
        fits = function(px, py) return ball_fits(px, py - BALL_DROP) end
      end
      hold = { obj = o, ox = o.x - x, oy = o.y - y, d = drag.new(o.x, o.y, fits) }
    end

    local function carry(a)
      local obj = hold.obj
      if hold.worm then
        if obj.hp <= 0 or not obj.taken then hold = nil; return end
      elseif not obj.alive then
        hold = nil
        return
      end
      local x, y = drag.follow(hold.d, a.x + hold.ox, a.y + hold.oy)
      if hold.worm then obj:carry(x, y) else obj.x, obj.y, obj.vx, obj.vy = x, y, 0, 0 end
    end

    local function switch(a, step)
      mode = (mode - 1 + step) % #MODES + 1
      memory.mode = mode
      apply(a)
      ctl.rearm()
    end

    local function choose(a, digit)
      local p = MODES[mode].pick
      if not (p and digit >= p.first and digit <= p.last) then return end
      memory.picks[mode] = digit
      if mode == LIGHT then set_light(a)
      elseif field then set_strength() end
    end

    ctl = cursor.install(ctx, {
      name = "Cursor",
      icon = "sprites/cursor/cursor.png",
      start = function(a, worm)
        memory = remembered[worm.id]
        if not memory then memory = { mode = LIGHT, picks = {} }; remembered[worm.id] = memory end
        mode = memory.mode
        local keys = wa.world.keys()
        plus_held, minus_held, last_digit = keys.plus_key or false, keys.minus_key or false, keys.digit
        next_fire, next_mine = 0, 0
        apply(a)
      end,
      stop = function(a)
        clear(a)
      end,
      press = function(a, worm)
        if mode == MINE then
          spawn_mine(a, worm)
          next_mine = wa.world.frame() + MINE_EVERY
        elseif mode == BALL and picked(memory, BALL) == 2 then
          if not ball_fits(a.x, a.y) then wa.sound.play(worm, NO_ROOM); return end
          local ball = shared.spawn_bowling_ball(worm, a.x, a.y, 0, 0, BALL_SPARE)
          toss = { a = ball, d = drag.new(a.x, a.y, ball_fits) }
        elseif mode == GRAB then
          grab(a)
        end
      end,
      release = function()
        let_go()
      end,
      frame = function(a, worm, held)
        local keys = wa.world.keys()
        local plus, minus = keys.plus_key or false, keys.minus_key or false
        local step = (plus and not plus_held) and 1 or (minus and not minus_held) and -1 or nil
        plus_held, minus_held = plus, minus
        if step then switch(a, step); return end
        local digit = keys.digit
        if digit ~= last_digit then
          last_digit = digit
          if digit then choose(a, digit) end
        end

        local now = wa.world.frame()
        if field then
          if field_on ~= held then field.enabled, field_on = held, held end
          if held then
            rings.on, rings.x, rings.y = true, a.x, a.y
            rings.age, rings.spark = rings.age + 1, (rings.spark + 0.02) % 1.4
          else
            rings.on, rings.age, rings.spark = false, 0, 0
          end
        elseif mode == FIRE then
          if not held then
            next_fire = 0
          elseif now >= next_fire then
            next_fire = now + 2 -- 25 flames a second, whatever the frame rate
            colour = colour % #RAINBOW + 1
            wa.fire.spawn{
              owner = worm, x = a.x, y = a.y - 6,
              vx = (colour - 4) * 0.25, vy = -1.5,
              count = 0, duration = 4000, up_power = 100,
              damage = 0, tint = RAINBOW[colour],
            }
          end
        elseif mode == MINE then
          if held and now >= next_mine then
            spawn_mine(a, worm)
            next_mine = now + MINE_EVERY
          end
        elseif toss then
          if not toss.a.alive then
            toss = nil
          else
            local x, y = drag.follow(toss.d, a.x, a.y)
            toss.a.x, toss.a.y, toss.a.vx, toss.a.vy = x, y + BALL_DROP, 0, 0
          end
        elseif hold then
          carry(a)
        end
      end,
      click = function(ev)
        local x, y, worm = ev.x, ev.y, ev.worm
        if mode == REVIVE then
          local grave = cursor.nearest(wa.graves.all(), x, y, function(g) return g.worm_id ~= 0 end)
          if grave then grave:revive(grave.worm_id, 100) end
        elseif mode == FREEZE or mode == HURT then
          local w = cursor.nearest(wa.worms.all(), x, y, function(o) return o.hp > 0 end)
          if w and mode == FREEZE then w:freeze() elseif w then w:hit(10) end
        elseif mode == DRUM then
          if in_land(x, y, 9) then wa.sound.play(worm, NO_ROOM); return end
          drums.spawn(DRUMS[picked(memory, DRUM)], x, y)
        elseif mode == SENTRY then
          if in_land(x, y - 10, 9) then wa.sound.play(worm, NO_ROOM); return end
          turrets[picked(memory, SENTRY)].spawn_neutral(x, y, x < wa.world.size().w / 2 and 1 or -1)
        elseif mode == ZAP then
          require("lib/electrical").context().grenade_arc({ x = x, y = y, worm = worm })
        elseif mode == POISON then
          require("lib/poison_cloud").release({ x = x, y = y, worm = worm, turns = 4, poison = 2 })
        elseif mode == BALL and picked(memory, BALL) == 1 then
          shared.spawn_bowling_ball(worm, x, shared.bowling_ball_clear_y(x, y), 0, 0, BALL_SPARE)
        end
      end,
    })

    if wa.on.draw and wa.draw.quad then
      wa.on.draw(function()
        if rings and rings.on then magnet.draw_rings(rings.x, rings.y, rings.pol, rings.age, RING, rings.spark, 0) end
      end)
    end

    -- The HUD: the mode picker, a box at the bottom right with every mode a line
    -- and > on the one in use, and over it, without a box, what the mode does,
    -- its pick and the keys.
    local pickers = {}
    local function picker(m, n)
      local key = m * 16 + (n or 15)
      if pickers[key] then return pickers[key] end
      local lines = {}
      for i, mode_i in ipairs(MODES) do
        lines[#lines + 1] = (i == m and "> " or "   ") .. mode_i.name
      end
      local p, pick = MODES[m].pick, nil
      if p then
        local value = p.names and (n .. " " .. p.names[n - p.first + 1]) or (n .. (p.unit or ""))
        pick = ("%s: %s (%d-%d)"):format(p.label, value, p.first, p.last)
      end
      pickers[key] = { text = table.concat(lines, "\n"), height = #lines * PICKER_LINE + PICKER_PAD, pick = pick }
      return pickers[key]
    end
    local function hint(m, n)
      if m == LIGHT and n > 1 and colour_lights == false then return "colours need a newer WormBench" end
      return MODES[m].hints and MODES[m].hints[n] or MODES[m].hint
    end

    local FRESH = { mode = LIGHT, picks = {} }
    local window, shown, about -- about: the text over the picker, while it shows
    local function close_hud()
      if window then window:close() end
      window, shown, about = nil, nil, nil
    end
    if wa.hud.window then
      wa.on.worm_message(function(worm)
        if not worm.turn then return end
        if worm.hp <= 0 or worm.weapon ~= ctx.id then return close_hud() end
        local m = remembered[worm.id] or FRESH
        local n = picked(m, m.mode)
        local p = picker(m.mode, n)
        local text = hint(m.mode, n)
        if shown == p and about and about[1] == text then return end
        local spec = { text = p.text, to = "coalition", alliance = worm.alliance,
          border = BORDERS[worm.alliance + 1] or "grey" }
        if window then
          window:set(spec)
        else
          spec.x, spec.y, spec.align, spec.font = -PICKER_RIGHT, PICKER_Y, "bottom_right", "standard"
          window = wa.hud.window(spec)
        end
        about = { text, height = p.height }
        if p.pick then about[#about + 1] = p.pick end
        about[#about + 1] = "+/- switch mode"
        shown = p
      end, { msgs = { wa.msg.FRAME_FINISH } })
      wa.on.turn_start(close_hud)
      wa.on.turn_end(close_hud)
    end
    if wa.on.hud and wa.hud.text then
      wa.on.hud(function()
        if not about then return end
        local w, h = wa.hud.size()
        local y = h + PICKER_Y - about.height - ABOUT_GAP - ABOUT_LINE * #about + ABOUT_LINE - ABOUT_INK
        for i, line in ipairs(about) do
          wa.hud.text({ text = line, x = w - PICKER_RIGHT - 1, y = y + (i - 1) * ABOUT_LINE,
            align = "right", font = "standard" })
        end
      end)
    end
  end,
}
