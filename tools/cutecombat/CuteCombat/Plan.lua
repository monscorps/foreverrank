-- SPDX-License-Identifier: GPL-3.0-or-later
-- Plan: your own timeline for a mob or a boss, kept with what was learned about it (m.plan). No client calls (tested
-- alone). A timeline is made of:
--   the mob's own abilities, each on it by default (melee and damage with no cast never are): from what was learned,
--     "first at 1:00, then every 18 s"; you may take one off, rename it, and give it an action (Move, Spread, ...)
--   your own events: a name, a time since the pull (or since a phase began), once or every N seconds, an action
--   phases: a name and how it begins: at a time, when one of the mob's abilities is first cast, or by hand
-- The client hides a boss's health from addons, so no phase can begin "at 30%": by time, by an ability, or by hand.
-- At lead seconds before a thing on the timeline, Due() hands it out once: the fight warns you and, if you chose so,
-- tells your group's chat.
local _, K = ...
local P = {}
K.Plan = P

P.ACTIONS = {
  { "move", "Move" }, { "group", "Group up" }, { "spread", "Spread" }, { "dispel", "Dispel" }, { "stop", "Stop casting" },
  { "turn", "Turn away" }, { "taunt", "Taunt" }, { "defend", "Damage reduction" }, { "potion", "Potion" },
  { "kick", "Interrupt" }, { "heal", "Heal" }, { "adds", "Adds" },
}
local WORD = {}
for _, a in ipairs(P.ACTIONS) do WORD[a[1]] = a[2] end
function P.ActionWord(key) return key and WORD[key] or nil end

function P.Get(m)
  if type(m.plan) ~= "table" then m.plan = {} end
  local p = m.plan
  if type(p.events) ~= "table" then p.events = {} end
  if type(p.phases) ~= "table" then p.phases = {} end
  if type(p.abil) ~= "table" then p.abil = {} end
  if p.warn == nil then p.warn = true end
  if p.chat == nil then p.chat = false end
  if type(p.lead) ~= "number" then p.lead = 5 end
  return p
end
-- whether a mob has anything of your own on its timeline (a plan worth showing as "yours")
function P.Has(m)
  local p = type(m.plan) == "table" and m.plan or nil
  if not p then return false end
  return #(p.events or {}) > 0 or #(p.phases or {}) > 0 or next(p.abil or {}) ~= nil
end

-- "1:20", "80", "1.5m": seconds, nil when it is no time
function P.ParseTime(text)
  if type(text) ~= "string" then return nil end
  text = text:gsub("%s", "")
  local m, s = text:match("^(%d+):(%d%d?)$")
  if m then return tonumber(m) * 60 + tonumber(s) end
  local n = tonumber(text)
  if n and n >= 0 then return n end
  return nil
end

----------------------------------------------------------------------------
-- editing
----------------------------------------------------------------------------
local function nextId(p)
  p.nextId = (p.nextId or 0) + 1
  return p.nextId
end
-- an ability's own settings on the timeline: { off, act, label }
function P.Ability(m, a, make)
  local p = P.Get(m)
  local s = p.abil[a.k]
  if not s and make then s = {}; p.abil[a.k] = s end
  return s
end
function P.CanTime(a) return a.kind == "cast" or a.kind == "instant" or a.kind == "channel" end
function P.AbilityOn(m, a)
  if not P.CanTime(a) then return false end
  local s = P.Ability(m, a)
  return not (s and s.off)
end
function P.SetAbility(m, a, field, value)
  local s = P.Ability(m, a, true)
  s[field] = value
  if next(s) == nil then P.Get(m).abil[a.k] = nil end
