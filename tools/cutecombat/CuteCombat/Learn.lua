-- SPDX-License-Identifier: GPL-3.0-or-later
-- Learn: merges a fight's named groups into what is stored for a mob, and reads it back as timers and card lines.
-- No client calls (tested alone). Stored per mob (db.mobs[key]): who it is, where it was met, pulls, and its abilities.
-- A boss is keyed by its encounter ("e:<id>"), a mob by its name ("n:<name>").
local _, K = ...
local L = {}
K.Learn = L

L.MAX_GAPS = 40
L.MAX_MOBS = 400
L.MAX_CREW = 12

local function newAbility(m, kind)
  m.nextK = (m.nextK or 0) + 1
  return { k = m.nextK, fps = {}, lives = {}, kind = kind, casts = 0, cut = 0, pulls = 0, gaps = {}, hitN = 0, hitSum = 0, targets = 0,
           total = 0, estN = 0, seenIn = 0 }
end
L.NewAbility = newAbility
-- every spell the meter lists for a mob is one of its abilities, seen cast or not: its total, who it hit, the game's
-- marks. So a mob that only meleed, and a spell no cast could be tied to, are still on the card
local function addSpell(m, s)
  local a
  local loose, rows = nil, 0
  for _, x in ipairs(m.abil) do
    -- (melee met before the meter ever named it has no spell yet: the meter's melee is that entry)
    if x.id == s.id or (s.melee and x.kind == "melee" and not x.id) then
      rows = rows + 1
      if s.mob and x.src == s.mob then a = x
      elseif not x.src or not s.mob then loose = x end
    end
  end
  if not a and loose and (rows == 1 or not s.mob) then a = loose end
  local isNew = not a
  if not a then
    a = newAbility(m, (s.melee and "melee") or ((s.cast or 0) > 0 and "cast") or "nocast")
    a.id = s.id
    if (s.cast or 0) > 0 then a.len = s.cast end
    m.abil[#m.abil + 1] = a
  end
  a.id = a.id or s.id
  a.name = s.name or a.name
  a.src = s.mob or a.src
  a.total = a.total + (s.total or 0)
  a.seenIn = (a.seenIn or 0) + 1
  a.targets = math.max(a.targets, s.targets or 0)
  if s.avoidable ~= nil then a.avoidable = s.avoidable end
  if s.deadly then a.deadly = true end
  if a.pullStamp ~= m.pulls then a.pullStamp = m.pulls; a.pulls = a.pulls + 1 end
  return isNew
end
local function mergeAbility(into, a)
  for k in pairs(a.fps) do into.fps[k] = true end
  for k in pairs(a.lives) do into.lives[k] = true end
  into.casts, into.cut = into.casts + a.casts, into.cut + a.cut
  into.pulls = math.max(into.pulls, a.pulls)
  for _, v in ipairs(a.gaps) do if #into.gaps < L.MAX_GAPS then into.gaps[#into.gaps + 1] = v end end
  into.hitN, into.hitSum = into.hitN + a.hitN, into.hitSum + a.hitSum
  if a.hitMin and (not into.hitMin or a.hitMin < into.hitMin) then into.hitMin = a.hitMin end
  if a.hitMax and (not into.hitMax or a.hitMax > into.hitMax) then into.hitMax = a.hitMax end
  into.targets = math.max(into.targets, a.targets)
  into.total, into.estN = into.total + a.total, into.estN + a.estN
  if a.first then
    local f = into.first
    if not f then into.first = a.first
    else f.min, f.max, f.n = math.min(f.min, a.first.min), math.max(f.max, a.first.max), f.n + a.first.n end
  end
  if a.none then
    into.none = (into.none or 0) + a.none
    into.noneHow = into.noneHow or {}
    for how, n in pairs(a.noneHow or {}) do into.noneHow[how] = (into.noneHow[how] or 0) + n end
  end
  -- (a second pattern of one spell: its other kind and length are kept for the card)
  if a.len and into.len and a.len ~= into.len then into.len2 = a.len end
  into.school = into.school or a.school
end

local function rekey(m, from, to)
  local p = type(m.plan) == "table" and m.plan or nil
  if p then
    if type(p.abil) == "table" and p.abil[from.k] then p.abil[to.k] = p.abil[to.k] or p.abil[from.k]; p.abil[from.k] = nil end
    for _, ph in ipairs(type(p.phases) == "table" and p.phases or {}) do if ph.k == from.k then ph.k = to.k end end
  end
  if type(m.lastPull) == "table" then
    for _, line in ipairs(m.lastPull.lines) do if line.k == from.k then line.k = to.k end end
  end
  if type(m.rec) == "table" and type(m.rec.lines) == "table" then
    for _, line in ipairs(m.rec.lines) do if line.k == from.k then line.k = to.k end end
  end
end
-- The recording: one pull of a boss (or of the elite or rare a last pull is kept for) as it went, kept as that
-- mob's timeline: m.rec = { when, dur, kill, lines }. Its lines are the pull's own, less what belongs to that
-- evening alone (who died, your marks, the names of those a debuff landed on): each use of an ability at its time
-- (with the debuff it left, on which kinds of member, how many times over), the phases
-- that began, enemies appearing, damage on the raid with no cast.
--   the first pull is it. A later pull that ran longer adds what lies past its end, and changes nothing before it
--   again: this pull is it from here on (your calls, reminders and phases are the mob's, not the recording's: kept)
-- Returns whether the recording changed
L.MAX_REC = 400
local function recLine(l)
  if l.dead or l.mark then return nil end
  if l.k then
    -- (which kinds of member a debuff landed on is the fight's; who they were is that evening's, and is left out)
    local roles
    if type(l.roles) == "table" then roles = {}; for kind, n in pairs(l.roles) do roles[kind] = n end end
    local c = { t = l.t, k = l.k, n = (l.n or 1) > 1 and l.n or nil, deb = l.deb, roles = roles, st = l.st }
    -- (what the game showed for that cast, this session: the recording's line shows it too)
    if K.lineLook then K.lineLook[c] = K.lineLook[l] end
    return c
  end
  if l.phase then return { t = l.t, phase = l.phase, id = l.id } end
  if l.adds or l.frames then
    -- (which creatures they were is the fight's, and kept)
    local who
    if type(l.who) == "table" then who = {}; for name, n in pairs(l.who) do who[name] = n end end
    return { t = l.t, adds = l.adds, frames = l.frames, who = who }
  end
  if l.wide then return { t = l.t, wide = l.wide, school = l.school, avg = l.avg, times = l.times, over = l.over } end
  return nil
end
function L.Record(m, lp, again)
  if type(lp) ~= "table" or type(lp.lines) ~= "table" then return false end
  local rec = type(m.rec) == "table" and type(m.rec.lines) == "table" and m.rec or nil
  -- (lines are taken until the recording is full: it then ends where its last line stands, so a later pull can
  -- still add past that. A pull so long that its lines were thinned says so: every second use of what came most
  -- often is not in it)
  local function take(from)
    local full
    for _, l in ipairs(lp.lines) do
      if l.t > from then
        local c = recLine(l)
        if c then
          if #rec.lines >= L.MAX_REC then full = l.t break end
          rec.lines[#rec.lines + 1] = c
        end
      end
    end
    rec.dur = full or lp.dur or 0
    if type(lp.thin) == "table" and next(lp.thin) ~= nil then rec.thin = true end
    rec.rev = (rec.rev or 0) + 1
  end
  if again or not rec then
    rec = { when = lp.when, dur = 0, kill = lp.kill or nil, lines = {} }
    m.rec = rec
    take(-1)
    if rec.dur < (lp.dur or 0) then rec.kill = nil end
    return true
  end
  -- (a longer pull: what it showed past the recording's end is added to it. A kill has nothing past its end)
  local was = rec.dur or 0
  if rec.kill or (lp.dur or 0) <= was + 5 then return false end
  -- (a phase the longer pull was already in when it passed that end, and the recording never began: it begins at
  -- the seam, so what is added stands under its bar)
  for _, l in ipairs(lp.lines) do
    if l.phase and l.t <= was and #rec.lines < L.MAX_REC then
      local has = false
      for _, r in ipairs(rec.lines) do
        if r.phase and ((l.id ~= nil and r.id == l.id) or (l.id == nil and r.phase == l.phase)) then has = true break end
      end
      if not has then rec.lines[#rec.lines + 1] = { t = was, phase = l.phase, id = l.id } end
    end
  end
  take(was)
  if rec.dur >= (lp.dur or 0) then rec.kill = lp.kill or nil end
  rec.grew, rec.grewFrom = lp.when, was
  return true
end
-- what members' games added to the pull the recording was taken from (Pool): added to the recording too, where it
-- does not have that ability at that moment yet
function L.RecordPooled(m, lp)
  local rec = type(m.rec) == "table" and type(m.rec.lines) == "table" and m.rec or nil
  if not rec or type(lp) ~= "table" or type(lp.lines) ~= "table" then return false end
  local from
  if rec.when == lp.when then from = 0 elseif rec.grew == lp.when then from = rec.grewFrom or math.huge else return false end
  local have = {}
  local function keyOf(l) return l.k or (l.adds and "adds") or (l.frames and "frames") or nil end
  for _, l in ipairs(rec.lines) do
    local key = keyOf(l)
    if key then
      local h = have[key]
      if not h then h = {}; have[key] = h end
      h[#h + 1] = l.t
    end
  end
  local added = false
  for _, l in ipairs(lp.lines) do
    local key = l.pooled and l.t >= from and keyOf(l) or nil
    if key and #rec.lines < L.MAX_REC then
      local h = have[key]
      if not h then h = {}; have[key] = h end
      local dup = false
      for _, t in ipairs(h) do if math.abs(t - l.t) <= (l.k and 1.2 or 4) then dup = true break end end
      local c = not dup and recLine(l) or nil
      if c then rec.lines[#rec.lines + 1] = c; h[#h + 1] = l.t; added = true end
    end
  end
  if added then
    table.sort(rec.lines, function(x, y) return x.t < y.t end)
    rec.rev = (rec.rev or 0) + 1
  end
  return added
end
local function moveTimes(from, to)
  if from._t then to._t = to._t or {}; for _, t in ipairs(from._t) do to._t[#to._t + 1] = t end; to._cuts = from._cuts end
end
-- "A or B" settled over pulls: the spell whose damage per cast stays steady from pull to pull is the one
local function settle(a)
  if not a.cands or not a.amb or #a.amb < 3 then return end
  local best, bestCv, nextCv
  for _, id in ipairs(a.cands) do
    local vals, sum = {}, 0
    for _, s in ipairs(a.amb) do
      if s.totals[id] and s.n > 0 then vals[#vals + 1] = s.totals[id] / s.n; sum = sum + vals[#vals] end
    end
    if #vals >= 3 then
      local mean, var = sum / #vals, 0
      for _, v in ipairs(vals) do var = var + (v - mean) ^ 2 end
      local cv = mean > 0 and math.sqrt(var / #vals) / mean or 9
      if not bestCv or cv < bestCv then best, nextCv, bestCv = id, bestCv, cv
      elseif not nextCv or cv < nextCv then nextCv = cv end
    end
  end
  if best and bestCv <= 0.15 and nextCv and nextCv >= 2 * bestCv + 0.1 then
    a.id, a.cands, a.amb = best, nil, nil
  end
end

-- an ability's rhythm from the times it was used in one pull. With cuts (the moments this pull's phases began,
-- { t, id }, in order) each stretch of the fight is learned on its own: before the first phase into the ability
-- itself (first use since the pull, the gaps between uses), inside a phase into a.ph[id] (first use since the phase
-- began, the gaps inside it). So a spell every 20 s that comes every 8 s in phase 2 has two steady timers, not one
-- that fits neither. A gap never spans a phase's start.
local function push(list, v)
  if #list >= L.MAX_GAPS then table.remove(list, 1) end
  list[#list + 1] = v
end
function L.Times(a, times, cuts, noFirst)
  local prevT, prevSeg
  local seen = {}
  for _, t in ipairs(times) do
    local id, base = 0, 0
    for _, c in ipairs(cuts or {}) do
      if t >= c.t then id, base = c.id, c.t else break end
    end
    local store = a
    if id ~= 0 then
      a.ph = a.ph or {}
      store = a.ph[id]
      if not store then store = { gaps = {} }; a.ph[id] = store end
    end
    if not seen[id] and not noFirst then
      seen[id] = true
      local f, rel = store.first, t - base
      if not f then store.first = { min = rel, max = rel, n = 1 }
      else f.min, f.max, f.n = math.min(f.min, rel), math.max(f.max, rel), f.n + 1 end
    end
    if prevT and prevSeg == id then push(store.gaps, t - prevT) end
    prevT, prevSeg = t, id
  end
end
function L.Like(m, kind, len, src)
  local found
  for _, a in ipairs(m.abil) do
    local same
    if a.kind ~= kind or (a.src and src and a.src ~= src) then same = false
    elseif kind == "instant" then same = true
    elseif len == nil then same = a.len ~= nil and a.nointr ~= true
    else same = a.len ~= nil and math.abs(a.len - len) <= 0.3 end
    if same then
      if found then return nil end
      found = a
    end
  end
  return found
end
local function addGroup(m, g, cuts)
  local byId, byFp
  local from = g.mob or g.src
  local sameId = 0
  for _, a in ipairs(m.abil) do
    if g.id and a.id == g.id then
      sameId = sameId + 1
      if not a.src or not from or a.src == from then byId = a end
    end
    if a.fps[g.key] then byFp = a end
  end
  -- (a spell several creatures have, cast by one that could not be told: its timing goes on a row with no creature,
  -- never onto one of theirs)
  if not from and sameId > 1 then
    byId = nil
    for _, a in ipairs(m.abil) do if a.id == g.id and not a.src then byId = a end end
    g.noSrc = true
  end
  if byId and byFp and byId ~= byFp and byFp.id and byFp.id ~= g.id then byFp = nil end
  if byId and byFp and byId ~= byFp then
    mergeAbility(byId, byFp)
    rekey(m, byFp, byId)
    moveTimes(byFp, byId)
    for i, a in ipairs(m.abil) do if a == byFp then table.remove(m.abil, i) break end end
    byFp = nil
  end
  local a = byId or byFp
  -- (a channel seen once this pull, shorter than the one channel this caster is known for: that channel, cut short)
  local short
  if not a and g.kind == "channel" and not g.id and g.n == 1 and g.len then
    local found, many
    for _, x in ipairs(m.abil) do
      if x.kind == "channel" and x.len and x.len > g.len and (not x.src or not from or x.src == from) and x.casts >= 2 then
        if found then many = true end
        found = x
      end
    end
    if found and not many then a, short = found, true end
  end
  if not a and not g.id and not g.cands and g.kind ~= "nocast" and g.kind ~= "melee" and (g.sum <= 0 or not g.src or not g.len)
     and not (g.kind == "instant" and g.sum <= 0) then
    a = L.Like(m, g.kind, g.len, g.src)
  end
  -- (casts that never finished and belong to nothing known: not an ability of their own)
  if not a and (g.kind == "cast" or g.kind == "channel") and not g.len then
    -- (only when it could be one of several known casts, or the fight simply ended on it: a cast that is cut every
    -- time and is the mob's only one keeps its row, "Cast: interrupted 6x")
    local sized = false
    for _, x in ipairs(m.abil) do if x.kind == g.kind and x.len then sized = true end end
    if sized or g.cut == 0 then g.unplaced = true return false end
  end
  local isNew = not a
  if not a then a = newAbility(m, g.kind); m.abil[#m.abil + 1] = a end
  -- (known from the meter alone until now: how it is cast is known from here on)
  if a.kind == "aura" and (g.kind == "cast" or g.kind == "channel" or g.kind == "instant") then
    -- (a debuff of its own until now, and here is the cast of that spell: the row is the cast from here on, the
    -- debuff on it, timed by its casts and not by where it landed)
    a.kind, a.first, a.gaps, a.ph = g.kind, nil, {}, nil
  elseif g.kind ~= "nocast" and (a.kind == "nocast" or (a.kind == "cast" and g.kind ~= "cast" and a.casts == 0)) then a.kind = g.kind end
  if g.id and a.id ~= g.id then
    -- (named now: any other entry that already holds this spell takes this one in)
    a.id, a.cands, a.amb = g.id, nil, nil
  end
  if not short then a.fps[g.key] = true end
  if g.live and not short then a.lives[g.live] = true end
  a.name = g.name or a.name
  if not g.noSrc then a.src = g.src or g.mob or a.src end
  if short then a.cut = a.cut + g.n end
  if a.len and g.len and a.len ~= g.len and not short then a.len2 = g.len end
  a.len = a.len or g.len
  if g.nointr ~= nil then a.nointr = g.nointr end
  a.school = g.school or a.school
  if g.avoidable ~= nil then a.avoidable = g.avoidable end
  if g.deadly then a.deadly = true end
  -- (damage with no cast seen is hits, not casts: its rhythm is learned, the cast count is not touched)
  if g.kind == "nocast" then a.ticks = (a.ticks or 0) + g.n else a.casts = a.casts + g.n end
  a.cut = a.cut + g.cut
  if a.pullStamp ~= m.pulls then a.pullStamp = m.pulls; a.pulls = a.pulls + 1 end
  if g.kind == "nocast" then
    -- (a debuff's own line is timed by where it lands, never by its ticks: "every 3 s" would warn all fight long)
    if a.casts == 0 and a.kind ~= "aura" then L.Times(a, g.times, cuts) end
  else
    if a.casts == g.n and (a.ticks or 0) > 0 then a.first, a.gaps, a.ph = nil, {}, nil end
    if g.kind == "melee" then L.Times(a, g.times, nil, true)
    else
      a._t = a._t or {}
      for _, t in ipairs(g.times) do a._t[#a._t + 1] = t end
      a._cuts = cuts or false
    end
  end
  a.hitN, a.hitSum = a.hitN + g.hitN, a.hitSum + g.hitSum
  if g.hitMin and (not a.hitMin or g.hitMin < a.hitMin) then a.hitMin = g.hitMin end
  if g.hitMax and (not a.hitMax or g.hitMax > a.hitMax) then a.hitMax = g.hitMax end
  a.targets = math.max(a.targets, g.targets or 0, g.mtargets or 0)
  -- (the times it did nothing to its target, by kind: resisted, absorbed, missed...)
  if g.none and g.none > 0 then
    a.none = (a.none or 0) + g.none
    a.noneHow = a.noneHow or {}
    for how, n in pairs(g.noneHow or {}) do a.noneHow[how] = (a.noneHow[how] or 0) + n end
  end
  if g.id then a.estN = a.estN + g.n end
  if g.cands and not a.id then
    a.cands = g.cands
    a.amb = a.amb or {}
    if #a.amb >= 12 then table.remove(a.amb, 1) end
    a.amb[#a.amb + 1] = { n = g.n, totals = g.candTotals }
    settle(a)
    if a.id then
      -- (settled: if the mob already had this spell as its own entry, the two become one)
      for i, o in ipairs(m.abil) do
        if o ~= a and o.id == a.id then
          -- (the entry it joins was a debuff's line until now, one you added: it is this cast from here on)
          if o.kind == "aura" and a.kind ~= "aura" and a.kind ~= "nocast" then o.kind, o.len = a.kind, o.len or a.len end
          mergeAbility(o, a)
          rekey(m, a, o)
          moveTimes(a, o)
          for j, x in ipairs(m.abil) do if x == a then table.remove(m.abil, j) break end end
          a = o
          break
        end
      end
    end
  end
  g.abilK = a.k
  return isNew
end

-- a fight into the store. fight = { encounter = { id, name }, mobs = { [name] = info }, dur, zone, sub, biomes, when }
-- groups are Group.Build's after Join.Run; spells are all the meter's (left: those no group explains, for the diag).
-- Returns { keys = { mob keys touched }, new = abilities first seen, unplaced = groups dropped }, or nil when the fight
-- named no mob at all.
function L.Fight(db, fight, groups, left, spells)
  spells = spells or left or {}
  local names, count = {}, 0
  local function seen(n) if n and not names[n] then names[n] = true; count = count + 1 end end
  for n in pairs(fight.mobs or {}) do seen(n) end
  for _, g in ipairs(groups) do seen(g.mob) end
  for _, s in ipairs(spells) do seen(s.mob) end
  local enc = fight.encounter
  -- creatures that fought with no name this client could read (the game may hide who a unit is in a fight, and a mob
  -- may die before it is ever named): what they cast is not filed under the one creature that did have a name. It is
  -- left out, and counted (result.unplaced, the diag)
  local unnamed = (fight.unnamed or 0) > 0
  if not enc then
    for _, g in ipairs(groups) do
      if (g.kind == "cast" or g.kind == "channel" or g.kind == "instant") and not (g.mob or g.src) then unnamed = true end
    end
  end
  if not enc and count == 0 then return nil end
  local only
  if count == 1 and not unnamed then only = next(names) end

  local touched, order, result = {}, {}, { keys = {}, new = 0, unplaced = 0 }
  local function mob(name)
    local key = enc and ("e:" .. enc.id) or ("n:" .. name)
    local m = touched[key]
    if m then return m end
    m = db.mobs[key]
    if not m then
      m = { key = key, abil = {}, pulls = 0, secs = 0 }; db.mobs[key] = m
      -- (a card made anew numbers its abilities from 1 again: what the game showed for an older card of this key,
      -- forgotten since, is not theirs)
      if K.looks then K.looks[key] = nil end
    end
    m.name = enc and enc.name or name
    m.boss = enc and enc.id or nil
    local info = not enc and fight.mobs and fight.mobs[name] or nil
    if info then
      m.ctype, m.class, m.level, m.cid = info.ctype or m.ctype, info.class or m.class, info.level or m.level, info.cid or m.cid
      -- (its health as read before a fight, with when: shown only while it is the latest fight's)
      if info.hp then m.hp, m.hpAt = info.hp, fight.when end
    end
    m.zone, m.sub = fight.zone or m.zone, fight.sub or m.sub
    if fight.biomes and #fight.biomes > 0 then m.biomes = fight.biomes end
    m.pulls = m.pulls + 1
    m.secs = m.secs + (fight.dur or 0)
    m.last = fight.when or m.last
    touched[key] = m
    order[#order + 1] = key
    return m
  end
  -- (a boss fight always has its entry, whatever was seen of it)
  if enc then
    local m = mob(enc.name)
    -- who was in its fight, by the game's own meter (fight.foes: each creature the group damaged) and by what was
    -- read of them before the pull (their health): m.crew[name] = { took = the most the group did to all of that
    -- name in one pull, n = how many of them in that pull, kill = what it took in the last kill, hp, cid, class }. The boss
    -- itself is among them where the encounter has its name
    for _, f in ipairs(fight.foes or {}) do
      if type(m.crew) ~= "table" then m.crew = {} end
      local c = m.crew[f.name]
      if not c then c = { took = 0, n = 1 }; m.crew[f.name] = c end
      -- (how much and how many are one pull's own pair, the pull the group did most to that name in: the most of
      -- each, taken apart, would be a fight that never was)
      if f.total >= (c.took or 0) then c.took, c.n = f.total, f.n or 1 end
      c.cid, c.class = f.cid or c.cid, f.class or c.class
      if fight.kill then c.kill = f.total end
    end
    -- (health as read before this pull, with when: another evening's read is another difficulty's as likely)
    for name, c in pairs(type(m.crew) == "table" and m.crew or {}) do
      local info = fight.mobs and fight.mobs[name]
      if info and info.hp then c.hp, c.hpAt = info.hp, fight.when end
    end
    -- (a dozen kinds at most: those the group did least to go)
    if type(m.crew) == "table" then
      local names = {}
      for name in pairs(m.crew) do names[#names + 1] = name end
      if #names > L.MAX_CREW then
        table.sort(names, function(x, y)
          local tx, ty = m.crew[x].took or 0, m.crew[y].took or 0
          if tx ~= ty then return tx > ty end
          return x < y
        end)
        for i = L.MAX_CREW + 1, #names do m.crew[names[i]] = nil end
      end
    end
  end
  local casted = {}
  -- the meter first: every spell of every mob, cast seen or not
  for _, s in ipairs(spells) do
    local who = enc and enc.name or s.mob or only
    if who and addSpell(mob(who), s) then result.new = result.new + 1 end
  end
  -- then what was timed: its casts, rhythm and hits, onto the spell it was named as (or kept unnamed)
  for _, g in ipairs(groups) do
    local who = enc and enc.name or g.mob or g.src or only
    -- (swings are split by who was hit, below: the pooled group is nobody's)
    if g.shared or g.kind == "melee" then who = nil end
    if who then
      local m = mob(who)
      if addGroup(m, g, m.key == fight.cutsKey and fight.cuts or nil) then result.new = result.new + 1 end
      if g.unplaced then result.unplaced = result.unplaced + 1 end
      if g.kind ~= "nocast" then casted[m.key] = true end
      g.mobKey = m.key
    elseif not g.shared and g.kind ~= "melee" then
      result.unplaced = result.unplaced + 1
    end
  end
  for _, key in ipairs(order) do
    for _, a in ipairs(touched[key].abil) do
      if a._t then
        table.sort(a._t)
        L.Times(a, a._t, a._cuts or nil)
        a._t, a._cuts = nil, nil
      end
    end
  end
  -- every creature that was in the fight has its card, cast or no cast: who it is, that it was met. (After the ones
  -- that did something, so the card a fight opens on is one with something on it)
  -- (how many of them cast or did damage by the meter: the Last pull is kept with the one that did, Fight.lua)
  local did = #order
  if not enc then
    local rest = {}
    for n in pairs(fight.mobs or {}) do if not touched["n:" .. n] then rest[#rest + 1] = n end end
    table.sort(rest)
    for _, n in ipairs(rest) do mob(n) end
    if did == 1 or (did == 0 and #order == 1) then result.one = order[1] end
  end
  -- (melee the game's meter did not name: the entry for it is made here)
  local function meleeOf(m, creature, make)
    for _, a in ipairs(m.abil) do
      if a.kind == "melee" and (not a.src or not creature or a.src == creature) then return a end
    end
    if not make then return nil end
    local a = newAbility(m, "melee")
    a.school, a.pulls, a.pullStamp = 1, 1, m.pulls
    if enc and creature then a.src = creature end
    m.abil[#m.abil + 1] = a
    result.new = result.new + 1
    return a
  end
  -- swings that could not be told apart between the creatures of the fight: kept on each one that cast nothing, as
  -- theirs together, until a fight tells that creature's own
  local sh = fight.meleeShared
  if sh and sh.n > 0 then
    for _, key in ipairs(order) do
      local m = touched[key]
      if enc or not casted[key] then
        local a = meleeOf(m, nil, true)
        if not (a.mel and a.mel.n > 0) and a.total <= 0 then
          local s = a.share
          if not s then s = { n = 0, sum = 0, pulls = 0 }; a.share = s end
          s.n, s.sum, s.pulls, s.mobs = s.n + sh.n, s.sum + sh.sum, s.pulls + 1, sh.mobs
          if sh.min and (not s.min or sh.min < s.min) then s.min = sh.min end
          if sh.max and (not s.max or sh.max > s.max) then s.max = sh.max end
        end
      end
    end
  end
  -- each creature's own swings, where they could be told (fight.melee = Melee.Split's, or Melee.Lone's for the one
  -- creature of a fight): the hit sizes, the swing time, crits, crushes, how often a swing is avoided
  for creature, d in pairs(fight.melee or {}) do
    local who = enc and enc.name or creature
    local m = touched[enc and ("e:" .. enc.id) or ("n:" .. who)]
    if m then
      for _, a in ipairs({ meleeOf(m, creature, fight.meleeOwn) }) do
        if a.kind == "melee" and (not a.src or a.src == creature) then
          a.share = nil
          -- (on a boss's card the row is this creature's from here on: the meter's melee of another is not this row)
          if enc and not a.src then a.src = creature end
          local mel = a.mel
          if not mel then mel = { n = 0, sum = 0, crit = 0, crush = 0, gaps = {}, miss = 0, dodge = 0, parry = 0, block = 0, pulls = 0 }; a.mel = mel end
          mel.n, mel.sum = mel.n + d.n, mel.sum + d.sum
          if d.min and (not mel.min or d.min < mel.min) then mel.min = d.min end
          if d.max and (not mel.max or d.max > mel.max) then mel.max = d.max end
          mel.crit, mel.crush = mel.crit + d.crit, mel.crush + d.crush
          mel.miss, mel.dodge, mel.parry, mel.block = mel.miss + d.miss, mel.dodge + d.dodge, mel.parry + d.parry, mel.block + d.block
          for _, g in ipairs(d.gaps) do
            if #mel.gaps >= 60 then table.remove(mel.gaps, 1) end
            mel.gaps[#mel.gaps + 1] = g
          end
          mel.pulls = mel.pulls + 1
          break
        end
      end
    end
  end
  -- (a card with nothing on it, a caster whose only cast was never seen to end, is not the one a fight opens on)
  local full, bare = {}, {}
  for _, key in ipairs(order) do
    local list = #touched[key].abil > 0 and full or bare
    list[#list + 1] = key
  end
  for _, key in ipairs(bare) do full[#full + 1] = key end
  result.keys = full
  L.Trim(db)
  return result
end

-- the debuffs a fight put on the group, after L.Fight: fight.auras = notes { t, id, name, kind, src, dur, n, icon }
-- (Auras.lua), fight.casts with each cast's group. A note is a mob's: its caster's; else, in a boss fight, the boss
-- entry's; else the one mob of the pull's; else nobody's, and it is let go. Only a mob this fight touched (res.keys):
-- never one made up.
-- What put it there:
--   an ability of that mob with the debuff's own spell; else a cast of it that ended up to 0.7 s before it, a channel
--     of it going then (its first tick puts it on) or ended up to 0.7 s before, or an instant of it within 0.4 s (one such ability, or the one of them known to put this debuff on); else
--     the ability already known to put it on. The debuff is that ability's (a.aura = { id, name, kind, dur, n = times
--     seen, hit = most of you at once }), and names it when nothing else ever did
--   none: an ability of its own, kind "aura", one a debuff spell and mob, counted and timed as an instant is. A spell
--     the meter listed as damage with no cast is that debuff
-- Its notes become groups ({ kind = "aura", abilK, mobKey, id, times }) added to groups, for the pull's lines and
-- the pull log, as a cast's are. Returns how many notes were let go
L.AURA_CAST, L.AURA_INSTANT, L.MAX_ABIL = 0.7, 0.4, 80
local function auraOn(a, x)
  local au = a.aura
  if not au then au = { id = x.id, n = 0, hit = 0 }; a.aura = au end
  au.name, au.kind, au.dur, au.icon = x.name or au.name, x.kind or au.kind, x.dur or au.dur, x.icon or au.icon
  au.n = au.n + 1
  au.hit = math.max(au.hit, x.n or 1)
  if x.stacks then au.stacks = math.max(au.stacks or 0, x.stacks) end
  -- (on which kinds of member it lands, counted over every landing: "on ranged")
  if type(x.roles) == "table" then
    au.on = au.on or {}
    for kind, n in pairs(x.roles) do au.on[kind] = (au.on[kind] or 0) + n end
  end
end
-- the kind of member a debuff lands on, when four landings in five were on that kind: "tank", "healer", "melee",
-- "ranged"; nil while it has landed fewer than three times, or lands on any of you
function L.AuraOn(au)
  if type(au) ~= "table" or type(au.on) ~= "table" then return nil end
  local total, best, most = 0, nil, 0
  for kind, n in pairs(au.on) do
    total = total + n
    if n > most then best, most = kind, n end
  end
  if total < 3 or best == "other" or most < 0.8 * total then return nil end
  return best
end
-- the words for it: "the tank", "2 healers", "ranged"
local function kindWords(kind, n)
  n = n or 1
  if kind == "tank" then return n > 1 and (n .. " tanks") or "the tank" end
  if kind == "healer" then return n > 1 and (n .. " healers") or "a healer" end
  if kind == "melee" or kind == "ranged" then return n > 1 and (n .. " " .. kind) or kind end
  return n > 1 and (n .. " of you") or "one of you"
end
L.KindWords = kindWords
-- one landing's kinds as words: "the tank", "2 ranged", "a healer, 2 ranged"; nil where no kind is known
local KINDS = { "tank", "healer", "melee", "ranged" }
function L.RolesWords(roles)
  if type(roles) ~= "table" then return nil end
  local parts, known = {}, false
  for _, kind in ipairs(KINDS) do
    local n = roles[kind]
    if n and n > 0 then parts[#parts + 1] = kindWords(kind, n); known = true end
  end
  if not known then return nil end
  local other = roles.other
  if other and other > 0 then parts[#parts + 1] = other .. " more" end
  return table.concat(parts, ", ")
end
local function fromSame(a, src) return not (a.src and src and a.src ~= src) end
-- An ability you add yourself, by its spell, for one the addon has not learned: a row of that spell with nothing seen
-- yet. A debuff that lands with this spell is it from then on (told to the timeline the moment it lands); a cast the
-- game's meter names with this spell after a fight becomes it, timed by its casts. Returns it; or nil, why, and the
-- row that already holds that spell
function L.AddSpell(m, id)
  if type(id) ~= "number" or id <= 0 or id ~= math.floor(id) then return nil, "A spell id like 12345." end
  for _, a in ipairs(m.abil) do
    if a.id == id then
      -- (known so far only as damage with no cast, a disease ticking: asked for by its id, it is a debuff's line of
      -- its own from here on, with a call, said the moment it lands and timed by where it lands)
      if a.kind == "nocast" and a.casts == 0 then
        a.kind, a.manual = "aura", true
        a.first, a.gaps, a.ph = nil, {}, nil
        -- (what the game showed of it as a debuff, on the ability that puts it on you, is this line's too)
        for _, o in ipairs(m.abil) do
          local au = o ~= a and o.aura
          if au and au.id == id and not a.aura then
            a.aura = { id = id, n = 0, hit = au.hit or 0, name = au.name, kind = au.kind, dur = au.dur, icon = au.icon, stacks = au.stacks }
          end
        end
        return a, nil, a
      end
      return nil, "It is on the list already.", a
    end
  end
  if #m.abil >= L.MAX_ABIL then return nil, "There is no room for more abilities here." end
  local a = newAbility(m, "aura")
  a.id, a.manual = id, true
  m.abil[#m.abil + 1] = a
  return a
end
-- (added by you and never seen: nothing is known of it but its spell)
function L.Unseen(a)
  return a.manual == true and a.casts == 0 and not a.aura and (a.total or 0) == 0 and (a.ticks or 0) == 0
end
-- one you added that was never seen, taken away again. What the game showed is not taken away line by line
function L.RemoveSpell(m, a)
  if not L.Unseen(a) then return false end
  for i, x in ipairs(m.abil) do if x == a then table.remove(m.abil, i) break end end
  if type(m.plan) == "table" then
    if type(m.plan.abil) == "table" then m.plan.abil[a.k] = nil end
    -- (a phase that began with it begins by hand from here on)
    for _, ph in ipairs(m.plan.phases or {}) do if ph.how == "ability" and ph.k == a.k then ph.how, ph.k = "manual", nil end end
  end
  return true
end
-- the ability of a mob (or of a timeline you were sent) that is this debuff on its own
function L.AuraOf(m, x)
  for _, a in ipairs(m.abil) do
    if a.kind == "aura" and a.id == x.id and fromSame(a, x.src) then return a end
  end
end
function L.Auras(db, fight, groups, res)
  local notes = fight.auras
  if not (notes and #notes > 0 and res and res.keys) then return 0 end
  local touched = {}
  for _, key in ipairs(res.keys) do touched[key] = db.mobs[key] end
  local enc = fight.encounter
  local only, count = nil, 0
  for name in pairs(fight.mobs or {}) do count = count + 1; only = name end
  if count ~= 1 or (fight.unnamed or 0) > 0 then only = nil end
  -- the moments a cast could have put one on: an instant's, a finished cast's end. In order of time. And the
  -- channels, by their start: one could have put it on from its start until a moment after its end
  local marks, chans = {}, {}
  for _, c in ipairs(fight.casts or {}) do
    local g = c.group
    if g and g.abilK and g.mobKey then
      if c.kind == "channel" then chans[#chans + 1] = c
      else
        local at = (c.kind == "instant" and c.t) or (c.how == "done" and c.tEnd) or nil
        if at then marks[#marks + 1] = { at = at, c = c } end
      end
    end
  end
  table.sort(marks, function(x, y) return x.at < y.at end)
  table.sort(chans, function(x, y) return x.t < y.t end)
  -- (the longest channel: none that began longer ago than that, and a moment, can still be putting a debuff on)
  local longest = 0
  for _, c in ipairs(chans) do longest = math.max(longest, (c.tEnd or fight.dur or math.huge) - c.t) end
  local byK = {}
  local function ability(m, k)
    local list = byK[m]
    if not list then list = {}; for _, a in ipairs(m.abil) do list[a.k] = a end; byK[m] = list end
    return list[k]
  end
  local dropped, own, order, later = 0, {}, {}, {}
  -- (for the pull's lines: on whom each landed, Fight)
  local onWhom = {}
  res.marks = onWhom
  -- (a note two casts could have put on waits until the rest of the fight's are placed: by then one of the two may be
  -- known for it. final: the second look, where it is an ability of its own if still nothing says whose it is)
  local function place(x, final)
    local key = (enc and ("e:" .. enc.id)) or (x.src and ("n:" .. x.src)) or (only and ("n:" .. only)) or nil
    local m = key and touched[key]
    if not m then dropped = dropped + 1
    else
      local by, from
      -- (a line you added for this very debuff is its own: no cast is given it, whatever cast put it there)
      local mine = L.AuraOf(m, x)
      local yours = mine ~= nil and mine.manual == true
      if not yours then
        for _, a in ipairs(m.abil) do
          if a.id == x.id and a.kind ~= "aura" and a.kind ~= "nocast" and a.kind ~= "melee" and fromSame(a, x.src) then by = a break end
        end
      end
      if not by and not yours then
        local cands, lo, hi = {}, 1, #marks + 1
        while lo < hi do
          local mid = math.floor((lo + hi) / 2)
          if marks[mid].at < x.t - L.AURA_CAST then lo = mid + 1 else hi = mid end
        end
        local function consider(c)
          if c.group.mobKey == key and not (x.src and c.src and x.src ~= c.src) then
            local a = ability(m, c.group.abilK)
            if a and a.kind ~= "aura" and (not a.aura or a.aura.id == x.id) then
              -- (the cast itself is kept with the ability: the latest of its casts that could have)
              if not cands[a] then cands[#cands + 1] = a end
              cands[a] = c
            end
          end
        end
        for i = lo, #marks do
          local e = marks[i]
          if e.at > x.t + L.AURA_INSTANT then break end
          local c = e.c
          if (c.kind == "instant" and math.abs(e.at - x.t) <= L.AURA_INSTANT) or (c.kind ~= "instant" and e.at <= x.t) then consider(c) end
        end
        -- (the channels that could: from the first that began no longer ago than the longest one lasts)
        local from = x.t - longest - L.AURA_CAST
        local clo, chi = 1, #chans + 1
        while clo < chi do
          local mid = math.floor((clo + chi) / 2)
          if chans[mid].t < from then clo = mid + 1 else chi = mid end
        end
        for i = clo, #chans do
          local c = chans[i]
          if c.t > x.t then break end
          if x.t <= (c.tEnd or math.huge) + L.AURA_CAST then consider(c) end
        end
        if #cands == 1 then by, from = cands[1], cands[cands[1]]
        else
          -- (several could have: the one known to put this debuff on, when exactly one is; none: the one known)
          local known
          for _, a in ipairs(#cands > 1 and cands or m.abil) do
            if a.kind ~= "aura" and a.aura and a.aura.id == x.id and fromSame(a, x.src) then
              if known and #cands > 1 then known = nil break end
              known = known or a
            end
          end
          by = known
          from = known and cands[known] or nil
          if not by and #cands > 1 and not final then later[#later + 1] = x return end
        end
      end
      if by then
        auraOn(by, x)
        -- (a cast the game's meter never named is named by what it puts on you)
        if not by.id and not by.cands and not by.name then by.name, by.named = x.name, "aura" end
        -- (for the pull's lines: on whom it landed and how many times over, on the line of the cast that put it there)
        onWhom[#onWhom + 1] = { mk = key, k = by.k, t = x.t, ct = type(from) == "table" and from.t or nil, who = x.who, role = x.role, st = x.stacks, n = x.n, deb = x.name, roles = x.roles }
      else
        local a = L.AuraOf(m, x)
        if not a then
          -- (damage the meter listed under this spell, with no cast seen: that was this debuff)
          for _, o in ipairs(m.abil) do
            if o.kind == "nocast" and o.id == x.id and fromSame(o, x.src) then
              a = o
              a.kind = "aura"
              if a.casts == 0 then a.first, a.gaps, a.ph = nil, {}, nil end
              break
            end
          end
        end
        if not a and #m.abil < L.MAX_ABIL then
          a = newAbility(m, "aura")
          a.id = x.id
          m.abil[#m.abil + 1] = a
          res.new = (res.new or 0) + 1
          if byK[m] then byK[m][a.k] = a end
        end
        if a then
          a.name = a.name or x.name
          -- (out of a boss fight the mob is who cast it, as a cast's caster is)
          a.src = a.src or x.src or (not enc and m.name) or nil
          auraOn(a, x)
          local o = own[a]
          if not o then o = { m = m, times = {} }; own[a] = o; order[#order + 1] = a end
          o.times[#o.times + 1] = x.t
          onWhom[#onWhom + 1] = { mk = key, k = a.k, t = x.t, ct = x.t, who = x.who, role = x.role, st = x.stacks, n = x.n, roles = x.roles }
        else
          dropped = dropped + 1
        end
      end
    end
  end
  for _, x in ipairs(notes) do place(x, false) end
  for _, x in ipairs(later) do place(x, true) end
  -- each debuff of its own: its uses this pull, timed as an instant's are, and its lines
  for _, a in ipairs(order) do
    local o = own[a]
    local m = o.m
    table.sort(o.times)
    a.casts = a.casts + #o.times
    if a.pullStamp ~= m.pulls then a.pullStamp = m.pulls; a.pulls = a.pulls + 1 end
    L.Times(a, o.times, m.key == fight.cutsKey and fight.cuts or nil)
    groups[#groups + 1] = { kind = "aura", key = "aura|" .. a.id, abilK = a.k, mobKey = m.key, id = a.id, times = o.times, n = #o.times }
  end
  res.auraDropped = dropped
  return dropped
end

-- the oldest mobs go first once there are too many; bosses stay
function L.Trim(db)
  local list = {}
  for key, m in pairs(db.mobs) do if not m.boss then list[#list + 1] = m end end
  if #list <= L.MAX_MOBS then return end
  table.sort(list, function(a, b) return (a.last or 0) < (b.last or 0) end)
  for i = 1, #list - L.MAX_MOBS do db.mobs[list[i].key] = nil; if K.looks then K.looks[list[i].key] = nil end end
end

-- how often: { lo, hi, mid, n, regular } from the gaps between casts, nil with fewer than two. A gap near twice the
-- usual is a cast that was not seen and is left out
function L.Timer(a) return L.TimerOf(a.gaps) end
function L.TimerOf(gaps)
  local n = gaps and #gaps or 0
  if n < 2 then return nil end
  local s = {}
  for i = 1, n do s[i] = gaps[i] end
  table.sort(s)
  local mid = s[math.floor((n + 1) / 2)]
  if n >= 4 then
    for i = #s, 1, -1 do if s[i] > 1.8 * mid then table.remove(s, i) end end
    mid = s[math.floor((#s + 1) / 2)]
  end
  if #s >= 6 then table.remove(s, 1); table.remove(s) end
  local lo, hi = s[1], s[#s]
  return { lo = lo, hi = hi, mid = mid, n = n, regular = (hi - lo) <= math.max(3, 0.3 * mid) }
end

-- damage of one hit: { lo, hi, avg, est } (est: no hits were readable, the fight's total over the casts seen)
function L.Damage(a)
  if a.hitN > 0 then return { lo = a.hitMin, hi = a.hitMax, avg = a.hitSum / a.hitN } end
  if a.total > 0 and a.estN > 0 and a.kind ~= "melee" then return { avg = a.total / a.estN, est = true } end
  if a.total > 0 then return { total = a.total, per = a.total / math.max(1, a.seenIn or a.pulls or 1) } end
  return nil
end

-- what a known mob does next. state.last[ability] = when it was last seen this pull (seconds since the pull).
-- Returns { { a = ability, eta = seconds since the pull, lo, hi } } for the next 30 s, soonest first
function L.Predict(m, state, t)
  local out = {}
  for _, a in ipairs(m.abil) do
    if a.kind == "cast" or a.kind == "instant" or a.kind == "channel" or a.kind == "aura" then
      local last = state.last[a]
      local eta, lo, hi
      if last then
        local tm = L.Timer(a)
        if tm and tm.regular then eta, lo, hi = last + tm.mid, last + tm.lo, last + tm.hi end
      elseif a.first and (a.first.n >= 2 or m.boss) and a.first.max - a.first.min <= 6 then
        eta, lo, hi = (a.first.min + a.first.max) / 2, a.first.min, a.first.max
      end
      if eta and eta - t <= 30 and eta - t >= -3 then out[#out + 1] = { a = a, eta = eta, lo = lo, hi = hi } end
    end
  end
  table.sort(out, function(x, y) return x.eta < y.eta end)
  return out
end
-- the stored abilities a cast in progress can be (by its live signature)
function L.Match(m, live)
  local out = {}
  for _, a in ipairs(m.abil) do if a.lives[live] then out[#out + 1] = a end end
  return out
end

-- a card's words for an ability, most important first: damage, how often, AoE, damage type; then how it is cast
-- a creature's swing time: the middle gap between its swings on one member
function L.Swing(mel)
  local n = mel and #mel.gaps or 0
  if n < 3 then return nil end
  local s = {}
  for i = 1, n do s[i] = mel.gaps[i] end
  table.sort(s)
  return s[math.floor((n + 1) / 2)]
end
local function pct(n, of) return math.floor(100 * n / of + 0.5) end
-- melee's own words: the average hit and its range, the swing time, damage a second, crits, crushes, avoidance; or,
-- where the swings could not be told from another creature's, the total a fight and why
local function describeMelee(a, m)
  local parts = {}
  local mel = a.mel
  if not (mel and mel.n > 0) then
    -- (swings seen, but not whose: the creatures of that pull together)
    local sh = a.share
    if sh and sh.n > 0 and a.total <= 0 then
      parts[#parts + 1] = "hits " .. K.Amount(sh.sum / sh.n) .. ((sh.max - sh.min >= 1) and (" (" .. K.Amount(sh.min) .. "-" .. K.Amount(sh.max) .. ")") or "")
      parts[#parts + 1] = K.School(1)
      parts[#parts + 1] = (sh.mobs or 0) >= 2 and ("the " .. sh.mobs .. " creatures of that pull together: whose swing was whose is not known")
        or "whose swings these were is not known"
      return parts
    end
    if a.total > 0 then parts[#parts + 1] = "~" .. K.Amount(a.total / math.max(1, a.seenIn or a.pulls or 1)) .. " a fight" end
    parts[#parts + 1] = "no hit-by-hit detail yet: its swings shared a target with another's"
    return parts
  end
  local avg = mel.sum / mel.n
  parts[#parts + 1] = "hits " .. K.Amount(avg) .. ((mel.max - mel.min >= 1) and (" (" .. K.Amount(mel.min) .. "-" .. K.Amount(mel.max) .. ")") or "")
  local swing = L.Swing(mel)
  if swing then
    parts[#parts + 1] = "a swing every " .. K.Secs(swing) .. " s"
    parts[#parts + 1] = "~" .. K.Amount(avg / swing) .. " a second"
  end
  parts[#parts + 1] = K.School(a.school or 1)
  if mel.crit > 0 then parts[#parts + 1] = pct(mel.crit, mel.n) .. "% crits" end
  if mel.crush > 0 then parts[#parts + 1] = pct(mel.crush, mel.n) .. "% crushing" end
  local off = mel.miss + mel.dodge + mel.parry + mel.block
  if off > 0 then parts[#parts + 1] = pct(off, mel.n + off) .. "% missed or avoided" end
  parts[#parts + 1] = "from " .. mel.n .. " swings"
  return parts
end
-- how often it did nothing to its target, in the card's words: "resisted 4x", "resisted 3x, absorbed 1x"
local NONE_WORD = { RESIST = "resisted", ABSORB = "absorbed", IMMUNE = "immune", REFLECT = "reflected", DEFLECT = "deflected",
  EVADE = "evaded", MISS = "missed", DODGE = "dodged", PARRY = "parried", BLOCK = "blocked" }
function L.NoneWords(a)
  if not (a.none and a.none > 0) then return nil end
  local list = {}
  for how, n in pairs(a.noneHow or {}) do list[#list + 1] = { how = how, n = n } end
  table.sort(list, function(x, y) if x.n ~= y.n then return x.n > y.n end return x.how < y.how end)
  local out = {}
  for i, e in ipairs(list) do if i <= 2 then out[#out + 1] = (NONE_WORD[e.how] or "avoided") .. " " .. e.n .. "x" end end
  return #out > 0 and table.concat(out, ", ") or nil
end
-- how often and when first: an ability's rhythm in the card's words
local function rhythm(parts, a, m)
  local tm = L.Timer(a)
  if tm then
    if not tm.regular then parts[#parts + 1] = "no steady timer (" .. K.Secs(tm.lo) .. "-" .. K.Secs(tm.hi) .. " s)"
    elseif tm.hi - tm.lo < 1 then parts[#parts + 1] = "every " .. K.Secs(tm.mid) .. " s"
    else parts[#parts + 1] = "every " .. K.Secs(tm.lo) .. "-" .. K.Secs(tm.hi) .. " s" end
  elseif a.casts == 1 then parts[#parts + 1] = "seen once"
  elseif a.casts > 1 then parts[#parts + 1] = "seen " .. a.casts .. " times"
  elseif a.kind ~= "melee" and a.kind ~= "nocast" then parts[#parts + 1] = "no cast seen yet" end
  if a.first and a.kind ~= "nocast" and (a.first.n >= 2 or (m and m.boss)) then
    if a.first.max - a.first.min < 1 then parts[#parts + 1] = "first at " .. K.Clock(a.first.min)
    else parts[#parts + 1] = "first at " .. K.Clock(a.first.min) .. "-" .. K.Clock(a.first.max) end
  end
end
-- a debuff's own words: its type as the game names it, how long it lasts
local function auraWords(au)
  local w = {}
  w[#w + 1] = au.kind
  if au.dur then w[#w + 1] = K.Secs(au.dur) .. " s" end
  return w
end
-- a debuff on its own: its type, how long, on how many of you, then its rhythm as an instant's
local function describeAura(a, m)
  local au = a.aura or {}
  local parts = { au.kind or "debuff" }
  if au.dur then parts[#parts + 1] = "lasts " .. K.Secs(au.dur) .. " s" end
  local kind = L.AuraOn(au)
  if kind then parts[#parts + 1] = "on " .. kindWords(kind, au.hit)
  elseif (au.hit or 0) > 1 then parts[#parts + 1] = "on " .. au.hit .. " of you" end
  -- (known so far by its ticks alone, a line of its own since you asked for it: what it does a tick, and nothing
  -- of "no cast seen yet": it was seen, ticking)
  if a.casts == 0 and (a.ticks or 0) > 0 then
    local d = L.Damage(a)
    if d and d.avg then parts[#parts + 1] = K.Amount(d.avg) .. " a tick" end
    return parts
  end
  rhythm(parts, a, m)
  return parts
end
function L.Describe(a, m)
  if a.kind == "melee" then return describeMelee(a, m) end
  if L.Unseen(a) then return { "added by you", "not seen yet" } end
  if a.kind == "aura" then return describeAura(a, m) end
  local parts = {}
  local d = L.Damage(a)
  local none = L.NoneWords(a)
  if d then
    if d.lo and d.hi and d.hi - d.lo >= 1 then parts[#parts + 1] = K.Amount(d.lo) .. "-" .. K.Amount(d.hi)
    elseif d.avg then parts[#parts + 1] = (d.est and "~" or "") .. K.Amount(d.avg)
    else parts[#parts + 1] = "~" .. K.Amount(d.per) .. " a fight" end
  elseif none then parts[#parts + 1] = "never landed: " .. none; none = nil
  else parts[#parts + 1] = "no damage seen" end
  rhythm(parts, a, m)
  -- (what it puts on you: "applies Curse of Blood (Curse, 30 s) to 3")
  local au = a.aura
  if au and au.name then
    local w = auraWords(au)
    local kind = L.AuraOn(au)
    parts[#parts + 1] = "applies " .. au.name .. (#w > 0 and (" (" .. table.concat(w, ", ") .. ")") or "")
      .. (kind and (" to " .. kindWords(kind, au.hit)) or ((au.hit or 0) > 1 and (" to " .. au.hit) or ""))
  end
  if a.kind ~= "melee" then
    parts[#parts + 1] = a.targets >= 2 and ("AoE (" .. a.targets .. " hit)") or a.targets == 1 and "single target" or nil
  end
  parts[#parts + 1] = K.School(a.school)
  local how
  if a.kind == "cast" then how = a.len and (K.Secs(a.len) .. " s cast") or "cast"
  elseif a.kind == "channel" then how = a.len and (K.Secs(a.len) .. " s channel") or "channel"
  elseif a.kind == "instant" then how = "instant"
  elseif a.kind == "nocast" then
    how = "no cast seen"
    -- (a debuff one of its abilities puts on you: that line is where its call goes)
    for _, o in ipairs(m and m.abil or {}) do
      if o ~= a and a.id and o.aura and o.aura.id == a.id then how = "put on by " .. L.Name(o) break end
    end
  end
  if how and a.len2 then how = how .. " (also " .. K.Secs(a.len2) .. " s)" end
  parts[#parts + 1] = how
  if a.kind == "cast" or a.kind == "channel" then
    if a.nointr == true then parts[#parts + 1] = "not interruptible"
    elseif a.cut > 0 then parts[#parts + 1] = "interrupted " .. a.cut .. "x" end
  end
  if a.deadly then parts[#parts + 1] = "deadly" end
  if a.avoidable then parts[#parts + 1] = "avoidable" end
  if none then parts[#parts + 1] = none end
  return parts
end
-- A mob's health for its head: as read before its latest fight, and only that (a boss: before its last pull). A read
-- of another evening may be another difficulty's, or a namesake's: it is never shown as this one's
function L.Health(m)
  if m.boss then
    local lp = type(m.lastPull) == "table" and m.lastPull or nil
    return lp and lp.when == m.last and lp.hp or nil
  end
  return m.hp and m.hpAt == m.last and m.hp or nil
end
-- one kind of creature of a boss's fight, in words: its health where that was read before the latest pull (one
-- creature's: "each" where there were several), else what the group did to all of that name in the pull it did
-- most to them ("in all" where there were several)
local function crewFact(m, c)
  local many = (c.n or 1) > 1
  if c.hp and c.hpAt == m.last then return K.Amount(c.hp) .. " health" .. (many and " each" or "") end
  if (c.took or 0) > 0 then return "took " .. K.Amount(c.took) .. (many and " in all" or "") end
  return nil
end
-- (one of them, for a row that names it, with how many the game's meter told apart: "3 of them, took 12.0k in all")
function L.CrewFact(m, name)
  local c = m.boss and type(m.crew) == "table" and m.crew[name] or nil
  local fact = c and crewFact(m, c) or nil
  if not fact then return nil end
  return ((c.n or 1) > 1 and (c.n .. " of them, ") or "") .. fact
end
-- who else was in a boss's fight, in words, the ones the group did most to first: "Cinder Imp x3, took 12.0k in
-- all", "Imp Overseer, 80.0k health"
function L.CrewWords(m, most)
  local out, list = {}, {}
  for name, c in pairs(m.boss and type(m.crew) == "table" and m.crew or {}) do
    if name ~= m.name then list[#list + 1] = { name = name, c = c } end
  end
  table.sort(list, function(x, y)
    local tx, ty = x.c.took or 0, y.c.took or 0
    if tx ~= ty then return tx > ty end
    return x.name < y.name
  end)
  for i, e in ipairs(list) do
    if i > (most or 6) then out[#out + 1] = "+" .. (#list - i + 1) .. " more" break end
    local c = e.c
    local fact = crewFact(m, c)
    out[#out + 1] = e.name .. ((c.n or 1) > 1 and (" x" .. c.n) or "") .. (fact and (", " .. fact) or "")
  end
  return out
end
-- an ability's label without the client: the stored name, else what kind of thing it is
function L.Label(a)
  if a.kind == "melee" then return "Melee" end
  if a.name then return a.name end
  if a.kind == "aura" then return "Debuff" end
  if a.kind == "cast" then return a.len and (K.Secs(a.len) .. " s cast") or "Cast" end
  if a.kind == "channel" then return "Channel" end
  if a.kind == "instant" then return "Instant" end
  local school = K.School(a.school)
  return school and (school .. " damage with no cast") or "Damage with no cast"
end
-- an ability's name: the client's for its spell, else its label
function L.Name(a)
  if a.id and a.kind ~= "melee" and C_Spell and C_Spell.GetSpellName then
    local n = K.Ask(C_Spell.GetSpellName, a.id)
    if type(n) == "string" and n ~= "" then return n end
  end
  return L.Label(a)
end
-- abilities for a card: the most damage first, melee last
function L.Sorted(m)
  local list = {}
  for _, a in ipairs(m.abil) do list[#list + 1] = a end
  local function weight(a) return (a.kind == "melee" and -1 or 0) * 1e12 + math.max(a.hitSum, a.total) end
  table.sort(list, function(x, y)
    local wx, wy = weight(x), weight(y)
    if wx ~= wy then return wx > wy end
    return x.casts > y.casts
  end)
  return list
end
-- you say an ability that was timed but never named is this spell: it takes the spell, and if the mob already has
-- that spell from the meter (its damage, with no cast seen) the two become one. Returns the ability that remains
function L.Tie(m, a, id)
  for i, o in ipairs(m.abil) do
    if o ~= a and o.id == id and (not o.src or not a.src or o.src == a.src) then
      local kind, len = a.kind, a.len
      if o.kind == "nocast" and a.kind ~= "nocast" then o.first, o.gaps, o.ph = nil, {}, nil end
      mergeAbility(o, a)
      if a.ph then o.ph = o.ph or {}; for id, seg in pairs(a.ph) do o.ph[id] = o.ph[id] or seg end end
      if o.kind == "nocast" or o.casts == a.casts then o.kind = kind end
      o.len = o.len or len
      -- (what you had set for the one that goes moves to the one that stays)
      rekey(m, a, o)
      for j, x in ipairs(m.abil) do if x == a then table.remove(m.abil, j) break end end
      return o
    end
  end
  a.id, a.cands, a.amb, a.tied = id, nil, nil, true
  return a
end
-- the last pull learned again with phases you have just defined: the rhythm of each ability in it is taken from that
-- pull alone, stretch by stretch (what was kept from earlier pulls mixed the phases and is let go)
-- cuts: { { t, id } } in order; lines: m.lastPull.lines
function L.Replay(m, cuts)
  local lp = type(m.lastPull) == "table" and m.lastPull or nil
  if not lp then return false end
  local by = {}
  for _, line in ipairs(lp.lines) do
    if line.k then by[line.k] = by[line.k] or {}; table.insert(by[line.k], line.t) end
  end
  for _, a in ipairs(m.abil) do
    local times = by[a.k]
    local cutIn = cuts and cuts[1] and times and times[#times] >= cuts[1].t
    -- (an ability whose lines were thinned to fit the pull's cap keeps the timing it has: half its lines would lie)
    if times and a.kind ~= "melee" and (cutIn or a.ph) and not (lp.thin and lp.thin[a.k]) then
      a.first, a.gaps, a.ph = nil, {}, nil
      L.Times(a, times, cuts)
    end
  end
  return true
end
function L.Forget(db, key) db.mobs[key] = nil; if K.looks then K.looks[key] = nil end end
function L.ForgetAll(db)
  for k in pairs(db.mobs) do db.mobs[k] = nil end
  if K.looks then for k in pairs(K.looks) do K.looks[k] = nil end end
end
