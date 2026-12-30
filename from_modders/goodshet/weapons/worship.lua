-- Worship: drops a statue tinted in the thrower's colour (donkey or buffalo by alliance parity). At every turn end each statue heals
-- its owner's side +2 and hurts every other side -2, once per worm, never the killing blow.

local ART = "sprites/worship/"
local STATUE_UP = 24 -- the statue starts this far above the worm's feet
local DRAW_W, DRAW_H = 48, 48 -- every statue sheet
local STACK_GAP = 20 -- a new statue this close to the same owner's older one replaces it (no stacking)
local STATUE_HP = 1 -- the slightest damage brings it down (Worms Wiki, Worship)
local PULSE_SOUND = 87 -- WA's ready sound, where Reloaded's statue bows
local ALLY_HP = 2
local ENEMY_HP = 2
local FADE_TICKS = 25 -- the vanish effect: 500 ms at 50 Hz
local ECHOES = 4 -- small copies that drift up out of a vanishing statue
local ECHO_RISE = 9 -- px per echo of upward spacing, widening as the effect plays
local DEBUG_WORSHIP = true -- wa.log a line per statue drop and per turn-end payout; wkluaerror.txt

-- One grey statue per beast, tinted in code by worm.alliance (as px.sentry_gun tints its grey head):
-- even alliances raise a donkey, odd ones a buffalo. Both share one collision mask.
local DONKEY = ART .. "worship_donkey.png"
local BUFFALO = ART .. "worship_buffalo.png"
local MASK = ART .. "worship_mask.png" -- the pedestal block, not the beast's outline
local SHEETS = { DONKEY, BUFFALO, MASK }

