-- Respawn points: standalone areas (core.respawn_point, wa.map) where dead worms come back, per team colour
-- or match-wide ("All") for any colour without a point of its own. Teams with no matching respawn point die
-- normally.
--
-- Avoids CWorm::Free() completely: when a managed worm would die from a hit, blast, poison, fall/rope damage,
-- or water, it is kept at 1 HP, parked off-map (-1000, -1000), made invisible, untargetable (collision_mask 0,
-- zero gravity/wind), invulnerable (wa.on.hurt eats hits), camera-ignored, and ineligible for turns/Tab
-- (worm.selectable = false). If a team has 0 living worms when its turn starts, or the active worm dies
-- mid-turn, the turn ends cleanly via wa.world.set_turn_clock(0) (once any active wdie animation finishes).

local floor = require("features/map_floor")

local COLOUR = { Red = 0, Blue = 1, Green = 2, Yellow = 3, Purple = 4, Cyan = 5 }
local TEAM_RGB = { [0] = 0xFF5555, [1] = 0x5588FF, [2] = 0x55EE55, [3] = 0xFFEE55, [4] = 0xCC66FF, [5] = 0x55EEEE }
local FACING = { left = -1, right = 1 }
local GONE = { dying = true, drowning = true, dead = true }
local GHOST_X, GHOST_Y = -1000, -1000
local SOUND_SPLASH = 57   -- WA's stock Splash
local SOUND_TELEPORT = 67 -- WA's stock Teleport
local GLOW_PATH = "sprites/kill_counter/kill_glow.png"

-- OpenWorms / wormhead wdie (sprite 506): group(half_fps=70 -> 35 fps, 60 frames) = 86 sim frames (50 Hz);
-- death voice at progress 17246/65536 (~sim frame 23); explosion at y + 10, power 100, damage 30.
local WDIE_FRAMES = 60
local WDIE_FPS = 35
local WDIE_VOICE_FRAME = 23
local WDIE_TOTAL_FRAMES = 86

-- OpenWorms / wormhead wdrown (sprite 640): 10 frames (0..9), ping-pong (playback=3, period 18) at 25 fps;
-- underwater physics: vx = vx * 0.8, vy = vy * 0.8 + 19660/65536 (terminal 1.5 px/frame),
-- despawns at water + 200 px (bottom_despawn_y), bubble every 4th frame at (x + 3*facing, y - 5).
local WDROWN_FRAMES = 10
local WDROWN_PERIOD = 2 * (WDROWN_FRAMES - 1)
local WDROWN_FPS = 25
local WDROWN_RETENTION = 0xCCCC / 65536
local WDROWN_GRAV = 19660 / 65536
local WDROWN_DEPTH_PX = 200
local BUBBLE_SPRITES = { "bubble1", "bubble2", "bubble3", "bubble4" }

local M = {}
local active_state = nil

function M.is_ghost(w)
  return active_state ~= nil and w ~= nil and active_state.ghosts[w.id] ~= nil
end

function M.manages(w)
  if not active_state or not w then return false end
  if active_state.ghosts[w.id] then return true end
  local s = active_state.sets
  if not (s[w.alliance] or s.all) then return false end
  if wa.teams and wa.teams.surrendered and wa.teams.surrendered(w.team) then return false end
  return true
end

