dofile("/home/claude/test/mapxf.lua")
local DBF = "/mnt/user-data/uploads/25099e61-RouteScout.lua"
dofile(DBF)
local SAVED = RouteScoutDB
RouteScout = { Say = function() end }
RouteScoutDB = { settings = SAVED.settings or {} }
debugprofilestop = function() return os.clock() * 1000 end
function GetTime() return 1000 end
function UnitFactionGroup() return "Horde" end
function CreateFrame() return { SetScript = function() end, RegisterEvent = function() end } end
C_Timer = { After = function() end }
function CreateVector2D(x,y) return {GetXY=function() return x,y end} end
C_Map = { GetWorldPosFromMapPos = function(id, v) local m = MAPXF[id]; if not m then return nil end local x, y = v:GetXY(); x, y = x * 100, y * 100
  return m[1], CreateVector2D(m[2] + m[4] * x + m[5] * y, m[3] + m[6] * x + m[7] * y) end }
dofile("/home/claude/RouteScout/RouteScout_World.lua")
dofile("/home/claude/RouteScout/RouteScout_Next.lua")
dofile("/home/claude/RouteScout/RouteScout_Planner.lua")
dofile("/home/claude/RouteScout/RouteScout_Solve.lua")
dofile("/home/claude/RouteScout/RouteScout_Travel.lua")
local P = RouteScout.Planner; P.Init()
local c = SAVED.chars["Hullyboe-Forever"]
local comp = {} for _, q in pairs(c.completed) do comp[#comp + 1] = q end
local log = {} for q in pairs(c.questLog) do log[#log + 1] = q end
print("settings:", (SAVED.settings or {}).comfort, "#completed", #comp, "#log", #log)
local pathdb
for k, v in pairs(SAVED.path or {}) do if k:find("Hully") then pathdb = v end end
print("picks", pathdb and #pathdb.picks, "sugg", pathdb and pathdb.sugg and #pathdb.sugg)
if pathdb and pathdb.sugg then local t = {} for i, p in ipairs(pathdb.sugg) do t[#t + 1] = tostring(p.id) .. (P.Chunk(p.id) and "" or "(gone)") end print(table.concat(t, " ")) end
local rd = {} for q, e in pairs(c.questLog) do local all = e.done; if not all and e.obj and #e.obj > 0 then all = true for _, o in ipairs(e.obj) do if o[3] ~= 1 then all = false end end end if all then rd[#rd+1] = q end end
local W0 = RouteScout.Solve.World(1421, 42.69, 41.13)
local s = P.CharacterState({ level = c.level, xp = c.xp, race = "Scourge", completed = comp, log = log, ready = rd, zone = 130, world = W0, taxi = c.taxi })
local t0 = os.clock()
local res = P.Plan(s, {}, nil)
for i, r in ipairs(res.rows) do
  local o = r.o
  print(string.format("%d %-28s score %.0f/h  rate %.0f/h  quests %d  here %dm travel %dm  pen %dm  L->%d usual=%s", i, o.c.label, r.score*3600, o.rate*3600, #o.qs, math.floor(o.secs/60), math.floor(o.tr/60), math.floor(o.pen/60), r.L1, tostring(r.usual)))
end
print("zone", s.zone)
for _, r in ipairs(res.rows) do if r.o.c.label:find("Silverpine") then for _, q in ipairs(r.o.qs) do print("  SP", q, P.QuestName(q)) end end end
local inl = {} for _, q in ipairs(log) do inl[#inl+1] = q .. ":" .. tostring(P.QuestName(q)) end print("log:", table.concat(inl, ", "))
