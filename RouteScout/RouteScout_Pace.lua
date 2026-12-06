-- RouteScout pace: how fast YOU kill, learned from your own solo kills, so the planner can time
-- quests and judge grinding for your class, spec and gear instead of using one formula for all.
--   kill  = seconds between kills while killing steadily (any kills), vs the model's kill time
--   grind = the same, only for kills that aren't for a quest in your log
--   xr    = XP per kill (rested bonus removed) vs the formula 45 + 5 x level
-- Group kills are ignored (XP is shared and kills are faster).
-- Rested bonus is taken out, so the numbers are the same whether or not you're rested.
local RS = _G.RouteScout
local Pace = {}
RS.Pace = Pace

local MIN_N = 30          -- kills before a number is trusted
local STREAK = 120        -- a gap longer than this starts a new streak (not counted)
local A = 0.05            -- how fast the averages move (about the last 40 kills)

local function db()
  RouteScoutDB.pace = RouteScoutDB.pace or {}
  local k = UnitName("player") or "?"
  local d = RouteScoutDB.pace[k]
  if not d or d.v ~= 2 then RouteScoutDB.pace[k] = { v = 2, n = 0, gn = 0, xn = 0 } end   -- v2: rested taken out properly
  return RouteScoutDB.pace[k]
end

local function tkill(L) return 20 + math.max(0, L - 14) * 0.43 end
local function ema(old, v, n) if not old or n < 10 then return old and (old * n + v) / (n + 1) or v end return old + A * (v - old) end

local function inGroup()
  if IsInRaid and IsInRaid() then return true end
  if IsInGroup and IsInGroup() then return true end
  if GetNumPartyMembers and GetNumPartyMembers() > 0 then return true end
  return false
end

-- Is this mob named in one of your quest objectives?
local function questMob(name)
  local ok, log = pcall(RS.ReadQuestLog)
  if not ok or not log or not name then return false end
  local lname = name:lower()
  for _, e in pairs(log) do
    for _, o in ipairs(e.obj or {}) do
      local t = type(o[4]) == "string" and o[4]:lower()
      if t and t:find(lname, 1, true) then return true end
    end
  end
  return false
end

local lastAny, lastGrind

-- Forever's kill message doesn't say how much was rested bonus, so watch the rested pool:
-- a rested kill uses up as much pool as the XP it gave, and half that XP was bonus.
local lastExh

local function handle(mob, gain)
  local d = db()
  local L = UnitLevel("player") or 1
  local cur = (GetXPExhaustion and GetXPExhaustion()) or 0
  local bonus
  if lastExh then bonus = math.max(0, math.min(gain / 2, (lastExh - cur) / 2))
  else bonus = cur > 0 and gain / 2 or 0 end
  lastExh = cur
  local x = gain - bonus
  local r = x / (45 + 5 * L)
  if r > 0.2 and r < 4 then d.xr = ema(d.xr, r, d.xn); d.xn = d.xn + 1 end
  local now = GetTime()
  if lastAny and now - lastAny <= STREAK then
    d.kill = ema(d.kill, (now - lastAny) / tkill(L), d.n); d.n = d.n + 1
  end
  lastAny = now
  if questMob(mob) then lastGrind = nil
  else
    if lastGrind and now - lastGrind <= STREAK then
      d.grind = ema(d.grind, (now - lastGrind) / tkill(L), d.gn); d.gn = d.gn + 1
    end
    lastGrind = now
  end
  d.L = L
end

function Pace.OnXP(msg)
  if type(msg) ~= "string" then return end
  local mob, gain = msg:match("^(.-) dies, you gain (%d+) experience")
  if not mob then return end
  if inGroup() or msg:find("group bonus", 1, true) then
    lastAny, lastGrind = nil, nil
    lastExh = nil
    return
  end
  gain = tonumber(gain)
  -- read the rested pool a moment later, once the game has taken this kill off it
  if C_Timer and C_Timer.After then C_Timer.After(0.5, function() pcall(handle, mob, gain) end)
  else handle(mob, gain) end
end

-- What the planner may use (only numbers with enough kills behind them).
function Pace.Get()
  local d = db()
  local p = {}
  if d.n >= MIN_N then p.kill = d.kill end
  if d.gn >= MIN_N then p.grind = d.grind end
  if d.xn >= MIN_N then p.xr = d.xr end
  if not (p.kill or p.grind or p.xr) then return nil end
  return p
end

function Pace.Describe()
  local d = db()
  local L = UnitLevel("player") or 1
  local parts = {}
  if d.kill then parts[#parts + 1] = string.format("%.0f s per kill while killing steadily (%d kills%s)", d.kill * tkill(L), d.n, d.n < MIN_N and ", still learning" or "") end
  if d.grind then parts[#parts + 1] = string.format("%.0f s per non-quest kill (%d%s)", d.grind * tkill(L), d.gn, d.gn < MIN_N and ", still learning" or "") end
  if d.xr then parts[#parts + 1] = string.format("kills worth %d%% of the usual XP (%d%s)", math.floor(d.xr * 100 + .5), d.xn, d.xn < MIN_N and ", still learning" or "") end
  if #parts == 0 then return "No solo kills recorded yet." end
  return "Your pace: " .. table.concat(parts, "; ") .. "."
end

local f = CreateFrame("Frame")
f:SetScript("OnEvent", function(_, _, msg) pcall(Pace.OnXP, msg) end)
pcall(f.RegisterEvent, f, "CHAT_MSG_COMBAT_XP_GAIN")
