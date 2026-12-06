-- Friendly Mine: a mine in its team's colour that only enemy worms set off.

local weapon = {}
local ART = "sprites/friendly_mine/"
local GLOW = ART .. "glow.png"

local ARM_FRAMES = 100 -- Project X's 2-second prefuse
local FUSE_MS = 3000
local REACH = 40 -- px from the mine to an enemy worm
local TICK = 88 -- WA's mine tick, as Project X's PlayLocalSound(88)

-- Project X's smooth-add tint by team colour (red, blue, green, yellow, purple, cyan).
local TINT = { [0] = 0xB40000, 0x0000B4, 0x00B400, 0x787800, 0x780078, 0x007878 }

local mines = {} -- mine id -> { armed_at, fuse, friend, set_off }

local function lay(fire)
  local worm = fire.worm
  -- Radius 1: WA's proximity check never reaches a worm; the frame hook checks by colour.
  -- It drops with the worm's own speed, as Project X's (SDesc.SpX = SpX): the fire event's
  -- speed is WA's projectile launch for the record, which threw the mine into the air.
  local mine = wa.mines.spawn{ owner = worm, x = worm.x, y = worm.y, vx = worm.vx, vy = worm.vy,
    arm = 2000, fuse = FUSE_MS, damage = 50, radius = 1 }
  if mine then mines[mine.id] = { armed_at = wa.world.frame() + ARM_FRAMES, fuse = FUSE_MS } end
end

-- A map's mine (lib/map_hazards.lua), laid with radius 1 and no team: it spares the worms
-- of colour `friend` (worm.alliance) from now on and counts `fuse` ms once set off, -1
-- for a random 0 to 3 seconds as WA rolls.
function weapon.watch(mine, friend, fuse)
  mines[mine.id] = { armed_at = wa.world.frame(), fuse = fuse, friend = friend }
end

weapon.definition = {
  copy_from = "stock.mine", name = "Friendly Mine",
  panel_icon = ART .. "frmine.png",
  handling = { remember_selection = false },
  on_fire = lay,
  sprites = { GLOW }, params = { gpu_prefix = ART },
}

function weapon.setup()
  wa.on.frame(function()
    if next(mines) == nil then return end
    local frame, live = wa.world.frame(), {}
    for _, mine in ipairs(wa.mines.all()) do
      local m = mines[mine.id]
      if m then
        live[mine.id] = true
        if mine.fuse ~= m.fuse then m.set_off = true end -- counting already: a blast or the Tazer set it off
        if not m.set_off and frame >= m.armed_at then
          local friend = m.friend or mine.alliance
          for _, w in ipairs(wa.worms.all{ near = { mine.x, mine.y, REACH } }) do
            if w.hp > 0 and w.alliance ~= friend and w.state ~= "frozen" then
              m.set_off = true
              mine:arm(m.fuse >= 0 and m.fuse or wa.random(0, 2999))
              wa.sound.play(mine, TICK)
              break
            end
          end
        end
      end
    end
    for _, id in ipairs(wa.sorted(mines)) do
      if not live[id] then mines[id] = nil end
    end
  end)

  wa.on.draw(function()
    if next(mines) == nil then return end
    for _, mine in ipairs(wa.mines.all()) do
      local m = mines[mine.id]
      local friend = m and (m.friend or mine.alliance)
      local tint = friend and TINT[friend]
      if tint then
        local x, y, r = mine.x, mine.y, 12
        wa.draw.quad{ sprite = GLOW, frame = 0, blend = "add", depth = wa.depth.OBJECTS,
          color = 0xFF000000 + tint,
          points = { { x - r, y - r }, { x + r, y - r }, { x + r, y + r }, { x - r, y + r } } }
      end
    end
  end)
end

return weapon
