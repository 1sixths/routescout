-- RouteScout path planner: picks the fastest sequence of zone sections from your character's current
-- state to level 60. Same rules as the path map prototype. Data comes from RouteScout_World.lua.
local RS = _G.RouteScout
local P = {}
RS.Planner = P

local W                                   -- RouteScoutWorld
local CH, TI, FPI, FPZ, CHBYID = {}, {}, {}, {}, {}
local XPN, PRM
-- Normal: the best XP/hour (quests and mobs up to ~2-3 levels above you).
-- "Stay at or below my level": mobs at or below your level; one quest a little above is still
-- taken when it's part of a good zone part ("stretch"), it just doesn't steer the plan.
local COMFORTS = {
  medium = { mob = 2, early = 2, label = "Normal" },
  easier = { mob = 0, early = 0, label = "At or below my level" },
}
P.COMFORTS = COMFORTS
P.ORDER = { "medium", "easier" }
local COMF = "medium"
-- A background run (the time each setting costs) uses its own setting, never yours.
local CO_COMF = setmetatable({}, { __mode = "k" })
local function curComf() local co = coroutine.running(); return (co and CO_COMF[co]) or COMF end
-- Checked dungeons, per job: a background "what if" run sets its own set without touching the
-- real one that other jobs read at the same time.
local CO_WANT = setmetatable({}, { __mode = "k" })
function P.Want() local co = coroutine.running(); return (co and CO_WANT[co]) or P.want end
function P.SetJobWant(w) local co = coroutine.running(); if co then CO_WANT[co] = w end end
local START_ZONES = { [85] = true, [14] = true, [215] = true, [12] = true, [1] = true, [141] = true }
local HOME = 85
local TIE = 10                            -- minutes: closer than this is within the search's wobble

-- The planner can run long: it yields here so the game keeps drawing (see P.Run).
-- All planner jobs share one time budget per frame (so several background jobs can't stack up
-- and make the game stutter); each resume gets what's left of this frame's budget.
local budgetStart, slice = nil, 12
local FRAME_MS = 10
local function maybeYield()
  local co, ismain = coroutine.running()
  if co and not ismain and debugprofilestop and budgetStart and debugprofilestop() - budgetStart > slice then
    coroutine.yield()
    budgetStart = debugprofilestop()
  end
end

---------------------------------------------------------------------------
-- Small helpers
---------------------------------------------------------------------------
local function pace(L) return (L < 40 and 6.8 or 10.7), 20 + math.max(0, L - 14) * 0.43 end
local function mobxp(L) return 45 + 5 * L end
-- Kill XP falls off for mobs below your level and is zero once they're grey (classic rules).
local function greyAt(L) return L <= 5 and 0 or (L <= 39 and L - math.floor(L / 10) - 5) or (L - math.floor(L / 5) - 1) end
local function zd(L) return L < 8 and 5 or L < 10 and 6 or L < 12 and 7 or L < 16 and 8 or L < 20 and 9 or L < 30 and 11 or L < 40 and 12 or L < 45 and 13 or L < 50 and 14 or L < 55 and 15 or 16 end
local function killf(c, L)
  local m = ((c.lo or L) + (c.hi or L)) / 2
  if m >= L then return 1 + 0.05 * math.min(4, m - L) end
  if m <= greyAt(L) then return 0 end
  return math.max(0, 1 - (L - m) / zd(L))
end
local function qxp(base, ql, L)
  local d = L - ql
  local m = d <= 5 and 1 or ({ [6] = .8, [7] = .6, [8] = .4, [9] = .2 })[d] or .1
  return base * m
end
local function speedf(L, d) return 1 + 0.15 * math.max(0, d - L) - 0.05 * math.min(5, math.max(0, L - d)) end
-- Your own pace (from RS.Pace, once it has enough solo kills): XR = kill XP vs the formula,
-- GF = all-in seconds per grind kill vs the model's kill time, WF = quest work time factor.
local XR, GF, WF = 1, 2.0, 1
local ELITE_T = 3          -- elite objectives take about 3x as long (solo with care, or finding a group)
local GROUP = "include"   -- group (elite) quests: include if worth it, or skip
local BUY = "yes"         -- quests that need bought/crafted items (auction house, vendor, a bank alt)
function P.SetPace(p)
  XR, GF, WF = 1, 2.0, 1
  if not p then return end
  if p.xr then XR = math.max(0.5, math.min(2.0, p.xr)) end
  if p.grind then GF = math.max(0.6, math.min(3.0, p.grind * 1.15))           -- measured grinding (+ breaks)
  elseif p.kill then GF = math.max(1.2, math.min(3.0, p.kill * 1.5)) end       -- only quest kills: be careful
  if p.kill then WF = math.max(0.75, math.min(1.3, 0.5 + 0.5 * p.kill)) end
end
function P.PaceFactors() return XR, GF, WF end
local function grindRate(L) return mobxp(L) * XR / (select(2, pace(L)) * GF) end   -- grinding: finding mobs, eating, no quest XP

local function addXP(L, X, g)
  X = X + g
  while L < 60 and XPN[L] and X >= XPN[L] do X = X - XPN[L]; L = L + 1 end
  return L, X
end

local function remainingXP(s)
  local r = (XPN[s.L] or 0) - s.X
  for l = s.L + 1, 59 do r = r + (XPN[l] or 0) end
  return r
end

-- A state's finished quests: the character's own (shared base) plus this plan's additions.
local function isDone(s, q) return s.base[q] or s.added[q] end
local function copySet(t) local n = {} for k, v in pairs(t) do n[k] = v end return n end

