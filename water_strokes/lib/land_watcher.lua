-- Terrain-change detector for Water Strokes (WormForge 1.1.0).
-- Replaces wa.on.land_change and wa.on.explosion using:
--   1. Invisible blast-listening probe actors placed over every body of water
--      (via body = { layer = "missile", hit_by = { blasts = true } } + on.hit).
--   2. Hitscan ray checks triggered on FIRE_WEAPON / RELEASE_WEAPON /
--      WEAPON_RELEASED and while a worm is in "firing" state.
--   3. Digging tool tracking (blow torch, pneumatic drill, kamikaze) and
--      girder placement checks around worm.target.
--   4. Optional oil_explode and arrow_land hooks when available.

local math_floor = math.floor
local math_ceil = math.ceil
local math_max = math.max
local math_min = math.min
local math_cos = math.cos
local math_sin = math.sin
local math_abs = math.abs
local math_pi = math.pi

local M = {}

local MAX_PROBES = 64
local PROBE_TILE_CELLS = { 8, 16, 32, 64 }
local SYNC_INTERVAL_ACTIVE = 15
local MAX_RAY_DIST = 1200

local RAPID_GUNS = {
  ["stock.uzi"] = true,
  ["stock.minigun"] = true,
}

local HITSCAN_GUNS = {
  ["stock.shotgun"] = true,
  ["stock.handgun"] = true,
  ["stock.uzi"] = true,
  ["stock.minigun"] = true,
}

local GIRDER_WEAPONS = {
  ["stock.girder"] = true,
  ["stock.girder_pack"] = true,
}

local IGNORE_FIRE_WEAPONS = {
  ["water.strokes.hose"] = true,
  ["water.strokes.balloon"] = true,
  ["water.strokes.drink_water"] = true,
  ["stock.skip_go"] = true,
  ["stock.surrender"] = true,
  ["stock.ninja_rope"] = true,
  ["stock.bungee"] = true,
  ["stock.parachute"] = true,
  ["stock.jet_pack"] = true,
  ["stock.low_gravity"] = true,
  ["stock.fast_walk"] = true,
  ["stock.laser_sight"] = true,
  ["stock.invisibility"] = true,
  ["stock.select_worm"] = true,
  ["stock.teleport"] = true,
  ["stock.freeze"] = true,
}

local DIG_STATES = {
  torching = true,
  drilling = true,
  kamikaze = true,
}

