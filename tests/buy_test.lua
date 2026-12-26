dofile("/home/claude/test/mapxf.lua")
RouteScout = { Say = function() end } RouteScoutDB = { settings = { comfort = "medium" } }
debugprofilestop = function() return os.clock() * 1000 end
function GetTime() return 1000 end
function CreateFrame() return { SetScript = function() end, RegisterEvent = function() end } end
C_Timer = { After = function() end }
function CreateVector2D(x,y) return {GetXY=function() return x,y end} end
C_Map = { GetWorldPosFromMapPos = function(id, v) local m = MAPXF[id]; if not m then return nil end local x, y = v:GetXY(); x, y = x * 100, y * 100
  return m[1], CreateVector2D(m[2] + m[4] * x + m[5] * y, m[3] + m[6] * x + m[7] * y) end }
dofile("/home/claude/RouteScout/RouteScout_World.lua")
dofile("/home/claude/RouteScout/RouteScout_Planner.lua")
dofile("/home/claude/RouteScout/RouteScout_Solve.lua")
dofile("/home/claude/RouteScout/RouteScout_Travel.lua")
local P = RouteScout.Planner
local n = 0 for q, l in pairs(RouteScoutWorld.buy) do n = n + 1; if n <= 4 then print("buy", q, P.QuestName and "" or "", l[1][1], l[1][2], l[1][3]) end end
for _, b in ipairs({ "yes", "no" }) do
  RouteScoutDB.settings.buy = b; P.Init()
  local s = P.CharacterState({ level = 1, xp = 0, race = "Scourge", completed = {}, log = {}, zone = 85, world = { 0, 2331, 774 }, taxi = {} })
  local res = P.Plan(s, {}, nil)
  local cnt = 0
  for _, seg in ipairs(res.best.path) do for _, q in ipairs(seg.qs or {}) do local l = RouteScoutWorld.buy[q]; if l then for _, it in ipairs(l) do if it[3] == "a" then cnt = cnt + 1 end end end end end
  print(string.format("buy=%s: %.1f h, auction-house quests in plan: %d", b, res.best.t / 3600, cnt))
end
