-- RouteScout path planner: picks the fastest sequence of zone sections from your character's current
-- state to level 60. Same rules as the path map prototype. Data comes from RouteScout_World.lua.
local RS = _G.RouteScout
local P = {}
RS.Planner = P

local W                                   -- RouteScoutWorld
local CH, TI, FPI, FPZ, CHBYID = {}, {}, {}, {}, {}
local XPN, PRM
local COMFORTS = {
  harder = { mob = 3, early = 3, label = "Harder" },
  medium = { mob = 2, early = 2, label = "Medium" },
  easier = { mob = 0, early = 0, label = "Easier" },
}
P.COMFORTS = COMFORTS
P.ORDER = { "harder", "medium", "easier" }
local COMF = "medium"
local START_ZONES = { [85] = true, [14] = true, [215] = true, [12] = true, [1] = true, [141] = true }
local HOME = 85
local TIE = 10                            -- minutes: closer than this is within the search's wobble

-- The planner can run long: it yields here so the game keeps drawing (see P.Run).
local budgetStart
local function maybeYield()
  local co, ismain = coroutine.running()
  if co and not ismain and debugprofilestop and budgetStart and debugprofilestop() - budgetStart > 12 then
    coroutine.yield()
    budgetStart = debugprofilestop()
  end
end

