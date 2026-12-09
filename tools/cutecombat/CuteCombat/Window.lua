-- SPDX-License-Identifier: GPL-3.0-or-later
-- Window (/ccombat): the log of everything learned. Left: the mobs and bosses, newest first, a search box and three
-- filters. Right, for the chosen one, two views:
--   Abilities  per ability its damage, how often, AoE or not and the damage type; a tick puts it on the timeline,
--              a button gives it an action (Move, Spread, ...)
--   Timeline   your own plan for it: the abilities that are on it, your own events (a name, a time, once or every N
--              seconds, an action) and phases; whether it warns you and whether it tells your group's chat
-- and Options: where the overlay shows, whose casts, how many rows, sounds, forgetting.
-- The game's own window frame, scroll bars, buttons, tick boxes, edit boxes and menus.
local _, K = ...
local W = K.Part("Window", { mobRows = {}, abilRows = {}, timeRows = {}, view = "abil", filter = "all" })
local P, L = K.Plan, K.Learn
local WIDTH, HEIGHT, LIST = 720, 480, 200
local RX = LIST + 26                 -- the right side's left edge
local RW = WIDTH - RX - 34           -- its width inside the scroll bar
local QUESTION = "Interface\\Icons\\INV_Misc_QuestionMark"
local MELEE = "Interface\\Icons\\Ability_MeleeDamage"
local DOT = "  |cff808080·|r  "

local function label(parent, font, justify)
  local t = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
  t:SetJustifyH(justify or "LEFT")
  t:SetWordWrap(false)
  return t
end
local function button(parent, text, w, fn, where)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(w, 22)
  b:SetText(text)
  b:SetScript("OnClick", K.Safe(function(self) fn(self) end, where or text))
  return b
end
local function tick(parent, text, get, set, where)
  local c = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
  c:SetSize(24, 24)
  c.label = label(parent, "GameFontHighlightSmall")
  c.label:SetPoint("LEFT", c, "RIGHT", 2, 0)
  c.label:SetText(text)
  c:SetScript("OnClick", K.Safe(function(self) set(self:GetChecked() and true or false); W.Refresh() end, where or text))
  c.Sync = function(self) self:SetChecked(get() and true or false) end
  return c
