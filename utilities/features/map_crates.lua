-- Crate spawns: the points a map puts crates at (core.crate_spawn, wa.map). Each point drops one of WA's
-- crates at its place at the start of each turn, every so many milliseconds, or both. Its shares pick each
-- crate's kind (weapon, health or utility) through wa.random; a weapon or utility crate holds WA's draw from the
-- match's crate deck, a health crate the point's health.
--
-- A point that stacks drops whatever is still lying there. One that doesn't waits until its last crate is gone
-- (picked up, or blown up), and its clock stands still meanwhile: the next crate comes that many milliseconds
-- after the last one went.
--
-- The clocks count only during a turn, its retreat included. From the end of the retreat to the next turn's start
-- they stand still: WA waits there for everything to come to rest, and a crate dropping every so often would keep it
-- waiting for ever.

local DROP = { parachute = "chute", teleport = "teleport", fall = "none" }
local KINDS = { "weapon", "health", "utility" }
local FRAME_MS = 20 -- WA's simulation runs 50 frames a second
local LOOK = 5 -- frames between looks for the points' crates

return {
  install = function()
    local points = {}
    for _, o in ipairs(wa.map.objects("core.crate_spawn")) do
      local p = o.params
      local name = o.name ~= "" and o.name or o.type
      local total = p.weapon + p.health + p.utility
      if total == 0 then
        wa.log("Crate spawns: " .. name .. " gives no kind of crate a share; it drops nothing")
      elseif not p.turn_start and p.every == 0 then
        wa.log("Crate spawns: " .. name .. " drops at neither a turn's start nor on a clock; it drops nothing")
      else
        local every = p.every > 0 and math.max(1, (p.every + FRAME_MS - 1) // FRAME_MS) or 0
        points[#points + 1] = {
          name = name, x = o.x, y = o.y,
          shares = { weapon = p.weapon, health = p.health, utility = p.utility }, total = total,
          heal = p.heal, turn_start = p.turn_start, every = every, left = every, stack = p.stack,
          drop = DROP[p.drop] or "chute",
          crate = nil, -- the id of its crate still lying there, when it doesn't stack
          refused = {}, -- kinds the crate deck has none of, logged once
        }
      end
    end
    if #points == 0 then return end

    -- Forget the crates that are gone.
    local function look()
      local out
      for _, pt in ipairs(points) do
        if pt.crate then
          if not out then
            out = {}
            for _, c in ipairs(wa.crates.all()) do out[c.id] = true end
          end
          if not out[pt.crate] then pt.crate = nil end
        end
      end
    end

    local function drop(pt)
      local n = wa.random(1, pt.total)
      local kind
      for _, k in ipairs(KINDS) do
        n = n - pt.shares[k]
        if n <= 0 then kind = k break end
      end
      -- A weapon or utility crate is refused when the match's crate deck holds none of its kind.
      local ok, crate = pcall(wa.crates.spawn, {
        x = pt.x, y = pt.y, kind = kind, health = kind == "health" and pt.heal or nil, drop = pt.drop,
      })
      if not ok then
        if not pt.refused[kind] then
          pt.refused[kind] = true
          wa.log("Crate spawns: " .. pt.name .. " drops no " .. kind .. " crate: " .. tostring(crate))
        end
        return
      end
      if not pt.stack and crate then pt.crate = crate.id end
    end

    wa.on.turn_start(function()
      look()
      for _, pt in ipairs(points) do
        if pt.turn_start and (pt.stack or not pt.crate) then drop(pt) end
      end
    end)

    local clocked = false
    for _, pt in ipairs(points) do clocked = clocked or pt.every > 0 end
    if not clocked then return end
    local in_turn = false
    wa.on.turn_start(function() in_turn = true end)
    wa.on.turn_end(function() in_turn = false end)
    wa.on.frame(function()
      if wa.world.frame() % LOOK == 0 then look() end
      if not in_turn then return end
      for _, pt in ipairs(points) do
        if pt.every > 0 and (pt.stack or not pt.crate) then
          pt.left = pt.left - 1
          if pt.left <= 0 then
            pt.left = pt.every
            drop(pt)
          end
        end
      end
    end)
  end,
}
