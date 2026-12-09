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
      if K.Strip then K.Strip.Recheck() end
    end
    return
  end
  if F.pending then F.Finish(true) end
  local now = K.Now()
  cur = { start = now, casts = {}, hits = {}, mobs = {}, encounter = encounter, state = K.Plan.NewState() }
  local e = F.early
  for _, c in ipairs(e.casts) do if now - c.at <= EARLY then cur.casts[#cur.casts + 1] = c; cur.start = math.min(cur.start, c.at) end end
  for _, h in ipairs(e.hits) do if now - h.at <= EARLY then cur.hits[#cur.hits + 1] = h end end
  for name, m in pairs(e.mobs) do if now - m.at <= EARLY then cur.mobs[name] = m.info end end
  F.early = { casts = {}, hits = {}, mobs = {} }
  F.cur = cur
  if K.Strip then K.Strip.Start() end
end

function F.Cast(rec)
  local list = F.cur and F.cur.casts or F.early.casts
  list[#list + 1] = rec
end
function F.Hit(hit)
  local list = F.cur and F.cur.hits or F.early.hits
  if not F.cur and #list > 40 then table.remove(list, 1) end
  list[#list + 1] = hit
end
function F.Mob(info)
  if F.cur then F.cur.mobs[info.name] = info
  else F.early.mobs[info.name] = { info = info, at = K.Now() } end
end

-- the stored mob this pull is against, if it was met before: the boss, else the target
function F.Known()
  local cur = F.cur
  if not cur then return nil end
  local db = K.DB()
  if cur.encounter then return db.mobs["e:" .. cur.encounter.id] end
  local info = K.Watch.ident.target
  if info then return db.mobs["n:" .. info.name] end
  local only
  for name in pairs(cur.mobs) do
    if only then return nil end
    only = name
  end
  return only and db.mobs["n:" .. only] or nil
end
-- how long a cast in progress should take: when every known cast of that kind by this mob has one length, that length
function F.Expect(rec)
  if rec.kind == "instant" then return nil end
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
-- a cast ended (or an instant happened): the known abilities it can be were last seen now
function F.Seen(rec)
  local cur, m = F.cur, F.Known()
  if not cur or not m or rec.how == "lost" then return end
  for _, a in ipairs(K.Learn.Match(m, K.Group.Live(rec))) do K.Plan.Seen(m, cur.state, a, rec.at - cur.start) end
end

----------------------------------------------------------------------------
-- the timeline's clock: four times a second in a fight against a mob met before: phases that begin, and what is due
-- (a warning on your screen; your group's chat when that timeline says so)
----------------------------------------------------------------------------
local function phaseBegan(m, ph)
  local p = K.Plan.Get(m)
  if p.warn then K.Warn.Show(ph.name) end
  if p.chat then K.Warn.Say(ph.name) end
  if K.Strip then K.Strip.Phase(ph.name) end
end
function F.Tick()
  local cur = F.cur
  if not cur then return end
  local m = F.Known()
  if not m then return end
  local t = K.Now() - cur.start
  local began = K.Plan.Tick(m, cur.state, t)
  if began then for _, ph in ipairs(began) do phaseBegan(m, ph) end end
  local p = type(m.plan) == "table" and m.plan or nil
  -- (no timeline of your own and warnings never asked for: nothing is due)
  if not p or not (p.warn or p.chat) then return end
  for _, it in ipairs(K.Plan.Due(m, cur.state, t)) do
    local name = it.a and K.Learn.Name(it.a) or nil
    local text = K.Plan.Text(it, name, it.eta - t)
    if p.warn then K.Warn.Show(text) end
    if p.chat then K.Warn.Say(text) end
  end
end
-- /ccombat phase: the next phase that begins by hand
function F.NextPhase()
  local cur, m = F.cur, F.Known()
  if not cur or not m then return false end
  local ph = K.Plan.NextManual(m, cur.state, K.Now() - cur.start)
  if ph then
    K.Plan.Tick(m, cur.state, K.Now() - cur.start)
    phaseBegan(m, ph)
  end
  return ph ~= nil
end

local function finish(done, meter)
  local rel = { casts = {}, hits = {}, mobs = done.mobs, encounter = done.encounter, dur = done.dur,
                zone = done.zone, sub = done.sub, biomes = done.biomes, when = done.when }
  for _, c in ipairs(done.casts) do
    c.t = math.max(0, c.at - done.start)
    c.tEnd = c.atEnd and math.max(0, c.atEnd - done.start) or nil
    rel.casts[#rel.casts + 1] = c
  end
  for _, h in ipairs(done.hits) do
    h.t = math.max(0, h.at - done.start)
    rel.hits[#rel.hits + 1] = h
  end
  local groups = K.Group.Build(rel)
  local hasHits = #rel.hits > 0
  local spells = meter and meter.ok and meter.spells or {}
  local left = K.Join.Run(groups, spells, hasHits)
  local res = K.Learn.Fight(K.DB(), rel, groups, left, spells)
  F.last = { fight = rel, groups = groups, left = left, res = res, meter = meter, hasHits = hasHits }
  if K.Diag then K.Diag.Save(F.last) end
  if K.Strip then K.Strip.Done(F.last) end
  if K.Window then K.Window.Refresh(res and res.keys[1]) end
  if res and K.Settings().say and (res.new > 0 or done.encounter) then
    local m = K.DB().mobs[res.keys[1]]
    if m then
      K.Say(("%s: %d %s, %d new. /ccombat"):format(m.name, #m.abil, #m.abil == 1 and "ability" or "abilities", res.new))
    end
  end
end

-- the meter is secret for a moment after a fight: asked up to five times, a second apart; a new pull ends the wait
function F.Finish(now)
  local p = F.pending
  if not p then return end
  local meter = K.Meter.Read()
  p.tries = p.tries + 1
  if meter.secret and not now and p.tries < 5 then
    K.After(1, function() if F.pending == p then F.Finish() end end, "after the fight")
    return
  end
  F.pending = nil
  finish(p.done, meter)
end

local function stop()
  local cur = F.cur
  if not cur then return end
  F.cur = nil
  K.Watch.Flush()
  cur.dur = K.Now() - cur.start
  cur.when = type(time) == "function" and time() or 0
  cur.zone, cur.sub, cur.biomes = place()
  if #cur.casts == 0 and #cur.hits == 0 then
    if K.Strip then K.Strip.Done(nil) end
    return
  end
  F.pending = { done = cur, tries = 0 }
  K.After(0.7, function() if F.pending and F.pending.done == cur then F.Finish() end end, "after the fight")
end

function F:Init()
  local ticker, acc = CreateFrame("Frame"), 0
  ticker:SetScript("OnUpdate", K.Safe(function(_, dt)
    if not F.cur then return end
    acc = acc + (dt or 0)
    if acc < 0.25 then return end
    acc = 0
    F.Tick()
  end, "the timeline's clock"))
  K.On("PLAYER_REGEN_DISABLED", function() start(nil) end)
  K.On("ENCOUNTER_START", function(_, id, name)
    id, name = K.Plain(id), K.Plain(name)
    if type(id) == "number" then start({ id = id, name = type(name) == "string" and name or ("Encounter " .. id) }) end
  end)
  K.On("ENCOUNTER_END", function() stop() end)
  -- (a dead player leaves combat while the boss lives: an encounter ends with ENCOUNTER_END, not with this)
  K.On("PLAYER_REGEN_ENABLED", function()
    if F.cur and not F.cur.encounter then stop() end
  end)
end
