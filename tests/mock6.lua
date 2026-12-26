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
  return setmetatable(w, {__index=function(t,k)
    if k=="IsShown" then return function(self) return self.shown end end
    if k=="Show" then return function(self) self.shown=true end end
    if k=="Hide" then return function(self) self.shown=false end end
    if k=="SetText" then return function(self,v) self.text=v end end
    if k=="GetPoint" then return function() return "TOPRIGHT",nil,"TOPRIGHT",0,0 end end
    if k=="CreateFontString" or k=="CreateTexture" then return function() return widget() end end
    return function() end end})
end
local first=true
function CreateFrame(kind,name) if first then first=false return fr end local w=widget() if name then _G[name]=w end return w end
UIParent=widget()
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
-- fake QuestieDB
local known={} for i=1,10000 do if i%3==0 then known[i]=true end end
LibQuestieDB={readMode="baked", RequireContract=function(v) return v==5 end,
 Quest={Exists=function(id) return known[id]==true end, GetAllIds=function() return known end}}
C_Map.GetMapInfo=function(id) if id==1420 or id==2548 then return {name="Z"..id,mapType=3,parentMapID=1415} end end
C_Map.GetWorldPosFromMapPos=function(id,v) local x,y=v:GetXY() return 0, CreateVector2D(1000+x*4500, 2000+y*3000) end
local chunk=assert(loadfile("/home/claude/RouteScout/RouteScout.lua"))
chunk("RouteScout")
assert(loadfile("/home/claude/RouteScout/RouteScout_Route.lua"))("RouteScout")
assert(loadfile("/home/claude/test/guide_dbg.lua"))("RouteScout")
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

-- guide tests
local G=RouteScout.Guide
print("guide index", RouteScoutDB.guides.Skum.index, RouteScoutGuideFrame and "frame" or "noframe")
completedSet[445]=true
-- pickups 447,437 in log? our mock log only has quest 7; simulate pickups by changing log reader
local realLog=RouteScout.ReadQuestLog
RouteScout.ReadQuestLog=function() return {[447]={obj={{6,6,1,"Grizzled Bear Heart: 6/6"},{0,1,0,"Skittering Blood: 0/6"}}}, [437]={obj={{1,1,1,"Essence of Nightlash: 1/1"}}}} end
G.Check()
print("after check index", RouteScoutDB.guides.Skum.index)
C_Map.GetBestMapForUnit=function() return 2548 end
RouteScout.ReadQuestLog=function() return {[94734]={obj={{0,8,0,"Sweetberry: 0/8"}}},[95123]={obj={{0,5,0,"Eastsea Powder Keg: 0/5"}}},[95122]={obj={{0,8,0,"Eastsea Bombardier slain: 0/8"},{0,8,0,"Eastsea Raider slain: 0/8"}}},[95882]={obj={{0,1,0,"Scoutmaster's Eye: 0/1"}}}} end
G.Check(); print("after hearth", RouteScoutDB.guides.Skum.index)
local f=RouteScoutGuideFrame
RouteScout.ReadQuestLog=function() return {[94734]={obj={{8,8,1,"Sweetberry: 8/8"}}},[95123]={obj={{0,5,0,"Eastsea Powder Keg: 0/5"}}},[95122]={obj={{0,8,0,"Eastsea Bombardier slain: 0/8"},{0,8,0,"Eastsea Raider slain: 0/8"}}},[95882]={obj={{0,1,0,"Scoutmaster's Eye: 0/1"}}}} end
G.Check(); print("still step", RouteScoutDB.guides.Skum.index); local t,sb,rw=G._dbg(); print("TITLE",t.text); print("SUB",sb.text); for i=1,6 do print("ROW",rw[i].text) end; SlashCmdList.ROUTESCOUT("next"); print("after next", RouteScoutDB.guides.Skum.index)
SlashCmdList.ROUTESCOUT("step 10"); print("after step 10", RouteScoutDB.guides.Skum.index)
SlashCmdList.ROUTESCOUT("guide"); print("toggled shown", RouteScoutDB.guides.Skum.shown)
print("chars", next(RouteScoutDB.chars)); C_Timer.After(0,function() end)
for _,e in ipairs(RouteScoutDB.sessions[1].events) do if e:find("STEP") then print(e) end end
print("errors", RouteScoutDB.errors and #RouteScoutDB.errors or 0) if RouteScoutDB.errors then for _,e in ipairs(RouteScoutDB.errors) do print(e) end end

SlashCmdList.ROUTESCOUT("snapshot")
local c=RouteScoutDB.chars["Sam-Forever"]
print("snap", c.level, c.xp, c.pos.map, c.bindLocation, RouteScoutDB.mapsBuild, RouteScoutDB.maps[2548].x1)
print("errors2", RouteScoutDB.errors and #RouteScoutDB.errors or 0)
-- dungeon step test
local r=nil
for _,rt in ipairs(RouteScoutRoutes) do if rt.name=="Skum" then r=rt end end
local di; for i,s in ipairs(r.steps) do for _,a in ipairs(s.actions) do if a.k=="dungeon" then di=i end end end
print("dungeon step", di)
SlashCmdList.ROUTESCOUT("step "..di); print("at", RouteScoutDB.guides.Skum.index)
RouteScout.ReadQuestLog=function() return {} end
G.Check(); print("not done yet ->", RouteScoutDB.guides.Skum.index)
local cq={}; C_QuestLog.IsQuestFlaggedCompleted=function(q) return cq[q]==true end
RouteScout.ReadQuestLog=function() return {[94975]={obj={{15,15,1,"Cultist Ear: 15/15"}}},[94972]={obj={{1,1,1,"Tome of Twilight: 1/1"}}},[94968]={obj={{1,1,1,"x: 1/1"}}}} end
G.Check(); print("quests complete ->", RouteScoutDB.guides.Skum.index)
