local RS = _G.RouteScout
local D = {}
RS.SimData = D

-- RouteScout_SimData: collects the inputs for a damage simulator.
-- Everything here is defensive: every API call is pcall'd or existence-checked,
-- every number read from the game goes through plain() (secret values -> nil).

local floor, abs = math.floor, math.abs
local sfmt = string.format

local function plain(v) if issecretvalue and issecretvalue(v) then return nil end return v end

-- pcall wrapper that returns up to 7 results, or nothing on failure / missing fn
local function try(fn, ...)
  if type(fn) ~= "function" then return end
  local ok, a, b, c, d, e, f, g = pcall(fn, ...)
  if ok then return a, b, c, d, e, f, g end
end

-- numeric read: nil when secret / not a number
local function num(v)
  v = plain(v)
  if type(v) == "number" then return v end
end

local function str(v)
  v = plain(v)
  if type(v) == "string" then return v end
end

local function get(name) return _G[name] end

---------------------------------------------------------------------------
-- 3. Parse
---------------------------------------------------------------------------
local NUM = "%d+%.?%d*"

local function stripMarkup(s)
  s = s:gsub("|c%x%x%x%x%x%x%x%x", "")
  s = s:gsub("|r", "")
  s = s:gsub("|T.-|t", "")
  s = s:gsub("|n", " ")
  s = s:gsub("|H.-|h(.-)|h", "%1")
  return s
end

local DUR_UNITS = {
  sec = 1, secs = 1, second = 1, seconds = 1,
  min = 60, mins = 60, minute = 60, minutes = 60,
  hour = 3600, hours = 3600, hr = 3600, hrs = 3600,
}
local IGNORE_UNITS = { yd = true, yds = true, yard = true, yards = true }