-- Team tint per worm.alliance, 0xRRGGBB: red, blue, green, yellow, purple, cyan (sentry_gun's palette).
local TINT = { 0xFF6447, 0x4764FF, 0x47FF64, 0xE6E647, 0xE647E6, 0x47E6E6 }

local function sheet_path(alliance)
  return (alliance % 2 == 0) and DONKEY or BUFFALO
end

-- The grey sheets are dark (mean ~35-40% grey), and a tint can only multiply them darker, so a statue
-- draws twice: an alpha pass in the tint washed toward white (LIGHTEN), then an additive pass of the
-- same sheet in the tint times GLOW. The add follows the sheet's own shading, so the stone stays
-- shaded while the whole statue lifts. Raise either number for paler, brighter statues.
local LIGHTEN = 0.5 -- 0 = pure tint, 1 = white
local GLOW = 0.8 -- additive pass strength, 0 = off

local function scale_rgb(rgb, f, toward)
  local out = 0
  for shift = 16, 0, -8 do
    local c = (rgb >> shift) & 0xFF
    c = math.floor(c + (toward - c) * f + 0.5)
    if c > 255 then c = 255 elseif c < 0 then c = 0 end
    out = out | (c << shift)
  end
  return out
end

-- Precomputed per alliance: pure arithmetic, no wa.* at module level.
local BASE_COLOR, GLOW_COLOR = {}, {}
for i, rgb in ipairs(TINT) do
  BASE_COLOR[i] = 0xFF000000 | scale_rgb(rgb, LIGHTEN, 255)
  GLOW_COLOR[i] = 0xFF000000 | scale_rgb(rgb, 1 - GLOW, 0)
end

local M = {}

function M.install(ctx)
  if not ctx then return end -- a component the profile leaves out registers nothing

  local statues = {} -- the statues still paying out, in the order they were dropped
  local ghosts = {} -- vanish effects: { x, y, alliance, start }, presentation only

  -- Remember where a live statue stands, and when it stops being alive (hit, water, replaced, or removed
  -- by the engine) start its vanish effect once, from that last position and the sim frame it was seen.
  local function track(s)
    if s.actor.alive then
      s.lx, s.ly = s.actor.x, s.actor.y
    elseif not s.ghosted and s.lx then
      s.ghosted = true
      ghosts[#ghosts + 1] = { x = s.lx, y = s.ly, alliance = s.alliance, start = wa.world.frame() }
    end
  end

  wa.on.frame(function()
    local live = {}
    for _, s in ipairs(statues) do
      track(s)
      if s.actor.alive then live[#live + 1] = s end
    end
    statues = live
    local keep = {}
    for _, g in ipairs(ghosts) do
      if wa.world.frame() - g.start < FADE_TICKS then keep[#keep + 1] = g end
    end
    ghosts = keep
  end)

  -- The pulse is an ordinary Prod hit, so it flinches and does hurt damage like any other. It just
  -- may not land the killing blow: a worm on 2 HP or less takes 1 instead, and a worm on 1 takes
  -- nothing. Sides are read from worm.alliance: nothing here heals as a side effect of a test.
  local function pay(s)
    wa.sound.play(s.actor, PULSE_SOUND) -- packaged without a sample in the digital releases
    for _, worm in ipairs(wa.worms.all()) do
      if worm.hp > 0 then
        if worm.alliance == s.alliance then
          worm:heal(ALLY_HP)
        else
          local hp = worm.hp
          if hp > ENEMY_HP then
            worm:hit{ amount = ENEMY_HP, vx = 0, vy = 0 }
          elseif hp > 1 then
            worm:hit{ amount = 1, vx = 0, vy = 0 } -- a full 2 would kill it
          end
        end
      end
    end
  end

  wa.on.turn_end(function()
    local live = {}
    for _, s in ipairs(statues) do
      track(s)
      if s.actor.alive then live[#live + 1] = s end
    end
    statues = live
    local paid = 0
    for _, s in ipairs(statues) do
      if s.actor.alive then
        pay(s)
        paid = paid + 1
      end
    end
    if DEBUG_WORSHIP then wa.log("worship: paid " .. paid .. " statue(s)") end
  end)

  wa.weapons.replace{
    name = "Worship",
    copy_from = "stock.prod",
    panel_icon = "sprites/worship/icon.png",
    sprites = SHEETS,
    sounds = { "sounds/worship/launch.wav" },
    handling = {
      remember_selection = false,
      available_in_caves = true,
      ends_turn = true,
      retreat = 3000,
    },
    --utility = { effect = "scripted" },
    params = { gpu_prefix = "sprites/" }, -- the statue sheets go into the GPU atlas for the brush
    on_fire = function(ev)
      local worm = ev.worm
      if not worm or (worm.id or 0) == 0 then return end
      wa.sound.play(worm, "sounds/worship/launch.wav")

      local alliance = worm.alliance or 0
      if alliance < 0 or alliance > 5 then alliance = 0 end
      local facing = worm.facing or 1
      -- The statue takes the slightest damage (Worms Wiki, Worship: "destroyed with the slightest amount
      -- of damage"), so one HP: on.hit runs on the very first hit and the statue falls.
      local s -- the statue this spawn becomes, so its brain can find itself
      local actor = wa.actors.spawn{
        sprite = false, -- drawn by the brush below
        owner = worm,
        x = worm.x + 16 * facing,
        y = worm.y - STATUE_UP,
        vx = 1.5 * facing,
        vy = -1.5,
        gravity = 1,
        persist = true, -- WA's landing does not take it: it stands where it lands
        drown = true,
        body = { shape = MASK, hits = { land = true, objects = true } },
        on = {
          frame = function(a)
            if a.alive and a:in_water() then a:remove() end
          end,
          hit = function(a, hit)
            if hit.damage <= 0 then return end
            s.hp = s.hp - hit.damage
            if s.hp <= 0 then a:remove() end
          end,
        },
      }
      if actor then
        s = { actor = actor, owner = worm, alliance = alliance, hp = STATUE_HP }
        -- Anti-stack: a drop beside the same owner's older statue replaces it. (The old rule trampled any
        -- statue within 20 px of its owner at turn end, which is where every fresh drop lands.)
        for _, old in ipairs(statues) do
          if old.owner.id == worm.id and old.actor.alive and math.abs(old.actor.x - actor.x) < STACK_GAP then
            old.actor:remove()
          end
        end
        statues[#statues + 1] = s
        if DEBUG_WORSHIP then wa.log("worship: statue #" .. #statues .. " dropped for worm " .. worm.id) end
      end
    end,
  }

  local brushes, glows = {}, {} -- made on first draw: a pack resource read can't happen while this installs
  wa.on.draw(function()
    for _, s in ipairs(statues) do
      if s.actor.alive then
        local path = sheet_path(s.alliance)
        local brush = brushes[path]
        if not brush then
          brush = wa.draw.brush{ sprite = path, depth = wa.depth.OBJECTS }
          brushes[path] = brush
          glows[path] = wa.draw.brush{ sprite = path, depth = wa.depth.OBJECTS, blend = "add" }
        end
        local i = s.alliance + 1
        brush:box(s.actor.x, s.actor.y, DRAW_W, DRAW_H, 0, 0, BASE_COLOR[i] or BASE_COLOR[1])
        if GLOW > 0 then
          glows[path]:box(s.actor.x, s.actor.y, DRAW_W, DRAW_H, 0, 0, GLOW_COLOR[i] or GLOW_COLOR[1])
        end
      end
    end

    -- Vanish: the statue fades out in place while ECHOES smaller, fainter copies rise from it, shrinking
    -- as the 500 ms runs out. Everything is drawn from the sim frame count, nothing is simulated here.
    local now = wa.world.frame() + (wa.draw.fraction and wa.draw.fraction() or 0)
    for _, g in ipairs(ghosts) do
      local t = (now - g.start) / FADE_TICKS
      if t >= 0 and t < 1 then
        local path = sheet_path(g.alliance)
        local brush = brushes[path]
        if not brush then
          brush = wa.draw.brush{ sprite = path, depth = wa.depth.OBJECTS }
          brushes[path] = brush
          glows[path] = wa.draw.brush{ sprite = path, depth = wa.depth.OBJECTS, blend = "add" }
        end
        local i = (g.alliance + 1 <= #TINT) and (g.alliance + 1) or 1
        local fade = 1 - t
        for k = 0, ECHOES do
          local size = (1 - k * 0.17) * (0.55 + 0.45 * fade) -- echoes are smaller, and everything shrinks
          local a = fade * (k == 0 and 1 or (0.55 - k * 0.1))
          if size > 0 and a > 0 then
            local y = g.y - k * ECHO_RISE * (0.4 + 1.6 * t) - 10 * t * t
            local w, h = DRAW_W * size, DRAW_H * size
            local alpha = math.floor(255 * a + 0.5)
            brush:box(g.x, y, w, h, 0, 0, (alpha << 24) | (BASE_COLOR[i] & 0xFFFFFF))
            if GLOW > 0 then
              glows[path]:box(g.x, y, w, h, 0, 0, (alpha << 24) | scale_rgb(GLOW_COLOR[i] & 0xFFFFFF, 1 - a, 0))
            end
          end
        end
      end
    end
  end)
end

return M
