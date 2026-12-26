RouteScout = { Say = function() end }
RouteScoutDB = { settings = { comfort = "easier" } }
debugprofilestop = function() return os.clock() * 1000 end
dofile("/home/claude/RouteScout/RouteScout_World.lua")
dofile("/home/claude/RouteScout/RouteScout_Planner.lua")
local P = RouteScout.Planner; P.Init()
local function ids(f) local t = {} for id in io.open(f):read("*a"):gmatch("%d+") do t[#t + 1] = tonumber(id) end return t end
-- world position of the Sepulcher (Silverpine map 1421 at 42.7, 41.0) from the map data
local s = P.CharacterState({ level = 14, xp = 10015, race = "Scourge", completed = ids("hully_done.txt"), log = ids("hully_log.txt"), ready = { 91921 },
  zone = 130, world = { 0, 1100, 1650 }, taxi = { [10] = 0, [11] = 1 } })
local res = P.Plan(s, {}, nil)
local line = {}
for i, p in ipairs(res.best.path) do if i <= 6 then line[#line + 1] = string.format("%s %d>%d", p.name, p.L0, p.L1) end end
print(string.format("%.1f h: %s", res.best.t / 3600, table.concat(line, " | ")))
local qs = {}
for _, q in ipairs(res.best.path[1].qs) do qs[q] = true end
print("Arugal 422 planned in first section:", qs[422] and "yes" or "no", " Quinn 91921:", qs[91921] and "yes" or "no")
local r2 = P.Plan(s, { "130:10-16" }, nil)
print(string.format("forced Silverpine first: %.1f h", r2.best.t / 3600))
for i, r in ipairs(res.rows) do if i == 1 then print("row1", r.o.c.name, r.best, r.d) end end
