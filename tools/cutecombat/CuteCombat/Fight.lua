-- SPDX-License-Identifier: GPL-3.0-or-later
-- Fight: one pull from its start (combat, or an encounter's start) to its end, then the join: the casts and hits
-- that were timed, the damage meter's spells, into groups, names and the store. Times are kept as the client's clock
-- and made seconds-since-the-pull at the end, so a cast that opens the fight a moment before combat still counts.
local _, K = ...
local F = K.Part("Fight", { early = { casts = {}, hits = {}, mobs = {} } })
local EARLY = 3 -- a cast or hit this long before combat is the pull's

local function place()
  local zone = K.Ask(GetRealZoneText) or K.Ask(GetZoneText)
  local sub = K.Ask(GetSubZoneText)
  if sub == "" then sub = nil end
  local biomes = {}
  -- (the biome is Cute Auras' to know: asked when it is loaded)
  local CA = CuteAuras
  if type(CA) == "table" and type(CA.Gear) == "table" and type(CA.Gear.Here) == "function" then
    local ok, here = pcall(CA.Gear.Here)
    if ok and type(here) == "table" then
      local names = {}
      for _, b in ipairs(type(CA.Data) == "table" and CA.Data.BIOMES or {}) do names[b.key] = b.name end
      for key in pairs(here) do if type(key) == "string" then biomes[#biomes + 1] = names[key] or key end end
      table.sort(biomes)
    end
  end
  return zone, sub, biomes
end

local function start(encounter)
  local cur = F.cur
  if cur then
    -- (combat began a moment before the encounter did: "boss fights only" shows from here)
    if encounter and not cur.encounter then
      cur.encounter = encounter
      K.session.bosses = K.session.bosses + 1
      -- (the pull's clock is the encounter's: every client counts from the same moment, whoever was in combat before
      -- it. What the earlier fight showed is let go; what was seen in its last moments is the pull's)
      local now = K.Now()
      if now > cur.start then
        local function recent(list, open)
          local out = {}
          for _, x in ipairs(list) do
            if now - x.at <= EARLY or (open and x.kind ~= "instant" and not x.how) then out[#out + 1] = x end
          end
          return out
        end
        cur.casts, cur.hits, cur.avoids, cur.auras = recent(cur.casts, true), recent(cur.hits), recent(cur.avoids), recent(cur.auras)
        for _, x in ipairs(cur.auras) do x.t = x.at - now end
        cur.start, cur.state, cur.sentState, cur.deathAt = now, K.Plan.NewState(), nil, nil
        cur.marks, cur.deaths, cur.began, cur.auto, cur.sig = {}, {}, {}, {}, {}
        -- (who stood in the earlier fight is let go too: who is in this one is asked afresh, now and each second)
        cur.mobs, cur.casters, cur.sweepAt = {}, {}, nil
        cur.looks, cur.inView = nil, nil
        local ok, n, packs, bosses = pcall(K.Watch.Sweep, true)
        if ok then cur.unnamed, cur.packs, cur.bosses = n, packs, bosses end
        -- (what was seen in the moments before is told to the new clock, and said by nobody: it is over)
        cur.replay = true
        for _, c in ipairs(cur.casts) do if c.wasSeen then F.Seen(c) end end
        cur.replay = nil
        -- (and the overlay: its rows of the earlier fight go, what the pull keeps is timed anew)
        if K.Strip and K.Strip.Restart then K.Strip.Restart(now - EARLY) end
      end
      if K.Pool and K.Pool.Began then K.Pool.Began("e:" .. encounter.id) end
      if K.Strip then K.Strip.Recheck() end
    end
    return
  end
  if F.pending then F.Finish(true) end
  if encounter and K.Pool and K.Pool.Began then K.Pool.Began("e:" .. encounter.id) end
  local now = K.Now()
  cur = { start = now, casts = {}, hits = {}, mobs = {}, casters = {}, encounter = encounter, state = K.Plan.NewState(),
          marks = {}, deaths = {}, dead = {}, began = {}, auto = {}, sig = {}, avoids = {}, auras = {} }
  local e = F.early
  for _, c in ipairs(e.casts) do if now - c.at <= EARLY then cur.casts[#cur.casts + 1] = c; if not encounter then cur.start = math.min(cur.start, c.at) end end end
  for _, h in ipairs(e.hits) do if now - h.at <= EARLY then cur.hits[#cur.hits + 1] = h end end
  for name, m in pairs(e.mobs) do if now - m.at <= EARLY then cur.mobs[name] = m.info; cur.casters[name] = true end end
  F.early = { casts = {}, hits = {}, mobs = {} }
  F.cur = cur
  K.session.fights = K.session.fights + 1
  if encounter then K.session.bosses = K.session.bosses + 1 end
  -- (who is here: on its own, so that nothing it runs into can keep the fight from starting)
  local ok, n, packs, bosses = pcall(K.Watch.Sweep, true)
  if ok then cur.unnamed, cur.packs, cur.bosses = n, packs, bosses else K.Err("who is in the fight", n) end
  if K.Strip then K.Strip.Start() end
  -- (what each member has on them as it begins: a debuff from before the pull is not this fight's)
  if K.Auras and K.Auras.Begin then
    local good, err = pcall(K.Auras.Begin, cur)
    if not good then K.Err("the debuffs at the pull", err) end
  end
end

function F.Cast(rec)
  local list = F.cur and F.cur.casts or F.early.casts
  -- (out of a fight only the last moments are kept: what a pull may begin with)
  if not F.cur then while list[1] and rec.at - list[1].at > EARLY do table.remove(list, 1) end end
  list[#list + 1] = rec
end
function F.Hit(hit)
  local list = F.cur and F.cur.hits or F.early.hits
  if not F.cur and #list > 40 then table.remove(list, 1) end
  list[#list + 1] = hit
end
function F.Avoid(a)
  local cur = F.cur
  if cur and #cur.avoids < 4000 then cur.avoids[#cur.avoids + 1] = a end
end
-- a debuff an enemy put on the group (Auras.lua): { t, id, name, kind, src, dur, n, icon }, kept for after the fight.
-- One that is an ability of its own on the running timeline counts as that ability seen now, as a cast does
local sayNow -- (defined below, with the words of a warning)
function F.Aura(note)
  local cur = F.cur
  if not cur or #cur.auras >= 400 then return false end
  note.at = cur.start + note.t
  cur.auras[#cur.auras + 1] = note
  -- (a row of the fight so far, on the casts overlay)
  if K.Strip and K.Strip.Aura then K.Strip.Aura(note) end
  local now = K.Now() - cur.start
  local sent = K.Share and K.Share.For(F.Key()) or nil
  if sent then
    local a = K.Learn.AuraOf(sent, note)
    if a then
      cur.sentState = cur.sentState or K.Plan.NewState()
      sayNow(sent, K.Plan.Seen(sent, cur.sentState, a, note.t, now))
    end
  end
  local m = F.Known()
  local a = m and K.Learn.AuraOf(m, note)
  -- (a debuff of a line with a call: said the moment it lands, when it could not be said beforehand)
  if a then sayNow(m, K.Plan.Seen(m, cur.state, a, note.t, now)) end
  return true
end
-- swept: it was seen standing in the fight (Watch.Sweep), not casting
function F.Mob(info, swept)
  if F.cur then
    -- (a creature is told by several of its tokens: the health one of them read before the pull, from its name
    -- plate or as your target, is not lost when a boss frame that came up in the fight tells of it next)
    local was = F.cur.mobs[info.name]
    if was and was.hp and (not info.hp or (was.hpOwn and not info.hpOwn)) then info.hp, info.hpOwn = was.hp, was.hpOwn end
    F.cur.mobs[info.name] = info
    if not swept then F.cur.casters[info.name] = true end
  else
    -- (only what was told of that name in these last moments, which is all a pull takes from before it: a creature
    -- of its name met ten minutes ago is another creature, and its health is not this one's)
    local was = F.early.mobs[info.name]
    local now = K.Now()
    if was and now - was.at <= EARLY and was.info.hp and (not info.hp or (was.info.hpOwn and not info.hpOwn)) then
      info.hp, info.hpOwn = was.info.hp, was.info.hpOwn
    end
    F.early.mobs[info.name] = { info = info, at = now }
  end
end
-- "the one mob of the fight": the only creature in it, else the only one of them seen casting
local function oneOf(cur)
  local only, n = nil, 0
  for name in pairs(cur.mobs) do n = n + 1; only = name end
  if n == 1 then return only end
  only, n = nil, 0
  for name in pairs(cur.casters) do n = n + 1; only = name end
  return n == 1 and only or nil
end

-- the stored mob this pull is against, if it was met before: the boss, else the target
function F.Known()
  local cur = F.cur
  if not cur then return nil end
  local db = K.DB()
  if cur.encounter then return db.mobs["e:" .. cur.encounter.id] end
  local info = K.Watch.ident.target
  if info then return db.mobs["n:" .. info.name] end
  local only = oneOf(cur)
  return only and db.mobs["n:" .. only] or nil
end
-- how long a cast in progress should take: when every known cast of that kind by this mob has one length, that length
function F.Expect(rec)
  if rec.kind == "instant" or rec.part then return nil end -- (nor a cast whose start was not seen)
  local cur = F.cur
  local db = K.DB()
  local m = cur and cur.encounter and db.mobs["e:" .. cur.encounter.id] or (rec.src and db.mobs["n:" .. rec.src]) or nil
  if not m then return nil end
  local len
  for _, a in ipairs(m.abil) do
    if a.kind == rec.kind and a.len and a.len > 0 and (not rec.src or not a.src or a.src == rec.src) then
      if len and math.abs(len - a.len) > 0.3 then return nil end
      len = a.len
    end
  end
  return len
end
-- the key this pull's timeline is kept under: the boss's, else your target's (or the one mob of the fight)
function F.Key()
  local cur = F.cur
  if not cur then return nil end
  if cur.encounter then return "e:" .. cur.encounter.id end
  local info = K.Watch.ident.target
  if info then return "n:" .. info.name end
  local only = oneOf(cur)
  return only and ("n:" .. only) or nil
end
-- the timeline that runs this pull and its state, and whether it is one you were sent. One author, many followers:
--   nothing of your own for this mob: the one you were sent
--   both, and you follow (Options, on by default): the newer of the two, so a leader's new version replaces what you
--     had, and a timeline you changed after theirs came is yours again
--   both, and you do not follow: your own
function F.Running()
  local cur = F.cur
  if not cur then return nil end
  local m = F.Known()
  local e = K.Share and K.Share.Entry(F.Key()) or nil
  if e then
    local own = m ~= nil and K.Plan.Has(m)
    local mineNewer = own and (m.plan.edited or 0) > (e.when or 0)
    if not own or (K.Settings().follow ~= false and not mineNewer) then
      cur.sentState = cur.sentState or K.Plan.NewState()
      return e.m, cur.sentState, true
    end
  end
  if m then return m, cur.state, false end
  return nil
end
-- a cast ended (or an instant happened): the known abilities it can be were last seen now
-- a line's warning: on your screen (when it is for you) and, where the timeline says so and you chose it, as words
-- for the group's chat (returned, so lines due together can go as one). left: seconds until it comes, 0 = now
local function announce(m, it, left)
  local p = type(m.plan) == "table" and m.plan or nil
  if not p or not (p.warn or p.chat) then return nil end
  local name = (it.a and K.Learn.Name(it.a)) or (it.spell and C_Spell and K.Ask(C_Spell.GetSpellName, it.spell)) or nil
  local text = K.Plan.Text(it, name, left)
  -- (a line aimed at a role or a player warns only them; everyone sees it on the overlay)
  if p.warn and K.Plan.ForMe(it.aim, K.Me()) then K.Warn.Show(text) end
  -- (to chat only what you chose: lines with an action, or your own events, or all)
  local what = K.Settings().chatWhat
  local pass = what == "all" or (what == "mine" and it.ev ~= nil) or (what ~= "mine" and what ~= "all" and it.act ~= nil)
  if p.chat and pass then return (it.aim or it.mark) and K.Plan.Text(it, name, left, it.aim ~= nil, true) or text end
  return nil
end
-- (a line of the timeline that runs is seen and nothing was said for it beforehand: said now)
function sayNow(m, it)
  if not it or (F.cur and F.cur.replay) then return end
  if F.Running() ~= m then return end
  local said = announce(m, it, 0)
  -- (when it went to chat: a planned line the gap after it holds back is owed, F.Tick)
  if said and K.Warn.Say(said) and F.cur then F.cur.nowSaid = K.Warn.lastSay end
end
-- A cast or a channel begins. When it can only be one ability of the timeline that runs (the one such cast this mob
-- has; else the one the timeline expects about now), that line's call is said now, unless it was said beforehand: a
-- cast with no steady rhythm still gets its call, as it begins. (Which spell a cast is, the game hides: with several
-- casts it could be, nothing is said)
function F.Began(rec)
  local cur = F.cur
  if not cur or rec.kind == "instant" or rec.part then return end
  local m, state = F.Running()
  if not m or type(m.plan) ~= "table" then return end
  local t = rec.at - cur.start
  local function could(x)
    return x.kind == rec.kind and not (x.src and rec.src and x.src ~= rec.src)
      and not (rec.nointr ~= nil and x.nointr ~= nil and x.nointr ~= rec.nointr)
      and not (rec.id and x.id and rec.id ~= x.id)
  end
  local a, many
  for _, x in ipairs(m.abil) do
    if could(x) then
      if a then many = true end
      a = x
    end
  end
  if many then
    a = nil
    for _, it in ipairs(K.Plan.Next(m, state, t, 3)) do
      local x = it.a
      if x and could(x) then
        if a and a ~= x then a = nil break end
        a = x
      end
    end
  end
  if a then
    local it = K.Plan.Began(m, state, a, t)
    -- (which line was said for this cast: if it ends as another ability, that line's next use is not silenced)
    if it then rec.saidKey, rec.saidState, rec.saidA = it.key, state, a end
    sayNow(m, it)
  end
end
function F.Seen(rec)
  local cur, m = F.cur, F.Known()
  if not cur or rec.how == "lost" then return end
  rec.wasSeen = true
  local t = rec.at - cur.start
  -- (a timeline you were sent follows the boss on your own client: the cast is matched by its spell when readable,
  -- else by how it is cast, and that ability's next use counts from here)
  local sent = K.Share and K.Share.For(F.Key()) or nil
  if sent then
    cur.sentState = cur.sentState or K.Plan.NewState()
    local a = K.Share.Match(sent, rec)
    if a then sayNow(sent, K.Plan.Seen(sent, cur.sentState, a, t, K.Now() - cur.start)) end
    -- (a line of the timeline you were sent, said as this cast began, and the cast was another ability after all:
    -- that line has not been used)
    if rec.saidKey and rec.saidState == cur.sentState and a ~= rec.saidA then cur.sentState.fired[rec.saidKey] = nil end
  end
  if not m then rec.saidKey, rec.saidState, rec.saidA = nil, nil, nil return end
  local list = K.Learn.Match(m, K.Group.Live(rec))
  if #list == 0 and not rec.id then
    local a = K.Learn.Like(m, rec.kind, rec.kind == "instant" and 0 or rec.len, rec.src)
    -- (a cast cut short that several known casts could be: the one the timeline expected about now, if only one)
    if not a and rec.kind ~= "instant" and not rec.len then
      local many
      for _, it in ipairs(K.Plan.Next(m, cur.state, t, 3)) do
        local x = it.a
        if x and x.kind == rec.kind and x.nointr ~= true and not (x.src and rec.src and x.src ~= rec.src) then
          if a and a ~= x then many = true end
          a = x
        end
      end
      if many then a = nil end
    end
    list[1] = a
  end
  local was = rec.saidA
  for _, a in ipairs(list) do
    if a == was then was = nil end
    sayNow(m, K.Plan.Seen(m, cur.state, a, t, K.Now() - cur.start))
  end
  -- (a line said as this cast began, and the cast was another ability after all: that line has not been used)
  if was and rec.saidKey and rec.saidState == cur.state then cur.state.fired[rec.saidKey] = nil end
  rec.saidKey, rec.saidState, rec.saidA = nil, nil, nil
end

-- what the game shows without a cast bar, noted by itself for the Last pull view, and the start of a phase that
-- begins that way: the boss frames changing (a boss arriving, leaving or swapping), and enemies appearing (three or
-- more name plates over what was there a moment ago). Never in a pull's first three seconds
-- names: of the enemies that appeared, those the game named (each plate told once)
local function addNames(line, names)
  for _, name in ipairs(names or {}) do
    local who = line.who
    if not who then who = {}; line.who = who end
    -- (a handful of kinds of creature at most: a line is a note, not a roster)
    local kinds = 0
    for _ in pairs(who) do kinds = kinds + 1 end
    if who[name] or kinds < 6 then who[name] = (who[name] or 0) + 1 end
  end
end
function F.Signal(kind, n, names)
  local cur = F.cur
  if not cur then return end
  local t = K.Now() - cur.start
  if t < 3 then return end
  local was = cur.sig[kind]
  if was and t - was.t < 4 then
    if n and was.line then was.line[kind] = math.max(was.line[kind] == true and 0 or was.line[kind], n) end
    if was.line then
      addNames(was.line, names)
      if K.Strip and K.Strip.Moment then K.Strip.Moment(kind, was.line) end
    end
    return
  end
  local line = { t = t, [kind] = n or true }
  addNames(line, names)
  cur.sig[kind] = { t = t, line = line }
  if #cur.auto < 60 then cur.auto[#cur.auto + 1] = line end
  -- (a row of the fight so far, on the casts overlay)
  if K.Strip and K.Strip.Moment then K.Strip.Moment(kind, line) end
  local m, state = F.Running()
  if m then K.Plan.Signal(m, state, kind, t) end
end
-- enemy name plates, counted always (Watch tells of each that comes and goes): in a fight, a count three or more over
-- the most seen between eight and two seconds ago is enemies arriving. A camera turned away and back brings plates
-- back without passing that mark; a long look away may, which is why this is a note first and a trigger by choice
F.plates, F.plateN, F.plateLog = {}, 0, {}
function F.Plate(unit, on)
  if on and not F.plates[unit] then F.plates[unit] = true; F.plateN = F.plateN + 1
  elseif not on and F.plates[unit] then F.plates[unit] = nil; F.plateN = F.plateN - 1
  else return end
  local cur = F.cur
  if not cur then
    for i = #F.plateLog, 1, -1 do F.plateLog[i] = nil end
    return
  end
  local now = K.Now()
  local log = F.plateLog
  -- (who it is, where the game says: Watch named the plate as it came)
  local info = on and K.Watch.ident[unit] or nil
  log[#log + 1] = { t = now, n = F.plateN, name = info and info.name or nil }
  while log[1] and now - log[1].t > 8 do table.remove(log, 1) end
  if not on then return end
  local base
  for _, e in ipairs(log) do if now - e.t >= 2 and (not base or e.n > base) then base = e.n end end
  -- (nothing older than two seconds: what was there as the window opened)
  if not base then base = log[1].n - 1 end
  if F.plateN - base >= 3 then
    -- (the names of those that came in these two seconds, each told once)
    local names
    for _, e in ipairs(log) do
      if e.name and not e.told and now - e.t < 2 then e.told = true; names = names or {}; names[#names + 1] = e.name end
    end
    F.Signal("adds", F.plateN - base, names)
  end
end
-- a mark at this moment of the fight (a key, or /ccombat mark [name]): after the pull it waits on the Last pull view
-- to become an event. For what has no cast bar: adds arriving, the boss moving
function F.Mark(name)
  local cur = F.cur
  if not cur then K.Say("A mark is for a fight: nothing to mark now.") return false end
  if #cur.marks >= 40 then return false end
  local t = K.Now() - cur.start
  cur.marks[#cur.marks + 1] = { t = t, name = type(name) == "string" and name ~= "" and name:sub(1, 40) or nil }
  K.Say("Marked " .. K.Clock(t) .. (name and name ~= "" and (": " .. name) or "") .. ".")
  return true
end
-- who of your group has died, and when: looked at twice a second (a member's name is plain; health is not)
local function deaths(cur, t)
  if #cur.deaths >= 60 or not K.InGroup() then return end
  local raid = K.InRaid()
  for i = 1, raid and 40 or 5 do
    local unit = raid and ("raid" .. i) or (i == 5 and "player" or ("party" .. i))
    if not (UnitExists and K.Ask(UnitExists, unit)) then
      if raid then break end
    else
      local dead = K.Ask(UnitIsDeadOrGhost, unit) == true
      if dead and not cur.dead[unit] then
        local name = K.Ask(UnitName, unit)
        local who = K.Ask(UnitGUID, unit)
        cur.deaths[#cur.deaths + 1] = { t = t, name = type(name) == "string" and name or "Someone", who = type(who) == "string" and who or unit }
        if K.Strip and K.Strip.Moment then K.Strip.Moment("dead", cur.deaths[#cur.deaths]) end
      end
      cur.dead[unit] = dead or nil
    end
  end
end

----------------------------------------------------------------------------
-- the timeline's clock: ten times a second in a fight: phases that begin, and what is due
-- (a warning on your screen; your group's chat when that timeline says so)
----------------------------------------------------------------------------
local function phaseBegan(m, ph)
  local p = K.Plan.Get(m)
  local cur = F.cur
  -- (a phase of your own timeline cuts this pull for learning; one of a timeline you were sent does not)
  if cur then
    cur.began[#cur.began + 1] = { t = cur.state.phaseAt[ph.id] or (K.Now() - cur.start), name = ph.name, id = (not m.shared) and ph.id or nil }
    if not m.shared then cur.planKey = m.key end
  end
  if p.warn then K.Warn.Show(ph.name) end
  if p.chat then K.Warn.Say(ph.name) end
  if K.Strip then K.Strip.Phase(ph.name) end
end
function F.Tick()
  local cur = F.cur
  if not cur then return end
  local t = K.Now() - cur.start
  if t - (cur.deathAt or -1) >= 0.5 then cur.deathAt = t; deaths(cur, t) end
  -- (once a second: who else is in this fight by now)
  if t - (cur.sweepAt or -1) >= 1 then
    cur.sweepAt = t
    local ok, n, packs, bosses = pcall(K.Watch.Sweep)
    if ok then cur.unnamed, cur.packs, cur.bosses = n, packs, math.max(cur.bosses or 0, bosses or 0)
    else K.Err("who is in the fight", n) end
    -- (of these looks, in how many an enemy of the fight was in view through some token: a fight watched, or not)
    cur.looks = (cur.looks or 0) + 1
    if ok and K.Watch.inView then cur.inView = (cur.inView or 0) + 1 end
    F.Overdue()
    if not F.cur then return end
  end
  local m, state = F.Running()
  if not m then return end
  local began = K.Plan.Tick(m, state, t)
  if began then for _, ph in ipairs(began) do phaseBegan(m, ph) end end
  local p = type(m.plan) == "table" and m.plan or nil
  -- (no timeline of your own and warnings never asked for: nothing is due)
  if not p or not (p.warn or p.chat) then return end
  -- (lines due together are one line of chat)
  local toChat, held
  for _, it in ipairs(K.Plan.Due(m, state, t)) do
    local said = announce(m, it, it.eta - t)
    if said then
      toChat = toChat and (toChat .. " / " .. said) or said
      held = held or {}
      held[#held + 1] = it
    end
  end
  if toChat then
    local sent, why = K.Warn.Say(toChat)
    -- (held back for the gap after a line said the moment it was seen: owed, and said once the gap is over. Two
    -- planned lines inside the gap are as before: the later one is left out)
    if not sent and why == "gap" and cur.nowSaid == K.Warn.lastSay then
      cur.owed = cur.owed or {}
      for _, it in ipairs(held) do it.heldAt = t; cur.owed[#cur.owed + 1] = it end
    end
  elseif cur.owed and K.Warn.Free() then
    local owed
    for _, it in ipairs(cur.owed) do
      -- (only what is still ahead: a line whose moment has passed, or whose ability came while it was held, is not
      -- said late)
      if it.eta - t >= 1 and not (it.a and state.last[it.a] and state.last[it.a] >= it.heldAt) then
        local name = (it.a and K.Learn.Name(it.a)) or (it.spell and C_Spell and K.Ask(C_Spell.GetSpellName, it.spell)) or nil
        local said = K.Plan.Text(it, name, it.eta - t, it.aim ~= nil, true)
        owed = owed and (owed .. " / " .. said) or said
      end
    end
    cur.owed = nil
    if owed then K.Warn.Say(owed) end
  end
end
-- /ccombat phase: the next phase that begins by hand
function F.NextPhase()
  local cur = F.cur
  local m, state = F.Running()
  if not cur or not m then return false end
  local ph = K.Plan.NextManual(m, state, K.Now() - cur.start)
  if ph then
    K.Plan.Tick(m, state, K.Now() - cur.start)
    phaseBegan(m, ph)
  end
  return ph ~= nil
end

local function finish(done, meter)
  -- (names the game would not give in the fight, asked once more now that it is over)
  local named, left = pcall(K.Watch.NameLate, done.casts, done.mobs)
  if named and type(left) == "number" then done.unnamed = left end
  -- (a plate that left the view and came back was counted each time: no more creatures than were there at once)
  if done.most then done.unnamed = math.min(done.unnamed or 0, done.most) end
  -- (nobody was certainly in this fight: those the game gave no clear answer about are, then)
  if next(done.mobs) == nil and not done.encounter then
    for name, info in pairs(K.Watch.maybe) do done.mobs[name] = info end
  end
  local rel = { casts = {}, hits = {}, mobs = done.mobs, encounter = done.encounter, dur = done.dur,
                zone = done.zone, sub = done.sub, biomes = done.biomes, when = done.when, unnamed = done.unnamed,
                kill = done.kill or nil }
  -- (of the creatures this fight named, for how many the game gave a full health: the session's count)
  for _, info in pairs(done.mobs) do
    if info.hp then K.session.hpPlain = K.session.hpPlain + 1 else K.session.hpHidden = K.session.hpHidden + 1 end
  end
  -- (who the group damaged and how much, by the game's meter: read now, with the rest of what it tells)
  do
    local ok, foes = pcall(K.Meter.Enemies)
    if ok and type(foes) == "table" and foes.ok then rel.foes = foes.list
    elseif not ok then K.Err("reading who was fought", foes) end
  end
  for _, a in ipairs(done.avoids) do a.t = math.max(0, a.at - done.start) end
  rel.avoids = done.avoids
  for _, c in ipairs(done.casts) do
    c.t = math.max(0, c.at - done.start)
    c.tEnd = c.atEnd and math.max(0, c.atEnd - done.start) or nil
    rel.casts[#rel.casts + 1] = c
  end
  for _, h in ipairs(done.hits) do
    h.t = math.max(0, h.at - done.start)
    rel.hits[#rel.hits + 1] = h
  end
  for _, x in ipairs(done.auras or {}) do x.t = math.max(0, x.at - done.start) end
  rel.auras = done.auras
  -- (where your own timeline's phases began this pull: each stretch is learned on its own)
  rel.cuts = {}
  for _, b in ipairs(done.began) do if b.id then rel.cuts[#rel.cuts + 1] = { t = b.t, id = b.id } end end
  table.sort(rel.cuts, function(x, y) return x.t < y.t end)
  rel.cutsKey = (done.encounter and ("e:" .. done.encounter.id)) or done.planKey
  local groups = K.Group.Build(rel)
  local hasHits = #rel.hits > 0
  local spells = meter and meter.ok and meter.spells or {}
  local left = K.Join.Run(groups, spells, hasHits, rel.auras)
  -- (whose swing was it: by who was hit, checked against the meter. What a cast took as its own outcome, a resist, a
  -- miss beside it, is no swing)
  local avoids = {}
  for _, a in ipairs(done.avoids) do if not a.used then avoids[#avoids + 1] = a end end
  local meterMelee = false
  for _, s in ipairs(spells) do if s.melee then meterMelee = true break end end
  if hasHits and meterMelee then
    rel.melee = K.Melee.Split(groups.swings, avoids, spells)
  elseif hasHits and #spells == 0 and #groups.swings > 0 then
    -- (the game's meter said nothing at all: where it listed spells and no melee among them, nobody swung, and the
    -- physical hits are those spells'. With one creature in the whole fight every swing is its own; with several the
    -- swings cannot be told apart and are kept as theirs together)
    local one, n = nil, done.unnamed or 0
    for name in pairs(done.mobs) do n = n + 1; one = name end
    -- (two boss frames are never one creature: there were at least as many creatures as frames up at once)
    n = math.max(n, done.bosses or 0)
    if n == 1 and one then
      rel.melee, rel.meleeOwn = K.Melee.Lone(groups.swings, avoids, one), true
    else
      -- (how many creatures that is: each further plate of one name is one more)
      if type(done.packs) == "table" then for _, k in pairs(done.packs) do n = n + k - 1 end end
      local sh = { n = 0, sum = 0, mobs = n }
      for _, h in ipairs(groups.swings) do
        sh.n, sh.sum = sh.n + 1, sh.sum + h.amount
        if not sh.min or h.amount < sh.min then sh.min = h.amount end
        if not sh.max or h.amount > sh.max then sh.max = h.amount end
      end
      rel.meleeShared = sh
    end
  end
  -- (several creatures of one name fought at one time: to the meter, and to a fight of one name, they are one source,
  -- so the gaps between "its" swings on a member are no one creature's swing time. The hits themselves are that
  -- name's own; the swing time waits for a fight with one of them)
  for name, d in pairs(rel.melee or {}) do
    if type(done.packs) == "table" and (done.packs[name] or 1) > 1 then d.gaps = {} end
  end
  local res = K.Learn.Fight(K.DB(), rel, groups, left, spells)
  -- what follows the learning, each step on its own: one that fails is noted and the rest still run
  local function step(what, fn)
    local ok, err = pcall(fn)
    if not ok then K.Err("after the fight: " .. what, err) end
  end
  -- (the debuffs the enemies put on you: onto the cast that put each there, or an ability of their own, whose lines
  -- join the casts' below)
  step("debuffs", function() K.Learn.Auras(K.DB(), rel, groups, res) end)
  F.last = { fight = rel, groups = groups, left = left, res = res, meter = meter, hasHits = hasHits }
  -- (what the game showed for each cast the meter gave no name: drawn in place of "2.5 s cast" for this session.
  -- An entry can be several spells cast the same way, and two secret names cannot be compared: the name an entry was
  -- first given this session stays, so a row does not change its name from pull to pull. Casts that never ran their
  -- length are filed with their caster's one sized cast whatever spell they were: they name only an entry that has no
  -- length either, and give way to a name from casts that did run)
  local mobs = K.DB().mobs
  for _, g in ipairs(groups) do
    local look = g.sample and K.Watch.look[g.sample]
    local m = g.mobKey and mobs[g.mobKey]
    if look and g.abilK and m and not g.id then
      local t = K.looks[g.mobKey]
      if not t then t = {}; K.looks[g.mobKey] = t end
      local was = t[g.abilK]
      if g.len then
        if not was or was.loose then t[g.abilK] = { name = look.name, tex = look.tex, id = look.id } end
      elseif not was then
        local sized = false
        for _, a in ipairs(m.abil) do if a.k == g.abilK and a.len then sized = true end end
        if not sized then t[g.abilK] = { name = look.name, tex = look.tex, id = look.id, loose = true } end
      end
    end
  end
  -- (the game's meter told nothing of a fight that had hits: said once a session, with what to do about it)
  if hasHits and res and #spells == 0 and not (meter and meter.secret) and not F.toldMeter then
    F.toldMeter = true
    local st = K.Meter.State()
    -- (a meter the game will not let you use cannot be turned on from here: its own reason is said, last, as
    -- /ccombat meter says it; a client with no meter at all is told nothing of one)
    if st.unavailable then
      K.Say("The game's damage meter is not available here, so spells go unnamed" .. (type(st.unavailable) == "string" and (": " .. st.unavailable) or "."))
    elseif not st.missing then
      K.Say(st.on == false and "The game's damage meter is off, so spells go unnamed and whose melee was whose is not known. /ccombat meter turns it on (or the game's Options, Advanced)."
        or "The game's damage meter told nothing of that fight, so its spells go unnamed. /ccombat diag says more.")
    end
  end
  -- (a boss fight in which no cast of an enemy was seen, with enemy name plates off: the game tells an addon of an
  -- enemy's casts only through your target, your focus, boss frames and name plates, so a healer who targets the
  -- group sees none and the overlay stays empty. Said once a session, with what to do about it)
  -- (a boss that was in view through the fight, as your target, on a boss frame or a name plate, and only swings,
  -- cast nothing: no fault. One glimpsed as the pull began and not since was not watched: in view in fewer than a
  -- third of the fight's once-a-second looks)
  if done.encounter and #rel.casts == 0 and (done.dur or 0) >= 15 and not F.toldBlind
     and (done.inView or 0) * 3 < (done.looks or 0) then
    local get = (C_CVar and C_CVar.GetCVar) or GetCVar
    local v = type(get) == "function" and K.Ask(get, "nameplateShowEnemies") or nil
    if v == "0" or v == 0 then
      F.toldBlind = true
      K.session.blind = K.session.blind + 1
      K.Say("No enemy cast was seen in that fight. The game shows an addon an enemy's casts only through your target, your focus, boss frames and enemy name plates, and your name plates are off: turn them on (V by default) and the overlay shows the fight as it happens.")
    end
  end
  -- what happened this pull, in order, kept with the boss (or the one elite or rare fought): each cast at its time,
  -- your marks, the phases that began, who died. For going over a wipe; the Last pull view
  local key = done.encounter and ("e:" .. done.encounter.id) or (res and res.one) or nil
  local m = key and K.DB().mobs[key] or nil
  if m and (m.boss or m.class == "elite" or m.class == "rareelite" or m.class == "rare" or m.class == "worldboss" or K.Plan.Has(m)) then
    local lines = {}
    -- (what the game itself showed for each cast it gave no spell for, by the cast's group and time: each line below
    -- is one cast and keeps its own, K.lineLook, so the pull reads as it was shown, a heal as that heal, with the
    -- game's tooltip for it. Kept for the session beside the line, never in it)
    local shown = {}
    for _, c in ipairs(rel.casts) do
      local look = c.group and not c.group.id and K.Watch.look[c] or nil
      if look and c.t then
        local of = shown[c.group]
        if not of then of = {}; shown[c.group] = of end
        of[c.t] = of[c.t] or look
      end
    end
    for _, g in ipairs(groups) do
      if g.abilK and g.kind ~= "melee" and g.kind ~= "nocast" then
        local last
        local of = shown[g]
        for _, t in ipairs(g.times) do
          -- (a crowd casting the same thing within a second and a half is one line with a count)
          if last and t - last.t <= 1.5 then last.n = last.n + 1
          else
            last = { t = t, k = g.abilK, n = 1 }; lines[#lines + 1] = last
            if of and of[t] then K.lineLook[last] = of[t] end
          end
        end
      end
    end
    -- (the debuffs: on whom each landed and how many times over, on the line of what put it there. Where the cast
    -- itself is known (ct, when it began), its line: the one at that time, or the crowd's line it was counted into.
    -- Else the latest line of that ability that began before the debuff, no longer ago than its cast lasts; a cast
    -- that takes time cannot have begun after what it left)
    if res and res.marks and #res.marks > 0 then
      local byK, lens = {}, {}
      for _, l in ipairs(lines) do
        local list = byK[l.k]
        if not list then list = {}; byK[l.k] = list end
        list[#list + 1] = l
      end
      for _, a in ipairs(m.abil) do lens[a.k] = (a.kind == "cast" or a.kind == "channel") and (a.len or 0) or 0 end
      for _, x in ipairs(res.marks) do
        local best
        if x.mk == key then
          local len = lens[x.k] or 0
          for _, l in ipairs(byK[x.k] or {}) do
            local fits
            if x.ct then fits = l.t <= x.ct + 0.01 and x.ct - l.t <= 1.5
            else fits = l.t <= x.t + (len > 0 and 0.05 or 0.5) and x.t - l.t <= len + 1.6 end
            if fits and (not best or l.t > best.t) then best = l end
          end
        end
        if best and not best.who and not best.on then
          best.who, best.role, best.st, best.on, best.deb = x.who, x.role, x.st, (x.n or 1) > 1 and x.n or nil, x.deb
          best.roles = x.roles
        end
      end
    end
    for _, x in ipairs(done.marks) do lines[#lines + 1] = { t = x.t, mark = x.name or "Mark" } end
    for _, x in ipairs(done.began) do lines[#lines + 1] = { t = x.t, phase = x.name, id = x.id } end
    -- (who died, and the hit that did it: the last one they took in the three seconds before)
    for _, x in ipairs(done.deaths) do
      local last
      for _, h in ipairs(rel.hits) do
        if h.who == x.who and h.t <= x.t + 0.6 and h.t >= x.t - 3 and (not last or h.t >= last.t) then last = h end
      end
      lines[#lines + 1] = { t = x.t, dead = x.name, amount = last and last.amount or nil, school = last and last.school or nil }
    end
    -- (damage on much of the group with no cast bar to explain it: a ground effect, an aura, a caster nobody had in
    -- view. A run of them a few seconds apart is one line)
    local members = {}
    local size = 0
    for _, h in ipairs(rel.hits) do if not members[h.who] then members[h.who] = true; size = size + 1 end end
    local need = math.max(3, math.ceil(size * 0.3))
    local run = {}
    for _, w in ipairs(groups.stray or {}) do
      if w.n >= need then
        local r = run[w.school]
        if r and w.t - r.last <= 3.5 then
          r.line.times, r.line.over, r.last = r.line.times + 1, w.t - r.line.t, w.t
          r.line.wide = math.max(r.line.wide, w.n)
          r.sum, r.hits = r.sum + w.sum, r.hits + w.n
          r.line.avg = r.sum / r.hits
        else
          local line = { t = w.t, wide = w.n, school = w.school, avg = w.sum / w.n, times = 1, over = 0 }
          run[w.school] = { line = line, last = w.t, sum = w.sum, hits = w.n }
          lines[#lines + 1] = line
        end
      end
    end
    for _, x in ipairs(done.auto) do lines[#lines + 1] = x end
    table.sort(lines, function(a, b) return a.t < b.t end)
    -- (over its cap the list thins what there is most of, debuffs first, never the fight's end: Runs.Fit. The
    -- abilities thinned are named, so learning the pull again leaves their timing alone)
    local kinds, thin = {}, nil
    for _, a in ipairs(m.abil) do kinds[a.k] = a.kind end
    if K.Runs then lines, thin = K.Runs.Fit(lines, 250, function(l) return kinds[l.k] == "aura" end) end
    while #lines > 250 do table.remove(lines) end
    m.lastPull = { when = done.when, dur = done.dur, kill = done.kill, lines = lines, thin = thin }
    -- (what the boss took this pull, by the game's meter, and its health as read before this very pull: two things
    -- measured, kept side by side. A health read on another evening is another difficulty's as likely, and is not
    -- kept past its pull)
    if m.boss then
      for _, f in ipairs(rel.foes or {}) do if f.name == m.name then m.lastPull.took = f.total end end
      -- (the boss's own: as read of your target or your focus. A name plate's may be another creature of its name)
      local info = rel.mobs and rel.mobs[m.name]
      if info and info.hp and info.hpOwn then m.lastPull.hp = info.hp end
    end
    -- (the mob's recording: this pull is it when there is none yet; a longer one adds what lies past its end)
    K.Learn.Record(m, m.lastPull)
    -- (a recording from an earlier session, or the older part of one, has no looks of its own. Its line takes that
    -- of this pull's cast of the same entry at the same moment of the fight, no more than three seconds apart (the
    -- measure by which a boss is said to keep to its script), and only where neither can be mistaken: no other cast
    -- of that entry this pull, and no other recorded line of it, lies within twice that distance and a second.
    -- An entry may be two spells cast in turn a few seconds apart: a use missed tonight must not hand every later
    -- line its neighbour's name. A line no cast of this session stands for so keeps none of its own)
    local rec = type(m.rec) == "table" and type(m.rec.lines) == "table" and m.rec or nil
    if rec and next(shown) ~= nil then
      local mine, theirs
      local function byEntry(list)
        local out = {}
        for _, x in ipairs(list) do
          if x.k then local t = out[x.k]; if not t then t = {}; out[x.k] = t end; t[#t + 1] = x end
        end
        return out
      end
      for _, l in ipairs(rec.lines) do
        if l.k and not K.lineLook[l] then
          if not mine then mine, theirs = byEntry(lines), byEntry(rec.lines) end
          local best, d, second
          for _, x in ipairs(mine[l.k] or {}) do
            local dx = math.abs(x.t - l.t)
            if not d or dx < d then second = d; best, d = x, dx
            elseif not second or dx < second then second = dx end
          end
          if best and d <= 3 and (not second or second > 2 * d + 1) then
            local clear = true
            for _, y in ipairs(theirs[l.k]) do
              if y ~= l and math.abs(y.t - best.t) <= 2 * d + 1 then clear = false break end
            end
            local look = clear and K.lineLook[best] or nil
            -- (a likeness all the same: the recorded cast was another evening's, and a use not seen on either
            -- evening would make these two different spells. Marked, K.lineNear, and shown as "this session's")
            if look then K.lineLook[l] = look; K.lineNear[l] = true end
          end
        end
      end
    end
  end
  -- (a boss pull, in a group: what your game saw goes to the leaders, if you chose that)
  step("pooling", function()
    if done.encounter and K.Pool then K.Pool.After("e:" .. done.encounter.id, groups, done.auto) end
    -- (what members sent of this pull before your own game had gone over it)
    if K.Pool and K.Pool.early then
      local early = K.Pool.early
      K.Pool.early = nil
      for _, x in ipairs(early) do K.Pool.Receive(x[1], x[2]) end
    end
  end)
  -- (a leader who sends by itself: the timers this fight taught go out with the next send)
  step("sending", function() if m and K.Share and K.Plan.Has(m) then K.Share.Changed(m) end end)
  -- (the pull log: in a dungeon or raid this fight is the run's next pull)
  step("the pull log", function() if K.Runs then K.Runs.Add(done, groups, res) end end)
  step("the diag", function() if K.Diag then K.Diag.Save(F.last) end end)
  step("the overlay", function() if K.Strip then K.Strip.Done(F.last) end end)
  step("the window", function()
    if K.Window then
      local open = K.Window.frame and K.Window.frame:IsShown()
      K.Window.Refresh((not open) and res and res.keys[1] or nil)
    end
  end)
  if res and res.keys[1] and K.Settings().say and (res.new > 0 or done.encounter) then
    local m1 = K.DB().mobs[res.keys[1]]
    if m1 then
      K.Say(("%s: %d %s, %d new. /ccombat"):format(m1.name, #m1.abil, #m1.abil == 1 and "ability" or "abilities", res.new))
    end
  end
  -- (the raw records are done with: thousands of small tables in a long pull, let go now and not at the next fight)
  F.last.groups, rel.casts, rel.hits, done.casts, done.hits, rel.auras, done.auras = nil, nil, nil, nil, nil, nil, nil
end

-- the meter is secret for a moment after a fight: asked up to five times, a second apart; a new pull ends the wait
function F.Finish(now)
  local p = F.pending
  if not p then return end
  -- (nothing here may throw: a fight that cannot be finished would otherwise wait for ever and keep the next one from
  -- starting. What fails is noted; what was seen is still kept)
  local ok, meter = pcall(K.Meter.Read)
  if not ok or type(meter) ~= "table" then
    K.Err("reading the game's meter", meter)
    meter = { ok = false, why = "error", spells = {} }
  end
  p.tries = p.tries + 1
  if meter.secret and not now and p.tries < 5 then
    K.After(1, function() if F.pending == p then F.Finish() end end, "after the fight")
    return
  end
  F.pending = nil
  local done = p.done
  local good, err = pcall(finish, done, meter)
  if not good then
    K.Err("after the fight", err)
    -- (who was there is kept at least)
    pcall(function()
      K.Learn.Fight(K.DB(), { mobs = done.mobs, encounter = done.encounter, dur = done.dur, zone = done.zone, sub = done.sub,
                              biomes = done.biomes, when = done.when, unnamed = done.unnamed }, {}, {}, {})
    end)
    if K.Strip then pcall(K.Strip.Done, nil) end
    if K.Window then pcall(K.Window.Refresh) end
  end
end

local function stop()
  local cur = F.cur
  if not cur then return end
  -- (a look at a member's debuffs that was put off a moment: taken now, while the fight is still here)
  if K.Auras and K.Auras.Flush then pcall(K.Auras.Flush, cur) end
  F.cur = nil
  if K.Strip then K.Strip.Refresh() end
  K.Watch.Flush()
  pcall(K.Watch.NameLate, cur.casts, cur.mobs)
  cur.dur = K.Now() - cur.start
  cur.when = K.Time()
  cur.zone, cur.sub, cur.biomes = place()
  if #cur.casts == 0 and #cur.hits == 0 and #cur.auras == 0 then
    if K.Strip then K.Strip.Done(nil) end
    return
  end
  F.pending = { done = cur, tries = 0 }
  K.After(0.7, function() if F.pending and F.pending.done == cur then F.Finish() end end, "after the fight")
end

-- a boss fight the game never ended (it happens: on the owner's client 4 of 579 encounter starts had no end; the
-- group leaves, the boss resets out of sight): you are out of combat, no boss frame is left, and you are alive or
-- alone. After ten seconds of that the fight is over. Looked at once a second from the clock
function F.Overdue()
  local cur = F.cur
  if not (cur and cur.encounter) then return end
  local fighting = (InCombatLockdown and InCombatLockdown()) or K.Ask(UnitAffectingCombat, "player") == true
  local deadInGroup = K.Ask(UnitIsDeadOrGhost, "player") == true and K.InGroup()
  local boss = false
  for i = 1, 5 do if K.Ask(UnitExists, "boss" .. i) == true then boss = true end end
  if fighting or deadInGroup or boss then cur.idleAt = nil return end
  local now = K.Now()
  cur.idleAt = cur.idleAt or now
  if now - cur.idleAt >= 10 then
    cur.unended = true
    stop()
  end
end

function F:Init()
  local ticker, acc = CreateFrame("Frame"), 0
  ticker:SetScript("OnUpdate", K.Safe(function(_, dt)
    if not F.cur then return end
    acc = acc + (dt or 0)
    if acc < 0.1 then return end
    acc = 0
    F.Tick()
  end, "the timeline's clock"))
  K.On("INSTANCE_ENCOUNTER_ENGAGE_UNIT", function() F.Signal("frames") end, "the boss frames")
  K.On("PLAYER_REGEN_DISABLED", function() start(nil) end)
  K.On("ENCOUNTER_START", function(_, id, name)
    id, name = K.Plain(id), K.Plain(name)
    if type(id) == "number" then start({ id = id, name = type(name) == "string" and name or ("Encounter " .. id) }) end
  end)
  K.On("ENCOUNTER_END", function(_, _, _, _, _, success)
    success = K.Plain(success)
    if F.cur then F.cur.kill = success == 1 or success == true end
    stop()
  end)
  -- (a dead player leaves combat while the boss lives: an encounter ends with ENCOUNTER_END, not with this)
  K.On("PLAYER_REGEN_ENABLED", function()
    if F.cur and not F.cur.encounter then stop() end
  end)
end
