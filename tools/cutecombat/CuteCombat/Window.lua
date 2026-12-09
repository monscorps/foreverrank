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
local W = K.Part("Window", { mobRows = {}, abilRows = {}, timeRows = {}, lastRows = {}, runRows = {}, view = "abil", filter = "all" })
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
-- an icon you chose for an ability: a spell's (a number) or an item's ("i:<id>")
function W.IconOf(icon)
  if type(icon) == "number" then return C_Spell and K.Ask(C_Spell.GetSpellTexture, icon) or nil end
  local item = type(icon) == "string" and tonumber(icon:match("^i:(%d+)$"))
  if item and C_Item and C_Item.GetItemIconByID then return K.Ask(C_Item.GetItemIconByID, item) end
  return nil
end
local function abilityIcon(a, s)
  local own = s and W.IconOf(s.icon)
  if own then return own end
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
  -- (timelines you were sent for mobs you have not met: listed too, marked as theirs)
  if K.Settings().takeShared and (W.filter == "all" or W.filter == "boss") then
    for key, e in pairs(K.Share.DB()) do
      if type(e) == "table" and type(e.m) == "table" and not K.DB().mobs[key] and (not find or e.m.name:lower():find(find, 1, true)) then
        e.m.last, e.m.from = e.when, e.from
        list[#list + 1] = e.m
      end
    end
  end
  table.sort(list, function(a, b)
    if (a.last or 0) ~= (b.last or 0) then return (a.last or 0) > (b.last or 0) end
    return a.name < b.name
  end)
  -- (the runs of pulls lead the list, the newest first: a dungeon or raid run, a zone's last fights)
  if W.filter == "all" then
    local at = 0
    for _, r in ipairs(K.Runs.DB()) do
      local name = K.Runs.Name(r)
      if at < 4 and (not find or name:lower():find(find, 1, true)) then
        at = at + 1
        table.insert(list, at, { key = "run:" .. r.id, name = name, run = r })
      end
    end
  end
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
-- the chosen one: what you learned; else a timeline your group sent you for something you have not met
local function mob()
  if not W.key then return nil end
  local m = K.DB().mobs[W.key]
  if m then return m end
  local e = K.Share.DB()[W.key]
  return type(e) == "table" and e.m or nil
end
-- or a run of pulls (Runs.lua), chosen in the same list: its key is "run:<id>"
local function run()
  local id = type(W.key) == "string" and tonumber(W.key:match("^run:(%d+)$"))
  if not id then return nil end
  return (K.Runs.Find(id))
end
local function eventName(ev) return ev.name or (ev.spell and C_Spell and K.Ask(C_Spell.GetSpellName, ev.spell)) or (ev.spell and ("Spell " .. ev.spell)) or "?" end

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
  r.icon = r:CreateTexture(nil, "ARTWORK")
  r.icon:SetSize(30, 30)
  r.icon:SetPoint("TOPLEFT", 0, -2)
  r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  r.name = label(r, "GameFontNormal")
  r.name:SetPoint("TOPLEFT", r.icon, "TOPRIGHT", 8, 0)
  r.name:SetWidth(RW - 38 - 160)
  r.name.mayCut = true
  r.main = label(r, "GameFontHighlightSmall")
  r.main:SetPoint("TOPLEFT", r.name, "BOTTOMLEFT", 0, -2)
  r.main:SetWidth(RW - 38 - 50)
  r.main.mayCut = true
  r.more = label(r, "GameFontDisableSmall")
  r.more:SetPoint("TOPLEFT", r.main, "BOTTOMLEFT", 0, -2)
  r.more:SetWidth(RW - 38 - 50)
  r.more.mayCut = true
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
  r.act = button(r, "Action", 122, function(self)
    local m = mob()
    if not (m and r.a) then return end
    choose(self, actionOptions(), function() local s = P.Ability(m, r.a); return s and s.act or false end,
      function(v) P.SetAbility(m, r.a, "act", v or nil) end)
  end, "an ability's action")
  r.act:SetPoint("RIGHT", r.on, "LEFT", -4, 0)
  r.edit = button(r, "Edit", 44, function()
    if r.a then W.view = "time"; W.Refresh(); W.EditAbility(r.a) end
  end, "an ability: edit")
  r.edit:SetPoint("TOPRIGHT", 0, -24)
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
-- the abilities in the card's order. A fight against several named creatures (a council, a boss and its adds) is
-- grouped by creature, the one that did the most first: { head = name } then its abilities
function W.AbilityOrder(m)
  local list = L.Sorted(m)
  local by, names = {}, {}
  for _, a in ipairs(list) do
    local who = a.src or false
    if not by[who] then by[who] = { sum = 0 }; names[#names + 1] = who end
    table.insert(by[who], a)
    by[who].sum = by[who].sum + math.max(a.hitSum or 0, a.total or 0)
  end
  if not m.boss or #names < 2 then return list end
  table.sort(names, function(x, y)
    if (x == false) ~= (y == false) then return y == false end
    return by[x].sum > by[y].sum
  end)
  local out = {}
  for _, who in ipairs(names) do
    out[#out + 1] = { head = who or "Not placed on one of them" }
    for _, a in ipairs(by[who]) do out[#out + 1] = a end
  end
  return out
end
local function paintAbilities(m)
  local list = W.AbilityOrder(m)
  W.abilHeads = W.abilHeads or {}
  local y, rows, heads = 0, 0, 0
  for _, a in ipairs(list) do
    if a.head then
      heads = heads + 1
      local h = W.abilHeads[heads]
      if not h then h = label(W.abilChild, "GameFontNormal"); h:SetWidth(RW); W.abilHeads[heads] = h end
      h:ClearAllPoints()
      h:SetPoint("TOPLEFT", 0, -y - 4)
      h:SetText(a.head)
      h:SetTextColor(1, 0.6, 0.84)
      h:Show()
      y = y + 24
    else
      rows = rows + 1
      local r = abilRow(rows)
      r:ClearAllPoints()
      r:SetPoint("TOPLEFT", 0, -y)
      y = y + 50
      r.a = a
      local mine = P.Ability(m, a)
      r.icon:SetTexture(abilityIcon(a, mine))
      r.name:SetText(mine and mine.label and (mine.label .. "  |cff808080(" .. W.AbilityName(a) .. ")|r") or W.AbilityName(a))
      local look = not a.id and not a.cands and not (mine and (mine.label or mine.icon)) and a.kind ~= "melee" and K.LookOf(m, a) or nil
      if look then
        if K.Has(look.name) then pcall(r.name.SetText, r.name, look.name) end
        if K.Has(look.tex) then pcall(r.icon.SetTexture, r.icon, look.tex) end
      end
      local main, more = W.AbilityLines(a, m)
      r.main:SetText(main)
      -- (your note for it leads the small line)
      local note = mine and mine.note
      r.more:SetText(note and ("|cffffffff" .. note .. "|r" .. (more ~= "" and ("  ·  " .. more) or "")) or more)
      local c = a.school and K.SCHOOL_COLOR[a.school]
      if c then r.name:SetTextColor(c[1], c[2], c[3]) else r.name:SetTextColor(1, 0.82, 0) end
      r.spell = a.kind ~= "melee" and a.id or nil
      local can = P.CanTime(a)
      r.on:SetShown(can)
      r.act:SetShown(can)
      r.edit:SetShown(true)
      if can then
        r.on:SetChecked(not (mine and mine.off))
        r.act:SetText(P.ActionWord(mine and mine.act) or "Action")
      end
      r:Show()
    end
  end
  for i = rows + 1, #W.abilRows do W.abilRows[i]:Hide() end
  for i = heads + 1, #W.abilHeads do W.abilHeads[i]:Hide() end
  W.abilChild:SetHeight(math.max(10, y))
end

----------------------------------------------------------------------------
-- the Timeline view
----------------------------------------------------------------------------
local HOWS = { { "time", "At a time" }, { "ability", "When an ability is cast" }, { "adds", "When enemies appear" },
  { "frames", "When the boss frames change" }, { "manual", "By hand (/ccombat phase)" } }
local function phaseWords(m, ph)
  if ph.how == "time" then return "begins at " .. K.Clock(ph.at) end
  if ph.how == "manual" then return "begins by hand: /ccombat phase" end
  if ph.how == "adds" then return "begins when enemies appear" end
  if ph.how == "frames" then return "begins when the boss frames change" end
  if ph.spell then return "begins when " .. ((C_Spell and K.Ask(C_Spell.GetSpellName, ph.spell)) or ("spell " .. ph.spell)) .. " is cast" end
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
      rows[#rows + 1] = { at = first, name = (s and s.label) or W.AbilityName(a), act = s and s.act, aim = s and s.aim,
        every = tm and tm.regular and tm.mid or nil, loose = tm ~= nil and not tm.regular, a = a }
    end
  end
  for _, ev in ipairs(p.events) do
    if not ev.phase then rows[#rows + 1] = { at = ev.at, name = eventName(ev), act = ev.act, aim = ev.aim, every = ev.every, ev = ev } end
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
      if ev.phase == ph.id then sub[#sub + 1] = { at = ev.at, name = eventName(ev), act = ev.act, aim = ev.aim, every = ev.every, ev = ev, inPhase = true } end
    end
    -- (the mob's abilities as they come in this phase, from what was learned inside it: read only here)
    for _, a in ipairs(m.abil) do
      local seg = a.ph and a.ph[ph.id] or nil
      if seg and P.AbilityOn(m, a) then
        local s = P.Ability(m, a)
        local tm = L.TimerOf(seg.gaps)
        local first = seg.first and seg.first.max - seg.first.min <= 6 and (seg.first.min + seg.first.max) / 2 or nil
        if first or tm then
          sub[#sub + 1] = { at = first, name = (s and s.label) or W.AbilityName(a), act = s and s.act, aim = s and s.aim, every = tm and tm.regular and tm.mid or nil,
            loose = tm ~= nil and not tm.regular, a = a, inPhase = true, learned = true }
        end
      end
    end
    table.sort(sub, function(x, y)
      if (x.at == nil) ~= (y.at == nil) then return x.at ~= nil end
      return (x.at or 0) < (y.at or 0)
    end)
    for _, r in ipairs(sub) do out[#out + 1] = r end
  end
  return out
end
local function timeRow(i)
  local r = W.timeRows[i]
  if r then return r end
  r = CreateFrame("Frame", nil, W.timeChild)
  r:SetSize(RW, 22)
  r.at = label(r, "GameFontHighlight", "RIGHT")
  r.at:SetPoint("TOPLEFT", 0, -5)
  r.at:SetWidth(44)
  r.name = label(r, "GameFontHighlight")
  r.name:SetPoint("TOPLEFT", 54, -5)
  r.name:SetWidth(RW - 54 - 216)
  r.name.mayCut = true
  r.every = label(r, "GameFontDisableSmall", "RIGHT")
  r.every:SetPoint("TOPRIGHT", -122, -6)
  r.every:SetWidth(90)
  r.head = label(r, "GameFontNormal")
  r.head:SetPoint("TOPLEFT", 0, -5)
  r.head:SetWidth(RW - 80)
  -- (whom the line is for: a line of its own under the name, only where there is someone)
  r.aim = label(r, "GameFontHighlightSmall")
  r.aim:SetPoint("TOPLEFT", 54, -21)
  r.aim:SetWidth(RW - 54 - 10)
  r.aim:SetTextColor(0.5, 0.82, 0.78)
  r.remove = button(r, "Remove", 70, function()
    local m = mob()
    if not m then return end
    if r.line.phase then P.RemovePhase(m, r.line.phase.id); W.Relearn(m)
    elseif r.line.ev then P.RemoveEvent(m, r.line.ev.id)
    elseif r.line.a then P.SetAbility(m, r.line.a, "off", true) end
    W.Refresh()
  end, "timeline: remove")
  r.remove:SetPoint("TOPRIGHT", 0, 0)
  r.edit = button(r, "Edit", 44, function()
    if r.line.ev then W.EditEvent(r.line.ev) elseif r.line.a then W.EditAbility(r.line.a) end
  end, "timeline: edit")
  r.edit:SetPoint("RIGHT", r.remove, "LEFT", -2, 0)
  W.timeRows[i] = r
  return r
end
local function paintTimeline(m)
  local p = P.Get(m)
  local v = W.vTime
  v.warn:Sync(); v.chat:Sync()
  v.lead:SetText(p.lead .. " s before")
  -- (a timeline you were sent is read and run, not edited; yours can be sent while you are in a group)
  local own = not m.shared
  v.addEvent:SetShown(own); v.addPhase:SetShown(own)
  -- (chat and sending are the raid leader's and assistants', a party's leader's; alone the tick is kept for later)
  local speaks = own and (K.Leads() or not K.InGroup())
  v.chat:SetShown(speaks); v.chat.label:SetShown(speaks)
  local sends = own and K.InGroup() and (K.Leads() or not K.InRaid())
  v.send:SetShown(sends)
  v.auto:SetShown(sends); v.auto.label:SetShown(sends)
  if sends then v.auto:Sync() end
  local sentAt = K.Share.last[m.key]
  local sent, from = K.Share.For(m.key)
  local mineNewer = P.Has(m) and (p.edited or 0) > ((K.Share.Entry(m.key) or {}).when or 0)
  if m.shared then v.note:SetText("Version " .. tostring(m.ver or 1) .. " from " .. tostring(m.from or "your group") .. ". It runs on your screen from the pull.")
  elseif sent and (not P.Has(m) or (K.Settings().follow ~= false and not mineNewer)) then
    v.note:SetText(tostring(from) .. "'s timeline runs for this. Yours runs again once you change it.")
  elseif v.noteUntil and K.Now() < v.noteUntil then v.note:SetText(v.noteText or "")
  elseif own and K.InRaid() and not K.Leads() then v.note:SetText("Only the raid's leader and assistants announce and send a timeline. Yours still warns you.")
  elseif sends and sentAt and sentAt.state == "failed" then v.note:SetText("Version " .. sentAt.ver .. " did not go out: the game refused it. Send it again.")
  elseif sends and sentAt and sentAt.state == "sending" then
    v.note:SetText("Version " .. sentAt.ver .. (K.Share.waiting and " waits: the game takes no addon messages right now." or " is on its way."))
  elseif sends and sentAt then v.note:SetText("Version " .. sentAt.ver .. " went out to your group.")
  elseif sends and K.Settings().autoSend then v.note:SetText("Goes out after a change, at a ready check and to newcomers.")
  else v.note:SetText("") end
  -- (the list has the editor's room while the editor is shut)
  W.timeScroll:SetPoint("BOTTOMRIGHT", -22, W.editor:IsShown() and 86 or 0)
  local lines = W.TimelineLines(m)
  local y = 0
  for i, line in ipairs(lines) do
    local r = timeRow(i)
    r.line = line
    local head = line.head ~= nil
    local aim = (not head) and P.AimWord(line.aim) or nil
    r:ClearAllPoints()
    r:SetPoint("TOPLEFT", 0, -y)
    r:SetHeight(aim and 36 or 22)
    y = y + (aim and 38 or 24)
    r.aim:SetShown(aim ~= nil)
    r.aim:SetText(aim and ("for " .. aim) or "")
    r.head:SetShown(head); r.at:SetShown(not head); r.name:SetShown(not head); r.every:SetShown(not head)
    local own = not m.shared
    r.remove:SetShown(own and (not head or line.phase ~= nil) and not line.learned)
    r.edit:SetShown(own and (line.ev ~= nil or (line.a ~= nil and not line.learned)))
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
  W.timeChild:SetHeight(math.max(10, y))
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
-- whom a line is for: everyone, a role, or a member of your group by name
local function aimOptions(current)
  local o = { { false, "Everyone" } }
  for _, a in ipairs(P.AIMS) do o[#o + 1] = { a[1], a[2] } end
  local names, have = {}, {}
  local raid = K.InRaid()
  for i = 1, raid and 40 or 5 do
    local unit = raid and ("raid" .. i) or (i == 5 and "player" or ("party" .. i))
    local n = K.Ask(UnitName, unit)
    if type(n) == "string" and n ~= "" and not have[n] then have[n] = true; names[#names + 1] = n end
  end
  -- (someone it is already for who is not here now stays choosable)
  local was = type(current) == "string" and current:match("^p:(.+)$")
  if was and not have[was] then names[#names + 1] = was end
  table.sort(names)
  for _, n in ipairs(names) do o[#o + 1] = { "p:" .. n, n } end
  return o
end
-- an ability of the mob in the editor: your name for it, its action, whom it is for (its timing is learned, not typed)
function W.EditAbility(a)
  local e, m = W.editor, mob()
  if not m then return end
  local s = P.Ability(m, a)
  W.view = "time" -- (the editor lives on the Timeline view)
  e.mode = "ability"
  e.draft = { act = s and s.act or false, aim = s and s.aim or false, a = a, how = "time", phase = false }
  e.name:SetText(s and s.label or "")
  local icon = s and s.icon
  e.idBox:SetText(type(icon) == "number" and tostring(icon) or (type(icon) == "string" and ("item " .. icon:match("%d+")) or ""))
  e.noteBox:SetText(s and s.note or "")
  e.time:SetText(""); e.every:SetText("")
  e.note:SetText("")
  e.key = W.key
  e:Show()
  W.Refresh()
  e.name:SetFocus()
end
local function showEditor(mode)
  local e, m = W.editor, mob()
  if not m then return end
  e.mode = mode
  e.draft = { phase = false, act = false, aim = false, how = "time", k = (abilityOptions(m)[1] or {})[1] }
  e.name:SetText(""); e.time:SetText(""); e.every:SetText("")
  e.note:SetText("")
  e.key = W.key
  e:Show()
  W.Refresh()
  e.name:SetFocus()
end
-- your phases changed: the last pull is learned again, stretch by stretch, so the timers split at once
function W.Relearn(m)
  if m.shared or type(m.lastPull) ~= "table" then return end
  L.Replay(m, P.Cuts(m, m.lastPull.lines))
end
-- a new event at a time already known (a mark of the last pull)
function W.NewEventAt(t, name)
  local e = W.editor
  if not mob() then return end
  e.mode = "event"
  e.draft = { phase = false, act = false, aim = false, how = "time" }
  e.name:SetText(name or "")
  e.time:SetText(K.Clock(t))
  e.every:SetText("")
  e.note:SetText("")
  e.key = W.key
  e:Show()
  W.Refresh()
  e.name:SetFocus()
end
-- an event of yours back in the editor, to change it
function W.EditEvent(ev)
  local e, m = W.editor, mob()
  if not m then return end
  e.mode = "event"
  e.draft = { phase = ev.phase or false, act = ev.act or false, aim = ev.aim or false, how = "time", editing = ev.id }
  e.name:SetText(ev.name or "")
  -- (a time that is not whole seconds is shown as it was typed)
  e.time:SetText(ev.at % 1 == 0 and K.Clock(ev.at) or tostring(ev.at))
  e.every:SetText(ev.every and tostring(ev.every) or "")
  e.note:SetText("")
  e.key = W.key
  e:Show()
  W.Refresh()
  e.name:SetFocus()
end
local function saveEditor()
  local e, m = W.editor, mob()
  if not m then return end
  local d = e.draft
  local ok, why
  if e.mode == "ability" then
    local label = e.name:GetText():gsub("^%s+", ""):gsub("%s+$", "")
    -- the id box: for an ability with no spell of its own, that spell (it takes its name, icon and tooltip, and joins
    -- what the meter knows of it); for one that has a spell, only the icon. "item 123" is an item's icon
    local idText = e.idBox:GetText():gsub("^%s+", ""):gsub("%s+$", ""):lower()
    local a = d.a
    local item = tonumber(idText:match("^item%s+(%d+)$"))
    local spell = tonumber(idText)
    if idText ~= "" and not item and not spell then e.note:SetText("A spell id like 12345, or item 12345.") return end
    if spell and not a.id and a.kind ~= "melee" then
      if not (C_Spell and K.Ask(C_Spell.GetSpellName, spell)) then e.note:SetText("No spell " .. spell .. ".") return end
      a = L.Tie(m, a, spell)
      spell = nil
    end
    local note = e.noteBox:GetText():gsub("^%s+", ""):gsub("%s+$", "")
    P.SetAbility(m, a, "label", label ~= "" and label:sub(1, 60) or nil)
    P.SetAbility(m, a, "act", d.act or nil)
    P.SetAbility(m, a, "aim", d.aim or nil)
    P.SetAbility(m, a, "icon", (item and ("i:" .. item)) or spell or nil)
    P.SetAbility(m, a, "note", note ~= "" and note:sub(1, 80) or nil)
    ok = true
  elseif e.mode == "event" then
    local every = e.every:GetText()
    local fields = { name = e.name:GetText(), at = P.ParseTime(e.time:GetText()), act = d.act or nil, phase = d.phase or nil,
      aim = d.aim or nil, every = every ~= "" and (tonumber(every) or -1) or nil }
    if d.editing then ok, why = P.UpdateEvent(m, d.editing, fields) else ok, why = P.AddEvent(m, fields) end
  else
    ok, why = P.AddPhase(m, { name = e.name:GetText(), how = d.how, at = P.ParseTime(e.time:GetText()), k = d.how == "ability" and d.k or nil })
  end
  if not ok then e.note:SetText(why) return end
  if e.mode == "phase" then W.Relearn(m) end
  e:Hide()
  W.Refresh()
end
local function paintEditor(m)
  local e = W.editor
  if not e:IsShown() then return end
  local d, event, abil = e.draft, e.mode == "event", e.mode == "ability"
  e.title:SetText(abil and ("Your name for " .. W.AbilityName(d.a)) or event and (d.editing and "Change event" or "New event") or "New phase")
  e.timeLabel:SetText(event and "Time" or "At")
  local byTime = event or (not abil and d.how == "time")
  e.time:SetShown(byTime); e.timeLabel:SetShown(byTime)
  e.every:SetShown(event); e.everyLabel:SetShown(event)
  e.phase:SetShown(event); e.act:SetShown(event or (abil and P.CanTime(d.a))); e.aim:SetShown(event or (abil and P.CanTime(d.a)))
  e.idBox:SetShown(abil); e.idLabel:SetShown(abil); e.noteBox:SetShown(abil); e.noteLabel:SetShown(abil)
  if abil then e.idLabel:SetText((d.a.id or d.a.kind == "melee") and "Icon: spell id" or "Its spell id") end
  e.how:SetShown(not event and not abil)
  e.abil:SetShown(not event and not abil and d.how == "ability")
  if event or abil then
    e.phase:SetText(textOf(phaseOptions(m), d.phase))
    e.act:SetText(P.ActionWord(d.act or nil) or "No action")
    -- (three or more in turn do not fit the button: the first and how many follow)
    local rot = P.Rotation(d.aim or nil)
    e.aim:SetText("For: " .. ((rot and #rot >= 3 and (rot[1] .. " +" .. (#rot - 1) .. " in turn")) or P.AimWord(d.aim or nil) or "Everyone"))
    -- (an ability has no phase to choose: its buttons start at the left)
    e.act:ClearAllPoints()
    if abil then e.act:SetPoint("TOPLEFT", 0, -38) else e.act:SetPoint("LEFT", e.phase, "RIGHT", 4, 0) end
  else
    e.how:SetText(textOf(HOWS, d.how))
    e.abil:SetText(textOf(abilityOptions(m), d.k))
  end
end

----------------------------------------------------------------------------
-- the Last pull view: what happened, in order: each cast at its time, your marks, phases, who died. For going over
-- a wipe: give a cast an action, turn a mark into an event
----------------------------------------------------------------------------
local function abilityByK(m, k)
  for _, a in ipairs(m.abil) do if a.k == k then return a end end
end
local function lastRow(i)
  local r = W.lastRows[i]
  if r then return r end
  r = CreateFrame("Frame", nil, W.lastChild)
  r:SetSize(RW, 22)
  r:SetPoint("TOPLEFT", 0, -(i - 1) * 24)
  r.at = label(r, "GameFontHighlight", "RIGHT")
  r.at:SetPoint("LEFT", 0, 0)
  r.at:SetWidth(44)
  r.text = label(r, "GameFontHighlight")
  r.text:SetPoint("LEFT", 54, 0)
  r.text:SetWidth(RW - 54 - 132)
  r.text.mayCut = true
  r.go = button(r, "", 122, function(self)
    local m = mob()
    local line = r.line
    if not (m and line) then return end
    if line.mark or line.adds or line.frames or line.wide then
      W.view = "time"
      W.Refresh()
      W.NewEventAt(line.t, (line.adds and "Adds") or (line.frames and "Boss change") or (line.wide and ((K.School(line.school) or "Raid") .. " damage"))
        or (line.mark ~= "Mark" and line.mark) or "")
    elseif line.k then
      local a = abilityByK(m, line.k)
      if a then
        choose(self, actionOptions(), function() local s = P.Ability(m, a); return s and s.act or false end,
          function(v) P.SetAbility(m, a, "act", v or nil) end)
      end
    end
  end, "last pull: a line's button")
  r.go:SetPoint("RIGHT", 0, 0)
  W.lastRows[i] = r
  return r
end
local function paintLast(m)
  local lp = type(m.lastPull) == "table" and m.lastPull or nil
  local lines = lp and lp.lines or {}
  local v = W.vLast
  if not lp then
    v.head:SetText("No pull kept yet. After the next fight with it, what happened shows here in order.")
  else
    local what = lp.kill and "Kill" or (m.boss and "Wipe" or "Fight")
    local dead = 0
    for _, l in ipairs(lines) do if l.dead then dead = dead + 1 end end
    local others = 0
    for _ in pairs(lp.from or {}) do others = others + 1 end
    v.head:SetText(what .. " after " .. K.Clock(lp.dur) .. (dead > 0 and (", " .. dead .. (dead == 1 and " death" or " deaths")) or "")
      .. (others > 0 and (", with what " .. others .. (others == 1 and " other saw" or " others saw")) or "")
      .. ". Mark a moment with /ccombat mark or its key.")
  end
  for i, line in ipairs(lines) do
    local r = lastRow(i)
    r.line = line
    r.at:SetText(K.Clock(line.t))
    local a = line.k and abilityByK(m, line.k) or nil
    if line.dead then
      r.text:SetText(line.dead .. " died" .. (line.amount and (" (" .. K.Amount(line.amount) .. " " .. (K.School(line.school) or "damage") .. ")") or ""))
      r.text:SetTextColor(0.88, 0.36, 0.33); r.go:Hide()
    elseif line.wide then
      r.text:SetText((K.School(line.school) or "Damage") .. " hit " .. line.wide .. " of you for ~" .. K.Amount(line.avg)
        .. (line.times > 1 and (", " .. line.times .. " times over " .. K.Secs(line.over) .. " s") or "") .. ", no cast seen")
      r.text:SetTextColor(0.31, 0.82, 0.77)
      r.go:SetText("Make event"); r.go:Show()
    elseif line.phase then
      r.text:SetText("Phase: " .. line.phase); r.text:SetTextColor(1, 0.82, 0); r.go:Hide()
    elseif line.mark then
      r.text:SetText(line.mark == "Mark" and "Your mark" or ("Your mark: " .. line.mark)); r.text:SetTextColor(1, 0.6, 0.84)
      r.go:SetText("Make event"); r.go:Show()
    elseif line.adds or line.frames then
      r.text:SetText(line.adds and ((line.adds == true and "Enemies" or (line.adds .. " enemies")) .. " appeared") or "The boss frames changed")
      r.text:SetTextColor(0.31, 0.82, 0.77)
      r.go:SetText("Make event"); r.go:Show()
    else
      local s = a and P.Ability(m, a) or nil
      local name = a and ((s and s.label) or W.AbilityName(a)) or "An ability no longer kept"
      r.text:SetText(name .. (line.n > 1 and ("  x" .. line.n) or "")); r.text:SetTextColor(1, 1, 1)
      r.go:SetShown(a ~= nil and P.CanTime(a))
      r.go:SetText(P.ActionWord(s and s.act) or "Action")
    end
    r:Show()
  end
  for i = #lines + 1, #W.lastRows do W.lastRows[i]:Hide() end
  W.lastChild:SetHeight(math.max(10, #lines * 24))
end

----------------------------------------------------------------------------
-- a run's pulls: Pull 1, 2, 3, ... each with who was in it and what was cast when; a pull can be removed
----------------------------------------------------------------------------
local function runRow(i)
  local r = W.runRows[i]
  if r then return r end
  r = CreateFrame("Frame", nil, W.runChild)
  r:SetSize(RW, 22)
  r:SetPoint("TOPLEFT", 0, -(i - 1) * 24)
  r.at = label(r, "GameFontHighlight", "RIGHT")
  r.at:SetPoint("LEFT", 0, 0)
  r.at:SetWidth(44)
  r.text = label(r, "GameFontHighlight")
  r.text:SetPoint("LEFT", 54, 0)
  r.text:SetWidth(RW - 54 - 150)
  r.text.mayCut = true
  r.who = label(r, "GameFontDisableSmall", "RIGHT")
  r.who:SetPoint("RIGHT", 0, 0)
  r.who:SetWidth(140)
  r.who.mayCut = true
  r.head = label(r, "GameFontNormal")
  r.head:SetPoint("LEFT", 0, 0)
  r.head:SetWidth(RW - 150)
  r.head.mayCut = true
  r.len = label(r, "GameFontDisableSmall", "RIGHT")
  r.len:SetPoint("RIGHT", -76, 0)
  r.len:SetWidth(70)
  r.remove = button(r, "Remove", 70, function()
    local rn = run()
    if rn and r.pull then K.Runs.Remove(rn.id, r.pull); W.Refresh() end
  end, "pulls: remove a pull")
  r.remove:SetPoint("RIGHT", 0, 0)
  W.runRows[i] = r
  return r
end
local function paintRun(rn)
  local n = 0
  local db = K.DB()
  for pi, pull in ipairs(rn.pulls) do
    n = n + 1
    local r = runRow(n)
    r.pull = pi
    local names = {}
    for i, mb in ipairs(pull.mobs) do if i <= 3 then names[#names + 1] = mb.name end end
    if #pull.mobs > 3 then names[#names + 1] = "+" .. (#pull.mobs - 3) end
    r.head:SetText(K.Runs.Title(rn, pi) .. (pull.boss and "" or (": " .. table.concat(names, ", "))))
    r.head:SetTextColor(1, 0.82, 0)
    r.len:SetText((pull.boss and (pull.kill and "kill " or "wipe ") or "") .. K.Clock(pull.dur))
    r.head:Show(); r.len:Show(); r.remove:Show()
    r.at:Hide(); r.text:Hide(); r.who:Hide()
    r:Show()
    for _, line in ipairs(pull.lines) do
      n = n + 1
      local x = runRow(n)
      x.pull = nil
      x.head:Hide(); x.len:Hide(); x.remove:Hide()
      x.at:Show(); x.text:Show(); x.who:Show()
      x.at:SetText(K.Clock(line.t))
      x.who:SetText("")
      if line.dead then
        x.text:SetText(line.dead .. " died"); x.text:SetTextColor(0.88, 0.36, 0.33)
      elseif line.mark then
        x.text:SetText(line.mark == "Mark" and "Your mark" or ("Your mark: " .. line.mark)); x.text:SetTextColor(1, 0.6, 0.84)
      elseif line.phase then
        x.text:SetText("Phase: " .. line.phase); x.text:SetTextColor(1, 0.82, 0)
      elseif line.adds or line.frames then
        x.text:SetText(line.adds and ((line.adds == true and "Enemies" or (line.adds .. " enemies")) .. " appeared") or "The boss frames changed")
        x.text:SetTextColor(0.31, 0.82, 0.77)
      else
        local mb = pull.mobs[line.m or 0]
        local m = mb and db.mobs[mb.key] or nil
        local a = m and abilityByK(m, line.k) or nil
        local s = a and P.Ability(m, a) or nil
        x.text:SetTextColor(1, 1, 1)
        x.text:SetText((a and ((s and s.label) or W.AbilityName(a)) or "An ability no longer kept") .. ((line.n or 1) > 1 and ("  x" .. line.n) or ""))
        -- (a cast the game's meter never named: as its cast bar called it, drawn; its count is then left out)
        local look = a and not a.id and not a.cands and not (s and s.label) and K.LookOf(m, a) or nil
        if look and K.Has(look.name) then pcall(x.text.SetText, x.text, look.name) end
        x.who:SetText(#pull.mobs > 1 and mb and mb.name or "")
      end
      x:Show()
    end
  end
  for i = n + 1, #W.runRows do W.runRows[i]:Hide() end
  W.runChild:SetHeight(math.max(10, n * 24))
end

----------------------------------------------------------------------------
-- Options
----------------------------------------------------------------------------
local WHERE = { { "always", "Always" }, { "instance", "In dungeons and raids" }, { "boss", "Boss fights only" }, { "never", "Never" } }
local WHO = { { "focus", "My target, focus, bosses and elites" }, { "all", "Everything nearby" } }
local ROWS = { { 3, "3" }, { 5, "5" }, { 8, "8" } }
local CHAT_WHAT = { { "act", "Lines with an action, and phases" }, { "mine", "My own events and phases" }, { "all", "Everything on the timeline" } }
local CHAT_CHAN = { { "RAID", "Raid chat" }, { "RAID_WARNING", "Raid warning" } }
local CHAT_GAP = { { 0, "No gap" }, { 3, "3 s" }, { 5, "5 s" }, { 10, "10 s" } }
local ROLES = { { "auto", "What the game says" }, { "tank", "Tank" }, { "healer", "Healer" }, { "dps", "Damage dealer" } }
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
  row("Casts at once", ROWS, "rows", 60)
  check("Instant casts too", "instants")
  check("What comes next, for a mob met before", "predict")
  local move = button(v, "", 150, function()
    s().locked = not s().locked
    K.Strip.Refresh()
    W.Refresh()
  end, "options: move the overlay")
  move:SetPoint("TOPLEFT", 250, y + 24)
  move.Sync = function(self) self:SetText(s().locked and "Move the overlay" or "Lock the overlay") end
  v.items[#v.items + 1] = move
  local sample = button(v, "Show a sample", 110, function() K.Strip.Demo() end, "options: a sample")
  sample:SetPoint("TOPLEFT", 250, y + 48)
  y = y - 10
  h = label(v, "GameFontNormal"); h:SetPoint("TOPLEFT", 0, y); h:SetText("Telling the group's chat (raid leader and assistants only)")
  y = y - 22
  row("What is said", CHAT_WHAT, "chatWhat")
  row("In a raid, as", CHAT_CHAN, "chatChannel", 120)
  row("Between two lines", CHAT_GAP, "chatGap", 80)
  y = y - 8
  h = label(v, "GameFontNormal"); h:SetPoint("TOPLEFT", 0, y); h:SetText("Everything else")
  y = y - 22
  check("A sound with a timeline's warning", "sound")
  check("A chat line after a fight that taught something", "say")
  check("Minimap button", "minimap", function() if K.Minimap then K.Minimap.Update() end end)
  row("My role, for aimed lines", ROLES, "role", 160)
  check("Take timelines my group sends me", "takeShared")
  check("Follow a timeline my leader sends over my own", "follow")
  check("Send what my game saw of a boss pull to my raid's leaders", "pool")
  local got = button(v, "", 200, function() K.Share.ForgetAll(); W.key = nil; W.Refresh() end, "options: forget received timelines")
  got:SetPoint("TOPLEFT", 250, y + 72)
  got.Sync = function(self)
    local n = K.Share.Count()
    self:SetText("Forget " .. n .. " received " .. (n == 1 and "timeline" or "timelines"))
    self:SetShown(n > 0)
  end
  v.items[#v.items + 1] = got
  local all = button(v, "Forget everything learned", 190, function()
    if StaticPopup_Show then StaticPopup_Show("CUTECOMBAT_FORGET_ALL") end
  end, "options: forget all")
  all:SetPoint("TOPLEFT", 0, y - 8)
  v:SetHeight(48 - y)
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
local VIEWS = { { "abil", "Abilities" }, { "time", "Timeline" }, { "last", "Last pull" }, { "opt", "Options" } }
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
  -- (each as wide as its word)
  local fx = 12
  for i, ft in ipairs(FILTERS) do
    local w = ({ 36, 56, 54, 44 })[i]
    local b = button(f, ft[2], w, function() W.filter = ft[1]; W.Refresh() end, "a filter")
    b:SetPoint("TOPLEFT", fx, -30)
    fx = fx + w + 2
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
    local b = button(f, vw[2], 80, function() W.view = vw[1]; W.Refresh() end, "a view")
    if i < 4 then b:SetPoint("TOPLEFT", RX + (i - 1) * 84, -84) else b:SetPoint("TOPRIGHT", -12, -84) end
    b.key = vw[1]
    W.viewButtons[i] = b
  end
  -- (asked once more: it takes the mob's card and your timeline for it)
  local function forgetNow(key)
    if not key then return end
    local runId = type(key) == "string" and tonumber(key:match("^run:(%d+)$"))
    if runId then K.Runs.RemoveRun(runId)
    elseif K.DB().mobs[key] then L.Forget(K.DB(), key) else K.Share.DB()[key] = nil end
    if W.key == key then W.key = nil end
    W.Refresh()
  end
  W.ForgetNow = forgetNow
  if StaticPopupDialogs then
    StaticPopupDialogs.CUTECOMBAT_FORGET_ONE = {
      text = "Forget %s? What is kept of it goes.", button1 = YES or "Yes", button2 = NO or "No",
      OnAccept = K.Safe(function(_, key) forgetNow(key) end, "forget one"),
      timeout = 0, whileDead = true, hideOnEscape = true,
    }
  end
  W.forget = button(f, "Forget this one", 120, function()
    local rn = run()
    local m = rn and { name = K.Runs.Name(rn) } or mob()
    if not m then return end
    if type(StaticPopup_Show) == "function" and StaticPopupDialogs then
      -- (the key rides along as the dialog's data: the answer is for the one asked about, whatever is chosen by then)
      StaticPopup_Show("CUTECOMBAT_FORGET_ONE", m.name, nil, W.key)
    else
      forgetNow(W.key)
    end
  end, "forget")
  W.forget:SetSize(118, 22)
  W.forget:SetPoint("TOPLEFT", RX + 3 * 84 + 4, -84)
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
      function() return plan().lead end, function(v) plan().lead = v; local m = mob(); if m and not m.shared then P.Touch(m) end end)
  end, "timeline: lead")
  vt.lead:SetPoint("TOPRIGHT", -22, -24)
  vt.addEvent = button(vt, "Add event", 86, function() showEditor("event") end, "timeline: add event")
  vt.addEvent:SetPoint("TOPRIGHT", -112, 2)
  vt.addPhase = button(vt, "Add phase", 86, function() showEditor("phase") end, "timeline: add phase")
  vt.addPhase:SetPoint("TOPRIGHT", -22, 2)
  vt.send = button(vt, "Send to group", 110, function()
    local m = mob()
    if not m then return end
    local ok, n = K.Share.Send(m)
    vt.noteText = (not ok) and n or nil
    vt.noteUntil = (not ok) and (K.Now() + 8) or nil
    W.Refresh()
  end, "timeline: send")
  vt.send:SetPoint("TOPLEFT", 0, -24)
  vt.auto = tick(vt, "By itself", function() return K.Settings().autoSend end, function(v)
    K.Settings().autoSend = v
    local m = mob()
    if v and m and not m.shared and P.Has(m) then K.Share.Changed(m) end
  end, "timeline: send by itself")
  vt.auto:SetPoint("TOPLEFT", 114, -23)
  vt.note = label(vt, "GameFontDisableSmall")
  vt.note:SetPoint("TOPLEFT", 0, -50)
  vt.note:SetWidth(RW)
  local ts = CreateFrame("ScrollFrame", "CuteCombatTimeline", vt, "UIPanelScrollFrameTemplate")
  ts:SetPoint("TOPLEFT", 0, -66)
  ts:SetPoint("BOTTOMRIGHT", -22, 86)
  W.timeScroll = ts
  W.timeChild = CreateFrame("Frame", nil, ts)
  W.timeChild:SetSize(RW, 10)
  ts:SetScrollChild(W.timeChild)
  local e = CreateFrame("Frame", nil, vt)
  W.editor = e
  e:SetPoint("BOTTOMLEFT", 0, 0)
  e:SetPoint("BOTTOMRIGHT", -22, 0)
  e:SetHeight(82)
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
  -- for whom: everyone, a role or one member (one choice); or a rotation, members ticked in the order they take it
  e.aim = button(e, "", 182, function(self)
    local d = e.draft
    local options = aimOptions(d.aim)
    if not (type(MenuUtil) == "table" and type(MenuUtil.CreateContextMenu) == "function") then
      choose(self, options, function() return d.aim end, function(v) d.aim = v end)
      return
    end
    MenuUtil.CreateContextMenu(self, function(_, root)
      for _, o in ipairs(options) do
        local make = root.CreateRadio or root.CreateCheckbox
        make(root, o[2], function() return d.aim == o[1] end, K.Safe(function() d.aim = o[1]; W.Refresh() end, "editor: for whom"))
      end
      local names = {}
      for _, o in ipairs(options) do
        local n = type(o[1]) == "string" and o[1]:match("^p:(.+)$")
        if n then names[#names + 1] = n end
      end
      -- (members of a rotation who are not here now stay tickable)
      for _, n in ipairs(P.Rotation(d.aim) or {}) do
        local have = false
        for _, x in ipairs(names) do if x == n then have = true end end
        if not have then names[#names + 1] = n end
      end
      if #names < 2 or not root.CreateCheckbox then return end
      if root.CreateDivider then root:CreateDivider() end
      if root.CreateTitle then root:CreateTitle("Or in turn, in the order you tick") end
      for _, n in ipairs(names) do
        root:CreateCheckbox(n, function()
          for _, x in ipairs(P.Rotation(d.aim) or {}) do if x == n then return true end end
          return false
        end, K.Safe(function()
          local rot, was = P.Rotation(d.aim) or {}, false
          for i = #rot, 1, -1 do if rot[i] == n then table.remove(rot, i); was = true end end
          if not was then rot[#rot + 1] = n end
          d.aim = #rot > 0 and ("r:" .. table.concat(rot, ",")) or false
          W.Refresh()
        end, "editor: a rotation"))
      end
    end)
  end, "editor: for whom")
  e.aim:SetPoint("LEFT", e.act, "RIGHT", 4, 0)
  e.how = button(e, "", 170, function(self)
    choose(self, HOWS, function() return e.draft.how end, function(v) e.draft.how = v end)
  end, "editor: how a phase begins")
  e.how:SetPoint("TOPLEFT", 0, -38)
  e.abil = button(e, "", 150, function(self)
    local m = mob()
    if m and #abilityOptions(m) > 0 then choose(self, abilityOptions(m), function() return e.draft.k end, function(v) e.draft.k = v end) end
  end, "editor: the ability")
  e.abil:SetPoint("LEFT", e.how, "RIGHT", 4, 0)
  e.idLabel = label(e, "GameFontDisableSmall"); e.idLabel:SetPoint("LEFT", e.name, "RIGHT", 10, 0)
  e.idBox = edit(e, 70, 12); e.idBox:SetPoint("LEFT", e.idLabel, "RIGHT", 8, 0)
  e.noteLabel = label(e, "GameFontDisableSmall"); e.noteLabel:SetPoint("TOPLEFT", 0, -66); e.noteLabel:SetText("Note")
  e.noteBox = edit(e, 250, 80); e.noteBox:SetPoint("LEFT", e.noteLabel, "RIGHT", 10, 0)
  e.cancel = button(e, "Cancel", 64, function() e:Hide(); W.Refresh() end, "editor: cancel")
  e.cancel:SetPoint("BOTTOMRIGHT", 0, 0)
  e.save = button(e, "Save", 64, saveEditor, "editor: save")
  e.save:SetPoint("RIGHT", e.cancel, "LEFT", -4, 0)
  e.name:SetScript("OnEnterPressed", K.Safe(saveEditor, "editor: save"))

  local vr = CreateFrame("ScrollFrame", "CuteCombatPulls", f, "UIPanelScrollFrameTemplate")
  vr:SetPoint("TOPLEFT", RX, -114)
  vr:SetPoint("BOTTOMRIGHT", -32, 12)
  W.runChild = CreateFrame("Frame", nil, vr)
  W.runChild:SetSize(RW, 10)
  vr:SetScrollChild(W.runChild)
  W.vRun = vr
  local vl = CreateFrame("Frame", nil, f)
  vl:SetPoint("TOPLEFT", RX, -114)
  vl:SetPoint("BOTTOMRIGHT", -10, 12)
  W.vLast = vl
  vl.head = label(vl, "GameFontDisableSmall")
  vl.head:SetPoint("TOPLEFT", 0, -2)
  vl.head:SetWidth(RW)
  local lsc = CreateFrame("ScrollFrame", "CuteCombatLastPull", vl, "UIPanelScrollFrameTemplate")
  lsc:SetPoint("TOPLEFT", 0, -22)
  lsc:SetPoint("BOTTOMRIGHT", -22, 0)
  W.lastChild = CreateFrame("Frame", nil, lsc)
  W.lastChild:SetSize(RW, 10)
  lsc:SetScrollChild(W.lastChild)

  -- (the options are longer than the window: they scroll, as the lists do)
  local vos = CreateFrame("ScrollFrame", "CuteCombatOptions", f, "UIPanelScrollFrameTemplate")
  vos:SetPoint("TOPLEFT", RX, -114)
  vos:SetPoint("BOTTOMRIGHT", -32, 12)
  local vo = CreateFrame("Frame", nil, vos)
  vo:SetSize(RW, 10)
  vos:SetScrollChild(vo)
  W.vOpt = vos
  buildOptions(vo)
  vos.items = vo.items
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
  r.name.mayCut = true
  r.name:SetPoint("TOPLEFT", 4, -3)
  r.name:SetWidth(LIST - 30)
  r.sub = label(r, "GameFontDisableSmall")
  r.sub.mayCut = true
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
  if not (W.key and (mob() or run())) then
    -- (opened on what was learned, the first mob; a run of pulls only when there is nothing else)
    W.key = nil
    for _, x in ipairs(mobs) do if not x.run then W.key = x.key break end end
    W.key = W.key or (mobs[1] and mobs[1].key) or nil
  end
  -- (the editor is for the mob it was opened on: another one chosen, by you or by a fight ending, shuts it)
  if W.editor and W.editor:IsShown() and W.editor.key ~= W.key then W.editor:Hide() end
  for i, m in ipairs(mobs) do
    local r = mobRow(i)
    r.key = m.key
    r.name:SetText(m.run and ("Pulls: " .. m.name) or m.name)
    local sub = mobLine(m)
    if m.run then r.sub:SetText(#m.run.pulls .. (#m.run.pulls == 1 and " pull" or " pulls") .. (m.run.kind == "world" and ", out in the world" or ""))
    elseif m.shared then r.sub:SetText("Timeline from " .. tostring(m.from or "your group"))
    else r.sub:SetText((sub ~= "" and (sub .. ", ") or "") .. m.pulls .. (m.pulls == 1 and " pull" or " pulls") .. (P.Has(m) and ", your timeline" or "")) end
    r.sel:SetShown(m.key == W.key)
    r:Show()
  end
  for i = #mobs + 1, #W.mobRows do W.mobRows[i]:Hide() end
  W.listChild:SetHeight(math.max(10, #mobs * 34))
  for _, b in ipairs(W.filterButtons) do if b.key == W.filter then b:LockHighlight() else b:UnlockHighlight() end end
  for _, b in ipairs(W.viewButtons) do if b.key == W.view then b:LockHighlight() else b:UnlockHighlight() end end

  local m = mob()
  local opt = W.view == "opt"
  -- (a run of pulls is its own page: no views, the pulls in order)
  local rn = (not opt) and run() or nil
  W.vRun:SetShown(rn ~= nil)
  if rn then
    for _, b in ipairs(W.viewButtons) do if b.key ~= "opt" then b:Hide() end end
    W.vOpt:Hide(); W.vAbil:Hide(); W.vTime:Hide(); W.vLast:Hide(); W.empty:Hide()
    W.forget:Show()
    W.name:SetText(K.Runs.Name(rn))
    W.who:SetText(#rn.pulls .. (#rn.pulls == 1 and " pull" or " pulls") .. (rn.kind == "world" and ", the zone's last fights" or ", in order"))
    W.where:SetText("")
    paintRun(rn)
    return
  end
  for _, b in ipairs(W.viewButtons) do b:Show() end
  -- (a timeline you were sent has no abilities of its own to show)
  if m and m.shared and (W.view == "abil" or W.view == "last") then W.view = "time" end
  for _, b in ipairs(W.viewButtons) do
    if b.key == "abil" or b.key == "last" then b:SetShown(not (m and m.shared)) end
    if b.key == W.view then b:LockHighlight() else b:UnlockHighlight() end
  end
  W.vOpt:SetShown(opt)
  W.vAbil:SetShown(not opt and W.view == "abil" and m ~= nil)
  W.vTime:SetShown(not opt and W.view == "time" and m ~= nil)
  W.vLast:SetShown(not opt and W.view == "last" and m ~= nil)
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
  if m.shared then
    W.who:SetText("A timeline from " .. tostring(m.from or "your group") .. ", version " .. tostring(m.ver or 1) .. ". You have not fought this yet.")
    W.where:SetText("")
    paintTimeline(m); paintEditor(m)
    return
  end
  local who = mobLine(m)
  local seen = m.pulls .. (m.pulls == 1 and " pull" or " pulls") .. ", " .. K.Clock(m.secs) .. " watched"
  W.who:SetText(who ~= "" and (who .. DOT .. seen) or seen)
  local where = {}
  if m.zone then where[#where + 1] = m.sub and (m.zone .. ", " .. m.sub) or m.zone end
  if m.biomes and #m.biomes > 0 then where[#where + 1] = table.concat(m.biomes, ", ") end
  W.where:SetText(table.concat(where, "  ·  "))
  -- (the game's own damage meter switched off: said here, where the unnamed spells are looked at)
  local st = K.Meter.State()
  if st.on == false and not st.unavailable then
    W.where:SetText("|cffff8080The game's damage meter is off: spells stay unnamed. /ccombat meter turns it on.|r")
  end
  if W.view == "abil" then paintAbilities(m) elseif W.view == "last" then paintLast(m) else paintTimeline(m); paintEditor(m) end
end

function W.Open(key, view)
  if not W.frame then build() end
  if key then W.key = key end
  -- (opened plainly it is the log, not the options it was left on)
  if view == "options" then W.view = "opt" elseif view then W.view = view elseif W.view == "opt" then W.view = "abil" end
  W.frame:Show()
  W.Refresh()
end
function W.Toggle()
  if W.frame and W.frame:IsShown() then W.frame:Hide() else W.Open() end
end
