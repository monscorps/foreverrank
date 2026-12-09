-- SPDX-License-Identifier: GPL-3.0-or-later
-- Pool: after a boss pull, what each member's game saw, sent to the raid's leader and assistants, who write the
-- timeline. A game only times the casts of units its player has as target, focus, boss frame or name plate: the adds
-- on the far side, the caster only the off-tank faces, are seen by some and not by others. Pooled, the leader's Last
-- pull holds every cast somebody saw, and the timers are learned from all of them.
-- Sending is each member's choice, off by default ("Send what my game saw of a boss fight to my raid's leaders"):
-- the casts of that pull, each with its spell id when known, how it is cast and its times; and the moments enemies
-- appeared or the boss frames changed. Nothing about the player. It goes a few seconds after the fight, each member
-- at a moment of their own, so forty do not talk at once. Nothing is sent in a fight.
-- Merging happens only where the timeline is written (leader and assistants), into the pull that just ended.
local _, K = ...
local Po = K.Part("Pool", { stats = { sent = 0, merged = 0, lines = 0, late = 0 } })
local L, P = K.Learn, K.Plan
local MAX_TIMES = 24

local function num(v) return tostring(math.floor(v * 10 + 0.5) / 10) end
-- this pull as text: P^1^key, then C^spell^kind^len^t,t,t for each ability cast (or debuff landed with no cast seen,
-- kind "aura"), N^adds|frames^t^count for the notes
function Po.Pack(key, groups, auto)
  local out = { "P^1^" .. key }
  for _, g in ipairs(groups) do
    if (g.kind == "cast" or g.kind == "channel" or g.kind == "instant" or g.kind == "aura") and #g.times > 0 and not g.shared then
      local times = {}
      for i = 1, math.min(#g.times, MAX_TIMES) do times[i] = num(g.times[i]) end
      out[#out + 1] = table.concat({ "C", g.id and tostring(g.id) or "", g.kind, g.len and num(g.len) or "", table.concat(times, ",") }, "^")
    end
  end
  for _, x in ipairs(auto or {}) do
    local kind = x.adds and "adds" or x.frames and "frames" or nil
    if kind then out[#out + 1] = table.concat({ "N", kind, num(x.t), tostring(x[kind] == true and 0 or x[kind]) }, "^") end
  end
  return table.concat(out, "\n")
end

-- a moment of one's own, from the name: the same member always answers at the same offset, and forty spread over 8 s
local function turn()
  local name = K.Ask(UnitName, "player")
  local sum = 0
  for i = 1, type(name) == "string" and #name or 0 do sum = sum + name:byte(i) * i end
  return 1.5 + (sum % 32) * 0.25
end
-- after a boss pull: sent, if you chose to and are in a group
function Po.After(key, groups, auto)
  if not K.Settings().pool or not K.InGroup() then return end
  local text = Po.Pack(key, groups, auto)
  if not text:find("\n", 1, true) then return end -- (nothing seen: nothing to say)
  local job = { key = key }
  Po.job = job
  K.After(turn(), function()
    if job.dead then return end -- (the same boss was pulled again: this pull's text is let go)
    local chan = K.Share.Channel()
    if not chan or not (C_ChatInfo and type(C_ChatInfo.SendAddonMessage) == "function") then return end
    -- (counted when the game has taken all of it; a pull that begins meanwhile holds it until that fight ends)
    K.Share.Raw("P", text, chan, function(ok) if ok then Po.stats.sent = Po.stats.sent + 1 end end)
  end, "pool: send")
end

-- the same boss is pulled again before the last pull's text went out: that text is let go, waiting or not. (Combat
-- that merely lingers after a boss, an add still alive, holds it as before and it goes when that ends)
function Po.Began(key)
  local job = Po.job
  if job and job.key == key then job.dead = true; Po.job = nil; K.Share.DropKind("P") end
end
local function abilityFor(m, id, kind, len)
  if id then
    -- (a row of the same sort first: a debuff of its own, or a cast; else the one that has the spell, never a second
    -- row for it)
    local any
    for _, a in ipairs(m.abil) do
      if a.id == id then
        if (a.kind == "aura") == (kind == "aura") then return a end
        any = any or a
      end
    end
    if any then return any end
  elseif kind == "aura" then
    return nil -- (a debuff is known by its spell)
  else
    -- (no spell known: the one ability of that kind and length, when there is exactly one without a spell of its own)
    local found
    for _, a in ipairs(m.abil) do
      if not a.id and a.kind == kind and (kind == "instant" or (a.len == nil and len == nil) or (a.len and len and math.abs(a.len - len) <= 0.3)) then
        if found then return nil end
        found = a
      end
    end
    if found then return found end
  end
  if #m.abil >= 80 then return nil end -- (a mob has no more than this: nothing new is made of what members send)
  local a = L.NewAbility(m, kind)
  a.id, a.len, a.pooled = id, len, true
  a.fps["pool|" .. kind .. "|" .. tostring(len or 0) .. "|" .. tostring(id or 0)] = true
  m.abil[#m.abil + 1] = a
  return a
end
-- a member's pull into yours: casts of theirs that yours has no line for become lines; an ability that gained any is
-- learned again from this pull's full list (what you had of it was a part)
function Po.Receive(sender, text)
  local key = text:match("^P%^1%^([^\n]+)")
  -- (your own game has not yet gone over that pull: kept until it has, the end of Fight's finish)
  local pend = K.Fight.pending
  if key and pend and pend.done.encounter and ("e:" .. pend.done.encounter.id) == key then
    Po.early = Po.early or {}
    if #Po.early < 40 then Po.early[#Po.early + 1] = { sender, text } end
    return
  end
  local m = key and K.DB().mobs[key] or nil
  local lp = m and type(m.lastPull) == "table" and m.lastPull or nil
  -- (only into the pull that just ended: a late one would be about another)
  if not lp or K.Time() - (lp.when or 0) > 120 then Po.stats.late = Po.stats.late + 1 return end
  lp.from = lp.from or {}
  if lp.from[sender] then return end
  lp.from[sender] = true
  local lines, touched, added = lp.lines, {}, 0
  -- (the times each ability has a line at already: looked up by ability, not searched line by line for every cast)
  local have = {}
  for _, l in ipairs(lines) do
    if l.k then
      local h = have[l.k]
      if not h then h = {}; have[l.k] = h end
      h[#h + 1] = l.t
    end
  end
  local function add(a, t, within)
    if #lines >= 400 then return end
    local h = have[a.k]
    if not h then h = {}; have[a.k] = h end
    for _, x in ipairs(h) do if math.abs(x - t) <= within then return end end
    h[#h + 1] = t
    lines[#lines + 1] = { t = t, k = a.k, n = 1, pooled = true }
    touched[a] = (touched[a] or 0) + 1
    added = added + 1
  end
  for line in text:gmatch("[^\n]+") do
    local f = {}
    for field in (line .. "^"):gmatch("(.-)%^") do f[#f + 1] = field end
    if f[1] == "C" and (f[3] == "cast" or f[3] == "channel" or f[3] == "instant" or f[3] == "aura") then
      local id, len = tonumber(f[2]), tonumber(f[4])
      -- (somebody else's numbers: kept only inside their range, which lets no nan or inf through)
      if id and not (id >= 1 and id < 2 ^ 31) then id = nil end
      if len and not (len >= 0 and len <= 600) then len = nil end
      local a = abilityFor(m, id, f[3], len)
      if a then
        -- (known from the meter alone, or as a debuff of its own: their game saw how it is cast)
        if a.kind == "nocast" or (a.kind == "aura" and f[3] ~= "aura") then a.kind = f[3] end
        a.len = a.len or len
        local n = 0
        for ts in (f[5] or ""):gmatch("[^,]+") do
          local t = tonumber(ts)
          n = n + 1
          if t and t >= 0 and t <= 7200 and n <= MAX_TIMES then add(a, t, 1.2) end
        end
      end
    elseif f[1] == "N" and (f[2] == "adds" or f[2] == "frames") then
      local t, n = tonumber(f[3]), tonumber(f[4])
      if t and t >= 3 and t <= 7200 then
        local seen = false
        for _, l in ipairs(lines) do if l[f[2]] and math.abs(l.t - t) <= 4 then seen = true break end end
        if not seen and #lines < 400 then
          lines[#lines + 1] = { t = t, [f[2]] = (n and n > 0 and n <= 99) and n or true, pooled = true }
          added = added + 1
        end
      end
    end
  end
  if added > 0 then
    table.sort(lines, function(x, y) return x.t < y.t end)
    -- (and the mob's recording, where it was taken from this pull)
    L.RecordPooled(m, lp)
  end
  local cuts
  for a, n in pairs(touched) do
    cuts = cuts or P.Cuts(m, lines)
    local times = {}
    for _, l in ipairs(lines) do if l.k == a.k then times[#times + 1] = l.t end end
    a.first, a.gaps, a.ph = nil, {}, nil
    L.Times(a, times, cuts)
    a.casts = a.casts + n
  end
  Po.stats.merged = Po.stats.merged + 1
  Po.stats.lines = Po.stats.lines + added
  -- (a leader who sends by itself: what the raid added goes out with the next version)
  if added > 0 and P.Has(m) then K.Share.Changed(m) end
  -- (one repaint for a burst of members, not one a member)
  Po.token = (Po.token or 0) + 1
  local token = Po.token
  K.After(0.5, function() if token == Po.token and K.Window then K.Window.Refresh() end end, "pool: repaint")
end
