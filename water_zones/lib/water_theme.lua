-- Centralized water color/tint palette backend for Water Zones.
-- Sprites (water_wave.png, water_glob.png, water_fill.png) are neutral
-- monochrome so any theme tint multiplies cleanly across all water layers.
-- Future level.dir/water.dir or level-name palettes can be added to M.THEMES
-- (lowercase keys) and optional numeric indices to M.THEME_INDEX.

local M = {}

local NORMAL = {
  name = "normal",
  body = 0xD47C88F2,
  waterfall = 0xCC8E9BFF,
  wave_back = 0xD4838FFF,
  wave_front = 0xD4838FFF,
  bubble = 0xF0D8F0FF,
  fx_tint = 0x4C5394,
  fx_strength = 0.55,
  glob = 0xD85AB8FF,
  balloon = 0xF0449CFF,
  splash_rgb = 0x80D0FF,
}

M.THEMES = {
  normal = NORMAL,
}

-- Optional map from numeric wa.map.info().theme_index to a key in M.THEMES.
M.THEME_INDEX = {}

local function lookup_string(name)
  if type(name) ~= "string" then return nil end
  return M.THEMES[string.lower(name)]
end

function M.register(name, palette)
  local key = string.lower(name)
  local entry = {}
  for k, v in pairs(NORMAL) do
    entry[k] = v
  end
  if type(palette) == "table" then
    for k, v in pairs(palette) do
      entry[k] = v
    end
  end
  entry.name = key
  M.THEMES[key] = entry
  return entry
end

local function mix_rgb(a, b, t)
  local ar, ag, ab = (a >> 16) & 0xFF, (a >> 8) & 0xFF, a & 0xFF
  local br, bg, bb = (b >> 16) & 0xFF, (b >> 8) & 0xFF, b & 0xFF
  local r = math.floor(ar + (br - ar) * t + 0.5)
  local g = math.floor(ag + (bg - ag) * t + 0.5)
  local bl = math.floor(ab + (bb - ab) * t + 0.5)
  if r < 0 then r = 0 elseif r > 255 then r = 255 end
  if g < 0 then g = 0 elseif g > 255 then g = 255 end
  if bl < 0 then bl = 0 elseif bl > 255 then bl = 255 end
  return (r << 16) | (g << 8) | bl
end

-- Build a Water Zones palette from `wa.world.water_theme()` (0xRRGGBB table).
-- Falls back cleanly to NORMAL if `wc` is nil or invalid.
function M.from_wa(wc)
  if type(wc) ~= "table" or type(wc.body) ~= "number" then
    return M.THEMES.normal
  end
  local body_rgb = wc.body & 0xFFFFFF
  local deep_rgb = (type(wc.deep) == "number") and (wc.deep & 0xFFFFFF) or mix_rgb(body_rgb, 0x000000, 0.25)
  local wave_top = (type(wc.wave_top) == "number") and (wc.wave_top & 0xFFFFFF) or body_rgb
  local wave_mid = (type(wc.wave_mid) == "number") and (wc.wave_mid & 0xFFFFFF) or body_rgb
  return {
    name = "wa:" .. tostring(wc.source or "live"),
    body = 0xD4000000 | body_rgb,
    waterfall = 0xCC000000 | mix_rgb(wave_mid, body_rgb, 0.4),
    wave_back = 0xD4000000 | wave_mid,
    wave_front = 0xD4000000 | wave_top,
    bubble = 0xF0000000 | mix_rgb(wave_top, 0xFFFFFF, 0.65),
    fx_tint = deep_rgb,
    fx_strength = NORMAL.fx_strength,
    glob = 0xD8000000 | mix_rgb(wave_mid, 0xFFFFFF, 0.25),
    balloon = 0xF0000000 | mix_rgb(wave_top, 0xFFFFFF, 0.15),
    splash_rgb = mix_rgb(wave_top, 0xFFFFFF, 0.45),
  }
end

function M.resolve(name_or_info)
  if name_or_info == nil then
    if wa and wa.map and wa.map.info then
      local ok, info = pcall(wa.map.info)
      if ok and type(info) == "table" then
        name_or_info = info
      end
    end
  end

  if type(name_or_info) == "string" then
    return lookup_string(name_or_info) or M.THEMES.normal
  end

  if type(name_or_info) == "table" then
    local by_theme = lookup_string(name_or_info.theme)
    if by_theme then return by_theme end
    local by_name = lookup_string(name_or_info.name)
    if by_name then return by_name end
    local idx = name_or_info.theme_index
    if idx ~= nil then
      local key = M.THEME_INDEX[idx]
      local by_idx = lookup_string(key)
      if by_idx then return by_idx end
    end
  end

  return M.THEMES.normal
end

return M
