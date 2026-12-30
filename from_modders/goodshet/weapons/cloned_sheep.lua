return {
  defaults = {
    ammo = { round_start = 3 },
    after_use = "retreat",
  },

  install = function(ctx)
    wa.weapons.replace{
      name = "Cloned Sheep",
      copy_from = "stock.sheep",
      panel_icon = "sprites/cloned_sheep/icon.png",
      sprite = "sprites/cloned_sheep/body.png",
      handling = {
        remember_selection = false,
        available_in_caves = true,
        ends_turn = true,
      },
      missile = {
        sprite = 34464,
      },
      fires = {
        herd = true,
      },
      worm_sprites = {
        weaponlnk = "sprites/cloned_sheep/worm_weaponlnk.png",
        weaponlnku = "sprites/cloned_sheep/worm_weaponlnku.png",
        weaponlnkd = "sprites/cloned_sheep/worm_weaponlnkd.png",
        wthrow = "sprites/cloned_sheep/worm_wthrow.png",
        wthrowu = "sprites/cloned_sheep/worm_wthrowu.png",
        wthrowd = "sprites/cloned_sheep/worm_wthrowd.png",
      },
    }
  end,
}
