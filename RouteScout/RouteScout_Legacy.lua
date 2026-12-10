local RS = _G.RouteScout
local L = {}
RS.Legacy = L

-- RouteScout_Legacy: which dungeons does the player still need for WoW Forever's
-- three dungeon Legacy challenges (Novice / Experienced / Master Spelunker)?
-- Progress source, in order: (1) achievement API, (2) ENCOUNTER_END kill tracking
-- from now on, (3) unknown.  Every API call is pcall-wrapped and secret-guarded.
-- Not yet listed in RouteScout.toc: add RouteScout_Legacy.lua after RouteScout.lua.

local pcall, pairs, ipairs, type, tostring, select = pcall, pairs, ipairs, type, tostring, select
local floor = math.floor

local function sv(v)               -- nil if the value is "secret"
  local f = _G.issecretvalue
  if f then
    local ok, s = pcall(f, v)
    if ok and s then return nil end
  end
  return v
end
local function call(name, ...)     -- pcall a global function if it exists; returns ok, results...
  local f = _G[name]
  if type(f) ~= "function" then return false end
  return pcall(f, ...)
end
local function norm(s)
  s = sv(s)
  if type(s) ~= "string" then return "" end
  return (s:lower():gsub("[^%w]", ""))
end

-- Item: label, addon-dungeon-name candidates, FINAL boss name guesses, extra match keys.
-- finals == nil means the final boss is UNKNOWN (Forever-only dungeon): kills are only
-- "recorded", never counted as done.  All finals below come from classic knowledge;
-- anything for a Forever-only dungeon would be a guess, so none are listed.
local function I(label, names, finals, keys) return { label = label, names = names, finals = finals, keys = keys or {} } end

local TIERS = {
  { name = "Novice Spelunker", lo = 15, hi = 25, items = {
    I("Ragefire Chasm", {"Ragefire Chasm"}, {"Taragaman the Hungerer"}),
    I("Hall of Thanes", {"The Hall of Thanes", "Hall of Thanes"}, nil),
    I("Ruins of Lordaeron", {"Ruins of Lordaeron"}, nil),
    I("Wailing Caverns", {"Wailing Caverns"}, {"Mutanus the Devourer"}),
    I("The Deadmines", {"The Deadmines", "Deadmines"}, {"Edwin VanCleef"}, {"deadmines"}),
    I("Shadowfang Keep", {"Shadowfang Keep"}, {"Archmage Arugal"}),
    I("Excavation Site: Wetlands", {"Excavation Site: Wetlands"}, nil),
  } },
  { name = "Experienced Spelunker", lo = 26, hi = 45, items = {
    I("City of Dalaran", {"City of Dalaran"}, nil),
    I("Blackfathom Deeps", {"Blackfathom Deeps"}, {"Aku'mai"}),
    I("Gnomeregan", {"Gnomeregan"}, {"Mekgineer Thermaplugg"}),
    I("The Drowned City", {"The Drowned City"}, nil),
    I("Scarlet Monastery (Graveyard)", {"Scarlet Monastery"}, {"Bloodmage Thalnos"}, {"scarletmonasterygraveyard", "smgraveyard"}),
    I("Scarlet Monastery (Library)", {"Scarlet Monastery"}, {"Arcanist Doan"}, {"scarletmonasterylibrary", "smlibrary"}),
    I("Scarlet Monastery (Armory)", {"Scarlet Monastery"}, {"Herod"}, {"scarletmonasteryarmory", "smarmory"}),
    I("Scarlet Monastery (Cathedral)", {"Scarlet Monastery"}, {"High Inquisitor Whitemane"}, {"scarletmonasterycathedral", "smcathedral"}),
    I("Razorfen Kraul", {"Razorfen Kraul"}, {"Charlga Razorflank"}),
    I("Krol'dok Stronghold", {"Krol'dok Stronghold"}, nil),
  } },
  { name = "Master Spelunker", lo = 46, hi = 60, items = {
    I("Razorfen Downs", {"Razorfen Downs"}, {"Amnennar the Coldbringer"}),
    I("Uldaman", {"Uldaman"}, {"Archaedas"}),
    I("Zul'Farrak", {"Zul'Farrak"}, {"Chief Ukorz Sandscalp"}),
    I("Maraudon", {"Maraudon"}, {"Princess Theradras"}),
    I("Alcaz Prison", {"Alcaz Prison"}, nil),
    I("The Temple of Atal'Hakkar", {"The Temple of Atal'Hakkar", "Sunken Temple"}, {"Shade of Eranikus"}, {"suntentemple", "sunkentemple"}),
    I("Blackrock Depths", {"Blackrock Depths"}, {"Emperor Dagran Thaurissan"}),
    I("Blackmaw Hold", {"Blackmaw Hold"}, nil),
    I("Lower Blackrock Spire", {"Blackrock Spire"}, {"Overlord Wyrmthalak"}, {"lowerblackrockspire", "lbrs"}),
    I("Upper Blackrock Spire", {"Blackrock Spire"}, {"General Drakkisath"}, {"upperblackrockspire", "ubrs"}),
    I("Scholomance", {"Scholomance"}, {"Darkmaster Gandling"}),
    I("Stratholme (Live / Main Gate)", {"Stratholme"}, {"Balnazzar"}, {"stratholmelive", "stratholmemaingate"}),
    I("Stratholme (Undead / Service Entrance)", {"Stratholme"}, {"Baron Rivendare"}, {"stratholmeundead", "stratholmeserviceentrance"}),
    I("Dire Maul (East)", {"Dire Maul"}, {"Alzzin the Wildshaper"}, {"diremauleast"}),
    I("Dire Maul (West)", {"Dire Maul"}, {"Prince Tortheldrin"}, {"diremaulwest"}),
    I("Dire Maul (North)", {"Dire Maul"}, {"King Gordok"}, {"diremaulnorth"}),
    I("The Shaper's Terrace", {"The Shaper's Terrace", "Shaper's Terrace"}, nil),
  } },
}
L.TIERS = TIERS

