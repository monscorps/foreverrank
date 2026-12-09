-- SPDX-License-Identifier: GPL-3.0-or-later
-- Strip: the overlay in a fight. It is not a log (the window is): it shows what is being cast now that matters to
-- you, and what comes next. Rules that keep it calm in a pull of twenty mobs:
--   a fixed height: at most `rows` casts and two "next" lines, never more
--   who counts: your target, your focus, bosses, and elites and rares; the rest only if you choose "Everything"
--   the rest collapse: casts of one kind from one sort of mob are one row with a count
--   a finished cast goes after a moment; instants are left out unless you ask for them
--   nothing shows out of a fight but a line about what was learned, and only when something was
-- The icon and name of an enemy's cast are secrets: handed to the row's texture and text, never read.
local _, K = ...
local S = K.Part("Strip", { list = {}, rows = {}, next = {} })
local WIDTH, ROW, HEAD, NEXTS = 220, 20, 16, 2
local QUESTION = "Interface\\Icons\\INV_Misc_QuestionMark"
local COLOR = { cast = { 1, 0.82, 0 }, channel = { 0.31, 0.82, 0.77 }, instant = { 0.7, 0.7, 0.7 }, next = { 1, 0.6, 0.84 },
                cut = { 0.88, 0.36, 0.33 } }
local STAY, STAY_CUT = 2.5, 3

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
local function maxRows() return math.max(1, math.min(8, K.Settings().rows or 5)) end
-- (ten paints a second: a text is written only when it is another one)
local function put(fs, v)
  if fs.ccText ~= v then fs.ccText = v; fs:SetText(v) end
end

