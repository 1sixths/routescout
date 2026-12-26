dofile("/home/claude/RouteScout/RouteScout_Sections.lua")
local seen = {}
for id, sec in pairs(RouteScoutSections) do
  for _, st in ipairs(sec) do for _, a in ipairs(st.actions) do
    if not seen[a.k] then seen[a.k] = true
      local f = {} for k, v in pairs(a) do f[#f + 1] = k .. "=" .. (type(v) == "table" and "{..}" or tostring(v)) end
      print(id, table.concat(f, " | "))
    end
  end end
end
