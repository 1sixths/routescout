-- RouteScout style kit (optional "modern look"): palette, Inter fonts, flat panels, and a reskin
-- pass for frames built from Blizzard templates. Everything here is purely visual: no key
-- bindings, no input handlers, no planner logic. When the look is "classic" nothing runs.
local ADDON, NS = ...
local RS = _G.RouteScout
local S = {}
RS.Style = S
if type(NS) == "table" then NS.Style = S end

local floor, ceil, max, min = math.floor, math.ceil, math.max, math.min
local MEDIA = "Interface\\AddOns\\RouteScout\\Media\\"

---------------------------------------------------------------------------
-- Which look is active. Read once (at the first window build, after the saved data is loaded)
-- so a window is never half classic and half modern; a change applies after a reload.
---------------------------------------------------------------------------
local active
function S.IsModern()
  if active == nil then
    local db = _G.RouteScoutDB
    if type(db) ~= "table" then return false end        -- saved data not loaded yet: ask again later
    local st = db.settings
    active = (type(st) == "table" and st.look == "modern") and "modern" or "classic"
  end
  return active == "modern"
end

-- The saved choice (may differ from the active look until the next reload).
function S.Look()
  local db = _G.RouteScoutDB
  local st = type(db) == "table" and db.settings
  return (type(st) == "table" and st.look == "modern") and "modern" or "classic"
end

local function reloadUI() if ReloadUI then ReloadUI() end end

-- Save the look; ask for a reload if it differs from what is showing now.
function S.SetLook(look)
  look = (look == "modern") and "modern" or "classic"
  if type(_G.RouteScoutDB) ~= "table" then return end
  _G.RouteScoutDB.settings = _G.RouteScoutDB.settings or {}
  _G.RouteScoutDB.settings.look = look
  local showing = active
  if showing == nil then showing = "classic" end
  if showing ~= look and StaticPopupDialogs and StaticPopup_Show then
    StaticPopupDialogs["ROUTESCOUT_RELOADUI"] = StaticPopupDialogs["ROUTESCOUT_RELOADUI"] or {
      text = "RouteScout: reload the UI to apply the new look?",
      button1 = "Reload", button2 = "Later",
      OnAccept = reloadUI,
      timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
    }
    pcall(StaticPopup_Show, "ROUTESCOUT_RELOADUI")
  end
end

---------------------------------------------------------------------------
-- Palette
---------------------------------------------------------------------------
local function hex(h)
  h = h:gsub("#", "")
  return {
    tonumber(h:sub(1, 2), 16) / 255,
    tonumber(h:sub(3, 4), 16) / 255,
    tonumber(h:sub(5, 6), 16) / 255,
  }
end
S.Hex = hex

local C = {
  bg         = hex("0b0d12"),
  panel      = hex("161a23"),
  row        = hex("12151d"),
  rowHover   = hex("1a1f2a"),
  ghost      = hex("10131a"),
  border     = hex("262a33"),
  line       = hex("1f232c"),
  gold       = hex("ffd76a"),
  goldHi     = hex("fff0b8"),
  goldFill   = hex("2a2414"),
  goldHover  = hex("3a3220"),
  goldPress  = hex("1d190d"),
  goldBorder = hex("3a3424"),
  text       = hex("e9e6df"),
  sub        = hex("c9c6bd"),
  muted      = hex("8d8a82"),
  dim        = hex("5d5a53"),
}
S.C = C

function S.Color(fs, c, a)
  pcall(fs.SetTextColor, fs, c[1], c[2], c[3], a or c[4] or 1)
end

---------------------------------------------------------------------------
-- Fonts (Inter; the stock font stays if the files cannot be loaded)
---------------------------------------------------------------------------
local FILES = { r = "Inter-Regular.ttf", s = "Inter-SemiBold.ttf", b = "Inter-Bold.ttf" }
S.fontFailed = false

