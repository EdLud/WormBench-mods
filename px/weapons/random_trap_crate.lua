-- Random Trap Crate: a booby-trapped weapon crate appears somewhere on the map.

local crate_spot = require("lib/crate_spot")
local weapon = {}

local ID = "px.random_trap_crate"
local TRAP = { damage = 40, radius = 42, roping = 50 } -- the mine riding the crate; pixels, dx + dy

weapon.requires = { "lib/crate_spot" }

local traps = {} -- { crate, mine, x, y, sprung }: x, y is where the crate last was

-- Whether a worm is close enough to set a trap off, or will be when the mine
-- explodes: that is after the next frame's movement, so two steps from here.
-- WA checks a still mine's surroundings only every 10th frame, and a worm that
-- jumps or ropes in takes the crate between two checks, so the trap looks for
-- itself every frame. `taken`: the crate is gone, so a worm that touched it
-- counts too; one on its corner is further off than the trap's radius.
local function worm_at(x, y, taken)
  for _, worm in ipairs(wa.worms.all()) do
    local on_line = worm.state == "roping" or worm.state == "bungee"
    local reach = (on_line or taken) and TRAP.roping or TRAP.radius
    local distance = math.abs(worm.x - x) + math.abs(worm.y - y)
    if distance <= reach + 2 * (math.abs(worm.vx) + math.abs(worm.vy)) then return true end
  end
  return false
end

local function place(fire)
  local worm = fire.worm
  local x, y = crate_spot.find()
  local ok, crate = false, nil
  if x then ok, crate = pcall(wa.crates.spawn, { x = x, y = y, kind = "weapon", drop = "teleport" }) end
  if not ok or not crate then
    wa.sound.play(worm, 120)
    worm:ammo(ID, 1)
    require("lib/weapon_hint").notice(worm, "No room for a crate!")
    return
  end
  local mine = wa.mines.spawn({ owner = "none", x = crate.x, y = crate.y, fuse = 0, arm = 0,
    damage = TRAP.damage, radius = TRAP.radius, dud_proof = true })
  mine.visible, mine.gravity = false, 0
  traps[#traps + 1] = { crate = crate, mine = mine, x = crate.x, y = crate.y }
end

function weapon.definition()
  return {
    wep = "weps/freeze.wep",
    name = "Random Trap Crate",
    panel_icon = "sprites/random_trap_crate/icon.png",
    worm_sprites = {
      weaponlnk = "sprites/weapon_crate/take_out.png", weaponlnku = "sprites/weapon_crate/take_outu.png",
      weaponlnkd = "sprites/weapon_crate/take_outd.png",
      wthrow = "sprites/weapon_crate/put_away.png", wthrowu = "sprites/weapon_crate/put_awayu.png",
      wthrowd = "sprites/weapon_crate/put_awayd.png",
      wdynlnk = "sprites/weapon_crate/take_out.png", wdynlnku = "sprites/weapon_crate/take_outu.png",
      wdynlnkd = "sprites/weapon_crate/take_outd.png",
    },
    params = { worm_sprites_animate = true },
    on_fire = place,
  }
end

function weapon.setup()
  traps = {}
  local last_frame
  wa.on.worm_message(function()
    local frame = wa.world.frame()
    if frame == last_frame or not traps[1] then return end
    last_frame = frame
    local kept = {}
    for _, t in ipairs(traps) do
      if not t.mine.alive then
        wa.hud.message_top("** Booby Trapped **")
      else
        local there = t.crate.alive
        if there then
          t.x, t.y = t.crate.x, t.crate.y
          t.mine:warp({ x = t.x, y = t.y, vx = 0, vy = 0 })
        end
        -- A mine under water never counts down, so a sunken trap stays quiet.
        if not t.sprung and t.y < wa.world.water() and worm_at(t.x, t.y, not there) then
          t.sprung = true
          t.mine:arm(0)
          if there then t.crate:hit(1, 0, 0) end -- it blows up too, before the worm can take it
        end
        if there or t.sprung then
          kept[#kept + 1] = t
        else
          t.mine:remove() -- something else destroyed the crate
        end
      end
    end
    traps = kept
  end, { msgs = { wa.msg.FRAME_FINISH } })
end

return weapon
