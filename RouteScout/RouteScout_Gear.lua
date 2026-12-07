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

function G.Stats(link)
  local raw = GetItemStats and GetItemStats(link)
  if not raw then return nil end
  local st = {}
  for k, v in pairs(raw) do
    local n = KEYS[k]
    if not n then                             -- unknown key: match loosely
      local u = k:upper()
      if u:find("SPELL") and (u:find("DAMAGE") or u:find("POWER")) then n = "sp"
      elseif u:find("ATTACK_POWER") then n = "ap" end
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
  WARRIOR = { pivot = "ap", str = 2, agi = 1.2, sta = .7, ap = 1, crit = 20, hit = 14, armor = .02, dps = 9, def = .5, dodge = 8, parry = 6, block = 3, bv = .3 },
  PALADIN = { pivot = "ap", str = 2, agi = .9, sta = .8, int = .4, spi = .2, ap = 1, sp = .9, crit = 14, hit = 10, armor = .02, dps = 8, mp5 = 1, def = .5, block = 2, bv = .3 },
  ROGUE   = { pivot = "ap", agi = 1.8, str = 1, sta = .5, ap = 1, crit = 22, hit = 16, armor = .01, dps = 9 },
  HUNTER  = { pivot = "ap", agi = 1.8, str = .2, sta = .6, int = .5, spi = .2, ap = .9, rap = 1, crit = 18, hit = 14, armor = .01, dps = 8, mp5 = 1 },
  SHAMAN  = { pivot = "ap", str = 2, agi = .8, sta = .7, int = .6, spi = .3, ap = 1, sp = .9, crit = 14, hit = 10, armor = .015, dps = 8, mp5 = 1.5 },
  DRUID   = { pivot = "ap", str = 2, agi = 1.4, sta = .7, int = .5, spi = .4, ap = 1, sp = .6, crit = 16, hit = 10, armor = .015, dps = 2, mp5 = 1 },
  MAGE    = { pivot = "sp", int = .45, spi = .35, sta = .45, sp = 1, scrit = 10, crit = 10, shit = 10, hit = 10, armor = .005, mp5 = 1.2, dps = .3 },
  PRIEST  = { pivot = "sp", int = .45, spi = .55, sta = .45, sp = 1, heal = .3, scrit = 8, crit = 8, shit = 8, hit = 8, armor = .005, mp5 = 1.5, dps = .3 },
  WARLOCK = { pivot = "sp", int = .35, spi = .4, sta = .6, sp = 1, scrit = 8, crit = 8, shit = 10, hit = 10, armor = .005, mp5 = 1, dps = .3 },
}
-- stats that keep their default (survivability / mana) share, not learned
local KEEP = { sta = true, armor = true, def = true, dodge = true, parry = true, block = true, bv = true, spi = true, mp5 = true, int = true, heal = true }

local function cls() local _, c = UnitClass("player"); return c or "WARRIOR" end
local function db()
  RouteScoutDB.gear = RouteScoutDB.gear or {}
  local key = (UnitName("player") or "?") .. "-" .. (GetRealmName and GetRealmName() or "")
  local d = RouteScoutDB.gear[key]
  if not d then d = { secs = 0, white = 0, phys = 0, magic = 0, dot = 0, nWhite = 0, nPhys = 0, nMagic = 0, nDot = 0, pet = 0 }; RouteScoutDB.gear[key] = d end
  return d
end
G.DB = db

---------------------------------------------------------------------------
-- Learning: watch your own damage in combat
---------------------------------------------------------------------------
local inCombat, combatStart = false, 0
local DECAY_SECS = 3 * 3600                    -- older fights fade out over ~3 hours of combat

local function add(kind, amt)
  local d = db()
  d[kind] = d[kind] + amt
  local nk = (kind == "white" and "nWhite") or (kind == "phys" and "nPhys") or (kind == "magic" and "nMagic") or (kind == "dot" and "nDot")
  if nk then d[nk] = d[nk] + 1 end
end

local function onCombatLog()
  local _, ev, _, src, _, _, _, _, _, _, _, a12, _, a14, a15, _, a17 = CombatLogGetCurrentEventInfo()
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
    if type(a15) == "number" then add("white", a15) end
  elseif ev == "SPELL_DAMAGE" then
    if type(a15) == "number" then
      if a14 == 1 then add("phys", a15) else add("magic", a15) end      -- school 1 = physical
    end
  elseif ev == "SPELL_PERIODIC_DAMAGE" then
    if type(a15) == "number" then add(a14 == 1 and "phys" or "dot", a15) end
  end
end

