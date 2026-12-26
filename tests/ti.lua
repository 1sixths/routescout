dofile("/home/claude/RouteScout/RouteScout_World.lua")
for _, q in ipairs({447,6323,1359,411,440}) do local p = RouteScoutWorld.ti[q]; print(q, p and p[1], p and p[2], p and p[3], p and p[4]) end
for _, i in ipairs(RouteScoutWorld.inns) do if i.ui == 1458 or i.ui == 1420 then print("inn", i.name, i.ui, i.x, i.y) end end
