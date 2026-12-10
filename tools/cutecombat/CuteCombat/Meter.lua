-- SPDX-License-Identifier: GPL-3.0-or-later
-- Meter: after a fight, the game's own damage meter (C_DamageMeter) read into plain tables: for each spell the group
-- took damage from, its id, the creature that cast it, the total, how many members it hit, and the game's own
-- avoidable and deadly marks. In a fight these answers are secret; Read says so and the caller tries again.
local _, K = ...
local M = K.Part("Meter", { stats = {} })
local plain = K.Plain

-- The meter is a setting of the game (Options, Advanced, Enable Damage Meter): off, it tells nothing, and then spells
-- stay unnamed and creatures that only melee cannot be told apart. State says where it stands, for the window:
-- { missing = this client has none, unavailable = the game's own reason, on = true | false | nil (not readable) }
function M.State()
  local out = {}
  local DM = C_DamageMeter
  if type(DM) ~= "table" or type(DM.GetCombatSessionFromType) ~= "function" then out.missing = true return out end
  if type(DM.IsDamageMeterAvailable) == "function" then
    local ok, avail, reason = pcall(DM.IsDamageMeterAvailable)
    if ok and plain(avail) == false then
      reason = plain(reason)
      out.unavailable = type(reason) == "string" and reason ~= "" and reason or true
    end
  end
  local get = (C_CVar and C_CVar.GetCVar) or GetCVar
  local v = K.Ask(get, "damageMeterEnabled")
  if v ~= nil then out.on = (v == "1" or v == 1 or v == true) end
  return out
end
-- your click on "Turn it on": the game's own setting, changed as its Options would (never in a fight)
function M.TurnOn()
  if InCombatLockdown and InCombatLockdown() then return false end
  local set = (C_CVar and C_CVar.SetCVar) or SetCVar
  if type(set) ~= "function" then return false end
  return (pcall(set, "damageMeterEnabled", "1")) and M.State().on == true
end

-- Who the group damaged in the fight that has just ended, and how much: the game's own "enemy damage taken". After
-- the fight only (in it these answers are secret). { ok, list = { { name, total, n, cid, class } } }: a creature's
-- name, what the group did to all of that name, how many of them the meter told apart (1 where it does not), its
-- creature id and what the game classes it as. Creatures only: a source with a class is a player
function M.Enemies()
  local out = { ok = false, list = {} }
  local DM = C_DamageMeter
  if type(DM) ~= "table" or type(DM.GetCombatSessionFromType) ~= "function" then return out end
  local T = Enum and Enum.DamageMeterType and Enum.DamageMeterType.EnemyDamageTaken or 10
  local S = Enum and Enum.DamageMeterSessionType and Enum.DamageMeterSessionType.Current or 1
  local session = K.Call(DM.GetCombatSessionFromType, S, T)
  if K.IsSecret(session) or type(session) ~= "table" then return out end
  local sources = session.combatSources
  if K.IsSecret(sources) or type(sources) ~= "table" then return out end
  -- (nobody of your group is a creature of the fight, whatever the list calls a source: a name of theirs is never kept)
  local members = {}
  local raid = K.InRaid()
  for i = 0, raid and 40 or 4 do
    local unit = i == 0 and "player" or ((raid and "raid" or "party") .. i)
    local who = K.Ask(UnitName, unit)
    if type(who) == "string" and who ~= "" then members[who] = true end
  end
  local by = {}
  for _, src in ipairs(sources) do
    if not K.IsSecret(src) and type(src) == "table" then
      local name, total, class = plain(src.name), plain(src.totalAmount), plain(src.classFilename)
      -- (a creature has no class, the empty word. A class that is hidden is taken for a player's; where the list
      -- gives the field no value at all, a source with a creature's id is a creature)
      local creature = class == "" or (class == nil and not K.IsSecret(src.classFilename) and type(plain(src.sourceCreatureID)) == "number")
      local player = plain(src.isLocalPlayer) == true or not creature
      if not player and type(name) == "string" and name ~= "" and not members[name] and type(total) == "number" and total > 0 then
        local e = by[name]
        -- (forty kinds at most: past that a new name is left out, one already listed is still summed)
        if not e and #out.list < 40 then
          e = { name = name, total = 0, n = 0 }
          by[name] = e
          out.list[#out.list + 1] = e
        end
        if e then
          e.total, e.n = e.total + total, e.n + 1
          local cid, kind = plain(src.sourceCreatureID), plain(src.classification)
          if type(cid) == "number" then e.cid = cid end
          if type(kind) == "string" and kind ~= "" then e.class = kind end
        end
      end
    end
  end
  out.ok = true
  K.session.foesRead, K.session.foesKinds = K.session.foesRead + 1, #out.list
  return out
end

-- { ok, why, secret, spells = { { id, mob, total, targets, avoidable, deadly, cast, name } } }
function M.Read()
  local out = { ok = false, spells = {} }
  local DM = C_DamageMeter
  if type(DM) ~= "table" or type(DM.GetCombatSessionFromType) ~= "function" then out.why = "no damage meter" return out end
  if type(DM.IsDamageMeterAvailable) == "function" and K.Ask(DM.IsDamageMeterAvailable) == false then
    out.why = "damage meter off"
    return out
  end
  local T = Enum and Enum.DamageMeterType and Enum.DamageMeterType.DamageTaken or 7
  local S = Enum and Enum.DamageMeterSessionType and Enum.DamageMeterSessionType.Current or 1
  local session = K.Call(DM.GetCombatSessionFromType, S, T)
  if K.IsSecret(session) then out.secret, out.why = true, "secret" return out end
  if type(session) ~= "table" then out.why = "no session" return out end
  local sources = session.combatSources
  if K.IsSecret(sources) then out.secret, out.why = true, "secret" return out end
  if type(sources) ~= "table" then out.why = "no sources" return out end
  local by = {}
  for _, src in ipairs(sources) do
    if K.IsSecret(src) or K.IsSecret(src.sourceGUID) or K.IsSecret(src.totalAmount) then out.secret = true
    else
      local detail = K.Call(DM.GetCombatSessionSourceFromType, S, T, src.sourceGUID, plain(src.sourceCreatureID))
      local spells = (not K.IsSecret(detail)) and type(detail) == "table" and detail.combatSpells or nil
      if K.IsSecret(spells) then out.secret = true
      elseif type(spells) == "table" then
        for _, sp in ipairs(spells) do
          local id, total = plain(sp.spellID), plain(sp.totalAmount)
          if type(id) ~= "number" or type(total) ~= "number" then out.secret = true
          elseif total > 0 then
            local mob = plain(sp.creatureName)
            if type(mob) ~= "string" or mob == "" then mob = nil end
            local key = id .. ":" .. (mob or "")
            local e = by[key]
            if not e then
              e = { id = id, mob = mob, total = 0, targets = 0 }
              by[key] = e
              out.spells[#out.spells + 1] = e
            end
            e.total = e.total + total
            e.targets = e.targets + 1
            -- (how much of it each member took: whose swing was it, Melee.lua)
            local who = plain(src.sourceGUID)
            if type(who) == "string" then e.by = e.by or {}; e.by[who] = (e.by[who] or 0) + total end
            if plain(sp.isAvoidable) == true then e.avoidable = true end
            if plain(sp.isDeadly) == true then e.deadly = true end
          end
        end
      end
    end
  end
  if out.secret then out.why = "secret" return out end
  local never = 0
  local meleeName = C_Spell and K.Ask(C_Spell.GetSpellName, K.Join.MELEE) or nil
  for _, e in ipairs(out.spells) do
    local info = C_Spell and K.Call(C_Spell.GetSpellInfo, e.id)
    if not K.IsSecret(info) and type(info) == "table" then
      local ms, name = plain(info.castTime), plain(info.name)
      e.cast = type(ms) == "number" and ms / 1000 or 0
      if type(name) == "string" and name ~= "" then e.name = name end
    else
      e.cast = 0
    end
    -- (melee: the meter's Auto Attack, by its id or by the client's own word for it)
    e.melee = e.id == K.Join.MELEE or (e.name ~= nil and (e.name == meleeName or e.name == MELEE or e.name == ACTION_SWING)) or nil
    if C_Secrets and C_Secrets.GetSpellCastSecrecy then
      local level = K.Ask(C_Secrets.GetSpellCastSecrecy, e.id)
      local NEVER = Enum and Enum.SecrecyLevel and Enum.SecrecyLevel.NeverSecret
      if level ~= nil and level == NEVER then never = never + 1 end
    end
  end
  out.ok = true
  M.stats = { spells = #out.spells, never = never }
  return out
end
