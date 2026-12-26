RouteScout = { Say = function() end }
RouteScoutDB = { settings = { comfort = "easier" } }
debugprofilestop = function() return os.clock() * 1000 end
function CreateVector2D(x,y) return {GetXY=function() return x,y end} end
C_Map = { GetWorldPosFromMapPos = function(id, v) local x, y = v:GetXY() return 0, CreateVector2D(x * 4000, y * 4000) end }
dofile("/home/claude/RouteScout/RouteScout_World.lua")
dofile("/home/claude/RouteScout/RouteScout_Sections.lua")
dofile("/home/claude/RouteScout/RouteScout_Planner.lua")
dofile("/home/claude/RouteScout/RouteScout_Solve.lua")
local P = RouteScout.Planner; P.Init()
local function ids(f) local t = {} for id in io.open(f):read("*a"):gmatch("%d+") do t[#t + 1] = tonumber(id) end return t end
local doneSet = {} for _, q in ipairs(ids("hully_done.txt")) do doneSet[q] = true end
local log = {}
for _, q in ipairs(ids("hully_log.txt")) do log[q] = { obj = {} } end
log[91921].done = true
log[422].obj = { { 0, 1, 0, "Remedy of Arugal: 0/1" } }
local s = P.CharacterState({ level = 14, xp = 10015, race = "Scourge", completed = ids("hully_done.txt"), log = ids("hully_log.txt"),
  zone = 130, world = { 0, 1100, 1650 }, taxi = { [10] = 0, [11] = 1 } })
local res = P.Plan(s, {}, nil)
local seg = res.best.path[1]
print("segment", seg.id, seg.name)
local want = {} for _, q in ipairs(seg.qs) do want[q] = true end
RouteScout.Solve.debug = function(r) for i, s in ipairs(r) do local p = {} for _, x in ipairs(s.preds) do for j, y in ipairs(r) do if y == x then p[#p+1] = j end end end print("R", i, s.q, s.kind, table.concat(p, ",")) end end
local steps, _, cost = RouteScout.Solve.Section(RouteScoutSections[seg.id], want, {
  log = log, L = 14, start = RouteScout.Solve.World(1421, 42.7, 41.0), pre = P.Prereqs,
  done = function(q) return doneSet[q] end })
print(string.format("est %.0f min", cost / 60))
for i, st in ipairs(steps) do
  local t = {}
  for _, a in ipairs(st.actions) do t[#t + 1] = a.q .. ":" .. (a.text or a.k):sub(1, 40) end
  print(string.format("%2d (%.1f,%.1f) %s", i, st.x or 0, st.y or 0, table.concat(t, " / ")))
end
