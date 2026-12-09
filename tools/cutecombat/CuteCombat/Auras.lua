-- SPDX-License-Identifier: GPL-3.0-or-later
-- Auras: the debuffs enemies put on your group in a fight, from UNIT_AURA: which spell, its type as the game names it
-- (Curse, Disease, Magic, Poison), how long it lasts, on how many of you, and who cast it when the game says. What the
-- event says was just added is read; where it does not say, the member's debuffs are looked through (below). Nothing
-- at all out of a fight: the event comes thousands of times a minute in a raid. The same spell landing on several of
-- you inside a second and a half is one note with a count. After the fight Learn.Auras gives each note to the cast
-- that put it there, or makes it an ability of its own on the timeline.
-- The documents mark aura reads secret when auras are restricted: every field is read through Plain, a secret one is
-- counted (/ccombat diag) and nothing is kept from it.
local _, K = ...
local A = K.Part("Auras", { stats = { auras = 0, auraSecret = 0, auraNoSrc = 0, auraPlayers = 0, auraCapped = 0, auraUnsure = 0, auraUnitHidden = 0,
                                      auraByLook = 0, auraLooks = 0, auraIdLooks = 0, auraNoList = 0 } })
local plain, isSecret = K.Plain, K.IsSecret
A.MAX = 400  -- notes a fight
A.PER_SPELL = 40 -- notes a fight of one spell: one that lands every few seconds leaves room for the rest
A.FOLD = 1.5 -- the same spell on several members inside this is one note

-- one token per member, so nobody counts twice (as Hits counts them): raidN in a raid, player and partyN in a party.
-- Never a pet
local function member(unit)
  if unit == "player" then return not K.InRaid() end
  if unit:find("^party%d$") then return not K.InRaid() end
  return unit:find("^raid%d+$") ~= nil and K.InRaid()
end
-- a debuff a player made: one of you, your pets, or any player
local function fromPlayer(unit)
  if unit == "player" or unit == "pet" or unit:find("^party%d$") or unit:find("^partypet%d$") or unit:find("^raid%d+$")
     or unit:find("^raidpet%d+$") then return true end
  return K.Ask(UnitIsPlayer, unit) == true
end
-- who cast it, as the fight knows mobs: by name. A token Watch follows (target, focus, boss frames, name plates) is
-- who Watch says it is, the name kept from before the pull when the game hides it now; any other token by its name.
-- Returns the name, and Watch's record of the creature when there is one
local function caster(unit)
  if unit == "target" or unit == "focus" or unit:find("^boss%d") or unit:find("^nameplate%d") then
    local W = K.Watch
    local info = W.ident[unit] or W.Identify(unit)
    if info then return info.name, info end
    return nil
  end
  local name = K.Ask(UnitName, unit)
  if type(name) == "string" and name ~= "" then return name end
  return nil
end

-- which one it is: the game's own number for this very debuff; where it gives none, its spell
local function keyOf(au)
  local inst, id = plain(au.auraInstanceID), plain(au.spellId)
  return (type(inst) == "number" and inst) or (type(id) == "number" and ("s" .. id)) or nil
end
-- who a member is, for a note: their name, and "tank" or "healer" when the game (or, for you, your own choice) says
local ROLE = { TANK = "tank", HEALER = "healer", tank = "tank", healer = "healer" }
local function whoIs(unit)
  local name = K.Ask(UnitName, unit)
  local role
  if unit == "player" then role = ROLE[K.Me().role or ""]
  elseif type(UnitGroupRolesAssigned) == "function" then role = ROLE[K.Ask(UnitGroupRolesAssigned, unit) or ""] end
  return type(name) == "string" and name ~= "" and name or nil, role
end
-- A debuff that stacks (the game counts its applications from 1; one that does not stack says 0) is followed while
-- it is on a member, cur.stk[unit][key] = { n, src }: each time its count goes up it was put on again, and that is a
-- note too ("Sunder Armor on the tank, 3")
local function follow(cur, unit, key, n, src)
  if not key or type(n) ~= "number" or n < 1 then return end
  cur.stk = cur.stk or {}
  local t = cur.stk[unit]
  if not t then t = {}; cur.stk[unit] = t end
  local e = t[key]
  if e then e.n = n else t[key] = { n = n, src = src } end
