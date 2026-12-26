RouteScout = { Say = function() end }
RouteScoutDB = { settings = {} }
debugprofilestop = function() return os.clock() * 1000 end
dofile("/home/claude/RouteScout/RouteScout_World.lua")
dofile("/home/claude/RouteScout/RouteScout_Planner.lua")
local P = RouteScout.Planner; P.Init()
print("361 item quest?", P.IsItemQuest(361))
local s = P.CharacterState({ level = 1, xp = 0, race = "Scourge", completed = {}, zone = 85, world = { 0, 2331, 774 } })
local res = P.Plan(s, {}, nil)
print(string.format("fresh %.1f h", res.best.t / 3600))
