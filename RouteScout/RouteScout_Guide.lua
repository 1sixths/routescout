-- RouteScout guide: shows the planner's route one step at a time, ticks steps off
-- automatically from your quest log, and records predicted vs actual time per step.

local RS = _G.RouteScout
local G = {}
RS.Guide = G

local fmt, floor = string.format, math.floor
local frame, title, sub, grip
local rows = {}
local MIN_W, DEFAULT_W = 320, 450

local activeRoute
local function route() return activeRoute end
local function state()
  RouteScoutDB.guides = RouteScoutDB.guides or {}
  local key = UnitName("player") or "?"
  RouteScoutDB.guides[key] = RouteScoutDB.guides[key] or {}
  return RouteScoutDB.guides[key]
end

-- Pick this character's route: by name first, then class + race.
local function findRoute()
  -- The path (your picks + the planner's suggestion) comes first when there is one.
  if RS.Path and RS.Path.Route then
    local ok, r = pcall(RS.Path.Route)
    if ok and r then return r end
  end
  local list = _G.RouteScoutRoutes or (_G.RouteScoutRoute and { _G.RouteScoutRoute }) or {}
  local name = UnitName("player")
  local _, class = UnitClass("player")
  local _, race = UnitRace("player")
  local undead = { Scourge = true, Undead = true }
  for _, r in ipairs(list) do if r.name and r.name == name then return r end end
  for _, r in ipairs(list) do
    if not r.name and r.class == class and (r.race == race or (undead[race] and undead[r.race])) then return r end
  end
end

local function safe(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, a, b = pcall(fn, ...)
  if ok then return a, b end
end

local function currentMap()
  return C_Map and safe(C_Map.GetBestMapForUnit, "player")
end

local function completed(q)
  if C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted then
    return safe(C_QuestLog.IsQuestFlaggedCompleted, q) and true or false
  end
  return false
end

---------------------------------------------------------------------------
-- Positions in yards (world coordinates), for "in area" and nearest-edge pointing
---------------------------------------------------------------------------
local function toWorld(map, x, y)
  if not (C_Map and C_Map.GetWorldPosFromMapPos and CreateVector2D) then return nil end
  local cont, v = safe(C_Map.GetWorldPosFromMapPos, map, CreateVector2D(x / 100, y / 100))
  if not cont or not v then return nil end
  local wx, wy = v:GetXY()
  return cont, wx, wy
end

local function playerWorld()
  local map = currentMap()
  if not map then return nil end
  local p = C_Map and safe(C_Map.GetPlayerMapPosition, map, "player")
  if not p then return nil end
  local x, y = p:GetXY()
  return toWorld(map, x * 100, y * 100)
end

local function distanceTo(map, x, y)
  local c1, ax, ay = playerWorld()
  local c2, bx, by = toWorld(map, x, y)
  if not c1 or not c2 or c1 ~= c2 then return nil end
  return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2), c1, ax, ay, bx, by
end

local function toMap(cont, wx, wy, map)
  if not (C_Map and C_Map.GetMapPosFromWorldPos and CreateVector2D) then return nil end
  local _, v = safe(C_Map.GetMapPosFromWorldPos, cont, CreateVector2D(wx, wy), map)
  if not v then return nil end
  local x, y = v:GetXY()
  return x * 100, y * 100
end

---------------------------------------------------------------------------
-- Quest progress
---------------------------------------------------------------------------
local function objectiveFor(a, log)
  local entry = log[a.q]
  if not entry or not a.target then return nil end
  local needle = a.target:lower()
  for _, o in ipairs(entry.obj or {}) do
    if (o[4] or ""):lower():find(needle, 1, true) then return o end
  end
end

-- Is one action done, given a fresh read of the quest log?
local function actionDone(a, log)
  if a.k == "note" then return true end
  if a.k == "dungeon" and a.dgid then
    -- a run for its final boss (no quests, or out-leveled): done once the boss is down
    local killed = RS.Path and RS.Path.BossDown and RS.Path.BossDown(a.dgid)
    if killed then return true end
    if not a.qs or #a.qs == 0 then return false end
  end
  if a.k == "dungeon" then
    -- done when every quest of the run has its objectives done (or is handed in)
    for _, q in ipairs(a.qs or { a.q }) do
      if not completed(q) then
        local e = log and log[q]
        if not e then return false end
        if not e.done then
          if not (e.obj and #e.obj > 0) then return false end
          for _, o in ipairs(e.obj) do if o[3] ~= 1 then return false end end
        end
      end
    end
    return true
  end
  if a.k == "sethearth" then
    local b = RS.Travel and RS.Travel.Bind()
    return b ~= nil and b.inn == a.inn
  end
  if a.k == "train" then return (RS.TrainedLevel and RS.TrainedLevel() or 0) >= (a.trainedFor or 0) end
  if a.k == "hearth" then
    if a.x then local d = distanceTo(a.map, a.x, a.y); if d then return d < 100 end end
    return currentMap() == a.map
  end
  if a.k == "goto" then
    -- Arrived once you're anywhere in that zone: the next steps point you to the actual quests.
    return currentMap() == a.map
  end
  if a.k == "boat" then
    -- across: closer to where it lands than to the dock you leave from
    local dl = a.lmap and distanceTo(a.lmap, a.lx, a.ly)
    local dd = a.map and distanceTo(a.map, a.x, a.y)
    if dl and dd then return dl < dd end
    return a.lmap ~= nil and currentMap() == a.lmap
  end
  if a.k == "fly" then
    -- Done once you've landed (or got there another way): closer to the landing point than to
    -- the flight master you'd leave from, and not in the air.
    if UnitOnTaxi and safe(UnitOnTaxi, "player") then return false end
    local dl = a.lmap and distanceTo(a.lmap, a.lx, a.ly)
    local dd = distanceTo(a.map, a.x, a.y)
    if dl and dd then return dl < dd end
    return a.lmap ~= nil and currentMap() == a.lmap and currentMap() ~= a.map
  end
  if a.k == "fp" then
    local s = RouteScoutDB.guides and RouteScoutDB.guides[UnitName("player") or "?"]
    if s and s.fpDone and s.fpDone[a.node] then return true end
    local known = RS.KnowsFlightPath and RS.KnowsFlightPath(a.node, a.text)
    if known then
      if s then s.fpDone = s.fpDone or {}; s.fpDone[a.node] = true end
      return true
    end
    return false
  end
  if a.k == "dungeon" then
    for _, q in ipairs(a.qs or {}) do
      if not completed(q) then
        local e = log[q]
        if not e or #(e.obj or {}) == 0 then return false end
        for _, o in ipairs(e.obj) do if o[3] ~= 1 then return false end end
      end
    end
    return true
  end
  if completed(a.q) then return true end
  local entry = log[a.q]
  if a.k == "pickup" then return entry ~= nil end
  if a.k == "turnin" then return false end
  if not entry then return false end
  -- The game says the quest is complete: every objective counts as done, whatever its wording
  -- (e.g. "defeat" bosses that never die, event objectives).
  if entry.done then return true end
  local o = objectiveFor(a, log)
  if o then return o[3] == 1 end
  local objs = entry.obj or {}
  if #objs == 0 then return false end
  for _, x in ipairs(objs) do if x[3] ~= 1 then return false end end
  return true
end

-- " (2/6)" style progress, using the game's own counts.
local function progressText(a, log)
  if a.k == "pickup" or a.k == "turnin" or a.k == "hearth" or a.k == "note" or a.k == "fly" or a.k == "boat" or a.k == "fp" or a.k == "goto" or a.k == "train" or a.k == "sethearth" or a.k == "dungeon" then return "" end
  local o = objectiveFor(a, log)
  if o and o[2] and o[2] > 0 then
    local color = (o[3] == 1) and "|cff00ff00" or (o[1] > 0 and "|cffffd100" or "|cffaaaaaa")
    return fmt(" %s(%d/%d)|r", color, o[1], o[2])
  end
  local e = log[a.q]
  if e and e.obj and #e.obj > 1 then
    local done = 0
    for _, x in ipairs(e.obj) do if x[3] == 1 then done = done + 1 end end
    return fmt(" |cffaaaaaa(%d/%d objectives)|r", done, #e.obj)
  end
  return ""
end

-- The route's count can be wrong (QuestieDB text); show the game's count instead.
local function labelFor(a, log)
  local text = a.text
  local o = objectiveFor(a, log)
  if o and a.n and o[2] and o[2] > 0 and o[2] ~= a.n then
    text = text:gsub("(%a+ )" .. a.n .. "( )", "%1" .. o[2] .. "%2", 1)
  end
  return text
end

---------------------------------------------------------------------------
-- Waypoints
---------------------------------------------------------------------------
local tomtomUid, lastKey, lastSet

local function clearWaypoint()
  if tomtomUid and TomTom and TomTom.RemoveWaypoint then pcall(TomTom.RemoveWaypoint, TomTom, tomtomUid) end
  tomtomUid, lastKey, lastSet = nil, nil, nil
  if C_Map and C_Map.ClearUserWaypoint then pcall(C_Map.ClearUserWaypoint) end
end

-- The game's gold waypoint pin can cover the quest marker under it: draw it smaller
-- (RouteScoutDB.settings.pinScale, default 60%; /rscout pin <percent>).
function RS.Guide.ScalePin()
  local sc = (RouteScoutDB.settings and RouteScoutDB.settings.pinScale) or 0.6
  local wm = _G.WorldMapFrame
  if wm and wm.EnumeratePinsByTemplate then
    for _, tpl in ipairs({ "WaypointLocationPinTemplate", "WaypointLocationDataProviderPinTemplate" }) do
      local ok, it = pcall(wm.EnumeratePinsByTemplate, wm, tpl)
      if ok and it then for pin in it do pcall(pin.SetScale, pin, sc) end end
    end
  end
end
if _G.WaypointLocationPinMixin and hooksecurefunc then
  pcall(hooksecurefunc, WaypointLocationPinMixin, "OnAcquired", function(pin)
    pcall(pin.SetScale, pin, (RouteScoutDB and RouteScoutDB.settings and RouteScoutDB.settings.pinScale) or 0.6)
  end)
end

local function setWaypoint(map, x, y, label, radius)
  if RS.Log then RS.Log("WP", map, string.format("%.1f,%.1f", x, y), (label or ""):sub(1, 60)) end
  if TomTom and TomTom.AddWaypoint then
    if tomtomUid and TomTom.RemoveWaypoint then pcall(TomTom.RemoveWaypoint, TomTom, tomtomUid) end
    local ok, uid = pcall(TomTom.AddWaypoint, TomTom, map, x / 100, y / 100,
      { title = "RouteScout: " .. (label or "next"), persistent = false,
        arrivaldistance = radius and math.max(15, radius) or nil, cleardistance = 0 })
    tomtomUid = ok and uid or nil
  end
  if C_Map and C_Map.SetUserWaypoint and UiMapPoint and UiMapPoint.CreateFromCoordinates then
    pcall(function()
      C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(map, x / 100, y / 100))
      if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then C_SuperTrack.SetSuperTrackedUserWaypoint(true) end
      RS.Guide.ScalePin()
    end)
  end
end

-- Where to point: the first unfinished action with a location. Returns (action, map, x, y, inArea).
local function target(step, log)
  for _, a in ipairs(step.actions) do
    if a.x and a.k ~= "hearth" and a.k ~= "note" and not actionDone(a, log) then
      local map = a.map or step.map
      if not a.r then return a, map, a.x, a.y, false end
      local d, cont, px, py, cx, cy = distanceTo(map, a.x, a.y)
      if not d then return a, map, a.x, a.y, false end
      if d > a.r then
        -- Outside the area: point at its nearest edge rather than its middle.
        local f = a.r / d
        local ex, ey = toMap(cont, cx + (px - cx) * f, cy + (py - cy) * f, map)
        if ex then return a, map, ex, ey, false end
        return a, map, a.x, a.y, false
      end
      -- Inside: point at the nearest known spawn spot, if we have them.
      local best, bd
      for _, sp in ipairs(a.spots or {}) do
        local sd = distanceTo(sp[1], sp[2], sp[3])
        if sd and sd > 15 and (not bd or sd < bd) then best, bd = sp, sd end
      end
      if best then return a, best[1], best[2], best[3], true end
      return a, map, a.x, a.y, true
    end
  end
  return nil
end

local function pointAt(step, log)
  local a, map, x, y, inArea = target(step, log)
  if not a then
    clearWaypoint()                -- e.g. "Use your Hearthstone": nowhere to point
    return nil
  end
  local key = map .. ":" .. floor(x * 10) .. ":" .. floor(y * 10)
  local moved = true
  if lastSet and lastSet[1] == map then
    local c1, ax, ay = toWorld(map, x, y)
    local c2, bx, by = toWorld(lastSet[1], lastSet[2], lastSet[3])
    if c1 and c2 and c1 == c2 and math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2) < 40 then moved = false end
  end
  if key ~= lastKey and moved then
    lastKey, lastSet = key, { map, x, y }
    setWaypoint(map, x, y, a.text, a.r)
  end
  return a, x, y, inArea
end

---------------------------------------------------------------------------
-- "Ready here": turn-ins you can do at the NPC you're standing next to, and pickups
-- the NPC you're talking to offers that the route would otherwise collect later.
---------------------------------------------------------------------------
local function questComplete(q, log)
  local e = log[q]
  if not e then return false end
  if e.done then return true end
  local objs = e.obj or {}
  for _, o in ipairs(objs) do if o[3] ~= 1 then return false end end
  return true
end

local function stepHas(step, k, q)
  for _, a in ipairs(step.actions) do if a.k == k and a.q == q then return true end end
end

local function readyHere(step, log)
  local extra, r = {}, route()
  for q, t in pairs(r.turnins or {}) do
    if log[q] and questComplete(q, log) and not stepHas(step, "turnin", q) then
      local d = distanceTo(t.map, t.x, t.y)
      if d and d < 45 then extra[#extra + 1] = fmt("|cff66ff66Also turn in now:|r '%s' to %s", t.quest, t.npc) end
    end
  end
  local off = RS.lastOffer
  if off and GetTime() - off.time < 30 then
    for _, q in ipairs(off.ids or {}) do
      if not log[q] and not completed(q) and not stepHas(step, "pickup", q) then
        for i = state().index + 1, #r.steps do
          if stepHas(r.steps[i], "pickup", q) then
            local name = (C_QuestLog and safe(C_QuestLog.GetTitleForQuestID, q)) or ("quest " .. q)
            extra[#extra + 1] = fmt("|cff66ff66Also pick up now:|r '%s' (planned for step %d)", name, i)
            break
          end
        end
      end
    end
  end
  return extra
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------
local function elapsed()
  local s = state()
  return s.startEpoch and (time() - s.startEpoch) or 0
end

local function minutes(sec) return fmt("%dm", floor(sec / 60 + 0.5)) end

local function row(i)
  if not rows[i] then
    local fs = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    local sty = RS.Style
    if sty and sty.IsModern() then sty.Text(fs) end
    fs:SetJustifyH("LEFT")
    fs:SetWordWrap(true)
    if fs.SetNonSpaceWrap then fs:SetNonSpaceWrap(true) end
    rows[i] = fs
  end
  return rows[i]
end

local function layout(lines)
  local w = frame:GetWidth()
  title:SetWidth(w - 16); sub:SetWidth(w - 16)
  local y = -8 - title:GetStringHeight() - 2 - sub:GetStringHeight() - 6
  for i, text in ipairs(lines) do
    local fs = row(i)
    fs:ClearAllPoints()
    fs:SetPoint("TOPLEFT", 10, y)
    fs:SetWidth(w - 20)
    fs:SetText(text)
    fs:Show()
    y = y - fs:GetStringHeight() - 3
  end
  for i = #lines + 1, #rows do rows[i]:SetText(""); rows[i]:Hide() end
  frame:SetHeight(-y + 34)
end

function G.Render()
  local r = route()
  if not frame or not r then return end
  local s = state()
  local step = r.steps[s.index]
  if not step then
    title:SetText("RouteScout - route finished")
    sub:SetText("Send your saved file to get the next stretch planned.")
    clearWaypoint()
    return layout({})
  end
  local log = RS.ReadQuestLog()
  title:SetText(fmt("RouteScout  |cffffd100Step %d/%d|r  (plan: L%d)", s.index, #r.steps, step.level))
  local actual = elapsed()
  local delta = actual - step.t
  local a, tx, ty, inArea = pointAt(step, log)
  local where = (step.spots or 1) > 1 and "Do all of these in this area. Next:" or step.zone
  if a then
    sub:SetText(fmt("%s %.0f, %.0f   plan %s | you %s (%s%s)", where, tx, ty,
      minutes(step.t), minutes(actual), delta >= 0 and "+" or "-", minutes(math.abs(delta))))
  else
    sub:SetText(fmt("%s   plan %s | you %s", step.zone, minutes(step.t), minutes(actual)))
  end
  local lines = {}
  for _, act in ipairs(step.actions) do
    local done = actionDone(act, log)
    local text = labelFor(act, log) .. progressText(act, log)
    if act.tag then text = text .. " |cff99ccff(" .. act.tag .. ")|r" end
    if act == a and inArea then text = text .. " |cff66ff66(in area)|r" end
    if act.k ~= "pickup" and act.k ~= "turnin" and act.k ~= "hearth" and act.quest ~= "" then
      text = text .. " |cff888888- " .. act.quest .. "|r"
    end
    lines[#lines + 1] = (done and "|cff00ff00[x]|r " or "|cffffffff[ ]|r ") .. text
  end
  for _, e in ipairs(readyHere(step, log)) do lines[#lines + 1] = e end
  if r.banner and not (a and a.k == "train") then lines[#lines + 1] = "|cffffd100" .. r.banner .. "|r" end
  layout(lines)
end

local function stepDone(step, log)
  for _, a in ipairs(step.actions) do
    if not actionDone(a, log) then return false end
  end
  return true
end

local function goTo(index, reason)
  local r, s = route(), state()
  index = math.max(1, math.min(index, #r.steps + 1))
  if index ~= s.index then
    RS.Log("STEP", s.index, reason or "", r.steps[s.index] and r.steps[s.index].t or "", elapsed())
    s.index = index
    lastKey = nil
  end
  -- Going back (or jumping) to a step that's already done shouldn't bounce straight forward again:
  -- hold there until you press Next.
  s.hold = nil
  if (reason == "prev" or reason == "jump") and r.steps[index] and stepDone(r.steps[index], RS.ReadQuestLog()) then
    s.hold = index
  end
  G.Render()
end

function G.Check()
  local r = route()
  if not r then return end
  local s = state()
  local log = RS.ReadQuestLog()
  while r.steps[s.index] and s.hold ~= s.index and stepDone(r.steps[s.index], log) do
    RS.Log("STEP", s.index, "done", r.steps[s.index].t, elapsed())
    s.index = s.index + 1
    lastKey = nil
  end
  G.Render()
end

local function makeButton(parent, label, x, onClick)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(52, 20)
  b:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", x, 6)
  b:SetText(label)
  b:SetScript("OnClick", onClick)
  local sty = RS.Style
  if sty and sty.IsModern() then sty.Button(b) end
  return b
end

local function build()
  frame = CreateFrame("Frame", "RouteScoutGuideFrame", UIParent)
  frame:SetSize(state().width or DEFAULT_W, 120)
  frame:SetFrameStrata("MEDIUM")
  frame:SetMovable(true)
  frame:SetResizable(true)
  if frame.SetResizeBounds then frame:SetResizeBounds(MIN_W, 60, 900, 900)
  elseif frame.SetMinResize then frame:SetMinResize(MIN_W, 60) end
  frame:SetClampedToScreen(true)
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", function(f)
    f:StopMovingOrSizing()
    local point, _, rel, x, y = f:GetPoint()
    state().pos = { point, rel, x, y }
  end)
  local bg = frame:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints()
  bg:SetColorTexture(0, 0, 0, 0.65)
  local sty = RS.Style
  local modern = sty and sty.IsModern()
  if modern then pcall(bg.SetAlpha, bg, 0); sty.Panel(frame, sty.C.panel, sty.C.border, 8) end

  title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  title:SetPoint("TOPLEFT", 8, -6)
  title:SetJustifyH("LEFT")
  sub = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -2)
  sub:SetJustifyH("LEFT")
  sub:SetWordWrap(true)
  if modern then sty.Text(title); sty.Text(sub) end

  makeButton(frame, "Prev", 8, function() goTo(state().index - 1, "prev") end)
  makeButton(frame, "Next", 64, function() goTo(state().index + 1, "skip") end)
  makeButton(frame, "Hide", 120, function() G.Toggle(false) end)
  local ro = makeButton(frame, "Re-order", 176, function() if RS.Path and RS.Path.Reorder then RS.Path.Reorder() end end)
  ro:SetWidth(70)

  -- Resize grip (bottom-right): drag to change the width; height follows the content.
  grip = CreateFrame("Button", nil, frame)
  grip:SetSize(16, 16)
  grip:SetPoint("BOTTOMRIGHT", -2, 2)
  grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
  grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
  grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
  grip:SetScript("OnMouseDown", function() frame:StartSizing("RIGHT") end)
  grip:SetScript("OnMouseUp", function()
    frame:StopMovingOrSizing()
    state().width = math.max(MIN_W, floor(frame:GetWidth()))
    local point, _, rel, x, y = frame:GetPoint()
    state().pos = { point, rel, x, y }
    G.Render()
  end)
  frame:SetScript("OnSizeChanged", function() if frame:IsShown() then pcall(G.Render) end end)

  local p = state().pos
  if p then frame:SetPoint(p[1], UIParent, p[2], p[3], p[4]) else frame:SetPoint("TOPRIGHT", -260, -220) end
end

function G.Toggle(show)
  if not route() then return RS.Say("No route for this character yet.") end
  if not frame then build() end
  if show == nil then show = not frame:IsShown() end
  state().shown = show
  if show then frame:Show(); G.Check() else frame:Hide() end
end

function G.Status()
  local r = route()
  if not r then return "No route for this character." end
  local s = state()
  local step = r.steps[s.index]
  if not step then return "Route finished." end
  local delta = elapsed() - step.t
  return fmt("Step %d/%d in %s (%s%s vs plan)", s.index, #r.steps, step.zone, delta >= 0 and "+" or "-", minutes(math.abs(delta)))
end

-- The path changed (re-planned or you picked a zone): rebuild the route, keep your place when
-- the route is the same, and redraw.
local prevSteps
local function stepKey(st)
  local a = st and st.actions and st.actions[1]
  return a and (tostring(a.k) .. "|" .. tostring(a.q) .. "|" .. tostring(a.text)) or nil
end

function G.Reload()
  local before = activeRoute
  local s = state()
  local oldKey = before and before.steps and stepKey(before.steps[s.index])
  prevSteps = before and before.steps
  activeRoute = findRoute()
  local r = route()
  if not r then return end
  if s.generated ~= r.generated then
    s.generated, s.index, s.hold = r.generated, 1, nil
    if not s.startEpoch then s.startEpoch = time() end
  elseif r.fromPath and oldKey then
    -- same plan, steps rebuilt (finished ones drop out): stay on the step you were on
    local found
    for i, st in ipairs(r.steps) do if stepKey(st) == oldKey then found = i break end end
    if found then s.index = found elseif s.index > #r.steps then s.index = 1 end
    -- a new step that wasn't there before (e.g. "train here") ahead of where you are: go to it
    if found and found > 1 then
      local oldKeys = {}
      for _, st in ipairs(prevSteps or {}) do local k = stepKey(st); if k then oldKeys[k] = true end end
      for i = 1, found - 1 do
        local st = r.steps[i]
        local k = stepKey(st)
        local a = st.actions and st.actions[1]
        -- (only detours to train: training on your way waits for its place in the route)
        if k and not oldKeys[k] and a and ((a.k == "train" and (a.text or ""):find("^Detour")) or a.k == "sethearth") then s.index = i break end
      end
    end
  end
  if not before and s.shown ~= false then G.Toggle(true) end
  if frame and frame:IsShown() then pcall(G.Check) end
end

function G.Init()
  activeRoute = findRoute()
  local r = route()
  C_Timer.NewTicker(2, function() if frame and frame:IsShown() then pcall(G.Check) end end)
  if not r then return end
  local s = state()
  if s.generated ~= r.generated then
    s.generated, s.index, s.startEpoch, s.shown, s.hold = r.generated, 1, nil, nil, nil
  end
  if not s.startEpoch then s.startEpoch = time() end
  if s.shown ~= false then G.Toggle(true) end
  RS.Say("Route loaded for this character: %d steps. /rscout guide to show or hide it.", #r.steps)
  if r.note and r.note ~= "" then RS.Say(r.note) end
end

function G.Command(arg)
  if arg == "next" then goTo(state().index + 1, "skip")
  elseif arg == "prev" then goTo(state().index - 1, "prev")
  elseif arg and arg:match("^step %d+$") then goTo(tonumber(arg:match("%d+")), "jump")
  elseif arg == "reorder" then if RS.Path and RS.Path.Reorder then RS.Path.Reorder() end
  elseif arg == "restart" then state().index, state().startEpoch = 1, time(); G.Check()
  else G.Toggle() end
end

function G.IsShown() return frame and frame:IsShown() end
