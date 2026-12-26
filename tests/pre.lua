RouteScout = { Say = function() end } RouteScoutDB = { settings = {} }
debugprofilestop = function() return os.clock() * 1000 end
dofile("/home/claude/RouteScout/RouteScout_World.lua")
dofile("/home/claude/RouteScout/RouteScout_Planner.lua")
local P = RouteScout.Planner; P.Init()
for _, q in ipairs({422,423,424,439,438,99,1359,477,478,479,480}) do
  local a, b = P.Prereqs(q)
  print(q, a and table.concat(a, ",") or "nil", b and table.concat(b, ",") or "nil")
end
