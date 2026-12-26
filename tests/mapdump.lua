local lay, bands = RouteScout.Map._layout()
local f = io.open("/tmp/lay.tsv", "w")
for id, g in pairs(lay) do local c = RouteScout.Planner.Chunk(id); f:write(table.concat({id, (c.label or c.name), g.x, g.y, g.w, g.h, g.route or 0, g.L0 or 0, g.L1 or 0, math.floor(g.min or 0)}, "\t"), "\n") end
for _, b in ipairs(bands) do f:write(table.concat({"BAND", b.name, 0, b.y, 0, 0, 0, 0, 0, 0}, "\t"), "\n") end
f:close()
