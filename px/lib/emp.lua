-- The EMP's reach: what electronics it switches off, each kind registering how.

local emp = {}
local kinds = {} -- name -> function(off): switches what is there now off (true) or back on (false)
local down = false

-- `switch(off)` runs once with true as the EMP goes off, for what exists then,
-- and once with false as electronics come back, for what it switched off.
function emp.register(name, switch)
  kinds[name] = switch
end

function emp.down() return down end

function emp.set(off)
  if down == off then return end
  down = off
  for _, name in ipairs(wa.sorted(kinds)) do kinds[name](off) end
end

return emp
