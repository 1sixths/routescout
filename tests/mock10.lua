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
local G=RouteScout.Guide
local s=RouteScoutDB.guides.Skum
print("guide index", s.index)
-- Skum's new route: step 1 = Solution to Doom pickup in Badlands
local r; for _,x in ipairs(RouteScoutRoutes) do if x.name=="Skum" then r=x end end
print("route steps", #r.steps, r.steps[1].actions[1].text)
C_Map.GetBestMapForUnit=function() return 1418 end
C_Map.GetPlayerMapPosition=function() return {GetXY=function() return 0.51, 0.76 end} end
C_Map.GetMapInfo=function(id) return {name="Z"..id,mapType=3,parentMapID=1415} end
C_Map.GetMapPosFromWorldPos=function(c,v,m) local wx,wy=v:GetXY() return m, CreateVector2D((wy-2000)/3000,(wx-1000)/4500) end
-- 1) quest picked up -> step 1 done
local LOG={}
RouteScout.ReadQuestLog=function() return LOG end
LOG[709]={obj={{0,1,0,"0/1 Tablet of Ryun'eh"}}}
G.Check(); print("after pickup", s.index)
-- 2) objective text doesn't match, but the game says the quest is complete -> step 2 done
LOG[709]={obj={{1,1,0,"Something worded differently"}}, done=true}
G.Check(); print("after complete flag", s.index)
-- 3) prev onto a done step holds there
SlashCmdList.ROUTESCOUT("prev"); G.Check(); G.Check(); print("after prev (should hold at 2)", s.index)
SlashCmdList.ROUTESCOUT("prev"); G.Check(); print("prev again (should hold at 1)", s.index)
SlashCmdList.ROUTESCOUT("next"); G.Check(); print("next (2 done -> continues to 3)", s.index)
-- 4) jump to a step that's not done: auto-advance still works when it gets done
SlashCmdList.ROUTESCOUT("step 4"); G.Check(); print("jump to 4", s.index)
LOG[1420]={obj={}}; LOG[782]={obj={{0,1,0,"0/1 Sign of the Earth"}}}
G.Check(); print("4 and 5 picked up ->", s.index)
-- 5) combat start with secret target values still logs CS
issecretvalue=function(v) return v=="SECRET" end
UnitLevel=function() return "SECRET" end UnitName=function() return "SECRET" end
local before=0; for _,e in ipairs(RouteScoutDB.sessions[#RouteScoutDB.sessions].events) do if e:find("|CS|") then before=before+1 end end
fire("PLAYER_REGEN_DISABLED")
local after=0; for _,e in ipairs(RouteScoutDB.sessions[#RouteScoutDB.sessions].events) do if e:find("|CS|") then after=after+1 end end
print("CS logged with secret target", after-before)
UnitName=function() return "Skum" end
print("errors", RouteScoutDB.errors and #RouteScoutDB.errors or 0); if RouteScoutDB.errors then for _,e in ipairs(RouteScoutDB.errors) do print(e) end end
