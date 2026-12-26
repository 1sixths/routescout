UnitClass = function() return "Paladin", "PALADIN" end
UnitName = function() return "Hullyboe" end
local SP = 0
GetSpellBonusDamage = function(i) return i == 2 and SP or 0 end
C_Spell = C_Spell or {}; C_Spell.GetSpellInfo = function(id) return { name = id == 20375 and "Seal of Fury" or "Unleash" } end
Enum = { DamageMeterSessionType = { Current = 1 }, DamageMeterType = { DamageDone = 0 } }
local cur
C_DamageMeter = { GetCombatSessionFromType = function() return cur end }
RouteScoutDB.gear = nil
local G = RouteScout.Gear
for i = 1, 8 do
  SP = (i <= 4) and 0 or 36
  local t = 30
  cur = { durationSeconds = t, combatSources = { { isLocalPlayer = true, name = "Hullyboe", combatSpells = {
    { spellID = 6603, totalAmount = 14 * t }, { spellID = 20375, totalAmount = (2.0 + SP * 0.04) * t }, { spellID = 99, totalAmount = (3.0 + SP * 0.06) * t } } } } }
  G.ReadMeter(t)
end
local d = G.DB(); d.secs = 240
for id, e in pairs(d.spells) do print("SPELL", e.name, G.Coef(e)) end
G.wcache = nil
local w = G.Weights(); print("W", w.sp, w.str, w.ap)
G.Report()
