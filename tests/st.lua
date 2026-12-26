dofile("/mnt/user-data/uploads/25099e61-RouteScout.lua")
local c = RouteScoutDB.chars["Hullyboe-Forever"]
print(c.pos.map, c.pos.x, c.pos.y, c.bindLocation)
local r = {} for q, e in pairs(c.questLog) do local all = e.done; if not all and e.obj and #e.obj > 0 then all = true for _, o in ipairs(e.obj) do if o[3] ~= 1 then all = false end end end if all then r[#r+1] = q end end
print("ready", table.concat(r, ","))
