RouteScout = { Say = function(f, ...) print(string.format(f, ...)) end }
RouteScoutDB = { settings = {} }
debugprofilestop = function() return os.clock() * 1000 end
function UnitFactionGroup() return "Alliance" end
dofile("/home/claude/RouteScout/RouteScout_World.lua")
dofile("/home/claude/RouteScout/RouteScout_WorldAlliance.lua")
dofile("/home/claude/RouteScout/RouteScout_Planner.lua")
local P = RouteScout.Planner
assert(P.Init())
print("sections", #P.Chunks(), "horde data dropped:", RouteScoutWorldAlliance == nil)
local function run(info, label)
  local t0 = os.clock()
  local s = P.CharacterState(info)
  local res = P.Plan(s, {}, nil)
  print(string.format("%s: %.1f h, %d segs, %.2fs cpu", label, res.best.t / 3600, #res.best.path, os.clock() - t0))
  local line = {}
  for i, p in ipairs(res.best.path) do line[#line + 1] = string.format("%s %d>%d", p.name, p.L0, p.L1) end
  print("  " .. table.concat(line, " | "))
end
run({ level = 1, xp = 0, race = "Gnome", completed = {}, zone = 1, world = { 0, -6214, 329 } }, "fresh gnome")
run({ level = 1, xp = 0, race = "Human", completed = {}, zone = 12, world = { 0, -8911, -137 } }, "fresh human")
run({ level = 1, xp = 0, race = "NightElf", completed = {}, zone = 141, world = { 1, 10327, 825 } }, "fresh night elf")
run({ level = 22, xp = 5000, race = "Gnome", completed = {}, zone = 11, world = { 0, -3787, -836 } }, "gnome 22 in Wetlands (no quest history)")
