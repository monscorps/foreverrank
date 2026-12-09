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
  end
  return waves
end

local function anchor(c)
  if c.kind == "instant" then return c.t end
  if c.kind == "cast" and c.how == "done" then return c.tEnd end
  return nil
end
local function loneSwing(w) return w.school == G.PHYSICAL and w.n == 1 end

-- each wave to the cast it belongs to (w.cast), by time; what is left is melee or damage with no cast
local function attach(casts, waves)
  for _, c in ipairs(casts) do c.waves = {} end
  for _, w in ipairs(waves) do
    local best, bestD
    for _, c in ipairs(casts) do
      local a = anchor(c)
      if a and w.t >= a - G.BEFORE and w.t <= a + G.AFTER then
        local d = math.abs(w.t - a)
        if not bestD or d < bestD then best, bestD = c, d end
      end
    end
    if not best and not loneSwing(w) then
      for _, c in ipairs(casts) do
        if c.kind == "channel" and w.t >= c.t and w.t <= (c.tEnd or c.t) + 0.5 then best = c end
      end
    end
    if best then w.cast = best; w.tight = true; best.waves[#best.waves + 1] = w end
  end
  -- a lone physical hit beside a cast that has hits of its own is a melee swing that landed then
  for _, c in ipairs(casts) do
    local own = false
    for _, w in ipairs(c.waves) do if not loneSwing(w) then own = true end end
    if own then
      for i = #c.waves, 1, -1 do
        if loneSwing(c.waves[i]) then c.waves[i].cast = nil; table.remove(c.waves, i) end
      end
    end
  end
  for _, w in ipairs(waves) do
    if not w.cast and not loneSwing(w) then
      local best, bestA
      for _, c in ipairs(casts) do
        local a = anchor(c)
        if a and w.t > a and w.t <= a + G.TRAVEL and (#c.waves == 0 or not c.waves[1].tight) then
          if not bestA or a > bestA then best, bestA = c, a end
        end
      end
      if best then w.cast = best; best.waves[#best.waves + 1] = w end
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
local function schoolOf(c)
  local w = c.waves[1]
  return w and w.school or nil
end

-- the fight's groups. fight = { casts = {...}, hits = {...} }
function G.Build(fight)
  local casts, waves = fight.casts or {}, G.Waves(fight.hits or {})
  table.sort(casts, function(a, b) return a.t < b.t end)
  attach(casts, waves)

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
  local function toMelee(w)
    melee = melee or newGroup("melee", "melee")
    melee.school = G.PHYSICAL
    melee.times[#melee.times + 1] = w.t
    melee.n = melee.n + 1
    addWave(melee, w)
  end
  for _, live in ipairs(order) do
    local list = byLive[live]
    -- a lone physical hit near fewer than half of the casts is a melee swing that happened to land then
    local with, lone = 0, true
    for _, c in ipairs(list) do
      if #c.waves > 0 then
        with = with + 1
        for _, w in ipairs(c.waves) do if not loneSwing(w) then lone = false end end
      end
    end
    if with > 0 and lone and with * 2 < #list then
      for _, c in ipairs(list) do
        for _, w in ipairs(c.waves) do toMelee(w); w.cast = nil end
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
      local s = schoolOf(c) or top
      local key = live .. "|" .. (s or "-")
      local g = made[key]
      if not g then
        g = newGroup(key, c.kind)
        g.live, g.src, g.school = live, c.src, s
        made[key] = g
        groups[#groups + 1] = g
      end
      g.n = g.n + 1
      g.times[#g.times + 1] = c.t
      if c.len and not g.len then g.len = c.kind == "instant" and 0 or bucket(c.len) end
      if c.kind == "instant" then g.len = 0 end
      if c.nointr ~= nil and g.nointr == nil then g.nointr = c.nointr end
      if c.id then g.id = c.id end
      if c.how == "cut" then g.cut = g.cut + 1 end
      if #c.waves > g.ticks then g.ticks = #c.waves end
      for _, w in ipairs(c.waves) do addWave(g, w) end
    end
  end
  -- what no cast explains: lone physical hits are melee, the rest damage with no cast seen, by school
  local loose = {}
  for _, w in ipairs(waves) do
    if not w.cast then
      if loneSwing(w) then toMelee(w)
      else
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
  return groups
end
