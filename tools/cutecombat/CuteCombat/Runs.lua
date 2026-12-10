-- SPDX-License-Identifier: GPL-3.0-or-later
-- Runs: the log of pulls. In a dungeon or a raid every fight is a pull of that run: Pull 1, 2, 3, ... each kept with
-- who was in it and what was cast when, to go over while writing timelines. Out in the world the last few fights of a
-- zone are kept the same way. A pull, or a whole run, can be removed. Nothing is learned from this: it is a record of
-- what happened, in order, beside the cards (which are what is known of a mob over every fight).
-- Saved as CuteCombatDB.runs, newest run first:
--   run  = { id, key, name, kind = "party" | "raid" | "scenario" | "world", diff, started, last, pulls = { pull } }
--   pull = { when, dur, boss, enc, kill, mobs = { { key, name } }, lines = { line }, deaths }
--   line = { t, m = index into pull.mobs, k = that mob's ability number, n = how many at once } (a cast's, or a
--          debuff that landed with no cast seen: an ability too)
--        | { t, dead = name } | { t, mark = name } | { t, phase = name } | { t, adds = n | true } | { t, frames = true }
local _, K = ...
local R = K.Part("Runs", {})
local plain = K.Plain

R.MAX_RUNS = 8      -- runs kept; the oldest goes
R.MAX_PULLS = 80    -- pulls of one dungeon or raid run
R.WORLD_PULLS = 12  -- fights kept for a zone out in the world
R.MAX_LINES = 200   -- lines of one pull
R.SAME_RUN = 4 * 3600 -- back in the same instance within this long: the same run goes on