function M.new(grid, physics)
  local w = {
    grid = grid,
    physics = physics,
    probes = {},           -- list of { actor = ActorHandle, x = num, y = num }
    pending = {},          -- list of { x0, y0, x1, y1, frames_left }
    watch_worms = {},      -- worm.id -> { frames = int, spread = num }
    _seen_blasts = {},     -- dedup key -> true (cleared each frame)
    _seen_frame = -1,
    _needs_sync = false,
    _was_active = false,
    _last_sync_frame = -100,
  }

  function w:mark_dirty()
    w._needs_sync = true
  end

  local function queue_region(x0, y0, x1, y1, frames)
    if x1 < x0 or y1 < y0 then return end
    w.pending[#w.pending + 1] = {
      x0 = math_floor(x0),
      y0 = math_floor(y0),
      x1 = math_ceil(x1),
      y1 = math_ceil(y1),
      frames_left = frames or 2,
    }
  end

  local function handle_blast_hit(hit)
    if not hit then return end
    local frame = wa.world.frame() or 0
    if w._seen_frame ~= frame then
      w._seen_frame = frame
      for k in pairs(w._seen_blasts) do w._seen_blasts[k] = nil end
    end
    local hx = hit.x or 0
    local hy = hit.y or 0
    local key = math_floor(hx + 0.5) * 100000 + math_floor(hy + 0.5)
    if w._seen_blasts[key] then return end
    w._seen_blasts[key] = true

    local power = hit.power or hit.damage or 45
    local r = math_max(40, math_min(180, math_ceil(power * 1.4) + 16))
    queue_region(hx - r, hy - r, hx + r, hy + r, 2)

    -- Visual splash/bubble cues for explosions going off in or under a pool.
    if hit.kind == "blast" and physics and power > 0 then
      physics:muffle(hx, hy, power)
    end
  end

  local function spawn_probe(px, py)
    if not (wa.actors and wa.actors.spawn) then return nil end
    local ok, actor = pcall(wa.actors.spawn, {
      owner = "none",
      sprite = false,
      x = px,
      y = py,
      vx = 0,
      vy = 0,
      gravity = 0,
      persist = true,
      drown = false,
      grab = false,
      light = false,
      body = {
        layer = "missile",
        hit_by = { blasts = true },
      },
      on = {
        hit = function(_, hit)
          handle_blast_hit(hit)
        end,
      },
    })
    if ok and actor then
      return { actor = actor, x = px, y = py }
    end
    return nil
  end

  -- Scan simulation-side spatial chunks & level[] directly (zero dependency on
  -- on.draw's lazy geometry rebuild, so probe placement is 100% lockstep-safe).
  local function collect_probe_targets(tile_cells)
    local chunks = grid.chunks
    local num_chunks = grid.num_chunks or 0
    local level = grid.level
    local cols = grid.cols
    local cell = grid.CELL
    local seen = {}
    local targets = {}

    for cid = 1, num_chunks do
      local ck = chunks[cid]
      if ck then
        local cx0, cy0, cx1, cy1 = ck.cx0, ck.cy0, ck.cx1, ck.cy1
        local ty0 = cy0 // tile_cells
        local ty1 = cy1 // tile_cells
        local tx0 = cx0 // tile_cells
        local tx1 = cx1 // tile_cells
        for ty = ty0, ty1 do
          local ry0 = math_max(cy0, ty * tile_cells)
          local ry1 = math_min(cy1, (ty + 1) * tile_cells - 1)
          for tx = tx0, tx1 do
            local key = ty * 65536 + tx
            if not seen[key] then
              local rx0 = math_max(cx0, tx * tile_cells)
              local rx1 = math_min(cx1, (tx + 1) * tile_cells - 1)
              local found_cx, found_cy = nil, nil
              for cy = ry0, ry1, 2 do
                local base = cy * cols
                for cx = rx0, rx1, 2 do
                  if level[base + cx + 1] > 0 then
                    found_cx, found_cy = cx, cy
                    break
                  end
                end
                if found_cx then break end
              end
              if not found_cx then
                for cy = ry0, ry1 do
                  local base = cy * cols
                  for cx = rx0, rx1 do
                    if level[base + cx + 1] > 0 then
                      found_cx, found_cy = cx, cy
                      break
                    end
                  end
                  if found_cx then break end
                end
              end
              if found_cx then
                seen[key] = true
                targets[#targets + 1] = {
                  key = key,
                  x = found_cx * cell + 4,
                  y = found_cy * cell + 4,
                }
                if #targets > MAX_PROBES then
                  return nil
                end
              end
            end
          end
        end
      end
    end

    table.sort(targets, function(a, b) return a.key < b.key end)
    return targets
  end

  function w:sync_probes(force)
    local frame = wa.world.frame() or 0
    local active = grid:is_active()
    if not force then
      local settled_now = w._was_active and not active
      w._was_active = active
      if not w._needs_sync and not settled_now then
        if not active or (frame - w._last_sync_frame) < SYNC_INTERVAL_ACTIVE then
          return
        end
      end
    else
      w._was_active = active
    end
    w._needs_sync = false
    w._last_sync_frame = frame

    local targets = nil
    for i = 1, #PROBE_TILE_CELLS do
      targets = collect_probe_targets(PROBE_TILE_CELLS[i])
      if targets then break end
    end
    if not targets then
      targets = {}
    end

    -- Prune any probes that died externally before syncing.
    local live = {}
    for i = 1, #w.probes do
      local pr = w.probes[i]
      if pr.actor and pr.actor.alive then
        live[#live + 1] = pr
      end
    end

    local n_target = #targets
    local n_live = #live

    -- Reuse existing probes by warping them to updated coordinates.
    local reuse = math_min(n_live, n_target)
    for i = 1, reuse do
      local pr = live[i]
      local tg = targets[i]
      if math_abs(pr.x - tg.x) >= 4 or math_abs(pr.y - tg.y) >= 4 then
        pr.x, pr.y = tg.x, tg.y
        if pr.actor.warp then
          pr.actor:warp({ x = tg.x, y = tg.y, vx = 0, vy = 0 })
        end
      end
    end

    -- Spawn additional probes if water spread to more tiles.
    for i = reuse + 1, n_target do
      local tg = targets[i]
      local pr = spawn_probe(tg.x, tg.y)
      if pr then
        live[#live + 1] = pr
      end
    end

    -- Remove excess probes if water drained away.
    for i = n_live, n_target + 1, -1 do
      local pr = live[i]
      if pr and pr.actor and pr.actor.remove then
        pr.actor:remove()
      end
      live[i] = nil
    end

    w.probes = live
  end

  local function scan_ray(ox, oy, dx, dy)
    local cell = grid.CELL
    local cols = grid.cols
    local rows = grid.rows
    local solid = grid.solid
    local gw = grid.w
    local gh = grid.h

    local prev_cx, prev_cy = -1, -1
    local intact_hits = 0
    for dist = cell, MAX_RAY_DIST, cell do
      local px = ox + dx * dist
      local py = oy + dy * dist
      if px < 0 or px >= gw or py < 0 or py >= gh then break end
      local cx = math_floor(px / cell)
      local cy = math_floor(py / cell)
      if cx ~= prev_cx or cy ~= prev_cy then
        prev_cx, prev_cy = cx, cy
        local i = cy * cols + cx + 1
        if solid[i] == 1 then
          local live_solid = grid:sample_cell_live(cx, cy)
          if live_solid == 0 then
            -- Hole carved along this ray! Refresh neighborhood immediately.
            grid:on_land_change(px - 24, py - 24, px + 24, py + 24)
            intact_hits = 0
          else
            intact_hits = intact_hits + 1
            if intact_hits >= 2 then
              break
            end
          end
        end
      end
    end
  end

  local function scan_worm_aim(worm, spread)
    local aim = worm.aim
    if aim == nil then return end
    local facing = (worm.facing and worm.facing < 0) and -1 or 1
    local elev = (aim - 0.5) * math_pi
    local ox, oy = worm.x, worm.y
    scan_ray(ox, oy, math_cos(elev) * facing, -math_sin(elev))
    if spread and spread > 0 then
      local e1 = elev - spread
      local e2 = elev + spread
      scan_ray(ox, oy, math_cos(e1) * facing, -math_sin(e1))
      scan_ray(ox, oy, math_cos(e2) * facing, -math_sin(e2))
    end
  end

  function w:on_worm_fire(worm)
    if not worm or not worm.id or worm.id == 0 then return end
    local wep = worm.weapon
    if wep and IGNORE_FIRE_WEAPONS[wep] then return end

    if (wep and GIRDER_WEAPONS[wep]) or worm.click == "girder" then
      local t = worm.target
      if t and t.x and t.y then
        queue_region(t.x - 110, t.y - 110, t.x + 110, t.y + 110, 2)
      end
      return
    end

    if wep and RAPID_GUNS[wep] then
      w.watch_worms[worm.id] = { frames = 65, spread = 0.14 }
    elseif wep and HITSCAN_GUNS[wep] then
      w.watch_worms[worm.id] = { frames = 10, spread = 0.08 }
    else
      -- Unknown/custom weapon: brief ray watch in case it is a custom hitscan gun.
      w.watch_worms[worm.id] = { frames = 6, spread = 0.06 }
    end
  end

  function w:on_oil_explode(ev)
    if not ev or not ev.x or not ev.y then return end
    queue_region(ev.x - 96, ev.y - 96, ev.x + 96, ev.y + 96, 2)
  end

  function w:on_arrow_land(ev)
    if not ev or not ev.x or not ev.y then return end
    queue_region(ev.x - 20, ev.y - 20, ev.x + 20, ev.y + 20, 2)
  end

  function w:step_frame()
    local frame = wa.world.frame() or 0

    -- 1. Flush queued explosion / girder / oil / arrow land-change regions.
    local i = 1
    while i <= #w.pending do
      local req = w.pending[i]
      grid:on_land_change(req.x0, req.y0, req.x1, req.y1)
      req.frames_left = req.frames_left - 1
      if req.frames_left <= 0 then
        w.pending[i] = w.pending[#w.pending]
        w.pending[#w.pending] = nil
      else
        i = i + 1
      end
    end

    -- 2. Watch active firing worms (hitscan guns) and digging worms (torch/drill/kamikaze).
    if wa.worms and wa.worms.all then
      local worms = wa.worms.all()
      local seen_ids = nil
      if next(w.watch_worms) ~= nil then
        seen_ids = {}
      end
      for wi = 1, #worms do
        local worm = worms[wi]
        local id = worm.id
        if id and id ~= 0 then
          if seen_ids then seen_ids[id] = true end
          local st = worm.state
          if DIG_STATES[st] then
            if (frame + id) % 2 == 0 then
              grid:on_land_change(worm.x - 28, worm.y - 28, worm.x + 28, worm.y + 28)
            end
          end
          local rec = w.watch_worms[id]
          if rec then
            scan_worm_aim(worm, rec.spread)
            if st ~= "firing" then
              rec.frames = rec.frames - 1
              if rec.frames <= 0 then
                w.watch_worms[id] = nil
              end
            end
          elseif st == "firing" then
            local wep = worm.weapon
            if not (wep and IGNORE_FIRE_WEAPONS[wep]) then
              scan_worm_aim(worm, (wep and RAPID_GUNS[wep]) and 0.14 or 0.08)
            end
          end
        end
      end
      if seen_ids then
        for id in pairs(w.watch_worms) do
          if not seen_ids[id] then
            w.watch_worms[id] = nil
          end
        end
      end
    end

    -- 3. Keep blast probe actors synced with current bodies of water.
    w:sync_probes(false)
  end

  return w
end

return M