local function skipped(obj) return rawget(obj, "_rsFont") end

-- Set Inter on one FontString, keeping its size. weight: "r" | "s" | "b" (default by size).
function S.Text(fs, weight)
  if type(fs) ~= "table" or not S.IsModern() or S.fontFailed or skipped(fs) then return end
  rawset(fs, "_rsFont", true)
  pcall(function()
    local _, size, flags = fs:GetFont()
    if type(size) ~= "number" or size < 6 then size = 12 end
    if type(flags) ~= "string" then flags = "" end
    local w = weight or (size >= 13 and "s" or "r")
    local ok, res = pcall(fs.SetFont, fs, MEDIA .. (FILES[w] or FILES.r), size, flags)
    if not ok or res == false then S.fontFailed = true end
  end)
end

-- A font object (for button states, which the game restyles on hover/press/disable).
local fobjs = {}
local function fontObj(key, size, w, c)
  if fobjs[key] ~= nil then return fobjs[key] or nil end
  fobjs[key] = false
  if not CreateFont or S.fontFailed then return nil end
  local ok, fo = pcall(CreateFont, "RouteScoutFont_" .. key)
  if not ok or not fo then return nil end
  local ok2, res = pcall(fo.SetFont, fo, MEDIA .. FILES[w], size, "")
  if not ok2 or res == false then S.fontFailed = true; return nil end
  pcall(fo.SetTextColor, fo, c[1], c[2], c[3], 1)
  fobjs[key] = fo
  return fo
end

---------------------------------------------------------------------------
-- Flat panels (rounded textures when the slice API exists, plain squares otherwise)
---------------------------------------------------------------------------
local function Round(tex, radius)
  local r = (radius or 8) > 5 and 8 or 4
  pcall(tex.SetTexture, tex, MEDIA .. (r == 8 and "Round8.tga" or "Round4.tga"))
  local ok = false
  if Enum and Enum.UITextureSliceMode and tex.SetTextureSliceMargins and tex.SetTextureSliceMode then
    ok = pcall(function()
      tex:SetTextureSliceMargins(r, r, r, r)
      tex:SetTextureSliceMode(Enum.UITextureSliceMode.Stretched)
    end)
  end
  rawset(tex, "_plain", not ok)
end

local function Paint(tex, c, a)
  a = a or c[4] or 1
  if rawget(tex, "_plain") then
    pcall(tex.SetColorTexture, tex, c[1], c[2], c[3], a)
  else
    pcall(tex.SetVertexColor, tex, c[1], c[2], c[3], a)
  end
end
S.Paint = Paint

-- Fill + optional 1px border behind any frame. Adds frame:SetFill / frame:SetBorder.
function S.Skin(frame, fill, radius, border)
  local ok = pcall(function()
    local b = frame:CreateTexture(nil, "BACKGROUND", nil, -1)
    b:SetAllPoints(frame)
    Round(b, radius)
    local f = frame:CreateTexture(nil, "BACKGROUND", nil, 0)
    Round(f, radius)
    rawset(frame, "_skinBorder", b); rawset(frame, "_skinFill", f)
    local has = false
    local function layout()
      f:ClearAllPoints()
      if has then
        f:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, -1)
        f:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -1, 1)
      else
        f:SetAllPoints(frame)
      end
    end
    rawset(frame, "SetFill", function(_, c, a) Paint(f, c, a) end)
    rawset(frame, "SetBorder", function(_, c, a)
      if c then has = true; b:Show(); Paint(b, c, a) else has = false; b:Hide() end
      layout()
    end)
    frame:SetBorder(border)
    frame:SetFill(fill or C.panel)
  end)
  return ok
end

---------------------------------------------------------------------------
-- Reskin helpers: each skips anything missing and never raises.
---------------------------------------------------------------------------
local function objType(o)
  local ok, t = pcall(o.GetObjectType, o)
  return ok and type(t) == "string" and t or nil
