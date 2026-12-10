-- RouteScout path map, left to right by level. Top row: your route in order (green = suggested,
-- red = your picks), each box spanning the levels you'll be while doing it. Below: the other zone
-- parts across their quest levels, Kalimdor and the Eastern Kingdoms in their own bands.
-- Light boxes are the ones you can switch to now; click one to pick it.
local RS = _G.RouteScout
local M = {}
RS.Map = M
local fmt = string.format

-- Optional modern look (RouteScout_Style.lua): lookKit() is the style kit when it is on, else nil.
local function lookKit()
  local s = RS.Style
  return s and s.IsModern() and s or nil
end
local function skinFS(fs) local s = lookKit(); if s then s.Text(fs) end end

local WIN_W, WIN_H, SIDE_W = 1060, 640, 330
local MAP_W = WIN_W - SIDE_W - 36
local maximized = false
local LV = 84                                -- pixels per level
local TOP, ROUTE_H, LANE_H = 22, 46, 30      -- level ruler, route row, other rows
local L0x                                    -- the level at the map's left edge
local frame, scroll, content, side
local dgStatus
local boxes, stops, lines, labels, rows = {}, {}, {}, {}, {}
local layout = {}
local plan                                   -- last RS.Path result

local GREEN, RED = { .14, .71, .36 }, { .85, .26, .23 }

local function S(v) return v end
local function LX(l) return 40 + (l - L0x) * LV end

---------------------------------------------------------------------------
-- Pools
---------------------------------------------------------------------------
-- The rows the side panel shows: the chosen one first, then the others, up to max in all.
local NOW_MAX, NEXT_MAX = 5, 3
local function shownRows(rows, max)
  local out = {}
  for _, row in ipairs(rows or {}) do if row.chosen then out[1] = row break end end
  for _, row in ipairs(rows or {}) do
    if not row.chosen and #out < max then out[#out + 1] = row end
  end
  return out
end
M.shownRows = shownRows

local function gearIcons(b, gr, anchorRight)
  if not rawget(b, "gi") then
    b.gi = {}
    for k, tex in ipairs({ "Interface\\Icons\\INV_Sword_04", "Interface\\Icons\\INV_Shield_06", "Interface\\Icons\\INV_Misc_Bag_10" }) do
      local t = b:CreateTexture(nil, "OVERLAY"); t:SetSize(13, 13); t:SetTexture(tex)
      local n = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); n:SetPoint("BOTTOMRIGHT", t, "BOTTOMRIGHT", 3, -2); skinFS(n)
      b.gi[k] = { t = t, n = n }
    end
  end
  local x = -3
  for k = 3, 1, -1 do
    local ic, v = b.gi[k], gr and ((k == 1 and gr.weap) or (k == 2 and gr.armor) or gr.drops) or 0
    if v > 0 then
      ic.t:ClearAllPoints(); ic.t:SetPoint(anchorRight or "BOTTOMRIGHT", b, anchorRight or "BOTTOMRIGHT", x, anchorRight and -3 or 3); ic.t:Show()
      ic.n:SetText(v > 1 and v or ""); ic.n:Show()
      x = x - 17
    else ic.t:Hide(); ic.n:Hide() end
  end
