-- Kill the King: the attackers must destroy the defenders' king before the timer runs out.

local SOUND_MINUTE = "sounds/kill_the_king/1_minute_remains.wav"
local SOUND_30 = "sounds/kill_the_king/30_seconds_remain.wav"

return function(ctx)
  local function option(key, fallback)
    if ctx and ctx.option then
      local value = ctx.option(key)
      if value ~= nil then return value end
    end
    return fallback
  end

  -- PX picks the sides by colour (worm.alliance), not by team.
  local COLOUR = { red = 0, blue = 1, green = 2, yellow = 3, purple = 4, cyan = 5 }
  local COLOUR_NAME = { [0] = "Red", "Blue", "Green", "Yellow", "Purple", "Cyan" }

  local CONFIG = {
    kingsCount = option("kings", "one") == "two" and 2 or 1,

    timeForAttackMs = (option("attack_time_seconds", 300) or 300) * 1000,

    timerType = option("timer_mode", "attack_only") == "defend_and_compensate"
      and "DefendAndCompensate" or "AttackOnly",

    timerCaption = "Remaining attack time:",

    attackers = COLOUR[option("attackers_team", "red")] or 0,
    defenders = COLOUR[option("defenders_team", "blue")] or 1,

    kingWidth = option("king_width", 30) or 30,
    kingHeight = option("king_height", 40) or 40,

    king1 = {
      x1 = option("king1_x", 106) or 106,
      y1 = option("king1_y", 829) or 829,
      destructionPercentage = option("king1_destroy_percent", 70) or 70,
    },

    king2 = {
      x1 = option("king2_x", 1420) or 1420,
      y1 = option("king2_y", 300) or 300,
      destructionPercentage = option("king2_destroy_percent", 70) or 70,
    },

    defenderGainMs = option("defender_gain_ms", 5) or 5,
    showTimer = option("show_timer", true),
    showKingHp = option("show_king_hp", true),
  }

  wa.assets.load{ sounds = { SOUND_MINUTE, SOUND_30 } }

  local MS_PER_FRAME = 20 -- 50 fps lockstep (1000ms / 50 = 20ms per frame)

  local initialized = false
  local matchOver = false
  local winner = nil
  local winReason = ""

  local timerMs = CONFIG.timeForAttackMs
  local timerType = CONFIG.timerType
  local attackers = CONFIG.attackers
  local defenders = CONFIG.defenders
  local defenderGainMs = CONFIG.defenderGainMs

  local kings = {}
  local kingsCount = CONFIG.kingsCount

  -- The turn's worm, and whether WA's turn clock ran this frame (PX's IsTimerActive).
  local turnWorm, lastClock = nil, nil

  local CLEAN_EDGE_FRACTION = 0.25 + 0.05
  local CLEAN_KINDS = { mine = true, oil = true, crate = true }
  local cleanerDone = false

  local function cleanable(obj)
    return obj and CLEAN_KINDS[obj.kind] == true
  end

  local function collect_edge_objects(size, x0, x1)
    local out, seen = {}, {}
    local function add(obj)
      if not cleanable(obj) then return end
      local key = obj.id
      if seen[key] then return end
      seen[key] = true
      local x = obj.x
      if x and x >= x0 and x < x1 then
        out[#out + 1] = obj
      end
    end

    if wa.world.electrical_nearby then
      local step = 1000
      for cx = x0, x1, step do
        for cy = 0, size.h, step do
          for _, obj in ipairs(wa.world.electrical_nearby(cx, cy, step, false)) do
            add(obj)
          end
        end
      end
    else
      for _, group in ipairs({ wa.mines, wa.crates, wa.oil }) do
        for _, obj in ipairs(group.all()) do add(obj) end
      end
    end
    return out
  end

  local function discard_edge_object(obj, size)
    if obj.remove then
      local ok, removed = pcall(obj.remove, obj)
      if ok and removed then return true end
    end
    local out_x = obj.x < size.w / 2 and -16 or (size.w + 16)
    return obj:warp{ x = out_x, y = obj.y }
  end

  local function clean_edge_slices()
    local size = wa.world.size()
    if not size or size.w <= 0 or size.h <= 0 then return false end

    local edge = math.floor(size.w * CLEAN_EDGE_FRACTION)
    if edge < 1 then edge = 1 end

    local cleaned = 0
    for _, zone in ipairs({ { 0, edge }, { size.w - edge, size.w } }) do
      for _, obj in ipairs(collect_edge_objects(size, zone[1], zone[2])) do
        local ok, removed = pcall(discard_edge_object, obj, size)
        if ok and removed then
          cleaned = cleaned + 1
        end
      end
    end

    if cleaned > 0 then
      wa.log(string.format("[KTK] Object cleaner cleared %d edge object(s)", cleaned))
    end
    return true
  end

  local function run_cleaner()
    if cleanerDone then return end
    local ok, result = pcall(clean_edge_slices)
    if not ok then
      cleanerDone = true
      wa.log("[KTK WARNING] Object cleaner failed: " .. tostring(result))
    elseif result then
      cleanerDone = true
    end
  end

  local function count_solid(king)
    local count = 0
    for x = king.x1, king.x2 - 1 do
      for y = king.y1, king.y2 - 1 do
        if wa.land.solid(x, y) then
          count = count + 1
        end
      end
    end
    return count
  end

  local function init_king(cfg, id)
    if not cfg then return nil end

    local king = {
      id = id,
      name = "King " .. id,
      x1 = cfg.x1,
      y1 = cfg.y1,
      x2 = cfg.x1 + CONFIG.kingWidth,
      y2 = cfg.y1 + CONFIG.kingHeight,
      destroyed = false,
      currentPercentDestroyed = 0,
    }
    local totalSolid = count_solid(king)

    king.active = totalSolid > 0
    if not king.active then
      wa.log(string.format("[KTK WARNING] King %d box (%d,%d) has 0 solid pixels! Win check disabled to prevent instant loss.", id, king.x1, king.y1))
    end

    local thresholdPercent = cfg.destructionPercentage
    king.totalArea = totalSolid
    king.currentArea = totalSolid
    king.threshold = totalSolid - totalSolid * thresholdPercent // 100
    return king
  end

  local function check_king_damage(king)
    if not king or not king.active or king.destroyed then
      return false
    end

    -- As PX: only a loss counts, so land added in the box (a Girder) never heals the king.
    local count = count_solid(king)
    if count >= king.currentArea then return false end

    king.currentArea = count
    king.currentPercentDestroyed = (king.totalArea - count) * 100 // king.totalArea

    if king.currentArea <= king.threshold then
      king.destroyed = true
      return true
    end

    return false
  end

  -- Every team of the losing colour surrenders.
  local function eliminate(losers, winning, reason)
    if matchOver then return end
    matchOver = true
    winner = winning
    winReason = reason

    wa.log(string.format("[KTK] %s: %s surrenders, %s wins", reason, COLOUR_NAME[losers], COLOUR_NAME[winning]))

    local teams = {}
    for _, w in ipairs(wa.worms.all()) do
      if w.alliance == losers then teams[w.team] = true end
    end
    for _, team in ipairs(wa.sorted(teams)) do
      wa.teams.surrender(team)
    end
  end

  local function format_time(ms)
    if ms < 0 then ms = 0 end
    local totalSeconds = math.floor(ms / 1000)
    local minutes = math.floor(totalSeconds / 60)
    local seconds = totalSeconds % 60
    return string.format("%02d:%02d", minutes, seconds)
  end

  local function tick_timer()
    local clock = turnWorm and wa.world.turn_clock()
    local running = clock ~= nil and lastClock ~= nil and clock < lastClock
    lastClock = clock
    if not running then return end

    local side = turnWorm.alliance
    if side == attackers then
      local before = timerMs
      timerMs = timerMs - MS_PER_FRAME
      if before > 60000 and timerMs <= 60000 then wa.sound.play(turnWorm, SOUND_MINUTE) end
      if before > 30000 and timerMs <= 30000 then wa.sound.play(turnWorm, SOUND_30) end

      if timerMs <= 0 then
        timerMs = 0
        eliminate(attackers, defenders, "Attack timer expired")
      end
    elseif timerType == "DefendAndCompensate" and side == defenders then
      timerMs = timerMs + defenderGainMs
    end
  end

  wa.on.turn_start(function(event) turnWorm, lastClock = event.worm, nil end)
  wa.on.turn_end(function() turnWorm, lastClock = nil, nil end)

  wa.on.frame(function()
    run_cleaner()

    if not initialized then
      initialized = true
      kings[1] = init_king(CONFIG.king1, 1)
      if kingsCount >= 2 then
        kings[2] = init_king(CONFIG.king2, 2)
      end
    end

    if matchOver then return end

    tick_timer()
    if matchOver then return end

    for i = 1, kingsCount do
      local king = kings[i]
      if check_king_damage(king) then
        eliminate(defenders, attackers, king.name .. " destroyed")
        return
      end
    end
  end)

  wa.on.hud(function()
    if not initialized then return end

    if CONFIG.showTimer then
      local timerStr = string.format("%s %s", CONFIG.timerCaption, format_time(timerMs))
      wa.hud.line(timerStr)
    end

    if CONFIG.showKingHp then
      for i = 1, kingsCount do
        local king = kings[i]
        if king then
          local statusStr
          if not king.active then
            statusStr = string.format("%s: [No solid terrain pixels found - Disabled]", king.name)
          elseif king.destroyed then
            statusStr = string.format("%s: DESTROYED (0%%)", king.name)
          else
            local healthPercent = math.max(0, 100 - king.currentPercentDestroyed)
            statusStr = string.format("%s HP: %d%%", king.name, healthPercent)
          end
          wa.hud.line(statusStr)
        end
      end
    end

    if matchOver and winner then
      wa.hud.line(string.format("=== %s WINS! (%s) ===", COLOUR_NAME[winner]:upper(), winReason))
    end
  end)
end
