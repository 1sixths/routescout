RouteScout = { Say = function(f, ...) print(string.format(f, ...)) end }
UnitClass = function() return "Paladin", "PALADIN" end
CreateFrame = function() return { RegisterEvent = function() end, SetScript = function() end } end
dofile("/home/claude/RouteScout/RouteScout_Sim.lua")
local S = RouteScout.Sim
local P = function(t) return { ranges = t.r and { t.r } or {}, values = t.v and { t.v } or {}, pct = t.p and { t.p } or {} } end
local spells = {
  ["Seal of Fury"] = { cost = 30, cd = 0, text = "melee attacks deal an additional 9 Holy damage", nums = P{ v = 9 } },
  ["Unleash"] = { cost = 50, cd = 8, text = "dealing 43 to 46 Holy damage", nums = P{ r = { 43, 46 } } },
  ["Holy Strike"] = { cost = 35, cd = 10, text = "deals weapon damage plus 29% and an additional 10 to 12 Holy damage", nums = P{ r = { 10, 12 }, p = 29 } },
  ["Retribution Aura"] = { cost = 0, cd = 0, text = "Causes 7 Holy damage", nums = P{ v = 7 } },
}
local st = { L = 16, mhMin = 32, mhMax = 46, speed = 3.4, crit = 6, scrit = 5, manaMax = 520, sp = 36 }
local d, br = S.Paladin(st, spells)
print("DPS", d); for k, v in pairs(br) do print(" ", k, v) end
local base = d
for _, k in ipairs({ "str", "sp", "ap", "crit", "int", "agi", "dps" }) do
  local step = (k == "crit" or k == "dps") and 1 or 10
  print("per", k, (S.Paladin(st, spells, { [k] = step }) - base) / step)
end
