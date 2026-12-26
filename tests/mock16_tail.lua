-- lock / re-order checks (v0.3.10)
local segs = P.Segments()
local c1 = RouteScout.Planner.Chunk(segs[1].id)
print("first seg", segs[1].id, "entry map", c1.eu[1])
C_Map.GetBestMapForUnit = function() return c1.eu[1] end
C_Map.GetPlayerMapPosition = function() return {GetXY=function() return c1.eu[2] / 100, c1.eu[3] / 100 end} end
local G = RouteScout.Guide
G.Reload()
local d = P.DB()
print("lock", d.lock and d.lock.seg, d.lock and #d.lock.keys, "v", d.lock and d.lock.v)
local gen1 = RouteScoutDB.guides[UnitName("player")].generated
G.Reload()
print("reload keeps generated:", RouteScoutDB.guides[UnitName("player")].generated == gen1, "v", d.lock.v)
local said = {}
local oldSay = RouteScout.Say
RouteScout.Say = function(f, ...) said[#said + 1] = string.format(f, ...) end
SlashCmdList.ROUTESCOUT("reorder")
print("after /rscout reorder v", d.lock.v, "generated changed:", RouteScoutDB.guides[UnitName("player")].generated ~= gen1, "said:", said[1])
print("guide:", G.Status())
P.ClearPicks()
print("lock after clear picks:", d.lock)
RouteScout.Say = oldSay
