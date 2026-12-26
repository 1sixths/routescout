local lay, bands = RouteScout.Map._layout()
local n, rows = 0, {}
for id, g in pairs(lay) do n = n + 1; if g.route then rows[#rows+1] = {g.route, id, math.floor(g.x), math.floor(g.w)} end end
table.sort(rows, function(a,b) return a[1]<b[1] end)
for _, r in ipairs(rows) do print("ROUTE", r[1], r[2], r[3], r[4]) end
for _, b in ipairs(bands) do print("BAND", b.name, b.y) end
print("BOXES", n)
for _, w in ipairs(ALLW) do local t = rawget(w,"text") if w.shown and type(t)=="string" and (t:find("level %d+ to") ) then print("LV", t) end end
