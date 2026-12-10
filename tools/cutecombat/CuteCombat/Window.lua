-- SPDX-License-Identifier: GPL-3.0-or-later
-- Window (/ccombat): what was learned, and where a boss's tactic is made from it. Design: tools/cutecombat/parked/
-- window-redesign ("one list, one button a line"), drawn in Cute's flat look (Look.lua).
--   Left    search, one filter, the mobs and bosses (the newest run of pulls first), Options, Forget this one.
--   Right   one list for the chosen mob, in the order of the fight. A line is something that happens: an ability the
--           game learned or a reminder of your own. A line has one button: "Add a call" until it has one, then the
--           call, with its marker when it points at one ("Move" and the green triangle). Everything else about a
--           line is behind its cog and is changed where it stands: the line grows.
--           Bars cut the list into stretches of the fight ("From the pull", then a bar a phase); a bar carries "Add a
--           reminder": the bar you press is the stretch it is counted from.
--   Band    what belongs to the whole timeline, under the list: Warn me, how early, Say calls in chat (in the fight),
--           Send timeline (to those of your group who take timelines).
--   Views   Timeline (the list), Last pull (what happened, in the same columns), Tactic (the list as plain words, to
--           post before the pull or copy). Options, a run's pulls and the Tactic's page are in Pages.lua.
-- The window can be resized (its corner); the list takes the room. Two kinds of button, never mixed: a plain one does
-- something; one with an arrow holds a choice and opens the game's menu. A marker is a word of a call: the addon
-- never places one and never marks anybody.
local _, K = ...
local W = K.Part("Window", { rows = {}, mobRows = {}, runRows = {}, tacRows = {}, optGroups = {}, view = "time", filter = "all", optOpen = "overlay" })
local P, L, Look = K.Plan, K.Learn, K.Look
local C = Look.C
local label, button, valueButton, tick, edit = Look.Label, Look.Button, Look.Value, Look.Tick, Look.Edit
local BASE_W, BASE_H, HEAD, LIST = 720, 480, 30, 200
local RX = LIST + 26 -- the right side's left edge
local BTN = 150      -- a line's one button
local QUESTION = "Interface\\Icons\\INV_Misc_QuestionMark"
local MELEE = "Interface\\Icons\\Ability_MeleeDamage"
local NOTE = "Interface\\Icons\\INV_Misc_Note_01"
local GEAR = "Interface\\Buttons\\UI-OptionsButton"
local SEP = "  ·  "
local TEAL, PINK, RED, WHITE = Look.Hex(C.TEAL), Look.Hex(C.PINK), Look.Hex(C.BAD), Look.Hex(C.WHITE)
local STRONG = { elite = true, rareelite = true, rare = true, worldboss = true }
W.SEP = SEP

-- the right side's width inside the scroll bar, at the window's size
local function RW() return (W.w or BASE_W) - RX - 20 end
W.RW = RW

