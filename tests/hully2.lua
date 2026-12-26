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
local res = P.Plan(s, pathdb and pathdb.picks or {}, pathdb and pathdb.sugg)
print(string.format("plan %.1fs  %.1f h", os.clock() - t0, res.best.t / 3600))
t0 = os.clock(); local tr = P.Tree(res, 6, 2); print(string.format("tree %.1fs rows %d", os.clock() - t0, #tr))
local t = {} for i = 1, 8 do local p = res.best.path[i]; t[#t+1] = string.format("%s %d>%d %dm", p.id, p.L0, p.L1, math.floor(p.min)) end
print(table.concat(t, " | "))
for _, r in ipairs(tr) do local a = {} for _, x in ipairs(r.alts) do a[#a+1] = x.name .. " +" .. x.d end print("ROW", r.seg.name, table.concat(a, ", ")) end
local r2 = P.Plan(s, { "17:10-16" }, nil)
local t = {} for i = 1, 14 do local p = r2.best.path[i]; if p then t[#t+1] = string.format("%s %d>%d %dm", p.id, p.L0, p.L1, math.floor(p.min)) end end
print(string.format("Barrens first: %.1f h", r2.best.t/3600)); print(table.concat(t, " | "))
local t = {} for i = 9, 16 do local p = res.best.path[i]; if p then t[#t+1] = string.format("%s %d>%d %dm", p.id, p.L0, p.L1, math.floor(p.min)) end end
print("best cont: " .. table.concat(t, " | "))
local offer, makeOpt, step, complete, follow, options = P._dbg()
local root = res.root
local o = makeOpt(root, P.Chunk("17:10-16"))
print("root L", root.L, root.t, "opt", o and #o.qs, o and math.floor(o.secs/60), o and math.floor(o.tr/60))
local a1 = complete(step(root, o), 6, 5); print("complete(6,5) after barrens", a1.t/3600)
local a2 = complete(step(root, o), 8, 6); print("complete(8,6) after barrens", a2.t/3600)
local b1 = complete(root, 8, 6); print("complete(8,6) from root", b1.t/3600, b1.path[1].id)
print("res.best.t", res.best.t/3600, "root.t", root.t)
local r3 = P.Plan(s, { "17:10-16" }, nil); print("Plan with Barrens pick", r3.best.t/3600)
local r4 = P.Plan(s, { "130:10-16" }, nil); print("Plan with Silverpine pick", r4.best.t/3600)
local oS = makeOpt(root, P.Chunk("130:10-16"))
print("complete(8,6) after silverpine", complete(step(root, oS), 8, 6).t/3600, "(6,5)", complete(step(root, oS), 6, 5).t/3600)
