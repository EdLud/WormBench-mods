-- Respawn points (features/map_respawns.lua) against a mock match:
-- per-team vs match-wide ("All") routing, avoiding CWorm::Free() via 1-HP invisible/untargetable/invulnerable
-- ghosts, turn assignment skipping ghosts, Skip Go when 0 worms are alive, and surrender cleanup.
-- From the mods root: lua tests/utilities/test_map_respawns.lua
local here = arg[0]:match("^(.*[/\\])") or ""
local root = here .. "../../utilities/"
package.path = root .. "?.lua;" .. package.path

local failed = 0
local function check(name, ok, detail)
  if ok then return end
  failed = failed + 1
  print("  FAIL " .. name .. (detail ~= nil and ("   [" .. tostring(detail) .. "]") or ""))
end

local GROUND = 500
local WATER = 900
local worms, objects, on, surrendered, logs, sounds, actors, explosions, frame_no, holes, cpu_levels, cpu_held, clock_ms, retreat_ms

local function hole_at(x)
  for _, h in ipairs(holes) do if x >= h[1] and x <= h[2] then return true end end
  return false
end
local function solid(x, y) return y >= GROUND and not hole_at(x) end

local function new_worm(id, team, alliance, x, hp, name)
  local w = {
    id = id, team = team, alliance = alliance,
    hp = hp or 100, x = x, y = GROUND - 8, vx = 0, vy = 0,
    facing = 1, state = "standing",
    visible = true, camera = nil, selectable = true,
    collision_mask = 0x400003, gravity = 1, wind = 1,
    turn = false, taken = false, name = name or ("W" .. id),
    cured = 0, committed = 0, skipped = 0, equipped = nil,
  }
  function w:fits(px, py)
    for cx = px - 4, px + 4 do
      for cy = py - 8, py + 7 do
        if solid(cx, cy) then return false end
      end
    end
    return true
  end
  function w:heal(n, opts)
    if self.hp <= 0 and not (opts and opts.from_zero) then return self.hp end
    self.hp = self.hp + n
    return self.hp
  end
  function w:reduce_health(n)
    if self.hp - n < 1 then return false end
    self.hp = self.hp - n
    return true
  end
  function w:cure() self.cured = self.cured + 1; return true end
  function w:commit_health() self.committed = self.committed + 1; return true end
  function w:release(vx, vy) self.taken = false; self.vx = vx; self.vy = vy; return true end
  function w:warp(spec)
    self.x = spec.x or self.x
    self.y = spec.y or self.y
    self.vx = spec.vx or 0
    self.vy = spec.vy or 0
    if spec.facing then self.facing = spec.facing end
    return true
  end
  function w:set_state(s) self.state = s end
  function w:clear_keys() self.keys_cleared = true end
  function w:equip(id_str)
    self.equipped = id_str
    return -1
  end
  function w:input(spec)
    if spec.fire == "press" and self.state == "standing"
      and (self.equipped == "stock.skip_go" or self.equipped == "px.skip_go_surrender") then
      self.skipped = self.skipped + 1
    end
  end
  worms[#worms + 1] = w
  return w
end

local function respawn_point(name, team, x1, x2, delay, health, facing)
  return {
    type = "core.respawn_point", name = name, x = (x1 + x2) // 2, y = GROUND - 40,
    params = {
      size = { x1 = x1, y1 = GROUND - 80, x2 = x2, y2 = GROUND },
      team = team or "All",
      facing = facing or "right",
      delay = delay ~= nil and delay or 1,
      health = health or 0,
    },
  }
end

wa = {
  msg = { FRAME_FINISH = 0x10, JUMP = 0x24, JUMP_UP = 0x25, FIRE_WEAPON = 0x26, RELEASE_WEAPON = 0x27 },
  log = function(text) logs[#logs + 1] = text end,
  random = function(a, b) return a end,
  sound = { play = function(target, id) sounds[#sounds + 1] = { target = target, id = id } end },
  actors = {
    spawn = function(spec)
      local a = {
        x = spec.x, y = spec.y, vx = spec.vx or 0, vy = spec.vy or 0,
        facing = spec.facing or 1, sprite = spec.sprite, body = spec.body,
        gravity = spec.gravity, alive = true, cur_frame = 0, on = spec.on,
      }
      function a:frame(f) self.cur_frame = f end
      function a:on_feet() return self.y >= GROUND - 8 end
      function a:in_water() return self.y >= WATER end
      function a:warp(s) self.x = s.x or self.x; self.y = s.y or self.y; self.vx = s.vx or 0; self.vy = s.vy or 0 end
      function a:gfx(g) self.gfx_spec = g end
      function a:remove() self.alive = false end
      actors[#actors + 1] = a
      return a
    end,
  },
  map = { objects = function(kind) return objects[kind] or {} end },
  worms = { all = function() return worms end },
  teams = { surrendered = function(team) return surrendered[team] end },
  cpu = {
    level = function(team) return cpu_levels[team] end,
    hold = function(team, mode) cpu_held[team] = mode end,
  },
  world = {
    water = function() return WATER end,
    frame = function() return frame_no end,
    turn_clock = function() return clock_ms end,
    set_turn_clock = function(ms) clock_ms = ms end,
    retreat = function() return retreat_ms end,
    set_retreat = function(ms) retreat_ms = ms end,
    explode = function(spec) explosions[#explosions + 1] = spec end,
  },
  land = { column = function(x, y0, y1)
    if y1 < GROUND or hole_at(x) then return {} end
    return { math.max(y0, GROUND), y1 }
  end },
  on = setmetatable({}, {
    __index = function(_, name)
      return function(fn, opts)
        on[name] = on[name] or {}
        if name == "worm_message" and opts and opts.msgs then
          local set = {}
          for _, m in ipairs(opts.msgs) do set[m] = true end
          on[name][#on[name] + 1] = { fn = fn, msgs = set }
        else
          on[name][#on[name] + 1] = fn
        end
      end
    end,
  }),
}

local function reset()
  worms, objects, on, surrendered, logs, sounds, actors, explosions, holes = {}, {}, {}, {}, {}, {}, {}, {}, {}
  cpu_levels, cpu_held = {}, {}
  frame_no = 1
  clock_ms, retreat_ms = 45000, 0
end

local function install(ctx)
  package.loaded["features/respawn_points"] = nil
  local entry = dofile(root .. "features/map_respawns.lua")
  local keys = {}
  for k in pairs(entry) do keys[#keys + 1] = tostring(k) end
  check("map_respawns returns only install", #keys == 1 and keys[1] == "install" and type(entry.install) == "function",
    table.concat(keys, ","))
  return entry.install(ctx or {})
end

local function emit(name, ...)
  if name == "worm_message" then
    local w, msg = ...
    msg = msg or wa.msg.FRAME_FINISH
    for _, entry in ipairs(on[name] or {}) do
      if type(entry) == "table" then
        if entry.msgs[msg] then
          local r = entry.fn(w, msg)
          if r == "eat" then return "eat" end
        end
      else
        local r = entry(w, msg)
        if r == "eat" then return "eat" end
      end
    end
    return nil
  end
  for _, fn in ipairs(on[name] or {}) do
    local r = fn(...)
    if r == "eat" then return "eat" end
  end
end

local function start_turn(w)
  clock_ms, retreat_ms = 45000, 0
  for _, o in ipairs(worms) do o.turn = (o == w) end
  emit("turn_start", { worm = w })
end

local function end_turn()
  for _, o in ipairs(worms) do o.turn = false end
  emit("turn_end", {})
end

local function step_frame()
  frame_no = frame_no + 1
  for _, a in ipairs(actors) do
    if a.alive and a.on and a.on.frame then a.on.frame(a, { in_water = a:in_water() }) end
  end
  for _, w in ipairs(worms) do emit("worm_message", w) end
  emit("frame")
end

-- 1. Team routing: Red (0) and Green (2) share "All", Blue (1) uses its own "Blue" point.
reset()
objects["core.respawn_point"] = {
  respawn_point("General", "All", 200, 320, 1, 0, "right"),
  respawn_point("BlueBase", "Blue", 1200, 1320, 0, 75, "left"),
}
local r1 = new_worm(17, 1, 0, 100, 120, "Red1")
local r2 = new_worm(18, 1, 0, 140, 100, "Red2")
local b1 = new_worm(33, 2, 1, 1500, 100, "Blue1")
local g1 = new_worm(49, 3, 2, 900, 100, "Green1")
local st = install()

start_turn(r1) -- first turn records origins
end_turn()

-- Fatal blast on Red1 -> intercepted in pre, becomes 1 HP ghost, never freed.
local res = emit("hurt", { worm = r1, phase = "pre", kind = "blast", expected = 120 })
check("fatal blast eaten in pre", res == "eat")
check("ghost at 1 HP", r1.hp == 1)
check("ghost invisible", r1.visible == false)
check("ghost camera off", r1.camera == false)
check("ghost not selectable", r1.selectable == false)
check("ghost collision_mask 0", r1.collision_mask == 0)
check("ghost parked off-map", r1.x == -1000 and r1.y == -1000)
check("wdie physics actor spawned on non-water death", #actors == 1 and actors[1].sprite == false and actors[1].gravity == 1)
for _ = 1, 86 do step_frame() end
check("wdie finished and exploded at y+10 with damage 30", #explosions == 1 and explosions[1].damage == 30 and explosions[1].id == 100 and actors[1].alive == false)

-- Invulnerable while ghosted.
check("ghost eats further hits", emit("hurt", { worm = r1, phase = "pre", kind = "blast", expected = 50 }) == "eat")
check("ghost HP stays 1", r1.hp == 1)

-- Firing and jumping are eaten for ghosted worms, untouched for living worms.
for _, msg_name in ipairs({ "FIRE_WEAPON", "RELEASE_WEAPON", "JUMP", "JUMP_UP" }) do
  check("ghost eats " .. msg_name, emit("worm_message", r1, wa.msg[msg_name]) == "eat")
  check("living allows " .. msg_name, emit("worm_message", r2, wa.msg[msg_name]) == nil)
end

-- Water interception on Blue1 (delay = 0, health = 75, facing = left).
b1.y = WATER - 1; b1.vy = 4
step_frame()
check("water ghosted Blue1", st.ghosts[b1.id] ~= nil and b1.hp == 1 and b1.visible == false)
check("water played Splash sound (57)", sounds[#sounds] and sounds[#sounds].id == 57)

-- Fall damage (direct 0 HP, no wa.on.hurt) on Green1 -> caught on FRAME_FINISH even if worms.all skips 0 HP.
g1.hp = 0
step_frame()
check("fall damage ghosted Green1", st.ghosts[g1.id] ~= nil and g1.hp == 1 and g1.visible == false)

-- Blue's turn: delay=0 -> Blue1 returns immediately at BlueBase (1200..1320) with 75 HP, facing left.
start_turn(b1)
check("Blue1 returned on delay 0", st.ghosts[b1.id] == nil)
check("respawn played Teleport sound (67)", sounds[#sounds] and sounds[#sounds].id == 67)
check("Blue1 at BlueBase", b1.x >= 1200 and b1.x <= 1320)
check("Blue1 custom health 75", b1.hp == 75)
check("Blue1 facing left", b1.facing == -1)
check("Blue1 visible & selectable", b1.visible == true and b1.selectable == true and b1.camera == nil)
check("Blue1 did not end turn", clock_ms > 0)
end_turn()

-- Green's turn: 0 living worms (Green1 has delay=1 -> ticks to 0) -> turn clock zeroed.
cpu_levels[3] = 3
start_turn(g1)
check("Green1 still ghosted during delay", st.ghosts[g1.id] ~= nil)
check("Green turn clock zeroed", clock_ms == 0)
check("Green CPU held", cpu_held[3] == true)
end_turn()

-- Red's turn: Red2 is alive (selectable=true), Red1 ticks delay 1 -> 0.
start_turn(r2)
check("Red1 waits out delay=1", st.ghosts[r1.id] ~= nil)
check("Red2 plays normally", clock_ms > 0)
end_turn()

-- Next Green turn: Green1 returns at General ("All", 200..320) with starting HP 100.
start_turn(g1)
check("Green1 returned at General", st.ghosts[g1.id] == nil and g1.x >= 200 and g1.x <= 320 and g1.hp == 100)
end_turn()

-- Next Red turn: Red1 returns at General ("All", 200..320) with starting HP 120.
start_turn(r2)
check("Red1 returned at General with original HP", st.ghosts[r1.id] == nil and r1.x >= 200 and r1.x <= 320 and r1.hp == 120)
end_turn()

-- 2. Partial-team map: only Blue has a respawn point (no "All") -> Red is unmanaged and not ghosted.
reset()
objects["core.respawn_point"] = {
  respawn_point("BlueOnly", "Blue", 600, 720, 1, 0, "right"),
}
local nr = new_worm(17, 1, 0, 100, 50, "NoRespawnRed")
local nb = new_worm(33, 2, 1, 800, 50, "RespawnBlue")
local st2 = install()
local rp2 = require("features/respawn_points")
start_turn(nr); end_turn()
check("manages returns false for unmanaged Red", rp2.manages(nr) == false)
check("manages returns true for managed Blue", rp2.manages(nb) == true)
check("is_ghost false before death", rp2.is_ghost(nb) == false)
check("unmanaged Red blast not eaten", emit("hurt", { worm = nr, phase = "pre", kind = "blast", expected = 50 }) == nil)
check("unmanaged Red not ghosted", st2.ghosts[nr.id] == nil)
check("managed Blue blast eaten", emit("hurt", { worm = nb, phase = "pre", kind = "blast", expected = 50 }) == "eat")
check("managed Blue ghosted", st2.ghosts[nb.id] ~= nil and rp2.is_ghost(nb) == true)

-- 2b. Direct hit (worm:hit-style amount with expected = nil) is eaten in pre without dropping HP to 0.
reset()
objects["core.respawn_point"] = {
  respawn_point("All", "All", 300, 420, 1, 0, "right"),
}
local d1 = new_worm(17, 1, 0, 100, 50, "DirectVictim")
local st2b = install()
local rp2b = require("features/respawn_points")
start_turn(d1); end_turn()
check("fatal direct hit eaten in pre", emit("hurt", { worm = d1, phase = "pre", kind = "direct", amount = 50 }) == "eat")
check("direct hit ghosted at 1 HP", st2b.ghosts[d1.id] ~= nil and rp2b.is_ghost(d1) == true and d1.hp == 1)

-- 3. Active worm dying mid-turn:
--    a) drowning takes the turn immediately;
--    b) non-water death keeps keys cleared and clock > 0 until wdie finishes and explodes;
--    c) surrendered team releases its ghosts.
reset()
objects["core.respawn_point"] = {
  respawn_point("All", "All", 300, 420, 2, 0, "right"),
}
local a1 = new_worm(17, 1, 0, 100, 40, "Active1")
local st3 = install()
start_turn(a1)
a1.state = "falling"; a1.y = WATER - 1; a1.vy = 5
step_frame()
check("active drowning worm ghosted mid-turn", st3.ghosts[a1.id] ~= nil)
check("active drowning worm takes the turn", clock_ms == 0)
step_frame()
check("active drowning worm calmed to standing next frame", a1.state == "standing")
end_turn()

surrendered[1] = true
step_frame()
check("surrendered team releases ghost", st3.ghosts[a1.id] == nil and a1.selectable == true and a1.visible == true)

-- 3b. Active worm non-water death holds the turn until wdie finishes.
reset()
objects["core.respawn_point"] = {
  respawn_point("All", "All", 300, 420, 2, 0, "right"),
}
local a2 = new_worm(18, 1, 0, 100, 40, "ActiveLand")
local st3b = install()
cpu_levels[1] = 3
start_turn(a2)
a2.keys_cleared = false
check("active direct hit eaten in pre", emit("hurt", { worm = a2, phase = "pre", kind = "direct", amount = 40 }) == "eat")
check("active land victim ghosted", st3b.ghosts[a2.id] ~= nil)
check("active land victim keys cleared immediately", a2.keys_cleared == true)
check("active land victim CPU held immediately", cpu_held[1] == true)
check("active land victim waits for wdie before ending turn", clock_ms > 0)
a2.keys_cleared = false
step_frame()
check("active land victim keeps keys cleared during wdie", a2.keys_cleared == true)
check("turn clock still > 0 during wdie", clock_ms > 0)
for _ = 1, 86 do step_frame() end
check("wdie exploded before ending turn", #explosions == 1 and explosions[1].damage == 30)
check("turn clock zeroed once wdie finished", clock_ms == 0)

-- 4a. Engine parity: sprite=false shape="worm" can return on_feet() == false on flat ground;
--     ev.land still lands immediately and finishes wdie in 86 frames (not 150 + 86).
reset()
objects["core.respawn_point"] = {
  respawn_point("All", "All", 300, 420, 2, 0, "right"),
}
local l1 = new_worm(19, 1, 0, 100, 40, "LandEvVictim")
install()
start_turn(l1); end_turn()
check("4a fatal direct hit eaten", emit("hurt", { worm = l1, phase = "pre", kind = "direct", amount = 40 }) == "eat")
local a_ev = actors[1]
a_ev.on_feet = function() return false end
a_ev.on.frame(a_ev, { in_water = false, land = true })
for _ = 1, 85 do a_ev.on.frame(a_ev, { in_water = false, land = false }) end
check("4a wdie finishes in 86 frames via ev.land", #explosions == 1 and a_ev.alive == false)

-- 4b. Without ev.land or on_feet(), a stationary actor (vy == 0, unchanged y) lands by tick 2
--     and finishes wdie in 87 frames instead of freezing for 150 frames.
reset()
objects["core.respawn_point"] = {
  respawn_point("All", "All", 300, 420, 2, 0, "right"),
}
local l2 = new_worm(20, 1, 0, 100, 40, "RestingVictim")
install()
start_turn(l2); end_turn()
check("4b fatal direct hit eaten", emit("hurt", { worm = l2, phase = "pre", kind = "direct", amount = 40 }) == "eat")
local a_rest = actors[1]
a_rest.on_feet = function() return false end
a_rest.vy = 0
for _ = 1, 87 do a_rest.on.frame(a_rest, { in_water = false, land = false }) end
check("4b wdie lands by tick 2 and finishes in 87 frames", #explosions == 1 and a_rest.alive == false)

if failed > 0 then
  print("map respawns: " .. failed .. " failed")
  os.exit(1)
end
print("map respawns: ok")
