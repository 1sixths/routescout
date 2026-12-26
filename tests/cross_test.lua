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
local inUC = {}
for _, q in ipairs(seg.qs) do if q == 446 or q == 450 or q == 6324 then inUC[#inUC + 1] = q end end
print("UC pickups planned:", table.concat(inUC, ","))
-- solve the section with a hearth at the Sepulcher, ready
local sep = T.NearestInn(S.World(1421, 43.4, 41.6))
print("inn near Sepulcher:", sep and sep.name, sep and sep.ui)
local want = {} for _, q in ipairs(seg.qs) do want[q] = true end
local fps = {} for k in pairs(s.fps) do fps[k] = true end
local H = { w = S.World(sep.ui, sep.x, sep.y), inn = sep, readyAt = 0, cd = 3600 }
local steps, _, c = S.Section(RouteScoutSections[seg.id], want, { log = {}, L = 14, start = S.World(1421, 42.7, 41.0), pre = P.Prereqs,
  done = function() return false end, hearth = H,
  travel = function(a, b, h) return T.Time(a, b, { L = 14, fps = fps, hearth = h, t = h and math.huge or 0 }) end })
print(string.format("section %.0f min", c / 60))
for i, st in ipairs(steps) do
  local a = st.actions[1]
  if a.k == "fly" or a.k == "hearth" or (st.map ~= 1421) then print(" ", i, st.map, a.text) end
end
