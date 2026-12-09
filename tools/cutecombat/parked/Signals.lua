-- SPDX-License-Identifier: GPL-3.0-or-later
-- Signals: what happens in a fight with no cast bar. Each is noted at its moment (Fight.Note) and learned like an
-- ability: its first time, how often, per phase. So it can sit on the timeline, begin a phase, and be warned for.
-- From a read of the client's API documents (research 2026-12-09) and of what players' games recorded:
--   you lose control    LOSS_OF_CONTROL_ADDED on the player: the kind, the spell and how long are plain for yourself
--   a boss emote        RAID_BOSS_EMOTE: the text has no secret mark in the documents; where it is hidden anyway only
--                       its moment is kept ("a boss emote")
--   a whisper to you    RAID_BOSS_WHISPER: "you are the target", said by the game to one player
--   a boss yell         CHAT_MSG_MONSTER_YELL: its text is hidden in a boss fight; its moment is not
--   a debuff on someone a new harmful aura on you or a group member, when the game lets it be read (players' games
--                       read them in fights with no hidden field); skipped when its caster is a player
--   a tank swap         who holds a boss by threat (UnitThreatSituation of each member against boss1-5 is plain)
--   a boss can no longer be attacked / can be again   UNIT_TARGETABLE_CHANGED on a boss frame
--   a boss died         UnitIsDead on a boss frame
--   a special bar       UNIT_POWER_BAR_SHOW on a boss or on you
--   you were knocked    PLAYER_IMPULSE_APPLIED
-- Every read is asked "are you secret" first and counted, plain or hidden, for /ccombat diag: none of this has been
-- seen on the live client by us. A value that is hidden is never compared or kept; the signal then keeps its moment.
-- Also counted, for the diag only (what to build next): the game's own encounter timeline and warnings, objects
-- entering view, encounter widgets, the kind of combat text on you.
local _, K = ...
local S = K.Part("Signals", { stats = {}, auras = {}, dirty = {}, tank = {}, can = {}, dead = {} })
local plain = K.Plain

local function count(key) S.stats[key] = (S.stats[key] or 0) + 1 end
local function note(kind, key, label, o)
  if not K.Fight.cur then return end
  o = o or {}
  return K.Fight.Note({ kind = kind, key = key, label = label, id = o.id, who = o.who, dur = o.dur })
end

