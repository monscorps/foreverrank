-- SPDX-License-Identifier: GPL-3.0-or-later
-- Group: a fight's cast records and hit records into behaviour groups. No client calls (tested alone).
-- A cast record: { t, tEnd, kind = "cast"|"channel"|"instant", len, how = "done"|"cut"|"lost", nointr, id, src }
-- A hit record:  { t, who, amount, school, crit }
-- A group is one way of acting: the same kind, length, interruptibility, caster and damage school. Two casts of the
-- same length that act differently are two groups (the owner's rule); Join merges them only when the log after the
-- fight shows one spell behind both.
local _, K = ...
local G = {}
K.Group = G

G.WAVE = 0.3          -- hits on several members inside this are one wave
G.BEFORE, G.AFTER = 0.25, 0.45 -- a hit this close to a cast's end (an instant's moment) is that cast's
G.TRAVEL = 1.5        -- a spell's hit may still land this long after
G.PHYSICAL = 1

local function bucket(len) return math.floor(len * 4 + 0.5) / 4 end

-- the signature a cast has while the fight runs (before its hits are known): what the strip matches a known ability by
function G.Live(c)
  if c.id then return "id:" .. c.id end
  local len = c.kind == "instant" and "0" or (c.len and tostring(bucket(c.len)) or "?")
  local intr = c.nointr == true and "n" or c.nointr == false and "i" or "?"
  return c.kind .. "|" .. len .. "|" .. intr .. "|" .. (c.src or "?")
end

