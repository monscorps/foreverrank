-- SPDX-License-Identifier: GPL-3.0-or-later
-- The look: Cute's (tools/cute UI.lua and Look.lua). Flat near-black panels, one-pixel edges, hairlines, the client's
-- narrow face. One colour a meaning: white for what a thing is, grey for what is known of it, pink for what is yours
-- (your reminders, a choice still to make, the line you are on), teal for whom it is, red for what kills. No frame
-- art of the game's: every piece here is a filled rectangle and a text.
--   Look.Label(parent, style, justify, wrap)   a text ("big", "title", "head", "text", "ink", "small", "dim", "dimtext", "bad", "pink")
--   Look.Button(parent, text, w, fn, where)    a button that does something
--   Look.Value(parent, w, fn, where)           a button that holds a choice: its words left, an arrow right
--   Look.Tab(parent, text, w, fn, where)       a word with a pink line under it when it is the one shown
--   Look.Tick(parent, text, get, set, where)   a small square, filled when on, its words beside it
--   Look.Edit(parent, w, max, hint)            a box to type in; hint: grey words while it is empty
--   Look.Scroll(parent)                        a list that scrolls, a 6 px bar at its right when there is more
local _, K = ...
local L = K.Part("Look", {})
local FLAT = "Interface\\Buttons\\WHITE8x8"
local BD = BackdropTemplateMixin and "BackdropTemplate" or nil

local C = {
  BG = { 0.035, 0.035, 0.035 }, PANEL = { 0.07, 0.07, 0.07 }, PANEL2 = { 0.11, 0.11, 0.11 }, LINE = { 0.2, 0.2, 0.2 }, EDGE = { 0.42, 0.42, 0.42 },
  WHITE = { 0.96, 0.96, 0.96 }, INK = { 0.86, 0.86, 0.86 }, DIM = { 0.58, 0.58, 0.58 }, PINK = { 1, 0.6, 0.84 }, TEAL = { 0.31, 0.82, 0.77 },
  BAD = { 0.88, 0.36, 0.33 }, WARN = { 0.93, 0.74, 0.35 }, GOOD = { 0.45, 0.83, 0.47 },
}
L.C = C
function L.Hex(c) return string.format("|cff%02x%02x%02x", math.floor(c[1] * 255 + 0.5), math.floor(c[2] * 255 + 0.5), math.floor(c[3] * 255 + 0.5)) end

-- the face: the client's narrow sans, from a font object that has it (so a client without the file still draws)
local FACE
function L.Face()
  if FACE then return FACE end
  for _, name in ipairs({ "NumberFontNormal", "ChatFontNormal", "GameFontNormal" }) do
    local fo = _G[name]
    if type(fo) == "table" and fo.GetFont then
      local ok, path = pcall(fo.GetFont, fo)
      if ok and type(path) == "string" and path ~= "" then FACE = path return FACE end
    end
  end
  FACE = "Fonts\\ARIALN.TTF"
  return FACE
end

local STYLE = {
  big = { 16, C.WHITE }, title = { 14, C.WHITE }, head = { 12, C.WHITE }, text = { 12, C.WHITE }, ink = { 12, C.INK },
  small = { 11, C.INK }, dim = { 11, C.DIM }, dimtext = { 12, C.DIM }, bad = { 11, C.BAD }, pink = { 11, C.PINK },
}
function L.Label(parent, style, justify, wrap)
  local st = STYLE[style or "small"] or STYLE.small
  local t = parent:CreateFontString(nil, "OVERLAY")
  if GameFontNormal then t:SetFontObject(GameFontNormal) end
  t:SetFont(L.Face(), st[1], "")
  t:SetTextColor(st[2][1], st[2][2], st[2][3])
  t:SetJustifyH(justify or "LEFT")
  t:SetWordWrap(wrap and true or false)
  if wrap and t.SetJustifyV then t:SetJustifyV("TOP") end
  t.size = st[1]
  return t
end
function L.Color(fs, c) fs:SetTextColor(c[1], c[2], c[3]) end
function L.Fill(parent, layer, c, a)
  local t = parent:CreateTexture(nil, layer or "BACKGROUND")
  t:SetColorTexture(c[1], c[2], c[3], a or 1)
  return t
