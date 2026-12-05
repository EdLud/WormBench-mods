-- Gravler Strike: a strike of Gravlers.

local weapon = {}

weapon.record = {
  missile = {
    animation = 2,
    countdown = 3000,
    dig = {
      dive_sprite = "sprites/gravler/gravlerdive.png",
      sprite_1 = "sprites/gravler/gravlerdiga.png",
      sprite_2 = "sprites/gravler/gravlerdigb.png",
      sprite_3 = "sprites/gravler/gravlerdigc.png",
    },
    ends_on_contact = {
      donor_cards = true,
      objects = true,
      worms = true,
    },
    explosion = {
      power = 37,
    },
    fuse = 5000,
    gravity_pct = 90,
    random_motion = 12,
    sprite = "sprites/gravler/gravlerdive.png",
    trail = {
      power = 0,
      speed = 0,
      sprite = 0,
    },
  },
  strike = {
    count = 4,
    munition_speed = 1.1,
    spacing = 15,
  },
}

function weapon.definition()
  return require("lib/weapon").merge(weapon.record, {
    copy_from = "stock.mole_squadron",
    name = "Gravler Strike",
    panel_icon = "sprites/gravler/gravlerst_ico.png",
  })
end

return weapon
