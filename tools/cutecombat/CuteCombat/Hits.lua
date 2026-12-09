-- SPDX-License-Identifier: GPL-3.0-or-later
-- Hits: every hit the group takes, from UNIT_COMBAT: when, who, how much, which damage school. The event names no
-- attacker; Group ties a hit to a cast by time. Where the client hides the amount or the school in a fight nothing is
-- recorded and the card falls back to the damage meter's totals (the diag says which).
local _, K = ...
local H = K.Part("Hits", { stats = { n = 0, plain = 0, secret = 0 } })
local plain = K.Plain

-- one token per member, so nobody's hit counts twice: raidN in a raid, player and partyN in a party, else player
local function counted(unit)
  if IsInRaid and K.Ask(IsInRaid) then return unit:find("^raid%d+$") ~= nil end
  if unit == "player" then return true end
  return unit:find("^party%d$") ~= nil
end

function H:Init()
  K.On("UNIT_COMBAT", function(_, unit, action, flag, amount, school)
    unit = plain(unit)
    if type(unit) ~= "string" or not counted(unit) then return end
    local s = H.stats
    s.n = s.n + 1
    action = plain(action)
    if action == nil or K.IsSecret(amount) or K.IsSecret(school) then s.secret = s.secret + 1 return end
    s.plain = s.plain + 1
    local who = K.Ask(UnitGUID, unit)
    who = type(who) == "string" and who or unit
    -- (a swing that did not land: kept for a creature's swing time and how often it is avoided)
    if action == "MISS" or action == "DODGE" or action == "PARRY" or action == "BLOCK" then
      K.Fight.Avoid({ at = K.Now(), who = who, how = action })
      return
    end
    local f = plain(flag)
    -- (a wound of nothing is a swing that was wholly absorbed, blocked or resisted, or one the game shows as a miss:
    -- a physical one still counts as a swing, for the swing time)
    if action == "WOUND" and type(amount) == "number" and amount <= 0 and (type(school) ~= "number" or school <= 1) then
      local how = (f == "BLOCK" and "BLOCK") or (f == "ABSORB" and "ABSORB") or (f == "RESIST" and nil) or "MISS"
      if how then K.Fight.Avoid({ at = K.Now(), who = who, how = how }) end
      return
    end
    if action ~= "WOUND" or type(amount) ~= "number" or amount <= 0 then return end
    K.Fight.Hit({ at = K.Now(), who = who, amount = amount, school = (type(school) == "number" and school > 0) and school or 1,
                  crit = f == "CRITICAL", flag = type(f) == "string" and f ~= "" and f or nil })
  end)
end
