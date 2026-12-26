RouteScout = { Say = function() end } RouteScoutDB = { settings = {} }
debugprofilestop = function() return os.clock() * 1000 end
local fac = arg[1]
function UnitFactionGroup() return fac end
dofile("/home/claude/RouteScout/RouteScout_World.lua")
dofile("/home/claude/RouteScout/RouteScout_WorldAlliance.lua")
dofile("/home/claude/RouteScout/RouteScout_Planner.lua")
local P = RouteScout.Planner; P.Init()
for _, comf in ipairs({ "easier", "medium", "harder" }) do
  RouteScoutDB.settings.comfort = comf
  if P.SetComfort then P.SetComfort(comf) end
  local info = fac == "Alliance" and { level = 1, xp = 0, race = "Gnome", completed = {}, zone = 1, world = { 0, -6214, 329 } }
    or { level = 1, xp = 0, race = "Scourge", completed = {}, zone = 85, world = { 0, 2331, 774 } }
  local res = P.Plan(P.CharacterState(info), {}, nil)
  local gm, tot, segs = 0, 0, {}
  for _, p in ipairs(res.best.path) do
    tot = tot + (p.min or 0)
    if p.id == "grind" then gm = gm + p.min; segs[#segs + 1] = p.L0 .. ">" .. p.L1 .. string.format("(%dm)", math.floor(p.min + 0.5)) end
  end
  print(string.format("%s %-6s total %.0f h, grind %.1f h (%.0f%%): %s", fac, comf, tot / 60, gm / 60, gm / tot * 100, table.concat(segs, " ")))
end
