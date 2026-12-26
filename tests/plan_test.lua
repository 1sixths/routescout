RouteScout = { Say = function(f, ...) print(string.format(f, ...)) end }
RouteScoutDB = { settings = {} }
debugprofilestop = function() return os.clock() * 1000 end
dofile("/home/claude/RouteScout/RouteScout_World.lua")
dofile("/home/claude/RouteScout/RouteScout_Planner.lua")
local P = RouteScout.Planner
assert(P.Init())
print("sections", #P.Chunks())
local function run(info, label)
  local t0 = os.clock()
  local s = P.CharacterState(info)
  local res = P.Plan(s, {}, nil)
  print(string.format("%s: %.1f h, %d segs, %.2fs cpu", label, res.best.t / 3600, #res.best.path, os.clock() - t0))
  local line = {}
  for i, p in ipairs(res.best.path) do if i <= 12 then line[#line + 1] = string.format("%s %d>%d", p.name, p.L0, p.L1) end end
  print("  " .. table.concat(line, " | "))
  for i, r in ipairs(res.rows) do if i <= 5 then print(string.format("   option %s best=%s +%d L1=%d", r.o.c.name, tostring(r.best), r.d, r.L1)) end end
  return res, s
end
run({ level = 1, xp = 0, race = "Scourge", completed = {}, zone = 85, world = { 0, 2331, 774 } }, "fresh")
local comp = {}
for id in io.open("/home/claude/test/skum_done.txt"):read("*a"):gmatch("%d+") do comp[#comp + 1] = tonumber(id) end
print("skum completed", #comp)
local res, s = run({ level = 45, xp = 70764, race = "Scourge", completed = comp, zone = 16591, world = { 0, -8000, -4500 },
  taxi = { [10] = 1, [11] = 1, [13] = 1, [17] = 1, [18] = 1, [20] = 1, [21] = 1, [3203] = 0 } }, "skum")
-- lock test: take the suggestion's first step, plan again with prev = rest
local first = res.best.path[1]
local t0 = os.clock()
local res2 = P.Plan(s, { first.id }, (function() local r = {} for i = 2, #res.best.path do r[#r + 1] = res.best.path[i] end return r end)())
print(string.format("after picking suggested %s: %.2f h (was %.2f h), %.2fs", first.name, res2.best.t / 3600, res.best.t / 3600, os.clock() - t0))
local tt = P.ComfortTotals(s)
print(string.format("comfort: harder %.1f medium %.1f easier %.1f", tt.harder / 3600, tt.medium / 3600, tt.easier / 3600))