function D.Parse(text)
  local res = { ranges = {}, values = {}, pct = {}, durations = {} }
  text = str(text)
  if not text or text == "" then return res end
  local s = stripMarkup(text)
  -- "1,234" -> "1234"
  for _ = 1, 3 do s = s:gsub("(%d),(%d%d%d)", "%1%2") end

  -- ranges: earliest of "X to Y" / "X-Y"
  local out, pos = {}, 1
  while true do
    local s1, e1, a1, b1 = s:find("(" .. NUM .. ")%s+to%s+(" .. NUM .. ")", pos)
    local s2, e2, a2, b2 = s:find("(" .. NUM .. ")%s*%-%s*(" .. NUM .. ")", pos)
    local st, en, a, b
    if s1 and (not s2 or s1 <= s2) then st, en, a, b = s1, e1, a1, b1
    elseif s2 then st, en, a, b = s2, e2, a2, b2 end
    if not st then break end
    local lo, hi = tonumber(a), tonumber(b)
    if lo and hi then
      if hi < lo then lo, hi = hi, lo end
      res.ranges[#res.ranges + 1] = { lo, hi }
    end
    out[#out + 1] = s:sub(pos, st - 1)
    out[#out + 1] = " # "
    pos = en + 1
  end
  out[#out + 1] = s:sub(pos)
  s = table.concat(out)

  -- percents
  s = s:gsub("(" .. NUM .. ")%s*%%", function(n)
    local v = tonumber(n)
    if v then res.pct[#res.pct + 1] = v end
    return " # "
  end)

  -- durations (and ignored distance units)
  s = s:gsub("(" .. NUM .. ")%s*(%a+)", function(n, w)
    local lw = w:lower()
    local mult = DUR_UNITS[lw]
    if mult then
      local v = tonumber(n)
      if v then res.durations[#res.durations + 1] = v * mult end
      return " # "
    elseif IGNORE_UNITS[lw] then
      return " # "
    end
    return nil -- keep original match
  end)

  -- remaining standalone numbers
  for n in s:gmatch(NUM) do
    local v = tonumber(n)
    if v then res.values[#res.values + 1] = v end
  end
  return res
end

---------------------------------------------------------------------------
-- 1. Stats
---------------------------------------------------------------------------
local ManaType = (Enum and Enum.PowerType and Enum.PowerType.Mana) or 0

function D.Stats()
  local L = num(try(get("UnitLevel"), "player"))
  if not L then return nil end
  local mhMin, mhMax = try(get("UnitDamage"), "player")
  mhMin, mhMax = num(mhMin), num(mhMax)
  local speed = num((try(get("UnitAttackSpeed"), "player")))
  if not (mhMin and mhMax and speed) then return nil end

  local s = { L = L, mhMin = mhMin, mhMax = mhMax, speed = speed }

  local base, pos, neg = try(get("UnitAttackPower"), "player")
  s.ap = (num(base) or 0) + (num(pos) or 0) + (num(neg) or 0)

  s.spBySchool = {}
  local best = 0
  for i = 2, 7 do
    local v = num(try(get("GetSpellBonusDamage"), i)) or 0
    s.spBySchool[i] = v
    if v > best then best = v end
  end
  s.sp = best

  s.crit = num(try(get("GetCritChance"))) or 0
  s.scrit = num(try(get("GetSpellCritChance"), 2)) or 0

  s.mana = num(try(get("UnitPower"), "player", ManaType)) or 0
  s.manaMax = num(try(get("UnitPowerMax"), "player", ManaType)) or 0

  local names = { "str", "agi", false, "int", "spi" }
  for i = 1, 5 do
    local k = names[i]
    if k then
      local _, eff = try(get("UnitStat"), "player", i)
      s[k] = num(eff) or 0
    end
  end

  local _, armor = try(get("UnitArmor"), "player")
  s.armor = num(armor) or 0
  return s
end

---------------------------------------------------------------------------
-- 2. Spells
---------------------------------------------------------------------------
local PROF_LINES = { professions = true, ["secondary skills"] = true }
local PROF_SPELLS = {}
for n in ([[Alchemy|Blacksmithing|Enchanting|Engineering|Tailoring|Leatherworking|Herbalism|Mining|Skinning|
Cooking|First Aid|Fishing|Smelting|Disenchant|Prospecting|Milling|Lockpicking|Poisons|Find Minerals|
Find Herbs|Find Fish|Survival|Archaeology|Jewelcrafting|Inscription]]):gmatch("[^|\n]+") do
  PROF_SPELLS[n] = true
end

local function spellRank(id)
  local sub
  if C_Spell and C_Spell.GetSpellSubtext then sub = str(try(C_Spell.GetSpellSubtext, id)) end
  if not sub then sub = str(try(get("GetSpellSubtext"), id)) end
  if not sub then
    local _, r = try(get("GetSpellInfo"), id)
    sub = str(r)
  end
  if sub then
    local n = tonumber(sub:match("(%d+)"))
    if n then return n end
  end
end

local function readSpellInfo(id, name)
  local info = { id = id, name = name }
  local si
  if C_Spell and C_Spell.GetSpellInfo then
    local t = try(C_Spell.GetSpellInfo, id)
    if type(t) == "table" then si = t end
  end
  if si then
    info.name = str(si.name) or info.name
    local ct = num(si.castTime)
    if ct then info.cast = ct / 1000 end
    local mn, mx = num(si.minRange), num(si.maxRange)
    if mx and mx > 0 then info.minR, info.maxR = mn or 0, mx end
  else
    local n, _, _, ct, mn, mx = try(get("GetSpellInfo"), id)
    info.name = str(n) or info.name
    ct = num(ct)
    if ct then info.cast = ct / 1000 end
    mn, mx = num(mn), num(mx)
    if mx and mx > 0 then info.minR, info.maxR = mn or 0, mx end
  end

  -- cost (mana)
  local costs
  if C_Spell and C_Spell.GetSpellPowerCost then costs = try(C_Spell.GetSpellPowerCost, id) end
  if type(costs) ~= "table" then costs = try(get("GetSpellPowerCost"), id) end
  if type(costs) == "table" then
    local pick
    for _, c in ipairs(costs) do
      if type(c) == "table" and num(c.type) == ManaType then pick = c break end
    end
    pick = pick or costs[1]
    if type(pick) == "table" then info.cost = num(pick.cost) or num(pick.minCost) end
  end

  -- cooldown (base, seconds)
  local cdms = num((try(get("GetSpellBaseCooldown"), id)))
  if not cdms and C_Spell and C_Spell.GetSpellBaseCooldown then
    cdms = num((try(C_Spell.GetSpellBaseCooldown, id)))
  end
  if cdms then
    info.cd = cdms / 1000
  else
    local start, dur
    if C_Spell and C_Spell.GetSpellCooldown then
      local t = try(C_Spell.GetSpellCooldown, id)
      if type(t) == "table" then start, dur = num(t.startTime), num(t.duration) end
    end
    if start == nil then
      local a, b = try(get("GetSpellCooldown"), id)
      start, dur = num(a), num(b)
    end
    if start == 0 and dur then info.cd = dur else info.cd = 0 end
  end

  -- description
  local text
  if C_Spell and C_Spell.GetSpellDescription then text = str(try(C_Spell.GetSpellDescription, id)) end
  if not text then text = str(try(get("GetSpellDescription"), id)) end
  info.text = text or ""
  info.nums = D.Parse(info.text)
  info.rank = spellRank(id)
  return info
end

local function scanSpellBook()
  local found = {} -- name -> info
  local function consider(id, name)
    id = num(id)
    if not id then return end
    name = str(name)
    if not name then
      if C_Spell and C_Spell.GetSpellName then name = str(try(C_Spell.GetSpellName, id)) end
      if not name then name = str((try(get("GetSpellInfo"), id))) end
    end
    if not name or PROF_SPELLS[name] then return end
    local info = readSpellInfo(id, name)
    local prev = found[info.name]
    if not prev or (info.rank or 0) >= (prev.rank or 0) then found[info.name] = info end
  end

  local usedModern = false
  if C_SpellBook and C_SpellBook.GetNumSpellBookSkillLines and C_SpellBook.GetSpellBookItemInfo then
    local nLines = num(try(C_SpellBook.GetNumSpellBookSkillLines))
    if nLines then
      usedModern = true
      local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player or 0
      local spellType = Enum and Enum.SpellBookItemType and Enum.SpellBookItemType.Spell
      for i = 1, nLines do
        local line = try(C_SpellBook.GetSpellBookSkillLineInfo, i)
        if type(line) == "table" then
          local lname = str(line.name)
          local off, cnt = num(line.itemIndexOffset), num(line.numSpellBookItems)
          if off and cnt and not (lname and PROF_LINES[lname:lower()]) then
            for idx = off + 1, off + cnt do
              local it = try(C_SpellBook.GetSpellBookItemInfo, idx, bank)
              if type(it) == "table" then
                local t = num(it.itemType)
                local okType = (t == nil) or (spellType == nil) or (t == spellType)
                if okType and not plain(it.isPassive) then
                  consider(it.spellID or it.actionID, it.name)
                end
              end
            end
          end
        end
      end
    end
  end

  if not usedModern then
    local nTabs = num(try(get("GetNumSpellTabs")))
    if nTabs then
      for i = 1, nTabs do
        local tname, _, off, cnt = try(get("GetSpellTabInfo"), i)
        off, cnt = num(off), num(cnt)
        tname = str(tname)
        if off and cnt and not (tname and PROF_LINES[tname:lower()]) then
          for idx = off + 1, off + cnt do
            local t, id = try(get("GetSpellBookItemInfo"), idx, "spell")
            t = str(t)
            if (t == "SPELL" or t == nil) and num(id) then
              local passive = try(get("IsPassiveSpell"), idx, "spell")
              if not plain(passive) then consider(id) end
            end
          end
        end
      end
    end
  end
  return found
end

local cache

function D.Invalidate() cache = nil end

function D.Spells()
  if cache then return cache end
  local ok, res = pcall(scanSpellBook)
  if not ok or type(res) ~= "table" then res = {} end
  cache = res
  return cache
end

---------------------------------------------------------------------------
-- 4. Track / TipCoef
---------------------------------------------------------------------------
local SCHOOL_WORDS = { { "fire", 3 }, { "frost", 5 }, { "shadow", 6 }, { "nature", 4 }, { "arcane", 7 } }

local function schoolOf(text)
  local t = (text or ""):lower()
  for _, w in ipairs(SCHOOL_WORDS) do
    if t:find(w[1], 1, true) then return w[2] end
  end
  if t:find("holy", 1, true) then return 2 end
  return nil
end

local function damageNumber(info)
  local n = info and info.nums
  if not n then return nil end
  local r = n.ranges and n.ranges[1]
  if r then return (r[1] + r[2]) / 2 end
  return n.values and n.values[1] or nil
end
D.DamageNumber = damageNumber

local function charKey()
  local name = str(try(get("UnitName"), "player"))
  if not name then return nil end
  local realm = str(try(get("GetRealmName"))) or ""
  return name .. "-" .. realm
end

local function tipTable(create)
  local db = _G.RouteScoutDB
  if not db then
    if not create then return nil end
    db = {}
    _G.RouteScoutDB = db
  end
  local key = charKey()
  if not key then return nil end
  if not db.simdata then
    if not create then return nil end
    db.simdata = {}
  end
  local c = db.simdata[key]
  if not c then
    if not create then return nil end
    c = {}
    db.simdata[key] = c
  end
  if not c.tip then
    if not create then return nil end
    c.tip = {}
  end
  return c.tip
end

local MAX_LEVELS = 6

local function prune(levels, keep)
  while true do
    local keys = {}
    for k in pairs(levels) do keys[#keys + 1] = k end
    if #keys <= MAX_LEVELS then return end
    table.sort(keys)
    -- remove the interior level (not the newest) with the smallest neighbour gap
    local bestK, bestGap
    for i = 2, #keys - 1 do
      if keys[i] ~= keep then
        local gap = keys[i + 1] - keys[i - 1]
        if not bestGap or gap < bestGap then bestK, bestGap = keys[i], gap end
      end
    end
    if not bestK then
      bestK = (keys[1] ~= keep) and keys[1] or keys[#keys]
    end
    levels[bestK] = nil
  end
end

function D.Track()
  local stats = D.Stats()
  if not stats then return end
  local tip = tipTable(true)
  if not tip then return end
  for name, info in pairs(D.Spells()) do
    local dmg = damageNumber(info)
    if dmg then
      local school = schoolOf(info.text)
      local sp = (school and stats.spBySchool[school]) or stats.sp or 0
      local spInt = floor(sp + 0.5)
      local levels = tip[name]
      if not levels then levels = {}; tip[name] = levels end
      levels[spInt] = dmg
      prune(levels, spInt)
    end
  end
end

function D.TipCoef(spellName)
  local tip = tipTable(false)
  local levels = tip and tip[spellName]
  if type(levels) ~= "table" then return nil end
  local lo, hi
  for k, v in pairs(levels) do
    if type(k) == "number" and type(v) == "number" then
      if not lo or k < lo then lo = k end
      if not hi or k > hi then hi = k end
    end
  end
  if not lo or hi - lo < 5 then return nil end
  return (levels[hi] - levels[lo]) / (hi - lo), hi - lo
end

---------------------------------------------------------------------------
-- 5. Report
---------------------------------------------------------------------------
local function fmtN(n)
  if n == nil then return "?" end
  if n == floor(n) then return sfmt("%d", floor(n)) end
  return sfmt("%.1f", n)
end

function D.Report()
  local names = {}
  local spells = D.Spells()
  for name, info in pairs(spells) do
    if damageNumber(info) then names[#names + 1] = name end
  end
  table.sort(names)
  local lines = {}
  for _, name in ipairs(names) do
    local info = spells[name]
    local line = sfmt("%s%s: cost %s, cd %ss, cast %ss, dmg %s",
      name,
      info.rank and (" (Rank " .. info.rank .. ")") or "",
      fmtN(info.cost), fmtN(info.cd), fmtN(info.cast), fmtN(damageNumber(info)))
    local coef = D.TipCoef(name)
    if coef then line = line .. sfmt(", tip coef %.3f/sp", coef) end
    lines[#lines + 1] = line
  end
  return lines
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local trackPending = false
local function scheduleTrack(delay)
  if trackPending then return end
  local after = C_Timer and C_Timer.After
  if not after then pcall(D.Track) return end
  trackPending = true
  pcall(after, delay, function()
    trackPending = false
    pcall(D.Track)
  end)
end

if type(CreateFrame) == "function" then
  local ok, f = pcall(CreateFrame, "Frame")
  if ok and f then
    for _, ev in ipairs({ "SPELLS_CHANGED", "LEARNED_SPELL_IN_TAB", "PLAYER_LEVEL_UP",
        "PLAYER_EQUIPMENT_CHANGED", "PLAYER_LOGIN" }) do
      pcall(f.RegisterEvent, f, ev)
    end
    pcall(f.SetScript, f, "OnEvent", function(_, event)
      if event == "PLAYER_LOGIN" then
        scheduleTrack(3)
      else
        D.Invalidate()
        if event == "PLAYER_EQUIPMENT_CHANGED" then scheduleTrack(0.5) end
      end
    end)
    if type(IsLoggedIn) == "function" and IsLoggedIn() then scheduleTrack(3) end
  end
end
