-- Smoke Grenade: a grenade that releases a lingering cloud of grey smoke.

local holds = require("wf-lib/holds")
local poison_cloud = require("lib/poison_cloud")
local weapon = {}
local ART = "sprites/smoke_grenade/"

weapon.requires = { "lib/poison_cloud" }

-- Project X's smoke: 8 puffs every 7 frames for 4 turn ends, grey, bigger than the Toxic Grenade's.
local function detonate(event)
  poison_cloud.release{ x = event.x, y = event.y, worm = event.worm, turns = 4, poison = 0,
    every = 7, count = 8, speed = 6, color = 0x808080, size = { 2, 2.25 } }
end

weapon.definition = {
  copy_from="stock.grenade",name="Smoke Grenade",
  panel_icon=ART.."img_smokegren.png",sprite="grenade",
  handling={remember_selection=false},
  missile={explosion={power=0,push_pct=0},burst="nothing"},on_explode=detonate,
  worm_sprites=holds.PX_POSTURE,
  sprites={ART.."smokegren.png",table.unpack(poison_cloud.sprites)},
  params={gpu_prefix="sprites/"}, -- the hold and the cloud's puffs
  hold={sheet=ART.."smokegren.png",frames=1,hand_radius=18,hand_rotation=1,
    hand_radial_rotation=1.05,weap_radial_rotation=0.9,weap_rotation=0.5,
    weap_radius=10,hand_type=1,hand_scale=0.8,thrown=true},
}
weapon.missile_sprite={sheet=ART.."smokegren.png",frames=1,spin=true,hide=true}

return weapon