---------------------------------------------------------------------------
-- Small helpers
---------------------------------------------------------------------------
local function pace(L) return (L < 40 and 6.8 or 10.7), 20 + math.max(0, L - 14) * 0.43 end
local function mobxp(L) return 45 + 5 * L end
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
  if (c.dungeon or (pc and pc.dungeon)) and RS.Travel then
    local nf = 0
    for _ in pairs(s.fps or {}) do nf = nf + 1 end
    local key = tostring(s.pos) .. ">" .. c.id .. ":" .. sp .. ":" .. nf
    local v = DTC[key]
    if not v then
      local from = pc and cworld(pc, "x")
      local to = cworld(c, "e")
      v = (from and to) and RS.Travel.Time(from, to, { L = s.L, fps = s.fps }) or 1800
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
  local C = COMFORTS[COMF]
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
    local rate = (qx + c.kr * secs * mobxp(s.L) * XR / c.mob) / secs
    for _, x in ipairs(elites) do
      -- (elite kills take ~3x as long but give 2x the XP each)
      if (x.xp + 2 * c.kr * x.tn * mobxp(s.L) * XR / c.mob) / x.t >= rate * 0.8 then
        qs[#qs + 1] = x.q; secs = secs + x.t; qx = qx + x.xp
      end
    end
  end
  -- Extras (slower than this zone's average): worth it when they beat what the time would earn
  -- elsewhere right now (s.xbar: the best other option, or grinding)
  if #extras > 0 and s.xbar then
    for _, x in ipairs(extras) do
      local kill = (x.el and 2 or 1) * c.kr * x.tn * mobxp(s.L) * XR / c.mob
      -- (or it opens up later quests: a chain's first part pays off through what it unlocks)
      if (x.xp + kill) / x.t >= s.xbar or #P.FollowUps(x.q) > 0 then
        qs[#qs + 1] = x.q; secs = secs + x.t; qx = qx + x.xp
      end
    end
  end
  -- Trips to pick up quests elsewhere (a city, the next zone over): there and back from this
  -- section, kept only when those quests pay for the trip too.
  if #tripList > 0 and secs > 0 and RS.Travel and RS.Solve then
    local rate = (qx + c.kr * secs * mobxp(s.L) * XR / c.mob) / secs
    local from = c.e and { c.e[1], c.e[2], c.e[3] }
    for _, g in ipairs(tripList) do
      local to = RS.Solve.World(g.pos[1], g.pos[2], g.pos[3])
      if from and to then
        local ctx = { L = s.L, fps = s.fps }
        local trip = RS.Travel.Time(from, to, ctx) + RS.Travel.Time(to, from, ctx) + 30
        -- or on the way here from the last section (e.g. through a city's zeppelin or flight master)
        local pc = s.path and #s.path > 0 and s.zone ~= c.z and s.pos and CHBYID[s.pos]
        local prev = pc and pc.x and { pc.x[1], pc.x[2], pc.x[3] }
        if prev and pc ~= c then
          local onWay = RS.Travel.Time(prev, to, ctx) + RS.Travel.Time(to, from, ctx) - RS.Travel.Time(prev, from, ctx) + 30
          if onWay < trip then trip = math.max(30, onWay) end
        end
        local t = g.t + trip
        if t < math.huge and (g.xp + c.kr * g.t * mobxp(s.L) * XR / c.mob) / t >= rate * 0.9 then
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
  return secs, math.floor(qx + c.kr * secs * mobxp(s.L) * XR / c.mob + 0.5), qs, stretch
end

-- A dungeon now: its quests you can do (earlier quests done, not grey), their XP, the run's kill
-- XP (shared with the group), and the time: the run (incl. finding a group) plus getting the
-- quests that start outside (on the way here, or a trip from the entrance) and handing them in.
local function dungeonOffer(dc, s)
  local d = dc.d
  if DUNG == "never" or s.L < d.lo - 2 or s.L > d.hi + 2 then return nil end
  local La = s.L + 1
  local qs, qx, ok = {}, 0, {}
  for _, q in ipairs(d.q) do
    local held = s.inLog and s.inLog[q.q]
    if not isDone(s, q.q) and q.req <= La and q.ql >= s.L - 5 then
      local good = true
      if not held then
        if #q.pre > 0 then
          good = false
          for _, p in ipairs(q.pre) do if isDone(s, p) or ok[p] then good = true break end end
        end
        for _, p in ipairs(q.preg) do if not (isDone(s, p) or ok[p]) then good = false end end
      end
      if good then ok[q.q] = true; qs[#qs + 1] = q.q; qx = qx + qxp(q.xp, q.ql, s.L) end
    end
  end
  if #qs < 2 then return nil end
  local extra = 0
  local nf = 0
  for _ in pairs(s.fps or {}) do nf = nf + 1 end
  local ekey = dc.id .. "|" .. tostring(s.pos) .. "|" .. table.concat(qs, ",") .. "|" .. nf .. (s.L < 40 and "s" or "f")
  if DTC[ekey] then extra = DTC[ekey]
  elseif RS.Travel and RS.Solve then
    local pc = CHBYID[s.pos]
    local from = pc and cworld(pc, "x")
    local ent = cworld(dc, "e")
    local ctx = { L = s.L, fps = s.fps }
    local seen = {}
    for _, q in ipairs(d.q) do
      if ok[q.q] and not (s.inLog and s.inLog[q.q]) then
        for _, which in ipairs({ "pick", "turn" }) do
          local p = q[which]
          local key = p and (which .. p[1] .. ":" .. math.floor(p[2] / 5) .. ":" .. math.floor(p[3] / 5))
          if p and not seen[key] then
            seen[key] = true
            local w = RS.Solve.World(p[1], p[2], p[3])
            if w and ent then
              local cost
              if which == "pick" then
                cost = 2 * RS.Travel.Time(ent, w, ctx)
                if from then cost = math.min(cost, RS.Travel.Time(from, w, ctx) + RS.Travel.Time(w, ent, ctx) - RS.Travel.Time(from, ent, ctx)) end
              else
                cost = RS.Travel.Time(ent, w, ctx)          -- on your way out, toward what's next
              end
              extra = extra + math.max(30, cost)
            end
          end
        end
      end
    end
  end
  DTC[ekey] = extra
  local secs = DUNGEON_SECS + extra
  return secs, math.floor(qx + mobxp(s.L) * XR * 75 + 0.5), qs, {}
end

local function makeOpt(s, c, minQ)
  if c.dungeon then
    local secs, xp, qs = dungeonOffer(c, s)
    if not secs then return nil end
    local tr = travel(s, c)
    return { rate = xp / (secs + tr + PRM.SWITCH), c = c, tr = tr, secs = secs, xp = xp, qs = qs, pen = PRM.SWITCH, stretch = {} }
  end
  if c.hi < s.L - 5 or c.lo > s.L + 3 then return nil end
  if c.lo <= 2 and START_ZONES[c.z] and c.z ~= HOME then return nil end
  local secs, xp, qs, stretch = offer(c, s, minQ or (s.zone == c.z and 2 or PRM.MIN_Q))
  if not secs then return nil end
  local tr = travel(s, c)
  local pen = (s.zone == c.z) and 0 or PRM.SWITCH
  return { rate = xp / (secs + tr + pen), c = c, tr = tr, secs = secs, xp = xp, qs = qs, pen = pen, stretch = stretch }
end

local function options(s, limit)
  local out = {}
  for _, c in ipairs(CH) do
    local o = makeOpt(s, c)
    if o then out[#out + 1] = o end
  end
  -- Second look with the extras: a zone's slower quests are still worth it when they beat the
  -- best other choice here (or grinding).
  do
    local best = 0
    for _, o in ipairs(out) do if o.rate > best then best = o.rate end end
    s.xbar = math.max(grindRate(s.L) * 1.1, best * 0.8)
    local have = {}
    for i, o in ipairs(out) do have[o.c] = i end
    for _, c in ipairs(CH) do
      if c.hasX then
        local o = makeOpt(s, c)
        if o then
          local i = have[c]
          if not i then out[#out + 1] = o elseif #o.qs > #out[i].qs then out[i] = o end
        end
      end
    end
    s.xbar = nil
  end
  if #out == 0 then
    -- nothing with a full set of quests: a smaller trip (slower quests included, as long as
    -- they beat grinding) still beats grinding
    s.xbar = grindRate(s.L)
    for _, c in ipairs(CH) do
      local o = makeOpt(s, c, 2)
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

local function complete(s, beam, branch)
  local fr = { s }
  for _ = 1, 400 do
    local all = true
    for _, x in ipairs(fr) do if x.L < 60 then all = false break end end
    if all then
      table.sort(fr, function(a, b) return a.t + a.pen < b.t + b.pen end)
      return fr[1]
    end
    local nx = {}
    for _, x in ipairs(fr) do
      if x.L >= 60 then nx[#nx + 1] = x
      else
        -- Grinding is a last resort: when there's nothing to quest, or as a short top-up (20 min
        -- or less to the next level) that the search keeps only if it pays off later.
        local opts = options(x, branch)
        for _, o in ipairs(opts) do nx[#nx + 1] = step(x, o) end
        local need = ((XPN[x.L] or 0) - x.X) / grindRate(x.L)
        if #opts == 0 and x.L >= 46 and x.L <= 47 and not DBGDONE then
          DBGDONE = true
          local tot = {}
          for _, c in ipairs(CH) do
            if not c.dungeon and c.hi >= x.L - 3 and c.lo <= x.L + 5 then
              for _, e in ipairs(c.q) do
                local q, ql, req, st = e[1], e[2], e[3], e[4]
                local r
                if isDone(x, q) then r = "done" elseif st == 0 then r = "item-start" elseif ql < x.L - 5 then r = "grey"
                elseif req > x.L + 1 then r = "req too high" elseif ql > x.L + 1 + COMFORTS[COMF].early + 2 then r = "quest level too high"
                elseif not (st == c.z or x.zones[st] or e[13]) then r = "start zone not visited"
                else
                  local ok = #e[5] == 0
                  for _, p in ipairs(e[5]) do if isDone(x, p) then ok = true end end
                  r = ok and ("available" .. (e[14] == 1 and " extra" or "") .. (e[12] == 1 and " elite" or "")) or "earlier quest not done"
                end
                tot[r] = (tot[r] or 0) + 1
                if r:find("available") then print("   AV", c.label, q, ql, r) end
              end
            end
          end
          for k, v in pairs(tot) do print("WHY", x.L, k, v) end
        end
        if #opts == 0 or (x.L >= 6 and need <= 1200) then nx[#nx + 1] = grind(x) end
      end
    end
    for _, x in ipairs(nx) do x._p = proj(x) end
    table.sort(nx, function(a, b) return a._p < b._p end)
    fr = {}
    for i = 1, math.min(beam, #nx) do fr[i] = nx[i] end
  end
  return fr[1]
end

-- Follow a path exactly from state s (sections that offer nothing now are skipped).
local function follow(s, segs)
  local x = s
  for _, p in ipairs(segs) do
    if x.L >= 60 then break end
    if p.id == "grind" then x = grind(x)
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
    for _, e in ipairs(c.q) do if e[14] == 1 then c.hasX = true break end end
  end
  for _, list in pairs(byZone) do
    table.sort(list, function(a, b) return a.lo < b.lo end)
    for k, c in ipairs(list) do c.label = #list > 1 and (c.name .. " part " .. k) or c.name end
  end
  -- Dungeons as options: a pseudo-section at the entrance (sections and dungeons share the list)
  DG, DTC = {}, {}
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
  return i and qxp(i.base, i.ql, L) or nil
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
      if x[1] == info.world[1] then
        local d = (x[2] - info.world[2]) ^ 2 + (x[3] - info.world[3]) ^ 2
        if d < bd then bd, pos = d, c.id end
      end
    end
  end
  local inLog = {}
  for _, q in ipairs(info.log or {}) do inLog[q] = true end
  for _, q in ipairs(info.ready or {}) do inLog[q] = "ready" end
  return { t = 0, pen = 0, L = info.level or 1, X = info.xp or 0, pos = pos or CH[1].id, zone = info.zone or HOME,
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
        local alt = follow(step(x, o), {})
        local rest = {}
        for k = #x.path + 1, #best.path do if best.path[k].id ~= o.c.id then rest[#rest + 1] = best.path[k] end end
        local alt2 = follow(step(x, o), rest)
        if alt2.t < alt.t then alt = alt2 end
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
  for _, o in ipairs(list) do
    local alt
    if o.c.id == nextId then alt = best
    else
      local segs = {}
      for _, p in ipairs(rest) do if p.id ~= o.c.id then segs[#segs + 1] = p end end
      alt = follow(step(x, o), segs)
    end
    local nx = step(x, o)
    rows[#rows + 1] = { o = o, d = math.max(0, math.floor((alt.t - best.t) / 60 + 0.5)), best = (o.c.id == nextId),
                        L1 = nx.L, seg = nx.path[#nx.path] }
    maybeYield()
  end
  table.sort(rows, function(a, b) if a.best ~= b.best then return a.best end return a.d < b.d end)
  return { best = best, from = #x.path, rows = rows, start = x, root = s }
end

-- The choice tree: for each of the first n steps of plan res, the chosen section and the best
-- other choices at that point, each with what it does to the whole trip (minutes).
-- Dungeons are judged on the whole trip: the search can over-value a dungeon early on, so the
-- plan without them is tried too and the quicker one wins (unless you picked a dungeon).
function P.Plan(s, picks, prev)
  if DUNG ~= "suggest" or #DG == 0 then return planOnce(s, picks, prev) end
  local a = planOnce(s, picks, prev)
  for _, id in ipairs(picks or {}) do if tostring(id):sub(1, 3) == "dg:" then return a end end
  local hasD = false
  for _, sg in ipairs(a.best.path) do if tostring(sg.id):sub(1, 3) == "dg:" then hasD = true break end end
  if not hasD then return a end
  DUNG = "never"
  local ok, b = pcall(planOnce, s, picks, nil)
  DUNG = "suggest"
  if ok and b and b.best.t < a.best.t - 60 then return b end
  return a
end

function P.Tree(res, n, alts)
  budgetStart = debugprofilestop and debugprofilestop()
  local rows = {}
  local x = res.root
  local best = res.best
  for i = 1, math.min(n, #best.path) do
    local seg = best.path[i]
    local row = { i = i, seg = seg, alts = {} }
    local rest = {}
    for k = i + 1, #best.path do rest[#rest + 1] = best.path[k] end
    if seg.id ~= "grind" then
      for _, o in ipairs(options(x, (alts or 2) + 3)) do
        if #row.alts >= (alts or 2) then break end
        if o.c.id ~= seg.id then
          local segs = {}
          for _, p in ipairs(rest) do if p.id ~= o.c.id then segs[#segs + 1] = p end end
          local nx = step(x, o)
          local alt = follow(nx, segs)
          row.alts[#row.alts + 1] = { id = o.c.id, name = o.c.label or o.c.name, c = o.c, L1 = nx.L, seg = nx.path[#nx.path],
                                      d = math.max(0, math.floor((alt.t - best.t) / 60 + 0.5)) }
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
  local keep, out = COMF, {}
  for _, k in ipairs(P.ORDER) do COMF = k; out[k] = complete(s, 6, 5).t end
  COMF = keep
  return out
end

-- Run fn in a coroutine across frames; cb(result) when finished.
function P.Run(fn, cb)
  local co = coroutine.create(fn)
  local function tick()
    budgetStart = debugprofilestop and debugprofilestop()
    local ok, res = coroutine.resume(co)
    if not ok then
      if RS.RecordError then RS.RecordError("planner", res) end
      if cb then cb(nil, res) end
      return
    end
    if coroutine.status(co) == "dead" then if cb then cb(res) end
    else C_Timer.After(0, tick) end
  end
  tick()
end

-- How to get from section end `posKey` to section c at level L with flight paths fps:
-- nil (walk) or { from = flight node, to = flight node } plus each node's map position.
function P.TravelHow(posKey, L, fps, c)
  local sp = L < 40 and "7" or "10"
  local T = W.travel
  local ci = TI[c.id]
  local row = T["g" .. sp][posKey]
  if not row then return nil end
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
