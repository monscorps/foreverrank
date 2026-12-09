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
-- every spell the meter lists for a mob is one of its abilities, seen cast or not: its total, who it hit, the game's
-- marks. So a mob that only meleed, and a spell no cast could be tied to, are still on the card
local function addSpell(m, s)
  local a
  for _, x in ipairs(m.abil) do if x.id == s.id then a = x end end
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

local function addGroup(m, g)
  local byId, byFp
  for _, a in ipairs(m.abil) do
    if g.id and a.id == g.id then byId = a end
    if a.fps[g.key] then byFp = a end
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
  a.src = g.src or g.mob or a.src
  if a.len and g.len and a.len ~= g.len then a.len2 = g.len end
  a.len = a.len or g.len
  if g.nointr ~= nil then a.nointr = g.nointr end
  a.school = g.school or a.school
  if g.avoidable ~= nil then a.avoidable = g.avoidable end
  if g.deadly then a.deadly = true end
  a.casts, a.cut = a.casts + g.n, a.cut + g.cut
  if a.pullStamp ~= m.pulls then a.pullStamp = m.pulls; a.pulls = a.pulls + 1 end
  if g.kind ~= "melee" and g.times[1] then
    local f, t = a.first, g.times[1]
    if not f then a.first = { min = t, max = t, n = 1 }
    else f.min, f.max, f.n = math.min(f.min, t), math.max(f.max, t), f.n + 1 end
  end
  for i = 2, #g.times do
    if #a.gaps >= L.MAX_GAPS then table.remove(a.gaps, 1) end
    a.gaps[#a.gaps + 1] = g.times[i] - g.times[i - 1]
  end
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
        if o ~= a and o.id == a.id then mergeAbility(o, a); for j, x in ipairs(m.abil) do if x == a then table.remove(m.abil, j) break end end break end
      end
    end
  end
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
    -- (swings of several mobs at once are nobody's: each mob's melee stays the meter's)
    if g.shared then who = nil end
    if who then
      if addGroup(mob(who), g) then result.new = result.new + 1 end
    elseif not g.shared then
      result.unplaced = result.unplaced + 1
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
function L.Timer(a)
  local n = #a.gaps
  if n < 2 then return nil end
  local s = {}
  for i = 1, n do s[i] = a.gaps[i] end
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
function L.Describe(a, m)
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
  elseif a.kind ~= "melee" then parts[#parts + 1] = "no cast seen yet" end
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
  elseif a.kind == "nocast" and a.casts > 0 then how = "no cast seen" end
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
function L.Forget(db, key) db.mobs[key] = nil end
function L.ForgetAll(db) for k in pairs(db.mobs) do db.mobs[k] = nil end end
