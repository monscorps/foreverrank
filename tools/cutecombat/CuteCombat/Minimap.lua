-- SPDX-License-Identifier: GPL-3.0-or-later
-- The minimap button, as Cute's and Cute Auras' are made: the emblem cut round on the minimap's dark disc under the
-- tracking ring, dragged around the minimap's edge. The emblem is Cute's girl on a storm-violet aura
-- (tools/cutecombat/make_logo.py), so the three sit apart side by side. A click: the window. A right-click: a menu.
-- Options' "Minimap button" shows or hides it.
local _, K = ...
local Mm = K.Part("Minimap", {})

local RING = "Interface\\Minimap\\MiniMap-TrackingBorder"
local DISC = "Interface\\Minimap\\UI-Minimap-Background"
local ROUND = "Interface\\CharacterFrame\\TempPortraitAlphaMask"
local GLOW = "Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight"
local LOGO = "Interface\\AddOns\\CuteCombat\\art\\logo.png" -- (a .png needs its extension in the path on this client)

local button
local function place()
  if not (button and Minimap) then return end
  local angle = math.rad(tonumber(K.Settings().minimapPos) or 215)
  local r = (Minimap:GetWidth() or 140) / 2 + 10
  local x, y = math.cos(angle) * r, math.sin(angle) * r
  local shape = type(GetMinimapShape) == "function" and K.Plain(select(2, pcall(GetMinimapShape))) or "ROUND"
  if shape ~= "ROUND" and type(shape) == "string" then
    local d = r * 1.4142
    x = math.max(-r, math.min(r, math.cos(angle) * d))
    y = math.max(-r, math.min(r, math.sin(angle) * d))
  end
  button:ClearAllPoints()
  button:SetPoint("CENTER", Minimap, "CENTER", x, y)
end

local function menu(owner)
  if type(MenuUtil) ~= "table" or type(MenuUtil.CreateContextMenu) ~= "function" then return end
  local function entry(root, text, fn) root:CreateButton(text, K.Safe(fn, "minimap menu: " .. text)) end
  MenuUtil.CreateContextMenu(owner, function(_, root)
    if root.CreateTitle then root:CreateTitle("Cute Combat") end
    entry(root, "The log", function() K.Window.Open() end)
    entry(root, "Options", function() K.Window.Open(nil, "options") end)
    if root.CreateDivider then root:CreateDivider() end
    entry(root, K.Settings().locked and "Move the overlay" or "Lock the overlay", function()
      K.Settings().locked = not K.Settings().locked
      K.Strip.Refresh()
      if K.Window then K.Window.Refresh() end
    end)
  end)
end

local function build()
  if button or not Minimap then return end
  local b = CreateFrame("Button", "CuteCombatMinimapButton", Minimap)
  button = b
  b:SetSize(32, 32)
  b:SetFrameStrata("MEDIUM")
  b:SetFrameLevel(8)
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b:RegisterForDrag("LeftButton")
  b:SetMovable(true)
  local function tex(layer, file, w, h)
    local t = b:CreateTexture(nil, layer)
    t:SetTexture(file)
    t:SetSize(w, h)
    return t
  end
  local disc = tex("BACKGROUND", DISC, 20, 20)
  disc:SetPoint("TOPLEFT", 7, -5)
  local icon = tex("ARTWORK", LOGO, 20, 20)
  icon:SetPoint("TOPLEFT", 7, -5)
  if b.CreateMaskTexture and icon.AddMaskTexture then
    local mask = b:CreateMaskTexture()
    mask:SetTexture(ROUND, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    mask:SetAllPoints(icon)
    pcall(icon.AddMaskTexture, icon, mask)
  else
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  end
  local ring = tex("OVERLAY", RING, 54, 54)
  ring:SetPoint("TOPLEFT")
  b:SetHighlightTexture(GLOW, "ADD")
  local drag = K.Safe(function()
    local mx, my = Minimap:GetCenter()
    local cx, cy = GetCursorPosition()
    local scale = Minimap:GetEffectiveScale()
    if not (mx and cx and scale) then return end
    cx, cy = cx / scale, cy / scale
    K.Settings().minimapPos = math.deg(math.atan2(cy - my, cx - mx))
    place()
  end, "minimap button: drag")
  b:SetScript("OnDragStart", function(self) self:SetScript("OnUpdate", drag) end)
  b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
  b:SetScript("OnClick", K.Safe(function(self, which)
    if which == "RightButton" then menu(self) else K.Window.Toggle() end
  end, "minimap button"))
  b:SetScript("OnEnter", function(self)
    if not GameTooltip then return end
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:SetText("Cute Combat", 0.67, 0.67, 1)
    GameTooltip:AddLine("Click: the log. Right-click: menu. Drag: move.", 0.7, 0.7, 0.7, true)
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
  place()
end
function Mm.Update()
  if K.Settings().minimap == false then if button then button:Hide() end return end
  build()
  if button then button:Show(); place() end
end
function Mm:Init() Mm.Update() end
