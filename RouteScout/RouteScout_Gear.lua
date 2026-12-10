-- RouteScout gear: how much an item is worth to you, and whether it's an upgrade.
--
-- Scoring starts from sensible per-class stat weights (Pawn-style). As you fight, it learns how
-- YOUR damage actually splits: auto attacks, physical abilities, spells, damage over time, and
-- how often each lands. From that it works out what a point of attack power, spell power, crit
-- or weapon DPS is really worth to you, and blends that in (fully after ~30 min of combat).
-- Survivability (stamina, armor) keeps its default share.
local RS = _G.RouteScout
local G = {}
RS.Gear = G

-- WoW Forever runs the modern client API: several old globals moved into C_ namespaces.
local GetItemInfo = _G.GetItemInfo or (C_Item and C_Item.GetItemInfo)
local GetItemStats = _G.GetItemStats or (C_Item and C_Item.GetItemStats)
local GetSpellPowerCost = _G.GetSpellPowerCost or (C_Spell and C_Spell.GetSpellPowerCost)
local GetSpellBonusDamage = _G.GetSpellBonusDamage
-- Forever hides some combat numbers from addons ("secret values"); touching them errors.
local hasAura
local function plain(v) if issecretvalue and issecretvalue(v) then return nil end return v end
local function UnitBuff(unit, i)
  if _G.UnitBuff then return _G.UnitBuff(unit, i) end
  local a = C_UnitAuras and C_UnitAuras.GetAuraDataByIndex and C_UnitAuras.GetAuraDataByIndex(unit, i, "HELPFUL")
  return a and a.name
end

---------------------------------------------------------------------------
-- Stats
---------------------------------------------------------------------------
-- GetItemStats keys -> our short names
local KEYS = {
  ITEM_MOD_STRENGTH_SHORT = "str", ITEM_MOD_AGILITY_SHORT = "agi", ITEM_MOD_STAMINA_SHORT = "sta",
  ITEM_MOD_INTELLECT_SHORT = "int", ITEM_MOD_SPIRIT_SHORT = "spi", RESISTANCE0_NAME = "armor",
  ITEM_MOD_ATTACK_POWER_SHORT = "ap", ITEM_MOD_RANGED_ATTACK_POWER_SHORT = "rap",
  ITEM_MOD_SPELL_POWER_SHORT = "sp", ITEM_MOD_SPELL_DAMAGE_DONE_SHORT = "sp", ITEM_MOD_SPELL_DAMAGE_DONE = "sp",
  ITEM_MOD_SPELL_HEALING_DONE_SHORT = "heal",
  ITEM_MOD_CRIT_RATING_SHORT = "crit", ITEM_MOD_CRIT_MELEE_RATING_SHORT = "crit", ITEM_MOD_CRIT_SPELL_RATING_SHORT = "scrit",
  ITEM_MOD_HIT_RATING_SHORT = "hit", ITEM_MOD_HIT_MELEE_RATING_SHORT = "hit", ITEM_MOD_HIT_SPELL_RATING_SHORT = "shit",
  ITEM_MOD_DAMAGE_PER_SECOND_SHORT = "dps", ITEM_MOD_DEFENSE_SKILL_RATING_SHORT = "def",
  ITEM_MOD_DODGE_RATING_SHORT = "dodge", ITEM_MOD_PARRY_RATING_SHORT = "parry", ITEM_MOD_BLOCK_RATING_SHORT = "block",
  ITEM_MOD_BLOCK_VALUE_SHORT = "bv", ITEM_MOD_MANA_REGENERATION_SHORT = "mp5", ITEM_MOD_POWER_REGEN0_SHORT = "mp5",
}

-- school spell damage ("+X holy spell damage") counts for the classes that use that school
local SCHOOLS = {
  PALADIN = { HOLY = 1 }, PRIEST = { HOLY = 1, SHADOW = 1 }, MAGE = { FIRE = 1, FROST = 1, ARCANE = 1 },
  WARLOCK = { SHADOW = 1, FIRE = 1 }, SHAMAN = { NATURE = 1, FIRE = 1, FROST = 1 }, DRUID = { NATURE = 1, ARCANE = 1 },
}
local function classTag() local _, c = UnitClass("player"); return c or "WARRIOR" end
function G.Stats(link)
  local raw = GetItemStats and GetItemStats(link)
  if not raw then return nil end
  local st = {}
  for k, v in pairs(raw) do
    local n = KEYS[k]
    if not n then                             -- unknown key: match loosely
      local u = k:upper()
      local school = u:match("(HOLY)") or u:match("(SHADOW)") or u:match("(FIRE)") or u:match("(FROST)") or u:match("(NATURE)") or u:match("(ARCANE)")
      if school and (u:find("DAMAGE") or u:find("POWER") or u:find("SPELL")) then
        n = "sp_" .. school                                   -- worth spell power x your share of that school
      elseif u:find("SPELL") and (u:find("DAMAGE") or u:find("POWER")) then n = "sp"
      elseif u:find("ATTACK_POWER") then n = "ap"
      elseif u:find("HEAL") then n = "heal"
      elseif u:find("RESIST") then n = "other" end
      if not n and RouteScoutDB then                         -- tell us about it: logged for a fix
        RouteScoutDB.unknownStats = RouteScoutDB.unknownStats or {}
        RouteScoutDB.unknownStats[k] = (RouteScoutDB.unknownStats[k] or 0) + 1
      end
    end
    if n then st[n] = (st[n] or 0) + v end
  end
  return st
end

