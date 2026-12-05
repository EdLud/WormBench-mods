-- Gravler: a mole that digs for a set time, then blows up.

local weapon = {}

weapon.record = {
  fires = {
    launch_power_pct = "charged",
    method = 3,
    subtype = 3,
    type = 1,
  },
  handling = {
    retreat = 3000,
  },
  missile = {
    action = "dig",
    animation = 2,
    burst = "nothing",
    dig = {
      dive_sprite = "sprites/gravler/gravlerdive.png",
      sound = 65574,
      sprite_1 = "sprites/gravler/gravlerdiga.png",
      sprite_2 = "sprites/gravler/gravlerdigb.png",
      sprite_3 = "sprites/gravler/gravlerdigc.png",
    },
    ends_on_contact = {
      crates = true,
      donor_cards = true,
      objects = true,
      worms = true,
      worms_frozen = true,
    },
    explode_on_space = false,
    explosion = {
      power = 40,
      push_pct = 110,
    },
    flight_sound = 0,
    fuse = 20000,
    gravity_pct = 85,
    sprite = "sprites/gravler/gravlerdive.png",
    trail = {
      speed = 0,
      sprite = 0,
    },
  },
}

function weapon.definition()
  return require("lib/weapon").merge(weapon.record, {
    copy_from = "stock.mole_bomb",
    name = "Gravler",
    panel_icon = "sprites/gravler/gravler_ico.png",
    worm_sprites = {
          weaponlnk = "sprites/gravler/aim.png",
          weaponlnku = "sprites/gravler/aimu.png",
          weaponlnkd = "sprites/gravler/aimd.png",
          wthrow = "sprites/gravler/draw.png",
          wthrowu = "sprites/gravler/drawu.png",
          wthrowd = "sprites/gravler/drawd.png",
        },
  })
end

function weapon.configure(ctx, spec)
  spec.missile.fuse = ctx.option("timer") * 1000
  spec.missile.explosion.power = ctx.option("blast_power")
end

return weapon