local function build()
  local f = CreateFrame("Frame", "CuteCombatStrip", UIParent)
  S.frame = f
  f:SetSize(WIDTH, HEAD)
  f:SetFrameStrata("MEDIUM")
  f:SetClampedToScreen(true)
  f:SetMovable(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", function(self) if not K.Settings().locked then self:StartMoving() end end)
  f:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    -- (kept by its top left corner, and put back by it at once: rows come and go under the title, which stays put)
    local left, top = self:GetLeft(), self:GetTop()
    if type(left) == "number" and type(top) == "number" then K.Settings().pos = { "TOPLEFT", left, top, 2 } end
    S.Place()
  end)
  f:SetScript("OnMouseUp", K.Safe(function()
    if S.over and S.overKey and K.Window then K.Window.Open(S.overKey) end
  end, "strip: a click"))
  f.back = f:CreateTexture(nil, "BACKGROUND")
  f.back:SetAllPoints()
  f.back:SetColorTexture(0, 0, 0, 0.35)
  f.title = text(f, 10)
  f.title:SetPoint("TOPLEFT", 3, -3)
  f.title:SetWidth(WIDTH - 44)
  f.title:SetTextColor(1, 0.6, 0.84)
  f.clock = text(f, 10, "RIGHT")
  f.clock:SetPoint("TOPRIGHT", -3, -3)
  for i = 1, 8 + NEXTS do
    local r = CreateFrame("Frame", nil, f)
    r:SetSize(WIDTH, ROW)
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(ROW - 4, ROW - 4)
    r.icon:SetPoint("LEFT", 2, 0)
    r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    -- (a line to come whose name is one the game showed, a secret: its action word has a text of its own before it)
    r.act = text(r, 11)
    r.act:SetPoint("LEFT", r.icon, "RIGHT", 4, 1)
    r.act:SetTextColor(1, 0.6, 0.84)
    r.name = text(r, 11)
    r.name:SetPoint("LEFT", r.act, "RIGHT", 0, 0)
    r.name:SetWidth(WIDTH - ROW - 70)
    r.count = text(r, 10, "RIGHT")
    r.count:SetPoint("RIGHT", -40, 1)
    r.count:SetWidth(24)
    r.count:SetTextColor(0.7, 0.7, 0.7)
    r.when = text(r, 10, "RIGHT")
    r.when:SetPoint("RIGHT", -3, 1)
    r.when:SetWidth(36)
    -- (this cast is aimed at you: shown by the game's own answer, Core's ShowIf)
    r.you = text(r, 9, "RIGHT")
    r.you:SetPoint("RIGHT", -40, 1)
    r.you:SetWidth(26)
    r.you:SetText("YOU")
    r.you:SetTextColor(1, 0.3, 0.3)
    r.you:SetAlpha(0)
    r.bar = r:CreateTexture(nil, "ARTWORK")
    r.bar:SetHeight(2)
    r.bar:SetPoint("BOTTOMLEFT", ROW + 2, 0)
    r.bar:SetWidth(WIDTH - ROW - 5)
    r:Hide()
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
  f:SetScale(s.scale or 1)
  f:ClearAllPoints()
  local p = s.pos
  if type(p) == "table" and p[4] == 2 and type(p[2]) == "number" and type(p[3]) == "number" then
    f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", p[2], p[3])
  elseif type(p) == "table" and type(p[1]) == "string" then
    -- (a place kept by an older version, by the frame's middle: put there once more, then kept by its corner)
    f:SetPoint(p[1], UIParent, p[1], p[2] or 0, p[3] or 0)
    local left, top = f.GetLeft and f:GetLeft(), f.GetTop and f:GetTop()
    if type(left) == "number" and type(top) == "number" then
      s.pos = { "TOPLEFT", left, top, 2 }
      f:ClearAllPoints()
      f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
    end
  else
    f:SetPoint("TOPLEFT", UIParent, "LEFT", 40, 68)
  end
end

-- does the overlay show in this fight: the "Show it" choice (always, in dungeons and raids, boss fights only, never)
local function wanted(cur)
  local where = K.Settings().where
  if where == "never" then return false end
  if where == "boss" then return cur ~= nil and cur.encounter ~= nil end
  if where == "instance" then
    if type(IsInInstance) ~= "function" then return true end
    local ok, inside = pcall(IsInInstance)
    return ok and K.Plain(inside) == true
  end
  return true
end
-- a cast that matters by who casts it: your target, your focus, a boss, an elite or a rare
local STRONG = { elite = true, rareelite = true, rare = true, worldboss = true }
local function own(unit) return unit == "target" or unit == "focus" or unit:find("^boss%d") ~= nil end
local function matters(unit)
  if own(unit) then return true end
  local class = K.Ask(UnitClassification, unit)
  return class ~= nil and STRONG[class] == true
end

local function entryOf(rec)
  for _, e in ipairs(S.list) do if e.rec == rec or (e.recs and e.recs[rec]) then return e end end
end
-- a cast began (or an instant happened)
function S.Cast(rec, unit, spellID)
  if not S.frame or not S.on then return end
  local s = K.Settings()
  local mine = own(unit)
  -- (a cast of a mob that is neither yours nor strong is shown while there is room, one row for its kind: it never
  -- takes a row from a cast that matters, and is the first to give its own up)
  local weak = not (mine or matters(unit))
  if rec.kind == "instant" and not s.instants and not unit:find("^boss%d") then return end
  local e = entryOf(rec)
  if not e then
    -- (the crowd: one row for a kind of cast from a sort of mob, with a count)
    local key = (not mine) and ((rec.src or "?") .. "|" .. rec.kind) or nil
    if key then
      for _, x in ipairs(S.list) do
        if x.key == key and not x.goAt then
          x.recs[rec] = true
          x.n = x.n + 1
          x.dirty = true
          return
        end
      end
    end
    if weak and #S.list >= maxRows() then
      local done
      for i = #S.list, 1, -1 do if S.list[i].goAt then done = i break end end
      if not done then return end
    end
    e = { rec = rec, key = key, n = 1, recs = key and { [rec] = true } or nil, weak = weak or nil }
    table.insert(S.list, 1, e)
    -- (over the limit: a finished one goes first, then one that does not matter, else the oldest)
    while #S.list > maxRows() do
      local drop
      for i = #S.list, 1, -1 do if S.list[i].goAt then drop = i break end end
      if not drop then
        for i = #S.list, 1, -1 do if S.list[i].weak and S.list[i] ~= e then drop = i break end end
      end
      table.remove(S.list, drop or #S.list)
    end
    e.len = K.Fight.Expect(rec)
  elseif rec.kind == "channel" then
    e.len = K.Fight.Expect(rec)
  end
  local name, tex, ok
  -- (what the game shows for it: Watch read it as the cast began)
  local look = K.Watch.look[rec]
  if look then name, tex = look.name, look.tex end
  local info = rec.kind == "cast" and UnitCastingInfo or rec.kind == "channel" and UnitChannelInfo or nil
  if not has(name) and type(info) == "function" then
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
  e.name, e.tex, e.dirty = name, tex, true
  if rec.kind == "instant" then e.goAt = K.Now() + STAY else e.goAt = nil end
end
function S.Close(rec)
  local e = entryOf(rec)
  if not e then return end
  e.dirty = true
  if e.recs then
    e.recs[rec] = nil
    e.n = e.n - 1
    if e.n > 0 then
      -- (the row's clock was this cast's: it goes on with the oldest one still being cast)
      if e.rec == rec then
        local nxt
        for r2 in pairs(e.recs) do if not nxt or r2.at < nxt.at then nxt = r2 end end
        if nxt then e.rec, e.len = nxt, K.Fight.Expect(nxt) end
      end
      return
    end
    e.n = 1
  end
  e.rec = rec
  e.goAt = K.Now() + (rec.how == "cut" and STAY_CUT or STAY)
end

-- (a cast already under way as the overlay comes on, the one that began the pull: it has its row too)
local function adopt()
  if not S.on then return end
  for unit, rec in pairs(K.Watch.open) do
    if not rec.atEnd and not entryOf(rec) then S.Cast(rec, unit, nil) end
  end
end
function S.Start()
  for i = #S.list, 1, -1 do S.list[i] = nil end
  S.over, S.overKey, S.hideAt, S.phase = nil, nil, nil, nil
  S.on = wanted(K.Fight.cur)
  adopt()
  S.Refresh()
end
function S.Recheck()
  local was = S.on
  S.on = wanted(K.Fight.cur)
  if not was then adopt() end
  S.Refresh()
end
function S.Phase(name) S.phase = name end
-- the fight is over: one line about what was learned, only when something was (or it was a boss); a click opens it
function S.Done(last)
  for i = #S.list, 1, -1 do S.list[i] = nil end
  local res = last and last.res
  local worth = res and (res.new > 0 or (last.fight and last.fight.encounter))
  S.over, S.overKey, S.hideAt = nil, nil, nil
  if worth and S.on then
    local m = K.DB().mobs[res.keys[1]]
    if m then
      S.over, S.overKey = true, res.keys[1]
      S.overText = m.name .. ": " .. res.new .. " new. Click"
      S.hideAt = K.Now() + 8
    end
  end
  S.on = false
  S.Refresh()
end

function S.Refresh()
  local f, s = S.frame, K.Settings()
  if not f then return end
  local fighting = (K.Fight.cur ~= nil and S.on) or S.demo ~= nil
  local lingering = S.hideAt ~= nil and K.Now() < S.hideAt
  local show = fighting or lingering or not s.locked
  f:SetShown(show and true or false)
  f:EnableMouse((not s.locked or S.over) and true or false)
  if show then S.Paint() end
end

local function place(r, y)
  r:ClearAllPoints()
  r:SetPoint("TOPLEFT", S.frame, "TOPLEFT", 0, -y)
  r:Show()
end
local nextAt, nextM = 0, nil
function S.Paint()
  local f = S.frame
  if not f or not f:IsShown() then return end
  local cur, now, s = K.Fight.cur, K.Now(), K.Settings()
  if S.hideAt and now >= S.hideAt and not cur then
    S.hideAt, S.over = nil, nil
    S.Refresh()
    if not f:IsShown() then return end
  end
  -- (the sample: sixteen seconds of a made-up fight, to see the overlay and a warning and to place it; a real fight ends it)
  local demo = S.demo
  if demo and (cur or now - demo.start > 16) then
    S.demo, demo = nil, nil
    for i = #S.list, 1, -1 do S.list[i] = nil end
    for i = #S.next, 1, -1 do S.next[i] = nil end
    S.Refresh()
    if not f:IsShown() then return end
  end
  local fighting = (cur ~= nil and S.on) or demo ~= nil
  if demo then
    cur = demo
    put(f.title, "Sample fight")
    put(f.clock, K.Clock(now - demo.start))
    S.DemoStep(now)
  elseif fighting then
    local m, state = K.Fight.Running()
    put(f.title, S.phase or (cur.encounter and cur.encounter.name) or (m and m.name) or "")
    put(f.clock, K.Clock(now - cur.start))
    -- (what comes next: looked up twice a second, not every paint)
    if now >= nextAt or m ~= nextM then
      nextAt, nextM = now + 0.5, m
      for i = #S.next, 1, -1 do S.next[i] = nil end
      -- (lines for what is to come are the addon's own reckoning, not something the game shows: only where they were
      -- asked for or are worth it: a boss, an elite or a rare, a timeline of yours or one you were sent. An ordinary
      -- mob's overlay is what it casts, nothing else)
      local worth = m and (cur.encounter ~= nil or m.shared or m.boss or STRONG[m.class or ""] or K.Plan.Has(m))
      if worth and s.predict then
        for i, it in ipairs(K.Plan.Next(m, state, now - cur.start, 20)) do
          if i > NEXTS then break end
          local spell = (it.a and it.a.id) or it.spell
          -- (an ability with no name of its own: what the game's cast bar called it, drawn)
          local look = it.a and not it.label and not it.a.id and not it.a.cands and K.LookOf(m, it.a) or nil
          S.next[i] = { eta = it.eta, act = K.Plan.ShortWord(it.act), mine = K.Plan.ForMe(it.aim, K.Me()), look = look,
                        label = it.label or (it.a and K.Learn.Name(it.a)) or (spell and C_Spell and K.Ask(C_Spell.GetSpellName, spell)) or "?",
                        tex = (it.icon and K.Window and K.Window.IconOf(it.icon)) or (spell and C_Spell and K.Ask(C_Spell.GetSpellTexture, spell)) or nil }
        end
      end
    end
  elseif S.over then
    put(f.title, S.overText or "")
    put(f.clock, "")
  else
    put(f.title, s.locked and "" or "Cute Combat: drag, then /ccombat lock")
    put(f.clock, "")
  end
  local y, used = HEAD, 0
  if fighting then
    local t = now - cur.start
    for _, n in ipairs(S.next) do
      used = used + 1
      local r = S.rows[used]
      r.entry = nil
      local look = n.look
      if not (look and has(look.tex) and not n.tex and pcall(r.icon.SetTexture, r.icon, look.tex)) then r.icon:SetTexture(n.tex or QUESTION) end
      if look and has(look.name) and pcall(r.name.SetText, r.name, look.name) then
        put(r.act, n.act and (n.act .. ": ") or "")
      else
        put(r.act, "")
        r.name:SetText(n.act and (n.act .. ": " .. n.label) or n.label)
      end
      -- (a line to come has no count: its words have that room too)
      r.name:SetWidth(WIDTH - ROW - 46)
      r.you:SetAlpha(0)
      local c = COLOR.next
      r.name:SetTextColor(c[1], c[2], c[3])
      local left = n.eta - t
      put(r.count, "")
      put(r.when, left <= 0.5 and "now" or K.Secs(left))
      r.bar:SetColorTexture(c[1], c[2], c[3], 0.9)
      r.bar:SetWidth(math.max(1, (WIDTH - ROW - 5) * math.max(0, math.min(1, 1 - left / 20))))
      r:SetAlpha(n.mine and 1 or 0.45)
      place(r, y)
      y = y + ROW
    end
    for i = #S.list, 1, -1 do
      local e = S.list[i]
      if e.goAt and now >= e.goAt then table.remove(S.list, i) end
    end
    for _, e in ipairs(S.list) do
      used = used + 1
      local r = S.rows[used]
      if not r then break end
      local rec = e.rec
      if r.entry ~= e or e.dirty then
        r.entry, e.dirty = e, nil
        put(r.act, "")
        -- (secrets go straight to the widgets; a refused call leaves the question mark and the kind's word)
        if not (has(e.tex) and pcall(r.icon.SetTexture, r.icon, e.tex)) then r.icon:SetTexture(QUESTION) end
        if not (has(e.name) and pcall(r.name.SetText, r.name, e.name)) then
          r.name:SetText(rec.kind == "instant" and "Instant" or rec.kind == "channel" and "Channel" or "Cast")
        end
        local cut = rec.how == "cut" and e.goAt
        local c = cut and COLOR.cut or COLOR[rec.kind] or COLOR.cast
        if cut then r.name:SetTextColor(c[1], c[2], c[3]) else r.name:SetTextColor(0.96, 0.96, 0.96) end
        r.bar:SetColorTexture(c[1], c[2], c[3], 0.9)
        put(r.count, e.n > 1 and ("x" .. e.n) or "")
        r.name:SetWidth(WIDTH - ROW - 70)
        -- (aimed at you: your own target's, a boss's; a crowd's row is many casts and says nothing)
        if e.recs or e.goAt or not K.Warn then r.you:SetAlpha(0) else K.ShowIf(r.you, K.Warn.You(rec)) end
      end
      local full = WIDTH - ROW - 5
      if e.goAt then
        put(r.when, rec.how == "cut" and "cut" or rec.kind == "instant" and "" or (rec.len and K.Secs(rec.len) or ""))
        r.bar:SetWidth(full)
        r:SetAlpha(math.max(0.25, math.min(1, (e.goAt - now) / 1.0)))
      else
        local el = now - rec.at
        if e.len and e.len > 0 then
          put(r.when, K.Secs(math.max(0, e.len - el)))
          r.bar:SetWidth(math.max(1, full * math.min(1, el / e.len)))
        else
          put(r.when, K.Secs(el))
          r.bar:SetWidth(full)
        end
        r:SetAlpha(1)
      end
      place(r, y)
      y = y + ROW
    end
  end
  for i = used + 1, #S.rows do
    local r = S.rows[i]
    if r.entry or r:IsShown() then r:Hide(); r.entry = nil end
  end
  f:SetHeight(y + 1)
end

-- /ccombat test (Options: Show a sample): made-up casts and one warning, so the overlay can be looked at and placed
-- without a fight. Nothing of it is learned or kept
local SCRIPT = {
  { 0.5, "cast", "Shadow Bolt Volley", 2.5 },
  { 1.5, "cast", "Fireball", 2.0, 12 },
  { 3.0, "warn", "Move: Flame Wave in 5 s" },
  { 4.5, "channel", "Drain Life", 4.0 },
  { 6.0, "cast", "Dark Mending", 3.0, nil, 1.2 },
  { 9.0, "cast", "Shadow Bolt Volley", 2.5 },
  { 11.0, "warn", "Adds: Adds spawn in 5 s" },
}
function S.Demo()
  if not S.frame or K.Fight.cur then return false end
  for i = #S.list, 1, -1 do S.list[i] = nil end
  local now = K.Now()
  S.demo = { start = now, step = 0 }
  S.over, S.hideAt = nil, nil
  S.next[1] = { eta = 8, act = "Move", label = "Flame Wave", mine = true }
  S.next[2] = { eta = 16, act = "Adds", label = "Adds spawn", mine = true }
  S.next[3] = nil
  S.Refresh()
  return true
end
function S.DemoStep(now)
  local d = S.demo
  local t = now - d.start
  while SCRIPT[d.step + 1] and t >= SCRIPT[d.step + 1][1] do
    d.step = d.step + 1
    local x = SCRIPT[d.step]
    if x[2] == "warn" then K.Warn.Show(x[3])
    else
      local rec = { kind = x[2], at = now }
      local e = { rec = rec, n = x[5] or 1, name = x[3], len = x[4], dirty = true, demoEnd = now + (x[6] or x[4]), demoCut = x[6] ~= nil }
      table.insert(S.list, 1, e)
      while #S.list > maxRows() do table.remove(S.list) end
    end
  end
  for _, e in ipairs(S.list) do
    if e.demoEnd and now >= e.demoEnd and not e.goAt then
      e.rec.atEnd, e.rec.how, e.rec.len = now, e.demoCut and "cut" or "done", (not e.demoCut) and e.len or nil
      e.goAt, e.dirty = now + (e.demoCut and STAY_CUT or STAY), true
    end
  end
end

function S:Init()
  build()
  S.Refresh()
end
