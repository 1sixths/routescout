local h
function CreateFrame() return { SetScript = function(_, _, f) h = f end, RegisterEvent = function() end } end
local now, pool = 0, 21890
function GetTime() return now end
function GetXPExhaustion() return pool end
C_Timer = { After = function(_, f) f() end }
function UnitName() return "Skum" end
function UnitLevel() return 45 end
function IsInGroup() return false end
RouteScout = { ReadQuestLog = function() return {} end }
RouteScoutDB = { pace = { Skum = { n = 35, kill = 0.71, gn = 35, grind = 0.71, xn = 36, xr = 1.81 } } }
assert(loadfile("/home/claude/RouteScout/RouteScout_Pace.lua"))()
local P = RouteScout.Pace
for i = 1, 36 do
  now = now + (i % 2 == 0 and 40 or 7)
  local g = i % 3 == 0 and 540 or 446
  pool = math.max(0, pool - g)
  h(nil, "CHAT_MSG_COMBAT_XP_GAIN", "Eastsea Raider dies, you gain " .. g .. " experience.")
end
print(P.Describe())
