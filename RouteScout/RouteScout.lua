-- RouteScout v0.2.0
-- Phase 1 of a dynamic leveling planner for WoW Forever.
--  * Logger: records what you are doing every 2 seconds, plus XP, kills, loot,
--    quest progress and gear, so a planner can learn real kill/travel/quest times.
--  * Gap scanner: asks the game which quest IDs exist and lists the ones QuestieDB
--    does not know yet.
--  * Probe: records which game API functions this client supports, so the next
--    version can be built against what actually works.
-- Everything is saved to WTF/Account/<ACCOUNT>/SavedVariables/RouteScout.lua
-- when you log out or /reload.

local ADDON = ...
local RS = {}
_G.RouteScout = RS

local VERSION = "0.9.10"
RS.VERSION = VERSION
local SAMPLE_EVERY = 2          -- seconds between activity samples
local MAX_SAMPLES = 150000      -- per session safety cap (~83 hours)
local IDLE_AFTER = 60           -- seconds without input before "idle"
local SCAN_RANGES = { {1, 10000}, {60000, 110000} }

local DB, S                     -- saved data, current session
local frame = CreateFrame("Frame")
local H = {}                    -- event handlers

---------------------------------------------------------------------------
-- Small helpers
---------------------------------------------------------------------------
local fmt, floor, tinsert = string.format, math.floor, table.insert

local function say(msg, ...)
  DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99RouteScout|r " .. fmt(msg, ...))
end

local function clean(s)
  if s == nil then return "" end
  return (tostring(s):gsub("|", "/"))
end

local function t()
  if not S then return "0" end
  return fmt("%.1f", GetTime() - S.t0)
end

local function log(...)
  if not S or not DB.logging then return end
  local parts = { t(), ... }
  for i = 2, #parts do parts[i] = clean(parts[i]) end
  tinsert(S.events, table.concat(parts, "|"))
end

local function recordError(where, err)
  if not DB then return end
  DB.errors = DB.errors or {}
  tinsert(DB.errors, fmt("%s %s: %s", date("%Y-%m-%d %H:%M:%S"), where, clean(err)))
  while #DB.errors > 100 do table.remove(DB.errors, 1) end      -- keep the newest
end

-- Forever hides some values during combat ("secret values"); comparing them errors.
local function plain(v)
  if issecretvalue and issecretvalue(v) then return nil end
  return v
end

