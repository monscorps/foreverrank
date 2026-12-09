-- SPDX-License-Identifier: GPL-3.0-or-later
-- Strip: the overlay in a fight. Newest cast on top: the spell's icon and name, how long it took, when in the pull.
-- The icon and name of an enemy's cast are secrets: they are handed to the row's texture and text and never read.
-- Above the casts, for a mob met before: what it does next ("in 6 s"), from what was learned.
local _, K = ...
local S = K.Part("Strip", { list = {}, rows = {} })
local WIDTH, ROW, HEAD, CASTS, PREDS = 250, 22, 18, 8, 3
local QUESTION = "Interface\\Icons\\INV_Misc_QuestionMark"
local COLOR = { cast = { 1, 0.82, 0 }, channel = { 0.31, 0.82, 0.77 }, instant = { 0.7, 0.7, 0.7 }, pred = { 1, 0.6, 0.84 } }

local function has(v) return K.IsSecret(v) or v ~= nil end
local function text(parent, size, justify)
  local t = parent:CreateFontString(nil, "OVERLAY")
  if GameFontHighlightSmall then t:SetFontObject(GameFontHighlightSmall) end
  local font = GameFontNormal and GameFontNormal.GetFont and GameFontNormal:GetFont() or "Fonts\\FRIZQT__.TTF"
  t:SetFont(font, size, "OUTLINE")
  t:SetJustifyH(justify or "LEFT")
  t:SetWordWrap(false)
  return t
end

local function build()
  local f = CreateFrame("Frame", "CuteCombatStrip", UIParent)
  S.frame = f
  f:SetSize(WIDTH, HEAD + ROW)
  f:SetFrameStrata("MEDIUM")
  f:SetClampedToScreen(true)
  f:SetMovable(true)
  f:EnableMouse(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", function(self) if not K.Settings().locked then self:StartMoving() end end)
  f:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local point, _, _, x, y = self:GetPoint(1)
    K.Settings().pos = { point, x, y }
  end)
  f:SetScript("OnMouseUp", function(_, button)
    if button == "RightButton" or (S.over and K.Window) then K.Window.Open(S.overKey) end
  end)
  f.back = f:CreateTexture(nil, "BACKGROUND")
  f.back:SetAllPoints()
  f.back:SetColorTexture(0, 0, 0, 0.45)
  f.title = text(f, 11)
  f.title:SetPoint("TOPLEFT", 4, -3)
  f.title:SetWidth(WIDTH - 50)
  f.title:SetTextColor(1, 0.6, 0.84)
  f.clock = text(f, 11, "RIGHT")
  f.clock:SetPoint("TOPRIGHT", -4, -3)
  for i = 1, CASTS + PREDS do
    local r = CreateFrame("Frame", nil, f)
    r:SetSize(WIDTH, ROW)
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(ROW - 4, ROW - 4)
    r.icon:SetPoint("LEFT", 2, 0)
    r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    r.name = text(r, 11)
    r.name:SetPoint("LEFT", r.icon, "RIGHT", 4, 2)
    r.name:SetWidth(WIDTH - ROW - 86)
    r.when = text(r, 10, "RIGHT")
    r.when:SetPoint("RIGHT", -4, 2)
    r.when:SetWidth(78)
    r.bar = r:CreateTexture(nil, "ARTWORK")
    r.bar:SetHeight(2)
    r.bar:SetPoint("BOTTOMLEFT", ROW + 2, 1)
    r.bar:SetWidth(WIDTH - ROW - 6)
    S.rows[i] = r
  end
  local acc = 0
  f:SetScript("OnUpdate", K.Safe(function(_, dt)
    acc = acc + (dt or 0)
    if acc < 0.1 then return end
    acc = 0
    S.Paint()
  end, "strip"))
  S.Place()
end

function S.Place()
  local f, s = S.frame, K.Settings()
  if not f then return end
  f:ClearAllPoints()
  local p = s.pos
  if type(p) == "table" and type(p[1]) == "string" then f:SetPoint(p[1], UIParent, p[1], p[2] or 0, p[3] or 0)
  else f:SetPoint("LEFT", UIParent, "LEFT", 40, 60) end
  f:SetScale(s.scale or 1)
end

-- a cast began (or an instant happened): its row. The name and icon come from the unit's cast bar, else from the
-- spell (both may be secrets; C_Spell takes a secret spell from an addon)
function S.Cast(rec, unit, spellID)
  if not S.frame then return end
  local e
  for _, x in ipairs(S.list) do if x.rec == rec then e = x end end
  if not e then
    e = { rec = rec }
    table.insert(S.list, 1, e)
    while #S.list > CASTS do table.remove(S.list) end
  end
  local name, tex, ok
  local info = rec.kind == "cast" and UnitCastingInfo or rec.kind == "channel" and UnitChannelInfo or nil
  if type(info) == "function" then
    local a, _, c
    ok, a, _, c = pcall(info, unit)
    if ok then name, tex = a, c end
  end
  if not has(name) and C_Spell and has(spellID) then
    local a
    ok, a = pcall(C_Spell.GetSpellName, spellID)
    if ok then name = a end
  end
  if not has(tex) and C_Spell and has(spellID) then
    local a
    ok, a = pcall(C_Spell.GetSpellTexture, spellID)
    if ok then tex = a end
  end
  e.name, e.tex = name, tex
  e.dirty = true
  S.Refresh()
