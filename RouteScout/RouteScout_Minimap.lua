-- RouteScout minimap button: left-click shows/hides the guide, right-click opens the path map,
-- drag to move it around the minimap edge. /rscout minimap on|off to show or hide it.

local RS = _G.RouteScout
local M = {}
RS.Minimap = M
local btn

local function settings()
  RouteScoutDB.minimap = RouteScoutDB.minimap or { shown = true, angle = 200 }
  return RouteScoutDB.minimap
end

local function place()
  local a = math.rad(settings().angle or 200)
  local r = (Minimap:GetWidth() / 2) + 6
  btn:ClearAllPoints()
  btn:SetPoint("CENTER", Minimap, "CENTER", math.cos(a) * r, math.sin(a) * r)
end

local function build()
  -- The "LibDBIcon10_" name lets minimap-button collectors pick it up.
  btn = CreateFrame("Button", "LibDBIcon10_RouteScout", Minimap)
  btn:SetSize(31, 31)
  btn:SetFrameStrata("MEDIUM")
  btn:SetFrameLevel(8)
  btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  btn:RegisterForDrag("LeftButton")
  btn:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
  local icon = btn:CreateTexture(nil, "BACKGROUND")
  icon:SetTexture("Interface\\Icons\\INV_Misc_Map_01")
  icon:SetSize(20, 20)
  icon:SetPoint("CENTER", 0, 1)
  local border = btn:CreateTexture(nil, "OVERLAY")
  border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
  border:SetSize(53, 53)
  border:SetPoint("TOPLEFT")

  btn:SetScript("OnClick", function(_, button)
    if button == "RightButton" then
      if RS.Map then pcall(RS.Map.Toggle) end
    elseif RS.Guide then
      pcall(RS.Guide.Command, nil)
    end
  end)
  btn:SetScript("OnDragStart", function(self)
    self:SetScript("OnUpdate", function()
      local mx, my = Minimap:GetCenter()
      local cx, cy = GetCursorPosition()
      local scale = Minimap:GetEffectiveScale()
      settings().angle = math.deg(math.atan2(cy / scale - my, cx / scale - mx))
      place()
    end)
  end)
  btn:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
  btn:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:AddLine("RouteScout")
    if RS.Guide and RS.Guide.Status then GameTooltip:AddLine(RS.Guide.Status(), 1, 1, 1) end
    GameTooltip:AddLine("Left-click: show/hide guide", 0.7, 0.7, 0.7)
    GameTooltip:AddLine("Right-click: path map   Drag: move", 0.7, 0.7, 0.7)
    GameTooltip:Show()
  end)
  btn:SetScript("OnLeave", function() GameTooltip:Hide() end)
  place()
end

function M.Init()
  if not Minimap then return end
  if not btn then build() end
  if settings().shown then btn:Show() else btn:Hide() end
end

function M.Set(on)
  settings().shown = on
  M.Init()
  RS.Say("Minimap button %s.", on and "shown" or "hidden (/rscout minimap on to bring it back)")
end
