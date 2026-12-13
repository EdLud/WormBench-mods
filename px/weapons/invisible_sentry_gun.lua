-- Invisible Sentry Gun: the Sentry Gun's turret, drawn for no one.

local weapon = {}
local ART = "sprites/invisible_sentry_gun/"

weapon.requires = { "weapons/sentry_gun" }

weapon.record = {}

function weapon.definition()
  local shared = require("lib/shared")
  local fires = shared.fires
  return require("lib/weapon").merge(weapon.record, {
    copy_from = "stock.mine",
    name = "Invisible Sentry Gun",
    panel_icon = ART .. "icon.png",
    is_weapon = true,
    -- the worm draws nothing out: every hold frame is the bare worm
    worm_sprites = {
      weaponlnk = ART .. "bare.png", weaponlnku = ART .. "bareu.png", weaponlnkd = ART .. "bared.png",
      wthrow = ART .. "bare.png", wthrowu = ART .. "bareu.png", wthrowd = ART .. "bared.png",
    },
    sprites = { "sprites/sentry_gun/impact.png", "sprites/sentry_gun/casing.png" },
    sounds = { "sounds/sentry_gun/sentrybeeps2.wav", "sounds/sentry_gun/sentryfireloop.wav", "sounds/sentry_gun/sentryfireend.wav" },
    params = { sprite_columns = 1, worm_sprites_animate = true },
    on_fire = function(fire) fires.invisible_sentry_gun(fire) end,
  })
end

function weapon.setup()
  local shared = require("lib/shared")
  local SND = "sounds/sentry_gun/"
  local gun = shared.build_sentry("invisible_sentry", "px.invisible_sentry_gun", {
    draw = function() end,
    -- no place sound and no servo while it turns: only its beep on a target and its firing
    sounds = { beep = SND .. "sentrybeeps2.wav", fire_loop = SND .. "sentryfireloop.wav", fire_end = SND .. "sentryfireend.wav" },
    boom = { damage = 60, id = 100, below = false }, -- ExplosionDamage
  })
  shared.fires.invisible_sentry_gun = function(fire_ev) gun.place(fire_ev) end
  shared.invisible_sentry_gun = gun
end

function weapon.configure(ctx)
  require("weapons/sentry_gun").set_options(require("lib/shared").invisible_sentry_gun, ctx.option)
end

return weapon
