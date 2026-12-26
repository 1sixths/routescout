-- texlua harness for RouteScout_Legacy.lua
local PATH = "/home/claude/RouteScout/RouteScout_Legacy.lua"
local fails = 0
local function check(c, msg) if not c then fails = fails + 1; print("FAIL: " .. msg) else print("ok:   " .. msg) end end

local function reset()
  local keep = { _G = true, print = true, string = true, table = true, math = true, os = true, io = true, pairs = true, ipairs = true,
    type = true, tostring = true, tonumber = true, pcall = true, select = true, next = true, setmetatable = true, getmetatable = true,
    require = true, loadfile = true, dofile = true, error = true, assert = true, unpack = true, rawget = true, rawset = true,
    package = true, coroutine = true, _VERSION = true, collectgarbage = true, load = true, xpcall = true, texlua = true, arg = true, kpse = true,
    lfs = true, status = true, tex = true, token = true, node = true, callback = true, lua = true, utf8 = true, debug = true, newtoken = true }
  for k in pairs(_G) do if not keep[k] then _G[k] = nil end end
  _G.RouteScout = {}
  _G.RouteScoutWorld = { dungeons = { { name = "Ragefire Chasm" }, { name = "Wailing Caverns" }, { name = "Scarlet Monastery" },
    { name = "The Temple of Atal'Hakkar" }, { name = "Blackrock Spire" }, { name = "Stratholme" }, { name = "Dire Maul" } } }
  local t = 0
  _G.GetTime = function() t = t + 20; return t end
  _G.UnitName = function() return "Tester" end
  _G.GetRealmName = function() return "Realm" end
end
local frame
local function stubFrame()
  _G.CreateFrame = function()
    local f = { ev = {} }
    function f:RegisterEvent(e) self.ev[e] = true end
    function f:SetScript(_, fn) self.fn = fn end
    frame = f
    return f
  end
end
local function load_()
  local chunk = assert(loadfile(PATH)); chunk()
  return _G.RouteScout.Legacy
end
local function tier(st, name) for _, t in ipairs(st.tiers) do if t.name == name then return t end end end
local function item(t, label) for _, i in ipairs(t.items) do if i.label == label then return i end end end

-- 1. achievement API
reset(); stubFrame()
_G.issecretvalue = function() return false end
local ACH = { [100] = { "Novice Spelunker", 1, false, { {"Ragefire Chasm", true}, {"The Deadmines", true}, {"Wailing Caverns", false} } },
              [101] = { "Experienced Spelunker", 1, false, { {"Scarlet Monastery: Graveyard", true}, {"Scarlet Monastery: Library", false} } },
              [102] = { "Master Spelunker", 1, true, {} } }
_G.GetCategoryList = function() return { 1, 2 } end
_G.GetCategoryNumAchievements = function(c) if c == 2 then return 3 end return 1 end
_G.GetAchievementInfo = function(a, b)
  local id = b and (a == 2 and 100 + b - 1 or 999) or a
  local r = ACH[id]; if not r then return id, "Other" .. id, 0, false end
  return id, r[1], r[2], r[3]
end
_G.GetAchievementNumCriteria = function(id) return #ACH[id][4] end
_G.GetAchievementCriteriaInfo = function(id, i) local c = ACH[id][4][i]; return c[1], 0, c[2] end
_G.C_Timer = { After = function(_, fn) fn() end }
local L = load_()
local st = L.Status()
check(st.source == "achievement", "achievement source")
local n = tier(st, "Novice Spelunker")
check(n.done == false and n.have == 2 and n.need == 7, "novice have 2/7 not done")
check(item(n, "Ragefire Chasm").done == true and item(n, "Ragefire Chasm").dungeon == "Ragefire Chasm", "RFC done + mapped")
check(item(n, "Wailing Caverns").done == false, "WC not done")
check(item(n, "The Deadmines").dungeon == nil, "Deadmines unmapped on this faction")
check(item(n, "Hall of Thanes").done == nil, "Hall of Thanes unknown")
local e = tier(st, "Experienced Spelunker")
check(item(e, "Scarlet Monastery (Graveyard)").done == true and item(e, "Scarlet Monastery (Library)").done == false, "SM wings from criteria")
check(tier(st, "Master Spelunker").done == true, "master completed")
local tn, d = L.Needs("Wailing Caverns"); check(tn == "Novice Spelunker" and d == false, "Needs(WC) -> Novice,false")
tn, d = L.Needs("Scarlet Monastery"); check(tn == "Experienced Spelunker" and d == false, "Needs(SM) false")
check(L.Needs("The Stockade") == nil, "Needs(unrelated) nil")
frame.fn(frame, "PLAYER_LOGIN"); frame.fn(frame, "CRITERIA_UPDATE")
local P = _G.RouteScoutDB.probe.legacy
check(P and P.source == "achievement" and #P.found == 3 and P.api.GetCategoryList, "probe stored")

-- 2. kills fallback
reset(); stubFrame()
_G.GetInstanceInfo = function() return "The Deadmines", "party", 1 end
L = load_()
check(frame.ev.ENCOUNTER_END, "ENCOUNTER_END registered")
st = L.Status()
check(st.source == "kills" and tier(st, "Novice Spelunker").done == false, "kills: nothing yet -> not done")
frame.fn(frame, "ENCOUNTER_END", 1, "Edwin VanCleef", 1, 5, 0)
check(item(tier(L.Status(), "Novice Spelunker"), "The Deadmines").done == false, "wipe not counted")
frame.fn(frame, "ENCOUNTER_END", 1, "Edwin VanCleef", 1, 5, 1)
st = L.Status(); n = tier(st, "Novice Spelunker")
check(item(n, "The Deadmines").done == true and n.have == 1, "Edwin kill -> Deadmines done")
check(_G.RouteScoutDB.legacy["Tester-Realm"].kills["The Deadmines"]["Edwin VanCleef"] == true, "db record")
check(item(n, "Hall of Thanes").done == nil, "Forever-only dungeon unknown")
_G.GetInstanceInfo = function() return "Alcaz Prison", "party", 1 end
frame.fn(frame, "ENCOUNTER_END", 2, "Some Boss", 1, 5, 1)
local m = tier(L.Status(), "Master Spelunker")
check(item(m, "Alcaz Prison").done == nil and item(m, "Alcaz Prison").recorded == true, "Alcaz kills recorded, not done")

-- 3. no API
reset()
L = load_()
st = L.Status()
check(st.source == "none" and #st.tiers == 3, "no-API: source none")
check(tier(st, "Novice Spelunker").done == nil and item(tier(st, "Novice Spelunker"), "Wailing Caverns").done == nil, "no-API: unknown")
tn, d = L.Needs("Wailing Caverns"); check(tn == "Novice Spelunker" and d == nil, "no-API Needs -> tier, nil")
check(pcall(L.Probe) and _G.RouteScoutDB.probe.legacy.source == "none", "no-API probe")

print(fails == 0 and "ALL PASSED" or (fails .. " FAILED"))
os.exit(fails == 0 and 0 or 1)