-- a boss's line as words: the art, colours and links out, the speaker's name in for %s
local function words(text, name)
  text = text:gsub("|T.-|t", ""):gsub("|A.-|a", ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h(.-)|h", "%1")
  text = text:gsub("%%s", function() return name or "" end)
  return (text:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", ""))
end
S.Words = words
-- the same line always under the same key, whoever says it and however long it is
local function lineKey(prefix, text)
  return prefix .. ":" .. words(text, ""):lower():gsub("[^%w ]", ""):sub(1, 48)
end

-- the group's unit tokens: the raid's, else you and the party's
local units = {}
function S.Units()
  for i = #units, 1, -1 do units[i] = nil end
  if K.InRaid() then
    for i = 1, 40 do
      local u = "raid" .. i
      if K.Ask(UnitExists, u) then units[#units + 1] = u end
    end
  else
    units[1] = "player"
    for i = 1, 4 do
      local u = "party" .. i
      if K.Ask(UnitExists, u) then units[#units + 1] = u end
    end
  end
  return units
end

----------------------------------------------------------------------------
-- debuffs: the harmful auras of a unit, by index, until there are no more. A new aura instance since the last look is
-- a debuff landing. One whose caster is a player (Forbearance, Weakened Soul) is not the fight's
----------------------------------------------------------------------------
local mark = 0
local function scan(unit, quiet)
  local get = C_UnitAuras and C_UnitAuras.GetAuraDataByIndex
  if type(get) ~= "function" then return end
  local seen = S.auras[unit]
  if not seen then seen = {}; S.auras[unit] = seen end
  mark = mark + 1
  for i = 1, 40 do
    local ok, a = pcall(get, unit, i, "HARMFUL")
    if not ok then count("auraErr") break end
    if K.IsSecret(a) then count("auraSecret"); S.hidden = (S.hidden or 0) + 1 break end
    if type(a) ~= "table" then break end
    local inst, id, name = a.auraInstanceID, a.spellId, a.name
    if K.IsSecret(inst) or K.IsSecret(id) or K.IsSecret(name) then
      count("auraSecret")
      S.hidden = (S.hidden or 0) + 1
    else
      count("aura")
      S.hidden = 0
      if type(inst) == "number" then
        if not seen[inst] and not quiet and type(id) == "number" then
          local src = plain(a.sourceUnit)
          local byPlayer = type(src) == "string" and K.Ask(UnitIsPlayer, src) == true
          if not byPlayer then
            count("debuffs")
            local who = K.Ask(UnitName, unit)
            local dur = plain(a.duration)
            note("debuff", "debuff:" .. id, type(name) == "string" and name or ("Spell " .. id),
              { id = id, who = type(who) == "string" and who or nil, dur = type(dur) == "number" and dur > 0 and dur or nil })
          end
        end
        seen[inst] = mark
      end
    end
  end
  for inst, m in pairs(seen) do if m ~= mark then seen[inst] = nil end end
end
-- (twenty hidden reads in a row: the game is not showing auras in this fight; no more looks until the next)
local function aurasOff() return (S.hidden or 0) >= 20 end

----------------------------------------------------------------------------
-- who holds a boss: the member whose threat on it is the highest state. A change after the first is a tank swap
----------------------------------------------------------------------------
local function threat(list)
  if type(UnitThreatSituation) ~= "function" then return end
  for b = 1, 5 do
    local boss = "boss" .. b
    if K.Ask(UnitExists, boss) then
      local holder, loose
      for _, unit in ipairs(list) do
        local ok, v = pcall(UnitThreatSituation, unit, boss)
        if ok then
          if K.IsSecret(v) then count("threatSecret") break end
          if type(v) == "number" then
            count("threat")
            if v >= 3 then holder = unit break end
            if v == 2 and not loose then loose = unit end
          end
        end
      end
      holder = holder or loose
      if holder then
        local name = K.Ask(UnitName, holder)
        if type(name) == "string" then
          if S.tank[b] and S.tank[b] ~= name then note("tank", "tank:" .. b, "Tank swap on boss " .. b, { who = name }) end
          S.tank[b] = name
        end
      end
    end
  end
end

-- twice a second in a fight (Fight.Tick): the units whose auras changed, the bosses' holders when threat moved, a
-- boss that died
function S.Poll()
  if not aurasOff() then
    for unit in pairs(S.dirty) do
      S.dirty[unit] = nil
      scan(unit, false)
    end
  end
  local list
  if S.threatDirty then
    S.threatDirty = nil
    list = S.Units()
    threat(list)
  end
  for b = 1, 5 do
    local boss = "boss" .. b
    local dead = K.Ask(UnitExists, boss) == true and K.Ask(UnitIsDead, boss) == true
    if dead and not S.dead[b] then
      count("bossDead")
      note("bossdead", "boss:dead", "A boss died")
    end
    S.dead[b] = dead or nil
  end
end

-- a fight begins: what is on everyone already is not this fight's; nobody holds a boss yet
function S.Start()
  for k in pairs(S.auras) do S.auras[k] = nil end
  for k in pairs(S.dirty) do S.dirty[k] = nil end
  for k in pairs(S.tank) do S.tank[k] = nil end
  for k in pairs(S.dead) do S.dead[k] = nil end
  for k in pairs(S.can) do S.can[k] = nil end
  S.hidden, S.threatDirty = 0, true
  for _, unit in ipairs(S.Units()) do scan(unit, true) end
  for b = 1, 5 do
    local boss = "boss" .. b
    if K.Ask(UnitExists, boss) then S.can[boss] = K.Ask(UnitCanAttack, "player", boss) ~= false end
  end
end

function S:Init()
  -- you lose control: what kind, which spell, for how long
  K.On("LOSS_OF_CONTROL_ADDED", function(_, unit, index)
    unit = plain(unit)
    if unit ~= nil and unit ~= "player" then return end
    local get = C_LossOfControl and C_LossOfControl.GetActiveLossOfControlData
    if type(get) ~= "function" or not K.Fight.cur then return end
    local ok, d = pcall(get, plain(index) or 1)
    if not ok or K.IsSecret(d) or type(d) ~= "table" then count("locSecret") return end
    local id, kind, text, dur = plain(d.spellID), plain(d.locType), plain(d.displayText), plain(d.duration)
    if id == nil and kind == nil and text == nil then count("locSecret") return end
    count("loc")
    local key = "cc:" .. tostring((type(id) == "number" and id > 0 and id) or kind or "?")
    note("cc", key, type(text) == "string" and text ~= "" and text or "Lost control",
      { id = type(id) == "number" and id > 0 and id or nil, dur = type(dur) == "number" and dur > 0 and dur or nil })
  end, "signals: loss of control")

  -- the boss's own lines
  local function line(kind, hiddenLabel)
    return function(_, text, name)
      if not K.Fight.cur then return end
      if K.IsSecret(text) then
        count(kind .. "Secret")
        note(kind, kind .. ":hidden", hiddenLabel)
        return
      end
      text, name = plain(text), plain(name)
      if type(text) ~= "string" or text == "" then return end
      count(kind)
      local said = words(text, type(name) == "string" and name or nil)
      note(kind, lineKey(kind, text), said:sub(1, 80))
    end
  end
  K.On("RAID_BOSS_EMOTE", line("emote", "A boss emote"), "signals: a boss emote")
  K.On("RAID_BOSS_WHISPER", line("whisper", "A whisper from the boss"), "signals: a boss whisper")
  K.On("CHAT_MSG_MONSTER_YELL", line("yell", "A boss yell"), "signals: a boss yell")

  -- a boss frame that can no longer be attacked, or can be again
  K.On("UNIT_TARGETABLE_CHANGED", function(_, unit)
    unit = plain(unit)
    if type(unit) ~= "string" or not unit:find("^boss%d") or not K.Fight.cur then return end
    count("targetable")
    local can = K.Ask(UnitExists, unit) == true and K.Ask(UnitCanAttack, "player", unit) ~= false
    if S.can[unit] ~= nil and S.can[unit] ~= can then
      if can then note("retarget", "boss:on", "A boss can be attacked again")
      else note("untarget", "boss:off", "A boss can no longer be attacked") end
    end
    S.can[unit] = can
  end, "signals: a boss's targetable state")

  K.On("UNIT_POWER_BAR_SHOW", function(_, unit)
    unit = plain(unit)
    if type(unit) ~= "string" or not (unit == "player" or unit:find("^boss%d")) then return end
    count("bar")
    note("bar", "bar:" .. (unit == "player" and "you" or "boss"), unit == "player" and "A special bar appeared on you" or "A special bar appeared on a boss")
  end, "signals: a power bar")
  K.On("PLAYER_IMPULSE_APPLIED", function()
    count("knock")
    note("knock", "knock", "You were knocked back")
  end, "signals: a knockback")

  -- auras and threat: only marked here (these fire many times a second in a raid); looked at in Poll
  local function dirtyAura(unit) if K.Fight.cur and not aurasOff() then S.dirty[unit] = true end end
  local perUnit = true
  local tokens = { "player" }
  for i = 1, 4 do tokens[#tokens + 1] = "party" .. i end
  for i = 1, 40 do tokens[#tokens + 1] = "raid" .. i end
  for _, tok in ipairs(tokens) do
    local f = CreateFrame("Frame")
    f:SetScript("OnEvent", K.Safe(function() dirtyAura(tok) end, "signals: auras"))
    if type(f.RegisterUnitEvent) ~= "function" or not pcall(f.RegisterUnitEvent, f, "UNIT_AURA", tok) then perUnit = false end
  end
  if not perUnit then
    K.On("UNIT_AURA", function(_, unit)
      unit = plain(unit)
      if type(unit) == "string" and (unit == "player" or unit:find("^party%d$") or unit:find("^raid%d+$")) then dirtyAura(unit) end
    end, "signals: auras")
  end
  local function moved() S.threatDirty = true end
  K.On("UNIT_THREAT_LIST_UPDATE", moved, "signals: threat")
  K.On("UNIT_THREAT_SITUATION_UPDATE", moved, "signals: threat")

  -- counted for the diag only: is any of this alive on this client
  K.On("ENCOUNTER_TIMELINE_EVENT_ADDED", function() count("gameTimeline") end, "signals: the game's timeline")
  K.On("ENCOUNTER_WARNING", function() count("gameWarning") end, "signals: the game's warning")
  K.On("OBJECT_ENTERED_AOI", function(_, guid)
    if not K.Fight.cur then return end
    count("aoi")
    if type(plain(guid)) == "string" then count("aoiPlain") end
  end, "signals: an object in view")
  K.On("UPDATE_UI_WIDGET", function() if K.Fight.cur then count("widget") end end, "signals: a widget")
  K.On("COMBAT_TEXT_UPDATE", function(_, kind)
    kind = plain(kind)
    if K.Fight.cur and kind == "SPELL_AURA_START_HARMFUL" then count("textHarm") end
  end, "signals: combat text")
end

-- /ccombat diag: what each signal gave in the last fight, and whether the game's own encounter tools exist here
function S.DiagLines()
  local s = S.stats
  local function n(k) return s[k] or 0 end
  local lines = {
    ("Signals: control lost %d (hidden %d); emotes %d (hidden %d); whispers %d (hidden %d); yells %d (hidden %d)."):format(
      n("loc"), n("locSecret"), n("emote"), n("emoteSecret"), n("whisper"), n("whisperSecret"), n("yell"), n("yellSecret")),
    ("Signals: aura reads %d (hidden %d, refused %d), debuffs noted %d; threat reads %d (hidden %d); boss targetable %d, died %d, bars %d, knocks %d."):format(
      n("aura"), n("auraSecret"), n("auraErr"), n("debuffs"), n("threat"), n("threatSecret"), n("targetable"), n("bossDead"), n("bar"), n("knock")),
  }
  local tl = C_EncounterTimeline
  local avail = type(tl) == "table" and type(tl.IsFeatureAvailable) == "function" and K.Ask(tl.IsFeatureAvailable)
  local known = type(C_EncounterEvents) == "table" and type(C_EncounterEvents.GetEventList) == "function" and K.Ask(C_EncounterEvents.GetEventList)
  lines[#lines + 1] = ("The game's own: timeline %s, %d of its events seen, %d of its warnings, %d ability records; objects in view %d (%d readable); widgets %d; harmful-aura texts on you %d."):format(
    type(tl) ~= "table" and "absent" or (avail == true and "available" or avail == false and "not available" or "unknown"),
    n("gameTimeline"), n("gameWarning"), type(known) == "table" and #known or 0, n("aoi"), n("aoiPlain"), n("widget"), n("textHarm"))
  return lines
end
function S.DiagReset() for k in pairs(S.stats) do S.stats[k] = nil end end
