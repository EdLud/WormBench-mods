-- Lightweight pure-Lua ballistic projectiles for fluid-shooting weapons
-- (Water Hose globs & Water Balloon). Zero Lua actors, deterministic lockstep,
-- interpolated drawing via brush:boxes().

local M = {}

local MAX_GLOBS = 192
local SOUND_SPLASH = 57
local SOUND_PLOP = 56

function M.new(grid, physics)
  local fp = {
    grid = grid,
    physics = physics,
    globs = {},
    _last_sound_frame = -10,
    _draw_list = {},
  }

  -- Seed strictly in open air on the impact side of any wall/girder so
  -- deposit_near()'s cavity-bounded BFS never leaks through terrain.
  local function deposit_burst(x, y, total_vol, nx, ny)
    local dir_x = nx or 0
    local dir_y = ny or -1
    if dir_x == 0 and dir_y == 0 then dir_y = -1 end
    local sx, sy = x, y
    local cx = math.floor(sx / grid.CELL)
    local cy = math.floor(sy / grid.CELL)
    if grid:ensure_solid(cx, cy) ~= 0 then
      for _, dist in ipairs({ 2, 5, 8 }) do
        local tx = x + dir_x * dist
        local ty = y + dir_y * dist
        local tcx = math.floor(tx / grid.CELL)
        local tcy = math.floor(ty / grid.CELL)
        if grid:ensure_solid(tcx, tcy) == 0 then
          cx, cy = tcx, tcy
          break
        end
      end
    end
    grid:deposit_near(cx, cy, total_vol)
  end

  function fp:spawn(opts)
    if #fp.globs >= MAX_GLOBS then return false end
    fp.globs[#fp.globs + 1] = {
      kind = opts.kind or "glob", -- "glob" | "balloon"
      x = opts.x,
      y = opts.y,
      px = opts.x,
      py = opts.y,
      vx = opts.vx or 0,
      vy = opts.vy or 0,
      vol = opts.vol or 12,
      size = opts.size or 7,
      wind_mul = opts.wind_mul or 0.25,
      age = 0,
      max_age = opts.max_age or 260,
    }
    return true
  end

  function fp:step_frame()
    if #fp.globs == 0 then return end
    local g = wa.world.gravity()
    local wind = wa.world.wind()
    local sea_y = wa.world.water()
    local w = wa.world.size().w or 4096
    local frame = wa.world.frame()

    local i = 1
    while i <= #fp.globs do
      local p = fp.globs[i]
      p.age = p.age + 1
      p.px, p.py = p.x, p.y
      p.vx = p.vx + wind * p.wind_mul
      p.vy = p.vy + g
      local nx = p.x + p.vx
      local ny = p.y + p.vy

      local remove = false
      if p.age >= p.max_age or nx < -64 or nx > w + 64 then
        remove = true
      elseif ny >= sea_y then
        deposit_burst(nx, sea_y - 2, p.vol, 0, -1)
        physics:push_splash(nx, sea_y, p.kind == "balloon" and 14 or 4, p.kind == "balloon" and 1.1 or 0.65)
        if p.kind == "balloon" or frame - fp._last_sound_frame >= 6 then
          fp._last_sound_frame = frame
          wa.sound.play({ x = nx, y = sea_y }, p.kind == "balloon" and SOUND_SPLASH or SOUND_PLOP)
        end
        remove = true
      else
        local hit = wa.land.trace(p.px, p.py, nx, ny)
        local wet, surf_y = grid:sample(nx, ny)
        if hit then
          -- Deposit just outside the solid pixel (normal points away from surface).
          local hnx, hny = hit.nx or 0, hit.ny or -1
          local dep_x = hit.x + hnx * 2
          local dep_y = hit.y + hny * 2
          if p.kind == "balloon" then
            deposit_burst(dep_x, dep_y, p.vol, hnx, hny)
            physics:push_splash(dep_x, dep_y, 20, 1.35)
            wa.sound.play({ x = dep_x, y = dep_y }, SOUND_SPLASH)
          else
            deposit_burst(dep_x, dep_y, p.vol, hnx, hny)
            physics:push_splash(dep_x, dep_y, 3, 0.55)
            if frame - fp._last_sound_frame >= 8 then
              fp._last_sound_frame = frame
              wa.sound.play({ x = dep_x, y = dep_y }, SOUND_PLOP)
            end
          end
          remove = true
        elseif wet then
          if p.kind == "balloon" then
            deposit_burst(nx, surf_y - 2, p.vol, 0, -1)
            physics:push_splash(nx, surf_y, 18, 1.25)
            wa.sound.play({ x = nx, y = surf_y }, SOUND_SPLASH)
          else
            deposit_burst(nx, surf_y - 2, p.vol, 0, -1)
            physics:push_splash(nx, surf_y, 2, 0.45)
            if frame - fp._last_sound_frame >= 8 then
              fp._last_sound_frame = frame
              wa.sound.play({ x = nx, y = surf_y }, SOUND_PLOP)
            end
          end
          remove = true
        else
          p.x, p.y = nx, ny
        end
      end

      if remove then
        fp.globs[i] = fp.globs[#fp.globs]
        fp.globs[#fp.globs] = nil
      else
        i = i + 1
      end
    end
  end

  function fp:draw(brush, frac, view_l, view_r, view_t, view_b, theme)
    if #fp.globs == 0 or not brush then return end
    local balloon_col = (theme and theme.balloon) or 0xF0449CFF
    local glob_col = (theme and theme.glob) or 0xD85AB8FF
    local list = fp._draw_list
    local n = 0
    for i = 1, #fp.globs do
      local p = fp.globs[i]
      local x = p.px + (p.x - p.px) * frac
      local y = p.py + (p.y - p.py) * frac
      if x >= view_l and x <= view_r and y >= view_t and y <= view_b then
        n = n + 1
        local o = (n - 1) * 7
        local sz = p.size
        list[o + 1] = x
        list[o + 2] = y
        list[o + 3] = sz * (p.kind == "balloon" and 1.0 or 1.25)
        list[o + 4] = sz * (p.kind == "balloon" and 1.15 or 0.9)
        list[o + 5] = (p.vx ~= 0 or p.vy ~= 0) and math.atan(p.vy, p.vx) or 0
        list[o + 6] = 0
        list[o + 7] = (p.kind == "balloon") and balloon_col or glob_col
      end
    end
    if n > 0 then
      brush:boxes(list, n)
    end
  end

  return fp
end

return M