---------------------------------------------------------------------------
-- Default weights (per point; leveling-oriented). "pivot" is the stat the class mostly scales
-- with; the learned model is expressed in DPS per point and the defaults are converted through it.
---------------------------------------------------------------------------
local DEF = {
  WARRIOR = { pivot = "ap", str = 2, agi = 1.2, sta = .07, ap = 1, crit = 20, hit = 14, armor = .001, dps = 9, def = .05, dodge = .05, parry = .05, block = .05, bv = .05 },
  PALADIN = { pivot = "ap", str = 2, agi = .9, sta = .07, int = .4, spi = .02, ap = 1, sp = .9, crit = 14, hit = 10, armor = .001, dps = 8, mp5 = 1, def = .05, block = .05, bv = .05 },
  -- Forever protection paladins do much of their damage with holy spells (seals, Consecration)
  -- (Sam's test at 16: 1 spell power ~ 0.12 DPS, 1 strength = 2 AP ~ 0.14 DPS on auto attacks)
  PALADIN_PROT = { pivot = "sp", sp = 1, str = 1.1, ap = .55, sta = .07, int = .3, agi = .3, spi = .12, armor = .001, crit = 8, hit = 8, dps = 5, def = .05, block = .05, bv = .05, mp5 = .8 },
  ROGUE   = { pivot = "ap", agi = 1.8, str = 1, sta = .5, ap = 1, crit = 22, hit = 16, armor = .01, dps = 9 },
  HUNTER  = { pivot = "ap", agi = 1.8, str = .2, sta = .6, int = .5, spi = .2, ap = .9, rap = 1, crit = 18, hit = 14, armor = .01, dps = 8, mp5 = 1 },
  SHAMAN  = { pivot = "ap", str = 2, agi = .8, sta = .7, int = .6, spi = .3, ap = 1, sp = .9, crit = 14, hit = 10, armor = .015, dps = 8, mp5 = 1.5 },
  DRUID   = { pivot = "ap", str = 2, agi = 1.4, sta = .7, int = .5, spi = .4, ap = 1, sp = .6, crit = 16, hit = 10, armor = .015, dps = 2, mp5 = 1 },
  MAGE    = { pivot = "sp", int = .45, spi = .35, sta = .45, sp = 1, scrit = 10, crit = 10, shit = 10, hit = 10, armor = .005, mp5 = 1.2, dps = .3 },
  PRIEST  = { pivot = "sp", int = .45, spi = .55, sta = .45, sp = 1, heal = .3, scrit = 8, crit = 8, shit = 8, hit = 8, armor = .005, mp5 = 1.5, dps = .3 },
  WARLOCK = { pivot = "sp", int = .35, spi = .12, sta = .07, sp = 1, scrit = 8, crit = 8, shit = 10, hit = 10, armor = .001, mp5 = 1, dps = .3 },
}
-- stats that keep their default (survivability / mana) share, not learned
local KEEP = { sta = true, armor = true, def = true, dodge = true, parry = true, block = true, bv = true, mp5 = true, heal = true }

local function cls() local _, c = UnitClass("player"); return c or "WARRIOR" end
local function db()
  RouteScoutDB.gear = RouteScoutDB.gear or {}
  local key = (UnitName("player") or "?") .. "-" .. (GetRealmName and GetRealmName() or "")
  local d = RouteScoutDB.gear[key]
  if not d then d = { secs = 0, white = 0, phys = 0, magic = 0, dot = 0, nWhite = 0, nPhys = 0, nMagic = 0, nDot = 0, pet = 0 }; RouteScoutDB.gear[key] = d end
  d.wand = d.wand or 0
  return d
end
G.DB = db

---------------------------------------------------------------------------
-- Learning: watch your own damage in combat
---------------------------------------------------------------------------
local inCombat, combatStart = false, 0
local DECAY_SECS = 3 * 3600                    -- older fights fade out over ~3 hours of combat

local oomNow, fightOOM = false, false          -- in a fight and below your main spell's cost
local function add(kind, amt)
  local d = db()
  if oomNow and kind ~= "pet" then d.oomDmg = (d.oomDmg or 0) + amt end
  d[kind] = d[kind] + amt
  local nk = (kind == "white" and "nWhite") or (kind == "phys" and "nPhys") or (kind == "magic" and "nMagic") or (kind == "dot" and "nDot")
  if nk then d[nk] = d[nk] + 1 end
end

-- Spell coefficients: for each of your damage spells, average non-crit hit at each spell power
-- you've had. Two spell powers with enough hits each give the coefficient (damage per point).
local SCHOOL_IDX = { [1] = 1, [2] = 2, [4] = 3, [8] = 4, [16] = 5, [32] = 6, [64] = 7 }
local function spellPower(school)
  local i = SCHOOL_IDX[school]
  return i and GetSpellBonusDamage and GetSpellBonusDamage(i) or 0
end
local function noteSpell(id, name, school, amt, tick)
  local d = db()
  d.spells = d.spells or {}
  local e = d.spells[id]
  if not e then e = { name = name, tick = tick, n = 0, b = {} }; d.spells[id] = e end
  e.n = e.n + 1
  local sp = math.floor(spellPower(school) + .5)
  local b = e.b[sp]
  if not b then
    local cnt = 0
    for _ in pairs(e.b) do cnt = cnt + 1 end
    if cnt >= 6 then return end                               -- a few spell power levels is plenty
    b = { 0, 0 }; e.b[sp] = b
  end
  b[1], b[2] = b[1] + amt, b[2] + 1
end

-- Damage per point of spell power for one spell, if measured (needs 12+ hits at two spell
-- powers at least 5 apart).
-- Damage per second each point of spell power adds to one spell: its damage per fight-second at
-- two spell powers (90+ s of fighting at each, 5+ apart).
function G.Coef(e)
  local best
  for sp1, b1 in pairs(e.b or {}) do
    for sp2, b2 in pairs(e.b or {}) do
      if sp2 - sp1 >= 5 and (b1[2] or 0) >= 90 and (b2[2] or 0) >= 90 then
        local c = (b2[1] / b2[2] - b1[1] / b1[2]) / (sp2 - sp1)
        local w = math.min(b1[2], b2[2]) * (sp2 - sp1)
        if not best or w > best[2] then best = { c, w } end
      end
    end
  end
  if best then return math.max(0, best[1]) end
end

-- The built-in damage meter (WoW Forever runs the modern client, where the combat log is closed
-- to addons). After each fight: your damage per spell, at the spell power you had.
local function dmCall(fn, ...) if type(fn) ~= "function" then return nil end local ok, r = pcall(fn, ...) if ok then return r end end
local function describe(v, depth)                   -- a small picture of what the meter returns
  if type(v) ~= "table" then return (issecretvalue and issecretvalue(v)) and "secret" or type(v) end
  if depth <= 0 then return "table" end
  local out, n = {}, 0
  for k, x in pairs(v) do
    n = n + 1; if n > 12 then break end
    out[tostring(k)] = describe(x, depth - 1)
  end
  return out
end
local function num(t, ...)                          -- first plain number among these fields
  for i = 1, select("#", ...) do local v = plain(t[select(i, ...)]); if type(v) == "number" then return v end end
end
local MELEE = { [6603] = true, [1] = true }
function G.ReadMeter(fightSecs)
  local DM = C_DamageMeter
  if not DM then return end
  local E = Enum or {}
  local ST, MT = E.DamageMeterSessionType or {}, E.DamageMeterType or {}
  local sType = ST.Current or ST.LastCombat or 0
  local mType = MT.DamageDone or 0
  local sess = dmCall(DM.GetCombatSessionFromType, sType, mType)
  RouteScoutDB.probe = RouteScoutDB.probe or {}
  if not RouteScoutDB.probe.dm then
    RouteScoutDB.probe.dm = { session = describe(sess, 3), sessionTypes = describe(ST, 1), meterTypes = describe(MT, 1) }
  end
  if type(sess) ~= "table" then return end
  local me
  for _, src in ipairs(sess.combatSources or sess.sources or {}) do
    if plain(src.isLocalPlayer) or plain(src.name) == UnitName("player") then me = src break end
  end
  if not me then return end
  local spells = me.combatSpells
  if not spells then
    local det = dmCall(DM.GetCombatSessionSourceFromType, sType, mType, me.sourceGUID)
    if not RouteScoutDB.probe.dmSource then RouteScoutDB.probe.dmSource = describe(det, 3) end
    spells = det and (det.combatSpells or det.spells)
  end
  if type(spells) ~= "table" then return end
  local d = db()
  local dur = num(sess, "durationSeconds", "duration")
  -- only a session that is just this fight (not a running total) is usable
  if dur and fightSecs and dur > fightSecs + 10 then RouteScoutDB.probe.dmTooLong = (RouteScoutDB.probe.dmTooLong or 0) + 1 return end
  local secs = dur or fightSecs or 0
  if secs <= 0 then return end
  local physical = ({ WARRIOR = 1, ROGUE = 1, HUNTER = 1 })[cls()]
  local inInst = IsInInstance and select(1, IsInInstance())
  local grouped = (inInst and true or false) or (IsInGroup and IsInGroup() or false)
  if grouped then d.groupSecs = (d.groupSecs or 0) + secs else d.soloSecs = (d.soloSecs or 0) + secs end
  d.spells = d.spells or {}
  for _, sp in ipairs(spells) do
    local id, amt = num(sp, "spellID", "spellId"), num(sp, "totalAmount", "amount", "total")
    if id and amt and amt > 0 then
      if MELEE[id] then d.white = d.white + amt; d.nWhite = d.nWhite + 1; d.meterWhite = (d.meterWhite or 0) + amt
      elseif physical then d.phys = d.phys + amt; d.nPhys = d.nPhys + 1
      else
        d.magic = d.magic + amt; d.nMagic = d.nMagic + 1
        local e = d.spells[id]
        if not e then
          local info = C_Spell and C_Spell.GetSpellInfo and C_Spell.GetSpellInfo(id)
          e = { name = info and info.name or ("spell " .. id), b = {}, n = 0 }; d.spells[id] = e
        end
        e.n = e.n + 1
        local spow = math.floor((GetSpellBonusDamage and (plain(GetSpellBonusDamage(2)) or 0) or 0) + .5)   -- 2 = holy (Forever: school SP)
        for i = 3, 7 do local v = GetSpellBonusDamage and plain(GetSpellBonusDamage(i)); if v and v > spow then spow = math.floor(v + .5) end end
        local bk = e.b[spow]
        if not bk then
          local cnt = 0
          for _ in pairs(e.b) do cnt = cnt + 1 end
          if cnt < 6 then bk = { 0, 0 }; e.b[spow] = bk end
        end
        if bk then bk[1], bk[2] = bk[1] + amt, bk[2] + secs end
        if grouped then e.group = (e.group or 0) + amt else e.solo = (e.solo or 0) + amt end
      end
    end
  end
  d.meterFights = (d.meterFights or 0) + 1
  d.meterSecs = (d.meterSecs or 0) + secs
  if RS.Sim then RS.Sim.Invalidate() end
  G.wcache = nil
end

local function onCombatLog()
  local _, ev, _, src, _, _, _, _, _, _, _, a12, a13, a14, a15, _, _, a18, _, a20, a21 = CombatLogGetCurrentEventInfo()
  local me = UnitGUID("player")
  if src ~= me then
    local pet = UnitGUID("pet")
    if pet and src == pet then
      local amt = (ev == "SWING_DAMAGE" and a12) or ((ev == "SPELL_DAMAGE" or ev == "SPELL_PERIODIC_DAMAGE") and a15)
      if type(amt) == "number" then add("pet", amt) end
    end
    return
  end
  if ev == "SWING_DAMAGE" then
    if type(a12) == "number" then add("white", a12) end
  elseif ev == "RANGE_DAMAGE" then
    if type(a15) == "number" then add(a14 == 1 and "white" or "wand", a15) end     -- wands hit with magic schools
  elseif ev == "SPELL_DAMAGE" or ev == "SPELL_PERIODIC_DAMAGE" then
    if type(a15) == "number" then
      local tick = ev == "SPELL_PERIODIC_DAMAGE"
      if a14 == 1 then add("phys", a15) else add(tick and "dot" or "magic", a15) end      -- school 1 = physical
      -- clean hits only (no crit, no partial resist) for the coefficient
      if a14 ~= 1 and not a21 and not (type(a18) == "number" and a18 > 0) then
        noteSpell(a12, a13, a14, a15 + (type(a20) == "number" and a20 or 0), tick)
      end
    end
  end
end

local function endCombat()
  if not inCombat then return end
  inCombat = false
  local d = db()
  d.fights = (d.fights or 0) + 1
  if fightOOM then d.oomFights = (d.oomFights or 0) + 1 end
  fightOOM, oomNow = false, false
  local t = GetTime() - combatStart
  if t > 0 and t < 600 then
    d.secs = d.secs + t
    if d.secs > DECAY_SECS then             -- keep it a moving picture of how you play now
      local f = DECAY_SECS / d.secs
      for _, k in ipairs({ "secs", "white", "phys", "magic", "dot", "nWhite", "nPhys", "nMagic", "nDot", "pet",
        "wand", "fights", "oomFights", "oomSecs", "oomDmg", "manaSpent", "drinkSecs", "drinkMana", "eatSecs" }) do if d[k] then d[k] = d[k] * f end end
      for _, e in pairs(d.spells or {}) do e.n = e.n * f end
    end
  end
  G.cache = {}
end

---------------------------------------------------------------------------
-- Weights: defaults blended with what was learned
---------------------------------------------------------------------------
-- DPS gained per point of each stat, from your damage mix (rough, but tied to how you play).
---------------------------------------------------------------------------
-- Mana: running dry mid-fight (what intellect fixes) and drinking (what spirit shortens)
---------------------------------------------------------------------------
-- mana per 2 s tick from spirit (classic, while not casting): per point of spirit
local SPI_TICK = { MAGE = 1 / 4, PRIEST = 1 / 4, WARLOCK = 1 / 4, PALADIN = 1 / 5, HUNTER = 1 / 5, SHAMAN = 1 / 5, DRUID = 1 / 5 }
local function usesMana() return plain(UnitPowerType("player")) == 0 and SPI_TICK[cls()] ~= nil end

local function mainCost()
  local d, main, mn = db(), nil, nil
  for id, e in pairs(d.spells or {}) do if not e.tick and (not mn or e.n > mn) then main, mn = id, e.n end end
  local c = main and GetSpellPowerCost and GetSpellPowerCost(main)
  if type(c) == "table" and c[1] and (c[1].cost or 0) > 0 then return c[1].cost end
  return (plain(UnitPowerMax("player", 0)) or 0) * 0.06
end

function hasAura(names)
  for i = 1, 40 do
    local n = plain(UnitBuff("player", i))
    if n == nil then return false end
    if names[n] then return true end
  end
  return false
end
local DRINK, FOOD = { Drink = true, ["Refreshment"] = true }, { Food = true, ["Refreshment"] = true }

local lastMana
local function tick()                           -- every 0.5 s
  if not usesMana() then oomNow = false return end
  local d = db()
  local m, mx = plain(UnitPower("player", 0)), plain(UnitPowerMax("player", 0))
  if not m or not mx then oomNow = false return end
  if inCombat then
    oomNow = m < mainCost()
    if oomNow then d.oomSecs = (d.oomSecs or 0) + .5; fightOOM = true end
  else
    oomNow = false
    if m < mx and hasAura(DRINK) then d.drinkSecs = (d.drinkSecs or 0) + .5; d.drinking = true else d.drinking = false end
  end
  local h, hm = plain(UnitHealth("player")), plain(UnitHealthMax("player"))
  if h and hm and h < hm and not inCombat and hasAura(FOOD) then d.eatSecs = (d.eatSecs or 0) + .5 end
end
local function onMana()
  if not usesMana() then return end
  local d = db()
  local m = plain(UnitPower("player", 0))
  if not m then return end
  if lastMana then
    local dm = m - lastMana
    if inCombat and dm < 0 then d.manaSpent = (d.manaSpent or 0) - dm
    elseif not inCombat and dm > 0 and d.drinking then d.drinkMana = (d.drinkMana or 0) + dm end
  end
  lastMana = m
end

-- DPS-equivalent value per point of intellect and spirit from the measurements (nil = no data yet)
local function manaWeights(d, combatDPS)
  if not usesMana() or d.secs < 120 then return nil end
  local out = {}
  local fights = math.max(d.fights or 1, 1)
  local fightLen = d.secs / fights
  -- intellect: 15 mana each. In fights where you ran dry, that mana keeps you casting
  -- instead of wanding/meleeing for a little longer.
  local oomS = d.oomSecs or 0
  if oomS > 0 then
    local castS = math.max(d.secs - oomS, 1)
    local spellRate = (d.magic + d.dot) / castS
    local dryRate = (d.oomDmg or 0) / oomS
    local manaRate = math.max((d.manaSpent or 0) / castS, 1)
    local oomFights = math.max(d.oomFights or 1, 1)
    local perFight = oomS / oomFights
    local extra = math.min(15 / manaRate, perFight)                 -- seconds more casting per dry fight
    out.int = (oomFights / fights) * extra * math.max(0, spellRate - dryRate) / fightLen
  else
    out.int = 0
  end
  -- plus a little spell crit: ~1% per 60 intellect
  out.int = out.int + ((d.magic + d.dot) / math.max(d.secs, 1)) * 0.005 / 60
  -- spirit: while drinking, each point adds SPI_TICK/2 mana per second, shortening the drink;
  -- the time saved is worth as much as fighting that much faster.
  local ds, dm = d.drinkSecs or 0, d.drinkMana or 0
  if ds > 30 and dm > 0 then
    local perPoint = SPI_TICK[cls()] / 2                           -- mana/s per spirit
    local saved = ds * perPoint / (dm / ds)                          -- seconds saved per point, overall
    local total = d.secs + ds + (d.eatSecs or 0)
    out.spi = combatDPS * saved / total
  end
  return out
end
G._manaWeights = manaWeights

local function learned()
  local d = db()
  if d.secs < 60 then return nil end
  local s = d.secs
  local L = UnitLevel("player") or 1
  local c = cls()
  local W = {}
  -- melee/ranged: +14 AP = +1 DPS on auto attacks; abilities scale similarly per hit
  W.ap = (d.nWhite > 0 and 1 / 14 or 0) + (d.nPhys / s) * 0.2       -- ~0.2 dmg per AP per ability hit
  W.rap = (c == "HUNTER") and W.ap or 0
  -- weapon DPS: auto attacks take it in full, abilities partly
  local tot = d.white + d.phys + d.magic + d.dot + (d.wand or 0) + d.pet * 0.3
  if tot <= 0 then return nil end
  local physShare = (d.white + d.phys) / tot
  W.dps = (d.nWhite > 0 and 1 or 0) * (1 + (d.phys > 0 and d.phys / math.max(d.white, 1) * .5 or 0))
  if (d.wand or 0) > 0 then W.dps = W.dps + d.wand / tot end        -- a better wand: only while you're wanding
  -- spells: direct hits ~0.6 damage per SP, ticks ~0.15 (classic coefficients, averaged)
  local measured
  for _, e in pairs(d.spells or {}) do
    local c = G.Coef(e)
    if c then measured = (measured or 0) + c * ((e.n or 0) > 0 and 1 or 0) end
  end
  W.sp = measured                                  -- nil until measured: the default weight stays
  -- crit: 1% more of the damage that can crit (spells crit for +50%, melee +100%)
  local dps = tot / s
  W.crit = physShare * dps * 0.01            -- classic items list crit as +1% per point
  W.scrit = ((d.magic) / tot) * dps * 0.005
  W.hit = physShare * dps * 0.01
  W.shit = (d.magic + d.dot) / tot * dps * 0.01
  -- primary stats through their conversions (approximate classic ratios at your level)
  local strAP = (c == "WARRIOR" or c == "PALADIN" or c == "SHAMAN" or c == "DRUID") and 2 or 1
  local agiAP = (c == "ROGUE" or c == "HUNTER") and 1 or 0
  local agiCrit = 1 / math.max(14, math.min(29, 14 + L * .25))    -- % crit per agility (rough)
  W.str = strAP * W.ap
  W.agi = agiAP * (c == "HUNTER" and W.rap or W.ap) + agiCrit * W.crit
  if c == "HUNTER" then W.agi = W.agi + W.rap end
  local mw = manaWeights(d, dps)
  if mw then for k, v in pairs(mw) do W[k] = v end end
  return W, (d.white + d.phys) / tot
end

-- The blended weights, per point, in "pivot points" (1 = one point of the class's main stat).
-- Talents: multiply or add to the weights (crit-damage talents, stat-% talents, Spirit -> spell power).
local function talentAdjust(out)
  if not (RS.Talents and RS.Talents.Adjust) then return out end
  local ok, adj = pcall(RS.Talents.Adjust)
  if not ok or type(adj) ~= "table" then
    if RS.RecordError then RS.RecordError("talents-adjust", adj) end
    return out
  end
  for k, m in pairs(adj.mult or {}) do if out[k] then out[k] = out[k] * m end end
  for k, a in pairs(adj.add or {}) do out[k] = (out[k] or 0) + a * (out.sp or 0) end
  return out
end

function G.Weights()
  if G.wcache then return G.wcache end
  local c = cls()
  local D = DEF[c] or DEF.WARRIOR
  local prot = c == "PALADIN" and hasAura and hasAura({ ["Righteous Fury"] = true })
  if prot then D = DEF.PALADIN_PROT end
  -- the sim, where it covers your class: its stat values replace the defaults for what it covers
  local simW = RS.Sim and RS.Sim.Weights(prot and "sp" or "ap")
  if simW then
    local out = {}
    for k, v in pairs(D) do if k ~= "pivot" then out[k] = v end end
    for k, v in pairs(simW) do out[k] = v end
    out = talentAdjust(out)
    G.wcache, G.fromSim = out, true
    return out
  end
  G.fromSim = false
  local out = {}
  for k, v in pairs(D) do if k ~= "pivot" then out[k] = v end end
  local L, share = learned()
  if L then
    local piv = D.pivot
    local pdps = L[piv] or 0
    if piv == "ap" and share and share < .3 and (L.sp or 0) > 0 then piv, pdps = "sp", L.sp end   -- plays as a caster
    if pdps > 0 then
      local a = math.min(1, db().secs / 1800)                -- full trust after ~30 min of combat
      for k, v in pairs(L) do
        if not KEEP[k] then
          local lv = v / pdps * (D[piv] or 1)                -- learned, in the same units as the defaults
          out[k] = (1 - a) * (out[k] or 0) + a * lv
        end
      end
      G.learnedShare = a
    end
  end
  out = talentAdjust(out)
  G.wcache = out
  return out
end

function G.Score(link)
  local st = G.Stats(link)
  if not st then return nil end
  local w, s = G.Weights(), 0
  for k, v in pairs(st) do
    local school = k:match("^sp_(%u+)$")
    if school then
      local tm = 1
      if RS.Talents and RS.Talents.adj and RS.Talents.adj.school then tm = RS.Talents.adj.school[school] or 1 end
      s = s + v * (w.sp or 0) * G.SchoolShare(school) * tm
    else s = s + v * (w[k] or 0) end
  end
  return s
end

-- How much of your spell damage is in a school (0-1). From the damage meter, split into solo and
-- group fights and blended by how much you fight in groups; before that, from the damage
-- spells in your spellbook.
local SCHOOL_WORDS = { HOLY = "Holy", FIRE = "Fire", FROST = "Frost", SHADOW = "Shadow", NATURE = "Nature", ARCANE = "Arcane" }
function G.SpellSchool(id, text)
  text = text or (C_Spell and C_Spell.GetSpellDescription and C_Spell.GetSpellDescription(id)) or ""
  if issecretvalue and issecretvalue(text) then return nil end
  for k, word in pairs(SCHOOL_WORDS) do if text:find(word .. " damage") then return k end end
  for k, word in pairs(SCHOOL_WORDS) do if text:find(word) then return k end end
end
local shareCache
function G.SchoolShare(school)
  if shareCache and shareCache.t > GetTime() - 30 then return shareCache[school] or 0 end
  local d = db()
  local solo, grp, sT, gT = {}, {}, 0, 0
  for id, e in pairs(d.spells or {}) do
    e.school = e.school or G.SpellSchool(id)
    if e.school then
      solo[e.school] = (solo[e.school] or 0) + (e.solo or 0); sT = sT + (e.solo or 0)
      grp[e.school] = (grp[e.school] or 0) + (e.group or 0); gT = gT + (e.group or 0)
    end
  end
  local out = { t = GetTime() }
  if sT + gT > 0 then
    local gs = (d.groupSecs or 0) / math.max(1, (d.groupSecs or 0) + (d.soloSecs or 0))
    if gT == 0 then gs = 0 end
    if sT == 0 then gs = 1 end
    for k in pairs(SCHOOL_WORDS) do
      out[k] = (1 - gs) * ((solo[k] or 0) / math.max(sT, 1)) + gs * ((grp[k] or 0) / math.max(gT, 1))
    end
    out.solo, out.grp, out.gs = solo, grp, gs
    out.sT, out.gT = sT, gT
  elseif RS.SimData and RS.SimData.Spells then
    local cnt, n = {}, 0
    for _, info in pairs(RS.SimData.Spells() or {}) do
      local text = info.text or ""
      if text:find("damage") then
        local sc = G.SpellSchool(info.id, text)
        if sc then cnt[sc] = (cnt[sc] or 0) + 1; n = n + 1 end
      end
    end
    for k, v in pairs(cnt) do out[k] = v / n end
  end
  shareCache = out
  return out[school] or 0
end
G.SchoolShares = function() G.SchoolShare("HOLY"); return shareCache end

---------------------------------------------------------------------------
-- Can you use it? Armor and weapon types by class (classic rules; mail/plate at 40).
---------------------------------------------------------------------------
local ARMOR = {  -- best armor subclass: 1 cloth, 2 leather, 3 mail, 4 plate (lower types still usable)
  WARRIOR = function(L) return L >= 40 and 4 or 3 end, PALADIN = function(L) return L >= 40 and 4 or 3 end,
  HUNTER = function(L) return L >= 40 and 3 or 2 end, SHAMAN = function(L) return L >= 40 and 3 or 2 end,
  ROGUE = function() return 2 end, DRUID = function() return 2 end,
  MAGE = function() return 1 end, PRIEST = function() return 1 end, WARLOCK = function() return 1 end,
}
-- weapon subclasses: 0 1H axe, 1 2H axe, 2 bow, 3 gun, 4 1H mace, 5 2H mace, 6 polearm, 7 1H sword,
-- 8 2H sword, 10 staff, 13 fist, 15 dagger, 16 thrown, 18 crossbow, 19 wand
local WEAP = {
  WARRIOR = { [0]=1,1,1,1,1,1,1,1,1, [10]=1, [13]=1, [15]=1, [16]=1, [18]=1 },
  PALADIN = { [0]=1,1, [4]=1,[5]=1,[6]=1,[7]=1,[8]=1 },
  HUNTER = { [0]=1,1,1,1, [6]=1,[7]=1,[8]=1,[10]=1,[13]=1,[15]=1,[16]=1,[18]=1 },
  ROGUE = { [2]=1,[3]=1,[4]=1,[7]=1,[13]=1,[15]=1,[16]=1,[18]=1 },
  SHAMAN = { [0]=1,1,[4]=1,[5]=1,[10]=1,[13]=1,[15]=1 },
  DRUID = { [4]=1,[5]=1,[6]=1,[10]=1,[13]=1,[15]=1 },
  MAGE = { [7]=1,[10]=1,[15]=1,[19]=1 }, PRIEST = { [4]=1,[10]=1,[15]=1,[19]=1 }, WARLOCK = { [7]=1,[10]=1,[15]=1,[19]=1 },
}
function G.Usable(class, sub, equipLoc, atLevel)
  local c = cls()
  local L = atLevel or UnitLevel("player")
  if class == 4 then
    if sub == 6 then return c == "WARRIOR" or c == "PALADIN" or c == "SHAMAN" end   -- shields
    if sub >= 1 and sub <= 4 then return sub <= (ARMOR[c] or ARMOR.WARRIOR)(L) end
    return true                                                         -- rings, necks, cloaks, trinkets...
  elseif class == 2 then
    return (WEAP[c] or {})[sub] == 1
  end
  return false
end

---------------------------------------------------------------------------
-- Slots and upgrades
---------------------------------------------------------------------------
local SLOTS = {
  INVTYPE_HEAD = { 1 }, INVTYPE_NECK = { 2 }, INVTYPE_SHOULDER = { 3 }, INVTYPE_BODY = { 4 }, INVTYPE_CHEST = { 5 },
  INVTYPE_ROBE = { 5 }, INVTYPE_WAIST = { 6 }, INVTYPE_LEGS = { 7 }, INVTYPE_FEET = { 8 }, INVTYPE_WRIST = { 9 },
  INVTYPE_HAND = { 10 }, INVTYPE_FINGER = { 11, 12 }, INVTYPE_TRINKET = { 13, 14 }, INVTYPE_CLOAK = { 15 },
  INVTYPE_WEAPON = { 16, 17 }, INVTYPE_SHIELD = { 17 }, INVTYPE_2HWEAPON = { 16 }, INVTYPE_WEAPONMAINHAND = { 16 },
  INVTYPE_WEAPONOFFHAND = { 17 }, INVTYPE_HOLDABLE = { 17 }, INVTYPE_RANGED = { 18 }, INVTYPE_THROWN = { 18 },
  INVTYPE_RANGEDRIGHT = { 18 }, INVTYPE_RELIC = { 18 },
}
G.MIN_GAIN = 0.05            -- 5% better than what you wear counts as a good upgrade
G.MIN_ABS = 0.5              -- ...and at least half a point of your main stat

-- "+12%", ">200%", or "new" for an empty slot
function G.FmtGain(frac)
  if not frac then return "" end
  if frac == math.huge then return "new" end
  if frac > 2 then return ">200%" end
  return string.format("%+d%%", math.floor(frac * 100 + .5))
end

local function equippedScore(slot)
  local link = GetInventoryItemLink("player", slot)
  return link and (G.Score(link) or 0) or 0, link
end

-- Is this item (link) an upgrade over what you wear? Returns gain (pivot points), fraction, slot.
function G.CanDualWield()
  if type(CanDualWield) == "function" then
    local ok, v = pcall(CanDualWield)
    if ok and type(v) == "boolean" then return v end
  end
  local _, c = UnitClass("player")
  return c == "WARRIOR" or c == "ROGUE" or c == "HUNTER"
end

function G.Upgrade(link, atLevel)
  local _, _, _, _, reqL, _, _, _, equipLoc, _, _, class, sub = GetItemInfo(link)
  if not equipLoc or not SLOTS[equipLoc] then return nil end
  if not G.Usable(class, sub, equipLoc, atLevel) then return nil end
  local s = G.Score(link)
  if not s then return nil end
  local cur, slot
  -- What's in your off hand now: a shield/held item means you play with one, so two-handers aren't
  -- suggested; one-handers go against the main hand only unless you can dual-wield.
  local oh = GetInventoryItemLink("player", 17)
  local ohLoc = oh and select(9, GetItemInfo(oh))
  local offhandItem = ohLoc == "INVTYPE_SHIELD" or ohLoc == "INVTYPE_HOLDABLE"
  if equipLoc == "INVTYPE_2HWEAPON" then
    if offhandItem then return nil end
    cur = equippedScore(16) + equippedScore(17); slot = 16
  else
    local slots = SLOTS[equipLoc]
    if equipLoc == "INVTYPE_WEAPON" and (not G.CanDualWield() or offhandItem) then slots = { 16 } end
    for _, sl in ipairs(slots) do
      local v = equippedScore(sl)
      if not cur or v < cur then cur, slot = v, sl end         -- compare to your weaker ring/trinket/hand
    end
    if (equipLoc == "INVTYPE_WEAPONMAINHAND" or equipLoc == "INVTYPE_WEAPON") then
      local mh = GetInventoryItemLink("player", 16)
      local mloc = mh and select(9, GetItemInfo(mh))
      if mloc == "INVTYPE_2HWEAPON" then cur, slot = equippedScore(16), 16 end   -- replacing a 2H with a 1H
    end
  end
  local gain = s - cur
  -- % over what you're wearing (an empty slot is "new")
  local frac = cur > 0 and gain / cur or math.huge
  return gain, frac, slot, s, cur
end

function G.IsGoodUpgrade(link, atLevel)
  local gain, frac = G.Upgrade(link, atLevel)
  return gain and gain >= G.MIN_ABS and frac >= G.MIN_GAIN, gain, frac
end

---------------------------------------------------------------------------
-- Items by ID (async: the game fetches unseen items from the server)
---------------------------------------------------------------------------
local pending, waiting = {}, {}
function G.WithItem(id, fn)
  local name, link = GetItemInfo(id)
  if link then return fn(link) end
  waiting[id] = waiting[id] or {}
  table.insert(waiting[id], fn)
  if not pending[id] then pending[id] = true end
end

local function itemArrived(id)
  local fns = waiting[id]
  if not fns then return end
  local _, link = GetItemInfo(id)
  if not link then return end
  waiting[id], pending[id] = nil, nil
  for _, fn in ipairs(fns) do pcall(fn, link) end
end

---------------------------------------------------------------------------
-- Per zone part / dungeon: upgrades among its quest rewards (and boss drops)
---------------------------------------------------------------------------
G.cache = {}
local function Rw() return _G.RouteScoutRewards end

-- Upgrades you'd get there by following the plan: rewards of the quests the plan does in that
-- zone part (qs), plus possible boss drops for a dungeon. Returns { weap, armor, drops, list }
-- or nil while items are still loading.
function G.ForChunk(c, qs)
  local R = Rw()
  if not R or not c or not qs then return nil end
  local sig = 0
  for _, q in ipairs(qs) do sig = (sig * 31 + q) % 2147483647 end
  local key = c.id .. ":" .. #qs .. ":" .. sig
  local hit = G.cache[key]
  if hit and hit.ready then return hit end
  local res = hit or { weap = 0, armor = 0, drops = 0, list = {}, ready = false, seen = {} }
  G.cache[key] = res
  local atL = math.max(UnitLevel("player"), c.lo or 1)
  local todo = 0
  local function consider(id, src, isDrop)
    local meta = R.items[id]
    if not meta or res.seen[id] then return end
    if meta[1] and meta[1] > (c.hi or 60) + 1 then return end               -- too high for this part
    res.seen[id] = true
    todo = todo + 1
    G.WithItem(id, function(link)
      todo = todo - 1
      local ok, gain, frac = G.IsGoodUpgrade(link, atL)
      if ok then
        if isDrop then res.drops = res.drops + 1
        elseif meta[2] == 2 then res.weap = res.weap + 1
        else res.armor = res.armor + 1 end
        res.list[#res.list + 1] = { link = link, src = src, drop = isDrop, gain = frac }
      end
      if todo == 0 then res.ready = true; if G.OnChange then G.OnChange() end end
    end)
  end
  for _, q in ipairs(qs) do
    local done = C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted and C_QuestLog.IsQuestFlaggedCompleted(q)
    if not done then for _, id in ipairs(R.quests[q] or {}) do consider(id, RS.Planner.QuestName(q) or ("quest " .. q), false) end end
  end
  if c.dungeon and R.drops then
    for npc, ids in pairs(R.drops[c.id] or {}) do
      for _, id in ipairs(ids) do consider(id, (R.bossNames and R.bossNames[npc]) or "boss", true) end
    end
  end
  if todo == 0 then res.ready = true end
  return res.ready and res or nil
end

function G.Reset() G.cache = {}; G.wcache = nil end

---------------------------------------------------------------------------
-- Settings and events
---------------------------------------------------------------------------
function G.Opt(k)
  local s = RouteScoutDB and RouteScoutDB.settings
  local v = s and s["gear_" .. k]
  if v == nil then return true end                            -- all on by default
  return v and true or false
end
function G.SetOpt(k, v) RouteScoutDB.settings = RouteScoutDB.settings or {}; RouteScoutDB.settings["gear_" .. k] = v and true or false end

local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_REGEN_DISABLED"); f:RegisterEvent("PLAYER_REGEN_ENABLED")
-- Not the combat log: on Forever an addon listening to it is a blocked action (the popup).
f:RegisterEvent("GET_ITEM_INFO_RECEIVED")
f:RegisterEvent("PLAYER_EQUIPMENT_CHANGED"); f:RegisterEvent("PLAYER_LEVEL_UP")
f:RegisterEvent("UNIT_POWER_UPDATE")
C_Timer.NewTicker(0.5, tick)
local redrawAt
f:SetScript("OnEvent", function(_, ev, a1)
  if ev == "COMBAT_LOG_EVENT_UNFILTERED" then
    if inCombat then onCombatLog() end
  elseif ev == "UNIT_POWER_UPDATE" then
    if a1 == "player" then onMana() end
  elseif ev == "PLAYER_REGEN_DISABLED" then inCombat, combatStart = true, GetTime()
  elseif ev == "PLAYER_REGEN_ENABLED" then
    local fight = GetTime() - combatStart
    endCombat(); G.wcache = nil
    C_Timer.After(1, function() pcall(G.ReadMeter, fight); G.CheckTest(); G.MaybeTip() end)
  elseif ev == "GET_ITEM_INFO_RECEIVED" then if a1 then itemArrived(a1) end
  elseif ev == "PLAYER_EQUIPMENT_CHANGED" or ev == "PLAYER_LEVEL_UP" then
    G.Reset()
    if G.OnChange then G.OnChange() end
  end
end)

-- /rscout gear: what it has learned
function G.Report()
  local d = db()
  local w = G.Weights()
  RS.Say("%s", string.format("Gear model: %d min of combat learned (%d%% of the weighting).", math.floor(d.secs / 60), math.floor((G.learnedShare or 0) * 100)))
  if RS.Talents and RS.Talents.Report then
    local ok, err = pcall(RS.Talents.Report, function(m) RS.Say("%s", m) end)
    if not ok then RS.Say("%s", "Talents: report failed (" .. tostring(err) .. ")"); if RS.RecordError then RS.RecordError("talents-report", err) end end
  end
  local tot = d.white + d.phys + d.magic + d.dot + d.pet + (d.wand or 0)
  if tot > 0 then
    RS.Say("%s", string.format("Your damage: auto attacks %d%%, abilities %d%%, spells %d%%, over time %d%%, pet %d%%%s.",
      math.floor(d.white / tot * 100 + .5), math.floor(d.phys / tot * 100 + .5), math.floor(d.magic / tot * 100 + .5), math.floor(d.dot / tot * 100 + .5), math.floor(d.pet / tot * 100 + .5), (d.wand or 0) > 0 and string.format(", wand %d%%", math.floor(d.wand / tot * 100 + .5)) or ""))
  end
  do
    local sh = G.SchoolShares() or {}
    local function line(t, tot)
      local parts = {}
      for _, k in ipairs({ "HOLY", "FIRE", "FROST", "SHADOW", "NATURE", "ARCANE" }) do
        if (t[k] or 0) > 0 then parts[#parts + 1] = string.format("%s %d%%", k:sub(1, 1) .. k:sub(2):lower(), math.floor(t[k] / tot * 100 + .5)) end
      end
      return #parts > 0 and table.concat(parts, ", ") or "none yet"
    end
    if sh.sT or sh.gT then
      RS.Say("%s", string.format("Spell schools solo: %s. In groups: %s. Group share of your fighting: %d%%.",
        line(sh.solo or {}, math.max(sh.sT or 0, 1)), line(sh.grp or {}, math.max(sh.gT or 0, 1)), math.floor((sh.gs or 0) * 100 + .5)))
    else
      local t = {}
      for k, v in pairs(sh) do if type(v) == "number" and k ~= "t" then t[k] = v end end
      RS.Say("%s", "Spell schools (from your spellbook until fights are learned): " .. line(t, 1))
    end
  end
  if usesMana() and (d.fights or 0) > 0 then
    local total = d.secs + (d.drinkSecs or 0) + (d.eatSecs or 0)
    RS.Say("%s", string.format("Mana: out of mana in %d%% of fights (~%d s each). Recovery: %d%% of your time drinking, %d%% eating.",
      math.floor((d.oomFights or 0) / d.fights * 100 + .5), math.floor((d.oomSecs or 0) / math.max(d.oomFights or 1, 1) + .5),
      math.floor((d.drinkSecs or 0) / math.max(total, 1) * 100 + .5), math.floor((d.eatSecs or 0) / math.max(total, 1) * 100 + .5)))
    local piv = (cls() == "PALADIN" and hasAura({ ["Righteous Fury"] = true }) and "sp") or (DEF[cls()] or DEF.WARRIOR).pivot
    if w.int and w[piv] and w[piv] > 0 then
      RS.Say("%s", string.format("For you: 1 intellect = %.2f %s, 1 spirit = %.2f %s.", w.int / w[piv], piv == "sp" and "spell power" or "attack power", (w.spi or 0) / w[piv], piv == "sp" and "spell power" or "attack power"))
    end
  end
  local t = {}
  for _, k in ipairs({ "str", "agi", "sta", "int", "spi", "ap", "sp", "crit", "hit", "dps", "armor" }) do
    if w[k] and w[k] > 0 then t[#t + 1] = string.format("%s %.2f", k, w[k]) end
  end
  RS.Say("%s", "Weights: " .. table.concat(t, ", "))
  for _, e in pairs(d.spells or {}) do
    local c = G.Coef(e)
    if (e.n or 0) >= 1 then
      local tiers = {}
      for sp, b in pairs(e.b) do tiers[#tiers + 1] = string.format("%d SP: %d s", sp, math.floor(b[2])) end
      RS.Say("%s", string.format("  %s: %s (%s)", e.name or "?", c and string.format("+%.3f damage per second per spell power", c) or "not measured yet", table.concat(tiers, ", ")))
    end
  end
end

-- The spell power test: fight a while without your spell power gear, then with it. The two
-- averages give each spell's real coefficient. It also happens on its own whenever your spell
-- power changes, this just speeds it up.
local function spItems()
  local out = {}
  for slot = 1, 18 do
    local link = GetInventoryItemLink("player", slot)
    local st = link and G.Stats(link)
    if st and (st.sp or 0) > 0 then out[#out + 1] = link end
  end
  return out
end
function G.Test()
  local d = db()
  local main, mn
  for _, e in pairs(d.spells or {}) do if not mn or e.n > mn then main, mn = e, e.n end end
  if not main then return RS.Say("Fight a bit with your spells first, then try again.") end
  if G.Coef(main) then return RS.Say("%s", string.format("Already measured: each spell power adds %.3f damage per second to %s.", G.Coef(main), main.name or "?")) end
  local items = spItems()
  if #items == 0 then return RS.Say("You're not wearing any spell power gear yet. When you get some, this test can measure your spells.") end
  RS.Say("%s", "Spell power test: take off " .. table.concat(items, ", ") .. " and fight normally for ~5 minutes of combat (about 15-20 pulls), then put it back on and do the same. RouteScout tells you when it has measured " .. (main.name or "your main spell") .. ". (/rscout gear shows progress.)")
  d.testing = main.name
end
function G.CheckTest()
  local d = db()
  if not d.testing then return end
  for _, e in pairs(d.spells or {}) do
    if e.name == d.testing and G.Coef(e) then
      RS.Say("%s", string.format("Spell power test done: each spell power adds %.3f damage per second to %s. Your upgrade scores now use it.", G.Coef(e), e.name))
      d.testing = nil; G.wcache = nil; G.cache = {}
    end
  end
end
-- A one-time tip once you have spell power gear and a spell that isn't measured.
function G.MaybeTip()
  local d = db()
  if d.tipped or d.testing then return end
  local main, mn
  for _, e in pairs(d.spells or {}) do if not mn or e.n > mn then main, mn = e, e.n end end
  if not main or (main.n or 0) < 15 or G.Coef(main) or #spItems() == 0 then return end
  d.tipped = true
  RS.Say("Tip: RouteScout can measure how much your spell power gear really adds. Type /rscout gear test to see how.")
end

---------------------------------------------------------------------------
-- Marks: upgrades in your bags (and on item tooltips), and the best quest reward
---------------------------------------------------------------------------
local function arrow(parent, key)
  local t = rawget(parent, key)
  if not t then
    t = parent:CreateTexture(nil, "OVERLAY", nil, 7)
    if not (t.SetAtlas and pcall(t.SetAtlas, t, "bags-greenarrow")) or not t:GetAtlas() then
      t:SetTexture("Interface\\Buttons\\UI-MicroStream-Green")
      t:SetTexCoord(0, 1, 1, 0)                                  -- that one points down: flip it
    end
    t:SetSize(14, 14); t:SetPoint("TOPLEFT", 1, -1)
    parent[key] = t
  end
  return t
end

local function bagLink(bag, slot)
  if C_Container and C_Container.GetContainerItemLink then return C_Container.GetContainerItemLink(bag, slot) end
  return GetContainerItemLink and GetContainerItemLink(bag, slot)
end

local function markButton(btn, bag, slot)
  local link = G.Opt("bags") and bag and slot and bagLink(bag, slot)
  local up = link and G.IsGoodUpgrade(link)
  local a = arrow(btn, "rsUp")
  if up then a:Show() else a:Hide() end
end

function G.MarkBags()
  local frames = {}
  for i = 1, (NUM_CONTAINER_FRAMES or 13) do frames[#frames + 1] = _G["ContainerFrame" .. i] end
  frames[#frames + 1] = _G.ContainerFrameCombinedBags
  for _, fr in ipairs(frames) do
    if fr and fr:IsShown() then
      if fr.EnumerateValidItems then                       -- modern bag frames
        for _, btn in fr:EnumerateValidItems() do
          markButton(btn, btn.GetBagID and btn:GetBagID(), btn:GetID())
        end
      else                                                 -- classic bag frames
        local bag, name = fr:GetID(), fr:GetName()
        for k = 1, (rawget(fr, "size") or 36) do
          local btn = _G[name .. "Item" .. k]
          if btn then markButton(btn, bag, btn:GetID()) end
        end
      end
    end
  end
end

-- item tooltips: "Upgrade: +12% over your <item>"
local function tipLine(tt)
  if not G.Opt("bags") then return end
  local _, link = tt:GetItem()
  if not link then return end
  local gain, frac, slot, _, cur = G.Upgrade(link)
  if not gain then return end
  local curLink = slot and GetInventoryItemLink("player", slot)
  if curLink and link == curLink then return end
  if frac >= G.MIN_GAIN and gain >= G.MIN_ABS then
    tt:AddLine(string.format("RouteScout: upgrade, %s over %s", G.FmtGain(frac), curLink or "an empty slot"), .3, 1, .3)
  elseif gain < 0 then
    tt:AddLine(string.format("RouteScout: %d%% worse than %s", math.floor(-frac * 100 + .5), curLink or "what you wear"), .6, .6, .6)
  end
end

-- quest rewards: mark the best upgrade among the choices; if none, the one that sells for most
local function markRewards()
  local n = GetNumQuestChoices and GetNumQuestChoices() or 0
  for i = 1, 10 do
    local b = _G["QuestInfoRewardsFrameQuestInfoItem" .. i] or _G["QuestRewardItem" .. i]
    if b and rawget(b, "rsUp") then b.rsUp:Hide() end
    if b and rawget(b, "rsGold") then b.rsGold:Hide() end
  end
  if not G.Opt("quest") or n < 1 then return end
  local best, bestGain, gold, goldV, pending = nil, 0, nil, -1, false
  for i = 1, n do
    local link = GetQuestItemLink("choice", i)
    if not link then pending = true
    else
      local ok, gain, frac = G.IsGoodUpgrade(link)
      if ok and frac > bestGain then best, bestGain = i, frac end
      local price = select(11, GetItemInfo(link)) or 0
      if price > goldV then gold, goldV = i, price end
    end
  end
  if pending then C_Timer.After(0.3, markRewards) return end
  local function btn(i) return _G["QuestInfoRewardsFrameQuestInfoItem" .. i] or _G["QuestRewardItem" .. i] end
  if best and btn(best) then
    arrow(btn(best), "rsUp"):Show()
    RS.Say("%s", string.format("Best reward for you: %s (%s)", GetQuestItemLink("choice", best), G.FmtGain(bestGain)))
  elseif gold and btn(gold) then
    local b = btn(gold)
    local t = rawget(b, "rsGold")
    if not t then t = b:CreateTexture(nil, "OVERLAY", nil, 7); t:SetTexture("Interface\\MoneyFrame\\UI-GoldIcon"); t:SetSize(12, 12); t:SetPoint("TOPLEFT", 2, -2); b.rsGold = t end
    t:Show()
    RS.Say("%s", string.format("None of these are upgrades; %s sells for the most.", GetQuestItemLink("choice", gold)))
  end
end

local ui = CreateFrame("Frame")
ui:RegisterEvent("PLAYER_LOGIN"); ui:RegisterEvent("QUEST_COMPLETE"); ui:RegisterEvent("BAG_UPDATE_DELAYED")
ui:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
ui:SetScript("OnEvent", function(_, ev)
  if ev == "PLAYER_LOGIN" then
    -- what combat information this client still gives addons (for rebuilding the learning)
    local pr = {}
    for _, n in ipairs({ "C_DamageMeter", "C_CombatLog", "CombatLogGetCurrentEventInfo", "C_DamageMeter.GetCombatSessionFromType",
      "C_DamageMeter.GetAvailableCombatSessions", "GetSpellBonusDamage", "UnitAttackPower", "UnitDamage", "GetSpellCritChance", "C_Spell.GetSpellInfo" }) do
      local v = _G
      for part in n:gmatch("[^%.]+") do v = type(v) == "table" and v[part] or nil end
      pr[n] = v ~= nil
    end
    RouteScoutDB.probe = RouteScoutDB.probe or {}
    RouteScoutDB.probe.gear = pr
    if hooksecurefunc and ContainerFrame_Update then hooksecurefunc("ContainerFrame_Update", function() G.MarkBags() end) end
    local function later() C_Timer.After(0, G.MarkBags) end
    for i = 1, (NUM_CONTAINER_FRAMES or 13) do local fr = _G["ContainerFrame" .. i]; if fr and fr.HookScript then fr:HookScript("OnShow", later) end end
    if ContainerFrameCombinedBags and ContainerFrameCombinedBags.HookScript then ContainerFrameCombinedBags:HookScript("OnShow", later) end
    if TooltipDataProcessor and Enum and Enum.TooltipDataType then
      TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tt) if tt == GameTooltip then tipLine(tt) end end)
    elseif GameTooltip and GameTooltip.HookScript then pcall(GameTooltip.HookScript, GameTooltip, "OnTooltipSetItem", tipLine) end
  elseif ev == "QUEST_COMPLETE" then
    C_Timer.After(0.1, markRewards)
  else
    G.MarkBags()
  end
end)

-- Does this quest reward a good upgrade for you? (Only items the game has already loaded; asks
-- for the rest, so the next plan knows.)
function G.QuestHasUpgrade(q)
  local R = _G.RouteScoutRewards
  local ids = R and R.quests and R.quests[q]
  if not ids then return false end
  for _, id in ipairs(ids) do
    local _, link = GetItemInfo(id)
    if link then
      if G.IsGoodUpgrade(link) then return true end
    else
      G.WithItem(id, function() end)
    end
  end
  return false
end
