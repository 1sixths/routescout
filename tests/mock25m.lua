dofile("/home/claude/test/guard51.lua")
date=os.date
local clock=0
function GetTime() return clock end
function strsplit(sep, s, n) local out={} for p in (s..sep):gmatch("(.-)"..sep:gsub("%p","%%%0")) do out[#out+1]=p end
  if n and #out>n then local rest=table.concat(out,sep,n) for i=#out,n,-1 do out[i]=nil end out[n]=rest end return table.unpack(out) end
unpack=table.unpack
local tickers={}
C_Timer={NewTicker=function(d,fn) local tk={d=d,fn=fn,next=clock+d,Cancel=function(self) self.dead=true end} tickers[#tickers+1]=tk return tk end,
 After=function(d,fn) tickers[#tickers+1]={d=d,fn=fn,next=clock+d,once=true,Cancel=function() end} end}
function advance(sec) local target=clock+sec while clock<target do clock=clock+0.25
  for _,tk in ipairs(tickers) do if not tk.dead and clock>=tk.next then tk.fn(); if tk.once then tk.dead=true else tk.next=clock+tk.d end end end end end
local handlers
local fr={RegisterEvent=function(self,e) if e=="BOGUS" then error("unknown") end end, SetScript=function(self,_,fn) handlers=fn end}
local function widget()
  local w = {shown=true, text=""}
  ALLW = ALLW or {}; ALLW[#ALLW+1] = w
  return setmetatable(w, {__index=function(t,k)
    if k=="IsShown" then return function(self) return self.shown end end
    if k=="Show" then return function(self) self.shown=true end end
    if k=="Hide" then return function(self) self.shown=false end end
    if k=="SetText" then return function(self,v) self.text=v end end
    if k=="GetPoint" then return function() return "TOPRIGHT",nil,"TOPRIGHT",0,0 end end
    if k=="GetStringHeight" then return function(self) return 12 + 12*math.floor(#(self.text or "")/90) end end
    if k=="GetWidth" then return function(self) return rawget(self,"w") or 450 end end
    if k=="SetWidth" then return function(self,w) self.w=w end end
    if k=="SetHeight" then return function(self,h) self.h=h end end
    if k=="SetSize" then return function(self,w,h) self.w=w; self.h=h end end
    if k=="GetCenter" then return function() return 100,100 end end
    if k=="GetEffectiveScale" then return function() return 1 end end
    if k=="CreateFontString" or k=="CreateTexture" or k=="CreateLine" then return function() return widget() end end
    if k=="GetFrameLevel" then return function() return 5 end end
    if k=="GetWidth" then return function() return 1600 end end
    if k=="GetHeight" then return function() return 900 end end
    if k=="IsShown" then return function(self) return self.shown end end
    return function() end end})
end
local first=true
function CreateFrame(kind,name) if first then first=false return fr end local w=widget() if name then _G[name]=w end return w end
UIParent=widget(); Minimap=widget(); GameTooltip=widget()
function CreateVector2D(x,y) return {GetXY=function() return x,y end} end
function GetMoney() return 12345 end
C_GossipInfo={GetAvailableQuests=function() return {{questID=95165},{questID=95124}} end} function GetSubZoneText() return "Brill" end function GetBindLocation() return "Brill" end
function fire(e,...) handlers(fr,e,...) end
local out={}
DEFAULT_CHAT_FRAME={AddMessage=function(_,m) print("CHAT: "..m) end}
function GetBuildInfo() return "1.60.1","69913","Nov 2026",16001 end
function UnitName() return "Sam" end function GetRealmName() return "Realm" end
function UnitClass() return "Warrior","WARRIOR" end function UnitRace() return "Human","Human" end
function UnitFactionGroup() return "Alliance" end function UnitLevel() return 12 end
function UnitGUID(u) if u=="player" then return "Player-1-ABC" elseif u=="npc" then return "Creature-0-1-0-12-240-0000AB" elseif u=="target" then return "Creature-0-1-0-12-299-0000AB" end end
function GetInventoryItemLink(_,s) if s==1 then return "|cff|Hitem:1234::|h[Hat]|h|r" end end
function UnitXP() return 100 end function UnitXPMax() return 1000 end function GetXPExhaustion() return 50 end
function GetCursorPosition() return 10,10 end function GetUnitSpeed() return 7 end
function UnitAffectingCombat() return false end function UnitIsAFK() return false end function UnitIsDeadOrGhost() return false end
function UnitOnTaxi() return false end function UnitBuff() return nil end
function UnitHealth() return 50 end function UnitHealthMax() return 100 end function GetZoneText() return "Elwynn" end
local qcache={}
C_Map={GetBestMapForUnit=function() return 1429 end, GetPlayerMapPosition=function() return {GetXY=function() return 0.41,0.62 end} end}
C_QuestLog={GetQuestObjectives=function(id) return {{numFulfilled=3,numRequired=10,finished=false,text="Kobold 3/10"}} end,
 GetAllCompletedQuestIDs=function() return {7,5,33} end,
 GetTitleForQuestID=function(id) return qcache[id] end,
 RequestLoadQuestByID=function(id) if id%1000==0 or id==95001 then qcache[id]="Quest "..id; C_Timer.After(0.25,function() fire("QUEST_DATA_LOAD_RESULT",id,true) end) else C_Timer.After(0.25,function() fire("QUEST_DATA_LOAD_RESULT",id,false) end) end end}
function GetNumQuestLogEntries() return 1 end
function GetQuestLogTitle(i) return "Kobold Camp Cleanup",2,nil,false,false,false,0,7 end
function GetQuestID() return 95001 end function GetTitleText() return "New Forever Quest" end function GetObjectiveText() return "Kill stuff" end
function GetRewardXP() return 450 end function GetRewardMoney() return 100 end function GetNumQuestChoices() return 1 end function GetNumQuestRewards() return 0 end
function GetQuestItemLink() return "|Hitem:555::|h" end
function UnitExists() return true end function UnitIsDead() return true end function UnitIsPlayer() return false end
function GetNumLootItems() return 1 end function GetLootSlotLink() return "|Hitem:752::|h" end
function GetLootSourceInfo() return "Creature-0-1-0-12-299-0000AB",1 end
SlashCmdList={}
WAYPOINTS={}
TomTom={AddWaypoint=function(self,m,x,y,o) table.insert(WAYPOINTS,{m,x,y,o and o.arrivaldistance}) return #WAYPOINTS end, RemoveWaypoint=function() end}
issecretvalue=function(v) return false end
-- fake QuestieDB
local known={} for i=1,10000 do if i%3==0 then known[i]=true end end
LibQuestieDB={readMode="baked", RequireContract=function(v) return v==5 end,
 Quest={Exists=function(id) return known[id]==true end, GetAllIds=function() return known end}}
C_Map.GetMapInfo=function(id) if id==1420 or id==2548 then return {name="Z"..id,mapType=3,parentMapID=1415} end end
C_Map.GetWorldPosFromMapPos=function(id,v) local x,y=v:GetXY() return 0, CreateVector2D(1000+x*4500, 2000+y*3000) end
local chunk=assert(loadfile("/home/claude/RouteScout/RouteScout.lua"))
chunk("RouteScout")
assert(loadfile("/home/claude/RouteScout/RouteScout_World.lua"))("RouteScout")
assert(loadfile("/home/claude/RouteScout/RouteScout_Sections.lua"))("RouteScout")
assert(loadfile("/home/claude/RouteScout/RouteScout_Next.lua"))("RouteScout")
assert(loadfile("/home/claude/RouteScout/RouteScout_Route.lua"))("RouteScout")
assert(loadfile("/home/claude/RouteScout/RouteScout_Planner.lua"))("RouteScout")
assert(loadfile("/home/claude/RouteScout/RouteScout_Solve.lua"))("RouteScout")
assert(loadfile("/home/claude/RouteScout/RouteScout_Travel.lua"))("RouteScout")
assert(loadfile("/home/claude/RouteScout/RouteScout_Path.lua"))("RouteScout")
assert(loadfile("/home/claude/test/guide_dbg.lua"))("RouteScout")
assert(loadfile("/home/claude/RouteScout/RouteScout_Map.lua"))("RouteScout")
assert(loadfile("/home/claude/RouteScout/RouteScout_Minimap.lua"))("RouteScout")
function UnitClass() return "Warlock","WARLOCK" end function UnitName() return "Skum" end function UnitRace() return "Undead","Scourge" end
time=os.time
local completedSet={}
C_QuestLog.IsQuestFlaggedCompleted=function(q) return completedSet[q]==true end
function GetRealmName() return "" end
fire("ADDON_LOADED","RouteScout"); fire("PLAYER_LOGIN")
advance(10)
fire("PLAYER_REGEN_DISABLED"); fire("PLAYER_REGEN_ENABLED")
fire("LOOT_OPENED"); fire("QUEST_DETAIL"); fire("QUEST_ACCEPTED",1,95001); fire("QUEST_LOG_UPDATE")
fire("CHAT_MSG_COMBAT_XP_GAIN","Kobold dies, you gain 45 experience."); fire("QUEST_TURNED_IN",95001,450,100)
fire("GOSSIP_SHOW"); fire("MERCHANT_SHOW"); advance(4); fire("MERCHANT_CLOSED")
SlashCmdList.ROUTESCOUT("")
SlashCmdList.ROUTESCOUT("probe")
SlashCmdList.ROUTESCOUT("scan")
advance(900)
SlashCmdList.ROUTESCOUT("")
local D=RouteScoutDB
print("samples",#D.sessions[1].samples, D.sessions[1].samples[1], D.sessions[1].samples[#D.sessions[1].samples])
for i,e in ipairs(D.sessions[1].events) do print("EV",e) end
print("errors", D.errors and #D.errors or 0) if D.errors then for _,e in ipairs(D.errors) do print(e) end end
print("scan missing", D.scan.missingCount, D.scan.method, D.scan.checked)
print("quest95001", D.quests[95001].title, D.quests[95001].giver, D.quests[95001].xp, D.quests[95001].known)
for _,s in ipairs(D.sessions[1].samples) do if s:find("W") then print("WIN",s) end end

-- guide tests v0.2

debugprofilestop = function() return os.clock() * 1000 end
tinsert = table.insert; UISpecialFrames = {}; unpack = table.unpack
local comp = {}
for id in io.open("/home/claude/test/skum_done.txt"):read("*a"):gmatch("%d+") do comp[#comp + 1] = tonumber(id) end
C_QuestLog.GetAllCompletedQuestIDs = function() return comp end
UnitLevel = function() return 45 end; UnitXP = function() return 70764 end
C_Map.GetBestMapForUnit = function() return 2548 end
C_Map.GetPlayerMapPosition = function() return {GetXY=function() return 0.58, 0.45 end} end
C_Map.GetWorldPosFromMapPos = function(id, v) local x, y = v:GetXY() return 0, CreateVector2D(-8000 + y * 4000, -4500 + x * 4000) end
RouteScout.ReadQuestLog = function() return {[1424]={obj={{10,10,1,"10/10 Atal'ai Artifact"}}, done=true}} end
advance(30)
RouteScout.Path.DB().sugg = nil
RouteScout.Path.Recalc()
-- Hullyboe, from his saved file
dofile("/home/claude/test/mapxf.lua")
C_Map.GetWorldPosFromMapPos = function(id, v) local m = MAPXF[id]; if not m then return nil end local x, y = v:GetXY(); x, y = x * 100, y * 100
  return m[1], CreateVector2D(m[2] + m[4] * x + m[5] * y, m[3] + m[6] * x + m[7] * y) end
local SAVEDF = "/mnt/user-data/uploads/b50ad023-RouteScout.lua"
local env = {} setfenv = setfenv
local chunk = loadfile(SAVEDF, "t", env); chunk()
local H = env.RouteScoutDB.chars["Hullyboe-Forever"]
function UnitClass() return "Paladin","PALADIN" end function UnitName() return "Hullyboe" end
UnitLevel = function() return H.level or 16 end; UnitXP = function() return H.xp end
local hc = {} for _, q in pairs(H.completed) do hc[#hc + 1] = q end
C_QuestLog.GetAllCompletedQuestIDs = function() return hc end
local hset = {} for _, q in ipairs(hc) do hset[q] = true end
C_QuestLog.IsQuestFlaggedCompleted = function(q) return hset[q] == true end
C_Map.GetBestMapForUnit = function() return 1420 end
C_Map.GetPlayerMapPosition = function() return {GetXY=function() return H.pos and H.pos.x or 0.617, H.pos and H.pos.y or 0.52 end} end
RouteScout.ReadQuestLog = function() return H.questLog end
GetTaxiMapID = nil
RouteScout.Solve.cache = {}; if RouteScout.Travel.Reset then RouteScout.Travel.Reset() end
RouteScoutDB.path = {}; RouteScoutDB.chars["Hullyboe-Forever"] = RouteScoutDB.chars["Hullyboe-Forever"] or { trained = 12 }
RouteScoutDB.chars["Hullyboe-Forever"].trained = 16
RouteScout.Planner.Init()
RouteScout.debugTown = true
RouteScout.Path.Recalc(); advance(5)
local segs = RouteScout.Path.Segments()
local t = {} for i = 1, math.min(6, #segs) do t[#t + 1] = segs[i].name .. " " .. segs[i].L0 .. ">" .. segs[i].L1 end
print("HULLY path:", table.concat(t, " | "))
for i, row in ipairs(RouteScout.Path.tree or {}) do print("  now", i, row.o.c.label, math.floor(row.score * 3600), #row.o.qs, math.floor((row.o.secs+row.o.tr)/60), math.floor(row.o.xp)) end
for i, row in ipairs(RouteScout.Path.tree or {}) do if row.o.c.id=="85:7-13" then local W=RouteScoutWorld for _,q in ipairs(row.o.qs) do print("     q", q, W.names and W.names[q], RouteScout.Planner.QuestXP and RouteScout.Planner.QuestXP(q,16)) end end end
local ps = RouteScout.Path.lastState; print("state zone", ps and ps.zone, "pos", ps and ps.pos)
RouteScout.debugFree = true; local r = RouteScout.Path.Route()
for i = 1, 70 do local st = r.steps[i]; if st then for _, a in ipairs(st.actions) do if a.k ~= "kill" and a.k ~= "object" then print("  ", i, st.zone, a.k, (a.text or ""):sub(1, 95)) end end end end
print("banner", r.banner)
print("errors", RouteScoutDB.errors and #RouteScoutDB.errors or 0)
print("LEVEL", H.level, "XP", H.xp)
local W = RouteScoutWorld
for q, e in pairs(H.questLog or {}) do
  local ti = W.ti[q]
  print("LOG", q, W.names and W.names[q], e.done and "READY" or "", ti and (ti[1].." "..ti[2]..","..ti[3].." "..ti[4].." ql"..ti[5].." xp"..ti[6]) or "no ti")
end
for _, q in ipairs({95314, 372, 98545, 6324}) do local e = H.questLog[q]; local t = {} for k, v in pairs(e or {}) do t[#t+1] = k.."="..tostring(v) end print("RAW", q, table.concat(t, " ")); for _, o in ipairs((e or {}).obj or {}) do print("   obj", o[1], o[2], o[3], o[4]) end end
print("pos", H.pos and (H.pos.ui or "") , H.pos and H.pos.x, H.pos and H.pos.y)
RouteScout.debugFree = true; local r = RouteScout.Path.Route()
for i = 1, 12 do local st = r.steps[i]; if st then for _, a in ipairs(st.actions) do print("  ", i, st.zone, a.k, (a.text or ""):sub(1, 100)) end end end
local me = RouteScout.Solve.World(1420, 61.75, 52.7); local w = RouteScout.Solve.World(1420, 59.4, 52.2); local z = RouteScout.Solve.World(1420, 60.6, 51.8)
print("DIST", me and me[1], w and math.sqrt((w[2]-me[2])^2+(w[3]-me[3])^2), z and math.sqrt((z[2]-me[2])^2+(z[3]-me[3])^2))
RouteScout.Map.Toggle(true); advance(3)
dofile("/home/claude/test/maph.lua")
dofile("/home/claude/test/mapdump.lua")
