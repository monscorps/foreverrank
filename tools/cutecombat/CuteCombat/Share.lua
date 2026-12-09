-- SPDX-License-Identifier: GPL-3.0-or-later
-- Share: one author, many followers. The raid's leader or an assistant writes the timeline; it is sent to the group
-- out of a fight; every member who ticked "Take timelines my group sends me" (off by default) keeps it and runs it on
-- their own client.
-- Why it is accurate without a message in the fight (the client sends none for addons in one):
--   every client counts from its own ENCOUNTER_START, so a warning needs no message and waits on nobody's latency;
--   each ability travels with how it is cast (cast, channel or instant, and its length), so a follower's own client
--     recognises that cast when the boss does it and counts the next one from there, as the author's does. A boss
--     that is two seconds late is two seconds late on every screen, not only the author's.
-- What travels: the abilities on the timeline (spell id when known, kind, length, first use, interval, action, your
-- name for it), your own events, the phases. A version number and the author's name ride along.
-- Who: in a raid only its leader and assistants send, and a member takes one only from them; in a party any member.
-- With "Send it by itself" a leader's timelines go out after a change, at a ready check, when someone joins, and after
-- a fight that taught the timers something.
local _, K = ...
local Sh = K.Part("Share", { stats = { sent = 0, got = 0, refused = 0, timelines = 0 }, parts = {}, dirty = {}, recent = {}, last = {} })
local P = K.Plan
local PREFIX = "CuteCombat"
local CHUNK = 220
local plain = K.Plain

local function clean(s) return (tostring(s or ""):gsub("[%c|~^]", " ")) end
local function num(v) return v and tostring(math.floor(v * 10 + 0.5) / 10) or "" end