end
-- an event of your own: { name, at, every, phase, act }. Returns it, or nil and why
function P.AddEvent(m, e)
  local p = P.Get(m)
  if type(e.name) ~= "string" or e.name:gsub("%s", "") == "" then return nil, "Give it a name." end
  if type(e.at) ~= "number" or e.at < 0 or e.at > 7200 then return nil, "A time like 1:20 or 80." end
  if e.every ~= nil and (type(e.every) ~= "number" or e.every < 2) then return nil, "Every how many seconds? 2 or more, or leave it empty." end
  if #p.events >= 60 then return nil, "60 events at most." end
  local ev = { id = nextId(p), name = e.name:sub(1, 60), at = e.at, every = e.every, phase = e.phase, act = e.act }
  p.events[#p.events + 1] = ev
  return ev
end
function P.RemoveEvent(m, id)
  local p = P.Get(m)
  for i, e in ipairs(p.events) do if e.id == id then table.remove(p.events, i) return true end end
  return false
end
-- a phase: { name, how = "time" | "ability" | "manual", at, k }
function P.AddPhase(m, ph)
  local p = P.Get(m)
  if type(ph.name) ~= "string" or ph.name:gsub("%s", "") == "" then return nil, "Give it a name." end
  if ph.how == "time" and (type(ph.at) ~= "number" or ph.at <= 0) then return nil, "A time like 2:00." end
  if ph.how == "ability" and type(ph.k) ~= "number" then return nil, "Pick the ability that starts it." end
  if ph.how ~= "time" and ph.how ~= "ability" and ph.how ~= "manual" then return nil, "How does it begin?" end
  if #p.phases >= 8 then return nil, "8 phases at most." end
  local out = { id = nextId(p), name = ph.name:sub(1, 40), how = ph.how, at = ph.at, k = ph.k }
  p.phases[#p.phases + 1] = out
  return out
end
-- (its events go with it)
function P.RemovePhase(m, id)
  local p = P.Get(m)
  for i, ph in ipairs(p.phases) do if ph.id == id then table.remove(p.phases, i) end end
  for i = #p.events, 1, -1 do if p.events[i].phase == id then table.remove(p.events, i) end end
end
function P.Phase(m, id)
  for _, ph in ipairs(P.Get(m).phases) do if ph.id == id then return ph end end
end

----------------------------------------------------------------------------
-- running: state is one pull's { last = { [ability] = t }, count = { [ability] = n }, phaseAt = { [id] = t }, fired = {} }
----------------------------------------------------------------------------
function P.NewState() return { last = {}, count = {}, phaseAt = {}, fired = {}, began = {} } end
-- an ability of the mob was cast at t
function P.Seen(m, state, a, t)
  state.last[a] = t
  state.count[a] = (state.count[a] or 0) + 1
  local p = type(m.plan) == "table" and m.plan or nil
  if not p then return end
  for _, ph in ipairs(p.phases or {}) do
    if ph.how == "ability" and ph.k == a.k and not state.phaseAt[ph.id] then
      state.phaseAt[ph.id] = t
      state.began[#state.began + 1] = ph
    end
  end
end
-- time went on: phases that begin at a time. Returns the phases that began since the last call (and empties the list)
function P.Tick(m, state, t)
  local p = type(m.plan) == "table" and m.plan or nil
  if p then
    for _, ph in ipairs(p.phases or {}) do
      if ph.how == "time" and not state.phaseAt[ph.id] and t >= ph.at then
        state.phaseAt[ph.id] = t
        state.began[#state.began + 1] = ph
      end
    end
  end
  if #state.began == 0 then return nil end
  local out = state.began
  state.began = {}
  return out
end
-- the next phase that begins by hand, begun now; nil when none is left
function P.NextManual(m, state, t)
  for _, ph in ipairs(P.Get(m).phases) do
    if ph.how == "manual" and not state.phaseAt[ph.id] then
      state.phaseAt[ph.id] = t
      state.began[#state.began + 1] = ph
      return ph
    end
  end
end

-- what is next on the timeline within horizon seconds, soonest first:
-- { key, eta, a = ability | ev = event, act, label }. An ability's time: its first-use window until it is seen, then
-- its last cast plus its usual interval (only while that interval is steady)
local out = {}
function P.Next(m, state, t, horizon)
  for i = #out, 1, -1 do out[i] = nil end
  horizon = horizon or 30
  local p = type(m.plan) == "table" and m.plan or nil
  for _, a in ipairs(m.abil) do
    if P.CanTime(a) then
      local s = p and p.abil and p.abil[a.k] or nil
      if not (s and s.off) then
        local last, eta = state.last[a], nil
        if last then
          local tm = K.Learn.Timer(a)
          if tm and tm.regular then eta = last + tm.mid end
        elseif a.first and (a.first.n >= 2 or m.boss) and a.first.max - a.first.min <= 6 then
          eta = (a.first.min + a.first.max) / 2
        end
        if eta and eta - t <= horizon and eta - t >= -2 then
          out[#out + 1] = { key = "a" .. a.k .. ":" .. (state.count[a] or 0), eta = eta, a = a, act = s and s.act or nil, label = s and s.label or nil }
        end
      end
    end
  end
  for _, ev in ipairs(p and p.events or {}) do
    local base = 0
    if ev.phase then base = state.phaseAt[ev.phase] end
    if base then
      local eta, n = base + ev.at, 0
      if ev.every and ev.every > 0 and t - 2 > eta then
        n = math.ceil((t - 2 - eta) / ev.every)
        eta = eta + n * ev.every
      end
      if eta - t <= horizon and eta - t >= -2 then
        out[#out + 1] = { key = "e" .. ev.id .. ":" .. n, eta = eta, ev = ev, act = ev.act, label = ev.name }
      end
    end
  end
  table.sort(out, function(x, y) return x.eta < y.eta end)
  return out
end
-- what is due now: within the plan's lead of its time and not handed out before. Each is handed out once
local due = {}
function P.Due(m, state, t)
  for i = #due, 1, -1 do due[i] = nil end
  local p = type(m.plan) == "table" and m.plan or nil
  local lead = p and p.lead or 5
  for _, it in ipairs(P.Next(m, state, t, lead)) do
    if not state.fired[it.key] and it.eta - t > -1 then
      state.fired[it.key] = true
      due[#due + 1] = it
    end
  end
  return due
end
-- the words of a warning: "Move: Flame Wave in 5 s", "Adds spawn now"
function P.Text(it, name, left)
  local act = P.ActionWord(it.act)
  local when = left and left >= 1 and (" in " .. math.floor(left + 0.5) .. " s") or " now"
  return (act and (act .. ": ") or "") .. (it.label or name or "?") .. when
end