---------------------------------------------------------------------------
-- Travel (Mapzeroth's network, worked out offline): ground, or ground-fly-ground with the flight
-- paths you know.
---------------------------------------------------------------------------
local flyCache, reachCache, reachN = {}, {}, 0
local function knownKey(fps)
  local k = {}
  for id in pairs(fps) do if FPI[id] then k[#k + 1] = id end end
  table.sort(k)
  return table.concat(k, ","), k
end

-- Travel between any two places, remembered (it's asked the same things many times while planning).
local TTC = {}
local function fpsKey(st)
  local k = st._fk
  if not k then k = knownKey(st.fps or {}); st._fk = k end
  return k
end
local function ttime(a, b, st)
  local k = a[1] .. ":" .. math.floor(a[2] / 40) .. ":" .. math.floor(a[3] / 40) .. ">" .. b[1] .. ":" .. math.floor(b[2] / 40) .. ":" .. math.floor(b[3] / 40)
            .. (st.L < 40 and "s" or "f") .. fpsKey(st)
  local v = TTC[k]
  if not v then v = RS.Travel.Time(a, b, { L = st.L, fps = st.fps }); TTC[k] = v end
  return v
end

local function flights(fps)
  local key, k = knownKey(fps)
  if flyCache[key] then return flyCache[key], key end
  local F = {}
  for _, i in ipairs(k) do F[i] = {}; for _, j in ipairs(k) do F[i][j] = (i == j) and 0 or math.huge end end
  for _, l in ipairs(W.travel.legs) do
    local i, j, s = l[1], l[2], l[3]
    if F[i] and F[j] and s < F[i][j] then F[i][j] = s end
  end
  for _, m in ipairs(k) do for _, i in ipairs(k) do for _, j in ipairs(k) do
    local v = F[i][m] + F[m][j]
    if v < F[i][j] then F[i][j] = v end
  end end end
  flyCache[key] = F
  return F, key
end

local function reach(s, sp)
  local F, fk = flights(s.fps)
  local key = s.pos .. "|" .. sp .. "|" .. fk
  local R = reachCache[key]
  if R then return R end
  R = {}
  local to = W.travel["to" .. sp][s.pos]
  if to then
    for j in pairs(F) do
      local b = math.huge
      for i, row in pairs(F) do
        local c = to[FPI[i]] + W.travel.over + row[j]
        if c < b then b = c end
      end
      R[j] = b
    end
  end
  reachN = reachN + 1
  if reachN > 3000 then reachCache, reachN = {}, 0 end
  reachCache[key] = R
  return R
end

local DG = {}            -- dungeons as options (pseudo-sections)
local DTC = {}           -- travel to/from dungeons, remembered (position, dungeon, speed, flight paths known)
local DUNG = "suggest"   -- dungeons: suggest when worth it, or never
local DUNGEON_SECS = 90 * 60   -- a run incl. finding a group
local function cworld(c, which)
  local p = c[which]
  return p and { p[1], p[2], p[3] }
end
local function travel(s, c)
  local sp = s.L < 40 and "7" or "10"
  local T = W.travel
  -- to or from a dungeon: the any-place travel (walk, flights) between the entrance and the section
  local pc = CHBYID[s.pos]
  if c.dungeon or (pc and pc.dungeon) then
    if not RS.Travel then return 1800 end
    local nf = 0
    for _ in pairs(s.fps or {}) do nf = nf + 1 end
    local key = tostring(s.pos) .. ">" .. c.id .. ":" .. sp .. ":" .. nf
    local v = DTC[key]
    if not v then
      local from = pc and cworld(pc, "x")
      local to = cworld(c, "e")
      v = (from and to) and ttime(from, to, s) or 1800
      DTC[key] = v
    end
    return v
  end
  local T = W.travel
  local ci = TI[c.id]
  local row = T["g" .. sp][s.pos]
  local best = row and row[ci] or 3600
  local any = false
  for _ in pairs(s.fps) do any = true break end
  if any then
    local R, fr = reach(s, sp), T["from" .. sp]
    for j, v in pairs(R) do
      local t = v + fr[FPI[j]][ci]
      if t < best then best = t end
    end
  end
  return best
end

---------------------------------------------------------------------------
-- What doing a section now gives: only quests whose earlier quests are done, that aren't grey,
-- that you can pick up, and whose mobs suit your comfort setting (a little over = "stretch").
---------------------------------------------------------------------------
local function offer(c, s, minQ)
  local C = COMFORTS[curComf()] or COMFORTS.medium
  local La = s.L + 1
  local secs, qx, qs, ok, stretch = 0, 0, {}, {}, {}
  local elites, trips, tripList, extras = {}, {}, {}, {}
  local skipElite = GROUP == "skip"
  for _, e in ipairs(c.q) do
    local q, ql, req, st, pre, preg, tt, tw, base, mb, hk = e[1], e[2], e[3], e[4], e[5], e[6], e[7], e[8], e[9], e[10], e[11]
    local el = e[12] == 1
    local ex = e[14] == 1                       -- slower than its zone's average: optional extra
    local held = s.inLog and s.inLog[q]          -- already in your quest log: picked up, earlier quests done
    if e[15] == 1 and BUY == "no" and not held then st = 0 end   -- needs bought items, and you said no
    -- st == 0: started by a dropped item (or unknown). Only counts once it's in your log.
    -- picked up in another zone or a city you haven't been working in: priced as a trip below
    local away = not held and st ~= 0 and st ~= c.z and not s.zones[st] and e[13]
    if not isDone(s, q) and (held or (st ~= 0 and ql >= s.L - 5 and req <= La
       and (st == c.z or s.zones[st] or away))) then
      local good = true
      if held then
      elseif #pre > 0 then
        good = false
        for _, p in ipairs(pre) do if isDone(s, p) or ok[p] then good = true break end end
      end
      if good and not held and #preg > 0 then
        for _, p in ipairs(preg) do if not (isDone(s, p) or ok[p]) then good = false break end end
      end
      if good and not held and ql > La + C.early + 2 then good = false end
      local d = (mb > 0 and mb) or (mb == 0 and s.L) or ql
      local str = false
      if good and d > La + C.mob then
        local room = mb >= 0 and 2 or 1
        if d <= La + C.mob + room and hk <= 5 then str = true else good = false end
      end
      if good and away then
        local key = e[13][1]
        local g = trips[key]
        if not g then g = { pos = e[13], qs = {}, xp = 0, t = 0 }; trips[key] = g; tripList[#tripList + 1] = g end
        g.qs[#g.qs + 1] = q
        g.t = g.t + tt + tw * (el and ELITE_T or 1) * WF * speedf(s.L, d)
        g.xp = g.xp + qxp(base, ql, s.L)
        good = false
      end
      -- already in your log but not done yet: still has to earn its time (walking out to grey
      -- mobs for one quest isn't worth it just because you picked it up)
      if good and held == true and s.xbar then
        extras[#extras + 1] = { q = q, t = tt + tw * (el and ELITE_T or 1) * WF * speedf(s.L, d), tn = tt + tw * WF * speedf(s.L, d), xp = qxp(base, ql, s.L), el = el, held = true }
        good = false
      end
      if good and ex and not held then
        if s.xbar then
          extras[#extras + 1] = { q = q, t = tt + tw * (el and ELITE_T or 1) * WF * speedf(s.L, d), tn = tt + tw * WF * speedf(s.L, d), xp = qxp(base, ql, s.L), el = el }
        end
        good = false
      end
      if good and el and held ~= "ready" then
        -- elite: skipped if you said so; otherwise kept only if it pays for its (much longer) time
        if not skipElite then
          elites[#elites + 1] = { q = q, t = tt + tw * ELITE_T * WF * speedf(s.L, d), tn = tt + tw * WF * speedf(s.L, d), xp = qxp(base, ql, s.L) }
        end
        good = false
      end
      if good then
        ok[q] = true; qs[#qs + 1] = q
        if held == "ready" then secs = secs + math.min(tt, 120) + 30      -- objectives done: just the turn-in
        else secs = secs + tt + tw * WF * speedf(s.L, d) end
        qx = qx + qxp(base, ql, s.L)
        if str then stretch[#stretch + 1] = { q, math.floor(d + 0.5) } end
      end
    end
  end
  if #elites > 0 and secs > 0 then
    local rate = (qx + c.kr * secs * mobxp(s.L) * killf(c, s.L) * XR / c.mob) / secs
    for _, x in ipairs(elites) do
      -- (elite kills take ~3x as long but give 2x the XP each)
      if (x.xp + 2 * c.kr * x.tn * mobxp(s.L) * killf(c, s.L) * XR / c.mob) / x.t >= rate * 0.8 then
        qs[#qs + 1] = x.q; secs = secs + x.t; qx = qx + x.xp
      end
    end
  end
  -- Extras (slower than this zone's average): worth it when they beat what the time would earn
  -- elsewhere right now (s.xbar: the best other option, or grinding)
  if #extras > 0 and s.xbar then
    for _, x in ipairs(extras) do
      local kill = (x.el and 2 or 1) * c.kr * x.tn * mobxp(s.L) * killf(c, s.L) * XR / c.mob
      -- (a chain's first part is judged with the later parts it unlocks in this section)
      local cx, ct = x.xp + kill, x.t
      for _, k in ipairs(P.FollowUps(x.q)) do
        local ke = c.byQ and c.byQ[k]
        if ke then
          cx = cx + qxp(ke[9], ke[2], s.L) + c.kr * (ke[7] + ke[8]) * mobxp(s.L) * killf(c, s.L) * XR / c.mob
          ct = ct + ke[7] + ke[8]
        end
      end
      if cx / ct >= s.xbar then
        qs[#qs + 1] = x.q; secs = secs + x.t; qx = qx + x.xp
      elseif x.held then
        P.notWorth = P.notWorth or {}
        P.notWorth[x.q] = true                    -- the guide can say "not worth it: skip or abandon"
      end
    end
  end
  -- Trips to pick up quests elsewhere (a city, the next zone over): there and back from this
  -- section, kept only when those quests pay for the trip too.
  if #tripList > 0 and secs > 0 and RS.Travel and RS.Solve then
    local rate = (qx + c.kr * secs * mobxp(s.L) * killf(c, s.L) * XR / c.mob) / secs
    local from = c.e and { c.e[1], c.e[2], c.e[3] }
    for _, g in ipairs(tripList) do
      local to = RS.Solve.World(g.pos[1], g.pos[2], g.pos[3])
      if from and to then
        local trip = ttime(from, to, s) + ttime(to, from, s) + 30
        -- or on the way here from the last section (e.g. through a city's zeppelin or flight master)
        local pc = s.path and #s.path > 0 and s.zone ~= c.z and s.pos and CHBYID[s.pos]
        local prev = pc and pc.x and { pc.x[1], pc.x[2], pc.x[3] }
        if prev and pc ~= c then
          local onWay = ttime(prev, to, s) + ttime(to, from, s) - ttime(prev, from, s) + 30
          if onWay < trip then trip = math.max(30, onWay) end
        end
        local t = g.t + trip
        if t < math.huge and (g.xp + c.kr * g.t * mobxp(s.L) * killf(c, s.L) * XR / c.mob) / t >= rate * 0.9 then
          for _, q in ipairs(g.qs) do qs[#qs + 1] = q end
          secs = secs + t; qx = qx + g.xp
        end
      end
    end
  end
  if #qs < (minQ or PRM.MIN_Q) or secs <= 0 then return nil end
  -- Quests started by an item these mobs drop: count the expected value (chance it drops while
  -- you're here x the quest's XP), and the expected time to do it.
  for _, w in ipairs(c.watch or {}) do
    if not isDone(s, w.q) and not (s.inLog and s.inLog[w.q]) and w.req <= La and w.ql >= s.L - 5 then
      qx = qx + w.p * (qxp(w.base, w.ql, s.L) + (w.fxp or 0) * 0.5)
      secs = secs + w.p * (w.t or 300)
    end
  end
  -- quests that lead to a dungeon you checked count the XP they unlock there too
  if P.chainBonus then for _, q in ipairs(qs) do qx = qx + (P.chainBonus[q] or 0) end end
  return secs, math.floor(qx + c.kr * secs * mobxp(s.L) * killf(c, s.L) * XR / c.mob + 0.5), qs, stretch
end

-- A dungeon now: its quests you can do (earlier quests done, not grey), their XP, the run's kill
-- XP (shared with the group), and the time: the run (incl. finding a group) plus getting the
-- quests that start outside (on the way here, or a trip from the entrance) and handing them in.
-- When a dungeon fits, by its final boss's level: from boss - 3 (boss - 1 if you'd rather stay at
-- or below your level; +1 more if some elite is well above the boss) up to boss + 4. From boss + 5
-- you've out-leveled it: a quick solo detour, for Legacy, loot or the fun of it.
function P.DungeonWindow(d)
  local b = d.boss and d.boss.lvl or d.hi
  local start = b - ((curComf() == "easier") and 1 or 3)
  if d.emax and d.emax > b + 3 then start = start + 1 end
  return start, b + 4, b
end
local function soloSecs(over) return over >= 10 and 25 * 60 or (over >= 5 and 40 * 60 or 60 * 60) end

local function dungeonOffer(dc, s)
  local d = dc.d
  local wanted = P.Want() and P.Want()[dc.id]
  for _, p in ipairs(s.path or {}) do if p.id == dc.id then return nil end end   -- once per plan
  local start, top, bossL = P.DungeonWindow(d)
  if wanted and s.L > top then
    -- out-leveled: a solo run there and back; only quests you're still carrying come along
    local qs, qx = {}, 0
    for _, q in ipairs(d.q) do
      if s.inLog and s.inLog[q.q] and not isDone(s, q.q) then qs[#qs + 1] = q.q; qx = qx + qxp(q.xp, q.ql, s.L) end
    end
    local pc = CHBYID[s.pos]
    local from = pc and cworld(pc, "x")
    local ent = cworld(dc, "e")
    local trip = (from and ent) and 2 * ttime(from, ent, s) or 1800
    dc.solo = s.L - bossL
    return soloSecs(s.L - bossL) + trip, math.floor(qx + 0.5), qs, {}
  end
  dc.solo = nil
  if (DUNG == "never" and not wanted) or s.L < start - (wanted and 0 or 1) or s.L > top then return nil end
  local La = s.L + 1
  local cand, ok, skipped = {}, {}, {}
  for _, q in ipairs(d.q) do
    local held = s.inLog and s.inLog[q.q]
    if not isDone(s, q.q) and q.req <= La and q.ql >= s.L - 5 then
      local good, need = true, nil
      if not held then
        if #q.pre > 0 then
          good = false
          for _, p in ipairs(q.pre) do if isDone(s, p) or ok[p] then good = true break end end
          if not good then need = q.pre[1] end
        end
        for _, p in ipairs(q.preg) do if not (isDone(s, p) or ok[p]) then good = false; need = need or p end end
      end
      if good then ok[q.q] = true; cand[#cand + 1] = q
      else skipped[#skipped + 1] = { q = q.q, why = "needs", pre = need } end
    end
  end
  -- what each quest adds to the trip: getting its pickup (cheapest from where you are or from
  -- the entrance) and its turn-in on the way out
  local pc = CHBYID[s.pos]
  local from = pc and cworld(pc, "x")
  local ent = cworld(dc, "e")
  local seen = {}
  local rate = math.max(s.xbar or 0, (P.routeRate or 0) * 0.9)
  local upg = RouteScoutDB and RouteScoutDB.settings and RouteScoutDB.settings.dgUpgrades
  local qs, qx, extra = {}, 0, 0
  local gearExtra, nGear = 0, 0
  for _, q in ipairs(cand) do
    local cost = 0
    if RS.Travel and RS.Solve and ent and not (s.inLog and s.inLog[q.q]) then
      for _, which in ipairs({ "pick", "turn" }) do
        local p = q[which]
        local key = p and (which .. p[1] .. ":" .. math.floor(p[2] / 5) .. ":" .. math.floor(p[3] / 5))
        if p and not seen[key] then
          seen[key] = true
          local w = RS.Solve.World(p[1], p[2], p[3])
          if w then
            local c
            if which == "pick" then
              c = 2 * ttime(ent, w, s)
              if from then c = math.min(c, ttime(from, w, s) + ttime(w, ent, s) - ttime(from, ent, s)) end
            else
              c = ttime(ent, w, s)
            end
            cost = cost + math.max(30, c)
          end
        end
      end
    end
    local x = qxp(q.xp, q.ql, s.L)
    local worth = cost <= 120 or rate <= 0 or x / cost >= rate
    if worth then qs[#qs + 1] = q.q; qx = qx + x; extra = extra + cost
    elseif upg and RS.Gear and RS.Gear.QuestHasUpgrade and RS.Gear.QuestHasUpgrade(q.q) then
      -- kept for its gear: its time counts in the plan, but not when judging whether the run is worth it
      qs[#qs + 1] = q.q; qx = qx + x; extra = extra + cost; gearExtra = gearExtra + cost; nGear = nGear + 1
    else skipped[#skipped + 1] = { q = q.q, why = "far", extra = cost } end
  end
  if #qs - nGear < 2 and not wanted then return nil end
  dc.skipped = skipped
  local secs = DUNGEON_SECS + extra
  return secs, math.floor(qx + mobxp(s.L) * XR * 75 + 0.5), qs, {}, secs - gearExtra
end

local function makeOpt(s, c, minQ)
  if c.dungeon then
    local secs, xp, qs, _, judge = dungeonOffer(c, s)
    if not secs then return nil end
    local tr = travel(s, c)
    return { rate = xp / ((judge or secs) + tr + PRM.SWITCH), c = c, tr = tr, secs = secs, xp = xp, qs = qs, pen = PRM.SWITCH, stretch = {} }
  end
  if c.hi < s.L - 5 or c.lo > s.L + 3 then return nil end
  if c.lo <= 2 and START_ZONES[c.z] and c.z ~= HOME then return nil end
  -- the zone you're in: even one quest left is worth finishing while you're here
  local secs, xp, qs, stretch = offer(c, s, minQ or (s.zone == c.z and 1 or PRM.MIN_Q))
  if not secs then return nil end
  local tr = travel(s, c)
  local pen = (s.zone == c.z) and 0 or PRM.SWITCH
  return { rate = xp / (secs + tr + pen), c = c, tr = tr, secs = secs, xp = xp, qs = qs, pen = pen, stretch = stretch }
end

local function options(s, limit)
  local out = {}
  -- A zone's slower quests (extras) count when they beat the best other choice (or grinding):
  -- the best rate seen one step earlier stands in for "the best other choice" (one pass, not two).
  s.xbar = math.max(grindRate(s.L) * 1.1, s.xbarHint or 0)
  for _, c in ipairs(CH) do
    local o = makeOpt(s, c)
    if o then out[#out + 1] = o end
  end
  s.xbar = nil
  local best = 0
  for _, o in ipairs(out) do if o.rate > best then best = o.rate end end
  s.bestRate = best
  if #out == 0 then
    -- nothing with a full set of quests: a smaller trip (slower quests included, as long as
    -- they beat grinding) still beats grinding
    s.xbar = grindRate(s.L)
    for _, c in ipairs(CH) do
      local o = makeOpt(s, c, 1)
      if o then out[#out + 1] = o end
    end
    s.xbar = nil
  end
  maybeYield()
  table.sort(out, function(a, b) return a.rate > b.rate end)
  if limit then for i = #out, limit + 1, -1 do out[i] = nil end end
  return out
end

-- One pick of a section = stay until it's done (later quests of the same section that unlock as
-- you level are done in the same visit).
local function step(s, o)
  local secs, xp = o.secs, o.xp
  local qs, stretch = {}, {}
  for i, q in ipairs(o.qs) do qs[i] = q end
  for i, v in ipairs(o.stretch or {}) do stretch[i] = v end
  local L, X = addXP(s.L, s.X, o.xp)
  local added = copySet(s.added)
  for _, q in ipairs(o.qs) do added[q] = true end
  local probe = { base = s.base, added = added, zones = s.zones, L = L, X = X, inLog = s.inLog, fps = s.fps }
  for _ = 1, (o.c.dungeon and 0 or 6) do
    if L >= 60 then break end
    probe.L, probe.X = L, X
    local ms, mx, mq, mst = offer(o.c, probe, 1)
    if not ms or mx / ms < grindRate(L) then break end
    for _, q in ipairs(mq) do added[q] = true; qs[#qs + 1] = q end
    for _, v in ipairs(mst) do stretch[#stretch + 1] = v end
    secs, xp = secs + ms, xp + mx
    L, X = addXP(L, X, mx)
  end
  local zones = copySet(s.zones); zones[o.c.z] = true
  -- a trip to pick up quests elsewhere also counts as having been there
  local stOf = {}
  for _, e in ipairs(o.c.q) do stOf[e[1]] = e[4] end
  for _, q in ipairs(qs) do local st = stOf[q]; if st and st ~= 0 then zones[st] = true end end
  local fps = copySet(s.fps)
  for _, f in ipairs(o.c.fpn or {}) do fps[f] = true end      -- flight masters you pass while doing the section
  local path = {}
  for i, p in ipairs(s.path) do path[i] = p end
  path[#path + 1] = { id = o.c.id, name = o.c.label or o.c.name, z = o.c.z, L0 = s.L, L1 = L, min = (o.tr + secs) / 60, n = #qs, qs = qs, stretch = stretch }
  return { t = s.t + o.tr + secs, pen = s.pen + o.pen, L = L, X = X, pos = o.c.id, zone = o.c.z,
           base = s.base, added = added, zones = zones, fps = fps, path = path, inLog = s.inLog }
end

local function grind(s)
  local need = (XPN[s.L] or 0) - s.X
  local secs = need / grindRate(s.L)
  local path = {}
  for i, p in ipairs(s.path) do path[i] = p end
  path[#path + 1] = { id = "grind", name = "Grind", z = 0, L0 = s.L, L1 = s.L + 1, min = secs / 60, n = 0, qs = {} }
  return { t = s.t + secs, pen = s.pen, L = s.L + 1, X = 0, pos = s.pos, zone = s.zone,
           base = s.base, added = s.added, zones = s.zones, fps = s.fps, path = path, inLog = s.inLog }
end

local function proj(x)
  if x.L >= 60 then return x.t + x.pen end
  return x.t + x.pen + remainingXP(x) / (grindRate(x.L) * 2.2)
end

-- A finished plan that went wrong (a section repeated over and over, or never reaching 60) is
-- marked .bad and logged once with a short summary, so its time isn't shown as a real cost.
local badSeen = {}
function P.CheckPlan(x, why)
  if not x or not x.path then return x end
  local reason = (x.L or 0) < 60 and (why or "didn't reach 60") or nil
  local count, runId, run = {}, nil, 0
  for _, p in ipairs(x.path) do
    if p.id ~= "grind" then
      count[p.id] = (count[p.id] or 0) + 1
      local dg = type(p.id) == "string" and p.id:find("^dg:")
      if dg and count[p.id] > 1 and not reason then reason = "dungeon twice: " .. tostring(p.name or p.id) end
      -- the same section again and again without gaining levels
      if p.id == runId and (p.L1 or 0) <= (p.L0 or 0) then run = run + 1 else runId, run = p.id, 0 end
      if run >= 4 and not reason then reason = "stuck on " .. tostring(p.name or p.id) end
    end
  end
  if #x.path > 250 and not reason then reason = "too many steps (" .. #x.path .. ")" end
  if reason then
    x.bad = reason
    local key = reason .. "@" .. tostring(math.floor(x.path[1] and x.path[1].L0 or 0))
    if not badSeen[key] then
      badSeen[key] = true
      local parts = {}
      for i = 1, math.min(8, #x.path) do local p = x.path[i]; parts[#parts + 1] = tostring(p.name or p.id) .. " " .. tostring(p.L0) .. ">" .. tostring(p.L1) end
      if RS.RecordError then RS.RecordError("plan-bad", string.format("%s; %d steps, ends level %s, %d h; starts: %s", reason, #x.path, tostring(x.L), math.floor((x.t or 0) / 3600), table.concat(parts, " | "))) end
    end
  end
  return x
end

local function complete(s, beam, branch)
  local fr = { s }
  for _ = 1, 400 do
    local all = true
    for _, x in ipairs(fr) do if x.L < 60 then all = false break end end
    if all then
      table.sort(fr, function(a, b) return a.t + a.pen < b.t + b.pen end)
      return P.CheckPlan(fr[1])
    end
    local nx = {}
    for _, x in ipairs(fr) do
      if x.L >= 60 then nx[#nx + 1] = x
      else
        -- Grinding is a last resort: when there's nothing to quest, or as a short top-up (20 min
        -- or less to the next level) that the search keeps only if it pays off later.
        local opts = options(x, branch)
        for _, o in ipairs(opts) do
          local n = step(x, o)
          n.xbarHint = (x.bestRate or 0) * 0.8
          nx[#nx + 1] = n
        end
        local need = ((XPN[x.L] or 0) - x.X) / grindRate(x.L)
        if #opts == 0 or (x.L >= 6 and need <= 1200) then nx[#nx + 1] = grind(x) end
      end
    end
    for _, x in ipairs(nx) do x._p = proj(x) end
    table.sort(nx, function(a, b) return a._p < b._p end)
    fr = {}
    for i = 1, math.min(beam, #nx) do fr[i] = nx[i] end
  end
  return P.CheckPlan(fr[1], "step limit")
end

-- Follow a path exactly from state s (sections that offer nothing now are skipped).
-- The rest of the way from x: the search, and also "carry on in the zone you're in" (the search
-- alone can wander off and miss that), whichever is quicker.
local function planRest(x, beam, branch)
  local a = complete(x, beam, branch)
  if x.L >= 60 then return a end
  for _, o in ipairs(options(x, 12)) do
    if o.c.z == x.zone then
      local b = complete(step(x, o), beam, branch)
      if b.t < a.t then a = b end
      break
    end
  end
  return a
end

local function follow(s, segs)
  local x = s
  for _, p in ipairs(segs) do
    if x.L >= 60 then break end
    if p.id == "grind" then
      -- a grind in the old path was a short top-up (or "nothing else to do"); replayed after a
      -- change it could mean grinding a whole level, so only when there's still nothing to quest
      if #options(x, 1) == 0 then x = grind(x) end
    else
      local c = CHBYID[p.id]
      local o = c and makeOpt(x, c)
      if o then x = step(x, o) end
    end
  end
  if x.L < 60 then x = complete(x, 6, 5) end
  return x
end

---------------------------------------------------------------------------
-- Public API
---------------------------------------------------------------------------
function P.Ready() return W ~= nil end
P._dbg = function() return offer, makeOpt, step, complete, follow, options end
P._grind = function(x) return grind(x) end

-- Both factions' data ship in the addon: keep the one for this character, drop the other.
local function pickFaction()
  local f = UnitFactionGroup and UnitFactionGroup("player")
  if f == "Alliance" and _G.RouteScoutWorldAlliance then
    _G.RouteScoutWorld, _G.RouteScoutSections = _G.RouteScoutWorldAlliance, _G.RouteScoutSectionsAlliance
  end
  if f == "Alliance" or f == "Horde" then
    _G.RouteScoutWorldAlliance, _G.RouteScoutSectionsAlliance = nil, nil
  end
end

function P.Init()
  pickFaction()
  W = _G.RouteScoutWorld
  if not W then return false end
  local fac = UnitFactionGroup and UnitFactionGroup("player")
  if _G.RouteScoutNext then W.next = _G.RouteScoutNext[fac == "Alliance" and "Alliance" or "Horde"] end
  PRM = W.p
  XPN = W.xpn
  CH, CHBYID, TI, FPI, FPZ = {}, {}, {}, {}, {}
  for i, id in ipairs(W.travel.ids) do TI[id] = i end
  for i, f in ipairs(W.travel.fps) do FPI[f.id] = i; FPZ[f.z] = FPZ[f.z] or {}; table.insert(FPZ[f.z], f.id) end
  for _, c in ipairs(W.chunks) do
    if TI[c.id] and (c.e[1] == 0 or c.e[1] == 1) then CH[#CH + 1] = c; CHBYID[c.id] = c end
  end
  -- Names: a zone with several sections gets "part 1", "part 2"... in level order.
  local byZone = {}
  for _, c in ipairs(CH) do
    byZone[c.z] = byZone[c.z] or {}; table.insert(byZone[c.z], c)
    c.byQ = {}
    for _, e in ipairs(c.q) do c.byQ[e[1]] = e; if e[14] == 1 then c.hasX = true end end
  end
  for _, list in pairs(byZone) do
    table.sort(list, function(a, b) return a.lo < b.lo end)
    for k, c in ipairs(list) do c.label = #list > 1 and (c.name .. " part " .. k) or c.name end
  end
  -- Dungeons as options: a pseudo-section at the entrance (sections and dungeons share the list)
  DG, DTC, TTC = {}, {}, {}
  for i, d in ipairs(W.dungeons or {}) do
    local e = RS.Solve and RS.Solve.World(d.e[1], d.e[2], d.e[3])
    if e then
      local dc = { id = "dg:" .. d.name, name = d.name, label = "Dungeon: " .. d.name, z = -i, lo = d.lo, hi = d.hi, q = {},
                   dungeon = true, d = d, e = e, x = e, eu = { d.e[1], d.e[2], d.e[3] }, xu = { d.e[1], d.e[2], d.e[3] } }
      DG[#DG + 1] = dc; CH[#CH + 1] = dc; CHBYID[dc.id] = dc
    end
  end
  local settings = RouteScoutDB and RouteScoutDB.settings
  COMF = settings and settings.comfort or "medium"
  if not COMFORTS[COMF] then COMF = "medium"; if settings then settings.comfort = "medium" end end
  DUNG = settings and settings.dungeons or "suggest"
  GROUP = settings and settings.group or "include"
  BUY = settings and settings.buy or "yes"
  return true
end

-- Per-quest facts for the guide: XP base, quest level, which section it's in, and its follow-ups.
local QINFO, KIDS, PRE
local function indexQuests()
  QINFO, KIDS, PRE = {}, {}, {}
  for _, c in ipairs(CH) do
    for _, e in ipairs(c.q) do
      QINFO[e[1]] = { base = e[9], ql = e[2], chunk = c.id }
      PRE[e[1]] = { e[5], e[6] }
      for _, p in ipairs(e[5]) do KIDS[p] = KIDS[p] or {}; table.insert(KIDS[p], e[1]) end
      for _, p in ipairs(e[6]) do KIDS[p] = KIDS[p] or {}; table.insert(KIDS[p], e[1]) end
    end
  end
end
function P.QuestXP(q, L)
  if not QINFO then indexQuests() end
  local i = QINFO[q]
  if i then return qxp(i.base, i.ql, L) end
  local t = W.ti and W.ti[q]                    -- quests outside the zone parts (old zones, cities)
  return t and t[6] and qxp(t[6], t[5] or L, L) or nil
end
function P.QuestChunk(q) if not QINFO then indexQuests() end local i = QINFO[q]; return i and i.chunk end
function P.FollowUps(q) if not KIDS then indexQuests() end return KIDS[q] or {} end
function P.Prereqs(q) if not PRE then indexQuests() end local p = PRE[q]; if p then return p[1], p[2] end end
function P.XPToSixty(L, X)
  local r = (XPN[L] or 0) - (X or 0)
  for l = L + 1, 59 do r = r + (XPN[l] or 0) end
  return r
end

function P.Chunk(id) return CHBYID[id] end
-- Item-started quests: is q one, and in which sections can its item drop?
function P.IsItemQuest(q)
  for _, c in ipairs(CH) do for _, w in ipairs(c.watch or {}) do if w.q == q then return true end end end
  return false
end
function P.Chunks() return CH end
function P.QuestName(q) return W.names[q] end
function P.Comfort() return COMF end
function P.Group() return GROUP end
function P.Buy() return BUY end
function P.Dungeons() return DUNG end
function P.SetDungeons(k)
  DUNG = (k == "never") and "never" or "suggest"
  RouteScoutDB.settings = RouteScoutDB.settings or {}
  RouteScoutDB.settings.dungeons = DUNG
end
function P.IsDungeon(id) local c = CHBYID[id]; return c and c.dungeon and c.d end
function P.SetBuy(k)
  BUY = (k == "no") and "no" or "yes"
  RouteScoutDB.settings = RouteScoutDB.settings or {}
  RouteScoutDB.settings.buy = BUY
end
function P.BuyItems(q) local w = _G.RouteScoutWorld; return w and w.buy and w.buy[q] end
function P.SetGroup(k)
  GROUP = (k == "skip") and "skip" or "include"
  RouteScoutDB.settings = RouteScoutDB.settings or {}
  RouteScoutDB.settings.group = GROUP
end
function P.SetComfort(k)
  if not COMFORTS[k] then return end
  COMF = k
  RouteScoutDB.settings = RouteScoutDB.settings or {}
  RouteScoutDB.settings.comfort = k
end

local RACE_HOME = { Scourge = 85, Undead = 85, Orc = 14, Troll = 14, Tauren = 215, Human = 12, Dwarf = 1, Gnome = 1, NightElf = 141 }

-- The character as a planner state.
function P.CharacterState(info)
  info = info or {}
  local base = {}
  for _, q in ipairs(info.completed or {}) do base[q] = true end
  local zones = {}
  for _, c in ipairs(CH) do
    for _, e in ipairs(c.q) do
      if base[e[1]] then zones[c.z] = true; if e[4] ~= 0 then zones[e[4]] = true end end
    end
  end
  if info.zone then zones[info.zone] = true end
  local fps = {}
  local anyTaxi = false
  for id, st in pairs(info.taxi or {}) do anyTaxi = true; if FPI[id] and st ~= 2 then fps[id] = true end end
  if not anyTaxi then for z in pairs(zones) do for _, f in ipairs(FPZ[z] or {}) do fps[f] = true end end end
  HOME = RACE_HOME[info.race or ""] or ((UnitFactionGroup and UnitFactionGroup("player") == "Alliance") and 12 or 85)
  -- Where you are: the nearest section end point on your continent.
  local pos, bd = nil, math.huge
  if info.world then
    for _, c in ipairs(CH) do
      local x = c.x
      if not c.dungeon and x[1] == info.world[1] then
        local d = (x[2] - info.world[2]) ^ 2 + (x[3] - info.world[3]) ^ 2
        if d < bd then bd, pos = d, c.id end
      end
    end
  end
  local inLog = {}
  for _, q in ipairs(info.log or {}) do inLog[q] = true end
  for _, q in ipairs(info.ready or {}) do inLog[q] = "ready" end
  return { t = 0, pen = 0, L = info.level or 1, X = info.xp or 0, pos = pos or W.chunks[1].id, zone = info.zone or HOME,
           base = base, added = {}, zones = zones, fps = fps, path = {}, inLog = inLog }
end

-- Plan from state s. picks: section ids you chose, in order. prev: the last suggestion's segments
-- (followed exactly when you're still on it, so taking the suggestion never changes the rest).
-- Returns { best = state, picks = n, rows = { {o, d, stretch}, ... } }.
local function planOnce(s, picks, prev)
  budgetStart = debugprofilestop and debugprofilestop()
  local x = s
  local done = 0
  for _, id in ipairs(picks or {}) do
    local c = CHBYID[id]
    local o = c and makeOpt(x, c)
    if o then x = step(x, o); done = done + 1 end
  end
  -- Sections of the last suggestion you've since finished offer nothing now: drop them from the front.
  local keep = {}
  for _, p in ipairs(prev or {}) do
    if #keep > 0 then keep[#keep + 1] = p
    elseif p.id ~= "grind" and CHBYID[p.id] and makeOpt(x, CHBYID[p.id]) then keep[1] = p end
  end
  local best
  if #keep > 0 then
    best = follow(x, keep)
    local nx = best.path[#x.path + 1]
    if not (nx and nx.id == keep[1].id) then best = nil end
  end
  local fresh = complete(x, 8, 6)
  if not best or (best.t - fresh.t) / 60 > TIE then best = fresh end
  -- Already in a zone that's about as good as the best plan? Stay there.
  if not (best.path[#x.path + 1] and best.path[#x.path + 1].z == x.zone) then
    for _, o in ipairs(options(x, 10)) do
      if o.c.z == x.zone then
        local alt = complete(step(x, o), 8, 6)
        -- in the middle of this zone's quests: leave only for a clear gain (1.5% of the plan)
        local tie = TIE
        for _, q in ipairs(o.qs) do if x.inLog and x.inLog[q] then tie = math.max(TIE, best.t * 0.015 / 60) break end end
        if (alt.t - best.t) / 60 < tie then best = alt end
        break
      end
    end
  end
  -- Each other next choice: swap it into the suggested path, levels recomputed.
  local rows = {}
  local nextId = best.path[#x.path + 1] and best.path[#x.path + 1].id
  local list = options(x, 8)
  local seen = {}
  for _, o in ipairs(list) do seen[o.c.id] = true end
  if nextId and not seen[nextId] and CHBYID[nextId] then
    local o = makeOpt(x, CHBYID[nextId]); if o then table.insert(list, 1, o) end
  end
  local rest = {}
  for i = #x.path + 1, #best.path do rest[#rest + 1] = best.path[i] end
  -- compare like with like: the suggestion with the rest planned the same way as each alternative
  local base = best.t
  for _, o in ipairs(list) do
    if o.c.id == nextId then base = planRest(step(x, o), 6, 5).t break end
  end
  for _, o in ipairs(list) do
    local alt
    if o.c.id == nextId then alt = best
    else
      local segs = {}
      for _, p in ipairs(rest) do if p.id ~= o.c.id then segs[#segs + 1] = p end end
      alt = planRest(step(x, o), 6, 5)
    end
    local nx = step(x, o)
    rows[#rows + 1] = { o = o, d = (o.c.id == nextId) and 0 or math.max(0, math.floor((alt.t - base) / 60 + 0.5)), best = (o.c.id == nextId),
                        L1 = nx.L, seg = nx.path[#nx.path] }
    maybeYield()
  end
  table.sort(rows, function(a, b) if a.best ~= b.best then return a.best end return a.d < b.d end)
  return { best = best, from = #x.path, rows = rows, start = x, root = s }
end

-- The choice tree: for each of the first n steps of plan res, the chosen section and the best
-- other choices at that point, each with what it does to the whole trip (minutes).
-- Dungeons are judged as alternatives (the choice list shows each one's +/- minutes against the
-- plan): the plan itself is built without them unless you picked one. Building it with them
-- costs a lot of time and, in testing, never came out ahead.
-- The usual next choices from where you are (worked out ahead of time with the full planner,
-- from the end of each zone part at the levels you'd usually finish it): a small table.
local function usualNext(x)
  local tbl = W.next and x.pos and W.next[x.pos]
  if not tbl then return {} end
  local best, bd
  for _, e in ipairs(tbl) do
    local dd = math.abs((e[1] or 0) - x.L)
    if not bd or dd < bd then best, bd = e, dd end
  end
  local set = {}
  if best and bd <= 3 then for i = 2, #best do set[best[i]] = i - 1 end end
  return set
end

-- Score an option fairly: do it, then keep taking the best-rate choice until about 6 hours have
-- passed, and compare XP per hour over that stretch. (Comparing "this + one more" favours big
-- zone parts; a fixed stretch of time doesn't.)
local CUM
local function cumXP(L, X)
  if not CUM then
    CUM = { [1] = 0 }
    for l = 2, 61 do CUM[l] = CUM[l - 1] + (XPN[l - 1] or 0) end
  end
  return (CUM[L] or 0) + (X or 0)
end
local HORIZON = 6 * 3600
local function lookScore(x, o)
  local n = step(x, o)
  local cur = n
  for _ = 1, 8 do
    if cur.L >= 60 or cur.t - x.t >= HORIZON then break end
    local f = options(cur, 1)[1]
    if f then cur = step(cur, f) else cur = grind(cur) end
  end
  local gained = cumXP(cur.L, cur.X) - cumXP(x.L, x.X)
  return gained / math.max(cur.t + cur.pen - x.t - x.pen, 1), n
end

-- "What next?": every zone part (and dungeon) that fits you now, scored with look-ahead and tagged
-- with the usual next choices. Live, from your real state.
local function whatNext(x, limit)
  local opts = options(x, limit or 10)
  local usual = usualNext(x)
  local rows = {}
  for _, o in ipairs(opts) do
    local sc, n = lookScore(x, o)
    if usual[o.c.id] then sc = sc * 1.05 end          -- tie-break toward the planned-ahead path
    -- the zone you're in, with quests of it in your log: finish it unless something's clearly better
    if o.c.z == x.zone then
      for _, q in ipairs(o.qs) do if x.inLog and x.inLog[q] then sc = sc * 1.4 break end end
    end
    -- a zone's later part before its earlier part (its pick-ups, its town) only when clearly better
    for _, o2 in ipairs(opts) do
      if o2 ~= o and o2.c.z == o.c.z and not o2.c.dungeon and o2.c.lo < o.c.lo then sc = sc * 0.8 break end
    end
    rows[#rows + 1] = { o = o, score = sc, usual = usual[o.c.id], L1 = n.L, seg = n.path[#n.path], n = n }
    maybeYield()
  end
  table.sort(rows, function(a, b) return a.score > b.score end)
  -- a dungeon is never the automatic pick (you need a group): it's offered, you choose it
  if rows[1] and rows[1].o.c.dungeon then
    for i = 2, #rows do
      if not rows[i].o.c.dungeon then table.insert(rows, 1, table.remove(rows, i)) break end
    end
  end
  return rows
end

-- The plan: your picks, then the best "What next?" choice a few times (with look-ahead), then a
-- quick rough finish to 60 for the hours estimate.
function P.Plan(s, picks, prev)
  P.notWorth = {}
  P.chainBonus = nil
  for id in pairs(P.Want() or {}) do
    local dc = CHBYID[id]
    if dc and dc.d then
      for _, q in ipairs(dc.d.q) do
        if not isDone(s, q.q) and #q.pre > 0 then
          -- the steps before it (up to 3 back) share its XP
          local chain, cur = {}, q.pre[1]
          for _ = 1, 3 do
            if not cur or isDone(s, cur) then break end
            chain[#chain + 1] = cur
            local p1 = P.Prereqs(cur)
            cur = type(p1) == "table" and p1[1] or p1
          end
          if #chain > 0 then
            P.chainBonus = P.chainBonus or {}
            local share = qxp(q.xp, q.ql, s.L) / #chain
            for _, cq in ipairs(chain) do P.chainBonus[cq] = (P.chainBonus[cq] or 0) + share end
          end
        end
      end
    end
  end
  budgetStart = debugprofilestop and debugprofilestop()
  picks = picks or {}
  -- "Now": what to do from where you are (your pick, or the suggestion), with alternatives
  local nowRows = whatNext(s, 10)
  local function applyId(x, id)
    local c = CHBYID[id]
    local o = c and makeOpt(x, c)
    if o then return step(x, o) end
  end
  local function pickRow(rows, id)
    for _, r in ipairs(rows) do if r.o.c.id == id then return r end end
  end
  local from = 0
  local picked = {}
  local x1
  local curId = picks[1]
  if curId then x1 = applyId(s, curId); if x1 then from = 1; picked[1] = true else curId = nil end end
  if not x1 then
    if nowRows[1] then curId = nowRows[1].o.c.id; x1 = nowRows[1].n end
  end
  for i, r in ipairs(nowRows) do r.best = (i == 1); r.chosen = (r.o.c.id == curId); r.d = 0 end
  -- "Next": what to do after that (your locked pick, or the suggestion)
  local nextRows = x1 and whatNext(x1, 8) or {}
  local nextId = picks[2]
  local x2
  if nextId and x1 then x2 = applyId(x1, nextId); if x2 then from = 2; picked[2] = true else nextId = nil end end
  if not x2 and nextRows[1] then nextId = nextRows[1].o.c.id; x2 = nextRows[1].n end
  for i, r in ipairs(nextRows) do r.best = (i == 1); r.chosen = (r.o.c.id == nextId); r.d = 0 end
  -- any further picks, then the suggestion a few more times, then a rough finish
  local cur = x2 or x1 or s
  for i = 3, #picks do
    local n = picks[i] and applyId(cur, picks[i])
    if n then cur = n; from = i; picked[i] = true end
  end
  for _ = 1, 4 do
    if cur.L >= 60 then break end
    local rr = whatNext(cur, 6)
    if #rr == 0 then cur = grind(cur) else cur = rr[1].n end
    maybeYield()
  end
  if cur.L < 60 then cur = complete(cur, 6, 5) end
  -- For the map's gear icons: which quests the plan would do in every other zone part, if you
  -- went there at about the level it's meant for (a few levels in, so its quests are open).
  local planned = {}
  local t0 = debugprofilestop and debugprofilestop()
  for _, c in ipairs(CH) do
    if c.hi >= s.L and not c.dungeon then
      local L = math.max(s.L, math.min(c.lo + 2, 60))
      -- as if you'd arrived the usual way: earlier steps of its chains (from other zone parts)
      -- done, and its hubs known
      local mine = {}
      for _, e in ipairs(c.q) do mine[e[1]] = true end
      local added = setmetatable({}, { __index = function(_, q) return s.added[q] or not mine[q] end })
      local zones = setmetatable({}, { __index = function() return true end })
      local hs = setmetatable({ L = L, zone = c.z, added = added, zones = zones }, { __index = s })
      local _, _, qs = offer(c, hs, PRM.MIN_Q)
      if qs and #qs > 0 then planned[c.id] = qs end
      maybeYield()
    end
  end
  if t0 then P.plannedMs = debugprofilestop() - t0 end
  if cur.t and cur.t > (s.t or 0) then P.routeRate = (P.XPToSixty(s.L, s.X) - P.XPToSixty(cur.L, cur.X)) / (cur.t - (s.t or 0)) end
  return { best = cur, from = from, picked = picked, rows = nowRows, rows2 = nextRows, start = s, root = s, planned = planned }
end

-- Why a section isn't among your choices right now (map tooltip). Never errors: on any failure it
-- returns nil and the map falls back to its plain line.
function P.WhyNot(res, id)
  local s = res and res.start
  local c = id and CHBYID[id]
  if not s or not c or c.dungeon then return nil end
  local L = math.floor(s.L)
  if c.hi < s.L - 5 then return "Too low for you now: quests here would be grey or nearly." end
  if c.lo > 60 then return "These quests are above level 60." end
  if c.lo > s.L + 3 then return string.format("Opens up around level %d.", c.lo - 1) end
  local ok, secs, xp, qs = pcall(function()
    s.xbar = grindRate(s.L) * 1.1
    local a, b, q = offer(c, s, 1)
    s.xbar = nil
    return a, b, q
  end)
  s.xbar = nil
  if not ok then
    if RS.RecordError then RS.RecordError("whynot", secs) end
    return nil
  end
  local n = qs and #qs or 0
  local have = {}
  for _, q in ipairs(qs or {}) do have[q] = true end
  local C = COMFORTS[curComf()] or COMFORTS.medium
  local rem, nextL = 0, nil
  for _, e in ipairs(c.q) do
    local q, ql, req = e[1], e[2], e[3]
    if not isDone(s, q) then
      rem = rem + 1
      if not have[q] then
        local at = math.max(req - 1, ql - C.early - 3)
        if at > L and (not nextL or at < nextL) then nextL = at end
      end
    end
  end
  if rem == 0 then return "You've done everything here." end
  local more = nextL and string.format(" More open up around level %d.", nextL) or ""
  if n == 0 then return "Nothing you can do here yet." .. more end
  if n < PRM.MIN_Q then
    return string.format("Only %d quest%s you can do here now: not worth the trip on its own.%s", n, n == 1 and "" or "s", more)
  end
  return string.format("%d quests you can do now, but your other choices give more XP per hour.%s", n, more)
end

-- (kept for the old map rows: now just the "What next?" list as one row of choices)
function P.WhatNext(res) return res and res.rows or {} end

function P.Tree(res, n, alts)
  budgetStart = debugprofilestop and debugprofilestop()
  local rows = {}
  local x = res.root
  local best = res.best
  for i = 1, math.min(n, #best.path) do
    local seg = best.path[i]
    local row = { i = i, seg = seg, alts = {} }
    -- baseline: the suggested step, with the rest planned the same way the alternatives are
    local base = best.t
    if seg.id ~= "grind" then
      local c0 = CHBYID[seg.id]
      local o0 = c0 and makeOpt(x, c0)
      if o0 then base = planRest(step(x, o0), 6, 5).t end
    end
    local rest = {}
    for k = i + 1, #best.path do rest[#rest + 1] = best.path[k] end
    if seg.id ~= "grind" then
      for _, o in ipairs(options(x, (alts or 2) + 3)) do
        if #row.alts >= (alts or 2) then break end
        if o.c.id ~= seg.id then
          local segs = {}
          for _, p in ipairs(rest) do if p.id ~= o.c.id then segs[#segs + 1] = p end end
          local nx = step(x, o)
          -- the rest re-planned after the swap (the old order can be a poor fit after a change)
          local alt = planRest(nx, 6, 5)
          row.alts[#row.alts + 1] = { id = o.c.id, name = o.c.label or o.c.name, c = o.c, L1 = nx.L, seg = nx.path[#nx.path],
                                      d = math.max(0, math.floor((alt.t - base) / 60 + 0.5)) }
          maybeYield()
        end
      end
    end
    rows[#rows + 1] = row
    -- move along the chosen path
    if seg.id == "grind" then x = grind(x)
    else
      local c = CHBYID[seg.id]
      local o = c and makeOpt(x, c)
      if not o then break end
      x = step(x, o)
    end
  end
  return rows
end

-- What each comfort setting costs from state s (hours vs the current one).
function P.ComfortTotals(s)
  local out, co = {}, coroutine.running()
  for _, k in ipairs(P.ORDER) do
    if co then CO_COMF[co] = k end
    local r = complete(s, 6, 5)
    out[k] = (not r.bad) and r.t or nil
  end
  if co then CO_COMF[co] = nil end
  return out
end

-- Run fn in a coroutine across frames; cb(result) when finished.
P.jobs = {}                                  -- running jobs: handle -> label
function P.Busy(label)
  for _, l in pairs(P.jobs) do if not label or l == label then return true end end
  return false
end

-- Returns a handle; handle.cancel = true stops the job before its next slice (cb is not called).
function P.Run(fn, cb, label)
  if DUNG == "never" and RouteScoutDB and RouteScoutDB.settings and RouteScoutDB.settings.dungeons ~= "never" then DUNG = "suggest" end
  local co = coroutine.create(fn)
  local h = {}
  P.jobs[h] = label or "plan"
  local function tick()
    if h.cancel then P.jobs[h] = nil; return end
    -- jobs split one frame's budget: with three jobs running, each gets a third
    local n = 0
    for _ in pairs(P.jobs) do n = n + 1 end
    budgetStart = debugprofilestop and debugprofilestop()
    slice = math.max(2, FRAME_MS / math.max(1, n))
    local ok, res = coroutine.resume(co)
    if not ok then
      P.jobs[h] = nil
      if RS.RecordError then RS.RecordError("planner", res) end
      if cb then cb(nil, res) end
      return
    end
    if coroutine.status(co) == "dead" then
      P.jobs[h] = nil
      if cb and not h.cancel then cb(res) end
    else C_Timer.After(0, tick) end
  end
  tick()
  return h
end

-- How to get from section end `posKey` to section c at level L with flight paths fps:
-- nil (walk) or { from = flight node, to = flight node } plus each node's map position.
-- Where a zone part ends (world position), for fitting a dungeon in after it
function P.ChunkExit(id) local c = CHBYID[id]; return c and cworld(c, "x") end

function P.TravelHow(posKey, L, fps, c)
  local sp = L < 40 and "7" or "10"
  local T = W.travel
  local ci = TI[c.id]
  local row = T["g" .. sp][posKey]
  if not row or not ci or not row[ci] then return nil end      -- (dungeons: not in the ground table)
  local best, how = row[ci], nil
  local F = flights(fps)
  local to, fr = T["to" .. sp][posKey], T["from" .. sp]
  for i, ri in pairs(F) do
    for j, f in pairs(ri) do
      if i ~= j then
        local t = to[FPI[i]] + T.over + f + fr[FPI[j]][ci]
        if t < best then best, how = t, { from = T.fps[FPI[i]], to = T.fps[FPI[j]] } end
      end
    end
  end
  return how, best
end

function P.FlightPathsInZone(z) return FPZ[z] or {} end
function P.Flights(fps) return (flights(fps)) end
function P.FlightIndex(id) return FPI[id] end
function P.FlightMaster(id) local i = FPI[id]; return i and W.travel.fps[i] end

P._internals = { offer = offer, makeOpt = makeOpt, options = options, step = step, complete = complete, travel = travel }
