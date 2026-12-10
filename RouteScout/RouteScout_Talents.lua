-- RouteScout_Talents: reads your talents' tooltips and turns the parts that change what a stat is
-- worth into gear-weight adjustments. Everything is guarded: any failing call is logged (to
-- RouteScoutDB.errors and to the talent report) and the gear model simply runs without talents.
local ADDON, NS = ...
local RS = _G.RouteScout or {}
_G.RouteScout = RS
local T = {}
RS.Talents = T

local function rec(where, err)
  T.problems = T.problems or {}
  local line = tostring(where) .. ": " .. tostring(err)
  for _, p in ipairs(T.problems) do if p == line then return end end
  if #T.problems < 30 then T.problems[#T.problems + 1] = line end
  if RS.RecordError then pcall(RS.RecordError, "talents-" .. tostring(where), err) end
end

local function plain(v)
  if v == nil then return nil end
  if issecretvalue then
    local ok, s = pcall(issecretvalue, v)
    if not ok or s then return nil end
  end
  return v
end
local function str(v) v = plain(v); return type(v) == "string" and v ~= "" and v or nil end
local function num(v) v = plain(v); return type(v) == "number" and v or tonumber(v) end

local function call(where, f, ...)
  if type(f) ~= "function" then return false end
  local r = { pcall(f, ...) }
  if not r[1] then rec(where, r[2]); return false end
  return true, unpack(r, 2)
end

---------------------------------------------------------------------------
-- Reading

