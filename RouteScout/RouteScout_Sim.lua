-- RouteScout mini-sim: an average solo fight against a mob at your level, worked out from your
-- real spells (ranks, costs, cooldowns, tooltip damage) and stats. Rerun with +10 of one stat at a
-- time to see what each stat is really worth to you right now. Then checked against the built-in
-- damage meter after real fights, and each spell corrected if it's consistently off.
-- Paladins first; other classes keep the gear model's weights until they get a priority list.
local RS = _G.RouteScout
local S = {}
RS.Sim = S

local T = 30                                   -- seconds of fight (a window, not a real pull)

-- Spell power scaling per hit (damage per point), used until tooltips have shown two spell power
-- levels. From Sam's level-16 test where known; classic values otherwise.
local COEF = {
  ["Seal of Fury"] = 0.11, ["Seal of Righteousness"] = 0.10, ["Seal of Command"] = 0.20,
  ["Unleash"] = 0.47, ["Judgement"] = 0.43, ["Holy Strike"] = 0.17, ["Consecration"] = 0.33,
  ["Exorcism"] = 0.43, ["Holy Shock"] = 0.43, ["Holy Wrath"] = 0.19, ["Retribution Aura"] = 0,
}
-- Never part of a solo fight against a normal mob
local SKIP = { ["Exorcism"] = true, ["Holy Wrath"] = true, ["Turn Undead"] = true, ["Hammer of Wrath"] = true }

local function cls() local _, c = UnitClass("player"); return c end

-- avg of the first damage number in a parsed tooltip
local function dmgOf(info)
  local n = info.nums
  if not n then return nil end
  if n.ranges and n.ranges[1] then return (n.ranges[1][1] + n.ranges[1][2]) / 2 end
  if n.values and n.values[1] then return n.values[1] end
end

-- Tooltips show whole numbers, so a few points of spell power can flip 7 -> 8 and look huge. The
-- classic value stays the baseline; a tooltip slope counts only once spell power has moved 15+,
-- blended in gradually (15: ~40%, 40: ~65%) and kept within half to 1.5x the classic value.
local function coef(name)
  local base = COEF[name] or 0.3
  local c, gap = nil, nil
  if RS.SimData and RS.SimData.TipCoef then c, gap = RS.SimData.TipCoef(name) end
  if not c or not gap or gap < 15 then return base end
  c = math.max(base * 0.5, math.min(base * 1.5, c))
  local wgt = gap / (gap + 22)
  return base * (1 - wgt) + c * wgt
end

