-- Capture the Flag: bring a flag home to your base. The map places the flags (px.flag) and the bases
-- (px.flag_base); lib/ctf.lua holds the rules. A team's flag plays by Project X's CTF, the neutral
-- flag by wkFOW's.

return function(ctx)
  local ctf = require("lib/ctf")
  local function option(key, fallback)
    local value = ctx and ctx.option and ctx.option(key)
    if value == nil then return fallback end
    return value
  end
  local no_rope = option("no_rope", true)
  local light_radius = option("flag_light", 60)
  local show_status = option("show_status", true)

  local flag_objects = wa.map.objects("px.flag")
  local base_objects = wa.map.objects("px.flag_base")
  if not ctf.install(flag_objects, base_objects) then
    wa.log("Capture the Flag: the map places no flag, so there's nothing to capture")
    return
  end

  local NAME = ctf.NAME
  local lines = {} -- who lost and why
  local turn_worm = nil
  local placed = false

  -- Messages: the banner every player sees, the sound at the worm (or the flag).
  local function sound_at(f, worm, path)
    if worm then
      wa.sound.play(worm, path)
    elseif not pcall(wa.sound.play, { x = f.x, y = f.y }, path) and turn_worm then
      wa.sound.play(turn_worm, path)
    end
  end

  local function banner(text)
    pcall(wa.hud.message_top, text, { to = "all" })
  end

  ctf.on(function(kind, info)
    local f, w = info.flag, info.worm
    local flag = ctf.flag_name(f)
    if kind == "taken" then
      sound_at(f, w, ctf.SOUND_TAKEN)
      banner(string.format("%s has %s", NAME[w.alliance], flag))
    elseif kind == "home" then
      sound_at(f, w, ctf.SOUND_RETURNED)
      local text = info.why == "returned" and "%s is back home" or "%s went home"
      banner(string.format(text, flag:sub(1, 1):upper() .. flag:sub(2)))
    elseif kind == "dropped" then
      banner(string.format("%s was dropped", flag:sub(1, 1):upper() .. flag:sub(2)))
    elseif kind == "captured" then
      local line = string.format("%s loses: %s captured its flag", NAME[info.loser], NAME[w.alliance])
      lines[#lines + 1] = line
      wa.log("Capture the Flag: " .. line)
      banner(string.format("%s captures %s", NAME[w.alliance], flag))
    elseif kind == "won" then
      local line = string.format("%s wins: it brought the flag home", NAME[info.winner])
      lines[#lines + 1] = line
      wa.log("Capture the Flag: " .. line)
      banner(line)
    end
  end)

  -- What the map can't play: colours without a base, and sides no team plays.
  local function check_sides()
    local playing = {}
    for _, w in ipairs(wa.worms.all()) do playing[w.alliance] = true end
    local has_base = {}
    for _, b in ipairs(ctf.bases()) do
      has_base[b.team] = true
      if not playing[b.team] then
        wa.log(string.format("Capture the Flag: no %s team plays, so %s's base is empty", NAME[b.team], b.name))
      end
    end
    for _, f in ipairs(ctf.flags()) do
      if f.team ~= nil and not playing[f.team] then
        wa.log(string.format("Capture the Flag: no %s team plays, so its flag %s has no defenders", NAME[f.team], f.name))
      end
    end
    for _, a in ipairs(wa.sorted(playing)) do
      if not has_base[a] then
        wa.log(string.format("Capture the Flag: %s has no base on this map, so it can't score", NAME[a]))
      end
    end
  end

  wa.on.turn_start(function(event)
    turn_worm = event.worm
    if not placed then
      placed = true
      ctf.settle()
      check_sides()
    end
  end)
  wa.on.turn_end(function() turn_worm = nil end)

  wa.on.frame(function()
    if not placed then return end
    ctf.frame(turn_worm)
  end)

  -- A worm carrying a flag can't fire the Ninja Rope (Project X's CTF).
  if no_rope then
    wa.on.worm_message(function(worm, msg)
      if worm.weapon == "stock.ninja_rope" and ctf.carried_by(worm) then
        pcall(wa.hud.message_top, "You can't use the Ninja Rope while you carry a flag", { to = "active" })
        return "eat"
      end
    end, { msgs = { wa.msg.FIRE_WEAPON } })
  end

  -- Every flag shows through the fog, and so does its carrier (wkFOW's flag light).
  if light_radius > 0 and wa.fog and wa.fog.light then
    local lights = {}
    wa.on.frame(function()
      if not placed then return end
      for _, f in ipairs(ctf.flags()) do
        local l = lights[f.index]
        if f.state == "gone" then
          if l then
            l.handle:remove()
            lights[f.index] = nil
          end
        elseif not l then
          lights[f.index] = { handle = wa.fog.light({ x = f.x, y = f.y - 20, circle = light_radius,
            seen_by = "everyone", discover = false }), x = f.x, y = f.y }
        elseif l.x ~= f.x or l.y ~= f.y then
          l.handle:move(f.x, f.y - 20)
          l.x, l.y = f.x, f.y
        end
      end
    end)
  end

  local STATE = { home = "at home", away = "dropped" }

  wa.on.hud(function()
    if not placed then return end
    if show_status then
      local names
      for _, f in ipairs(ctf.flags()) do
        if f.state ~= "gone" then
          local where = STATE[f.state]
          if f.state == "carried" then
            if not names then
              names = {}
              for _, w in ipairs(wa.worms.all()) do names[w.id] = w end
            end
            local w = names[f.carrier]
            where = w and ("carried by " .. tostring(w.name or NAME[w.alliance])) or "carried"
          end
          local flag = f.team == nil and "Flag" or (NAME[f.team] .. " flag")
          wa.hud.line(string.format("%s: %s", flag, where))
        end
      end
    end
    for _, line in ipairs(lines) do wa.hud.line(line) end
  end)
end