end
-- one landing kept: with the same spell on others of you in this moment it is their note, counted; else a note of
-- its own. (cur.folds[spell] = { note, at, src, who = { [unit] }, kept = notes of it }: kept on the fight, so it
-- goes with it.) stacks: how many times it is on them now, for one that stacks
local function keep(cur, unit, au, id, name, src, info, hidden, byLook, stacks)
  local s = A.stats
  local now = K.Now()
  local f = cur.folds and cur.folds[id]
  if f and now - f.at <= A.FOLD and f.src == src and not f.who[unit] then
    -- (one more of you, the same moment: the note it began counts them. The moment runs on from the latest of you,
    -- so one that spreads member to member is one note. A tank among them is the one it names)
    f.at = now
    f.who[unit] = true
    f.note.n = f.note.n + 1
    if stacks and stacks > (f.note.stacks or 1) then f.note.stacks = stacks end
    if f.note.role ~= "tank" then
      local who, role = whoIs(unit)
      if role == "tank" then f.note.who, f.note.role = who, role end
    end
    if hidden then s.auraSecret = s.auraSecret + 1 end
    return
  end
  -- (past the fight's cap or the spell's own: counted, /ccombat diag)
  if #cur.auras >= A.MAX or (f and f.kept >= A.PER_SPELL) then s.auraCapped = s.auraCapped + 1 return end
  local kind, dur, icon = plain(au.dispelName), plain(au.duration), plain(au.icon)
  if not hidden and (isSecret(au.dispelName) or isSecret(au.duration) or isSecret(au.icon) or isSecret(au.applications)) then hidden = true end
  if hidden then s.auraSecret = s.auraSecret + 1 end
  local who, role = whoIs(unit)
  local note = { t = now - cur.start, id = id, name = type(name) == "string" and name ~= "" and name or nil,
                 kind = type(kind) == "string" and kind ~= "" and kind or nil, src = src,
                 dur = type(dur) == "number" and dur > 0 and dur or nil, n = 1,
                 icon = (type(icon) == "number" or type(icon) == "string") and icon or nil,
                 stacks = stacks and stacks > 1 and stacks or nil, who = who, role = role }
  cur.folds = cur.folds or {}
  cur.folds[id] = { note = note, at = now, src = src, who = { [unit] = true }, kept = (f and f.kept or 0) + 1 }
  s.auras = s.auras + 1
  if byLook then s.auraByLook = s.auraByLook + 1 end
  if not src then s.auraNoSrc = s.auraNoSrc + 1 end
  -- (the caster is in this fight: told as a cast tells it, unless the fight knows it already)
  if src and not cur.casters[src] then K.Fight.Mob(info or { name = src }) end
  K.Fight.Aura(note)