local function safe(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, a, b, c, d = pcall(fn, ...)
  if ok then return a, b, c, d end
  return nil
end

-- "Creature-0-1234-0-12-299-0000ABCD" -> "Creature", 299
local function guidInfo(guid)
  if not guid then return nil end
  local kind, _, _, _, _, id = strsplit("-", guid)
  return kind, tonumber(id)
end

local function itemIdFromLink(link)
  if not link then return nil end
  return tonumber(link:match("item:(%d+)"))
end

local function position()
  if not (C_Map and C_Map.GetBestMapForUnit) then return nil end
  local map = safe(C_Map.GetBestMapForUnit, "player")
  if not map then return nil end
  local p = safe(C_Map.GetPlayerMapPosition, map, "player")
  if p then
    local x, y = p:GetXY()
    return map, x, y
  end
  return map
end

local function posString()
  local map, x, y = position()
  if x then return fmt("%d|%.4f|%.4f", map, x, y) end
  return fmt("%s||", map or "")
end

-- QuestieDB lookup. Returns true/false, or nil when QuestieDB is not available.
local function questKnown(id)
  local L = _G.LibQuestieDB
  if L and L.Quest and L.Quest.Exists then
    local ok, r = pcall(L.Quest.Exists, id)
    if ok then return r and true or false end
  end
  return nil
end

local function getTitle(id)
  if C_QuestLog then
    local title = safe(C_QuestLog.GetTitleForQuestID, id)
    if title and title ~= "" then return title end
    title = safe(C_QuestLog.GetQuestInfo, id)
    if title and title ~= "" then return title end
  end
  return nil
end

---------------------------------------------------------------------------
-- Probe: which APIs exist on this client
---------------------------------------------------------------------------
local PROBE_FUNCS = {
  "C_QuestLog.RequestLoadQuestByID", "C_QuestLog.GetTitleForQuestID", "C_QuestLog.GetQuestInfo",
  "C_QuestLog.GetQuestObjectives", "C_QuestLog.GetInfo", "C_QuestLog.GetNumQuestLogEntries",
  "C_QuestLog.GetAllCompletedQuestIDs", "C_QuestLog.IsQuestFlaggedCompleted", "GetQuestsCompleted",
  "GetQuestLogTitle", "GetQuestLogLeaderBoard", "GetRewardXP", "GetQuestID", "GetObjectiveText",
  "C_Map.GetBestMapForUnit", "C_Map.GetPlayerMapPosition", "UnitPosition",
  "C_UnitAuras.GetAuraDataByIndex", "UnitBuff",
  "GetLootSourceInfo", "UnitOnTaxi", "GetCursorPosition", "GetUnitSpeed", "UnitIsAFK",
  "GetXPExhaustion", "C_Item.GetItemStats", "GetItemStats", "C_Timer.NewTicker",
}

local function lookup(path)
  local obj = _G
  for part in path:gmatch("[^%.]+") do
    if type(obj) ~= "table" then return nil end
    obj = obj[part]
  end
  return obj
end

local function runProbe()
  local p = { funcs = {}, events = DB.probe and DB.probe.events or {} }
  for _, name in ipairs(PROBE_FUNCS) do
    p.funcs[name] = type(lookup(name)) == "function"
  end
  local version, build, bdate, toc = GetBuildInfo()
  p.build = fmt("%s (%s) %s toc %s", tostring(version), tostring(build), tostring(bdate), tostring(toc))
  p.questieDB = _G.LibQuestieDB and (_G.LibQuestieDB.readMode or "loaded") or "missing"
  if _G.LibQuestieDB and _G.LibQuestieDB.RequireContract then
    p.questieContract5 = (pcall(_G.LibQuestieDB.RequireContract, 5))
  end
  p.date = date("%Y-%m-%d %H:%M:%S")
  DB.probe = p
end

---------------------------------------------------------------------------
-- Activity state
---------------------------------------------------------------------------
local openWindow       -- e.g. "merchant"; set by window events
local lastInput = 0
local lastCursorX, lastCursorY

local FOOD_NAMES = { Food = true, Drink = true, Refreshment = true, ["Food & Drink"] = true }

local function eatingOrDrinking()
  for i = 1, 40 do
    local name
    if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
      local aura = safe(C_UnitAuras.GetAuraDataByIndex, "player", i, "HELPFUL")
      name = aura and aura.name
    elseif UnitBuff then
      name = safe(UnitBuff, "player", i)
    end
    if not name then return false end
    if FOOD_NAMES[name] then return true end
  end
  return false
end

local WINDOW_CODES = {
  merchant = "Wm", trainer = "Wt", mail = "Wx", bank = "Wb", auction = "Wa",
  gossip = "Wg", quest = "Wq", taxi = "Wf",
}

-- One-letter states the planner will use:
-- A away flag, D dead, T flying (taxi), C combat, W? window open, E eating/drinking,
-- M moving, P present but still, I idle (no input for IDLE_AFTER seconds)
local function currentState()
  local now = GetTime()
  local cx, cy = GetCursorPosition()
  if cx ~= lastCursorX or cy ~= lastCursorY then
    lastCursorX, lastCursorY = cx, cy
    lastInput = now
  end
  local combat = plain(UnitAffectingCombat("player"))
  local speed = plain(safe(GetUnitSpeed, "player"))
  local moving = speed and speed > 0
  if combat == nil then combat = true end   -- hidden value: only happens in combat
  if moving or combat then lastInput = now end

  if UnitIsAFK and UnitIsAFK("player") then return "A" end
  if UnitIsDeadOrGhost("player") then return "D" end
  if UnitOnTaxi and UnitOnTaxi("player") then return "T" end
  if combat then return "C" end
  if openWindow then return WINDOW_CODES[openWindow] or "W" end
  if eatingOrDrinking() then return "E" end
  if moving then return "M" end
  if now - lastInput < IDLE_AFTER then return "P" end
  return "I"
end

-- Log the set of buffs whenever it changes (out of combat), so XP buffs can be identified.
local lastBuffSig, buffTick = nil, 0
local function logBuffs()
  if not (C_UnitAuras and C_UnitAuras.GetAuraDataByIndex) then return end
  if plain(UnitAffectingCombat("player")) ~= false then return end
  local ids = {}
  for i = 1, 40 do
    local a = safe(C_UnitAuras.GetAuraDataByIndex, "player", i, "HELPFUL")
    if not a then break end
    local id, name = plain(a.spellId), plain(a.name)
    if id then ids[#ids + 1] = id .. ":" .. clean(name or "") end
  end
  table.sort(ids)
  local sig = table.concat(ids, ",")
  if sig ~= lastBuffSig then lastBuffSig = sig; log("BUFFS", sig) end
end

local warnedCap = false
local function sample()
  if not S or not DB.logging then return end
  if #S.samples >= MAX_SAMPLES then
    if not warnedCap then say("Sample cap reached for this session; /reload to start a new one."); warnedCap = true end
    return
  end
  buffTick = buffTick + 1
  if buffTick % 5 == 0 then pcall(logBuffs) end
  local ok, state = pcall(currentState)
  if not ok then recordError("sample", state); state = "?" end
  tinsert(S.samples, t() .. "|" .. posString() .. "|" .. state)
end

---------------------------------------------------------------------------
-- Quest log reading (works with modern or classic-style API)
---------------------------------------------------------------------------
local function readObjectives(questID, logIndex)
  local out = {}
  if C_QuestLog and C_QuestLog.GetQuestObjectives then
    local objs = safe(C_QuestLog.GetQuestObjectives, questID)
    if objs then
      for i, o in ipairs(objs) do
        out[i] = { o.numFulfilled or 0, o.numRequired or 0, o.finished and 1 or 0, o.text or "" }
      end
      return out
    end
  end
  if logIndex and GetNumQuestLeaderBoards and GetQuestLogLeaderBoard then
    for j = 1, (safe(GetNumQuestLeaderBoards, logIndex) or 0) do
      local text, _, finished = safe(GetQuestLogLeaderBoard, j, logIndex)
      local have, need = (text or ""):match("(%d+)%s*/%s*(%d+)")
      out[j] = { tonumber(have) or (finished and 1 or 0), tonumber(need) or 1, finished and 1 or 0, text or "" }
    end
  end
  return out
end

local function readQuestLog()
  local log = {}
  if C_QuestLog and C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetInfo then
    for i = 1, (safe(C_QuestLog.GetNumQuestLogEntries) or 0) do
      local info = safe(C_QuestLog.GetInfo, i)
      if info and not info.isHeader and info.questID and info.questID > 0 then
        local done = C_QuestLog.IsComplete and safe(C_QuestLog.IsComplete, info.questID) or info.isComplete
        log[info.questID] = { title = info.title, obj = readObjectives(info.questID, i), done = (done == true or done == 1) }
      end
    end
  elseif GetNumQuestLogEntries and GetQuestLogTitle then
    for i = 1, (safe(GetNumQuestLogEntries) or 0) do
      local title, _, _, isHeader, _, isComplete, _, questID = GetQuestLogTitle(i)
      if not isHeader and questID and questID > 0 then
        log[questID] = { title = title, obj = readObjectives(questID, i), done = (isComplete == 1 or isComplete == true) }
      end
    end
  end
  return log
end

local lastLog = {}
local diffPending = false
local function diffQuestLog()
  diffPending = false
  local cur = readQuestLog()
  for id, q in pairs(cur) do
    local old = lastLog[id]
    for i, o in ipairs(q.obj) do
      local prev = old and old.obj[i]
      if not prev or prev[1] ~= o[1] or prev[3] ~= o[3] then
        if old then log("QO", id, i, o[1], o[2], o[3]) end
      end
    end
  end
  lastLog = cur
end

local function scheduleDiff()
  if diffPending then return end
  diffPending = true
  C_Timer.After(0.5, function()
    local ok, err = pcall(diffQuestLog)
    if not ok then diffPending = false; recordError("diffQuestLog", err) end
  end)
end

RS.ReadQuestLog = readQuestLog
RS.Log = function(...) log(...) end
RS.Say = say
RS.RecordError = function(where, err) recordError(where, err) end

---------------------------------------------------------------------------
-- Character snapshots
---------------------------------------------------------------------------
local function charKey()
  local realm = GetRealmName and GetRealmName() or ""
  if realm == "" and GetNormalizedRealmName then realm = GetNormalizedRealmName() or "" end
  return (UnitName("player") or "?") .. "-" .. (realm ~= "" and realm or "Forever")
end

local function snapshotGear()
  local c = DB.chars[charKey()]
  if not c then return end
  c.gear = {}
  for slot = 1, 19 do
    local link = GetInventoryItemLink("player", slot)
    if link then c.gear[slot] = link end
  end
  c.gearTime = date("%Y-%m-%d %H:%M:%S")
end

local function snapshotCompleted()
  local c = DB.chars[charKey()]
  local list = {}
  if C_QuestLog and C_QuestLog.GetAllCompletedQuestIDs then
    list = safe(C_QuestLog.GetAllCompletedQuestIDs) or {}
  elseif GetQuestsCompleted then
    local map = safe(GetQuestsCompleted) or {}
    for id in pairs(map) do tinsert(list, id) end
  end
  table.sort(list)
  if #list == 0 and c.completed and #c.completed > 0 then return end   -- not loaded yet; keep the old list
  c.completed = list
end

local function snapshotState()
  local c = DB.chars[charKey()]
  if not c then return end
  if (UnitXPMax("player") or 0) == 0 then return end   -- game data not ready yet
  c.level, c.xp, c.xpMax = UnitLevel("player"), UnitXP("player"), UnitXPMax("player")
  c.rested = safe(GetXPExhaustion) or 0
  c.money = safe(GetMoney)
  local map, x, y = position()
  c.pos = { map = map, x = x, y = y, zone = GetZoneText(), sub = GetSubZoneText and GetSubZoneText() or nil }
  local ql = {}
  for id, q in pairs(readQuestLog()) do ql[id] = { title = q.title, obj = q.obj } end
  c.questLog = ql
  c.bindLocation = safe(GetBindLocation)
  c.snapshotTime = date("%Y-%m-%d %H:%M:%S")
end

-- Map geometry: size and continent placement of every map, so the planner
-- can measure real travel distances (including new Forever zones).
local function dumpMaps(force)
  local build = select(2, GetBuildInfo())
  if DB.mapsBuild == build and not force then return end
  if not (C_Map and C_Map.GetMapInfo and C_Map.GetWorldPosFromMapPos and CreateVector2D) then
    DB.mapsError = "map API missing"; return
  end
  local maps, n = {}, 0
  for id = 1, 3000 do
    local info = safe(C_Map.GetMapInfo, id)
    if info and info.name then
      local m = { name = info.name, type = info.mapType, parent = info.parentMapID }
      local cont, a = safe(C_Map.GetWorldPosFromMapPos, id, CreateVector2D(0, 0))
      local _, b = safe(C_Map.GetWorldPosFromMapPos, id, CreateVector2D(1, 1))
      if cont and a and b then
        m.cont = cont
        m.x0, m.y0 = a:GetXY()
        m.x1, m.y1 = b:GetXY()
      end
      maps[id] = m
      n = n + 1
    end
  end
  DB.maps, DB.mapsBuild = maps, build
  return n
end

---------------------------------------------------------------------------
-- Gap scanner
---------------------------------------------------------------------------
local scan

local function scanFinish()
  if scan.ticker then scan.ticker:Cancel() end
  local missing, missingCount = {}, 0
  local knownAbsent = 0
  for id, title in pairs(scan.found) do
    if questKnown(id) == false then
      missing[id] = title
      missingCount = missingCount + 1
    end
  end
  if scan.full then
    for id in pairs(scan.notFound) do
      if questKnown(id) then knownAbsent = knownAbsent + 1 end
    end
  end
  DB.scan = {
    date = date("%Y-%m-%d %H:%M:%S"),
    method = scan.method,
    full = scan.full,
    checked = #scan.ids,
    existing = scan.foundCount,
    timeouts = scan.timeouts,
    missingCount = missingCount,
    knownButNotOnServer = scan.full and knownAbsent or nil,
    minutes = fmt("%.1f", (GetTime() - scan.t0) / 60),
    missing = missing,
  }
  say("Scan finished in %s min. Checked %d IDs; %d exist on the server and are |cffffd100NOT in QuestieDB: %d|r.",
    DB.scan.minutes, #scan.ids, scan.foundCount, missingCount)
  if scan.timeouts > 0 then say("%d IDs never answered (counted as not existing).", scan.timeouts) end
  say("/reload or log out to save the results.")
  scan = nil
end

local function markFound(id, title)
  if not scan.found[id] then
    scan.found[id] = title or "?"
    scan.foundCount = scan.foundCount + 1
  end
end

local function progress()
  local pct = floor((scan.i - 1) / #scan.ids * 100)
  if pct >= scan.nextReport then
    say("Scan %d%% (%d/%d), found %d so far.", pct, scan.i - 1, #scan.ids, scan.foundCount)
    scan.nextReport = scan.nextReport + 10
  end
end

-- Method "request": ask the server about each ID, wait for QUEST_DATA_LOAD_RESULT.
local function tickRequest()
  local now = GetTime()
  for id, sent in pairs(scan.pending) do
    if now - sent > 8 then
      scan.pending[id] = nil
      local title = getTitle(id)
      if title then markFound(id, title) else scan.timeouts = scan.timeouts + 1; scan.notFound[id] = true end
    end
  end
  local outstanding = 0
  for _ in pairs(scan.pending) do outstanding = outstanding + 1 end
  local sent = 0
  while scan.i <= #scan.ids and sent < scan.batch and outstanding < 100 do
    local id = scan.ids[scan.i]
    scan.i = scan.i + 1
    local title = getTitle(id)          -- already cached? no request needed
    if title then
      markFound(id, title)
    else
      scan.pending[id] = now
      outstanding = outstanding + 1
      sent = sent + 1
      safe(C_QuestLog.RequestLoadQuestByID, id)
    end
  end
  progress()
  if scan.i > #scan.ids and not next(scan.pending) then scanFinish() end
end

-- Method "poll": pass 1 touches every ID so the client fetches it; pass 2 reads titles.
local function tickPoll()
  if scan.pass == 1 then
    for _ = 1, scan.batch * 2 do
      if scan.i > #scan.ids then
        scan.pass, scan.i, scan.waitUntil = 2, 1, GetTime() + 6
        say("Scan pass 1 done; reading results...")
        return
      end
      getTitle(scan.ids[scan.i])
      scan.i = scan.i + 1
    end
    progress()
  else
    if GetTime() < scan.waitUntil then return end
    for _ = 1, 400 do
      if scan.i > #scan.ids then return scanFinish() end
      local id = scan.ids[scan.i]
      local title = getTitle(id)
      if title then markFound(id, title) else scan.notFound[id] = true end
      scan.i = scan.i + 1
    end
  end
end

local function startScan(opts)
  if scan then return say("A scan is already running. /rscout scan stop to cancel.") end
  local known
  local L = _G.LibQuestieDB
  if L and L.Quest and L.Quest.GetAllIds then
    local ok, m = pcall(L.Quest.GetAllIds, true)
    if ok and type(m) == "table" then known = m end
  end
  if not known then say("QuestieDB isn't loaded, so every quest found will be listed (no gap filtering).") end
  local ids = {}
  for _, r in ipairs(SCAN_RANGES) do
    for id = r[1], r[2] do
      if opts.full or not known or not known[id] then tinsert(ids, id) end
    end
  end
  local method = (C_QuestLog and C_QuestLog.RequestLoadQuestByID and DB.probe.events.QUEST_DATA_LOAD_RESULT)
    and "request" or "poll"
  if method == "poll" and not (C_QuestLog and (C_QuestLog.GetTitleForQuestID or C_QuestLog.GetQuestInfo)) then
    return say("This client has no quest lookup function I can use. Send me your saved file and I'll adapt.")
  end
  scan = {
    ids = ids, i = 1, pending = {}, found = {}, notFound = {}, foundCount = 0, timeouts = 0,
    method = method, full = opts.full, t0 = GetTime(), nextReport = 10, pass = 1,
    batch = opts.slow and 5 or 25,
  }
  local seconds = #ids / (scan.batch * 4)
  say("Scanning %d quest IDs (%s method). About %d min. Keep playing or stand somewhere safe.",
    #ids, method, math.ceil(seconds / 60))
  scan.ticker = C_Timer.NewTicker(0.25, function()
    local ok, err = pcall(method == "request" and tickRequest or tickPoll)
    if not ok then recordError("scan", err) end
  end)
end

H.QUEST_DATA_LOAD_RESULT = function(questID, success)
  if not scan or not scan.pending[questID] then return end
  scan.pending[questID] = nil
  if success then markFound(questID, getTitle(questID)) else scan.notFound[questID] = true end
end

---------------------------------------------------------------------------
-- Quest detail capture (fills gaps for quests QuestieDB doesn't know)
---------------------------------------------------------------------------
local function questRecord(id)
  DB.quests[id] = DB.quests[id] or { known = questKnown(id) }
  return DB.quests[id]
end

local function rewardItems(kind, count)
  local out = {}
  for i = 1, count or 0 do
    local id = itemIdFromLink(safe(GetQuestItemLink, kind, i))
    if id then tinsert(out, id) end
  end
  return out
end

local function npcAndPos()
  local kind, id = guidInfo(UnitGUID("npc"))
  local map, x, y = position()
  return kind, id, map, x and fmt("%.4f", x), y and fmt("%.4f", y)
end

H.QUEST_DETAIL = function()
  openWindow = "quest"
  local _, npc = guidInfo(UnitGUID("npc"))
  local qid = safe(GetQuestID)
  if npc and qid and qid > 0 then log("OFFER1", npc, qid) end
  local id = safe(GetQuestID)
  if not id or id == 0 then return end
  local q = questRecord(id)
  q.title = safe(GetTitleText)
  q.objectiveText = safe(GetObjectiveText)
  q.xp = safe(GetRewardXP) or q.xp
  q.money = safe(GetRewardMoney)
  q.choices = rewardItems("choice", safe(GetNumQuestChoices))
  q.rewards = rewardItems("reward", safe(GetNumQuestRewards))
  q.giverType, q.giver, q.giverMap, q.giverX, q.giverY = npcAndPos()
  q.seenLevel = UnitLevel("player")
  log("QD", id, q.known == false and "NEW" or "")
  if q.known == false and not q.announced then
    q.announced = true
    say("New quest not in QuestieDB: |cffffd100%s|r (%d). Recording it.", q.title or "?", id)
  end
end

H.QUEST_COMPLETE = function()
  openWindow = "quest"
  local id = safe(GetQuestID)
  if not id or id == 0 then return end
  local q = questRecord(id)
  q.finisherType, q.finisher, q.finisherMap, q.finisherX, q.finisherY = npcAndPos()
  q.xp = safe(GetRewardXP) or q.xp
  q.choices = rewardItems("choice", safe(GetNumQuestChoices))
  q.rewards = rewardItems("reward", safe(GetNumQuestRewards))
end

H.QUEST_ACCEPTED = function(a, b)
  local id = b or a
  if not id then return end
  local q = questRecord(id)
  q.acceptedLevel = UnitLevel("player")
  log("QA", id, q.known == false and "NEW" or "")
  scheduleDiff()
  if RS.Path and RS.Path.QuestingAway then C_Timer.After(1, function() pcall(RS.Path.QuestingAway) end) end
  -- An item-started quest just dropped and you took it: fit it into the plan now.
  if RS.Path and RS.Planner and RS.Planner.Ready() and RS.Planner.IsItemQuest(id) then
    C_Timer.After(2, function() RS.Path.reason = "item quest"; pcall(RS.Path.Recalc) end)
  end
end

H.QUEST_TURNED_IN = function(id, xp, money)
  local q = questRecord(id)
  q.turnInXP, q.turnInLevel = xp, UnitLevel("player")
  log("QT", id, xp, money)
  if RS.Path and RS.Path.QuestingAway then C_Timer.After(1, function() pcall(RS.Path.QuestingAway) end) end
  local c = DB.chars[charKey()]
  if c and c.completed then tinsert(c.completed, id) end
end

H.QUEST_REMOVED = function(id) log("QR", id); scheduleDiff() end
H.QUEST_LOG_UPDATE = scheduleDiff
H.UNIT_QUEST_LOG_CHANGED = function(unit) if unit == "player" then scheduleDiff() end end

---------------------------------------------------------------------------
-- XP, combat, kills, loot, zones, gear
---------------------------------------------------------------------------
H.PLAYER_XP_UPDATE = function(unit)
  if unit and unit ~= "player" then return end
  log("XP", UnitLevel("player"), UnitXP("player"), UnitXPMax("player"), safe(GetXPExhaustion) or 0)
end

H.PLAYER_LEVEL_UP = function(level)
  log("LVL", level)
  -- New level: quests open up and others go grey, so plan again (after the level-up settles).
  if RS.Path and RS.Path.Recalc then C_Timer.After(3, function() RS.Path.reason = "level up"; pcall(RS.Path.Recalc) end) end
end

H.PLAYER_REGEN_DISABLED = function()
  -- Log combat start first, then target details separately: in groups and instances the target's
  -- level/name can be secret values, which used to make the whole CS entry fail.
  local ok, npc = pcall(function() local _, n = guidInfo(UnitGUID("target")); return n end)
  local lvl = plain(UnitLevel("target"))
  local name = plain(UnitName("target"))
  log("CS", (ok and npc) or "", lvl or "", name or "")
end
H.PLAYER_REGEN_ENABLED = function()
  local hp, hpMax = plain(UnitHealth("player")), plain(UnitHealthMax("player"))
  log("CE", (hp and hpMax and hpMax > 0) and floor(hp / hpMax * 100) or "")
  if UnitExists("target") and UnitIsDead("target") and not UnitIsPlayer("target") then
    local _, npc = guidInfo(UnitGUID("target"))
    log("K", npc or "", UnitName("target") or "")
  end
end

H.CHAT_MSG_COMBAT_XP_GAIN = function(msg) log("XG", msg) end
H.PLAYER_DEAD = function() log("DEAD") end
H.ZONE_CHANGED_NEW_AREA = function() log("Z", GetZoneText(), (position())) end

local playerGUID
-- Forever blocks addons from the combat log (registering for it triggers
-- "blocked from an action only available to the Blizzard UI"), so kills are
-- inferred instead: a dead target when combat ends, plus XP and loot messages.
H.LOOT_OPENED = function()
  local bySource = {}
  for slot = 1, (GetNumLootItems() or 0) do
    local itemId = itemIdFromLink(GetLootSlotLink(slot))
    if itemId and GetLootSourceInfo then
      local src = { GetLootSourceInfo(slot) }
      for i = 1, #src, 2 do
        local guid, qty = src[i], src[i + 1] or 1
        bySource[guid] = bySource[guid] or {}
        tinsert(bySource[guid], itemId .. ":" .. qty)
      end
    end
  end
  for guid, items in pairs(bySource) do
    local kind, id = guidInfo(guid)
    log("L", kind or "", id or "", table.concat(items, ","))
  end
end

H.PLAYER_EQUIPMENT_CHANGED = function(slot)
  local id = itemIdFromLink(GetInventoryItemLink("player", slot))
  log("G", slot, id or 0)
  snapshotGear()
end

-- Window open/close tracking
local function opener(name) return function() openWindow = name end end
local function closer() openWindow = nil end
H.MERCHANT_SHOW, H.MERCHANT_CLOSED = opener("merchant"), closer
H.TRAINER_SHOW, H.TRAINER_CLOSED = opener("trainer"), closer
H.MAIL_SHOW, H.MAIL_CLOSED = opener("mail"), closer
H.BANKFRAME_OPENED, H.BANKFRAME_CLOSED = opener("bank"), closer
H.AUCTION_HOUSE_SHOW, H.AUCTION_HOUSE_CLOSED = opener("auction"), closer
H.GOSSIP_CLOSED = closer

-- Record which quests an NPC offers right now. Compared later with your completed
-- quests, this reveals prerequisites QuestieDB doesn't know about.
local function recordOffers()
  if not (C_GossipInfo and C_GossipInfo.GetAvailableQuests) then return end
  local offers = safe(C_GossipInfo.GetAvailableQuests) or {}
  local _, npc = guidInfo(UnitGUID("npc"))
  if not npc then return end
  local ids = {}
  for _, info in ipairs(offers) do
    if info.questID then table.insert(ids, info.questID) end
  end
  table.sort(ids)
  log("OFFER", npc, table.concat(ids, ","))
  RS.lastOffer = { npc = npc, ids = ids, time = GetTime() }
end

H.GOSSIP_SHOW = function()
  openWindow = "gossip"
  recordOffers()
end
H.QUEST_GREETING, H.QUEST_PROGRESS, H.QUEST_FINISHED = opener("quest"), opener("quest"), closer
H.TAXIMAP_CLOSED = closer
-- Opening your class trainer counts as training (for the "time to train" reminder).
H.TRAINER_SHOW = function()
  if IsTradeskillTrainer and IsTradeskillTrainer() then return end    -- a profession trainer
  local c = DB.chars[charKey()]
  if not c then return end
  c.trained = UnitLevel("player")
  log("TRAIN", c.trained)
end
-- When did this character last train? Unknown for characters from before this was tracked:
-- assume two levels ago, so they get one reminder.
function RS.TrainedLevel()
  local c = DB.chars and DB.chars[charKey()]
  if not c then return nil end
  if not c.trained then c.trained = math.max(1, (UnitLevel("player") or 1) - 2) end
  return c.trained
end
H.TAXIMAP_OPENED = function()
  openWindow = "taxi"
  local c = DB.chars[charKey()]
  if not c then return end
  c.taxi = c.taxi or {}
  local map = safe(GetTaxiMapID) or (C_Map and safe(C_Map.GetBestMapForUnit, "player"))
  local nodes = (C_TaxiMap and C_TaxiMap.GetAllTaxiNodes and map) and safe(C_TaxiMap.GetAllTaxiNodes, map)
  local n = 0
  if nodes then
    for _, node in ipairs(nodes) do
      local x, y
      if node.position then x, y = node.position:GetXY() end
      c.taxi[node.nodeID or node.name] = { name = node.name, map = map, x = x, y = y, state = node.state }
      n = n + 1
    end
  elseif NumTaxiNodes then
    for i = 1, (safe(NumTaxiNodes) or 0) do
      local x, y = safe(TaxiNodePosition, i)
      c.taxi[safe(TaxiNodeName, i) or i] = { name = safe(TaxiNodeName, i), x = x, y = y, kind = safe(TaxiNodeGetType, i) }
      n = n + 1
    end
  end
  log("TAXIMAP", map or "", n)
end
H.UI_INFO_MESSAGE = function(_, a1, a2)
  local msg = type(a2) == "string" and a2 or a1
  if type(msg) == "string" and msg:lower():find("flight") then
    log("FP", msg, posString())
    RS.lastFlightPathMsg = time and time() or 0
  end
end

-- Does this character know flight path `node`? From the last flight map you opened, or a
-- "new flight path discovered" message in the last couple of minutes.
function RS.KnowsFlightPath(node)
  local c = DB and DB.chars and DB.chars[charKey()]
  local n = c and c.taxi and (c.taxi[node] or c.taxi[tostring(node)])
  if n and n.state ~= nil and n.state ~= 2 then return true end
  if RS.lastFlightPathMsg and time and time() - RS.lastFlightPathMsg < 120 then return true end
  return false
end
if hooksecurefunc and TakeTaxiNode then
  hooksecurefunc("TakeTaxiNode", function(i) log("TAXI", safe(TaxiNodeName, i) or i, posString()) end)
end

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------
local sampleTicker

local function startSession()
  local c = DB.chars[charKey()] or {}
  DB.chars[charKey()] = c
  c.class = select(2, UnitClass("player"))
  c.race = select(2, UnitRace("player"))
  c.faction = UnitFactionGroup("player")
  c.level = UnitLevel("player")

  S = {
    char = charKey(), class = c.class, race = c.race, level = c.level,
    start = date("%Y-%m-%d %H:%M:%S"), t0 = GetTime(), version = VERSION,
    samples = {}, events = {},
  }
  tinsert(DB.sessions, S)
  playerGUID = UnitGUID("player")
  lastInput = GetTime()

  runProbe()
  snapshotGear()
  snapshotCompleted()
  local ok, err = pcall(dumpMaps)
  if not ok then recordError("dumpMaps", err) end
  -- Quest log, XP and position aren't ready at login: snapshot shortly after, then every minute.
  local function snap()
    local ok2, err2 = pcall(snapshotState)
    if not ok2 then recordError("snapshotState", err2) end
    ok2, err2 = pcall(snapshotCompleted)
    if not ok2 then recordError("snapshotCompleted", err2) end
  end
  C_Timer.After(10, snap)
  C_Timer.NewTicker(60, snap)
  lastLog = readQuestLog()
  H.PLAYER_XP_UPDATE("player")

  if sampleTicker then sampleTicker:Cancel() end
  sampleTicker = C_Timer.NewTicker(SAMPLE_EVERY, sample)

  say("v%s loaded. Logging is %s. QuestieDB: %s. Type /rscout for commands.",
    VERSION, DB.logging and "|cff00ff00ON|r" or "|cffff4444OFF|r", DB.probe.questieDB)
end

H.ADDON_LOADED = function(name)
  if name ~= ADDON then return end
  RouteScoutDB = RouteScoutDB or {}
  DB = RouteScoutDB
  DB.sessions = DB.sessions or {}
  DB.chars = DB.chars or {}
  DB.quests = DB.quests or {}
  DB.probe = DB.probe or {}
  DB.probe.events = DB.probe.events or {}
  if DB.logging == nil then DB.logging = true end
  DB.version = VERSION
end

H.PLAYER_LOGIN = function()
  startSession()
  if RS.Path then
    local ok, err = pcall(RS.Path.Init)
    if not ok then recordError("path init", err) end
  end
  if RS.Guide then
    local ok, err = pcall(RS.Guide.Init)
    if not ok then recordError("guide init", err) end
  end
  if RS.Minimap then
    local ok, err = pcall(RS.Minimap.Init)
    if not ok then recordError("minimap init", err) end
  end
end
H.PLAYER_LOGOUT = function()
  if S then S.stop = date("%Y-%m-%d %H:%M:%S"); S.minutes = floor((GetTime() - S.t0) / 60) end
end

-- "RouteScout has been blocked from an action": record which function, so it can be fixed.
local function blocked(kind)
  return function(addon, func)
    if addon ~= "RouteScout" then return end
    log("BLOCKED", kind, tostring(func), InCombatLockdown and tostring(InCombatLockdown()) or "")
    RouteScoutDB = RouteScoutDB or {}
    RouteScoutDB.blocked = RouteScoutDB.blocked or {}
    tinsert(RouteScoutDB.blocked, fmt("%s %s %s", date("%Y-%m-%d %H:%M:%S"), kind, tostring(func)))
    while #RouteScoutDB.blocked > 30 do table.remove(RouteScoutDB.blocked, 1) end
    recordError(kind, tostring(func) .. "\n" .. (debugstack and debugstack(2, 12, 0) or ""))
  end
end
H.ADDON_ACTION_BLOCKED = blocked("ADDON_ACTION_BLOCKED")
H.ADDON_ACTION_FORBIDDEN = blocked("ADDON_ACTION_FORBIDDEN")

frame:SetScript("OnEvent", function(_, event, ...)
  local h = H[event]
  if not h then return end
  local ok, err = pcall(h, ...)
  if not ok then recordError(event, err) end
end)

-- Register every handled event; some may not exist on this client, so record which do.
local registered = {}
for event in pairs(H) do
  registered[event] = pcall(frame.RegisterEvent, frame, event)
end
H.PLAYER_LOGIN = (function(orig)
  return function(...)
    for event, ok in pairs(registered) do DB.probe.events[event] = ok end
    orig(...)
    for event, ok in pairs(registered) do DB.probe.events[event] = ok end
  end
end)(H.PLAYER_LOGIN)

---------------------------------------------------------------------------
-- Slash commands
---------------------------------------------------------------------------
local function status()
  local mins = S and floor((GetTime() - S.t0) / 60) or 0
  local unknownSeen = 0
  for _, q in pairs(DB.quests) do if q.known == false then unknownSeen = unknownSeen + 1 end end
  say("Logging %s | session %d min, %d samples, %d events | sessions saved: %d",
    DB.logging and "ON" or "OFF", mins, S and #S.samples or 0, S and #S.events or 0, #DB.sessions)
  say("New (non-Questie) quests you've seen: %d | Last scan: %s", unknownSeen,
    DB.scan and fmt("%s, %d missing from QuestieDB", DB.scan.date, DB.scan.missingCount) or "never")
  if DB.errors and #DB.errors > 0 then say("%d errors recorded (they help me fix things).", #DB.errors) end
end

local function help()
  say("/rscout  - status")
  say("/rscout scan  - find quests on the server that QuestieDB is missing (/rscout scan slow if you get disconnected)")
  say("/rscout scan full  - also check quests QuestieDB already knows (slower)")
  say("/rscout scan stop  - cancel a scan")
  say("/rscout guide  - show/hide the route guide (/rscout next, /rscout prev, /rscout step 12)")
  say("/rscout map  - your road to 60: pick zones, see what each choice costs")
  say("/rscout replan  - plan your path again from where you are now")
  say("/rscout reorder - re-order the section you're in from where you stand")
  say("/rscout pace  - how fast you kill (used to time quests and judge grinding)")
  say("/rscout ui modern|classic  - switch RouteScout's windows to the flatter modern look (or back); needs a UI reload")
  say("/rscout pin <percent>  - size of the gold waypoint pin on the map (default 60)")
  say("/rscout sim  - your simulated damage and what each stat is worth (sim compare [item]: one item)")
  say("/rscout gear  - what the gear model has learned (test: measure your spell power; map/bags/quest: toggle upgrade marks)")
  say("/rscout trained <level> - the level you last trained at (for the training reminder)")
  say("/rscout minimap on|off  - show or hide the minimap button")
  say("/rscout log on|off  - pause or resume activity logging")
  say("/rscout probe  - show which game functions this client supports")
  say("/rscout wipe confirm  - delete all recorded data")
end

SLASH_ROUTESCOUT1, SLASH_ROUTESCOUT2 = "/rscout", "/routescout"
SlashCmdList.ROUTESCOUT = function(msg)
  local cmd, arg = strsplit(" ", (msg or ""):lower(), 2)
  if cmd == "" or cmd == "status" then status()
  elseif cmd == "help" then help()
  elseif cmd == "scan" then
    if arg == "stop" then
      if scan then scan.ticker:Cancel(); scan = nil; say("Scan cancelled.") else say("No scan running.") end
    else
      startScan({ full = arg == "full", slow = arg == "slow" })
    end
  elseif cmd == "guide" or cmd == "next" or cmd == "prev" or cmd == "step" then
    if not RS.Guide then return say("Guide not loaded.") end
    local a = (cmd == "guide") and arg or (cmd == "step" and ("step " .. (arg or "1")) or cmd)
    local ok, err = pcall(RS.Guide.Command, a)
    if not ok then recordError("guide cmd", err); say("Guide error recorded.") end
  elseif cmd == "map" then
    if RS.Map then local ok, err = pcall(RS.Map.Toggle); if not ok then recordError("map", err); say("Map error recorded.") end end
  elseif cmd == "trained" then
    local c = DB.chars[charKey()]
    local n = tonumber(arg or "")
    if c and n then c.trained = n; say("Got it: you last trained at level %d.", n); if RS.Guide then pcall(RS.Guide.Reload) end
    else say("Usage: /rscout trained <level>  (the level you last visited your class trainer)") end
  elseif cmd == "gear" then
    local sub = (arg or ""):lower()
    if not RS.Gear then return end
    if sub == "test" then RS.Gear.Test()
    elseif sub == "map" or sub == "bags" or sub == "quest" then
      RS.Gear.SetOpt(sub, not RS.Gear.Opt(sub)); say("Gear upgrades (%s): %s", sub, RS.Gear.Opt(sub) and "on" or "off")
      if RS.Map and RS.Map.Draw then RS.Map.Draw() end
    else RS.Gear.Report() end
  elseif cmd == "pin" then
    local v = tonumber(arg or "")
    if v and v >= 20 and v <= 150 then
      DB.settings = DB.settings or {}; DB.settings.pinScale = v / 100
      if RS.Guide and RS.Guide.ScalePin then pcall(RS.Guide.ScalePin) end
      say("Waypoint pin size: %d%%", v)
    else say("Usage: /rscout pin 60  (waypoint pin size in percent, 20-150)") end
  elseif cmd == "ui" then
    local v = (arg or ""):lower()
    if (v == "modern" or v == "classic") and RS.Style then
      RS.Style.SetLook(v)
      say("Look set to %s. Reload the UI (/reload) to apply it.", v)
    else say("Usage: /rscout ui modern  or  /rscout ui classic  (now: %s)", RS.Style and RS.Style.Look() or "classic") end
  elseif cmd == "switch" then
    if RS.Path and RS.Path.pending then RS.Path.TakeSwitch() else say("No route change waiting.") end
  elseif cmd == "sim" then
    if not RS.Sim then return end
    local sub, rest2 = strsplit(" ", arg or "", 2)
    if sub == "compare" then
      local link = msg:match("(|c.-|h|r)") or msg:match("(|H.-|h.-|h)")
      if link then RS.Sim.Compare(link) else say("Shift-click an item into the command: /rscout sim compare [item]") end
    else RS.Sim.Report() end
  elseif cmd == "pace" then
    say(RS.Pace and RS.Pace.Describe() or "Pace tracking not loaded.")
  elseif cmd == "reorder" then
    if RS.Path and RS.Path.Reorder then RS.Path.Reorder() end
  elseif cmd == "replan" then
    if RS.Path then RS.Path.DB().sugg = nil; RS.Path.reason = "refresh"; RS.Path.Recalc(function(res) if res then say("Path re-planned: about %.0f hours to 60.", res.best.t / 3600) end; if RS.Map then pcall(RS.Map.Draw) end end) end
  elseif cmd == "minimap" then
    if RS.Minimap then RS.Minimap.Set(arg ~= "off") end
  elseif cmd == "log" then
    DB.logging = (arg ~= "off")
    say("Logging %s.", DB.logging and "ON" or "OFF")
  elseif cmd == "snapshot" then
    snapshotState(); snapshotCompleted()
    local c = DB.chars[charKey()]
    local nlog = 0
    for _ in pairs(c.questLog or {}) do nlog = nlog + 1 end
    say("Saved %s: level %d, %d quests in log, %d completed. /reload to write the file.",
      charKey(), c.level or 0, nlog, #(c.completed or {}))
  elseif cmd == "maps" then
    local n = dumpMaps(true)
    say("Recorded geometry for %s maps.", tostring(n))
  elseif cmd == "probe" then
    runProbe()
    local missing = {}
    for name, ok in pairs(DB.probe.funcs) do if not ok then tinsert(missing, name) end end
    table.sort(missing)
    say("Build: %s", DB.probe.build)
    say("Missing functions: %s", #missing > 0 and table.concat(missing, ", ") or "none")
      elseif cmd == "wipe" and arg == "confirm" then
    RouteScoutDB = nil
    say("All data will be deleted on /reload.")
  else help() end
end
