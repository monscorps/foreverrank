-- SPDX-License-Identifier: GPL-3.0-or-later
-- The window's other pages (Window.lua is the frame, the list and the open line):
--   Tactic    the list as plain words: every reminder and every line that has a call, a marker, someone it is for or a
--             note, stretch by stretch. "Post to raid chat" says it before the pull (the leader, never in a fight);
--             "Copy" opens it as text to take elsewhere. What has no call yet is named in one last line, so nothing
--             learned is forgotten when the tactic is written.
--   A run     its pulls in order (Pull 1, 2, 3, the bosses by name), each with who was in it and what was cast when;
--             a pull can be removed.
--   Options   five groups that fold; a closed group says in one line where its settings stand.
local _, K = ...
local W = K.Window
local P, L, Look = K.Plan, K.Learn, K.Look
local C = Look.C
local label, button, valueButton, tick, edit = Look.Label, Look.Button, Look.Value, Look.Tick, Look.Edit
local SEP = W.SEP
local TEAL, WHITE, DIM, PINK = Look.Hex(C.TEAL), Look.Hex(C.WHITE), Look.Hex(C.DIM), Look.Hex(C.PINK)

----------------------------------------------------------------------------
-- the tactic
----------------------------------------------------------------------------
-- how a phase begins, in the raid's words (the Timeline's bar says how the addon knows it; the raid needs when)
local function tacticPhase(m, ph)
  if ph.how == "manual" then return "begins when the leader calls it" end
  if ph.how == "frames" then return "begins when the boss changes" end
  return W.PhaseWords(m, ph)
