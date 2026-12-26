local fails = 0
local function check(c, m) if not c then fails = fails + 1; print("FAIL", m) else print("ok", m) end end
-- minimal env
unpack = unpack or table.unpack
RouteScout = { RecordError = function(w, e) ERR = (ERR or 0) + 1 end }
CreateFrame = nil
assert(loadfile("/home/claude/RouteScout/RouteScout_Talents.lua"))("RouteScout")
local T = RouteScout.Talents
local function fx(t) return T._parse(t) end
local function has(list, kind, key, pct) for _, e in ipairs(list) do if e.kind == kind and e.key == key and e.pct == pct then return true end end end
check(has(fx("Increases the critical strike damage bonus of your Frost spells by 100%."), "critdmg", "spell", 100), "ice shards")
check(has(fx("Increases the critical strike damage bonus of your abilities in Battle, Defensive and Berserker stance by 20%."), "critdmg", "melee", 20), "impale")
check(has(fx("Increases the critical strike chance of your Fire spells by 6%."), "critchance", "FIRE", 6), "critical mass")
check(has(fx("Increases your Strength by 10%."), "stat", "str", 10), "divine strength")
check(has(fx("Increases the damage done by your Fire spells by 10%."), "school", "FIRE", 10), "fire power")
check(has(fx("Increases spell damage and healing by up to 25% of your total Spirit."), "sptostat", "spi", 25), "spiritual guidance")
check(#fx("Increases your chance to block attacks with a shield by 5%.") == 0, "no false positive")
check(has(fx("Increases your total stats by 15%."), "stat", "agi", 15), "total stats")
check(T._currentText({"Ice Shards","Rank 3/5","Increases ... by 60%.","Next rank:","by 80%"}) == "Increases ... by 60%.", "current rank only")

-- API missing: no error, logged
GetNumTalentTabs = nil
local ok = pcall(T.Read); check(ok and T.problems and #T.problems > 0, "missing API logged, no crash")
-- API throws
GetNumTalentTabs = function() return 1 end
GetNumTalents = function() error("boom") end
GetTalentInfo = function() return nil end
ok = pcall(T.Read); check(ok and T.problems[1]:find("boom"), "throwing API logged")
-- secret values + tooltip unavailable
issecretvalue = function(v) return v == "SECRET" end
GetNumTalents = function() return 2 end
GetTalentInfo = function(tab, i) if i == 1 then return "SECRET", nil, 1, 1, 3, 5 end return "Vengeance", nil, 1, 1, 5, 5 end
local res; ok, res = pcall(T.Read)
check(ok and #res.talents == 1 and res.effects[1] and res.effects[1].kind == "critmult", "secret name skipped, override used without tooltip")
-- C_TooltipInfo path
issecretvalue = nil
C_TooltipInfo = { GetTalent = function(tab, i) return { lines = { {leftText="Divine Strength"}, {leftText="Rank 5/5"}, {leftText="Increases your Strength by 10%."} } } end }
GetTalentInfo = function() return "Divine Strength", nil, 1, 1, 5, 5 end
GetNumTalents = function() return 1 end
T.adj = nil
local adj = T.Adjust()
check(math.abs(adj.mult.str - 1.1) < 1e-9, "adjust str x1.1")
-- C_TooltipInfo throws -> fallback (no CreateFrame) -> logged, no crash
C_TooltipInfo = { GetTalent = function() error("nope") end }
T.adj = nil
ok, adj = pcall(T.Adjust); check(ok and type(adj) == "table", "tooltip failures don't crash")
local out = {}; T.Report(function(m) out[#out+1] = m end)
check(table.concat(out, "\n"):find("problems"), "report shows problems")
print(table.concat(out, "\n"))
-- newer API only (table style), no tab/count calls, text from spell description
GetNumTalentTabs, GetNumTalents, GetTalentInfo, C_TooltipInfo = nil, nil, nil, nil
RouteScoutDB = {}
C_SpecializationInfo = { GetTalentInfo = function(q) if q.specializationIndex == 2 and q.talentIndex == 1 then return { name = "Divine Strength", rank = 3, maxRank = 5, spellID = 777 } end return nil end }
C_Spell = { GetSpellDescription = function(id) return "Increases your Strength by 6%." end }
T.adj = nil
adj = T.Adjust()
check(adj.mult.str and math.abs(adj.mult.str - 1.06) < 1e-9, "C_SpecializationInfo + spell description")
check(RouteScoutDB.probe and RouteScoutDB.probe.talents and RouteScoutDB.probe.talents.has["C_SpecializationInfo.GetTalentInfo"] == "function", "probe recorded")
-- Forever style: needs tier/column
C_SpecializationInfo = { GetTalentInfo = function(q) assert(q.tier, "query.tier must be specified"); if q.specializationIndex == 1 and q.tier == 2 and q.column == 3 then return { name = "Divine Strength", rank = 5, maxRank = 5, spellID = 778 } end return {} end }
T.adj = nil
adj = T.Adjust()
check(adj.mult.str and math.abs(adj.mult.str - 1.06) < 1e-9, "grid query (tier/column) works")
-- nothing at all
C_SpecializationInfo = nil
T.adj = nil; out = {}
ok = pcall(T.Adjust); T.Report(function(m) out[#out+1] = m end)
check(ok and table.concat(out, " "):find("calls this client has"), "no API: report lists calls")
print(table.concat(out, "\n"))
print(fails == 0 and "ALL PASSED" or (fails .. " FAILED"))
