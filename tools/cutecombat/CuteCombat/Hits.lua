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
    if action ~= "WOUND" or type(amount) ~= "number" or amount <= 0 then return end
    local who = K.Ask(UnitGUID, unit)
    K.Fight.Hit({ at = K.Now(), who = type(who) == "string" and who or unit, amount = amount,
                  school = (type(school) == "number" and school > 0) and school or 1, crit = plain(flag) == "CRITICAL" })
  end)
end