end
-- the list as words. Each entry: { kind = "title" | "bar" | "line" | "rest" | "none", view = for the window (colours,
-- the marker's picture), chat = for chat (the marker as the tag the game turns into its icon), plain = for anywhere
-- else (the marker as words) }. "rest" (what has no call yet) and "none" are the leader's own: never posted or copied
function W.Tactic(m)
  local out = {}
  local function add(kind, view, chat, plain) out[#out + 1] = { kind = kind, view = view, chat = chat or view, plain = plain or chat or view } end
  add("title", m.name, "Tactic: " .. m.name)
  -- (who is in the fight beside the boss, by the game's meter: for the one who writes the tactic, not posted)
  local crew = L.CrewWords(m, 6)
  if #crew > 0 then add("rest", "In its fights: " .. table.concat(crew, " · ")) end
  local rest, pending, said = {}, nil, 0
  -- one line of it: a reminder, or an ability with something decided for it. Its bar is said before it
  local function line(lead, name, every, act, aim, mark, note, mine, unnamed)
    if pending then
      add("bar", pending.phase and (pending.name .. ", " .. tacticPhase(m, pending.phase)) or pending.name)
      pending = nil
    end
    local call = P.ActionWord(act)
    local rhythm = every and (", every " .. K.Secs(every) .. " s") or ""
    local function tail(markWords, colour)
      local t = ""
      if call or markWords then t = ": " .. (call and (colour and (WHITE .. call .. "|r") or call) or "") .. ((call and markWords) and " " or "") .. (markWords or "") end
      if aim then t = t .. " · " .. (colour and (TEAL .. "for " .. W.ForWords(aim) .. "|r") or ("for " .. W.ForWords(aim))) end
      if note then t = t .. " · " .. note end
      return t
    end
    local word = P.MarkWord(mark)
    add("line",
      DIM .. lead .. "|r" .. (mine and PINK or WHITE) .. name .. "|r" .. DIM .. rhythm .. "|r" .. tail(mark and P.MarkIcon(mark, 12) or nil, true)
        -- (a name the game only shows on its cast bar is not the addon's to say: the raid would read "Unnamed ...")
        .. (unnamed and (PINK .. " · name it first: its cog on the Timeline|r") or ""),
      lead .. name .. rhythm .. tail(mark and P.MarkTag(mark) or nil),
      lead .. name .. rhythm .. tail(word and ("(" .. word:lower() .. ")") or nil))
    said = said + 1
  end
  local function nameless(a, s) return not (s and s.label) and W.AbilityName(a):find("^Unnamed ") ~= nil end
  -- (a stretch's lines are gathered and said in the order of their time there: what came before and comes again in a
  -- phase stands among that phase's own lines, at its time in it)
  local items = {}
  local function flush()
    table.sort(items, function(x, y)
      if (x.at == nil) ~= (y.at == nil) then return x.at ~= nil end
      if x.at ~= y.at then return (x.at or 0) < (y.at or 0) end
      return x.n < y.n
    end)
    for _, it in ipairs(items) do line(it.lead, it.name, it.every, it.act, it.aim, it.mark, it.note, it.mine, it.unnamed) end
    items = {}
  end
  for _, row in ipairs(W.Model(m)) do
    if row.kind == "bar" then
      flush()
      if row.plain then break end -- (what cannot be timed is no part of a tactic)
      pending = row
      for _, st in ipairs(row.stillList or {}) do
        local act, aim, mark = W.LineSet(m, { a = st.a })
        local s = P.Ability(m, st.a)
        if act or mark or aim or (s and s.note) then
          items[#items + 1] = { at = st.at, n = #items + 1, lead = st.at and ("+" .. K.Clock(st.at) .. " ") or "", name = (s and s.label) or W.AbilityName(st.a),
                                every = st.every, act = act, aim = aim, mark = mark, note = s and s.note, mine = false, unnamed = nameless(st.a, s) }
        end
      end
    elseif not row.new and not row.newsp and not row.off and not row.slim then
      local act, aim, mark = W.LineSet(m, row)
      local s = row.a and P.Ability(m, row.a) or nil
      local name = W.LineName(m, row)
      local every
      if row.ev then every = row.ev.every
      else local tm = L.Timer(row.a); every = tm and tm.regular and tm.mid or nil end
      if row.ev or act or mark or aim or (s and s.note) then
        items[#items + 1] = { at = row.at, n = #items + 1, lead = row.at and ((row.inPhase and "+" or "") .. K.Clock(row.at) .. " ") or "", name = name,
                              every = every, act = act, aim = aim, mark = mark, note = s and s.note, mine = row.ev ~= nil,
                              unnamed = row.a ~= nil and nameless(row.a, s) }
      else
        rest[#rest + 1] = name .. (every and (" (every " .. K.Secs(every) .. " s)") or "")
      end
    end
  end
  flush()
  if said == 0 then
    add("none", "No tactic yet. On the Timeline, give the lines that matter a call with their one button: they are gathered here as plain words, to post before the pull or to copy.")
  end
  if #rest > 0 then add("rest", "No call yet: " .. table.concat(rest, ", ")) end
  return out, said
end
local function tacRow(i)
  local r = W.tacRows[i]
  if r then return r end
  r = label(W.child, "ink", "LEFT", true)
  r.mayCut = true
  W.tacRows[i] = r
  return r
end
function W.PaintTactic(m)
  local width = W.RW()
  local lines = W.Tactic(m)
  W.HideLists("tac")
  local y, n = 4, 0
  for _, t in ipairs(lines) do
    n = n + 1
    local r = tacRow(n)
    r.kind = t.kind
    local x = (t.kind == "line") and 12 or 0
    if t.kind == "bar" then y = y + 8 end
    if t.kind == "rest" or t.kind == "none" then y = y + 10 end
    Look.Color(r, (t.kind == "title" or t.kind == "bar") and C.WHITE or ((t.kind == "rest" or t.kind == "none") and C.DIM or C.INK))
    r:ClearAllPoints()
    r:SetPoint("TOPLEFT", x, -y)
    y = y + Look.Tall(r, t.view, width - x - 4, 4) + 4
    r:Show()
  end
  for i = n + 1, #W.tacRows do W.tacRows[i]:Hide() end
  W.scroll:Fit(math.max(10, y + 6), W.viewH)
end
local function note(text, good)
  W.note, W.noteUntil, W.noteGood = text, K.Now() + 8, good and true or nil
  W.Refresh()
end
-- a line too long for one chat line, as several: cut where a part of it ends (" · "), else between words; what
-- follows begins with "..."
local function chatLines(text, out)
  local MOST = 240
  while #text > MOST do
    local cut, from = nil, 1
    while true do
      local i = text:find(" · ", from, true)
      if not i or i > MOST then break end
      cut, from = i, i + 1
    end
    if not cut then cut = text:sub(1, MOST):match(".*()%s") end
    if not cut or cut < 20 then
      -- (no place to cut: between characters, never inside one)
      cut = MOST
      while cut > 1 and (text:byte(cut) or 0) >= 128 and (text:byte(cut) or 0) < 192 do cut = cut - 1 end
    end
    out[#out + 1] = text:sub(1, cut - 1)
    text = "... " .. (text:sub(cut):gsub("^%s*·?%s*", "", 1))
  end
  out[#out + 1] = text
end
-- the tactic said in the group's chat: a line each, a third of a second apart, all in the channel it began in; what
-- cannot go says why
function W.PostTactic()
  local m = W.Mob()
  if not m or W.posting then return end
  local all, said = W.Tactic(m)
  if said == 0 then note("Nothing to post yet: give a line a call first.") return end
  local lines = {}
  for _, t in ipairs(all) do if t.kind ~= "rest" and t.kind ~= "none" then chatLines(t.chat, lines) end end
  local MOST = 24
  if #lines > MOST then
    local more = #lines - (MOST - 1)
    for i = #lines, MOST, -1 do lines[i] = nil end
    lines[MOST] = "(and " .. more .. " more lines)"
  end
  local chan = K.InRaid() and "RAID" or "PARTY"
  local where = chan == "RAID" and "raid" or "party"
  local i, sent = 0, 0
  W.posting = true
  local function step()
    i = i + 1
    if i > #lines then
      W.posting = nil
      note("Posted to " .. where .. " chat: " .. sent .. " lines", true)
      return
    end
    local ok, why = K.Warn.Line(lines[i], chan)
    if not ok then
      W.posting = nil
      note(tostring(why) .. (sent > 0 and (" " .. sent .. " of " .. #lines .. " lines went out.") or ""))
      return
    end
    sent = sent + 1
    K.After(0.35, step, "the tactic: its next line")
  end
  step()
end
-- text to copy: its own small window over this one, the text selected (the tactic; the report to send)
function W.CopyText(title, text)
  local f = W.copyBox
  if not f then
    f = Look.Frame("Frame", "CuteCombatCopy", UIParent)
    W.copyBox = f
    f:SetFrameStrata("DIALOG")
    f:EnableMouse(true)
    Look.Skin(f, C.BG)
    f.title = label(f, "head")
    f.title:SetPoint("TOPLEFT", 12, -9)
    f.close = button(f, "x", 22, function() f:Hide() end, "text to copy: close")
    f.close:SetPoint("TOPRIGHT", -5, -5)
    -- (a box of several lines grows with its text whatever height it is given: it is the child of a scroll, as the
    -- game's own are, and the scroll shows the part that fits)
    f.box = edit(f, 444, 6000)
    if f.box.SetMultiLine then f.box:SetMultiLine(true) end
    f.scroll = Look.Scroll(f, f.box)
    f.scroll:SetPoint("TOPLEFT", 12, -34)
    f.scroll:SetPoint("BOTTOMRIGHT", -24, 30)
    f.box:SetScript("OnEscapePressed", function() f:Hide() end)
    f.box:SetScript("OnSizeChanged", function(_, _, h) f.scroll:Fit(tonumber(h) or 0, f.viewH or 0) end)
    f.hint = label(f, "dim")
    f.hint:SetPoint("BOTTOMLEFT", 12, 9)
    f.hint:SetText("Ctrl+C copies it (Cmd+C on a Mac). Esc closes.")
  end
  f.title:SetText(title)
  -- (its height: what the text is reckoned to take, 440 at most; the text itself may be taller and scrolls)
  local need = 10
  for _, line in ipairs(text) do need = need + 15 * math.max(1, math.ceil(#line * 6 / 430)) end
  local h = math.max(60, math.min(440, need))
  f.viewH = h
  f:SetSize(480, h + 34 + 30)
  f.box:SetWidth(444)
  f.box:SetText(table.concat(text, "\n"))
  f.scroll:Fit(need, h)
  f:ClearAllPoints()
  f:SetPoint("CENTER", W.frame or UIParent, "CENTER", 0, 0)
  f:Show()
  if f.box.SetFocus then f.box:SetFocus() end
  if f.box.HighlightText then f.box:HighlightText() end
end
function W.CopyTactic()
  local m = W.Mob()
  if not m then return end
  local text = {}
  for _, t in ipairs(W.Tactic(m)) do if t.kind ~= "none" and t.kind ~= "rest" then text[#text + 1] = t.plain end end
  W.CopyText("The tactic as text", text)
end
-- the report to send: what the game let the addon read, this session's counts, the errors (Diag.Report)
-- (it stands on its own: asked for by /ccombat report it needs nothing of the window, which may be what is broken)
function W.CopyReport()
  W.CopyText("A report to send", K.Diag.Report())
end
-- the Tactic view's two buttons, where "Add a phase" stands on the Timeline
function W.BuildTactic(body)
  -- (and Options' one button of its own, beside the version: the report to copy and send)
  W.report = button(body, "Copy a report", 110, function() W.CopyReport() end, "options: copy a report")
  W.report:SetPoint("TOPRIGHT", -20, -26)
  W.report:Hide()
  W.copy = button(body, "Copy", 56, function() W.CopyTactic() end, "the tactic: copy")
  W.copy:SetPoint("TOPRIGHT", -20, -50)
  W.post = button(body, "Post to raid chat", 130, function() W.PostTactic() end, "the tactic: post")
  W.post:SetPoint("TOPRIGHT", -82, -50)
  W.copy:Hide(); W.post:Hide()
end
function W.TacticBar(on)
  if not W.post then return end
  -- (Copy is anyone's; Post only where it can post: the group's leader, a raid's assistants)
  W.copy:SetShown(on); W.post:SetShown(on and K.InGroup() and K.Leads())
  if on then W.post:SetText(K.InRaid() and "Post to raid chat" or "Post to party chat") end
end

----------------------------------------------------------------------------
-- a run's pulls: Pull 1, 2, 3, ... each with who was in it and what was cast when; a pull can be removed
----------------------------------------------------------------------------
-- (a pull's head is a button: a press opens that pull's lines, one pull at a time; the newest is open at first. A
-- run of eighty pulls is eighty rows and one pull's lines, never every line of every pull)
local function runRow(i)
  local r = W.runRows[i]
  if r then return r end
  r = CreateFrame("Frame", nil, W.child)
  r.band = Look.Fill(r, "BACKGROUND", C.PANEL)
  r.band:SetAllPoints()
  r.at = label(r, "ink", "RIGHT")
  r.at:SetPoint("LEFT", 0, 0)
  r.at:SetWidth(44)
  r.text = label(r, "text")
  r.text:SetPoint("LEFT", 54, 0)
  r.text.mayCut = true
  r.who = label(r, "dim", "RIGHT")
  r.who:SetPoint("RIGHT", -2, 0)
  r.who:SetWidth(140)
  r.who.mayCut = true
  r.open = CreateFrame("Button", nil, r)
  r.open:SetPoint("TOPLEFT", 0, 0)
  r.open:SetPoint("BOTTOMRIGHT", -154, 0)
  r.open.hi = r.open:CreateTexture(nil, "HIGHLIGHT")
  r.open.hi:SetAllPoints()
  r.open.hi:SetColorTexture(1, 1, 1, 0.05)
  r.sign = label(r.open, "dimtext")
  r.sign:SetPoint("LEFT", 8, 0)
  r.head = label(r.open, "head")
  r.head:SetPoint("LEFT", 24, 0)
  r.head.mayCut = true
  r.open:SetScript("OnClick", K.Safe(function()
    local rn = W.Run()
    if not (rn and r.pull) then return end
    W.runOpen = W.runOpen or {}
    W.runOpen[rn.id] = (r.isOpen and 0) or r.pull
    W.Refresh()
  end, "pulls: open a pull"))
  r.len = label(r, "dim", "RIGHT")
  r.len:SetPoint("RIGHT", -78, 0)
  r.len:SetWidth(70)
  r.remove = button(r, "Remove", 70, function()
    local rn = W.Run()
    if rn and r.pull then
      K.Runs.Remove(rn.id, r.pull)
      if W.runOpen then W.runOpen[rn.id] = nil end
      W.Refresh()
    end
  end, "pulls: remove a pull")
  r.remove:SetPoint("RIGHT", 0, 0)
  W.runRows[i] = r
  return r
end
function W.PaintRun(rn)
  local width = W.RW()
  local n = 0
  local db = K.DB()
  W.HideLists("run")
  local openAt = W.runOpen and W.runOpen[rn.id]
  if openAt == nil then openAt = #rn.pulls end
  local function at(r)
    r:ClearAllPoints()
    r:SetPoint("TOPLEFT", 0, -(n - 1) * 24)
    r:SetSize(width, 22)
    r.text:SetWidth(width - 54 - 150)
    r.head:SetWidth(width - 154 - 28)
  end
  for pi, pull in ipairs(rn.pulls) do
    n = n + 1
    local r = runRow(n)
    at(r)
    r.pull, r.isOpen = pi, pi == openAt
    local names = {}
    for i, mb in ipairs(pull.mobs) do if i <= 3 then names[#names + 1] = mb.name end end
    if #pull.mobs > 3 then names[#names + 1] = "+" .. (#pull.mobs - 3) end
    r.sign:SetText(r.isOpen and "-" or "+")
    r.head:SetText(K.Runs.Title(rn, pi) .. (pull.boss and "" or (": " .. table.concat(names, ", "))))
    r.len:SetText((pull.boss and (pull.kill and "kill " or "wipe ") or "") .. K.Clock(pull.dur))
    r.band:Show(); r.open:Show(); r.len:Show(); r.remove:Show()
    r.at:Hide(); r.text:Hide(); r.who:Hide()
    r:Show()
    for _, line in ipairs(r.isOpen and pull.lines or {}) do
      n = n + 1
      local x = runRow(n)
      at(x)
      x.pull, x.isOpen = nil, nil
      x.band:Hide(); x.open:Hide(); x.len:Hide(); x.remove:Hide()
      x.at:Show(); x.text:Show(); x.who:Show()
      x.at:SetText(K.Clock(line.t))
      x.who:SetText("")
      if line.dead then
        x.text:SetText(line.dead .. " died"); Look.Color(x.text, C.BAD)
      elseif line.mark then
        x.text:SetText(line.mark == "Mark" and "Your mark" or ("Your mark: " .. line.mark)); Look.Color(x.text, C.PINK)
      elseif line.phase then
        x.text:SetText(line.phase .. " began"); Look.Color(x.text, C.WHITE)
      elseif line.adds or line.frames then
        x.text:SetText(line.adds and K.AddsWords(line) or "The boss frames changed")
        Look.Color(x.text, C.TEAL)
      else
        local mb = pull.mobs[line.m or 0]
        local m = mb and db.mobs[mb.key] or nil
        local a = m and W.AbilityByK(m, line.k) or nil
        local s = a and P.Ability(m, a) or nil
        Look.Color(x.text, C.INK)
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
  W.scroll:Fit(math.max(10, n * 24), W.viewH)
end

----------------------------------------------------------------------------
-- Options: five groups that fold; a closed group says in one line where its settings stand
----------------------------------------------------------------------------
local WHERE = { { "always", "Always" }, { "instance", "In dungeons and raids" }, { "boss", "Boss fights only" }, { "never", "Never" } }
local ROWS = { { 3, "3" }, { 5, "5" }, { 8, "8" }, { 12, "12" } }
local CHAT_WHAT = { { "act", "Lines with a call, and phases" }, { "mine", "My reminders and phases" }, { "all", "Everything on the timeline" } }
local CHAT_CHAN = { { "RAID", "Raid chat" }, { "RAID_WARNING", "Raid warning" } }
local CHAT_GAP = { { 0, "No gap" }, { 3, "3 s" }, { 5, "5 s" }, { 10, "10 s" } }
local ROLES = { { "auto", "What the game says" }, { "tank", "Tank" }, { "healer", "Healer" }, { "dps", "Damage dealer" } }
function W.BuildOptions(v)
  local s = K.Settings
  local textOf, choose = W.TextOf, W.Choose
  local function group(key, name, summary)
    local g = { key = key, items = {}, y = 4 }
    g.head = CreateFrame("Button", nil, v)
    g.head:SetSize(W.RW(), 26)
    g.head:SetScript("OnClick", K.Safe(function() W.optOpen = (W.optOpen ~= key) and key or nil; W.Refresh() end, "options: a group"))
    g.head.hi = g.head:CreateTexture(nil, "HIGHLIGHT")
    g.head.hi:SetAllPoints()
    g.head.hi:SetColorTexture(1, 1, 1, 0.04)
    g.rule = Look.Fill(g.head, "ARTWORK", C.LINE)
    g.rule:SetHeight(1)
    g.rule:SetPoint("BOTTOMLEFT", 0, 0)
    g.rule:SetPoint("BOTTOMRIGHT", 0, 0)
    g.sign = label(g.head, "dimtext"); g.sign:SetPoint("LEFT", 6, 0)
    g.name = label(g.head, "head"); g.name:SetPoint("LEFT", 22, 0); g.name:SetText(name)
    g.sum = label(g.head, "dim"); g.sum:SetPoint("LEFT", 112, 0); g.sum.mayCut = true
    g.box = CreateFrame("Frame", nil, v)
    g.summary = summary
    W.optGroups[#W.optGroups + 1] = g
    return g
  end
  local function row(g, text, options, key, w, after)
    local l = label(g.box, "small")
    l:SetPoint("TOPLEFT", 22, -g.y - 5)
    l:SetText(text)
    local b = valueButton(g.box, w or 210, function(self)
      choose(self, options, function() return s()[key] end, function(val) s()[key] = val; if after then after() end end)
    end, "options: " .. text)
    b:SetPoint("TOPLEFT", 172, -g.y)
    b.Sync = function(self) self:SetText(textOf(options, s()[key])) end
    g.items[#g.items + 1] = b
    g.y = g.y + 26
  end
  local function check(g, text, key, after)
    local c = tick(g.box, text, function() return s()[key] end, function(val) s()[key] = val end, "options: " .. text,
      function() if after then after() end; W.Refresh() end)
    c:SetPoint("TOPLEFT", 22, -g.y - 3)
    g.items[#g.items + 1] = c
    g.y = g.y + 26
  end
  local strip = function() K.Strip.Refresh() end
  local g = group("overlay", "The overlays", function(x)
    return textOf(WHERE, x.where) .. SEP .. (x.rows or 8) .. " rows" .. (x.keep ~= false and (SEP .. "what happened stays") or "") .. (x.instants and (SEP .. "instants") or "") .. (x.predict and (SEP .. "the timeline") or "")
  end)
  row(g, "Show them", WHERE, "where", 180, strip)
  row(g, "Rows", ROWS, "rows", 60, strip)
  check(g, "Keep what happened: finished casts, debuffs on you", "keep", strip)
  check(g, "Ordinary mobs' instants outside boss fights too", "instants", strip)
  check(g, "The timeline overlay: what comes next", "predict", strip)
  local move = button(g.box, "", 150, function() s().locked = not s().locked; K.Strip.Refresh(); W.Refresh() end, "options: move the overlays")
  move:SetPoint("TOPLEFT", 22, -g.y - 2)
  move.Sync = function(self) self:SetText(s().locked and "Move the overlays" or "Lock the overlays") end
  g.items[#g.items + 1] = move
  local sample = button(g.box, "Show a sample", 118, function() K.Strip.Demo() end, "options: a sample")
  sample:SetPoint("TOPLEFT", 180, -g.y - 2)
  g.y = g.y + 30
  g = group("general", "General", function(x)
    return (x.role == "auto" and "Role from the game" or textOf(ROLES, x.role)) .. SEP .. (x.sound and "sound" or "no sound")
      .. (x.say and (SEP .. "chat line") or "") .. (x.minimap and (SEP .. "minimap button") or "")
  end)
  row(g, "My role", ROLES, "role", 170)
  check(g, "A sound with a warning", "sound")
  check(g, "A chat line after a fight that taught something", "say")
  check(g, "Minimap button", "minimap", function() if K.Minimap then K.Minimap.Update() end end)
  g = group("group", "My group", function(x)
    return (x.takeShared and (x.follow and "Takes and follows timelines" or "Takes timelines") or "Takes no timelines")
      .. SEP .. (x.autoSend and "sends by itself" or "sends by hand") .. SEP .. (x.pool and "shares pulls" or "keeps pulls")
  end)
  check(g, "Take timelines my group sends me", "takeShared")
  check(g, "Follow my leader's over my own", "follow")
  check(g, "Send my timelines by themselves", "autoSend", function()
    local m = W.Mob()
    if s().autoSend and m and not m.shared and P.Has(m) then K.Share.Changed(m) end
  end)
  check(g, "Send what my game saw of a boss pull to my raid's leaders", "pool")
  g = group("chat", "Group chat", function(x)
    return textOf(CHAT_WHAT, x.chatWhat) .. SEP .. (x.chatChannel == "RAID_WARNING" and "raid warning" or "raid chat")
      .. SEP .. ((x.chatGap or 0) > 0 and (x.chatGap .. " s apart") or "no gap")
  end)
  local hint = label(g.box, "dim")
  hint:SetPoint("TOPLEFT", 22, -g.y - 2)
  hint:SetText("For a leader and assistants: what is said in chat during a fight.")
  g.y = g.y + 22
  row(g, "What is said", CHAT_WHAT, "chatWhat", 230)
  row(g, "In a raid, as", CHAT_CHAN, "chatChannel", 130)
  row(g, "Between two lines", CHAT_GAP, "chatGap", 90)
  g = group("forget", "Forgetting", function()
    local n = 0
    for _ in pairs(K.DB().mobs) do n = n + 1 end
    local got = K.Share.Count()
    return (n == 1 and "1 mob or boss learned" or (n .. " mobs and bosses learned")) .. (got > 0 and (SEP .. got .. (got == 1 and " timeline received" or " timelines received")) or "")
  end)
  local got = button(g.box, "", 220, function() K.Share.ForgetAll(); W.key = nil; W.Refresh() end, "options: forget received timelines")
  got:SetPoint("TOPLEFT", 22, -g.y - 2)
  got.Sync = function(self)
    local n = K.Share.Count()
    self:SetText("Forget " .. n .. " received " .. (n == 1 and "timeline" or "timelines"))
    self:SetShown(n > 0)
  end
  g.items[#g.items + 1] = got
  local all = button(g.box, "Forget everything learned", 200, function()
    if StaticPopup_Show then StaticPopup_Show("CUTECOMBAT_FORGET_ALL") end
  end, "options: forget all")
  all:SetPoint("TOPLEFT", 22, -g.y - 30)
  g.y = g.y + 58
  if StaticPopupDialogs then
    StaticPopupDialogs.CUTECOMBAT_FORGET_ALL = {
      text = "Forget every mob and boss Cute Combat has learned, and your timelines for them?", button1 = YES or "Yes", button2 = NO or "No",
      OnAccept = K.Safe(function() L.ForgetAll(K.DB()); W.key = nil; W.Refresh() end, "forget all"),
      timeout = 0, whileDead = true, hideOnEscape = true,
    }
  end
end
function W.PaintOptions()
  local y = 0
  local x = K.Settings()
  local width = W.RW()
  for _, g in ipairs(W.optGroups) do
    local open = W.optOpen == g.key
    g.head:ClearAllPoints()
    g.head:SetPoint("TOPLEFT", 0, -y)
    g.head:SetWidth(width)
    g.sign:SetText(open and "-" or "+")
    g.sum:SetText(open and "" or g.summary(x))
    g.sum:SetWidth(width - 116)
    y = y + 28
    g.box:SetShown(open)
    if open then
      g.box:ClearAllPoints()
      g.box:SetPoint("TOPLEFT", 0, -y)
      g.box:SetSize(width, g.y)
      for _, it in ipairs(g.items) do it:Sync() end
      y = y + g.y + 6
    end
  end
  W.optBox:SetWidth(width)
  W.optScroll:Fit(math.max(10, y), W.viewH)
end
