-- SPDX-License-Identifier: GPL-3.0-or-later
-- Your own reminders (the owner, 2026-11-25 and 2026-12-09: "how do i add my own spell ids and item ids"): an item or
-- a spell you pick, shown in your part of the bar when its buff is missing or when you carry too few. Added on the
-- Reminders tab: drop one on the slot, or click the slot and type an id, a name or shift-click a link.
-- Each character's own (A.Char().reminders), 12 at most, in the order added:
--   { item = 13444 | spell = 25780, when = "missing" | "fewer", at = 3, solo, pvp, dungeon, raid }
-- (item or spell, when) is unique: the same potion may be there twice. Names are never saved (the client's are read).
-- Off is the bar's own Never (key Rm.Key), so the bar's right-click, the tab and Settings' hidden list are one switch.
-- Not in this version: reminders in a fight (your health or mana, the boss under a line). The client hides those
-- numbers from addons; the design that lights an icon from them is docs/superpowers/specs/2026-11-25-cute-auras-0.2.5-design.md.
local _, A = ...
local Rm = A.Part("Remind", {})
local B, S, L = A.Bar, A.Spells, A.Look
local C = L.C
local plain, call = A.Plain, A.Call
local MAX = 12
local WHENS = { missing = true, fewer = true }
local COUNTS = { 1, 3, 5, 10, 20 }
Rm.MAX = MAX

local function places() return A.Consume.PLACES end
function Rm.Key(e) return "rem:" .. (e.item and ("i" .. e.item) or ("s" .. e.spell)) .. ":" .. e.when end
function Rm.Name(e)
  if e.item then return L.ItemName(e.item, "Item " .. e.item) end
  return L.SpellName(e.spell, "Spell " .. e.spell)
end
function Rm.Icon(e)
  if e.item then return L.ItemIcon(e.item, 134400) end
  return L.SpellIcon(e.spell, 134400)
end
-- the list: an entry that can't be read is dropped, nothing else
function Rm.List()
  local c = A.Char()
  if type(c.reminders) ~= "table" then c.reminders = {} end
  local list = c.reminders
  for i = #list, 1, -1 do
    local e = list[i]
    local ok = type(e) == "table" and (type(e.item) == "number") ~= (type(e.spell) == "number") and WHENS[e.when]
      and (e.when ~= "fewer" or (type(e.at) == "number" and e.at >= 1 and e.at <= 200 and e.item))
    if not ok then table.remove(list, i) end
  end
  return list
end
local function find(kind, id, when)
  for _, e in ipairs(Rm.List()) do if e[kind] == id and e.when == when then return e end end
end

----------------------------------------------------------------------------
-- what an id is
----------------------------------------------------------------------------
local function itemExists(id)
  if not (C_Item and type(C_Item.GetItemInfoInstant) == "function") then return false end
  local ok, got = pcall(C_Item.GetItemInfoInstant, id)
  return ok and plain(got) ~= nil
end
local function spellExists(id)
  local get = C_Spell and C_Spell.GetSpellName
  if type(get) ~= "function" then return false end
  local n = plain(call(get, id))
  return type(n) == "string" and n ~= ""
end
-- an item's use spell (its name and id), nil for one with none or not loaded yet
local function useSpell(id)
  if not (C_Item and type(C_Item.GetItemSpell) == "function") then return nil end
  local ok, name, sp = pcall(C_Item.GetItemSpell, id)
  if not ok then return nil end
  sp = plain(sp)
  if type(sp) ~= "number" then return nil end
  return plain(name), sp
end
-- the first guess, so a drop does the job with no further click: an item whose use leaves a lasting buff, and any
-- spell: when it is missing; any other item (a potion, a reagent): fewer than 3
function Rm.Guess(kind, id)
  if kind == "spell" then return "missing" end
  local words = A.Consume and A.Consume.Words and A.Consume.Words(id) or ""
  if words ~= "" then return "missing" end
  return "fewer", 3
end

-- add one: the entry, or nil and why
function Rm.Add(kind, id)
  if kind ~= "item" and kind ~= "spell" then return nil, "Only an item or a spell." end
  if type(id) ~= "number" then return nil, "Only an item or a spell." end
  if kind == "item" and not itemExists(id) then return nil, "No item " .. id .. "." end
  if kind == "spell" and not spellExists(id) then return nil, "No spell " .. id .. "." end
  local list = Rm.List()
  if #list >= MAX then return nil, MAX .. " of " .. MAX .. ": remove one first." end
  local when, at = Rm.Guess(kind, id)
  if find(kind, id, when) then
    -- (taken: the other when, if it can work)
    local other = when == "missing" and "fewer" or "missing"
    if kind == "spell" or find(kind, id, other) or (other == "missing" and select(2, useSpell(id)) == nil) then
      return nil, "Already here with that when."
    end
    when, at = other, other == "fewer" and 3 or nil
  end
  local e = { when = when, at = at, solo = true, pvp = false, dungeon = true, raid = true }
  e[kind] = id
  list[#list + 1] = e
  if kind == "item" and C_Item and type(C_Item.RequestLoadItemDataByID) == "function" then pcall(C_Item.RequestLoadItemDataByID, id) end
  B.Dirty("remind")
  return e
end
function Rm.Remove(e)
  local list = Rm.List()
  for i, x in ipairs(list) do if x == e then table.remove(list, i) break end end
  B.SetNever(Rm.Key(e), Rm.Name(e), false)
  B.Dirty("remind")
end
-- (false and why when the same item already has that when)
function Rm.SetWhen(e, when, at)
  local kind = e.item and "item" or "spell"
  local other = find(kind, e[kind], when)
  if other and other ~= e then return false, "Already here with that when." end
  if e.when ~= when then B.SetNever(Rm.Key(e), Rm.Name(e), false) end
  e.when, e.at = when, when == "fewer" and (at or 3) or nil
  B.Dirty("remind")
  return true
end

----------------------------------------------------------------------------
-- what a reminder says now
----------------------------------------------------------------------------
-- on you: a spell's aura by its name (any rank counts); an item's by its use spell's id, else that spell's name
local function onYou(e, names, ids)
  if e.spell then
    local n = L.SpellName(e.spell, nil)
    return (ids[e.spell] or (n and names[n])) or nil
  end
  local useName, sp = useSpell(e.item)
  if not sp then return nil end
  local n = L.SpellName(sp, nil)
  return ids[sp] or (n and names[n]) or (type(useName) == "string" and names[useName]) or nil
end
-- "shown", its word and colour, and why; or nil and the word the tab shows instead
-- (ctx: the bar's; names, ids, hidden: Camp.Mine()'s)
function Rm.State(e, ctx, names, ids, hidden)
  if B.Never(Rm.Key(e)) then return nil, "Off", C.DIM end
  if not e[ctx.where] then return nil, "", C.DIM end
  if e.when == "fewer" then
    local n = S.Count(e.item)
    if n >= e.at then return nil, "", C.DIM end
    if n == 0 then return "show", "None left", C.BAD, "None in your bags." end
    return "show", n .. " left", C.WARN, n .. " in your bags. You asked for " .. e.at .. "."
  end
  if e.spell and not S.Knows(e.spell) then return nil, "Not known", C.DIM end
  if e.item and not select(2, useSpell(e.item)) then return nil, "Looking it up", C.DIM end
  if A.Fighting() then return nil, "In a fight", C.DIM end
  if hidden then return nil, "Can't tell now", C.DIM end
  local on = onYou(e, names, ids)
  if on then
    local left = type(on) == "table" and on.exp and on.exp - ctx.t or nil
    if left and left > 0 then return nil, string.format("On you %d:%02d", math.floor(left / 60), math.floor(left % 60)), C.GOOD end
    return nil, "On you", C.GOOD
  end
  if e.item and S.Count(e.item) == 0 then return nil, "None left", C.BAD end
  if ctx.town then return nil, "In town", C.DIM end
  return "show", "Missing", C.WARN, "Missing."
end
-- a Missing reminder of this item asked here: the consumables leave that item to it, so no icon shows twice
function Rm.Covers(id)
  local where = A.Consume.Where()
  for _, e in ipairs(Rm.List()) do
    if e.item == id and e.when == "missing" and e[where] and not B.Never(Rm.Key(e)) then return true end
  end
  return false
end

----------------------------------------------------------------------------
-- the menu: the tab's button and the bar's right-click, the same words
----------------------------------------------------------------------------
local function radio(root, text, isOn, set)
  if type(root.CreateRadio) == "function" then return root:CreateRadio(text, isOn, set) end
  return root:CreateCheckbox(text, isOn, set)
end
local function countWord(n) return n == 1 and "None left in bags" or ("Fewer than " .. n .. " in bags") end
function Rm.WhenWord(e)
  if e.when == "missing" then return "Missing" end
  return e.at == 1 and "None left" or ("Fewer than " .. e.at)
end
function Rm.Menu(root, e, after)
  local function done() if after then after() end if A.Window then A.Window.Refresh() end end
  if root.CreateTitle then root:CreateTitle("Show it when") end
  if e.spell or select(2, useSpell(e.item)) then
    radio(root, "It is missing", function() return e.when == "missing" end, A.Safe(function()
      local ok, why = Rm.SetWhen(e, "missing")
      if not ok then A.Say(why) end
      done()
    end, "reminders: when"))
  end
  if e.item then
    for _, n in ipairs(COUNTS) do
      radio(root, countWord(n), function() return e.when == "fewer" and e.at == n end, A.Safe(function()
        local ok, why = Rm.SetWhen(e, "fewer", n)
        if not ok then A.Say(why) end
        done()
      end, "reminders: when"))
    end
  end
  if root.CreateDivider then root:CreateDivider() end
  if root.CreateTitle then root:CreateTitle("Show it in") end
  for _, p in ipairs(places()) do
    local key = p[1]
    root:CreateCheckbox(p[2], function() return e[key] == true end, A.Safe(function()
      e[key] = not (e[key] == true)
      B.Dirty("remind")
      done()
    end, "reminders: show it in"))
  end
  if root.CreateDivider then root:CreateDivider() end
  root:CreateButton("Remove", A.Safe(function() Rm.Remove(e); done() end, "reminders: remove"))
end

----------------------------------------------------------------------------
-- the bar: yours, before the consumables
----------------------------------------------------------------------------
B.Add({ key = "remind", part = "mine", order = 115, groups = { "mine", "remind", "pull", "consume" }, timed = "own",
  window = { "remind", "Reminders..." },
  menu = function(root, rec) if rec.rem then Rm.Menu(root, rec.rem) end end,
  read = function(add, ctx)
    local list = Rm.List()
    if #list == 0 then return end
    local names, ids, hidden = A.Camp.Mine()
    for _, e in ipairs(list) do
      local show, word, col, why = Rm.State(e, ctx, names, ids, hidden)
      if show then
        local rec = add()
        local key = Rm.Key(e)
        rec.key, rec.never, rec.neverName = key, key, Rm.Name(e)
        rec.rem, rec.item = e, e.item
        rec.tex, rec.lit, rec.name, rec.why = Rm.Icon(e), true, Rm.Name(e), why
        if e.when == "fewer" then
          -- (nothing to click: you are out, or low; the tooltip says how many)
          local n = S.Count(e.item)
          rec.word, rec.status, rec.count = n == 0 and "None" or "Low", n == 0 and "bad" or "warn", n
        elseif e.item then
          rec.word, rec.status, rec.count = "Use", "warn", S.Count(e.item)
          B.Click(rec, "item", e.item)
          rec.clickWord = "use it"
        else
          rec.word, rec.status = "Buff", "warn"
          B.Click(rec, "spell", L.SpellName(e.spell, nil), "player")
          rec.clickWord = "cast it"
        end
        -- (at a ready check it joins Before the pull's icons)
        if ctx.pull and A.Settings().pull ~= false then rec.part = "pull" end
      end
    end
  end,
})

----------------------------------------------------------------------------
-- adding: what the cursor holds, or what was typed
----------------------------------------------------------------------------
-- the cursor's item or spell: kind, id (nil: neither)
function Rm.FromCursor()
  if type(GetCursorInfo) ~= "function" then return nil end
  local kind, a, b, c = GetCursorInfo()
  kind, a, b, c = plain(kind), plain(a), plain(b), plain(c)
  if kind == "item" and type(a) == "number" then return "item", a end
  if kind == "spell" then
    if type(c) == "number" then return "spell", c end
    if C_SpellBook and type(C_SpellBook.GetSpellBookItemInfo) == "function" and type(a) == "number" then
      local bank = type(b) == "number" and b or (Enum and Enum.SpellBookSpellBank and (b == "pet" and Enum.SpellBookSpellBank.Pet or Enum.SpellBookSpellBank.Player)) or 0
      local info = call(C_SpellBook.GetSpellBookItemInfo, a, bank)
      local id = type(info) == "table" and plain(info.spellID) or nil
      if type(id) == "number" then return "spell", id end
    end
  end
  return nil
end
-- typed: a link, "item 123", "spell 123", a number, or a name. kind, id; or "both", id (a number that is an item and a
-- spell); or nil and why
function Rm.Parse(text)
  text = type(text) == "string" and text:gsub("^%s+", ""):gsub("%s+$", "") or ""
  if text == "" then return nil, "Type an id or a name." end
  local id = text:match("item:(%d+)")
  if id then return "item", tonumber(id) end
  id = text:match("spell:(%d+)")
  if id then return "spell", tonumber(id) end
  local word, num = text:lower():match("^(%a+)%s+(%d+)$")
  if num and (word == "item" or word == "spell") then return word, tonumber(num) end
  num = tonumber(text)
  if num then
    num = math.floor(num)
    local isItem, isSpell = itemExists(num), spellExists(num)
    if isItem and isSpell then return "both", num end
    if isItem then return "item", num end
    if isSpell then return "spell", num end
    return nil, "No item or spell " .. num .. "."
  end
  -- (a name: an item the client has seen, or a spell)
  if C_Item and type(C_Item.GetItemInfoInstant) == "function" then
    local ok, got = pcall(C_Item.GetItemInfoInstant, text)
    got = ok and plain(got) or nil
    if type(got) == "number" then return "item", got end
  end
  if C_Spell and type(C_Spell.GetSpellInfo) == "function" then
    local info = call(C_Spell.GetSpellInfo, text)
    local sid = type(info) == "table" and plain(info.spellID) or nil
    if type(sid) == "number" then return "spell", sid end
  end
  return nil, "No item or spell called " .. text .. "."
end

----------------------------------------------------------------------------
-- the tab (Window.lua hands its own controls in: kit.button, kit.chip)
----------------------------------------------------------------------------
function Rm.Page(p, kit)
  local slot = CreateFrame("Button", "CuteAurasRemindSlot", p)
  slot:SetSize(30, 30)
  slot:SetPoint("TOPLEFT", 0, 0)
  slot.bg = slot:CreateTexture(nil, "BACKGROUND")
  slot.bg:SetAllPoints()
  slot.bg:SetTexture("Interface\\Buttons\\UI-EmptySlot")
  slot.bg:SetTexCoord(0.15, 0.85, 0.15, 0.85)
  slot.hi = slot:CreateTexture(nil, "HIGHLIGHT")
  slot.hi:SetAllPoints()
  slot.hi:SetColorTexture(1, 1, 1, 0.15)
  slot:RegisterForClicks("AnyUp")
  p.slot = slot
  p.line = L.Label(p, 12, C.INK); p.line:SetPoint("TOPLEFT", 40, -2); p.line:SetWidth(560)
  p.note = L.Label(p, 10, C.DIM); p.note:SetPoint("TOPLEFT", 40, -18); p.note:SetWidth(560)
  p.note:SetText("Shown in your part of the bar, out of a fight. Right-click its icon there, or use its button here, to change it.")
  local HINT = "Drop an item or spell on the slot, or click it to type an id or a name."
  local msgUntil = 0
  local function say(msg)
    p.line:SetText(msg)
    p.line:SetTextColor(C.WARN[1], C.WARN[2], C.WARN[3])
    msgUntil = A.Now() + 6
    A.After(6.1, function() if p.Sync then p:Sync() end end, "reminders: a message's end")
  end
  local function added(e, why)
    if not e then say(why) return end
    p:Sync()
  end
  local function whichOne(id)
    if not (type(MenuUtil) == "table" and type(MenuUtil.CreateContextMenu) == "function") then added(Rm.Add("item", id)) return end
    MenuUtil.CreateContextMenu(slot, function(_, root)
      if root.CreateTitle then root:CreateTitle("Which one?") end
      root:CreateButton("Item: " .. L.ItemName(id, "Item " .. id), A.Safe(function() added(Rm.Add("item", id)) end, "reminders: which one"))
      root:CreateButton("Spell: " .. L.SpellName(id, "Spell " .. id), A.Safe(function() added(Rm.Add("spell", id)) end, "reminders: which one"))
    end)
  end
  function Rm.Typed(text)
    local kind, id = Rm.Parse(text)
    if not kind then say(id) return end
    if kind == "both" then whichOne(id) return end
    added(Rm.Add(kind, id))
  end
  if StaticPopupDialogs then
    local function box(d) return (d.GetEditBox and d:GetEditBox()) or d.editBox or d.EditBox end
    StaticPopupDialogs.CUTEAURAS_REMIND = {
      text = "Type an item's or spell's id or name, or shift-click one.\n\"item 13444\" or \"spell 25780\" picks which.",
      button1 = ADD or "Add", button2 = CANCEL or "Cancel", hasEditBox = true, editBoxWidth = 260, maxLetters = 120,
      timeout = 0, whileDead = true, hideOnEscape = true,
      OnShow = function(d) local b = box(d); Rm.box = b; if b then b:SetText(""); b:SetFocus() end end,
      OnAccept = A.Safe(function(d) local b = box(d); if b then Rm.Typed(b:GetText()) end end, "reminders: typed"),
      OnHide = function() Rm.box = nil end,
      EditBoxOnEnterPressed = A.Safe(function(b)
        Rm.Typed(b:GetText())
        if type(StaticPopup_Hide) == "function" then StaticPopup_Hide("CUTEAURAS_REMIND") end
      end, "reminders: typed"),
      EditBoxOnEscapePressed = function() if type(StaticPopup_Hide) == "function" then StaticPopup_Hide("CUTEAURAS_REMIND") end end,
    }
    -- (a shift-click while our box has the focus: the link goes into it, as the macro window takes one)
    local function linked(link)
      local b = Rm.box
      if b and type(link) == "string" and b.HasFocus and b:HasFocus() then b:SetText(link) end
    end
    if type(hooksecurefunc) == "function" then
      if type(ChatFrameUtil) == "table" and type(ChatFrameUtil.InsertLink) == "function" then pcall(hooksecurefunc, ChatFrameUtil, "InsertLink", linked)
      elseif type(ChatEdit_InsertLink) == "function" then pcall(hooksecurefunc, "ChatEdit_InsertLink", linked) end
    end
  end
  local function drop()
    local kind, id = Rm.FromCursor()
    if type(ClearCursor) == "function" then ClearCursor() end
    if not kind then say("Only an item or a spell.") return end
    added(Rm.Add(kind, id))
  end
  slot:SetScript("OnReceiveDrag", A.Safe(drop, "reminders: a drop"))
  slot:SetScript("OnClick", A.Safe(function()
    if type(GetCursorInfo) == "function" and plain((GetCursorInfo())) ~= nil then drop() return end
    if type(StaticPopup_Show) == "function" then StaticPopup_Show("CUTEAURAS_REMIND") end
  end, "reminders: the slot"))
  slot:SetScript("OnEnter", function(self)
    if not GameTooltip then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText("Add a reminder", C.WHITE[1], C.WHITE[2], C.WHITE[3])
    GameTooltip:AddLine("Drop an item or spell here.", C.INK[1], C.INK[2], C.INK[3], true)
    GameTooltip:AddLine("Click: type an id or a name.", C.INK[1], C.INK[2], C.INK[3], true)
    GameTooltip:Show()
  end)
  slot:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)

  p.rows = {}
  local function row(i)
    local r = p.rows[i]
    if r then return r end
    r = CreateFrame("Frame", nil, p)
    r:SetSize(600, 30)
    r:SetPoint("TOPLEFT", p, "TOPLEFT", 0, -44 - (i - 1) * 34)
    r.icon = L.Icon(nil, r, false, false, 24); r.icon:SetPoint("LEFT", 0, 0); r.icon:EnableMouse(false)
    r.name = L.Label(r, 12, C.WHITE); r.name:SetPoint("TOPLEFT", r.icon, "TOPRIGHT", 8, 0); r.name:SetWidth(220)
    r.sub = L.Label(r, 10, C.DIM); r.sub:SetPoint("TOPLEFT", r.name, "BOTTOMLEFT", 0, -2); r.sub:SetWidth(220)
    r.state = L.Label(r, 11, C.INK); r.state:SetPoint("LEFT", r, "LEFT", 262, 0); r.state:SetWidth(90)
    r.when = kit.button(r, 356, -4, "", function()
      if type(MenuUtil) == "table" and type(MenuUtil.CreateContextMenu) == "function" then
        MenuUtil.CreateContextMenu(r.when, function(_, root) Rm.Menu(root, r.e) end)
      end
    end, 150)
    r.never = kit.chip(r, 514, "Off", "")
    r.never:SetScript("OnClick", A.Safe(function()
      local key = Rm.Key(r.e)
      if B.SetNever(key, Rm.Name(r.e), not B.Never(key)) == false then
        A.Say(B.NEVER_MAX .. " hidden for good already. Settings, Show them all, makes room.")
      end
      B.Dirty("remind"); p:Sync()
    end, "reminders: off"))
    p.rows[i] = r
    return r
  end
  local ctx = {}
  function p:Sync()
    if A.Now() >= msgUntil then
      self.line:SetText(HINT)
      self.line:SetTextColor(C.INK[1], C.INK[2], C.INK[3])
    end
    local list = Rm.List()
    ctx.where, ctx.t, ctx.town = A.Consume.Where(), A.Now(), A.Yes(IsResting)
    local names, ids, hidden = A.Camp.Mine()
    for _, r in ipairs(self.rows) do r:Hide() end
    for i, e in ipairs(list) do
      local r = row(i)
      r.e = e
      local off = B.Never(Rm.Key(e))
      L.Art(r.icon.icon, Rm.Icon(e))
      r.icon.icon:SetDesaturated(off)
      r.name:SetText(Rm.Name(e))
      local inWords = {}
      for _, pl in ipairs(places()) do if e[pl[1]] then inWords[#inWords + 1] = pl[2] end end
      local where = #inWords == 0 and "Nowhere." or #inWords == #places() and "Everywhere." or ("In " .. table.concat(inWords, ", ") .. ".")
      r.sub:SetText(where .. (e.item and (" " .. S.Count(e.item) .. " in your bags") or ""))
      local _, word, col = Rm.State(e, ctx, names, ids, hidden)
      r.state:SetText(word or "")
      col = col or C.INK
      r.state:SetTextColor(col[1], col[2], col[3])
      r.when.text:SetText(Rm.WhenWord(e))
      r.never:Paint(off)
      r.never.tip = off and "It never shows on the bar. Click to show it again." or "Click: it stops showing on the bar. Its row stays here."
      r:Show()
    end
  end
end

-- /cauras diag: how many reminders, how many show now, what the cursor last held
function Rm.DiagLine()
  local list = Rm.List()
  local shown = 0
  for _, part in ipairs({ "mine", "pull" }) do
    for _, rec in ipairs(B.Shown(part) or {}) do if rec.rem then shown = shown + 1 end end
  end
  local kinds = { missing = 0, fewer = 0 }
  for _, e in ipairs(list) do kinds[e.when] = kinds[e.when] + 1 end
  return string.format("Reminders: %d (missing %d, fewer %d); on the bar %d", #list, kinds.missing, kinds.fewer, shown)
end

function Rm:Init()
  for _, ev in ipairs({ "BAG_UPDATE_DELAYED", "SPELLS_CHANGED", "PLAYER_UPDATE_RESTING" }) do
    A.On(ev, function() B.Dirty("remind") end, "reminders")
  end
  A.OnUnit("UNIT_AURA", { "player" }, function() B.Dirty("remind") end, "reminders: your auras")
end
