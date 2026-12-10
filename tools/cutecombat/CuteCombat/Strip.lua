-- SPDX-License-Identifier: GPL-3.0-or-later
-- Strip: the two overlays of a fight, which placed one under the other read as one timeline: what happened, what is
-- happening, what comes.
--   Casts     the fight so far: a row a cast, its icon and name as the game shows them, with when in the pull it
--             began. One being cast has its bar and the time left; a finished one stays, dimmed, with how it ended.
--             A debuff an enemy put on one of you is a row too: on whom, and how many times over; so is a moment
--             with no cast bar: enemies appearing (who, where the game names them), one of you dying. The newest
--             is at the bottom; the oldest go off the top (the window's Last pull has them all). A slim head with
--             the mob's name and the fight's clock. (Options: "Keep what happened"; off, a finished cast goes after
--             a moment and debuffs and moments are not shown.)
--   Timeline  what comes next: the three nearest things of the timeline that runs, each with its time and its
--             countdown. Only where there is a timeline worth counting down: a boss, an elite or a rare, one of
--             your own, one sent.
-- Each is placed on its own (/ccombat move unlocks both). Rules that keep the casts calm in a pull of twenty mobs:
--   a fixed height: at most `rows` rows, never more; what is finished gives its row up first
--   who counts: your target, your focus, bosses, elites and rares always; an ordinary mob's cast while there is room
--   the rest collapse: casts of one kind from one sort of mob are one row with a count
--   an instant is a row when it matters: in a boss fight every one, else those of your target, your focus, a boss
--     frame, an elite or a rare. (Most bosses here have no boss frame and do most of what they do with no cast bar:
--     left out, as up to 0.8.4, a boss fight showed next to nothing.) An ordinary mob's only when you ask for them
--   out of a fight nothing shows but a line about what was learned, and only when something was
-- The icon and name of an enemy's cast are secrets: handed to the row's texture and text, never read.
local _, K = ...
local S = K.Part("Strip", { list = {}, rows = {}, nrows = {}, next = {} })
local WIDTH, ROW, HEAD, NEXTS = 240, 20, 16, 3
local AT = 30 -- the column of times, left of the icons
local HORIZON = 60 -- how far ahead the timeline looks, in seconds
local QUESTION = "Interface\\Icons\\INV_Misc_QuestionMark"
local SKULL = "Interface\\TargetingFrame\\UI-TargetingFrame-Skull"
local COLOR = { cast = { 1, 0.82, 0 }, channel = { 0.31, 0.82, 0.77 }, instant = { 0.7, 0.7, 0.7 }, next = { 1, 0.6, 0.84 },
                cut = { 0.88, 0.36, 0.33 }, aura = { 0.93, 0.74, 0.35 } }
local STAY, STAY_CUT = 2.5, 3
local STALE = 60 -- a cast with no end told for this long is let go (no cast is this long)

local has = K.Has
local function text(parent, size, justify)
  local t = parent:CreateFontString(nil, "OVERLAY")
  if GameFontHighlightSmall then t:SetFontObject(GameFontHighlightSmall) end
  local font = GameFontNormal and GameFontNormal.GetFont and GameFontNormal:GetFont() or "Fonts\\FRIZQT__.TTF"
  t:SetFont(font, size, "OUTLINE")
  t:SetJustifyH(justify or "LEFT")
  t:SetWordWrap(false)
  return t
end
local MOST = 12
local function maxRows() return math.max(1, math.min(MOST, K.Settings().rows or 8)) end
-- what happened stays on the overlay (the default); off, it is the overlay of 0.6: only what is being cast
local function keeps() return K.Settings().keep ~= false end
-- (ten paints a second: a text is written only when it is another one)
local function put(fs, v)
  if fs.ccText ~= v then fs.ccText = v; fs:SetText(v) end
end

----------------------------------------------------------------------------
-- the two frames and their rows
----------------------------------------------------------------------------
local function newRow(parent)
  local r = CreateFrame("Frame", nil, parent)
  r:SetSize(WIDTH, ROW)
  -- (when in the pull: it began then; for a line to come, it is expected then)
  r.at = text(r, 10, "RIGHT")
  r.at:SetPoint("LEFT", 0, 1)
  r.at:SetWidth(AT - 3)
  r.at:SetTextColor(0.58, 0.58, 0.58)
  r.icon = r:CreateTexture(nil, "ARTWORK")
  r.icon:SetSize(ROW - 4, ROW - 4)
  r.icon:SetPoint("LEFT", AT + 2, 0)
  r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  -- (a line to come whose name is one the game showed, a secret: its action word has a text of its own before it)
  r.act = text(r, 11)
  r.act:SetPoint("LEFT", r.icon, "RIGHT", 4, 1)
  r.act:SetTextColor(1, 0.6, 0.84)
  r.name = text(r, 11)
  r.name:SetPoint("LEFT", r.act, "RIGHT", 0, 0)
  r.name:SetWidth(WIDTH - AT - ROW - 70)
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
  -- (a debuff's row: on whom, and how many times over)
  r.who = text(r, 10, "RIGHT")
  r.who:SetPoint("RIGHT", -3, 1)
  r.who:SetWidth(96)
  r.who:SetTextColor(0.86, 0.86, 0.86)
  r.bar = r:CreateTexture(nil, "ARTWORK")
  r.bar:SetHeight(2)
  r.bar:SetPoint("BOTTOMLEFT", AT + ROW + 2, 0)
  r.bar:SetWidth(WIDTH - AT - ROW - 5)
  r:Hide()
  return r
end
-- one overlay: a dark strip with a head (a title, a clock), kept by its top left corner where you drag it
local function newFrame(name, posKey, x, y)
  local f = CreateFrame("Frame", name, UIParent)
  f.posKey, f.x, f.y = posKey, x, y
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
    if type(left) == "number" and type(top) == "number" then K.Settings()[self.posKey] = { "TOPLEFT", left, top, 2 } end
    S.Place()
  end)
  f.back = f:CreateTexture(nil, "BACKGROUND")
  f.back:SetAllPoints()
  f.back:SetColorTexture(0, 0, 0, 0.35)
  f.title = text(f, 10)
  f.title:SetPoint("TOPLEFT", 3, -3)
  f.title:SetWidth(WIDTH - 44)
  f.title:SetTextColor(1, 0.6, 0.84)
  f.clock = text(f, 10, "RIGHT")
  f.clock:SetPoint("TOPRIGHT", -3, -3)
  f:Hide()
  return f
end
local function build()
  -- (the casts sit where the one overlay of 0.5 sat; the timeline above them)
  local f = newFrame("CuteCombatStrip", "pos", 40, 68)
  S.frame = f
  f:SetScript("OnMouseUp", K.Safe(function()
    if S.over and S.overKey and K.Window then K.Window.Open(S.overKey) end
  end, "strip: a click"))
  for i = 1, MOST do S.rows[i] = newRow(f) end
  local l = newFrame("CuteCombatNext", "pos2", 40, 160)
  S.line = l
  for i = 1, NEXTS do S.nrows[i] = newRow(l) end
  -- (one clock for both: it does nothing while neither shows)
  local driver, acc = CreateFrame("Frame"), 0
  driver:SetScript("OnUpdate", K.Safe(function(_, dt)
    acc = acc + (dt or 0)
    if acc < 0.1 then return end
    acc = 0
    if S.frame:IsShown() or S.line:IsShown() or S.demo then S.Paint() end
  end, "strip"))
  S.Place()
end

local function placeFrame(f)
  local s = K.Settings()
  f:SetScale(s.scale or 1)
  f:ClearAllPoints()
  local p = s[f.posKey]
  if type(p) == "table" and p[4] == 2 and type(p[2]) == "number" and type(p[3]) == "number" then
    f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", p[2], p[3])
  elseif type(p) == "table" and type(p[1]) == "string" then
    -- (a place kept by an older version, by the frame's middle: put there once more, then kept by its corner)
    f:SetPoint(p[1], UIParent, p[1], p[2] or 0, p[3] or 0)
    local left, top = f.GetLeft and f:GetLeft(), f.GetTop and f:GetTop()
    if type(left) == "number" and type(top) == "number" then
      s[f.posKey] = { "TOPLEFT", left, top, 2 }
      f:ClearAllPoints()
      f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
    end
  else
    f:SetPoint("TOPLEFT", UIParent, "LEFT", f.x, f.y)
  end
end
function S.Place()
  if not S.frame then return end
  placeFrame(S.frame)
  placeFrame(S.line)
end

-- do the overlays show in this fight: the "Show it" choice (always, in dungeons and raids, boss fights only, never)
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

----------------------------------------------------------------------------
-- the casts: S.list holds a row's entry, oldest first: { rec, name, tex, len, n, key, recs, weak, goAt, done } for a
-- cast (done: when it ended, where what happened is kept; goAt: when its row goes, where it is not), { aura = note,
-- done } for a debuff
-- (over the limit, the newest row always stands, e. To make room: of the others, what is finished goes first, an
-- ordinary mob's before what matters, the oldest of each; then a cast under way that does not matter; else the
-- oldest. So what the adds just did shows, in the place of the oldest thing on the list, and is itself the first to
-- go when the next row comes)
local function trim(e)
  while #S.list > maxRows() do
    local drop
    for i = 1, #S.list do local x = S.list[i]; if (x.goAt or x.done) and x.weak and x ~= e then drop = i break end end
    if not drop then
      for i = 1, #S.list do local x = S.list[i]; if (x.goAt or x.done) and x ~= e then drop = i break end end
    end
    -- (the new row is itself something that happened, a debuff, and every other row is a cast under way: it is the
    -- one with no row, never a cast that is still being cast)
    if not drop and e and (e.goAt or e.done) then
      for i = 1, #S.list do if S.list[i] == e then drop = i break end end
    end
    if not drop then
      for i = 1, #S.list do if S.list[i].weak and S.list[i] ~= e then drop = i break end end
    end
    table.remove(S.list, drop or 1)
  end
end
----------------------------------------------------------------------------
local function entryOf(rec)
  for _, e in ipairs(S.list) do if e.rec == rec or (e.recs and e.recs[rec]) then return e end end
end
-- what the game shows for a cast: read by Watch as it began, else asked now
local function lookOf(rec, unit, spellID)
  local name, tex
  local look = K.Watch.look[rec]
  if look then name, tex = look.name, look.tex end
  local info = rec.kind == "cast" and UnitCastingInfo or rec.kind == "channel" and UnitChannelInfo or nil
  if not has(name) and unit and type(info) == "function" then
    local ok, a, _, c = pcall(info, unit)
    if ok then name, tex = a, c end
  end
  if C_Spell and has(spellID) then
    if not has(name) then local ok, a = pcall(C_Spell.GetSpellName, spellID); if ok then name = a end end
    if not has(tex) then local ok, a = pcall(C_Spell.GetSpellTexture, spellID); if ok then tex = a end end
  end
  return name, tex
end
-- a crowd's row goes on with the oldest of its casts still being cast: its clock, and its name and icon too
local function handOver(e)
  local nxt
  for r2 in pairs(e.recs) do if not nxt or r2.at < nxt.at then nxt = r2 end end
  if not nxt then return end
  e.rec, e.len = nxt, K.Fight.Expect(nxt)
  local name, tex = lookOf(nxt)
  if has(name) then e.name = name end
  if has(tex) then e.tex = tex end
  e.dirty = true
end
-- one cast out of a crowd's row (it has a row of its own now, or it has ended)
local function leave(e, rec)
  e.recs[rec], e.n, e.dirty = nil, e.n - 1, true
  if e.rec == rec then handOver(e) end
end
local adopt
-- a cast began (or an instant happened)
function S.Cast(rec, unit, spellID)
  if not S.frame or not S.on then return end
  local s = K.Settings()
  local mine = own(unit)
  -- (a cast of a mob that is neither yours nor strong is shown while there is room, one row for its kind: it never
  -- takes a row from a cast under way, only from what is finished, and is the first to give its own up)
  local weak = not (mine or matters(unit))
  -- (an instant is a row when it matters: in a boss fight, or from your target, your focus, a boss frame, an elite
  -- or a rare. An ordinary mob's, with no bar and often many, only when you ask for them)
  if rec.kind == "instant" and weak and not s.instants and not (K.Fight.cur and K.Fight.cur.encounter) then return end
  -- (an instant used during a cast is told only as that cast ends: a row of what happened, where that is kept)
  if rec.kind == "instant" and not keeps() and K.Now() - rec.at > 0.3 then return end
  local key = (not mine) and ((rec.src or "?") .. "|" .. rec.kind) or nil
  local e = entryOf(rec)
  -- (the row it had is no longer its own: first told by its name plate and now by your target, your focus or a boss
  -- frame, a cast that matters; or an instant that turned out to be a channel's start, another kind of row)
  if e and ((mine and (e.key or e.weak)) or (e.key and key and e.key ~= key)) then
    if e.recs and e.n > 1 then
      e.peak = math.max(1, (e.peak or e.n) - 1)
      leave(e, rec)
      e = nil
    elseif mine then
      e.key, e.recs, e.weak, e.n = nil, nil, nil, 1
    else
      e.key, e.recs = key, { [rec] = true }
    end
  end
  if not e then
    -- (the crowd: one row for a kind of cast from a sort of mob, with a count)
    if key then
      for _, x in ipairs(S.list) do
        if x.key == key and not x.goAt and not x.done then
          x.recs[rec] = true
          x.n = x.n + 1
          x.peak = math.max(x.peak or 1, x.n)
          x.dirty = true
          return
        end
      end
    end
    -- (ten imps doing an instant in one moment are one row with a count, not ten. Only creatures of one name the
    -- game gave, each of them once, within a second and a half either way: two instants of one creature are two
    -- things it did, a boss on its name plate cleaving and then stomping, and are two rows; what has no name may be
    -- anything, and is never put together)
    if key and rec.src and rec.kind == "instant" then
      for i = #S.list, 1, -1 do
        local x = S.list[i]
        if x.key == key and x.units and not x.units[unit] and (x.done or x.goAt) and x.rec and x.rec.kind == "instant"
           and math.abs(rec.at - x.rec.at) <= 1.5 then
          x.units[unit] = true
          x.recs[rec] = true
          x.n = x.n + 1
          x.peak = math.max(x.peak or 1, x.n)
          x.dirty = true
          return
        end
      end
    end
    if weak and #S.list >= maxRows() then
      local done
      for i = 1, #S.list do if S.list[i].goAt or S.list[i].done then done = i break end end
      if not done then return end
    end
    e = { rec = rec, key = key, n = 1, recs = key and { [rec] = true } or nil, weak = weak or nil }
    -- (whose instant it is: another creature of its name may join the row, this one never twice)
    if key and rec.kind == "instant" then e.units = { [unit] = true } end
    -- (the rows stand in the order of the fight. An instant told only as the cast it was used in ends is older than
    -- what came since: it goes in at its own time, not under them)
    local at = #S.list + 1
    if rec.kind == "instant" then
      for i = #S.list, 1, -1 do
        local x = S.list[i]
        if ((x.rec and x.rec.at) or x.done or 0) <= rec.at then break end
        at = i
      end
    end
    table.insert(S.list, at, e)
    trim(e)
    e.len = K.Fight.Expect(rec)
  elseif rec.kind == "channel" or not e.len then
    -- (or a cast whose first token did not know whose it is: its second one may have said)
    e.len = K.Fight.Expect(rec)
  end
  e.name, e.tex = lookOf(rec, unit, spellID)
  e.dirty = true
  e.peak = math.max(e.peak or 1, e.n)
  -- (the session's count of rows made, by what the row is: one that was an instant for a moment and is a channel,
  -- its "succeeded" having come before its start, is counted as the channel)
  local made, as = K.session.rows, rec.kind == "instant" and "instant" or "cast"
  if e.counted ~= as then
    if e.counted then made[e.counted] = made[e.counted] - 1 end
    made[as] = made[as] + 1
    e.counted = as
  end
  e.goAt, e.done = nil, nil
  if rec.kind == "instant" then
    if keeps() then e.done = K.Now() else e.goAt = K.Now() + STAY end
  end
end
function S.Close(rec)
  local e = entryOf(rec)
  if not e then return end
  e.dirty = true
  if e.recs then
    if e.n > 1 then leave(e, rec) return end
    e.recs[rec] = nil
    e.n = 1
  end
  e.rec = rec
  -- (it stays, as what happened; or, where that is not kept, goes after a moment)
  if keeps() then e.done = K.Now() else e.goAt = K.Now() + (rec.how == "cut" and STAY_CUT or STAY) end
end
-- a debuff an enemy put on one of you (Auras, through the fight): a row of what happened
function S.Aura(note)
  if not S.frame or not S.on or not keeps() then return end
  local e = { aura = note, done = K.Now(), n = 1, dirty = true }
  S.list[#S.list + 1] = e
  K.session.rows.aura = K.session.rows.aura + 1
  trim(e)
end

-- a moment of the fight with no cast bar (Fight's own note of it: enemies appeared, the boss frames changed, one of
-- you died): a row of what happened. Told again when the note grows (more enemies, their names): the row says so
local told = setmetatable({}, { __mode = "k" }) -- (the notes that have had their row: one that gave it up has had it)
function S.Moment(kind, line)
  if not S.frame or not S.on or not keeps() or type(line) ~= "table" then return end
  for _, e in ipairs(S.list) do if e.note == line then e.dirty = true return end end
  if told[line] then return end
  told[line] = true
  local e = { note = line, kind = kind, done = K.Now(), n = 1, dirty = true }
  S.list[#S.list + 1] = e
  K.session.rows.moment = K.session.rows.moment + 1
  trim(e)
end
-- The fight's clock began anew (an encounter that began a moment after combat did: every client counts from the
-- encounter). What the overlay holds of the earlier fight goes, as the pull lets it go: all but a cast still under
-- way and what was seen since `since` (the pull's last three seconds, which it keeps). Those are timed anew
function S.Restart(since)
  for i = #S.list, 1, -1 do
    local e = S.list[i]
    local rec = e.rec
    local keep
    if rec then keep = not (e.done or e.goAt) or rec.at >= since
    elseif e.aura then keep = (e.done or 0) >= since
    else keep = false end
    if keep then e.dirty = true else table.remove(S.list, i) end
  end
end

-- casts under way that have no row get one where there is room: as the overlay comes on (the cast that began the
-- pull), and when a row has just gone
function adopt()
  if not S.on then return end
  -- (a cast known by two tokens is taken by your target, your focus or a boss frame before a name plate, and the
  -- oldest cast first: pairs() walks the tokens in no order)
  local by, order = {}, {}
  for unit, rec in pairs(K.Watch.open) do
    if not rec.atEnd and not entryOf(rec) and K.Watch.Shown(rec, unit) then
      local was = by[rec]
      if not was then order[#order + 1] = rec end
      if not was or (own(unit) and not own(was)) or (own(unit) == own(was) and unit < was) then by[rec] = unit end
    end
  end
  table.sort(order, function(a, b)
    if a.at ~= b.at then return a.at < b.at end
    return by[a] < by[b]
  end)
  for _, rec in ipairs(order) do S.Cast(rec, by[rec], nil) end
end
function S.Start()
  for i = #S.list, 1, -1 do S.list[i] = nil end
  for i = #S.next, 1, -1 do S.next[i] = nil end
  -- (a real fight ends the sample)
  S.demo = nil
  S.over, S.overKey, S.hideAt, S.phase, S.worth = nil, nil, nil, nil, nil
  S.on = wanted(K.Fight.cur)
  -- (nothing a cast already under way runs into may keep the overlay from coming on)
  local ok, err = pcall(adopt)
  if not ok then K.Err("the overlay: casts under way", err) end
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
  for i = #S.next, 1, -1 do S.next[i] = nil end
  local res = last and last.res
  local worth = res and res.keys[1] and (res.new > 0 or (last.fight and last.fight.encounter))
  S.over, S.overKey, S.hideAt, S.worth = nil, nil, nil, nil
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

----------------------------------------------------------------------------
-- showing
----------------------------------------------------------------------------
function S.Refresh()
  local f, s = S.frame, K.Settings()
  if not f then return end
  local fighting = (K.Fight.cur ~= nil and S.on) or S.demo ~= nil
  local lingering = S.hideAt ~= nil and K.Now() < S.hideAt
  f:SetShown((fighting or lingering or not s.locked) and true or false)
  f:EnableMouse((not s.locked or S.over) and true or false)
  S.line:EnableMouse((not s.locked) and true or false)
  S.Paint()
end

-- (ten paints a second: a row is put where it stands only when that is another place)
local function placeRow(r, parent, y)
  if r.ccY ~= y then
    r.ccY = y
    r:ClearAllPoints()
    r:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -y)
  end
  if not r:IsShown() then r:Show() end
end
local function hideRows(rows, from)
  for i = from, #rows do
    local r = rows[i]
    if r.entry or r:IsShown() then r:Hide(); r.entry = nil end
  end
end
local function fade(r, a)
  if r.ccAlpha ~= a then r.ccAlpha = a; r:SetAlpha(a) end
end
local function barWide(r, w)
  if r.ccBar ~= w then r.ccBar = w; r.bar:SetWidth(w) end
end
local function barShown(r, on)
  if r.ccBarOn ~= on then r.ccBarOn = on; r.bar:SetShown(on) end
end
-- a debuff's row: on whom ("Borgar", "Borgar +2", "3 of you") and how many times over
local function onWhom(note)
  local who = note.who
  local n = note.n or 1
  local words = who and (n > 1 and (who .. " +" .. (n - 1)) or who) or (n > 1 and (n .. " of you") or "")
  if note.stacks then words = words .. (words ~= "" and " " or "") .. "(" .. note.stacks .. ")" end
  return words
end
local function countdown(left)
  if left <= 0.5 then return "now" end
  if left >= 60 then return K.Clock(left) end
  return K.Secs(left)
end
-- what comes next on the timeline that runs: looked up twice a second, not every paint
local nextAt, nextM = 0, nil
local function lookAhead(cur, now, s)
  local m, state = K.Fight.Running()
  if now < nextAt and m == nextM then return m end
  nextAt, nextM = now + 0.5, m
  for i = #S.next, 1, -1 do S.next[i] = nil end
  -- (lines for what is to come are the addon's own reckoning, not something the game shows: only where they were
  -- asked for or are worth it: a boss, an elite or a rare, a timeline of yours or one you were sent. An ordinary
  -- mob's overlay is what it casts, nothing else)
  S.worth = m and (cur.encounter ~= nil or m.shared or m.boss or STRONG[m.class or ""] or K.Plan.Has(m)) and true or nil
  if S.worth and s.predict then
    for i, it in ipairs(K.Plan.Next(m, state, now - cur.start, HORIZON)) do
      if i > NEXTS then break end
      local spell = (it.a and it.a.id) or it.spell
      -- (an ability with no name of its own: what the game's cast bar called it, drawn)
      local look = it.a and not it.label and not it.a.id and not it.a.cands and K.LookOf(m, it.a) or nil
      local word, mark = K.Plan.ShortWord(it.act), K.Plan.MarkIcon(it.mark, 0)
      S.next[i] = { eta = it.eta, act = (word or mark ~= "") and ((word or "") .. (word and mark ~= "" and " " or "") .. mark) or nil,
                    mine = K.Plan.ForMe(it.aim, K.Me()), look = look,
                    label = it.label or (it.a and K.Learn.Name(it.a)) or (spell and C_Spell and K.Ask(C_Spell.GetSpellName, spell)) or "?",
                    tex = (it.icon and K.Window and K.Window.IconOf(it.icon)) or (spell and C_Spell and K.Ask(C_Spell.GetSpellTexture, spell)) or nil }
    end
  end
  return m
end

function S.Paint()
  local f, l = S.frame, S.line
  if not f then return end
  local cur, now, s = K.Fight.cur, K.Now(), K.Settings()
  if S.hideAt and now >= S.hideAt and not cur then
    S.hideAt, S.over = nil, nil
    f:SetShown((not s.locked) and true or false)
    f:EnableMouse((not s.locked) and true or false)
  end
  -- (the sample: sixteen seconds of a made-up fight, to see both overlays and a warning and to place them)
  local demo = S.demo
  if demo and (cur or now - demo.start > 16) then
    S.demo, demo = nil, nil
    for i = #S.list, 1, -1 do S.list[i] = nil end
    for i = #S.next, 1, -1 do S.next[i] = nil end
    f:SetShown(((cur ~= nil and S.on) or (S.hideAt ~= nil) or not s.locked) and true or false)
  end
  local fighting = (cur ~= nil and S.on) or demo ~= nil
  local unlocked = not s.locked
  local m
  if demo then
    cur = demo
    put(f.title, "Sample fight")
    put(f.clock, K.Clock(now - demo.start))
    S.DemoStep(now)
  elseif fighting then
    -- (what comes next is the addon's own reckoning from what it has stored: whatever it runs into there, the
    -- casts below are what the game shows now and are drawn all the same. Noted once a fight)
    local ok, got = pcall(lookAhead, cur, now, s)
    if ok then m = got
    else
      for i = #S.next, 1, -1 do S.next[i] = nil end
      if not cur.aheadErr then cur.aheadErr = true; K.Err("the overlay: what comes next", got) end
    end
    put(f.title, (cur.encounter and cur.encounter.name) or (m and m.name) or "")
    put(f.clock, K.Clock(now - cur.start))
  elseif S.over then
    put(f.title, S.overText or "")
    put(f.clock, "")
  else
    put(f.title, unlocked and "Casts: drag, then /ccombat lock" or "")
    put(f.clock, "")
  end

  -- the timeline: its head is the phase, its rows the next three
  local showLine = unlocked or demo ~= nil or (fighting and s.predict and S.worth and (#S.next > 0 or S.phase ~= nil)) or false
  if l:IsShown() ~= showLine then l:SetShown(showLine) end
  if showLine then
    put(l.title, (fighting and (S.phase or "Next")) or "Timeline: drag, then /ccombat lock")
    put(l.clock, "")
    local y, used = HEAD, 0
    if fighting then
      local t = now - cur.start
      local c = COLOR.next
      for _, n in ipairs(S.next) do
        used = used + 1
        local r = S.nrows[used]
        local look = n.look
        if not (look and has(look.tex) and not n.tex and pcall(r.icon.SetTexture, r.icon, look.tex)) then r.icon:SetTexture(n.tex or QUESTION) end
        if look and has(look.name) and pcall(r.name.SetText, r.name, look.name) then
          put(r.act, n.act and (n.act .. ": ") or "")
          -- (the action word before a drawn name takes its room from the name)
          local aw = type(r.act.GetStringWidth) == "function" and K.Plain(r.act:GetStringWidth()) or 0
          r.name:SetWidth(math.max(40, WIDTH - AT - ROW - 46 - (type(aw) == "number" and aw or 0)))
        else
          put(r.act, "")
          r.name:SetText(n.act and (n.act .. ": " .. n.label) or n.label)
          r.name:SetWidth(WIDTH - AT - ROW - 46)
        end
        r.name:SetTextColor(c[1], c[2], c[3])
        local left = n.eta - t
        put(r.at, K.Clock(math.max(0, n.eta)))
        put(r.count, "")
        put(r.who, "")
        put(r.when, countdown(left))
        r.bar:SetColorTexture(c[1], c[2], c[3], 0.9)
        barShown(r, true)
        barWide(r, math.max(1, math.floor((WIDTH - AT - ROW - 5) * math.max(0, math.min(1, 1 - left / 20)) + 0.5)))
        fade(r, n.mine and 1 or 0.45)
        placeRow(r, l, y)
        y = y + ROW
      end
    end
    hideRows(S.nrows, used + 1)
    l:SetHeight(y + 1)
  end

  -- the casts
  local y, used = HEAD, 0
  if fighting then
    local gone
    for i = #S.list, 1, -1 do
      local e = S.list[i]
      -- (a cast whose end was never told is let go at last: no row stays for ever)
      if not e.goAt and not e.done and not e.demoEnd and e.rec and not e.rec.atEnd and now - e.rec.at > STALE then e.goAt = now end
      -- ("Keep what happened" switched off in the middle of a fight: what had stayed goes, as it would have)
      if e.done and not e.goAt and not keeps() then e.goAt = e.done + STAY end
      if e.goAt and now >= e.goAt then table.remove(S.list, i); gone = true end
    end
    -- (a row has gone: a cast still under way that had none may have it)
    if gone and not demo then adopt() end
    local full = WIDTH - AT - ROW - 5
    for _, e in ipairs(S.list) do
      used = used + 1
      local r = S.rows[used]
      if not r then used = used - 1 break end
      local rec, note = e.rec, e.aura
      if note then
        -- a debuff on one of you: its own name and icon (plain), on whom, how many times over
        if r.entry ~= e or e.dirty or e.shownN ~= note.n or e.shownSt ~= note.stacks or e.shownWho ~= note.who then
          r.entry, e.dirty, e.shownN, e.shownSt, e.shownWho = e, nil, note.n, note.stacks, note.who
          put(r.act, "")
          r.icon:SetTexture(note.icon or QUESTION)
          r.name:SetText(note.name or "Debuff")
          local c = COLOR.aura
          r.name:SetTextColor(c[1], c[2], c[3])
          r.name:SetWidth(WIDTH - AT - ROW - 104)
          put(r.at, K.Clock(math.max(0, note.t or 0)))
          put(r.count, "")
          put(r.when, "")
          put(r.who, onWhom(note))
          r.you:SetAlpha(0)
        end
        barShown(r, false)
        fade(r, 0.75)
      elseif e.note then
        -- a moment with no cast bar: who appeared, who died
        if r.entry ~= e or e.dirty then
          local l = e.note
          r.entry, e.dirty = e, nil
          put(r.act, "")
          put(r.who, "")
          put(r.count, "")
          put(r.when, "")
          local dead = e.kind == "dead"
          r.icon:SetTexture(dead and SKULL or nil)
          r.name:SetText(dead and ((l.name or "Someone") .. " died") or e.kind == "adds" and K.AddsWords(l) or "The boss frames changed")
          local c = dead and COLOR.cut or COLOR.channel
          r.name:SetTextColor(c[1], c[2], c[3])
          r.name:SetWidth(WIDTH - AT - ROW - 8)
          put(r.at, K.Clock(math.max(0, l.t or 0)))
          r.you:SetAlpha(0)
        end
        barShown(r, false)
        fade(r, 0.75)
      else
        local over = e.goAt or e.done
        if r.entry ~= e or e.dirty then
          r.entry, e.dirty = e, nil
          put(r.act, "")
          put(r.who, "")
          -- (secrets go straight to the widgets; a refused call leaves the question mark and the kind's word)
          if not (has(e.tex) and pcall(r.icon.SetTexture, r.icon, e.tex)) then r.icon:SetTexture(QUESTION) end
          if not (has(e.name) and pcall(r.name.SetText, r.name, e.name)) then
            r.name:SetText(rec.kind == "instant" and "Instant" or rec.kind == "channel" and "Channel" or "Cast")
          end
          local cut = rec.how == "cut" and over
          local c = cut and COLOR.cut or COLOR[rec.kind] or COLOR.cast
          if cut then r.name:SetTextColor(c[1], c[2], c[3]) else r.name:SetTextColor(0.96, 0.96, 0.96) end
          r.bar:SetColorTexture(c[1], c[2], c[3], 0.9)
          -- (a crowd's row that is over says how many of them there were at most)
          local n = over and (e.peak or e.n) or e.n
          put(r.count, n > 1 and ("x" .. n) or "")
          r.name:SetWidth(WIDTH - AT - ROW - 70)
          put(r.at, K.Clock(math.max(0, rec.at - cur.start)))
          -- (aimed at you: your own target's, a boss's; a crowd's row is many casts and says nothing)
          if e.recs or over or not K.Warn then r.you:SetAlpha(0) else K.ShowIf(r.you, K.Warn.You(rec)) end
        end
        if over then
          put(r.when, rec.how == "cut" and "cut" or rec.kind == "instant" and "" or (rec.len and K.Secs(rec.len) or ""))
          if e.done then
            -- (what happened: it stays, dimmed, with no bar)
            barShown(r, false)
            fade(r, rec.how == "cut" and 0.8 or 0.6)
          else
            barShown(r, true)
            barWide(r, full)
            fade(r, math.max(0.25, math.min(1, (e.goAt - now) / 1.0)))
          end
        else
          local el = now - rec.at
          barShown(r, true)
          if e.len and e.len > 0 then
            put(r.when, K.Secs(math.max(0, e.len - el)))
            barWide(r, math.max(1, math.floor(full * math.min(1, el / e.len) + 0.5)))
          else
            put(r.when, K.Secs(el))
            barWide(r, full)
          end
          fade(r, 1)
        end
      end
      placeRow(r, f, y)
      y = y + ROW
    end
  end
  hideRows(S.rows, used + 1)
  f:SetHeight(y + 1)
end

-- /ccombat test (Options: Show a sample): made-up casts, three lines to come and one warning, so both overlays can
-- be looked at and placed without a fight. Nothing of it is learned or kept
local SCRIPT = {
  { 0.5, "cast", "Shadow Bolt Volley", 2.5 },
  { 1.5, "cast", "Fireball", 2.0, 12 },
  { 3.0, "warn", "Move: Flame Wave in 5 s" },
  { 4.5, "channel", "Drain Life", 4.0 },
  { 5.2, "aura", "Sunder Armor", "Borgar", 2 },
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
  S.next[3] = { eta = 75, act = "Kick", label = "Dark Mending", mine = false }
  S.frame:Show()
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
    elseif x[2] == "aura" then
      if keeps() then
        local e = { aura = { t = t, name = x[3], who = x[4], role = "tank", stacks = x[5], n = 1 }, done = now, n = 1, dirty = true }
        S.list[#S.list + 1] = e
        trim(e)
      end
    else
      local rec = { kind = x[2], at = now }
      local e = { rec = rec, n = x[5] or 1, peak = x[5] or 1, name = x[3], len = x[4], dirty = true, demoEnd = now + (x[6] or x[4]), demoCut = x[6] ~= nil }
      S.list[#S.list + 1] = e
      trim(e)
    end
  end
  for _, e in ipairs(S.list) do
    if e.demoEnd and now >= e.demoEnd and not e.goAt and not e.done then
      e.rec.atEnd, e.rec.how, e.rec.len = now, e.demoCut and "cut" or "done", (not e.demoCut) and e.len or nil
      e.dirty = true
      if keeps() then e.done = now else e.goAt = now + (e.demoCut and STAY_CUT or STAY) end
    end
  end
end

function S:Init()
  build()
  S.Refresh()
end
