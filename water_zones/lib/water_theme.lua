-- Centralized water color/tint palette backend for Water Zones.
-- Sprites (water_wave.png, water_glob.png, water_fill.png) are neutral
-- monochrome so any theme tint multiplies cleanly across all water layers.
-- Future level.dir/water.dir or level-name palettes can be added to M.THEMES
-- (lowercase keys) and optional numeric indices to M.THEME_INDEX.

local M = {}

local NORMAL = {
  name = "normal",
  body = 0xBC1842AA,
  waterfall = 0xB82864D0,
  wave_back = 0xD82A64DC,
  wave_front = 0xF04498FF,
  bubble = 0xF0D8F0FF,
  fx_tint = 0x2864CC,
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
