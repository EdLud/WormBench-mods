local holds = require("wf-lib/holds")
local sb = require("wf-lib/wfws_sprite_builder")
local shell = require("lib/green_shell")

return {
  defaults = {
    ammo = { round_start = 2 },
    delay = 0,
  },

  install = function(ctx)
    local max_bounces = ctx.option("max_bounces")
    local spin_seconds = ctx.option("spin_seconds")

    local function launch(fire)
      shell.spawn{
        owner = fire.worm,
        x = fire.x,
        y = fire.y,
        vx = fire.vx or 0,
        vy = fire.vy or 0,
        spinning = true,
        max_bounces = max_bounces,
        spin_seconds = spin_seconds,
      }
    end

    local hold = sb.hold(ctx, {
      sheet = shell.HOLD_SHEET,
      weap_radius = -8,
      weap_rotation = 0.444444,
      weap_radial_rotation = 1,
      weap_scale = 0.75,
      hand = holds.PX_HANDS[2],
      hand_type = 2,
      hand_radius = 10,
      hand_rotation = 0.638889,
      hand_radial_rotation = 1,
      hand_size = 60,
      thrown = true,
      weapon = ctx.id,
      cell_w = 60,
      cell_h = 60,
      frames = 1,
      offset = { x = -21, y = -12 },
      silent_sheet = shell.SILENT_SHEET,
    })

    wa.weapons.replace({
      copy_from = "stock.grenade",
      name = "Green Shell",
      crosshair = false,
      panel_icon = shell.ICON,
      sprites = { shell.SHEET, shell.HOLD_SHEET },
      params = { gpu_prefix = "sprites/" },
      sounds = { shell.SOUND_BOUNCE, shell.SOUND_HIT },
      worm_sprites = holds.PX_POSTURE,
      hold = hold,
      handling = { retreat = 3000, ends_turn = true },
      on_fire = launch,
    })
  end,
}