-- hits into waves: the same school on different members inside WAVE
function G.Waves(hits)
  local sorted = {}
  for i = 1, #hits do sorted[i] = hits[i] end
  table.sort(sorted, function(a, b) return a.t < b.t end)
  local waves, open = {}, {}
  for _, h in ipairs(sorted) do
    local w = open[h.school]
    if not (w and h.t - w.t <= G.WAVE and not w.who[h.who]) then
      w = { t = h.t, school = h.school, n = 0, sum = 0, amounts = {}, who = {} }
      waves[#waves + 1] = w
      open[h.school] = w
    end
    w.n = w.n + 1
    w.sum = w.sum + h.amount
    w.amounts[#w.amounts + 1] = h.amount
    w.who[h.who] = true
    w.hits = w.hits or {}
    w.hits[#w.hits + 1] = h
  end
  return waves
end

local function anchor(c)
  if c.kind == "instant" then return c.t end
  if c.kind == "cast" and c.how == "done" then return c.tEnd end
  return nil
end
local function loneSwing(w) return w.school == G.PHYSICAL and w.n == 1 end
-- (in a big pull swings land on several members in the same moment: a physical "wave" is no proof of a spell)
local function physical(w) return w.school == G.PHYSICAL end

-- each wave to the cast it belongs to (w.cast), by time; what is left is melee or damage with no cast.
-- Casts are looked up by their anchor's time (a sorted list and a binary search), so a pull of thousands of casts and
-- hits costs a few comparisons a hit, not one for every cast
local function lowerBound(list, t)
  local lo, hi = 1, #list + 1
  while lo < hi do
    local mid = math.floor((lo + hi) / 2)
    if list[mid].a < t then lo = mid + 1 else hi = mid end
  end
  return lo
end
local function attach(casts, waves, avoids)
  local anchors, channels = {}, {}
  for _, c in ipairs(casts) do
    c.waves = {}
    local a = anchor(c)
    if a then anchors[#anchors + 1] = { a = a, c = c } end
    if c.kind == "channel" then channels[#channels + 1] = c end
  end
  table.sort(anchors, function(x, y) return x.a < y.a end)
  local longest = 0
  for _, c in ipairs(channels) do local d = (c.tEnd or c.t) + 0.5 - c.t; if d > longest then longest = d end end
  for _, w in ipairs(waves) do
    local best, bestD
    for i = lowerBound(anchors, w.t - G.AFTER), #anchors do
      local e = anchors[i]
      if e.a > w.t + G.BEFORE then break end
      local d = math.abs(w.t - e.a)
      -- (as near to an instant as to a cast's end: the instant's, whose hit lands with it; a cast's often flies first)
      if not bestD or d < bestD - 0.05 or (math.abs(d - bestD) <= 0.05 and e.c.kind == "instant" and best.kind ~= "instant") then
        best, bestD = e.c, d
      end
    end
    if not best and not loneSwing(w) then
      -- (channels are in start order: the last one begun at or before the hit, then back no further than the longest
      -- lasts. A pack of forty channelling mobs is a few looks a hit, not forty)
      local lo, hi = 1, #channels + 1
      while lo < hi do
        local mid = math.floor((lo + hi) / 2)
        if channels[mid].t <= w.t then lo = mid + 1 else hi = mid end
      end
      for i = lo - 1, 1, -1 do
        local c = channels[i]
        if c.t < w.t - longest then break end
        if w.t <= (c.tEnd or c.t) + 0.5 then best = c break end
      end
    end
    if best then w.cast = best; w.tight = true; best.waves[#best.waves + 1] = w end
  end
  -- (a lone physical hit beside a cast is a swing only when it is of the size of the swings that member takes with
  -- no cast near: a cast's own physical hit, of another size or on a member nobody swings at, keeps its cast)
  local range = {}
  for _, w in ipairs(waves) do
    if not w.cast and loneSwing(w) then
      local who = next(w.who)
      local r = range[who]
      if not r then r = { lo = w.sum, hi = w.sum, n = 0 }; range[who] = r end
      r.lo, r.hi, r.n = math.min(r.lo, w.sum), math.max(r.hi, w.sum), r.n + 1
    end
  end
  local function likeSwing(w)
    if not loneSwing(w) then return false end
    local r = range[next(w.who)]
    return r ~= nil and r.n >= 3 and w.sum >= r.lo * 0.9 and w.sum <= r.hi * 1.1
  end
  -- (and such a hit is the swing it looks like: it leaves the cast it landed beside, so a buff used on a timer is not
  -- split into "the uses a swing landed beside" and the rest)
  for _, c in ipairs(casts) do
    for k = #c.waves, 1, -1 do
      local w = c.waves[k]
      if w.tight and likeSwing(w) then w.cast, w.tight = nil, nil; table.remove(c.waves, k) end
    end
  end
  -- (a spell's hit may land later, after its flight: never a physical one, which is as likely a swing. The latest
  -- cast that ended before it and has no hits of its own yet)
  for _, w in ipairs(waves) do
    if not w.cast and not physical(w) then
      local best
      for i = lowerBound(anchors, w.t) - 1, 1, -1 do
        local e = anchors[i]
        if e.a < w.t - G.TRAVEL then break end
        local free = true
        for _, x in ipairs(e.c.waves) do if x.tight and not likeSwing(x) then free = false end end
        if e.a < w.t and free then best = e.c break end
      end
      if best then w.cast = best; best.waves[#best.waves + 1] = w end
    end
  end
  -- physical hits beside a cast that has hits of another school are melee swings that landed then. Unless the
  -- physical hit is no swing by its size, nor a crit or a crush (a swing of another size), and the other school's
  -- hit is on nobody the blow did not strike: then the blow is the cast's own, and the other is damage that was
  -- ticking on them already (a bite, and a tick of the disease from the bite before), which goes back to the damage
  -- with no cast. A spell that hits several of you, one of whom a swing lands on in that moment, keeps its hits
  for _, c in ipairs(casts) do
    local own = false
    for _, w in ipairs(c.waves) do if not physical(w) then own = true end end
    if own then
      local blow = false
      for _, w in ipairs(c.waves) do
        if physical(w) and not likeSwing(w) and not (w.hits and w.hits[1] and w.hits[1].flag) then
          for _, x in ipairs(c.waves) do
            if not physical(x) then
              local inside = true
              for who in pairs(x.who) do if not w.who[who] then inside = false end end
              if inside then blow = true end
            end
          end
        end
      end
      for i = #c.waves, 1, -1 do
        local w = c.waves[i]
        if (blow and not physical(w)) or (not blow and physical(w)) then w.cast, w.tight = nil, nil; table.remove(c.waves, i) end
      end
    end
  end
  -- what did nothing to its target in the moment a cast landed is that cast's outcome, not a swing: a resist, a full
  -- absorb, an immune (told by their spell school, and they may come after the spell's flight, as a hit does), or a
  -- miss, dodge, parry or block beside a cast that hit nobody (the last three only beside an instant: a blow, not a
  -- spell). Counted on the cast by kind; no longer a swing for the melee's reckoning
  local BLOW = { DODGE = true, PARRY = true, BLOCK = true }
  for _, a in ipairs(avoids or {}) do
    local spell = a.school ~= nil and a.school ~= G.PHYSICAL
    local best, bestD
    for i = lowerBound(anchors, a.t - (spell and G.TRAVEL or G.AFTER)), #anchors do
      local e = anchors[i]
      if e.a > a.t + G.BEFORE then break end
      local c = e.c
      local fits = spell or (#c.waves == 0 and (c.kind == "instant" or not BLOW[a.how]))
      local d = math.abs(a.t - e.a)
      if fits and (not bestD or d < bestD) then best, bestD = c, d end
    end
    if best then
      a.used = true
      best.none = (best.none or 0) + 1
      best.noneHow = best.noneHow or {}
      best.noneHow[a.how] = (best.noneHow[a.how] or 0) + 1
      if spell and not best.noneSchool then best.noneSchool = a.school end
    end
  end
end

local function newGroup(key, kind)
  return { key = key, kind = kind, times = {}, n = 0, cut = 0, hitN = 0, hitSum = 0, sum = 0, targets = 0, ticks = 0 }
end
local function addWave(g, w)
  g.sum = g.sum + w.sum
  if w.n > g.targets then g.targets = w.n end
  if not g.school then g.school = w.school end
  g.who = g.who or {}
  for who in pairs(w.who) do
    if not g.who[who] then g.who[who] = true; g.whoN = (g.whoN or 0) + 1 end
  end
  for _, v in ipairs(w.amounts) do
    g.hitN = g.hitN + 1
    g.hitSum = g.hitSum + v
    if not g.hitMin or v < g.hitMin then g.hitMin = v end
    if not g.hitMax or v > g.hitMax then g.hitMax = v end
  end
end
-- (a cast that never landed, resisted each time, still has the school its resists were told with)
local function schoolOf(c)
  local w = c.waves[1]
  return w and w.school or c.noneSchool or nil
end

-- the fight's groups. fight = { casts = {...}, hits = {...} }
function G.Build(fight)
  local casts, waves = fight.casts or {}, G.Waves(fight.hits or {})
  table.sort(casts, function(a, b) return a.t < b.t end)
  attach(casts, waves, fight.avoids)

  -- by live signature first; a cast whose length was never seen (cut short, or its end not seen) waits
  local byLive, order, unsized = {}, {}, {}
  for _, c in ipairs(casts) do
    if c.kind ~= "instant" and not c.len and not c.id then
      unsized[#unsized + 1] = c
    else
      local live = G.Live(c)
      if not byLive[live] then byLive[live] = {}; order[#order + 1] = live end
      table.insert(byLive[live], c)
    end
  end
  -- (a channel that ended early with a plain stop, its caster dead or stunned, its target gone, has a shorter length
  -- and no "interrupted": seen once, beside a longer channel of the same caster, it is that channel cut short, and is
  -- placed as a cut cast is. A length that comes back in the same pull is a spell of its own and stays)
  do
    local longest = {}
    for _, live in ipairs(order) do
      local f = byLive[live][1]
      if f.kind == "channel" and not f.id and f.len then
        local who = f.src or "?"
        if not longest[who] or f.len > longest[who] then longest[who] = f.len end
      end
    end
    for i = #order, 1, -1 do
      local live = order[i]
      local list = byLive[live]
      local f = list[1]
      if f.kind == "channel" and not f.id and f.len and #list == 1 and bucket(f.len) < bucket(longest[f.src or "?"]) then
        f.len, f.how, f.short = nil, "cut", true
        unsized[#unsized + 1] = f
        byLive[live] = nil
        table.remove(order, i)
      end
    end
  end
  -- a cut cast joins the one sized cast group of its caster that can be interrupted; else it stays its own group
  for _, c in ipairs(unsized) do
    local home, many
    for _, live in ipairs(order) do
      local first = byLive[live][1]
      if first.kind == c.kind and first.len and first.src == c.src and first.nointr ~= true then
        if home then many = true end
        home = live
      end
    end
    local live = (home and not many) and home or G.Live(c)
    if not byLive[live] then byLive[live] = {}; order[#order + 1] = live end
    table.insert(byLive[live], c)
  end

  local groups, melee = {}, nil
  local swings = {} -- (the physical hits no cast explains, one by one: Melee.Split says whose they were)
  local function toMelee(w)
    for _, h in ipairs(w.hits or {}) do swings[#swings + 1] = h end
    melee = melee or newGroup("melee", "melee")
    melee.school = G.PHYSICAL
    melee.times[#melee.times + 1] = w.t
    melee.n = melee.n + 1
    addWave(melee, w)
  end
  for _, live in ipairs(order) do
    local list = byLive[live]
    -- physical hits near fewer than half of the casts are melee swings that happened to land then
    local with, lone = 0, true
    for _, c in ipairs(list) do
      if #c.waves > 0 then
        with = with + 1
        for _, w in ipairs(c.waves) do if not physical(w) then lone = false end end
      end
    end
    if with > 0 and lone and with * 2 < #list then
      for _, c in ipairs(list) do
        for _, w in ipairs(c.waves) do w.cast = nil end
        c.waves = {}
      end
    end
    -- one group per damage school; casts that hit nobody go with the school most of them had
    local count, top, topN = {}, nil, 0
    for _, c in ipairs(list) do
      local s = schoolOf(c)
      if s then
        count[s] = (count[s] or 0) + 1
        if count[s] > topN then top, topN = s, count[s] end
      end
    end
    local made = {}
    for _, c in ipairs(list) do
      -- (an instant with no spell known that hit nobody is as likely another spell, a buff, a summon: it never joins
      -- the ones that did damage)
      local s = schoolOf(c) or ((c.kind ~= "instant" or c.id) and top or nil)
      local key = live .. "|" .. (s or "-")
      local g = made[key]
      if not g then
        g = newGroup(key, c.kind)
        g.live, g.src, g.school = live, c.src, s
        g.sample = c
        made[key] = g
        groups[#groups + 1] = g
      end
      g.n = g.n + 1
      g.times[#g.times + 1] = c.t
      c.group = g -- (the debuff a cast put on you is learned onto its group's ability: Learn.Auras)
      if c.len and not g.len then g.len = c.kind == "instant" and 0 or bucket(c.len) end
      if c.kind == "instant" then g.len = 0 end
      if c.nointr ~= nil and g.nointr == nil then g.nointr = c.nointr end
      if c.id then g.id = c.id end
      if c.how == "cut" then g.cut = g.cut + 1 end
      if #c.waves > g.ticks then g.ticks = #c.waves end
      for _, w in ipairs(c.waves) do addWave(g, w) end
      if c.none then
        g.none = (g.none or 0) + c.none
        g.noneHow = g.noneHow or {}
        for how, n in pairs(c.noneHow) do g.noneHow[how] = (g.noneHow[how] or 0) + n end
        if #c.waves == 0 and c.none > g.targets then g.targets = c.none end
      end
    end
  end
  -- what no cast explains: physical hits are melee, the rest damage with no cast seen, by school
  local loose = {}
  local stray = {} -- (the waves of another school no cast explains: damage with no cast bar)
  for _, w in ipairs(waves) do
    if not w.cast then
      if physical(w) then toMelee(w)
      else
        stray[#stray + 1] = { t = w.t, n = w.n, sum = w.sum, school = w.school }
        local key = "nc|" .. w.school
        local g = loose[key]
        if not g then
          g = newGroup(key, "nocast")
          loose[key] = g
          groups[#groups + 1] = g
        end
        g.n = g.n + 1
        g.times[#g.times + 1] = w.t
        addWave(g, w)
      end
    end
  end
  if melee then
    table.sort(melee.times)
    groups[#groups + 1] = melee
  end
  groups.swings = swings
  groups.stray = stray
  return groups
end
