-- appended to mock12 flow: ready quests from a later Tanaris section, test worth-it logic
local S = RouteScoutSections["440:57-63"]
local cand = {}
for _, st in ipairs(S) do for _, a in ipairs(st.actions) do if a.k == "turnin" then cand[#cand + 1] = a end end end
local log = {}
for i = 1, math.min(3, #cand) do log[cand[i].q] = { obj = {}, done = true } end
RouteScout.ReadQuestLog = function() return log end
local qx = RouteScout.Planner.QuestXP; RouteScout.Planner.QuestXP = function(q, L) if log[q] then return 100 end return qx(q, L) end
RouteScout.Path.DB().sugg = nil; RouteScout.Path.Recalc(); advance(2)
local r = RouteScout.Path.Route()
for i, st in ipairs(r.steps) do
  for _, a in ipairs(st.actions) do
    if a.k == "note" or (a.k == "turnin" and log[a.q]) then print("step", i, a.k, a.text) end
  end
end
print("errors", RouteScoutDB.errors and #RouteScoutDB.errors or 0)
