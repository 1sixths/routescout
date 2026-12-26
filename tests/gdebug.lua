RouteScout = { Say = function() end } RouteScoutDB = { settings = {} }
debugprofilestop = function() return os.clock() * 1000 end
function UnitFactionGroup() return "Alliance" end
dofile("/home/claude/RouteScout/RouteScout_WorldAlliance.lua")
dofile("/home/claude/RouteScout/RouteScout_Planner.lua")
local P = RouteScout.Planner; P.Init()
local s = P.CharacterState({ level = 1, xp = 0, race = "Gnome", completed = {}, zone = 1, world = { 0, -6214, 329 } })
print("pos", s.pos, "zone", s.zone)
local res = P.Plan(s, {}, nil)
for i, r in ipairs(res.rows) do if i <= 2 then print(r.o.c.name, r.o.c.id, r.best, r.d, r.L1, r.o.secs, r.o.xp, r.o.tr) end end
for _, r in ipairs(res.rows) do end
local root = res.root