end
function S.Close(rec)
  for _, x in ipairs(S.list) do if x.rec == rec then x.dirty = true end end
end

function S.Start()
  for i = #S.list, 1, -1 do S.list[i] = nil end
  S.over, S.overKey, S.hideAt = nil, nil, nil
  S.Refresh()
end
-- the fight is over: the strip says what was learned and stays a while; a click opens the card
function S.Done(last)
  local res = last and last.res
  S.over = true
  S.overKey = res and res.keys[1] or nil
  local m = S.overKey and K.DB().mobs[S.overKey]
  S.overText = m and (m.name .. ": " .. #m.abil .. (#m.abil == 1 and " ability" or " abilities") .. ". Click for the card") or "Fight over"
  S.hideAt = K.Now() + 12
  S.Refresh()
end

function S.Refresh()
  local f, s = S.frame, K.Settings()
  if not f then return end
  local fighting = K.Fight.cur ~= nil
  local lingering = S.hideAt and K.Now() < S.hideAt
  local show = s.strip and (fighting or lingering or not s.locked)
  f:SetShown(show and true or false)
  f:EnableMouse(not s.locked or S.over and true or false)
  if show then S.Paint() end
end

local function paintRow(r, y)
  r:ClearAllPoints()
  r:SetPoint("TOPLEFT", S.frame, "TOPLEFT", 0, -y)
  r:Show()
end
function S.Paint()
  local f = S.frame
  if not f or not f:IsShown() then return end
  local cur, now = K.Fight.cur, K.Now()
  if S.hideAt and now >= S.hideAt and not cur then
    S.hideAt = nil
    S.Refresh()
    if not f:IsShown() then return end
  end
  local m = cur and K.Fight.Known() or nil
  if cur then
    f.title:SetText(cur.encounter and cur.encounter.name or (m and m.name) or "New: learning")
    f.clock:SetText(K.Clock(now - cur.start))
  elseif S.over then
    f.title:SetText(S.overText or "")
    f.clock:SetText("")
  else
    f.title:SetText(K.Settings().locked and "" or "Cute Combat: drag me, then /ccombat lock")
    f.clock:SetText("")
  end
  local y, used = HEAD, 0
  -- what comes next, for a mob met before
  if cur and m and K.Settings().predict then
    local t = now - cur.start
    for i, p in ipairs(K.Learn.Predict(m, cur.state, t)) do
      if i > PREDS then break end
      used = used + 1
      local r = S.rows[used]
      local a = p.a
      r.icon:SetTexture(a.id and C_Spell and K.Ask(C_Spell.GetSpellTexture, a.id) or QUESTION)
      r.name:SetText((a.id and C_Spell and K.Ask(C_Spell.GetSpellName, a.id)) or K.Learn.Label(a))
      local left = p.eta - t
      r.when:SetText(left <= 0.5 and "now" or ("in " .. K.Secs(left) .. " s"))
      local c = COLOR.pred
      r.name:SetTextColor(c[1], c[2], c[3])
      r.bar:SetColorTexture(c[1], c[2], c[3], 0.9)
      r.bar:SetWidth(math.max(1, (WIDTH - ROW - 6) * math.max(0, math.min(1, 1 - left / 30))))
      r.entry = nil
      paintRow(r, y)
      y = y + ROW
    end
  end
  for _, e in ipairs(S.list) do
    used = used + 1
    local r = S.rows[used]
    if not r then break end
    local rec = e.rec
    if r.entry ~= e or e.dirty then
      r.entry, e.dirty = e, nil
      -- (secrets go straight to the widgets; a failed call leaves the question mark and the kind's word)
      if not (has(e.tex) and pcall(r.icon.SetTexture, r.icon, e.tex)) then r.icon:SetTexture(QUESTION) end
      if not (has(e.name) and pcall(r.name.SetText, r.name, e.name)) then
        r.name:SetText(rec.kind == "instant" and "Instant" or rec.kind == "channel" and "Channel" or "Cast")
      end
      local c = rec.how == "cut" and { 0.88, 0.36, 0.33 } or COLOR[rec.kind] or COLOR.cast
      r.name:SetTextColor(rec.how == "cut" and 0.88 or 0.96, rec.how == "cut" and 0.36 or 0.96, rec.how == "cut" and 0.33 or 0.96)
      r.bar:SetColorTexture(c[1], c[2], c[3], 0.9)
    end
    local at = K.Clock(rec.at - (cur and cur.start or S.lastStart or rec.at))
    local full = WIDTH - ROW - 6
    if rec.how == "cut" then r.when:SetText(at .. "  cut"); r.bar:SetWidth(full)
    elseif rec.how == "lost" then r.when:SetText(at); r.bar:SetWidth(full)
    elseif rec.atEnd then
      r.when:SetText(rec.kind == "instant" and at or (at .. "  " .. K.Secs(rec.len) .. " s"))
      r.bar:SetWidth(full)
    else
      local el = now - rec.at
      r.when:SetText(K.Secs(el) .. " s" .. (rec.nointr == true and "  no kick" or ""))
      r.bar:SetWidth(math.max(1, full * ((el % 3) / 3)))
    end
    paintRow(r, y)
    y = y + ROW
  end
  for i = used + 1, #S.rows do S.rows[i]:Hide(); S.rows[i].entry = nil end
  f:SetHeight(y + 2)
  if cur then S.lastStart = cur.start end
end

function S:Init()
  build()
  S.Refresh()
end
