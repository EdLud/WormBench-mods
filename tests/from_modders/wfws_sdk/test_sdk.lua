-- Plain Lua harness for wfws.sdk. Run from anywhere:
--   lua tests/from_modders/wfws_sdk/test_sdk.lua
-- Covers what wfws.sdk 1.5.0 fixed over the files as sent: a beam passes
-- actors nothing can hit, a shot's fuse is read once WA's weapon table exists,
-- and a strike whose drops are blocked still ends.
local HERE = arg[0]:match("^(.*[/\\])") or ""
local ROOT = HERE .. "../../../"

local frame = 0
local worms, actors, hooks = {}, {}, {}
local spawned = {}
local solid_at = function() return false end
local records = {}
local pool_full = 0

local function on(name)
  return function(fn) hooks[name] = hooks[name] or {}; table.insert(hooks[name], fn) end
end
local brush = setmetatable({}, { __index = function() return function() end end })

local function actor(spec)
  local a = { id = 100 + #spawned, kind = "actor", alive = true, visible = true, gravity = spec.gravity,
    x = spec.x or 0, y = spec.y or 0, vx = spec.vx or 0, vy = spec.vy or 0, facing = 1, spec = spec, hits = 0 }
  function a:hit() self.hits = self.hits + 1; return true end
  function a:fits() return true end
  function a:on_feet() return false end
  function a:gfx() end
  function a:look() end
  function a:frame(i) self.shown = i end
  function a:sleep() end
  function a:explode() end
  function a:collision_ignore() return true end
  function a:warp(t) for k, v in pairs(t) do self[k] = v end; return true end
  function a:remove() self.alive = false end
  spawned[#spawned + 1] = a
  return a
end

wa = {
  depth = { FRONT = 0x10000, EFFECTS = 0xC0000, WORMS = 0xD0000, OBJECTS = 0xE0000, BEHIND_TERRAIN = 0x190000 },
  msg = { FRAME_FINISH = 5 },
  random = function(lo) return lo or 0 end,
  sorted = function(t) local k = {}; for i in pairs(t) do k[#k + 1] = i end; table.sort(k); return k end,
  log = function() end,
  math = { sin = math.sin, cos = math.cos, atan = function(y, x) return math.atan(y, x or 1) end },
  on = setmetatable({}, { __index = function(_, k) return on(k) end }),
  sound = { play = function() end },
  draw = setmetatable({ brush = function() return brush end }, { __index = function() return function() end end }),
  world = {
    frame = function() return frame end,
    size = function() return { w = 2000, h = 1000 } end,
    water = function() return 900 end,
    keys = function() return {} end,
    collides = function() return false, nil end,
    trace = function() return nil end,
    explode = function() end,
  },
  land = { solid = function(x, y) return solid_at(x, y) end, trace = function() return nil end },
  worms = { all = function() return worms end },
  actors = { all = function() return actors end, spawn = actor },
  crates = { all = function() return {} end },
  oil = { all = function() return {} end },
  mines = {
    all = function() return {} end,
    spawn = function(t)
      if pool_full > 0 then pool_full = pool_full - 1; error("mines.spawn: WA's object pool is full") end
      return { id = 900, x = t.x, y = t.y }
    end,
  },
  weapons = {
    data = function(id) return records[id] or error("no weapon table yet") end,
  },
}
package.preload["wf-lib/holds"] = function() return setmetatable({}, { __index = function() return {} end }) end
for _, name in ipairs{ "swing", "trail", "sprite_builder", "firing", "airstrike", "actor", "scripts" } do
  package.preload["wf-lib/wfws_" .. name] = function()
    return dofile(ROOT .. "from_modders/wfws_sdk/lib/wfws_" .. name .. ".lua")
  end
end

local function worm(id, x, y)
  return { id = id, kind = "worm", hp = 100, x = x, y = y, vx = 0, vy = 0, facing = 1, aim = 0.5, turn = true,
    alliance = 0, team = 1, weapon = "t.w", state = "aim", visible = true, hit = function() end,
    ammo = function() return 1 end }
end
local shooter = worm(1, 0, 0)
worms = { shooter }

-- A beam and the actors along it. A bodyless actor's `hit_by` reads back as a
-- table with every key false (the engine's `collision_table`).
do
  local firing = require("wf-lib/wfws_firing")
  local driver = actor{ x = 100, y = 0 }
  driver.hit_by = { worms = false, missiles = false, bullets = false, blasts = false }
  local target = actor{ x = 150, y = 0 }
  target.hit_by = { worms = false, missiles = false, bullets = true, blasts = false }
  local open = actor{ x = 200, y = 0 }
  open.hit_by = "all"
  actors = { driver, target, open }
  local struck = {}
  firing.beam({ worm = shooter, x = 0, y = 0, vx = 1, vy = 0, weapon = "t.beam" }, {
    range = 300, width = 10, hold = 2, hits = "corridor", path = "straight",
    on_hit = function(body) struck[#struck + 1] = body.id end,
  })
  assert(driver.hits == 0, "an actor without a body was hit")
  assert(target.hits == 1 and open.hits == 1, "actors a bullet hits are hit once")
  assert(#struck == 2, "on_hit ran for " .. #struck .. " actors")
  actors = {}
end

-- `play_to_completion`: the record is there only once the round runs, never
-- while the weapon installs.
do
  local sb = require("wf-lib/wfws_sprite_builder")
  hooks.missile_frame = {}
  sb.flight({ id = "t.w" }, { weapon = "t.w", sheet = "a.png", anim = "none", cyclical = 10, play_to_completion = true })
  records["t.w"] = { missile = { fuse = 1000, countdown = 0 } }
  local shown = {}
  for i = 1, 50 do
    frame = frame + 1
    for _, phase in ipairs{ "pre", "post" } do
      for _, fn in ipairs(hooks.missile_frame) do
        fn{ id = 7, weapon = "t.w", phase = phase, x = i, y = 0, vx = 1, vy = 0, sprite = 0 }
      end
    end
    shown[i] = spawned[#spawned].shown
  end
  assert(shown[2] == 0, "the sheet starts at its first frame, got " .. tostring(shown[2]))
  assert(shown[26] == 5, "halfway through the fuse it is halfway, got " .. tostring(shown[26]))
  assert(shown[50] == 9, "it ends on its last frame, got " .. tostring(shown[50]))
end

-- A click strike of four mines: one drop is inside land, one finds the pool
-- full and waits. It ends after the retry, with three mines out.
do
  local air = require("wf-lib/wfws_airstrike")
  local done, mines = 0, 0
  local real = wa.mines.spawn
  wa.mines.spawn = function(t) local m = real(t); mines = mines + 1; return m end
  air.install({ id = "t.strike" }, {
    entry = { mode = "payload", spawn_at = "cursor" },
    plane = { enabled = false },
    release = { count = 4, frames_between = 0, pattern = "offsets", offsets = { 0, 50, 100, 150 } },
    payload = { kind = "mine", mine = {} },
    effects = { on_done = function() done = done + 1 end },
  })
  local first = true
  solid_at = function(x) return x == 550 end
  pool_full = 1
  local s = air.strike({ worm = shooter, x = 500, y = 100, weapon = "t.strike" }, "t.strike")
  assert(s, "the strike started")
  for _ = 1, 20 do
    frame = frame + 1
    if s.done then break end
    s.hull.spec.on(s.hull)
  end
  assert(s.done and done == 1, "the strike ended")
  assert(mines == 3, "three mines, got " .. mines)
  solid_at = function() return false end
end

-- Every actor preset spawns, runs its frames and dies without an error.
do
  local act = require("wf-lib/wfws_actor")
  for _, name in ipairs{ "sentry", "walker", "drone", "mine_deployable", "prop", "missile", "grenade", "mine",
    "burning_sheep", "dud_mine" } do
    local a = act.spawn({ preset = name, sprite = "a.png", art = { states = { idle = "b.png" } } },
      { worm = shooter, x = 10, y = 10 })
    assert(a, name)
    local events = a.spec.on
    for _ = 1, 200 do
      frame = frame + 1
      if a.alive then events.frame(a, {}) end
    end
    if a.alive and events.contact then events.contact(a, { nx = 1, ny = 0, vx = 1, vy = 0, first = true, other = "land" }) end
    if a.alive then events.hit(a, { kind = "blast", damage = 500, x = 0, y = 0, vx = 1, vy = -1, team = -1 }) end
    for _, fn in ipairs(hooks.draw or {}) do fn() end
  end
end

print("wfws.sdk: OK")
