dofile("/mnt/user-data/uploads/25099e61-RouteScout.lua")
for k, c in pairs(RouteScoutDB.chars) do
  if k:find("Skum") then
    local n = 0 for _ in pairs(c.completed or {}) do n = n + 1 end
    print(k, "level", c.level, "completed", n, "snapshot", c.snapshotTime, "95165", c.completed and c.completed[95165], "95124", c.completed and c.completed[95124], "94961", c.completed and c.completed[94961])
  end
end
