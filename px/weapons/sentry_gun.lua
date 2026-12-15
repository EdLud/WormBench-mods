-- Sentry Gun: a turret that fires at moving enemy worms within 360 pixels.

local weapon = {}

weapon.record = {}

function weapon.definition()
  local shared = require("lib/shared")
  local fires = shared.fires
  return require("lib/weapon").merge(weapon.record, {
    copy_from = "stock.mine",
    name = "Sentry Gun",
    panel_icon = "sprites/sentry_gun/icon.png",
    is_weapon = true,
        worm_sprites = {
          weaponlnk = "sprites/sentry_gun/equip.png", weaponlnku = "sprites/sentry_gun/equipu.png",
          weaponlnkd = "sprites/sentry_gun/equipd.png",
          wthrow = "sprites/sentry_gun/unequip.png", wthrowu = "sprites/sentry_gun/unequipu.png",
          wthrowd = "sprites/sentry_gun/unequipd.png",
        },
    worm_sprites_team_tint = {
          worm_sprites = {
            weaponlnk = "sprites/sentry_gun/equip_housing.png", weaponlnku = "sprites/sentry_gun/equipu_housing.png",
            weaponlnkd = "sprites/sentry_gun/equipd_housing.png",
            wthrow = "sprites/sentry_gun/unequip_housing.png", wthrowu = "sprites/sentry_gun/unequipu_housing.png",
            wthrowd = "sprites/sentry_gun/unequipd_housing.png",
          },
          colours = { 0xFF6447, 0x4764FF, 0x47FF64, 0xE6E647, 0xE647E6, 0x47E6E6 },
        },
    sprites = {
          "sprites/sentry_gun/impact.png", "sprites/sentry_gun/casing.png", "sprites/sentry_gun/turret_base.png",
          "sprites/sentry_gun/turret_head.png", "sprites/sentry_gun/turret_flare.png", "sprites/sentry_gun/turret_light.png",
        },
    sounds = {
          "sounds/sentry_gun/sentryplace.wav", "sounds/sentry_gun/sentrybeeps2.wav",
          "sounds/sentry_gun/sentryfireloop.wav", "sounds/sentry_gun/sentryfireend.wav",
          "sounds/sentry_gun/sentryservostart.wav", "sounds/sentry_gun/sentryservoloop.wav",
          "sounds/sentry_gun/sentryservoend.wav",
        },
    params = {
          sprite_columns = 1,
          worm_sprites_animate = true,
          depth = wa.depth.BEHIND_TERRAIN,
          depth_prefix = "sprites/sentry_gun/turret_",
          gpu_prefix = "sprites/sentry_gun/turret_",
        },
    on_fire = function(fire) fires.sentry_gun(fire) end,
  })
end

function weapon.setup()
  local shared = require("lib/shared")
  local build = require("lib/sentry_gun").builder()
  local gun = build("sentry", "px.sentry_gun")
  shared.fires.sentry_gun = function(fire_ev) gun.place(fire_ev) end
  shared.sentry_gun = gun -- for the Highlander mock
  shared.hazard_turrets["px.sentry_gun"] = function(name) return build(name or "hazard_sentry") end
end

-- Every turret weapon has one: Hazardous Sentries sets its copies' options through it.
function weapon.set_options(gun, option)
  require("lib/sentry_gun").set_options(gun, option)
end

function weapon.configure(ctx)
  weapon.set_options(require("lib/shared").sentry_gun, ctx.option)
end

return weapon
