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
dofile("/home/claude/test/planner_dbg3.lua")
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
local s = P.CharacterState({ level = 1, xp = 0, race = "Scourge", completed = {}, log = {}, zone = 85, world = { 0, 2331, 774 }, taxi = {} })
local t0 = os.clock()
local res = P.Plan(s, {}, nil)
local n, list = 0, {}
for _, seg in ipairs(res.best.path) do
  local c = seg.id ~= "grind" and P.Chunk(seg.id)
  if c then
    local ext = {}
    for _, e in ipairs(c.q) do if e[13] then for _, q in ipairs(seg.qs) do if q == e[1] then ext[#ext + 1] = q end end end end
    if #ext > 0 then n = n + #ext; list[#list + 1] = seg.name .. ":" .. table.concat(ext, ",") end
  end
end
print(string.format("fresh undead %.3f h, cpu %.1fs, quests picked up elsewhere: %d", res.best.t / 3600, os.clock() - t0, n))
print(table.concat(list, " | "))
local n = 0
for _, seg in ipairs(res.best.path) do for _, q in ipairs(seg.qs or {}) do if TRIPQ and TRIPQ[q] then n = n + 1; io.write(seg.name, ":", q, " ") end end end
print("\nquests in the final plan that ever came in via a priced trip:", n)