end

local function hide(o)
  if type(o) ~= "table" then return end
  if o.Hide then pcall(o.Hide, o) end
  if o.SetAlpha then pcall(o.SetAlpha, o, 0) end
end

local ART_KEYS = {
  "NineSlice", "Bg", "TitleBg", "TopTileStreaks", "Inset", "InsetBg", "PortraitContainer", "portrait",
  "TopLeftCorner", "TopRightCorner", "BottomLeftCorner", "BottomRightCorner",
  "TopBorder", "BottomBorder", "LeftBorder", "RightBorder", "Border", "Background", "Left", "Middle", "Right",
}

local function hideKeys(f, keys)
  for _, k in ipairs(keys) do
    local o = rawget(f, k)
    if type(o) == "table" then
      hide(o)
      -- a template frame (Inset, NineSlice): hide what it holds too
      if o.GetChildren then
        local ok, kids = pcall(function() return { o:GetChildren() } end)
        if ok then for _, kid in ipairs(kids) do hide(kid) end end
      end
    end
  end
end

-- Hide every Texture a template put on a frame (call before adding your own), except `keep`.
local function hideRegions(f, keep)
  local ok, regs = pcall(function() return { f:GetRegions() } end)
  if not ok then return end
  for _, r in ipairs(regs) do
    if type(r) == "table" and objType(r) == "Texture" and not (keep and keep[r]) then hide(r) end
  end
end

-- Window with template art (BasicFrameTemplateWithInset and the like): flat dark panel.
function S.Window(f)
  if type(f) ~= "table" or not S.IsModern() or rawget(f, "_rsWin") then return end
  rawset(f, "_rsWin", true)
  pcall(function()
    hideKeys(f, ART_KEYS)
    hideRegions(f)
    if f.SetBackdrop then pcall(f.SetBackdrop, f, nil) end
    S.Skin(f, C.panel, 8, C.border)
    local tt = rawget(f, "TitleText")
    if type(tt) == "table" then S.Text(tt, "s"); S.Color(tt, C.text) end
    local cb = rawget(f, "CloseButton")
    if type(cb) == "table" then S.Close(cb) end
  end)
end

-- A plain (non-template) frame: flat fill + thin border.
function S.Panel(f, fill, border, radius)
  if type(f) ~= "table" or not S.IsModern() or rawget(f, "_rsPanel") then return end
  rawset(f, "_rsPanel", true)
  pcall(function()
    hideKeys(f, { "NineSlice" })
    S.Skin(f, fill or C.panel, radius or 8, border or C.border)
  end)
end

-- A tooltip-style backdrop frame (TooltipBackdropTemplate).
function S.Tooltip(f)
  if type(f) ~= "table" or not S.IsModern() or rawget(f, "_rsPanel") then return end
  rawset(f, "_rsPanel", true)
  pcall(function()
    hideKeys(f, { "NineSlice" })
    hideRegions(f)
    if f.SetBackdrop then pcall(f.SetBackdrop, f, nil) end
    S.Skin(f, C.panel, 8, C.border)
  end)
end

