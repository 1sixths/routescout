dofile("/mnt/user-data/uploads/25099e61-RouteScout.lua")
local c = RouteScoutDB.chars["Skum-Forever"]
local ids = {} for q in pairs(c.completed) do if q >= 94900 and q <= 96200 then ids[#ids+1] = q end end
table.sort(ids) print(#ids, table.concat(ids, ","))
