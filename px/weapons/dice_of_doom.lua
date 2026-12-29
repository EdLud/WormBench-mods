-- Dice of Doom: a roll of 1 to 4 kills the worm, a 5 or 6 gives it Double Damage for the turn.

local ID = "px.dice_of_doom"
local FACES = "sprites/dice_of_doom/faces.png"
local ROLL = "sounds/dice_of_doom/roll.wav"
local WON, LOST = 3, 31 -- stock sounds
local ROLLING, SHOWN = 50, 200 -- frames until it lands, and until it's gone
local FACE_FRAMES = 4 -- frames each face shows while it rolls
local ABOVE, SIZE = 80, 64 -- pixels
local TRIES = 100 -- frames to try switching Double Damage on

local weapon = {
  definition = {
    copy_from = "stock.damage_x2",
    name = "Dice of Doom",
    panel_icon = "sprites/dice_of_doom/icon.png",
    handling = { remember_selection = false, ends_turn = false, retreat = 3000 },
    utility = { effect = "damage_x2" },
    sprites = { FACES },
    sounds = { ROLL },
    params = { gpu_prefix = "sprites/dice_of_doom/" },
  },
  requires = { "lib/turn_controls" },
}

function weapon.setup()
  local controls = require("lib/turn_controls")
  local notice = require("lib/weapon_hint").notice
  local roll -- { worm, face, at, tries }: rolling until `tries` counts the frames of a won one
  local shown -- { worm, x, y, face, at }

  local function lose(worm)
    worm:ammo(ID, -1)
    worm:hit({ amount = worm.hp, react = false })
    worm:die()
  end

  controls.register(ID, {
    -- The first Space rolls. A won roll fires the weapon again, and that use is WA's Double Damage.
    fire = function(worm)
      if roll then
        if roll.worm == worm.id and roll.tries then
          roll = nil
          return
        end
        return "eat"
      end
      if worm.hp <= 0 then return "eat" end
      local now = wa.world.frame()
      roll = { worm = worm.id, face = wa.random(1, 6), at = now }
      shown = { worm = worm.id, x = worm.x, y = worm.y, face = roll.face, at = now }
      wa.sound.play(worm, ROLL)
      return "eat"
    end,
    frame = function(worm)
      if not roll or roll.worm ~= worm.id or worm.hp <= 0 then return end
      if roll.tries then
        roll.tries = roll.tries + 1
        if roll.tries > TRIES then
          wa.log("Dice of Doom: the worm couldn't switch Double Damage on; the unit is kept")
          roll = nil
          return
        end
      elseif wa.world.frame() - roll.at < ROLLING then
        return
      elseif roll.face <= 4 then
        local face = roll.face
        roll = nil
        wa.sound.play(worm, LOST)
        notice(worm, "You rolled " .. face .. ". Too bad!")
        lose(worm)
        return
      else
        roll.tries = 0
        wa.sound.play(worm, WON)
        notice(worm, "You rolled " .. roll.face .. ": Double Damage!")
      end
      if worm.weapon ~= ID then worm:equip(ID) end
      worm:input{ fire = "press" }
      worm:input{ fire = "release" }
    end,
    finish = function() roll = nil end,
    hint = function() return "1 to 4: the worm dies\n5 or 6: Double Damage" end,
  })
  controls.setup()

  -- No other weapon while it rolls.
  wa.on.worm_message(function(worm)
    if roll and roll.worm == worm.id and worm.weapon ~= ID then return "eat" end
  end, { msgs = { wa.msg.FIRE_WEAPON } })

  local faces = wa.draw.brush{ sprite = FACES, depth = wa.depth.FRONT - 1 }
  wa.on.draw(function()
    if not shown then return end
    local age = wa.world.frame() - shown.at
    if age >= SHOWN then return end
    for _, w in ipairs(wa.worms.all()) do
      if w.id == shown.worm then shown.x, shown.y = w.x, w.y end
    end
    local face = age < ROLLING and age // FACE_FRAMES * 5 % 6 or shown.face - 1
    faces:box(shown.x, shown.y - ABOVE, SIZE, SIZE, 0, face)
  end)
end

return weapon