end
local function added(cur, unit, au, harmful)
  local s = A.stats
  if isSecret(au) then s.auraSecret = s.auraSecret + 1 return end
  if type(au) ~= "table" then return end
  -- (harmful: found among the member's harmful ones, so it need not say so itself)
  if not harmful then
    local harm = au.isHarmful
    if isSecret(harm) then s.auraSecret = s.auraSecret + 1 return end
    if harm ~= true then return end
  end
  local id, name = au.spellId, au.name
  -- (no spell or no name that can be read: nothing of it is kept)
  if isSecret(id) or isSecret(name) then s.auraSecret = s.auraSecret + 1 return end
  if type(id) ~= "number" then return end
  local hidden = false
  local mine, from = au.isFromPlayerOrPlayerPet, au.sourceUnit
  -- (whether a player made it hidden: nothing tells a player's from an enemy's, and a player's is never kept)
  if isSecret(mine) then s.auraSecret = s.auraSecret + 1 return end
  if isSecret(from) then hidden, from = true, nil end
  if type(mine) ~= "boolean" then
    -- (this client does not say whether a player made it: only a caster the game names, who is no player, vouches
    -- for it. With no caster it is let go, and counted apart: /ccombat diag)
    if not (type(from) == "string" and from ~= "") then s.auraUnsure = s.auraUnsure + 1 return end
    mine = false
  end
  if mine == true or (type(from) == "string" and from ~= "" and fromPlayer(from)) then
    s.auraPlayers = s.auraPlayers + 1
    return
  end
  local src, info
  if type(from) == "string" and from ~= "" then src, info = caster(from) end
  local stacks = plain(au.applications)
  stacks = type(stacks) == "number" and stacks or nil
  follow(cur, unit, keyOf(au), stacks, src)
  keep(cur, unit, au, id, name, src, info, hidden, harmful, stacks)
end
-- a debuff that is followed, read again: put on once more when its count went up
local function again(cur, unit, key, au)
  local t = cur.stk and cur.stk[unit]
  local e = t and t[key]
  if not e or isSecret(au) or type(au) ~= "table" then return end
  local n = plain(au.applications)
  if type(n) ~= "number" or n < 1 then return end
  local was = e.n
  e.n = n
  if n <= was then return end -- (fewer: some fell off; it counts on from there)
  local id, name = plain(au.spellId), plain(au.name)
  if type(id) ~= "number" then return end
  keep(cur, unit, au, id, name, e.src, nil, false, false, n)
end

-- A member's debuffs as the game has them, looked through when the event does not say what was added (a client that
-- sends no list with it, a full update, a list that is hidden): one not there at the last look is new.
--   Which ones: the game's own list of their numbers (C_UnitAuras.GetUnitAuraInstanceIDs), one small list a look, and
--     only a new one is read (GetAuraDataByAuraInstanceID). Where that list is not to be had, is hidden, or says
--     "none" when there is one, they are read one by one for the rest of the session (GetAuraDataByIndex with
--     "HARMFUL": the read the owner's own uploads showed plain in fights, half a million times). A.noIds says why.
--   A.Begin looks at every member as the fight starts: what is on them then is not this fight's, unless it began in
--     its first moment. A member first looked at later (one who joined) is judged the same way.
--   At most four looks a second a member, and one more once the gap is over; the fight's end takes that one early.
--   A look that could not read all of a member's debuffs notes nothing, nor does the look after it.
--   Nothing is made for a look but the game's own answers: a member's two sets of numbers are used in turn.
local LOOK_GAP, LOOK_MOST = 0.25, 64
local buf = {} -- (a look's new ones, until all of it is read: nothing is noted from half a look)
-- the game's list of the numbers of a member's debuffs; nil where it cannot be used (and from then on, this session)
local function idList(unit)
  if A.noIds then return nil end
  local UA = C_UnitAuras
  if type(UA.GetUnitAuraInstanceIDs) ~= "function" or type(UA.GetAuraDataByAuraInstanceID) ~= "function" then
    A.noIds = "this client has no such list"
    return nil
  end
  local ok, list = pcall(UA.GetUnitAuraInstanceIDs, unit, "HARMFUL")
  if not ok then A.noIds = "the game refused it" return nil end
  if isSecret(list) or type(list) ~= "table" then A.noIds = "it is hidden" return nil end
  for i = 1, #list do
    if type(plain(list[i])) ~= "number" then A.noIds = "it is hidden" return nil end
  end
  return list
end
-- A raid's tokens move up when someone leaves (raid5 is raid4 from then on): what the fight remembers of a token is of
-- the member who had it. When it is another's now, that is forgotten, and the newcomer to the token is looked at as
-- for the first time (what was on them before the pull is not this fight's)
local function sameMember(cur, unit)
  local guid = K.Ask(UnitGUID, unit)
  cur.who = cur.who or {}
  if cur.who[unit] == guid then return end
  if cur.who[unit] ~= nil or (cur.looked and cur.looked[unit]) then
    if cur.looked then cur.looked[unit] = nil end
    if cur.noted then cur.noted[unit] = nil end
    if cur.stk then cur.stk[unit] = nil end
  end
  cur.who[unit] = guid
end
local function look(cur, unit, base)
  local UA = C_UnitAuras
  local byIndex = UA and UA.GetAuraDataByIndex
  if type(byIndex) ~= "function" then return end
  local now = K.Now()
  cur.looked = cur.looked or {}
  sameMember(cur, unit)
  local was = cur.looked[unit]
  if was and now - was.at < LOOK_GAP then
    -- (too soon: one more look once the gap is over, so what came in between is not missed)
    if not was.again then
      was.again = true
      K.After(LOOK_GAP, function()
        local w = cur.looked[unit]
        if K.Fight.cur == cur and w and w.again then w.again = false; w.at = 0; look(cur, unit) end
      end, "a member's debuffs: a later look")
    end
    return
  end
  local s = A.stats
  if not base then s.auraLooks = s.auraLooks + 1 end
  -- (the set of the look before last is this look's: emptied, and filled anew)
  cur.spare = cur.spare or {}
  local seen = cur.spare[unit] or {}
  for k in pairs(seen) do seen[k] = nil end
  seen.at = now
  local told = cur.noted and cur.noted[unit]
  local n = 0
  local list = idList(unit)
  if list and #list == 0 then
    -- (none, says the list: believed only when reading them one by one finds none either)
    local ok, au = pcall(byIndex, unit, 1, "HARMFUL")
    if ok and au ~= nil then A.noIds = "it said none when there was one"; list = nil end
  end
  local stk = cur.stk and cur.stk[unit]
  if list then
    for i = 1, #list do
      local key = list[i]
      seen[key] = true
      if stk and stk[key] and not base then
        -- (one that stacks, known already: has it been put on again)
        local ok, au = pcall(UA.GetAuraDataByAuraInstanceID, unit, key)
        if ok then again(cur, unit, key, au) end
      elseif not (was and was[key]) and not (told and told[key]) then
        local ok, au = pcall(UA.GetAuraDataByAuraInstanceID, unit, key)
        if ok and isSecret(au) then
          -- (the list is plain and what it lists is not: one by one, then, from here on. This look begins again)
          A.noIds = "what it lists is hidden"
          list = nil
          break
        end
        if ok and type(au) == "table" then n = n + 1; buf[n] = au end
      end
    end
    if not list then
      for i = 1, n do buf[i] = nil end
      n = 0
      for k in pairs(seen) do seen[k] = nil end
      seen.at = now
    elseif not base then
      s.auraIdLooks = s.auraIdLooks + 1
    end
  end
  if not list then
    local whole, hid = false, false
    for i = 1, LOOK_MOST do
      local ok, au = pcall(byIndex, unit, i, "HARMFUL")
      if not ok or au == nil then whole = true break end
      if isSecret(au) or type(au) ~= "table" then
        -- (one that cannot be read is passed over, counted once a look; the ones after it are still read)
        if not hid then hid = true; s.auraSecret = s.auraSecret + 1 end
      else
        local key = keyOf(au)
        if key then
          seen[key] = true
          if stk and stk[key] and not base then again(cur, unit, key, au)
          elseif not (was and was[key]) and not (told and told[key]) then n = n + 1; buf[n] = au end
        end
      end
    end
    -- (more of them than are read: what is new among them cannot be told)
    if not whole then seen.part = true; s.auraCapped = s.auraCapped + 1 end
  end
  cur.spare[unit], cur.looked[unit] = was, seen
  if stk and not seen.part then for key in pairs(stk) do if not seen[key] then stk[key] = nil end end end
  local sure = not seen.part and not (was and was.part)
  for i = 1, n do
    local au = buf[i]
    buf[i] = nil
    local fresh = sure
    if fresh and not was then
      -- (the first look at a member: one that was on them before the pull is not this fight's)
      local ends, dur = plain(au.expirationTime), plain(au.duration)
      fresh = type(ends) == "number" and type(dur) == "number" and dur > 0 and ends - dur >= cur.start - 0.5
    end
    if fresh then added(cur, unit, au, true) end
  end
end
-- the fight begins: what each member has on them now is known from here, and is not this fight's
function A.Begin(cur)
  if not (C_UnitAuras and type(C_UnitAuras.GetAuraDataByIndex) == "function") then return end
  local raid = K.InRaid()
  for i = 1, raid and 40 or 5 do
    local unit = raid and ("raid" .. i) or (i == 5 and "player" or ("party" .. i))
    if K.Ask(UnitExists, unit) == true then look(cur, unit, true) elseif raid then break end
  end
end
-- the fight ends: a look that was put off for the gap is taken now, while the fight is still there to be told
function A.Flush(cur)
  if not (cur and cur.looked) then return end
  local late
  for unit, was in pairs(cur.looked) do
    if was.again then late = late or {}; late[#late + 1] = unit end
  end
  for _, unit in ipairs(late or {}) do
    local was = cur.looked[unit]
    was.again, was.at = false, 0
    look(cur, unit)
  end
end

local function onAura(unit, info)
  local cur = K.Fight.cur
  -- (whose aura it is, hidden: counted apart, since it may be any unit's and says only that the client hides them)
  if isSecret(unit) then A.stats.auraUnitHidden = A.stats.auraUnitHidden + 1 return end
  unit = plain(unit)
  if type(unit) ~= "string" or not member(unit) then return end
  -- (what the event says was added, where it says; else a look at what the member has)
  local list
  local says = not isSecret(info) and type(info) == "table"
  if says then
    local full = info.isFullUpdate
    list = info.addedAuras
    says = not isSecret(full) and full ~= true and not isSecret(list)
  end
  if not says then
    A.stats.auraNoList = A.stats.auraNoList + 1
    return look(cur, unit)
  end
  sameMember(cur, unit)
  -- (what left them is forgotten: the fight remembers of a member no more than is on them)
  local told = cur.noted and cur.noted[unit]
  local stk = cur.stk and cur.stk[unit]
  local gone = info.removedAuraInstanceIDs
  if (told or stk) and not isSecret(gone) and type(gone) == "table" then
    for i = 1, #gone do
      local id = plain(gone[i])
      if id ~= nil then
        if told then told[id] = nil end
        if stk then stk[id] = nil end
      end
    end
  end
  -- (one that stacks and is followed, told as changed: read again, by its number; where that read is not to be had,
  -- with a look)
  local upd = info.updatedAuraInstanceIDs
  if stk and not isSecret(upd) and type(upd) == "table" then
    local one = C_UnitAuras and C_UnitAuras.GetAuraDataByAuraInstanceID
    for i = 1, #upd do
      local id = plain(upd[i])
      if id ~= nil and stk[id] then
        if type(one) ~= "function" or A.noIds then look(cur, unit) break end
        local ok, au = pcall(one, unit, id)
        if ok then again(cur, unit, id, au) end
      end
    end
  end
  if type(list) ~= "table" then return end
  local seen = cur.looked and cur.looked[unit]
  for i = 1, #list do
    local au = list[i]
    local key = not isSecret(au) and type(au) == "table" and keyOf(au) or nil
    -- (one a look found already is not told again; and what is told here is known by the game's number for it, so
    -- a later look, a full update, does not take it for new)
    if not (key and seen and seen[key]) then
      added(cur, unit, au)
      if key then
        if not told then
          cur.noted = cur.noted or {}
          told = {}
          cur.noted[unit] = told
        end
        told[key] = true
      end
    end
  end
end

function A:Init()
  -- (a listener of its own: out of a fight the event is let go before anything else is done, not even a pcall)
  local safe = K.Safe(onAura, "UNIT_AURA")
  local f = CreateFrame("Frame")
  f:SetScript("OnEvent", function(_, _, unit, info)
    if not K.Fight.cur then return end
    safe(unit, info)
  end)
  pcall(f.RegisterEvent, f, "UNIT_AURA")
end
