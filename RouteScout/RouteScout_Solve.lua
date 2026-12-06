-- RouteScout section solver: orders one zone section's remaining work for YOUR character right now:
-- from where you stand, skipping what you've done, knowing what you're carrying, and knowing which
-- turn-ins unlock which follow-ups (so a follow-up whose objectives overlap other work gets done
-- together with it). Pickups come before objectives, objectives before turn-ins, a quest's earlier
-- quest is turned in before its follow-up is picked up, and escorts start right at the pickup.
local RS = _G.RouteScout
local Solve = {}
RS.Solve = Solve
Solve.MIN_SAVE, Solve.MIN_FRAC = 120, 0.05  -- only switch to a new order when it saves this much
Solve.cache, Solve.cacheN = {}, 0

local T_OBJECT, T_NPC, T_TALK = 14, 30, 30
local MERGE_YD = 250

local function world(map, x, y)
  if not (map and x and C_Map and C_Map.GetWorldPosFromMapPos and CreateVector2D) then return nil end
  local ok, cont, v = pcall(C_Map.GetWorldPosFromMapPos, map, CreateVector2D(x / 100, y / 100))
  if not ok or not v then return nil end
  local wx, wy = v:GetXY()
  return { cont, wx, wy }
end
Solve.World = world

local function dist(a, b)
  if not a or not b then return 0 end
  if a[1] ~= b[1] then return 4000 end
  return math.sqrt((a[2] - b[2]) ^ 2 + (a[3] - b[3]) ^ 2)
end

-- Work time of one action, in seconds.
local function workOf(a, L)
  if a.work then return a.work end
  local tkill = 20 + math.max(0, (L or 20) - 14) * 0.43
  if a.k == "pickup" or a.k == "turnin" then return T_NPC end
  if a.k == "talk" or a.k == "explore" then return T_TALK end
  if a.k == "object" then return (a.n or 1) * T_OBJECT end
  if a.k == "kill" then
    local k = a.text and tonumber(a.text:match("~(%d+) kills"))
    return (k or a.n or 1) * tkill
  end
  if a.k == "event" or a.k == "unknown" then
    local m = a.text and tonumber(a.text:match("~(%d+) min"))
    return (m or 4) * 60
  end
  return 0
end

