-- SPDX-License-Identifier: GPL-3.0-or-later
-- Trinkets (the owner, 2026-12-09: "all trinkets and then split on biome vs specific monsters"): every trinket you
-- wear or carry, in three groups: biome pieces (Gear.lua's), pieces against a kind of creature (their own Equip or Use
-- line names a creature type: "against Undead", "to Demons"), and the rest (on use, or passive).
-- The creature types are the client's own (C_CreatureInfo), in your language; none is listed here.
-- On the bar, in the gear part: a carried trinket against your target's kind, to swap in (a click, out of a fight:
-- the game swaps no trinket in one); and the trinket it replaced back on once your target is another kind. The kind
-- stays the last enemy's you targeted: no target, or a friend, changes nothing. Biome pieces stay Gear.lua's: this
-- file never moves one, and never takes the slot of one that works where you stand. Swap for me does not do these:
-- a target changes too often, and a trinket put on waits 30 s.
-- A piece's "Show it in" and Never are the biome pieces' own (G.ShowsIn, "gear:<id>"), so the bar's right-click, the
-- Biome gear tab and this tab agree.
local _, A = ...
local T = A.Part("Trinkets", { pieces = {} })
local B, S, L, G = A.Bar, A.Spells, A.Look, A.Gear
local C = L.C
local plain, call = A.Plain, A.Call
local SLOTS = { 13, 14 }

