-- SPDX-License-Identifier: GPL-3.0-or-later
-- Melee: whose swing was it. No client calls (tested alone).
-- The game tells an addon every hit a member takes, but not who dealt it. After the fight the damage meter says, for
-- each member, how much melee each creature did to them. So a member only one creature swung at gives that creature
-- all of their physical hits; the sum of those hits must then agree with what the meter says that creature did to
-- them, or nothing is claimed. That covers a lone mob, a boss on its tank, and a council with each boss on a tank of
-- its own. Two creatures on one member are told apart only when their hits are clearly of two sizes and each size's
-- sum agrees with its creature's total. Otherwise that member's hits stay nobody's, and the creature keeps its total
-- from the meter alone.
-- In: hits = { { t, who, amount, crit, flag } } (the physical hits no cast explains),
--     avoids = { { t, who, how } } (swings that missed or were dodged, parried or blocked),
--     spells = the meter's, the melee ones carrying by = { [member] = amount }.
-- Out: { [creature] = { n, sum, min, max, crit, crush, gaps = {...}, miss, dodge, parry, block, members } }
local _, K = ...
local M = {}
K.Melee = M

M.AGREE = 0.15 -- the hits' sum and the meter's may differ this much

local function agrees(a, b) return b > 0 and math.abs(a - b) / b <= M.AGREE end
local function add(out, mob, list, avoids)
  local d = out[mob]
  if not d then d = { n = 0, sum = 0, crit = 0, crush = 0, gaps = {}, miss = 0, dodge = 0, parry = 0, block = 0, members = 0 }; out[mob] = d end
  d.members = d.members + 1
  -- the swings on this member in order, hit or not: the gaps between them are the creature's swing time
  local times = {}
  for _, h in ipairs(list) do
    d.n, d.sum = d.n + 1, d.sum + h.amount
    if not d.min or h.amount < d.min then d.min = h.amount end
    if not d.max or h.amount > d.max then d.max = h.amount end
    if h.crit then d.crit = d.crit + 1 end
    if h.flag == "CRUSHING" then d.crush = d.crush + 1 end
    times[#times + 1] = h.t
  end
  for _, a in ipairs(avoids or {}) do
    local how = a.how == "MISS" and "miss" or a.how == "DODGE" and "dodge" or a.how == "PARRY" and "parry" or a.how == "BLOCK" and "block" or nil
    if how then d[how] = d[how] + 1 end
    -- (a swing a shield soaked whole is still a swing: it keeps the swing time honest, and is no miss)
    if how or a.how == "ABSORB" then times[#times + 1] = a.t end
  end
  table.sort(times)
  for i = 2, #times do
    local g = times[i] - times[i - 1]
    -- (two swings in one moment are a main and an off hand; a long silence is the creature away from this member)
    if g >= 0.4 and g <= 8 and #d.gaps < 200 then d.gaps[#d.gaps + 1] = g end
  end
end

-- one creature in the whole fight, and the game's meter said nothing of melee: every swing is its own, member by member
function M.Lone(hits, avoids, mob)
  local out = {}
  local byWho, avoidWho = {}, {}
  for _, h in ipairs(hits or {}) do
    byWho[h.who] = byWho[h.who] or {}
    table.insert(byWho[h.who], h)
  end
  for _, a in ipairs(avoids or {}) do
    avoidWho[a.who] = avoidWho[a.who] or {}
    table.insert(avoidWho[a.who], a)
  end
  for who, list in pairs(byWho) do add(out, mob, list, avoidWho[who]) end
  return out
end
function M.Split(hits, avoids, spells)
  local out = {}
  local byWho, avoidWho = {}, {}
  for _, h in ipairs(hits or {}) do
    byWho[h.who] = byWho[h.who] or {}
    table.insert(byWho[h.who], h)
  end
  for _, a in ipairs(avoids or {}) do
    avoidWho[a.who] = avoidWho[a.who] or {}
    table.insert(avoidWho[a.who], a)
  end
  -- who swung at whom, by the meter
  local on = {}
  for _, s in ipairs(spells or {}) do
    if s.melee and s.mob and type(s.by) == "table" then
      for who, amount in pairs(s.by) do
        if amount > 0 then
          on[who] = on[who] or {}
          table.insert(on[who], { mob = s.mob, amount = amount })
        end
      end
    end
  end
  for who, list in pairs(byWho) do
    local from = on[who]
    if from then
      table.sort(from, function(a, b) return a.amount > b.amount end)
      local total, sum = 0, 0
      for _, f in ipairs(from) do total = total + f.amount end
      for _, h in ipairs(list) do sum = sum + h.amount end
      if #from == 1 or from[2].amount / total < 0.05 then
        -- one creature on this member (another's few points aside)
        if agrees(sum, total) then add(out, from[1].mob, list, avoidWho[who]) end
      elseif #from == 2 then
        -- two: the hits in two sizes, cut at the widest gap between sorted amounts; each size's sum against a creature
        local sorted = {}
        for i, h in ipairs(list) do sorted[i] = h end
        table.sort(sorted, function(a, b) return a.amount < b.amount end)
        local cut, wide = nil, 0
        for i = 2, #sorted do
          local g = sorted[i].amount - sorted[i - 1].amount
          if g > wide then cut, wide = i, g end
        end
        if cut and sorted[cut].amount >= 1.4 * sorted[cut - 1].amount then
          local small, big, sSum, bSum = {}, {}, 0, 0
          for i, h in ipairs(sorted) do
            if i < cut then small[#small + 1] = h; sSum = sSum + h.amount else big[#big + 1] = h; bSum = bSum + h.amount end
          end
          local a, b = from[1], from[2]
          local bigMob, smallMob
          if agrees(bSum, a.amount) and agrees(sSum, b.amount) then bigMob, smallMob = a.mob, b.mob
          elseif agrees(bSum, b.amount) and agrees(sSum, a.amount) then bigMob, smallMob = b.mob, a.mob end
          if bigMob then
            table.sort(small, function(x, y) return x.t < y.t end)
            table.sort(big, function(x, y) return x.t < y.t end)
            -- (which swings missed can't be told between two: avoidance is left out for both)
            add(out, bigMob, big, nil)
            add(out, smallMob, small, nil)
          end
        end
      end
    end
  end
  return out
end
