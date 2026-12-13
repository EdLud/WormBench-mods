-- Respawn: a worm that dies comes back, as in Project X's respawning maps. It comes back at its team's turn
-- start once its team has had `delay` turns since it died (0: at its team's next turn), with the health,
-- name and place it started with: in its colour's spawn zone (core.spawn_zone) when the map has one, else
-- where it stood when the first turn started. A team whose last living worm dies gets one back at once, so
-- WA never counts it out, once a turn: should that one die too before the next turn starts, the team's dead
-- worms stay dead and WA counts the team out. A worm whose place has no ground left above the water stays
-- dead too, as does a team that surrendered. A worm that comes back takes its grave away with it, and a worm
-- revived at its grave (a Health Zone, a Lightning Strike) doesn't come back a second time. Respawning
-- never ends a match by itself: the map's rules (Capture the Flag, Kill the King) or a surrender do.

local floor = require("features/map_floor")

local COLOUR = { Red = 0, Blue = 1, Green = 2, Yellow = 3, Purple = 4, Cyan = 5 }

return function(ctx)
  local delay = ctx.option("delay") or 1
  if not wa.worms.spawn then
    wa.log("Respawn needs a newer WormBench: dead worms stay dead")
    return
  end

  -- Spawn zones by colour, then the All zones.
  local zones = {}
  for _, o in ipairs(wa.map.objects("core.spawn_zone")) do
    local a = o.params.size
    local key = COLOUR[o.params.team] or "all"
    zones[key] = zones[key] or {}
    table.insert(zones[key], { x1 = a.x1, y1 = a.y1, x2 = a.x2, y2 = a.y2 })
  end

  local origin = {}   -- worm id -> { x, y, hp, name }: how the worm (or the worm it stands in for) started
  local waiting = {}  -- worms to bring back, in the order they died: { team, alliance, origin, turns, dead_id, grave }
  local ours = {}     -- worm id -> true for a living worm this brought back
  local known = {}    -- grave id -> true once seen
  local unclaimed = {} -- dead worm id -> graves still to come whose worm is back already (they go when they come)
  local started = false
  local in_turn = false
  local turn_count = 0  -- new turns since the first
  local at_once = {}    -- team -> the turn its last at-once return came in

  local function note_start()
    for _, w in ipairs(wa.worms.all()) do
      if w.hp > 0 and not origin[w.id] then
        origin[w.id] = { x = w.x, y = w.y, hp = w.hp, name = w.name }
      end
    end
  end

  -- Where a worm of `alliance` comes back: a free spot in one of its colour's spawn zones, else its start.
  local function spot(alliance, from, probe)
    local list = zones[alliance] or zones.all
    if list and probe and wa.land.column then
      local others = {}
      for _, w in ipairs(wa.worms.all()) do others[#others + 1] = { x = w.x, y = w.y } end
      local water = wa.world.water()
      for _, z in ipairs(list) do
        local spots = floor.spots(z, probe, water, wa.map.objects("px.king"))
        local s = floor.free(z, spots, others) or spots[1]
        if s then return s.x, s.y end
      end
    end
    return from.x, from.y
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

  -- A living worm of `team`, or of any team when `team` is nil.
  local function living(team)
    for _, w in ipairs(wa.worms.all()) do
      if (team == nil or w.team == team) and w.hp > 0 then return w end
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

  -- Brings one waiting worm back now: "back", "gone" when it stays dead for good (its team surrendered, or
  -- no ground is left where it would come back), or nil when WA has no place for it yet (a dead worm's
  -- place frees once its damage is counted).
  local function bring_back(entry)
    if wa.teams.surrendered and wa.teams.surrendered(entry.team) then return "gone" end
    local x, y = spot(entry.alliance, entry.origin, living(entry.team) or living(nil))
    if not ground(x, y) then
      wa.log(string.format("Respawn: %s has no ground left to come back to; it stays dead", tostring(entry.origin.name)))
      return "gone"
    end
    local ok, w = pcall(wa.worms.spawn, {
      team = entry.team, x = math.floor(x), y = math.floor(y), name = entry.origin.name, health = entry.origin.hp,
    })
    if not ok or not w then return nil end
    origin[w.id] = entry.origin
    ours[w.id] = true
    take_grave(entry)
    wa.log(string.format("Respawn: %s is back for team %d", tostring(entry.origin.name), entry.team))
    return "back"
  end

  -- A team with no living worm takes back its first waiting worm at once, once a turn; a second time in
  -- the same turn, its dead worms stay dead.
  local function keep_teams_in()
    local seen = {}
    local i = 1
    while i <= #waiting do
      local e = waiting[i]
      if seen[e.team] or living(e.team) then
        i = i + 1
      elseif at_once[e.team] == turn_count then
        wa.log(string.format("Respawn: team %d lost its worms again before its next turn; they stay dead", e.team))
        for j = #waiting, 1, -1 do
          if waiting[j].team == e.team then table.remove(waiting, j) end
        end
      else
        local result = bring_back(e)
        if result == "back" then
          remove(e)
          seen[e.team], at_once[e.team] = true, turn_count
        elseif result == "gone" then
          remove(e) -- the team's next waiting worm may still have ground
        else
          seen[e.team] = true
          i = i + 1
        end
      end
    end
  end

  wa.on.death(function(event)
    local w = event.victim
    if not started or not w then return end
    if wa.teams.surrendered and wa.teams.surrendered(w.team) then return end
    local from = origin[w.id] or { x = w.x, y = w.y, hp = 100, name = w.name }
    ours[w.id] = nil
    waiting[#waiting + 1] = { team = w.team, alliance = w.alliance, origin = from, turns = delay, dead_id = w.id }
    keep_teams_in()
  end)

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
    turn_count = turn_count + 1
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
  end)
  wa.on.turn_end(function() in_turn = false end)

  -- A team's last worm may die before WA has a place for its new one: keep trying.
  wa.on.frame(function()
    if not started then return end
    if #waiting > 0 or next(unclaimed) then graves() end
    if #waiting > 0 then keep_teams_in() end
  end)
end