-- UIPanelButtonTemplate -> flat button with the gold accent.
function S.Button(b)
  if type(b) ~= "table" or not S.IsModern() or rawget(b, "_rsBtn") then return end
  rawset(b, "_rsBtn", true)
  pcall(function()
    local keep = {}
    local function state(getter, fn)
      if not b[getter] then return end
      local ok, t = pcall(b[getter], b)
      if ok and type(t) == "table" then keep[t] = true; pcall(fn, t) end
    end
    state("GetNormalTexture", function(t) t:SetAlpha(0) end)
    state("GetPushedTexture", function(t) t:SetColorTexture(C.goldPress[1], C.goldPress[2], C.goldPress[3], 0.6) end)
    state("GetDisabledTexture", function(t) t:SetColorTexture(C.ghost[1], C.ghost[2], C.ghost[3], 0.8) end)
    state("GetHighlightTexture", function(t)
      t:SetColorTexture(C.goldHover[1], C.goldHover[2], C.goldHover[3], 0.55)
      t:ClearAllPoints(); t:SetAllPoints(b)
    end)
    hideKeys(b, { "Left", "Middle", "Right" })
    hideRegions(b, keep)
    S.Skin(b, C.goldFill, 4, C.goldBorder)
    local f12, f12h, f12d = fontObj("btn", 12, "s", C.gold), fontObj("btnHi", 12, "s", C.goldHi), fontObj("btnDis", 12, "s", C.dim)
    if f12 and b.SetNormalFontObject then pcall(b.SetNormalFontObject, b, f12) end
    if f12h and b.SetHighlightFontObject then pcall(b.SetHighlightFontObject, b, f12h) end
    if f12d and b.SetDisabledFontObject then pcall(b.SetDisabledFontObject, b, f12d) end
    local fs = b.GetFontString and b:GetFontString()
    if type(fs) == "table" then
      if not f12 then S.Text(fs, "s") else rawset(fs, "_rsFont", true) end
      S.Color(fs, C.gold)
    end
  end)
end

-- The window's close button: flat square with an x.
function S.Close(b)
  if type(b) ~= "table" or not S.IsModern() or rawget(b, "_rsBtn") then return end
  S.Button(b)
  pcall(function()
    local fs = b:CreateFontString(nil, "OVERLAY")
    fs:SetPoint("CENTER", b, "CENTER", 0, 0)
    fs:SetFont(MEDIA .. FILES.s, 14, "")
    rawset(fs, "_rsFont", true)
    S.Color(fs, C.sub)
    fs:SetText(S.fontFailed and "x" or "\195\151")
  end)
end

-- UICheckButtonTemplate -> flat box with a gold check.
function S.Check(c)
  if type(c) ~= "table" or not S.IsModern() or rawget(c, "_rsChk") then return end
  rawset(c, "_rsChk", true)
  pcall(function()
    local w = c.GetWidth and c:GetWidth()
    local size = (type(w) == "number" and w > 0) and max(12, min(18, floor(w - 4))) or 18
    local keep = {}
    local function state(getter, fn)
      if not c[getter] then return end
      local ok, t = pcall(c[getter], c)
      if ok and type(t) == "table" then keep[t] = true; pcall(fn, t) end
    end
    state("GetNormalTexture", function(t) t:SetAlpha(0) end)
    state("GetPushedTexture", function(t) t:SetAlpha(0) end)
    state("GetDisabledTexture", function(t) t:SetAlpha(0) end)
    state("GetDisabledCheckedTexture", function(t) t:SetAlpha(0.4) end)
    state("GetHighlightTexture", function(t)
      t:SetColorTexture(1, 1, 1, 0.08)
      t:ClearAllPoints(); t:SetPoint("CENTER", c, "CENTER", 0, 0); t:SetSize(size, size)
    end)
    -- the template's check mark, tinted gold, sitting over the box
    state("GetCheckedTexture", function(t)
      t:SetDesaturated(true)
      t:SetVertexColor(C.gold[1], C.gold[2], C.gold[3], 1)
      t:ClearAllPoints(); t:SetPoint("CENTER", c, "CENTER", 0, 0); t:SetSize(size + 8, size + 8)
    end)
    hideRegions(c, keep)
    local b = c:CreateTexture(nil, "BACKGROUND", nil, -1)
    b:SetPoint("CENTER", c, "CENTER", 0, 0); b:SetSize(size, size)
    Round(b, 4); Paint(b, C.border)
    local f = c:CreateTexture(nil, "BACKGROUND", nil, 0)
    f:SetPoint("CENTER", c, "CENTER", 0, 0); f:SetSize(size - 2, size - 2)
    Round(f, 4); Paint(f, C.ghost)
    local tx = rawget(c, "Text")
    if type(tx) == "table" then S.Text(tx, "r") end
  end)
