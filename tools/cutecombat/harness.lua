-- Mock Forever client for Cute Combat. Each scenario loads the addon into a fresh client, plays a scripted fight
-- (cast events with secret spells, UNIT_COMBAT hits, a damage meter that is secret in a fight and readable after)
-- and checks what was learned. Fails on: a secret value used as a plain one, a widget method the mock does not know,
-- COMBAT_LOG_EVENT_UNFILTERED registered, any error a part caught (K.errors), and a failed check.
--   luajit tools/cutecombat/harness.lua
math.randomseed = nil -- (the client has none)
local HERE = (arg and arg[0] and arg[0]:match("^(.*)/") or ".")
local DIR = HERE .. "/CuteCombat/"
local FILES = {}
for line in io.lines(DIR .. "CuteCombat.toc") do
  if line:match("%.lua%s*$") then FILES[#FILES + 1] = line:gsub("%s+$", "") end
end

local SECRET_MT = {}
for _, op in ipairs({ "__add", "__sub", "__mul", "__div", "__lt", "__le", "__eq", "__concat", "__len", "__index", "__call", "__unm" }) do
  SECRET_MT[op] = function() error("a secret value used as a plain one", 2) end
end
local function secret(v) local s = setmetatable({}, SECRET_MT); rawset(s, "__v", v); return s end
local function issecret(v) return type(v) == "table" and getmetatable(v) == SECRET_MT end
local function reveal(v) if issecret(v) then return rawget(v, "__v") end return v end

local METHODS = {}
for m in ([[SetSize SetWidth SetHeight SetPoint ClearAllPoints SetAllPoints Show Hide SetShown IsShown SetScript HookScript
RegisterEvent CreateTexture CreateFontString SetFrameStrata SetClampedToScreen SetMovable EnableMouse RegisterForDrag StartMoving
StopMovingOrSizing GetPoint SetColorTexture SetTexture SetTexCoord SetFontObject SetFont GetFont SetJustifyH SetWordWrap
SetTextColor SetText GetText SetScale SetAutoFocus SetScrollChild SetChecked GetChecked SetOwner SetSpellByID GetHeight]]):gmatch("%S+") do METHODS[m] = true end

local failures, checks = 0, 0
local current = "?"
local function check(cond, msg)
  checks = checks + 1
  if not cond then failures = failures + 1; print("  FAIL [" .. current .. "] " .. msg) end
end

local function newClient(opt)
  opt = opt or {}
  local c = { clock = 1000, timers = {}, events = {}, frames = {}, units = {}, chat = {}, combat = false, spells = {},
              meter = {}, meterDelay = opt.meterDelay or 0, leftAt = -1, opt = opt }
  local env = setmetatable({}, { __index = _G })
  c.env = env
  local function obj(kind, name)
    local o = { __kind = kind, __scripts = {}, __shown = true, __text = "" }
    setmetatable(o, { __index = function(_, k)
      if not METHODS[k] then return nil end
      return function(self, ...)
        local a = { ... }
        if k == "SetScript" then self.__scripts[a[1]] = a[2]
        elseif k == "HookScript" then
          local old = self.__scripts[a[1]]
          self.__scripts[a[1]] = function(...) if old then old(...) end a[2](...) end
        elseif k == "CreateTexture" then return obj("Texture")
        elseif k == "CreateFontString" then return obj("FontString")
        elseif k == "Show" then self.__shown = true
        elseif k == "Hide" then self.__shown = false
        elseif k == "SetShown" then
          if type(a[1]) ~= "boolean" then error("SetShown wants a boolean, got " .. type(a[1]), 2) end
          self.__shown = a[1]
        elseif k == "IsShown" then return self.__shown
        elseif k == "SetText" then self.__text = issecret(a[1]) and ("<secret:" .. tostring(reveal(a[1])) .. ">") or (a[1] == nil and "" or tostring(a[1]))
        elseif k == "GetText" then return self.__text
        elseif k == "SetTexture" then self.__tex = issecret(a[1]) and "<secret>" or a[1]
        elseif k == "SetHeight" then self.__h = a[1]
        elseif k == "GetHeight" then return self.__h or 0
        elseif k == "SetChecked" then self.__checked = a[1]
        elseif k == "GetChecked" then return self.__checked
        elseif k == "GetFont" then return "Fonts\\FRIZQT__.TTF", 12
        elseif k == "GetPoint" then return "LEFT", nil, "LEFT", 40, 60
        elseif k == "RegisterEvent" then
          if a[1] == "COMBAT_LOG_EVENT_UNFILTERED" or a[1] == "COMBAT_LOG_EVENT" then error("the combat log is closed to addons", 2) end
          c.events[a[1]] = c.events[a[1]] or {}
          c.events[a[1]][self] = true
        else
          for i = 1, #a do
            if issecret(a[i]) then error(k .. " given a secret", 2) end
          end
        end
      end
    end })
    c.frames[#c.frames + 1] = o
    if name then env[name] = o end
    return o
  end
  env.CreateFrame = function(kind, name) return obj(kind, name) end
  env.UIParent = obj("Frame")
  env.GameFontNormal = obj("Font")
  env.GameFontHighlightSmall = obj("Font")
  env.GameTooltip = obj("GameTooltip")
  env.UISpecialFrames = {}
  env.StaticPopupDialogs = {}
  env.SlashCmdList = {}
  env.DEFAULT_CHAT_FRAME = { AddMessage = function(_, m) c.chat[#c.chat + 1] = m end }
  env.issecretvalue = issecret
  env.GetTime = function() return c.clock end
  env.time = function() return 1765000000 + math.floor(c.clock) end
  env.GetBuildInfo = function() return "1.60.1", "71037" end
  env.C_Timer = { After = function(s, fn) c.timers[#c.timers + 1] = { at = c.clock + s, fn = fn } end }
  env.GetRealZoneText = function() return opt.zone or "Duskwood" end
  env.GetZoneText = env.GetRealZoneText
  env.GetSubZoneText = function() return opt.sub or "Raven Hill" end
  env.IsInRaid = function() return opt.raid or false end
  env.InCombatLockdown = function() return c.combat end
  env.Enum = { DamageMeterType = { DamageTaken = 7 }, DamageMeterSessionType = { Current = 1 }, SecrecyLevel = { NeverSecret = 0 } }
  -- units: c.units[token] = mob { name, ctype, class, level, guid, player }
  local function hidden() return c.combat and not opt.plainIdentity end
  local function ident(v, unit)
    local u = c.units[unit]
    if not u then return nil end
    if hidden() and not u.player then return secret(v(u)) end
    return v(u)
  end
  env.UnitExists = function(unit) return c.units[unit] ~= nil end
  env.UnitName = function(unit) return ident(function(u) return u.name end, unit) end
  env.UnitGUID = function(unit) return ident(function(u) return u.guid end, unit) end
  env.UnitCreatureType = function(unit) return ident(function(u) return u.ctype end, unit) end
  env.UnitClassification = function(unit) local u = c.units[unit]; return u and (u.class or "normal") end
  env.UnitLevel = function(unit) local u = c.units[unit]; return u and (u.level or 20) end
  env.UnitIsPlayer = function(unit) local u = c.units[unit]; return u and u.player or false end
  env.UnitCanAttack = function(_, unit) local u = c.units[unit]; return u ~= nil and not u.player end
  env.UnitIsUnit = function(a, b)
    if opt.secretCompare and a ~= "target" and b ~= "target" then return secret(c.units[a] == c.units[b]) end
    return c.units[a] ~= nil and c.units[a] == c.units[b]
  end
  local function castInfo(unit, channel)
    local u = c.units[unit]
    local sp = u and u.casting
    if not sp or (sp.channel and true or false) ~= channel then return nil end
    local s = function(v) if c.never[sp.id] then return v end return secret(v) end
    if channel then return s(sp.name), s(sp.name), s(sp.tex), s(0), s(0), false, s(sp.nointr or false), s(sp.id) end
    return s(sp.name), s(sp.name), s(sp.tex), s(0), s(0), false, s("guid"), s(sp.nointr or false), s(sp.id)
  end
  env.UnitCastingInfo = function(unit) return castInfo(unit, false) end
  env.UnitChannelInfo = function(unit) return castInfo(unit, true) end
  c.never = {}
  env.C_Spell = {
    GetSpellName = function(id) local sec = issecret(id); local sp = c.spells[reveal(id)]; local n = sp and sp.name; if sec then return secret(n) end return n end,
    GetSpellTexture = function(id) local sec = issecret(id); local sp = c.spells[reveal(id)]; local n = sp and sp.tex; if sec then return secret(n) end return n end,
    GetSpellInfo = function(id) local sp = c.spells[id]; if not sp then return nil end return { name = sp.name, castTime = sp.channel and 0 or (sp.cast or 0) * 1000, iconID = sp.tex } end,
    GetSchoolString = function(mask) return ({ [1] = "Physical", [2] = "Holy", [4] = "Fire", [8] = "Nature", [16] = "Frost", [32] = "Shadow", [64] = "Arcane" })[mask] end,
  }
  env.C_Secrets = { GetSpellCastSecrecy = function(id) return c.never[id] and 0 or 1 end }
  if not opt.noMeter then
    local function meterSecret() return c.combat or c.clock < c.leftAt + c.meterDelay end
    env.C_DamageMeter = {
      IsDamageMeterAvailable = function() return true end,
      GetCombatSessionFromType = function(s, t)
        assert(s == 1 and t == 7, "meter asked for the wrong session or type")
        if meterSecret() then return secret({}) end
        local sources = {}
        for guid, spells in pairs(c.meter) do
          local total = 0
          for _, sp in ipairs(spells) do total = total + sp.totalAmount end
          sources[#sources + 1] = { sourceGUID = guid, totalAmount = total, isLocalPlayer = guid == "Player-1-0001" }
        end
        return { combatSources = sources }
      end,
      GetCombatSessionSourceFromType = function(_, _, guid)
        if meterSecret() then return secret({}) end
        return { combatSpells = c.meter[guid] or {} }
      end,
    }
  end
  -- the group
  c.units.player = { name = "Ysolde", guid = "Player-1-0001", player = true }
  for i = 1, (opt.party or 0) do c.units["party" .. i] = { name = "Mate" .. i, guid = "Player-1-000" .. (i + 1), player = true } end

  function c.fire(event, ...)
    local list = c.events[event]
    if not list then return end
    for f in pairs(list) do
      local fn = f.__scripts.OnEvent
      if fn then fn(f, event, ...) end
    end
  end
  function c.to(t) -- the clock to t, timers due on the way
    while true do
      local nextI, nextAt
      for i, tm in ipairs(c.timers) do if tm.at <= t and (not nextAt or tm.at < nextAt) then nextI, nextAt = i, tm.at end end
      if not nextI then break end
      local tm = table.remove(c.timers, nextI)
      c.clock = math.max(c.clock, tm.at)
      tm.fn()
    end
    c.clock = t
  end
  function c.update() for _, f in ipairs(c.frames) do local fn = f.__scripts.OnUpdate; if fn then fn(f, 0.2) end end end

  local K = {}
  c.K = K
  for _, file in ipairs(FILES) do
    local chunk = assert(loadfile(DIR .. file))
    setfenv(chunk, env)
    chunk("CuteCombat", K)
  end
  c.fire("PLAYER_LOGIN")

  ----------------------------------------------------------------------------
  -- scripting a fight
  ----------------------------------------------------------------------------
  c.script, c.base = {}, c.clock
  local seq = 0
  function c.at(t, fn) seq = seq + 1; c.script[#c.script + 1] = { t = t, fn = fn, seq = seq } end
  function c.play()
    table.sort(c.script, function(a, b) if a.t ~= b.t then return a.t < b.t end return a.seq < b.seq end)
    for _, s in ipairs(c.script) do c.to(c.base + s.t); s.fn() end
    c.script = {}
  end
  function c.spell(id, name, cast, extra)
    local sp = { id = id, name = name, cast = cast or 0, tex = 130000 + id }
    for k, v in pairs(extra or {}) do sp[k] = v end
    c.spells[id] = sp
    if sp.never then c.never[id] = true end
    return sp
  end
  function c.mob(name, tokens, extra)
    local m = { name = name, ctype = "Undead", guid = "Creature-0-1-2-3-" .. (extra and extra.cid or 4242) .. "-00001", tokens = tokens }
    for k, v in pairs(extra or {}) do m[k] = v end
    for _, tok in ipairs(tokens) do c.units[tok] = m end
    return m
  end
  local function sid(sp) if c.never[sp.id] then return sp.id end return secret(sp.id) end
  local function meterAdd(guid, sp, mob, amount)
    if sp.noMeter then return end
    c.meter[guid] = c.meter[guid] or {}
    for _, e in ipairs(c.meter[guid]) do
      if e.spellID == sp.id and e.creatureName == mob.name then e.totalAmount = e.totalAmount + amount return end
    end
    table.insert(c.meter[guid], { spellID = sp.id, totalAmount = amount, creatureName = mob.name, isAvoidable = sp.avoidable or false, isDeadly = sp.deadly or false })
  end
  -- hits = { { unit, amount }, ... } land at t
  function c.hits(t, mob, sp, hits)
    c.at(t, function()
      for _, h in ipairs(hits or {}) do
        meterAdd(c.units[h[1]].guid, sp, mob, h[2])
        if c.opt.secretHits then c.fire("UNIT_COMBAT", h[1], "WOUND", "", secret(h[2]), secret(sp.school or 1))
        else c.fire("UNIT_COMBAT", h[1], "WOUND", "", h[2], sp.school or 1) end
      end
    end)
  end
  function c.cast(t, mob, sp, o)
    o = o or {}
    c.at(t, function()
      mob.casting = sp
      for _, tok in ipairs(mob.tokens) do c.fire("UNIT_SPELLCAST_START", tok, secret("g"), sid(sp), 1) end
      if o.nointr then for _, tok in ipairs(mob.tokens) do c.fire("UNIT_SPELLCAST_NOT_INTERRUPTIBLE", tok) end end
    end)
    local stop = t + (o.cutAt or sp.cast)
    c.at(stop, function()
      for _, tok in ipairs(mob.tokens) do
        if o.cutAt then
          c.fire("UNIT_SPELLCAST_INTERRUPTED", tok, secret("g"), sid(sp), secret("who"), 1)
          c.fire("UNIT_SPELLCAST_STOP", tok, secret("g"), sid(sp), 1)
        elseif c.opt.stopFirst then
          c.fire("UNIT_SPELLCAST_STOP", tok, secret("g"), sid(sp), 1)
          c.fire("UNIT_SPELLCAST_SUCCEEDED", tok, secret("g"), sid(sp), 1)
        else
          c.fire("UNIT_SPELLCAST_SUCCEEDED", tok, secret("g"), sid(sp), 1)
          c.fire("UNIT_SPELLCAST_STOP", tok, secret("g"), sid(sp), 1)
        end
      end
      mob.casting = nil
    end)
    if not o.cutAt then c.hits(stop + (o.travel or 0.05), mob, sp, o.hits) end
  end
  function c.instant(t, mob, sp, hits)
    c.at(t, function() for _, tok in ipairs(mob.tokens) do c.fire("UNIT_SPELLCAST_SUCCEEDED", tok, secret("g"), sid(sp), 1) end end)
    c.hits(t, mob, sp, hits)
  end
  function c.channel(t, mob, sp, len, ticks)
    c.at(t, function()
      mob.casting = sp
      for _, tok in ipairs(mob.tokens) do
        c.fire("UNIT_SPELLCAST_SUCCEEDED", tok, secret("g"), sid(sp), 1)
        c.fire("UNIT_SPELLCAST_CHANNEL_START", tok, secret("g"), sid(sp), 1)
      end
    end)
    for i, hits in ipairs(ticks or {}) do c.hits(t + i * (len / #ticks) - 0.01, mob, sp, hits) end
    c.at(t + len, function()
      for _, tok in ipairs(mob.tokens) do c.fire("UNIT_SPELLCAST_CHANNEL_STOP", tok, secret("g"), sid(sp), secret("who"), 1) end
      mob.casting = nil
    end)
  end
  c.MELEE = { id = 6603, name = "Auto Attack", cast = 0, school = 1 }
  c.spells[6603] = c.MELEE
  function c.melee(mob, from, to, every, unit, amount)
    local t, i = from, 0
    while t <= to do
      i = i + 1
      c.hits(t, mob, c.MELEE, { { unit, amount + (i % 3) * 4 } })
      t = t + every
    end
  end
  -- a pull: combat on at 0, off at dur; the join runs when the meter opens
  function c.pull(dur, encounter)
    c.base = c.clock
    c.meter = {}
    c.at(0, function()
      c.combat = true
      if encounter then c.fire("ENCOUNTER_START", encounter.id, encounter.name, 1, 5) end
      c.fire("PLAYER_REGEN_DISABLED")
    end)
    c.at(dur, function()
      c.combat = false
      c.leftAt = c.clock
      if encounter then c.fire("ENCOUNTER_END", encounter.id, encounter.name, 1, 5, 0) end
      c.fire("PLAYER_REGEN_ENABLED")
    end)
  end
  function c.finish()
    c.play()
    c.update()
    c.to(c.clock + 8)
    c.update()
  end
  function c.mobEntry(key) return env.CuteCombatDB and env.CuteCombatDB.mobs[key] end
  function c.ability(key, id)
    local m = c.mobEntry(key)
    for _, a in ipairs(m and m.abil or {}) do if a.id == id then return a end end
  end
  function c.text(a, m) return table.concat(K.Learn.Describe(a, m), "; ") end
  return c
end

local function scenario(name, fn)
  current = name
  local ok, err = xpcall(fn, debug.traceback)
  if not ok then failures = failures + 1; print("  FAIL [" .. name .. "] error: " .. tostring(err)) end
end
local function noErrors(c)
  for _, e in ipairs(c.K.errors) do check(false, "caught error: " .. e.msg) end
end
local PARTY = { "player", "party1", "party2" }
local function wave(amount) local h = {}; for i, u in ipairs(PARTY) do h[i] = { u, amount + i * 7 } end return h end

----------------------------------------------------------------------------
scenario("one spell: named, timed, AoE, school, on pull 1", function()
  local c = newClient({ party = 2 })
  local volley = c.spell(101, "Shadow Bolt Volley", 2.5, { school = 32, avoidable = true })
  local mob = c.mob("Morbent Fel", { "target", "nameplate1" })
  c.fire("PLAYER_TARGET_CHANGED")
  c.pull(62)
  for i = 0, 3 do c.cast(4 + i * 18, mob, volley, { hits = wave(300) }) end
  c.melee(mob, 1, 60, 2.2, "player", 80)
  c.finish()
  noErrors(c)
  local m = c.mobEntry("n:Morbent Fel")
  check(m ~= nil, "the mob is stored by name")
  if not m then return end
  check(m.ctype == "Undead" and m.zone == "Duskwood" and m.pulls == 1, "type, zone and pulls kept")
  local a = c.ability("n:Morbent Fel", 101)
  check(a ~= nil, "the volley is named by its spell id")
  if not a then return end
  check(a.casts == 4, "4 casts, one per token pair, got " .. a.casts)
  check(a.targets == 3 and a.school == 32 and a.avoidable == true, "AoE on 3, Shadow, avoidable")
  check(a.hitMin == 307 and a.hitMax == 321, "per-hit range 307-321, got " .. tostring(a.hitMin) .. "-" .. tostring(a.hitMax))
  local t = c.text(a, m)
  check(t:find("307%-321") and t:find("every 18 s") and t:find("AoE %(3 hit%)") and t:find("Shadow") and t:find("2.5 s cast"), "card text: " .. t)
  local melee
  for _, x in ipairs(m.abil) do if x.kind == "melee" then melee = x end end
  check(melee and melee.id == 6603 and melee.casts >= 25, "melee kept apart and named")
  check(#m.abil == 2, "two abilities, got " .. #m.abil)
end)

scenario("an instant with damage on pull 1; stop before succeeded", function()
  local c = newClient({ stopFirst = true })
  local shock = c.spell(102, "Frost Shock", 0, { school = 16 })
  local bolt = c.spell(103, "Frostbolt", 3, { school = 16 })
  local mob = c.mob("Ice Witch", { "target" })
  c.fire("PLAYER_TARGET_CHANGED")
  c.pull(40)
  for i = 0, 3 do c.instant(5 + i * 10, mob, shock, { { "player", 140 + i } }) end
  for i = 0, 2 do c.cast(8 + i * 12, mob, bolt, { hits = { { "player", 400 + i * 10 } }, travel = 0.8 }) end
  c.finish()
  noErrors(c)
  local a, b = c.ability("n:Ice Witch", 102), c.ability("n:Ice Witch", 103)
  check(a and a.kind == "instant" and a.casts == 4 and a.targets == 1 and a.school == 16, "the instant is learned with its hits")
  check(b and b.kind == "cast" and b.len == 3 and b.casts == 3, "the cast is done though STOP came before SUCCEEDED")
  if a then check(c.text(a):find("every 10 s") and c.text(a):find("single target"), "instant card: " .. c.text(a)) end
end)

scenario("same length, different school, two spells in the log: two abilities", function()
  local c = newClient({ party = 2 })
  local fire = c.spell(201, "Flame Wave", 2, { school = 4 })
  local frost = c.spell(202, "Ice Lance", 2, { school = 16 })
  local mob = c.mob("Twin Caster", { "target" })
  c.fire("PLAYER_TARGET_CHANGED")
  c.pull(60)
  for i = 0, 2 do c.cast(5 + i * 20, mob, fire, { hits = wave(200) }) end
  for _, t in ipairs({ 12, 18, 32, 52 }) do c.cast(t, mob, frost, { hits = { { "party1", 520 } } }) end
  c.finish()
  noErrors(c)
  local a, b = c.ability("n:Twin Caster", 201), c.ability("n:Twin Caster", 202)
  check(a and a.school == 4 and a.targets == 3 and a.casts == 3, "Flame Wave: fire, AoE, 3 casts")
  check(b and b.school == 16 and b.targets == 1 and b.casts == 4, "Ice Lance: frost, single, 4 casts")
end)

scenario("same length, acting differently, one spell in the log: merged", function()
  local c = newClient({})
  local bolt = c.spell(301, "Shadow Bolt", 2, { school = 32 })
  local mob = c.mob("Phase Lord", { "target" })
  c.fire("PLAYER_TARGET_CHANGED")
  c.pull(60)
  for i = 0, 2 do c.cast(3 + i * 8, mob, bolt, { hits = { { "player", 300 } } }) end
  for i = 0, 2 do c.cast(34 + i * 8, mob, bolt, { hits = { { "player", 300 } }, nointr = true }) end
  c.finish()
  noErrors(c)
  local m = c.mobEntry("n:Phase Lord")
  local a = c.ability("n:Phase Lord", 301)
  check(m and #m.abil == 1, "one ability, got " .. (m and #m.abil or -1))
  local fps = 0
  for _ in pairs(a and a.fps or {}) do fps = fps + 1 end
  check(a and a.casts == 6 and fps == 2, "6 casts under one spell, both patterns kept")
end)

scenario("hits hidden: totals from the meter; 'A or B' settled on a later pull", function()
  local c = newClient({ secretHits = true })
  local a1 = c.spell(401, "Arcane Blast", 2, { school = 64 })
  local b1 = c.spell(402, "Mind Sear", 2, { school = 32 })
  local mob = c.mob("Riddler", { "target" })
  c.fire("PLAYER_TARGET_CHANGED")
  local counts = { 3, 5, 2, 4 }
  local noise = { 900, 300, 1500, 700 }
  for pull = 1, 4 do
    c.pull(60)
    -- Arcane Blast is the one seen casting; Mind Sear's damage comes from a caster out of sight
    for i = 0, counts[pull] - 1 do c.cast(4 + i * 9, mob, a1, { hits = { { "player", 250 } } }) end
    c.hits(30, mob, b1, { { "player", noise[pull] } })
    c.finish()
    local m = c.mobEntry("n:Riddler")
    if pull == 1 then
      local amb
      for _, x in ipairs(m.abil) do if x.cands then amb = x end end
      check(amb and #amb.cands == 2, "pull 1: two spells fit the one cast group")
      if amb then check(c.K.Window.AbilityName(amb):find(" or "), "shown as A or B: " .. c.K.Window.AbilityName(amb)) end
    end
  end
  noErrors(c)
  local a = c.ability("n:Riddler", 401)
  check(a and a.kind == "cast" and a.casts == 14, "settled on Arcane Blast with every pull's casts, got " .. tostring(a and a.casts))
  check(c.K.DB().diag.hitsSecret > 0 and c.K.DB().diag.kept == 0, "the diag says hits were hidden")
end)

scenario("hits hidden, one spell: damage is the total over the casts seen", function()
  local c = newClient({ secretHits = true })
  local sp = c.spell(451, "Smite", 2, { school = 2 })
  local mob = c.mob("Zealot", { "target" })
  c.fire("PLAYER_TARGET_CHANGED")
  c.pull(40)
  for i = 0, 3 do c.cast(4 + i * 9, mob, sp, { hits = { { "player", 250 } } }) end
  c.finish()
  noErrors(c)
  local a = c.ability("n:Zealot", 451)
  check(a and a.hitN == 0 and a.total == 1000, "no hits read, the meter's total kept")
  if a then check(c.text(a):find("~250"), "card says ~250: " .. c.text(a)) end
end)

scenario("an instant with no damage stays unnamed; ticks with no cast are named", function()
  local c = newClient({ party = 1 })
  local buff = c.spell(501, "Bloodlust", 0, { noMeter = true })
  local aura = c.spell(502, "Consecration", 0, { school = 2 })
  local mob = c.mob("Zealot Captain", { "target" })
  c.fire("PLAYER_TARGET_CHANGED")
  c.pull(50)
  c.instant(6, mob, buff)
  c.instant(36, mob, buff)
  for i = 0, 9 do c.hits(10 + i * 2, mob, aura, { { "player", 40 }, { "party1", 41 } }) end
  c.finish()
  noErrors(c)
  local m = c.mobEntry("n:Zealot Captain")
  local unnamed
  for _, x in ipairs(m and m.abil or {}) do if x.kind == "instant" and not x.id then unnamed = x end end
  check(unnamed and unnamed.casts == 2 and unnamed.hitN == 0, "the buff is timed, unnamed")
  local a = c.ability("n:Zealot Captain", 502)
  check(a and a.kind == "nocast" and a.targets == 2 and a.school == 2, "the ticks are named from the meter, AoE, Holy")
  if a then check(c.text(a):find("every 2 s") and c.text(a):find("no cast seen"), "tick card: " .. c.text(a)) end
end)

scenario("an interrupted cast joins its spell; a channel is timed", function()
  local c = newClient({})
  local heal = c.spell(601, "Dark Mending", 3, { noMeter = true })
  local drain = c.spell(602, "Drain Life", 0, { school = 32, channel = true })
  local mob = c.mob("Dark Healer", { "target" })
  c.fire("PLAYER_TARGET_CHANGED")
  c.pull(60)
  c.cast(5, mob, heal)
  c.cast(20, mob, heal, { cutAt = 1.2 })
  c.cast(35, mob, heal)
  c.channel(10, mob, drain, 5, { { { "player", 60 } }, { { "player", 60 } }, { { "player", 60 } } })
  c.channel(40, mob, drain, 5, { { { "player", 62 } }, { { "player", 62 } }, { { "player", 62 } } })
  c.finish()
  noErrors(c)
  local m = c.mobEntry("n:Dark Healer")
  local casts
  for _, x in ipairs(m and m.abil or {}) do if x.kind == "cast" then casts = x end end
  check(casts and casts.casts == 3 and casts.cut == 1 and casts.len == 3, "3 casts of 3 s, one interrupted")
  local d = c.ability("n:Dark Healer", 602)
  check(d and d.kind == "channel" and d.len == 5 and d.casts == 2 and d.hitN == 6, "the channel: 5 s, twice, 6 ticks")
end)

scenario("three tokens, secret comparisons: one record per cast; names hidden in the fight", function()
  local c = newClient({ secretCompare = true, party = 4 })
  local sp = c.spell(701, "Whirlwind", 1.5, { school = 1 })
  local mob = c.mob("Blademaster", { "target", "boss1", "nameplate4" })
  c.fire("PLAYER_TARGET_CHANGED")
  c.pull(30)
  for i = 0, 2 do c.cast(5 + i * 10, mob, sp, { hits = { { "player", 200 }, { "party1", 201 }, { "party2", 202 }, { "party3", 203 }, { "party4", 204 } } }) end
  c.finish()
  noErrors(c)
  local a = c.ability("n:Blademaster", 701)
  check(a and a.casts == 3 and a.targets == 5, "3 casts on 5 members, got " .. tostring(a and a.casts))
  if a then check(c.text(a):find("Physical") and c.text(a):find("AoE %(5 hit%)"), "a physical AoE is not melee: " .. c.text(a)) end
end)

scenario("a boss over two pulls: keyed by encounter, first-use window, predictions, the strip", function()
  local c = newClient({ party = 2, meterDelay = 2.5 })
  local wave1 = c.spell(801, "Flame Wave", 2, { school = 4, deadly = true })
  local boss = c.mob("Pyrelord", { "boss1" }, { class = "worldboss" })
  local add = c.mob("Ember", { "nameplate2" })
  local spit = c.spell(802, "Ember Spit", 0, { school = 4 })
  local enc = { id = 9001, name = "Pyrelord Encounter" }
  c.pull(90, enc)
  for i = 0, 2 do c.cast(60 + i * 10, boss, wave1, { hits = wave(900) }) end
  c.instant(20, add, spit, { { "party2", 150 } })
  c.at(61, function()
    c.update()
    local strip = c.env.CuteCombatStrip
    check(strip:IsShown(), "the strip shows in a fight")
    local row = c.K.Strip.rows[1]
    check(row.name:GetText() == "<secret:Flame Wave>", "the cast's secret name is drawn, got " .. row.name:GetText())
    check(strip.title:GetText() == "Pyrelord Encounter", "the strip names the boss")
  end)
  c.finish()
  local m = c.mobEntry("e:9001")
  check(m and m.boss == 9001 and m.pulls == 1, "stored under the encounter")
  check(c.K.DB().diag.meter == "read", "the meter was asked again until it opened: " .. tostring(c.K.DB().diag.meter))
  -- pull 2: a wipe, the wave a little later
  c.pull(75, enc)
  for i = 0, 1 do c.cast(63 + i * 10, boss, wave1, { hits = wave(900) }) end
  c.at(55, function()
    c.update()
    local p = c.K.Learn.Predict(c.K.Fight.Known(), c.K.Fight.cur.state, 55)
    check(#p == 1 and p[1].a.id == 801 and math.abs(p[1].eta - 60) < 0.01, "pull 2 predicts the wave at 1:00")
    local row = c.K.Strip.rows[1]
    check(row.name:GetText() == "Flame Wave" and row.when:GetText() == "in 5 s", "the strip's predicted row: " .. row.name:GetText() .. " " .. row.when:GetText())
  end)
  c.at(70, function()
    local p = c.K.Learn.Predict(c.K.Fight.Known(), c.K.Fight.cur.state, 70)
    check(#p == 1 and math.abs(p[1].eta - 73) < 0.3, "after a cast at 1:03 the next is its start plus the interval, got " .. tostring(p[1] and p[1].eta))
  end)
  c.finish()
  noErrors(c)
  m = c.mobEntry("e:9001")
  local a = c.ability("e:9001", 801)
  check(m.pulls == 2 and a and a.casts == 5 and a.deadly, "5 casts over 2 pulls, deadly")
  if a then
    local t = c.text(a, m)
    check(t:find("first at 1:00%-1:03") and t:find("every 10 s"), "boss card: " .. t)
  end
  check(c.ability("e:9001", 802) ~= nil, "the add's instant is on the boss's card")
  check(c.mobEntry("n:Pyrelord") == nil and c.mobEntry("n:Ember") == nil, "no separate mob entries for an encounter")
end)

scenario("two mobs in one fight: each gets its own", function()
  local c = newClient({})
  local s1 = c.spell(901, "Poison Spit", 1.5, { school = 8 })
  local s2 = c.spell(902, "Web", 2, { school = 8 })
  local m1 = c.mob("Spitter", { "target" })
  local m2 = c.mob("Weaver", { "nameplate3" }, { cid = 77 })
  c.fire("PLAYER_TARGET_CHANGED")
  c.fire("NAME_PLATE_UNIT_ADDED", "nameplate3")
  c.pull(40)
  for i = 0, 2 do c.cast(3 + i * 11, m1, s1, { hits = { { "player", 90 } } }) end
  for i = 0, 1 do c.cast(6 + i * 15, m2, s2, { hits = { { "player", 30 } } }) end
  c.finish()
  noErrors(c)
  check(c.ability("n:Spitter", 901) and not c.ability("n:Spitter", 902), "Spitter has only its spit")
  check(c.ability("n:Weaver", 902) and not c.ability("n:Weaver", 901), "Weaver has only its web")
  local w = c.mobEntry("n:Weaver")
  check(w and w.cid == 77, "the creature id is read before the pull")
end)

scenario("a spell flagged never secret is read in the fight; no meter at all", function()
  local c = newClient({ noMeter = true })
  local sp = c.spell(1001, "Thunderclap", 0, { school = 8, never = true })
  local mob = c.mob("Stormcaller", { "target" })
  c.fire("PLAYER_TARGET_CHANGED")
  c.pull(40)
  for i = 0, 3 do c.instant(5 + i * 8, mob, sp, { { "player", 120 } }) end
  c.finish()
  noErrors(c)
  local a = c.ability("n:Stormcaller", 1001)
  check(a and a.casts == 4 and a.hitN == 4, "named with no meter, from the plain id")
  local d = c.K.DB().diag
  check(d.idPlain == 4 and d.idSecret == 0 and d.meter == "no damage meter", "diag: ids plain, no meter")
end)

scenario("the window: list, card, search, forget; the slash command and the diag", function()
  local c = newClient({ party = 2 })
  local volley = c.spell(101, "Shadow Bolt Volley", 2.5, { school = 32 })
  local mob = c.mob("Morbent Fel", { "target" }, { class = "elite", level = 32 })
  c.fire("PLAYER_TARGET_CHANGED")
  c.pull(45)
  for i = 0, 2 do c.cast(4 + i * 18, mob, volley, { hits = wave(300) }) end
  c.finish()
  c.env.SlashCmdList.CUTECOMBAT("")
  local W = c.K.Window
  check(c.env.CuteCombatWindow and c.env.CuteCombatWindow:IsShown(), "/ccombat opens the window")
  check(W.mobRows[1] and W.mobRows[1].name:GetText() == "Morbent Fel", "the mob is listed")
  check(W.mobRows[1].sub:GetText() == "Elite, Undead, level 32, 1 pull", "its line: " .. W.mobRows[1].sub:GetText())
  check(W.abilRows[1] and W.abilRows[1].name:GetText() == "Shadow Bolt Volley", "the card names the ability")
  local main = W.abilRows[1].main:GetText()
  check(main:find("^307%-321") and main:find("every 18 s") and main:find("AoE") and main:find("Shadow"), "damage, how often, AoE, type lead: " .. main)
  check(W.where:GetText() == "Duskwood, Raven Hill", "where: " .. W.where:GetText())
  W.filter = "zzz"; W.Refresh()
  check(not W.mobRows[1]:IsShown() and W.name:GetText() == "Morbent Fel", "a search with no match empties the list and keeps the card")
  W.filter = nil; W.Refresh()
  c.env.SlashCmdList.CUTECOMBAT("diag")
  local said = table.concat(c.chat, "\n")
  check(said:find("Casts: 3 timed") and said:find("hidden: 3") and said:find("Damage meter after the fight: read"), "the diag lines: " .. said)
  check(said:find("Morbent Fel: 1 ability, 1 new"), "the chat line after the fight")
  W.forget.__scripts.OnClick(W.forget)
  check(c.mobEntry("n:Morbent Fel") == nil, "Forget this mob forgets it")
  noErrors(c)
end)

scenario("a short fight with nothing seen teaches nothing; players are not learned", function()
  local c = newClient({})
  c.pull(2)
  c.finish()
  check(next(c.K.DB().mobs) == nil, "nothing stored")
  local foe = c.mob("Rogue", { "target" }, { player = false })
  foe.player = true
  local sp = c.spell(1101, "Eviscerate", 0, { school = 1 })
  c.fire("PLAYER_TARGET_CHANGED")
  c.pull(10)
  c.instant(3, foe, sp)
  c.finish()
  check(next(c.K.DB().mobs) == nil, "an enemy player's casts are not recorded")
  noErrors(c)
end)

print(("%d checks, %d failed"):format(checks, failures))
if failures == 0 then print("OK") else os.exit(1) end
