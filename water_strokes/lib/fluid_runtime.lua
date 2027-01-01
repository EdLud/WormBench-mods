-- Shared singleton bootstrap for Water Strokes (WormForge 1.1.0).
-- Because WormBench shares one require cache per bundle, water.strokes,
-- water.strokes.hose, water.strokes.balloon, water.strokes.air_strike, and
-- water.strokes.drink_water all share one fluid_grid instance even if only a
-- weapon is placed on a profile without the add-on enabled.

local fluid_grid = require("lib/fluid_grid")
local basin_finder = require("lib/basin_finder")
local water_physics = require("lib/water_physics")
local fluid_projectiles = require("lib/fluid_projectiles")
local water_theme = require("lib/water_theme")
local water_render = require("lib/water_render")
local land_watcher = require("lib/land_watcher")
local shapes = require("wf-lib/map_shapes")

local M = {}

local state = nil

function M.ensure_installed(opts)
  opts = opts or {}
  if state then
    if opts.zones then
      for i = 1, #opts.zones do
        state.pending_zones[#state.pending_zones + 1] = opts.zones[i]
      end
    end
    if opts.auto_fill and opts.auto_fill ~= "off" then
      state.auto_fill = opts.auto_fill
    end
    if opts.drain_speed then
      state.drain_speed = opts.drain_speed
      if state.grid then
        state.grid.max_active_cells = (opts.drain_speed == "fast") and 2000 or 1200
        state.grid.relax_sweeps = (opts.drain_speed == "fast") and 3 or 2
      end
    end
    return state
  end

  water_render.load_art()

  state = {
    grid = nil,
    physics = nil,
    projectiles = nil,
    renderer = nil,
    watcher = nil,
    initialized = false,
    pending_zones = opts.zones or {},
    auto_fill = opts.auto_fill or "off",
    drain_speed = opts.drain_speed or "normal",
    _last_sea_splash = -10,
  }

  local function init_world()
    if state.initialized then return end
    local sz = wa.world.size()
    if not sz or not sz.w or sz.w <= 0 or not sz.h or sz.h <= 0 then return end
    state.initialized = true

    local sea_y = wa.world.water() or sz.h
    local is_cavern = (wa.world.cavern and wa.world.cavern()) or false
    local theme = water_theme.resolve()
    local grid = fluid_grid.new(sz.w, sz.h, sea_y, { drain_speed = state.drain_speed, cavern = is_cavern })
    local physics = water_physics.new(grid)
    local projectiles = fluid_projectiles.new(grid, physics)
    local renderer = water_render.new(grid, physics, projectiles, theme)
    local watcher = land_watcher.new(grid, physics)

    state.theme = theme
    state.grid = grid
    state.physics = physics
    state.projectiles = projectiles
    state.renderer = renderer
    state.watcher = watcher

    -- Publish lightweight cross-bundle query hook (e.g. for px.swim_suit).
    wa._wf_water = {
      muffle = function(x, y, power)
        return state.physics:muffle(x, y, power)
      end,
      sample = function(x, y)
        if not state or not state.grid then return false end
        return state.grid:sample(x, y)
      end,
      deposit = function(x, y, volume, nx, ny)
        if not state or not state.grid then return false end
        local dir_x = nx or 0
        local dir_y = ny or -1
        if dir_x == 0 and dir_y == 0 then dir_y = -1 end
        local g = state.grid
        local cx = math.floor(x / g.CELL)
        local cy = math.floor(y / g.CELL)
        if g:ensure_solid(cx, cy) ~= 0 then
          for _, dist in ipairs({ 2, 5, 8 }) do
            local tcx = math.floor((x + dir_x * dist) / g.CELL)
            local tcy = math.floor((y + dir_y * dist) / g.CELL)
            if g:ensure_solid(tcx, tcy) == 0 then
              cx, cy = tcx, tcy
              break
            end
          end
        end
        g:deposit_near(cx, cy, volume)
        if state.watcher then state.watcher:mark_dirty() end
        return true
      end,
      splash = function(x, y, strength, scale)
        if not state or not state.physics then return false end
        state.physics:push_splash(x, y, strength or 18, scale or 1.25)
        return true
      end,
      theme = theme,
      worm_enter_depth = 13,
      min_pool_depth = 22,
      worm_swim_depth = 2,
      min_swim_pool = 16,
    }

    local need_full_scan = (#state.pending_zones > 0) or (state.auto_fill ~= "off")
    if need_full_scan then
      grid:scan_all_solid()
    end

    -- Rasterize map-placed water zone objects.
    for i = 1, #state.pending_zones do
      local o = state.pending_zones[i]
      local s = shapes.of(o, "rectangle")
      local dynamic = (o.params.dynamic ~= false)
      grid:fill_shape(shapes, s, dynamic)
    end
    state.pending_zones = {}

    -- Worm-safe automatic basin filling (runs after worms are placed).
    -- Geometry rebuild is deferred to water_render:draw()'s budgeted
    -- on-screen-first pass so mega-maps never trip turn_start's step budget.
    if state.auto_fill ~= "off" then
      local worms = wa.worms.all()
      local filled_basins, filled_cells = basin_finder.auto_fill(grid, worms, state.auto_fill, wa.random)
      wa.log(string.format("water_strokes: auto_fill=%s filled %d basin(s) (%d cells)", state.auto_fill, filled_basins, filled_cells))
    end

    watcher:sync_probes(true)
  end

  state.init_world = init_world

  wa.on.turn_start(function()
    if not state.initialized then
      init_world()
    end
  end)

  wa.on.turn_end(function()
    if state.physics then
      state.physics:on_turn_end()
    end
  end)

  -- Detect hitscan firing & girder placement via worm messages (1.1.0).
  if wa.on.worm_message and wa.msg then
    local fire_msgs = {}
    if wa.msg.FIRE_WEAPON then fire_msgs[#fire_msgs + 1] = wa.msg.FIRE_WEAPON end
    if wa.msg.RELEASE_WEAPON then fire_msgs[#fire_msgs + 1] = wa.msg.RELEASE_WEAPON end
    if wa.msg.WEAPON_RELEASED then fire_msgs[#fire_msgs + 1] = wa.msg.WEAPON_RELEASED end
    if #fire_msgs > 0 then
      wa.on.worm_message(function(worm)
        if state.watcher then
          state.watcher:on_worm_fire(worm)
        end
      end, { msgs = fire_msgs })
    end
  end

  if wa.on.oil_explode then
    wa.on.oil_explode(function(ev)
      if state.watcher then
        state.watcher:on_oil_explode(ev)
      end
    end)
  end

  if wa.on.arrow_land then
    wa.on.arrow_land(function(ev)
      if state.watcher then
        state.watcher:on_arrow_land(ev)
      end
    end)
  end

  wa.on.body_move(function(body)
    if not state.physics then return end
    state.physics:on_body_move(body)
  end, { kinds = { "worm", "mine", "crate", "oil", "grave", "missile", "arrow" } })

  wa.on.frame(function()
    if not state.initialized then return end
    local frame = wa.world.frame()
    local sea_y = wa.world.water()
    if state.watcher then
      state.watcher:step_frame()
    end
    state.projectiles:step_frame()
    state.grid:step(frame, sea_y, function(x, y)
      if frame - state._last_sea_splash >= 6 then
        state._last_sea_splash = frame
        state.physics:push_splash(x, y, 3, 0.55)
      end
    end, true)
    state.physics:step_frame()
  end)

  if wa.on.draw then
    wa.on.draw(function()
      if not state.renderer then return end
      state.renderer:draw()
    end)
  end

  return state
end

function M.spawn_glob(opts)
  if not state then return false end
  if not state.initialized and state.init_world then
    state.init_world()
  end
  if not state.projectiles then return false end
  return state.projectiles:spawn(opts)
end

function M.deposit(x, y, volume, nx, ny)
  if not state then return false end
  if not state.initialized and state.init_world then
    state.init_world()
  end
  if not wa._wf_water or not wa._wf_water.deposit then return false end
  return wa._wf_water.deposit(x, y, volume, nx, ny)
end

function M.splash(x, y, strength, scale)
  if not state then return false end
  if not state.initialized and state.init_world then
    state.init_world()
  end
  if not wa._wf_water or not wa._wf_water.splash then return false end
  return wa._wf_water.splash(x, y, strength, scale)
end

return M