----------------------------------------------------------------------------
-- the creature types, from the client
----------------------------------------------------------------------------
local types
function T.Types()
  if types then return types end
  local out = {}
  local CI = C_CreatureInfo
  if CI and type(CI.GetCreatureTypeIDs) == "function" and type(CI.GetCreatureTypeInfo) == "function" then
    local ids = plain(call(CI.GetCreatureTypeIDs))
    for _, id in ipairs(type(ids) == "table" and ids or {}) do
      local info = call(CI.GetCreatureTypeInfo, id)
      local name = type(info) == "table" and plain(info.name) or nil
      -- (one word only: "Not specified", "Non-combat Pet" and "Gas Cloud" are on no trinket)
      if type(name) == "string" and name:find("^%a+$") then out[#out + 1] = name end
    end
  end
  -- (nothing while the client has none yet: asked again; kept once it answers)
  if #out > 0 then types = out end
  return out
end
local function escape(s) return (s:gsub("%p", "%%%0")) end
-- the creature types an item's own lines name: its lines with a "Word: " before them (Equip, Use, Chance on hit), a
-- set's and the flavour text aside. A whole word, its plural too ("Demons", "Beasts"). nil, true: no data yet
local typeOf = {}
local function readTypes(id, bag, slot, inv)
  local TI = C_TooltipInfo
  if not TI then return nil end
  local ok, data
  if inv and type(TI.GetInventoryItem) == "function" then ok, data = pcall(TI.GetInventoryItem, "player", inv)
  elseif bag and type(TI.GetBagItem) == "function" then ok, data = pcall(TI.GetBagItem, bag, slot)
  elseif type(TI.GetItemByID) == "function" then ok, data = pcall(TI.GetItemByID, id) end
  local lines = ok and type(data) == "table" and data.lines or nil
  if type(lines) ~= "table" or #lines < 2 then return nil, true end
  local all = T.Types()
  if #all == 0 then return nil, true end
  local LT = Enum and Enum.TooltipDataLineType or {}
  local set, out = {}, {}
  for i, l in ipairs(lines) do
    local t, ty = plain(l.leftText), plain(l.type)
    local flavour = ty ~= nil and LT.FlavorText ~= nil and ty == LT.FlavorText
    if i > 1 and type(t) == "string" and not flavour and t:find("^%a[%a ]*: ") and not t:find("^%(?%d*%)? ?Set: ") then
      local body = " " .. t:gsub("^[^:]+: ", "") .. " "
      for _, name in ipairs(all) do
        local e = escape(name)
        if body:find("%A" .. e .. "%A") or body:find("%A" .. e .. "s%A") then set[name] = true end
      end
    end
  end
  for name in pairs(set) do out[#out + 1] = name end
  table.sort(out)
  return out
end
function T.TypesOf(id, bag, slot, inv)
  local v = typeOf[id]
  if v ~= nil then return v or nil end
  local out, soon = readTypes(id, bag, slot, inv)
  if soon then return nil end
  typeOf[id] = (out and #out > 0) and out or false
  return typeOf[id] or nil
end
function T.Forget() for k in pairs(typeOf) do typeOf[k] = nil end end

----------------------------------------------------------------------------
-- your trinkets
----------------------------------------------------------------------------
local function equipLoc(id)
  local _, _, _, loc = call(C_Item.GetItemInfoInstant, id)
  return plain(loc)
end
local function useSpell(id)
  if not (C_Item and type(C_Item.GetItemSpell) == "function") then return false end
  local ok, _, sp = pcall(C_Item.GetItemSpell, id)
  return ok and type(plain(sp)) == "number"
end
local function worn(inv) return plain(call(GetInventoryItemID, "player", inv)) end
local pool = {}
-- every trinket worn or carried: { id, where, inv, bag, slot, biomes, types, group, use, cdLeft, usable, unbound }
function T.Scan()
  local list = T.pieces
  for i = #list, 1, -1 do list[i] = nil end
  local n = 0
  local function addPiece(id, where, bag, slot, inv)
    n = n + 1
    local p = pool[n]
    if not p then p = {}; pool[n] = p end
    p.id, p.where, p.bag, p.slot, p.inv = id, where, bag, slot, inv
    p.biomes = G.BiomesOf(id, bag, slot, inv)
    p.types = T.TypesOf(id, bag, slot, inv)
    p.group = p.biomes and "biome" or p.types and "type" or "other"
    p.use = useSpell(id)
    local st, du
    if inv then st, du = call(GetInventoryItemCooldown, "player", inv)
    elseif C_Container and C_Container.GetContainerItemCooldown then st, du = call(C_Container.GetContainerItemCooldown, bag, slot) end
    st, du = plain(st) or 0, plain(du) or 0
    p.cdLeft = (type(st) == "number" and type(du) == "number" and du > 1.5) and math.max(0, st + du - A.Now()) or 0
    p.usable = where == "worn" or S.Usable(id, bag, slot, true)
    local bound
    if where == "bag" and type(C_Item.IsBound) == "function" and ItemLocation and type(ItemLocation.CreateFromBagAndSlot) == "function" then
      local okL, loc = pcall(ItemLocation.CreateFromBagAndSlot, ItemLocation, bag, slot)
      if okL and loc then bound = plain(call(C_Item.IsBound, loc)) end
    end
    p.unbound = bound == false
    list[#list + 1] = p
  end
  for _, inv in ipairs(SLOTS) do
    local id = worn(inv)
    if type(id) == "number" then addPiece(id, "worn", nil, nil, inv) end
  end
  for id, e in pairs(B.Bags()) do
    if type(id) == "number" and equipLoc(id) == "INVTYPE_TRINKET" then addPiece(id, "bag", e.bag, e.slot) end
  end
  return list
end
local function has(list, v)
  for _, x in ipairs(list or {}) do if x == v then return true end end
  return false
end
T.Has = has

----------------------------------------------------------------------------
-- your target's kind: the last enemy creature you targeted out of a fight (kept past no target; let go in a new zone)
----------------------------------------------------------------------------
local function homeDB()
  local c = A.Char()
  if type(c.trinketHome) ~= "table" then c.trinketHome = {} end
  return c.trinketHome
end
function T.Kind() return T.kind end
local function targetChanged()
  if A.Fighting() then return end
  if not A.Yes(UnitExists, "target") or not A.Yes(UnitCanAttack, "player", "target") then return end
  if A.Yes(UnitIsPlayer, "target") or A.Yes(UnitIsDead, "target") then return end
  local kind = plain(call(UnitCreatureType, "target"))
  if type(kind) ~= "string" or kind == "" or kind == T.kind then return end
  T.kind = kind
  B.Dirty("trinket")
end

----------------------------------------------------------------------------
-- the bar
----------------------------------------------------------------------------
B.Add({ key = "trinket", part = "gear", order = 410, groups = { "trinket", "gear" },
  read = function(add, ctx)
    if G.Settings().on == false or A.Settings().trinkets == false then return end
    local kind = T.kind
    if not kind then return end
    local pieces = T.Scan()
    local ctxKey = G.Context()
    local here = G.Here()
    local wornBy, fits = {}, false
    for _, p in ipairs(pieces) do
      if p.where == "worn" then
        wornBy[p.inv] = p
        if has(p.types, kind) then fits = true end
      end
    end
    local home, bags = homeDB(), B.Bags()
    local swapped -- (the slot an "in" takes: never a "back" for it as well)
    -- in: one carried trinket against this kind, while none worn is; never over one already against it, nor over a
    -- biome piece that works here
    if not fits then
      local best
      for _, p in ipairs(pieces) do
        if p.where == "bag" and p.group == "type" and has(p.types, kind) and p.usable and not p.unbound and G.ShowsIn(p.id, ctxKey) then
          if not best or p.id < best.id then best = p end
        end
      end
      -- (the slot: a worn trinket against another kind goes first, else the second slot, else the first)
      local target
      for _, inv in ipairs({ 14, 13 }) do
        local w = wornBy[inv]
        if not target and w and w.group == "type" then target = inv end
      end
      for _, inv in ipairs({ 14, 13 }) do
        local w = wornBy[inv]
        local keep = w and w.biomes and G.Keeps(w, here)
        if not target and not keep then target = inv end
      end
      if best and target then
        swapped = target
        local rec = add()
        rec.key = "trinket:in:" .. target
        rec.never, rec.neverName = "gear:" .. best.id, L.ItemName(best.id, "this trinket")
        rec.item, rec.tInv, rec.tId, rec.tOld = best.id, target, best.id, wornBy[target] and wornBy[target].id or nil
        rec.tex, rec.lit, rec.word = L.ItemIcon(best.id, 134400), true, "Swap"
        B.Click(rec, "macro", "/equipslot " .. target .. " item:" .. best.id)
        rec.name = L.ItemName(best.id, "Trinket")
        rec.why = "Your target is " .. kind .. "."
        rec.clickWord = "put it on"
      end
    end
    -- back: a worn trinket against another kind, with the one it replaced in your bags
    for _, inv in ipairs(SLOTS) do
      local w = wornBy[inv]
      local was = home[inv]
      if inv ~= swapped and w and w.group == "type" and not has(w.types, kind) and was and bags[was] and G.ShowsIn(w.id, ctxKey) then
        local rec = add()
        rec.key = "trinket:back:" .. inv
        rec.never, rec.neverName = "gear:" .. w.id, L.ItemName(w.id, "this trinket")
        rec.item, rec.tInv, rec.tId, rec.tBack = w.id, inv, was, true
        rec.tex, rec.lit, rec.word = L.ItemIcon(was, 134400), true, "Swap"
        B.Click(rec, "macro", "/equipslot " .. inv .. " item:" .. was)
        rec.name = L.ItemName(was, "Your trinket") .. " back on"
        rec.why = "Your target is " .. kind .. ", not " .. table.concat(w.types, " or ") .. "."
        rec.clickWord = "swap back"
      end
    end
  end,
  -- (a swap clicked: what it replaced is the one to go back to, unless that was a trinket against a kind itself)
  used = function(rec)
    local home = homeDB()
    if rec.tBack then home[rec.tInv] = nil
    elseif rec.tOld and not T.TypesOf(rec.tOld) then home[rec.tInv] = rec.tOld end
    A.After(0.8, function() B.Dirty("trinket") end, "trinkets: after a swap")
  end,
  tip = function(tt, rec)
    local p
    for _, x in ipairs(T.pieces) do if x.id == rec.tId then p = x end end
    if p and p.types then tt:AddLine("Against " .. table.concat(p.types, ", ") .. ".", C.DIM[1], C.DIM[2], C.DIM[3], true) end
    if p and p.use then tt:AddLine("An on-use trinket waits 30 s after it is put on.", C.DIM[1], C.DIM[2], C.DIM[3], true) end
  end,
  window = { "trinkets", "Trinkets..." },
  menu = function(root, rec)
    local id = rec.item
    if not id then return end
    if root.CreateTitle then root:CreateTitle("Show it in") end
    for _, c in ipairs(G.CONTEXTS) do
      local key = c[1]
      root:CreateCheckbox(c[2], function() return G.ShowsIn(id, key) end,
        A.Safe(function() G.SetShow(id, key, not G.ShowsIn(id, key)); B.Dirty("trinket") end, "trinkets: show it in"))
    end
  end,
})

----------------------------------------------------------------------------
-- the tab (Window.lua hands its own controls in: kit.chip, kit.CTX)
----------------------------------------------------------------------------
local GROUPS = { { "biome", "Biome" }, { "type", "Against a kind of creature" }, { "other", "On use and passive" } }
local MAX_ROWS = 9
local function cooldown(cd) return string.format("Cooldown %d:%02d", math.floor(cd / 60), math.floor(cd % 60)) end
function T.Page(p, kit)
  local CTX = kit.CTX
  p.here = L.Label(p, 12, C.INK); p.here:SetPoint("TOPLEFT", 0, -2); p.here:SetWidth(600)
  p.note = L.Label(p, 10, C.DIM); p.note:SetPoint("TOPLEFT", 0, -20); p.note:SetWidth(600)
  p.note:SetText("A trinket against your target's kind is offered on the bar, out of a fight. Biome trinkets follow the Biome gear tab.")
  p.empty = L.Label(p, 12, C.DIM); p.empty:SetPoint("TOPLEFT", 0, -52); p.empty:SetWidth(600)
  p.empty:SetText("No trinkets worn or in your bags.")
  p.more = L.Label(p, 11, C.DIM); p.more:SetPoint("TOPLEFT", 0, -428); p.more:SetWidth(600)
  p.heads, p.rows = {}, {}
  local order = {}
  local function row(i)
    local r = p.rows[i]
    if r then return r end
    r = CreateFrame("Frame", nil, p)
    r:SetSize(600, 30)
    r.icon = L.Icon(nil, r, false, false, 24); r.icon:SetPoint("LEFT", 0, 0); r.icon:EnableMouse(false)
    r.name = L.Label(r, 12, C.WHITE); r.name:SetPoint("TOPLEFT", r.icon, "TOPRIGHT", 8, 0); r.name:SetWidth(220)
    r.sub = L.Label(r, 10, C.DIM); r.sub:SetPoint("TOPLEFT", r.name, "BOTTOMLEFT", 0, -2); r.sub:SetWidth(220)
    r.state = L.Label(r, 11, C.INK); r.state:SetPoint("LEFT", r, "LEFT", 262, 0); r.state:SetWidth(90)
    r.ctx = {}
    for j, c in ipairs(CTX) do
      local b = kit.chip(r, 356 + (j - 1) * 50, c[2], "")
      b.key = c[1]
      b:SetScript("OnClick", A.Safe(function(btn)
        local id = r.id
        if G.Never(id) then return end
        G.SetShow(id, btn.key, not G.ShowsIn(id, btn.key)); B.Dirty("trinket"); p:Sync()
      end, "trinkets: show it in"))
      r.ctx[j] = b
    end
    r.never = kit.chip(r, 356 + 4 * 50, "Never", "")
    r.never:SetScript("OnClick", A.Safe(function()
      local id = r.id
      if G.SetNever(id, not G.Never(id)) == false then
        A.Say(B.NEVER_MAX .. " hidden for good already. Settings, Show them all, makes room.")
      end
      B.Dirty("trinket"); p:Sync()
    end, "trinkets: never"))
    p.rows[i] = r
    return r
  end
  function p:Sync()
    local kind, here = T.kind, G.Here()
    self.here:SetText(kind and ("Your target's kind: |cffffffff" .. kind .. "|r") or "Target an enemy: its kind shows here.")
    for i = #order, 1, -1 do order[i] = nil end
    for _, piece in ipairs(T.Scan()) do order[#order + 1] = piece end
    local rank = { biome = 1, type = 2, other = 3 }
    table.sort(order, function(a, b)
      if rank[a.group] ~= rank[b.group] then return rank[a.group] < rank[b.group] end
      if (a.where == "worn") ~= (b.where == "worn") then return a.where == "worn" end
      return a.id < b.id
    end)
    self.empty:SetShown(#order == 0)
    self.more:SetText(#order > MAX_ROWS and ("And " .. (#order - MAX_ROWS) .. " more, not shown here.") or "")
    for _, r in ipairs(self.rows) do r:Hide() end
    for _, h in pairs(self.heads) do h:Hide() end
    local y, last = -46, nil
    for i, piece in ipairs(order) do
      if i > MAX_ROWS then break end
      if piece.group ~= last then
        last = piece.group
        local h = self.heads[last]
        if not h then
          h = L.Label(self, 11, C.PINK)
          self.heads[last] = h
          for _, g in ipairs(GROUPS) do if g[1] == last then h:SetText(g[2]) end end
        end
        h:ClearAllPoints(); h:SetPoint("TOPLEFT", self, "TOPLEFT", 0, y)
        h:Show()
        y = y - 18
      end
      local r = row(i)
      r.id = piece.id
      r:ClearAllPoints(); r:SetPoint("TOPLEFT", self, "TOPLEFT", 0, y)
      y = y - 34
      L.Art(r.icon.icon, L.ItemIcon(piece.id, 134400))
      r.name:SetText(L.ItemName(piece.id, "Item " .. piece.id))
      local where = piece.where == "worn" and "Worn" or "In your bags"
      if piece.group == "biome" then r.sub:SetText(where .. ", " .. G.ColoredList(piece.biomes))
      elseif piece.group == "type" then r.sub:SetText(where .. ", against " .. table.concat(piece.types, ", "))
      else r.sub:SetText(where .. (piece.use and ", on use" or ", passive")) end
      local function state(t, c) r.state:SetText(t); r.state:SetTextColor(c[1], c[2], c[3]) end
      local fitsHere = false
      for _, k in ipairs(piece.biomes or {}) do if here[k] then fitsHere = true end end
      if piece.where == "bag" and not piece.usable then state("Can't wear", C.DIM)
      elseif piece.where == "bag" and piece.unbound and piece.group == "type" then state("Not bound", C.DIM)
      elseif (piece.cdLeft or 0) > 0 then state(cooldown(piece.cdLeft), C.WARN)
      elseif piece.group == "type" and kind and has(piece.types, kind) then state("Fits your target", C.GOOD)
      elseif piece.group == "biome" and fitsHere then state("Works here", C.GOOD)
      elseif piece.use then state("Ready", C.INK)
      else state("", C.INK) end
      -- (the bar offers biome and creature pieces only: the rest have nothing to show or hide)
      local offered = piece.group ~= "other"
      local never = offered and G.Never(piece.id)
      for j, b in ipairs(r.ctx) do
        b:SetShown(offered)
        if offered then
          local on = not never and G.ShowsIn(piece.id, b.key)
          b:Paint(on, never)
          b.tip = never and "Never is on for this trinket: click Never to choose again."
            or on and ("Its swaps show on the bar in " .. CTX[j][3] .. ". Click: not there.")
            or ("Click: show its swaps on the bar in " .. CTX[j][3] .. ".")
        end
      end
      r.never:SetShown(offered)
      if offered then
        r.never:Paint(never)
        r.never.tip = never and "Its swaps never show on the bar. Click to show them again."
          or "Click: its swaps never show on the bar, wherever you are."
      end
      r:Show()
    end
  end
end

-- /cauras diag: how many trinkets in each group, the target's kind, how many creature types the client named
function T.DiagLine()
  local n = { biome = 0, type = 0, other = 0 }
  for _, p in ipairs(T.Scan()) do n[p.group] = n[p.group] + 1 end
  return string.format("Trinkets: biome %d, against a kind %d, other %d; target's kind %s; creature types known %d; bar icons %d",
    n.biome, n.type, n.other, T.kind or "none", #T.Types(), (function()
      local k = 0
      for _, rec in ipairs(B.Shown("gear") or {}) do if rec.p and rec.p.key == "trinket" then k = k + 1 end end
      return k
    end)())
end

function T:Init()
  A.On("PLAYER_TARGET_CHANGED", targetChanged, "trinkets: your target")
  A.On("PLAYER_REGEN_ENABLED", function() A.After(1.2, targetChanged, "trinkets: after a fight") end, "trinkets: after a fight")
  A.On("ZONE_CHANGED_NEW_AREA", function() T.kind = nil; B.Dirty("trinket") end, "trinkets: a new zone")
  for _, ev in ipairs({ "PLAYER_EQUIPMENT_CHANGED", "BAG_UPDATE_DELAYED" }) do
    A.On(ev, function() B.Dirty("trinket") end, "trinkets")
  end
  A.On("GET_ITEM_INFO_RECEIVED", function() T.Forget(); B.Dirty("trinket") end, "trinkets: an item's data")
end
