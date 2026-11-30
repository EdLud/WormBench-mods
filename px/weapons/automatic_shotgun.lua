-- Automatic Shotgun: one pull fires seven 14-damage rounds, 300 ms apart, in a wide spread.

local holds = require("wf-lib/holds")
local weapon = {}
local ID = "px.automatic_shotgun"
local ART = "sprites/automatic_shotgun/"

weapon.record = {
  handling = {
    remember_selection = false,
  },
  gun = {
    bullets = 7,
    burst_spread_deg = 10,
    damage = 14,
    impact_effect = 7,
    shot_interval_ms = 300,
    spread_deg = 15,
    explosion = {
      push_pct = 60,
      variation = 30,
    },
  },
}

function weapon.definition()
  return require("lib/weapon").merge(weapon.record, {
    copy_from = "stock.handgun",
    name = "Automatic Shotgun",
    panel_icon = ART .. "asico.png",
    worm_sprites = holds.PX_POSTURE,
    sprites = { ART .. "hold.png", ART .. "firing.png" },
    params = { gpu_prefix = ART },
    -- The engine draws the gun while aiming and swings it away after; wf-lib/px_hold_art through the burst.
    hold = { sheet = ART .. "hold.png", frames = 1, put_away = true,
      draw_hand = false, hand_radius = -6, hand_rotation = 1, hand_radial_rotation = 0.9,
      weap_radial_rotation = 0, weap_rotation = 1, weap_radius = 0.1 },
  })
end

-- The gun through the burst, on PX's firing sheet (subSpriteFiring) as a round goes out.
function weapon.setup()
  require("wf-lib/px_hold_art").add{ weapon = ID, sheet = ART .. "hold.png", firing_sheet = ART .. "firing.png",
    size = 90, weap_radius = 0.1, weap_rotation = 1, weap_radial_rotation = 0 }
end

return weapon
