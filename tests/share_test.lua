local h
function CreateFrame() return { SetScript = function(_, _, f) h = f end, RegisterEvent = function() end } end
C_ChatInfo = { RegisterAddonMessagePrefix = function() end, SendAddonMessage = function(p, m, c) print("SEND", p, m, c) end }
C_Timer = { After = function(_, f) f() end }
function GetTime() return 100 end
function IsInGuild() return true end
function IsInGroup() return false end
RouteScout = { VERSION = "0.3.11", Say = function(f, ...) print("SAY", string.format(f, ...)) end }
RouteScoutDB = {}
assert(loadfile("/home/claude/RouteScout/RouteScout_Share.lua"))("RouteScout")
h(nil, "PLAYER_LOGIN")
h(nil, "CHAT_MSG_ADDON", "RScout", "V|0.3.9", "PARTY", "Old")
h(nil, "CHAT_MSG_ADDON", "RScout", "V|0.4.0", "GUILD", "New")
h(nil, "CHAT_MSG_ADDON", "RScout", "V|0.5.0", "GUILD", "Newer")
h(nil, "CHAT_MSG_ADDON", "RScout", "V|0.3.10", "GUILD", "Old2")
