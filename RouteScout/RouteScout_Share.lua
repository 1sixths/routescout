-- RouteScout version check: addons can't go online, so RouteScout users tell each other (party,
-- raid, guild) which version they run. If anyone has a newer one, you get a one-time heads-up.
local RS = _G.RouteScout
local PREFIX = "RScout"
local told, sent = false, {}

local function parse(v)
  local a, b, c = tostring(v or ""):match("^(%d+)%.(%d+)%.?(%d*)")
  if not a then return nil end
  return tonumber(a) * 1000000 + tonumber(b) * 1000 + (tonumber(c) or 0)
end

local function send(channel)
  local wait = channel == "GUILD" and 600 or 60
  if sent[channel] and GetTime() - sent[channel] < wait then return end
  sent[channel] = GetTime()
  local f = (C_ChatInfo and C_ChatInfo.SendAddonMessage) or _G.SendAddonMessage
  if f then pcall(f, PREFIX, "V|" .. tostring(RS.VERSION), channel) end
end

local function announce()
  if IsInGuild and IsInGuild() then send("GUILD") end
  if IsInRaid and IsInRaid() then send("RAID")
  elseif (IsInGroup and IsInGroup()) or (GetNumPartyMembers and GetNumPartyMembers() > 0) then send("PARTY") end
end

local frame = CreateFrame("Frame")
frame:SetScript("OnEvent", function(_, event, prefix, msg, channel, sender)
  if event == "CHAT_MSG_ADDON" then
    if prefix ~= PREFIX or type(msg) ~= "string" then return end
    local v = msg:match("^V|(.+)$")
    local theirs, mine = parse(v), parse(RS.VERSION)
    if not (theirs and mine) then return end
    if theirs > mine and not told then
      told = true
      if RS.Say then RS.Say("RouteScout %s is out (you have %s). Run RouteScout Helper and choose Install / Update, then restart WoW.", v, RS.VERSION) end
      if RouteScoutDB then RouteScoutDB.newerSeen = v end
    elseif theirs < mine then
      -- they're behind: answer so they hear about the new version too
      send(channel == "WHISPER" and "PARTY" or channel)
    end
  else
    C_Timer.After(event == "PLAYER_LOGIN" and 15 or 3, announce)
  end
end)
local reg = (C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix) or _G.RegisterAddonMessagePrefix
if reg then pcall(reg, PREFIX) end
for _, e in ipairs({ "CHAT_MSG_ADDON", "PLAYER_LOGIN", "GROUP_ROSTER_UPDATE", "PARTY_MEMBERS_CHANGED", "RAID_ROSTER_UPDATE", "GUILD_ROSTER_UPDATE" }) do
  pcall(frame.RegisterEvent, frame, e)
end