-- secSteps: the section's step list (RouteScoutSections[id]); want: set of quest ids to do;
-- ctx = { log = {q = entry}, done = function(q), start = {cont, x, y}, L = level,
--         extra = { action, ... } (turn-ins to fit in), pre = function(q) -> {ids}, {ids} }
-- Returns the ordered steps (same shape the guide uses) and the final world position.
function Solve.Section(secSteps, want, ctx)
  local log, done = ctx.log or {}, ctx.done or function() return false end
  local speed = (ctx.L or 1) < 40 and 6.8 or 10.7
  local stops, notesFor = {}, {}
  local byQ, doneAt = {}, {}
  local function add(a, order)
    local q = a.q
    local held = log[q] ~= nil
    local e = log[q]
    local objectivesDone = e and (e.done or (e.obj and #e.obj > 0 and (function()
      for _, o in ipairs(e.obj) do if o[3] ~= 1 then return false end end
      return true end)()))
    if done(q) then return end
    if a.k == "pickup" and held then return end
    if a.k == "turnin" and byQ[q] and byQ[q].turnin then return end
    if a.k ~= "pickup" and a.k ~= "turnin" and objectivesDone then return end
    local work, progress = workOf(a, ctx.L), 0
    if a.k ~= "pickup" and a.k ~= "turnin" and e and a.target then
      -- this objective on its own: skip it when it's done, count only what's left when started
      local needle = a.target:lower()
      for _, o in ipairs(e.obj or {}) do
        if (o[4] or ""):lower():find(needle, 1, true) then
          if o[3] == 1 then
            doneAt[q] = doneAt[q] or {}
            table.insert(doneAt[q], { w = world(a.map, a.x, a.y), map = a.map, x = a.x, y = a.y })
            return
          end
          if (o[2] or 0) > 0 and (o[1] or 0) > 0 then
            progress = o[1] / o[2]
            work = work * (1 - progress)
          end
          break
        end
      end
    end
    local s = { q = q, kind = (a.k == "pickup" and "pickup") or (a.k == "turnin" and "turnin") or "obj",
                acts = { a }, pos = world(a.map, a.x, a.y), work = work, progress = progress, order = order }
    stops[#stops + 1] = s
    byQ[q] = byQ[q] or { objs = {} }
    if s.kind == "pickup" then byQ[q].pickup = s
    elseif s.kind == "turnin" then byQ[q].turnin = s
    else table.insert(byQ[q].objs, s) end
  end
  local order = 0
  for _, st in ipairs(secSteps) do
    for _, a in ipairs(st.actions) do
      order = order + 1
      if a.q and a.q > 0 and want[a.q] then
        if a.k == "note" then notesFor[a.q] = notesFor[a.q] or {}; table.insert(notesFor[a.q], a)
        else add(a, order) end
      end
    end
  end
  for _, a in ipairs(ctx.extra or {}) do order = order + 1; add(a, order) end
  for q, list in pairs(notesFor) do
    local b = byQ[q]
    local first = b and (b.objs[1] or b.pickup or b.turnin)
    if first then for _, n in ipairs(list) do table.insert(first.acts, n) end end
  end
  -- Escorts/events start at the pickup: glue them on (start at the pickup, end where the event ends).
  for q, b in pairs(byQ) do
    if b.pickup then
      for i = #b.objs, 1, -1 do
        local o = b.objs[i]
        if o.acts[1].k == "event" then
          for _, a in ipairs(o.acts) do table.insert(b.pickup.acts, a) end
          b.pickup.work = b.pickup.work + o.work
          b.pickup.endpos = o.pos
          o.dead = true
          table.remove(b.objs, i)
        end
      end
    end
  end
  local live = {}
  for _, s in ipairs(stops) do if not s.dead then live[#live + 1] = s end end
  stops = live
  -- Precedence: pickup -> objectives -> turn-in; earlier quest's turn-in -> follow-up's pickup.
  for _, s in ipairs(stops) do s.preds = {} end
  for q, b in pairs(byQ) do
    for _, o in ipairs(b.objs) do if b.pickup then table.insert(o.preds, b.pickup) end end
    if b.turnin then
      if b.pickup then table.insert(b.turnin.preds, b.pickup) end
      for _, o in ipairs(b.objs) do table.insert(b.turnin.preds, o) end
    end
    if b.pickup and ctx.pre then
      local pre, preg = ctx.pre(q)
      for _, p in ipairs(pre or {}) do if byQ[p] and byQ[p].turnin then table.insert(b.pickup.preds, byQ[p].turnin) end end
      for _, p in ipairs(preg or {}) do if byQ[p] and byQ[p].turnin then table.insert(b.pickup.preds, byQ[p].turnin) end end
    end
  end
  -- explicit order across quests (a dungeon run after every pick-up, turn-ins after the run)
  do
    local runStop = {}
    for _, x in ipairs(stops) do if x.acts[1].k == "dungeon" then runStop[x.q] = x end end
    for _, x in ipairs(stops) do
      local a = x.acts[1]
      if a.after and runStop[a.after] and x ~= runStop[a.after] then table.insert(x.preds, runStop[a.after]) end
      if a.before and runStop[a.before] and x ~= runStop[a.before] then table.insert(runStop[a.before].preds, x) end
    end
  end
  if #stops == 0 then return {}, ctx.start, 0, { keys = {} } end
  -- a name for each stop that stays the same between calls (to remember an order)
  local seen = {}
  for _, x in ipairs(stops) do
    local a0 = x.acts[1]
    local k = string.format("%d:%s:%d:%d", x.q, x.kind, math.floor((a0.x or 0) * 10), math.floor((a0.y or 0) * 10))
    seen[k] = (seen[k] or 0) + 1
    if seen[k] > 1 then k = k .. "#" .. seen[k] end
    x.key = k
  end
  local byKey = {}
  for _, x in ipairs(stops) do byKey[x.key] = x end
  local start = ctx.start or stops[1].pos
  -- Getting from one stop to the next: on foot nearby; across zones the travel module also tries
  -- flights and your hearthstone (only when it's off cooldown by then; using it starts the cooldown).
  local H = ctx.hearth
  local memo = {}
  local function hop(a, b, t, hr)
    if not a or not b then return 0, nil end
    local d = dist(a, b)
    if not ctx.travel or (a[1] == b[1] and d < 2000) then return d * 1.25 / speed, nil end
    local avail = H and t >= (hr or 0)
    local ma = memo[a]; if not ma then ma = {}; memo[a] = ma end
    local mb = ma[b]; if not mb then mb = {}; ma[b] = mb end
    local k = avail and 1 or 2
    if not mb[k] then
      local secs, how = ctx.travel(a, b, avail and H or nil)
      mb[k] = { secs, how }
    end
    return mb[k][1], mb[k][2]
  end
  local function cost(route)
    local c, at, hr = 0, start, H and H.readyAt or 0
    for _, s in ipairs(route) do
      local tt, how = hop(at, s.pos, c, hr)
      if how and how.mode == "hearth" then hr = c + tt + (H.cd or 3600) end
      c = c + tt + s.work
      at = s.endpos or s.pos or at
    end
    -- end toward where you go next (the next zone part, the town on the way)
    if ctx.finish then c = c + (hop(at, ctx.finish, c, hr)) end
    return c
  end
  -- the place a stop may go: after everything it needs, before everything that needs it
  local function bounds(route, s)
    local lo, hi = 1, #route + 1
    for i, r in ipairs(route) do
      for _, p in ipairs(s.preds) do if r == p and i + 1 > lo then lo = i + 1 end end
      for _, p in ipairs(r.preds) do if p == s and i < hi then hi = i end end
    end
    return lo, math.max(lo, hi)
  end
  local function insertCheapest(route, s)
    local lo, hi = bounds(route, s)
    local bestI, bestC
    for i = lo, hi do
      table.insert(route, i, s)
      local c = cost(route)
      table.remove(route, i)
      if not bestC or c < bestC then bestC, bestI = c, i end
    end
    table.insert(route, bestI, s)
  end
  local function topoOrder(list)
    table.sort(list, function(a, b) return a.order < b.order end)
    local topo, placed, inList = {}, {}, {}
    for _, x in ipairs(list) do inList[x] = true end
    while #topo < #list do
      local moved = false
      for _, x in ipairs(list) do
        if not placed[x] then
          local ok = true
          for _, p in ipairs(x.preds) do if inList[p] and not placed[p] then ok = false break end end
          if ok then placed[x] = true; topo[#topo + 1] = x; moved = true; break end
        end
      end
      if not moved then for _, x in ipairs(list) do if not placed[x] then placed[x] = true; topo[#topo + 1] = x end end end
    end
    return topo
  end

  -- 2) move runs of 1-3 stops to better spots while it helps (keeps every rule)
  local function improve(route)
  local succ = {}
  for _, x in ipairs(route) do for _, p in ipairs(x.preds) do succ[p] = succ[p] or {}; table.insert(succ[p], x) end end
  local cur = cost(route)
  for _ = 1, 4 do
    local improved = false
    for len = 1, 3 do
      local i = 1
      while i + len - 1 <= #route do
        local run, inRun = {}, {}
        for _ = 1, len do local x = table.remove(route, i); run[#run + 1] = x; inRun[x] = true end
        -- where the run may go: after everything it needs, before everything that needs it
        local idx = {}
        for k, x in ipairs(route) do idx[x] = k end
        local lo, hi = 1, #route + 1
        for _, x in ipairs(run) do
          for _, p in ipairs(x.preds) do if idx[p] and idx[p] + 1 > lo then lo = idx[p] + 1 end end
          for _, n in ipairs(succ[x] or {}) do if idx[n] and idx[n] < hi then hi = idx[n] end end
        end
        local bestI, bestC = i, nil
        for j = lo, hi do
          if j ~= i then
            for k = 1, len do table.insert(route, j + k - 1, run[k]) end
            local c = cost(route)
            if c < cur - 0.5 and (not bestC or c < bestC) then bestC, bestI = c, j end
            for _ = 1, len do table.remove(route, j) end
          end
        end
        for k = 1, len do table.insert(route, bestI + k - 1, run[k]) end
        if bestC then cur = bestC; improved = true end
        i = i + 1
      end
    end
    if not improved then break end
  end
  return route
  end

  -- The best order we can find from here (remembered for the same stops and start).
  local function fresh()
    local keyT = { start and string.format("%d:%d:%d", start[1] or 0, math.floor((start[2] or 0) / 40), math.floor((start[3] or 0) / 40)) or "-" }
    for _, x in ipairs(stops) do keyT[#keyT + 1] = x.key end
    keyT[#keyT + 1] = H and (H.readyAt <= 0 and "H" or "h") or "-"
    keyT[#keyT + 1] = ctx.quick and "q" or "f"
    keyT[#keyT + 1] = ctx.finish and string.format("%d:%d:%d", ctx.finish[1] or 0, math.floor((ctx.finish[2] or 0) / 100), math.floor((ctx.finish[3] or 0) / 100)) or "-"
    local ck = table.concat(keyT, ",")
    local hit = Solve.cache[ck]
    if hit then
      local r = {}
      for _, k in ipairs(hit) do r[#r + 1] = byKey[k] end
      return r
    end
    local route = {}
    for _, x in ipairs(topoOrder(stops)) do insertCheapest(route, x) end
    if not ctx.quick then improve(route) end
    local keys = {}
    for _, x in ipairs(route) do keys[#keys + 1] = x.key end
    Solve.cacheN = Solve.cacheN + 1
    if Solve.cacheN > 60 then Solve.cache, Solve.cacheN = {}, 0 end
    Solve.cache[ck] = keys
    return route
  end

  -- The order you're already following, with anything new slotted in where it costs least.
  local function kept(keys)
    local route, used = {}, {}
    for _, k in ipairs(keys) do
      local x = byKey[k]
      if x and not used[x] then used[x] = true; route[#route + 1] = x end
    end
    local idx = {}
    for i, x in ipairs(route) do idx[x] = i end
    for i, x in ipairs(route) do
      for _, p in ipairs(x.preds) do if idx[p] and idx[p] > i then return nil end end
    end
    local new = {}
    for _, x in ipairs(stops) do if not used[x] then new[#new + 1] = x end end
    for _, x in ipairs(topoOrder(new)) do insertCheapest(route, x) end
    return route, #new
  end

  local route, info = nil, { switched = false }
  local freshR = fresh()
  local freshC = cost(freshR)
  if ctx.keep and not ctx.force then
    local k, added = kept(ctx.keep)
    if k then
      local keptC = cost(k)
      -- the other candidate: the better of a fresh order and your order with a few stops moved
      local moved = {}
      for n, x in ipairs(k) do moved[n] = x end
      improve(moved)
      local movedC = cost(moved)
      if movedC <= freshC + 30 then freshR, freshC = moved, movedC end
      info.added = added
      local saves = keptC - freshC
      info.keptC, info.freshC = keptC, freshC
      if not (ctx.hold and added == 0) and saves >= math.max(Solve.MIN_SAVE, keptC * Solve.MIN_FRAC) then
        route, info.switched, info.saved = freshR, true, saves
      else
        route = k
      end
    else
      route, info.switched = freshR, true
    end
  else
    route = freshR
    if ctx.keep and ctx.force then info.switched = true end
  end
  -- Vendor-bought items: use the vendor that's on your way between the stops around it.
  do
    local V = _G.RouteScoutWorld and _G.RouteScoutWorld.vend
    for i, x in ipairs(route) do
      local a = x.acts[1]
      local alts = V and a.k == "buy" and a.target and V[a.target]
      if alts then
        local before = (i > 1 and (route[i - 1].endpos or route[i - 1].pos)) or start
        local after = route[i + 1] and route[i + 1].pos
        local best, bc
        for _, v in ipairs(alts) do
          local w = world(v[1], v[2], v[3])
          if w then
            local c = dist(before, w) + (after and dist(w, after) or 0)
            if not bc or c < bc then best, bc = { v, w }, c end
          end
        end
        if best and best[2] ~= x.pos then
          local a0 = {}
          for k, val in pairs(a) do a0[k] = val end
          a0.map, a0.x, a0.y = best[1][1], best[1][2], best[1][3]
          a0.text = string.format("Buy %d %s from %s", a.n or 1, a.target, best[1][4] or "a vendor")
          x.acts[1], x.pos = a0, best[2]
        end
      end
    end
  end
  -- Something you've started and are standing next to comes first (unless it's a long job and
  -- barely begun): never walk away from 2 of 3 shackles.
  if ctx.here then
    local front, rest = {}, {}
    for _, x in ipairs(route) do
      local near = x.pos and dist(ctx.here, x.pos) <= 250
      for _, sp in ipairs(x.kind == "obj" and x.progress > 0 and not near and x.acts[1].spots or {}) do
        local w = world(sp[1], sp[2], sp[3])
        if w and dist(ctx.here, w) <= 250 then near = true break end
      end
      -- (or: you just finished another objective of the same quest right here; its mobs are
      -- often mixed in with these, whatever the spawn data's main spot says)
      if not near and x.kind == "obj" and x.progress > 0 and x.work <= 300 then
        for _, d in ipairs(doneAt[x.q] or {}) do
          if d.w and dist(ctx.here, d.w) <= 300 then
            near = true
            -- point the step where you are, not at the spawn data's main spot
            local a0 = {}
            for k, v in pairs(x.acts[1]) do a0[k] = v end
            a0.map, a0.x, a0.y = d.map, d.x, d.y
            a0.text = (a0.text or "") .. " - finish it here, they're mixed in"
            x.acts[1], x.pos = a0, d.w
            break
          end
        end
      end
      if x.kind == "obj" and x.progress > 0 and near
         and (x.work <= 300 or x.progress >= 0.5) then front[#front + 1] = x
      else rest[#rest + 1] = x end
    end
    if #front > 0 and #rest > 0 then
      route = front
      for _, x in ipairs(rest) do route[#route + 1] = x end
    end
  end
  local cur = cost(route)
  info.keys = {}
  for _, x in ipairs(route) do info.keys[#info.keys + 1] = x.key end
  info.first = route[1] and route[1].acts[1]

  -- 3) group stops that are next to each other into steps
  local steps, last = {}, nil
  local at, el, hr = start, 0, H and H.readyAt or 0
  for _, s in ipairs(route) do
    local a0 = s.acts[1]
    local tt, how = hop(at, s.pos, el, hr)
    el = el + tt
    if how and how.mode == "hearth" then
      hr = el + (H.cd or 3600)
      local inn = how.inn or {}
      steps[#steps + 1] = { map = inn.ui, x = inn.x, y = inn.y, dt = el - tt, actions = { { k = "hearth", q = 0, quest = "",
        map = inn.ui, x = inn.x, y = inn.y, text = string.format("Use your Hearthstone (to %s)", inn.inn or inn.name or "your inn") } } }
      last = nil
    elseif how and how.mode == "fly" then
      steps[#steps + 1] = { map = how.from.ui, x = how.from.x, y = how.from.y, dt = el - tt, actions = { { k = "fly", q = 0, quest = "",
        map = how.from.ui, x = how.from.x, y = how.from.y, lmap = how.to.ui, lx = how.to.x, ly = how.to.y,
        text = string.format("Fly from %s to %s", how.from.name or "?", how.to.name or "?") } } }
      last = nil
    end
    if last and last.w and s.pos and dist(last.w, s.pos) <= MERGE_YD then
      for _, a in ipairs(s.acts) do table.insert(last.actions, a) end
    else
      last = { map = a0.map, x = a0.x, y = a0.y, actions = {}, w = s.pos, dt = el }
      for _, a in ipairs(s.acts) do table.insert(last.actions, a) end
      steps[#steps + 1] = last
    end
    el = el + s.work
    at = s.endpos or s.pos or at
  end
  for _, st in ipairs(steps) do st.w = nil end
  return steps, at, cur, info
end
