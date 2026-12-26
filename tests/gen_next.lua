-- Offline: the usual next choices from points along strong reference paths (full search).
local FAC = arg[1] or "Horde"
dofile("/home/claude/test/mapxf.lua")
RouteScout = { Say = function() end } RouteScoutDB = { settings = { comfort = "medium", dungeons = "never" } }
debugprofilestop = function() return os.clock() * 1000 end
function GetTime() return 1000 end
function UnitFactionGroup() return FAC end
function CreateFrame() return { SetScript = function() end, RegisterEvent = function() end } end
C_Timer = { After = function() end }
function CreateVector2D(x,y) return {GetXY=function() return x,y end} end
C_Map = { GetWorldPosFromMapPos = function(id, v) local m = MAPXF[id]; if not m then return nil end local x, y = v:GetXY(); x, y = x * 100, y * 100
  return m[1], CreateVector2D(m[2] + m[4] * x + m[5] * y, m[3] + m[6] * x + m[7] * y) end }
dofile("/home/claude/RouteScout/RouteScout_World.lua")
if FAC == "Alliance" then dofile("/home/claude/RouteScout/RouteScout_WorldAlliance.lua") end
dofile("/home/claude/RouteScout/RouteScout_Planner.lua")
dofile("/home/claude/RouteScout/RouteScout_Solve.lua")
dofile("/home/claude/RouteScout/RouteScout_Travel.lua")
local P = RouteScout.Planner; P.Init()
local offer, makeOpt, step, complete, follow, options = P._dbg()
local starts = FAC == "Horde" and {
  { race = "Scourge", zone = 85, world = { 0, 2331, 774 } }, { race = "Orc", zone = 14, world = { 1, -618, -4251 } }, { race = "Tauren", zone = 215, world = { 1, -2917, -257 } } } or {
  { race = "Human", zone = 12, world = { 0, -8911, -137 } }, { race = "Gnome", zone = 1, world = { 0, -6214, 329 } }, { race = "NightElf", zone = 141, world = { 1, 10327, 825 } } }
local NEXT = {}
local function add(pos, L, ids)
  if not pos then return end
  NEXT[pos] = NEXT[pos] or {}
  for _, e in ipairs(NEXT[pos]) do if e[1] == L then return end end
  local e = { L } for _, id in ipairs(ids) do e[#e + 1] = id end
  table.insert(NEXT[pos], e)
end
for _, st in ipairs(starts) do
  local s = P.CharacterState({ level = 1, xp = 0, race = st.race, completed = {}, log = {}, zone = st.zone, world = st.world, taxi = {} })
  -- build the reference path as we go: at each point rank the top options by a strong search
  -- from there, record the best three, take the best
  local x = s
  for i = 1, 80 do
    if x.L >= 59 then break end
    local scored = {}
    for _, o in ipairs(options(x, 5)) do
      local n = step(x, o)
      local r = complete(n, 6, 5)
      scored[#scored + 1] = { o.c.id, r.t, n }
    end
    if #scored == 0 then x = P._grind(x)
    else
      table.sort(scored, function(a, b) return a[2] < b[2] end)
      local ids = {}
      for k = 1, math.min(3, #scored) do ids[k] = scored[k][1] end
      if x.pos then add(x.pos, x.L, ids) end
      x = scored[1][3]
    end
    io.stderr:write(FAC, " ", st.race, " ", i, " L", x.L, " ", tostring(x.pos), "\n")
  end
end
local out = { "RouteScoutNext = RouteScoutNext or {}", "RouteScoutNext." .. FAC .. " = {" }
for pos, list in pairs(NEXT) do
  local parts = {}
  for _, e in ipairs(list) do
    local t = { tostring(e[1]) } for k = 2, #e do t[#t + 1] = string.format("%q", e[k]) end
    parts[#parts + 1] = "{" .. table.concat(t, ",") .. "}"
  end
  out[#out + 1] = string.format("  [%q] = {%s},", pos, table.concat(parts, ","))
end
out[#out + 1] = "}"
local f = io.open("/home/claude/test/next_" .. FAC .. ".lua", "w"); f:write(table.concat(out, "\n"), "\n"); f:close()
print("points", (function() local n = 0 for _ in pairs(NEXT) do n = n + 1 end return n end)())