end
M.gearIcons = gearIcons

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
  skinFS(b.name); skinFS(b.lv); skinFS(b.now)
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
  s.n = s:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); s.n:SetPoint("CENTER"); skinFS(s.n)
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
-- Layout: the route on top in order, then the other zone parts packed into rows per continent.
---------------------------------------------------------------------------
local BAND_NAMES = { [1] = "Kalimdor", [0] = "Eastern Kingdoms" }
local bands = {}
local function doLayout(segs, show, L)
  layout, bands = {}, {}
  L0x = math.max(1, L) - 0.5
  -- route rows: each part sits at the levels you'll be while doing it; a part that's too short
  -- for its name goes in the next route row down (up to 3), so nothing drifts off its level.
  local lanes, nl = {}, 0
  for k, sg in ipairs(segs) do
    local g = layout[sg.id]
    if sg.id ~= "grind" then
      if g and g.route then
        g.L1 = math.max(g.L1, sg.L1); g.min = g.min + (sg.min or 0)   -- the same part again (split by level): one box
      else
        local x = LX(sg.L0)
        local w = math.max(LX(math.max(sg.L1, sg.L0)) - x, 150)
        local lane
        for i = 1, 3 do if (lanes[i] or 0) <= x - 6 then lane = i break end end
        if not lane then
          lane = 1
          for i = 2, 3 do if (lanes[i] or 0) < (lanes[lane] or 0) then lane = i end end
          x = (lanes[lane] or 0) + 6
        end
        lanes[lane] = x + w
        nl = math.max(nl, lane)
        layout[sg.id] = { x = x, y = TOP + 6 + (lane - 1) * (ROUTE_H + 4), w = w, h = ROUTE_H, route = k, L0 = sg.L0, L1 = sg.L1, min = sg.min or 0 }
      end
    end
  end
  local routeH = math.max(nl, 1) * (ROUTE_H + 4)
  local y = TOP + 6 + routeH + 14
  for _, cont in ipairs({ 1, 0 }) do
    local list = {}
    for _, c in ipairs(RS.Planner.Chunks()) do
      local cc = c.e and c.e[1]
      if cc == cont and not layout[c.id] and c.hi >= L and c.lo <= 60 and (not show or show[c.id]) then list[#list + 1] = c end
    end
    if #list > 0 then
      table.sort(list, function(a, b) if a.lo ~= b.lo then return a.lo < b.lo end return a.hi > b.hi end)
      local lanes = {}
      for _, c in ipairs(list) do
        local x = LX(math.max(c.lo, L0x + .5) - .5) + 2
        local w = math.max(LX(c.hi + .5) - LX(math.max(c.lo, L0x + .5) - .5) - 4, 110)
        local k
        for i, e in ipairs(lanes) do if e <= x - 4 then k = i break end end
        if not k then k = #lanes + 1 end
        lanes[k] = x + w
        layout[c.id] = { x = x, y = y + 14 + (k - 1) * LANE_H, w = w, h = LANE_H - 4 }
      end
      bands[#bands + 1] = { name = BAND_NAMES[cont], y = y }
      y = y + 14 + #lanes * LANE_H + 10
    end
  end
  return y
end

function M._layout() return layout, bands end
local function stopPoint(seg)
  local b = layout[seg.id]
  if not b then return nil end
  return b.x + 10, b.y + b.h / 2
end

-- Shorter names for narrow boxes: "Stonetalon Mountains part 1" -> "Stonetalon 1".
local function shortName(name, w)
  if #name * 6 <= w - 10 then return name end
  local n = name:gsub("^Dungeon: ", "D: "):gsub("^The ", ""):gsub(" part (%d)", " %1")
  if #n * 6 <= w - 10 then return n end
  n = n:gsub(" Mountains", ""):gsub(" Glades", ""):gsub(" Forest", ""):gsub(" Highlands", ""):gsub(" Foothills", "")
       :gsub(" Marsh", ""):gsub(" Hills", ""):gsub(" Lands", ""):gsub(" Mountain", ""):gsub("^Hillsbrad", "Hillsbrad")
  return n
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------
local function draw()
  if not frame or not frame:IsShown() then return end
  local res = RS.Path.last
  local segs = RS.Path.Segments()
  local L = UnitLevel("player")
  local opt, onPick, onSug = {}, {}, {}
  -- the quests the plan does in each zone part (route parts, then the ones you could switch to)
  local planned = {}
  for _, sg in ipairs(segs) do
    if sg.qs then local t = planned[sg.id] or {}; for _, q in ipairs(sg.qs) do t[#t + 1] = q end; planned[sg.id] = t end
  end
  for _, rr in ipairs({ res and res.rows or {}, res and res.rows2 or {} }) do
    for _, r in ipairs(rr) do if not planned[r.o.c.id] and r.o.qs then planned[r.o.c.id] = r.o.qs end end
  end
  for id, qs in pairs(RS.Path.planned or {}) do if not planned[id] then planned[id] = qs end end
  M.planned = planned
  for _, r in ipairs(shownRows(res and res.rows, NOW_MAX)) do opt[r.o.c.id] = r end
  for _, r in ipairs(shownRows(res and res.rows2, NEXT_MAX)) do opt[r.o.c.id] = opt[r.o.c.id] or r end
  for _, sg in ipairs(segs) do if sg.pick then onPick[sg.id] = true else onSug[sg.id] = true end end
  local showAll = not (RouteScoutDB.settings and RouteScoutDB.settings.mapPathOnly)
  local show
  if not showAll then show = {}; for k in pairs(opt) do show[k] = true end end
  local H = doLayout(segs, show, L)
  -- wide enough for the last box (boxes have a minimum width, so late zones run past level 60)
  local W = LX(60.5) + 20
  for _, g in pairs(layout) do if g.x and g.w then W = math.max(W, g.x + g.w + 20) end end
  content:SetSize(math.max(W, MAP_W), math.max(H, WIN_H - 60))
  M.SyncBars()
  -- level ruler
  for _, fs in ipairs(labels) do fs:Hide() end
  local li = 0
  local function label(text, x, y, r, g, b)
    li = li + 1
    local fs = labels[li]
    if not fs then fs = content:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall"); labels[li] = fs; skinFS(fs) end
    fs:ClearAllPoints(); fs:SetPoint("TOPLEFT", content, "TOPLEFT", x, -y)
    fs:SetText(text); fs:SetTextColor(r or .6, g or .65, b or .65); fs:Show()
  end
  for _, l in ipairs(lines) do l:Hide() end
  lineN = 0
  for lv = math.ceil(L0x), 60 do
    local x = LX(lv - .5)
    drawLine(x, TOP, x, H, { .16, .24, .26 }, 1)
    label(lv == L and ("you " .. lv) or tostring(lv), LX(lv) - 8, 6, lv == L and RED[1] or nil, lv == L and RED[2] or nil, lv == L and RED[3] or nil)
  end
  for _, bd in ipairs(bands) do label(bd.name, 8, bd.y) end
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
      b:SetPoint("TOPLEFT", content, "TOPLEFT", g.x, -g.y)
      b:SetSize(g.w, g.h)
      local isOpt = opt[c.id] ~= nil
      if g.route and onPick[c.id] then b.bg:SetColorTexture(.42, .2, .2, .95)
      elseif g.route then b.bg:SetColorTexture(.13, .32, .22, .95)
      elseif isOpt then b.bg:SetColorTexture(.92, .89, .82, .95)
      else b.bg:SetColorTexture(.2, .27, .29, .55) end
      local isNow = g.route == 1
      b.now:SetShown(isNow and true or false)
      if isNow then setEdge(b, 1, .82, 0, 3)
      elseif g.route and onPick[c.id] then setEdge(b, RED[1], RED[2], RED[3], 2)
      elseif g.route then setEdge(b, GREEN[1], GREEN[2], GREEN[3], 2)
      elseif isOpt then setEdge(b, .1, .1, .1, 1)
      else setEdge(b, .3, .38, .4, 1) end
      local nameW = g.w - (isNow and 40 or 8) - (g.route and 18 or 0)
      b.name:ClearAllPoints(); b.name:SetPoint("TOPLEFT", g.route and 22 or 5, g.route and -6 or -7)
      b.name:SetText(shortName(c.label or c.name, nameW)); b.name:SetWidth(nameW); b.name:SetWordWrap(false)
      if g.route then
        b.lv:SetText(g.L1 > g.L0 and fmt("L%d-%d, %d min", g.L0, g.L1, math.floor(g.min + .5)) or fmt("L%d, %d min", g.L0, math.floor(g.min + .5)))
      else
        b.lv:SetText("")
      end
      if isOpt and not g.route then b.name:SetTextColor(.1, .1, .1); b.lv:SetTextColor(.25, .25, .25)
      else b.name:SetTextColor(.85, .9, .9); b.lv:SetTextColor(.7, .75, .75) end
      b:Show()
      gearIcons(b, RS.Gear and RS.Gear.Opt("map") and RS.Gear.ForChunk(c, planned[c.id]))
    end
  end
  -- route: numbered stops joined left to right
  for _, s in ipairs(stops) do s:Hide() end
  local pts = {}
  local seen = {}
  for _, sg in ipairs(segs) do
    local g = layout[sg.id]
    if g and g.route and not seen[sg.id] then seen[sg.id] = true; pts[#pts + 1] = { g = g, pick = sg.pick } end
  end
  for k = 2, #pts do
    local a, b = pts[k - 1].g, pts[k].g
    -- joined when side by side in the same row; otherwise the numbers carry the order
    if a.y == b.y and b.x - (a.x + a.w) < 60 then drawLine(a.x + a.w, a.y + a.h / 2, b.x, b.y + b.h / 2, pts[k].pick and RED or GREEN, 3) end
  end
  for k, p in ipairs(pts) do
    local s = getStop(k)
    s:ClearAllPoints(); s:SetPoint("CENTER", content, "TOPLEFT", p.g.x + 11, -(p.g.y + p.g.h / 2))
    s.t:SetVertexColor(unpack(p.pick and RED or GREEN))
    s.n:SetText(k); s:Show()
  end
  M.DrawSide()
  if M.DrawDungeons then pcall(M.DrawDungeons) end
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
  skinFS(b.text)
  b:SetScript("OnClick", function(self) M.TreeClick(self) end)
  b:SetScript("OnEnter", function(self) M.TreeTip(self) end)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  tree[r][k] = b
  return b
end

local function drawSide()
  if not side then return end
  local total = RS.Path.Total()
  local credit = total and RS.Path.RestedCredit and RS.Path.RestedCredit() or 0
  side.total:SetText(total and fmt("%.0f h", (total - credit) / 3600) or "...")
  M.UpdateStatus()
  for _, row in pairs(tree) do for _, b in pairs(row) do b:Hide() end end
  for _, l in ipairs(treeLabels) do l:Hide() end
  -- "Now": what you're doing (your pick in blue, or the suggestion in green) and what you could
  -- switch to. "Next": what comes after it; your pick there is locked until you change it, and
  -- the suggestion is marked so you can see when it differs.
  local picks = RS.Path.Picks()
  local y = -124
  local fw = SIDE_W - 24
  local nowId
  local function header(i, text)
    local lbl = treeLabels[i]
    if not lbl then lbl = side:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"); treeLabels[i] = lbl; skinFS(lbl) end
    lbl:ClearAllPoints(); lbl:SetPoint("TOPLEFT", side, "TOPLEFT", 10, y)
    lbl:SetText(text); lbl:Show()
    y = y - 15
  end
  local function item(r, k, row, slot, max)
    local o = row.o
    local b = treeButton(r, k)
    b:ClearAllPoints(); b:SetPoint("TOPLEFT", side, "TOPLEFT", 10, y)
    b:SetSize(fw, 27)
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
    gearIcons(b, RS.Gear and RS.Gear.Opt("map") and RS.Gear.ForChunk(o.c, o.qs), "TOPRIGHT")
    b:Show()
    y = y - 29
  end
  local nowRows, nextRows = RS.Path.tree or {}, RS.Path.tree2 or {}
  for _, row in ipairs(nowRows) do if row.chosen then nowId = row.o.c.id end end
  if #nowRows > 0 then
    header(1, "Now:")
    for k, row in ipairs(shownRows(nowRows, NOW_MAX)) do item(1, k, row, 1) end
  end
  if #nextRows > 0 then
    y = y - 4
    header(2, "Next (your current zone part ends heading there):")
    for k, row in ipairs(shownRows(nextRows, NEXT_MAX)) do item(2, k, row, 2) end
  end
  local tot = M.comfortTotals
  local easy = RS.Planner.Comfort() == "easier"
  side.easy:SetChecked(easy)
  local lbl = "Stay at or below my level"
  if M.comfortJob then
    lbl = lbl .. "  (|cffffd100working...|r)"
  elseif tot and tot.easier and tot.medium then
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

-- Drawing errors go to chat (once each) and the log, so a broken map says why.
local shownErr = {}
function M.Draw()
  local ok, err = pcall(draw)
  if not ok then
    err = tostring(err)
    if RS.Log then RS.Log("MAPERR", err) end
    if not shownErr[err] then shownErr[err] = true; DEFAULT_CHAT_FRAME:AddMessage("|cffff5555RouteScout map error:|r " .. err) end
  end
end

function M.DrawSide()
  local ok, err = pcall(drawSide)
  if not ok then
    err = tostring(err)
    if RS.Log then RS.Log("MAPERR", err) end
    if not shownErr[err] then shownErr[err] = true; DEFAULT_CHAT_FRAME:AddMessage("|cffff5555RouteScout map error:|r " .. err) end
  end
end

-- Put a tooltip-like frame beside `avoid` (what you're hovering, or the panel it's in): to its
-- right if that fits on screen, else to its left; level with the cursor; always on screen.
function M.PositionTip(tip, avoid)
  if not (tip and avoid and tip.GetWidth) then return end
  local ok = pcall(function()
    local ts = tip:GetEffectiveScale() or 1
    local as = avoid:GetEffectiveScale() or 1
    local sw, sh = (UIParent:GetWidth() or 1920) * (UIParent:GetEffectiveScale() or 1), (UIParent:GetHeight() or 1080) * (UIParent:GetEffectiveScale() or 1)
    local w, h = (tip:GetWidth() or 200) * ts, (tip:GetHeight() or 100) * ts
    local l, r = (avoid:GetLeft() or 0) * as, (avoid:GetRight() or 0) * as
    local _, cy = GetCursorPosition()
    cy = cy or sh / 2
    local x
    if r + 12 + w <= sw then x = r + 12
    elseif l - 12 - w >= 0 then x = l - 12 - w
    else x = math.max(0, sw - w) end
    local top = math.min(sh, math.max(h, cy + h / 2))
    tip:ClearAllPoints()
    tip:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x / ts, top / ts)
  end)
  if not ok then tip:ClearAllPoints(); tip:SetPoint("BOTTOMLEFT", avoid, "TOPRIGHT", 4, 4) end
end

function M.Tip(b)
  local c = RS.Planner.Chunk(b.id)
  M.hovered = b
  if IsAltKeyDown and IsAltKeyDown() and M.Pin then return M.Pin(b.id) end
  GameTooltip:SetOwner(b, "ANCHOR_NONE")
  GameTooltip:AddLine(c.label or c.name)
  GameTooltip:AddLine(fmt("Quests here are for about levels %d-%d", math.min(c.lo, 60), math.min(c.hi, 60)), .7, .7, .7)
  M.GearLines(c, M.planned and M.planned[c.id])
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
    local why
    if RS.Planner.WhyNot then
      local ok, w = pcall(RS.Planner.WhyNot, res, b.id)
      if ok then why = w elseif RS.RecordError then RS.RecordError("map-whynot", w) end
    end
    GameTooltip:AddLine(why or "Nothing worth doing here at your level right now.", .7, .7, .7, true)
  end
  if not row then
    if mine then
      GameTooltip:AddLine(mine.k == 1 and "This is where you are now." or "Already in your path. Pick zones in order: choose from the list (or the highlighted boxes).", .6, .8, 1, true)
    end
  end
  local picks = RS.Path.Picks()
  if picks[#picks] == b.id then GameTooltip:AddLine("Click again to unpick it.", .6, .8, 1) end
  GameTooltip:Show(); M.PositionTip(GameTooltip, b)
end

-- Gear upgrades in a zone tooltip (the quests the plan does there, plus possible boss drops)
function M.GearLines(c, qs)
  local gr = RS.Gear and RS.Gear.Opt("map") and RS.Gear.ForChunk(c, qs)
  if not gr or #gr.list == 0 then return end
  GameTooltip:AddLine("Gear upgrades from doing it the plan's way:", .4, .9, 1)
  table.sort(gr.list, function(a, b) return (a.drop and 1 or 0) < (b.drop and 1 or 0) end)
  for i, it in ipairs(gr.list) do
    if i > 8 then GameTooltip:AddLine(fmt("  ...and %d more", #gr.list - 8), .7, .7, .7) break end
    GameTooltip:AddLine(fmt("  %s  %s  %s", it.link, RS.Gear.FmtGain(it.gain), it.drop and ("Potential drop: " .. it.src) or ("Quest: " .. it.src)), .9, .9, .9)
  end
  GameTooltip:AddLine("Hold Alt to pin this list, then move onto it to hover the items.", .5, .5, .5)
end

-- Alt: a pinned list of the zone's upgrades; hover an item for its real tooltip.
local pin
function M.Pin(id, qs)
  local c = RS.Planner.Chunk(id)
  local gr = c and RS.Gear and RS.Gear.ForChunk(c, qs or (M.planned and M.planned[id]))
  GameTooltip:Hide()
  if not gr or #gr.list == 0 then return end
  if not pin then
    pin = CreateFrame("Frame", nil, UIParent, "TooltipBackdropTemplate")
    pin:SetFrameStrata("TOOLTIP"); pin:EnableMouse(true)
    local s = lookKit(); if s then s.Tooltip(pin) end
    pin.title = pin:CreateFontString(nil, "OVERLAY", "GameFontNormal"); pin.title:SetPoint("TOPLEFT", 10, -8); skinFS(pin.title)
    pin.lines = {}
    pin:SetScript("OnUpdate", function(self)
      local av = self.avoid
      local overAvoid = av and av.IsMouseOver and av:IsShown() and av:IsMouseOver()
      if not self:IsMouseOver(8, -8, -8, 8) and not overAvoid and not (GameTooltip:IsShown() and GameTooltip:IsMouseOver()) then
        self.away = (self.away or 0) + 1
        if self.away > 20 then self:Hide() end                 -- moved off it: close
      else self.away = 0 end
    end)
  end
  pin.title:SetText((c.label or c.name) .. ": upgrades")
  for _, l in ipairs(pin.lines) do l:Hide() end
  local w = 200
  for i, it in ipairs(gr.list) do
    local l = pin.lines[i]
    if not l then
      l = CreateFrame("Button", nil, pin)
      l:SetHeight(16)
      l.t = l:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); l.t:SetPoint("LEFT"); skinFS(l.t)
      l:SetScript("OnEnter", function(self) GameTooltip:SetOwner(self, "ANCHOR_NONE"); GameTooltip:SetHyperlink(self.link); GameTooltip:Show(); M.PositionTip(GameTooltip, pin) end)
      l:SetScript("OnLeave", function() GameTooltip:Hide() end)
      l:SetScript("OnClick", function(self) if IsModifiedClick and IsModifiedClick("CHATLINK") and ChatEdit_InsertLink then ChatEdit_InsertLink(self.link) end end)
      pin.lines[i] = l
    end
    l.link = it.link
    l:ClearAllPoints(); l:SetPoint("TOPLEFT", 10, -26 - (i - 1) * 16)
    l.t:SetText(fmt("%s  %s  %s", it.link, RS.Gear.FmtGain(it.gain), it.drop and ("Potential drop: " .. it.src) or ("Quest: " .. it.src)))
    local sw = l.t:GetStringWidth() or 200
    l:SetWidth(math.max(sw, 50)); w = math.max(w, sw + 20)
    l:Show()
  end
  pin:SetSize(w, 34 + #gr.list * 16)
  local h = M.hovered
  local avoid = (h and h.c and h.c.dungeon and M.dgFrame and M.dgFrame:IsShown() and M.dgFrame) or h
  pin.avoid = avoid
  if avoid and avoid.GetLeft then
    M.PositionTip(pin, avoid)
  else
    local x, y = GetCursorPosition(); local sc = UIParent:GetEffectiveScale()
    pin:ClearAllPoints(); pin:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x / sc - 10, y / sc + 10)
  end
  pin.away = 0
  pin:Show()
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
  M.hovered = b
  if IsAltKeyDown and IsAltKeyDown() and M.Pin then return M.Pin(it.id, row and row.o.qs) end
  GameTooltip:SetOwner(b, "ANCHOR_NONE")
  local c = RS.Planner.Chunk(it.id)
  GameTooltip:AddLine(c and (c.label or c.name) or it.name)
  if c and row then M.GearLines(c, row.o.qs) end
  if c then GameTooltip:AddLine(fmt("Quests here are for about levels %d-%d", math.min(c.lo, 60), math.min(c.hi, 60)), .7, .7, .7) end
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
  GameTooltip:Show(); M.PositionTip(GameTooltip, b)
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------
local function build()
  frame = CreateFrame("Frame", "RouteScoutMapFrame", UIParent, "BasicFrameTemplateWithInset")
  local sty = lookKit()
  if sty then sty.Window(frame) end           -- modern look: flat panel instead of the template art
  frame:Hide()                                -- built hidden: the first click shows it
  frame:SetSize(WIN_W, WIN_H)
  frame:SetPoint("CENTER")
  frame:SetMovable(true); frame:EnableMouse(true); frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving); frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
  frame:SetFrameStrata("HIGH")
  frame.title = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  frame.title:SetPoint("TOP", 0, -6); frame.title:SetText("RouteScout - your road to 60")
  tinsert(UISpecialFrames, "RouteScoutMapFrame")
  do
    local acc = 0
    frame:HookScript("OnUpdate", function(_, e)
      acc = acc + (e or 0)
      if acc < .25 then return end
      acc = 0
      if RS.Planner and RS.Planner.Busy and RS.Planner.Busy() or RS.Path.deltaProg then pcall(M.UpdateStatus) end
    end)
  end

  scroll = CreateFrame("ScrollFrame", nil, frame)
  scroll:SetPoint("TOPLEFT", 12, -30)
  scroll:SetSize(MAP_W, WIN_H - 60)
  content = CreateFrame("Frame", nil, scroll)
  content:SetSize(MAP_W, 1000)
  scroll:SetScrollChild(content)
  scroll:EnableMouseWheel(true)
  local function clamp(v, max) return math.max(0, math.min(v, math.max(0, max))) end
  -- wheel: sideways by level; Shift + wheel: up/down
  scroll:SetScript("OnMouseWheel", function(self, delta)
    if IsShiftKeyDown and IsShiftKeyDown() then
      local v = clamp(self:GetVerticalScroll() - delta * 40, content:GetHeight() - self:GetHeight())
      self:SetVerticalScroll(v)
      if frame.vbar then frame.vbar:SetValue(v) end
    else
      local v = clamp(self:GetHorizontalScroll() - delta * LV, content:GetWidth() - self:GetWidth())
      self:SetHorizontalScroll(v)
      if frame.hbar then frame.hbar:SetValue(v) end
    end
  end)
  -- a sideways scroll bar under the map (drag it, or use the mouse wheel)
  local ok, hb = pcall(CreateFrame, "Slider", nil, frame, "OptionsSliderTemplate")
  if ok and hb then
    hb:SetPoint("BOTTOMLEFT", 16, 10); hb:SetSize(MAP_W - 8, 14); hb:SetOrientation("HORIZONTAL")
    hb:SetMinMaxValues(0, 1); hb:SetValueStep(1); hb:SetValue(0)
    for _, k in ipairs({ "Low", "High", "Text" }) do local r = rawget(hb, k); if type(r) == "table" and r.Hide then r:Hide() end end
    hb:SetScript("OnValueChanged", function(_, v) scroll:SetHorizontalScroll(v) end)
    frame.hbar = hb
  end
  -- an up/down scroll bar beside the map
  do
    local vb = CreateFrame("Slider", nil, frame)
    vb:SetOrientation("VERTICAL")
    vb:SetPoint("TOPLEFT", scroll, "TOPRIGHT", 2, 0); vb:SetPoint("BOTTOMLEFT", scroll, "BOTTOMRIGHT", 2, 0); vb:SetWidth(12)
    local tr = vb:CreateTexture(nil, "BACKGROUND"); tr:SetAllPoints(); tr:SetColorTexture(0, 0, 0, .35)
    vb:SetThumbTexture("Interface\\Buttons\\UI-ScrollBar-Knob")
    local th = vb:GetThumbTexture(); if th then th:SetSize(16, 24) end
    vb:SetMinMaxValues(0, 1); vb:SetValueStep(1); vb:SetValue(0)
    vb:EnableMouseWheel(true)
    vb:SetScript("OnMouseWheel", function(_, d) local sh = scroll:GetScript("OnMouseWheel"); if sh then sh(scroll, d) end end)
    vb:SetScript("OnValueChanged", function(_, v) scroll:SetVerticalScroll(v) end)
    frame.vbar = vb
  end
  -- scrolling help behind a small "?"
  local qb = CreateFrame("Button", nil, frame)
  qb:SetSize(16, 16); qb:SetPoint("TOPLEFT", 10, -6)
  local qt = qb:CreateFontString(nil, "OVERLAY", "GameFontNormal"); qt:SetPoint("CENTER"); qt:SetText("?")
  qb:SetScript("OnEnter", function(self) GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT"); GameTooltip:AddLine("Scrolling the map", 1, 1, 1)
    GameTooltip:AddLine("Mouse wheel: sideways, one level at a time. Shift + wheel: up/down. Or drag the scroll bars.", .9, .9, .9, true); GameTooltip:Show() end)
  qb:SetScript("OnLeave", function() GameTooltip:Hide() end)
  frame.help = qb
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
  -- gear upgrade marks: on the map, in your bags (and tooltips), on quest rewards
  local gl = side:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"); gl:SetPoint("TOPLEFT", 10, -100); gl:SetText("Show upgrades:")
  local TIPS = {
    map = "On the map: upgrades you'd get by doing that zone part the plan's way. A sword for weapon upgrades and a shield for armor from quest rewards, a bag for dungeon boss drops (not guaranteed). Hover a zone to see the items.",
    bags = "In your bags: a green arrow on items that are upgrades, and a line on item tooltips saying how much better or worse they are.",
    quest = "When choosing a quest reward: a green arrow on the best upgrade, or a gold coin on the one that sells for most if none are upgrades.",
  }
  local x = 92
  for _, k in ipairs({ { "map", "Map" }, { "bags", "Bags" }, { "quest", "Quest rewards" } }) do
    local key, text = k[1], k[2]
    local cbx = CreateFrame("CheckButton", nil, side, "UICheckButtonTemplate")
    cbx:SetSize(22, 22); cbx:SetPoint("TOPLEFT", x, -94)
    local lt = side:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); lt:SetPoint("LEFT", cbx, "RIGHT", 0, 0); lt:SetText(text)
    cbx:SetChecked(not RS.Gear or RS.Gear.Opt(key))
    cbx:SetScript("OnClick", function(self)
      if RS.Gear then RS.Gear.SetOpt(key, self:GetChecked()); if key == "bags" then RS.Gear.MarkBags() end end
      M.Draw()
    end)
    cbx:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_TOP")
      GameTooltip:AddLine(text, 1, 1, 1)
      GameTooltip:AddLine(TIPS[key], .9, .9, .9, true)
      GameTooltip:AddLine("Upgrades are judged against what you're wearing, by a model that learns from how you fight. /rscout gear shows what it has learned.", .6, .8, 1, true)
      GameTooltip:Show()
    end)
    cbx:SetScript("OnLeave", function() GameTooltip:Hide() end)
    x = x + (key == "map" and 56 or 60)
  end
  local function tip(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("Stay at or below my level", 1, 1, 1)
    GameTooltip:AddLine("Favors zone parts whose quests and mobs are at or a little below your level, so you've out-leveled things before you do them. Fights are easier; leveling takes a bit longer.", .9, .9, .9, true)
    GameTooltip:AddLine("A good zone part isn't skipped over one quest that's a little above you.", .9, .9, .9, true)
    GameTooltip:AddLine("Uncheck: the fastest route (quests up to ~2-3 levels above you, which may be a bit more difficult).", .6, .8, 1, true)
    GameTooltip:AddLine("Changing this replans your route.", 1, .82, 0, true)
    GameTooltip:Show()
  end
  cb:SetScript("OnEnter", tip); cb:SetScript("OnLeave", function() GameTooltip:Hide() end)
  local function apply(k) RS.Planner.SetComfort(k); RS.Path.DB().sugg = nil; RS.Path.reason = "setting"; replan(); M.ComputeComfort() end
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
  -- plan options as checkboxes (changing one replans)
  local function option(y, text, tip, get, set, noReplan)
    local c = CreateFrame("CheckButton", nil, side, "UICheckButtonTemplate")
    c:SetSize(22, 22); c:SetPoint("BOTTOMLEFT", 8, y)
    local t = side:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); t:SetPoint("LEFT", c, "RIGHT", 2, 0); t:SetText(text)
    c:SetChecked(get())
    c:SetScript("OnClick", function(self)
      set(self:GetChecked() and true or false)
      if noReplan then return end                              -- a setting that doesn't touch the plan
      RS.Path.DB().sugg = nil; RS.Path.reason = "setting"; replan(); M.ComputeComfort()
    end)
    c:SetScript("OnEnter", function(self) GameTooltip:SetOwner(self, "ANCHOR_TOP"); GameTooltip:AddLine(text, 1, 1, 1); GameTooltip:AddLine(tip, .9, .9, .9, true); if not noReplan then GameTooltip:AddLine("Changing this replans your route.", 1, .82, 0, true) end; GameTooltip:Show() end)
    c:SetScript("OnLeave", function() GameTooltip:Hide() end)
  end
  option(140, "Switch routes without asking",
    "When something changes the best route (a level-up, logging in...), RouteScout asks before switching your zone part. Check this to switch right away instead.",
    function() return RouteScoutDB.settings and RouteScoutDB.settings.autoSwitch end,
    function(v) RouteScoutDB.settings = RouteScoutDB.settings or {}; RouteScoutDB.settings.autoSwitch = v end)
  option(162, "Build my questing around my picked dungeons",
    "On: the run goes where your route passes closest to the dungeon, and its quests are picked up in the zones you're questing in anyway. Off: a trip just for its quests, then the run.",
    function() return not (RouteScoutDB.settings and RouteScoutDB.settings.dungeonFit == false) end,
    function(v) RouteScoutDB.settings = RouteScoutDB.settings or {}; RouteScoutDB.settings.dungeonFit = v and true or false end)
  option(118, "Suggest dungeons when they're worth it",
    "Dungeons are priced like zones: ~90 min a run (incl. finding a group) plus getting and handing in their quests. They go in your plan when they beat questing. Off: no suggested dungeons, but dungeons you check in the Dungeons list still go in.",
    function() return RS.Planner.Dungeons() ~= "never" end, function(v) RS.Planner.SetDungeons(v and "suggest" or "never") end)
  option(96, "Include quests that need bought items",
    "Some quests need crafted goods (bars, cloth, potions...). The plan counts them and the guide reminds you at auction house towns and mailboxes (a bank alt can send them).",
    function() return RS.Planner.Buy() ~= "no" end, function(v) RS.Planner.SetBuy(v and "yes" or "no") end)
  option(74, "Include group (elite) quests when worth it",
    "Elite quests need a group or take ~3x as long solo. The plan keeps them only when they're worth that time.",
    function() return RS.Planner.Group() ~= "skip" end, function(v) RS.Planner.SetGroup(v and "include" or "skip") end)
  option(184, "Modern look",
    "A flatter, modern style for RouteScout's windows. Takes effect after a UI reload.",
    function() return RS.Style and RS.Style.Look() == "modern" end,
    function(v) if RS.Style then RS.Style.SetLook(v and "modern" or "classic") end end, true)
  button("Plan from here", 10, 38, "Plan again from where you're standing now (keeps your picks). Use it when you've moved on: a hearth, a new continent, questing somewhere else.", function()
    RS.Path.PlanFromHere(function() M.comfortTotals = nil; M.Draw(); if frame and frame:IsShown() then M.ComputeComfort() end end); M.Draw() end)
  button("Start over", 148, 38, "Drop all your picks and plan fresh from where you are. Asks first.", function()
    if StaticPopupDialogs and StaticPopup_Show then
      StaticPopupDialogs.ROUTESCOUT_STARTOVER = StaticPopupDialogs.ROUTESCOUT_STARTOVER or {
        text = "Start over? Your zone picks are dropped and the route is planned fresh from where you are. Your dungeon checks stay.",
        button1 = YES or "Yes", button2 = NO or "No", timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
        OnAccept = function() RS.Path.Reset(); RS.Path.fromHere = true; replan(); M.ComputeComfort() end,
      }
      StaticPopup_Show("ROUTESCOUT_STARTOVER")
    else RS.Path.Reset(); replan() end
  end)
  local po = CreateFrame("Button", nil, side, "UIPanelButtonTemplate")
  po:SetSize(130, 24); po:SetPoint("BOTTOMLEFT", 10, 8); po:SetText(RouteScoutDB.settings and RouteScoutDB.settings.mapPathOnly and "Show all zones" or "Hide other zones")
  po:SetScript("OnClick", function()
    RouteScoutDB.settings = RouteScoutDB.settings or {}
    RouteScoutDB.settings.mapPathOnly = not RouteScoutDB.settings.mapPathOnly
    po:SetText(RouteScoutDB.settings.mapPathOnly and "Show all zones" or "Hide other zones")
    M.Draw()
  end)
  button("Dungeons...", 148, 8, "Check the dungeons you want to do: the plan fits them into your questing. Shows what each costs or saves on your plan, its gear upgrades and Legacy challenges.", function() M.ToggleDungeons() end)
  frame:SetScript("OnShow", function() M.Draw() end)
  frame:HookScript("OnHide", function() if M.dgFrame then M.dgFrame:Hide() end end)
  frame:RegisterEvent("MODIFIER_STATE_CHANGED")
  frame:SetScript("OnEvent", function(_, ev, key, down)
    if ev == "MODIFIER_STATE_CHANGED" and down == 1 and (key == "LALT" or key == "RALT") then
      local h = M.hovered
      if h and type(h.IsVisible) == "function" and h:IsVisible() and h:IsMouseOver() then
        if h.item then M.Pin(h.item.id, h.item.rowData and h.item.rowData.o.qs)
        elseif h.c and h.c.dungeon and h.c.d then
          local qs = {}
          for _, q in ipairs(h.c.d.q) do qs[#qs + 1] = q.q end
          M.Pin(h.c.id, qs)
        elseif h.id then M.Pin(h.id) end
      end
    end
  end)
  if RS.Gear then
    local queued
    RS.Gear.OnChange = function()
      if queued or not frame:IsShown() then return end
      queued = true
      C_Timer.After(0.5, function() queued = false; M.Draw() end)
    end
  end
  local mx = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  mx:SetSize(80, 18); mx:SetPoint("TOPRIGHT", -28, -2); mx:SetText("Maximize")
  mx:SetScript("OnClick", function() M.SetMaximized(not maximized); mx:SetText(maximized and "Restore" or "Maximize") end)
  if sty then
    sty.Panel(side, sty.C.row, sty.C.line, 8)
    sty.Button(mx)
    sty.ApplyModern(frame)                    -- checkboxes, buttons, scroll bars, fonts
  end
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
  scroll:SetSize(MAP_W, WIN_H - 60)
  if frame.hbar then frame.hbar:SetSize(MAP_W - 8, 14) end
  side:SetSize(SIDE_W, WIN_H - 40)
  M.Draw()
  if M.dgFrame and M.dgFrame:IsShown() and M.PlaceDungeons then M.PlaceDungeons() end
end

function M.ComputeComfort()
  local s = RS.Path.lastState
  if not s then return end
  if M.comfortJob then M.comfortJob.cancel = true end      -- an older estimate: drop it
  local job
  job = RS.Planner.Run(function() return RS.Planner.ComfortTotals(s) end, function(t)
    if M.comfortJob ~= job then return end
    M.comfortJob = nil
    M.comfortTotals = t; M.DrawSide()
  end, "comfort")
  M.comfortJob = job
  if M.DrawSide then pcall(M.DrawSide) end
end

-- The line under the total: what the planner is busy with right now (it keeps working in the
-- background after the plan itself is done).
function M.UpdateStatus()
  if not (side and side.sub) then return end
  local total = RS.Path.Total()
  local credit = total and RS.Path.RestedCredit and RS.Path.RestedCredit() or 0
  local prog = RS.Path.deltaProg
  local text
  if RS.Path.Busy() then text = "|cffffd100Planning...|r"
  elseif prog then text = fmt("|cffffd100Working out dungeon costs... %d/%d|r", prog[1], prog[2])
  elseif M.comfortJob then text = "|cffffd100Updating time estimates...|r"
  elseif RS.Path.deltaBusy then text = "|cffffd100Working out dungeon costs...|r"
  else text = credit >= 60 and fmt("Rough time to level 60 (rested XP saves ~%d min)", credit / 60 + .5) or "Rough time to level 60" end
  side.sub:SetText(text)
  if dgStatus then
    if prog then dgStatus:SetText(fmt("|cffffd100Working out costs... %d/%d|r", prog[1], prog[2])) else dgStatus:SetText("") end
  end
end

function M.Toggle(show)
  if not RS.Planner or not RS.Planner.Ready() then return RS.Say("Path data isn't loaded.") end
  if not frame then build() end
  if show == nil then show = not frame:IsShown() end
  if show then
    frame:Show()
    if not RS.Path.last then replan() else M.Draw() end
    if not M.comfortTotals then M.ComputeComfort() end
    -- start at the left (your level), top
    C_Timer.After(0, function() scroll:SetHorizontalScroll(0); scroll:SetVerticalScroll(0); if frame.hbar then frame.hbar:SetValue(0) end end)
  else frame:Hide() end
end

function M.IsShown() return frame and frame:IsShown() end

---------------------------------------------------------------------------
-- Dungeon list: check the ones you want; the plan fits them into your questing.
---------------------------------------------------------------------------
local dg, dgRows = nil, {}
local DG_W = 340
local TIERS = { { "Novice Spelunker", 15, 25 }, { "Experienced Spelunker", 26, 45 }, { "Master Spelunker", 46, 60 } }

local function dgQs(c)
  local qs = {}
  for _, q in ipairs(c.d.q) do qs[#qs + 1] = q.q end
  return qs
end

local function dgTip(row)
  local c = row.c
  local dd = c.d
  M.hovered = row
  if IsAltKeyDown and IsAltKeyDown() and M.Pin then return M.Pin(c.id, dgQs(c)) end
  GameTooltip:SetOwner(row, "ANCHOR_NONE")
  GameTooltip:AddLine(dd.name, 1, 1, 1)
  local st, top, bossL = RS.Planner.DungeonWindow(dd)
  if dd.boss then GameTooltip:AddLine(fmt("Final boss: %s, level %d%s", dd.boss.name, dd.boss.lvl, dd.boss.guess and " (best guess)" or ""), .8, .8, .8) end
  if dd.mlo then GameTooltip:AddLine(fmt("Mobs %d-%d", dd.mlo, dd.mhi), .7, .7, .7) end
  if #dd.q > 0 then GameTooltip:AddLine(fmt("Quests for about levels %d-%d", dd.lo, dd.hi), .7, .7, .7)
  else GameTooltip:AddLine("No quests here for your faction: a run for its boss and loot.", .7, .7, .7, true) end
  local L = UnitLevel("player")
  if L > top then GameTooltip:AddLine(fmt("You've out-leveled it (%d levels over the boss): a quick solo detour, no real XP.", L - bossL), 1, .8, .4, true)
  else GameTooltip:AddLine(fmt("Fits your route from level %d%s.", st, (RS.Planner.Comfort() == "easier") and " (staying at or below your level)" or ""), .7, .7, .7, true) end
  if RS.Legacy and RS.Legacy.Needs then
    local ok, tn, done, tierDone = pcall(RS.Legacy.Needs, dd.name)
    if ok and tn then
      if tierDone == true then GameTooltip:AddLine(fmt("Legacy: %s, already done.", tn), .5, .8, .5, true)
      elseif done == true then GameTooltip:AddLine(fmt("Legacy: %s, this one is done.", tn), .5, .8, .5, true)
      else GameTooltip:AddLine(fmt("Legacy: %s, not done yet (you still need this one).", tn), 1, .82, 0, true) end
    end
  end
  local delta = RS.Path.dgDelta and RS.Path.dgDelta[c.id]
  if RS.Path.Wants()[c.id] then GameTooltip:AddLine("Checked: your plan fits this run in.", .4, 1, .4, true)
  elseif delta then
    GameTooltip:AddLine(delta <= 0 and fmt("Saves about %d min on your way to 60 (worth doing).", math.floor(-delta / 60 + .5))
      or fmt("Adds about %d min on your way to 60.", math.floor(delta / 60 + .5)), delta <= 0 and .4 or 1, delta <= 0 and 1 or .8, .4, true)
  end
  local qs = {}
  for _, q in ipairs(dd.q) do qs[#qs + 1] = q.q end
  M.GearLines(c, qs)
  if c.skipped and #c.skipped > 0 then
    GameTooltip:AddLine("Quests it leaves out:", .9, .8, .5)
    for i, sk in ipairs(c.skipped) do
      if i > 6 then break end
      local nm = RS.Planner.QuestName(sk.q) or ("quest " .. sk.q)
      if sk.why == "needs" then
        GameTooltip:AddLine(fmt("  %s: needs '%s' first", nm, sk.pre and RS.Planner.QuestName(sk.pre) or "an earlier quest"), .8, .8, .8, true)
      else
        GameTooltip:AddLine(fmt("  %s: pickup too far (+%d min)", nm, math.floor((sk.extra or 0) / 60 + .5)), .8, .8, .8, true)
      end
    end
  end
  local tier, done = RS.Legacy and RS.Legacy.Needs and RS.Legacy.Needs(dd.name)
  if tier then
    GameTooltip:AddLine(done and fmt("Legacy: done for %s.", tier) or fmt("Legacy: still needed for %s (kill its final boss).", tier), 1, .82, 0, true)
  end
  GameTooltip:Show(); M.PositionTip(GameTooltip, dg or row)
end

function M.DrawDungeons()
  if not dg or not dg:IsShown() then return end
  if RS.Path.dgStale and RS.Path.ComputeDungeonDeltas then RS.Path.ComputeDungeonDeltas() end
  local L = UnitLevel("player")
  local wants = RS.Path.Wants()
  local list = {}
  for _, c in ipairs(RS.Planner.Chunks()) do if c.dungeon and c.d then list[#list + 1] = c end end
  table.sort(list, function(a, b) if a.d.lo ~= b.d.lo then return a.d.lo < b.d.lo end return a.d.name < b.d.name end)
  local st = RS.Legacy and RS.Legacy.Status and RS.Legacy.Status()
  local y, n = -4, 0
  local content2 = dg.content
  for _, r in ipairs(dgRows) do r:Hide(); if rawget(r, "hdr") then r.hdr:Hide() end end
  local function header(text)
    n = n + 1
    local r = dgRows[n]
    if not r then r = CreateFrame("Frame", nil, content2); r:SetSize(DG_W - 40, 18); dgRows[n] = r end
    if not rawget(r, "hdr") then r.hdr = r:CreateFontString(nil, "OVERLAY", "GameFontNormal"); r.hdr:SetPoint("LEFT", 2, 0); skinFS(r.hdr) end
    r.hdr:SetText(text); r.hdr:Show()
    if rawget(r, "cb") then r.cb:Hide(); r.t:Hide(); r.d:Hide(); if rawget(r, "gi") then for _, g in ipairs(r.gi) do g.t:Hide(); g.n:Hide() end end end
    r:ClearAllPoints(); r:SetPoint("TOPLEFT", 4, y); r:Show()
    y = y - 20
  end
  for ti, tier in ipairs(TIERS) do
    local t = st and st.tiers and st.tiers[ti]
    local extra = ""
    if t and t.need and t.need > 0 then extra = t.done and "  |cff40ff40(Legacy done)|r" or fmt("  |cffffd100(Legacy %d/%d)|r", t.have or 0, t.need) end
    header(fmt("%s  (%d-%d)%s", tier[1], tier[2], tier[3], extra))
    for _, c in ipairs(list) do
      local _, _, bl = RS.Planner.DungeonWindow(c.d)
      -- grouped by the Legacy challenge it counts for (so the header matches), else by boss level
      local sec = (bl <= 25 and 1) or (bl <= 45 and 2) or 3
      if RS.Legacy and RS.Legacy.Needs then
        local ok, tn = pcall(RS.Legacy.Needs, c.d.name)
        if ok and tn then for k, tt in ipairs(TIERS) do if tt[1] == tn then sec = k end end end
      end
      if sec == ti then
        n = n + 1
        local r = dgRows[n]
        if not r then r = CreateFrame("Frame", nil, content2); r:SetSize(DG_W - 40, 20); dgRows[n] = r end
        if rawget(r, "hdr") then r.hdr:Hide() end
        if not rawget(r, "cb") then
          r.cb = CreateFrame("CheckButton", nil, r, "UICheckButtonTemplate"); r.cb:SetSize(20, 20); r.cb:SetPoint("LEFT", 0, 0)
          r.t = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); r.t:SetPoint("LEFT", r.cb, "RIGHT", 2, 0); r.t:SetWidth(170); r.t:SetJustifyH("LEFT"); r.t:SetWordWrap(false)
          r.d = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); r.d:SetPoint("RIGHT", -52, 0)
          r:EnableMouse(true)
          r:SetScript("OnEnter", function(self) dgTip(self) end); r:SetScript("OnLeave", function() GameTooltip:Hide() end)
          r.cb:SetScript("OnEnter", function(self) dgTip(self:GetParent()) end); r.cb:SetScript("OnLeave", function() GameTooltip:Hide() end)
          r.cb:SetScript("OnClick", function(self)
            local row = self:GetParent()
            RS.Path.SetWant(row.c.id, self:GetChecked())
            replan()
          end)
          local s = lookKit(); if s then s.ApplyModern(r) end      -- modern look: once per row
        end
        r.c = c
        r.cb:Show(); r.t:Show(); r.d:Show()
        r.cb:SetChecked(wants[c.id] and true or false)
        local wst, wtop = RS.Planner.DungeonWindow(c.d)
        local inRange = L >= wst - 2 and L <= wtop
        local inRoute = false
        for _, sg in ipairs(RS.Path.Segments()) do if sg.id == c.id then inRoute = true end end
        local tag = ""
        local tierName, done, tierDone
        if RS.Legacy and RS.Legacy.Needs then
          local ok, a, b, cc = pcall(RS.Legacy.Needs, c.d.name)
          if ok then tierName, done, tierDone = a, b, cc end
        end
        if tierName and done ~= true and tierDone ~= true then tag = " |cffffd100L|r" end
        local _, _, bl2 = RS.Planner.DungeonWindow(c.d)
        r.t:SetText(fmt("%s%s |cff888888boss %d|r", c.d.name, tag, bl2))
        local delta = RS.Path.dgDelta and RS.Path.dgDelta[c.id]
        local lit = inRange or wants[c.id] or (L > wtop and delta)
        r.t:SetTextColor(lit and 1 or .55, lit and 1 or .55, lit and 1 or .55)
        if wants[c.id] then r.d:SetText("|cff4da6ffyour pick|r")
        elseif inRoute then r.d:SetText("|cff40ff40suggested|r")
        elseif L > wtop and delta then r.d:SetText(fmt("|cff999999+%d min, no XP|r", math.floor(delta / 60 + .5)))
        elseif not inRange then r.d:SetText("")
        elseif delta then r.d:SetText(delta <= 0 and fmt("|cff40ff40saves %d min|r", math.floor(-delta / 60 + .5)) or fmt("|cff999999+%d min|r", math.floor(delta / 60 + .5)))
        else r.d:SetText("|cff666666...|r") end
        local qs = {}
        for _, q in ipairs(c.d.q) do qs[#qs + 1] = q.q end
        M.gearIcons(r, inRange and RS.Gear and RS.Gear.Opt("map") and RS.Gear.ForChunk(c, qs) or nil)
        r:ClearAllPoints(); r:SetPoint("TOPLEFT", 4, y); r:Show()
        y = y - 21
      end
    end
    y = y - 6
  end
  content2:SetHeight(-y + 10)
end

-- Scroll bars follow the map's size (after a redraw or a resize)
function M.SyncBars()
  if not (scroll and content) then return end
  local mw = math.max(0, content:GetWidth() - scroll:GetWidth())
  local mh = math.max(0, content:GetHeight() - scroll:GetHeight())
  if frame.hbar then frame.hbar:SetMinMaxValues(0, math.max(1, mw)); if (frame.hbar:GetValue() or 0) > mw then frame.hbar:SetValue(mw) end end
  if frame.vbar then
    frame.vbar:SetMinMaxValues(0, math.max(1, mh))
    if (frame.vbar:GetValue() or 0) > mh then frame.vbar:SetValue(mh) end
    -- the thumb shows how much of the map fits: a short scroll gets a long thumb
    local th = frame.vbar.GetThumbTexture and frame.vbar:GetThumbTexture()
    local track = scroll:GetHeight() or 0
    local ch = content:GetHeight() or 1
    if th and track > 0 and ch > 0 then pcall(th.SetHeight, th, math.max(24, math.floor(track * math.min(1, track / ch)))) end
    if mh <= 0 then frame.vbar:Hide() else frame.vbar:Show() end
  end
end

-- The dungeon list opens beside the map; if that would leave the screen (e.g. maximized), it
-- opens inside the window instead, over the right side of the map.
local function placeDungeons()
  if not dg then return end
  dg:ClearAllPoints()
  local right = frame:GetRight() or 0
  local screen = UIParent:GetRight() or (UIParent:GetWidth() or 0)
  local s1, s2 = frame:GetEffectiveScale() or 1, UIParent:GetEffectiveScale() or 1
  local fh = frame:GetHeight() or 560
  if (right * s1 + (DG_W + 4) * s1) > screen * s2 then
    dg:SetPoint("TOPRIGHT", side, "TOPLEFT", -20, 2)     -- inside the window, a little shorter
    dg:SetHeight(math.max(300, fh - 50))
  else
    dg:SetPoint("TOPLEFT", frame, "TOPRIGHT", 2, 0)       -- beside it, same height
    dg:SetHeight(fh)
  end
end
M.PlaceDungeons = placeDungeons

function M.ToggleDungeons()
  if not dg then
    dg = CreateFrame("Frame", "RouteScoutDungeonFrame", frame, "BasicFrameTemplateWithInset")
    local sty = lookKit()
    if sty then sty.Window(dg) end
    dg:SetSize(DG_W, 560); dg:SetPoint("TOPLEFT", frame, "TOPRIGHT", 2, 0)
    dg:SetFrameStrata("DIALOG"); dg:SetClampedToScreen(true)
    local tt = rawget(dg, "TitleText"); if type(tt) == "table" then tt:SetText("Dungeons") end
    local up = CreateFrame("CheckButton", nil, dg, "UICheckButtonTemplate")
    up:SetSize(22, 22); up:SetPoint("TOPLEFT", 10, -28)
    local ut = dg:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); ut:SetPoint("LEFT", up, "RIGHT", 2, 0)
    ut:SetText("Also go for dungeon quests with gear upgrades")
    up:SetChecked(RouteScoutDB.settings and RouteScoutDB.settings.dgUpgrades)
    up:SetScript("OnClick", function(self) RouteScoutDB.settings = RouteScoutDB.settings or {}; RouteScoutDB.settings.dgUpgrades = self:GetChecked() and true or false; RS.Path.reason = "setting"; replan() end)
    up:SetScript("OnEnter", function(self) GameTooltip:SetOwner(self, "ANCHOR_TOP"); GameTooltip:AddLine("Dungeon quests with gear upgrades", 1, 1, 1)
      GameTooltip:AddLine("A dungeon quest normally goes in only if its XP pays for the trip to pick it up. With this on, a quest whose reward is a good upgrade for you goes in too.", .9, .9, .9, true)
      GameTooltip:AddLine("Changing this replans your route.", 1, .82, 0, true); GameTooltip:Show() end)
    up:SetScript("OnLeave", function() GameTooltip:Hide() end)
    local help = dg:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall"); help:SetPoint("TOPLEFT", 12, -52); help:SetWidth(DG_W - 24); help:SetJustifyH("LEFT")
    help:SetText("Check a dungeon to add it to your plan (your pick). Suggested: the plan added it because it saves time. |cffffd100L|r: still needed for a Legacy challenge.")
    local sf = CreateFrame("ScrollFrame", nil, dg, "UIPanelScrollFrameTemplate")
    sf:SetPoint("TOPLEFT", 8, -80); sf:SetPoint("BOTTOMRIGHT", -28, 34)
    -- bottom row: clear all checks, and what's still being worked out
    local clr = CreateFrame("Button", nil, dg, "UIPanelButtonTemplate")
    clr:SetSize(100, 22); clr:SetPoint("BOTTOMLEFT", 10, 8); clr:SetText("Clear picks")
    clr:SetScript("OnClick", function()
      local any = false
      for id in pairs(RS.Path.Wants()) do RS.Path.SetWant(id, false); any = true end
      if any then replan() end
    end)
    clr:SetScript("OnEnter", function(self) GameTooltip:SetOwner(self, "ANCHOR_TOP"); GameTooltip:AddLine("Clear picks", 1, 1, 1)
      GameTooltip:AddLine("Uncheck every dungeon you picked. Changing this replans your route.", .9, .9, .9, true); GameTooltip:Show() end)
    clr:SetScript("OnLeave", function() GameTooltip:Hide() end)
    dgStatus = dg:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"); dgStatus:SetPoint("LEFT", clr, "RIGHT", 10, 0)
    local c2 = CreateFrame("Frame", nil, sf); c2:SetSize(DG_W - 40, 800); sf:SetScrollChild(c2)
    dg.content = c2
    if sty then sty.ApplyModern(dg) end
    M.dgFrame = dg
    dg:Hide()
  end
  if dg:IsShown() then dg:Hide() else placeDungeons(); dg:Show(); M.DrawDungeons() end
end