----------------------------------------------------------------------------
-- menus
----------------------------------------------------------------------------
-- a menu of choices at a button: the game's menu; on a client without it, a click steps to the next choice.
-- options: { { value, text }, ... }, or { title = text } for a heading, or { divider = true }
local function choose(owner, options, current, set, title)
  local function pick(v) set(v); W.Refresh() end
  if type(MenuUtil) == "table" and type(MenuUtil.CreateContextMenu) == "function" then
    MenuUtil.CreateContextMenu(owner, function(_, root)
      if title and root.CreateTitle then root:CreateTitle(title) end
      for _, o in ipairs(options) do
        if o.title then if root.CreateTitle then root:CreateTitle(o.title) end
        elseif o.divider then if root.CreateDivider then root:CreateDivider() end
        else
          local make = root.CreateRadio or root.CreateCheckbox
          make(root, o[2], function() return current() == o[1] end, K.Safe(function() pick(o[1]) end, "a menu's choice"))
        end
      end
    end)
    return
  end
  local list, at = {}, 0
  for _, o in ipairs(options) do if o[2] then list[#list + 1] = o end end
  for i, o in ipairs(list) do if o[1] == current() then at = i end end
  if #list > 0 then pick(list[at % #list + 1][1]) end
end
local function textOf(options, v)
  for _, o in ipairs(options) do if o[2] and o[1] == v then return o[2] end end
  for _, o in ipairs(options) do if o[2] then return o[2] end end
  return ""
end
W.Choose, W.TextOf = choose, textOf

----------------------------------------------------------------------------
-- names and icons
----------------------------------------------------------------------------
function W.AbilityName(a)
  if a.kind == "melee" then return "Melee" end
  if a.id then return L.Name(a) end
  if a.cands then
    local names = {}
    for _, id in ipairs(a.cands) do names[#names + 1] = (C_Spell and K.Ask(C_Spell.GetSpellName, id)) or ("spell " .. id) end
    return table.concat(names, " or ")
  end
  if a.name or a.kind == "nocast" then return L.Label(a) end
  -- (the game gave it no name: said plainly, with what is known of it)
  return "Unnamed " .. L.Label(a):lower()
end
-- an icon you chose for an ability: a spell's (a number), an item's ("i:<id>") or a picture of the game's ("f:<path>")
function W.IconOf(icon)
  if type(icon) == "number" then return C_Spell and K.Ask(C_Spell.GetSpellTexture, icon) or nil end
  if type(icon) ~= "string" then return nil end
  local item = tonumber(icon:match("^i:(%d+)$"))
  if item and C_Item and C_Item.GetItemIconByID then return K.Ask(C_Item.GetItemIconByID, item) end
  return icon:match("^f:(.+)$")
end
local function abilityIcon(a, s)
  local own = s and W.IconOf(s.icon)
  if own then return own end
  if a.kind == "melee" then return MELEE end
  -- (a cast the game never named, named by the debuff it applies: that debuff's own icon)
  if not a.id and a.aura and a.aura.icon then return a.aura.icon end
  local id = a.id or (a.cands and a.cands[1])
  return id and C_Spell and K.Ask(C_Spell.GetSpellTexture, id) or QUESTION
end
local function eventName(ev) return ev.name or (ev.spell and C_Spell and K.Ask(C_Spell.GetSpellName, ev.spell)) or (ev.spell and ("Spell " .. ev.spell)) or "?" end
local function abilityByK(m, k)
  for _, a in ipairs(m.abil) do if a.k == k then return a end end
end
W.AbilityIcon, W.AbilityByK, W.EventName = abilityIcon, abilityByK, eventName

----------------------------------------------------------------------------
-- what is chosen: a mob (what was learned of it), a timeline you were sent for one not met, or a run of pulls
----------------------------------------------------------------------------
local function mob()
  if not W.key then return nil end
  local m = K.DB().mobs[W.key]
  if m then return m end
  local e = K.Share.DB()[W.key]
  return type(e) == "table" and e.m or nil
end
local function run()
  local id = type(W.key) == "string" and tonumber(W.key:match("^run:(%d+)$"))
  if not id then return nil end
  return (K.Runs.Find(id))
end
W.Mob, W.Run = mob, run
local FILTERS = { { "all", "All" }, { "boss", "Bosses" }, { "elite", "Elites" }, { "plan", "Mine" }, { "runs", "Pull log" } }
local FILTER_MENU = { { "all", "All" }, { "boss", "Bosses" }, { "elite", "Elites and bosses" }, { "plan", "With my timeline" },
  { divider = true }, { "runs", "The pull log: runs and their pulls" } }
local function sortedMobs()
  local list = {}
  local find = W.search and W.search ~= "" and W.search:lower() or nil
  local function runEntry(r) return { key = "run:" .. r.id, name = K.Runs.Name(r), run = r } end
  if W.filter == "runs" then
    for _, r in ipairs(K.Runs.DB()) do
      if not find or K.Runs.Name(r):lower():find(find, 1, true) then list[#list + 1] = runEntry(r) end
    end
    return list
  end
  for _, m in pairs(K.DB().mobs) do
    if type(m) == "table" and type(m.name) == "string" and type(m.abil) == "table" then
      local keep = W.filter == "all" or (W.filter == "boss" and m.boss) or (W.filter == "elite" and (m.boss or STRONG[m.class or ""]))
        or (W.filter == "plan" and P.Has(m))
      if keep and (not find or m.name:lower():find(find, 1, true)) then list[#list + 1] = m end
    end
  end
  -- (timelines you were sent for mobs you have not met: listed too, marked as theirs)
  if K.Settings().takeShared and (W.filter == "all" or W.filter == "boss") then
    for key, e in pairs(K.Share.DB()) do
      if type(e) == "table" and type(e.m) == "table" and not K.DB().mobs[key] and (not find or e.m.name:lower():find(find, 1, true)) then
        e.m.last, e.m.from = e.when, e.from
        list[#list + 1] = e.m
      end
    end
  end
  table.sort(list, function(a, b)
    if (a.last or 0) ~= (b.last or 0) then return (a.last or 0) > (b.last or 0) end
    return a.name < b.name
  end)
  -- (the newest run of pulls leads the list; the others are under the filter "Pull log")
  local r = W.filter == "all" and not find and K.Runs.DB()[1] or nil
  if r then table.insert(list, 1, runEntry(r)) end
  return list
end
local function mobLine(m)
  local parts = {}
  if m.boss then parts[#parts + 1] = "Boss"
  elseif m.class == "elite" or m.class == "rareelite" then parts[#parts + 1] = "Elite"
  elseif m.class == "rare" then parts[#parts + 1] = "Rare"
  elseif m.class == "worldboss" then parts[#parts + 1] = "World boss" end
  if m.ctype then parts[#parts + 1] = m.ctype end
  if m.level and m.level > 0 then parts[#parts + 1] = "level " .. m.level end
  return table.concat(parts, ", ")
end

----------------------------------------------------------------------------
-- the model: the list's rows for a mob, top to bottom. W.Model is what the window draws and what the tests read.
--   { kind = "bar", phase = ph | nil, name, how, still, add, cog, plain }
--   { kind = "line", a = ability | ev = event, at, inPhase, off, untimed, new, several }
----------------------------------------------------------------------------
local HOWS = { { "time", "at a time" }, { "adds", "when enemies appear" }, { "frames", "when the boss frames change" },
  { "manual", "by hand: /ccombat phase, or its key" } }
local function phaseWords(m, ph)
  if ph.how == "time" then return "begins at " .. K.Clock(ph.at) end
  if ph.how == "manual" then return "begins by hand: /ccombat phase, or its key" end
  if ph.how == "adds" then return "begins when enemies appear" end
  if ph.how == "frames" then return "begins when the boss frames change" end
  if ph.spell then return "begins when " .. ((C_Spell and K.Ask(C_Spell.GetSpellName, ph.spell)) or ("spell " .. ph.spell)) .. " is cast" end
  for _, a in ipairs(m.abil) do
    if a.k == ph.k then local s = P.Ability(m, a); return "begins when " .. ((s and s.label) or W.AbilityName(a)) .. " is cast" end
  end
  return "begins with an ability no longer known"
end
W.PhaseWords = phaseWords
local function rhythm(first, tm, plus)
  local parts = {}
  if first then parts[#parts + 1] = "at " .. (plus and "+" or "") .. K.Clock(first) end
  if tm and tm.regular then parts[#parts + 1] = "every " .. K.Secs(tm.mid) .. " s" end
  return table.concat(parts, ", ")
end
local function listModel(m)
  local p = P.Get(m)
  local bars = { { lines = {} } }
  local barOf = {}
  for _, ph in ipairs(p.phases) do
    local b = { phase = ph, lines = {} }
    bars[#bars + 1] = b
    barOf[ph.id] = b
  end
  local untimed, home = {}, {}
  -- (a fight against several named creatures: who casts it is one of a line's facts)
  local several, one = false, nil
  for _, a in ipairs(m.abil) do
    if a.src then if one and one ~= a.src then several = true end one = a.src end
  end
  for _, a in ipairs(m.abil) do
    if not P.CanTime(a) then untimed[#untimed + 1] = a
    else
      -- (one line an ability: in the first stretch of the fight it was seen in)
      local bar, at, inPhase = bars[1], nil, false
      if a.first then
        if (a.first.n >= 2 or m.boss) and a.first.max - a.first.min <= 6 then at = (a.first.min + a.first.max) / 2 end
      else
        for _, ph in ipairs(p.phases) do
          local seg = a.ph and a.ph[ph.id]
          if seg then
            bar, inPhase = barOf[ph.id], true
            if seg.first and seg.first.max - seg.first.min <= 6 then at = (seg.first.min + seg.first.max) / 2 end
            break
          end
        end
      end
      home[a] = bar
      local s = p.abil[a.k]
      -- (a timeline you were sent: what its author took off is not shown, there is nothing to read there)
      if not (m.shared and s and s.off) then
        bar.lines[#bar.lines + 1] = { kind = "line", a = a, at = at, inPhase = inPhase, off = (s and s.off) and true or nil, several = several }
      end
    end
  end
  for _, ev in ipairs(p.events) do
    local bar = ev.phase and barOf[ev.phase] or bars[1]
    bar.lines[#bar.lines + 1] = { kind = "line", ev = ev, at = ev.at, inPhase = ev.phase ~= nil and barOf[ev.phase] ~= nil }
  end
  local function nameOf(line)
    if line.ev then return eventName(line.ev) end
    local s = p.abil[line.a.k]
    return (s and s.label) or W.AbilityName(line.a)
  end
  local rows = {}
  local open = W.open
  for _, b in ipairs(bars) do
    table.sort(b.lines, function(x, y)
      -- (a spell you added that was never seen stands first, where it was added, until a fight gives it a time)
      local ux, uy = x.a ~= nil and L.Unseen(x.a), y.a ~= nil and L.Unseen(y.a)
      if ux ~= uy then return ux end
      if (x.at == nil) ~= (y.at == nil) then return x.at ~= nil end
      if x.at ~= y.at then return (x.at or 0) < (y.at or 0) end
      return nameOf(x) < nameOf(y)
    end)
    local bar = { kind = "bar", phase = b.phase, name = b.phase and b.phase.name or "From the pull",
                  how = b.phase and phaseWords(m, b.phase) or nil, add = not m.shared, cog = b.phase ~= nil and not m.shared }
    -- (abilities whose line is under an earlier bar and that come again in this phase, with what was learned in it)
    if b.phase then
      local still, list = {}, {}
      for _, a in ipairs(m.abil) do
        local seg = a.ph and a.ph[b.phase.id]
        if seg and home[a] and home[a] ~= b and P.AbilityOn(m, a) then
          local first = seg.first and seg.first.max - seg.first.min <= 6 and (seg.first.min + seg.first.max) / 2 or nil
          local tm = L.TimerOf(seg.gaps)
          local words = rhythm(first, tm, true)
          local s = p.abil[a.k]
          still[#still + 1] = ((s and s.label) or W.AbilityName(a)) .. (words ~= "" and (" " .. words) or "")
          list[#list + 1] = { a = a, at = first, every = tm and tm.regular and tm.mid or nil }
        end
      end
      if #still > 0 then bar.still, bar.stillList = "Still comes: " .. table.concat(still, SEP), list end
    end
    rows[#rows + 1] = bar
    -- (a reminder being made opens as the first line under the bar that was pressed)
    if open and open.kind == "new" and not open.last and (open.phase or false) == (b.phase and b.phase.id or false) then
      rows[#rows + 1] = { kind = "line", new = true, inPhase = b.phase ~= nil }
    end
    -- (a spell of your own being added opens as the first line of the list)
    if open and open.kind == "newsp" and not b.phase then rows[#rows + 1] = { kind = "line", newsp = true } end
    for _, line in ipairs(b.lines) do rows[#rows + 1] = line end
  end
  if #untimed > 0 then
    rows[#rows + 1] = { kind = "bar", plain = true, name = "Not timed", how = "no cast to go by" }
    table.sort(untimed, function(x, y) return math.max(x.hitSum or 0, x.total or 0) > math.max(y.hitSum or 0, y.total or 0) end)
    for _, a in ipairs(untimed) do rows[#rows + 1] = { kind = "line", a = a, untimed = true, several = several } end
  end
  return rows
end
-- The recording as the list (a boss, or the elite or rare a pull is kept for): m.rec's lines in the order of the
-- fight, under the bar of the stretch each fell in (where your phases begin in the recording: Plan.Cuts).
--   an ability's first use is its line, with its call, as in the list above; every later use is a slim row at its
--     time, which follows that call (line.slim; line.rec is the recording's own line, which can be taken off: gone)
--   what happened with no ability (enemies appearing, the boss frames changing, damage with no cast) is a slim row
--     that can become a reminder (line.note)
--   your reminders stand among them at their times; an ability the recording does not have (learned in another
--     pull, or added by you and not seen yet) stands under "From the pull" with no time
-- rows.gone: how many rows were taken off
local function recModel(m)
  local p = P.Get(m)
  local rec = m.rec
  local cuts = P.Cuts(m, rec.lines)
  local bars = { { lines = {}, t0 = 0 } }
  local barOf = {}
  for _, c in ipairs(cuts) do
    local ph = P.Phase(m, c.id)
    if ph and not barOf[ph.id] then
      local b = { phase = ph, lines = {}, t0 = c.t }
      bars[#bars + 1] = b
      barOf[ph.id] = b
    end
  end
  -- (a phase the recording never reached: its bar stands last, for its reminders)
  for _, ph in ipairs(p.phases) do
    if not barOf[ph.id] then
      local b = { phase = ph, lines = {} }
      bars[#bars + 1] = b
      barOf[ph.id] = b
    end
  end
  local function barAt(t)
    local best = bars[1]
    for i = 2, #bars do
      local b = bars[i]
      if b.t0 and b.t0 <= t and b.t0 >= (best.t0 or 0) then best = b end
    end
    return best
  end
  local several, one = false, nil
  local byK = {}
  for _, a in ipairs(m.abil) do
    byK[a.k] = a
    if a.src then if one and one ~= a.src then several = true end one = a.src end
  end
  local seen, gone, order = {}, 0, 0
  for _, l in ipairs(rec.lines) do
    if l.gone then gone = gone + 1
    elseif l.k then
      local a = byK[l.k]
      if a and P.CanTime(a) then
        local s = p.abil[a.k]
        local bar = barAt(l.t)
        order = order + 1
        if not seen[a.k] then
          seen[a.k] = true
          bar.lines[#bar.lines + 1] = { kind = "line", a = a, at = l.t - (bar.t0 or 0), inPhase = bar.phase ~= nil, off = (s and s.off) and true or nil,
                                        several = several, n = l.n, order = order, first = l }
        elseif not (s and s.off) then
          bar.lines[#bar.lines + 1] = { kind = "line", a = a, at = l.t - (bar.t0 or 0), inPhase = bar.phase ~= nil, slim = true, rec = l, n = l.n, order = order }
        end
      end
    elseif l.adds or l.frames or l.wide then
      local bar = barAt(l.t)
      order = order + 1
      bar.lines[#bar.lines + 1] = { kind = "line", note = l, at = l.t - (bar.t0 or 0), inPhase = bar.phase ~= nil, slim = true, rec = l, order = order }
    end
  end
  -- (what the recording does not have, an ability met in another pull or one you added: at the time it was learned
  -- to come first, in the stretch it was first seen in, as the list places it)
  for _, a in ipairs(m.abil) do
    if P.CanTime(a) and not seen[a.k] then
      local s = p.abil[a.k]
      local bar, at, inPhase = bars[1], nil, false
      if a.first then
        if (a.first.n >= 2 or m.boss) and a.first.max - a.first.min <= 6 then at = (a.first.min + a.first.max) / 2 end
      else
        for _, ph in ipairs(p.phases) do
          local seg = a.ph and a.ph[ph.id]
          if seg then
            bar, inPhase = barOf[ph.id], true
            if seg.first and seg.first.max - seg.first.min <= 6 then at = (seg.first.min + seg.first.max) / 2 end
            break
          end
        end
      end
      order = order + 1
      bar.lines[#bar.lines + 1] = { kind = "line", a = a, at = at, inPhase = inPhase, off = (s and s.off) and true or nil, several = several, order = order }
    end
  end
  for _, ev in ipairs(p.events) do
    local bar = ev.phase and barOf[ev.phase] or bars[1]
    order = order + 1
    bar.lines[#bar.lines + 1] = { kind = "line", ev = ev, at = ev.at, inPhase = ev.phase ~= nil and barOf[ev.phase] ~= nil, order = order }
  end
  local rows = { gone = gone }
  local open = W.open
  for _, b in ipairs(bars) do
    table.sort(b.lines, function(x, y)
      -- (a spell you added that was never seen stands first, where it was added, until a fight gives it a time)
      local ux, uy = x.a ~= nil and L.Unseen(x.a), y.a ~= nil and L.Unseen(y.a)
      if ux ~= uy then return ux end
      if (x.at == nil) ~= (y.at == nil) then return x.at ~= nil end
      if x.at ~= y.at then return (x.at or 0) < (y.at or 0) end
      return x.order < y.order
    end)
    local how
    if b.phase then how = phaseWords(m, b.phase)
    else how = "recorded, " .. (rec.kill and "a kill, " or "") .. K.Clock(rec.dur or 0) .. (rec.thin and ", every second use of what came most often left out" or "") end
    local bar = { kind = "bar", phase = b.phase, name = b.phase and b.phase.name or "From the pull", how = how, add = true, cog = b.phase ~= nil }
    if b.phase then
      -- (abilities whose line is under an earlier bar and that come again in this phase, with what was learned in
      -- it: its rhythm there, which the slim rows of one pull do not say)
      local still, list = {}, {}
      for _, a in ipairs(m.abil) do
        local seg = a.ph and a.ph[b.phase.id]
        if seg and P.AbilityOn(m, a) then
          local mine = false
          for _, l in ipairs(b.lines) do if l.a == a and not l.slim then mine = true end end
          if not mine then
            local first = seg.first and seg.first.max - seg.first.min <= 6 and (seg.first.min + seg.first.max) / 2 or nil
            local tm = L.TimerOf(seg.gaps)
            local words = rhythm(first, tm, true)
            local s = p.abil[a.k]
            still[#still + 1] = ((s and s.label) or W.AbilityName(a)) .. (words ~= "" and (" " .. words) or "")
            list[#list + 1] = { a = a, at = first, every = tm and tm.regular and tm.mid or nil }
          end
        end
      end
      if #still > 0 then bar.still, bar.stillList = "Still comes: " .. table.concat(still, SEP), list end
    end
    rows[#rows + 1] = bar
    if open and open.kind == "new" and not open.last and (open.phase or false) == (b.phase and b.phase.id or false) then
      rows[#rows + 1] = { kind = "line", new = true, inPhase = b.phase ~= nil }
    end
    if open and open.kind == "newsp" and not b.phase then rows[#rows + 1] = { kind = "line", newsp = true } end
    for _, line in ipairs(b.lines) do rows[#rows + 1] = line end
  end
  local untimed = {}
  for _, a in ipairs(m.abil) do if not P.CanTime(a) then untimed[#untimed + 1] = a end end
  if #untimed > 0 then
    rows[#rows + 1] = { kind = "bar", plain = true, name = "Not timed", how = "no cast to go by" }
    table.sort(untimed, function(x, y) return math.max(x.hitSum or 0, x.total or 0) > math.max(y.hitSum or 0, y.total or 0) end)
    for _, a in ipairs(untimed) do rows[#rows + 1] = { kind = "line", a = a, untimed = true, several = several } end
  end
  return rows
end
-- what a use of the recording left on which kinds of member: "on 2 ranged", "Scorch on the tank (3)"; "" where it
-- left nothing that was seen. name: the line's own name (a debuff's line does not name itself again)
local function leftOn(rl, name)
  if not rl then return "" end
  local who = L.RolesWords(rl.roles)
  if not who and not rl.st then return "" end
  local deb = rl.deb and rl.deb ~= name and (rl.deb .. " ") or ""
  return SEP .. deb .. (who and ("on " .. who) or "") .. (rl.st and ((who and " " or "") .. "(" .. rl.st .. ")") or "")
end
-- the list's rows: the recording where the mob has one (a pull kept before this version is taken as it, once); else
-- the list of what it does. A timeline you were sent is its author's list
function W.Model(m)
  if not m.shared then
    if type(m.rec) ~= "table" and type(m.lastPull) == "table" then L.Record(m, m.lastPull) end
    if type(m.rec) == "table" and type(m.rec.lines) == "table" then return recModel(m) end
  end
  return listModel(m)
end
-- a use taken off the recording (its slim row's x), and all of them brought back
function W.DropUse(line)
  local m = mob()
  if not (m and line and line.rec) or m.shared then return end
  line.rec.gone = true
  m.rec.rev = (m.rec.rev or 0) + 1
  P.Touch(m)
  W.Refresh()
end
function W.BringBack()
  local m = mob()
  if not (m and type(m.rec) == "table") or m.shared then return end
  for _, l in ipairs(m.rec.lines) do l.gone = nil end
  m.rec.rev = (m.rec.rev or 0) + 1
  P.Touch(m)
  W.Refresh()
end
-- the last pull is the recording from here on (your calls, reminders and phases stay: they are the mob's)
function W.UseLast()
  local m = mob()
  if not (m and type(m.lastPull) == "table") or m.shared then return end
  if W.Leave then W.Leave() end
  L.Record(m, m.lastPull, true)
  P.Touch(m)
  W.view = "time"
  W.Refresh()
end
-- what a line holds of its own: its call, whom it is for, its marker (an ability's are its settings, a reminder's its own)
function W.LineSet(m, line)
  if line.ev then return line.ev.act, line.ev.aim, P.Mark(line.ev.mark) end
  if line.a then
    local s = P.Ability(m, line.a)
    if s then return s.act, s.aim, P.Mark(s.mark) end
  end
  return nil, nil, nil
end
-- a line's name: a reminder's own, your name for an ability, else the game's
function W.LineName(m, line)
  if line.new or line.newsp then return "" end
  if line.ev then return eventName(line.ev) end
  local s = P.Get(m).abil[line.a.k]
  return (s and s.label) or W.AbilityName(line.a)
end
-- a line's words: its name, and the small line under it ("for Tanks" first, then the facts)
function W.LineWords(m, line)
  local p = P.Get(m)
  if line.new or line.newsp then return "", "" end
  if line.ev then
    local ev = line.ev
    local aim = P.AimWord(ev.aim)
    return eventName(ev), (aim and (TEAL .. "for " .. aim .. "|r" .. SEP) or "") .. (ev.every and ("every " .. K.Secs(ev.every) .. " s") or "once")
  end
  local a = line.a
  local s = p.abil[a.k]
  local name = (s and s.label) or W.AbilityName(a)
  local out = {}
  local aim = s and P.AimWord(s.aim)
  if aim then out[#out + 1] = TEAL .. "for " .. aim .. "|r" end
  if s and s.note then out[#out + 1] = WHITE .. s.note .. "|r" end
  if s and s.label then out[#out + 1] = W.AbilityName(a) end
  -- (whose it is, where several creatures cast in this fight: an add's line says so. The boss's own lines, the many,
  -- do not each begin with its name)
  if a.src and line.several and not (m.boss and a.src == m.name) then out[#out + 1] = a.src end
  local unnamed = not a.id and not a.cands and not a.name and a.kind ~= "melee" and a.kind ~= "nocast"
  local lbl = unnamed and L.Label(a):lower() or nil
  for _, part in ipairs(L.Describe(a, m)) do
    -- (the first use is the time column; a cast the game could not name has its length in its name)
    if not part:find("^first at %d+:%d%d$") and part:lower() ~= lbl then
      out[#out + 1] = part == "deadly" and (RED .. "deadly|r") or part
    end
  end
  -- (its spell's id, last: for looking it up, and for "Add a spell")
  if a.id and a.kind ~= "melee" then out[#out + 1] = "id " .. a.id end
  return name, table.concat(out, SEP)
end
-- (the facts alone, without whom it is for: the open line shows that on its own button)
local function factsOnly(small)
  local cut, n = small:gsub("^|cff%x%x%x%x%x%xfor .-|r", "", 1)
  if n > 0 and cut:sub(1, #SEP) == SEP then cut = cut:sub(#SEP + 1) end
  return cut
end

local function callOptions()
  local o = { { false, "No call" } }
  for _, a in ipairs(P.ACTIONS) do o[#o + 1] = { a[1], a[2] } end
  return o
end
-- whom a line is for: everyone, a role, one member, or several members in turn (the order they are ticked)
local function forMenu(owner, current, set)
  local names, have = {}, {}
  local raid = K.InRaid()
  for i = 1, raid and 40 or 5 do
    local unit = raid and ("raid" .. i) or (i == 5 and "player" or ("party" .. i))
    local n = K.Ask(UnitName, unit)
    if type(n) == "string" and n ~= "" and not have[n] then have[n] = true; names[#names + 1] = n end
  end
  table.sort(names)
  -- (those it is already for come first, in their order; someone chosen who is not here now stays choosable)
  local now = current()
  local turn = P.Rotation(now) or {}
  local one = type(now) == "string" and now:match("^p:(.+)$")
  if one then turn = { one } end
  local order = {}
  for _, n in ipairs(turn) do order[#order + 1] = n; have[n] = false end
  for _, n in ipairs(names) do if have[n] then order[#order + 1] = n end end
  local roles = { { false, "Everyone" } }
  for _, a in ipairs(P.AIMS) do roles[#roles + 1] = { a[1], a[2] } end
  if not (type(MenuUtil) == "table" and type(MenuUtil.CreateContextMenu) == "function") then
    local all = {}
    for _, o in ipairs(roles) do all[#all + 1] = o end
    for _, n in ipairs(order) do all[#all + 1] = { "p:" .. n, n } end
    choose(owner, all, current, set)
    return
  end
  MenuUtil.CreateContextMenu(owner, function(_, root)
    if root.CreateTitle then root:CreateTitle("Who it is for") end
    for _, o in ipairs(roles) do
      (root.CreateRadio or root.CreateCheckbox)(root, o[2], function() return current() == o[1] end,
        K.Safe(function() set(o[1]); W.Refresh() end, "for whom"))
    end
    if #order == 0 or not root.CreateCheckbox then return end
    if root.CreateDivider then root:CreateDivider() end
    if root.CreateTitle then root:CreateTitle("Members: one, or several in turn") end
    for _, n in ipairs(order) do
      local function at()
        local c = current()
        if type(c) == "string" and c == "p:" .. n then return 1 end
        for i, x in ipairs(P.Rotation(c) or {}) do if x == n then return i end end
      end
      root:CreateCheckbox(n, function() return at() ~= nil end, K.Safe(function()
        local c = current()
        local rot = P.Rotation(c) or {}
        local single = type(c) == "string" and c:match("^p:(.+)$")
        if single then rot = { single } end
        local was = false
        for i = #rot, 1, -1 do if rot[i] == n then table.remove(rot, i); was = true end end
        if not was then rot[#rot + 1] = n end
        set((#rot == 1 and ("p:" .. rot[1])) or (#rot > 1 and ("r:" .. table.concat(rot, ","))) or false)
        W.Refresh()
      end, "for whom: a member"))
    end
  end)
end
local function forWords(aim)
  local rot = P.Rotation(aim)
  if rot then return table.concat(rot, " > ") end
  return P.AimWord(aim) or "Everyone"
end
W.ForWords = forWords

----------------------------------------------------------------------------
-- the list's rows: one pooled frame a row, dressed as a bar or a line
----------------------------------------------------------------------------
-- a line's one button, dressed: its call (or "Add a call" in pink), and the marker the call points at
local function dressCall(b, act, mark)
  b:SetText(P.ActionWord(act) or "Add a call")
  b:Empty(not act)
  local path = P.MarkPath(mark)
  b.mark:SetShown(path ~= nil)
  if path then b.mark:SetTexture(path) end
  b.label:SetWidth(BTN - b.pad - (path and 18 or 0))
end
-- a call as words (where a line is read, not changed): "Move" and its marker's picture
local function callWords(act, mark)
  local word, icon = P.ActionWord(act), P.MarkIcon(mark, 12)
  if word and icon ~= "" then return word .. " " .. icon end
  return word or (icon ~= "" and icon) or nil
end
local function showIcon(t, on) t:SetShown(on); t.edge:SetShown(on) end
-- what the game showed for a row's cast where the addon has no spell for it.
--   l, a line of the last pull or of the recording, is one cast: that cast's own look (K.lineLook: this session's
--     pull, the recording made from it, or the cast of this session that is the same use of the same script)
--   else what the ability was first shown as this session (K.LookOf: never for instants that did no damage, which
--     may be anything). An entry with no spell known may be several spells cast the same way, so this one is a
--     likeness, not the cast: loose, and the row and its tooltip say so
-- Returns shown (for the tooltip), look (for the name and icon too: not where you named it or chose its icon, nor
-- where the game's meter left two spells it could be), and loose
local function shownFor(m, a, s, l)
  if not a or a.id or a.kind == "melee" then return nil, nil, nil end
  local shown, loose = l and K.lineLook[l] or nil, nil
  -- ("near": this session's cast of the entry at that moment of the fight, not the recorded cast itself)
  if shown and K.lineNear[l] then loose = "near" end
  if not shown then shown, loose = K.LookOf(m, a), true end
  if not shown then return nil, nil, nil end
  return shown, (not a.cands and not (s and (s.label or s.icon))) and shown or nil, loose
end
-- what is known of the creatures that appeared, for that row's tooltip: each one's abilities in this fight (on a
-- boss's card an ability says whose it is), else on its own card from another fight
local GREY, FAINT = { 0.72, 0.72, 0.72 }, { 0.58, 0.58, 0.58 }
local function creatureTip(m, who)
  local names, lines = {}, {}
  for name in pairs(who) do names[#names + 1] = name end
  table.sort(names)
  for i, name in ipairs(names) do
    if i > 4 or #lines >= 14 then break end
    lines[#lines + 1] = { name .. (who[name] > 1 and ("  x" .. who[name]) or ""), 1, 1, 1 }
    -- (what the game's meter says of that kind in this boss's fight, with its own count: not this row's)
    local fact = L.CrewFact(m, name)
    if fact then lines[#lines + 1] = { "By the game's meter: " .. fact, GREY[1], GREY[2], GREY[3] } end
    local any = false
    local function from(mm, all)
      for _, a in ipairs(mm and mm.abil or {}) do
        if (all or a.src == name) and #lines < 14 then
          any = true
          -- (your name for it, read where it is kept: a look makes no timeline for a mob that has none)
          local p = type(mm.plan) == "table" and mm.plan or nil
          local s = p and type(p.abil) == "table" and p.abil[a.k] or nil
          lines[#lines + 1] = { ((s and s.label) or W.AbilityName(a)) .. ": " .. table.concat(L.Describe(a, mm), SEP), GREY[1], GREY[2], GREY[3] }
        end
      end
    end
    from(m, false)
    if not any and m.key ~= "n:" .. name then from(K.DB().mobs["n:" .. name], true) end
    if not any then lines[#lines + 1] = { "Nothing seen of it yet: no cast, no damage the game named.", FAINT[1], FAINT[2], FAINT[3] } end
  end
  return lines
end
-- A row's tooltip: the game's own for its spell. A cast the game gave the addon no spell for is still the game's to
-- show: the spell is handed to its tooltip as the cast gave it, hidden, and the addon reads nothing of it. Under it,
-- what the tooltip does not say: the spell's id (for looking it up, for "Add a spell"), the debuff the cast leaves.
-- A row of enemies that appeared says who they are and what each is known to do
local function rowTip(self)
  local tt = GameTooltip
  if not (tt and tt.SetOwner and tt.AddLine) then return end
  -- (hid is the cast's spell as the game gave it, hidden: handed on, asked about with K.Has, never tested)
  local id, hid, who = self.spell, self.hid, self.who
  local has = K.Has(hid)
  if not (id or has or who or self.noid) then return end
  -- (does this mob keep its pulls, each cast with its own look: a boss, an elite, a rare, one with your timeline)
  local m0 = mob()
  local keeps = m0 ~= nil and type(m0.lastPull) == "table"
  tt:SetOwner(self, "ANCHOR_LEFT")
  -- (shown: the game took it. A refusal is an error or a plain false, never anything of the spell)
  local shown = false
  if tt.SetSpellByID and (id or has) then
    local ok, res
    if id then ok, res = pcall(tt.SetSpellByID, tt, id) else ok, res = pcall(tt.SetSpellByID, tt, hid) end
    shown = ok and res ~= false
    -- (did the game's tooltip take a hidden spell from the addon: counted, for the report)
    if not id then
      if shown then K.session.tipShown = K.session.tipShown + 1 else K.session.tipRefused = K.session.tipRefused + 1 end
    end
  end
  if who then
    local m = mob()
    for _, l in ipairs(m and creatureTip(m, who) or {}) do tt:AddLine(l[1], l[2], l[3], l[4], true) end
  else
    local cands = self.cands
    if id then
      tt:AddLine("Spell id " .. id, FAINT[1], FAINT[2], FAINT[3])
    elseif shown then
      -- (not this very cast's: what its ability was first shown as this session)
      if self.loose == "near" then
        tt:AddLine("As this session's cast at this moment of the fight showed, not the recorded cast itself: another spell cast the same way by the same creature would share this line.", FAINT[1], FAINT[2], FAINT[3], true)
      elseif self.loose then
        tt:AddLine("As first seen this session, not this very cast: another spell cast the same way by the same creature would share this line."
          .. (keeps and " The last pull has each cast as it was." or ""), FAINT[1], FAINT[2], FAINT[3], true)
      end
      tt:AddLine("The game hides this spell's id from addons. Name it in its cog to keep the name past this session.", FAINT[1], FAINT[2], FAINT[3], true)
    elseif has then
      tt:AddLine("No tooltip", 1, 1, 1)
      tt:AddLine("The game would not show an addon this spell's tooltip.", FAINT[1], FAINT[2], FAINT[3], true)
    elseif not cands then
      -- (what a next sight of it brings: its own row of a pull, as the game shows it. Not for an instant that does
      -- no damage on a card that keeps no pulls: that may be any spell, and is never given one's look)
      local a = type(self.line) == "table" and self.line.a or nil
      local never = not keeps and a and a.kind == "instant" and (a.hitN or 0) == 0 and (a.total or 0) == 0
      tt:AddLine("No spell known", 1, 1, 1)
      tt:AddLine("The game gives addons a spell's name only when it damages your group."
        .. (never and "" or (keeps and " Seen again this session, its row of the last pull reads as the game shows it, with its tooltip."
          or " Seen again this session, it reads as the game shows it, with its tooltip.")), FAINT[1], FAINT[2], FAINT[3], true)
    end
    -- (the game's meter left more than one spell it could be: each, with its id)
    for i, cid in ipairs(type(cands) == "table" and cands or {}) do
      if i <= 4 and type(cid) == "number" then
        tt:AddLine("Could be " .. ((C_Spell and K.Ask(C_Spell.GetSpellName, cid)) or "a spell") .. ", spell id " .. cid, FAINT[1], FAINT[2], FAINT[3])
      end
    end
    -- (the debuff it leaves is a spell of its own, and the game does name that one)
    local au = self.aura
    if au and au.name and au.id and au.id ~= id then tt:AddLine("Leaves " .. au.name .. ", spell id " .. au.id, FAINT[1], FAINT[2], FAINT[3]) end
  end
  tt:Show()
end
W.RowTip = rowTip
local function row(i)
  local r = W.rows[i]
  if r then return r end
  r = CreateFrame("Frame", nil, W.child)
  r.band = Look.Fill(r, "BACKGROUND", C.PANEL)
  r.tint = r:CreateTexture(nil, "BORDER")
  r.tint:SetAllPoints()
  r.tint:SetColorTexture(1, 1, 1, 0.06)
  r.edge = Look.Fill(r, "ARTWORK", C.PINK)
  r.edge:SetWidth(2)
  r.edge:SetPoint("TOPLEFT", 0, 0)
  r.edge:SetPoint("BOTTOMLEFT", 0, 0)
  r.rule = Look.Fill(r, "BACKGROUND", C.LINE, 0.6)
  r.rule:SetHeight(1)
  r.rule:SetPoint("BOTTOMLEFT", 0, 0)
  r.rule:SetPoint("BOTTOMRIGHT", 0, 0)
  r.at = label(r, "ink", "RIGHT")
  r.at:SetPoint("TOPLEFT", 0, -5)
  r.at:SetWidth(44)
  r.icon = Look.Icon(r)
  r.name = label(r, "text", "LEFT", true)
  r.name:SetPoint("TOPLEFT", 78, -5)
  r.name.mayCut = true
  r.small = label(r, "dim", "LEFT", true)
  r.small.mayCut = true
  r.barName = label(r, "head")
  r.barName:SetPoint("TOPLEFT", 8, -11)
  r.barName.mayCut = true
  r.barHow = label(r, "dim", "LEFT", true)
  r.barHow.mayCut = true
  r.stillFs = label(r, "dim", "LEFT", true)
  r.stillFs.mayCut = true
  r.offWords = label(r, "dim")
  -- the line's one button: its call
  r.btn = valueButton(r, BTN, function(self)
    local m, line = mob(), r.line
    if not (m and line) then return end
    choose(self, callOptions(), function()
      if line.new then return W.open and W.open.act or false end
      return (W.LineSet(m, line)) or false
    end, function(v) W.SetCall(line, v or nil) end, "What to do when it comes")
  end, "a line's call")
  r.btn.mark = r.btn:CreateTexture(nil, "OVERLAY")
  r.btn.mark:SetSize(14, 14)
  r.btn.mark:SetPoint("RIGHT", -20, 0)
  r.btn.mark:Hide()
  r.cog = CreateFrame("Button", nil, r)
  r.cog:SetSize(22, 22)
  r.cog.tex = r.cog:CreateTexture(nil, "ARTWORK")
  r.cog.tex:SetSize(16, 16)
  r.cog.tex:SetPoint("CENTER")
  r.cog.tex:SetTexture(GEAR)
  if r.cog.tex.SetDesaturated then r.cog.tex:SetDesaturated(true) end
  r.cog.hi = r.cog:CreateTexture(nil, "HIGHLIGHT")
  r.cog.hi:SetAllPoints()
  r.cog.hi:SetColorTexture(1, 1, 1, 0.1)
  r.cog:SetScript("OnClick", K.Safe(function() W.Toggle1(r.line) end, "a line's cog"))
  r.add = button(r, "Add a reminder", BTN, function() W.AddPressed(r.line) end, "add a reminder")
  r:EnableMouse(true)
  r:SetScript("OnEnter", K.Safe(rowTip, "a line's tooltip"))
  r:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
  W.rows[i] = r
  return r
end
-- A slim row: a later use of an ability, or a moment with no ability. It has a third of a line's widgets (its time,
-- icon and name; the words of the call it follows, its x, "Add a reminder" only once it needs them): a recording of
-- ten minutes is some two hundred and fifty of them, and what a list has made the game never lets go of
W.slims = W.slims or {}
local function slimRow(i)
  local r = W.slims[i]
  if r then return r end
  r = CreateFrame("Frame", nil, W.child)
  r.rule = Look.Fill(r, "BACKGROUND", C.LINE, 0.6)
  r.rule:SetHeight(1)
  r.rule:SetPoint("BOTTOMLEFT", 0, 0)
  r.rule:SetPoint("BOTTOMRIGHT", 0, 0)
  r.at = label(r, "ink", "RIGHT")
  r.at:SetPoint("TOPLEFT", 0, -5)
  r.at:SetWidth(44)
  r.icon = Look.Icon(r)
  r.icon:SetSize(14, 14)
  r.icon:SetPoint("TOPLEFT", 53, -4)
  r.name = label(r, "text", "LEFT", true)
  r.name:SetPoint("TOPLEFT", 78, -5)
  r.name:SetHeight(14)
  r.name.mayCut = true
  r.kindNow = "line"
  r:EnableMouse(true)
  r:SetScript("OnEnter", K.Safe(rowTip, "a use's tooltip"))
  r:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
  W.slims[i] = r
  return r
end
local function slimWords(r)
  if not r.offWords then r.offWords = label(r, "dim") end
  return r.offWords
end
-- (its x: a quiet letter that lights up under the mouse, not a box in every row)
local function slimDrop(r)
  if r.drop then return r.drop end
  local b = CreateFrame("Button", nil, r)
  b:SetSize(20, 20)
  b.label = label(b, "dim", "CENTER")
  b.label:SetPoint("CENTER", 0, 0)
  b.label:SetText("x")
  b:SetScript("OnClick", K.Safe(function() W.DropUse(r.line) end, "take a use off"))
  b:SetScript("OnEnter", K.Safe(function(self)
    Look.Color(self.label, C.WHITE)
    if GameTooltip and GameTooltip.SetOwner then
      GameTooltip:SetOwner(self, "ANCHOR_LEFT")
      GameTooltip:AddLine("Take this one off the timeline", 1, 1, 1)
      GameTooltip:Show()
    end
  end, "a use's x: hover"))
  b:SetScript("OnLeave", function(self) Look.Color(self.label, C.DIM); if GameTooltip then GameTooltip:Hide() end end)
  r.drop = b
  return b
end
local function slimAdd(r)
  if not r.add then r.add = button(r, "Add a reminder", BTN, function() W.AddPressed(r.line) end, "add a reminder") end
  return r.add
end
local function isOpen(line)
  local o = W.open
  if not (o and line) then return false end
  if line.new then return o.kind == "new" end
  if line.newsp then return o.kind == "newsp" end
  if line.slim then return false end
  if line.kind == "bar" then return o.kind == "ph" and line.phase ~= nil and line.phase.id == o.id end
  if line.ev then return o.kind == "ev" and o.id == line.ev.id end
  if line.a then return o.kind == "a" and o.k == line.a.k end
  return false
end
-- (the lists the right side can show share one scroll: all but the one being painted are put away)
function W.HideLists(keep)
  if keep ~= "rows" then for _, r in ipairs(W.rows) do r:Hide() end if W.ed then W.ed:Hide() end end
  -- (the timeline's slim rows: shown again by its own paint)
  for _, r in ipairs(W.slims or {}) do r:Hide() end
  -- (the timeline's "Bring back": shown again by its own paint, never left on another list's rows)
  if W.backBtn then W.backBtn:Hide() end
  if keep ~= "run" then for _, r in ipairs(W.runRows) do r:Hide() end end
  if keep ~= "tac" then for _, r in ipairs(W.tacRows) do r:Hide() end end
end

----------------------------------------------------------------------------
-- a line being changed: one frame of fields, made once, placed into whichever row is open
----------------------------------------------------------------------------
local ACTION_ICONS = {
  "Interface\\Icons\\Ability_Rogue_Sprint", "Interface\\Icons\\Spell_Holy_PrayerOfHealing", "Interface\\Icons\\Ability_Hunter_Pathfinding",
  "Interface\\Icons\\Spell_Holy_DispelMagic", "Interface\\Icons\\Spell_Frost_IceShock", "Interface\\Icons\\Ability_Warrior_Revenge",
  "Interface\\Icons\\Spell_Nature_Reincarnation", "Interface\\Icons\\Ability_Defend", "Interface\\Icons\\INV_Potion_54",
  "Interface\\Icons\\Ability_Kick", "Interface\\Icons\\Spell_Holy_FlashHeal", "Interface\\Icons\\INV_Misc_Bone_HumanSkull_01",
  "Interface\\Icons\\Spell_Fire_Fire", "Interface\\Icons\\Spell_Shadow_ShadowBolt", "Interface\\Icons\\Spell_Nature_Lightning",
  "Interface\\Icons\\Spell_Frost_FrostBolt02",
}
-- the pictures to choose an ability's icon from: the game's own first (which takes yours away), the mob's own
-- spells', one for each kind of call. (The raid's markers are not icons here: a line's marker is its own thing.)
function W.IconChoices(m)
  local out, seen = {}, {}
  local o = W.open
  local own = o and o.kind == "a" and abilityByK(m, o.k)
  if own then out[1] = { value = false, tex = abilityIcon(own, nil) } end
  for _, a in ipairs(m.abil) do
    if a.id and a.kind ~= "melee" and not seen[a.id] then
      local tex = C_Spell and K.Ask(C_Spell.GetSpellTexture, a.id)
      if tex then seen[a.id] = true; out[#out + 1] = { value = a.id, tex = tex } end
    end
  end
  for _, path in ipairs(ACTION_ICONS) do out[#out + 1] = { value = "f:" .. path, tex = path } end
  return out
end
local function buildPicker()
  local f = Look.Frame("Frame", "CuteCombatIcons", UIParent)
  W.picker = f
  f:SetSize(262, 190)
  f:SetFrameStrata("DIALOG")
  f:EnableMouse(true)
  Look.Skin(f, C.BG)
  f:Hide()
  f.title = label(f, "head")
  f.title:SetPoint("TOPLEFT", 12, -9)
  f.title:SetText("An icon for it")
  f.close = button(f, "x", 22, function() f:Hide() end, "the pictures: close")
  f.close:SetPoint("TOPRIGHT", -5, -5)
  f.cells = {}
  for i = 1, 40 do
    local b = CreateFrame("Button", nil, f)
    b:SetSize(26, 26)
    b:SetPoint("TOPLEFT", 12 + ((i - 1) % 8) * 30, -34 - math.floor((i - 1) / 8) * 30)
    b.tex = Look.Icon(b)
    b.tex:SetAllPoints()
    b.hi = b:CreateTexture(nil, "HIGHLIGHT")
    b.hi:SetAllPoints()
    b.hi:SetColorTexture(1, 1, 1, 0.15)
    b:SetScript("OnClick", K.Safe(function(self)
      local m, o = mob(), W.open
      local a = m and o and o.kind == "a" and abilityByK(m, o.k)
      if a and self.has then
        P.SetAbility(m, a, "icon", self.value or nil)
        if W.ed then W.ed.iconBox:SetText(type(self.value) == "number" and tostring(self.value) or "") end
      end
      f:Hide()
      W.Refresh()
    end, "an icon chosen"))
    f.cells[i] = b
  end
end
function W.PickIcon()
  local m = mob()
  if not m then return end
  if not W.picker then buildPicker() end
  local f = W.picker
  local list = W.IconChoices(m)
  for i, b in ipairs(f.cells) do
    local c = list[i]
    b.has = c ~= nil
    if c then b.value = c.value else b.value = nil end
    if c then b.tex:SetTexture(c.tex) end
    b:SetShown(c ~= nil)
  end
  f:SetHeight(34 + math.ceil(math.min(#list, #f.cells) / 8) * 30 + 8)
  f:ClearAllPoints()
  f:SetPoint("CENTER", W.frame, "CENTER", 60, 0)
  f:Show()
end

local function buildEditor()
  local e = CreateFrame("Frame", nil, W.child)
  W.ed = e
  e:Hide()
  e.time = edit(e, 42, 6, "0:00")
  e.name = edit(e, 200, 40, "What to call it")
  e.forLabel = label(e, "dim"); e.forLabel:SetText("For")
  e.forBtn = valueButton(e, 100, function(self)
    forMenu(self, function() return W.DraftAim() end, function(v) W.SetAim(v or nil) end)
  end, "a line: for whom")
  -- the marker its call points at: the raid's eight, one press sets it, the same again takes it away
  e.markLabel = label(e, "dim"); e.markLabel:SetText("Marker")
  e.marks = {}
  for i = 1, 8 do
    local b = CreateFrame("Button", nil, e)
    b:SetSize(20, 20)
    b.sel = Look.Fill(b, "BACKGROUND", C.PINK)
    b.sel:SetAllPoints()
    b.sel:Hide()
    b.tex = b:CreateTexture(nil, "ARTWORK")
    b.tex:SetPoint("TOPLEFT", 2, -2)
    b.tex:SetPoint("BOTTOMRIGHT", -2, 2)
    b.tex:SetTexture(P.MarkPath(i))
    b.hi = b:CreateTexture(nil, "HIGHLIGHT")
    b.hi:SetAllPoints()
    b.hi:SetColorTexture(1, 1, 1, 0.15)
    b.mark = i
    b:SetScript("OnClick", K.Safe(function() W.SetMark(W.DraftMark() ~= i and i or nil); W.Refresh() end, "a line: its marker"))
    b:SetScript("OnEnter", function(self)
      if not GameTooltip then return end
      GameTooltip:SetOwner(self, "ANCHOR_TOP")
      GameTooltip:AddLine(P.MarkWord(i), 1, 1, 1)
      GameTooltip:AddLine("A word of the call: put the marker down yourself.", 0.6, 0.6, 0.6)
      GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
    e.marks[i] = b
  end
  e.facts = label(e, "dim", "LEFT", true)
  e.facts.mayCut = true
  -- (a cast the game named only on its cast bar: the addon can draw that name but not say it. It stands here while
  -- the line is open, to be typed into the box above)
  e.lookLabel = label(e, "pink"); e.lookLabel:SetText("The game shows it as")
  e.lookName = label(e, "text")
  e.lookName.mayCut = true
  e.countLabel = label(e, "dim"); e.countLabel:SetText("Counted")
  e.countBtn = valueButton(e, 170, function(self)
    local m = mob()
    if not m then return end
    local o = { { false, "from the pull" } }
    for _, ph in ipairs(P.Get(m).phases) do o[#o + 1] = { ph.id, "from " .. ph.name } end
    choose(self, o, function() return W.DraftPhase() end, function(v) W.SetPhaseOf(v or nil) end)
  end, "a reminder: counted from")
  e.everyLabel = label(e, "dim"); e.everyLabel:SetText("then every")
  e.every = edit(e, 36, 4)
  e.secLabel = label(e, "dim"); e.secLabel:SetText("s")
  e.iconLabel = label(e, "dim")
  e.iconBox = edit(e, 80, 12, "spell id")
  e.iconPick = button(e, "Choose", 64, function() W.PickIcon() end, "an ability: choose an icon")
  e.noteLabel = label(e, "dim"); e.noteLabel:SetText("Note")
  e.noteBox = edit(e, 120, 80)
  e.on = tick(e, "On the timeline", function()
    local m, o = mob(), W.open
    local a = m and o and o.kind == "a" and abilityByK(m, o.k)
    return a and P.AbilityOn(m, a)
  end, function(v)
    local m, o = mob(), W.open
    local a = m and o and o.kind == "a" and abilityByK(m, o.k)
    if a then P.SetAbility(m, a, "off", (not v) and true or nil) end
  end, "an ability: on the timeline", function() W.Refresh() end)
  e.beginLabel = label(e, "dim"); e.beginLabel:SetText("begins")
  e.beginBtn = valueButton(e, 250, function(self) W.PhaseMenu(self, true) end, "a phase: how it begins")
  -- (a spell of your own, by its id: for one the addon has not learned)
  e.spellBox = edit(e, 110, 10, "spell id")
  e.spellNote = label(e, "dim", "LEFT", true)
  e.spellNote.mayCut = true
  e.err = label(e, "bad")
  e.remove = button(e, "Remove", 70, function() W.RemoveOpen() end, "a line: remove")
  e.done = button(e, "Done", 64, function() W.Done() end, "a line: done")
  e.cancel = button(e, "Cancel", 70, function() W.Cancel() end, "a line: cancel")
  e.addBtn = button(e, "Add", 64, function() W.Done() end, "a line: add")
  for _, box in ipairs({ e.time, e.name, e.every, e.iconBox, e.noteBox, e.spellBox }) do
    box:SetScript("OnEnterPressed", K.Safe(function() W.Done() end, "a line: enter"))
    -- (Esc puts back what this box held when the line opened and lets go of it; the line stays open: Cancel or its
    -- cog closes it)
    box:SetScript("OnEscapePressed", K.Safe(function(self)
      self:SetText(self.was or "")
      if self.ClearFocus then self:ClearFocus() end
    end, "a line: escape"))
  end
end
function W.Cancel()
  W.open, W.err = nil, nil
  if W.picker then W.picker:Hide() end
  W.Refresh()
end
-- on the way to another view or another mob: what the open line holds is kept if it can be; else it is let go
local function leave()
  if W.open and not W.Done(true) then W.open, W.err = nil, nil end
  if W.picker then W.picker:Hide() end
end
W.Leave = leave
local function eventOf(m, id)
  for _, ev in ipairs(P.Get(m).events) do if ev.id == id then return ev end end
end
local function updateEvent(m, ev, change)
  local f = { name = ev.name, at = ev.at, every = ev.every, phase = ev.phase, act = ev.act, aim = ev.aim, mark = ev.mark }
  for k, v in pairs(change) do f[k] = v end
  for k in pairs(change.clear or {}) do f[k] = nil end
  f.clear = nil
  return P.UpdateEvent(m, ev.id, f)
end
-- (the open line's choices that are kept at once: for an existing line in its settings, for one being made in the draft)
function W.DraftAim()
  local m, o = mob(), W.open
  if not (m and o) then return false end
  if o.kind == "new" then return o.aim or false end
  if o.kind == "ev" then local ev = eventOf(m, o.id); return ev and ev.aim or false end
  if o.kind == "a" then local a = abilityByK(m, o.k); local s = a and P.Ability(m, a); return s and s.aim or false end
  return false
end
function W.SetAim(v)
  local m, o = mob(), W.open
  if not (m and o) then return end
  if o.kind == "new" then o.aim = v
  elseif o.kind == "ev" then local ev = eventOf(m, o.id); if ev then updateEvent(m, ev, v and { aim = v } or { clear = { aim = true } }) end
  elseif o.kind == "a" then local a = abilityByK(m, o.k); if a then P.SetAbility(m, a, "aim", v) end end
end
function W.DraftMark()
  local m, o = mob(), W.open
  if not (m and o) then return nil end
  if o.kind == "new" then return P.Mark(o.mark) end
  if o.kind == "ev" then local ev = eventOf(m, o.id); return ev and P.Mark(ev.mark) or nil end
  if o.kind == "a" then local a = abilityByK(m, o.k); local s = a and P.Ability(m, a); return s and P.Mark(s.mark) or nil end
  return nil
end
function W.SetMark(v)
  local m, o = mob(), W.open
  if not (m and o) then return end
  v = P.Mark(v)
  if o.kind == "new" then o.mark = v
  elseif o.kind == "ev" then local ev = eventOf(m, o.id); if ev then updateEvent(m, ev, v and { mark = v } or { clear = { mark = true } }) end
  elseif o.kind == "a" then local a = abilityByK(m, o.k); if a then P.SetAbility(m, a, "mark", v) end end
end
function W.DraftPhase()
  local m, o = mob(), W.open
  if not (m and o) then return false end
  if o.kind == "new" then return o.phase or false end
  local ev = o.kind == "ev" and eventOf(m, o.id)
  return ev and ev.phase or false
end
function W.SetPhaseOf(v)
  local m, o = mob(), W.open
  if not (m and o) then return end
  if o.kind == "new" then o.phase = v or false
  elseif o.kind == "ev" then local ev = eventOf(m, o.id); if ev then updateEvent(m, ev, v and { phase = v } or { clear = { phase = true } }) end end
end
-- a line's call, kept at once
function W.SetCall(line, v)
  local m = mob()
  if not m or m.shared then return end
  if line.new then if W.open then W.open.act = v end
  elseif line.ev then updateEvent(m, line.ev, v and { act = v } or { clear = { act = true } })
  elseif line.a then P.SetAbility(m, line.a, "act", v) end
end
-- a line's cog: it opens (one at a time); its cog again closes it, keeping what its boxes hold
function W.Toggle1(line)
  local m = mob()
  if not (m and line) or m.shared then return end
  if isOpen(line) then W.Done() return end
  leave()
  if line.kind == "bar" then W.open = line.phase and { kind = "ph", id = line.phase.id } or nil
  elseif line.ev then W.open = { kind = "ev", id = line.ev.id }
  elseif line.a then W.open = { kind = "a", k = line.a.k } end
  W.fill = true
  W.Refresh()
end
-- "Add a spell": a line of your own for a spell the addon has not learned, by its id. It opens as the list's first line
function W.NewSpell()
  local m = mob()
  if not m or m.shared then return end
  leave()
  W.open = { kind = "newsp" }
  W.fill = true
  W.Refresh()
end
-- "Add a reminder" on a bar: a new reminder opens under it, counted from it. From a line of the last pull: at that
-- line's time, with its words
function W.NewReminder(phase, t, name, lastIndex)
  local m = mob()
  if not m or m.shared then return end
  leave()
  W.open = { kind = "new", phase = phase or false, t = t, name = name, last = lastIndex, pull = lastIndex and m.lastPull or nil }
  W.fill = true
  W.Refresh()
end
local function phaseHowOptions(m)
  local o = {}
  for _, h in ipairs(HOWS) do o[#o + 1] = { h[1], h[2] } end
  o[#o + 1] = { divider = true }
  o[#o + 1] = { title = "when this is first cast" }
  for _, a in ipairs(m.abil) do
    if P.CanTime(a) then local s = P.Ability(m, a); o[#o + 1] = { "k:" .. a.k, (s and s.label) or W.AbilityName(a) } end
  end
  return o
end
-- the one menu of how a phase begins: for a new phase (the pick makes it, named "Phase N") or for the open one
function W.PhaseMenu(owner, change)
  local m = mob()
  if not m or m.shared then return end
  local p = P.Get(m)
  local function current()
    local ph = change and W.open and W.open.kind == "ph" and P.Phase(m, W.open.id)
    if not ph then return nil end
    return ph.how == "ability" and ("k:" .. tostring(ph.k)) or ph.how
  end
  choose(owner, phaseHowOptions(m), current, function(v)
    local k = type(v) == "string" and tonumber(v:match("^k:(%d+)$"))
    local how = k and "ability" or v
    if change then
      local ph = W.open and P.Phase(m, W.open.id)
      if not ph then return end
      local ok, why = P.UpdatePhase(m, ph.id, { how = how, k = k, at = how == "time" and (ph.at or 60) or nil })
      W.err = (not ok) and why or nil
      W.Relearn(m)
      -- (what is typed in its name box stays; one that now begins at a time shows that time)
      if ok and how == "time" and W.ed then
        W.ed.time:SetText(K.Clock(ph.at or 60))
        W.ed.time.was = W.ed.time:GetText()
      end
      return
    end
    leave()
    local ph, why = P.AddPhase(m, { name = "Phase " .. (#p.phases + 2), how = how, k = k, at = how == "time" and 60 or nil })
    if not ph then W.note, W.noteUntil, W.noteGood = why, K.Now() + 8, nil return end
    W.Relearn(m)
    -- (one that begins at a time opens, for its time)
    if how == "time" then W.open = { kind = "ph", id = ph.id }; W.fill = true end
  end, change and nil or "The new phase begins")
end
-- Remove in the open line: a reminder goes at once; a phase that holds reminders asks first (they go with it)
function W.RemoveOpen(sure)
  local m, o = mob(), W.open
  if not (m and o) then return end
  if o.kind == "ev" then P.RemoveEvent(m, o.id)
  elseif o.kind == "a" then
    -- (only a spell you added yourself that was never seen: what the game showed is not taken away line by line)
    local a = abilityByK(m, o.k)
    if not (a and L.RemoveSpell(m, a)) then return end
    P.Touch(m)
  elseif o.kind == "ph" then
    local ph, n = P.Phase(m, o.id), 0
    for _, ev in ipairs(P.Get(m).events) do if ev.phase == o.id then n = n + 1 end end
    if ph and n > 0 and not sure and type(StaticPopup_Show) == "function" and StaticPopupDialogs then
      StaticPopupDialogs.CUTECOMBAT_REMOVE_PHASE = StaticPopupDialogs.CUTECOMBAT_REMOVE_PHASE or {
        text = "Remove %s? %s", button1 = YES or "Yes", button2 = NO or "No",
        OnAccept = K.Safe(function(_, data)
          -- (the answer is for the phase asked about: only while its line is still the open one)
          if W.open and W.open.kind == "ph" and W.open.id == data.id and W.key == data.key then W.RemoveOpen(true) end
        end, "remove a phase"),
        timeout = 0, whileDead = true, hideOnEscape = true,
      }
      StaticPopup_Show("CUTECOMBAT_REMOVE_PHASE", ph.name, n == 1 and "Its reminder goes with it." or ("Its " .. n .. " reminders go with it."), { id = o.id, key = W.key })
      return
    end
    P.RemovePhase(m, o.id); W.Relearn(m)
  end
  W.open, W.err = nil, nil
  W.Refresh()
end
-- Done (and Enter, the cog again, another line opening): what the boxes hold is kept; what the engine refuses keeps
-- the line open and says why. quiet: called on the way to something else, no repaint
function W.Done(quiet)
  local m, o, e = mob(), W.open, W.ed
  if not (m and o and e) then W.open, W.err = nil, nil; if not quiet then W.Refresh() end return true end
  local function trim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end
  local ok, why = true, nil
  if o.kind == "a" then
    local a = abilityByK(m, o.k)
    if a then
      local name = trim(e.name:GetText())
      local idText = trim(e.iconBox:GetText()):lower()
      local item, spell = tonumber(idText:match("^item%s+(%d+)$")), tonumber(idText)
      if idText ~= "" and not item and not spell then ok, why = false, "A spell id like 12345, or item 12345."
      elseif spell and not a.id and a.kind ~= "melee" and not (C_Spell and K.Ask(C_Spell.GetSpellName, spell)) then ok, why = false, "No spell " .. spell .. "."
      else
        if spell and not a.id and a.kind ~= "melee" then
          a = L.Tie(m, a, spell)
          o.k = a.k
          spell = nil
        end
        -- (the box held the game's name until you typed your own: what it held when it opened is not "your name")
        local own = name ~= "" and name ~= W.AbilityName(a) and name ~= o.gameWas and name or nil
        P.SetAbility(m, a, "label", own and own:sub(1, 30) or nil)
        local had = (P.Ability(m, a) or {}).icon
        if idText ~= "" or type(had) ~= "string" or not had:find("^f:") then
          P.SetAbility(m, a, "icon", (item and ("i:" .. item)) or spell or nil)
        end
        local note = trim(e.noteBox:GetText())
        P.SetAbility(m, a, "note", note ~= "" and note:sub(1, 80) or nil)
      end
    end
  elseif o.kind == "newsp" then
    local text = trim(e.spellBox:GetText())
    local id = tonumber(text)
    if not id or id <= 0 or id ~= math.floor(id) then ok, why = false, "A spell id: the number in its Wowhead address, like 12345."
    elseif not (C_Spell and K.Ask(C_Spell.GetSpellName, id)) then ok, why = false, "The game knows no spell " .. text .. "."
    else
      local a, w, had = L.AddSpell(m, id)
      a = a or had
      if not a then ok, why = false, w
      else
        -- (added, or on the list already: its line opens, for its call. On the way to something else it just closes)
        W.err = nil
        if quiet then W.open = nil
        else W.open, W.fill = { kind = "a", k = a.k }, true; W.Refresh() end
        return true
      end
    end
  elseif o.kind == "ev" or o.kind == "new" then
    local every = trim(e.every:GetText())
    local f = { name = trim(e.name:GetText()), at = P.ParseTime(trim(e.time:GetText())), every = every ~= "" and (tonumber(every) or -1) or nil }
    if o.kind == "new" then
      f.phase, f.act, f.aim, f.mark = o.phase or nil, o.act, o.aim, o.mark
      local ev
      ev, why = P.AddEvent(m, f)
      ok = ev ~= nil
    else
      local ev = eventOf(m, o.id)
      if ev then
        f.phase, f.act, f.aim, f.mark = ev.phase, ev.act, ev.aim, ev.mark
        ok, why = P.UpdateEvent(m, ev.id, f)
      end
    end
  elseif o.kind == "ph" then
    local ph = P.Phase(m, o.id)
    if ph then
      local f = { name = trim(e.name:GetText()) }
      local was = ph.at
      if ph.how == "time" then f.at = P.ParseTime(trim(e.time:GetText())) or -1 end
      ok, why = P.UpdatePhase(m, ph.id, f)
      -- (a new name alone learns nothing again: only a changed time moves where the last pull is cut)
      if ok and ph.at ~= was then W.Relearn(m) end
    end
  end
  if not ok then
    W.err = why
    if not quiet then W.Refresh() end
    return false
  end
  W.open, W.err = nil, nil
  if not quiet then W.Refresh() end
  return true
end
-- your phases changed: the last pull is learned again, stretch by stretch, so the timers split at once
function W.Relearn(m)
  if m.shared or type(m.lastPull) ~= "table" then return end
  L.Replay(m, P.Cuts(m, m.lastPull.lines))
end

-- the open line's fields, placed in its row. Returns the row's height
local function paintEditor(r, m, line, width)
  local e, o = W.ed, W.open
  e:SetParent(r)
  e:ClearAllPoints()
  e:SetAllPoints(r)
  e:Show()
  local fill = W.fill
  for _, x in ipairs({ e.time, e.name, e.forLabel, e.forBtn, e.markLabel, e.facts, e.countLabel, e.countBtn, e.everyLabel, e.every, e.secLabel,
                       e.iconLabel, e.iconBox, e.iconPick, e.noteLabel, e.noteBox, e.on, e.beginLabel, e.beginBtn, e.err, e.remove, e.done,
                       e.cancel, e.addBtn, e.spellBox, e.spellNote }) do
    x:Hide()
    x:ClearAllPoints()
  end
  for _, b in ipairs(e.marks) do b:Hide(); b:ClearAllPoints() end
  e.lookLabel:Hide(); e.lookLabel:ClearAllPoints(); e.lookName:Hide(); e.lookName:ClearAllPoints()
  e.on.label:Hide() -- (it keeps its place beside its tick)
  local bx = width - BTN - 26 -- the button's column
  local h
  -- whom it is for, and the marker its call points at
  local function forRow(y)
    e.forLabel:SetPoint("TOPLEFT", 78, -y - 4); e.forLabel:Show()
    local aim = W.DraftAim() or nil
    local words = forWords(aim)
    local rot = P.Rotation(aim)
    local room = width - 104
    if rot and Look.Width(e.forBtn.label, words) + e.forBtn.pad + 2 > room then words = #rot .. " members in turn" end
    e.forBtn:Fit(words, 100, room)
    e.forBtn:SetPoint("TOPLEFT", 104, -y); e.forBtn:Show()
  end
  local function markRow(y)
    e.markLabel:SetPoint("TOPLEFT", 78, -y - 4); e.markLabel:Show()
    local now = W.DraftMark()
    for i, b in ipairs(e.marks) do
      b:SetPoint("TOPLEFT", 124 + (i - 1) * 24, -y - 1)
      b.sel:SetShown(now == i)
      b:Show()
    end
  end
  if o.kind == "ph" then
    local ph = line.phase
    e.name:SetWidth(150); e.name:SetMaxLetters(20)
    e.name:SetPoint("TOPLEFT", 8, -8); e.name:Show()
    if fill then e.name:SetText(ph.name) end
    e.beginLabel:SetPoint("TOPLEFT", 8, -40); e.beginLabel:Show()
    local words = ph.how == "time" and "at a time" or phaseWords(m, ph):gsub("^begins ", "")
    local room = width - 142 - 50 - 8 - (ph.how == "time" and 54 or 0)
    e.beginBtn:Fit(words, 110, room)
    e.beginBtn:SetPoint("TOPLEFT", 50, -36); e.beginBtn:Show()
    if ph.how == "time" then
      e.time:SetPoint("LEFT", e.beginBtn, "RIGHT", 8, 0); e.time:Show()
      if fill then e.time:SetText(K.Clock(ph.at or 0)) end
    end
    e.remove:SetPoint("TOPLEFT", width - 142, -36); e.remove:Show()
    e.done:SetPoint("TOPLEFT", width - 68, -36); e.done:Show()
    h = 64
  elseif o.kind == "a" then
    local a = line.a
    local s = P.Ability(m, a)
    e.name:SetWidth(bx - 78 - 6); e.name:SetMaxLetters(30)
    e.name:SetPoint("TOPLEFT", 78, -1); e.name:Show()
    if fill then
      o.gameWas = W.AbilityName(a)
      e.name:SetText((s and s.label) or W.AbilityName(a))
      local icon = s and s.icon
      e.iconBox:SetText(type(icon) == "number" and tostring(icon) or (type(icon) == "string" and icon:find("^i:") and ("item " .. icon:match("%d+")) or ""))
      e.noteBox:SetText(s and s.note or "")
    end
    local y = 28
    local look = not a.id and not a.cands and not (s and s.label) and a.kind ~= "melee" and K.LookOf(m, a) or nil
    if look and K.Has(look.name) and pcall(e.lookName.SetText, e.lookName, look.name) then
      local lw = math.ceil(Look.Width(e.lookLabel)) + 8
      e.lookLabel:SetPoint("TOPLEFT", 78, -y - 3); e.lookLabel:Show()
      e.lookName:SetPoint("TOPLEFT", 78 + lw, -y - 2); e.lookName:SetWidth(width - 78 - lw - 4); e.lookName:Show()
      y = y + 22
    end
    if not line.untimed then forRow(y); markRow(y + 28); y = y + 56 end
    local _, small = W.LineWords(m, line)
    local facts = factsOnly(small)
    if L.Unseen(a) then
      -- (a cast that hits no one is never named by the game: it shows as a line with no name, and takes this id there)
      for _, x in ipairs(m.abil) do
        if not x.id and not x.cands and (x.kind == "cast" or x.kind == "channel" or x.kind == "instant") then
          facts = facts .. SEP .. "if a line with no name is this spell, type " .. tostring(a.id) .. " in that line's Spell id box"
          break
        end
      end
    end
    local fh = Look.Tall(e.facts, facts, width - 78, 3)
    e.facts:SetPoint("TOPLEFT", 78, -y - 2); e.facts:Show()
    y = y + math.max(13, fh) + 8
    local unnamed = not a.id and a.kind ~= "melee"
    e.iconLabel:SetText(unnamed and "Spell id" or "Icon")
    e.iconLabel:SetPoint("TOPLEFT", 78, -y - 4); e.iconLabel:Show()
    e.iconBox:SetPoint("TOPLEFT", unnamed and 132 or 104, -y - 1); e.iconBox:Show()
    if not unnamed then e.iconPick:SetPoint("LEFT", e.iconBox, "RIGHT", 6, 0); e.iconPick:Show() end
    e.noteLabel:SetPoint("TOPLEFT", 268, -y - 4); e.noteLabel:Show()
    e.noteBox:SetWidth(math.max(60, width - 298)); e.noteBox:SetPoint("TOPLEFT", 298, -y - 1); e.noteBox:Show()
    y = y + 28
    if not line.untimed then
      e.on:SetPoint("TOPLEFT", 78, -y - 3); e.on:Show(); e.on.label:Show()
      e.on:Sync()
    end
    e.done:SetPoint("TOPLEFT", width - 68, -y); e.done:Show()
    -- (one you added yourself that was never seen can be taken away again)
    if L.Unseen(a) then e.remove:SetPoint("TOPLEFT", width - 142, -y); e.remove:Show() end
    h = y + 28
  elseif o.kind == "newsp" then
    e.spellBox:SetPoint("TOPLEFT", 78, -1); e.spellBox:Show()
    if fill then e.spellBox:SetText("") end
    local nh = Look.Tall(e.spellNote, "The number in the spell's Wowhead address. A debuff with this spell is known the moment it lands on one of you; a cast that does damage, from the fight after.", width - 78, 3)
    e.spellNote:SetPoint("TOPLEFT", 78, -27); e.spellNote:Show()
    local y = 27 + nh + 8
    e.cancel:SetPoint("TOPLEFT", width - 142, -y); e.cancel:Show()
    e.addBtn:SetPoint("TOPLEFT", width - 68, -y); e.addBtn:Show()
    h = y + 28
  else
    -- a reminder, being changed or being made
    local ev = line.ev
    e.time:SetPoint("TOPLEFT", 2, -1); e.time:Show()
    e.name:SetWidth(bx - 78 - 6); e.name:SetMaxLetters(40)
    e.name:SetPoint("TOPLEFT", 78, -1); e.name:Show()
    if fill then
      e.time:SetText(ev and (ev.at % 1 == 0 and K.Clock(ev.at) or tostring(ev.at)) or (o.t and K.Clock(o.t)) or "")
      e.name:SetText(ev and (ev.name or "") or (o.name or ""))
      e.every:SetText(ev and ev.every and tostring(ev.every) or "")
    end
    forRow(28)
    markRow(56)
    e.countLabel:SetPoint("TOPLEFT", 78, -88); e.countLabel:Show()
    local phId = W.DraftPhase()
    local ph = phId and P.Phase(m, phId)
    e.countBtn:Fit(ph and ("from " .. ph.name) or "from the pull", 120, 170)
    e.countBtn:SetPoint("TOPLEFT", 128, -84); e.countBtn:Show()
    e.everyLabel:SetPoint("TOPLEFT", 306, -88); e.everyLabel:Show()
    e.every:SetPoint("TOPLEFT", 366, -85); e.every:Show()
    e.secLabel:SetPoint("TOPLEFT", 407, -88); e.secLabel:Show()
    if o.kind == "new" then
      e.cancel:SetPoint("TOPLEFT", width - 142, -112); e.cancel:Show()
      e.addBtn:SetPoint("TOPLEFT", width - 68, -112); e.addBtn:Show()
    else
      e.remove:SetPoint("TOPLEFT", 78, -112); e.remove:Show()
      e.done:SetPoint("TOPLEFT", width - 68, -112); e.done:Show()
    end
    h = 140
  end
  if W.err then
    e.err:SetText(W.err)
    e.err:SetPoint("TOPLEFT", 78, -h + 3); e.err:Show()
    h = h + 14
  end
  if fill then
    W.fill = nil
    for _, box in ipairs({ e.time, e.name, e.every, e.iconBox, e.noteBox, e.spellBox }) do box.was = box:GetText() end
    local first = (o.kind == "newsp" and e.spellBox) or ((o.kind == "new" and not o.t) and e.time) or e.name
    if first.SetFocus then first:SetFocus() end
    if first.HighlightText then first:HighlightText() end
  end
  return h
end

----------------------------------------------------------------------------
-- painting the list: the timeline view
----------------------------------------------------------------------------
local function dress(r, kind)
  r.kindNow = kind
  local bar = kind == "bar"
  r.band:SetShown(bar)
  r.barName:SetShown(bar); r.barHow:SetShown(bar); r.stillFs:Hide(); r.add:Hide()
  r.at:SetShown(not bar); r.name:SetShown(not bar); r.small:SetShown(not bar); showIcon(r.icon, not bar)
  r.btn:Hide(); r.cog:Hide(); r.offWords:Hide(); r.tint:Hide(); r.edge:Hide()
  r.spell, r.hid, r.aura, r.who, r.noid, r.loose, r.cands = nil, nil, nil, nil, nil, nil, nil
end
local function paintTimeline(m)
  local width = RW()
  local rows = W.Model(m)
  W.model = rows
  local own = not m.shared
  local bx, cx = width - BTN - 26, width - 22
  local y, n, ns = 0, 0, 0
  -- (a line that opens with this paint is brought into view, wherever the list was scrolled to)
  local fresh, openY, openH = W.fill, nil, nil
  W.HideLists("rows")
  W.ed:Hide()
  -- (the rows in the order they stand in, whichever kind each is)
  local order = {}
  W.order = order
  local lastBar
  for _, line in ipairs(rows) do
    local r
    if line.slim then ns = ns + 1; r = slimRow(ns) else n = n + 1; r = row(n) end
    order[#order + 1] = r
    if line.kind == "bar" then lastBar = line end
    r.line = line
    r:ClearAllPoints()
    r:SetPoint("TOPLEFT", 0, -y)
    r:SetWidth(width)
    local open = own and isOpen(line)
    if open then openY = y end
    local h
    if line.kind == "bar" then
      dress(r, "bar")
      r.band:ClearAllPoints()
      r.band:SetPoint("TOPLEFT", 0, -4)
      r.band:SetPoint("TOPRIGHT", 0, -4)
      Look.Color(r.barName, line.plain and C.DIM or C.WHITE)
      local how = line.how or ""
      -- (the name and how it begins share the first line where they fit; else "begins ..." has the second)
      local nameW = Look.Width(r.barName, line.name)
      r.barName:SetText(open and "" or line.name)
      local oneLine = nameW + 10 + Look.Width(r.barHow, how) + 8 <= bx - 16
      r.barHow:ClearAllPoints()
      local bh = 28
      if open then
        r.barHow:SetText("")
      elseif oneLine then
        r.barHow:SetPoint("TOPLEFT", 8 + nameW + 10, -12)
        r.barHow:SetWidth(math.max(40, bx - 16 - nameW - 10))
        r.barHow:SetHeight(13)
        r.barHow:SetText(how)
      else
        r.barHow:SetPoint("TOPLEFT", 8, -32)
        bh = bh + Look.Tall(r.barHow, how, width - 16, 2) + 4
      end
      if line.still and not open then
        r.stillFs:ClearAllPoints()
        r.stillFs:SetPoint("TOPLEFT", 8, -(bh + 4))
        bh = bh + Look.Tall(r.stillFs, line.still, width - 16, 3) + 5
        r.stillFs:Show()
      end
      if line.add then r.add:ClearAllPoints(); r.add:SetPoint("TOPLEFT", bx, -7); r.add:Show() end
      if line.cog then r.cog:ClearAllPoints(); r.cog:SetPoint("TOPLEFT", cx, -7); r.cog:Show() end
      if open then bh = paintEditor(r, m, line, width) + 4; r.edge:Show() end
      r.band:SetHeight(bh)
      h = bh + 7
    elseif line.slim then
      -- a later use of an ability, or a moment with no ability: one slim row at its time
      r.spell, r.hid, r.aura, r.who, r.noid, r.loose, r.cands = nil, nil, nil, nil, nil, nil, nil
      if r.offWords then r.offWords:Hide() end
      if r.drop then r.drop:Hide() end
      if r.add then r.add:Hide() end
      r.at:SetText((line.inPhase and "+" or "") .. K.Clock(line.at or 0)); Look.Color(r.at, C.DIM)
      r.name:SetWidth(bx - 84)
      local a = line.a
      if a then
        local s = P.Ability(m, a)
        showIcon(r.icon, true)
        r.icon:SetTexture(abilityIcon(a, s))
        local own1 = (s and s.label) or W.AbilityName(a)
        r.name:SetText(own1 .. ((line.n or 1) > 1 and ("  x" .. line.n) or "") .. leftOn(line.rec, own1)); Look.Color(r.name, C.DIM)
        -- (this use's own cast, as the game showed it: one entry may be several spells)
        local shown, look, loose = shownFor(m, a, s, line.rec)
        if look then
          if K.Has(look.name) then pcall(r.name.SetText, r.name, look.name) end
          if K.Has(look.tex) then pcall(r.icon.SetTexture, r.icon, look.tex) end
        end
        r.spell, r.hid, r.aura, r.noid, r.cands, r.loose = a.id, shown and shown.id, a.aura, not a.id or nil, a.cands, loose
        -- (it follows its line's call: said here as words)
        local act, mark = s and s.act or nil, s and P.Mark(s.mark) or nil
        if act or mark then
          local w = slimWords(r)
          w:ClearAllPoints(); w:SetPoint("TOPLEFT", bx + 8, -5)
          w:SetText(callWords(act, mark)); w:Show()
        end
        if own then
          local x = slimDrop(r)
          x:ClearAllPoints(); x:SetPoint("TOPLEFT", cx + 1, -1); x:Show()
        end
        h = 22
      else
        local l = line.note
        showIcon(r.icon, false)
        r.name:SetText(l.wide and ((K.School(l.school) or "Damage") .. " damage on " .. l.wide .. " of you, no cast seen")
          or l.adds and K.AddsWords(l) or "The boss frames changed")
        r.who = l.adds and type(l.who) == "table" and l.who or nil
        Look.Color(r.name, C.TEAL)
        h = 22
        if own then
          -- (which bar it stands under: its reminder is counted from there)
          line.phaseId = lastBar and lastBar.phase and lastBar.phase.id or nil
          local near = false
          for _, ev in ipairs(P.Get(m).events) do
            if (ev.phase or false) == (line.phaseId or false) and math.abs(ev.at - (line.at or 0)) <= 1 then near = true end
          end
          if near then
            local w = slimWords(r)
            w:ClearAllPoints(); w:SetPoint("TOPLEFT", bx + 8, -5)
            w:SetText(PINK .. "on your timeline|r"); w:Show()
          else
            local add = slimAdd(r)
            add:ClearAllPoints(); add:SetPoint("TOPLEFT", bx, -1); add:Show()
            h = 26
          end
        end
      end
    else
      dress(r, "line")
      local name, small = W.LineWords(m, line)
      local a, ev = line.a, line.ev
      local s = a and P.Ability(m, a) or nil
      local act, _, mark = W.LineSet(m, line)
      if line.new then act, mark = W.open.act, P.Mark(W.open.mark) end
      r.at:SetText(line.at and ((line.inPhase and "+" or "") .. K.Clock(line.at)) or "")
      Look.Color(r.at, C.INK)
      r.name:SetWidth(bx - 84)
      r.name:SetHeight(14)
      r.small:ClearAllPoints()
      r.icon:ClearAllPoints()
      if open then
        r.tint:Show(); r.edge:Show()
        r.name:SetText(""); r.small:SetText("")
        if not a then r.at:SetText("") end
        r.icon:SetSize(18, 18); r.icon:SetPoint("TOPLEFT", 51, -3)
        r.icon:SetTexture((a and abilityIcon(a, s)) or (line.newsp and QUESTION) or NOTE)
        if not line.untimed and not line.newsp then
          r.btn:ClearAllPoints(); r.btn:SetPoint("TOPLEFT", bx, 0); r.btn:Show()
          dressCall(r.btn, act, mark)
        end
        if not line.new and not line.newsp then r.cog:ClearAllPoints(); r.cog:SetPoint("TOPLEFT", cx, 0); r.cog:Show() end
        h = paintEditor(r, m, line, width)
      elseif line.off then
        -- (taken off the timeline: it stays where it was, grey)
        r.icon:SetSize(18, 18); r.icon:SetPoint("TOPLEFT", 51, -4)
        r.icon:SetTexture(abilityIcon(a, s))
        r.name:SetText(name); Look.Color(r.name, C.DIM)
        Look.Color(r.at, C.DIM)
        r.small:SetText("")
        r.offWords:ClearAllPoints(); r.offWords:SetPoint("TOPLEFT", bx + 8, -6)
        r.offWords:SetText("off the timeline"); r.offWords:Show()
        if own then r.cog:ClearAllPoints(); r.cog:SetPoint("TOPLEFT", cx, 0); r.cog:Show() end
        h = 26
      else
        local nameH = 14
        if ev then
          r.icon:SetSize(18, 18); r.icon:SetPoint("TOPLEFT", 51, -4)
          r.icon:SetTexture(NOTE)
          Look.Color(r.name, C.PINK)
          -- (a reminder's long name has a second line, never cut)
          nameH = Look.Tall(r.name, name, bx - 84, 2)
        else
          r.icon:SetSize(24, 24); r.icon:SetPoint("TOPLEFT", 48, -6)
          r.icon:SetTexture(abilityIcon(a, s))
          Look.Color(r.name, line.untimed and C.INK or C.WHITE)
          r.spell = a.kind ~= "melee" and a.id or nil
          -- (what its first use in the recording left on whom, after its name; not where its facts below already say
          -- on which kind of member it lands)
          local left = L.AuraOn(a.aura) == nil and leftOn(line.first, name) or ""
          r.name:SetText(left ~= "" and (name .. "|cff949494" .. left .. "|r") or name)
          -- (a cast the game's meter never named: as its cast bar called it, drawn; its first use's own where the
          -- recording has it)
          local shown, look, loose = shownFor(m, a, s, line.first)
          r.hid, r.aura, r.loose, r.cands = shown and shown.id, a.aura, loose, a.cands
          r.noid = (not a.id and a.kind ~= "melee" and a.kind ~= "nocast") or nil
          if look then
            -- (the game's own name for it, drawn: the addon cannot say it in chat or in the tactic until you name it)
            if K.Has(look.name) and pcall(r.name.SetText, r.name, look.name) then
              small = PINK .. (loose == "near" and ("as cast at this moment this session" .. SEP) or loose and ("as first seen this session" .. SEP) or "")
                .. "name it in its cog to say it in chat|r" .. SEP .. small
            end
            if K.Has(look.tex) then pcall(r.icon.SetTexture, r.icon, look.tex) end
          end
        end
        r.small:SetPoint("TOPLEFT", 78, -(10 + nameH))
        local sh = Look.Tall(r.small, small, width - 78, 3)
        if line.untimed then
          -- (melee and damage with no cast: nothing to time, so no call)
        elseif own then
          r.btn:ClearAllPoints(); r.btn:SetPoint("TOPLEFT", bx, 0); r.btn:Show()
          dressCall(r.btn, act, mark)
        elseif act or mark then
          -- (a timeline you were sent is read, not changed: its call is words)
          r.offWords:ClearAllPoints(); r.offWords:SetPoint("TOPLEFT", bx + 8, -6)
          r.offWords:SetText(WHITE .. callWords(act, mark) .. "|r"); r.offWords:Show()
        end
        if own then r.cog:ClearAllPoints(); r.cog:SetPoint("TOPLEFT", cx, 0); r.cog:Show() end
        h = math.max(36, 10 + nameH + sh + 4)
      end
    end
    r:SetHeight(h)
    r:Show()
    if open then openH = h end
    y = y + h
  end
  if own and (rows.gone or 0) > 0 then
    -- (what was taken off the recording, and the way back)
    n = n + 1
    local r = row(n)
    dress(r, "line")
    r.line = nil
    r:ClearAllPoints(); r:SetPoint("TOPLEFT", 0, -y); r:SetWidth(width)
    r.at:SetText(""); showIcon(r.icon, false)
    r.name:SetWidth(bx - 84); r.name:SetHeight(14)
    order[#order + 1] = r
    r.name:SetText(rows.gone .. (rows.gone == 1 and " use taken off" or " uses taken off")); Look.Color(r.name, C.DIM)
    r.small:SetText("")
    if not W.backBtn then W.backBtn = button(W.child, "Bring back", 96, function() W.BringBack() end, "bring back what was taken off") end
    W.backBtn:ClearAllPoints(); W.backBtn:SetPoint("TOPLEFT", r, "TOPLEFT", bx, -2); W.backBtn:Show()
    r:SetHeight(28)
    r:Show()
    y = y + 28
  end
  if own then
    -- (the last line: when a call is said, and that what is missing can be added)
    n = n + 1
    local r = row(n)
    dress(r, "line")
    r.line = nil
    r:ClearAllPoints(); r:SetPoint("TOPLEFT", 0, -y); r:SetWidth(width)
    r.at:SetText(""); showIcon(r.icon, false); r.name:SetText("")
    r.small:ClearAllPoints(); r.small:SetPoint("TOPLEFT", 78, -8)
    order[#order + 1] = r
    local hh = Look.Tall(r.small, "A call is said " .. tostring(P.Get(m).lead or 5) .. " s before its line when its time is known; else a debuff or an instant as it lands, "
      .. "a cast as it begins when it can only be that cast. Something the addon missed? Add a spell by its id.", width - 78, 4)
    r:SetHeight(hh + 14)
    r:Show()
    y = y + hh + 14
  end
  for i = n + 1, #W.rows do W.rows[i]:Hide() end
  for i = ns + 1, #W.slims do W.slims[i]:Hide() end
  W.scroll:Fit(math.max(10, y), W.viewH)
  if fresh and openY then W.scroll:Reveal(openY, openH or 0, W.viewH) end
end

----------------------------------------------------------------------------
-- the Last pull view: what happened, in order, in the same columns. A cast's first line carries that ability's own
-- button; a mark, enemies appearing or raid-wide damage with no cast can become a reminder where it stands
----------------------------------------------------------------------------
-- the stretch of the last pull a moment fell in: the phase that had begun last (false: from the pull) and when it began
local function stretchOf(m, t)
  local id, t0 = false, 0
  local lp = type(m.lastPull) == "table" and m.lastPull or nil
  for _, cut in ipairs(P.Cuts(m, lp and lp.lines or {})) do
    if cut.t <= t then id, t0 = cut.id, cut.t end
  end
  return id, t0
end
-- a reminder of yours within a second of a moment of the last pull, in the same stretch
local function reminderNear(m, t)
  local id, t0 = stretchOf(m, t)
  for _, ev in ipairs(P.Get(m).events) do
    if (ev.phase or false) == id and math.abs(ev.at - (t - t0)) <= 1 then return true end
  end
  return false
end
function W.LastModel(m)
  local lp = type(m.lastPull) == "table" and m.lastPull or nil
  local rows, seen = {}, {}
  for i, line in ipairs(lp and lp.lines or {}) do
    local row1 = { kind = "last", line = line, index = i }
    if line.k and not (line.dead or line.mark or line.phase or line.adds or line.frames or line.wide) then
      row1.a = abilityByK(m, line.k)
      row1.first = row1.a ~= nil and not seen[line.k]
      seen[line.k] = true
    end
    rows[#rows + 1] = row1
  end
  return rows, lp
end
local function lastWords(m, row1)
  local line = row1.line
  if line.dead then return line.dead .. " died" .. (line.amount and (SEP .. K.Amount(line.amount) .. " " .. (K.School(line.school) or "damage")) or ""), nil, C.BAD end
  if line.wide then
    return (K.School(line.school) or "Damage") .. " damage, no cast seen",
      "hit " .. line.wide .. " of you for ~" .. K.Amount(line.avg) .. (line.times > 1 and (", " .. line.times .. " times over " .. K.Secs(line.over) .. " s") or ""), C.TEAL
  end
  if line.phase then return line.phase .. " began", nil, C.WHITE end
  if line.mark then return line.mark == "Mark" and "Your mark" or ("Your mark: " .. line.mark), nil, C.PINK end
  if line.adds or line.frames then
    return line.adds and K.AddsWords(line) or "The boss frames changed", nil, C.TEAL
  end
  local a = row1.a
  local s = a and P.Ability(m, a) or nil
  local name = a and ((s and s.label) or W.AbilityName(a)) or "An ability no longer kept"
  -- (a debuff it put on one of you: on whom, how many of you, how many times over; named when the line is the cast
  -- that put it there and not the debuff itself)
  local on = ""
  if line.who or line.on or line.st then
    local who = line.who and ((line.role == "tank" and "tank " or line.role == "healer" and "healer " or "") .. line.who) or nil
    if who and line.on then who = who .. " +" .. (line.on - 1) elseif not who then who = line.on and (line.on .. " of you") or "one of you" end
    local deb = line.deb and line.deb ~= name and (line.deb .. " ") or ""
    on = SEP .. deb .. "on " .. who .. (line.st and (" (" .. line.st .. ")") or "")
  end
  return name .. ((line.n or 1) > 1 and ("  x" .. line.n) or "") .. on, nil, row1.first and C.WHITE or C.DIM
end
local function reminderName(line)
  return (line.adds and "Adds") or (line.frames and "Boss change") or (line.wide and ((K.School(line.school) or "Raid") .. " damage"))
    or (line.mark ~= "Mark" and line.mark) or ""
end
-- "Add a reminder": on a bar, a new reminder under it, counted from it; on a line of the last pull, that very line
-- as a reminder, at its time in the stretch it fell in, with its words
function W.AddPressed(line)
  local m = mob()
  if not (m and line) then return end
  if line.lastLine then
    local id, t0 = stretchOf(m, line.lastLine.t)
    W.NewReminder(id, math.floor(line.lastLine.t - t0 + 0.5), reminderName(line.lastLine), line.index)
  elseif line.note then
    -- (a moment of the recording, as a reminder at its time in its stretch)
    W.NewReminder(line.phaseId or false, math.floor((line.at or 0) + 0.5), reminderName(line.note))
  else
    W.NewReminder(line.phase and line.phase.id or false)
  end
end
-- A kill's two measures, side by side: what the group did to the boss by the game's meter, and its health as read
-- before that very pull. Nothing is concluded from them (the difference is healing, or an absorb, or the last
-- blow's overkill, or a second creature of its name: the game shows an addon none of these): the one who writes the
-- tactic reads both. nil where either is missing
function W.KillWords(m, lp)
  if not (lp and lp.kill and m.boss and type(lp.took) == "number" and type(lp.hp) == "number" and lp.hp > 0) then return nil end
  return "The kill took " .. K.Amount(lp.took) .. " by the game's meter. " .. m.name .. "'s full health, read out of the fight: " .. K.Amount(lp.hp) .. "."
end
local function paintLast(m)
  local width = RW()
  local rows, lp = W.LastModel(m)
  -- (a reminder being made from a line of a pull that is no longer the last one: let go, its line is gone)
  if W.open and W.open.kind == "new" and W.open.last and W.open.pull ~= lp then W.open, W.err = nil, nil end
  W.model = rows
  local bx = width - BTN - 26
  local y, n, ns = 0, 0, 0
  local fresh, openY, openH = W.fill, nil, nil
  W.HideLists("rows")
  W.ed:Hide()
  local own = not m.shared
  local order = {}
  W.order = order
  -- (a kill: what it took and the boss's health before it, both as measured, said first)
  local healed = W.KillWords(m, lp)
  if healed then
    n = n + 1
    local r = row(n)
    order[#order + 1] = r
    dress(r, "line")
    r.line = nil
    r:ClearAllPoints(); r:SetPoint("TOPLEFT", 0, 0); r:SetWidth(width)
    r.at:SetText(""); showIcon(r.icon, false)
    r.name:SetText("")
    r.small:ClearAllPoints(); r.small:SetPoint("TOPLEFT", 78, -6)
    local hh = Look.Tall(r.small, TEAL .. healed .. "|r", width - 78, 3)
    r:SetHeight(hh + 12)
    r:Show()
    y = hh + 12
  end
  for _, row1 in ipairs(rows) do
    local line = row1.line
    local making = W.open and W.open.kind == "new" and W.open.last == row1.index
    local words, small, color = lastWords(m, row1)
    -- (a later use of an ability whose first line stands above: a slim row, as on the timeline)
    local slim = row1.a ~= nil and not row1.first and not making and not small
    local r
    if slim then ns = ns + 1; r = slimRow(ns) else n = n + 1; r = row(n) end
    order[#order + 1] = r
    r:ClearAllPoints()
    r:SetPoint("TOPLEFT", 0, -y)
    r:SetWidth(width)
    local h
    if slim then
      local a = row1.a
      local s = P.Ability(m, a)
      -- (this cast's own, as the game showed it)
      local shown, look, loose = shownFor(m, a, s, line)
      r.spell, r.hid, r.aura, r.who = a.kind ~= "melee" and a.id or nil, shown and shown.id, a.aura, nil
      r.noid, r.loose, r.cands = (not a.id and a.kind ~= "melee") or nil, loose, a.cands
      if r.offWords then r.offWords:Hide() end
      if r.drop then r.drop:Hide() end
      if r.add then r.add:Hide() end
      r.at:SetText(K.Clock(line.t)); Look.Color(r.at, C.DIM)
      r.name:SetWidth(bx - 84)
      r.name:SetText(words); Look.Color(r.name, color)
      showIcon(r.icon, true)
      r.icon:SetTexture(abilityIcon(a, s))
      if look then
        if K.Has(look.name) then pcall(r.name.SetText, r.name, look.name) end
        if K.Has(look.tex) then pcall(r.icon.SetTexture, r.icon, look.tex) end
      end
      r.line = { a = a, last = row1 }
      local act, mark = s and s.act or nil, s and P.Mark(s.mark) or nil
      if own and P.CanTime(a) and (act or mark) then
        local w = slimWords(r)
        w:ClearAllPoints(); w:SetPoint("TOPLEFT", bx + 8, -5)
        w:SetText(callWords(act, mark)); w:Show()
      end
      h = 22
    else
    dress(r, "line")
    r.at:SetText(K.Clock(line.t)); Look.Color(r.at, C.INK)
    r.name:SetWidth(bx - 84); r.name:SetHeight(14)
    r.name:SetText(words); Look.Color(r.name, color)
    r.icon:ClearAllPoints(); r.icon:SetSize(18, 18); r.icon:SetPoint("TOPLEFT", 51, -3)
    local a = row1.a
    local s = a and P.Ability(m, a) or nil
    showIcon(r.icon, a ~= nil)
    if a then
      r.icon:SetTexture(abilityIcon(a, s))
      -- (a cast the game's meter never named: as its cast bar called it, drawn; its count is then left out)
      local shown, look, loose = shownFor(m, a, s, line)
      if look then
        if K.Has(look.name) then pcall(r.name.SetText, r.name, look.name) end
        if K.Has(look.tex) then pcall(r.icon.SetTexture, r.icon, look.tex) end
      end
      r.spell, r.hid, r.aura, r.cands, r.loose = a.kind ~= "melee" and a.id or nil, shown and shown.id, a.aura, a.cands, loose
      r.noid = (not a.id and a.kind ~= "melee" and a.kind ~= "nocast") or nil
    elseif line.adds and type(line.who) == "table" then
      r.who = line.who
    end
    r.small:ClearAllPoints(); r.small:SetPoint("TOPLEFT", 78, -21); r.small:SetWidth(width - 78); r.small:SetHeight(13)
    r.small:SetText(small or "")
    h = small and 38 or 24
    r.line = { a = a, last = row1 }
    if making then
      -- (this very line, as a reminder being made: its time and its words filled in)
      r.tint:Show(); r.edge:Show()
      r.name:SetText(""); r.small:SetText(""); r.at:SetText("")
      showIcon(r.icon, true); r.icon:SetTexture(NOTE)
      r.spell, r.hid, r.aura, r.who, r.noid, r.loose, r.cands = nil, nil, nil, nil, nil, nil, nil
      r.line = { new = true }
      r.btn:ClearAllPoints(); r.btn:SetPoint("TOPLEFT", bx, 0); r.btn:Show()
      dressCall(r.btn, W.open.act, P.Mark(W.open.mark))
      h = paintEditor(r, m, { new = true }, width)
      openY, openH = y, h
    elseif a and own and P.CanTime(a) then
      local act, mark = s and s.act or nil, s and P.Mark(s.mark) or nil
      if row1.first then
        r.btn:ClearAllPoints(); r.btn:SetPoint("TOPLEFT", bx, -1); r.btn:Show()
        dressCall(r.btn, act, mark)
      elseif act or mark then
        r.offWords:ClearAllPoints(); r.offWords:SetPoint("TOPLEFT", bx + 8, -5)
        r.offWords:SetText(callWords(act, mark)); r.offWords:Show()
      end
    elseif own and (line.mark or line.adds or line.frames or line.wide) then
      if reminderNear(m, line.t) then
        r.offWords:ClearAllPoints(); r.offWords:SetPoint("TOPLEFT", bx + 8, -5)
        r.offWords:SetText(PINK .. "on your timeline|r"); r.offWords:Show()
      else
        -- (the bar's button, here: this line becomes a reminder where it stands)
        r.add:ClearAllPoints(); r.add:SetPoint("TOPLEFT", bx, -1); r.add:Show()
        r.line = { lastLine = line, index = row1.index }
      end
    end
    end
    r:SetHeight(h)
    r:Show()
    y = y + h
  end
  -- (the last line: how a mark is made)
  n = n + 1
  local r = row(n)
  order[#order + 1] = r
  dress(r, "line")
  r.line = nil
  r:ClearAllPoints(); r:SetPoint("TOPLEFT", 0, -y); r:SetWidth(width)
  r.at:SetText(""); showIcon(r.icon, false)
  r.name:SetText("")
  r.small:ClearAllPoints(); r.small:SetPoint("TOPLEFT", 78, -6)
  local hh = Look.Tall(r.small, lp and ((lp.thin and "A long pull: of what landed most often, every second line is left out here. " or "")
      .. "Mark a moment in a fight with /ccombat mark, or its key.")
    or "No pull kept yet. After the next fight with it, what happened shows here in order.", width - 78, 3)
  r:SetHeight(hh + 12)
  r:Show()
  for i = n + 1, #W.rows do W.rows[i]:Hide() end
  for i = ns + 1, #W.slims do W.slims[i]:Hide() end
  W.scroll:Fit(math.max(10, y + hh + 12), W.viewH)
  if fresh and openY then W.scroll:Reveal(openY, openH or 0, W.viewH) end
  -- (the pull's summary stands where "Add a phase" does on the timeline)
  if lp then
    local dead = 0
    for _, l in ipairs(lp.lines) do if l.dead then dead = dead + 1 end end
    local others = 0
    for _ in pairs(lp.from or {}) do others = others + 1 end
    local isIt = type(m.rec) == "table" and m.rec.when == lp.when
    W.useLast:SetShown(own and not isIt)
    W.sum:ClearAllPoints()
    W.sum:SetPoint("TOPRIGHT", (own and not isIt) and -138 or -20, -55)
    W.sum:SetWidth(width - ((own and not isIt) and 328 or 210))
    W.sum:SetText((isIt and "The timeline" .. SEP or "") .. (lp.kill and "Kill in " or (m.boss and "Wipe after " or "Fight of ")) .. K.Clock(lp.dur)
      .. (type(lp.took) == "number" and (SEP .. "took " .. K.Amount(lp.took)) or "")
      .. (dead > 0 and (SEP .. dead .. (dead == 1 and " death" or " deaths")) or "")
      .. (others > 0 and (SEP .. "with what " .. others .. (others == 1 and " other saw" or " others saw")) or ""))
  else
    W.sum:SetText("")
    W.useLast:Hide()
  end
end

----------------------------------------------------------------------------
-- the frame
----------------------------------------------------------------------------
local LEADS = { { 3, "3 s before" }, { 5, "5 s before" }, { 8, "8 s before" }, { 10, "10 s before" } }
local function hairline(parent)
  local t = Look.Fill(parent, "ARTWORK", C.LINE)
  t:SetHeight(1)
  return t
end
local function build()
  local st = K.Settings()
  local size = type(st.win) == "table" and st.win or {}
  W.w = math.max(BASE_W, math.min(1200, tonumber(size[1]) or BASE_W))
  W.h = math.max(BASE_H, math.min(900, tonumber(size[2]) or BASE_H))
  local f = Look.Frame("Frame", "CuteCombatWindow", UIParent)
  W.frame = f
  f:SetSize(W.w, W.h)
  f:SetPoint("CENTER")
  f:SetFrameStrata("HIGH")
  if f.SetToplevel then f:SetToplevel(true) end
  f:SetMovable(true)
  f:EnableMouse(true)
  f:SetClampedToScreen(true)
  Look.Skin(f, C.BG)
  f:Hide()
  f:SetScript("OnHide", function()
    if W.picker then W.picker:Hide() end
    if W.copyBox then W.copyBox:Hide() end
  end)
  if UISpecialFrames then UISpecialFrames[#UISpecialFrames + 1] = "CuteCombatWindow" end
  -- the header: it drags the window; the name at its left, the close at its right
  local head = CreateFrame("Frame", nil, f)
  W.head = head
  head:SetPoint("TOPLEFT", 1, -1)
  head:SetPoint("TOPRIGHT", -1, -1)
  head:SetHeight(HEAD - 1)
  head:EnableMouse(true)
  head:RegisterForDrag("LeftButton")
  head:SetScript("OnDragStart", function() f:StartMoving() end)
  head:SetScript("OnDragStop", function() f:StopMovingOrSizing() end)
  head.fill = Look.Fill(head, "BACKGROUND", C.PANEL)
  head.fill:SetAllPoints()
  head.logo = head:CreateTexture(nil, "ARTWORK")
  head.logo:SetSize(20, 20)
  head.logo:SetPoint("LEFT", 8, 0)
  head.logo:SetTexture("Interface\\AddOns\\CuteCombat\\art\\logo.png")
  head.title = label(head, "title")
  head.title:SetPoint("LEFT", 34, 0)
  head.title:SetText("Cute Combat")
  head.rule = hairline(head)
  head.rule:SetPoint("BOTTOMLEFT", 0, 0)
  head.rule:SetPoint("BOTTOMRIGHT", 0, 0)
  W.close = CreateFrame("Button", nil, head)
  W.close:SetSize(22, 22)
  W.close:SetPoint("RIGHT", -4, 0)
  W.close.x = label(W.close, "ink", "CENTER")
  W.close.x:SetPoint("CENTER", 0, 1)
  W.close.x:SetText("x")
  Look.Color(W.close.x, C.DIM)
  W.close.hi = W.close:CreateTexture(nil, "HIGHLIGHT")
  W.close.hi:SetAllPoints()
  W.close.hi:SetColorTexture(1, 1, 1, 0.1)
  W.close:SetScript("OnClick", function() f:Hide() end)
  -- (its corner: drag it and the list takes the room)
  if f.SetResizable then f:SetResizable(true) end
  if f.SetResizeBounds then f:SetResizeBounds(BASE_W, BASE_H, 1200, 900) end
  local grip = CreateFrame("Button", nil, f)
  W.grip = grip
  grip:SetSize(14, 14)
  grip:SetPoint("BOTTOMRIGHT", -1, 1)
  grip.tex = grip:CreateTexture(nil, "OVERLAY")
  grip.tex:SetAllPoints()
  grip.tex:SetTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
  if grip.tex.SetDesaturated then grip.tex:SetDesaturated(true) end
  grip:SetScript("OnMouseDown", function() if f.StartSizing then f:StartSizing("BOTTOMRIGHT") end end)
  grip:SetScript("OnMouseUp", K.Safe(function()
    f:StopMovingOrSizing()
    W.Resized(f.GetWidth and f:GetWidth(), f.GetHeight and f:GetHeight())
  end, "the window's size"))

  -- the damage meter's notice, only while the game's meter is off: a strip under the header; the rest moves down by it
  local nt = CreateFrame("Frame", nil, f)
  W.notice = nt
  nt:SetPoint("TOPLEFT", 10, -(HEAD + 4))
  nt:SetPoint("TOPRIGHT", -10, -(HEAD + 4))
  nt:SetHeight(26)
  nt.back = Look.Fill(nt, "BACKGROUND", C.PANEL2)
  nt.back:SetAllPoints()
  nt.bar = Look.Fill(nt, "ARTWORK", C.WARN)
  nt.bar:SetWidth(2)
  nt.bar:SetPoint("TOPLEFT", 0, 0)
  nt.bar:SetPoint("BOTTOMLEFT", 0, 0)
  nt.text = label(nt, "small")
  nt.text:SetPoint("LEFT", 10, 0)
  nt.text:SetText("The game's damage meter is off: spells stay unnamed and whose melee was whose is not known.")
  nt.text.mayCut = true
  nt.on = button(nt, "Turn it on", 84, function() K.Meter.TurnOn(); W.Refresh() end, "the damage meter: turn it on")
  nt.on:SetPoint("RIGHT", -2, 0)
  nt:Hide()
  local body = CreateFrame("Frame", nil, f)
  W.body = body

  -- left: search, the filter, the mobs, Options and Forget
  local search = edit(body, 100, 30, "Search")
  W.searchBox = search
  search:SetPoint("TOPLEFT", 10, -8)
  search:SetScript("OnTextChanged", K.Safe(function(self)
    W.search = self:GetText()
    self.Hint()
    -- (a search changes the list at the left only; the rest is painted again only if what is chosen had to change)
    local was = W.key
    W.PaintList()
    if W.key ~= was then W.Refresh() end
  end, "search"))
  W.filterBtn = valueButton(body, 76, function(self)
    choose(self, FILTER_MENU, function() return W.filter end, function(v) leave(); W.filter = v; W.key = nil end)
  end, "the filter")
  W.filterBtn:SetPoint("TOPLEFT", 116, -7)
  W.list = Look.Scroll(body)
  W.list:SetPoint("TOPLEFT", 10, -36)
  W.list:SetPoint("BOTTOMLEFT", 10, 40)
  W.list:SetWidth(LIST - 28)
  W.listChild = W.list.child
  W.listChild:SetWidth(LIST - 28)
  W.split = Look.Fill(body, "ARTWORK", C.LINE)
  W.split:SetWidth(1)
  W.split:SetPoint("TOPLEFT", LIST + 8, 0)
  W.split:SetPoint("BOTTOMLEFT", LIST + 8, 0)
  W.optBtn = button(body, "Options", 62, function()
    leave()
    W.view = W.view == "opt" and (W.back or "time") or "opt"
    W.Refresh()
  end, "options")
  W.optBtn:SetPoint("BOTTOMLEFT", 10, 10)
  local function forgetNow(key)
    if not key then return end
    local runId = type(key) == "string" and tonumber(key:match("^run:(%d+)$"))
    if runId then K.Runs.RemoveRun(runId)
    elseif K.DB().mobs[key] then L.Forget(K.DB(), key) else K.Share.DB()[key] = nil end
    if W.key == key then W.key = nil end
    W.open = nil
    W.Refresh()
  end
  W.ForgetNow = forgetNow
  if StaticPopupDialogs then
    StaticPopupDialogs.CUTECOMBAT_FORGET_ONE = {
      text = "Forget %s? What it taught and your timeline for it go.", button1 = YES or "Yes", button2 = NO or "No",
      OnAccept = K.Safe(function(_, key) forgetNow(key) end, "forget one"),
      timeout = 0, whileDead = true, hideOnEscape = true,
    }
  end
  if StaticPopupDialogs then
    StaticPopupDialogs.CUTECOMBAT_FORGET_RUN = {
      text = "Forget the pull log of %s? What was learned there and your timelines stay.", button1 = YES or "Yes", button2 = NO or "No",
      OnAccept = K.Safe(function(_, key) forgetNow(key) end, "forget a run"),
      timeout = 0, whileDead = true, hideOnEscape = true,
    }
  end
  W.forget = button(body, "Forget this one", 116, function()
    local rn = run()
    local m = rn and { name = K.Runs.Name(rn) } or mob()
    if not m then return end
    if type(StaticPopup_Show) == "function" and StaticPopupDialogs then
      -- (the key rides along as the dialog's data: the answer is for the one asked about, whatever is chosen by then)
      StaticPopup_Show(rn and "CUTECOMBAT_FORGET_RUN" or "CUTECOMBAT_FORGET_ONE", m.name, nil, W.key)
    else
      forgetNow(W.key)
    end
  end, "forget")
  W.forget:SetPoint("BOTTOMLEFT", 76, 10)

  -- right: who it is, the views, the list, the band
  W.name = label(body, "big"); W.name:SetPoint("TOPLEFT", RX, -8); W.name.mayCut = true
  W.who = label(body, "dim"); W.who:SetPoint("TOPLEFT", RX, -31); W.who.mayCut = true
  local function view(v) return function() leave(); W.view = v; W.Refresh() end end
  W.tabTime = Look.Tab(body, "Timeline", 66, view("time"), "the timeline")
  W.tabTime:SetPoint("TOPLEFT", RX, -50)
  W.tabLast = Look.Tab(body, "Last pull", 66, view("last"), "the last pull")
  W.tabLast:SetPoint("TOPLEFT", RX + 70, -50)
  W.tabTac = Look.Tab(body, "Tactic", 56, view("tac"), "the tactic")
  W.tabTac:SetPoint("TOPLEFT", RX + 140, -50)
  W.addPhase = button(body, "Add a phase", 100, function(self) W.PhaseMenu(self) end, "add a phase")
  W.addPhase:SetPoint("TOPRIGHT", -20, -50)
  W.addSpell = button(body, "Add a spell", 92, function() W.NewSpell() end, "add a spell")
  W.addSpell:SetPoint("TOPRIGHT", -126, -50)
  W.sum = label(body, "dim", "RIGHT")
  W.sum:SetPoint("TOPRIGHT", -20, -55)
  -- (the Last pull: this pull as the timeline's recording from here on)
  W.useLast = button(body, "Use as timeline", 112, function() W.UseLast() end, "use the last pull as the timeline")
  W.useLast:SetPoint("TOPRIGHT", -20, -50)
  W.useLast:Hide()
  W.sum.mayCut = true
  W.tabRule = hairline(body)
  W.tabRule:SetPoint("TOPLEFT", RX, -73)
  W.tabRule:SetPoint("TOPRIGHT", -20, -73)
  W.leader = label(body, "pink")
  W.leader:SetPoint("TOPLEFT", RX, -79)
  W.leader.mayCut = true
  W.empty = label(body, "dimtext", "LEFT", true)
  W.empty:SetPoint("TOPLEFT", RX, -84)
  W.empty:SetText("Nothing here yet. Fight a mob or a boss: it shows here after the fight.")
  W.empty.mayCut = true
  W.scroll = Look.Scroll(body)
  W.child = W.scroll.child
  buildEditor()
  -- (the options: their own page in the list's place)
  W.optScroll = Look.Scroll(body)
  W.optScroll:SetPoint("TOPLEFT", RX, -56)
  W.optScroll:SetPoint("BOTTOMRIGHT", -20, 12)
  W.optBox = W.optScroll.child
  W.BuildOptions(W.optBox)
  W.BuildTactic(body)

  -- the band: what belongs to the whole timeline
  local band = CreateFrame("Frame", nil, body)
  W.band = band
  band:SetPoint("BOTTOMLEFT", RX - 4, 8)
  band:SetPoint("BOTTOMRIGHT", -16, 8)
  band:SetHeight(46)
  band.rule = hairline(band)
  band.rule:SetPoint("TOPLEFT", 4, 0)
  band.rule:SetPoint("TOPRIGHT", -4, 0)
  band.state = label(band, "dim", "RIGHT")
  band.state:SetPoint("TOPRIGHT", -4, -5)
  band.state.mayCut = true
  local function plan() local m = mob(); return m and P.Get(m) or {} end
  band.warn = tick(band, "Warn me", function() return plan().warn end, function(v) plan().warn = v end, "the timeline: warn me", function() W.Refresh() end)
  band.warn:SetPoint("BOTTOMLEFT", 4, 5)
  band.lead = valueButton(band, 100, function(self)
    choose(self, LEADS, function() return plan().lead end, function(v) plan().lead = v; local m = mob(); if m and not m.shared then P.Touch(m) end end)
  end, "the timeline: how early")
  band.lead:SetPoint("BOTTOMLEFT", 86, 2)
  band.chat = tick(band, "Say calls in raid chat", function() return plan().chat end, function(v) plan().chat = v end, "the timeline: say it in chat",
    function() W.Refresh() end)
  band.chat:SetPoint("BOTTOMLEFT", 198, 5)
  band.send = button(band, "Send timeline", 104, function()
    local m = mob()
    if not m then return end
    leave()
    local ok, n = K.Share.Send(m)
    W.note, W.noteUntil, W.noteGood = (not ok) and n or nil, (not ok) and (K.Now() + 8) or nil, nil
    W.Refresh()
  end, "the timeline: send")
  band.send:SetPoint("BOTTOMRIGHT", -4, 2)
end
function W.Resized(w, h)
  if type(w) ~= "number" or type(h) ~= "number" then return end
  W.w = math.max(BASE_W, math.min(1200, math.floor(w + 0.5)))
  W.h = math.max(BASE_H, math.min(900, math.floor(h + 0.5)))
  K.Settings().win = { W.w, W.h }
  W.frame:SetSize(W.w, W.h)
  W.Refresh()
end

local function mobRow(i)
  local r = W.mobRows[i]
  if r then return r end
  r = CreateFrame("Button", nil, W.listChild)
  r:SetSize(LIST - 28, 32)
  r:SetPoint("TOPLEFT", 0, -(i - 1) * 34)
  r.sel = r:CreateTexture(nil, "BACKGROUND")
  r.sel:SetAllPoints()
  r.sel:SetColorTexture(1, 1, 1, 0.06)
  r.bar = Look.Fill(r, "ARTWORK", C.PINK)
  r.bar:SetWidth(2)
  r.bar:SetPoint("TOPLEFT", 0, 0)
  r.bar:SetPoint("BOTTOMLEFT", 0, 0)
  local hi = r:CreateTexture(nil, "HIGHLIGHT")
  hi:SetAllPoints()
  hi:SetColorTexture(1, 1, 1, 0.05)
  r.name = label(r, "text")
  r.name:SetPoint("TOPLEFT", 8, -3)
  r.name:SetWidth(LIST - 40)
  r.name.mayCut = true
  r.sub = label(r, "dim")
  r.sub:SetPoint("TOPLEFT", r.name, "BOTTOMLEFT", 0, -1)
  r.sub:SetWidth(LIST - 40)
  r.sub.mayCut = true
  r:SetScript("OnClick", K.Safe(function(self)
    leave()
    W.key = self.key
    if W.view == "opt" then W.view = W.back or "time" end
    W.Refresh()
  end, "pick a mob"))
  W.mobRows[i] = r
  return r
end

-- the list at the left: the mobs and bosses the filter and the search leave, the chosen one marked. What is chosen
-- stays while it still exists; else the first mob is (a run of pulls only when there is nothing else)
function W.PaintList()
  if not (W.frame and W.frame:IsShown()) then return end
  local mobs = sortedMobs()
  if not (W.key and (mob() or run())) then
    W.key = nil
    for _, x in ipairs(mobs) do if not x.run then W.key = x.key break end end
    W.key = W.key or (mobs[1] and mobs[1].key) or nil
    W.open = nil
  end
  for i, m in ipairs(mobs) do
    local r = mobRow(i)
    r.key = m.key
    r.name:SetText(m.run and ("Pulls: " .. m.name) or m.name)
    local sub = mobLine(m)
    if m.run then r.sub:SetText(#m.run.pulls .. (#m.run.pulls == 1 and " pull" or " pulls") .. (m.run.kind == "world" and ", out in the world" or ""))
    elseif m.shared then r.sub:SetText("Timeline from " .. tostring(m.from or "your group"))
    else r.sub:SetText((sub ~= "" and (sub .. ", ") or "") .. m.pulls .. (m.pulls == 1 and " pull" or " pulls") .. (P.Has(m) and ", your timeline" or "")) end
    r.sel:SetShown(m.key == W.key); r.bar:SetShown(m.key == W.key)
    r:Show()
  end
  for i = #mobs + 1, #W.mobRows do W.mobRows[i]:Hide() end
  W.list:Fit(math.max(10, #mobs * 34), (W.bodyH or (W.h - HEAD)) - 76)
  W.filterBtn:SetText(textOf(FILTERS, W.filter))
end

-- the words of the state line: what became of the last send (or of the tactic just posted)
local function stateWords(m, sends)
  if W.note and W.noteUntil and K.Now() < W.noteUntil then return W.noteGood and W.note or (RED .. W.note .. "|r") end
  if not m or m.shared then return "" end
  if K.InRaid() and not K.Leads() then return "Only the raid's leader and assistants send a timeline. Yours still warns you." end
  if not sends then return "" end
  local p = P.Get(m)
  local last = K.Share.last[m.key]
  local auto = K.Settings().autoSend and (SEP .. "goes by itself after a change") or ""
  if not last then return "Not sent yet" .. auto end
  if last.state == "failed" then return RED .. "Version " .. last.ver .. " was refused. Send it again.|r" end
  if last.state == "sending" then
    return "Version " .. last.ver .. (K.Share.waiting and " waits: the game takes no messages right now" or " is on its way")
  end
  if (p.edited or 0) > (last.when or 0) and last.when then return "Changed since version " .. last.ver .. auto end
  return "Version " .. last.ver .. " went out" .. auto
end

function W.Refresh(key)
  local f = W.frame
  if not f then return end
  if key and key ~= W.key then
    -- (a line open on the mob that was chosen is that mob's: kept if it can be, let go, before another is chosen)
    leave()
    W.open, W.err, W.fill = nil, nil, nil
    W.key = key
  end
  -- (a reminder being made from a line of a pull that is no longer the last one: let go, whatever view shows)
  if W.open and W.open.last then
    local m0 = mob()
    if not m0 or m0.lastPull ~= W.open.pull then W.open, W.err = nil, nil end
  end
  if not f:IsShown() then return end
  local st = K.Meter.State()
  local N = (st.on == false and not st.unavailable and not st.missing) and 32 or 0
  W.notice:SetShown(N > 0)
  W.body:ClearAllPoints()
  W.body:SetPoint("TOPLEFT", 0, -(HEAD + N))
  W.body:SetPoint("BOTTOMRIGHT", 0, 0)
  local bodyH = W.h - HEAD - N
  W.bodyH = bodyH
  local width = RW()
  W.PaintList()

  local opt = W.view == "opt"
  if not opt then W.back = W.view end
  local rn = (not opt) and run() or nil
  local m = (not opt and not rn) and mob() or nil
  Look.Color(W.optBtn.label, opt and C.PINK or C.INK)
  W.forget:SetShown(not opt and (m ~= nil or rn ~= nil))
  W.optScroll:SetShown(opt)
  if not opt then W.optScroll.bar:Hide() end
  local list = not opt and (m ~= nil or rn ~= nil)
  W.scroll:SetShown(list)
  if not list then W.scroll.bar:Hide() end
  W.band:SetShown(m ~= nil)
  W.empty:SetShown(not opt and not m and not rn)
  -- (a timeline you were sent has no last pull of its own; it is read, so its tactic is its list)
  if m and m.shared and W.view ~= "time" then W.view = "time" end
  -- (another list, another mob's or another view's: it is read from its top, not from where the last one was left)
  local showing = tostring(W.key) .. "|" .. tostring(W.view)
  if W.showing ~= showing then
    W.showing = showing
    W.scroll.bar:SetValue(0)
  end
  local v = W.view
  W.tabTime:SetShown(m ~= nil); W.tabLast:SetShown(m ~= nil and not m.shared); W.tabTac:SetShown(m ~= nil and not m.shared)
  W.tabTime:On(v == "time"); W.tabLast:On(v == "last"); W.tabTac:On(v == "tac")
  W.tabRule:SetShown(m ~= nil)
  W.addPhase:Hide(); W.addSpell:Hide(); W.sum:Hide(); W.leader:Hide(); W.useLast:Hide()
  if W.report then W.report:SetShown(opt and true or false) end
  W.TacticBar(false)
  W.name:SetWidth(width); W.who:SetWidth(width); W.leader:SetWidth(width); W.empty:SetWidth(width)
  W.child:SetWidth(width)
  if opt then
    W.name:SetText("Options"); W.who:SetText("Cute Combat " .. K.version)
    W.viewH = bodyH - 68
    W.PaintOptions()
    return
  end
  if rn then
    W.name:SetText(K.Runs.Name(rn))
    W.who:SetText(#rn.pulls .. (#rn.pulls == 1 and " pull" or " pulls") .. (rn.kind == "world" and ", the zone's last fights" or ", in order"))
    W.scroll:ClearAllPoints()
    W.scroll:SetPoint("TOPLEFT", RX, -56)
    W.scroll:SetPoint("BOTTOMRIGHT", -20, 12)
    W.viewH = bodyH - 68
    W.PaintRun(rn)
    return
  end
  if not m then
    W.name:SetText(""); W.who:SetText("")
    W.HideLists()
    return
  end
  W.name:SetText(m.name)
  if m.shared then
    W.who:SetText("A timeline from " .. tostring(m.from or "your group") .. ", version " .. tostring(m.ver or 1) .. SEP .. "you have not fought this yet")
  else
    local who = mobLine(m)
    -- (its health, as read before its latest fight)
    local hp = L.Health(m)
    if hp then who = (who ~= "" and (who .. ", ") or "") .. K.Amount(hp) .. " health" end
    local seen = m.pulls .. (m.pulls == 1 and " pull" or " pulls") .. ", " .. K.Clock(m.secs) .. " watched"
    local where = {}
    if m.zone then where[#where + 1] = m.sub and (m.zone .. ", " .. m.sub) or m.zone end
    if m.biomes and #m.biomes > 0 then where[#where + 1] = table.concat(m.biomes, ", ") end
    W.who:SetText((who ~= "" and (who .. SEP) or "") .. seen .. (#where > 0 and (SEP .. table.concat(where, SEP)) or ""))
  end
  -- the line above the list: your leader's timeline runs instead of yours; or this one is theirs to change
  local sent, from = K.Share.For(m.key)
  local p = P.Get(m)
  local mineNewer = P.Has(m) and (p.edited or 0) > ((K.Share.Entry(m.key) or {}).when or 0)
  local leaderLine
  if m.shared then leaderLine = "It runs on your screen from the pull. " .. tostring(m.from or "Your leader") .. " changes it; you read it here."
  elseif sent and (not P.Has(m) or (K.Settings().follow ~= false and not mineNewer)) then
    leaderLine = tostring(from) .. "'s timeline runs for this. Yours runs again once you change it."
  end
  W.leader:SetShown(leaderLine ~= nil)
  W.leader:SetText(leaderLine or "")
  local top = 78 + (leaderLine and 16 or 0)
  W.scroll:ClearAllPoints()
  W.scroll:SetPoint("TOPLEFT", RX, -top)
  W.scroll:SetPoint("BOTTOMRIGHT", -20, 58)
  W.viewH = bodyH - top - 58
  -- the band
  local own = not m.shared
  local band = W.band
  band.warn:Sync()
  band.lead:SetText(textOf(LEADS, p.lead))
  local speaks = own and K.InGroup() and K.Leads()
  band.chat:SetShown(speaks); band.chat.label:SetShown(speaks)
  if speaks then band.chat:Sync(); band.chat.label:SetText(K.InRaid() and "Say calls in raid chat" or "Say calls in party chat") end
  local sends = own and K.InGroup() and (K.Leads() or not K.InRaid())
  band.send:SetShown(sends)
  band.state:SetWidth(width - 8)
  band.state:SetText(stateWords(m, sends))
  if v == "last" then
    W.sum:Show()
    W.sum:SetWidth(width - 210)
    paintLast(m)
  elseif v == "tac" then
    W.TacticBar(true)
    W.PaintTactic(m)
  else
    W.addPhase:SetShown(own); W.addSpell:SetShown(own)
    paintTimeline(m)
  end
end

function W.Open(key, view)
  if not W.frame then build() end
  if key then W.key = key; W.open, W.err = nil, nil end
  -- (opened plainly it is the list, not the options it was left on; "abil" is the old name of the one list)
  if view == "options" then W.view = "opt"
  elseif view == "abil" or view == "time" then W.view = "time"
  elseif view == "last" then W.view = "last"
  elseif view == "tactic" then W.view = "tac"
  elseif W.view == "opt" then W.view = "time" end
  W.frame:Show()
  W.Refresh()
end
function W.Toggle()
  if W.frame and W.frame:IsShown() then W.frame:Hide() else W.Open() end
end
