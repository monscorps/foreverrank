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
-- auras: the debuffs the game showed on the group this fight (Auras.lua's notes, { t, id }), when it showed any
function J.Run(groups, spells, hasHits, auras)
  local byId, idTotal = {}, {}
  for _, s in ipairs(spells) do byId[s.id] = s; s.used = nil; idTotal[s.id] = (idTotal[s.id] or 0) + (s.total or 0) end
  for _, s in ipairs(spells) do s.sameId = idTotal[s.id] end
  -- (when each debuff first landed on one of you)
  local landed
  for _, x in ipairs(auras or {}) do
    if type(x.id) == "number" and type(x.t) == "number" then
      landed = landed or {}
      if not landed[x.id] or x.t < landed[x.id] then landed[x.id] = x.t end
    end
  end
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
  local function take(g, s)
    s.taken, s.takenSchool = true, g.school
    name(g, s); g._c = nil
  end
  -- Damage with no cast seen, and one of the spells it could be, only one, was seen on you as a debuff this fight: it
  -- is that debuff ticking. (A bite and the disease it leaves have like totals, and the sums alone leave them "A or
  -- B"; which of the two ticks is no guess once the game showed the debuff.) Only when none of it came before the
  -- debuff first landed, and it is not far from that spell's total
  if landed then
    for _, g in ipairs(open) do
      local c = g._c
      if c and #c > 1 and g.kind == "nocast" then
        local d, many
        for _, s in ipairs(c) do
          if landed[s.id] then
            if d then many = true end
            d = d or s
          end
        end
        local first
        for _, t in ipairs(g.times or {}) do if not first or t < first then first = t end end
        -- (not when that spell has a group of its own: a cast that can only be it, or one whose hits add up to it
        -- more nearly. A bolt that leaves a slow of its own spell is the bolt's cast, and the aura beside it is not)
        local own = false
        if d then
          for _, o in ipairs(open) do
            if o ~= g and o._c then
              for _, x in ipairs(o._c) do
                if x == d and (#o._c == 1 or score(o, d) < score(g, d)) then own = true end
              end
            end
          end
        end
        if d and not many and not own and first and first >= landed[d.id] - 0.5 and score(g, d) < 0.35 then take(g, d) end
      end
    end
  end
  -- (another group still open whose hits add up to this spell, on as many members)
  local function exact(g, s)
    for _, o in ipairs(open) do
      if o ~= g and o._c and score(o, s) < 0.03 then
        for _, x in ipairs(o._c) do if x == s then return true end end
      end
    end
    return false
  end
  for _ = 1, 6 do
    local changed = false
    for _, g in ipairs(open) do
      local c = g._c
      if c then
        -- a spell another group took for itself alone is no longer this group's, unless it is this group's only one
        if #c > 1 then
          local left = {}
          for _, s in ipairs(c) do if not s.taken then left[#left + 1] = s end end
          if #left == 0 then left[1] = c[1] end
          if #left < #c then
            -- (one spell left that this group's damage does not bear out, and a taken one fits it better: a stray
            -- part of that taken spell, a hit of it seen apart, which stays "A or B" and is not named the other.
            -- Not when the group that took it is of another damage school: then it is not this group's spell)
            local stray = false
            if #left == 1 and score(g, left[1]) > 0.35 then
              for _, s in ipairs(c) do
                if s.taken and score(g, s) < score(g, left[1]) and not (g.school and s.takenSchool and g.school ~= s.takenSchool) then
                  stray = true
                end
              end
            end
            if not stray then c = left; g._c = c; changed = true end
          end
        end
        if #c == 1 then
          if not c[1].taken then c[1].taken, c[1].takenSchool = true, g.school; changed = true end
          name(g, c[1]); g._c = nil
        elseif #c > 1 and hasHits and score(g, c[1]) < 0.15 and score(g, c[2]) > 0.35 then
          take(g, c[1])
          changed = true
        elseif #c > 1 and hasHits and score(g, c[1]) < 0.03 and score(g, c[2]) - score(g, c[1]) > 0.12 and not exact(g, c[1]) then
          -- (its hits add up to one spell's total, on as many members, and to no other's within a tenth; no other
          -- group adds up to that spell too; and each other spell it could be has a group of its own that adds up to
          -- it. Then it is that spell: a bite and the disease it leaves, each seen whole. A group that is only part
          -- of one spell and happens to add up to another is not named by this)
          local whole = true
          for i = 2, #c do if not exact(g, c[i]) then whole = false break end end
          if whole then
            take(g, c[1])
            changed = true
          end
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
    s.taken, s.takenSchool, s.maybe = nil, nil, nil
  end
  return left
end
