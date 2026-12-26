RouteScout = { Say = function() end } RouteScoutDB = { settings = { comfort = "medium" } }
debugprofilestop = function() return os.clock() * 1000 end
function UnitFactionGroup() return "Horde" end
dofile("/home/claude/RouteScout/RouteScout_World.lua")
dofile("/home/claude/RouteScout/RouteScout_Planner.lua")
local P = RouteScout.Planner; P.Init()
for _, pc in ipairs({ { "no data", nil }, { "slow (kill 1.4)", { kill = 1.4, xr = 1.0 } }, { "fast quester (0.8)", { kill = 0.8, xr = 1.0 } },
  { "AoE mage-ish (grind 0.6, xr 1.2)", { kill = 0.8, grind = 0.6, xr = 1.2 } } }) do
  P.SetPace(pc[2])
  local res = P.Plan(P.CharacterState({ level = 1, xp = 0, race = "Scourge", completed = {}, zone = 85, world = { 0, 2331, 774 } }), {}, nil)
  local gm, tot = 0, 0
  for _, p in ipairs(res.best.path) do tot = tot + p.min; if p.id == "grind" then gm = gm + p.min end end
  print(string.format("%-34s total %.0f h, grind %.1f h", pc[1], tot / 60, gm / 60))
end
