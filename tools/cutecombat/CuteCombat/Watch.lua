-- SPDX-License-Identifier: GPL-3.0-or-later
-- Watch: enemy cast events into cast records. The events and their times are plain; the spell behind them is a
-- secret for every unit but the player (unless the game flags the spell as never secret), so a record keeps the time,
-- the kind, the length and how it ended, and the spell only when it is plain. The secret goes to the strip to draw,
-- and is kept beside the record (W.look) for the session: its name and icon to draw later, its spell for the tooltip.
-- Each token (target, focus, boss1-5, nameplate1-40) has its own listener, so the unit is known from the listener
-- and never read from an event's payload (which the client may hide for an enemy's cast).
-- One mob is often seen under several tokens (target, boss1, nameplate3). Two events of one kind in one frame are one
-- cast when the tokens are the same unit: two name plates, or two boss frames, never are; your target can be asked
-- (UnitIsUnit answers for it); a boss frame against a name plate cannot be asked (the client answers nothing), so
-- there the cast bar's own id decides: the same id is the same cast, another id another mob's.
local _, K = ...
local W = K.Part("Watch", { open = {}, stopped = {}, ident = {}, frame = { t = -1, list = {} }, look = setmetatable({}, { __mode = "k" }),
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
local same
local function identify(unit)
  local name = K.Ask(UnitName, unit)
  if type(name) ~= "string" or name == "" then
    if UnitExists and K.Ask(UnitExists, unit) then W.stats.nameSecret = W.stats.nameSecret + 1 end
    -- (your target's own name plate or boss frame, come up while names are hidden: the same creature, and your target
    -- has its name. Asked here, so that it holds from the plate's first moment and for a cast's first event)
    if not W.ident[unit] and unit ~= "target" and W.ident.target and same("target", unit) == true then
      W.ident[unit] = W.ident.target
    end
    return W.ident[unit]
  end
  W.stats.namePlain = W.stats.namePlain + 1
  local info = { name = name, ctype = K.Ask(UnitCreatureType, unit), class = K.Ask(UnitClassification, unit),
                 level = K.Ask(UnitLevel, unit) }
  local guid = K.Ask(UnitGUID, unit)
  if type(guid) == "string" then info.cid = tonumber(guid:match("^%a+%-%d+%-%d+%-%d+%-%d+%-(%d+)")) end
  -- (its full health: plain before the pull, hidden in it. What was read of this unit while it could be is kept)
  local hp = type(UnitHealthMax) == "function" and K.Ask(UnitHealthMax, unit) or nil
  local was = W.ident[unit]
  if type(hp) == "number" and hp > 0 then
    -- (hpOwn: read of your target, your focus or a boss frame, the creature you mean; a name plate's may be
    -- another of its name)
    info.hp, info.hpOwn = hp, (unit == "target" or unit == "focus" or unit:find("^boss%d") ~= nil) or nil
  elseif was and was.name == name then info.hp, info.hpOwn = was.hp, was.hpOwn end
  W.ident[unit] = info
  return info
end
W.Identify = identify
-- (a token is handed to another unit as plates and targets come and go: each change is a new generation of it)
W.gen = {}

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
function same(a, b)
  if a == b then return true end
  local sa, sb = sort(a), sort(b)
  if sa == sb and (sa == "boss" or sa == "plate") then return false end
  if C_Secrets and C_Secrets.CanCompareUnitTokens and K.Ask(C_Secrets.CanCompareUnitTokens, a, b) == false then return nil end
  local v = K.Ask(UnitIsUnit, a, b)
  if v == true or v == false then return v end
  return nil
end
W.Same = same
local function casting(unit, kind)
  local info = kind == "cast" and UnitCastingInfo or UnitChannelInfo
  if type(info) ~= "function" then return false end
  local ok, a = pcall(info, unit)
  return ok and K.Has(a)
end
-- a token lets go of the cast it had open (the token is another unit now, or gone): when no other token still watches
-- that cast its end will never be seen. It is over for the overlay and has no length
local function letGo(unit)
  local r = W.open[unit]
  W.open[unit] = nil
  if not r or r.atEnd then return end
  for _, o in pairs(W.open) do if o == r then return end end
  r.how = "lost"
  K.Warn.CastOver(r)
  if K.Strip then K.Strip.Close(r) end
end
-- a token that comes to a unit while that unit casts (you target it, its name plate comes into view, a boss frame
-- shows) is sent no start for that cast, only its end. The cast another token of the same unit has open is this
-- token's too; where there is none, a record that is shown but not learned (when it began was not seen) stands in for
-- it, so its end is a cast ending and not an instant
-- has a cast a token holds a row on the overlay: one whose start was seen, always. A stand-in only when it is this
-- fight's: not where another token may be showing the same cast already, and not for a unit the game plainly says is
-- out of combat (a bystander that has channelled its ritual since before you came would hold a row all fight long)
function W.Shown(rec, unit)
  if not rec.part then return true end
  if rec.twin then return false end
  return K.Ask(UnitAffectingCombat, unit) ~= false
end
local function adopt(unit)
  local kind = (casting(unit, "cast") and "cast") or (casting(unit, "channel") and "channel") or nil
  if not kind then return end
  local maybe
  for other, r in pairs(W.open) do
    if other ~= unit and not r.atEnd and r.kind == kind then
      local s = same(unit, other)
      if s == true then W.open[unit] = r return end
      if s == nil then maybe = true end
    end
  end
  local info = W.ident[unit]
  -- (twin: a token the client will not compare this one with may be showing the same cast already)
  local rec = { at = K.Now(), kind = kind, unit = unit, src = info and info.name or nil, part = true, twin = maybe or nil }
  W.open[unit] = rec
  if K.Strip and W.Shown(rec, unit) then K.Strip.Cast(rec, unit, nil) end
end
-- stays: the boss frames were dealt anew; a frame that still shows a cast of the same kind is the same boss casting on
local function refresh(unit, stays)
  W.gen[unit] = (W.gen[unit] or 0) + 1
  W.ident[unit] = nil
  local r = W.open[unit]
  local keep = stays and r and not r.atEnd and casting(unit, r.kind)
  if not keep then letGo(unit) end
  if token(unit) then
    identify(unit)
    if not keep then adopt(unit) end
  end
end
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

-- at: when it happened, when that is not now (an instant used during a cast is known as one only when the cast ends)
local function begin(unit, kind, spellID, bar, at)
  bar = plain(bar)
  local now = K.Now()
  local list = sameFrame(now)
  local rec, other = twin(list, unit, kind, bar)
  if rec then
    -- (the token that told of it first did not know whose it is, a target taken in the fight: this one may)
    if not rec.src then
      local known = identify(unit)
      if known then rec.src = known.name; K.Fight.Mob(known) end
    end
    if other ~= unit then
      -- (it is this token's cast too: your target's or a boss's, though its name plate told of it first)
      if not rec.atEnd then
        W.open[unit] = rec
        K.Warn.Cast(rec, unit, spellID)
        if K.Strip then K.Strip.Cast(rec, unit, spellID) end
      elseif kind == "instant" and K.Strip then
        -- (and its instant: your target's, your focus's or a boss frame's is a row though its name plate, an
        -- ordinary mob's, told of it first and had none)
        K.Strip.Cast(rec, unit, spellID)
      end
    end
    return nil
  end
  local info = identify(unit)
  rec = { at = at or now, kind = kind, unit = unit, src = info and info.name or nil, gen = W.gen[unit] or 0 }
  local id = plain(spellID)
  W.stats.casts = W.stats.casts + 1
  -- (through which of its tokens the cast was first told, and whether its spell came hidden: the session's counts)
  local via = K.session.via
  local how = sort(unit)
  via[how] = (via[how] or 0) + 1
  if K.IsSecret(spellID) then K.session.hidden = K.session.hidden + 1 end
  if type(id) == "number" then rec.id = id; W.stats.idPlain = W.stats.idPlain + 1
  else W.stats.idSecret = W.stats.idSecret + 1 end
  -- (what the game shows for it, the cast bar's name and icon: secrets, kept beside the record to be drawn)
  local name, tex
  if kind ~= "instant" then
    -- (interruptible or not: plain only where the client says; else the two events below tell a change)
    local info8 = kind == "cast" and UnitCastingInfo or UnitChannelInfo
    if type(info8) == "function" then
      local ok, a1, _, a3, _, _, _, a7, a8 = pcall(info8, unit)
      -- (the cast's eighth answer, the channel's seventh; a plain false is an answer, so no and/or here)
      local no
      if ok then
        name, tex = a1, a3
        if kind == "cast" then no = plain(a8) else no = plain(a7) end
      end
      if type(no) == "boolean" then rec.nointr = no end
    end
    W.open[unit] = rec
  else
    rec.atEnd, rec.how = rec.at, "done"
  end
  if C_Spell and K.Has(spellID) then
    if not K.Has(name) then local ok, a = pcall(C_Spell.GetSpellName, spellID); if ok then name = a end end
    if not K.Has(tex) then local ok, a = pcall(C_Spell.GetSpellTexture, spellID); if ok then tex = a end end
  end
  -- (and its spell, hidden or not: the game's tooltip takes it as it is and shows what the cast does)
  if K.Has(name) or K.Has(tex) or K.Has(spellID) then W.look[rec] = { name = name, tex = tex, id = spellID } end
  list[#list + 1] = { unit = unit, rec = rec, bar = bar }
  if info then K.Fight.Mob(info) end
  K.Fight.Cast(rec)
  if kind ~= "instant" then K.Warn.Cast(rec, unit, spellID) end
  -- (a cast or a channel beginning now: the timeline may have its call to say as it begins)
  if kind ~= "instant" and not at and K.Fight.Began then K.Fight.Began(rec) end
  -- (one told late is over: the overlay has no use for it, but for an instant, which is a row of what happened)
  if K.Strip and (not at or kind == "instant") then K.Strip.Cast(rec, unit, spellID) end
  -- (a channel's "succeeded" may come a moment before its start, in the same frame: the fight is told of an instant
  -- once the frame is over and it is one still)
  if kind == "instant" then
    if at then K.Fight.Seen(rec)
    else K.After(0, function() if rec.kind == "instant" then K.Fight.Seen(rec) end end, "an instant") end
  end
  return rec
end

local function close(unit, now)
  local r = W.open[unit]
  W.open[unit] = nil
  if not r then return end
  W.stopped[unit] = r
  -- (this token's "succeeded" while the cast was open: in the moment the cast stops it is the cast finishing; one from
  -- earlier was an instant used during the cast)
  local key = "ok:" .. unit
  local p = r[key]
  if p then
    r[key] = nil
    if now - p.at <= 0.3 then
      -- (and this token has said it: another "succeeded" from it in this moment is an instant of its own)
      r.done = true
      r["by:" .. unit] = true
    else
      local keep = W.open[unit]
      begin(unit, "instant", p.id, p.bar, p.at)
      W.open[unit] = keep
    end
  end
  if r.atEnd then return end
  r.atEnd = now
  if r.part then r.how = "lost" -- (its start was never seen)
  elseif r.kind == "channel" then
    r.how = r.broken and "cut" or "done"
    if not r.broken then r.len = now - r.at end
  else
    r.how = (r.done and not r.broken) and "done" or "cut"
    if r.how == "done" then r.len = now - r.at end
  end
  K.Warn.CastOver(r)
  if K.Strip then K.Strip.Close(r) end
  if r.kind == "cast" and r.how == "cut" and not r.broken then
    -- (stopped with neither "succeeded" nor "interrupted" said yet: where the stop comes first, the "succeeded" follows
    -- in this very frame and its handler tells the fight of a finished cast. The fight is told of a cut one only once
    -- the frame is over and it still is one, so no cast is told twice)
    K.After(0, function() if r.how == "cut" then K.Fight.Seen(r) end end, "a cast's end")
  else
    K.Fight.Seen(r)
  end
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
        K.Warn.Cast(r, unit, spellID)
        -- (a channel beginning now, as one whose start came first is: the timeline may have its call to say)
        if K.Fight.Began then K.Fight.Began(r) end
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
    -- (a channel that began in this very frame, told so far by another token that may be this unit: this "succeeded"
    -- is that channel's own if this token tells of the channel too before the frame is over. If it does not, this was
    -- another mob's instant, a boss's add on its name plate: recorded then, at its own time. Each token says it once)
    if not c then
      for _, e in ipairs(sameFrame(now)) do
        local x = e.rec
        local said = "s:" .. unit
        if x.kind == "channel" and not x.atEnd and e.unit ~= unit and not e[said] and isTwin(e, unit, plain(bar)) then
          e[said] = true
          K.After(0, function()
            if W.open[unit] == x or W.stopped[unit] == x then return end
            local keep = W.open[unit]
            begin(unit, "instant", spellID, bar, now)
            W.open[unit] = keep
          end, "a channel's start")
          return
        end
      end
    end
    if c and c.kind == "cast" and (not c.atEnd or c.atEnd == now) then
      local id = plain(spellID)
      local another = c.id and type(id) == "number" and id ~= c.id
      -- (kept on the record itself, a field a token: no table a cast)
      local said = "by:" .. unit
      if not another and c.atEnd then
        -- the stop came first in this very frame: this is the cast finishing
        if not c[said] then
          c[said] = true
          c.done = true
          if c.how == "cut" and not c.broken then
            c.how, c.len = "done", c.atEnd - c.at
            if K.Strip then K.Strip.Close(c) end
            K.Fight.Seen(c)
          end
          return
        end
      elseif not another then
        -- the cast is still open: this is the cast finishing if its stop follows at once (close() decides), else an
        -- instant used during the cast. A second one while it waits says the first was such an instant
        local key = "ok:" .. unit
        local was = c[key]
        c[key] = { at = now, id = spellID, bar = bar }
        if was then
          local keep = W.open[unit]
          begin(unit, "instant", was.id, was.bar, was.at)
          W.open[unit] = keep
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
    if type(unit) == "string" then
      W.gen[unit] = (W.gen[unit] or 0) + 1
      W.ident[unit] = nil; letGo(unit); K.Fight.Plate(unit, false)
    end
  end)
  K.On("INSTANCE_ENCOUNTER_ENGAGE_UNIT", function() for i = 1, 5 do refresh("boss" .. i, true) end end)
end

-- who is in this fight: every unit this client can see (target, focus, boss frames, name plates) that is in combat and
-- yours to attack. One that was named while its name could be read is told to the fight, so a mob that never casts
-- is still known to have been there. Returns how many name plates are in the fight with no name known (they came
-- when names were hidden): then "the one mob of this fight" is not certain
-- Who is in your fight. Your target and your focus are, unless the game plainly says they are not in combat: you are
-- fighting what you target, whatever else the game will or will not tell. A name plate or boss frame is when it is in
-- combat and one of you (you, your pet, your party) is on its threat list; a raid is among its own. Where the game
-- gives no usable answer the unit is a "maybe": kept aside, and taken if the fight ends with nobody else in it.
-- If the threat list says "not yours" about your own target in combat, it is of no use on this client: from then on
-- being in combat is enough.
local OURS = { "player", "pet", "party1", "party2", "party3", "party4" }
local function onThreat(unit) -- true, false (plainly on nobody's of yours), or nil (the game will not say)
  if type(UnitThreatSituation) ~= "function" then return nil end
  for _, who in ipairs(OURS) do
    local ok, v = pcall(UnitThreatSituation, who, unit)
    if not ok or K.IsSecret(v) then W.stats.threatHidden = (W.stats.threatHidden or 0) + 1 return nil end
    if v ~= nil then return true end
  end
  return false
end
local function engaged(unit)
  local combat = K.Ask(UnitAffectingCombat, unit)
  if combat == nil then W.stats.combatHidden = (W.stats.combatHidden or 0) + 1 end
  if combat == false then return false end
  if unit == "target" or unit == "focus" then
    -- (what the threat list says of your own target tells whether it can be trusted for the others)
    if combat == true and not W.noThreat and not K.InRaid() and onThreat(unit) == false then
      W.noThreat = true
      W.stats.threatOff = 1
    end
    return true
  end
  if unit:find("^boss%d") then return true end
  if combat == nil then return nil end
  if W.noThreat or K.InRaid() then return true end
  local t = onThreat(unit)
  if t == false then return nil end
  return true
end
-- (fresh: a fight begins, the lists of the unnamed and of the maybes start over.) Two name plates are never one
-- creature, so the most plates of one name fighting at one time is how many creatures of that name there are at least
-- (W.packs, the second answer: this fight's own table). A plate that goes and comes in a fight with its name hidden is
-- the creature it was when it is your target or focus, and otherwise may be: so the first answer, how many fought with
-- no name known, is the most such plates at one time, not one a coming. Each is still remembered with its token's
-- generation, to be asked again when the fight is over
local MINE = { "target", "focus" }
W.unseen, W.maybe, W.packs, W.peak = {}, {}, {}, 0
function W.Sweep(fresh)
  if fresh then
    for k in pairs(W.unseen) do W.unseen[k] = nil end
    for k in pairs(W.maybe) do W.maybe[k] = nil end
    W.packs, W.peak = {}, 0
  end
  local plates, nameless, bosses, lost = nil, 0, 0, false
  -- (W.inView: this look found an enemy of the fight through some token: the fight asks after each)
  W.inView = false
  for _, unit in ipairs(TOKENS) do
    if K.Ask(UnitExists, unit) == true and token(unit) and K.Ask(UnitIsTapDenied, unit) ~= true then
      local e = engaged(unit)
      if e ~= false then
        local info = W.ident[unit] or identify(unit)
        local plate = unit:find("^nameplate") ~= nil
        if not info and plate then
          for _, other in ipairs(MINE) do
            if W.ident[other] and same(unit, other) == true then info = W.ident[other]; W.ident[unit] = info break end
          end
        end
        if e == true then
          W.inView = true
          if unit:find("^boss") then bosses = bosses + 1 end
          if info then
            -- (seen standing in the fight, not casting: the fight keeps the two apart)
            K.Fight.Mob(info, true)
            if plate then plates = plates or {}; plates[info.name] = (plates[info.name] or 0) + 1 end
          elseif plate then
            nameless = nameless + 1
            W.unseen[unit .. "#" .. (W.gen[unit] or 0)] = unit
          elseif unit == "target" then
            lost = true
          end
        elseif info then
          W.maybe[info.name] = info
        end
      end
    end
  end
  if plates then
    for name, k in pairs(plates) do if k > (W.packs[name] or 1) then W.packs[name] = k end end
  end
  -- (your target with no name known is a creature too. Where no name plate is the same unit it is counted for
  -- itself: its token outlives the mob, so it can be asked again when the fight is over)
  if lost then
    local plate = false
    for _, unit in ipairs(TOKENS) do
      if unit:find("^nameplate") and K.Ask(UnitExists, unit) == true and same("target", unit) == true then plate = true break end
    end
    if not plate then
      nameless = nameless + 1
      W.unseen["target#" .. (W.gen.target or 0)] = "target"
    end
  end
  if nameless > W.peak then W.peak = nameless end
  -- (and how many boss frames were up: two of them are never one creature)
  return W.peak, W.packs, bosses
end
-- names that could not be read as a cast began are read once the fight is over, for every token that is still the
-- unit that cast. casts: the fight's records; mobs: the fight's creatures by name
function W.NameLate(casts, mobs)
  for _, rec in ipairs(casts or {}) do
    if not rec.src and rec.unit and (W.gen[rec.unit] or 0) == rec.gen then
      local info = identify(rec.unit)
      if info then
        rec.src = info.name
        mobs[info.name] = mobs[info.name] or info
      end
    end
  end
  -- (and those that fought without ever casting: returns how many are still without a name)
  local left = 0
  for key, unit in pairs(W.unseen) do
    local info = (W.gen[unit] or 0) == tonumber(key:match("#(%d+)$")) and identify(unit) or nil
    if info then
      mobs[info.name] = mobs[info.name] or info
      W.unseen[key] = nil
    else
      left = left + 1
    end
  end
  -- (one plate that came several times is still one creature)
  return math.min(left, W.peak)
end

-- the fight is over: a cast whose end was never seen has no length
function W.Flush()
  for unit, r in pairs(W.open) do
    if not r.atEnd then
      r.how = "lost"
      K.Warn.CastOver(r)
      if K.Strip then K.Strip.Close(r) end
    end
    W.open[unit] = nil
  end
  for unit in pairs(W.stopped) do W.stopped[unit] = nil end
end
