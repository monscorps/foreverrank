-- SPDX-License-Identifier: GPL-3.0-or-later
-- Plan: your own timeline for a mob or a boss, kept with what was learned about it (m.plan). No client calls (tested
-- alone). A timeline is made of:
--   the mob's own abilities, each on it by default (melee and damage with no cast never are): from what was learned,
--     "first at 1:00, then every 18 s"; you may take one off, rename it, and give it an action (Move, Spread, ...)
--   your own events: a name, a time since the pull (or since a phase began), once or every N seconds, an action
--   phases: a name and how it begins: at a time, when one of the mob's abilities is first cast, or by hand
-- The client hides a boss's health from addons, so no phase can begin "at 30%": by time, by an ability, or by hand.
-- At lead seconds before a thing on the timeline, Due() hands it out once: the fight warns you and, if you chose so,
-- tells your group's chat.
local _, K = ...
local P = {}
K.Plan = P

P.ACTIONS = {
  { "move", "Move" }, { "group", "Group up" }, { "spread", "Spread" }, { "dispel", "Dispel" }, { "stop", "Stop casting" },
  { "turn", "Turn away" }, { "taunt", "Taunt" }, { "defend", "Damage reduction" }, { "potion", "Potion" },
  { "kick", "Interrupt" }, { "heal", "Heal" }, { "adds", "Adds" },
}
local WORD = {}
for _, a in ipairs(P.ACTIONS) do WORD[a[1]] = a[2] end
function P.ActionWord(key) return key and WORD[key] or nil end
-- (the overlay's rows are narrow: one word there)
local SHORT = { group = "Group", stop = "Stop", turn = "Turn", defend = "Defend", kick = "Kick" }
function P.ShortWord(key) return key and (SHORT[key] or WORD[key]) or nil end

-- who a line of the timeline is for: nobody named (everyone), a role, or one player ("p:Name"). The loud warning is
-- shown only to those it is for; the others see it dimmed on the overlay. A player whose role the game does not say
-- (and who has not said it in Options) gets every role's
P.AIMS = { { "tank", "Tanks" }, { "healer", "Healers" }, { "dps", "Damage dealers" } }
-- a marker on a line: one of the raid's eight, by its number. It is a word of the call, never an action: the addon
-- places no marker and marks nobody. "Move" with the green one reads "Move [green triangle]" on screen and in chat,
-- where the game turns {rt4} into the icon for everyone, with the addon or without
P.MARKS = { "Yellow star", "Orange circle", "Purple diamond", "Green triangle", "Silver moon", "Blue square", "Red cross", "White skull" }
function P.Mark(v) return type(v) == "number" and v >= 1 and v <= 8 and v == math.floor(v) and v or nil end
function P.MarkWord(v) return P.Mark(v) and P.MARKS[v] or nil end
function P.MarkPath(v) return P.Mark(v) and ("Interface\\TargetingFrame\\UI-RaidTargetingIcon_" .. v) or nil end
function P.MarkIcon(v, size) return P.Mark(v) and ("|T" .. P.MarkPath(v) .. ":" .. (size or 0) .. "|t") or "" end
function P.MarkTag(v) return P.Mark(v) and ("{rt" .. v .. "}") or "" end
local AIM_WORD = {}
for _, a in ipairs(P.AIMS) do AIM_WORD[a[1]] = a[2] end
-- A rotation is an aim too: "r:Brann,Orren,Tove" goes round those players, one a time the line comes (an event's
-- first, second, third time; an ability's first, second, third cast of the pull): interrupts and taunts in turn.
function P.Rotation(aim)
  local list = type(aim) == "string" and aim:match("^r:(.+)$")
  if not list then return nil end
  local out = {}
  for name in list:gmatch("[^,]+") do out[#out + 1] = name end
  return #out > 0 and out or nil
end
-- whom a line is for the n-th time it comes (n from 0): a rotation's turn, else the aim itself
function P.AimAt(aim, n)
  local rot = P.Rotation(aim)
  if not rot then return aim end
  return "p:" .. rot[(n or 0) % #rot + 1]
end
function P.AimWord(aim)
  if not aim then return nil end
  if AIM_WORD[aim] then return AIM_WORD[aim] end
  local rot = P.Rotation(aim)
  if rot then return table.concat(rot, " > ") end
  return aim:match("^p:(.+)$")
end
function P.ForMe(aim, me)
  if not aim then return true end
  local name = aim:match("^p:(.+)$")
  if name then return me ~= nil and me.name == name end
  if not (me and me.role) then return true end
  return me.role == aim
end
function P.Get(m)
  if type(m.plan) ~= "table" then m.plan = {} end
  local p = m.plan
  if type(p.events) ~= "table" then p.events = {} end
  if type(p.phases) ~= "table" then p.phases = {} end
  if type(p.abil) ~= "table" then p.abil = {} end
  if p.chat == nil then p.chat = false end
  if type(p.lead) ~= "number" then p.lead = 5 end
  return p
end
-- whether a mob has anything of your own on its timeline (a plan worth showing as "yours")
function P.Has(m)
  local p = type(m.plan) == "table" and m.plan or nil
  if not p then return false end
  return #(p.events or {}) > 0 or #(p.phases or {}) > 0 or next(p.abil or {}) ~= nil
end

-- "1:20", "80", "1.5m": seconds, nil when it is no time
function P.ParseTime(text)
  if type(text) ~= "string" then return nil end
  text = text:gsub("%s", "")
  local m, s = text:match("^(%d+):(%d%d?)$")
  if m then return tonumber(m) * 60 + tonumber(s) end
  local n = tonumber(text)
  if n and n >= 0 then return n end
  return nil
end

----------------------------------------------------------------------------
-- editing: every change stamps the plan (edited), so a timeline you were sent after it is the newer one, and one
-- you changed after it came is; and tells Share, which sends it on for a leader who asked for that
----------------------------------------------------------------------------
function P.Touch(m)
  local p = P.Get(m)
  -- (warnings are on from your first change to a timeline, never from a look at it)
  if p.warn == nil then p.warn = true end
  p.edited = K.Time and K.Time() or 0
  p.rev = (p.rev or 0) + 1
  if K.Share and K.Share.Changed then K.Share.Changed(m) end
end
local function nextId(p)
  p.nextId = (p.nextId or 0) + 1
  return p.nextId
end
-- an ability's own settings on the timeline: { off, act, label }
function P.Ability(m, a, make)
  local p = P.Get(m)
  local s = p.abil[a.k]
  if not s and make then s = {}; p.abil[a.k] = s end
  return s
end
-- (a debuff that lands with no cast seen, "aura", is timed by its landing as an instant is by its use)
function P.CanTime(a) return a.kind == "cast" or a.kind == "instant" or a.kind == "channel" or a.kind == "aura" end
function P.AbilityOn(m, a)
  if not P.CanTime(a) then return false end
  local s = P.Ability(m, a)
  return not (s and s.off)
end
function P.SetAbility(m, a, field, value)
  local s = P.Ability(m, a, true)
  s[field] = value
  if next(s) == nil then P.Get(m).abil[a.k] = nil end
  P.Touch(m)
end
-- an event of your own: { name, at, every, phase, act }. Returns it, or nil and why
function P.AddEvent(m, e)
  local p = P.Get(m)
  if type(e.name) ~= "string" or e.name:gsub("%s", "") == "" then return nil, "Give it a name." end
  if type(e.at) ~= "number" or e.at < 0 or e.at > 7200 then return nil, "A time like 1:20 or 80." end
  if e.every ~= nil and (type(e.every) ~= "number" or e.every < 2) then return nil, "Every how many seconds? 2 or more, or leave it empty." end
  if #p.events >= 60 then return nil, "60 events at most." end
  local ev = { id = nextId(p), name = e.name:sub(1, 60), at = e.at, every = e.every, phase = e.phase, act = e.act, aim = e.aim, mark = P.Mark(e.mark) }
  p.events[#p.events + 1] = ev
  P.Touch(m)
  return ev
end
-- change an event of your own in place: the same checks as a new one. true, or false and why
function P.UpdateEvent(m, id, e)
  local p = P.Get(m)
  if type(e.name) ~= "string" or e.name:gsub("%s", "") == "" then return false, "Give it a name." end
  if type(e.at) ~= "number" or e.at < 0 or e.at > 7200 then return false, "A time like 1:20 or 80." end
  if e.every ~= nil and (type(e.every) ~= "number" or e.every < 2) then return false, "Every how many seconds? 2 or more, or leave it empty." end
  for _, ev in ipairs(p.events) do
    if ev.id == id then
      ev.name, ev.at, ev.every, ev.phase, ev.act, ev.aim, ev.mark = e.name:sub(1, 60), e.at, e.every, e.phase, e.act, e.aim, P.Mark(e.mark)
      P.Touch(m)
      return true
    end
  end
  return false, "That event is gone."
end
function P.RemoveEvent(m, id)
  local p = P.Get(m)
  for i, e in ipairs(p.events) do if e.id == id then table.remove(p.events, i); P.Touch(m) return true end end
  return false
end
-- a phase: { name, how = "time" | "ability" | "manual", at, k }
function P.AddPhase(m, ph)
  local p = P.Get(m)
  if type(ph.name) ~= "string" or ph.name:gsub("%s", "") == "" then return nil, "Give it a name." end
  if ph.how == "time" and (type(ph.at) ~= "number" or ph.at <= 0) then return nil, "A time like 2:00." end
  if ph.how == "ability" and type(ph.k) ~= "number" then return nil, "Pick the ability that starts it." end
  if ph.how ~= "time" and ph.how ~= "ability" and ph.how ~= "manual" and ph.how ~= "adds" and ph.how ~= "frames" then return nil, "How does it begin?" end
  if #p.phases >= 8 then return nil, "8 phases at most." end
  local out = { id = nextId(p), name = ph.name:sub(1, 40), how = ph.how, at = ph.at, k = ph.k }
  p.phases[#p.phases + 1] = out
  P.Touch(m)
  return out
end
-- change a phase in place: its name, or how it begins (f.how with f.k or f.at). What f leaves out stays as it was.
-- The same checks as a new one. true, or false and why
function P.UpdatePhase(m, id, f)
  local ph = P.Phase(m, id)
  if not ph then return false, "That phase is gone." end
  local name = f.name == nil and ph.name or f.name
  local how = f.how or ph.how
  local at, k = ph.at, ph.k
  if f.how then at, k = f.at, f.k elseif f.at ~= nil then at = f.at end
  if type(name) ~= "string" or name:gsub("%s", "") == "" then return false, "Give it a name." end
  if how == "time" and (type(at) ~= "number" or at <= 0 or at > 7200) then return false, "A time like 2:00." end
  if how == "ability" and type(k) ~= "number" then return false, "Pick the ability that starts it." end
  if how ~= "time" and how ~= "ability" and how ~= "manual" and how ~= "adds" and how ~= "frames" then return false, "How does it begin?" end
  ph.name, ph.how = name:sub(1, 40), how
  ph.at, ph.k = how == "time" and at or nil, how == "ability" and k or nil
  P.Touch(m)
  return true
end
-- (its events go with it)
function P.RemovePhase(m, id)
  local p = P.Get(m)
  for i, ph in ipairs(p.phases) do if ph.id == id then table.remove(p.phases, i) end end
  for i = #p.events, 1, -1 do if p.events[i].phase == id then table.remove(p.events, i) end end
  P.Touch(m)
end
function P.Phase(m, id)
  for _, ph in ipairs(P.Get(m).phases) do if ph.id == id then return ph end end
end

----------------------------------------------------------------------------
-- running: state is one pull's { last = { [ability] = t }, count = { [ability] = n }, phaseAt = { [id] = t }, fired = {} }
----------------------------------------------------------------------------
--   seg[ability] = { id = the stretch it was last used in (0: from the pull), n = its uses in that stretch, at }
--   exp[ability] = a use expected by the recording's own gap { eta, n, id }; off[ability]: it did not keep to the
--     recording this pull and is said as it is seen from there on; casting[ability] = when its cast began
function P.NewState() return { last = {}, count = {}, phaseAt = {}, fired = {}, began = {}, seg = {}, exp = {}, off = {}, casting = {} } end
-- an ability of the mob was cast at t
-- the phase the fight is in: the one that began last (nil: from the pull)
local function phaseNow(p, state)
  local id, at
  for _, ph in ipairs(p and p.phases or {}) do
    local x = state.phaseAt[ph.id]
    if x and (not at or x >= at) then id, at = ph.id, x end
  end
  return id
end
-- Does this ability keep to the recording? Each later use is compared with where the recording has it, counted from
-- the use before (a.script = { hit, miss }, within three seconds or not), whether or not anything is said by it.
-- Only one that has kept to it, twice at least and three times in four, is WARNED by it: so a boss's script is
-- watched first (two uses of its second pull) and called beforehand from there on; one that comes when it likes is
-- said as it is seen, as before, and never warned wrongly. Once it misses in a pull it is said as seen for the rest
-- of that pull
local function trusted(a, state)
  if state.off[a] then return false end
  local sc = a.script
  return type(sc) == "table" and (sc.hit or 0) >= 2 and (sc.hit or 0) >= 3 * (sc.miss or 0)
end
local function tally(a, what)
  local sc = a.script
  if type(sc) ~= "table" then sc = { hit = 0, miss = 0 }; a.script = sc end
  sc[what] = (sc[what] or 0) + 1
  -- (the newest pulls weigh most: an old habit is forgotten)
  if sc.hit + sc.miss > 24 then sc.hit, sc.miss = math.floor(sc.hit / 2), math.floor(sc.miss / 2) end
end
-- (a first use whose time moved by more than six seconds between pulls is no time to warn by, recorded or not)
local function steadyFirst(f) return not (f and f.n >= 2 and f.max - f.min > 6) end
-- the phase the fight was in at t: the last one begun by then (a cast is told when it ends, with when it began; the
-- recording files it by when it began)
local function phaseAt(p, state, t)
  local id, at
  for _, ph in ipairs(p and p.phases or {}) do
    local x = state.phaseAt[ph.id]
    if x and x <= t and (not at or x >= at) then id, at = ph.id, x end
  end
  return id
end
-- A line that is seen with no warning said for this use of it: its time could not be known beforehand (no steady
-- rhythm, the first time ever, one you added yourself), or it came early. What to say now, once; nil when it was
-- said, or when the line has nothing to say (only one with a call or a marker speaks). n0: its uses before this one;
-- phase0: the phase the fight was in before it
function P.Unsaid(m, state, a, n0, phase0, t)
  local p = type(m.plan) == "table" and m.plan or nil
  local s = p and type(p.abil) == "table" and p.abil[a.k] or nil
  if not s or s.off or not (s.act or P.Mark(s.mark)) then return nil end
  local key = "a" .. a.k .. ":" .. (phase0 or 0) .. ":" .. n0
  if state.fired[key] then return nil end
  state.fired[key] = true
  return { key = key, eta = t, a = a, act = s.act, label = s.label, icon = s.icon, mark = P.Mark(s.mark), aim = P.AimAt(s.aim, n0) }
end
-- an ability of the mob was seen at t. Returns what to say now for it (P.Unsaid), for one that is seen the moment it
-- happens: an instant, a debuff landing. (A cast or a channel is seen here when it ends, too late for its call: that
-- is said as it begins, P.Began)
function P.Seen(m, state, a, t, now)
  local p = type(m.plan) == "table" and m.plan or nil
  local n0, phase0 = state.count[a] or 0, phaseNow(p, state)
  state.last[a] = t
  state.count[a] = n0 + 1
  for _, ph in ipairs(p and p.phases or {}) do
    if ph.how == "ability" and ph.k == a.k and not state.phaseAt[ph.id] then
      state.phaseAt[ph.id] = t
      state.known = state.known or {}
      state.known[ph.id] = now or t
      state.began[#state.began + 1] = ph
    end
  end
  -- its place in the stretch it began in (a phase it has just begun is that stretch): uses within a second and a
  -- half of the first of them are one, as they are one line of a pull
  local sid = phaseAt(p, state, t) or 0
  local sg = state.seg[a]
  if sg and sg.id == sid then
    if t - sg.at > 1.5 then sg.n = sg.n + 1; sg.at = t end
  else
    sg = { id = sid, n = 1, at = t }
    state.seg[a] = sg
  end
  state.casting[a] = nil
  -- (expected by the recording's gap: did it keep to it)
  local e = state.exp[a]
  if e then
    state.exp[a] = nil
    if not e.done and e.id == sid and e.n == sg.n then
      if math.abs(t - e.eta) <= 3 then tally(a, "hit")
      else
        tally(a, "miss")
        if e.said then
          state.off[a] = true
          -- (warned for nothing, and here it is: said now)
          if t > e.eta + 3 then state.fired["a" .. a.k .. ":" .. (phase0 or 0) .. ":" .. n0] = nil end
        end
      end
    end
  end
  -- (a use you took off the timeline says nothing)
  local seqs = P.RecSeq(m)
  local sq = seqs and seqs[a.k] and seqs[a.k].s[sid] or nil
  if sq and sq.gone[sg.n] then return nil end
  if a.kind == "instant" or a.kind == "aura" then return P.Unsaid(m, state, a, n0, phase0, t) end
  return nil
end
-- a cast or a channel that can only be this ability begins: what to say now, if nothing was said for this use of it
function P.Began(m, state, a, t)
  local p = type(m.plan) == "table" and m.plan or nil
  local sid = phaseNow(p, state)
  state.casting[a] = t
  -- (a use you took off the timeline says nothing as it begins either)
  local seqs = P.RecSeq(m)
  local sq = seqs and seqs[a.k] and seqs[a.k].s[sid or 0] or nil
  local sg = state.seg[a]
  local nIn = (sg and sg.id == (sid or 0)) and sg.n or 0
  if sq and sq.gone[nIn + 1] then return nil end
  -- (warned by the recording, and its cast begins more than three seconds late: the warning was for nothing, it is
  -- said now, and it does not keep to the recording this pull)
  local e = state.exp[a]
  if e and e.said and not e.done and e.id == (sid or 0) and e.n == nIn + 1 and t > e.eta + 3 then
    tally(a, "miss")
    e.done = true
    state.off[a] = true
    state.fired["a" .. a.k .. ":" .. (sid or 0) .. ":" .. (state.count[a] or 0)] = nil
  end
  return P.Unsaid(m, state, a, state.count[a] or 0, sid, t)
end
-- time went on: phases that begin at a time. Returns the phases that began since the last call (and empties the list)
function P.Tick(m, state, t)
  local p = type(m.plan) == "table" and m.plan or nil
  if p then
    for _, ph in ipairs(p.phases or {}) do
      if ph.how == "time" and not state.phaseAt[ph.id] and t >= ph.at then
        state.phaseAt[ph.id] = t
        state.began[#state.began + 1] = ph
      end
    end
  end
  if #state.began == 0 then return nil end
  local out = state.began
  state.began = {}
  return out
end
-- something the game shows happened: "adds" (enemies appeared) or "frames" (the boss frames changed). The next phase
-- that begins that way begins now
function P.Signal(m, state, kind, t)
  local p = type(m.plan) == "table" and m.plan or nil
  for _, ph in ipairs(p and p.phases or {}) do
    if ph.how == kind and not state.phaseAt[ph.id] then
      state.phaseAt[ph.id] = t
      state.began[#state.began + 1] = ph
      return ph
    end
  end
end
-- where this pull's phases began, for learning: from what was kept of the last pull. A phase by time: its time; by an
-- ability: that ability's first use; by adds or boss frames: the first such moment; by hand: where it was begun
function P.Cuts(m, lines)
  local cuts = {}
  local used = {}
  for _, ph in ipairs(P.Get(m).phases) do
    local t
    if ph.how == "time" then t = ph.at
    else
      for _, line in ipairs(lines or {}) do
        local hit = (ph.how == "ability" and line.k == ph.k) or (ph.how == "adds" and line.adds) or (ph.how == "frames" and line.frames)
          or (ph.how == "manual" and line.phase ~= nil and ((line.id ~= nil and line.id == ph.id) or (line.id == nil and line.phase == ph.name)))
        if hit and not used[line] then
          t = line.t
          if ph.how == "adds" or ph.how == "frames" then used[line] = true end
          break
        end
      end
    end
    if t then cuts[#cuts + 1] = { t = t, id = ph.id } end
  end
  table.sort(cuts, function(a, b) return a.t < b.t end)
  return cuts
end
-- the next phase that begins by hand, begun now; nil when none is left
function P.NextManual(m, state, t)
  for _, ph in ipairs(P.Get(m).phases) do
    if ph.how == "manual" and not state.phaseAt[ph.id] then
      state.phaseAt[ph.id] = t
      state.began[#state.began + 1] = ph
      return ph
    end
  end
end

-- what is next on the timeline within horizon seconds, soonest first:
-- { key, eta, a = ability | ev = event, act, label }. An ability's time: its first-use window until it is seen, then
-- its last cast plus its usual interval (only while that interval is steady)
local out = {}
-- (an ability's rhythm does not change inside a pull: worked out once a pull, not ten times a second)
local function timerOf(state, gaps)
  if not gaps then return nil end
  local memo = state.tm
  if not memo then memo = {}; state.tm = memo end
  local tm = memo[gaps]
  if tm == nil then tm = K.Learn.TimerOf(gaps) or false; memo[gaps] = tm end
  return tm or nil
end
-- The mob's recording as the timeline follows it: P.RecSeq(m)[k] = { first = { id, t }, s = { [stretch] = { t = {
-- its uses in that stretch, seconds into it }, gone = { [n] = true for a use taken off } } } }, where a stretch is 0
-- (from the pull) or the phase whose bar a use stands under (Plan.Cuts over the recording). The timeline shows the
-- recording, so this is when a line is expected, ahead of what was learned over all pulls: what is called is what is
-- shown. Worked out once for a recording and a state of your phases (rec.rev, plan.rev), never kept in the saved
-- data. nil: no recording (or a timeline you were sent, whose times are its author's)
local recSeq = setmetatable({}, { __mode = "k" })
function P.RecSeq(m)
  local rec = type(m.rec) == "table" and type(m.rec.lines) == "table" and m.rec or nil
  if not rec or m.shared then return nil end
  local p = type(m.plan) == "table" and m.plan or nil
  local c = recSeq[rec]
  if c and c.rev == (rec.rev or 0) and c.prev == (p and p.rev or 0) and c.plan == p then return c.by end
  local by = {}
  local cuts = p and P.Cuts(m, rec.lines) or {}
  for _, l in ipairs(rec.lines) do
    if l.k then
      local id, t0 = 0, 0
      for _, cut in ipairs(cuts) do if cut.t <= l.t then id, t0 = cut.id, cut.t else break end end
      local e = by[l.k]
      if not e then e = { first = { id = id, t = l.t - t0 }, s = {} }; by[l.k] = e end
      local q = e.s[id]
      if not q then q = { t = {}, gone = {} }; e.s[id] = q end
      q.t[#q.t + 1] = l.t - t0
      if l.gone then q.gone[#q.t] = true end
    end
  end
  recSeq[rec] = { rev = rec.rev or 0, prev = p and p.rev or 0, plan = p, by = by }
  return by
end
-- (when each ability first comes in it: { id, t }, for what is sent)
function P.RecFirst(m)
  local by = P.RecSeq(m)
  if not by then return nil end
  local out = {}
  for k, e in pairs(by) do out[k] = e.first end
  return out
end
function P.Next(m, state, t, horizon)
  for i = #out, 1, -1 do out[i] = nil end
  horizon = horizon or 30
  local p = type(m.plan) == "table" and m.plan or nil
  local seqs = P.RecSeq(m)
  -- the phase the fight is in: the one that began last
  local curId, curAt
  for _, ph in ipairs(p and p.phases or {}) do
    local at = state.phaseAt[ph.id]
    if at and (not curAt or at >= curAt) then curId, curAt = ph.id, at end
  end
  for _, a in ipairs(m.abil) do
    if P.CanTime(a) then
      local s = p and p.abil and p.abil[a.k] or nil
      if not (s and s.off) then
        local last, eta = state.last[a], nil
        local sid = curId or 0
        local seg = curId and a.ph and a.ph[curId] or nil            -- (what was learned of it in this phase)
        local sq = seqs and seqs[a.k] and seqs[a.k].s[sid] or nil    -- (where the recording has it in this stretch)
        local sg = state.seg[a]
        local nIn = (sg and sg.id == sid) and sg.n or 0              -- (its uses in this stretch so far)
        -- (a use expected by the recording's gap that did not come: it does not keep to it, this pull)
        local e = state.exp[a]
        if e and not e.done and e.id == sid and e.n == nIn + 1 and not state.casting[a]
           and t > e.eta + 3 + ((a.kind == "cast" or a.kind == "channel") and ((a.len or 0) + 0.5) or 0) then
          tally(a, "miss")
          e.done = true
          -- (it was warned of, and did not come: what was said for this use is taken back, so that it is said when
          -- it does come; and nothing more is warned by the recording this pull)
          if e.said then
            state.fired["a" .. a.k .. ":" .. sid .. ":" .. (state.count[a] or 0)] = nil
            state.off[a] = true
          end
        end
        if nIn == 0 then
          -- its first use in this stretch: where the recording has it (the time the timeline shows); else by what
          -- was learned, counted from the phase's start or the pull
          local f = (curId and seg and seg.first) or (not curId and a.first) or nil
          if sq and sq.t[1] and steadyFirst(f) and (curId or last == nil) then
            eta = (curAt or 0) + sq.t[1]
          elseif curId then
            if seg and seg.first and seg.first.max - seg.first.min <= 6 then eta = curAt + (seg.first.min + seg.first.max) / 2
            elseif not seg and last then
              local tm = timerOf(state, a.gaps)
              if tm and tm.regular then eta = last + tm.mid end
            end
          elseif last then
            local tm = timerOf(state, a.gaps)
            if tm and tm.regular then eta = last + tm.mid end
          elseif a.first and (a.first.n >= 2 or m.boss) and a.first.max - a.first.min <= 6 then
            eta = (a.first.min + a.first.max) / 2
          end
        else
          -- a later use: by its steady rhythm where it has one; else where the recording has it, counted from the use
          -- before (a boss that keeps to a script with no steady rhythm), while it keeps to it
          local tm = timerOf(state, seg and seg.gaps or a.gaps)
          if tm and tm.regular then eta = last + tm.mid
          elseif sq and sq.t[nIn] and sq.t[nIn + 1] and not state.off[a] then
            local at = last + (sq.t[nIn + 1] - sq.t[nIn])
            if not (e and e.n == nIn + 1 and e.id == sid) then e = { eta = at, n = nIn + 1, id = sid }; state.exp[a] = e end
            if not e.done and trusted(a, state) then eta, e.said = at, true end
          end
        end
        -- (a use you took off the timeline has no warning; one whose cast has begun is no longer "to come")
        if eta and sq and sq.gone[nIn + 1] then eta = nil end
        local began = state.casting[a]
        if began then
          if t - began > 15 then state.casting[a] = nil else eta = nil end
        end
        if eta and eta - t <= horizon and eta - t >= -2 then
          out[#out + 1] = { key = "a" .. a.k .. ":" .. (curId or 0) .. ":" .. (state.count[a] or 0), eta = eta, a = a,
                            act = s and s.act or nil, label = s and s.label or nil, icon = s and s.icon or nil, mark = s and P.Mark(s.mark) or nil,
                            aim = s and P.AimAt(s.aim, state.count[a] or 0) or nil }
        end
      end
    end
  end
  for _, ev in ipairs(p and p.events or {}) do
    local base = 0
    if ev.phase then base = state.phaseAt[ev.phase] end
    if base then
      local eta, n = base + ev.at, 0
      if ev.every and ev.every > 0 and t - 2 > eta then
        n = math.ceil((t - 2 - eta) / ev.every)
        eta = eta + n * ev.every
      end
      local known = ev.phase and state.known and state.known[ev.phase]
      if n == 0 and known and eta < known then eta = known end
      if eta - t <= horizon and eta - t >= -2 then
        out[#out + 1] = { key = "e" .. ev.id .. ":" .. n, eta = eta, ev = ev, act = ev.act, label = ev.name, spell = ev.spell, aim = P.AimAt(ev.aim, n),
                          mark = P.Mark(ev.mark) }
      end
    end
  end
  -- (two things due at the same moment: the one with a call first, so it is the one shown where there is room for
  -- three; then by what they are, so the order is the same from one look to the next)
  table.sort(out, function(x, y)
    if x.eta ~= y.eta then return x.eta < y.eta end
    local cx, cy = (x.act or x.mark) and 0 or 1, (y.act or y.mark) and 0 or 1
    if cx ~= cy then return cx < cy end
    return x.key < y.key
  end)
  return out
end
-- what is due now: within the plan's lead of its time and not handed out before. Each is handed out once
local due = {}
function P.Due(m, state, t)
  for i = #due, 1, -1 do due[i] = nil end
  local p = type(m.plan) == "table" and m.plan or nil
  local lead = p and p.lead or 5
  for _, it in ipairs(P.Next(m, state, t, lead)) do
    if not state.fired[it.key] and it.eta - t > -1 then
      state.fired[it.key] = true
      due[#due + 1] = it
    end
  end
  return due
end
-- the words of a warning: "Move: Flame Wave in 5 s", "Adds spawn now"; for chat, who it is for leads:
-- "Tanks: Taunt: Crush in 5 s". A line's marker follows its call ("Move [green]: Flame Wave in 5 s"; with no call it
-- leads): on screen the marker's picture, in chat (forChat) the tag the game turns into it
function P.Text(it, name, left, withAim, forChat)
  local act = P.ActionWord(it.act)
  local when = left and left >= 1 and (" in " .. math.floor(left + 0.5) .. " s") or " now"
  local aim = withAim and P.AimWord(it.aim) or nil
  local mark = P.Mark(it.mark) and (forChat and P.MarkTag(it.mark) or P.MarkIcon(it.mark, 0)) or nil
  local lead = act and (act .. (mark and (" " .. mark) or "") .. ": ") or (mark and (mark .. " ") or "")
  return (aim and (aim .. ": ") or "") .. lead .. (it.label or name or "?") .. when
end
