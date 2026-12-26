RouteScout = { Say = function() end } RouteScoutDB = { settings = { comfort = "medium" } }
debugprofilestop = function() return os.clock() * 1000 end
function UnitFactionGroup() return "Horde" end
dofile("/home/claude/RouteScout/RouteScout_World.lua")
dofile("/home/claude/test/planner_dbg.lua")
local P = RouteScout.Planner; P.Init()
local offer, makeOpt, step, complete = P._dbg()
local s0 = P.CharacterState({ level = 1, xp = 0, race = "Scourge", completed = {}, zone = 85, world = { 0, 2331, 774 } })
local res = P.Plan(s0, {}, nil)
-- replay path until level 25, then inspect
local x = s0
local done = {}
for _, p in ipairs(res.best.path) do
  if p.L0 >= 25 then break end
  for _, q in ipairs(p.qs) do done[q] = true end
  print(p.name, p.L0, p.L1, #p.qs)
end
x.L = 25; x.X = 0
x.added = done
for _, c in ipairs(P.Chunks()) do
  if c.hi >= 20 and c.lo <= 30 then
    local nq, why = 0, {}
    local isD = 0
    for _, e in ipairs(c.q) do if done[e[1]] then isD = isD + 1 end end
    local secs, xp, qs = offer(c, x, 1)
    print(string.format("  %-28s %d-%d quests %d  done %d  available-now %d", c.label or c.name, c.lo, c.hi, #c.q, isD, qs and #qs or 0))
  end
end
