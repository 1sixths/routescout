-- mage: 300 fights of 20 s; mana 600; 3 s dry per 1/3 of fights (wand 8 dps vs spells 30 dps); drinks 10 s per fight at 30 mana/s
UnitClass = function() return "Mage", "MAGE" end
UnitPowerType = function() return 0 end
local MANA, MAXM, HP, HPMAX, AURA = 600, 600, 300, 300, nil
UnitPower = function() return MANA end; UnitPowerMax = function() return MAXM end
UnitHealth = function() return HP end; UnitHealthMax = function() return HPMAX end
UnitBuff = function(_, i) if i == 1 and AURA then return AURA end end
GetSpellPowerCost = function() return { { cost = 60 } } end
RouteScoutDB.gear = nil
local G = RouteScout.Gear
local function ev(e, ...) FIRE(e, ...) end
local function log(...) local a = { ... }; CombatLogGetCurrentEventInfo = function() return unpack(a) end; ev("COMBAT_LOG_EVENT_UNFILTERED") end
for f = 1, 60 do
  ev("PLAYER_REGEN_DISABLED")
  local dry = (f % 3 == 0)
  for t = 1, 40 do                 -- 20 s in half-seconds
    if dry and t > 34 then MANA = 30 else MANA = math.max(60, MAXM - t * 13) end
    ev("UNIT_POWER_UPDATE", "player")
    if MANA >= 60 then if t % 5 == 0 then log(0, "SPELL_DAMAGE", false, "P1", "", 0, 0, "M", "", 0, 0, 133, "Fireball", 4, 75) end
    else if t % 2 == 0 then log(0, "RANGE_DAMAGE", false, "P1", "", 0, 0, "M", "", 0, 0, 5019, "Shoot", 1, 8) end end
    advance(0.5)
  end
  ev("PLAYER_REGEN_ENABLED")
  AURA = "Drink"
  for t = 1, 20 do MANA = math.min(MAXM, MANA + 30); ev("UNIT_POWER_UPDATE", "player"); advance(0.5) end
  AURA = nil
end
local d = G.DB(); print("D", d.fights, d.oomFights, d.oomSecs, d.drinkSecs, math.floor(d.secs))
G.wcache = nil
local w = G.Weights(); print("W int", w.int, "spi", w.spi, "sp", w.sp)
G.Report()
