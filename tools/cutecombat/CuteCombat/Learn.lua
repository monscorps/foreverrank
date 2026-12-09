-- SPDX-License-Identifier: GPL-3.0-or-later
-- Learn: merges a fight's named groups into what is stored for a mob, and reads it back as timers and card lines.
-- No client calls (tested alone). Stored per mob (db.mobs[key]): who it is, where it was met, pulls, and its abilities.
-- A boss is keyed by its encounter ("e:<id>"), a mob by its name ("n:<name>").
local _, K = ...
local L = {}
K.Learn = L

L.MAX_GAPS = 40
L.MAX_MOBS = 400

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
  for _, x in ipairs(m.abil) do
    if x.id == s.id and (not x.src or not s.mob or x.src == s.mob) then a = x end
  end
  local isNew = not a
  if not a then
    a = newAbility(m, (s.melee and "melee") or ((s.cast or 0) > 0 and "cast") or "nocast")
    a.id = s.id
    if (s.cast or 0) > 0 then a.len = s.cast end
    m.abil[#m.abil + 1] = a
  end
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
  -- (a second pattern of one spell: its other kind and length are kept for the card)
  if a.len and into.len and a.len ~= into.len then into.len2 = a.len end
  into.school = into.school or a.school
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
  if byId and byFp and byId ~= byFp then
    mergeAbility(byId, byFp)
    for i, a in ipairs(m.abil) do if a == byFp then table.remove(m.abil, i) break end end
    byFp = nil
  end
  local a = byId or byFp
  local isNew = not a
  if not a then a = newAbility(m, g.kind); m.abil[#m.abil + 1] = a end
  -- (known from the meter alone until now: how it is cast is known from here on)
  if g.kind ~= "nocast" and (a.kind == "nocast" or (a.kind == "cast" and g.kind ~= "cast" and a.casts == 0)) then a.kind = g.kind end
  if g.id and a.id ~= g.id then
    -- (named now: any other entry that already holds this spell takes this one in)
    a.id, a.cands, a.amb = g.id, nil, nil
  end
  a.fps[g.key] = true
  if g.live then a.lives[g.live] = true end
  a.name = g.name or a.name
  if not g.noSrc then a.src = g.src or g.mob or a.src end
  if a.len and g.len and a.len ~= g.len then a.len2 = g.len end
  a.len = a.len or g.len
  if g.nointr ~= nil then a.nointr = g.nointr end
  a.school = g.school or a.school
  if g.avoidable ~= nil then a.avoidable = g.avoidable end
  if g.deadly then a.deadly = true end
  -- (damage with no cast seen is hits, not casts: its rhythm is learned, the cast count is not touched)
  if g.kind == "nocast" then a.ticks = (a.ticks or 0) + g.n else a.casts = a.casts + g.n end
  a.cut = a.cut + g.cut
  if a.pullStamp ~= m.pulls then a.pullStamp = m.pulls; a.pulls = a.pulls + 1 end
  L.Times(a, g.times, g.kind ~= "melee" and cuts or nil, g.kind == "melee")
  a.hitN, a.hitSum = a.hitN + g.hitN, a.hitSum + g.hitSum
  if g.hitMin and (not a.hitMin or g.hitMin < a.hitMin) then a.hitMin = g.hitMin end
  if g.hitMax and (not a.hitMax or g.hitMax > a.hitMax) then a.hitMax = g.hitMax end
  a.targets = math.max(a.targets, g.targets or 0, g.mtargets or 0)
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
          mergeAbility(o, a)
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
  if not enc and count == 0 then return nil end
  local only
  if count == 1 then only = next(names) end

  local touched, order, result = {}, {}, { keys = {}, new = 0, unplaced = 0 }
  local function mob(name)
    local key = enc and ("e:" .. enc.id) or ("n:" .. name)
    local m = touched[key]
    if m then return m end
    m = db.mobs[key]
    if not m then m = { key = key, abil = {}, pulls = 0, secs = 0 }; db.mobs[key] = m end
    m.name = enc and enc.name or name
    m.boss = enc and enc.id or nil
    local info = not enc and fight.mobs and fight.mobs[name] or nil
    if info then
      m.ctype, m.class, m.level, m.cid = info.ctype or m.ctype, info.class or m.class, info.level or m.level, info.cid or m.cid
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
    elseif not g.shared and g.kind ~= "melee" then
      result.unplaced = result.unplaced + 1
    end
  end
  -- each creature's own swings, where they could be told (fight.melee = Melee.Split's): the hit sizes, the swing time,
  -- crits, crushes, how often a swing is avoided
  for creature, d in pairs(fight.melee or {}) do
    local who = enc and enc.name or creature
    local m = touched[enc and ("e:" .. enc.id) or ("n:" .. who)]
    if m then
      for _, a in ipairs(m.abil) do
        if a.kind == "melee" and (not a.src or a.src == creature) then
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
  result.keys = order
  L.Trim(db)
  return result
end

-- the oldest mobs go first once there are too many; bosses stay
function L.Trim(db)
  local list = {}
  for key, m in pairs(db.mobs) do if not m.boss then list[#list + 1] = m end end
  if #list <= L.MAX_MOBS then return end
  table.sort(list, function(a, b) return (a.last or 0) < (b.last or 0) end)
  for i = 1, #list - L.MAX_MOBS do db.mobs[list[i].key] = nil end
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
    if a.kind == "cast" or a.kind == "instant" or a.kind == "channel" then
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
function L.Describe(a, m)
  if a.kind == "melee" then return describeMelee(a, m) end
  local parts = {}
  local d = L.Damage(a)
  if d then
    if d.lo and d.hi and d.hi - d.lo >= 1 then parts[#parts + 1] = K.Amount(d.lo) .. "-" .. K.Amount(d.hi)
    elseif d.avg then parts[#parts + 1] = (d.est and "~" or "") .. K.Amount(d.avg)
    else parts[#parts + 1] = "~" .. K.Amount(d.per) .. " a fight" end
  else parts[#parts + 1] = "no damage seen" end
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
  if a.kind ~= "melee" then
    parts[#parts + 1] = a.targets >= 2 and ("AoE (" .. a.targets .. " hit)") or a.targets == 1 and "single target" or nil
  end
  parts[#parts + 1] = K.School(a.school)
  local how
  if a.kind == "cast" then how = a.len and (K.Secs(a.len) .. " s cast") or "cast"
  elseif a.kind == "channel" then how = a.len and (K.Secs(a.len) .. " s channel") or "channel"
  elseif a.kind == "instant" then how = "instant"
  elseif a.kind == "nocast" then how = "no cast seen" end
  if how and a.len2 then how = how .. " (also " .. K.Secs(a.len2) .. " s)" end
  parts[#parts + 1] = how
  if a.kind == "cast" or a.kind == "channel" then
    if a.nointr == true then parts[#parts + 1] = "not interruptible"
    elseif a.cut > 0 then parts[#parts + 1] = "interrupted " .. a.cut .. "x" end
  end
  if a.deadly then parts[#parts + 1] = "deadly" end
  if a.avoidable then parts[#parts + 1] = "avoidable" end
  return parts
end
-- an ability's label without the client: the stored name, else what kind of thing it is
function L.Label(a)
  if a.kind == "melee" then return "Melee" end
  if a.name then return a.name end
  if a.kind == "cast" then return a.len and (K.Secs(a.len) .. " s cast") or "Cast" end
  if a.kind == "channel" then return "Channel" end
  if a.kind == "instant" then return "Instant" end
  return "Damage with no cast"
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
      mergeAbility(o, a)
      if o.kind == "nocast" or o.casts == a.casts then o.kind = kind end
      o.len = o.len or len
      -- (what you had set for the one that goes moves to the one that stays)
      local p = type(m.plan) == "table" and m.plan or nil
      if p and p.abil and p.abil[a.k] then p.abil[o.k] = p.abil[o.k] or p.abil[a.k]; p.abil[a.k] = nil end
      for j, x in ipairs(m.abil) do if x == a then table.remove(m.abil, j) break end end
      if type(m.lastPull) == "table" then
        for _, line in ipairs(m.lastPull.lines) do if line.k == a.k then line.k = o.k end end
      end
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
    if times and a.kind ~= "melee" then
      a.first, a.gaps, a.ph = nil, {}, nil
      L.Times(a, times, cuts)
    end
  end
  return true
end
function L.Forget(db, key) db.mobs[key] = nil end
function L.ForgetAll(db) for k in pairs(db.mobs) do db.mobs[k] = nil end end
