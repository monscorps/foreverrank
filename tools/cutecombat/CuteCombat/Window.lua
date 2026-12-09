-- SPDX-License-Identifier: GPL-3.0-or-later
-- Window (/ccombat): every mob and boss learned on the left, newest first, with a search box; the chosen one's card on
-- the right: who it is, where it was met, and per ability its damage, how often, AoE or not and the damage type.
-- The game's own window frame, scroll bars, buttons and tick boxes.
local _, K = ...
local W = K.Part("Window", { mobRows = {}, abilRows = {} })
local WIDTH, HEIGHT, LIST = 680, 460, 200
local QUESTION = "Interface\\Icons\\INV_Misc_QuestionMark"
local MELEE = "Interface\\Icons\\Ability_MeleeDamage"

local function label(parent, font, justify)
  local t = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
  t:SetJustifyH(justify or "LEFT")
  return t
end
local function spellName(id) return id and C_Spell and K.Ask(C_Spell.GetSpellName, id) or nil end

function W.AbilityName(a)
  if a.kind == "melee" then return "Melee" end
  if a.id then return spellName(a.id) or K.Learn.Label(a) end
  if a.cands then
    local names = {}
    for _, id in ipairs(a.cands) do names[#names + 1] = spellName(id) or ("spell " .. id) end
    return table.concat(names, " or ")
  end
  return K.Learn.Label(a)
end
local function abilityIcon(a)
  if a.kind == "melee" then return MELEE end
  local id = a.id or (a.cands and a.cands[1])
  return id and C_Spell and K.Ask(C_Spell.GetSpellTexture, id) or QUESTION
end

local function sortedMobs(filter)
  local list = {}
  filter = filter and filter ~= "" and filter:lower() or nil
  for _, m in pairs(K.DB().mobs) do
    if type(m) == "table" and type(m.name) == "string" and (not filter or m.name:lower():find(filter, 1, true)) then list[#list + 1] = m end
  end
  table.sort(list, function(a, b)
    if (a.last or 0) ~= (b.last or 0) then return (a.last or 0) > (b.last or 0) end
    return a.name < b.name
  end)
  return list
end

local function mobLine(m)
  local parts = {}
  if m.boss then parts[#parts + 1] = "Boss"
  elseif m.class == "elite" or m.class == "rareelite" then parts[#parts + 1] = "Elite"
  elseif m.class == "rare" then parts[#parts + 1] = "Rare"
  elseif m.class == "worldboss" then parts[#parts + 1] = "World boss" end
  if m.ctype then parts[#parts + 1] = m.ctype end
  if m.level and m.level > 0 then parts[#parts + 1] = "level " .. m.level end
  return table.concat(parts, ", ")
end

local function build()
  local f = CreateFrame("Frame", "CuteCombatWindow", UIParent, "BasicFrameTemplateWithInset")
  W.frame = f
  f:SetSize(WIDTH, HEIGHT)
  f:SetPoint("CENTER")
  f:SetFrameStrata("HIGH")
  f:SetMovable(true)
  f:EnableMouse(true)
  f:SetClampedToScreen(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", f.StopMovingOrSizing)
  f:Hide()
  if UISpecialFrames then UISpecialFrames[#UISpecialFrames + 1] = "CuteCombatWindow" end
  local title = f.TitleText or label(f, "GameFontNormal")
  if not f.TitleText then title:SetPoint("TOP", 0, -5) end
  title:SetText("Cute Combat")

  -- left: search and the mobs
  local search = CreateFrame("EditBox", "CuteCombatSearch", f, "SearchBoxTemplate")
  search:SetSize(LIST - 16, 20)
  search:SetPoint("TOPLEFT", 16, -32)
  search:SetAutoFocus(false)
  search:HookScript("OnTextChanged", K.Safe(function(self) W.filter = self:GetText(); W.Refresh() end, "search"))
  local ls = CreateFrame("ScrollFrame", "CuteCombatMobs", f, "UIPanelScrollFrameTemplate")
  ls:SetPoint("TOPLEFT", 10, -58)
  ls:SetPoint("BOTTOMLEFT", 10, 40)
  ls:SetWidth(LIST - 22)
  local lc = CreateFrame("Frame", nil, ls)
  lc:SetSize(LIST - 22, 10)
  ls:SetScrollChild(lc)
  W.listChild = lc

  -- right: the card
  local name = label(f, "GameFontNormalLarge")
  name:SetPoint("TOPLEFT", LIST + 22, -34)
  name:SetWidth(WIDTH - LIST - 40)
  name:SetWordWrap(false)
  W.name = name
  local who = label(f, "GameFontHighlight")
  who:SetPoint("TOPLEFT", name, "BOTTOMLEFT", 0, -4)
  who:SetWidth(WIDTH - LIST - 40)
  who:SetWordWrap(false)
  W.who = who
  local where = label(f, "GameFontDisableSmall")
  where:SetPoint("TOPLEFT", who, "BOTTOMLEFT", 0, -3)
  where:SetWidth(WIDTH - LIST - 40)
  where:SetWordWrap(false)
  W.where = where
  local cs = CreateFrame("ScrollFrame", "CuteCombatCard", f, "UIPanelScrollFrameTemplate")
  cs:SetPoint("TOPLEFT", LIST + 18, -92)
  cs:SetPoint("BOTTOMRIGHT", -32, 40)
  local cc = CreateFrame("Frame", nil, cs)
  cc:SetSize(WIDTH - LIST - 56, 10)
  cs:SetScrollChild(cc)
  W.cardChild = cc
  local empty = label(f, "GameFontDisable")
  empty:SetPoint("TOPLEFT", LIST + 22, -100)
  empty:SetWidth(WIDTH - LIST - 60)
  empty:SetText("Nothing learned yet. Fight a mob or a boss: its card appears here after the fight.")
  W.empty = empty

  -- bottom: the strip's tick box, and forgetting
  local tick = CreateFrame("CheckButton", "CuteCombatStripTick", f, "UICheckButtonTemplate")
  tick:SetSize(24, 24)
  tick:SetPoint("BOTTOMLEFT", 12, 10)
  local tl = label(f, "GameFontHighlightSmall")
  tl:SetPoint("LEFT", tick, "RIGHT", 2, 0)
  tl:SetText("Show the strip in a fight")
  tick:SetScript("OnClick", K.Safe(function(self)
    K.Settings().strip = self:GetChecked() and true or false
    K.Strip.Refresh()
  end, "strip tick"))
  W.tick = tick
  local forget = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
  forget:SetSize(130, 22)
  forget:SetPoint("BOTTOMRIGHT", -12, 10)
  forget:SetText("Forget this mob")
  forget:SetScript("OnClick", K.Safe(function()
    if W.key then K.Learn.Forget(K.DB(), W.key); W.key = nil; W.Refresh() end
  end, "forget"))
  W.forget = forget
  local all = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
  all:SetSize(100, 22)
  all:SetPoint("RIGHT", forget, "LEFT", -6, 0)
  all:SetText("Forget all")
  all:SetScript("OnClick", function() if StaticPopup_Show then StaticPopup_Show("CUTECOMBAT_FORGET_ALL") end end)
  W.all = all
  if StaticPopupDialogs then
    StaticPopupDialogs.CUTECOMBAT_FORGET_ALL = {
      text = "Forget every mob and boss Cute Combat has learned?", button1 = YES or "Yes", button2 = NO or "No",
      OnAccept = K.Safe(function() K.Learn.ForgetAll(K.DB()); W.key = nil; W.Refresh() end, "forget all"),
      timeout = 0, whileDead = true, hideOnEscape = true,
    }
  end
end

local function mobRow(i)
  local r = W.mobRows[i]
  if r then return r end
  r = CreateFrame("Button", nil, W.listChild)
  r:SetSize(LIST - 24, 32)
  r:SetPoint("TOPLEFT", 0, -(i - 1) * 34)
  r.sel = r:CreateTexture(nil, "BACKGROUND")
  r.sel:SetAllPoints()
  r.sel:SetColorTexture(1, 0.6, 0.84, 0.18)
  local hi = r:CreateTexture(nil, "HIGHLIGHT")
  hi:SetAllPoints()
  hi:SetColorTexture(1, 1, 1, 0.08)
  r.name = label(r, "GameFontNormalSmall")
  r.name:SetPoint("TOPLEFT", 4, -3)
  r.name:SetWidth(LIST - 32)
  r.name:SetWordWrap(false)
  r.sub = label(r, "GameFontDisableSmall")
  r.sub:SetPoint("TOPLEFT", r.name, "BOTTOMLEFT", 0, -2)
  r.sub:SetWidth(LIST - 32)
  r.sub:SetWordWrap(false)
  r:SetScript("OnClick", K.Safe(function(self) W.key = self.key; W.Refresh() end, "pick a mob"))
  W.mobRows[i] = r
  return r
end
local function abilRow(i)
  local r = W.abilRows[i]
  if r then return r end
  r = CreateFrame("Frame", nil, W.cardChild)
  r:SetSize(WIDTH - LIST - 60, 46)
  r.icon = r:CreateTexture(nil, "ARTWORK")
  r.icon:SetSize(30, 30)
  r.icon:SetPoint("TOPLEFT", 0, -2)
  r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  r.name = label(r, "GameFontNormal")
  r.name:SetPoint("TOPLEFT", r.icon, "TOPRIGHT", 8, 0)
  r.name:SetWidth(WIDTH - LIST - 100)
  r.name:SetWordWrap(false)
  r.main = label(r, "GameFontHighlightSmall")
  r.main:SetPoint("TOPLEFT", r.name, "BOTTOMLEFT", 0, -2)
  r.main:SetWidth(WIDTH - LIST - 100)
  r.main:SetWordWrap(false)
  r.more = label(r, "GameFontDisableSmall")
  r.more:SetPoint("TOPLEFT", r.main, "BOTTOMLEFT", 0, -2)
  r.more:SetWidth(WIDTH - LIST - 100)
  r.more:SetWordWrap(false)
  r:EnableMouse(true)
  r:SetScript("OnEnter", K.Safe(function(self)
    if self.spell and GameTooltip and GameTooltip.SetSpellByID then
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:SetSpellByID(self.spell)
      GameTooltip:Show()
    end
  end, "ability tooltip"))
  r:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
  W.abilRows[i] = r
  return r
end

-- the card's lines for one ability: the four that matter first (damage, how often, AoE, type), the rest under them
function W.AbilityLines(a, m)
  local parts = K.Learn.Describe(a, m)
  local main, more = {}, {}
  local school = K.School(a.school)
  for _, p in ipairs(parts) do
    local top = #main < 2 or p:find("^AoE") or p == "single target" or (school and p == school) or p:find("^first at")
    if top then main[#main + 1] = p else more[#more + 1] = p end
  end
  return table.concat(main, "  |cff808080·|r  "), table.concat(more, ", ")
end

function W.Refresh(key)
  local f = W.frame
  if not f then return end
  if key then W.key = key end
  if not f:IsShown() then return end
  local db = K.DB()
  local mobs = sortedMobs(W.filter)
  if not (W.key and db.mobs[W.key]) then W.key = mobs[1] and mobs[1].key or nil end
  for i, m in ipairs(mobs) do
    local r = mobRow(i)
    r.key = m.key
    r.name:SetText(m.name)
    local sub = mobLine(m)
    r.sub:SetText((sub ~= "" and (sub .. ", ") or "") .. m.pulls .. (m.pulls == 1 and " pull" or " pulls"))
    r.sel:SetShown(m.key == W.key)
    r:Show()
  end
  for i = #mobs + 1, #W.mobRows do W.mobRows[i]:Hide() end
  W.listChild:SetHeight(math.max(10, #mobs * 34))
  W.tick:SetChecked(K.Settings().strip and true or false)

  local m = W.key and db.mobs[W.key]
  W.empty:SetShown(not m)
  W.forget:SetShown(m and true or false)
  W.all:SetShown(next(db.mobs) ~= nil)
  if not m then
    W.name:SetText(""); W.who:SetText(""); W.where:SetText("")
    for _, r in ipairs(W.abilRows) do r:Hide() end
    return
  end
  W.name:SetText(m.name)
  local who = mobLine(m)
  local seen = m.pulls .. (m.pulls == 1 and " pull" or " pulls") .. ", " .. K.Clock(m.secs) .. " watched"
  W.who:SetText(who ~= "" and (who .. "  |cff808080·|r  " .. seen) or seen)
  local where = {}
  if m.zone then where[#where + 1] = m.sub and (m.zone .. ", " .. m.sub) or m.zone end
  if m.biomes and #m.biomes > 0 then where[#where + 1] = table.concat(m.biomes, ", ") end
  W.where:SetText(table.concat(where, "  ·  "))
  local list = K.Learn.Sorted(m)
  for i, a in ipairs(list) do
    local r = abilRow(i)
    r:ClearAllPoints()
    r:SetPoint("TOPLEFT", 0, -(i - 1) * 50)
    r.icon:SetTexture(abilityIcon(a))
    r.name:SetText(W.AbilityName(a))
    local main, more = W.AbilityLines(a, m)
    r.main:SetText(main)
    r.more:SetText(more)
    local c = a.school and K.SCHOOL_COLOR[a.school]
    if c then r.name:SetTextColor(c[1], c[2], c[3]) else r.name:SetTextColor(1, 0.82, 0) end
    r.spell = a.id
    r:Show()
  end
  for i = #list + 1, #W.abilRows do W.abilRows[i]:Hide() end
  W.cardChild:SetHeight(math.max(10, #list * 50))
end

function W.Open(key)
  if not W.frame then build() end
  if key then W.key = key end
  W.frame:Show()
  W.Refresh()
end
function W.Toggle()
  if W.frame and W.frame:IsShown() then W.frame:Hide() else W.Open() end
end
