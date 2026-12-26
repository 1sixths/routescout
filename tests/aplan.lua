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
function UnitFactionGroup() return "Alliance" end
dofile("/home/claude/RouteScout/RouteScout_World.lua")
dofile("/home/claude/RouteScout/RouteScout_WorldAlliance.lua")
dofile("/home/claude/RouteScout/RouteScout_SectionsAlliance.lua")
dofile("/home/claude/RouteScout/RouteScout_Planner.lua")
dofile("/home/claude/RouteScout/RouteScout_Solve.lua")
dofile("/home/claude/RouteScout/RouteScout_Travel.lua")
local P = RouteScout.Planner; P.Init()
local T, S = RouteScout.Travel, RouteScout.Solve
local function run(label, set)
  for k, v in pairs(set or {}) do RouteScoutDB.settings[k] = v end
  P.Init()
  local s = P.CharacterState({ level = 1, xp = 0, race = "Gnome", completed = {}, log = {}, zone = 1, world = { 0, -6214, 329 }, taxi = {} })
  local t0 = os.clock()
  local res = P.Plan(s, {}, nil)
  local g, dn, line = 0, {}, {}
  for _, seg in ipairs(res.best.path) do
    if seg.id == "grind" then g = g + seg.min; line[#line + 1] = string.format("grind %d>%d %dm", seg.L0, seg.L1, math.floor(seg.min))
    elseif seg.id:sub(1, 3) == "dg:" then dn[#dn + 1] = string.format("%s %d>%d %dm", seg.name, seg.L0, seg.L1, math.floor(seg.min)) end
  end
  print(string.format("%s: %.1f h, grind %.1f h, cpu %.1fs", label, res.best.t / 3600, g / 60, os.clock() - t0))
  print("  dungeons: " .. table.concat(dn, " | "))
  print("  grinding: " .. table.concat(line, " | "))
end
run("Alliance medium, dungeons on", { comfort = "medium" })
run("Alliance medium, dungeons never", { dungeons = "never" })
RouteScoutDB.settings.dungeons = "suggest"; P.Init()
local s = P.CharacterState({ level = 1, xp = 0, race = "Gnome", completed = {}, log = {}, zone = 1, world = { 0, -6214, 329 }, taxi = {} })
local res = P.Plan(s, {}, nil)
local done = {}
for _, seg in ipairs(res.best.path) do
  if seg.L0 >= 46 then break end
  for _, q in ipairs(seg.qs or {}) do done[q] = true end
end
local n = 0
for _, c in ipairs(P.Chunks()) do
  if not c.dungeon and c.hi >= 42 and c.lo <= 52 then
    local left, avail = 0, 0
    for _, e in ipairs(c.q) do if not done[e[1]] then left = left + 1; if e[3] <= 47 then avail = avail + 1 end end end
    io.write(string.format("%s %d-%d: %d quests, %d not done, %d req<=47\n", c.label, c.lo, c.hi, #c.q, left, avail))
  end
end
