-- SPDX-License-Identifier: GPL-3.0-or-later
-- Watch: enemy cast events into cast records. The events and their times are plain; the spell behind them is a
-- secret for every unit but the player (unless the game flags the spell as never secret), so a record keeps the time,
-- the kind, the length and how it ended, and the spell only when it is plain. The secret goes to the strip to draw.
-- One mob is often seen under several tokens (target, boss1, nameplate3): events of the same kind in the same frame
-- are one cast unless the client says the tokens are different units.
local _, K = ...
local W = K.Part("Watch", { open = {}, stopped = {}, ident = {}, frame = { t = -1, list = {} },
                            stats = { casts = 0, idPlain = 0, idSecret = 0, unitSecret = 0, nameSecret = 0, namePlain = 0 } })
local plain = K.Plain

local function token(unit)
  unit = plain(unit)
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
-- a record this frame, of this kind, from a token that is (or may be) the same unit
local function twin(list, unit, kind)
  for _, e in ipairs(list) do
    if e.rec.kind == kind and (e.unit == unit or K.Ask(UnitIsUnit, unit, e.unit) ~= false) then return e.rec, e.unit end
  end
end

local function begin(unit, kind, spellID)
  local now = K.Now()
  local list = sameFrame(now)
  local rec, other = twin(list, unit, kind)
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
  list[#list + 1] = { unit = unit, rec = rec }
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

function W:Init()
  K.On("UNIT_SPELLCAST_START", function(_, unit, _, spellID)
    unit = token(unit)
    if unit then begin(unit, "cast", spellID) end
  end)
  K.On("UNIT_SPELLCAST_CHANNEL_START", function(_, unit, _, spellID)
    unit = token(unit)
    if not unit then return end
    -- (a channel's SUCCEEDED may come first in the same frame: that instant is this channel)
    local now = K.Now()
    for _, e in ipairs(sameFrame(now)) do
      local r = e.rec
      if r.kind == "instant" and (e.unit == unit or K.Ask(UnitIsUnit, unit, e.unit) ~= false) then
        r.kind, r.atEnd, r.how = "channel", nil, nil
        W.open[unit] = r
        if K.Strip then K.Strip.Cast(r, unit, spellID) end
        return
      end
    end
    begin(unit, "channel", spellID)
  end)
  K.On("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
    unit = token(unit)
    if not unit then return end
    local now = K.Now()
    local r = W.open[unit]
    if r then
      -- (an open cast finished; one another token already closed needs nothing more from this token)
      if not r.atEnd and r.kind == "cast" then r.done = true end
      if not r.atEnd or r.atEnd == now then return end
    end
    -- (the stop came first in this frame: the cast did finish)
    local s = W.stopped[unit]
    if s and s.atEnd == now and s.kind == "cast" then
      if s.how == "cut" and not s.broken then
        s.how, s.len, s.done = "done", s.atEnd - s.at, true
        if K.Strip then K.Strip.Close(s) end
        K.Fight.Seen(s)
      end
      return
    end
    begin(unit, "instant", spellID)
  end)
  local function broke(_, unit)
    unit = token(unit)
    local r = unit and W.open[unit]
    if r then r.broken = true end
  end
  K.On("UNIT_SPELLCAST_INTERRUPTED", broke)
  K.On("UNIT_SPELLCAST_FAILED", broke)
  K.On("UNIT_SPELLCAST_STOP", function(_, unit)
    unit = token(unit)
    if unit then close(unit, K.Now()) end
  end)
  K.On("UNIT_SPELLCAST_CHANNEL_STOP", function(_, unit)
    unit = token(unit)
    if unit then close(unit, K.Now()) end
  end)
  K.On("UNIT_SPELLCAST_NOT_INTERRUPTIBLE", function(_, unit)
    unit = token(unit)
    local r = unit and W.open[unit]
    if r then r.nointr = true end
  end)
  K.On("UNIT_SPELLCAST_INTERRUPTIBLE", function(_, unit)
    unit = token(unit)
    local r = unit and W.open[unit]
    if r then r.nointr = false end
  end)
  K.On("PLAYER_TARGET_CHANGED", function() refresh("target") end)
  K.On("PLAYER_FOCUS_CHANGED", function() refresh("focus") end)
  K.On("NAME_PLATE_UNIT_ADDED", function(_, unit) unit = plain(unit); if type(unit) == "string" then refresh(unit) end end)
  K.On("NAME_PLATE_UNIT_REMOVED", function(_, unit)
    unit = plain(unit)
    if type(unit) == "string" then W.ident[unit] = nil; W.open[unit] = nil end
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
