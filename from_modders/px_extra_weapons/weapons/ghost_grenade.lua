local holds = require("wf-lib/holds")
local sb = require("wf-lib/wfws_sprite_builder")
local trail = require("wf-lib/effects/trail")
local fx = require("wf-lib/effects/px_effects")
local blast = require("wf-lib/effects/custom_explosion")

return {
  defaults = {
    ammo = { round_start = 3 },
    after_use = "retreat",
  },

  install = function(ctx)
    fx.install{ trail = false, depth = { burst = wa.depth.FRONT } }
    -- Project X's record sets it off on Space while it flies (explode_on_space); it
    -- meets nothing but water, so a player who doesn't know loses it off the map.
    require("wf-lib/tooltip").hint(ctx.id, function() return "Space: throw\nSpace again: set it off" end)
    wa.weapons.replace{
      name = "Ghost Grenade",
      wep = "weps/ghost_grenade/Ghost_Grenade_WEAPON.wep",
      panel_icon = "sprites/ghost_grenade/icon.png",
      sprites = { "sprites/ghost_grenade/hold.png", trail.BEAM, trail.GLOW, fx.SPARK, fx.BLOB, fx.SMOKE },
      missile = {
        explosion = {
          power = 0,
          push_pct = 0,
        },
        sprite = 0,
        animation = 0,
      },
      worm_sprites = holds.PX_POSTURE,
      hold = {
        sheet = "sprites/ghost_grenade/hold.png",
        weap_radius = 1,
        weap_rotation = 0.722222,
        weap_radial_rotation = 1,
        weap_scale = 1,
        hand = holds.PX_HANDS[2],
        hand_type = 2,
        hand_radius = 10,
        hand_rotation = 1,
        hand_radial_rotation = -0.85,
        hand_size = 60,
        thrown = true,
      },
      -- Explosion hook: merged effects-SDK burst.
      on_explode = { on = function(ev)
        blast.explode{
          x = ev.x, y = ev.y, owner = ev.worm,
          damage = 60,
          push = 90,
          destroy = false,
          sound = true,
          effect = {
            radius = 30,
            r = 238, g = 124, b = 253,
            thickness = 8,
            core = 2.5,
            noise = 0.3,
            duration = 15,
            fade = 0.55,
            grow = 2,
            live = 20,
            ellipse = { 1, 1 },
            segments = 40,
            smoke = false,
            rebuffer = false,
          },
        }
      end },
    }
    sb.flight(ctx, {
      weapon = ctx.id,
      sheet = "sprites/ghost_grenade/hold.png",
      anim = "rotation",
    })
  end,
}