end

-- A Slider: flat track, flat thumb (horizontal or vertical).
function S.Slider(sl)
  if type(sl) ~= "table" or not S.IsModern() or rawget(sl, "_rsSlider") then return end
  rawset(sl, "_rsSlider", true)
  pcall(function()
    local thumb = sl.GetThumbTexture and sl:GetThumbTexture()
    local keep = {}
    if type(thumb) == "table" then keep[thumb] = true end
    hideRegions(sl, keep)
    if sl.SetBackdrop then pcall(sl.SetBackdrop, sl, nil) end
    local ok, o = pcall(sl.GetOrientation, sl)
    local vertical = ok and o == "VERTICAL"
    local tr = sl:CreateTexture(nil, "BACKGROUND")
    tr:SetColorTexture(C.line[1], C.line[2], C.line[3], 1)
    if vertical then
      tr:SetWidth(4); tr:SetPoint("TOP", sl, "TOP", 0, 0); tr:SetPoint("BOTTOM", sl, "BOTTOM", 0, 0)
    else
      tr:SetHeight(4); tr:SetPoint("LEFT", sl, "LEFT", 0, 0); tr:SetPoint("RIGHT", sl, "RIGHT", 0, 0)
    end
    if type(thumb) == "table" then
      thumb:SetColorTexture(0.35, 0.37, 0.42, 1)
      if vertical then thumb:SetSize(8, 28) else thumb:SetSize(28, 8) end
    end
  end)
end

-- UIPanelScrollFrameTemplate: slim flat bar, no arrow buttons.
function S.ScrollFrame(sf)
  if type(sf) ~= "table" or not S.IsModern() or rawget(sf, "_rsScroll") then return end
  rawset(sf, "_rsScroll", true)
  pcall(function()
    local bar = rawget(sf, "ScrollBar")
    if type(bar) ~= "table" then return end
    for _, k in ipairs({ "ScrollUpButton", "ScrollDownButton" }) do
      local b = rawget(bar, k)
      if type(b) == "table" then
        hide(b)
        if b.EnableMouse then pcall(b.EnableMouse, b, false) end
      end
    end
    S.Slider(bar)
    bar:ClearAllPoints()
    bar:SetPoint("TOPLEFT", sf, "TOPRIGHT", 6, 0)
    bar:SetPoint("BOTTOMLEFT", sf, "BOTTOMRIGHT", 6, 0)
    bar:SetWidth(10)
  end)
end

---------------------------------------------------------------------------
-- Generic pass: restyle what hangs under a frame (checkboxes, sliders, scroll bars, panel
-- buttons, FontStrings). Each frame is done once (flag), so calling it again on a row is cheap.
---------------------------------------------------------------------------
local function walk(f, depth)
  if type(f) ~= "table" or depth > 6 or rawget(f, "_rsWalked") then return end
  rawset(f, "_rsWalked", true)
  local t = objType(f)
  if t == "CheckButton" then S.Check(f)
  elseif t == "Slider" then S.Slider(f)
  elseif t == "ScrollFrame" then S.ScrollFrame(f)
  elseif t == "Button" and (rawget(f, "Left") or rawget(f, "Middle")) then S.Button(f) end
  local ok, regs = pcall(function() return { f:GetRegions() } end)
  if ok then
    for _, r in ipairs(regs) do
      if type(r) == "table" and objType(r) == "FontString" then S.Text(r) end
    end
  end
  local ok2, kids = pcall(function() return { f:GetChildren() } end)
  if ok2 then
    for i, kid in ipairs(kids) do
      if i > 300 then break end
      walk(kid, depth + 1)
    end
  end
end

function S.ApplyModern(f)
  if type(f) ~= "table" or not S.IsModern() then return end
  pcall(walk, f, 0)
end
