local h
function CreateFrame() return { SetScript = function(_, _, f) h = f end, RegisterEvent = function() end } end
local now = 0
function GetTime() return now end
function UnitName() return "Tester" end
function UnitLevel() return 25 end
function IsInGroup() return false end
RouteScout = { ReadQuestLog = function() return { [1] = { obj = { { 2, 10, 0, "Thistlefur Avenger slain: 2/10" } } } } end }
RouteScoutDB = {}
assert(loadfile("/home/claude/RouteScout/RouteScout_Pace.lua"))()
local P = RouteScout.Pace
for i = 1, 40 do now = now + 30; h(nil, "CHAT_MSG_COMBAT_XP_GAIN", "Thistlefur Avenger dies, you gain 200 experience. (+40 exp Rested bonus)") end
now = now + 600
for i = 1, 40 do now = now + 40; h(nil, "CHAT_MSG_COMBAT_XP_GAIN", "Ashenvale Bear dies, you gain 170 experience.") end
h(nil, "CHAT_MSG_COMBAT_XP_GAIN", "Grouped Mob dies, you gain 99 experience. (+20 group bonus)")
print(P.Describe())
local p = P.Get(); print("kill", p.kill, "grind", p.grind, "xr", p.xr)
