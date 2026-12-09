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
SetTextColor SetText GetText SetScale SetAutoFocus SetScrollChild SetChecked GetChecked SetOwner SetSpellByID GetHeight
LockHighlight UnlockHighlight SetMaxLetters SetFocus SetAlpha AddLine RegisterForClicks SetNormalTexture SetHighlightTexture GetCenter]]):gmatch("%S+") do METHODS[m] = true end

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
        elseif k == "SetAlpha" then self.__alpha = a[1]
        elseif k == "LockHighlight" then self.__locked = true
        elseif k == "UnlockHighlight" then self.__locked = false
        elseif k == "SetWidth" then self.__w = a[1]
        elseif k == "GetCenter" then return 400, 300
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
  c.menus, c.said, c.sounds = {}, {}, 0
  env.MenuUtil = { CreateContextMenu = function(owner, gen)
    local entries, root = {}, {}
    function root:CreateRadio(text, get, set) entries[#entries + 1] = { text = text, get = get, fn = set } end
    function root:CreateButton(text, fn) entries[#entries + 1] = { text = text, fn = fn } end
    function root:CreateTitle() end
    function root:CreateDivider() end
    gen(owner, root)
    c.menus[#c.menus + 1] = entries
  end }
  env.IsInInstance = function() return opt.instance ~= nil, opt.instance or "none" end
  env.IsInGroup = function() return (opt.party or 0) > 0 or opt.raid or false end
  env.PlaySound = function() c.sounds = c.sounds + 1 end
  env.C_ChatInfo = { InChatMessagingLockdown = function() return c.chatLocked or false end,
    SendChatMessage = function(text, kind) c.said[#c.said + 1] = kind .. ": " .. text end }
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
  local function timersTo(t)
    while true do
      local nextI, nextAt
      for i, tm in ipairs(c.timers) do if tm.at <= t and (not nextAt or tm.at < nextAt) then nextI, nextAt = i, tm.at end end
      if not nextI then break end
      local tm = table.remove(c.timers, nextI)
      c.clock = math.max(c.clock, tm.at)
      tm.fn()
    end
  end
  local updaters
  local function frame(dt)
    if not updaters or #c.frames ~= c.nFrames then
      updaters = {}
      for _, f in ipairs(c.frames) do if f.__scripts.OnUpdate then updaters[#updaters + 1] = f end end
      c.nFrames = #c.frames
    end
    for _, f in ipairs(updaters) do if f.__shown then f.__scripts.OnUpdate(f, dt) end end
  end
  -- the clock to t in quarter seconds: timers due on the way, and every shown frame's OnUpdate, as the game runs them
  function c.to(t)
    while c.clock + 0.25 <= t do
      timersTo(c.clock + 0.25)
      c.clock = c.clock + 0.25
      frame(0.25)
    end
    timersTo(t)
    c.clock = t
  end
  function c.update() updaters = nil; frame(0.3) end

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
    check(row.name:GetText() == "Flame Wave" and row.when:GetText() == "5", "the overlay's next line: " .. row.name:GetText() .. " " .. row.when:GetText())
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
  c.K.Settings().say = true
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


----------------------------------------------------------------------------
-- 0.2.0 (the owner, after many fights: "visually messy and chaotic when im pulling 20+++ mobs", "Mobs that only meleed
-- didnt seem to register as its own unit", timelines of your own with events, phases, actions and announcements)
----------------------------------------------------------------------------
scenario("mobs that only melee are each their own entry; a caster among them keeps its spell; nobody gets the others' swings", function()
  local c = newClient({ party = 1 })
  local bolt = c.spell(1201, "Shadow Bolt", 2, { school = 32 })
  local caster = c.mob("Cultist", { "target" })
  local wolf, boar, bear = { name = "Wolf" }, { name = "Boar" }, { name = "Bear" }
  c.fire("PLAYER_TARGET_CHANGED")
  c.pull(40)
  for i = 0, 2 do c.cast(4 + i * 10, caster, bolt, { hits = { { "player", 300 } } }) end
  c.melee(wolf, 1, 38, 2.0, "player", 50)
  c.melee(boar, 1.3, 38, 2.4, "party1", 70)
  c.melee(bear, 1.7, 38, 3.0, "player", 110)
  c.finish()
  noErrors(c)
  for _, name in ipairs({ "Wolf", "Boar", "Bear" }) do
    local m = c.mobEntry("n:" .. name)
    check(m and #m.abil == 1 and m.abil[1].kind == "melee" and m.abil[1].total > 0, name .. " is stored with its melee")
    if m then check(c.text(m.abil[1], m):find("a fight"), name .. "'s melee card: " .. c.text(m.abil[1], m)) end
  end
  local cm = c.mobEntry("n:Cultist")
  check(cm and c.ability("n:Cultist", 1201) and c.ability("n:Cultist", 1201).casts == 3, "the caster keeps its bolt with its casts")
  local stray = false
  for _, a in ipairs(cm and cm.abil or {}) do if a.kind == "melee" then stray = true end end
  check(not stray, "the caster is not given the others' swings")
end)

scenario("a pull of twenty: the overlay holds its rows; only your target unless Everything; the crowd collapses with a count", function()
  local c = newClient({})
  local sp = c.spell(1301, "Fireball", 2, { school = 4 })
  local mine = c.mob("Flamecaller", { "target" })
  local crowd = {}
  for i = 1, 20 do crowd[i] = c.mob("Flamecaller", { "nameplate" .. i }) end
  c.fire("PLAYER_TARGET_CHANGED")
  local strip
  local function shownRows()
    local n = 0
    for _, r in ipairs(c.K.Strip.rows) do if r:IsShown() then n = n + 1 end end
    return n
  end
  c.pull(30)
  for i = 1, 20 do c.cast(5 + i * 0.05, crowd[i], sp, { hits = { { "player", 100 } } }) end
  c.cast(5, mine, sp, { hits = { { "player", 100 } } })
  c.at(6.5, function()
    c.update()
    check(shownRows() == 1, "20 nameplates casting, target only: one row, got " .. shownRows())
    check(c.K.Strip.rows[1].name:GetText() == "<secret:Fireball>" and c.K.Strip.rows[1].count:GetText() == "", "the target's own cast, no count")
    c.K.Settings().who = "all"
  end)
  for i = 1, 20 do c.cast(12 + i * 0.05, crowd[i], sp, { hits = { { "player", 100 } } }) end
  c.cast(12, mine, sp, { hits = { { "player", 100 } } })
  c.at(13.5, function()
    c.update()
    check(shownRows() == 2, "Everything: the target's row and one for the crowd, got " .. shownRows())
    local counts = {}
    for _, r in ipairs(c.K.Strip.rows) do if r:IsShown() then counts[#counts + 1] = r.count:GetText() end end
    check(table.concat(counts, ",") == "x20," or table.concat(counts, ",") == ",x20", "the crowd's row counts 20: " .. table.concat(counts, ","))
    check(c.env.CuteCombatStrip:GetHeight() <= 16 + 20 * 7 + 1, "the overlay never grows past its rows")
  end)
  c.at(18, function()
    c.update()
    check(shownRows() == 0, "finished casts go after a moment, got " .. shownRows())
  end)
  c.finish()
  noErrors(c)
  check(c.ability("n:Flamecaller", 1301) and c.ability("n:Flamecaller", 1301).casts == 42, "every cast was still learned: " .. tostring(c.ability("n:Flamecaller", 1301) and c.ability("n:Flamecaller", 1301).casts))
end)

scenario("the overlay shows where you asked: boss fights only, never; instants only when asked; a quiet end when nothing was learned", function()
  local c = newClient({})
  local sp = c.spell(1401, "Smash", 1.5, { school = 1 })
  local zap = c.spell(1402, "Zap", 0, { school = 8 })
  local mob = c.mob("Ogre", { "target" })
  c.fire("PLAYER_TARGET_CHANGED")
  c.K.Settings().where = "boss"
  c.pull(20)
  c.cast(3, mob, sp, { hits = { { "player", 200 } } })
  c.at(4, function() c.update(); check(not c.env.CuteCombatStrip:IsShown(), "boss fights only: hidden against a mob") end)
  c.finish()
  check(c.ability("n:Ogre", 1401) ~= nil, "still learned while hidden")
  c.K.Settings().where = "always"
  c.pull(20)
  c.cast(3, mob, sp, { hits = { { "player", 200 } } })
  c.instant(4, mob, zap, { { "player", 50 } })
  c.at(4.2, function()
    c.update()
    local n = 0
    for _, r in ipairs(c.K.Strip.rows) do if r:IsShown() then n = n + 1 end end
    check(c.env.CuteCombatStrip:IsShown() and n == 1, "always: shown, the instant left out, got " .. n)
    c.K.Settings().instants = true
  end)
  c.instant(8, mob, zap, { { "player", 50 } })
  c.at(8.2, function()
    c.update()
    local n = 0
    for _, r in ipairs(c.K.Strip.rows) do if r:IsShown() then n = n + 1 end end
    check(n == 1, "instants asked for: its row, got " .. n)
  end)
  c.finish()
  -- a third fight teaches nothing new: the overlay is gone at once
  c.pull(20)
  c.cast(3, mob, sp, { hits = { { "player", 200 } } })
  c.play()
  c.to(c.clock + 2); c.update()
  check(not c.env.CuteCombatStrip:IsShown(), "nothing new: no line after the fight")
  c.finish()
  noErrors(c)
end)

scenario("a timeline of your own: abilities on by default (never melee), your events once and repeating, phases by time, by an ability and by hand, each warning once", function()
  local c = newClient({ party = 2 })
  local P = c.K.Plan
  local wave1 = c.spell(1501, "Flame Wave", 2, { school = 4 })
  local enrage = c.spell(1502, "Frenzy", 0, { noMeter = true })
  local boss = c.mob("Pyrelord", { "boss1" }, { class = "worldboss" })
  local enc = { id = 9100, name = "Pyrelord" }
  -- pull 1 teaches the boss
  c.pull(100, enc)
  for i = 0, 3 do c.cast(20 + i * 20, boss, wave1, { hits = wave(900) }) end
  c.melee(boss, 1, 95, 2, "player", 200)
  c.finish()
  local m = c.mobEntry("e:9100")
  local a = c.ability("e:9100", 1501)
  check(m and a and P.AbilityOn(m, a), "the wave is on the timeline by default")
  for _, x in ipairs(m.abil) do if x.kind == "melee" then check(not P.AbilityOn(m, x), "melee is never on it") end end
  -- your own additions
  local ev = P.AddEvent(m, { name = "Adds spawn", at = 30, every = 30, act = "adds" })
  local once = P.AddEvent(m, { name = "Hero", at = 10 })
  local p2 = P.AddPhase(m, { name = "Phase 2", how = "time", at = 50 })
  local inP2 = P.AddEvent(m, { name = "Run out", at = 8, phase = p2.id, act = "move" })
  local p3 = P.AddPhase(m, { name = "Burn", how = "manual" })
  check(ev and once and p2 and inP2 and p3, "events and phases saved")
  local bad, why = P.AddEvent(m, { name = " ", at = 10 })
  check(bad == nil and why == "Give it a name.", tostring(why))
  bad, why = P.AddEvent(m, { name = "x", at = nil })
  check(bad == nil and why == "A time like 1:20 or 80.", tostring(why))
  check(P.ParseTime("1:20") == 80 and P.ParseTime("80") == 80 and P.ParseTime("soon") == nil, "times read")
  P.SetAbility(m, a, "act", "move")
  P.Get(m).chat = true
  -- pull 2: the warnings as they come
  local shown0 = c.K.Warn.stats.shown
  c.pull(100, enc)
  for i = 0, 3 do c.cast(20 + i * 20, boss, wave1, { hits = wave(900) }) end
  c.at(6, function()
    c.update()
    check(c.env.CuteCombatWarn and c.env.CuteCombatWarn.text:GetText() == "Hero in 5 s", "5 s before: " .. tostring(c.env.CuteCombatWarn and c.env.CuteCombatWarn.text:GetText()))
    check(c.said[#c.said] == "PARTY: Hero in 5 s", "and to the party's chat: " .. tostring(c.said[#c.said]))
  end)
  c.at(16, function()
    c.update()
    check(c.env.CuteCombatWarn.text:GetText() == "Move: Flame Wave in 5 s", "the ability with its action: " .. c.env.CuteCombatWarn.text:GetText())
    local row = c.K.Strip.rows[1]
    check(row.name:GetText() == "Move: Flame Wave", "the overlay's next line carries the action: " .. row.name:GetText())
  end)
  c.at(26, function() c.update(); check(c.env.CuteCombatWarn.text:GetText() == "Adds: Adds spawn in 5 s", c.env.CuteCombatWarn.text:GetText()) end)
  c.at(51, function()
    c.update()
    check(c.K.Fight.cur.state.phaseAt[p2.id] ~= nil, "phase 2 began at its time")
    check(c.said[#c.said - 0]:find("Phase 2") or c.said[#c.said - 1]:find("Phase 2"), "and was said")
  end)
  c.at(54, function() c.update(); check(c.env.CuteCombatWarn.text:GetText() == "Move: Run out in 5 s" or c.env.CuteCombatWarn.text:GetText() == "Adds: Adds spawn in 5 s", "an event counted from the phase: " .. c.env.CuteCombatWarn.text:GetText()) end)
  c.at(70, function()
    c.chatLocked = true
    c.env.SlashCmdList.CUTECOMBAT("phase")
    check(c.K.Fight.cur.state.phaseAt[p3.id] ~= nil and c.env.CuteCombatWarn.text:GetText() == "Burn", "/ccombat phase begins the phase by hand")
  end)
  c.finish()
  noErrors(c)
  local said = table.concat(c.said, " | ")
  local _, heroes = said:gsub("Hero in", "")
  local _, adds = said:gsub("Adds spawn in", "")
  check(heroes == 1, "a one-off is said once, got " .. heroes)
  check(adds == 2, "the repeating one each time until chat closed (0:30, 1:00), got " .. adds)
  check(said:find("Move: Run out in"), "the phase's own event was said")
  check(not said:find("Burn"), "nothing is sent while the client closes chat")
  local d = c.K.DB().diag
  check(d.blocked >= 1 and d.said >= 5 and d.warned > shown0, "the diag counts them: " .. d.warned .. "/" .. d.said .. "/" .. d.blocked)
  -- an ability taken off stays off; a phase removed takes its events
  P.SetAbility(m, a, "off", true)
  check(not P.AbilityOn(m, a), "taken off")
  P.RemovePhase(m, p2.id)
  local left = 0
  for _, e in ipairs(P.Get(m).events) do if e.phase == p2.id then left = left + 1 end end
  check(left == 0 and #P.Get(m).phases == 1, "a phase removed takes its events with it")
end)

scenario("a phase that begins when an ability is first cast; no timeline, no warnings", function()
  local c = newClient({})
  local P = c.K.Plan
  local sp = c.spell(1601, "Shield Wall", 0, { noMeter = true })
  local hit = c.spell(1602, "Cleave", 1, { school = 1 })
  local boss = c.mob("Warlord", { "boss1" })
  local enc = { id = 9200, name = "Warlord" }
  c.pull(60, enc)
  c.instant(40, boss, sp)
  for i = 0, 4 do c.cast(5 + i * 10, boss, hit, { hits = { { "player", 400 } } }) end
  c.finish()
  local m = c.mobEntry("e:9200")
  check(c.K.Warn.stats.shown == 0 and c.K.DB().diag.warned == 0, "no timeline asked for: no warnings in pull 1")
  local wall
  for _, a in ipairs(m.abil) do if a.kind == "instant" then wall = a end end
  check(wall ~= nil, "the instant is known")
  local ph = P.AddPhase(m, { name = "Turtle", how = "ability", k = wall.k })
  P.AddEvent(m, { name = "Stop damage", at = 0, phase = ph.id, act = "stop" })
  c.pull(60, enc)
  c.instant(33, boss, sp)
  for i = 0, 4 do c.cast(5 + i * 10, boss, hit, { hits = { { "player", 400 } } }) end
  c.at(34, function()
    c.update()
    local st = c.K.Fight.cur.state
    check(st.phaseAt[ph.id] and math.abs(st.phaseAt[ph.id] - 33) < 0.01, "the phase began with the cast, at 0:33")
  end)
  c.finish()
  noErrors(c)
end)

scenario("the window's views: abilities with a tick and an action, the timeline's lines, the editor, options; a 0.1.0 save loads", function()
  local c = newClient({ party = 2 })
  local W, P = c.K.Window, c.K.Plan
  local wave1 = c.spell(1701, "Flame Wave", 2, { school = 4 })
  local boss = c.mob("Pyrelord", { "boss1" }, { class = "worldboss" })
  local enc = { id = 9300, name = "Pyrelord" }
  c.pull(70, enc)
  for i = 0, 2 do c.cast(20 + i * 20, boss, wave1, { hits = wave(900) }) end
  c.melee(boss, 1, 65, 2, "player", 200)
  c.finish()
  W.Open("e:9300")
  local m = c.mobEntry("e:9300")
  check(W.vAbil:IsShown() and not W.vTime:IsShown() and not W.vOpt:IsShown(), "it opens on Abilities")
  local r1 = W.abilRows[1]
  check(r1.name:GetText() == "Flame Wave" and r1.on:IsShown() and r1.on:GetChecked() == true and r1.act:GetText() == "Action", "the wave: ticked, no action yet")
  local melee
  for _, r in ipairs(W.abilRows) do if r:IsShown() and r.name:GetText() == "Melee" then melee = r end end
  check(melee and not melee.on:IsShown() and not melee.act:IsShown(), "melee has no timeline controls")
  -- the action menu
  r1.act.__scripts.OnClick(r1.act)
  local menu = c.menus[#c.menus]
  check(menu[1].text == "No action" and menu[2].text == "Move" and #menu == 13, "the actions: " .. #menu)
  for _, e in ipairs(menu) do if e.text == "Spread" then e.fn() end end
  check(P.Ability(m, r1.a).act == "spread" and r1.act:GetText() == "Spread", "Spread chosen: " .. r1.act:GetText())
  -- the timeline view
  W.viewButtons[2].__scripts.OnClick(W.viewButtons[2])
  check(W.vTime:IsShown() and not W.vAbil:IsShown(), "Timeline shows")
  local function lines()
    local t = {}
    for _, r in ipairs(W.timeRows) do
      if r:IsShown() then
        t[#t + 1] = r.head:IsShown() and ("# " .. r.head:GetText()) or (r.at:GetText() .. " " .. r.name:GetText() .. " [" .. r.every:GetText() .. "]")
      end
    end
    return table.concat(t, " / ")
  end
  check(lines() == "# From the pull / 0:20 Spread: Flame Wave [every 20 s]", lines())
  -- add an event with the editor
  W.vTime.addEvent.__scripts.OnClick(W.vTime.addEvent)
  local e = W.editor
  check(e:IsShown() and e.title:GetText() == "New event" and e.phase:GetText() == "From the pull" and e.act:GetText() == "No action", "the editor for an event")
  e.name:SetText("Adds spawn"); e.time:SetText("soon")
  e.save.__scripts.OnClick(e.save)
  check(e:IsShown() and e.note:GetText() == "A time like 1:20 or 80.", "a bad time says why: " .. e.note:GetText())
  e.time:SetText("0:45"); e.every:SetText("60")
  e.act.__scripts.OnClick(e.act)
  for _, x in ipairs(c.menus[#c.menus]) do if x.text == "Adds" then x.fn() end end
  e.save.__scripts.OnClick(e.save)
  check(not e:IsShown(), "saved")
  check(lines() == "# From the pull / 0:20 Spread: Flame Wave [every 20 s] / 0:45 Adds: Adds spawn [every 60 s]", lines())
  -- a phase, and an event in it
  W.vTime.addPhase.__scripts.OnClick(W.vTime.addPhase)
  check(e.title:GetText() == "New phase" and e.how:IsShown() and not e.phase:IsShown(), "the editor for a phase")
  e.name:SetText("Phase 2"); e.time:SetText("2:00")
  e.save.__scripts.OnClick(e.save)
  W.vTime.addEvent.__scripts.OnClick(W.vTime.addEvent)
  e.name:SetText("Run out"); e.time:SetText("10")
  e.phase.__scripts.OnClick(e.phase)
  for _, x in ipairs(c.menus[#c.menus]) do if x.text == "Phase 2" then x.fn() end end
  e.save.__scripts.OnClick(e.save)
  check(lines():find("# Phase 2: begins at 2:00 / %+0:10 Run out %[once%]$"), lines())
  check(W.mobRows[1].sub:GetText() == "World boss... " or W.mobRows[1].sub:GetText():find("your timeline$"), "the list marks it as yours: " .. W.mobRows[1].sub:GetText())
  -- remove: the event, then the ability (off the timeline, still on the card)
  for _, r in ipairs(W.timeRows) do if r:IsShown() and r.line.ev and r.line.ev.name == "Adds spawn" then r.remove.__scripts.OnClick(r.remove) break end end
  for _, r in ipairs(W.timeRows) do if r:IsShown() and r.line.a then r.remove.__scripts.OnClick(r.remove) break end end
  check(lines() == "# From the pull / # Phase 2: begins at 2:00 / +0:10 Run out [once]", lines())
  check(not P.AbilityOn(m, c.ability("e:9300", 1701)), "the wave is off the timeline")
  -- warn and chat ticks, the lead
  W.vTime.chat.__checked = true
  W.vTime.chat.__scripts.OnClick(W.vTime.chat)
  check(P.Get(m).chat == true, "Tell my group's chat")
  W.vTime.lead.__scripts.OnClick(W.vTime.lead)
  for _, x in ipairs(c.menus[#c.menus]) do if x.text == "8 s before" then x.fn() end end
  check(P.Get(m).lead == 8 and W.vTime.lead:GetText() == "8 s before", "the lead: " .. W.vTime.lead:GetText())
  -- options
  c.env.SlashCmdList.CUTECOMBAT("options")
  check(W.vOpt:IsShown() and W.name:GetText() == "Options", "Options shows")
  local whereB = W.vOpt.items[1]
  check(whereB:GetText() == "Always", "Show it: " .. whereB:GetText())
  whereB.__scripts.OnClick(whereB)
  for _, x in ipairs(c.menus[#c.menus]) do if x.text == "Boss fights only" then x.fn() end end
  check(c.K.Settings().where == "boss" and whereB:GetText() == "Boss fights only", "chosen: " .. whereB:GetText())
  -- the filters
  W.filterButtons[4].__scripts.OnClick(W.filterButtons[4])
  check(W.filter == "plan" and W.mobRows[1]:IsShown(), "Mine lists the one with a timeline")
  noErrors(c)
  -- a 0.1.0 save: abilities with no number, the strip switched off
  local old = newClient({})
  old.env.CuteCombatDB = { settings = { strip = false, locked = false }, mobs = { ["n:Old"] = { key = "n:Old", name = "Old", pulls = 1, secs = 10,
    abil = { { fps = {}, lives = {}, kind = "cast", len = 2, casts = 3, cut = 0, pulls = 1, gaps = { 10, 10 }, hitN = 0, hitSum = 0, targets = 0, total = 0, estN = 0 } } } } }
  local db = old.K.DB()
  check(db.settings.where == "never" and db.settings.strip == nil and db.mobs["n:Old"].abil[1].k == 1, "0.1.0's switch and abilities carried over")
  old.K.Window.Open("n:Old")
  check(old.K.Window.abilRows[1].name:GetText() == "2 s cast", "its card still draws: " .. old.K.Window.abilRows[1].name:GetText())
  noErrors(old)
end)

scenario("cost: forty mobs casting for five minutes", function()
  local c = newClient({ party = 4 })
  c.K.Settings().who = "all"
  local sp = c.spell(1801, "Bolt", 1.5, { school = 32 })
  local mobs = {}
  for i = 1, 40 do mobs[i] = c.mob("Imp", { "nameplate" .. i }) end
  c.pull(300)
  local n = 0
  for i = 1, 40 do
    for t = 2 + i * 0.07, 295, 4 do c.cast(t, mobs[i], sp, { hits = { { "player", 60 } } }); n = n + 1 end
  end
  collectgarbage(); collectgarbage()
  local kb0, t0 = collectgarbage("count"), os.clock()
  c.play()
  local fightMs = (os.clock() - t0) * 1000
  t0 = os.clock()
  c.update(); c.to(c.clock + 8); c.update()
  local joinMs = (os.clock() - t0) * 1000
  collectgarbage(); collectgarbage()
  local kb1 = collectgarbage("count")
  noErrors(c)
  local a = c.ability("n:Imp", 1801)
  check(a and a.casts == n, n .. " casts learned, got " .. tostring(a and a.casts))
  check(#a.gaps <= 40, "kept samples are capped: " .. #a.gaps)
  print(("    %d casts, %d events: %.0f ms in the fight (%.1f us an event), %.0f ms to join after it, %+.0f KB kept"):format(
    n, n * 4, fightMs, fightMs * 1000 / (n * 4), joinMs, kb1 - kb0))
  check(joinMs < 400, "the join after a five-minute fight stays under 0.4 s in the mock: " .. math.floor(joinMs))
end)

print(("%d checks, %d failed"):format(checks, failures))
if failures == 0 then print("OK") else os.exit(1) end
