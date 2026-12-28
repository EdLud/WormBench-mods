-- Respawn: a worm that dies comes back at its team's turn start.
--
-- Its colour's respawn zones (core.respawn_point, wa.map) set where, after how many of its team's turns and
-- with how much health; a colour with several shares its worms out between them, and the All zones take the
-- colours without one. With no zone for its colour, or none with floor left, a worm comes back where it stood
-- when the first turn started, after the `delay` option's turns. With no ground left there it stays dead, as
-- does a team that surrendered.
--
-- A team whose last living worm dies gets a placeholder, so WA doesn't count it out: a hidden worm off the
-- map that ends its own turns and turns into the first worm to come back. Worms that come back take their
-- graves with them, and one revived at its grave (a Health Zone, a Lightning Strike) doesn't come back twice.

local floor = require("features/map_floor")

local COLOUR = { Red = 0, Blue = 1, Green = 2, Yellow = 3, Purple = 4, Cyan = 5 }
local FACING = { left = -1, right = 1 }
local HIDDEN = -1000 -- a placeholder's x and y, off the map

return function(ctx)
  local delay = ctx.option("delay") or 1
  if not wa.worms.spawn then
    wa.log("Respawn needs a newer WormBench: dead worms stay dead")
    return
  end

  -- Respawn zones by colour, then the All zones.
  local zones = {}
  for _, o in ipairs(wa.map.objects("core.respawn_point")) do
    local p = o.params
    local a = p.size
    local key = COLOUR[p.team] or "all"
    zones[key] = zones[key] or {}
    table.insert(zones[key], {
      name = o.name ~= "" and o.name or "a respawn zone",
      x1 = a.x1, y1 = a.y1, x2 = a.x2, y2 = a.y2,
      facing = FACING[p.facing] or 1, delay = p.delay or delay, health = p.health or 0,
    })
  end

  local origin = {}   -- worm id -> { x, y, hp, name }: how the worm (or the worm it stands in for) started
  local waiting = {}  -- worms to bring back, in the order they died: { team, alliance, origin, zone, turns, dead_id, grave }
  local ours = {}     -- worm id -> true for a living worm this brought back, or a placeholder
  local known = {}    -- grave id -> true once seen
  local unclaimed = {} -- dead worm id -> graves still to come whose worm is back already (they go when they come)
  local holders = {}  -- team -> its placeholder: { id, collision_mask, gravity, wind }
  local retired = {}  -- worm id -> true for a placeholder taken out for good
  local shared = {}   -- team -> how many of its worms its zones have been given
  local started = false
  local in_turn = false

  local function note_start()
    for _, w in ipairs(wa.worms.all()) do
      if w.hp > 0 and not origin[w.id] then
        origin[w.id] = { x = w.x, y = w.y, hp = w.hp, name = w.name }
      end
    end
  end

  local function placeholder(w)
    local h = holders[w.team]
    return h ~= nil and h.id == w.id
  end

  -- The zone the next dead worm of `team` comes back in, or nil.
  local function next_zone(team, alliance)
    local list = zones[alliance] or zones.all
    if not list then return nil end
    local n = shared[team] or 0
    shared[team] = n + 1
    return list[n % #list + 1]
  end

  -- Where `entry`'s worm comes back: a free spot in its zone, else in another of its colour's, else its start.
  -- The zone comes third, nil at the start.
  local function spot(entry, probe)
    local list = zones[entry.alliance] or zones.all
    if entry.zone and probe and wa.land.column then
      local others = {}
      for _, w in ipairs(wa.worms.all()) do
        if not placeholder(w) then others[#others + 1] = { x = w.x, y = w.y } end
      end
      local water, kings = wa.world.water(), wa.map.objects("px.king")
      local s = floor.free(entry.zone, floor.spots(entry.zone, probe, water, kings), others)
      if s then return s.x, s.y, entry.zone end
      for _, z in ipairs(list) do
        if z ~= entry.zone then
          s = floor.free(z, floor.spots(z, probe, water, kings), others)
          if s then return s.x, s.y, z end
        end
      end
      wa.log(string.format("Respawn: %s has no floor a worm can stand on; %s comes back where it started",
        entry.zone.name, tostring(entry.origin.name)))
    end
    return entry.origin.x, entry.origin.y, nil
  end

  -- Whether a worm at (x, y) has ground under it above the water: some land in its columns below it.
  local function ground(x, y)
    if not wa.land.column then return true end
    local water = wa.world.water()
    local bottom = math.floor(water or wa.world.size().h) - 1
    for dx = -4, 4, 4 do
      if #wa.land.column(math.floor(x) + dx, math.floor(y), bottom) > 0 then return true end
    end
    return false
  end

  -- A living worm of `team`, or of any team when `team` is nil; never a placeholder.
  local function living(team)
    for _, w in ipairs(wa.worms.all()) do
      if (team == nil or w.team == team) and w.hp > 0 and not placeholder(w) then return w end
    end
  end

  local function remove(entry)
    for i, e in ipairs(waiting) do
      if e == entry then table.remove(waiting, i) return end
    end
  end

  -- Graves: each new one goes to the first waiting worm it belongs to, or goes away at once when its worm
  -- is back already. A waiting worm whose grave is gone and who lives again was revived there: it doesn't
  -- come back. (`grave.worm_id` is the dead worm's id, which a revived worm takes again.)
  local function graves()
    if not (wa.graves and wa.graves.all) then return end
    local here, list = {}, wa.graves.all()
    table.sort(list, function(a, b) return a.id < b.id end)
    for _, g in ipairs(list) do
      here[g.id] = true
      if not known[g.id] then
        known[g.id] = true
        local n = unclaimed[g.worm_id]
        if n and n > 0 then
          unclaimed[g.worm_id] = n > 1 and n - 1 or nil
          g:remove()
        else
          for _, e in ipairs(waiting) do
            if e.dead_id == g.worm_id and e.grave == nil then e.grave = g.id; break end
          end
        end
      end
    end
    local alive = {}
    for _, w in ipairs(wa.worms.all()) do
      if w.hp > 0 and not ours[w.id] then alive[w.id] = true end
    end
    for i = #waiting, 1, -1 do
      local e = waiting[i]
      if e.grave and not here[e.grave] then
        if alive[e.dead_id] then
          wa.log(string.format("Respawn: %s was revived at its grave; it won't come back again", tostring(e.origin.name)))
          table.remove(waiting, i)
        else
          e.grave = false -- gone some other way (the water): nothing to take away
        end
      end
    end
  end

  -- The worm `entry` stands for is back: its grave goes, now or when it comes.
  local function take_grave(entry)
    if entry.grave then
      for _, g in ipairs(wa.graves and wa.graves.all() or {}) do
        if g.id == entry.grave then g:remove() break end
      end
    elseif entry.grave == nil then
      unclaimed[entry.dead_id] = (unclaimed[entry.dead_id] or 0) + 1
    end
  end

  local function find(id)
    for _, w in ipairs(wa.worms.all()) do
      if w.id == id then return w end
    end
  end

  -- Hides a worm just built off the map as `team`'s placeholder.
  local function hide(w)
    holders[w.team] = { id = w.id, collision_mask = w.collision_mask, gravity = w.gravity, wind = w.wind }
    ours[w.id] = true
    w.visible, w.camera, w.selectable = false, false, false
    w.collision_mask, w.gravity, w.wind = 0, 0, 0
  end

  -- `team`'s placeholder turns into the worm `entry` stands for.
  local function show(w, h, entry, x, y, health)
    holders[w.team] = nil
    w.gravity, w.wind = h.gravity, h.wind
    w:warp({ x = x, y = y, vx = 0, vy = 0 })
    w:set_state("standing")
    w.name = entry.origin.name
    if health > w.hp then w:heal(health - w.hp) end
    w.visible, w.camera, w.selectable = true, nil, true
  end

  -- Brings one waiting worm back now: "back", "gone" when it stays dead for good (its team surrendered, or
  -- no ground is left where it would come back), or nil when WA has no place for it yet (a dead worm's
  -- place frees once its damage is counted).
  local function bring_back(entry)
    if wa.teams.surrendered and wa.teams.surrendered(entry.team) then return "gone" end
    local h = holders[entry.team]
    local w = h and find(h.id)
    if w then w.collision_mask = h.collision_mask end -- spot() tests the room with it
    local x, y, zone = spot(entry, living(entry.team) or living(nil) or w)
    if not ground(x, y) then
      if w then w.collision_mask = 0 end
      wa.log(string.format("Respawn: %s has no ground left to come back to; it stays dead", tostring(entry.origin.name)))
      return "gone"
    end
    x, y = math.floor(x), math.floor(y)
    local health = zone and zone.health > 0 and zone.health or entry.origin.hp
    if w then
      show(w, h, entry, x, y, health)
    else
      local ok, new = pcall(wa.worms.spawn, {
        team = entry.team, x = x, y = y, name = entry.origin.name, health = health,
      })
      if not ok or not new then return nil end
      w = new
    end
    if zone then w.facing = zone.facing end
    origin[w.id] = entry.origin
    ours[w.id] = true
    take_grave(entry)
    wa.log(string.format("Respawn: %s is back for team %d", tostring(entry.origin.name), entry.team))
    return "back"
  end

  -- A placeholder for each team whose worms are all dead while some wait to come back. A placeholder with
  -- none left to wait for dies, so WA counts its team out.
  local function keep_teams_in()
    local waits = {}
    for _, e in ipairs(waiting) do
      if not waits[e.team] then
        waits[e.team] = true
        if not holders[e.team] and not living(e.team)
          and not (wa.teams.surrendered and wa.teams.surrendered(e.team)) then
          local ok, w = pcall(wa.worms.spawn, {
            team = e.team, x = HIDDEN, y = HIDDEN, name = e.origin.name, health = 1,
          })
          if ok and w then
            hide(w)
            wa.log(string.format("Respawn: team %d has no worm left and sits out until one is back", e.team))
          end
        end
      end
    end
    for _, team in ipairs(wa.sorted(holders)) do
      local w = find(holders[team].id)
      if not w then
        holders[team] = nil
      elseif not waits[team] and not (wa.teams.surrendered and wa.teams.surrendered(team)) then
        holders[team] = nil
        retired[w.id] = true
        w:hit({ amount = w.hp, react = false })
        wa.log(string.format("Respawn: team %d has no worm to come back and is out", team))
      end
    end
  end

  -- Ends the turn WA gave a placeholder, its team having no other worm.
  local function pass(w)
    if wa.cpu and wa.cpu.level(w.team) then wa.cpu.hold(w.team, true) end
    w:clear_keys()
    if wa.world.turn_clock() > 0 then wa.world.set_turn_clock(0) end
  end

  wa.on.death(function(event)
    local w = event.victim
    if not started or not w then return end
    if retired[w.id] then retired[w.id] = nil return end
    if placeholder(w) then holders[w.team] = nil return end
    if wa.teams.surrendered and wa.teams.surrendered(w.team) then return end
    local from = origin[w.id] or { x = w.x, y = w.y, hp = 100, name = w.name }
    ours[w.id] = nil
    local zone = next_zone(w.team, w.alliance)
    waiting[#waiting + 1] = { team = w.team, alliance = w.alliance, origin = from, zone = zone,
      turns = zone and zone.delay or delay, dead_id = w.id }
    keep_teams_in()
  end)

  -- Nothing reaches a placeholder: neither damage nor the keys of its turn.
  wa.on.hurt(function(hit)
    if hit.phase == "pre" and hit.worm and placeholder(hit.worm) then return "eat" end
  end)
  wa.on.worm_message(function(w)
    if placeholder(w) then return "eat" end
  end, { msgs = { wa.msg.FIRE_WEAPON, wa.msg.RELEASE_WEAPON, wa.msg.JUMP, wa.msg.JUMP_UP } })

  wa.on.turn_start(function(event)
    if not started then
      started, in_turn = true, true
      note_start()
      return
    end
    local team = event.worm and event.worm.team
    -- Only a new turn counts, not a worm switch within one (turn_start runs again then).
    if not team or in_turn then return end
    in_turn = true
    graves()
    local due = {}
    for _, e in ipairs(waiting) do
      if e.team == team then
        if e.turns <= 0 then due[#due + 1] = e else e.turns = e.turns - 1 end
      end
    end
    for _, e in ipairs(due) do
      if bring_back(e) then remove(e) end -- back or gone; nil waits for a place
    end
    if placeholder(event.worm) then pass(event.worm) end
  end)
  wa.on.turn_end(function() in_turn = false end)

  wa.on.frame(function()
    if not started then return end
    if #waiting > 0 or next(unclaimed) then graves() end
    -- WA may have no place for a placeholder on the frame the last worm dies: keep trying.
    if #waiting > 0 or next(holders) then keep_teams_in() end
    for _, team in ipairs(wa.sorted(holders)) do
      local w = find(holders[team].id)
      if w then
        if w.x ~= HIDDEN or w.y ~= HIDDEN then w:warp({ x = HIDDEN, y = HIDDEN, vx = 0, vy = 0 }) end
        if in_turn and w.turn then pass(w) end
      end
    end
  end)
end