end
-- a menu of choices at a button: the game's menu; on a client without it, a click steps to the next choice
-- options: { { value, text }, ... }
local function choose(owner, options, current, set)
  local function pick(v) set(v); W.Refresh() end
  if type(MenuUtil) == "table" and type(MenuUtil.CreateContextMenu) == "function" then
    MenuUtil.CreateContextMenu(owner, function(_, root)
      for _, o in ipairs(options) do
        local make = root.CreateRadio or root.CreateCheckbox
        make(root, o[2], function() return current() == o[1] end, K.Safe(function() pick(o[1]) end, "a menu's choice"))
      end
    end)
    return
  end
  local at = 0
  for i, o in ipairs(options) do if o[1] == current() then at = i end end
  pick(options[at % #options + 1][1])
end
local function edit(parent, w, max)
  local e = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
  e:SetSize(w, 20)
  e:SetAutoFocus(false)
  e:SetMaxLetters(max or 60)
  return e
end

function W.AbilityName(a)
  if a.kind == "melee" then return "Melee" end
  if a.id then return L.Name(a) end
  if a.cands then
    local names = {}
    for _, id in ipairs(a.cands) do names[#names + 1] = (C_Spell and K.Ask(C_Spell.GetSpellName, id)) or ("spell " .. id) end
    return table.concat(names, " or ")
  end
  return L.Label(a)
end
local function abilityIcon(a)
  if a.kind == "melee" then return MELEE end
  local id = a.id or (a.cands and a.cands[1])
  return id and C_Spell and K.Ask(C_Spell.GetSpellTexture, id) or QUESTION
end
local STRONG = { elite = true, rareelite = true, rare = true, worldboss = true }
local function sortedMobs()
  local list = {}
  local find = W.search and W.search ~= "" and W.search:lower() or nil
  for _, m in pairs(K.DB().mobs) do
    if type(m) == "table" and type(m.name) == "string" and type(m.abil) == "table" then
      local keep = W.filter == "all" or (W.filter == "boss" and m.boss) or (W.filter == "elite" and (m.boss or STRONG[m.class or ""]))
        or (W.filter == "plan" and P.Has(m))
      if keep and (not find or m.name:lower():find(find, 1, true)) then list[#list + 1] = m end
    end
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
local function mob() return W.key and K.DB().mobs[W.key] or nil end

----------------------------------------------------------------------------
-- the Abilities view
----------------------------------------------------------------------------
-- the card's lines for one ability: the four that matter first (damage, how often, AoE, type), the rest under them
function W.AbilityLines(a, m)
  local parts = L.Describe(a, m)
  local main, more = {}, {}
  local school = K.School(a.school)
  for _, p in ipairs(parts) do
    local top = #main < 2 or p:find("^AoE") or p == "single target" or (school and p == school) or p:find("^first at")
    if top then main[#main + 1] = p else more[#more + 1] = p end
  end
  return table.concat(main, DOT), table.concat(more, ", ")
end
local function actionOptions()
  local o = { { false, "No action" } }
  for _, a in ipairs(P.ACTIONS) do o[#o + 1] = { a[1], a[2] } end
  return o
end
local function abilRow(i)
  local r = W.abilRows[i]
  if r then return r end
  r = CreateFrame("Frame", nil, W.abilChild)
  r:SetSize(RW, 46)
  r:SetPoint("TOPLEFT", 0, -(i - 1) * 50)
  r.icon = r:CreateTexture(nil, "ARTWORK")
  r.icon:SetSize(30, 30)
  r.icon:SetPoint("TOPLEFT", 0, -2)
  r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  r.name = label(r, "GameFontNormal")
  r.name:SetPoint("TOPLEFT", r.icon, "TOPRIGHT", 8, 0)
  r.name:SetWidth(RW - 38 - 150)
  r.main = label(r, "GameFontHighlightSmall")
  r.main:SetPoint("TOPLEFT", r.name, "BOTTOMLEFT", 0, -2)
  r.main:SetWidth(RW - 38)
  r.more = label(r, "GameFontDisableSmall")
  r.more:SetPoint("TOPLEFT", r.main, "BOTTOMLEFT", 0, -2)
  r.more:SetWidth(RW - 38)
  r.on = CreateFrame("CheckButton", nil, r, "UICheckButtonTemplate")
  r.on:SetSize(22, 22)
  r.on:SetPoint("TOPRIGHT", 0, 2)
  r.on:SetScript("OnClick", K.Safe(function(self)
    local m = mob()
    if m and r.a then P.SetAbility(m, r.a, "off", (not self:GetChecked()) and true or nil); W.Refresh() end
  end, "an ability on the timeline"))
  r.on:SetScript("OnEnter", function(self)
    if not GameTooltip then return end
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText("On the timeline")
    GameTooltip:Show()
  end)
  r.on:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
  r.act = button(r, "Action", 110, function(self)
    local m = mob()
    if not (m and r.a) then return end
    choose(self, actionOptions(), function() local s = P.Ability(m, r.a); return s and s.act or false end,
      function(v) P.SetAbility(m, r.a, "act", v or nil) end)
  end, "an ability's action")
  r.act:SetPoint("RIGHT", r.on, "LEFT", -4, 0)
  r:EnableMouse(true)
  r:SetScript("OnEnter", K.Safe(function(self)
    if self.spell and GameTooltip and GameTooltip.SetSpellByID then
      GameTooltip:SetOwner(self, "ANCHOR_LEFT")
      GameTooltip:SetSpellByID(self.spell)
      GameTooltip:Show()
    end
  end, "ability tooltip"))
  r:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
  W.abilRows[i] = r
  return r
end
local function paintAbilities(m)
  local list = L.Sorted(m)
  for i, a in ipairs(list) do
    local r = abilRow(i)
    r.a = a
    r.icon:SetTexture(abilityIcon(a))
    r.name:SetText(W.AbilityName(a))
    local main, more = W.AbilityLines(a, m)
    r.main:SetText(main)
    r.more:SetText(more)
    local c = a.school and K.SCHOOL_COLOR[a.school]
    if c then r.name:SetTextColor(c[1], c[2], c[3]) else r.name:SetTextColor(1, 0.82, 0) end
    r.spell = a.kind ~= "melee" and a.id or nil
    local can = P.CanTime(a)
    r.on:SetShown(can)
    r.act:SetShown(can)
    if can then
      local s = P.Ability(m, a)
      r.on:SetChecked(not (s and s.off))
      r.act:SetText(P.ActionWord(s and s.act) or "Action")
    end
    r:Show()
  end
  for i = #list + 1, #W.abilRows do W.abilRows[i]:Hide() end
  W.abilChild:SetHeight(math.max(10, #list * 50))
end

----------------------------------------------------------------------------
-- the Timeline view
----------------------------------------------------------------------------
local HOWS = { { "time", "At a time" }, { "ability", "When an ability is cast" }, { "manual", "By hand (/ccombat phase)" } }
local function phaseWords(m, ph)
  if ph.how == "time" then return "begins at " .. K.Clock(ph.at) end
  if ph.how == "manual" then return "begins by hand: /ccombat phase" end
  for _, a in ipairs(m.abil) do if a.k == ph.k then return "begins when " .. W.AbilityName(a) .. " is cast" end end
  return "begins with an ability no longer known"
end
-- the timeline's lines, in order: { head = text, phase = ph } or { at, name, every, ev = event | a = ability }
function W.TimelineLines(m)
  local p = P.Get(m)
  local out = { { head = "From the pull" } }
  local rows = {}
  for _, a in ipairs(m.abil) do
    if P.AbilityOn(m, a) then
      local s = P.Ability(m, a)
      local tm = L.Timer(a)
      local first = a.first and (a.first.n >= 2 or m.boss) and (a.first.min + a.first.max) / 2 or nil
      rows[#rows + 1] = { at = first, name = (s and s.label) or W.AbilityName(a), act = s and s.act,
        every = tm and tm.regular and tm.mid or nil, loose = tm ~= nil and not tm.regular, a = a }
    end
  end
  for _, ev in ipairs(p.events) do
    if not ev.phase then rows[#rows + 1] = { at = ev.at, name = ev.name, act = ev.act, every = ev.every, ev = ev } end
  end
  table.sort(rows, function(x, y)
    if (x.at == nil) ~= (y.at == nil) then return x.at ~= nil end
    if x.at ~= y.at then return (x.at or 0) < (y.at or 0) end
    return x.name < y.name
  end)
  for _, r in ipairs(rows) do out[#out + 1] = r end
  for _, ph in ipairs(p.phases) do
    out[#out + 1] = { head = ph.name .. ": " .. phaseWords(m, ph), phase = ph }
    local sub = {}
    for _, ev in ipairs(p.events) do
      if ev.phase == ph.id then sub[#sub + 1] = { at = ev.at, name = ev.name, act = ev.act, every = ev.every, ev = ev, inPhase = true } end
    end
    table.sort(sub, function(x, y) return x.at < y.at end)
    for _, r in ipairs(sub) do out[#out + 1] = r end
  end
  return out
end
local function timeRow(i)
  local r = W.timeRows[i]
  if r then return r end
  r = CreateFrame("Frame", nil, W.timeChild)
  r:SetSize(RW, 22)
  r:SetPoint("TOPLEFT", 0, -(i - 1) * 24)
  r.at = label(r, "GameFontHighlight", "RIGHT")
  r.at:SetPoint("LEFT", 0, 0)
  r.at:SetWidth(44)
  r.name = label(r, "GameFontHighlight")
  r.name:SetPoint("LEFT", 54, 0)
  r.name:SetWidth(RW - 54 - 170)
  r.every = label(r, "GameFontDisableSmall", "RIGHT")
  r.every:SetPoint("RIGHT", -76, 0)
  r.every:SetWidth(90)
  r.head = label(r, "GameFontNormal")
  r.head:SetPoint("LEFT", 0, 0)
  r.head:SetWidth(RW - 80)
  r.remove = button(r, "Remove", 70, function()
    local m = mob()
    if not m then return end
    if r.line.phase then P.RemovePhase(m, r.line.phase.id)
    elseif r.line.ev then P.RemoveEvent(m, r.line.ev.id)
    elseif r.line.a then P.SetAbility(m, r.line.a, "off", true) end
    W.Refresh()
  end, "timeline: remove")
  r.remove:SetPoint("RIGHT", 0, 0)
  W.timeRows[i] = r
  return r
end
local function paintTimeline(m)
  local p = P.Get(m)
  local v = W.vTime
  v.warn:Sync(); v.chat:Sync()
  v.lead:SetText(p.lead .. " s before")
  local lines = W.TimelineLines(m)
  for i, line in ipairs(lines) do
    local r = timeRow(i)
    r.line = line
    local head = line.head ~= nil
    r.head:SetShown(head); r.at:SetShown(not head); r.name:SetShown(not head); r.every:SetShown(not head)
    r.remove:SetShown(not head or line.phase ~= nil)
    if head then
      r.head:SetText(line.head)
    else
      r.at:SetText(line.at and ((line.inPhase and "+" or "") .. K.Clock(line.at)) or "?")
      local act = P.ActionWord(line.act)
      r.name:SetText((act and (act .. ": ") or "") .. line.name)
      if line.ev then r.name:SetTextColor(1, 0.6, 0.84) else r.name:SetTextColor(1, 1, 1) end
      r.every:SetText(line.every and ("every " .. K.Secs(line.every) .. " s") or (line.loose and "no steady timer" or (line.a and not line.at and "not timed yet" or "once")))
    end
    r:Show()
  end
  for i = #lines + 1, #W.timeRows do W.timeRows[i]:Hide() end
  W.timeChild:SetHeight(math.max(10, #lines * 24))
end

-- the editor under the list: a new event, or a new phase
local function phaseOptions(m)
  local o = { { false, "From the pull" } }
  for _, ph in ipairs(P.Get(m).phases) do o[#o + 1] = { ph.id, ph.name } end
  return o
end
local function abilityOptions(m)
  local o = {}
  for _, a in ipairs(m.abil) do if P.CanTime(a) then o[#o + 1] = { a.k, W.AbilityName(a) } end end
  return o
end
local function textOf(options, v) for _, o in ipairs(options) do if o[1] == v then return o[2] end end return options[1] and options[1][2] or "" end
local function showEditor(mode)
  local e, m = W.editor, mob()
  if not m then return end
  e.mode = mode
  e.draft = { phase = false, act = false, how = "time", k = (abilityOptions(m)[1] or {})[1] }
  e.name:SetText(""); e.time:SetText(""); e.every:SetText("")
  e.note:SetText("")
  e:Show()
  W.Refresh()
  e.name:SetFocus()
end
local function saveEditor()
  local e, m = W.editor, mob()
  if not m then return end
  local d = e.draft
  local ok, why
  if e.mode == "event" then
    local every = e.every:GetText()
    ok, why = P.AddEvent(m, { name = e.name:GetText(), at = P.ParseTime(e.time:GetText()), act = d.act or nil, phase = d.phase or nil,
      every = every ~= "" and (tonumber(every) or -1) or nil })
  else
    ok, why = P.AddPhase(m, { name = e.name:GetText(), how = d.how, at = P.ParseTime(e.time:GetText()), k = d.how == "ability" and d.k or nil })
  end
  if not ok then e.note:SetText(why) return end
  e:Hide()
  W.Refresh()
end
local function paintEditor(m)
  local e = W.editor
  if not e:IsShown() then return end
  local d, event = e.draft, e.mode == "event"
  e.title:SetText(event and "New event" or "New phase")
  e.timeLabel:SetText(event and "Time" or "At")
  local byTime = event or d.how == "time"
  e.time:SetShown(byTime); e.timeLabel:SetShown(byTime)
  e.every:SetShown(event); e.everyLabel:SetShown(event)
  e.phase:SetShown(event); e.act:SetShown(event)
  e.how:SetShown(not event)
  e.abil:SetShown(not event and d.how == "ability")
  if event then
    e.phase:SetText(textOf(phaseOptions(m), d.phase))
    e.act:SetText(P.ActionWord(d.act or nil) or "No action")
  else
    e.how:SetText(textOf(HOWS, d.how))
    e.abil:SetText(textOf(abilityOptions(m), d.k))
  end
end

----------------------------------------------------------------------------
-- Options
----------------------------------------------------------------------------
local WHERE = { { "always", "Always" }, { "instance", "In dungeons and raids" }, { "boss", "Boss fights only" }, { "never", "Never" } }
local WHO = { { "focus", "My target, focus, bosses and elites" }, { "all", "Everything nearby" } }
local ROWS = { { 3, "3" }, { 5, "5" }, { 8, "8" } }
local function buildOptions(v)
  local s = K.Settings
  v.items = {}
  local y = -4
  local function row(text, options, key, w)
    local l = label(v, "GameFontHighlight")
    l:SetPoint("TOPLEFT", 0, y - 4)
    l:SetText(text)
    local b = button(v, "", w or 250, function(self)
      choose(self, options, function() return s()[key] end, function(val) s()[key] = val; K.Strip.Refresh() end)
    end, "options: " .. text)
    b:SetPoint("TOPLEFT", 150, y)
    b.Sync = function(self) self:SetText(textOf(options, s()[key])) end
    v.items[#v.items + 1] = b
    y = y - 28
  end
  local function check(text, key, after)
    local c = tick(v, text, function() return s()[key] end, function(val) s()[key] = val; if after then after() end end, "options: " .. text)
    c:SetPoint("TOPLEFT", 0, y)
    v.items[#v.items + 1] = c
    y = y - 24
  end
  local h = label(v, "GameFontNormal"); h:SetPoint("TOPLEFT", 0, y); h:SetText("The overlay in a fight")
  y = y - 22
  row("Show it", WHERE, "where")
  row("Whose casts", WHO, "who")
  row("Casts at once", ROWS, "rows", 60)
  check("Instant casts too", "instants")
  check("What comes next, for a mob met before", "predict")
  local move = button(v, "", 150, function()
    s().locked = not s().locked
    K.Strip.Refresh()
    W.Refresh()
  end, "options: move the overlay")
  move:SetPoint("TOPLEFT", 0, y - 4)
  move.Sync = function(self) self:SetText(s().locked and "Move the overlay" or "Lock the overlay") end
  v.items[#v.items + 1] = move
  y = y - 40
  h = label(v, "GameFontNormal"); h:SetPoint("TOPLEFT", 0, y); h:SetText("Everything else")
  y = y - 22
  check("A sound with a timeline's warning", "sound")
  check("A chat line after a fight that taught something", "say")
  check("Minimap button", "minimap", function() if K.Minimap then K.Minimap.Update() end end)
  local all = button(v, "Forget everything learned", 190, function()
    if StaticPopup_Show then StaticPopup_Show("CUTECOMBAT_FORGET_ALL") end
  end, "options: forget all")
  all:SetPoint("TOPLEFT", 0, y - 8)
  if StaticPopupDialogs then
    StaticPopupDialogs.CUTECOMBAT_FORGET_ALL = {
      text = "Forget every mob and boss Cute Combat has learned, and your timelines for them?", button1 = YES or "Yes", button2 = NO or "No",
      OnAccept = K.Safe(function() L.ForgetAll(K.DB()); W.key = nil; W.Refresh() end, "forget all"),
      timeout = 0, whileDead = true, hideOnEscape = true,
    }
  end
end

----------------------------------------------------------------------------
-- the frame
----------------------------------------------------------------------------
local FILTERS = { { "all", "All" }, { "boss", "Bosses" }, { "elite", "Elites" }, { "plan", "Mine" } }
local VIEWS = { { "abil", "Abilities" }, { "time", "Timeline" }, { "opt", "Options" } }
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
  f:SetScript("OnDragStart", function(self) self:StartMoving() end)
  f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
  f:Hide()
  if UISpecialFrames then UISpecialFrames[#UISpecialFrames + 1] = "CuteCombatWindow" end
  local title = f.TitleText or label(f, "GameFontNormal")
  if not f.TitleText then title:SetPoint("TOP", 0, -5) end
  title:SetText("Cute Combat")

  -- left: filters, search, the mobs
  W.filterButtons = {}
  for i, ft in ipairs(FILTERS) do
    local b = button(f, ft[2], 47, function() W.filter = ft[1]; W.Refresh() end, "a filter")
    b:SetPoint("TOPLEFT", 12 + (i - 1) * 49, -30)
    b.key = ft[1]
    W.filterButtons[i] = b
  end
  local search = CreateFrame("EditBox", "CuteCombatSearch", f, "SearchBoxTemplate")
  search:SetSize(LIST - 10, 20)
  search:SetPoint("TOPLEFT", 18, -56)
  search:SetAutoFocus(false)
  search:HookScript("OnTextChanged", K.Safe(function(self) W.search = self:GetText(); W.Refresh() end, "search"))
  local ls = CreateFrame("ScrollFrame", "CuteCombatMobs", f, "UIPanelScrollFrameTemplate")
  ls:SetPoint("TOPLEFT", 10, -82)
  ls:SetPoint("BOTTOMLEFT", 10, 12)
  ls:SetWidth(LIST - 18)
  local lc = CreateFrame("Frame", nil, ls)
  lc:SetSize(LIST - 18, 10)
  ls:SetScrollChild(lc)
  W.listChild = lc

  -- right: who it is, the views
  W.name = label(f, "GameFontNormalLarge"); W.name:SetPoint("TOPLEFT", RX, -32); W.name:SetWidth(RW)
  W.who = label(f, "GameFontHighlightSmall"); W.who:SetPoint("TOPLEFT", W.name, "BOTTOMLEFT", 0, -3); W.who:SetWidth(RW)
  W.where = label(f, "GameFontDisableSmall"); W.where:SetPoint("TOPLEFT", W.who, "BOTTOMLEFT", 0, -2); W.where:SetWidth(RW)
  W.viewButtons = {}
  for i, vw in ipairs(VIEWS) do
    local b = button(f, vw[2], 90, function() W.view = vw[1]; W.Refresh() end, "a view")
    if i < 3 then b:SetPoint("TOPLEFT", RX + (i - 1) * 94, -84) else b:SetPoint("TOPRIGHT", -12, -84) end
    b.key = vw[1]
    W.viewButtons[i] = b
  end
  W.forget = button(f, "Forget this one", 120, function()
    if W.key then L.Forget(K.DB(), W.key); W.key = nil; W.Refresh() end
  end, "forget")
  W.forget:SetPoint("TOPLEFT", RX + 2 * 94 + 10, -84)
  W.empty = label(f, "GameFontDisable")
  W.empty:SetPoint("TOPLEFT", RX, -120)
  W.empty:SetWidth(RW)
  W.empty:SetWordWrap(true)
  W.empty:SetText("Nothing here yet. Fight a mob or a boss: its card appears after the fight.")

  local as = CreateFrame("ScrollFrame", "CuteCombatCard", f, "UIPanelScrollFrameTemplate")
  as:SetPoint("TOPLEFT", RX, -114)
  as:SetPoint("BOTTOMRIGHT", -32, 12)
  W.abilChild = CreateFrame("Frame", nil, as)
  W.abilChild:SetSize(RW, 10)
  as:SetScrollChild(W.abilChild)
  W.vAbil = as

  local vt = CreateFrame("Frame", nil, f)
  vt:SetPoint("TOPLEFT", RX, -114)
  vt:SetPoint("BOTTOMRIGHT", -10, 12)
  W.vTime = vt
  local function plan() local m = mob(); return m and P.Get(m) or {} end
  vt.warn = tick(vt, "Warn me", function() return plan().warn end, function(v) plan().warn = v end, "timeline: warn me")
  vt.warn:SetPoint("TOPLEFT", 0, 2)
  vt.chat = tick(vt, "Tell my group's chat", function() return plan().chat end, function(v) plan().chat = v end, "timeline: chat")
  vt.chat:SetPoint("TOPLEFT", 96, 2)
  vt.lead = button(vt, "", 96, function(self)
    choose(self, { { 3, "3 s before" }, { 5, "5 s before" }, { 8, "8 s before" }, { 10, "10 s before" } },
      function() return plan().lead end, function(v) plan().lead = v end)
  end, "timeline: lead")
  vt.lead:SetPoint("TOPLEFT", 250, 2)
  vt.addEvent = button(vt, "Add event", 86, function() showEditor("event") end, "timeline: add event")
  vt.addEvent:SetPoint("TOPRIGHT", -112, 2)
  vt.addPhase = button(vt, "Add phase", 86, function() showEditor("phase") end, "timeline: add phase")
  vt.addPhase:SetPoint("TOPRIGHT", -22, 2)
  local ts = CreateFrame("ScrollFrame", "CuteCombatTimeline", vt, "UIPanelScrollFrameTemplate")
  ts:SetPoint("TOPLEFT", 0, -28)
  ts:SetPoint("BOTTOMRIGHT", -22, 62)
  W.timeChild = CreateFrame("Frame", nil, ts)
  W.timeChild:SetSize(RW, 10)
  ts:SetScrollChild(W.timeChild)
  local e = CreateFrame("Frame", nil, vt)
  W.editor = e
  e:SetPoint("BOTTOMLEFT", 0, 0)
  e:SetPoint("BOTTOMRIGHT", -22, 0)
  e:SetHeight(58)
  e:Hide()
  e.title = label(e, "GameFontNormalSmall"); e.title:SetPoint("TOPLEFT", 0, 0)
  e.note = label(e, "GameFontRedSmall" ); e.note:SetPoint("TOPLEFT", 90, 0); e.note:SetWidth(RW - 90)
  e.name = edit(e, 150, 60); e.name:SetPoint("TOPLEFT", 6, -16)
  e.timeLabel = label(e, "GameFontDisableSmall"); e.timeLabel:SetPoint("LEFT", e.name, "RIGHT", 10, 0)
  e.time = edit(e, 44, 6); e.time:SetPoint("LEFT", e.timeLabel, "RIGHT", 8, 0)
  e.everyLabel = label(e, "GameFontDisableSmall"); e.everyLabel:SetPoint("LEFT", e.time, "RIGHT", 10, 0); e.everyLabel:SetText("Every (s)")
  e.every = edit(e, 36, 4); e.every:SetPoint("LEFT", e.everyLabel, "RIGHT", 8, 0)
  e.phase = button(e, "", 130, function(self)
    local m = mob()
    if m then choose(self, phaseOptions(m), function() return e.draft.phase end, function(v) e.draft.phase = v end) end
  end, "editor: phase")
  e.phase:SetPoint("TOPLEFT", 0, -38)
  e.act = button(e, "", 130, function(self)
    choose(self, actionOptions(), function() return e.draft.act end, function(v) e.draft.act = v end)
  end, "editor: action")
  e.act:SetPoint("LEFT", e.phase, "RIGHT", 4, 0)
  e.how = button(e, "", 170, function(self)
    choose(self, HOWS, function() return e.draft.how end, function(v) e.draft.how = v end)
  end, "editor: how a phase begins")
  e.how:SetPoint("TOPLEFT", 0, -38)
  e.abil = button(e, "", 150, function(self)
    local m = mob()
    if m and #abilityOptions(m) > 0 then choose(self, abilityOptions(m), function() return e.draft.k end, function(v) e.draft.k = v end) end
  end, "editor: the ability")
  e.abil:SetPoint("LEFT", e.how, "RIGHT", 4, 0)
  e.cancel = button(e, "Cancel", 64, function() e:Hide(); W.Refresh() end, "editor: cancel")
  e.cancel:SetPoint("BOTTOMRIGHT", 0, 0)
  e.save = button(e, "Save", 64, saveEditor, "editor: save")
  e.save:SetPoint("RIGHT", e.cancel, "LEFT", -4, 0)
  e.name:SetScript("OnEnterPressed", K.Safe(saveEditor, "editor: save"))

  local vo = CreateFrame("Frame", nil, f)
  vo:SetPoint("TOPLEFT", RX, -114)
  vo:SetPoint("BOTTOMRIGHT", -10, 12)
  W.vOpt = vo
  buildOptions(vo)
end

local function mobRow(i)
  local r = W.mobRows[i]
  if r then return r end
  r = CreateFrame("Button", nil, W.listChild)
  r:SetSize(LIST - 22, 32)
  r:SetPoint("TOPLEFT", 0, -(i - 1) * 34)
  r.sel = r:CreateTexture(nil, "BACKGROUND")
  r.sel:SetAllPoints()
  r.sel:SetColorTexture(1, 0.6, 0.84, 0.18)
  local hi = r:CreateTexture(nil, "HIGHLIGHT")
  hi:SetAllPoints()
  hi:SetColorTexture(1, 1, 1, 0.08)
  r.name = label(r, "GameFontNormalSmall")
  r.name:SetPoint("TOPLEFT", 4, -3)
  r.name:SetWidth(LIST - 30)
  r.sub = label(r, "GameFontDisableSmall")
  r.sub:SetPoint("TOPLEFT", r.name, "BOTTOMLEFT", 0, -2)
  r.sub:SetWidth(LIST - 30)
  r:SetScript("OnClick", K.Safe(function(self)
    W.key = self.key
    if W.view == "opt" then W.view = "abil" end
    if W.editor then W.editor:Hide() end
    W.Refresh()
  end, "pick a mob"))
  W.mobRows[i] = r
  return r
end

function W.Refresh(key)
  local f = W.frame
  if not f then return end
  if key then W.key = key end
  if not f:IsShown() then return end
  local db = K.DB()
  local mobs = sortedMobs()
  if not (W.key and db.mobs[W.key]) then W.key = mobs[1] and mobs[1].key or nil end
  for i, m in ipairs(mobs) do
    local r = mobRow(i)
    r.key = m.key
    r.name:SetText(m.name)
    local sub = mobLine(m)
    r.sub:SetText((sub ~= "" and (sub .. ", ") or "") .. m.pulls .. (m.pulls == 1 and " pull" or " pulls") .. (P.Has(m) and ", your timeline" or ""))
    r.sel:SetShown(m.key == W.key)
    r:Show()
  end
  for i = #mobs + 1, #W.mobRows do W.mobRows[i]:Hide() end
  W.listChild:SetHeight(math.max(10, #mobs * 34))
  for _, b in ipairs(W.filterButtons) do if b.key == W.filter then b:LockHighlight() else b:UnlockHighlight() end end
  for _, b in ipairs(W.viewButtons) do if b.key == W.view then b:LockHighlight() else b:UnlockHighlight() end end

  local m = mob()
  local opt = W.view == "opt"
  W.vOpt:SetShown(opt)
  W.vAbil:SetShown(not opt and W.view == "abil" and m ~= nil)
  W.vTime:SetShown(not opt and W.view == "time" and m ~= nil)
  W.empty:SetShown(not opt and not m)
  W.forget:SetShown(not opt and m ~= nil)
  if opt then
    W.name:SetText("Options"); W.who:SetText("Cute Combat " .. K.version); W.where:SetText("")
    for _, it in ipairs(W.vOpt.items) do it:Sync() end
    return
  end
  if not m then
    W.name:SetText(""); W.who:SetText(""); W.where:SetText("")
    return
  end
  W.name:SetText(m.name)
  local who = mobLine(m)
  local seen = m.pulls .. (m.pulls == 1 and " pull" or " pulls") .. ", " .. K.Clock(m.secs) .. " watched"
  W.who:SetText(who ~= "" and (who .. DOT .. seen) or seen)
  local where = {}
  if m.zone then where[#where + 1] = m.sub and (m.zone .. ", " .. m.sub) or m.zone end
  if m.biomes and #m.biomes > 0 then where[#where + 1] = table.concat(m.biomes, ", ") end
  W.where:SetText(table.concat(where, "  ·  "))
  if W.view == "abil" then paintAbilities(m) else paintTimeline(m); paintEditor(m) end
end

function W.Open(key, view)
  if not W.frame then build() end
  if key then W.key = key end
  if view == "options" then W.view = "opt" elseif view then W.view = view elseif key and W.view == "opt" then W.view = "abil" end
  W.frame:Show()
  W.Refresh()
end
function W.Toggle()
  if W.frame and W.frame:IsShown() then W.frame:Hide() else W.Open() end
end
