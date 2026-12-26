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
local function show(label, info)
  local s = P.CharacterState(info)
  local t0 = os.clock()
  local res = P.Plan(s, {}, nil)
  print(string.format("%s (%.1fs): rough %.0f h", label, os.clock() - t0, res.best.t / 3600))
  for i, r in ipairs(res.rows) do if i <= 5 then
    print(string.format("   %d %-26s ~%dm  %.1fk XP/h  -> L%d %s", i, r.o.c.label, math.floor((r.o.secs + r.o.tr) / 60), r.o.xp / (r.o.secs + r.o.tr) * 3.6, r.L1, r.usual and "(usual next)" or "")) end end
end
-- level 6 undead, Deathknell done-ish (completed the starter quests below level 5)
local done6 = {}
for _, c in ipairs(P.Chunks()) do if c.z == 85 and c.lo <= 2 then for _, e in ipairs(c.q) do if e[2] <= 4 then done6[#done6 + 1] = e[1] end end end end
show("Level 6 Undead in Tirisfal", { level = 6, xp = 0, race = "Scourge", completed = done6, log = {}, zone = 85, world = RouteScout.Solve.World(1420, 38, 56), taxi = {} })
local k = SAVED.chars["Skum-Forever"]
local comp = {} for _, q in pairs(k.completed) do comp[#comp + 1] = q end
local lg = {} for q in pairs(k.questLog or {}) do lg[#lg + 1] = q end
local pos = k.pos or {}
show(string.format("Skum (level %d, %s)", k.level, tostring(pos.zone)), { level = k.level, xp = k.xp, race = "Scourge", completed = comp, log = lg, zone = 0, world = pos.map and RouteScout.Solve.World(pos.map, (pos.x or .5) * 100, (pos.y or .5) * 100) or nil, taxi = k.taxi })
local s = P.CharacterState({ level = k.level, xp = k.xp, race = "Scourge", completed = comp, log = lg, zone = 0, taxi = k.taxi })
local res = P.Plan(s, {}, nil)
for _, r in ipairs(res.rows) do if r.o.c.label:find("Riverglades") then
  print(r.o.c.label, r.o.c.id)
  local inlog = {} for _, q in ipairs(lg) do inlog[q] = true end
  for _, q in ipairs(r.o.qs) do
    local e = r.o.c.byQ[q]
    print("  ", q, P.QuestName(q), "ql", e and e[2], "start", e and e[4], inlog[q] and "IN LOG" or "", e and e[14] == 1 and "extra" or "")
  end
end end