-- Precompute match keys (normalized label + extra keys + final boss names).
for _, t in ipairs(TIERS) do
  for _, it in ipairs(t.items) do
    local k = { norm(it.label) }
    if not it.label:find("%(") then k[#k + 1] = norm(it.names[1]) end
    for _, x in ipairs(it.keys) do k[#k + 1] = norm(x) end
    for _, b in ipairs(it.finals or {}) do k[#k + 1] = norm(b) end
    it.mk = k
  end
end

---------------------------------------------------------------------------
-- addon dungeon names (current faction's world data)
---------------------------------------------------------------------------
local function addonDungeons()
  local set = {}
  local W = _G.RouteScoutWorld or _G.RouteScoutWorldAlliance
  if type(W) == "table" and type(W.dungeons) == "table" then
    for _, d in ipairs(W.dungeons) do
      if type(d) == "table" and type(d.name) == "string" then set[d.name] = true end
    end
  end
  return set
end
local function resolveDungeon(it, set)
  for _, n in ipairs(it.names) do if set[n] then return n end end
  return nil
end

---------------------------------------------------------------------------
-- state / cache
---------------------------------------------------------------------------
local ach = {}            -- tierName -> { id=, name=, completed=, crit={ {str=, done=} } }
local achScanned = false
local lastRefresh = -100

local function now()
  local ok, t = call("GetTime")
  return ok and type(t) == "number" and t or 0
end
local function db()
  local d = _G.RouteScoutDB
  if type(d) ~= "table" then d = {}; _G.RouteScoutDB = d end
  return d
end
local function charKey()
  local _, n = call("UnitName", "player")
  local _, r = call("GetRealmName")
  n, r = sv(n), sv(r)
  return tostring(type(n) == "string" and n or "?") .. "-" .. tostring(type(r) == "string" and r or "")
end
local function killsTable(create)
  local d = _G.RouteScoutDB
  if type(d) ~= "table" then if not create then return nil end d = db() end
  if type(d.legacy) ~= "table" then if not create then return nil end d.legacy = {} end
  local k = charKey()
  if type(d.legacy[k]) ~= "table" then if not create then return nil end d.legacy[k] = {} end
  if type(d.legacy[k].kills) ~= "table" then if not create then return nil end d.legacy[k].kills = {} end
  return d.legacy[k].kills
end

local killsAvailable = false   -- true once ENCOUNTER_END registered successfully

---------------------------------------------------------------------------
-- source 1: achievements
---------------------------------------------------------------------------
local function tierForName(name)
  local n = norm(name)
  if not n:find("spelunker", 1, true) then return nil end
  for _, t in ipairs(TIERS) do
    if n:find(norm(t.name:match("^(%S+)")), 1, true) then return t.name end
  end
  return nil
end

local function readAch(id)
  local ok, aid, name, points, completed = call("GetAchievementInfo", id)
  if not ok then return nil end
  name = sv(name)
  local rec = { id = id, name = name, points = sv(points), completed = sv(completed) and true or false, crit = {} }
  local ok2, n = call("GetAchievementNumCriteria", id)
  n = ok2 and sv(n) or 0
  if type(n) == "number" then
    for i = 1, floor(n) do
      local okc, s, ctype, done = call("GetAchievementCriteriaInfo", id, i)
      if okc then
        s, done = sv(s), sv(done)
        rec.crit[#rec.crit + 1] = { str = type(s) == "string" and s or "", ctype = sv(ctype), done = done and true or false }
      end
    end
  end
  return rec
end

local function scanAchievements()
  local found = {}
  local okc, cats = call("GetCategoryList")
  if okc and type(cats) == "table" then
    for _, cat in ipairs(cats) do
      local okn, num = call("GetCategoryNumAchievements", cat, true)
      num = okn and sv(num)
      if type(num) == "number" then
        for i = 1, floor(num) do
          local ok, id, name = call("GetAchievementInfo", cat, i)
          name = ok and sv(name)
          if type(name) == "string" and name:lower():find("spelunker", 1, true) then
            local tn = tierForName(name)
            if tn and not found[tn] then found[tn] = sv(id) end
          end
        end
      end
    end
  end
  return found
end

local function refreshAch(force)
  local t = now()
  if not force and achScanned and t - lastRefresh < 10 then return end
  lastRefresh = t
  local ids = {}
  if not achScanned then
    ids = scanAchievements()
    achScanned = true
  else
    for tn, a in pairs(ach) do ids[tn] = a.id end
  end
  for tn, id in pairs(ids) do
    if type(id) == "number" then
      local rec = readAch(id)
      if rec then ach[tn] = rec end
    end
  end
end

local function matchCrit(it, critStr)
  local c = norm(critStr)
  if c == "" then return false end
  for _, k in ipairs(it.mk) do
    if k ~= "" and c:find(k, 1, true) then return true end
  end
  return false
end

---------------------------------------------------------------------------
-- source 2: ENCOUNTER_END kills
---------------------------------------------------------------------------
local function killed(kills, it)
  -- final boss killed anywhere (final names are unique; instance name from
  -- GetInstanceInfo may differ per wing, e.g. "Dire Maul - East").
  if not it.finals then return nil end
  if not kills then return false end
  for _, boss in ipairs(it.finals) do
    local nb = norm(boss)
    for _, bosses in pairs(kills) do
      if type(bosses) == "table" then
        for en in pairs(bosses) do if norm(en) == nb then return true end end
      end
    end
  end
  return false
end
local function recorded(kills, it)
  if not kills then return false end
  for _, n in ipairs(it.names) do
    local nn = norm(n)
    for inst, bosses in pairs(kills) do
      if norm(inst):find(nn, 1, true) and type(bosses) == "table" and next(bosses) then return true end
    end
  end
  return false
end

local function onEncounterEnd(_, encID, encName, diff, size, success)
  encName, success = sv(encName), sv(success)
  if type(encName) ~= "string" or encName == "" then return end
  if not (success == 1 or success == true) then return end
  local ok, inst = call("GetInstanceInfo")
  inst = ok and sv(inst)
  if type(inst) ~= "string" or inst == "" then inst = "?" end
  local k = killsTable(true)
  if not k then return end
  if type(k[inst]) ~= "table" then k[inst] = {} end
  k[inst][encName] = true
end

---------------------------------------------------------------------------
-- public API
---------------------------------------------------------------------------
local function combine(a, b)  -- AND over tri-state
  if a == false or b == false then return false end
  if a == nil or b == nil then return nil end
  return true
end

function L.Status()
  refreshAch(false)
  local set = addonDungeons()
  local kills = killsTable(false)
  local source = "none"
  local out = { source = "none", tiers = {} }
  local anyAch, anyKills = false, false
  for _, t in ipairs(TIERS) do
    local a = ach[t.name]
    local useAch = a and (#a.crit > 0 or a.completed)
    local tier = { name = t.name, lo = t.lo, hi = t.hi, have = 0, need = #t.items, items = {} }
    if useAch then
      anyAch = true
      tier.src = "achievement"
    elseif killsAvailable then
      anyKills = true
      tier.src = "kills"
    end
    local allTrue, anyFalse = true, false
    for _, it in ipairs(t.items) do
      local row = { label = it.label, dungeon = resolveDungeon(it, set), done = nil }
      if useAch then
        if a.completed then
          row.done = true
        else
          local seen = false
          for _, c in ipairs(a.crit) do
            if matchCrit(it, c.str) then
              seen = true
              if c.done then row.done = true end
            end
          end
          if row.done == nil and seen then row.done = false end
        end
      elseif killsAvailable then
        row.done = killed(kills, it)
        if row.done == nil then row.recorded = recorded(kills, it) end  -- Forever-only: kills recorded, not "done"
      end
      if row.done then tier.have = tier.have + 1 else allTrue = false end
      if row.done == false then anyFalse = true end
      tier.items[#tier.items + 1] = row
    end
    if useAch and a.completed then tier.done = true
    elseif allTrue then tier.done = true
    elseif anyFalse then tier.done = false
    else tier.done = nil end
    out.tiers[#out.tiers + 1] = tier
  end
  if anyAch then source = "achievement" elseif anyKills then source = "kills" end
  out.source = source
  return out
end

function L.Needs(dungeonName)
  dungeonName = sv(dungeonName)
  if type(dungeonName) ~= "string" then return nil end
  local st = L.Status()
  local set = addonDungeons()
  local foundTier, res, any, tierDone = nil, true, false, nil
  for ti, t in ipairs(TIERS) do
    for ii, it in ipairs(t.items) do
      local match = (resolveDungeon(it, set) == dungeonName)
      if not match then for _, n in ipairs(it.names) do if n == dungeonName then match = true end end end
      if match then
        any = true
        if not foundTier then foundTier = t.name; tierDone = st.tiers[ti] and st.tiers[ti].done end
        res = combine(res, st.tiers[ti].items[ii].done)
      end
    end
  end
  if not any then return nil end
  -- a finished challenge needs nothing more, even dungeons you never ran for it
  if tierDone == true then res = true end
  return foundTier, res, tierDone
end

function L.Probe()
  local P = {
    time = (type(_G.time) == "function") and select(2, pcall(_G.time)) or nil,
    api = {}, found = {}, legacyGlobals = {}, source = "none",
  }
  for _, n in ipairs({ "GetCategoryList", "GetCategoryNumAchievements", "GetAchievementInfo",
      "GetAchievementNumCriteria", "GetAchievementCriteriaInfo", "issecretvalue", "GetInstanceInfo" }) do
    P.api[n] = type(_G[n]) == "function"
  end
  P.api.C_AchievementInfo = type(_G.C_AchievementInfo) == "table"
  P.api.killsRegistered = killsAvailable
  pcall(function()
    refreshAch(true)
    for tn, a in pairs(ach) do
      local crit = {}
      for i, c in ipairs(a.crit) do
        if i > 40 then break end
        crit[#crit + 1] = c.str .. (c.done and " [x]" or " [ ]")
      end
      P.found[#P.found + 1] = { tier = tn, id = a.id, name = a.name, completed = a.completed, numCriteria = #a.crit, criteria = crit }
    end
  end)
  pcall(function()
    local n = 0
    for k, v in pairs(_G) do
      if type(k) == "string" and k:lower():find("legacy", 1, true) then
        n = n + 1
        if n > 50 then break end
        P.legacyGlobals[#P.legacyGlobals + 1] = k .. ":" .. type(v)
      end
    end
  end)
  local ok, st = pcall(L.Status)
  if ok and st then P.source = st.source end
  local d = db()
  if type(d.probe) ~= "table" then d.probe = {} end
  d.probe.legacy = P
  return P
end

---------------------------------------------------------------------------
-- events
---------------------------------------------------------------------------
local frame
do
  local ok, f = call("CreateFrame", "Frame")
  if ok and type(f) == "table" and f.RegisterEvent and f.SetScript then
    frame = f
    local ok1 = pcall(f.RegisterEvent, f, "ENCOUNTER_END")
    killsAvailable = ok1 and true or false
    pcall(f.RegisterEvent, f, "PLAYER_LOGIN")
    pcall(f.RegisterEvent, f, "ACHIEVEMENT_EARNED")
    pcall(f.RegisterEvent, f, "CRITERIA_UPDATE")
    f:SetScript("OnEvent", function(self, event, ...)
      if event == "ENCOUNTER_END" then
        pcall(onEncounterEnd, event, ...)
      elseif event == "PLAYER_LOGIN" then
        local C = _G.C_Timer
        if type(C) == "table" and type(C.After) == "function" then
          pcall(C.After, 5, function() pcall(L.Probe) end)
        end
      else  -- ACHIEVEMENT_EARNED / CRITERIA_UPDATE (refresh throttled to 10 s)
        pcall(refreshAch, false)
      end
    end)
  end
end
