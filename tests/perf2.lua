dofile("/home/claude/test/prof.lua")
dofile("/home/claude/test/mapxf.lua")
RouteScout = { Say = function() end } RouteScoutDB = { settings = { comfort = "easier" } }
debugprofilestop = function() return os.clock() * 1000 end
function GetTime() return 1000 end
function CreateFrame() return { SetScript = function() end, RegisterEvent = function() end } end
C_Timer = { After = function() end }
function CreateVector2D(x,y) return {GetXY=function() return x,y end} end
C_Map = { GetWorldPosFromMapPos = function(id, v)
  local m = MAPXF[id]; if not m then return nil end
  local x, y = v:GetXY(); x, y = x * 100, y * 100
  return m[1], CreateVector2D(m[2] + m[4] * x + m[5] * y, m[3] + m[6] * x + m[7] * y) end }
dofile("/home/claude/RouteScout/RouteScout_World.lua")
dofile("/home/claude/RouteScout/RouteScout_Sections.lua")
dofile("/home/claude/RouteScout/RouteScout_Planner.lua")
dofile("/home/claude/RouteScout/RouteScout_Solve.lua")
dofile("/home/claude/RouteScout/RouteScout_Travel.lua")
local P = RouteScout.Planner; P.Init()
local T, S = RouteScout.Travel, RouteScout.Solve
local function ids(f) local t = {} for id in io.open(f):read("*a"):gmatch("%d+") do t[#t + 1] = tonumber(id) end return t end
local done = ids("hully_done.txt")
local fpids = {}
for i, f in ipairs(RouteScoutWorld.travel.fps) do if i <= 12 then fpids[f.id] = 0 end end
for _, dg in ipairs({ "never" }) do PROF_START()
  RouteScoutDB.settings.dungeons = dg; P.Init()
  local s = P.CharacterState({ level = 16, xp = 0, race = "Scourge", completed = ids("hully_done.txt"), log = ids("hully_log.txt"), zone = 130, world = { 0, 1100, 1650 }, taxi = fpids })
  local t0 = os.clock(); local res = P.Plan(s, {}, nil); local t1 = os.clock()
  local tree = P.Tree(res, 6, 2); local t2 = os.clock()
  local ct = P.ComfortTotals(res.root); local t3 = os.clock()
  print(dg, string.format("plan %.1fs tree %.1fs comfort %.1fs  total %.1f h", t1 - t0, t2 - t1, t3 - t2, res.best.t / 3600))
end PROF_STOP()
