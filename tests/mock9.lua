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
    if k=="GetStringHeight" then return function(self) return 12 + 12*math.floor(#(self.text or "")/90) end end
    if k=="GetWidth" then return function(self) return rawget(self,"w") or 450 end end
    if k=="SetWidth" then return function(self,w) self.w=w end end
    if k=="SetHeight" then return function(self,h) self.h=h end end
    if k=="SetSize" then return function(self,w,h) self.w=w; self.h=h end end
    if k=="GetCenter" then return function() return 100,100 end end
    if k=="GetEffectiveScale" then return function() return 1 end end
    if k=="CreateFontString" or k=="CreateTexture" then return function() return widget() end end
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
assert(loadfile("/home/claude/RouteScout/RouteScout_Route.lua"))("RouteScout")
assert(loadfile("/home/claude/test/guide_dbg.lua"))("RouteScout")
assert(loadfile("/home/claude/RouteScout/RouteScout_Minimap.lua"))("RouteScout")
function UnitClass() return "Paladin","PALADIN" end function UnitName() return "Hullyboe" end function UnitRace() return "Undead","Scourge" end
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
local G=RouteScout.Guide
print("guide index", RouteScoutDB.guides.Hullyboe.index)
local t,sb,rw=G._dbg()
print("TITLE", t.text); print("SUB", sb.text); print("waypoints so far", #WAYPOINTS)
for i=1,3 do if rw[i] then print("ROW", rw[i].text) end end
-- land in Riverglades: hearth done
C_Map.GetBestMapForUnit=function() return 1421 end
C_Map.GetPlayerMapPosition=function() return {GetXY=function() return 0.79, 0.53 end} end
C_Map.GetMapPosFromWorldPos=function(c,v,m) local wx,wy=v:GetXY() return m, CreateVector2D((wy-2000)/3000,(wx-1000)/4500) end
RouteScout.ReadQuestLog=function() return {[95882]={obj={{0,1,0,"0/1 Scoutmaster's Eye"}}},[94734]={obj={{3,8,0,"3/8 Sweetberry"},{0,12,0,"0/12 Riverweed"}}},[95123]={obj={{5,5,1,"5/5 Eastsea Powder Keg"}}},[95122]={obj={{2,8,0,"2/8 Eastsea Raider slain"},{0,8,0,"0/8 Eastsea Bombardier slain"}}}} end
G.Check(); print("after hearth", RouteScoutDB.guides.Hullyboe.index, "waypoints", #WAYPOINTS, WAYPOINTS[#WAYPOINTS] and WAYPOINTS[#WAYPOINTS][4])
t,sb,rw=G._dbg(); print("SUB", sb.text)
for i=1,8 do if rw[i] and rw[i].text~="" then print("ROW", rw[i].text) end end
-- ready-here: A Blast is complete and we stand at the Wharfmaster
local r; for _,x in ipairs(RouteScoutRoutes) do if x.name=="Hullyboe" then r=x end end
local tw=r.turnins[95123]; print("turn-in entry", tw and tw.npc, tw and tw.x, tw and tw.y)
G.Render(); t,sb,rw=G._dbg()
for i=1,12 do if rw[i] and rw[i].text:find("Also") then print("EXTRA", rw[i].text) end end
print("frame height", RouteScoutGuideFrame.h)
SlashCmdList.ROUTESCOUT("minimap off"); SlashCmdList.ROUTESCOUT("minimap on")
print("status", G.Status())
print("errors", RouteScoutDB.errors and #RouteScoutDB.errors or 0); if RouteScoutDB.errors then for _,e in ipairs(RouteScoutDB.errors) do print(e) end end
