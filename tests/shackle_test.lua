RouteScout = { Say = function() end } RouteScoutDB = { settings = { comfort = "easier" } }
debugprofilestop = function() return os.clock() * 1000 end
function CreateVector2D(x,y) return {GetXY=function() return x,y end} end
C_Map = { GetWorldPosFromMapPos = function(id, v) local x, y = v:GetXY() return 0, CreateVector2D(x * 4000, y * 4000) end }
dofile("/home/claude/RouteScout/RouteScout_World.lua")
dofile("/home/claude/RouteScout/RouteScout_Sections.lua")
dofile("/home/claude/RouteScout/RouteScout_Planner.lua")
dofile("/home/claude/RouteScout/RouteScout_Solve.lua")
local P = RouteScout.Planner; P.Init()
local S = RouteScout.Solve
local sec = RouteScoutSections["130:10-16"]
for _, st in ipairs(sec) do for _, a in ipairs(st.actions) do if a.q == 423 and a.k == "kill" then print("423 action", a.x, a.y, a.text) end end end
local want = {} for _, q in ipairs({423, 424, 91921, 425, 438, 439, 477, 478, 479, 99}) do want[q] = true end
local log = { [423] = { obj = { { 6, 6, 1, "Glutton Shackle: 6/6" }, { 2, 3, 0, "Darksoul Shackle: 2/3" } } }, [91921] = { done = true, obj = {} }, [438] = { obj = {} }, [477] = { obj = {} } }
local function show(steps) for i = 1, 3 do local st = steps[i]; if st then print("  ", i, st.x, st.y, st.actions[1].text) end end end
local here = S.World(1421, 43.5, 30.5)
local steps = S.Section(sec, want, { log = log, L = 15, start = here, here = here, pre = P.Prereqs, done = function() return false end })
print("standing among the Gluttons with Darksoul 2/3:"); show(steps)
local steps = S.Section(sec, want, { log = log, L = 15, start = S.World(1421, 53, 15), here = S.World(1421, 53, 15), pre = P.Prereqs, done = function() return false end })
print("standing at Quinn (far):"); show(steps)
