-- SPDX-License-Identifier: GPL-3.0-or-later
-- Join: a fight's groups to the spells the damage meter lists after it. No client calls (tested alone).
-- A spell: { id, mob, total, targets, avoidable, deadly, cast (seconds, 0 = instant), name }
-- A group is given g.id when one spell fits; g.cands (ids) and g.candTotals when several still do ("A or B").
-- A spell that fits several groups names them all (one spell, two patterns: Learn merges them under the id).
local _, K = ...
local J = {}
K.Join = J

J.MELEE = 6603 -- the meter's Auto Attack
J.LEN = 0.3    -- a cast's length may differ this much from the spell's cast time

local function fits(g, s, hasHits)
  if g.src and s.mob and g.src ~= s.mob then return false end
  local melee = s.melee or s.id == J.MELEE
  if g.kind == "melee" then return melee end
  if melee then return false end
  local cast = s.cast or 0
  if g.kind == "cast" then
    if cast <= 0 then return false end
    if g.len and math.abs(cast - g.len) > J.LEN then return false end
  elseif g.kind ~= "nocast" then
    if cast > 0 then return false end
  end
  if hasHits then
    -- a group that hit nobody is not a spell the meter counted damage for; and it can't have done more than the
    -- spell did in all. Less is fine: one spell is often seen as several groups (a mob named before the pull and
    -- twenty of its kind that were not)
    if g.sum <= 0 then return false end
    -- (the same spell from several creatures: a group with no caster known may hold all of theirs)
    local total = (not g.src and s.sameId) or s.total
    if g.sum / math.max(1, total) > 1.3 then return false end
  end
  return true
end
-- how far a group is from a spell: their damage sums, and how many members each hit (0 = the same)
local function score(g, s)
  if g.sum <= 0 or (s.total or 0) <= 0 then return 0.5 end
  local d = math.abs(math.log(g.sum / s.total))
  if g.whoN and s.targets and s.targets > 0 then d = d + 0.5 * math.abs(g.whoN - s.targets) end
  return d
end
local function name(g, s)
  g.id, g.cands, g.candTotals = s.id, nil, nil
  g.mob, g.name = s.mob, s.name
  g.avoidable, g.deadly = s.avoidable, s.deadly
  g.total, g.mtargets = s.total, s.targets
  s.used = true
end

-- names what it can; returns the spells no group explains (damage with no cast seen)
function J.Run(groups, spells, hasHits)
  local byId, idTotal = {}, {}
  for _, s in ipairs(spells) do byId[s.id] = s; s.used = nil; idTotal[s.id] = (idTotal[s.id] or 0) + (s.total or 0) end
  for _, s in ipairs(spells) do s.sameId = idTotal[s.id] end
  local open = {}
  for _, g in ipairs(groups) do
    if g.id and byId[g.id] then
      local pick, n = nil, 0
      for _, s in ipairs(spells) do
        if s.id == g.id and (not g.src or not s.mob or s.mob == g.src) then pick = s; n = n + 1 end
      end
      if pick then
        name(g, pick)
        if n > 1 then
          g.mob = nil
          for _, s in ipairs(spells) do if s.id == g.id then s.used = true end end
        end
      end
    elseif not g.id then
      local c = {}
      for _, s in ipairs(spells) do if fits(g, s, hasHits) then c[#c + 1] = s end end
      table.sort(c, function(a, b) return score(g, a) < score(g, b) end)
      -- (melee from several mobs at once: the hits name no attacker, so the swings are nobody's; each mob's melee is
      -- kept from the meter's own total, Learn.Fight)
      if g.kind == "melee" and #c > 1 then c = {}; g.shared = true end
      g._c = c
      open[#open + 1] = g
    end
  end
  for _ = 1, 6 do
    local changed = false
    for _, g in ipairs(open) do
      local c = g._c
      if c then
        -- a spell another group took for itself alone is no longer this group's, unless it is this group's only one
        if #c > 1 then
          for i = #c, 1, -1 do if c[i].taken and #c > 1 then table.remove(c, i); changed = true end end
        end
        if #c == 1 then
          if not c[1].taken then c[1].taken = true; changed = true end
          name(g, c[1]); g._c = nil
        elseif #c > 1 and hasHits and score(g, c[1]) < 0.15 and score(g, c[2]) > 0.35 then
          c[1].taken = true
          name(g, c[1]); g._c = nil
          changed = true
        end
      end
    end
    if not changed then break end
  end
  -- a cast group none of whose hits were tied to it (in a crowd they are credited to a neighbour's cast of the same
  -- spell): when one spell another group already took is the only one its kind and length allow, it is that spell
  if hasHits then
    for _, g in ipairs(open) do
      if g._c and #g._c == 0 and g.sum <= 0 and g.kind == "cast" and g.len then
        local only, many
        for _, s in ipairs(spells) do
          if s.used and fits(g, s, false) then
            if only then many = true end
            only = s
          end
        end
        if only and not many then name(g, only) end
      end
    end
  end
  -- one spell listed for several creatures (a council's bosses all cast it) and a group with no caster known: it is
  -- that spell, whoever's. Named, with no creature; Learn keeps its timing on a row of its own
  for _, g in ipairs(open) do
    local c = g._c
    if c and #c > 1 then
      local same = true
      for i = 2, #c do if c[i].id ~= c[1].id then same = false end end
      if same then
        g.id, g.cands, g.candTotals, g.name = c[1].id, nil, nil, c[1].name
        g.mob = nil
        for _, s in ipairs(c) do
          s.used = true
          if s.avoidable then g.avoidable = true end
          if s.deadly then g.deadly = true end
        end
        g._c = nil
      end
    end
  end
  for _, g in ipairs(open) do
    local c = g._c
    g._c = nil
    if c and #c > 1 then
      g.cands, g.candTotals = {}, {}
      for i = 1, math.min(3, #c) do
        g.cands[i] = c[i].id
        g.candTotals[c[i].id] = c[i].total
        c[i].maybe = true
        g.mob = g.mob or c[i].mob
      end
    end
  end
  local left = {}
  for _, s in ipairs(spells) do
    if not s.used and not s.maybe then left[#left + 1] = s end
    s.taken, s.maybe = nil, nil
  end
  return left
end
