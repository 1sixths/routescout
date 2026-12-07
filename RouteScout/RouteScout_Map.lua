-- RouteScout path map: level ladder (level at the top, 60 at the bottom), each zone section a box
-- across its level range; green = suggested path, red = your picks. Click a highlighted box to pick
-- it next, click your latest pick again to unpick it.
local RS = _G.RouteScout
local M = {}
RS.Map = M
local fmt = string.format

local WIN_W, WIN_H, SIDE_W = 1060, 640, 330
local MAP_W = WIN_W - SIDE_W - 36
local maximized = false
local VW = 1000                              -- layout units across (scaled to MAP_W)
local ROW, TOP = 30, 44
local frame, scroll, content, side
local boxes, stops, lines, labels, rows = {}, {}, {}, {}, {}
local layout = {}
local plan                                   -- last RS.Path result

local GREEN, RED = { .14, .71, .36 }, { .85, .26, .23 }

local function S(v) return v * MAP_W / VW end

---------------------------------------------------------------------------
-- Pools
---------------------------------------------------------------------------
local function getBox(i)
  local b = boxes[i]
  if b then return b end
  b = CreateFrame("Button", nil, content)
  b.bg = b:CreateTexture(nil, "BACKGROUND"); b.bg:SetAllPoints()
  b.edge = {}
  for k = 1, 4 do b.edge[k] = b:CreateTexture(nil, "BORDER") end
  b.edge[1]:SetPoint("TOPLEFT"); b.edge[1]:SetPoint("TOPRIGHT")
  b.edge[2]:SetPoint("BOTTOMLEFT"); b.edge[2]:SetPoint("BOTTOMRIGHT")
  b.edge[3]:SetPoint("TOPLEFT"); b.edge[3]:SetPoint("BOTTOMLEFT")
  b.edge[4]:SetPoint("TOPRIGHT"); b.edge[4]:SetPoint("BOTTOMRIGHT")
  b.name = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"); b.name:SetPoint("TOPLEFT", 5, -4); b.name:SetJustifyH("LEFT")
  b.lv = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); b.lv:SetPoint("TOPLEFT", b.name, "BOTTOMLEFT", 0, -1)
  b.now = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"); b.now:SetPoint("TOPRIGHT", -3, -3); b.now:SetText("NOW"); b.now:SetTextColor(1, .82, 0)
  b:RegisterForClicks("LeftButtonUp")
  b:SetScript("OnClick", function(self) M.Click(self.id) end)
  b:SetScript("OnEnter", function(self) M.Tip(self) end)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  boxes[i] = b
  return b
end

local function setEdge(b, r, g, bl, w)
  for k = 1, 4 do
    b.edge[k]:SetColorTexture(r, g, bl, 1)
    if k <= 2 then b.edge[k]:SetHeight(w) else b.edge[k]:SetWidth(w) end
  end
end

local function getStop(i)
  local s = stops[i]
  if s then return s end
  s = CreateFrame("Frame", nil, content)
  s:SetSize(18, 18); s:SetFrameLevel(content:GetFrameLevel() + 20)
  s.t = s:CreateTexture(nil, "ARTWORK"); s.t:SetAllPoints(); s.t:SetTexture("Interface\\COMMON\\Indicator-Gray")
  s.n = s:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); s.n:SetPoint("CENTER")
  stops[i] = s
  return s
end

local lineN = 0
local function drawLine(x0, y0, x1, y1, c, w)
  lineN = lineN + 1
  local l = lines[lineN]
  if not l then l = content:CreateLine(nil, "OVERLAY"); lines[lineN] = l end
  l:SetThickness(w or 3)
  l:SetColorTexture(c[1], c[2], c[3], 1)
  l:SetStartPoint("TOPLEFT", content, S(x0), -S(y0))
  l:SetEndPoint("TOPLEFT", content, S(x1), -S(y1))
  l:Show()
end

