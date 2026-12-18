-- turn_controls' fire for a worm a pack holds: the Swim Suit's swimmer uses
-- instant-use utilities and those that say `swimming` (the Wind Changer); a
-- worm held on WA's parachute (the Hot Air Balloon, the Hang Glider) uses them
-- all, since WA fires them there and spends the unit (a replay, 2026-12-18: a
-- Wind Changer from a balloon spent its unit and left the wind alone).
local root=HIGHLANDER_ROOT or ((arg[0]:match("^(.*[/\\])") or "").."../../px/")
package.path=root.."?.lua;"..package.path

local hooks={}
wa={msg={FRAME_FINISH=2,FIRE_WEAPON=0x26},
  world={keys=function()return {} end},
  on={worm_message=function(f,o)hooks[#hooks+1]={f=f,msgs=o.msgs}end,
    turn_start=function()end,turn_end=function()end}}
local function send(worm,msg)
  for _,h in ipairs(hooks) do
    for _,m in ipairs(h.msgs) do if m==msg then h.f(worm,msg) end end
  end
end
local function check(ok,what)assert(ok,what);print("  ok   "..what)end

package.loaded["lib/weapon_hint"]={register=function()end}
local controls=require("lib/turn_controls")
local fired={}
controls.register("px.scripted",{fire=function(worm)fired[#fired+1]=worm.state end})
controls.register("px.instant",{fire=function(worm)fired[#fired+1]=worm.state end})
controls.register("px.swims",{swimming=true,fire=function(worm)fired[#fired+1]=worm.state end})
controls.configure("px.instant",{instant_use="manual"})
controls.setup()

local function fire(state,taken,id)
  fired={}
  send({id=1,turn=true,state=state,taken=taken,weapon=id},wa.msg.FIRE_WEAPON)
  return #fired==1
end

check(fire("standing",false,"px.scripted"),"a free worm fires a scripted utility")
check(fire("parachuting",true,"px.scripted"),"a worm held on WA's parachute fires it too")
check(not fire("falling",true,"px.scripted"),"a swimmer doesn't: the Swim Suit's hold eats it")
check(fire("falling",true,"px.instant"),"a swimmer fires an instant-use utility")
check(fire("falling",true,"px.swims"),"and one that says swimming")
check(controls.swims("px.swims") and not controls.swims("px.scripted") and not controls.swims("px.none"),
  "the Swim Suit asks which ones swim")
print("turn_controls held fire: ALL PASS")
