-- run: texlua /home/claude/test/simdata_test.lua
local fails, count = 0, 0
local function eq(a, b, msg)
  count = count + 1
  local function ser(v)
    if type(v) == "number" and v == math.floor(v) then return string.format("%d", v) end if type(v) ~= "table" then return tostring(v) end
    local ks = {}
    for k in pairs(v) do ks[#ks+1] = k end
    table.sort(ks, function(x, y) return tostring(x) < tostring(y) end)
    local o = {}
    for _, k in ipairs(ks) do o[#o+1] = tostring(k) .. "=" .. ser(v[k]) end
    return "{" .. table.concat(o, ",") .. "}"
  end
  if ser(a) ~= ser(b) then fails = fails + 1; print("FAIL " .. msg .. "\n  got  " .. ser(a) .. "\n  want " .. ser(b)) end
end

-- stubs
local SECRET = {}
_G.RouteScout = {}
_G.issecretvalue = function(v) return v == SECRET end
_G.Enum = { PowerType = { Mana = 0 }, SpellBookSpellBank = { Player = 0 }, SpellBookItemType = { Spell = 1, FutureSpell = 2 } }
local sp = { [2] = 100, [3] = 40, [4] = 0, [5] = 0, [6] = 0, [7] = 0 }
_G.UnitLevel = function() return 60 end
_G.UnitDamage = function() return 100, 150, 0, 0, 0, 0, 1 end
_G.UnitAttackSpeed = function() return 2.6, 0 end
_G.UnitAttackPower = function() return 500, 50, -10 end
_G.GetSpellBonusDamage = function(i) return sp[i] end
_G.GetCritChance = function() return 5.5 end
_G.GetSpellCritChance = function() return 3.2 end
_G.UnitPower = function() return 800 end
_G.UnitPowerMax = function() return 1000 end
_G.UnitStat = function(u, i) return 10 * i, 11 * i, 0, 0 end
_G.UnitArmor = function() return 900, 1200 end
_G.UnitName = function() return "Tester" end
_G.GetRealmName = function() return "Forever" end
_G.RouteScoutDB = {}

local texts = {
  [100] = "Unleashes holy energy, dealing 43 to 46 Holy damage to an enemy. Instant.",
  [101] = "Consecrates the land beneath the Paladin, doing 64 Holy damage over 8 sec to enemies who enter the area.",
  [102] = "A passive thing 5 damage.",
  [103] = "Mining stuff.",
}
local book = {
  { name = "Holy Strike", id = 100, rank = "Rank 2" },
  { name = "Consecration", id = 101 },
  { name = "Passive Thing", id = 102, passive = true },
  { name = "Mining", id = 103 },
  { name = "Holy Strike", id = 99, rank = "Rank 1" },
}
_G.C_SpellBook = {
  GetNumSpellBookSkillLines = function() return 1 end,
  GetSpellBookSkillLineInfo = function() return { itemIndexOffset = 0, numSpellBookItems = #book, name = "Paladin" } end,
  GetSpellBookItemInfo = function(i, bank)
    local b = book[i]; return { itemType = 1, spellID = b.id, isPassive = b.passive, name = b.name, actionID = b.id }
  end,
}
local bonus = 0
_G.C_Spell = {
  GetSpellPowerCost = function(id) return { { type = 3, cost = 5 }, { type = 0, cost = 60 + id % 10 } } end,
  GetSpellInfo = function(id) return { name = (id == 99) and "Holy Strike" or nil, castTime = 1500, minRange = 0, maxRange = 30 } end,
  GetSpellDescription = function(id)
    if id == 100 or id == 99 then return "Unleashes holy energy, dealing " .. (43 + bonus) .. " to " .. (46 + bonus) .. " Holy damage to an enemy. Instant." end
    return texts[id]
  end,
  GetSpellSubtext = function(id) return id == 100 and "Rank 2" or (id == 99 and "Rank 1" or "") end,
  GetSpellCooldown = function() return { startTime = 0, duration = 0 } end,
}
_G.GetSpellBaseCooldown = function(id) if id == 100 then return 8000, 1500 end return 0, 0 end
local handler, timers = nil, {}
_G.CreateFrame = function() return { RegisterEvent = function() end, SetScript = function(_, _, f) handler = f end } end
_G.C_Timer = { After = function(_, f) timers[#timers + 1] = f end }

dofile("/home/claude/RouteScout/RouteScout_SimData.lua")
local D = RouteScout.SimData

-- Parse
local S = {
  "Fills the Paladin with holy spirit for 30 sec. The Paladin's melee attacks deal an additional 9 Holy damage.",
  texts[100],
  "A holy strike that deals weapon damage plus 29% and an additional 10 to 12 Holy damage.",
  texts[101],
  "Causes 7 Holy damage to any enemy that strikes a party member who has this aura.",
  "|cffffffffDeals|r 1,234 damage.",
}
local want = {
  { ranges = {}, values = { 9 }, pct = {}, durations = { 30 } },
  { ranges = { { 43, 46 } }, values = {}, pct = {}, durations = {} },
  { ranges = { { 10, 12 } }, values = {}, pct = { 29 }, durations = {} },
  { ranges = {}, values = { 64 }, pct = {}, durations = { 8 } },
  { ranges = {}, values = { 7 }, pct = {}, durations = {} },
  { ranges = {}, values = { 1234 }, pct = {}, durations = {} },
}
for i, t in ipairs(S) do eq(D.Parse(t), want[i], "parse " .. i) end
eq(D.Parse("lasts 30 min, every 2 sec, 5-7 dmg |TInterface\\x:0|t").durations, { 1800, 2 }, "dur min/every")
eq(D.Parse("every 2 sec, 5-7 dmg |TInterface\\x:0|t").ranges, { { 5, 7 } }, "dash range + texture")
eq(D.Parse(nil), { ranges = {}, values = {}, pct = {}, durations = {} }, "nil")

-- Stats
local st = D.Stats()
eq(st.L, 60, "L"); eq(st.mhMin, 100, "mhMin"); eq(st.mhMax, 150, "mhMax"); eq(st.speed, 2.6, "speed")
eq(st.ap, 540, "ap"); eq(st.sp, 100, "sp"); eq(st.spBySchool[3], 40, "spBySchool")
eq(st.crit, 5.5, "crit"); eq(st.scrit, 3.2, "scrit"); eq(st.mana, 800, "mana"); eq(st.manaMax, 1000, "manaMax")
eq(st.str, 11, "str"); eq(st.agi, 22, "agi"); eq(st.int, 44, "int"); eq(st.spi, 55, "spi"); eq(st.armor, 1200, "armor")
local oldL = _G.UnitLevel; _G.UnitLevel = nil
eq(D.Stats(), nil, "stats nil w/o UnitLevel"); _G.UnitLevel = oldL
local oldAP = _G.UnitAttackPower; _G.UnitAttackPower = function() return SECRET, 5, SECRET end
eq(D.Stats().ap, 5, "secret ap parts dropped"); _G.UnitAttackPower = oldAP
local oldD = _G.UnitDamage; _G.UnitDamage = function() return SECRET, SECRET end
eq(D.Stats(), nil, "secret damage -> nil"); _G.UnitDamage = oldD

-- Spells
local sps = D.Spells()
eq(sps["Passive Thing"], nil, "passive excluded"); eq(sps["Mining"], nil, "profession excluded")
eq(sps["Holy Strike"].id, 100, "highest rank"); eq(sps["Holy Strike"].rank, 2, "rank")
eq(sps["Holy Strike"].cost, 60, "cost mana"); eq(sps["Holy Strike"].cd, 8, "cd"); eq(sps["Holy Strike"].cast, 1.5, "cast")
eq(sps["Holy Strike"].nums.ranges, { { 43, 46 } }, "nums"); eq(sps["Holy Strike"].maxR, 30, "maxR")
eq(sps["Consecration"].nums.durations, { 8 }, "consec dur"); eq(sps["Consecration"].cd, 0, "consec cd")
eq(D.Spells() == sps, true, "cached")
D.Invalidate(); eq(D.Spells() ~= sps, true, "invalidated")

-- Track / TipCoef
D.Track()
local key = "Tester-Forever"
eq(RouteScoutDB.simdata[key].tip["Holy Strike"][100], 44.5, "tip stored")
eq(D.TipCoef("Holy Strike"), nil, "one level -> nil")
sp[2] = 103; bonus = 1; D.Invalidate(); D.Track()
eq(D.TipCoef("Holy Strike"), nil, "levels <5 apart -> nil")
sp[2] = 200; bonus = 50; D.Invalidate(); D.Track()
eq(math.abs(D.TipCoef("Holy Strike") - (94.5 - 44.5) / 100) < 1e-9, true, "coef 0.5")
for s = 1, 10 do sp[2] = 300 + s * 10; bonus = s; D.Invalidate(); D.Track() end
local n = 0; for _ in pairs(RouteScoutDB.simdata[key].tip["Holy Strike"]) do n = n + 1 end
eq(n, 6, "max 6 levels")
eq(RouteScoutDB.simdata[key].tip["Holy Strike"][100] ~= nil, true, "lowest extreme kept")
eq(RouteScoutDB.simdata[key].tip["Holy Strike"][400] ~= nil, true, "newest kept")

-- events
sp[2] = 100; bonus = 0
handler(nil, "PLAYER_EQUIPMENT_CHANGED"); eq(#timers >= 1, true, "equip schedules track")
for _, f in ipairs(timers) do f() end
handler(nil, "PLAYER_LOGIN"); eq(#timers >= 2, true, "login schedules")

-- Report
local rep = D.Report()
eq(#rep, 2, "report lines")
print(table.concat(rep, "\n"))
print(("%d checks, %d failed"):format(count, fails))
os.exit(fails == 0 and 0 or 1)