-- the timeline as text: one record a line, fields apart by ^
function Sh.Pack(m, author)
  local p = P.Get(m)
  -- (the eighth field: when you last changed it by hand; a reader tells a new edit from a re-send by it)
  local out = { table.concat({ "H", "1", m.key, clean(m.name), tostring(p.lead), tostring(p.ver or 1), clean(author or ""),
                               tostring(p.edited or 0) }, "^") }
  -- the abilities: those on the timeline, and one a phase begins with even if it is off it
  local needed, index, n = {}, {}, 0
  for _, ph in ipairs(p.phases) do if ph.how == "ability" and ph.k then needed[ph.k] = true end end
  -- (debuffs of their own go last: a reader from before 0.7 refuses that kind, and the abilities it does take keep
  -- the numbers the phases and phase timers name them by)
  local recd = P.RecFirst(m)
  local list = {}
  for _, a in ipairs(m.abil) do if a.kind ~= "aura" then list[#list + 1] = a end end
  for _, a in ipairs(m.abil) do if a.kind == "aura" then list[#list + 1] = a end end
  for _, a in ipairs(list) do
    local on = P.AbilityOn(m, a)
    if P.CanTime(a) and (on or needed[a.k]) then
      n = n + 1
      index[a.k] = n
      local s = P.Ability(m, a)
      local tm = K.Learn.Timer(a)
      -- (a first use that moves from pull to pull is no time to warn by: the same test the author's own client makes)
      local first = a.first and (a.first.n >= 2 or m.boss) and a.first.max - a.first.min <= 6 and (a.first.min + a.first.max) / 2 or nil
      -- (where your recording has its first use from the pull: that time, the one your own list shows and warns by)
      local rf = recd and recd[a.k]
      if rf and rf.id == 0 then first = rf.t end
      out[#out + 1] = table.concat({ "A", a.id and tostring(a.id) or "", a.kind, num(a.len), num(first), num(tm and tm.regular and tm.mid or nil),
        s and s.act or "", clean((s and s.label) or (not a.id and K.Learn.Label(a)) or ""), on and "" or "1", clean(a.src or ""),
        clean(s and s.aim or ""), s and s.icon and tostring(s.icon) or "", s and P.Mark(s.mark) and tostring(s.mark) or "" }, "^")
    end
  end
  local phaseAt = {}
  for i, ph in ipairs(p.phases) do
    phaseAt[ph.id] = i
    local how, ai = ph.how, ""
    if how == "ability" then
      if index[ph.k] then ai = tostring(index[ph.k]) else how = "manual" end -- (its ability is gone: by hand for the reader)
    end
    out[#out + 1] = table.concat({ "F", tostring(i), how, num(ph.at), ai, clean(ph.name) }, "^")
  end
  -- (an ability's own rhythm inside a phase: its first use since the phase began, its interval there)
  for _, a in ipairs(m.abil) do
    if index[a.k] and a.ph then
      for id, seg in pairs(a.ph) do
        local tm = K.Learn.TimerOf(seg.gaps)
        local first = seg.first and seg.first.max - seg.first.min <= 6 and (seg.first.min + seg.first.max) / 2 or nil
        if phaseAt[id] and (first or (tm and tm.regular)) then
          out[#out + 1] = table.concat({ "T", tostring(index[a.k]), tostring(phaseAt[id]), num(first), num(tm and tm.regular and tm.mid or nil) }, "^")
        end
      end
    end
  end
  for _, ev in ipairs(p.events) do
    out[#out + 1] = table.concat({ "E", num(ev.at), num(ev.every), ev.act or "", tostring(phaseAt[ev.phase] or 0), clean(ev.name), clean(ev.aim or ""),
      P.Mark(ev.mark) and tostring(ev.mark) or "" }, "^")
  end
  return table.concat(out, "\n")
end
-- text back into a timeline a client can run: a stand-in mob whose abilities carry what the author learned of their
-- timing (first use, interval) and how they are cast, so this client can follow them
-- (what comes over the wire is somebody else's text: a number is kept only inside its range, which also lets no
-- nan or inf through; a field's escapes and control characters are blanked; names are cut to a length)
local function wire(s, lo, hi)
  local v = tonumber(s)
  if v and v >= lo and v <= hi then return v end
  return nil
end
function Sh.Unpack(text)
  local m
  local phases = {}
  -- (the abilities by their place among the sender's A lines: a kind this version refuses leaves its place empty, so
  -- the phases and phase timers after it still name the right ones)
  local byLine, nA = {}, 0
  for line in tostring(text):gmatch("[^\n]+") do
    local f = {}
    for field in (line .. "^"):gmatch("(.-)%^") do f[#f + 1] = (field:gsub("[%c|~]", " ")) end
    if f[1] == "A" then nA = nA + 1 end
    if f[1] == "H" and f[2] == "1" and f[3] and f[3] ~= "" then
      m = { key = f[3]:sub(1, 80), name = (f[4] or "?"):sub(1, 80), abil = {}, shared = true, ver = wire(f[6], 1, 2 ^ 31) or 1,
            author = f[7] and f[7] ~= "" and f[7]:sub(1, 60) or nil, edited = wire(f[8], 1, 2 ^ 40),
            plan = { events = {}, phases = {}, abil = {}, warn = true, chat = false, lead = wire(f[5], 1, 30) or 5, nextId = 0 } }
      m.boss = wire(f[3]:match("^e:(%d+)$"), 1, 2 ^ 31)
    elseif m and f[1] == "A" and #m.abil < 40 then
      local kind = f[3]
      if kind == "cast" or kind == "channel" or kind == "instant" or kind == "aura" then
        local k = #m.abil + 1
        byLine[nA] = k
        local first, every = wire(f[5], 0, 7200), wire(f[6], 2, 7200)
        local a = { k = k, id = wire(f[2], 1, 2 ^ 31), kind = kind, len = wire(f[4], 0, 600), casts = 0, cut = 0, pulls = 0, fps = {}, lives = {},
                    hitN = 0, hitSum = 0, targets = 0, total = 0, estN = 0, gaps = {}, src = f[10] and f[10] ~= "" and f[10]:sub(1, 60) or nil }
        -- (the author's timing, as two agreeing samples: Learn.Timer and Plan.Next read it as learned)
        if first then a.first = { min = first, max = first, n = 2 } end
        if every then a.gaps = { every, every } end
        m.abil[k] = a
        local s = {}
        if f[7] ~= "" and P.ActionWord(f[7]) then s.act = f[7] end
        if f[8] and f[8] ~= "" then s.label = f[8]:sub(1, 60) end
        if f[9] == "1" then s.off = true end
        if f[11] and f[11] ~= "" and #f[11] <= 120 and P.AimWord(f[11]) then s.aim = f[11] end
        if f[12] and f[12] ~= "" then s.icon = wire(f[12], 1, 2 ^ 31) or (#f[12] <= 16 and f[12]:match("^i:%d+$") and f[12])
          or (#f[12] <= 90 and f[12]:match("^f:Interface\\[%w_\\%-]+$") and f[12]) or nil end
        s.mark = P.Mark(wire(f[13], 1, 8))
        if next(s) then m.plan.abil[k] = s end
      end
    elseif m and f[1] == "F" then
      local how = f[3]
      if how ~= "time" and how ~= "ability" and how ~= "manual" and how ~= "adds" and how ~= "frames" then how = "manual" end
      local at, k = wire(f[4], 0, 7200), wire(f[5], 1, 80)
      k = k and byLine[k]
      if how == "time" and not (at and at > 0) then how = "manual" end
      if how == "ability" and not (k and m.abil[k]) then how = "manual" end
      m.plan.nextId = m.plan.nextId + 1
      local ph = { id = m.plan.nextId, name = (f[6] or "Phase"):sub(1, 40), how = how, at = at, k = how == "ability" and k or nil }
      phases[wire(f[2], 0, 40) or 0] = ph
      if #m.plan.phases < 8 then m.plan.phases[#m.plan.phases + 1] = ph end
    elseif m and f[1] == "T" then
      local a, ph = m.abil[byLine[wire(f[2], 1, 80) or 0] or 0], phases[wire(f[3], 0, 40) or 0]
      local first, every = wire(f[4], 0, 7200), wire(f[5], 2, 7200)
      if a and ph then
        a.ph = a.ph or {}
        a.ph[ph.id] = { first = first and { min = first, max = first, n = 2 } or nil, gaps = every and { every, every } or {} }
      end
    elseif m and f[1] == "E" then
      local at = wire(f[2], 0, 7200)
      local name = f[6]
      if at and name and name ~= "" and #m.plan.events < 60 then
        m.plan.nextId = m.plan.nextId + 1
        local ph = phases[wire(f[5], 0, 40) or 0]
        m.plan.events[#m.plan.events + 1] = { id = m.plan.nextId, at = at, every = wire(f[3], 2, 7200),
          act = f[4] ~= "" and P.ActionWord(f[4]) and f[4] or nil, phase = ph and ph.id or nil, name = name:sub(1, 60),
          aim = (f[7] and f[7] ~= "" and #f[7] <= 120 and P.AimWord(f[7])) and f[7] or nil, mark = P.Mark(wire(f[8], 1, 8)) }
      end
    end
  end
  return m
end
-- the ability of a timeline you were sent that a cast just seen is: by its spell when that is readable, else by how
-- it is cast (kind and length), and only when exactly one fits
function Sh.Match(m, rec)
  local found
  for _, a in ipairs(m.abil) do
    -- (a debuff on its own is matched by its landing, Learn.AuraOf, never by a cast)
    if rec.id and a.id == rec.id and a.kind ~= "aura" then return a end
    -- (a cast that was cut short has no length: it fits by its kind)
    local fits = a.kind == rec.kind and (rec.kind == "instant" or (rec.how == "cut" and not rec.len and a.nointr ~= true)
        or (a.len and rec.len and math.abs(a.len - rec.len) <= 0.3))
      and not (a.src and rec.src and a.src ~= rec.src) and not (rec.id and a.id)
    if fits then
      if found then return nil end
      found = a
    end
  end
  return found
end

local function channel()
  if K.InRaid() then return "RAID" end
  if K.InGroup() then return "PARTY" end
  return nil
end
-- a text to the group in messages of CHUNK bytes, each led by its kind ("T" a timeline, "P" what a member's game saw).
-- They wait in a queue and go one every 0.15 s (the game drops a burst), and the game's own answer to each is read:
--   taken: the next one
--   throttled (the addon channel is busy): the same one again a second later, up to ten times
--   locked (the game takes no addon messages now: a fight, or where it says so): the queue waits and tries again
--     when the fight ends and every few seconds, for five minutes
--   refused for good: that text's other messages are dropped with it
-- done(ok) is told once, when a text's last message was taken or it was dropped.
local RESULT = Enum and Enum.SendAddonMessageResult or {}
local THROTTLED = { [RESULT.AddonMessageThrottle or 3] = true, [RESULT.ChannelThrottle or 8] = true }
local LOCKED = RESULT.AddOnMessageLockdown or 11
Sh.queue = {}
local function locked()
  if InCombatLockdown and InCombatLockdown() then return true end
  return false
end
local pumpAt
local function pumpSoon(seconds)
  local at = K.Now() + seconds
  if pumpAt and pumpAt <= at then return end
  pumpAt = at
  K.After(seconds, function() if pumpAt == at then pumpAt = nil; Sh.Pump() end end, "share: send")
end
local function drop(group, ok)
  for i = #Sh.queue, 1, -1 do if Sh.queue[i].group == group then table.remove(Sh.queue, i) end end
  if not ok then Sh.stats.failed = (Sh.stats.failed or 0) + 1 end
  if group.done then group.done(ok) end
end
function Sh.Pump()
  local q = Sh.queue[1]
  if not q then Sh.waiting = nil return end
  local CI = C_ChatInfo
  if not (CI and type(CI.SendAddonMessage) == "function") then drop(q.group, false) return Sh.Pump() end
  -- (too old to matter: a pull's data, a timeline nobody waited five minutes for)
  if K.Now() - q.group.at > 300 then drop(q.group, false) return Sh.Pump() end
  if locked() then Sh.waiting = true; pumpSoon(3) return end
  local ok, res = pcall(CI.SendAddonMessage, PREFIX, q.msg, q.chan)
  res = plain(res)
  -- (an older client answers true or nothing; this one a number, 0 for taken)
  if ok and (res == nil or res == true or res == 0) then
    table.remove(Sh.queue, 1)
    Sh.waiting = nil
    Sh.stats.sent = Sh.stats.sent + 1
    q.group.left = q.group.left - 1
    if q.group.left <= 0 and q.group.done then q.group.done(true) end
    pumpSoon(0.15)
  elseif ok and THROTTLED[res] and q.tries < 10 then
    q.tries = q.tries + 1
    Sh.stats.throttled = (Sh.stats.throttled or 0) + 1
    pumpSoon(1)
  elseif ok and res == LOCKED then
    Sh.waiting = true
    Sh.stats.lockedOut = (Sh.stats.lockedOut or 0) + 1
    pumpSoon(3)
  else
    drop(q.group, false)
    pumpSoon(0.15)
  end
end
-- every text of one kind still waiting is let go (a pull's data when that boss is pulled again)
function Sh.DropKind(kind)
  local groups = {}
  for _, q in ipairs(Sh.queue) do if q.msg:sub(1, 1) == kind then groups[q.group] = true end end
  for g in pairs(groups) do drop(g, false) end
end
function Sh.Raw(kind, text, chan, done)
  local n = math.ceil(#text / CHUNK)
  Sh.seq = ((Sh.seq or 0) % 99) + 1
  local group = { left = n, done = done, at = K.Now() }
  for i = 1, n do
    Sh.queue[#Sh.queue + 1] = { msg = ("%s%d:%d:%d:%s"):format(kind, Sh.seq, i, n, text:sub((i - 1) * CHUNK + 1, i * CHUNK)),
                                chan = chan, tries = 0, group = group }
  end
  pumpSoon(0)
  return n
end
Sh.Channel = function()
  if K.InRaid() then return "RAID" end
  if K.InGroup() then return "PARTY" end
  return nil
end
-- send one mob's timeline to the group. true and how many messages; or false and why
function Sh.Send(m)
  local CI = C_ChatInfo
  if not (CI and type(CI.SendAddonMessage) == "function") then return false, "This client sends no addon messages." end
  local chan = channel()
  if not chan then return false, "You are in no group." end
  if chan == "RAID" and not K.Leads() then return false, "In a raid only its leader and assistants send a timeline." end
  local p = P.Get(m)
  p.ver = (p.ver or 0) + 1
  local text = Sh.Pack(m, K.Ask(UnitName, "player"))
  local n = math.ceil(#text / CHUNK)
  if n > 40 then p.ver = p.ver - 1 return false, "This timeline is too long to send." end
  -- (what became of it: on its way, waiting for the game to take addon messages, gone out, or refused)
  local state = { at = K.Now(), ver = p.ver, state = "sending" }
  Sh.last[m.key] = state
  Sh.Raw("T", text, chan, function(ok)
    state.state = ok and "sent" or "failed"
    state.at = K.Now()
    if ok then Sh.stats.timelines = Sh.stats.timelines + 1 end
    if K.Window then K.Window.Refresh() end
  end)
  Sh.dirty[m.key] = nil
  for i = #Sh.recent, 1, -1 do if Sh.recent[i] == m.key then table.remove(Sh.recent, i) end end
  table.insert(Sh.recent, 1, m.key)
  while #Sh.recent > 3 do table.remove(Sh.recent) end
  return true, n
end

----------------------------------------------------------------------------
-- by itself: a leader's timelines go out when they change, at a ready check, to a newcomer, after a fight
----------------------------------------------------------------------------
local function auto() return K.Settings().autoSend == true and K.InGroup() and (K.Leads() or not K.InRaid()) end
function Sh.Flush()
  if not auto() then return end
  -- (never a new version from inside a fight: what changed goes as it ends, PLAYER_REGEN_ENABLED below, with what the
  -- fight taught)
  if InCombatLockdown and InCombatLockdown() then return end
  local db = K.DB()
  for key in pairs(Sh.dirty) do
    local m = db.mobs[key]
    Sh.dirty[key] = nil
    -- (one author: a timeline of your own that this client does not itself run, because the one you were sent is the
    -- newer, is not sent by itself over the author's. The same test Fight.Running makes)
    local e = m and Sh.Entry(key)
    local follows = e ~= nil and K.Settings().follow ~= false and not ((P.Get(m).edited or 0) > (e.when or 0))
    if m and P.Has(m) and not follows then Sh.Send(m) end
  end
end
-- (one send for a burst of changes: the last call's wait counts)
function Sh.Soon(seconds)
  Sh.token = (Sh.token or 0) + 1
  local token = Sh.token
  K.After(seconds, function() if token == Sh.token then Sh.Flush() end end, "share: by itself")
end
function Sh.Changed(m)
  if m.shared or not K.Settings().autoSend then return end
  Sh.dirty[m.key] = true
  Sh.Soon(5)
end

function Sh.DB()
  local db = K.DB()
  if type(db.shared) ~= "table" then db.shared = {} end
  return db.shared
end
function Sh.Count()
  local n = 0
  for _ in pairs(Sh.DB()) do n = n + 1 end
  return n
end
function Sh.ForgetAll() local d = Sh.DB(); for k in pairs(d) do d[k] = nil end end
-- what you were sent for this mob key, when you take them: the entry { m, from, when }
function Sh.Entry(key)
  if not key or not K.Settings().takeShared then return nil end
  local e = Sh.DB()[key]
  return type(e) == "table" and type(e.m) == "table" and e or nil
end
function Sh.For(key)
  local e = Sh.Entry(key)
  return e and e.m or nil, e and e.from or nil
end

local function received(sender, text)
  local m = Sh.Unpack(text)
  if not m then Sh.stats.refused = Sh.stats.refused + 1 return end
  local d = Sh.DB()
  -- (thirty at most: the oldest goes)
  local n, oldK, oldT = 0, nil, nil
  for k, e in pairs(d) do
    n = n + 1
    if not oldT or (e.when or 0) < oldT then oldK, oldT = k, e.when or 0 end
  end
  if n >= 30 and not d[m.key] and oldK then d[oldK] = nil end
  local had = d[m.key]
  -- (when it came counts against a timeline of your own: the newer runs. The same author sending again what they
  -- have not changed by hand, after a fight that moved a timer or at a ready check, is no newer than it was)
  local same = had and had.from == sender and m.edited ~= nil and had.stamp == m.edited
  d[m.key] = { m = m, from = sender, when = same and had.when or K.Time(), stamp = m.edited }
  Sh.stats.got = Sh.stats.got + 1
  -- (said once a timeline, not at every new version of it)
  if not (had and had.from == sender) then
    K.Say(("%s sent a timeline for %s. It runs on your screen from the pull."):format(sender, m.name))
  end
  if K.Window then K.Window.Refresh() end
end

function Sh:Init()
  local CI = C_ChatInfo
  if CI and type(CI.RegisterAddonMessagePrefix) == "function" then pcall(CI.RegisterAddonMessagePrefix, PREFIX) end
  local me = K.Ask(UnitName, "player")
  K.On("CHAT_MSG_ADDON", function(_, prefix, text, chan, sender)
    prefix, text, chan, sender = plain(prefix), plain(text), plain(chan), plain(sender)
    if prefix ~= PREFIX or type(text) ~= "string" or type(sender) ~= "string" then return end
    if chan ~= "RAID" and chan ~= "PARTY" then return end
    local kind, seq, i, n, body = text:match("^(%a)(%d+):(%d+):(%d+):(.*)$")
    seq, i, n = tonumber(seq), tonumber(i), tonumber(n)
    if not (seq and i and n) or n > 40 or i > n then return end
    local short = sender:match("^([^%-]+)") or sender
    if me and short == me then return end -- (never your own echo)
    if kind == "T" then
      -- (a timeline: never without your say-so; in a raid only from its leader and assistants)
      if not K.Settings().takeShared then return end
      -- (asked of the roster whatever channel it came by: a raid member may also write to their own party)
      if K.InRaid() and not K.LeadsByName(short) then Sh.stats.refused = Sh.stats.refused + 1 return end
    elseif kind == "P" then
      -- (what a member's game saw of the last pull: for those who write the timeline, the leader and assistants)
      if not (K.Pool and K.Leads()) then return end
    else
      return
    end
    local key = kind .. sender .. ":" .. seq
    local part = Sh.parts[key]
    -- (the messages of one text come in order: the first always begins it afresh, a later one is taken only as the
    -- next in line, so a stale half is never finished by another text with the same number)
    if i == 1 then part = { n = n, got = 0 }; Sh.parts[key] = part end
    if not part or part.n ~= n or part.got ~= i - 1 then Sh.parts[key] = nil return end
    part[i] = body; part.got = i; part.at = K.Now()
    if part.got == n then
      Sh.parts[key] = nil
      local all = {}
      for j = 1, n do all[j] = part[j] end
      if kind == "P" then K.Pool.Receive(short, table.concat(all)) else received(short, table.concat(all)) end
    end
    -- (one that never completed is let go once its sender has given it up: a text may wait out a fight for five minutes)
    for k, p in pairs(Sh.parts) do if K.Now() - p.at > 330 then Sh.parts[k] = nil end end
  end, "share: a message")
  -- by itself: before the pull everyone has the newest; a newcomer gets what was sent last
  K.On("READY_CHECK", function()
    if not auto() then return end
    for _, key in ipairs(Sh.recent) do Sh.dirty[key] = true end
    Sh.Flush()
  end, "share: a ready check")
  local members = 0
  K.On("GROUP_ROSTER_UPDATE", function()
    local n = type(GetNumGroupMembers) == "function" and K.Ask(GetNumGroupMembers) or 0
    local grew = type(n) == "number" and n > members
    if type(n) == "number" then members = n end
    if not grew or not auto() or #Sh.recent == 0 then return end
    for _, key in ipairs(Sh.recent) do Sh.dirty[key] = true end
    Sh.Soon(10)
  end, "share: the roster")
  K.On("PLAYER_REGEN_ENABLED", function()
    if next(Sh.dirty) then Sh.Soon(3) end
    -- (what waited out the fight goes now)
    if Sh.queue[1] then pumpSoon(1) end
  end, "share: after a fight")
end
