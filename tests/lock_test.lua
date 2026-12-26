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
local S = RouteScout.Solve
local function ids(f) local t = {} for id in io.open(f):read("*a"):gmatch("%d+") do t[#t + 1] = tonumber(id) end return t end
local doneSet = {} for _, q in ipairs(ids("hully_done.txt")) do doneSet[q] = true end
local log = {}
for _, q in ipairs(ids("hully_log.txt")) do log[q] = { obj = {} } end
log[91921].done = true
log[422].obj = { { 0, 1, 0, "Remedy of Arugal: 0/1" } }
local s = P.CharacterState({ level = 14, xp = 10015, race = "Scourge", completed = ids("hully_done.txt"), log = ids("hully_log.txt"), ready = { 91921 },
  zone = 130, world = { 0, 1100, 1650 }, taxi = { [10] = 0, [11] = 1 } })
local seg = P.Plan(s, {}, nil).best.path[1]
local want = {} for _, q in ipairs(seg.qs) do want[q] = true end
local function run(x, y, keep, extra)
  local steps, _, c, info = S.Section(RouteScoutSections[seg.id], want, { log = log, L = 14, start = S.World(1421, x, y),
    pre = P.Prereqs, done = function(q) return doneSet[q] end, keep = keep, hold = extra and extra.hold, force = extra and extra.force })
  return steps, c, info
end
local st, c, i0 = run(42.7, 41.0)
print("fresh", math.floor(c / 60), "first:", st[1].actions[1].text)
local st, c, i = run(43.5, 41.0, i0.keys)
print("moved ~30yd:", "switched", i.switched, "first:", st[1].actions[1].text)
local st, c, i = run(53.0, 15.0, i0.keys)
print("walked to Quinn:", math.floor(i.keptC), math.floor(i.freshC), "switched", i.switched, "saved", i.saved and math.floor(i.saved), "first:", st[1].actions[1].text)
local st, c, i = run(53.0, 15.0, i0.keys, { hold = true })
print("at Quinn, cooldown:", "switched", i.switched)
local st, c, i = run(53.0, 15.0, i0.keys, { force = true })
print("at Quinn, forced:", "switched", i.switched, "first:", st[1].actions[1].text)
-- flip-flop check: from the new order, step back toward the middle
local _, _, iq = run(53.0, 15.0, i0.keys)
local _, _, ib = run(48, 28, iq.keys)
print("back at midpoint with new order:", "switched", ib.switched)
local function show(st) for k = 1, 5 do local a = st[k] print("   ", k, string.format("%.1f,%.1f", st[k].x, st[k].y), a.actions[1].text:sub(1,50)) end end
local st = run(53.0, 15.0, i0.keys) print("kept from Quinn") show(st)
local st = run(53.0, 15.0, i0.keys, {force=true}) print("fresh from Quinn") show(st)
local short = {} for n, k in ipairs(i0.keys) do if not k:match("^452:") then short[#short + 1] = k end end
local st, c, i = run(42.7, 41.0, short, { hold = true })
local pos for n, k in ipairs(i.keys) do if k:match("^452:pickup") then pos = n end end
print("new quest 452 slotted in:", "added", i.added, "at stop", pos, "switched", i.switched)
