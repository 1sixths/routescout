dofile("/home/claude/RouteScout/RouteScout_Sections.lua")
for i, st in ipairs(RouteScoutSections["130:10-16"]) do
  for _, a in ipairs(st.actions) do
    if a.q == 422 or a.q == 91921 or a.q == 423 then print(i, a.k, a.q, a.text, a.map, a.x, a.y) end
  end
end
print("steps", #RouteScoutSections["130:10-16"])
