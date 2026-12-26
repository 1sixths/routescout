RouteScout = { Say = function() end }
RouteScoutDB = { settings = {} }
debugprofilestop = function() return os.clock() * 1000 end
dofile("/home/claude/RouteScout/RouteScout_World.lua")
dofile("/home/claude/RouteScout/RouteScout_Planner.lua")
local P = RouteScout.Planner; P.Init()
local I = P._internals
local s = P.CharacterState({ level = 1, xp = 0, race = "Scourge", completed = {}, zone = 85, world = { 0, 2331, 774 } })
local function show(L, zone)
  s.L = L; s.zone = zone or 85
  for _, c in ipairs(P.Chunks()) do
    if c.lo <= L + 3 and c.hi >= L - 5 then
      local o = I.makeOpt(s, c)
      print(L, c.id, c.name, o and #o.qs or "-", o and math.floor(o.xp/(o.secs+o.tr)*3600) or "")
    end
  end
end
show(12)