end
-- a frame's flat fill and its one-pixel edge
function L.Skin(f, c, edge)
  if not f.SetBackdrop then return end
  f:SetBackdrop({ bgFile = FLAT, edgeFile = FLAT, tile = false, edgeSize = 1, insets = { left = 1, right = 1, top = 1, bottom = 1 } })
  f:SetBackdropColor(c[1], c[2], c[3], 1)
  edge = edge or { 0, 0, 0 }
  f:SetBackdropBorderColor(edge[1], edge[2], edge[3], 1)
end
function L.Frame(kind, name, parent) return CreateFrame(kind, name, parent, BD) end

-- a text's whole width at its face: asked of the game; estimated where it will not say
function L.Width(fs, text)
  if text ~= nil then fs:SetText(text) end
  local get = fs.GetUnboundedStringWidth or fs.GetStringWidth
  local w = type(get) == "function" and K.Plain(get(fs)) or nil
  if type(w) == "number" and w > 0 then return w end
  return #tostring(text or (fs.GetText and fs:GetText()) or "") * (fs.size or 12) * 0.55
end
-- words cut to fit a width at fs's face, ending in "..." (a whole character is dropped, never a byte of one)
function L.Cut(fs, text, room)
  text = tostring(text or "")
  local w = L.Width(fs, text)
  if w <= room or #text < 5 then return text end
  local n = math.max(1, math.floor(#text * room / w) - 3)
  local s = text:sub(1, n)
  local nextByte = text:byte(n + 1)
  if nextByte and nextByte >= 128 and nextByte < 192 then s = s:gsub("[\192-\255][\128-\191]*$", "") end
  return s .. "..."
end
-- a wrapped text set and given the height it takes (the game says how tall; else an estimate), at most `most` lines.
-- Returns that height
function L.Tall(fs, text, width, most)
  local lineH = (fs.size or 11) + 2
  fs:SetWidth(width)
  fs:SetText(text or "")
  if text == nil or text == "" then fs:SetHeight(lineH) return 0 end
  local lines
  if fs.GetStringHeight then
    fs:SetHeight(0) -- (its own height, to be asked for)
    local h = K.Plain(fs:GetStringHeight())
    if type(h) == "number" and h > 0 then lines = math.floor(h / lineH + 0.7) end
  end
  if not lines then
    local plain = tostring(text):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    lines = math.ceil(#plain * (fs.size or 11) * 0.5 / width)
  end
  lines = math.max(1, math.min(most or 3, lines))
  fs:SetHeight(lines * lineH)
  return lines * lineH
end

-- a button that does something: a flat box, its words centred. Its words are its label's (SetText, GetText, Wide)
function L.Button(parent, text, w, fn, where)
  local b = CreateFrame("Button", nil, parent, BD)
  b:SetSize(w, 22)
  L.Skin(b, C.PANEL2)
  b.label = L.Label(b, "ink", "CENTER")
  b.label:SetPoint("LEFT", 6, 0)
  b.label:SetWidth(w - 12)
  b.hi = b:CreateTexture(nil, "HIGHLIGHT")
  b.hi:SetAllPoints()
  b.hi:SetColorTexture(1, 1, 1, 0.07)
  b.SetText = function(self, s) self.label:SetText(s) end
  b.GetText = function(self) return self.label:GetText() end
  b.pad = 12
  b.Wide = function(self, px) self:SetWidth(px); self.label:SetWidth(px - self.pad) end
  b:SetText(text or "")
  b:SetScript("OnClick", K.Safe(function(self) fn(self) end, where or text or "a button"))
  return b
end
-- a button that holds a choice: its words left, a small arrow right; its click opens the game's menu.
-- Empty(true): nothing chosen yet, its words in pink (the empty button is its own instruction).
-- Fit(text, least, most): takes the words and the width they need
function L.Value(parent, w, fn, where)
  local b = L.Button(parent, "", w, fn, where)
  b.pad = 26
  b.label:SetJustifyH("LEFT")
  b.label:ClearAllPoints()
  b.label:SetPoint("LEFT", 8, 0)
  b.label:SetWidth(w - b.pad)
  b.arrow = b:CreateTexture(nil, "OVERLAY")
  b.arrow:SetSize(8, 8)
  b.arrow:SetPoint("RIGHT", -6, 0)
  b.arrow:SetTexture("Interface\\ChatFrame\\ChatFrameExpandArrow")
  if b.arrow.SetDesaturated then b.arrow:SetDesaturated(true) end
  if b.arrow.SetVertexColor then b.arrow:SetVertexColor(C.DIM[1], C.DIM[2], C.DIM[3]) end
  b.Empty = function(self, on) L.Color(self.label, on and C.PINK or C.INK) end
  b.Fit = function(self, text, least, most)
    local need = math.ceil(L.Width(self.label, text)) + self.pad + 2
    local px = math.max(least, math.min(most, need))
    self:Wide(px)
    self:SetText(need > most and L.Cut(self.label, text, most - self.pad) or text)
  end
  return b
end
-- a view's name: a word, white with a pink line under it while that view is shown, grey otherwise
function L.Tab(parent, text, w, fn, where)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(w, 22)
  b.label = L.Label(b, "ink", "CENTER")
  b.label:SetPoint("LEFT", 2, 1)
  b.label:SetWidth(w - 4)
  b.label:SetText(text)
  b.line = L.Fill(b, "ARTWORK", C.PINK)
  b.line:SetHeight(2)
  b.line:SetPoint("BOTTOMLEFT", 0, 0)
  b.line:SetPoint("BOTTOMRIGHT", 0, 0)
  b.hi = b:CreateTexture(nil, "HIGHLIGHT")
  b.hi:SetAllPoints()
  b.hi:SetColorTexture(1, 1, 1, 0.05)
  b.GetText = function(self) return self.label:GetText() end
  b.On = function(self, on) self.on = on and true or false; self.line:SetShown(self.on); L.Color(self.label, on and C.WHITE or C.DIM) end
  b:On(false)
  b:SetScript("OnClick", K.Safe(function(self) fn(self) end, where or text))
  return b
end
-- a tick: a small square, filled when on. Sync() draws what get() says; a click calls set(on) and then after()
function L.Tick(parent, text, get, set, where, after)
  local c = CreateFrame("CheckButton", nil, parent, BD)
  c:SetSize(16, 16)
  L.Skin(c, C.PANEL2, C.EDGE)
  c.fill = L.Fill(c, "ARTWORK", C.WHITE)
  c.fill:SetPoint("TOPLEFT", 4, -4)
  c.fill:SetPoint("BOTTOMRIGHT", -4, 4)
  c.fill:Hide()
  c.hi = c:CreateTexture(nil, "HIGHLIGHT")
  c.hi:SetAllPoints()
  c.hi:SetColorTexture(1, 1, 1, 0.08)
  c.label = L.Label(parent, "small")
  c.label:SetPoint("LEFT", c, "RIGHT", 6, 0)
  c.label:SetText(text)
  c:SetScript("OnClick", K.Safe(function(self)
    local on = self:GetChecked() and true or false
    self.fill:SetShown(on)
    set(on)
    if after then after() end
  end, where or text))
  c.Sync = function(self)
    local on = get() and true or false
    self:SetChecked(on)
    self.fill:SetShown(on)
  end
  return c
end
-- a box to type in: flat, its edge pink while the cursor is in it; hint: grey words shown while it is empty
function L.Edit(parent, w, max, hint)
  local e = CreateFrame("EditBox", nil, parent, BD)
  e:SetSize(w, 20)
  L.Skin(e, C.PANEL, C.EDGE)
  if GameFontNormal then e:SetFontObject(GameFontNormal) end
  e:SetFont(L.Face(), 12, "")
  e:SetTextColor(C.WHITE[1], C.WHITE[2], C.WHITE[3])
  if e.SetTextInsets then e:SetTextInsets(5, 5, 0, 0) end
  e:SetAutoFocus(false)
  e:SetMaxLetters(max or 60)
  local function edge(c) if e.SetBackdropBorderColor then e:SetBackdropBorderColor(c[1], c[2], c[3], 1) end end
  if hint then
    e.hint = L.Label(e, "dim")
    e.hint:SetPoint("LEFT", 6, 0)
    e.hint:SetText(hint)
    e.hint.mayCut = true
  end
  local function showHint() if e.hint then e.hint:SetShown((e:GetText() or "") == "" and not e.focused) end end
  -- (the hint follows the text however it is set: typed, or put there)
  local setText = e.SetText
  e.SetText = function(self, t) setText(self, t); showHint() end
  e:SetScript("OnTextChanged", showHint)
  e:SetScript("OnEditFocusGained", function() e.focused = true; edge(C.PINK); showHint() end)
  e:SetScript("OnEditFocusLost", function() e.focused = nil; edge(C.EDGE); showHint() end)
  e:SetScript("OnEscapePressed", function(self) if self.ClearFocus then self:ClearFocus() end end)
  e.Hint = showHint
  return e
end
-- a list that scrolls: the frame, its child (sf.child) and a 6 px bar at its right, shown when there is more than
-- fits. sf:Fit(contentHeight, heightInView) after a paint. grows: a child of your own that takes its height by itself
-- (a box of several lines grows with its text, as the game's own do: it is the scroll's child, never a fixed box)
function L.Scroll(parent, grows)
  local sf = CreateFrame("ScrollFrame", nil, parent)
  local child = grows or CreateFrame("Frame", nil, sf)
  if not grows then child:SetSize(10, 10) end
  sf:SetScrollChild(child)
  local bar = CreateFrame("Slider", nil, parent)
  bar:SetOrientation("VERTICAL")
  bar:SetWidth(6)
  bar:SetPoint("TOPLEFT", sf, "TOPRIGHT", 6, 0)
  bar:SetPoint("BOTTOMLEFT", sf, "BOTTOMRIGHT", 6, 0)
  local track = L.Fill(bar, "BACKGROUND", C.PANEL2)
  track:SetAllPoints()
  local knob = bar:CreateTexture(nil, "OVERLAY")
  knob:SetColorTexture(C.DIM[1], C.DIM[2], C.DIM[3], 1)
  knob:SetSize(6, 36)
  bar:SetThumbTexture(knob)
  bar:SetMinMaxValues(0, 0)
  bar:SetValueStep(1)
  bar:SetValue(0)
  bar:Hide()
  bar:SetScript("OnValueChanged", K.Safe(function(_, v) sf:SetVerticalScroll(v) end, "a list: scrolled"))
  sf:EnableMouseWheel(true)
  sf:SetScript("OnMouseWheel", K.Safe(function(_, delta)
    local lo, hi = bar:GetMinMaxValues()
    bar:SetValue(math.max(lo or 0, math.min(hi or 0, (bar:GetValue() or 0) - delta * 44)))
  end, "a list: the wheel"))
  sf.child, sf.bar = child, bar
  sf.Fit = function(self, h, view)
    if not grows then child:SetHeight(math.max(h, 1)) end
    local most = math.max(0, h - view)
    bar:SetMinMaxValues(0, most)
    bar:SetShown(most > 0)
    if (bar:GetValue() or 0) > most then bar:SetValue(most) end
  end
  -- what stands from y, h tall, is brought into view: a line that has just opened is never out of sight
  sf.Reveal = function(self, y, h, view)
    local lo, hi = bar:GetMinMaxValues()
    local v = bar:GetValue() or 0
    -- (from above, with the line before it still in sight: its bar, the line it stands under)
    if y < v then v = math.max(0, y - 36) elseif y + h > v + view then v = math.min(y, y + h - view) end
    bar:SetValue(math.max(lo or 0, math.min(hi or 0, v)))
  end
  return sf
end
-- an icon: the game's art cropped of its border, a one-pixel black edge behind it
function L.Icon(parent, size)
  local t = parent:CreateTexture(nil, "ARTWORK")
  t:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  t.edge = parent:CreateTexture(nil, "BORDER")
  t.edge:SetColorTexture(0, 0, 0, 1)
  t.edge:SetPoint("TOPLEFT", t, "TOPLEFT", -1, 1)
  t.edge:SetPoint("BOTTOMRIGHT", t, "BOTTOMRIGHT", 1, -1)
  if size then t:SetSize(size, size) end
  return t
end
