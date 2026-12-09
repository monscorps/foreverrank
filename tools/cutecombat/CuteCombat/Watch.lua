-- SPDX-License-Identifier: GPL-3.0-or-later
-- Watch: enemy cast events into cast records. The events and their times are plain; the spell behind them is a
-- secret for every unit but the player (unless the game flags the spell as never secret), so a record keeps the time,
-- the kind, the length and how it ended, and the spell only when it is plain. The secret goes to the strip to draw.
-- Each token (target, focus, boss1-5, nameplate1-40) has its own listener, so the unit is known from the listener
-- and never read from an event's payload (which the client may hide for an enemy's cast).
-- One mob is often seen under several tokens (target, boss1, nameplate3). Two events of one kind in one frame are one
-- cast when the tokens are the same unit: two name plates, or two boss frames, never are; your target can be asked
-- (UnitIsUnit answers for it); a boss frame against a name plate cannot be asked (the client answers nothing), so
-- there the cast bar's own id decides: the same id is the same cast, another id another mob's.
local _, K = ...
local W = K.Part("Watch", { open = {}, stopped = {}, ident = {}, frame = { t = -1, list = {} },
                            stats = { casts = 0, idPlain = 0, idSecret = 0, unitSecret = 0, nameSecret = 0, namePlain = 0 } })
local plain = K.Plain

local function token(unit)
  if type(unit) ~= "string" then
    W.stats.unitSecret = W.stats.unitSecret + 1
    return nil
  end
  if unit == "target" or unit == "focus" or unit:find("^boss%d") or unit:find("^nameplate%d") then
    if K.Ask(UnitIsPlayer, unit) == true then return nil end -- (players are not learned)
    if K.Ask(UnitCanAttack, "player", unit) == false then return nil end
    return unit
  end
  return nil
end

-- who a token is: read while the client says (before the pull, or always where identity is plain), kept per token
local function identify(unit)
  local name = K.Ask(UnitName, unit)
  if type(name) ~= "string" or name == "" then
    if UnitExists and K.Ask(UnitExists, unit) then W.stats.nameSecret = W.stats.nameSecret + 1 end
    return W.ident[unit]
  end
  W.stats.namePlain = W.stats.namePlain + 1
  local info = { name = name, ctype = K.Ask(UnitCreatureType, unit), class = K.Ask(UnitClassification, unit),
                 level = K.Ask(UnitLevel, unit) }
  local guid = K.Ask(UnitGUID, unit)
  if type(guid) == "string" then info.cid = tonumber(guid:match("^%a+%-%d+%-%d+%-%d+%-%d+%-(%d+)")) end
  W.ident[unit] = info
  return info
end
W.Identify = identify
local function refresh(unit)
  W.ident[unit] = nil
  W.open[unit] = nil
  if token(unit) then identify(unit) end
end

local function sameFrame(now)
  local f = W.frame
  if f.t ~= now then f.t = now; f.list = {} end
  return f.list
end
local function sort(u)
  if u == "target" or u == "focus" then return u end
  return u:find("^boss") and "boss" or "plate"
end
-- are two tokens one unit: true, false, or nil when the client will not say
local function same(a, b)
  if a == b then return true end
  local sa, sb = sort(a), sort(b)
  if sa == sb and (sa == "boss" or sa == "plate") then return false end
  if C_Secrets and C_Secrets.CanCompareUnitTokens and K.Ask(C_Secrets.CanCompareUnitTokens, a, b) == false then return nil end
  local v = K.Ask(UnitIsUnit, a, b)
  if v == true or v == false then return v end
  return nil
end
W.Same = same
-- is this event the cast an entry of this frame already holds: by the units when the client says, else by the cast
-- bar's id when both have one, else yes (a boss frame and its own name plate is the usual pair)
local function isTwin(e, unit, bar)
  local s = same(unit, e.unit)
  if s ~= nil then return s end
  if bar ~= nil and e.bar ~= nil then return bar == e.bar end
  return true
