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
local s = P.CharacterState({ level = 14, xp = 10015, race = "Scourge", completed = done, log = ids("hully_log.txt"), ready = { 91921 },
  zone = 130, world = { 0, 1100, 1650 }, taxi = { [10] = 0, [11] = 1 } })
local res = P.Plan(s, {}, nil)
local seg = res.best.path[1]
print(string.format("%.1f h", res.best.t / 3600), seg.name, #seg.qs)
local function run(label, set)
  for k, v in pairs(set or {}) do RouteScoutDB.settings[k] = v end
  P.Init()
  local s = P.CharacterState({ level = 1, xp = 0, race = "Scourge", completed = {}, log = {}, zone = 85, world = { 0, 2331, 774 }, taxi = {} })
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
run("Horde medium, dungeons on", { comfort = "medium" })
run("Horde medium, dungeons never", { dungeons = "never" })