-- The paladin fight. st: stats; dl: extra stats { str, agi, ap, sp, crit, scrit, hit, dps, int }.
-- Returns DPS and a breakdown { [source] = dps }.
function S.Paladin(st, spells, dl, cal)
  dl = dl or {}
  cal = cal or {}
  local L = st.L
  -- conversions (classic, rough at low level): 2 AP per strength; crit per agility and spell crit
  -- per intellect get cheaper as you level; 15 mana per intellect
  local agiPerCrit = math.max(3, L / 3)
  local intPerCrit = math.max(6, L * 0.9)
  local ap = (dl.ap or 0) + 2 * (dl.str or 0)
  local sp = dl.sp or 0
  local crit = (st.crit or 5) + (dl.crit or 0) + (dl.agi or 0) / agiPerCrit
  local scrit = (st.scrit or 5) + (dl.scrit or 0) + (dl.int or 0) / intPerCrit
  local mana = (st.manaMax or 0) + 15 * (dl.int or 0)
  -- vs a mob your level from the front: 5% miss, 5% dodge, 5% parry; its armor cuts physical
  local miss = math.max(0, 5 - (dl.hit or 0)) / 100
  local avoid = miss + 0.10
  local mobArmor = L * 20
  local dr = mobArmor / (mobArmor + 400 + 85 * L)
  local speed = st.speed or 3
  local wAvg = ((st.mhMin or 0) + (st.mhMax or 0)) / 2 + ap / 14 * speed + (dl.dps or 0) * speed
  local out, total = {}, 0
  local function add(src, v)
    v = v * (cal[src] or 1)
    out[src] = (out[src] or 0) + v
    total = total + v
  end
  -- auto attacks
  local swings = T / speed
  local landed = swings * (1 - avoid)
  add("Melee", landed * wAvg * (1 + crit / 100) * (1 - dr) / T)
  -- the best seal you have, kept up all fight (one cast per 30 s)
  local seal, sealDmg
  for name, info in pairs(spells) do
    if name:find("^Seal of") and not SKIP[name] then
      local d = dmgOf(info)
      if d and (not sealDmg or d > sealDmg) then seal, sealDmg = name, d end
    end
  end
  if seal then
    mana = mana - (spells[seal].cost or 0)
    add(seal, landed * (sealDmg + coef(seal) * sp) * 0.96 / T)   -- holy: ~4% resisted
  end
  -- abilities on cooldown, best damage per mana first, while the mana lasts
  local abil = {}
  for name, info in pairs(spells) do
    local d = dmgOf(info)
    local text = info.text or ""
    if d and name ~= seal and not name:find("^Seal of") and not name:find("Aura$") and not SKIP[name]
       and text:lower():find("damage") and (info.cd or 0) > 0 then
      local wpn = text:lower():find("weapon")
      local pct = info.nums and info.nums.pct and info.nums.pct[1]
      local per
      if wpn and pct then
        -- "weapon damage plus 29%": the weapon part is physical, the rest holy
        local phys = wAvg * (text:lower():find("plus") and (1 + pct / 100) or (pct / 100)) * (1 - dr)
        per = phys * (1 + crit / 100) * (1 - avoid) + (d + coef(name) * sp) * (1 + scrit / 200) * (1 - avoid)
      else
        per = (d + coef(name) * sp) * (1 + scrit / 200) * 0.96
      end
      abil[#abil + 1] = { name = name, per = per, cost = info.cost or 0, cd = math.max(info.cd, 1.5) }
    end
  end
  table.sort(abil, function(a, b) return a.per / math.max(a.cost, 1) > b.per / math.max(b.cost, 1) end)
  for _, a in ipairs(abil) do
    local casts = T / a.cd
    if a.cost > 0 then casts = math.min(casts, math.max(0, mana) / a.cost) end
    mana = mana - casts * a.cost
    add(a.name, casts * a.per / T)
  end
  -- Retribution Aura: the mob swings every ~2 s and lands ~90%
  for name, info in pairs(spells) do
    if name == "Retribution Aura" then
      local d = dmgOf(info)
      if d then add(name, (T / 2) * 0.9 * (d + coef(name) * sp) / T) end
    end
  end
  return total, out
end

---------------------------------------------------------------------------
-- Calibration: the sim's per-spell DPS vs what the damage meter saw in real fights
---------------------------------------------------------------------------
local function charDB()
  RouteScoutDB.simdata = RouteScoutDB.simdata or {}
  local k = (UnitName("player") or "?") .. "-" .. (GetRealmName and GetRealmName() or "")
  RouteScoutDB.simdata[k] = RouteScoutDB.simdata[k] or {}
  return RouteScoutDB.simdata[k]
end

-- factor per source = real / sim, once there's a minute of real fighting with it at about this
-- spell power; clamped so one odd session can't swing it far
function S.Calibration(st, sim)
  local cal = {}
  local g = RS.Gear and RS.Gear.DB and RS.Gear.DB()
  if not g or not sim then return cal end
  local secs = g.meterSecs or 0
  if secs >= 60 and (g.meterWhite or 0) > 0 and (sim.Melee or 0) > 0 then
    cal.Melee = math.max(0.5, math.min(2, (g.meterWhite / secs) / sim.Melee))
  end
  for _, e in pairs(g.spells or {}) do
    local s = sim[e.name]
    if s and s > 0 then
      local best, bd
      for spv, b in pairs(e.b or {}) do
        local dist = math.abs(spv - (st.sp or 0))
        if b[2] >= 60 and dist <= 10 and (not bd or dist < bd) then best, bd = b, dist end
      end
      if best then cal[e.name] = math.max(0.5, math.min(2, (best[1] / best[2]) / s)) end
    end
  end
  return cal
end

---------------------------------------------------------------------------
-- Stat values: rerun with +10 of each stat
---------------------------------------------------------------------------
local STATS = { "str", "agi", "ap", "sp", "crit", "scrit", "hit", "dps", "int" }
local cache
function S.Invalidate() cache = nil end

function S.Run()
  if cache then return cache end
  if cls() ~= "PALADIN" or not RS.SimData then return nil end
  local st = RS.SimData.Stats()
  local spells = RS.SimData.Spells()
  if not st or not spells then return nil end
  local base0, br0 = S.Paladin(st, spells)
  local cal = S.Calibration(st, br0)
  local base, br = S.Paladin(st, spells, nil, cal)
  local per = {}
  for _, k in ipairs(STATS) do
    local step = (k == "crit" or k == "scrit" or k == "hit") and 1 or ((k == "dps") and 1 or 10)
    local v = S.Paladin(st, spells, { [k] = step }, cal)
    per[k] = (v - base) / step                       -- DPS per point
  end
  cache = { dps = base, raw = base0, breakdown = br, raw_breakdown = br0, cal = cal, per = per, st = st }
  return cache
end

-- Weights for the gear model, in points of the main stat (spell power with Righteous Fury on,
-- attack power otherwise): only the stats the sim covers; the rest keep their defaults.
function S.Weights(pivot)
  local r = S.Run()
  if not r then return nil end
  local p = r.per[pivot or "sp"]
  if not p or p <= 0 then p = r.per.ap end
  if not p or p <= 0 then return nil end
  local w = {}
  for k, v in pairs(r.per) do w[k] = math.max(0, v / p) end
  w.rap = 0
  return w
end

function S.Report()
  local r = S.Run()
  if not r then RS.Say("The sim covers paladins for now; other classes use the gear model's weights."); return end
  RS.Say("%s", string.format("Sim: ~%.1f damage per second against a mob your level.", r.dps))
  local g = RS.Gear and RS.Gear.DB and RS.Gear.DB()
  local real = {}
  if g and (g.meterSecs or 0) > 0 then
    real.Melee = (g.meterWhite or 0) / g.meterSecs
  end
  local src = {}
  for k, v in pairs(r.breakdown) do src[#src + 1] = { k, v } end
  table.sort(src, function(a, b) return a[2] > b[2] end)
  for _, x in ipairs(src) do
    local c = r.cal[x[1]]
    RS.Say("%s", string.format("  %s: %.1f%s", x[1], x[2], c and string.format(" (corrected x%.2f from your real fights)", c) or ""))
  end
  local piv = r.per.sp > 0 and "sp" or "ap"
  local t = {}
  for _, k in ipairs({ "str", "agi", "ap", "sp", "crit", "hit", "dps", "int" }) do
    if r.per[piv] > 0 then t[#t + 1] = string.format("%s %.2f", k, r.per[k] / r.per[piv]) end
  end
  RS.Say("%s", "Worth, in " .. (piv == "sp" and "spell power" or "attack power") .. ": " .. table.concat(t, ", "))
  if RS.SimData.Report then for _, line in ipairs(RS.SimData.Report()) do RS.Say("%s", "  " .. line) end end
end

-- /rscout sim compare <item>: DPS change from wearing it, by the sim's stat values
function S.Compare(link)
  local r = S.Run()
  if not r or not RS.Gear then return RS.Say("Nothing to compare with yet.") end
  local st = RS.Gear.Stats(link)
  if not st then return RS.Say("Couldn't read that item.") end
  local gain, slot, _, cur = RS.Gear.Upgrade(link)
  local d = 0
  for k, v in pairs(st) do d = d + v * (r.per[k] or 0) end
  local curLink = slot and GetInventoryItemLink("player", slot)
  local cd = 0
  if curLink then local cs = RS.Gear.Stats(curLink) or {}; for k, v in pairs(cs) do cd = cd + v * (r.per[k] or 0) end end
  RS.Say("%s", string.format("%s: %+.1f damage per second vs %s (%+.0f%%).", link, d - cd, curLink or "nothing", r.dps > 0 and (d - cd) / r.dps * 100 or 0))
end

local f = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_EQUIPMENT_CHANGED", "PLAYER_LEVEL_UP", "SPELLS_CHANGED", "UNIT_AURA" }) do pcall(f.RegisterEvent, f, e) end
f:SetScript("OnEvent", function(_, ev, unit)
  if ev == "UNIT_AURA" and unit ~= "player" then return end
  cache = nil
  if RS.Gear then RS.Gear.wcache = nil end
end)