local scanTip
local function tipLines(tab, i)
  -- 1) modern tooltip data
  if C_TooltipInfo and C_TooltipInfo.GetTalent then
    local ok, data = call("tooltipinfo", C_TooltipInfo.GetTalent, tab, i)
    if ok and type(data) == "table" and type(data.lines) == "table" then
      local out = {}
      for _, l in ipairs(data.lines) do local s = str(l.leftText); if s then out[#out + 1] = s end end
      if #out > 0 then return out, "tooltipinfo" end
    end
  end
  -- 2) a hidden tooltip
  if not scanTip then
    local ok, f = call("tooltip-create", CreateFrame, "GameTooltip", "RouteScoutTalentTip", nil, "GameTooltipTemplate")
    if not ok or not f then return nil, "no tooltip" end
    scanTip = f
  end
  if not scanTip.SetTalent then return nil, "SetTalent missing" end
  call("tooltip-owner", scanTip.SetOwner, scanTip, WorldFrame, "ANCHOR_NONE")
  call("tooltip-clear", scanTip.ClearLines, scanTip)
  local ok = call("tooltip-settalent", scanTip.SetTalent, scanTip, tab, i)
  if not ok then return nil, "SetTalent failed" end
  local out, secret = {}, false
  local okN, n = call("tooltip-numlines", scanTip.NumLines, scanTip)
  for k = 1, (okN and num(n) or 0) do
    local fs = _G["RouteScoutTalentTipTextLeft" .. k]
    if fs and fs.GetText then
      local okT, raw = call("tooltip-line", fs.GetText, fs)
      if okT and raw ~= nil and plain(raw) == nil then secret = true end
      local s = okT and str(raw)
      if s then out[#out + 1] = s end
    end
  end
  call("tooltip-hide", scanTip.Hide, scanTip)
  if #out == 0 then return nil, secret and "tooltip text is hidden (secret)" or "empty tooltip" end
  return out, "tooltip"
end

-- The current rank's text: drop the name/rank header lines and everything from "Next rank" on.
local function currentText(lines)
  local keep = {}
  for idx, l in ipairs(lines) do
    if l:find("^Next [Rr]ank") then break end
    if idx > 1 and not l:find("^Rank %d") and not l:find("^Requires") then keep[#keep + 1] = l end
  end
  return table.concat(keep, " ")
end

---------------------------------------------------------------------------
-- Parsing: only effects that change what a gear stat is worth.

local SCHOOLS = { holy = "HOLY", fire = "FIRE", frost = "FROST", shadow = "SHADOW", nature = "NATURE", arcane = "ARCANE" }
local STATS = { strength = "str", agility = "agi", stamina = "sta", intellect = "int", spirit = "spi" }

local function schoolIn(t)
  for w, k in pairs(SCHOOLS) do if t:find(w .. " spell") or t:find(w .. " damage") then return k end end
end

-- returns a list of { kind=..., key=..., pct=... } and whether anything matched
local function parse(text)
  local t = text:lower()
  local fx = {}
  local function add(kind, key, pct) fx[#fx + 1] = { kind = kind, key = key, pct = pct } end
  local p
  -- crit damage bonus ("critical strike damage bonus of your Frost spells by 100%")
  p = t:match("critical strike damage bonus[^%d]-by (%d+)%%") or t:match("critical strike damage[^%d]-by (%d+)%%")
  if p then add("critdmg", (t:find("spell") and not t:find("abilit")) and "spell" or "melee", tonumber(p)) end
  -- crit chance
  p = t:match("critical strike chance[^%d]-by (%d+)%%") or t:match("chance to get a critical strike[^%d]-by (%d+)%%")
    or t:match("chance to critically[^%d]-by (%d+)%%")
  if p then add("critchance", schoolIn(t) or "all", tonumber(p)) end
  -- hit
  p = t:match("chance to hit[^%d]-by (%d+)%%")
  if p then add("hit", schoolIn(t) or "all", tonumber(p)) end
  -- school / spell damage multipliers ("damage done by your Fire spells by 10%")
  p = t:match("damage[^%d]-by (%d+)%%")
  if p and not t:find("critical") and not t:find("taken") then
    local sc = schoolIn(t)
    if sc then add("school", sc, tonumber(p)) end
  end
  -- stat percent ("increases your Strength by 10%"), not total-stats talents handled separately
  for word, key in pairs(STATS) do
    p = t:match(word .. " by (%d+)%%")
    if p then add("stat", key, tonumber(p)) end
  end
  p = t:match("increases your total stats by (%d+)%%") or t:match("all stats by (%d+)%%")
  if p then for _, key in pairs(STATS) do add("stat", key, tonumber(p)) end end
  -- stat feeding spell power ("increases spell damage ... by up to 25% of your total Spirit")
  local p2
  p, p2 = t:match("by up to (%d+)%% of your total (%a+)")
  if p and p2 and STATS[p2] and t:find("spell") then add("sptostat", STATS[p2], tonumber(p)) end
  return fx
end

-- Talents the patterns can't value, by name: what they do to weights at full rank (scaled by rank).
local OVERRIDE = {
  ["Vengeance"]   = { { kind = "critmult", key = "melee", pct = 15 } },  -- damage buff after crits
  ["Ignite"]      = { { kind = "critdmg",  key = "spell", pct = 80 } },  -- 40% of fire crits as a DoT
  ["Deep Wounds"] = { { kind = "critmult", key = "melee", pct = 10 } },
  ["Flurry"]      = { { kind = "critmult", key = "melee", pct = 12 } },
  ["Master of Elements"] = { { kind = "critmult", key = "spell", pct = 8 } },
  ["Illumination"] = { { kind = "critmult", key = "spell", pct = 8 } },
}

---------------------------------------------------------------------------

function T.Read()
  T.problems = nil
  local res = { talents = {}, skipped = {}, effects = {}, method = nil }
  if type(GetNumTalentTabs) ~= "function" or type(GetTalentInfo) ~= "function" then
    rec("api", "GetNumTalentTabs/GetTalentInfo not available")
    T.last = res; return res
  end
  local ok, nTabs = call("tabs", GetNumTalentTabs)
  nTabs = ok and num(nTabs) or 0
  if nTabs == 0 then rec("tabs", "no talent tabs reported") end
  for tab = 1, nTabs do
    local okN, n = call("numtalents", GetNumTalents, tab)
    for i = 1, (okN and num(n) or 0) do
      local okI, name, _, _, _, rank, maxRank = call("talentinfo", GetTalentInfo, tab, i)
      if okI and (name ~= nil and str(name) == nil) then rec("talentinfo", "talent name hidden (secret) for " .. tab .. "/" .. i) end
      name, rank, maxRank = str(name), num(rank), num(maxRank)
      if okI and name and rank and rank > 0 then
        local entry = { name = name, rank = rank, max = maxRank or rank, fx = {} }
        local lines, how = tipLines(tab, i)
        if lines then
          res.method = res.method or how
          local okP, fx = call("parse", parse, currentText(lines))
          if okP and fx then entry.fx = fx end
        else
          entry.why = how
        end
        local ov = OVERRIDE[name]
        if ov and #entry.fx == 0 then
          local scale = entry.rank / math.max(entry.max, 1)
          for _, e in ipairs(ov) do entry.fx[#entry.fx + 1] = { kind = e.kind, key = e.key, pct = e.pct * scale, override = true } end
        end
        res.talents[#res.talents + 1] = entry
        if #entry.fx == 0 then res.skipped[#res.skipped + 1] = name .. (entry.why and (" (" .. entry.why .. ")") or "") end
        for _, e in ipairs(entry.fx) do res.effects[#res.effects + 1] = e end
      end
    end
  end
  T.last = res
  return res
end

-- Weight multipliers and additions from talents. Returns { mult = {stat=x}, add = {stat=x}, school = {SCHOOL=x} }.
function T.Adjust()
  if T.adj then return T.adj end
  local adj = { mult = {}, add = {}, school = {} }
  local ok, res = pcall(T.Read)
  if not ok then rec("read", res); T.adj = adj; return adj end
  local function mul(k, f) adj.mult[k] = (adj.mult[k] or 1) * f end
  for _, e in ipairs(res.effects or {}) do
    local f = 1 + (e.pct or 0) / 100
    if e.kind == "critdmg" then
      -- crit adds 50% (spells) or 100% (melee) extra; the talent raises that bonus by pct
      mul("crit", f)
    elseif e.kind == "critmult" then
      mul("crit", f)
    elseif e.kind == "stat" then
      mul(e.key, f)
    elseif e.kind == "school" then
      adj.school[e.key] = (adj.school[e.key] or 1) * f
    elseif e.kind == "sptostat" then
      adj.add[e.key] = (adj.add[e.key] or 0) + (e.pct or 0) / 100     -- points of spell power per point of stat
    end
  end
  T.adj = adj
  return adj
end

function T.Invalidate() T.adj = nil; if RS.Gear then RS.Gear.wcache = nil; RS.Gear.cache = {} end end

function T.Report(say)
  local res = T.last or (pcall(T.Read) and T.last) or {}
  local nT = #(res.talents or {})
  if nT == 0 then
    say("Talents: none read.")
  else
    local used = {}
    for _, e in ipairs(res.talents) do
      if #e.fx > 0 then
        local parts = {}
        for _, f in ipairs(e.fx) do parts[#parts + 1] = string.format("%s %s %+g%%%s", f.kind, f.key, f.pct, f.override and "*" or "") end
        used[#used + 1] = string.format("%s %d/%d (%s)", e.name, e.rank, e.max, table.concat(parts, ", "))
      end
    end
    say(string.format("Talents read: %d with points (via %s). Used for gear: %s.", nT, res.method or "?", #used > 0 and table.concat(used, "; ") or "none"))
    if #(res.skipped or {}) > 0 then say("Talents not affecting gear (or not understood): " .. table.concat(res.skipped, ", ")) end
  end
  if T.problems and #T.problems > 0 then say("Talent reading problems: " .. table.concat(T.problems, " | ")) end
end

local f = CreateFrame and CreateFrame("Frame")
if f then
  for _, ev in ipairs({ "PLAYER_LOGIN", "CHARACTER_POINTS_CHANGED", "PLAYER_TALENT_UPDATE" }) do
    pcall(f.RegisterEvent, f, ev)
  end
  f:SetScript("OnEvent", function() pcall(T.Invalidate) end)
end

T._parse = parse
T._currentText = currentText