local function endCombat()
  if not inCombat then return end
  inCombat = false
  local d = db()
  local t = GetTime() - combatStart
  if t > 0 and t < 600 then
    d.secs = d.secs + t
    if d.secs > DECAY_SECS then             -- keep it a moving picture of how you play now
      local f = DECAY_SECS / d.secs
      for _, k in ipairs({ "secs", "white", "phys", "magic", "dot", "nWhite", "nPhys", "nMagic", "nDot", "pet" }) do d[k] = d[k] * f end
    end
  end
  G.cache = {}
end

---------------------------------------------------------------------------
-- Weights: defaults blended with what was learned
---------------------------------------------------------------------------
-- DPS gained per point of each stat, from your damage mix (rough, but tied to how you play).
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
  local tot = d.white + d.phys + d.magic + d.dot + d.pet * 0.3
  if tot <= 0 then return nil end
  local physShare = (d.white + d.phys) / tot
  W.dps = (d.nWhite > 0 and 1 or 0) * (1 + (d.phys > 0 and d.phys / math.max(d.white, 1) * .5 or 0))
  -- spells: direct hits ~0.6 damage per SP, ticks ~0.15 (classic coefficients, averaged)
  W.sp = (d.nMagic / s) * 0.6 + (d.nDot / s) * 0.15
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
  return W, (d.white + d.phys) / tot
end

-- The blended weights, per point, in "pivot points" (1 = one point of the class's main stat).
function G.Weights()
  if G.wcache then return G.wcache end
  local c = cls()
  local D = DEF[c] or DEF.WARRIOR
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
  G.wcache = out
  return out
end

function G.Score(link)
  local st = G.Stats(link)
  if not st then return nil end
  local w, s = G.Weights(), 0
  for k, v in pairs(st) do s = s + v * (w[k] or 0) end
  return s
end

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
G.MIN_ABS = 2                -- ...and at least this many pivot points

local function equippedScore(slot)
  local link = GetInventoryItemLink("player", slot)
  return link and (G.Score(link) or 0) or 0, link
end

-- Is this item (link) an upgrade over what you wear? Returns gain (pivot points), fraction, slot.
function G.Upgrade(link, atLevel)
  local _, _, _, _, reqL, _, _, _, equipLoc, _, _, class, sub = GetItemInfo(link)
  if not equipLoc or not SLOTS[equipLoc] then return nil end
  if not G.Usable(class, sub, equipLoc, atLevel) then return nil end
  local s = G.Score(link)
  if not s then return nil end
  local cur, slot
  if equipLoc == "INVTYPE_2HWEAPON" then
    cur = equippedScore(16) + equippedScore(17); slot = 16
  else
    for _, sl in ipairs(SLOTS[equipLoc]) do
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
  local frac = cur > 0 and gain / cur or (s > 0 and 1 or 0)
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

-- Returns { weap = n, armor = n, drops = n, list = {...} } or nil while items are still loading.
function G.ForChunk(c)
  local R = Rw()
  if not R or not c then return nil end
  local hit = G.cache[c.id]
  if hit and hit.ready then return hit end
  local res = hit or { weap = 0, armor = 0, drops = 0, list = {}, ready = false, seen = {} }
  G.cache[c.id] = res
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
  for _, e in ipairs(c.q or {}) do
    local q = e[1]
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
f:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED"); f:RegisterEvent("GET_ITEM_INFO_RECEIVED")
f:RegisterEvent("PLAYER_EQUIPMENT_CHANGED"); f:RegisterEvent("PLAYER_LEVEL_UP")
local redrawAt
f:SetScript("OnEvent", function(_, ev, a1)
  if ev == "COMBAT_LOG_EVENT_UNFILTERED" then
    if inCombat then onCombatLog() end
  elseif ev == "PLAYER_REGEN_DISABLED" then inCombat, combatStart = true, GetTime()
  elseif ev == "PLAYER_REGEN_ENABLED" then endCombat(); G.wcache = nil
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
  local tot = d.white + d.phys + d.magic + d.dot + d.pet
  if tot > 0 then
    RS.Say("%s", string.format("Your damage: auto attacks %d%%, abilities %d%%, spells %d%%, over time %d%%, pet %d%%.",
      math.floor(d.white / tot * 100 + .5), math.floor(d.phys / tot * 100 + .5), math.floor(d.magic / tot * 100 + .5), math.floor(d.dot / tot * 100 + .5), math.floor(d.pet / tot * 100 + .5)))
  end
  local t = {}
  for _, k in ipairs({ "str", "agi", "sta", "int", "spi", "ap", "sp", "crit", "hit", "dps", "armor" }) do
    if w[k] and w[k] > 0 then t[#t + 1] = string.format("%s %.2f", k, w[k]) end
  end
  RS.Say("%s", "Weights: " .. table.concat(t, ", "))
end