-- A curved connector: leaves and arrives vertically when it mostly goes down.
local function drawCurve(x0, y0, x1, y1, c)
  local n = 8
  local px, py = x0, y0
  for i = 1, n do
    local t = i / n
    local x, y
    if math.abs(y1 - y0) > 28 then
      local m = (y1 - y0) * .5
      -- cubic bezier with control points straight below/above the ends
      local u = 1 - t
      x = u ^ 3 * x0 + 3 * u ^ 2 * t * x0 + 3 * u * t ^ 2 * x1 + t ^ 3 * x1
      y = u ^ 3 * y0 + 3 * u ^ 2 * t * (y0 + m) + 3 * u * t ^ 2 * (y1 - m) + t ^ 3 * y1
    else
      local bend = math.min(60, math.abs(x1 - x0) * .15)
      local u = 1 - t
      local cx, cy = (x0 + x1) / 2, (y0 + y1) / 2 - bend
      x = u * u * x0 + 2 * u * t * cx + t * t * x1
      y = u * u * y0 + 2 * u * t * cy + t * t * y1
    end
    drawLine(px, py, x, y, c, 3)
    px, py = x, y
  end
end

---------------------------------------------------------------------------
-- Layout: boxes per continent, packed into columns by level range.
---------------------------------------------------------------------------
local function doLayout(show)
  layout = {}
  local sides = { [1] = { 60, 520 }, [0] = { 540, 990 } }
  for _, cont in ipairs({ 1, 0 }) do
    local list = {}
    for _, c in ipairs(RS.Planner.Chunks()) do
      if c.e[1] == cont and (not show or show[c.id]) then list[#list + 1] = c end
    end
    table.sort(list, function(a, b) if a.lo ~= b.lo then return a.lo < b.lo end return a.hi > b.hi end)
    local cols = {}
    local function span(c) return math.max(c.hi - c.lo + 1, 1.6) end
    for _, c in ipairs(list) do
      local k
      for i, e in ipairs(cols) do if e <= c.lo - .2 then k = i break end end
      if not k then k = #cols + 1; cols[k] = 0 end
      cols[k] = c.lo + span(c)
      c._col = k
    end
    local x0, x1 = sides[cont][1], sides[cont][2]
    local cw = (x1 - x0) / math.max(#cols, 1)
    for _, c in ipairs(list) do
      local x = x0 + (c._col - 1) * cw + 3
      layout[c.id] = { x = x, y = TOP + (c.lo - 1) * ROW + 2, w = cw - 6, h = span(c) * ROW - 4 }
    end
  end
end

local function stopPoint(seg)
  local b = layout[seg.id]
  if not b then return nil end
  local y = TOP + (seg.L0 - 1) * ROW + ROW * .6
  y = math.min(math.max(y, b.y + 10), b.y + b.h - 10)
  return b.x + b.w / 2, y
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------
function M.Draw()
  if not frame or not frame:IsShown() then return end
  local res = RS.Path.last
  local segs = RS.Path.Segments()
  local L = UnitLevel("player")
  local opt, onPick, onSug = {}, {}, {}
  for _, r in ipairs(res and res.rows or {}) do opt[r.o.c.id] = r end
  for _, sg in ipairs(segs) do if sg.pick then onPick[sg.id] = true else onSug[sg.id] = true end end
  local showAll = not (RouteScoutDB.settings and RouteScoutDB.settings.mapPathOnly)
  local show
  if not showAll then show = {}; for k in pairs(opt) do show[k] = true end; for k in pairs(onPick) do show[k] = true end; for k in pairs(onSug) do show[k] = true end end
  doLayout(show)
  content:SetSize(MAP_W, S(TOP + 61 * ROW))
  -- level lines
  for i, fs in ipairs(labels) do fs:Hide() end
  local li = 0
  local function label(text, y, r, g, b)
    li = li + 1
    local fs = labels[li]
    if not fs then fs = content:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall"); labels[li] = fs end
    fs:ClearAllPoints(); fs:SetPoint("TOPLEFT", content, "TOPLEFT", 4, -S(y) + 6)
    fs:SetText(text); fs:SetTextColor(r or .6, g or .65, b or .65); fs:Show()
  end
  for _, l in ipairs(lines) do l:Hide() end
  lineN = 0
  for lv = 1, 60, 1 do
    if lv == 1 or lv % 5 == 0 then
      local y = TOP + (lv - 1) * ROW
      label("L" .. lv, y)
      drawLine(44, y, VW - 6, y, { .3, .38, .4 }, 1)
    end
  end
  local yL = TOP + (L - 1) * ROW
  drawLine(44, yL, VW - 6, yL, RED, 2)
  label("you L" .. L, yL - 14, RED[1], RED[2], RED[3])
  -- boxes
  local i = 0
  for _, b in ipairs(boxes) do b:Hide() end
  for _, c in ipairs(RS.Planner.Chunks()) do
    local g = layout[c.id]
    if g then
      i = i + 1
      local b = getBox(i)
      b.id = c.id
      b:ClearAllPoints()
      b:SetPoint("TOPLEFT", content, "TOPLEFT", S(g.x), -S(g.y))
      b:SetSize(S(g.w), S(g.h))
      local isOpt = opt[c.id] ~= nil
      if onPick[c.id] then b.bg:SetColorTexture(.42, .2, .2, .9)
      elseif isOpt then b.bg:SetColorTexture(.92, .89, .82, .95)
      else b.bg:SetColorTexture(.2, .27, .29, onSug[c.id] and .95 or .55) end
      local isNow = segs[1] and segs[1].id == c.id
      b.now:SetShown(isNow and true or false)
      if isNow then setEdge(b, 1, .82, 0, 3)
      elseif onPick[c.id] then setEdge(b, RED[1], RED[2], RED[3], 2)
      elseif onSug[c.id] then setEdge(b, GREEN[1], GREEN[2], GREEN[3], 2)
      elseif isOpt then setEdge(b, .1, .1, .1, 1)
      else setEdge(b, .3, .38, .4, 1) end
      b.name:SetText(c.label or c.name); b.name:SetWidth(S(g.w) - 8); b.name:SetWordWrap(false)
      b.lv:SetText("")
      if isOpt then b.name:SetTextColor(.1, .1, .1); b.lv:SetTextColor(.25, .25, .25)
      else b.name:SetTextColor(.75, .8, .8); b.lv:SetTextColor(.6, .65, .65) end
      b:Show()
    end
  end
  -- path: numbered stops joined by curves
  for _, s in ipairs(stops) do s:Hide() end
  local pts = {}
  for _, sg in ipairs(segs) do
    if sg.id ~= "grind" then
      local x, y = stopPoint(sg)
      if x then pts[#pts + 1] = { x = x, y = y, pick = sg.pick } end
    end
  end
  for k = 2, #pts do
    local a, b = pts[k - 1], pts[k]
    drawCurve(a.x, a.y + 9, b.x, b.y - 9, b.pick and RED or GREEN)
  end
  for k, p in ipairs(pts) do
    local s = getStop(k)
    s:ClearAllPoints(); s:SetPoint("CENTER", content, "TOPLEFT", S(p.x), -S(p.y))
    s.t:SetVertexColor(unpack(p.pick and RED or GREEN))
    s.n:SetText(k); s:Show()
  end
  M.DrawSide()
end

local tree = {}               -- buttons, [row][col]
local treeLabels = {}
local BLUE, LIME, GREY = { .55, .8, .92 }, { .7, .9, .2 }, { .72, .72, .72 }

local function treeButton(r, k)
  tree[r] = tree[r] or {}
  local b = tree[r][k]
  if b then return b end
  b = CreateFrame("Button", nil, side)
  b.bg = b:CreateTexture(nil, "BACKGROUND"); b.bg:SetAllPoints()
  b.edge = {}
  for e = 1, 4 do b.edge[e] = b:CreateTexture(nil, "BORDER"); b.edge[e]:SetColorTexture(.05, .05, .05, 1) end
  b.edge[1]:SetPoint("TOPLEFT"); b.edge[1]:SetPoint("TOPRIGHT"); b.edge[1]:SetHeight(2)
  b.edge[2]:SetPoint("BOTTOMLEFT"); b.edge[2]:SetPoint("BOTTOMRIGHT"); b.edge[2]:SetHeight(2)
  b.edge[3]:SetPoint("TOPLEFT"); b.edge[3]:SetPoint("BOTTOMLEFT"); b.edge[3]:SetWidth(2)
  b.edge[4]:SetPoint("TOPRIGHT"); b.edge[4]:SetPoint("BOTTOMRIGHT"); b.edge[4]:SetWidth(2)
  b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  b.text:SetPoint("TOPLEFT", 4, -3); b.text:SetPoint("BOTTOMRIGHT", -4, 3); b.text:SetJustifyH("LEFT"); b.text:SetJustifyV("TOP")
  b:SetScript("OnClick", function(self) M.TreeClick(self) end)
  b:SetScript("OnEnter", function(self) M.TreeTip(self) end)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  tree[r][k] = b
  return b
end

function M.DrawSide()
  local total = RS.Path.Total()
  local credit = total and RS.Path.RestedCredit and RS.Path.RestedCredit() or 0
  side.total:SetText(total and fmt("%.0f h", (total - credit) / 3600) or "...")
  side.sub:SetText(RS.Path.Busy() and "|cffffd100Planning...|r" or (credit >= 60 and fmt("Rough time to level 60 (rested XP saves ~%d min)", credit / 60 + .5) or "Rough time to level 60"))
  for _, row in pairs(tree) do for _, b in pairs(row) do b:Hide() end end
  for _, l in ipairs(treeLabels) do l:Hide() end
  -- "Now": what you're doing (your pick in blue, or the suggestion in green) and what you could
  -- switch to. "Next": what comes after it; your pick there is locked until you change it, and
  -- the suggestion is marked so you can see when it differs.
  local picks = RS.Path.Picks()
  local y = -118
  local fw = SIDE_W - 24
  local nowId
  local function header(i, text)
    local lbl = treeLabels[i]
    if not lbl then lbl = side:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"); treeLabels[i] = lbl end
    lbl:ClearAllPoints(); lbl:SetPoint("TOPLEFT", side, "TOPLEFT", 10, y)
    lbl:SetText(text); lbl:Show()
    y = y - 15
  end
  local function item(r, k, row, slot, max)
    local o = row.o
    local b = treeButton(r, k)
    b:ClearAllPoints(); b:SetPoint("TOPLEFT", side, "TOPLEFT", 10, y)
    b:SetSize(fw, 32)
    local picked = row.chosen and picks[slot] == o.c.id
    b.row, b.item = slot, { id = o.c.id, name = o.c.label or o.c.name, seg = row.seg, sel = row.chosen, pick = picked, rowData = row, slot = slot }
    local mins = math.floor((o.secs + o.tr) / 60 + .5)
    local rate = (o.xp / math.max(o.secs + o.tr, 1)) * 3600
    local tag
    if picked then tag = "|cff1a3d66your pick|r" elseif row.chosen then tag = "|cff2d4d00suggested|r" end
    if not row.chosen and row.best then tag = "|cff2d4d00suggested|r" end
    if not tag and row.usual then tag = "|cff1a3d66usual next|r" end
    local col = picked and BLUE or (row.chosen and LIME or GREY)
    b.bg:SetColorTexture(col[1], col[2], col[3], 1)
    b.text:SetTextColor(.05, .05, .05)
    local nm = o.c.label or o.c.name
    if slot == 2 and o.c.id == nowId then nm = nm .. " (the rest)" end
    b.text:SetText(fmt("%s  %s\n~%d min  -  %.1fk XP/h  -  to level %d", nm, tag or "", mins, rate / 1000, row.L1 or 0))
    b:Show()
    y = y - 35
  end
  local nowRows, nextRows = RS.Path.tree or {}, RS.Path.tree2 or {}
  for _, row in ipairs(nowRows) do if row.chosen then nowId = row.o.c.id end end
  if #nowRows > 0 then
    header(1, "Now:")
    -- the one you're doing first, then up to 2 others to switch to
    local shown = 0
    for k, row in ipairs(nowRows) do if row.chosen then item(1, 1, row, 1); shown = 1 break end end
    local n = 1
    for _, row in ipairs(nowRows) do
      if not row.chosen and n < 3 then n = n + 1; item(1, n, row, 1) end
    end
  end
  if #nextRows > 0 then
    y = y - 4
    header(2, "Next (your current zone part ends heading there):")
    local n = 0
    for _, row in ipairs(nextRows) do if row.chosen then n = 1; item(2, 1, row, 2) break end end
    for _, row in ipairs(nextRows) do
      if not row.chosen and n < 5 then n = n + 1; item(2, n, row, 2) end
    end
  end
  local tot = M.comfortTotals
  local easy = RS.Planner.Comfort() == "easier"
  side.easy:SetChecked(easy)
  local lbl = "Stay at or below my level"
  if tot and tot.easier and tot.medium then
    local d = (tot.easier - tot.medium) / 3600
    lbl = lbl .. (math.abs(d) < 0.5 and "  (about the same time)" or fmt("  (%+.0fh total)", d))
  end
  side.easyText:SetText(lbl)
end

---------------------------------------------------------------------------
-- Tooltips and clicks
---------------------------------------------------------------------------
local function stretchLines(seg)
  if not seg or not seg.stretch or #seg.stretch == 0 then return end
  GameTooltip:AddLine(fmt("%d harder quest%s (may be difficult, skip if needed):", #seg.stretch, #seg.stretch > 1 and "s" or ""), 1, .55, .2, true)
  for k, v in ipairs(seg.stretch) do
    if k > 4 then break end
    GameTooltip:AddLine(fmt("  %s (mobs ~%d)", RS.Planner.QuestName(v[1]) or ("quest " .. v[1]), v[2]), 1, .7, .4)
  end
end

function M.Tip(b)
  local c = RS.Planner.Chunk(b.id)
  GameTooltip:SetOwner(b, "ANCHOR_RIGHT")
  GameTooltip:AddLine(c.label or c.name)
  GameTooltip:AddLine(fmt("Quests here are for about levels %d-%d", c.lo, c.hi), .7, .7, .7)
  if c.dungeon then
    GameTooltip:AddLine(fmt("Dungeon: about 90 min including finding a group, plus picking up and handing in its %d quests.", #c.d.q), .8, .8, .8, true)
  end
  local res = RS.Path.last
  local row
  for _, r in ipairs(res and res.rows or {}) do if r.o.c.id == b.id then row = r end end
  local segs = RS.Path.Segments()
  local mine
  for k, sg in ipairs(segs) do if sg.id == b.id then mine = mine or { k = k, sg = sg } end end
  if row then
    GameTooltip:AddLine(fmt("If you go here next: level %d -> %d", UnitLevel("player"), row.L1), 1, 1, 1)
    GameTooltip:AddLine(fmt("%d quests, ~%d min", row.seg.n, math.floor(row.seg.min + .5)), .8, .8, .8)
    GameTooltip:AddLine(row.best and "Recommended next" or (row.usual and "On the usual path from here" or fmt("%.1fk XP/h here (with what it leads to)", (row.score or 0) * 3.6)), .4, .9, .5)
    stretchLines(row.seg)
  elseif mine then
    GameTooltip:AddLine(fmt("%s (step %d): level %d -> %d, %d quests, ~%d min", mine.sg.pick and "Your pick" or "On the suggested path", mine.k,
      mine.sg.L0, mine.sg.L1, mine.sg.n, math.floor((mine.sg.min or 0) + .5)), 1, 1, 1, true)
    stretchLines(mine.sg)
  else
    GameTooltip:AddLine("Nothing worth doing here at your level right now.", .7, .7, .7)
  end
  if not row then
    if mine then
      GameTooltip:AddLine(mine.k == 1 and "This is where you are now." or "Already in your path. Pick zones in order: choose from the list (or the highlighted boxes).", .6, .8, 1, true)
    end
  end
  local picks = RS.Path.Picks()
  if picks[#picks] == b.id then GameTooltip:AddLine("Click again to unpick it.", .6, .8, 1) end
  GameTooltip:Show()
end

function M.TipRow(b)
  M.Tip({ id = b.id, GetName = function() end })
end

local function replan()
  M.Draw()
  RS.Path.Recalc(function()
    M.comfortTotals = nil; M.Draw()
    if frame and frame:IsShown() then M.ComputeComfort() end     -- keep the "+Nh" on the comfort buttons
    -- a click made while planning is handled now, against the new plan
    local id = M.pendingClick; M.pendingClick = nil
    if id then M.Click(id) end
  end)
end

function M.Click(id)
  if RS.Path.Busy() then M.pendingClick = id; M.DrawSide(); return end
  local picks = RS.Path.Picks()
  for slot = 1, 2 do if picks[slot] == id then RS.Path.RevertAt(slot); return replan() end end
  local res = RS.Path.last
  for _, r in ipairs(res and res.rows or {}) do
    if r.o.c.id == id then RS.Path.ChooseAt(1, id); return replan() end
  end
  for _, r in ipairs(res and res.rows2 or {}) do
    if r.o.c.id == id then RS.Path.ChooseAt(2, id); return replan() end
  end
end

function M.TreeClick(b)
  if RS.Path.Busy() then return end
  local it = b.item
  if it.pick then RS.Path.RevertAt(it.slot); return replan() end      -- undo your pick: back to the suggestion
  if it.sel then return end
  RS.Path.ChooseAt(it.slot, it.id)
  replan()
end

function M.TreeTip(b)
  local it = b.item
  local row = it.rowData
  GameTooltip:SetOwner(b, "ANCHOR_LEFT")
  local c = RS.Planner.Chunk(it.id)
  GameTooltip:AddLine(c and (c.label or c.name) or it.name)
  if c then GameTooltip:AddLine(fmt("Quests here are for about levels %d-%d", c.lo, c.hi), .7, .7, .7) end
  if row then
    local o = row.o
    GameTooltip:AddLine(fmt("%d quests, ~%d min here + ~%d min getting there", #o.qs, math.floor(o.secs / 60 + .5), math.floor(o.tr / 60 + .5)), 1, 1, 1)
    GameTooltip:AddLine(fmt("Level %d -> %d", UnitLevel("player"), row.L1 or 0), 1, 1, 1)
    if c and c.dungeon then GameTooltip:AddLine("Dungeon: ~90 min incl. finding a group, plus getting and handing in its quests.", .8, .8, .8, true) end
    if row.usual then GameTooltip:AddLine("On the usual path from here (planned ahead with the full planner).", .6, .8, 1, true) end
    stretchLines(row.seg or {})
  end
  if it.pick then GameTooltip:AddLine("Your pick (locked). Click to undo it and go back to the suggestion.", .6, .8, 1, true)
  elseif it.sel then GameTooltip:AddLine("The suggestion (counting what it leads to next). Click another to pick it instead.", .6, .8, 1, true)
  else GameTooltip:AddLine(it.slot == 1 and "Click to switch to this now." or "Click to make this your next zone part (locked until you change it).", .6, .8, 1, true) end
  GameTooltip:Show()
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------
local function build()
  frame = CreateFrame("Frame", "RouteScoutMapFrame", UIParent, "BasicFrameTemplateWithInset")
  frame:SetSize(WIN_W, WIN_H)
  frame:SetPoint("CENTER")
  frame:SetMovable(true); frame:EnableMouse(true); frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving); frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
  frame:SetFrameStrata("HIGH")
  frame.title = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  frame.title:SetPoint("TOP", 0, -6); frame.title:SetText("RouteScout - your road to 60")
  tinsert(UISpecialFrames, "RouteScoutMapFrame")

  scroll = CreateFrame("ScrollFrame", nil, frame, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", 12, -30)
  scroll:SetSize(MAP_W, WIN_H - 44)
  content = CreateFrame("Frame", nil, scroll)
  content:SetSize(MAP_W, 1000)
  scroll:SetScrollChild(content)
  local bg = content:CreateTexture(nil, "BACKGROUND"); bg:SetAllPoints(); bg:SetColorTexture(.07, .14, .16, 1)

  side = CreateFrame("Frame", nil, frame)
  side:SetPoint("TOPRIGHT", -8, -28); side:SetSize(SIDE_W, WIN_H - 40)
  side.sub = side:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"); side.sub:SetPoint("TOPLEFT", 10, -4)
  side.total = side:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge"); side.total:SetPoint("TOPLEFT", 10, -20)
  -- Difficulty: one checkbox. Changing it replans the route, so it asks first.
  local cb = CreateFrame("CheckButton", nil, side, "UICheckButtonTemplate")
  cb:SetSize(24, 24); cb:SetPoint("TOPLEFT", 6, -72)
  local ct = side:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"); ct:SetPoint("LEFT", cb, "RIGHT", 2, 0)
  side.easy, side.easyText = cb, ct
  local function tip(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("Stay at or below my level", 1, 1, 1)
    GameTooltip:AddLine("Favors zone parts whose quests and mobs are at or a little below your level, so you've out-leveled things before you do them. Fights are easier; leveling takes a bit longer.", .9, .9, .9, true)
    GameTooltip:AddLine("A good zone part isn't skipped over one quest that's a little above you.", .9, .9, .9, true)
    GameTooltip:AddLine("Unchecked: the fastest route (quests up to ~2-3 levels above you).", .6, .8, 1, true)
    GameTooltip:AddLine("Changing this replans your route.", 1, .82, 0, true)
    GameTooltip:Show()
  end
  cb:SetScript("OnEnter", tip); cb:SetScript("OnLeave", function() GameTooltip:Hide() end)
  local function apply(k) RS.Planner.SetComfort(k); RS.Path.DB().sugg = nil; replan(); M.ComputeComfort() end
  if StaticPopupDialogs then
    StaticPopupDialogs["ROUTESCOUT_COMFORT"] = {
      text = "%s\n\nThis replans your route. Continue?", button1 = YES or "Yes", button2 = NO or "No",
      OnAccept = function(self, k) apply(k) end, OnCancel = function() M.DrawSide() end,
      timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
    }
  end
  cb:SetScript("OnClick", function(self)
    local k = self:GetChecked() and "easier" or "medium"
    self:SetChecked(RS.Planner.Comfort() == "easier")        -- stays as it was until you confirm
    local msg = k == "easier" and "Stay at or below your level?" or "Go back to the fastest route?"
    if StaticPopup_Show and StaticPopupDialogs and StaticPopupDialogs.ROUTESCOUT_COMFORT then
      local dlg = StaticPopup_Show("ROUTESCOUT_COMFORT", msg)
      if dlg then dlg.data = k else apply(k) end
    else apply(k) end
  end)
  local function button(text, x, y, tip, fn)
    local b = CreateFrame("Button", nil, side, "UIPanelButtonTemplate")
    b:SetSize(130, 24); b:SetPoint("BOTTOMLEFT", x, y); b:SetText(text)
    b:SetScript("OnClick", fn)
    b:SetScript("OnEnter", function(self) GameTooltip:SetOwner(self, "ANCHOR_TOP"); GameTooltip:AddLine(tip, 1, 1, 1, true); GameTooltip:Show() end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return b
  end
  local gl = function() return (RS.Planner.Group() == "skip") and "Group (elite) quests: skip" or "Group (elite) quests: include if worth it" end
  local gb = button(gl(), 10, 68, "Elite quests need a group or take ~3x as long solo. Include: the plan keeps them only when they're worth that time. Skip: never plans them.", function(self)
    RS.Planner.SetGroup(RS.Planner.Group() == "skip" and "include" or "skip")
    self:SetText(gl()); RS.Path.DB().sugg = nil; replan(); M.ComputeComfort()
  end)
  gb:SetWidth(268)
  local bl = function() return (RS.Planner.Buy() == "no") and "Quests needing bought items: skip" or "Quests needing bought items: include" end
  local bb = button(bl(), 10, 98, "Some quests need crafted goods (bars, cloth, potions...). Include: the plan counts them and the guide reminds you at auction house towns and mailboxes (a bank alt can send them). Skip: leave them out.", function(self)
    RS.Planner.SetBuy(RS.Planner.Buy() == "no" and "yes" or "no")
    self:SetText(bl()); RS.Path.DB().sugg = nil; replan(); M.ComputeComfort()
  end)
  bb:SetWidth(268)
  local dl = function() return (RS.Planner.Dungeons() == "never") and "Dungeons: never" or "Dungeons: suggest when worth it" end
  local db_ = button(dl(), 10, 128, "Dungeons are priced like zones: ~90 min a run (incl. finding a group) plus getting and handing in their quests. Suggest: they go in your plan when they beat questing. Never: leave them out.", function(self)
    RS.Planner.SetDungeons(RS.Planner.Dungeons() == "never" and "suggest" or "never")
    self:SetText(dl()); RS.Path.DB().sugg = nil; replan(); M.ComputeComfort()
  end)
  db_:SetWidth(268)
  button("Refresh", 10, 38, "Plan again from where you are now (keeps your picks).", function() RS.Path.DB().sugg = nil; replan() end)
  button("Clear picks", 148, 38, "Drop all your picks and go back to the suggested path.", function() RS.Path.ClearPicks(); replan() end)
  button("Reset plan", 10, 8, "Start over: clear your picks, forget the old plan, and plan fresh from where you are.", function()
    RS.Path.Reset(); replan(); M.ComputeComfort() end)
  local po = CreateFrame("Button", nil, side, "UIPanelButtonTemplate")
  po:SetSize(130, 24); po:SetPoint("BOTTOMLEFT", 148, 8); po:SetText(RouteScoutDB.settings and RouteScoutDB.settings.mapPathOnly and "Show all zones" or "Path only")
  po:SetScript("OnClick", function()
    RouteScoutDB.settings = RouteScoutDB.settings or {}
    RouteScoutDB.settings.mapPathOnly = not RouteScoutDB.settings.mapPathOnly
    po:SetText(RouteScoutDB.settings.mapPathOnly and "Show all zones" or "Path only")
    M.Draw()
  end)
  frame:SetScript("OnShow", function() M.Draw() end)
  local mx = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  mx:SetSize(80, 18); mx:SetPoint("TOPRIGHT", -28, -2); mx:SetText("Maximize")
  mx:SetScript("OnClick", function() M.SetMaximized(not maximized); mx:SetText(maximized and "Restore" or "Maximize") end)
end

-- Big window: fills the screen (the map gets wider, the side panel roomier).
function M.SetMaximized(on)
  maximized = on and true or false
  if maximized then
    WIN_W = math.floor(UIParent:GetWidth() - 40); WIN_H = math.floor(UIParent:GetHeight() - 60); SIDE_W = 440
  else
    WIN_W, WIN_H, SIDE_W = 1060, 640, 330
  end
  MAP_W = WIN_W - SIDE_W - 36
  frame:ClearAllPoints(); frame:SetPoint("CENTER")
  frame:SetSize(WIN_W, WIN_H)
  scroll:SetSize(MAP_W, WIN_H - 44)
  side:SetSize(SIDE_W, WIN_H - 40)
  M.Draw()
end

function M.ComputeComfort()
  local s = RS.Path.lastState
  if not s then return end
  RS.Planner.Run(function() return RS.Planner.ComfortTotals(s) end, function(t) M.comfortTotals = t; M.DrawSide() end)
end

function M.Toggle(show)
  if not RS.Planner or not RS.Planner.Ready() then return RS.Say("Path data isn't loaded.") end
  if not frame then build() end
  if show == nil then show = not frame:IsShown() end
  if show then
    frame:Show()
    if not RS.Path.last then replan() else M.Draw() end
    if not M.comfortTotals then M.ComputeComfort() end
    -- scroll so your level is in view
    local y = S(TOP + (UnitLevel("player") - 1) * ROW) - 120
    C_Timer.After(0, function() if scroll.SetVerticalScroll then scroll:SetVerticalScroll(math.max(0, y)) end end)
  else frame:Hide() end
end

function M.IsShown() return frame and frame:IsShown() end
