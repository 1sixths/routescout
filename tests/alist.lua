function UnitFactionGroup() return "Alliance" end
RouteScout = {} RouteScoutDB = { settings = {} }
dofile("/home/claude/RouteScout/RouteScout_WorldAlliance.lua")
for _, c in ipairs(RouteScoutWorldAlliance.chunks) do io.write(string.format("%s %s %d-%d q%d | ", c.id, c.name, c.lo, c.hi, #c.q)) end
