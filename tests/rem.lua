RouteScout = { Say = function() end }
RouteScoutDB = { settings = {} }
debugprofilestop = function() return os.clock() * 1000 end
dofile("/home/claude/RouteScout/RouteScout_World.lua")
dofile("/home/claude/RouteScout/RouteScout_Planner.lua")
local P = RouteScout.Planner; P.Init()
local s = P.CharacterState({ level = 1, xp = 0, race = "Scourge", completed = {}, zone = 85, world = { 0, 2331, 774 } })
local res = P.Plan(s, {}, nil)
local T = res.best.t
local t, at = 0, {}
for _, p in ipairs(res.best.path) do t = t + p.min * 60; for l = p.L0 + 1, p.L1 do at[l] = at[l] or t end end
for _, L in ipairs({14, 20, 24, 33, 40}) do print(L, string.format("%.1f h left", (T - (at[L] or 0)) / 3600)) end
print("total", T / 3600)
