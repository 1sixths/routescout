PLANNER='/home/claude/test/planner60.lua'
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
dofile(PLANNER)
dofile("/home/claude/RouteScout/RouteScout_Solve.lua")
dofile("/home/claude/RouteScout/RouteScout_Travel.lua")
local P = RouteScout.Planner; P.Init()
local function rows(label, info)
  local s = P.CharacterState(info)
  local res = P.Plan(s, {}, nil)
  local out = {}
  for i, r in ipairs(res.rows) do
    local o = r.o
    local rate = o.xp / (o.secs + o.tr) * 3.6
    if o.c.dungeon or i <= 2 then out[#out + 1] = string.format("%d.%s %.1fk/h (~%dm)", i, o.c.label:gsub("Dungeon: ", "D:"), rate, math.floor((o.secs + o.tr) / 60)) end
  end
  print(label, table.concat(out, " | "))
end
local H = SAVED.chars["Hullyboe-Forever"]
local hc = {} for _, q in pairs(H.completed) do hc[#hc + 1] = q end
local hl = {} for q in pairs(H.questLog) do hl[#hl + 1] = q end
rows("Hully 16", { level = 16, xp = H.xp, race = "Scourge", completed = hc, log = hl, zone = 130, world = RouteScout.Solve.World(1421, 42.7, 41.1), taxi = H.taxi })
local k = SAVED.chars["Skum-Forever"]
local kc = {} for _, q in pairs(k.completed) do kc[#kc + 1] = q end
rows("Skum 45", { level = 45, xp = k.xp, race = "Scourge", completed = kc, log = {}, zone = 16591, world = RouteScout.Solve.World(2548, 58, 45), taxi = k.taxi })
for _, L in ipairs({ 20, 28, 38 }) do
  rows("fresh-ish L" .. L, { level = L, xp = 0, race = "Scourge", completed = {}, log = {}, zone = 17, world = RouteScout.Solve.World(1413, 52, 30), taxi = {} })
end
