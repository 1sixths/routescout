-- RouteScout path: your chosen sections (picks) plus the planner's suggestion for the rest, kept per
-- character, and turned into guide steps.
local RS = _G.RouteScout
local Path = {}
RS.Path = Path
local P                                   -- RS.Planner

local function db()
  RouteScoutDB.paths = RouteScoutDB.paths or {}
  local k = UnitName("player") or "?"
  RouteScoutDB.paths[k] = RouteScoutDB.paths[k] or { picks = {} }
  return RouteScoutDB.paths[k]
end
Path.DB = db

local function safe(fn, ...) local ok, a, b, c = pcall(fn, ...) if ok then return a, b, c end end

-- Everything the planner needs to know about this character right now.
function Path.CharacterInfo()
  local info = { level = UnitLevel("player"), xp = UnitXP("player") }
  local _, race = UnitRace("player"); info.race = race
  local done = {}
  if C_QuestLog and C_QuestLog.GetAllCompletedQuestIDs then
    for _, q in ipairs(safe(C_QuestLog.GetAllCompletedQuestIDs) or {}) do done[#done + 1] = q end
  elseif GetQuestsCompleted then
    for q in pairs(safe(GetQuestsCompleted) or {}) do done[#done + 1] = q end
  end
  info.completed = done
  info.log = {}
  local okLog, log = pcall(RS.ReadQuestLog)
  info.ready = {}
  if okLog and log then
    for q, e in pairs(log) do
      info.log[#info.log + 1] = q
      local all = e.done
      if not all and e.obj and #e.obj > 0 then
        all = true
        for _, o in ipairs(e.obj) do if o[3] ~= 1 then all = false break end end
      end
      if all then info.ready[#info.ready + 1] = q end
    end
  end
  local key = (UnitName("player") or "?") .. "-" .. ((GetRealmName and GetRealmName() ~= "" and GetRealmName()) or "Forever")
  local c = RouteScoutDB.chars and RouteScoutDB.chars[key]
  if c and c.taxi then
    info.taxi = {}
    for id, n in pairs(c.taxi) do if type(id) == "number" then info.taxi[id] = n.state end end
  end
  local map = C_Map and safe(C_Map.GetBestMapForUnit, "player")
  if map then
    local W = _G.RouteScoutWorld
    info.zone = W and W.u2a[map]
    local p = safe(C_Map.GetPlayerMapPosition, map, "player")
    if p and C_Map.GetWorldPosFromMapPos then
      local cont, w = safe(C_Map.GetWorldPosFromMapPos, map, p)
      if cont and w then local wx, wy = w:GetXY(); info.world = { cont, wx, wy } end
    end
  end
  -- Away from your route (a fishing trip, a city visit): plan from where you left it, unless
  -- you asked to plan from here.
  local d = db()
  Path.away = Path.IsAway(info)
  if not Path.away and info.zone and info.world then d.anchor = { zone = info.zone, world = info.world }; d.awayAsked = nil end
  if Path.away and d.anchor and not Path.fromHere then
    info.zone, info.world = d.anchor.zone, d.anchor.world
    info.awayPlanned = true
  end
  return info
end

-- Are you away from your route? Not in the zone of the part you're doing or the next one, and
-- 500+ yards from where you last were on it.
function Path.IsAway(info)
  local d = db()
  local a = d.anchor
  if not a or not info or not info.zone then return false end
  local s1, s2 = d.segs and d.segs[1], d.segs and d.segs[2]
  if (s1 and s1.z == info.zone) or (s2 and s2.z == info.zone) then return false end
  local w = info.world
  if w and a.world and w[1] == a.world[1] and math.sqrt((w[2] - a.world[2]) ^ 2 + (w[3] - a.world[3]) ^ 2) < 500 then return false end
  return true
end

local busy, again, waiting = false, false, {}
local function plog(...) if RS.Log then RS.Log(...) end end
-- Re-plan now (in slices); cb(plan) afterwards. The guide is rebuilt from the result. A request
-- made while planning runs again right after, so nothing you click is lost.

-- Plan with the checked dungeons fitted in (nil when there's nothing to fit).
local function fitPlan(s, d, info0)
  -- Dungeons you checked (or picked), fitted into your questing: plan your zones as usual, then
  -- put each run after the zone part that leaves you nearest its entrance, once you're its level.
  local fitOn = not (RouteScoutDB.settings and RouteScoutDB.settings.dungeonFit == false)
  local wants = {}
  for id in pairs(P.Want() or {}) do wants[#wants + 1] = id end
  local dg = d.picks[1]
  if type(dg) == "string" and dg:find("^dg:") then
    local seenW = false
    for _, id in ipairs(wants) do if id == dg then seenW = true end end
    if not seenW then wants[#wants + 1] = dg end
  end
  if fitOn and #wants > 0 then
    local userPicks = {}
    for i, v in ipairs(d.picks) do if not (type(v) == "string" and v:find("^dg:")) then userPicks[i] = v else userPicks[i] = false end end
    local base = P.Plan(s, userPicks, d.sugg)
    local nUser = 0
    for i, v in ipairs(userPicks) do if v then nUser = i end end
    local inserts = {}
    for _, id in ipairs(wants) do
      local dc = P.Chunk(id)
      local ent = dc and dc.d and RS.Solve and RS.Solve.World(dc.d.e[1], dc.d.e[2], dc.d.e[3])
      local bestK, bestT
      if ent and RS.Travel then
        for k = nUser, math.min(5, #base.best.path) do
          local p = base.best.path[k]
          local L = p and p.L1 or s.L
          local from = p and p.id ~= "grind" and P.ChunkExit(p.id) or (k == 0 and info0.world) or nil
          if from and L >= (P.DungeonWindow(dc.d)) then          -- out-leveled is fine too: a solo detour
            local tt = RS.Travel.Time(from, ent, { L = L, fps = s.fps })
            -- later is better when the zone parts before it finish chains into its quests
            if tt and P.routeRate and P.routeRate > 0 then
              local done = {}
              for j = 1, k do for _, q in ipairs(base.best.path[j].qs or {}) do done[q] = true end end
              for _, q in ipairs(dc.d.q) do
                local opens = false
                for _, pq in ipairs(q.pre or {}) do if done[pq] then opens = true end end
                if opens then tt = tt - (q.xp or 0) / P.routeRate end
              end
            end
            if tt and (not bestT or tt < bestT - 60) then bestK, bestT = k, tt end
          end
        end
      end
      if bestK then inserts[#inserts + 1] = { k = bestK, id = id } end
    end
    if #inserts > 0 then
      table.sort(inserts, function(x, y) return x.k < y.k end)
      local pp, nextIns = {}, 1
      local maxK = inserts[#inserts].k
      for k = 0, maxK do
        if k > 0 then pp[#pp + 1] = base.best.path[k].id end
        while inserts[nextIns] and inserts[nextIns].k == k do pp[#pp + 1] = inserts[nextIns].id; nextIns = nextIns + 1 end
      end
      local res = P.Plan(s, pp, d.sugg)
      res.fitK = #pp
      res.fitted = {}
      for _, x in ipairs(inserts) do res.fitted[x.id] = true end
      return res
    end
  end
end

-- Replans that happen by themselves (not something you clicked)
local AUTO = { ["plan"] = true, ["level up"] = true, ["item quest"] = true }
local function autoSwitch() return RouteScoutDB.settings and RouteScoutDB.settings.autoSwitch end
local EVENTS = { ["level up"] = "you leveled up", ["plan"] = "you logged in", ["item quest"] = "you picked up a new quest" }

function Path.AskSwitch(newRes, why, oldNow, newNow, save)
  local oc, nc = P.Chunk(oldNow), P.Chunk(newNow)
  local msg = string.format("Since %s, %s now looks about %d min faster than %s (counting the rest of the way to 60).\n\nSwitch your route?",
    (why == "level up" and string.format("you reached level %d", UnitLevel("player"))) or EVENTS[why] or "something changed", nc and (nc.label or nc.name) or newNow, math.floor(save / 60 + .5), oc and (oc.label or oc.name) or oldNow)
  Path.pending = { res = newRes, why = why, id = newNow, save = save }
  if StaticPopupDialogs and StaticPopup_Show and not InCombatLockdown() then
    StaticPopupDialogs.ROUTESCOUT_SWITCH = StaticPopupDialogs.ROUTESCOUT_SWITCH or {
      text = "%s", button1 = "Switch", button2 = "Keep mine", timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
      OnAccept = function() Path.TakeSwitch() end,
      OnCancel = function()
        local p = Path.pending
        if p then db().declined = { id = p.id, save = p.save, L = UnitLevel("player") }; plog("KEEP", p.id) end
        Path.pending = nil
      end,
    }
    StaticPopup_Show("ROUTESCOUT_SWITCH", msg)
  else
    RS.Say("%s", (msg:gsub("\n\n", " ")) .. " (type /rscout switch to switch)")
  end
end
function Path.TakeSwitch()
  local p = Path.pending
  if not p then return end
  Path.pending = nil
  plog("SWITCH", p.id)
  Path.Apply(p.res, "switch", Path.lastState, db())
  if RS.Map and RS.Map.Draw then pcall(RS.Map.Draw) end
end

-- "Plan from here": a fresh plan from where you're standing (that's your route's spot now)
-- What each dungeon near your level would cost (or save) on your current plan: the plan with it
-- checked vs without, to 60. Runs in the background after a plan; the dungeon list shows it.
Path.dgDelta = {}
function Path.ComputeDungeonDeltas()
  local d = db()
  local s = Path.lastState
  if not s or busy then return end
  if Path.deltaJob then Path.deltaJob.cancel = true end          -- newer plan: drop the stale run (its "what if" set is its own)
  local info0 = Path.CharacterInfo and Path.CharacterInfo() or {}
  Path.deltaBusy, Path.dgStale = true, false
  Path.deltaProg = nil
  local job
  job = P.Run(function()
    local baseWant = {}
    for k in pairs(d.want or {}) do baseWant[k] = true end
    P.SetJobWant(baseWant)
    Path.deltaCancel = false
    local base = fitPlan(s, d, info0) or P.Plan(s, d.picks, d.sugg)
    local out = {}
    local todo = {}
    for _, c in ipairs(P.Chunks()) do
      local inWin, legacyDetour = false, false
      if c.dungeon and c.d then
        local st, top = P.DungeonWindow(c.d)
        local tier, ldone = RS.Legacy and RS.Legacy.Needs and RS.Legacy.Needs(c.d.name)
        inWin = s.L >= st - 2 and s.L <= top
        legacyDetour = s.L > top and tier and not ldone
      end
      if c.dungeon and c.d and (inWin or legacyDetour) and not baseWant[c.id] then todo[#todo + 1] = c end
    end
    for i, c in ipairs(todo) do
      Path.deltaProg = { i, #todo }
      do
        local w = {}
        for k in pairs(baseWant) do w[k] = true end
        w[c.id] = true
        if Path.deltaCancel then return nil end
        P.SetJobWant(w)
        local r = fitPlan(s, d, info0)
        if r and r.fitted and r.fitted[c.id] and not r.best.bad and not base.best.bad then out[c.id] = r.best.t - base.best.t end
      end
    end
    return out
  end, function(out)
    if Path.deltaJob ~= job then return end
    Path.deltaBusy, Path.deltaJob, Path.deltaProg = false, nil, nil
    if out then Path.dgDelta = out else Path.dgStale = true end
    if RS.Map and RS.Map.DrawDungeons then pcall(RS.Map.DrawDungeons) end
    if RS.Map and RS.Map.DrawSide then pcall(RS.Map.DrawSide) end
  end, "deltas")
  Path.deltaJob = job
end

-- Final bosses you've killed (this character): finishes a run with no quests, and unchecks a
-- dungeon you checked.
function Path.BossDown(id) local k = db().bossDown; return k and k[id] end
local bossFrame = CreateFrame("Frame")
bossFrame:RegisterEvent("ENCOUNTER_END")
bossFrame:SetScript("OnEvent", function(_, _, encID, encName, diff, size, success)
  if success ~= 1 and success ~= true then return end
  if issecretvalue and issecretvalue(encName) then return end
  local d = db()
  for _, c in ipairs(P.Chunks()) do
    if c.dungeon and c.d and c.d.boss and c.d.boss.name == encName then
      d.bossDown = d.bossDown or {}
      d.bossDown[c.id] = true
      plog("BOSS", c.id, encName)
      if d.want and d.want[c.id] then
        d.want[c.id] = nil
        RS.Say("%s", c.d.name .. " done: removed from your plan.")
        Path.reason = "want"
        C_Timer.After(2, function() Path.Recalc() end)
      end
    end
  end
end)

-- Dungeons you want to do (checked in the dungeon list)
function Path.Wants() return db().want or {} end
function Path.SetWant(id, v)
  local d = db()
  d.want = d.want or {}
  d.want[id] = v and true or nil
  plog("WANT", id, v and "on" or "off")
  Path.reason = "want"
end

function Path.PlanFromHere(cb)
  Path.fromHere = true
  db().anchor = nil
  Path.reason = "here"
  Path.Recalc(cb)
end

function Path.Recalc(cb)
  if Path.deltaJob then                 -- dungeon "what ifs" are for the old plan: drop them
    Path.deltaJob.cancel = true
    Path.deltaJob, Path.deltaBusy, Path.deltaProg = nil, false, nil
  end
  P = RS.Planner
  if not P or not P.Ready() then if cb then cb(nil) end return end
  if cb then waiting[#waiting + 1] = cb end
  if busy then again = true; return end
  busy = true
  local function finish(res)
    if again then again = false; busy = false; return Path.Recalc() end
    local cbs = waiting; waiting = {}
    for _, f in ipairs(cbs) do pcall(f, res) end
  end
  cb = finish
  local d = db()
  local pace = RS.Pace and RS.Pace.Get()
  if P.SetPace then P.SetPace(pace) end
  if pace then plog("PACE", string.format("%.2f", pace.kill or 0), string.format("%.2f", pace.grind or 0), string.format("%.2f", pace.xr or 0)) end
  local okS, s = pcall(function() return P.CharacterState(Path.CharacterInfo()) end)
  if not okS then
    busy = false
    if RS.RecordError then RS.RecordError("plan-start", s) end
    RS.Say("Planner error: %s", tostring(s))
    return
  end
  local why = Path.reason or "plan"; Path.reason = nil
  local started = GetTime()
  Path.started = started
  plog("PLANSTART", why)
  -- Replans you didn't ask for (level-up, login, ...) don't switch your zone part by themselves:
  -- if the new suggestion differs, plan once more keeping yours, and ask.
  local auto = AUTO[why]
  local oldNow = d.segs and d.segs[1] and d.segs[1].id
  Path.fromHere = nil
  local info0 = Path.CharacterInfo and Path.CharacterInfo() or {}
  P.want = d.want or {}
  P.Run(function()
    local res
    res = fitPlan(s, d, info0)
    res = res or P.Plan(s, d.picks, d.sugg)
    res.tree = res.rows
    local newNow = res.best.path[1] and res.best.path[1].id
    if auto and oldNow and newNow and newNow ~= oldNow and not d.picks[1] and not res.fitK and not autoSwitch() then
      local alt = P.Plan(s, { oldNow }, d.sugg)
      if alt and alt.picked and alt.picked[1] then
        alt.tree = alt.rows
        res.alt, res.save = alt, alt.best.t - res.best.t
      end
    end
    return res
  end, function(res, err)
    busy = false
    plog("PLANTIME", string.format("%.1f", GetTime() - started), res and "ok" or tostring(err))
    if not res then RS.Say("Planner error: %s", tostring(err)); if cb then cb(nil) end return end
    if res.alt then
      local alt, save = res.alt, res.save
      res.alt = nil
      local newNow = res.best.path[1].id
      local dec = d.declined
      local L = UnitLevel("player")
      local ask = save >= 300 and not (dec and dec.id == newNow and save < (dec.save or 0) + 300 and L <= (dec.L or 0))
      plog("SWITCH?", oldNow, newNow, math.floor(save), ask and "ask" or "keep")
      if ask then Path.AskSwitch(res, why, oldNow, newNow, save) end
      res = alt                                             -- keep yours until you say switch
    end
    Path.Apply(res, why, s, d)
    if cb then cb(res) end
  end)
end

-- Put a finished plan in place (segments, guide).
function Path.Apply(res, why, s, d)
  d = d or db()
  Path.dgStale = true
    -- Picks the plan couldn't use any more (finished, or nothing left there) are dropped.
    if not res.fitK then
      local keep = {}
      for i = 1, res.from do keep[i] = (res.picked[i] and d.picks[i]) or false end
      while #keep > 0 and not keep[#keep] do keep[#keep] = nil end
      d.picks = keep
    end
    local segs, sugg = {}, {}
    for i = 1, #res.best.path do
      local p = res.best.path[i]
      local seg = { id = p.id, name = p.name, z = p.z, L0 = p.L0, L1 = p.L1, min = p.min, n = p.n, qs = p.qs, stretch = p.stretch, pick = (res.fitK and (p.id == d.picks[1] or (P.want and P.want[p.id]) or false)) or (not res.fitK and res.picked[i] == true) }
      segs[#segs + 1] = seg
      if i > res.from then sugg[#sugg + 1] = seg end
    end
    d.segs, d.sugg = segs, sugg
    d.total = res.best.t
    d.generated = (d.generated or 0) + 1
    -- Log what was planned, so the session log can be compared with what really happened.
    if RS.Log then
      local parts = {}
      for i, sg in ipairs(segs) do
        if i > 10 then break end
        parts[#parts + 1] = string.format("%s:%d-%d:%dm%s", sg.id, sg.L0, sg.L1, math.floor((sg.min or 0) + .5), sg.pick and "*" or "")
      end
      RS.Log("PLAN", why, string.format("%.1f", res.best.t / 3600), RS.Planner.Comfort(), table.concat(parts, ","))
    end
    Path.tree = res.tree
    Path.tree2 = res.rows2
    Path.planned = res.planned
    Path.last = res
    Path.lastState = s
    if RS.Guide and RS.Guide.Reload then pcall(RS.Guide.Reload) end
end

function Path.Pick(id) local d = db(); for k = 1, #d.picks do d.picks[k] = d.picks[k] or false end d.picks[#d.picks + 1] = id; d.sugg = nil; d.lock = nil; plog("PICK", id); Path.reason = "pick" end
function Path.Unpick() local d = db(); plog("UNPICK", d.picks[#d.picks] or ""); table.remove(d.picks); d.lock = nil; Path.reason = "unpick" end
function Path.ClearPicks() local d = db(); d.picks = {}; d.sugg = nil; d.lock = nil; plog("CLEAR"); Path.reason = "clear" end
-- Choose `id` at step i of the current path: the steps before it become your picks, everything
-- after it is planned again.
-- Town names for the inns (the innkeeper alone doesn't say where you're going)
local TOWNS = {
  ["Innkeeper Shay"] = "Tarren Mill", ["Innkeeper Boorand Plainswind"] = "the Crossroads", ["Innkeeper Renee"] = "Brill",
  ["Innkeeper Thulbek"] = "Grom'gol", ["Innkeeper Bates"] = "the Sepulcher", ["Innkeeper Norman"] = "Undercity",
  ["Innkeeper Pala"] = "Thunder Bluff", ["Innkeeper Kauth"] = "Bloodhoof Village", ["Innkeeper Wiley"] = "Ratchet",
  ["Innkeeper Skindle"] = "Booty Bay", ["Innkeeper Grosk"] = "Razor Hill", ["Innkeeper Gryshka"] = "Orgrimmar",
  ["Innkeeper Karakul"] = "Stonard", ["Innkeeper Byula"] = "Camp Taurajo", ["Innkeeper Jayka"] = "Sun Rock Retreat",
  ["Innkeeper Fizzgrimble"] = "Gadgetzan", ["Innkeeper Greul"] = "Camp Mojache", ["Innkeeper Shul'kar"] = "Kargath",
  ["Innkeeper Adegwa"] = "Hammerfall", ["Innkeeper Sikewa"] = "Shadowprey Village", ["Innkeeper Abeqwa"] = "Freewind Post",
  ["Innkeeper Vizzie"] = "Everlook", ["Innkeeper Kaylisk"] = "Splintertree Post", ["Lard"] = "Revantusk Village",
  ["Calandrath"] = "Cenarion Hold", ["Jessica Chambers"] = "Light's Hope Chapel",
  ["Innkeeper Farley"] = "Goldshire", ["Innkeeper Belm"] = "Kharanos", ["Innkeeper Helbrek"] = "Menethil Harbor",
  ["Innkeeper Anderson"] = "Southshore", ["Innkeeper Firebrew"] = "Ironforge", ["Innkeeper Janene"] = "Theramore",
  ["Innkeeper Brianna"] = "Lakeshire", ["Innkeeper Hearthstove"] = "Thelsamar", ["Innkeeper Saelienne"] = "Darnassus",
  ["Innkeeper Keldamyr"] = "Dolanaar", ["Innkeeper Shaussiy"] = "Auberdine", ["Innkeeper Kimlya"] = "Astranaar",
  ["Innkeeper Allison"] = "Stormwind", ["Innkeeper Trelayne"] = "Darkshire", ["Innkeeper Shyria"] = "Feathermoon Stronghold",
  ["Innkeeper Thulfram"] = "Aerie Peak", ["Innkeeper Heather"] = "Sentinel Hill", ["Innkeeper Lyshaerya"] = "Nijel's Point",
  ["Innkeeper Faralia"] = "Stonetalon Peak",
}
local function townName(inn)
  local zn = C_Map and C_Map.GetMapInfo and (C_Map.GetMapInfo(inn.ui) or {}).name
  return TOWNS[inn.name] or (zn and (inn.name .. "'s inn, " .. zn)) or inn.name
end

function Path.ChooseAt(i, id)
  -- picks are by position: 1 = the zone part you're doing now, 2 = the one after it. A spot you
  -- haven't picked holds false and follows the suggestion.
  local d = db()
  local picks = {}
  for k = 1, i - 1 do picks[k] = d.picks[k] or false end
  picks[i] = id
  if i == 1 and d.picks[2] then picks[2] = d.picks[2] end   -- keep your next pick if it still fits
  d.picks, d.sugg, d.lock = picks, nil, nil
  plog("PICK", id, i); Path.reason = "pick"
end
-- Undo your pick at spot i: back to the suggestion there (later picks stay).
function Path.RevertAt(i)
  local d = db()
  local picks = {}
  for k, v in pairs(d.picks) do picks[k] = v end
  picks[i] = false
  while #picks > 0 and not picks[#picks] do picks[#picks] = nil end
  d.picks, d.sugg, d.lock = picks, nil, nil
  plog("UNPICK", i); Path.reason = "unpick"
end
function Path.Reset()
  local d = db()
  plog("RESET"); Path.reason = "reset"
  d.picks, d.sugg, d.segs, d.total, d.lock = {}, nil, nil, nil, nil
  local g = RouteScoutDB.guides and RouteScoutDB.guides[UnitName("player") or "?"]
  if g then g.index, g.hold = 1, nil end
end
function Path.Picks() return db().picks end
function Path.Segments() return db().segs or {} end
function Path.Total() return db().total end
-- Rested XP adds the same bonus whatever you kill, so it never changes the plan, only shortens it:
-- the pool is used up as kills give double XP, i.e. about half the pool comes back as extra XP.
function Path.RestedCredit()
  local t = db().total
  local pool = (GetXPExhaustion and GetXPExhaustion()) or 0
  if not t or pool <= 0 or not P or not P.XPToSixty then return 0 end
  local need = P.XPToSixty(UnitLevel("player"), UnitXP("player"))
  if not need or need <= 0 then return 0 end
  return t * math.min(pool / 2, need) / need
end
function Path.Busy() return busy end

---------------------------------------------------------------------------
-- Guide steps for the path: for each section, a step to get there (walk or fly), then the
-- section's own steps keeping only the quests planned for that visit.
---------------------------------------------------------------------------
local SHOW_SEGMENTS = 6

local function worldOf(map, x, y)
  if not (C_Map and C_Map.GetWorldPosFromMapPos and CreateVector2D and map and x) then return nil end
  local ok, cont, v = pcall(C_Map.GetWorldPosFromMapPos, map, CreateVector2D(x / 100, y / 100))
  if not ok or not v then return nil end
  local wx, wy = v:GetXY()
  return cont, wx, wy
end

-- Yards from (map, x, y) to the nearest of a section's planned stops (nil if we can't tell).
local function nearestStop(map, x, y, pts)
  local c, ax, ay = worldOf(map, x, y)
  if not c then return nil end
  local best
  for _, p in ipairs(pts) do
    if p[1] == c then
      local d = math.sqrt((p[2] - ax) ^ 2 + (p[3] - ay) ^ 2)
      if not best or d < best then best = d end
    end
  end
  return best
end

local function npcFrom(text)
  -- the NPC comes after the quest name's closing quote (quest names can contain " to ")
  if not text then return nil end
  return text:match("' to (.+)$") or text:match("' from (.+)$") or text:match(".* to (.+)$")
end

function Path.Route()
  local W, S = _G.RouteScoutWorld, _G.RouteScoutSections
  P = RS.Planner
  if not W or not S or not P or not P.Ready() then return nil end
  local d = db()
  if not d.segs or #d.segs == 0 then return nil end
  local steps, turnins = {}, {}
  -- Every turn-in we know, so "Also turn in now" works for anything in your log you walk past.
  for _, sec in pairs(S) do
    for _, st in ipairs(sec) do
      for _, a in ipairs(st.actions) do
        if a.k == "turnin" and a.q and a.q > 0 and not turnins[a.q] then
          turnins[a.q] = { map = a.map, x = a.x, y = a.y, npc = npcFrom(a.text) or "", quest = a.quest }
        end
      end
    end
  end
  local okLog, log = pcall(RS.ReadQuestLog)
  log = okLog and log or {}
  local ready = {}
  for q, e in pairs(log) do
    local all = e.done
    if not all and e.obj and #e.obj > 0 then
      all = true
      for _, o in ipairs(e.obj) do if o[3] ~= 1 then all = false break end end
    end
    if all then ready[q] = true end
  end
  local readyAll = {}
  for q in pairs(ready) do readyAll[q] = true end
  -- turn-in places for finished quests the planned sections don't cover (old zones, cities)
  do
    local W0 = _G.RouteScoutWorld
    for q in pairs(ready) do
      local p = not turnins[q] and W0 and W0.ti and W0.ti[q]
      if p then turnins[q] = { map = p[1], x = p[2], y = p[3], npc = p[4] or "", quest = (W0.names and W0.names[q]) or (log[q] and log[q].title) or "?" } end
    end
  end
  -- Everything the whole path plans to do, and the XP/hour it plans to earn: a detour for a quest
  -- has to beat that.
  local planned = {}
  for _, sg in ipairs(d.segs) do for _, q in ipairs(sg.qs or {}) do planned[q] = true end end
  local rate = 0
  if d.total and d.total > 0 then
    rate = P.XPToSixty(UnitLevel("player"), UnitXP("player")) / d.total * 3600
  end
  local function value(q, Lnow)
    -- needed for a follow-up the path does: always worth it
    for _, k in ipairs(P.FollowUps(q)) do if planned[k] then return math.huge end end
    return P.QuestXP(q, Lnow) or 0
  end
  local t = 0
  local info = Path.lastState
  local posKey = info and info.pos
  local fps = {}
  for k in pairs(info and info.fps or {}) do fps[k] = true end
  local L = info and info.L or UnitLevel("player")
  -- Your hearthstone (where it's set, when it's ready) and where you are, for trips across zones.
  local hearth = RS.Travel and RS.Travel.HearthState()
  local me
  do
    local map = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
    local pm = map and C_Map.GetPlayerMapPosition and C_Map.GetPlayerMapPosition(map, "player")
    if pm and RS.Solve then local px, py = pm:GetXY(); me = RS.Solve.World(map, px * 100, py * 100) end
  end
  local prevEnd, prevZone, trainPlanned
  local townN = 0
  -- Quests coming up that need bought items (crafted goods from the auction house, or a bank alt).
  local function needsFor(q)
    local list = P.BuyItems and P.BuyItems(q)
    if not list or (C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted and C_QuestLog.IsQuestFlaggedCompleted(q)) then return nil end
    local out = {}
    for _, it in ipairs(list) do
      local have = GetItemCount and GetItemCount(it[1]) or 0
      if it[3] == "a" and (have or 0) < it[2] then out[#out + 1] = string.format("%d %s", it[2] - (have or 0), it[1]) end
    end
    return #out > 0 and out or nil
  end
  -- In a town with an auction house right now: list what's coming up (next few sections).
  do
    local map = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
    local sub = GetSubZoneText and GetSubZoneText() or ""
    local AH = { [1454] = true, [1458] = true, [1456] = true, [1453] = true, [1455] = true, [1457] = true }
    if (map and AH[map]) or sub == "Booty Bay" or sub == "Gadgetzan" or sub == "Everlook" then
      local lines, n = {}, 0
      for _, sg in ipairs(d.segs) do
        n = n + 1; if n > SHOW_SEGMENTS + 2 then break end
        for _, q in ipairs(sg.qs or {}) do
          local need = needsFor(q)
          if need then lines[#lines + 1] = string.format("'%s' needs %s", P.QuestName and P.QuestName(q) or q, table.concat(need, ", ")) end
        end
      end
      if #lines > 0 then
        steps[#steps + 1] = { map = map, zone = "Auction house", t = 0, level = L, actions = { { k = "note", q = 0, quest = "",
          text = "Auction house here - coming up: " .. table.concat(lines, "; ") .. ". Check prices before you move on." } } }
      end
    end
  end
  -- Finished quests that turn in somewhere none of the next sections go (a city, an old zone):
  -- price the trip from here (walk, fly or hearth back) and fit them into the section you're
  -- starting, if they're worth it. The section's own ordering decides when.
  local away, awayNotes = {}, {}
  do
    local maps = {}
    local n = 0
    for _, sg in ipairs(d.segs) do
      local cc = sg.id ~= "grind" and P.Chunk(sg.id)
      if cc then maps[cc.eu[1]] = true; n = n + 1; if n >= SHOW_SEGMENTS then break end end
    end
    for q in pairs(ready) do
      local ti = turnins[q]
      -- (in a town: left for the town stop on the way to the next zone, when there is one)
      local inTown = false
      if ti and RS.Travel and #d.segs > 1 then inTown = RS.Travel.NearestInn(RS.Solve.World(ti.map, ti.x, ti.y), 500) ~= nil end
      if ti and not inTown and not maps[ti.map] and me and RS.Travel then
        local w = RS.Solve.World(ti.map, ti.x, ti.y)
        if w and w[1] == me[1] then
          local ctx = { L = L, fps = fps, hearth = hearth, t = math.huge }
          local trip = RS.Travel.Time(me, w, { L = L, fps = fps }) + RS.Travel.Time(w, me, ctx) + 30
          local v = value(q, L)
          if v == math.huge or (rate > 0 and v / trip * 3600 >= rate) then
            away[#away + 1] = { k = "turnin", q = q, quest = ti.quest, text = string.format("Turn in '%s'%s (already done)", ti.quest or "?", ti.npc ~= "" and (" to " .. ti.npc) or ""),
              map = ti.map, x = ti.x, y = ti.y }
          else
            local zn = C_Map and C_Map.GetMapInfo and (C_Map.GetMapInfo(ti.map) or {}).name or "another zone"
            awayNotes[#awayNotes + 1] = { k = "note", q = 0, quest = "", text = string.format("Not worth the trip: '%s' turns in at %s (~%d min there and back for %d XP). Hand it in if you're there anyway.",
              ti.quest or "?", zn, math.floor(trip / 60 + .5), v) }
          end
          ready[q] = nil
        end
      end
    end
  end
  local shown = 0
  -- A dungeon later on the route: its quests that start in a zone part you do before it are
  -- picked up there (on the way), not on a separate trip.
  local dgAheads, preDone = {}, {}
  for i, sg in ipairs(d.segs) do
    local c = P.Chunk(sg.id)
    if c and c.dungeon and i > 1 then
      local qs = {}
      for _, q in ipairs(sg.qs or {}) do qs[q] = true end
      dgAheads[#dgAheads + 1] = { idx = i, d = c.d, qs = qs, name = c.d.name }
    end
  end
  for segIdx, seg in ipairs(d.segs) do
    if shown >= SHOW_SEGMENTS then break end
    if seg.id == "grind" then
      steps[#steps + 1] = { zone = "Anywhere", t = t, level = seg.L0, actions = {
        { k = "note", q = 0, quest = "", text = string.format("Grind ~%d min: kill mobs around your level until %d (%s)", math.floor((seg.min or 0) + 0.5), seg.L1,
          ((seg.min or 0) <= 20) and "a short top-up that opens up the next quests" or "nothing left to quest at your level") } } }
    else
      local c = P.Chunk(seg.id)
      local sec = S[seg.id]
      if c and c.dungeon then
        -- A dungeon: pick its quests up (on the way), run it, hand them in. Built as a little
        -- section so the same ordering (and travel) applies.
        local d = c.d
        local acts = {}
        local qset = {}
        for _, q in ipairs(seg.qs or {}) do qset[q] = true end
        local okLog, log0 = pcall(RS.ReadQuestLog)
        log0 = okLog and log0 or {}
        -- one stop for the run (all its quests), after every pick-up; each turn-in after the run
        local runQ, all, names = nil, {}, {}
        for _, q in ipairs(d.q) do if qset[q.q] then runQ = runQ or q.q; all[#all + 1] = q.q; names[#names + 1] = "'" .. (P.QuestName(q.q) or "?") .. "'" end end
        for _, q in ipairs(d.q) do
          if qset[q.q] then
            local nm = P.QuestName(q.q) or "?"
            if q.pick and not log0[q.q] and not preDone[q.q] then
              acts[#acts + 1] = { map = q.pick[1], x = q.pick[2], y = q.pick[3], actions = { { k = "pickup", q = q.q, quest = nm, before = runQ,
                text = string.format("Pick up '%s' (dungeon quest: %s)", nm, d.name), map = q.pick[1], x = q.pick[2], y = q.pick[3] } } }
            end
            if q.turn then
              acts[#acts + 1] = { map = q.turn[1], x = q.turn[2], y = q.turn[3], actions = { { k = "turnin", q = q.q, quest = nm, after = runQ,
                text = string.format("Turn in '%s'", nm), map = q.turn[1], x = q.turn[2], y = q.turn[3] } } }
            end
          end
        end
        do
          local _, _, bossL = P.DungeonWindow(d)
          local over = (seg.L0 or 0) - bossL
          local solo = over >= 5
          local mins = solo and (over >= 10 and 25 or 40) or 90
          local boss = d.boss and d.boss.name
          local tier, ldone = RS.Legacy and RS.Legacy.Needs and RS.Legacy.Needs(d.name)
          local why = {}
          if #names > 0 then why[#why + 1] = "for " .. table.concat(names, ", ") end
          if boss then why[#why + 1] = "final boss: " .. boss .. ((tier and not ldone) and " (needed for Legacy)" or "") end
          acts[#acts + 1] = { map = d.e[1], x = d.e[2], y = d.e[3], actions = { { k = "dungeon", q = runQ or 0, qs = all, quest = d.name, work = mins * 60,
            dgid = c.id, boss = boss,
            text = string.format("Run %s (%s) %s", d.name, solo and string.format("solo, ~%d min: you're %d levels over", mins, over) or "~90 min incl. finding a group",
              table.concat(why, "; ")), map = d.e[1], x = d.e[2], y = d.e[3] } } }
        end
        shown = shown + 1
        local first = #steps + 1
        local from = (shown == 1 and me) or prevEnd
        local solved = RS.Solve and RS.Solve.Section(acts, qset, { log = log0, L = seg.L0, start = from or RS.Solve.World(d.e[1], d.e[2], d.e[3]),
          pre = function() return nil end, travel = RS.Travel and function(a, b, h) return RS.Travel.Time(a, b, { L = seg.L0, fps = fps, hearth = h, t = h and math.huge or 0 }) end,
          done = function(q) return doneQ and doneQ(q) end, quick = shown > 2 })
        steps[#steps + 1] = { map = d.e[1], zone = c.label, x = d.e[2], y = d.e[3], t = t, level = seg.L0, segment = seg.id, actions = {
          { k = "note", q = 0, quest = "", text = string.format("Dungeon: %s - %d quests, ~%d min with travel (%s). Look for a group while you collect the quests.",
            d.name, #(seg.qs or {}), math.floor((seg.min or 0) + .5), seg.pick and "your pick" or "the planner rates it worth it for you") } } }
        for _, st in ipairs(solved or acts) do
          st.zone, st.t, st.level, st.segment = c.label, t + (st.dt or 0), seg.L0, seg.id
          -- the run itself takes the run's time: the solver reads "~90 min" from the text
          steps[#steps + 1] = st
        end
        t = t + (seg.min or 0) * 60
        prevEnd = RS.Solve and RS.Solve.World(d.e[1], d.e[2], d.e[3])
        posKey = seg.id
        L = seg.L1
      elseif c and sec then
        shown = shown + 1
        local want = {}
        for _, q in ipairs(seg.qs or {}) do want[q] = true end
        -- getting there
        local acts = {}
        local hereNow = shown == 1 and C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player") == c.eu[1]
        -- A town on the way (or a short detour): stop for everything you can do there - finished
        -- quests to hand in, your class trainer - before heading on.
        if not hereNow and RS.Travel and RS.Solve and (prevZone == nil or prevZone ~= c.z) then
          local from = (shown == 1 and me) or prevEnd
          local dest = RS.Solve.World(c.eu[1], c.eu[2], c.eu[3])
          local W0 = _G.RouteScoutWorld
          if from and dest and W0 and W0.inns then
            local base = RS.Travel.Time(from, dest, { L = seg.L0, fps = fps })
            local cls = UnitClass and select(2, UnitClass("player"))
            local tl = RS.TrainedLevel and RS.TrainedLevel()
            local lvl = UnitLevel("player") or seg.L0
            local function TT(a, b) return RS.Travel.Time(a, b, { L = seg.L0, fps = fps }) end
            local localRate = (Path.tree and Path.tree[1] and Path.tree[1].o.rate * 3600) or rate
            -- 1) every town on the way (or a short detour) with finished quests to hand in
            local cands = {}
            for _, inn in ipairs(W0.inns) do
              local tw = RS.Solve.World(inn.ui, inn.x, inn.y)
              if tw and (tw[1] == from[1] or tw[1] == dest[1]) then
                local function near(map, x, y)
                  local w = RS.Solve.World(map, x, y)
                  return w and w[1] == tw[1] and math.sqrt((w[2] - tw[2]) ^ 2 + (w[3] - tw[3]) ^ 2) <= 500
                end
                local list, xp = {}, 0
                for q in pairs(ready) do
                  local ti = turnins[q]
                  if ti and near(ti.map, ti.x, ti.y) then
                    local v = value(q, lvl)
                    xp = xp + (v == math.huge and 2000 or v)
                    list[#list + 1] = { k = "turnin", q = q, quest = ti.quest, map = ti.map, x = ti.x, y = ti.y,
                      text = string.format("Turn in '%s'%s (already done)", ti.quest or "?", ti.npc ~= "" and (" to " .. ti.npc) or "") }
                  end
                end
                local tr
                if tl and lvl - tl >= 2 and cls and W0.trainers and W0.trainers[cls] and not trainPlanned then
                  for _, x in ipairs(W0.trainers[cls]) do if near(x.ui, x.x, x.y) then tr = x break end end
                end
                local detour = math.max(0, TT(from, tw) + TT(tw, dest) - base)
                cands[#cands + 1] = { inn = inn, tw = tw, list = list, xp = xp, tr = tr, detour = detour }
              end
            end
            local stops = {}
            for _, cd in ipairs(cands) do
              if #cd.list > 0 then
                local dt = cd.detour + 30 * #cd.list
                if dt <= 180 or (localRate > 0 and cd.xp / math.max(dt, 1) * 3600 >= localRate) then cd.stop = true; stops[#stops + 1] = cd end
              end
            end
            -- 2) training: the trainer that adds the least to that route (a town you're stopping in
            -- anyway costs only the visit), if it's worth it (~5 min of questing at 2-3 levels
            -- behind, ~15 min at 4-5, always at 6+)
            local tbest, tcost, tnear
            for _, cd in ipairs(cands) do
              if cd.tr then
                local cost = cd.stop and 30 or (cd.detour + 30)
                local near = TT(from, cd.tw)   -- ties: the one you reach first
                if not tcost or cost < tcost or (cost == tcost and near < tnear) then tbest, tcost, tnear = cd, cost, near end
              end
            end
            if tbest then
              local behind = lvl - tl
              local tv = behind >= 6 and math.huge or (localRate * (behind >= 4 and 900 or 300) / 3600)
              if tbest.stop or tcost <= 180 or tv == math.huge or (localRate > 0 and tv / math.max(tcost, 1) * 3600 >= localRate) then
                tbest.list[#tbest.list + 1] = { k = "train", q = 0, quest = "", trainedFor = lvl, map = tbest.tr.ui, x = tbest.tr.x, y = tbest.tr.y,
                  text = string.format("Train with %s (you last trained at level %d)", tbest.tr.name, tl) }
                tbest.train = tbest.tr
                trainPlanned = true
                if not tbest.stop then tbest.stop = true; stops[#stops + 1] = tbest end
              end
            end
            if RS.debugTown then for _, cd in ipairs(cands) do if cd.stop then print("TOWN", cd.inn.name, #cd.list, cd.xp, cd.train and "train" or "", math.floor(cd.detour)) end end end
            -- 3) visit them in travel order: the town you're standing in first, then the nearest next
            local cur = from
            while #stops > 0 do
              local bi, bt
              for i, cd in ipairs(stops) do local tt = TT(cur, cd.tw) if not bt or tt < bt then bi, bt = i, tt end end
              local best = table.remove(stops, bi)
              local zn = townName(best.inn)
              for _, a in ipairs(best.list) do if a.q and a.q > 0 then ready[a.q] = nil end end
              local town = RS.Solve.Section({}, {}, { extra = best.list, log = {}, L = seg.L0, start = cur, finish = dest, pre = function() return nil end,
                travel = function(a, b, h) return RS.Travel.Time(a, b, { L = seg.L0, fps = fps, hearth = h, t = h and math.huge or 0 }) end,
                done = function() return false end })
              local what = {}
              if best.train then what[#what + 1] = "train" end
              if #best.list > (best.train and 1 or 0) then what[#what + 1] = "hand in finished quests" end
              local here = bt < 20
              townN = townN + 1
              steps[#steps + 1] = { townNote = townN, map = best.inn.ui, zone = zn, x = best.inn.x, y = best.inn.y, t = t, level = seg.L0, segment = seg.id, actions = {
                { k = "note", q = 0, quest = "", text = here and string.format("Before heading to %s, while you're in %s: %s", c.label or c.name, zn, table.concat(what, " and "))
                  or string.format("On the way to %s: stop in %s (~%d min) - %s", c.label or c.name, zn, math.floor((best.detour + 30 * #best.list) / 60 + .5), table.concat(what, " and ")) } } }
              for _, st in ipairs(town or {}) do st.townStop = townN; st.zone = zn; st.t = t; st.level = seg.L0; st.segment = seg.id; steps[#steps + 1] = st end
              cur = best.tw
            end
            if cur ~= from then prevEnd = cur end
          end
        end
        -- hearthing there beats flying/walking? (only when it's off cooldown by the time you leave)
        local viaHearth = false
        if not hereNow and hearth and hearth.w and RS.Travel and t >= (hearth.readyAt or 0) then
          local from = (shown == 1 and me) or prevEnd
          local dest = RS.Solve.World(c.eu[1], c.eu[2], c.eu[3])
          if from and dest then
            local plain = RS.Travel.Time(from, dest, { L = seg.L0, fps = fps })
            local hs, how = RS.Travel.Time(from, dest, { L = seg.L0, fps = fps, hearth = hearth, t = math.huge })
            if how and how.mode == "hearth" and hs < plain - 60 then
              viaHearth = true
              acts[#acts + 1] = { k = "hearth", q = 0, quest = "", map = hearth.inn.ui, x = hearth.inn.x, y = hearth.inn.y,
                text = string.format("Use your Hearthstone (to %s) - quicker than %s", hearth.inn.inn or hearth.inn.name or "your inn", "the trip by road or flight") }
              hearth.readyAt = t + (hearth.cd or 3600)
            end
          end
        end
        if posKey and not hereNow and not viaHearth then
          local how = P.TravelHow(posKey, L, fps, c)
          if how then
            acts[#acts + 1] = { k = "fly", q = 0, quest = "", text = string.format("Fly from %s to %s", how.from.name, how.to.name),
              map = how.from.ui, x = how.from.x, y = how.from.y, lmap = how.to.ui, lx = how.to.x, ly = how.to.y }
          end
        end
        local eu = c.eu
        if not hereNow then acts[#acts + 1] = { k = "goto", q = 0, quest = "", text = string.format("Head to %s (%s)", c.label or c.name, seg.pick and "your pick" or "suggested"),
          map = eu[1], x = eu[2], y = eu[3] } end
        if #acts == 0 then acts[1] = { k = "note", q = 0, quest = "", text = string.format("You're in %s: start here.", c.label or c.name) } end
        steps[#steps + 1] = { map = eu[1], zone = c.label or c.name, x = eu[2], y = eu[3], t = t, level = seg.L0, actions = acts, segment = seg.id }
        local arriveIdx = #steps
        -- Where this section's planned work happens (for "is it on the way?").
        local pts = {}
        for _, st in ipairs(sec) do
          for _, a in ipairs(st.actions) do
            if want[a.q] and a.map then local cc, wx, wy = worldOf(a.map, a.x, a.y); if cc then pts[#pts + 1] = { cc, wx, wy } end end
          end
        end
        local speed = seg.L0 < 40 and 6.8 or 10.7
        -- Finished quests in your log that turn in in this zone: hand them in if it's on the way or
        -- pays for the trip; otherwise just say so (abandon to free the slot if you need it).
        -- quests here that need bought items: say so on arrival (a bank alt can mail them to the inn's mailbox)
        do
          local inn = RS.Travel and RS.Travel.NearestInn(RS.Solve.World(eu[1], eu[2], eu[3]), 2500)
          for q in pairs(want) do
            local need = needsFor(q)
            if need then
              acts[#acts + 1] = { k = "note", q = 0, quest = "", text = string.format("'%s' needs %s (auction house or a bank alt)%s.",
                P.QuestName and P.QuestName(q) or q, table.concat(need, ", "), inn and (": there's a mailbox by " .. inn.name) or "") }
            end
          end
        end
        local here = {}
        if shown == 1 then
          for _, a in ipairs(away) do here[#here + 1] = a end; away = {}
          for _, a in ipairs(awayNotes) do acts[#acts + 1] = a end; awayNotes = {}
        end
        for q in pairs(ready) do
          local ti = turnins[q]
          if ti and ti.map == eu[1] then
            local dist = nearestStop(ti.map, ti.x, ti.y, pts)
            local v = value(q, seg.L0)
            local detour = dist and (2 * dist * 1.2 / speed + 20) or nil
            local worth = (dist and dist <= 150) or v == math.huge or (detour and rate > 0 and v / detour * 3600 >= rate)
            ready[q] = nil
            if worth then
              here[#here + 1] = { k = "turnin", q = q, quest = ti.quest, text = string.format("Turn in '%s'%s (already done)", ti.quest or "?", ti.npc ~= "" and (" to " .. ti.npc) or ""),
                map = ti.map, x = ti.x, y = ti.y }
            else
              acts[#acts + 1] = { k = "note", q = 0, quest = "", text = string.format("Not worth the trip: '%s' (%d XP, ~%d min away). Abandon it to free the slot if you need one.",
                ti.quest or "?", v, math.floor((detour or 0) / 60 + .5)) }
            end
          end
        end
        -- Item-started quests: watch for the drop while you're here; suggest a few extra kills only
        -- when the quest is worth more than the time.
        local doneQ = C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted
        for _, w in ipairs(c.watch or {}) do
          if not log[w.q] and not (doneQ and doneQ(w.q)) and w.req <= seg.L1 + 1 and w.ql >= seg.L0 - 5 then
            local mobs = table.concat(w.mobs, ", ")
            acts[#acts + 1] = { k = "note", q = 0, quest = "", text = string.format("Keep an eye out: %s can drop from %s (~%d%% each). If it drops, accept '%s' and the plan adds it.",
              w.item, mobs, math.floor(w.rate * 100 + .5), w.quest) }
            local tkill = 20 + math.max(0, seg.L0 - 14) * 0.43
            -- one extra kill: the mob's own XP plus the chance of the quest, against its time
            local xpK = (45 + 5 * seg.L0) + w.rate * ((P.QuestXP(w.q, seg.L0) or w.base) + (w.fxp or 0) * 0.5)
            local tK = tkill + w.rate * (w.t or 300)
            if rate > 0 and xpK / tK * 3600 >= rate then
              acts[#acts + 1] = { k = "note", q = 0, quest = "", text = string.format("Worth a few extra kills of %s while you're here for %s. Stop once the rest of the area is done.", w.mobs[1], w.item) }
            end
          end
        end
        -- Quests you're carrying from this section that the plan isn't doing (too hard, too slow).
        for q in pairs(log) do
          if not want[q] and not ready[q] and P.QuestChunk(q) == seg.id then
            acts[#acts + 1] = { k = "note", q = 0, quest = "", text = string.format("Not in the plan: '%s' (not worth it at your level). Abandon it if you need the space.", RS.Planner.QuestName(q) or ("quest " .. q)) }
          end
        end
        -- where you go after this zone part (so its route ends that way)
        local nextEntry
        do
          local si
          for k2, sg2 in ipairs(d.segs) do if sg2 == seg then si = k2 end end
          local nseg = si and d.segs[si + 1]
          local nc = nseg and nseg.id ~= "grind" and P.Chunk(nseg.id)
          if nc and nc.z ~= c.z and RS.Solve then nextEntry = RS.Solve.World(nc.eu[1], nc.eu[2], nc.eu[3]) end
        end
        -- Flight paths: picked up only if a later trip on this path would fly from or to it and that
        -- saves more than stopping for it; then it's a stop in the route, where you pass it anyway.
        local fpSteps = {}
        for _, f in ipairs(P.FlightPathsInZone(c.z)) do
          if not fps[f] then
            local fp = P.FlightMaster(f)
            local dist = fp and nearestStop(fp.ui, fp.x, fp.y, pts)
            if dist then
              local detour = math.max(20, 2 * math.max(0, dist - 200) * 1.2 / speed + 20)
              local saved, pk, LL = 0, seg.id, seg.L1
              local with = {}
              for k2 in pairs(fps) do with[k2] = true end
              with[f] = true
              for _, later in ipairs(d.segs) do
                local lc = later ~= seg and later.id ~= "grind" and P.Chunk(later.id)
                if lc and later.L0 >= seg.L1 then
                  local _, t0 = P.TravelHow(pk, LL, fps, lc)
                  local _, t1 = P.TravelHow(pk, LL, with, lc)
                  if t0 and t1 then saved = saved + math.max(0, t0 - t1) end
                  pk, LL = later.id, later.L1
                end
              end
              if saved > detour then fps[f] = true; fpSteps[#fpSteps + 1] = f end
            end
          end
        end
        for _, f in ipairs(fpSteps) do
          local fp = P.FlightMaster(f)
          if fp then
            here[#here + 1] = { k = "fp", q = 0, quest = "", node = f, text = string.format("Get the %s flight path (talk to the flight master)", fp.name), map = fp.ui, x = fp.x, y = fp.y }
          end
        end
        for _, dgAhead in ipairs(dgAheads) do if segIdx < dgAhead.idx then
          local okL, lg = pcall(RS.ReadQuestLog)
          lg = okL and lg or {}
          for _, q in ipairs(dgAhead.d.q) do
            if dgAhead.qs[q.q] and q.pick and not preDone[q.q] and not lg[q.q] and q.pick[1] == eu[1] then
              preDone[q.q] = true
              here[#here + 1] = { k = "pickup", q = q.q, quest = P.QuestName(q.q) or "?", map = q.pick[1], x = q.pick[2], y = q.pick[3],
                text = string.format("Pick up '%s' (for %s, later)", P.QuestName(q.q) or "?", dgAhead.name) }
            end
          end
        end end
        -- the section itself: ordered live for where you are and what you've done/are carrying
        local start
        if shown == 1 and hereNow and C_Map and C_Map.GetPlayerMapPosition then
          local pm = C_Map.GetPlayerMapPosition(eu[1], "player")
          if pm then local px, py = pm:GetXY(); start = RS.Solve and RS.Solve.World(eu[1], px * 100, py * 100) end
        end
        start = start or (RS.Solve and RS.Solve.World(eu[1], eu[2], eu[3]))
        for _, st in ipairs(sec) do
          for _, a in ipairs(st.actions) do
            if a.q == 0 then acts[#acts + 1] = a end
          end
        end
        -- The section you're in keeps its order once started; it only changes when a new order
        -- saves real time (or you ask for one).
        local lockIt = shown == 1 and hereNow
        local lk = d.lock
        local keep = lockIt and lk and lk.seg == seg.id and lk.keys or nil
        local now = GetTime and GetTime() or 0
        local solved, _, _, info
        if RS.Solve then
          local segL = seg.L0
          local function travelFn(a, b, h)
            return RS.Travel.Time(a, b, { L = segL, fps = fps, hearth = h, t = h and math.huge or 0 })
          end
          local function solveWith(h)
            return RS.Solve.Section(sec, want, {
              log = log, L = seg.L0, start = start, extra = here, pre = P.Prereqs,
              keep = keep, force = keep and lk.force, hold = keep and lk.sw and now - lk.sw < 60,
              here = shown == 1 and hereNow and start or nil,
              travel = RS.Travel and travelFn or nil, hearth = h, quick = shown > 2, finish = nextEntry,
              done = function(q) return doneQ and doneQ(q) end })
          end
          local hs
          if hearth and hearth.w then
            hs = { w = hearth.w, inn = hearth.inn, cd = hearth.cd, readyAt = math.max(0, (hearth.readyAt or 0) - t) }
          end
          local cost
          solved, _, cost, info = solveWith(hs)
          -- Would setting your hearth at this section's inn save time (a trip out and a hearth back)?
          if RS.Travel and solved and cost then
            local crossing = false
            for _, st in ipairs(solved) do if st.map and st.map ~= eu[1] then crossing = true break end end
            local inn = crossing and RS.Travel.NearestInn(RS.Solve.World(eu[1], eu[2], eu[3]), 1500)
            if inn and inn.ui == eu[1] and not (hs and hs.inn and hs.inn.ui == inn.ui and hs.inn.x == inn.x) then
              local altH = { w = RS.Solve.World(inn.ui, inn.x, inn.y), inn = { ui = inn.ui, x = inn.x, y = inn.y, inn = inn.name, name = inn.name },
                cd = hs and hs.cd or 3600, readyAt = hs and hs.readyAt or 0 }
              local walkIn = RS.Travel.Time(start, altH.w, { L = seg.L0 }) + 20
              local s2, _, c2, i2 = solveWith(altH)
              if s2 and c2 and c2 + walkIn < cost - 120 then
                solved, info, hs = s2, i2, altH
                table.insert(solved, 1, { map = inn.ui, x = inn.x, y = inn.y, dt = 0, actions = { { k = "sethearth", q = 0, quest = "", inn = inn.name,
                  map = inn.ui, x = inn.x, y = inn.y, text = string.format("Set your hearth with %s: you'll hearth back here (saves ~%d min)", inn.name, math.floor((cost - c2 - walkIn) / 60 + .5)) } } })
                if hearth then hearth.inn, hearth.w = altH.inn, altH.w
                else hearth = { inn = altH.inn, w = altH.w, cd = altH.cd, readyAt = altH.readyAt } end
              end
            end
          end
          for _, st in ipairs(solved or {}) do
            for _, a in ipairs(st.actions) do if a.k == "hearth" and hearth then hearth.readyAt = t + (st.dt or 0) + (hearth.cd or 3600) end end
          end
        end
        if lockIt and info then
          if not keep then
            d.lock = { seg = seg.id, keys = info.keys, v = (lk and lk.v or 0) + 1 }
          else
            lk.keys, lk.force = info.keys, nil
            if info.switched then
              lk.v, lk.sw = (lk.v or 0) + 1, now
              local f = info.first
              local msg = info.saved and string.format("Re-ordered %s: starting with %s saves ~%d min.", c.label or c.name,
                f and f.quest and f.quest ~= "" and ("'" .. f.quest .. "'") or "what's nearest", math.floor(info.saved / 60 + .5))
                or string.format("Re-ordered %s from where you are.", c.label or c.name)
              plog("REORDER", seg.id, math.floor(info.saved or 0))
              if RS.Say then RS.Say(msg) end
              if solved and solved[1] then table.insert(solved[1].actions, 1, { k = "note", q = 0, quest = "", text = msg }) end
            end
          end
        end
        if solved and #solved > 0 then
          for _, st in ipairs(solved) do
            st.zone, st.t, st.level, st.segment = c.label or c.name, t + (st.dt or 0), seg.L0, seg.id
            steps[#steps + 1] = st
          end
        else
          if #here > 0 then
            steps[#steps + 1] = { map = eu[1], zone = c.label or c.name, x = here[1].x, y = here[1].y, t = t, level = seg.L0, actions = here, segment = seg.id }
          end
          for _, st in ipairs(sec) do
            local keep = {}
            for _, a in ipairs(st.actions) do
              if a.q and a.q > 0 and want[a.q] then keep[#keep + 1] = a end
            end
            if #keep > 0 then
              steps[#steps + 1] = { map = st.map, zone = st.zoneName, x = st.x, y = st.y, t = t + (st.t or 0), level = seg.L0, actions = keep, segment = seg.id }
            end
          end
        end
        t = t + (seg.min or 0) * 60
        prevEnd = RS.Solve and c.xu and RS.Solve.World(c.xu[1], c.xu[2], c.xu[3])
        prevZone = c.z
        posKey = seg.id
        L = seg.L1
      end
    end
  end
  local trainBanner
  -- Finished quests whose turn-in is right where you're standing (~200 yards, a few seconds away): hand them in
  -- first, whatever their level; it's free XP.
  if me then
    local acts = {}
    for q in pairs(readyAll) do
      local ti = turnins[q]
      local w = ti and RS.Solve.World(ti.map, ti.x, ti.y)
      if w and w[1] == me[1] and math.sqrt((w[2] - me[2]) ^ 2 + (w[3] - me[3]) ^ 2) <= 200 then
        acts[#acts + 1] = { k = "turnin", q = q, quest = ti.quest, map = ti.map, x = ti.x, y = ti.y,
          text = string.format("Turn in '%s'%s (already done, right here)", ti.quest or "?", (ti.npc or "") ~= "" and (" to " .. ti.npc) or "") }
      end
    end
    if #acts > 0 then
      table.sort(acts, function(a, b) return a.q < b.q end)
      local f = steps[1]
      table.insert(steps, 1, { map = acts[1].map, x = acts[1].x, y = acts[1].y, zone = f and f.zone or "", t = 0,
        level = f and f.level or UnitLevel("player"), segment = f and f.segment, actions = acts, freeHandIn = true })
    end
  end
  -- Each quest is handed in once: at a town stop if one is planned for it (those are in travel
  -- order), otherwise the first time it comes up in the route.
  do
    local seen, out = {}, {}
    local atTown = {}
    for _, st in ipairs(steps) do
      if st.townStop then for _, a in ipairs(st.actions or {}) do if a.k == "turnin" and a.q then atTown[a.q] = true end end end
    end
    for _, st in ipairs(steps) do
      if st.actions then
        local keep = {}
        for _, a in ipairs(st.actions) do
          if a.k == "turnin" and a.q and a.q > 0 then
            if not seen[a.q] and (st.townStop or st.freeHandIn or not atTown[a.q]) then seen[a.q] = true; keep[#keep + 1] = a end
          else keep[#keep + 1] = a end
        end
        st.actions = keep
      end
      if not st.actions or #st.actions > 0 then out[#out + 1] = st end
    end
    -- a town stop whose hand-ins all happen earlier anyway isn't a stop any more
    local live = {}
    for _, st in ipairs(out) do if st.townStop then live[st.townStop] = true end end
    steps = {}
    for _, st in ipairs(out) do if not (st.townNote and not live[st.townNote]) then steps[#steps + 1] = st end end
  end
-- Long legs between steps: say how (a flight, or the boat/zeppelin on the way), unless the
  -- step already starts with travel of its own.
  if RS.Travel and RS.Solve then
    local fpsT = fps
    local prev = me
    for _, st in ipairs(steps) do
      local first = st.actions and st.actions[1]
      local hasTravel = first and (first.k == "fly" or first.k == "hearth" or first.k == "goto" or first.k == "boat")
      local w = st.map and RS.Solve.World(st.map, st.x, st.y)
      if hasTravel then
        -- a travel step of its own: carry on from where it lands
        local land = first.lmap and RS.Solve.World(first.lmap, first.lx, first.ly)
        prev = land or w or prev
        w = nil
      elseif w and prev then
        local secs, how = RS.Travel.Time(prev, w, { L = st.level or UnitLevel("player"), fps = fpsT })
        if secs and secs > 150 and secs < math.huge and how then
          local a
          if how.mode == "fly" and how.from and how.to then
            a = { k = "fly", q = 0, quest = "", text = string.format("Fly from %s to %s", how.from.name, how.to.name),
              map = how.from.ui, x = how.from.x, y = how.from.y, lmap = how.to.ui, lx = how.to.x, ly = how.to.y }
          elseif how.mode == "walk" and how.via then
            local v = how.via
            a = { k = "boat", q = 0, quest = "", text = string.format("Take the %s: %s", v.method == "zeppelin" and "zeppelin" or (v.method == "ship" and "boat" or "crossing"),
              v.name or ""), map = v.from and v.from.ui, x = v.from and v.from.x, y = v.from and v.from.y,
              lmap = v.to and v.to.ui, lx = v.to and v.to.x, ly = v.to and v.to.y }
          end
          if a then table.insert(st.actions, 1, a) end
        end
      end
      if w then prev = w end
    end
  end
    -- Time to train? New spell ranks come every 2 levels. Train where the route passes one of your
  -- class trainers; if it doesn't soon, a detour when you're far enough behind to make it worth it
  -- (4+ levels: up to ~5 min; 6+ levels: whatever it takes).
  do
    local tl = RS.TrainedLevel and RS.TrainedLevel()
    local lvl = UnitLevel("player") or L
    local W = _G.RouteScoutWorld
    local cls = UnitClass and select(2, UnitClass("player"))
    local list = W and W.trainers and cls and W.trainers[cls]
    if tl and lvl - tl >= 2 and list and RS.Solve and not trainPlanned then
      local gap = lvl - tl
      local tw = {}
      for _, tr in ipairs(list) do tw[#tw + 1] = { tr = tr, w = RS.Solve.World(tr.ui, tr.x, tr.y) } end
      local function zoneName(ui) return (C_Map and C_Map.GetMapInfo and (C_Map.GetMapInfo(ui) or {}).name) or "town" end
      local function trainStep(tr, text)
        return { map = tr.ui, zone = zoneName(tr.ui), x = tr.x, y = tr.y, t = 0, level = lvl, actions = {
          { k = "train", q = 0, quest = "", trainedFor = lvl, map = tr.ui, x = tr.x, y = tr.y, text = text } } }
      end
      -- along the route: a step (or a flight's landing) within ~400 yards of a trainer
      local placed = false
      for i = 1, math.min(#steps, 80) do
        local st = steps[i]
        local pts = {}
        if st.map and st.x then pts[#pts + 1] = RS.Solve.World(st.map, st.x, st.y) end
        for _, a in ipairs(st.actions) do
          if a.k == "fly" and a.lmap then pts[#pts + 1] = RS.Solve.World(a.lmap, a.lx, a.ly) end
          if a.k == "hearth" and a.map and a.x then pts[#pts + 1] = RS.Solve.World(a.map, a.x, a.y) end
        end
        for _, p in ipairs(pts) do
          for _, x in ipairs(tw) do
            if p and x.w and p[1] == x.w[1] and math.sqrt((p[2] - x.w[2]) ^ 2 + (p[3] - x.w[3]) ^ 2) <= 400 then
              table.insert(steps, i + 1, trainStep(x.tr, string.format("Train with %s (%s) - you're passing by; you last trained at level %d", x.tr.name, zoneName(x.tr.ui), tl)))
              trainBanner = string.format("New spells are waiting: you'll train with %s (%s) on your way, at step %d.", x.tr.name, zoneName(x.tr.ui), i + 1)
              placed = true
              break
            end
          end
          if placed then break end
        end
        if placed then break end
      end
      if not placed and gap >= 4 and me and RS.Travel then
        local best, bt
        for _, x in ipairs(tw) do
          if x.w and x.w[1] == me[1] then
            local t = RS.Travel.Time(me, x.w, { L = lvl, fps = fps }) + RS.Travel.Time(x.w, me, { L = lvl, fps = fps, hearth = hearth, t = math.huge }) + 60
            if not bt or t < bt then best, bt = x.tr, t end
          end
        end
        if best and (gap >= 6 or bt <= 300) then
          table.insert(steps, 1, trainStep(best, string.format("Detour to train with %s (%s): ~%d min there and back - you're %d levels behind", best.name, zoneName(best.ui), math.floor(bt / 60 + .5), gap)))
        end
      end
    end
  end
  local _, class = UnitClass("player")
  local _, race = UnitRace("player")
  return { name = UnitName("player"), class = class, race = race, banner = trainBanner, generated = "path-" .. tostring(d.generated) .. "-" .. tostring(d.lock and d.lock.v or 0),
           note = "", steps = steps, turnins = turnins, fromPath = true }
end

-- When every quest planned for the section you're in is done, plan again for what's next.
-- A plan that hasn't finished after 3 minutes is stuck: let the next one start.
local function stuckWatch()
  if busy and Path.started and GetTime() - Path.started > 180 then
    plog("PLANSTUCK", string.format("%.0f", GetTime() - Path.started))
    busy = false
    Path.started = nil
    RS.Say("The planner took too long and was stopped. Press Refresh on the map to try again (and please send your log).")
  end
end

local function sectionWatch()
  local d = db()
  local sg = d.segs and d.segs[1]
  if not sg or sg.id == "grind" or busy or not sg.qs or #sg.qs == 0 then return end
  local isDone = C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted
  if not isDone then return end
  for _, q in ipairs(sg.qs) do if not isDone(q) then return end end
  if d.lastDone == sg.id then return end
  d.lastDone = sg.id
  plog("SECTION", sg.id)
  if d.want and d.want[sg.id] then
    d.want[sg.id] = nil
    local c = P.Chunk(sg.id)
    RS.Say("%s", ((c and c.d and c.d.name) or sg.id) .. " done: removed from your plan.")
  end
  Path.reason = "section done"
  Path.Recalc()
end

-- In the section you're in: every 15 s, if you've moved 100+ yards or your quest log changed,
-- check whether a different order now saves real time (the guide keeps the order otherwise).
local function orderWatch()
  local d = db()
  local lk = d.lock
  if not lk or busy or not RS.Guide or not RS.Solve then return end
  local sg = d.segs and d.segs[1]
  if not sg or sg.id ~= lk.seg then return end
  local c = P.Chunk(sg.id)
  if not c or not (C_Map and C_Map.GetBestMapForUnit and C_Map.GetPlayerMapPosition) then return end
  local map = C_Map.GetBestMapForUnit("player")
  if map ~= c.eu[1] then return end
  local pm = C_Map.GetPlayerMapPosition(map, "player")
  if not pm then return end
  local px, py = pm:GetXY()
  local w = RS.Solve.World(map, px * 100, py * 100)
  local okLog, log = pcall(RS.ReadQuestLog)
  local ids = {}
  for q in pairs(okLog and log or {}) do ids[#ids + 1] = q end
  table.sort(ids)
  local sig = table.concat(ids, ",")
  local moved = w and (not lk.pos or lk.pos[1] ~= w[1] or math.sqrt((lk.pos[2] - w[2]) ^ 2 + (lk.pos[3] - w[3]) ^ 2) >= 100)
  if moved or sig ~= lk.sig then
    lk.pos, lk.sig = w or lk.pos, sig
    pcall(RS.Guide.Reload)
  end
end

-- "Re-order from here": a fresh order for the rest of this section, no threshold.
function Path.Reorder()
  local d = db()
  if not d.lock then return RS.Say and RS.Say("Nothing to re-order: start a section first.") end
  d.lock.force = true
  if RS.Guide then pcall(RS.Guide.Reload) end
end

-- Keep track of where you are on your route, and notice when you start questing elsewhere.
local function anchorWatch() if not busy then pcall(Path.CharacterInfo) end end
function Path.QuestingAway()
  local d = db()
  pcall(Path.CharacterInfo)
  if not Path.away or busy then return end
  local zone = GetZoneText and GetZoneText() or "here"
  d.awayAsked = d.awayAsked or {}
  if d.awayAsked[zone] then return end
  d.awayAsked[zone] = true
  local msg = string.format("You're questing in %s, away from your route.\n\nPlan from here instead?", zone)
  if StaticPopupDialogs and StaticPopup_Show and not InCombatLockdown() then
    StaticPopupDialogs.ROUTESCOUT_AWAY = StaticPopupDialogs.ROUTESCOUT_AWAY or {
      text = "%s", button1 = "Plan from here", button2 = "No, I'll be back", timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
      OnAccept = function() Path.PlanFromHere(function() if RS.Map and RS.Map.Draw then pcall(RS.Map.Draw) end end) end,
    }
    StaticPopup_Show("ROUTESCOUT_AWAY", msg)
  end
end

function Path.Init()
  P = RS.Planner
  if not P or not P.Init() then return end
  C_Timer.NewTicker(15, function() pcall(sectionWatch); pcall(orderWatch); pcall(stuckWatch); pcall(anchorWatch) end)
  -- Plan once things have settled after login, then whenever you level up.
  C_Timer.After(12, function() Path.Recalc() end)
end