-- a pull's lines over their cap. What there is most of gives way, a debuff's landings before a cast's: the busiest
-- such ability keeps every second of its lines, again until the list fits. Deaths, marks, phases, adds and damage
-- with no cast always stay, and the fight's end is never what goes. isAura(line): the line is a debuff's landing.
-- Returns the lines and the abilities thinned ({ [key] = true }, key = the line's k, or m * 1000 + k with an m), or nil
function R.Fit(lines, cap, isAura)
  if #lines <= cap then return lines, nil end
  local function keyOf(l)
    if l.k and not (l.dead or l.mark or l.phase or l.adds or l.frames or l.wide) then return (l.m or 0) * 1000 + l.k end
  end
  local thin = {}
  for _ = 1, 16 do
    if #lines <= cap then break end
    local count, aura = {}, {}
    for _, l in ipairs(lines) do
      local key = keyOf(l)
      if key then
        count[key] = (count[key] or 0) + 1
        if isAura and isAura(l) then aura[key] = true end
      end
    end
    local pick, most
    for pass = 1, 2 do
      for key, n in pairs(count) do
        if n > 2 and (pass == 2 or aura[key]) and (not most or n > most or (n == most and key < pick)) then pick, most = key, n end
      end
      if pick then break end
    end
    if not pick then break end
    thin[pick] = true
    local out, i = {}, 0
    for _, l in ipairs(lines) do
      local mine = keyOf(l) == pick
      if mine then i = i + 1 end
      if not mine or i % 2 == 1 then out[#out + 1] = l end
    end
    lines = out
  end
  -- (more kinds of thing than the cap holds: only then does the end go)
  while #lines > cap do table.remove(lines) end
  return lines, next(thin) and thin or nil
end

function R.DB()
  local db = K.DB()
  if type(db.runs) ~= "table" then db.runs = {} end
  return db.runs
end

-- where you are: an instance (by its id and difficulty), else the zone. nil when the game will not say
function R.Where()
  local inside, kind = false, nil
  if type(IsInInstance) == "function" then
    local ok, a, b = pcall(IsInInstance)
    if ok then inside, kind = plain(a) == true, plain(b) end
  end
  if inside and (kind == "party" or kind == "raid" or kind == "scenario") and type(GetInstanceInfo) == "function" then
    local ok, name, _, diffId, diffName, _, _, _, iid = pcall(GetInstanceInfo)
    name, diffId, diffName, iid = plain(name), plain(diffId), plain(diffName), plain(iid)
    if ok and type(name) == "string" and name ~= "" then
      return { key = "i:" .. tostring(iid or name) .. ":" .. tostring(diffId or 0), name = name, kind = kind,
               diff = type(diffName) == "string" and diffName ~= "" and diffName or nil }
    end
  end
  local zone = K.Ask(GetRealZoneText) or K.Ask(GetZoneText)
  if type(zone) == "string" and zone ~= "" then return { key = "w:" .. zone, name = zone, kind = "world" } end
  return nil
end

-- the run a fight here and now belongs to (made when there is none): an instance's run goes on while you come back
-- within four hours; a zone out in the world has one run, which rolls
local function runFor(where, when)
  local runs = R.DB()
  for i, run in ipairs(runs) do
    if run.key == where.key and (where.kind == "world" or when - (run.last or 0) <= R.SAME_RUN) then
      if i > 1 then table.remove(runs, i); table.insert(runs, 1, run) end
      return run
    end
  end
  local db = K.DB()
  db.runId = (db.runId or 0) + 1
  local run = { id = db.runId, key = where.key, name = where.name, kind = where.kind, diff = where.diff, started = when, last = when, pulls = {} }
  table.insert(runs, 1, run)
  while #runs > R.MAX_RUNS do table.remove(runs) end
  return run
end

-- a fight that was learned from becomes a pull of the run you are in.
-- done: the fight (when, dur, encounter, kill, marks, began, deaths, auto); groups: its groups after Learn (each with
-- mobKey and abilK); res: Learn.Fight's result (keys = the mobs it touched, in order). where: for tests
function R.Add(done, groups, res, where)
  if not (res and res.keys and #res.keys > 0) then return nil end
  where = where or R.Where()
  if not where then return nil end
  local when = done.when or K.Time()
  local run = runFor(where, when)
  run.last = when
  local db = K.DB()
  local pull = { when = when, dur = done.dur or 0, mobs = {}, lines = {} }
  if done.encounter then pull.boss, pull.enc, pull.kill = done.encounter.name, done.encounter.id, done.kill and true or false end
  local index = {}
  for _, key in ipairs(res.keys) do
    local m = db.mobs[key]
    if m then
      pull.mobs[#pull.mobs + 1] = { key = key, name = m.name }
      index[key] = #pull.mobs
    end
  end
  local lines = pull.lines
  local aura = {}
  for _, g in ipairs(groups or {}) do
    local mi = g.mobKey and index[g.mobKey]
    if mi and g.abilK and g.kind == "aura" then aura[mi * 1000 + g.abilK] = true end
    if mi and g.abilK and (g.kind == "cast" or g.kind == "channel" or g.kind == "instant" or g.kind == "aura") then
      local last
      for _, t in ipairs(g.times) do
        -- (a crowd casting the same thing within a second and a half is one line with a count)
        if last and t - last.t <= 1.5 then last.n = last.n + 1
        else last = { t = t, m = mi, k = g.abilK, n = 1 }; lines[#lines + 1] = last end
      end
    end
  end
  for _, x in ipairs(done.marks or {}) do lines[#lines + 1] = { t = x.t, mark = x.name or "Mark" } end
  for _, x in ipairs(done.began or {}) do lines[#lines + 1] = { t = x.t, phase = x.name } end
  for _, x in ipairs(done.deaths or {}) do lines[#lines + 1] = { t = x.t, dead = x.name } end
  for _, x in ipairs(done.auto or {}) do
    if x.adds then lines[#lines + 1] = { t = x.t, adds = x.adds, who = x.who } elseif x.frames then lines[#lines + 1] = { t = x.t, frames = true } end
  end
  table.sort(lines, function(a, b) return a.t < b.t end)
  pull.lines = R.Fit(lines, R.MAX_LINES, function(l) return aura[(l.m or 0) * 1000 + l.k] == true end)
  pull.deaths = #(done.deaths or {})
  run.pulls[#run.pulls + 1] = pull
  local cap = where.kind == "world" and R.WORLD_PULLS or R.MAX_PULLS
  while #run.pulls > cap do table.remove(run.pulls, 1) end
  return run, pull
end

function R.Find(id)
  for i, run in ipairs(R.DB()) do if run.id == id then return run, i end end
end
-- a pull out of its run (the ones after it move up a number); a run with none left goes too
function R.Remove(id, n)
  local run, at = R.Find(id)
  if not (run and run.pulls[n]) then return false end
  table.remove(run.pulls, n)
  if #run.pulls == 0 then table.remove(R.DB(), at) end
  return true
end
function R.RemoveRun(id)
  local _, at = R.Find(id)
  if not at then return false end
  table.remove(R.DB(), at)
  return true
end

-- a pull's name in its run: the boss's, else "Pull 3" (its place among the run's pulls that are no boss fights)
function R.Title(run, n)
  local pull = run.pulls[n]
  if not pull then return "" end
  if pull.boss then return pull.boss end
  local count = 0
  for i = 1, n do if not run.pulls[i].boss then count = count + 1 end end
  return "Pull " .. count
end
-- "3 mobs, 0:42", "Wipe after 2:14, 4 deaths", "Kill in 5:02"
function R.Summary(pull)
  local parts = {}
  if pull.boss then
    parts[#parts + 1] = (pull.kill and "Kill in " or "Wipe after ") .. K.Clock(pull.dur)
  else
    local names = #pull.mobs
    parts[#parts + 1] = names .. (names == 1 and " kind of mob" or " kinds of mob")
    parts[#parts + 1] = K.Clock(pull.dur)
  end
  if (pull.deaths or 0) > 0 then parts[#parts + 1] = pull.deaths .. (pull.deaths == 1 and " death" or " deaths") end
  return table.concat(parts, ", ")
end
-- a run's name for the list: "The Deadmines (Heroic)"; a zone's is the zone
function R.Name(run)
  if run.kind == "world" then return run.name end
  return run.name .. (run.diff and (" (" .. run.diff .. ")") or "")
end
