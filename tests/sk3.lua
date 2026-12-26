dofile("/mnt/user-data/uploads/25099e61-RouteScout.lua")
local c = RouteScoutDB.chars["Skum-Forever"]
for _, q in ipairs({95141, 95144, 95162, 95163, 95118, 95119, 95254, 96294}) do print(q, c.completed[q]) end
local t = 0 for q, v in pairs(c.completed) do t = t + 1; if t < 4 then print("sample", q, v) end end