function M.install(ctx)
  local objects = wa.map.objects("core.respawn_point")
  if #objects == 0 then return nil end

  -- Group respawn points by coalition colour (worm.alliance 0..5), plus "all" fallback.
  local sets = {}
  for _, o in ipairs(objects) do
    local p = o.params or {}
    local a = p.size
    if a then
      local key = COLOUR[p.team] or "all"
      sets[key] = sets[key] or {}
      sets[key][#sets[key] + 1] = {
        name = (o.name and o.name ~= "") and o.name or o.type,
        x1 = a.x1, y1 = a.y1, x2 = a.x2, y2 = a.y2,
        facing = FACING[p.facing] or 1,
        delay = math.max(0, math.floor(p.delay or 1)),
        health = math.max(0, math.floor(p.health or 0)),
      }
    end
  end
  if not next(sets) then return nil end

  local origin = {}          -- worm id -> { hp, collision_mask, gravity, wind }
  local ghosts = {}          -- worm id -> { team, alliance, turns, point }
  local calm = {}            -- worm id -> frame entered ghost (set standing next frame)
  local pending_fields = {}  -- worm id -> true when field setters were deferred past a borrowed worm:hit()
  local rr = {}              -- team -> round-robin index for picking among multiple points
  local dying = {}           -- active wdie animations driven by invisible gravity actors
  local drowning = {}        -- active wdrown animations driven by exact WA underwater physics
  local bursts = {}          -- client-side particle bursts: { x, y, born, kind, rgb, sparks, age }
  local bubbles = {}         -- client-side rising water bubbles: { x, y, vx, wy, born, phase, size, sprite }
  local started = false
  local in_turn = false
  local skip_worm_id = nil      -- active worm id whose turn should be ended
  local wait_wdie_worm_id = nil -- active worm id waiting for its wdie animation before ending the turn

  local glow_key = nil
  local has_wa_sprites = false
  if wa.assets and wa.assets.load and wa.sprites and wa.sprites.key then
    wa.assets.load({
      sprites = { GLOW_PATH },
      wa_sprites = { "wdie", "wdrown", "bubble1", "bubble2", "bubble3", "bubble4" },
    })
    glow_key = wa.sprites.key(GLOW_PATH)
    has_wa_sprites = true
  end

  local function play_sound(x, y, id)
    if wa.sound and wa.sound.play then
      wa.sound.play({ x = x, y = y }, id)
    end
  end

  local function spawn_burst(x, y, kind, alliance)
    if not glow_key then return end
    bursts[#bursts + 1] = {
      x = x, y = y,
      born = wa.world.frame and wa.world.frame() or 0,
      kind = kind,
      rgb = TEAM_RGB[alliance] or 0x66FFEE,
    }
  end

  local function spawn_bubble(x, y, vx, wy)
    if not glow_key and not has_wa_sprites then return end
    bubbles[#bubbles + 1] = {
      x = x, y = y, vx = vx or 0, wy = wy,
      born = wa.world.frame and wa.world.frame() or 0,
    }
  end

  local function spawn_wdrown(x, y, vx, vy, wy, facing)
    drowning[#drowning + 1] = {
      x = x, y = math.max(y, wy),
      prev_x = x, prev_y = math.max(y, wy),
      vx = vx or 0,
      vy = math.max(0, vy or 0),
      wy = wy,
      bottom = wy + WDROWN_DEPTH_PX,
      facing = (facing and facing < 0) and -1 or 1,
      age = 0,
    }
  end

  local function spawn_wdie(w, x, y, vx, vy, facing, on_done)
    if not (wa.actors and wa.actors.spawn) then
      spawn_burst(x, y, "vanish", w.alliance)
      return false
    end
    local alliance = w.alliance
    local face = (facing and facing < 0) and -1 or 1
    local rec = {
      x = x, y = y,
      prev_x = x, prev_y = y,
      facing = face,
      age = 0,
      landed = false,
      done = false,
    }
    local fall_ticks, voiced, notified = 0, false, false
    local function finish()
      rec.done = true
      if not notified then
        notified = true
        if on_done then on_done() end
      end
    end
    local function mark_landed(self)
      rec.landed = true
      if self.warp then self:warp({ x = self.x, y = self.y, vx = 0, vy = 0 }) end
    end
    local a = wa.actors.spawn({
      owner = w,
      sprite = false,
      x = x, y = y, vx = vx or 0, vy = vy or 0,
      gravity = 1,
      drown = true,
      persist = true,
      grab = false,
      body = { shape = "worm", hits = { land = true }, hit_by = {} },
      on = {
        land = function(self)
          if not rec.landed and not rec.done then mark_landed(self) end
        end,
        frame = function(self, ev)
          if rec.done then
            self:remove()
            return
          end
          rec.prev_x, rec.prev_y = rec.x, rec.y
          rec.x, rec.y = self.x, self.y
          if (ev and ev.in_water) or (self.in_water and self:in_water()) then
            local wy = wa.world.water and wa.world.water() or self.y
            play_sound(self.x, wy, SOUND_SPLASH)
            spawn_burst(self.x, wy, "splash", alliance)
            spawn_wdrown(self.x, self.y, self.vx, self.vy, wy, face)
            finish()
            self:remove()
            return
          end
          if not rec.landed then
            fall_ticks = fall_ticks + 1
            local resting = fall_ticks >= 2
              and math.abs(self.vy or 0) < 0.05
              and math.abs(self.y - rec.prev_y) < 0.05
            if (ev and ev.land) or (self.on_feet and self:on_feet()) or resting or fall_ticks >= 150 then
              mark_landed(self)
            else
              return
            end
          end
          rec.age = rec.age + 1
          if not voiced and rec.age >= WDIE_VOICE_FRAME then
            voiced = true
            if wa.sound and wa.sound.play then
              local pick = (wa.random and wa.random(0, 1) == 1) and "speech/ByeBye" or "speech/OhDear"
              wa.sound.play(w, pick)
            end
          end
          if rec.age >= WDIE_TOTAL_FRAMES then
            if wa.world.explode then
              wa.world.explode({ x = self.x, y = self.y + 10, owner = w, damage = 30, id = 100, below = false })
            end
            finish()
            self:remove()
          end
        end,
      },
    })
    if a then
      dying[#dying + 1] = rec
      return true
    end
    spawn_burst(x, y, "vanish", alliance)
    return false
  end

  local function points_for(alliance)
    return sets[alliance] or sets.all
  end

  local function next_point(team, alliance)
    local list = points_for(alliance)
    if not list or #list == 0 then return nil end
    local idx = (rr[team] or 0) % #list + 1
    rr[team] = idx
    return list[idx]
  end

  local function record_origin(w)
    if not origin[w.id] and w.hp > 0 and points_for(w.alliance) then
      origin[w.id] = {
        hp = w.hp,
        collision_mask = w.collision_mask,
        gravity = w.gravity ~= nil and w.gravity or 1,
        wind = w.wind ~= nil and w.wind or 1,
      }
    end
  end

  local function note_start()
    for _, w in ipairs(wa.worms.all()) do
      record_origin(w)
    end
  end

  local function surrendered(team)
    return wa.teams and wa.teams.surrendered and wa.teams.surrendered(team) or false
  end

  local function release_surrendered(team)
    local by_id = {}
    for _, w in ipairs(wa.worms.all()) do by_id[w.id] = w end
    local ids = {}
    for id, g in pairs(ghosts) do
      if g.team == team then ids[#ids + 1] = id end
    end
    table.sort(ids)
    for _, id in ipairs(ids) do
      local w = by_id[id]
      local orig = origin[id]
      ghosts[id] = nil
      calm[id] = nil
      pending_fields[id] = nil
      if w and not GONE[w.state] then
        if orig then
          w.collision_mask = orig.collision_mask
          w.gravity = orig.gravity
          w.wind = orig.wind
        end
        w.visible = true
        w.camera = nil
        w.selectable = true
      end
    end
  end

  local try_skip

  local function apply_ghost_fields(w)
    w.visible = false
    w.camera = false
    w.selectable = false
    w.collision_mask = 0
    w.gravity = 0
    w.wind = 0
  end

  local function enter_ghost(w, why, extra_vx, extra_vy)
    if not w or ghosts[w.id] or GONE[w.state] then return false end
    if surrendered(w.team) then return false end
    local point = next_point(w.team, w.alliance)
    if not point then return false end

    record_origin(w)
    if not origin[w.id] then
      origin[w.id] = {
        hp = math.max(1, w.hp),
        collision_mask = w.collision_mask,
        gravity = w.gravity ~= nil and w.gravity or 1,
        wind = w.wind ~= nil and w.wind or 1,
      }
    end

    local old_x, old_y = w.x, w.y
    local old_vx = (w.vx or 0) + (extra_vx or 0)
    local old_vy = (w.vy or 0) + (extra_vy or 0)
    local old_facing = w.facing or 1
    local alliance = w.alliance

    -- Mark ghosted first so re-entrant hits or multi-hit frames can never spawn duplicate death actors.
    ghosts[w.id] = {
      team = w.team,
      alliance = alliance,
      turns = point.delay,
      point = point,
    }
    calm[w.id] = wa.world.frame and wa.world.frame() or 0

    if w.taken then w:release(0, 0) end

    if w.hp <= 0 then
      w:heal(1, { from_zero = true })
    elseif w.hp > 1 then
      w:reduce_health(w.hp - 1)
    end
    if w.cure then w:cure() end

    -- Park off-map via immutable-borrow method first (works even inside synchronous worm:hit() callbacks).
    w:warp({ x = GHOST_X, y = GHOST_Y, vx = 0, vy = 0 })
    -- Field setters take &mut self in mlua; if a weapon's worm:hit() currently borrows `w`, defer to end of frame.
    if not pcall(apply_ghost_fields, w) then
      pending_fields[w.id] = true
    end

    local wdie_active, wdie_finished = false, false
    local ok, err = pcall(function()
      if why == "water" then
        local wy = wa.world.water and wa.world.water() or old_y
        play_sound(old_x, wy, SOUND_SPLASH)
        spawn_burst(old_x, wy, "splash", alliance)
        spawn_wdrown(old_x, old_y, old_vx, old_vy, wy, old_facing)
      else
        local wid = w.id
        wdie_active = spawn_wdie(w, old_x, old_y, old_vx, old_vy, old_facing, function()
          wdie_finished = true
          if wait_wdie_worm_id == wid then
            wait_wdie_worm_id = nil
            try_skip(w)
          end
        end)
      end
    end)
    if not ok then
      wa.log("Respawn points: death visual error: " .. tostring(err))
    end

    if w.turn and in_turn then
      skip_worm_id = w.id
      if wdie_active and not wdie_finished then
        wait_wdie_worm_id = w.id
        if wa.cpu and wa.cpu.hold and wa.cpu.level and wa.cpu.level(w.team) then
          wa.cpu.hold(w.team, true)
        end
        if w.clear_keys then w:clear_keys() end
      else
        wait_wdie_worm_id = nil
        try_skip(w)
      end
    end

    wa.log(string.format("Respawn points: %s ghosted (%s); returns in %d turn(s) at %s",
      tostring(w.name), tostring(why), point.delay, point.name))
    return true
  end

  local function pick_spot(w, preferred, alliance)
    local list = points_for(alliance) or { preferred }
    local ordered = { preferred }
    for _, z in ipairs(list) do
      if z ~= preferred then ordered[#ordered + 1] = z end
    end

    if wa.land and wa.land.column and w.fits then
      local others = {}
      for _, o in ipairs(wa.worms.all()) do
        if o.id ~= w.id and not ghosts[o.id] and o.hp > 0 then
          others[#others + 1] = { x = o.x, y = o.y }
        end
      end
      local water = wa.world.water()
      local kings = wa.map.objects("px.king")
      for _, z in ipairs(ordered) do
        local spots = floor.spots(z, w, water, kings)
        local s = floor.free(z, spots, others)
        if s then return s, z, "standing" end
      end
    end

    local z = preferred
    wa.log("Respawn points: " .. z.name .. " has no floor a worm can stand on; returning to its middle")
    return { x = (z.x1 + z.x2) // 2, y = (z.y1 + z.y2) // 2 }, z, "falling"
  end

  local function exit_ghost(w, g)
    if not w or GONE[w.state] then
      ghosts[g.id or (w and w.id)] = nil
      return false
    end
    local orig = origin[w.id] or { hp = 100, collision_mask = 0x400000, gravity = 1, wind = 1 }

    -- Restore collision mask before floor.spots calls w:fits().
    w.collision_mask = orig.collision_mask
    w.gravity = orig.gravity
    w.wind = orig.wind

    local s, z, state = pick_spot(w, g.point, g.alliance)
    w:warp({ x = s.x, y = s.y, vx = 0, vy = 0, facing = z.facing })
    if w.set_state then w:set_state(state) end

    local target_hp = (z.health > 0) and z.health or orig.hp
    if target_hp > w.hp then
      w:heal(target_hp - w.hp)
    elseif target_hp < w.hp then
      w:reduce_health(w.hp - target_hp)
    end
    if w.commit_health then w:commit_health() end

    w.visible = true
    w.camera = nil
    w.selectable = true
    ghosts[w.id] = nil
    calm[w.id] = nil
    pending_fields[w.id] = nil

    play_sound(s.x, s.y, SOUND_TELEPORT)
    spawn_burst(s.x, s.y, "respawn", g.alliance)

    wa.log(string.format("Respawn points: %s returned at %s (%.0f,%.0f) with %d HP",
      tostring(w.name), z.name, s.x, s.y, target_hp))
    return true
  end

  try_skip = function(w)
    if not w or not w.turn or not in_turn then return end
    if wa.cpu and wa.cpu.hold and wa.cpu.level and wa.cpu.level(w.team) then
      wa.cpu.hold(w.team, true)
    end
    if w.clear_keys then w:clear_keys() end
    if wa.world.retreat and wa.world.set_retreat and wa.world.retreat() > 0 then
      wa.world.set_retreat(0)
    end
    if wa.world.set_turn_clock and wa.world.turn_clock and wa.world.turn_clock() > 0 then
      wa.world.set_turn_clock(0)
    end
  end

  -- Intercept lethal blasts, direct hits, and poison; eat all damage to ghosted worms.
  wa.on.hurt(function(hit)
    local w = hit.worm
    if not w then return end
    if ghosts[w.id] then
      if hit.phase == "pre" then return "eat" end
      return
    end
    if not started or not points_for(w.alliance) or GONE[w.state] or surrendered(w.team) then return end

    if hit.phase == "pre" then
      local lethal = false
      local takes = hit.expected
      if takes == nil then
        if hit.kind == "poison" then
          takes = hit.amount
        elseif hit.kind == "percent" then
          local pct = hit.amount or 0
          lethal = pct >= 100 or (pct > 0 and w.hp <= 1)
        elseif hit.kind ~= "blast" then
          takes = hit.amount
        end
      end
      if takes ~= nil then
        lethal = takes >= w.hp
      end
      if lethal then
        if enter_ghost(w, "fatal " .. tostring(hit.kind), hit.vx, hit.vy) then
          return "eat"
        end
      end
    elseif hit.phase == "post" then
      if w.hp <= 0 then
        enter_ghost(w, "fatal " .. tostring(hit.kind))
      end
    end
  end)

  -- Intercept water the frame before WA drowns the worm (skipping valid skims),
  -- and catch direct-HP 0s (fall/rope damage) since wa.worms.all() skips 0-HP worms.
  wa.on.worm_message(function(w)
    if pending_fields[w.id] and ghosts[w.id] then
      if pcall(apply_ghost_fields, w) then pending_fields[w.id] = nil end
    end
    if not started or ghosts[w.id] or GONE[w.state] then return end
    if not points_for(w.alliance) or surrendered(w.team) then return end
    if w.hp <= 0 then
      enter_ghost(w, "0 hp")
      return
    end
    local water = wa.world.water()
    if not water or w.y + math.max(0, w.vy) + 1 < water then return end
    local across, down = math.abs(w.vx), w.vy
    if across > 6 and down < 8 and across > 1.5 * math.abs(down) then return end
    enter_ghost(w, "water")
  end, { msgs = { wa.msg.FRAME_FINISH } })

  -- Block firing and jumping while ghosted (clear_keys only clears directional movement keys).
  local block_msgs = {}
  for _, k in ipairs({ "FIRE_WEAPON", "RELEASE_WEAPON", "JUMP", "JUMP_UP" }) do
    if wa.msg and wa.msg[k] then block_msgs[#block_msgs + 1] = wa.msg[k] end
  end
  if #block_msgs > 0 then
    wa.on.worm_message(function(w)
      if ghosts[w.id] then return "eat" end
    end, { msgs = block_msgs })
  end

  -- Turn start: tick team's ghosts, respawn due ones, and skip the turn if 0 worms are alive.
  wa.on.turn_start(function(event)
    if not started then
      started, in_turn = true, true
      note_start()
      return
    end
    local active = event.worm
    local team = active and active.team
    if not team or in_turn then return end
    in_turn = true
    skip_worm_id = nil
    wait_wdie_worm_id = nil

    if surrendered(team) then
      release_surrendered(team)
      return
    end

    local by_id = {}
    for _, w in ipairs(wa.worms.all()) do
      by_id[w.id] = w
      if not ghosts[w.id] then record_origin(w) end
    end

    local due = {}
    for id, g in pairs(ghosts) do
      if g.team == team then
        if g.turns <= 0 then
          due[#due + 1] = id
        else
          g.turns = g.turns - 1
        end
      end
    end
    table.sort(due)
    for _, id in ipairs(due) do
      local w = by_id[id]
      if w then
        exit_ghost(w, ghosts[id])
      else
        ghosts[id] = nil
      end
    end

    if ghosts[active.id] then
      skip_worm_id = active.id
      try_skip(active)
    end
  end)

  wa.on.turn_end(function()
    in_turn = false
    skip_worm_id = nil
    wait_wdie_worm_id = nil
  end)

  -- Per-frame upkeep: step drowning physics, prune finished wdie records, keep ghosts parked/calm, handle surrenders and skip.
  wa.on.frame(function()
    if not started then return end
    local now = wa.world.frame and wa.world.frame() or 0
    local checked_surrender = {}

    if #drowning > 0 then
      local live_d = {}
      for _, d in ipairs(drowning) do
        d.age = d.age + 1
        d.prev_x, d.prev_y = d.x, d.y
        d.vx = d.vx * WDROWN_RETENTION
        d.vy = d.vy * WDROWN_RETENTION + WDROWN_GRAV
        d.x = d.x + d.vx
        d.y = d.y + d.vy
        if d.age % 4 == 1 and d.y < d.bottom - 20 then
          spawn_bubble(d.x + 3 * d.facing, d.y - 5, 3 * d.facing, d.wy)
        end
        if d.y < d.bottom then
          live_d[#live_d + 1] = d
        end
      end
      drowning = live_d
    end

    if #dying > 0 then
      local live_die = {}
      for _, r in ipairs(dying) do
        if not r.done then live_die[#live_die + 1] = r end
      end
      dying = live_die
    end

    for _, w in ipairs(wa.worms.all()) do
      local g = ghosts[w.id]
      if g then
        if not checked_surrender[g.team] then
          checked_surrender[g.team] = true
          if surrendered(g.team) then
            release_surrendered(g.team)
            g = nil
          end
        end
        if g then
          if pending_fields[w.id] then
            if pcall(apply_ghost_fields, w) then pending_fields[w.id] = nil end
          end
          if w.x ~= GHOST_X or w.y ~= GHOST_Y or w.vx ~= 0 or w.vy ~= 0 then
            w:warp({ x = GHOST_X, y = GHOST_Y, vx = 0, vy = 0 })
          end
          local cframe = calm[w.id]
          if cframe and now > cframe then
            calm[w.id] = nil
            if w.commit_health then w:commit_health() end
            if w.set_state and w.state ~= "standing" then
              w:set_state("standing")
            end
          end
          if skip_worm_id == w.id then
            if wait_wdie_worm_id == w.id then
              if wa.cpu and wa.cpu.hold and wa.cpu.level and wa.cpu.level(w.team) then
                wa.cpu.hold(w.team, true)
              end
              if w.clear_keys then w:clear_keys() end
            else
              try_skip(w)
            end
          end
        end
      elseif points_for(w.alliance) and not GONE[w.state] and not surrendered(w.team) then
        record_origin(w)
        if w.hp <= 0 then
          enter_ghost(w, "0 hp")
        end
      end
    end
  end)

  if wa.on.draw and wa.draw and (wa.draw.quad or wa.draw.brush) then
    local wdie_l, wdie_r, wdrown_l, wdrown_r
    if has_wa_sprites and wa.draw.brush then
      -- Stock WA worm sprites face left (-1) unmirrored; mirror horizontally for right (+1).
      wdie_l = wa.draw.brush({ sprite = "wdie" })
      wdie_r = wa.draw.brush({ sprite = "wdie", uv = { 1, 0, 0, 1 } })
      wdrown_l = wa.draw.brush({ sprite = "wdrown", blend = "add", occluded_by = { "water" } })
      wdrown_r = wa.draw.brush({ sprite = "wdrown", blend = "add", occluded_by = { "water" }, uv = { 1, 0, 0, 1 } })
    end

    local QUAD = glow_key and wa.draw.quad and {
      points = { { 0, 0 }, { 0, 0 }, { 0, 0 }, { 0, 0 } },
      sprite = glow_key, color = 0xFFFFFFFF, blend = "add",
      depth = wa.depth and wa.depth.FRONT or 0,
    } or nil
    local function lerp(a, b, t) return a + (b - a) * t end
    local function launch(b)
      local sparks = {}
      local count = (b.kind == "splash") and 22 or ((b.kind == "respawn") and 20 or 16)
      for i = 1, count do
        local angle, speed, size, rgb
        if b.kind == "splash" then
          angle = -math.pi * lerp(0.12, 0.88, wa.draw.random())
          speed = lerp(2.0, 5.5, wa.draw.random())
          size = lerp(14, 28, wa.draw.random())
          rgb = (wa.draw.random() < 0.5) and 0xFFFFFF or 0xDCE8EE
        elseif b.kind == "respawn" then
          angle = wa.draw.random() * 2 * math.pi
          speed = lerp(0.8, 2.8, wa.draw.random())
          size = lerp(18, 34, wa.draw.random())
          rgb = (wa.draw.random() < 0.35) and 0xFFFFFF or b.rgb
        else
          angle = wa.draw.random() * 2 * math.pi
          speed = lerp(1.2, 3.4, wa.draw.random())
          size = lerp(16, 30, wa.draw.random())
          rgb = (wa.draw.random() < 0.3) and 0xFFFFFF or b.rgb
        end
        sparks[i] = {
          x = b.x, y = b.y,
          vx = math.cos(angle) * speed, vy = math.sin(angle) * speed,
          size = size, rgb = rgb,
        }
      end
      b.sparks, b.age = sparks, 0
    end

    wa.on.draw(function()
      if #dying == 0 and #drowning == 0 and #bursts == 0 and #bubbles == 0 then return end
      local frame = wa.world.frame and wa.world.frame()
      if frame == nil then return end
      local frac = wa.draw.fraction and wa.draw.fraction() or 0

      if #dying > 0 and wdie_l then
        local sw, sh = wdie_l.width or 60, wdie_l.height or 60
        for _, r in ipairs(dying) do
          if not r.done then
            local px = lerp(r.prev_x, r.x, frac)
            local py = lerp(r.prev_y, r.y, frac)
            local f = r.landed and math.min(WDIE_FRAMES - 1, math.floor((r.age + frac) * WDIE_FPS / 50)) or 0
            local b = (r.facing > 0) and wdie_r or wdie_l
            b:box(px, py, sw, sh, 0, f, 0xFFFFFFFF)
          end
        end
      end

      if #drowning > 0 and wdrown_l then
        local sw, sh = wdrown_l.width or 60, wdrown_l.height or 60
        for _, d in ipairs(drowning) do
          local px = lerp(d.prev_x, d.x, frac)
          local py = lerp(d.prev_y, d.y, frac)
          local step = math.floor((d.age + frac) * WDROWN_FPS / 50) % WDROWN_PERIOD
          local f = step < WDROWN_FRAMES and step or (WDROWN_PERIOD - step)
          local depth_t = math.max(0, math.min(1, (py - d.wy) / WDROWN_DEPTH_PX))
          local v = math.max(50, math.floor(220 * (1 - depth_t * 0.72)))
          local col = (0xFF << 24) | (v << 16) | (v << 8) | v
          local b = (d.facing > 0) and wdrown_r or wdrown_l
          b:box(px, py, sw, sh, 0, f, col)
        end
      end

      if QUAD and #bursts > 0 then
        local live = {}
        QUAD.sprite = glow_key
        for _, b in ipairs(bursts) do
          local life = (b.kind == "splash") and 26 or 24
          local age = frame - b.born
          if age >= 0 and age < life then
            live[#live + 1] = b
            if not b.sparks then launch(b) end
            local grav = (b.kind == "splash") and 0.18 or ((b.kind == "respawn") and -0.04 or 0.06)
            local drag = (b.kind == "splash") and 0.03 or 0.06
            while b.age < age do
              for _, s in ipairs(b.sparks) do
                s.vx = s.vx * (1 - drag)
                s.vy = (s.vy + grav) * (1 - drag)
                s.x, s.y = s.x + s.vx, s.y + s.vy
              end
              b.age = b.age + 1
            end
            local t = (age + frac) / life
            local alpha = math.max(0, math.min(255, math.floor((1 - t) * 210)))
            QUAD.blend = (b.kind == "splash") and "alpha" or "add"
            for _, s in ipairs(b.sparks) do
              local h = lerp(s.size, 2, t) * 0.5
              local px, py = s.x + s.vx * frac, s.y + s.vy * frac
              local p = QUAD.points
              p[1][1], p[1][2] = px - h, py - h
              p[2][1], p[2][2] = px + h, py - h
              p[3][1], p[3][2] = px + h, py + h
              p[4][1], p[4][2] = px - h, py + h
              QUAD.color = (alpha << 24) | s.rgb
              wa.draw.quad(QUAD)
            end
          end
        end
        bursts = live
      end

      if QUAD and #bubbles > 0 then
        local live_b = {}
        QUAD.blend = "alpha"
        for _, bb in ipairs(bubbles) do
          if not bb.init then
            bb.init = true
            bb.x = bb.x + lerp(-2, 2, wa.draw.random())
            bb.vy = -lerp(0.85, 1.55, wa.draw.random())
            bb.phase = wa.draw.random() * 2 * math.pi
            bb.amp = lerp(1.5, 3.2, wa.draw.random())
            bb.size = lerp(6, 12, wa.draw.random())
            bb.sprite = has_wa_sprites and BUBBLE_SPRITES[math.floor(wa.draw.random() * 4) + 1] or glow_key
          end
          local age = frame - bb.born + frac
          local py = bb.y + bb.vy * age
          if age >= 0 and age < 110 and py > bb.wy then
            live_b[#live_b + 1] = bb
            local drift = (bb.vx or 0) * (1 - math.exp(-age * 0.18)) * 2.5
            local px = bb.x + drift + math.sin(age * 0.16 + bb.phase) * bb.amp
            local h = bb.size * 0.5
            local p = QUAD.points
            p[1][1], p[1][2] = px - h, py - h
            p[2][1], p[2][2] = px + h, py - h
            p[3][1], p[3][2] = px + h, py + h
            p[4][1], p[4][2] = px - h, py + h
            QUAD.sprite = bb.sprite
            QUAD.color = 0xC8FFFFFF
            QUAD.occluded_by = { "water" }
            wa.draw.quad(QUAD)
            QUAD.occluded_by = nil
          end
        end
        bubbles = live_b
      end
    end)
  end

  active_state = { ghosts = ghosts, origin = origin, sets = sets }
  return active_state
end

return M