end
-- a record this frame, of this kind, from a token that is the same unit
local function twin(list, unit, kind, bar)
  for _, e in ipairs(list) do
    if e.rec.kind == kind and isTwin(e, unit, bar) then return e.rec, e.unit end
  end
end

local function begin(unit, kind, spellID, bar)
  bar = plain(bar)
  local now = K.Now()
  local list = sameFrame(now)
  local rec, other = twin(list, unit, kind, bar)
  if rec then
    if other ~= unit and not rec.atEnd then W.open[unit] = rec end
    return nil
  end
  local info = identify(unit)
  rec = { at = now, kind = kind, unit = unit, src = info and info.name or nil }
  local id = plain(spellID)
  W.stats.casts = W.stats.casts + 1
  if type(id) == "number" then rec.id = id; W.stats.idPlain = W.stats.idPlain + 1
  else W.stats.idSecret = W.stats.idSecret + 1 end
  if kind ~= "instant" then
    -- (interruptible or not: plain only where the client says; else the two events below tell a change)
    local info8 = kind == "cast" and UnitCastingInfo or UnitChannelInfo
    if type(info8) == "function" then
      local ok, _, _, _, _, _, _, a7, a8 = pcall(info8, unit)
      -- (the cast's eighth answer, the channel's seventh; a plain false is an answer, so no and/or here)
      local no
      if ok then if kind == "cast" then no = plain(a8) else no = plain(a7) end end
      if type(no) == "boolean" then rec.nointr = no end
    end
    W.open[unit] = rec
  else
    rec.atEnd, rec.how = now, "done"
  end
  list[#list + 1] = { unit = unit, rec = rec, bar = bar }
  if info then K.Fight.Mob(info) end
  K.Fight.Cast(rec)
  if K.Strip then K.Strip.Cast(rec, unit, spellID) end
  if kind == "instant" then K.Fight.Seen(rec) end
  return rec
end

local function close(unit, now)
  local r = W.open[unit]
  W.open[unit] = nil
  if not r then return end
  W.stopped[unit] = r
  if r.atEnd then return end
  r.atEnd = now
  if r.kind == "channel" then
    r.how = r.broken and "cut" or "done"
    if not r.broken then r.len = now - r.at end
  else
    r.how = (r.done and not r.broken) and "done" or "cut"
    if r.how == "done" then r.len = now - r.at end
  end
  if K.Strip then K.Strip.Close(r) end
  K.Fight.Seen(r)
end

-- the cast events, a listener a token: the unit is the listener's, the payload's is not read
local TOKENS = { "target", "focus" }
for i = 1, 5 do TOKENS[#TOKENS + 1] = "boss" .. i end
for i = 1, 40 do TOKENS[#TOKENS + 1] = "nameplate" .. i end
local casts = {}
local function on(event, fn) casts[event] = K.Safe(fn, event) end

function W:Init()
  on("UNIT_SPELLCAST_START", function(unit, _, spellID, bar)
    unit = token(unit)
    if unit then begin(unit, "cast", spellID, bar) end
  end)
  on("UNIT_SPELLCAST_CHANNEL_START", function(unit, _, spellID, bar)
    unit = token(unit)
    if not unit then return end
    -- (a channel's SUCCEEDED may come first in the same frame: that instant is this channel)
    local now = K.Now()
    for _, e in ipairs(sameFrame(now)) do
      local r = e.rec
      if r.kind == "instant" and isTwin(e, unit, plain(bar)) then
        r.kind, r.atEnd, r.how = "channel", nil, nil
        W.open[unit] = r
        if K.Strip then K.Strip.Cast(r, unit, spellID) end
        return
      end
    end
    begin(unit, "channel", spellID, bar)
  end)
  on("UNIT_SPELLCAST_SUCCEEDED", function(unit, _, spellID, bar)
    unit = token(unit)
    if not unit then return end
    local now = K.Now()
    local r = W.open[unit]
    -- the cast this token has open, or closed in this very frame (the stop may come first): its one "succeeded" from
    -- this token is that cast finishing. Each token says it once, so a second one from the same token, or one whose
    -- readable spell is another, is an instant used in the same moment
    local c = r
    if not c then
      local s = W.stopped[unit]
      if s and s.atEnd == now then c = s end
    end
    if c and c.kind == "channel" and not c.atEnd then return end -- (a channel's own ticks)
    if c and c.kind == "cast" and (not c.atEnd or c.atEnd == now) then
      local id = plain(spellID)
      local another = c.id and type(id) == "number" and id ~= c.id
      -- (kept on the record itself, a field a token: no table a cast)
      local said = "by:" .. unit
      if not another and not c[said] then
        c[said] = true
        c.done = true
        if c.atEnd and c.how == "cut" and not c.broken then
          c.how, c.len = "done", c.atEnd - c.at
          if K.Strip then K.Strip.Close(c) end
          K.Fight.Seen(c)
        end
        return
      end
    end
    local keep = W.open[unit]
    begin(unit, "instant", spellID, bar)
    W.open[unit] = keep
  end)
  local function broke(unit)
    unit = token(unit)
    local r = unit and W.open[unit]
    if r then r.broken = true end
  end
  on("UNIT_SPELLCAST_INTERRUPTED", broke)
  on("UNIT_SPELLCAST_FAILED", broke)
  on("UNIT_SPELLCAST_STOP", function(unit)
    unit = token(unit)
    if unit then close(unit, K.Now()) end
  end)
  on("UNIT_SPELLCAST_CHANNEL_STOP", function(unit)
    unit = token(unit)
    if unit then close(unit, K.Now()) end
  end)
  on("UNIT_SPELLCAST_NOT_INTERRUPTIBLE", function(unit)
    unit = token(unit)
    local r = unit and W.open[unit]
    if r then r.nointr = true end
  end)
  on("UNIT_SPELLCAST_INTERRUPTIBLE", function(unit)
    unit = token(unit)
    local r = unit and W.open[unit]
    if r then r.nointr = false end
  end)
  local perToken = true
  for _, tok in ipairs(TOKENS) do
    local f = CreateFrame("Frame")
    f.unit = tok
    f:SetScript("OnEvent", function(self, event, _, ...)
      local h = casts[event]
      if h then h(self.unit, ...) end
    end)
    for event in pairs(casts) do
      if type(f.RegisterUnitEvent) ~= "function" or not pcall(f.RegisterUnitEvent, f, event, tok) then perToken = false end
    end
  end
  -- (a client without a listener a unit: the events for every unit, the unit read from the payload)
  if not perToken then
    for event, h in pairs(casts) do K.On(event, function(_, unit, ...) h(plain(unit), ...) end, event) end
  end
  K.On("PLAYER_TARGET_CHANGED", function() refresh("target") end)
  K.On("PLAYER_FOCUS_CHANGED", function() refresh("focus") end)
  K.On("NAME_PLATE_UNIT_ADDED", function(_, unit)
    unit = plain(unit)
    if type(unit) ~= "string" then return end
    refresh(unit)
    if token(unit) then K.Fight.Plate(unit, true) end
  end)
  K.On("NAME_PLATE_UNIT_REMOVED", function(_, unit)
    unit = plain(unit)
    if type(unit) == "string" then W.ident[unit] = nil; W.open[unit] = nil; K.Fight.Plate(unit, false) end
  end)
  K.On("INSTANCE_ENCOUNTER_ENGAGE_UNIT", function() for i = 1, 5 do refresh("boss" .. i) end end)
end

-- the fight is over: a cast whose end was never seen has no length
function W.Flush()
  for unit, r in pairs(W.open) do
    if not r.atEnd then
      r.how = "lost"
      if K.Strip then K.Strip.Close(r) end
    end
    W.open[unit] = nil
  end
  for unit in pairs(W.stopped) do W.stopped[unit] = nil end
end
