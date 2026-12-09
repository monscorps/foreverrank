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
LockHighlight UnlockHighlight SetMaxLetters SetFocus SetAlpha AddLine RegisterForClicks SetNormalTexture SetHighlightTexture GetCenter
RegisterUnitEvent GetLeft GetTop SetAlphaFromBoolean GetStringWidth]]):gmatch("%S+") do METHODS[m] = true end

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
        -- (kept for the layout pass below: sizes, anchors, who is whose child)
        elseif k == "SetSize" then self.__w, self.__h = a[1], a[2]
        elseif k == "ClearAllPoints" then self.__points = {}
        elseif k == "SetAllPoints" then
          self.__points = { { "TOPLEFT", a[1], "TOPLEFT", 0, 0 }, { "BOTTOMRIGHT", a[1], "BOTTOMRIGHT", 0, 0 } }
        elseif k == "SetPoint" then
          self.__points = self.__points or {}
          local at
          for i, pt in ipairs(self.__points) do if pt[1] == a[1] then at = i end end
          self.__points[at or (#self.__points + 1)] = a
        elseif k == "SetScrollChild" then a[1].__parent = self; a[1].__scrollChild = true
        elseif k == "SetJustifyH" then self.__justify = a[1]
        elseif k == "SetFont" then self.__fontSize = a[2]
        elseif k == "GetStringWidth" then return #tostring(self.__text or "") * 6
        elseif k == "HookScript" then
          local old = self.__scripts[a[1]]
          self.__scripts[a[1]] = function(...) if old then old(...) end a[2](...) end
        elseif k == "CreateTexture" then local t = obj("Texture"); t.__parent = self; return t
        elseif k == "CreateFontString" then local t = obj("FontString"); t.__parent = self; t.__font = a[3]; return t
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
        -- (the one way a secret true/false may reach the screen: the game picks the alpha, the addon learns nothing)
        elseif k == "SetAlphaFromBoolean" then
          if opt.noAlphaFromBoolean then error("no SetAlphaFromBoolean on this client", 2) end
          self.__alpha = reveal(a[1]) and a[2] or a[3]
        elseif k == "GetLeft" then return self.__left or 40
        elseif k == "GetTop" then return self.__top or 452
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
        elseif k == "RegisterUnitEvent" then
          if opt.noUnitEvents then error("no RegisterUnitEvent on this client", 2) end
          c.events[a[1]] = c.events[a[1]] or {}
          c.events[a[1]][self] = { a[2], a[3] }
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
  env.CreateFrame = function(kind, name, parent, template)
    local o = obj(kind, name)
    o.__parent, o.__template = parent, template
    return o
  end
  env.UIParent = obj("Frame")
  env.GameFontNormal = obj("Font")
  env.GameFontHighlightSmall = obj("Font")
  env.GameTooltip = obj("GameTooltip")
  env.UISpecialFrames = {}
  env.StaticPopupDialogs = {}
  c.popups = {}
  env.StaticPopup_Show = function(name, a1, _, data) c.popups[#c.popups + 1] = { name = name, text = a1, data = data } end
  env.SlashCmdList = {}
  c.menus, c.said, c.sounds = {}, {}, 0
  env.MenuUtil = { CreateContextMenu = function(owner, gen)
    local entries, root = {}, {}
    function root:CreateRadio(text, get, set) entries[#entries + 1] = { text = text, get = get, fn = set } end
    function root:CreateCheckbox(text, get, set) entries[#entries + 1] = { text = text, get = get, fn = set, check = true } end
    function root:CreateButton(text, fn) entries[#entries + 1] = { text = text, fn = fn } end
    function root:CreateTitle() end
    function root:CreateDivider() end
    gen(owner, root)
    c.menus[#c.menus + 1] = entries
  end }
  env.IsInInstance = function() return opt.instance ~= nil, opt.instance or "none" end
  -- (the instance you are in: its name, kind, difficulty and id; c.instance may change them in a scenario)
  env.GetInstanceInfo = function()
    local i = c.instance or {}
    return i.name or opt.instanceName or "The Deadmines", opt.instance or "none", i.diff or 1, i.diffName or "Normal", 5, 0, false, i.id or 36
  end
  env.IsInGroup = function() return (opt.party or 0) > 0 or opt.raid or false end
  env.PlaySound = function() c.sounds = c.sounds + 1 end
  env.GetNumGroupMembers = function() return c.members or 0 end
  env.UnitGroupRolesAssigned = function(u) if u == "player" then return opt.role or "NONE" end return "NONE" end
  env.UnitIsDeadOrGhost = function(u) local x = c.units[u]; return x ~= nil and x.dead == true end
  -- (who leads: the player unless opt.leader is false; opt.assist; a raid's other members by c.units[...].leader/assist)
  env.UnitIsGroupLeader = function(u) if u == "player" then return opt.leader ~= false end local x = c.units[u]; return x ~= nil and x.leader == true end
  env.UnitIsGroupAssistant = function(u) if u == "player" then return opt.assist == true end local x = c.units[u]; return x ~= nil and x.assist == true end
  -- (addon messages reach every client of the same world, the sender too; none travel in a fight)
  c.addonSent, c.addonRefused = 0, 0
  env.C_ChatInfo = { InChatMessagingLockdown = function() return c.chatLocked or false end,
    SendChatMessage = function(text, kind) c.said[#c.said + 1] = kind .. ": " .. text end,
    RegisterAddonMessagePrefix = function() return 0 end,
    SendAddonMessage = function(prefix, msg, chan)
      assert(#msg <= 255, "an addon message over 255 bytes")
      if c.combat or c.addonLocked then c.addonRefused = c.addonRefused + 1 return 11 end
      if (c.throttleNext or 0) > 0 then c.throttleNext = c.throttleNext - 1; return 3 end
      if c.refuseNext then c.refuseNext = nil; return 9 end
      c.addonSent = c.addonSent + 1
      for _, other in ipairs(opt.world or { c }) do other.fire("CHAT_MSG_ADDON", prefix, msg, chan, c.units.player.name .. "-Realm") end
      return 0
    end }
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
  -- (a mob is in the fight while you are, unless the script says it stands idle; one another group fights is tapped)
  env.UnitAffectingCombat = function(unit)
    local u = c.units[unit]
    if u and u.player then return c.combat end
    -- (opt.combatHidden: a client that will not say whether an enemy is in combat)
    if opt.combatHidden and u then return secret(true) end
    return u ~= nil and (u.others == true or (c.combat and u.idle ~= true))
  end
  env.UnitIsTapDenied = function(unit) local u = c.units[unit]; return u ~= nil and u.tapped == true end
  -- (a mob has you on its threat list while it fights you: not one that stands idle, not one that fights others)
  if not opt.noThreat then
    env.UnitThreatSituation = function(who, unit)
      local u, w = c.units[unit], c.units[who]
      -- (opt.threatNil: a client whose threat list answers nothing for anybody)
      if opt.threatNil or not (u and w and c.combat) or u.idle or u.others then return nil end
      return 1
    end
  end
  -- the game's own settings: its damage meter is one (on unless the scenario turns it off)
  c.cvars = { damageMeterEnabled = opt.meterOff and "0" or "1" }
  env.C_CVar = { GetCVar = function(k) return c.cvars[k] end, SetCVar = function(k, v) c.cvars[k] = tostring(v) return true end }
  -- (as the client: an answer only when one of the two is the player or the target; for any other pair, nothing)
  local function comparable(a, b) return a == "target" or b == "target" or a == "player" or b == "player" end
  env.UnitIsUnit = function(a, b)
    if not comparable(a, b) then return end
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
  c.items = {}
  env.C_Item = { GetItemIconByID = function(id) return c.items[id] and (140000 + id) or nil end }
  env.C_Secrets_CanCompare = comparable
  env.C_Secrets = { CanCompareUnitTokens = comparable, GetSpellCastSecrecy = function(id) return c.never[id] and 0 or 1 end }
  if not opt.noMeter then
    local function meterSecret() return c.combat or c.clock < c.leftAt + c.meterDelay end
    env.C_DamageMeter = {
      IsDamageMeterAvailable = function() return true end,
      GetCombatSessionFromType = function(s, t)
        assert(s == 1 and t == 7, "meter asked for the wrong session or type")
        if meterSecret() then return secret({}) end
        local sources = {}
        -- (switched off in the game's options it is there, and tells nothing)
        for guid, spells in pairs(c.cvars.damageMeterEnabled == "1" and c.meter or {}) do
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
  c.units.player = { name = opt.name or "Ysolde", guid = "Player-1-0001", player = true }
  if opt.world then opt.world[#opt.world + 1] = c end
  for i = 1, (opt.party or 0) do c.units["party" .. i] = { name = "Mate" .. i, guid = "Player-1-000" .. (i + 1), player = true } end

  -- an event to every frame that listens for it: a frame that asked for a unit's events gets only that unit's.
  -- With opt.secretUnit an enemy cast event's unit arrives hidden (the listener still knows whose it is)
  function c.fire(event, ...)
    local list = c.events[event]
    if not list then return end
    local unit = ...
    local hide = opt.secretUnit and event:find("^UNIT_SPELLCAST") and unit ~= "player"
    for f, filter in pairs(list) do
      local fn = f.__scripts.OnEvent
      local wanted = filter == true or filter[1] == unit or filter[2] == unit
      if fn and wanted then
        if hide then fn(f, event, secret(unit), select(2, ...)) else fn(f, event, ...) end
      end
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
      c.barSeq = (c.barSeq or 0) + 1
      mob.bar = (not opt.noBarIds) and c.barSeq or nil
      for _, tok in ipairs(mob.tokens) do c.fire("UNIT_SPELLCAST_START", tok, secret("g"), sid(sp), mob.bar) end
      if o.nointr then for _, tok in ipairs(mob.tokens) do c.fire("UNIT_SPELLCAST_NOT_INTERRUPTIBLE", tok) end end
    end)
    local stop = t + (o.cutAt or sp.cast)
    c.at(stop, function()
      for _, tok in ipairs(mob.tokens) do
        if o.cutAt then
          c.fire("UNIT_SPELLCAST_INTERRUPTED", tok, secret("g"), sid(sp), secret("who"), mob.bar)
          c.fire("UNIT_SPELLCAST_STOP", tok, secret("g"), sid(sp), mob.bar)
        elseif c.opt.stopFirst then
          c.fire("UNIT_SPELLCAST_STOP", tok, secret("g"), sid(sp), mob.bar)
          c.fire("UNIT_SPELLCAST_SUCCEEDED", tok, secret("g"), sid(sp), mob.bar)
        else
          c.fire("UNIT_SPELLCAST_SUCCEEDED", tok, secret("g"), sid(sp), mob.bar)
          c.fire("UNIT_SPELLCAST_STOP", tok, secret("g"), sid(sp), mob.bar)
        end
      end
      mob.casting = nil
    end)
    if not o.cutAt then c.hits(stop + (o.travel or 0.05), mob, sp, o.hits) end
  end
  function c.instant(t, mob, sp, hits)
    c.at(t, function()
      c.barSeq = (c.barSeq or 0) + 1
      local bar = (not opt.noBarIds) and c.barSeq or nil
      for _, tok in ipairs(mob.tokens) do c.fire("UNIT_SPELLCAST_SUCCEEDED", tok, secret("g"), sid(sp), bar) end
    end)
    c.hits(t, mob, sp, hits)
  end
  function c.channel(t, mob, sp, len, ticks)
    c.at(t, function()
      mob.casting = sp
      c.barSeq = (c.barSeq or 0) + 1
      mob.bar = (not opt.noBarIds) and c.barSeq or nil
      for _, tok in ipairs(mob.tokens) do
        c.fire("UNIT_SPELLCAST_SUCCEEDED", tok, secret("g"), sid(sp), mob.bar)
        c.fire("UNIT_SPELLCAST_CHANNEL_START", tok, secret("g"), sid(sp), mob.bar)
      end
    end)
    for i, hits in ipairs(ticks or {}) do c.hits(t + i * (len / #ticks) - 0.01, mob, sp, hits) end
    c.at(t + len, function()
      for _, tok in ipairs(mob.tokens) do c.fire("UNIT_SPELLCAST_CHANNEL_STOP", tok, secret("g"), sid(sp), secret("who"), mob.bar) end
      mob.casting = nil
    end)
  end
  c.MELEE = { id = 6603, name = "Auto Attack", cast = 0, school = 1 }
  c.spells[6603] = c.MELEE
  -- a swing that did not land ("MISS", "DODGE", "PARRY", "BLOCK"), and a hit with a flag ("CRITICAL", "CRUSHING")
  function c.whiff(t, unit, how) c.at(t, function() c.fire("UNIT_COMBAT", unit, how, "", 0, 1) end) end
  -- a spell that did nothing to its target: as its own action ("RESIST", school), or as a wound of nothing with a flag
  function c.nothing(t, unit, how, school, asWound)
    c.at(t, function()
      if asWound then c.fire("UNIT_COMBAT", unit, "WOUND", how, 0, school) else c.fire("UNIT_COMBAT", unit, how, "", 0, school) end
    end)
  end
  function c.flagged(t, mob, unit, amount, flag)
    c.at(t, function()
      c.meter[c.units[unit].guid] = c.meter[c.units[unit].guid] or {}
      local list, found = c.meter[c.units[unit].guid], nil
      for _, e in ipairs(list) do if e.spellID == 6603 and e.creatureName == mob.name then found = e end end
      if found then found.totalAmount = found.totalAmount + amount
      else table.insert(list, { spellID = 6603, totalAmount = amount, creatureName = mob.name, isAvoidable = false, isDeadly = false }) end
      c.fire("UNIT_COMBAT", unit, "WOUND", flag, amount, 1)
    end)
  end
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
      if encounter then c.fire("ENCOUNTER_END", encounter.id, encounter.name, 1, 5, c.kill and 1 or 0) end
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

----------------------------------------------------------------------------
-- The layout pass: the mock does not draw, but it keeps every size and anchor the addon set, so a window can be laid
-- out as the game would and measured. layoutProblems(root) lists, for what is shown inside root:
--   two controls (buttons, tick boxes, edit boxes) on one another
--   a text on a control that is not its own, or on another text
--   a control or a text outside the window, or cut by the frame it sits in
--   a button's caption wider than its button; a text wider than the room it was given (unless the addon marked the
--     text .mayCut: a name of unknown length, which the game ends in "...")
-- Text sizes are estimates from the font's size: generous enough that a pass here is a pass in the game.
----------------------------------------------------------------------------
local FX = { LEFT = 0, CENTER = 0.5, RIGHT = 1, TOP = 0.5, BOTTOM = 0.5, TOPLEFT = 0, TOPRIGHT = 1, BOTTOMLEFT = 0, BOTTOMRIGHT = 1 }
local FY = { LEFT = 0.5, CENTER = 0.5, RIGHT = 0.5, TOP = 0, BOTTOM = 1, TOPLEFT = 0, TOPRIGHT = 0, BOTTOMLEFT = 1, BOTTOMRIGHT = 1 }
local function fontOf(o)
  local f = tostring(o.__font or "")
  local size = o.__fontSize or (f:find("Huge") and 20) or (f:find("Large") and 16) or (f:find("Small") and 10) or 12
  return size * 0.55, size + 2 -- (a character's width, a line's height)
end
local function plainText(o)
  local t = tostring(o.__text or "")
  t = t:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("<secret:(.-)>", "%1")
  return t
end
local function textWidth(o)
  local per = fontOf(o)
  local widest = 0
  for line in (plainText(o) .. "\n"):gmatch("(.-)\n") do if #line * per > widest then widest = #line * per end end
  return widest
end
local function anchorOf(o, a)
  local point, rel, relPoint, x, y = a[1], a[2], a[3], a[4], a[5]
  if type(rel) == "number" or (rel == nil and type(relPoint) ~= "string") then x, y, rel, relPoint = a[2], a[3], nil, nil end
  return point, rel or o.__parent, relPoint or point, x or 0, y or 0
end
local function rectOf(o, root, depth)
  depth = depth or 0
  assert(depth < 40, "anchors go in a circle")
  if o == root then return 0, o.__w or 0, 0, -(o.__h or 0) end
  local pts = o.__points or {}
  if #pts == 0 then
    if not o.__parent then return nil end
    pts = { { "TOPLEFT" } } -- (a scroll child sits at its scroll frame's top left)
  end
  local w, h = o.__w, o.__h
  if o.__kind == "FontString" then
    local _, lineH = fontOf(o)
    w = w or textWidth(o)
    local lines = select(2, plainText(o):gsub("\n", "")) + 1
    h = h or lineH * lines
  end
  local L, R, T, B
  for _, a in ipairs(pts) do
    local point, rel, relPoint, x, y = anchorOf(o, a)
    if not rel then return nil end
    local l, r, t, b = rectOf(rel, root, depth + 1)
    if not l then return nil end
    local ax = l + (r - l) * FX[relPoint] + x
    local ay = t + (b - t) * FY[relPoint] + y
    if #pts == 1 then
      w, h = w or 0, h or 0
      L = ax - w * FX[point]; R = L + w
      T = ay + h * FY[point]; B = T - h
    else
      if FX[point] == 0 then L = ax elseif FX[point] == 1 then R = ax end
      if FY[point] == 0 then T = ay elseif FY[point] == 1 then B = ay end
    end
  end
  if #pts > 1 then
    if L and not R then R = L + (w or 0) end
    if R and not L then L = R - (w or 0) end
    if T and not B then B = T - (h or 0) end
    if B and not T then T = B + (h or 0) end
    if not L then L, R = 0, w or 0 end
    if not T then T, B = 0, -(h or 0) end
  end
  return L, R, T, B
end
local CONTROL = { Button = true, CheckButton = true, EditBox = true }
local function layoutProblems(c, root)
  local problems = {}
  local function inside(o)
    local p = o
    while p do
      if p.__shown == false then return false end
      if p == root then return true end
      p = p.__parent
    end
    return false
  end
  local function clip(o) -- the frame that cuts o: the nearest scroll frame above it, else the window
    local p = o.__parent
    while p and p ~= root do
      if p.__kind == "ScrollFrame" then return p end
      p = p.__parent
    end
    return root
  end
  local function isAbove(a, o) -- a is o or one of o's parents
    local p = o
    while p do if p == a then return true end p = p.__parent end
    return false
  end
  local items = {}
  for _, o in ipairs(c.frames) do
    local control, text = CONTROL[o.__kind], o.__kind == "FontString" and plainText(o) ~= ""
    if (control or text) and o ~= root and inside(o) then
      local l, r, t, b = rectOf(o, root)
      if l then
        local it = { o = o, control = control, name = (control and (o.__kind .. " \"" .. plainText(o) .. "\"") or ("text \"" .. plainText(o):sub(1, 40) .. "\"")) }
        if text then
          -- (the text itself, not the room it was given: from the side it is set against)
          local tw = textWidth(o)
          local room = r - l
          if o.__w and tw > o.__w * 1.02 and not o.mayCut then problems[#problems + 1] = it.name .. " is cut: about " .. math.floor(tw) .. " px in " .. math.floor(o.__w) end
          if tw < room then
            if o.__justify == "RIGHT" then l = r - tw elseif o.__justify == "CENTER" then l = l + (room - tw) / 2; r = l + tw else r = l + tw end
          end
        elseif o.__kind ~= "EditBox" and o.__kind ~= "CheckButton" and plainText(o) ~= "" then
          local per = fontOf({ __font = "GameFontNormal" })
          local tw = #plainText(o) * per + 14
          if tw > (r - l) + 1 then problems[#problems + 1] = it.name .. ": the caption needs about " .. math.floor(tw) .. " px, the button is " .. math.floor(r - l) end
        end
        local cf = clip(o)
        local cl, cr, ct, cb = rectOf(cf, root)
        it.l, it.r, it.t, it.b = math.max(l, cl), math.min(r, cr), math.min(t, ct), math.max(b, cb)
        local visible = it.r - it.l > 1 and it.t - it.b > 1
        -- (scrolled out of a list is not a fault: cut by the window, or half cut sideways by its frame, is)
        if visible then
          if cf == root and (l < cl - 1 or r > cr + 1 or t > ct + 1 or b < cb - 1) then problems[#problems + 1] = it.name .. " reaches outside the window" end
          if cf ~= root and (l < cl - 1 or r > cr + 1) then problems[#problems + 1] = it.name .. " is cut sideways by its list" end
          items[#items + 1] = it
        end
      end
    end
  end
  for i = 1, #items do
    for j = i + 1, #items do
      local a, b = items[i], items[j]
      if (a.control or b.control or true) and not isAbove(a.o, b.o) and not isAbove(b.o, a.o) then
        local ox = math.min(a.r, b.r) - math.max(a.l, b.l)
        local oy = math.min(a.t, b.t) - math.max(a.b, b.b)
        -- (a tick box's own art is smaller than its 24 px frame, and texts have air above and below: a few px may touch)
        if ox > 2 and oy > 4 then
          problems[#problems + 1] = a.name .. " and " .. b.name .. " overlap by " .. math.floor(ox) .. " x " .. math.floor(oy) .. " px"
        end
      end
    end
  end
  return problems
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
  check(melee and melee.id == 6603 and melee.mel and melee.mel.n >= 25, "melee kept apart and named, its swings counted")
  if melee then
    local t = c.text(melee, m)
    check(t:find("^hits 84 %(80%-88%); a swing every 2.2 s; ~38 a second; Physical; from 27 swings$"), "the melee row: " .. t)
  end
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
    local row = c.K.Strip.nrows[1]
    check(c.env.CuteCombatNext:IsShown() and row:IsShown() and row.name:GetText() == "Flame Wave" and row.when:GetText() == "5",
      "the timeline overlay's next line: " .. row.name:GetText() .. " " .. row.when:GetText())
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
  -- (the zone's run of pulls leads the list; the mob is under it)
  check(W.mobRows[1].name:GetText() == "Pulls: Duskwood" and W.mobRows[1].sub:GetText() == "1 pull, out in the world" and W.mobRows[2] and W.mobRows[2].name:GetText() == "Morbent Fel", "the mob is listed, under the zone's pulls")
  check(W.mobRows[2].sub:GetText() == "Elite, Undead, level 32, 1 pull", "its line: " .. W.mobRows[2].sub:GetText())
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
  local ask = c.popups[#c.popups]
  check(c.mobEntry("n:Morbent Fel") ~= nil and ask and ask.name == "CUTECOMBAT_FORGET_ONE" and ask.text == "Morbent Fel", "Forget this one asks first, by name")
  c.env.StaticPopupDialogs.CUTECOMBAT_FORGET_ONE.OnAccept({}, ask.data)
  check(c.mobEntry("n:Morbent Fel") == nil, "Yes forgets it")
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
    if m then check(c.text(m.abil[1], m):find("^hits %d+ %(%d+%-%d+%); a swing every [%d%.]+ s"), name .. "'s melee card: " .. c.text(m.abil[1], m)) end
  end
  local cm = c.mobEntry("n:Cultist")
  check(cm and c.ability("n:Cultist", 1201) and c.ability("n:Cultist", 1201).casts == 3, "the caster keeps its bolt with its casts")
  -- (the wolf and the bear both swung at the player: told apart by the size of their hits, each sum checked)
  local wolf, bear = c.mobEntry("n:Wolf"), c.mobEntry("n:Bear")
  check(wolf.abil[1].mel.max < 60 and bear.abil[1].mel.min > 100, "two on one member, two sizes: each its own hits")
  check(math.abs(c.K.Learn.Swing(wolf.abil[1].mel) - 2.0) < 0.05 and math.abs(c.K.Learn.Swing(bear.abil[1].mel) - 3.0) < 0.05, "and its own swing time")
  local stray = false
  for _, a in ipairs(cm and cm.abil or {}) do if a.kind == "melee" then stray = true end end
  check(not stray, "the caster is not given the others' swings")
end)

scenario("a pull of twenty: the overlay holds its rows: your target's cast, and one row with a count for the crowd", function()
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
    check(shownRows() == 2, "20 name plates and your target casting: your target's row and one for the crowd, got " .. shownRows())
    local own = 0
    for _, r in ipairs(c.K.Strip.rows) do if r:IsShown() and r.name:GetText() == "<secret:Fireball>" and r.count:GetText() == "" then own = own + 1 end end
    check(own == 1, "the target's own cast has its row, with no count")
  end)
  for i = 1, 20 do c.cast(12 + i * 0.05, crowd[i], sp, { hits = { { "player", 100 } } }) end
  c.cast(12, mine, sp, { hits = { { "player", 100 } } })
  c.at(13.5, function()
    c.update()
    check(shownRows() == 2, "the next wave: again the target's row and one for the crowd, got " .. shownRows())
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
  -- (this one checks the timeline's own clockwork: everything to chat, no gap; the settings have their own scenario)
  c.K.Settings().chatWhat, c.K.Settings().chatGap = "all", 0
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
    local row = c.K.Strip.nrows[1]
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
  local mine
  for _, r in ipairs(W.mobRows) do if r:IsShown() and r.sub:GetText():find("your timeline$") then mine = r end end
  check(mine ~= nil, "the list marks it as yours")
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


scenario("a timeline sent to the group before the pull runs on their own clients; never without their say-so; nothing travels in a fight", function()
  local world = {}
  local a = newClient({ party = 2, name = "Ysolde", world = world })
  local off = newClient({ party = 2, name = "Orren", world = world })
  local b = newClient({ party = 2, name = "Brann", world = world })
  b.K.Settings().takeShared = true
  local P = a.K.Plan
  local function teach(c)
    c.spell(1901, "Flame Wave", 2, { school = 4 })
    c.spell(1902, "Shield Wall", 0, { noMeter = true, never = true })
  end
  teach(a); teach(b); teach(off)
  local boss = a.mob("Pyrelord", { "boss1" }, { class = "worldboss" })
  local enc = { id = 9400, name = "Pyrelord" }
  a.pull(100, enc)
  for i = 0, 3 do a.cast(20 + i * 20, boss, a.spells[1901], { hits = wave(900) }) end
  a.instant(65, boss, a.spells[1902])
  a.finish()
  local m = a.mobEntry("e:9400")
  local wall
  for _, x in ipairs(m.abil) do if x.id == 1902 then wall = x end end
  check(wall ~= nil, "the sender knows the wall by its spell (never secret)")
  P.AddEvent(m, { name = "Adds spawn", at = 30, every = 30, act = "adds" })
  local ph = P.AddPhase(m, { name = "Turtle", how = "ability", k = wall.k })
  P.AddEvent(m, { name = "Stop damage", at = 1, phase = ph.id, act = "stop" })
  P.SetAbility(m, a.ability("e:9400", 1901), "act", "move")
  P.SetAbility(m, wall, "off", true)
  -- sent in a fight: it waits, nothing goes, and it goes as the fight ends
  a.combat = true
  local ok, why = a.K.Share.Send(m)
  check(ok == true, "a send in a fight is taken: " .. tostring(why))
  a.to(a.clock + 4)
  check(a.addonSent == 0 and a.addonRefused == 0 and a.K.Share.waiting == true and b.K.Share.Count() == 0, "but nothing is tried in the fight: it waits")
  a.K.Window.Open("e:9400", "time")
  check(a.K.Window.vTime.note:GetText() == "Version 1 waits: the game takes no addon messages right now.", a.K.Window.vTime.note:GetText())
  a.combat = false
  a.fire("PLAYER_REGEN_ENABLED")
  a.to(a.clock + 3)
  check(a.addonSent >= 1 and a.addonSent <= 3, "in a few short messages: " .. a.addonSent)
  check(off.K.Share.Count() == 0, "a member who did not tick the option keeps nothing")
  check(a.K.Share.Count() == 0, "the sender's own echo is not kept")
  check(b.K.Share.Count() == 1, "the member who takes timelines has it")
  local said = table.concat(b.chat, "\n")
  check(said:find("Ysolde sent a timeline for Pyrelord. It runs on your screen from the pull."), "and is told: " .. said)
  -- the receiver's window lists it, read only
  b.K.Window.Open()
  local W = b.K.Window
  check(W.mobRows[1].name:GetText() == "Pyrelord" and W.mobRows[1].sub:GetText() == "Timeline from Ysolde", W.mobRows[1].sub:GetText())
  check(W.vTime:IsShown() and not W.vTime.addEvent:IsShown() and not W.timeRows[2].remove:IsShown(), "shown as a timeline, not editable")
  local lines = {}
  for _, r in ipairs(W.timeRows) do if r:IsShown() then lines[#lines + 1] = r.head:IsShown() and ("# " .. r.head:GetText()) or (r.at:GetText() .. " " .. r.name:GetText()) end end
  check(table.concat(lines, " / ") == "# From the pull / 0:20 Move: Flame Wave / 0:30 Adds: Adds spawn / # Turtle: begins when Shield Wall is cast / +0:01 Stop casting: Stop damage",
    table.concat(lines, " / "))
  -- the receiver's first pull ever of this boss: warned from the encounter's start by its own clock
  local bboss = b.mob("Pyrelord", { "boss1" }, { class = "worldboss" })
  b.pull(100, enc)
  for i = 0, 3 do b.cast(20 + i * 20, bboss, b.spells[1901], { hits = wave(900) }) end
  b.instant(65, bboss, b.spells[1902])
  local sentBefore = b.addonSent + a.addonSent
  b.at(16, function() check(b.env.CuteCombatWarn and b.env.CuteCombatWarn.text:GetText() == "Move: Flame Wave in 5 s", "the sender's ability line, named from its spell: " .. tostring(b.env.CuteCombatWarn and b.env.CuteCombatWarn.text:GetText())) end)
  b.at(26, function() check(b.env.CuteCombatWarn.text:GetText() == "Adds: Adds spawn in 5 s", b.env.CuteCombatWarn.text:GetText()) end)
  b.at(36, function() check(b.env.CuteCombatWarn.text:GetText() == "Move: Flame Wave in 5 s", "the interval the sender learned: " .. b.env.CuteCombatWarn.text:GetText()) end)
  b.at(65.5, function()
    b.update()
    check(b.K.Fight.cur.sentState and b.K.Fight.cur.sentState.phaseAt[1] ~= nil, "the phase began when the reader's own client saw that spell")
    check(b.K.Strip.rows[1].name:GetText():find("Stop casting: Stop damage") or b.K.Strip.rows[2].name:GetText():find("Stop casting: Stop damage") or b.env.CuteCombatWarn.text:GetText():find("Stop damage"), "its event follows")
  end)
  b.finish()
  noErrors(a); noErrors(b); noErrors(off)
  check(b.addonSent + a.addonSent == sentBefore, "no message travelled in the fight")
  check(#b.said == 0, "a timeline you were sent never talks in chat for you")
  -- now the reader has fought it: a timeline of their own for it wins
  local bm = b.mobEntry("e:9400")
  check(bm ~= nil, "the reader learned the boss too")
  b.K.Plan.AddEvent(bm, { name = "My own call", at = 12 })
  b.pull(30, enc)
  b.cast(20, bboss, b.spells[1901], { hits = wave(900) })
  b.at(8, function() check(b.env.CuteCombatWarn.text:GetText() == "My own call in 5 s", "your own timeline wins: " .. b.env.CuteCombatWarn.text:GetText()) end)
  b.finish()
  noErrors(b)
  -- the wave's spell is hidden in the fight, the reader has learned it, and a sent timeline is kept beside their own:
  -- a cast still reaches the sent one's state without an error
  b.K.Plan.Get(bm).events = {}
  b.pull(30, enc)
  b.cast(10, bboss, b.spells[1901], { hits = wave(900) })
  b.finish()
  noErrors(b)
  -- the log stays on the mob you are looking at when a fight ends
  b.K.Window.Open()
  b.K.Window.key = "e:9400"
  local other = b.mob("Rat", { "target" })
  b.fire("PLAYER_TARGET_CHANGED")
  b.pull(10)
  b.melee(other, 1, 8, 2, "player", 10)
  b.finish()
  check(b.mobEntry("n:Rat") ~= nil and b.K.Window.key == "e:9400", "a fight's end leaves the open log where it was: " .. tostring(b.K.Window.key))
  -- a broken message is refused, and counted
  b.fire("CHAT_MSG_ADDON", "CuteCombat", "T7:1:1:garbage", "PARTY", "Ysolde-Realm")
  check(b.K.Share.stats.refused == 1 and b.K.Share.Count() == 1, "an unreadable timeline is dropped")
  -- Options: forget what was received
  b.env.SlashCmdList.CUTECOMBAT("options")
  local forget
  for _, it in ipairs(W.vOpt.items) do if it:GetText():find("^Forget 1 received timeline$") then forget = it end end
  check(forget ~= nil, "Options offers to forget it")
  if forget then forget.__scripts.OnClick(forget) end
  check(b.K.Share.Count() == 0, "forgotten")
  b.env.SlashCmdList.CUTECOMBAT("diag")
  check(table.concat(b.chat, "\n"):find("Sharing since login: take them on; sent 0 messages, received 1, unreadable 1, kept 0."), "the diag's sharing line")
end)

scenario("an event changed in place from its row; Send to group only while grouped", function()
  local c = newClient({ party = 1 })
  local W, P = c.K.Window, c.K.Plan
  local sp = c.spell(2001, "Slam", 1.5, { school = 1 })
  local mob = c.mob("Brute", { "target" }, { class = "elite" })
  c.fire("PLAYER_TARGET_CHANGED")
  c.pull(30)
  for i = 0, 2 do c.cast(3 + i * 9, mob, sp, { hits = { { "player", 300 } } }) end
  c.finish()
  local m = c.mobEntry("n:Brute")
  P.AddEvent(m, { name = "Kite", at = 15, act = "move" })
  W.Open("n:Brute", "time")
  check(W.vTime.send:IsShown(), "in a party: Send to group shows")
  local row
  for _, r in ipairs(W.timeRows) do if r:IsShown() and r.line.ev then row = r end end
  check(row and row.edit:IsShown(), "an event of yours has Edit")
  row.edit.__scripts.OnClick(row.edit)
  local e = W.editor
  check(e:IsShown() and e.title:GetText() == "Change event" and e.name:GetText() == "Kite" and e.time:GetText() == "0:15" and e.act:GetText() == "Move", "the editor holds it: " .. e.name:GetText() .. " " .. e.time:GetText())
  e.name:SetText("Kite left"); e.time:SetText("0:25"); e.every:SetText("40")
  e.save.__scripts.OnClick(e.save)
  local ev = P.Get(m).events[1]
  check(#P.Get(m).events == 1 and ev.name == "Kite left" and ev.at == 25 and ev.every == 40 and ev.act == "move", "changed in place, not added again")
  noErrors(c)
  local solo = newClient({})
  solo.env.CuteCombatDB = { mobs = { ["n:Brute"] = { key = "n:Brute", name = "Brute", pulls = 1, secs = 30, abil = {} } } }
  solo.K.Window.Open("n:Brute", "time")
  check(not solo.K.Window.vTime.send:IsShown(), "alone: nothing to send to")
  local ok, why = solo.K.Share.Send(solo.K.DB().mobs["n:Brute"])
  check(ok == false and why == "You are in no group.", tostring(why))
  noErrors(solo)
end)


scenario("only the raid's leader and assistants announce and send; chat takes what you chose, never two lines inside the gap", function()
  local function raid(opt)
    opt.raid = true
    local c = newClient(opt)
    c.units.raid1 = { name = "Helga", guid = "Player-1-0100", player = true, leader = true }
    c.units.raid2 = { name = "Orren", guid = "Player-1-0101", player = true, assist = true }
    c.units.raid3 = { name = "Brann", guid = "Player-1-0102", player = true }
    return c
  end
  local function boss(c, chat)
    local sp = c.spell(2101, "Flame Wave", 2, { school = 4 })
    local b = c.mob("Pyrelord", { "boss1" })
    c.env.CuteCombatDB = c.env.CuteCombatDB or {}
    local m = { key = "e:9500", name = "Pyrelord", boss = 9500, pulls = 1, secs = 60, abil = {} }
    c.K.DB().mobs["e:9500"] = m
    local P = c.K.Plan
    P.AddEvent(m, { name = "Adds spawn", at = 10, act = "adds" })
    P.AddEvent(m, { name = "Just a note", at = 10.2 })
    P.AddEvent(m, { name = "Spread out", at = 11, act = "spread" })
    P.AddEvent(m, { name = "Run", at = 20, act = "move" })
    P.Get(m).chat = chat
    return m
  end
  local enc = { id = 9500, name = "Pyrelord" }
  -- a plain member with the chat tick on: warned on screen, silent in chat
  local member = raid({ name = "Brann", leader = false })
  boss(member, true)
  local function fightIt(c) c.pull(30, enc); c.melee({ name = "Pyrelord" }, 1, 28, 3, "raid3", 100); c.finish() end
  fightIt(member)
  check(#member.said == 0 and member.K.DB().diag.warned == 4, "a member is warned and says nothing: " .. #member.said .. "/" .. member.K.DB().diag.warned)
  local ok, why = member.K.Share.Send(member.K.DB().mobs["e:9500"])
  check(ok == false and why == "In a raid only its leader and assistants send a timeline.", tostring(why))
  member.K.Window.Open("e:9500", "time")
  check(not member.K.Window.vTime.chat:IsShown() and not member.K.Window.vTime.send:IsShown() and member.K.Window.vTime.note:GetText():find("^Only the raid's leader"), "the Timeline view says why")
  noErrors(member)
  -- an assistant: lines with an action only, two due together as one line, the third inside the gap left out
  local lead = raid({ name = "Orren", leader = false, assist = true })
  boss(lead, true)
  fightIt(lead)
  check(#lead.said == 2, "two lines to chat, got " .. #lead.said .. ": " .. table.concat(lead.said, " // "))
  check(lead.said[1] == "RAID: Adds: Adds spawn in 5 s", "the first: an action line alone (the note has none): " .. tostring(lead.said[1]))
  check(lead.said[2] == "RAID: Move: Run in 5 s", "Spread, 1 s later, fell inside the 3 s gap: " .. tostring(lead.said[2]))
  check(lead.K.DB().diag.thinned == 1 and lead.K.DB().diag.warned == 4, "the screen showed all four; the diag counts the one left out")
  -- everything, no gap, as a raid warning
  lead.K.Settings().chatWhat, lead.K.Settings().chatGap, lead.K.Settings().chatChannel = "all", 0, "RAID_WARNING"
  lead.said = {}
  fightIt(lead)
  check(#lead.said == 4 and lead.said[2] == "RAID_WARNING: Just a note in 5 s", "all four as raid warnings: " .. table.concat(lead.said, " // "))
  lead.K.Window.Open("e:9500", "time")
  check(lead.K.Window.vTime.chat:IsShown() and lead.K.Window.vTime.send:IsShown(), "an assistant has the chat tick and Send")
  noErrors(lead)
  -- a raid member takes a timeline from the leader or an assistant only
  local taker = raid({ name = "Mira", leader = false })
  taker.K.Settings().takeShared = true
  local text = "H^1^e:9500^Pyrelord^5\nE^10^^adds^0^^Adds spawn"
  taker.fire("CHAT_MSG_ADDON", "CuteCombat", "T1:1:1:" .. text, "RAID", "Brann-Realm")
  check(taker.K.Share.Count() == 0 and taker.K.Share.stats.refused == 1, "from a plain member: not taken")
  taker.fire("CHAT_MSG_ADDON", "CuteCombat", "T2:1:1:" .. text, "RAID", "Orren-Realm")
  check(taker.K.Share.Count() == 1, "from an assistant: taken")
  noErrors(taker)
end)


----------------------------------------------------------------------------
-- 0.3.0 (the owner: "our raid will be going in blind", "only one person creating the tactic and timeline", "latency
-- lag accuracy and all that is key", send "on auto if in raid lead or assist")
----------------------------------------------------------------------------
local function raidOf(opt)
  opt.raid = true
  local c = newClient(opt)
  c.units.raid1 = { name = "Helga", guid = "Player-1-0100", player = true, leader = true }
  c.units.raid2 = { name = "Orren", guid = "Player-1-0101", player = true, assist = true }
  c.units.raid3 = { name = "Brann", guid = "Player-1-0102", player = true }
  c.members = 3
  return c
end
local ENC = { id = 9600, name = "Pyrelord" }
-- the leader's client after two pulls of a boss whose wave comes first at 0:20, then every 20 s
local function leaderWithBoss(world, extra)
  local opt = { name = "Helga", world = world }
  for k, v in pairs(extra or {}) do opt[k] = v end
  local a = raidOf(opt)
  a.spell(2201, "Flame Wave", 2, { school = 4 })
  local boss = a.mob("Pyrelord", { "boss1" }, { class = "worldboss" })
  a.pull(90, ENC)
  for i = 0, 3 do a.cast(20 + i * 20, boss, a.spells[2201], { hits = { { "raid3", 900 } } }) end
  a.finish()
  return a, a.mobEntry("e:9600"), boss
end

scenario("a follower's own client keeps time with the boss: a wave that comes late moves the next warning, with no message in the fight", function()
  local world = {}
  local a, m = leaderWithBoss(world)
  local b = raidOf({ name = "Brann", leader = false, world = world })
  b.K.Settings().takeShared = true
  b.spell(2201, "Flame Wave", 2, { school = 4 })
  a.K.Plan.SetAbility(m, a.ability("e:9600", 2201), "act", "move")
  check(a.K.Share.Send(m) == true, "the leader sends")
  a.to(a.clock + 2)
  local got = b.K.Share.For("e:9600")
  check(got and #got.abil == 1 and got.abil[1].kind == "cast" and got.abil[1].len == 2, "the ability travelled with how it is cast")
  -- on the follower the boss is slow today: the wave at 0:23 and 0:46, not 0:20 and 0:40
  local bb = b.mob("Pyrelord", { "boss1" }, { class = "worldboss" })
  b.pull(70, ENC)
  b.cast(23, bb, b.spells[2201], { hits = { { "raid3", 900 } } })
  b.cast(46, bb, b.spells[2201], { hits = { { "raid3", 900 } } })
  local shown = {}
  local function watch(t) b.at(t, function() shown[#shown + 1] = t .. "=" .. tostring(b.env.CuteCombatWarn and b.env.CuteCombatWarn:IsShown() and b.env.CuteCombatWarn.text:GetText()) end) end
  watch(15.5); watch(38.5); watch(40.5); watch(61.5)
  local sentBefore = a.addonSent + b.addonSent
  b.finish()
  noErrors(a); noErrors(b)
  check(shown[1] == "15.5=Move: Flame Wave in 5 s", "the first from the author's timing, 5 s before 0:20: " .. shown[1])
  check(shown[2] == "38.5=Move: Flame Wave in 5 s", "after the late wave at 0:23 (seen at its end, 0:25) the next is expected at 0:43: warned from 0:38: " .. shown[2])
  check(shown[4] == "61.5=Move: Flame Wave in 5 s", "and after 0:46, at 1:06: warned from 1:01: " .. shown[4])
  check(a.addonSent + b.addonSent == sentBefore, "nothing was sent in the fight")
end)

scenario("one author: an assistant who takes timelines follows the leader's and stays silent; their own runs again once they change it", function()
  local world = {}
  local a, m = leaderWithBoss(world)
  a.K.Plan.AddEvent(m, { name = "Adds spawn", at = 10, act = "adds" })
  a.K.Plan.Get(m).chat = true
  -- the assistant has an older timeline of their own for the same boss, chat ticked
  local o = raidOf({ name = "Orren", leader = false, assist = true, world = world })
  o.K.Settings().takeShared = true
  o.spell(2201, "Flame Wave", 2, { school = 4 })
  local ob = o.mob("Pyrelord", { "boss1" }, { class = "worldboss" })
  o.pull(30, ENC); o.cast(20, ob, o.spells[2201], { hits = { { "raid3", 900 } } }); o.finish()
  local om = o.mobEntry("e:9600")
  o.K.Plan.AddEvent(om, { name = "Old call", at = 12, act = "move" })
  o.K.Plan.Get(om).chat = true
  o.to(o.clock + 5)
  a.to(a.clock + 5)
  check(a.K.Share.Send(m) == true, "the leader sends theirs after the assistant wrote their own")
  a.to(a.clock + 2)
  o.said = {}
  o.pull(30, ENC); o.cast(20, ob, o.spells[2201], { hits = { { "raid3", 900 } } })
  o.at(6, function() check(o.env.CuteCombatWarn.text:GetText() == "Adds: Adds spawn in 5 s", "the assistant's screen runs the leader's: " .. o.env.CuteCombatWarn.text:GetText()) end)
  o.finish()
  check(#o.said == 0, "and says nothing in chat: the author speaks, got " .. table.concat(o.said, " // "))
  o.K.Window.Open("e:9600", "time")
  check(o.K.Window.vTime.note:GetText() == "Helga's timeline runs for this. Yours runs again once you change it.", o.K.Window.vTime.note:GetText())
  -- the assistant changes their own: it is the newer one now
  o.to(o.clock + 3)
  o.K.Plan.AddEvent(om, { name = "New call", at = 14, act = "spread" })
  o.said = {}
  o.pull(30, ENC); o.cast(20, ob, o.spells[2201], { hits = { { "raid3", 900 } } })
  o.at(8, function() check(o.env.CuteCombatWarn.text:GetText() == "Move: Old call in 5 s", "their own runs again: " .. o.env.CuteCombatWarn.text:GetText()) end)
  o.finish()
  check(#o.said >= 1 and o.said[1]:find("Old call"), "and they are its voice")
  -- with Follow off, your own always runs
  o.K.Settings().follow = false
  a.K.Plan.AddEvent(m, { name = "Later", at = 40 })
  a.to(a.clock + 3)
  a.K.Share.Send(m); a.to(a.clock + 2)
  o.pull(30, ENC); o.cast(20, ob, o.spells[2201], { hits = { { "raid3", 900 } } })
  o.at(8, function() check(o.env.CuteCombatWarn.text:GetText() == "Move: Old call in 5 s", "Follow off: your own: " .. o.env.CuteCombatWarn.text:GetText()) end)
  o.finish()
  noErrors(a); noErrors(o)
end)

scenario("a leader's timeline goes out by itself: once for a burst of changes, at a ready check, to a newcomer, after a fight; versions count up", function()
  local world = {}
  local a, m = leaderWithBoss(world)
  local b = raidOf({ name = "Brann", leader = false, world = world })
  b.K.Settings().takeShared = true
  local P = a.K.Plan
  P.AddEvent(m, { name = "Quiet", at = 5 })
  a.to(a.clock + 8)
  check(a.K.Share.stats.timelines == 0, "off by default: nothing goes out by itself")
  a.K.Settings().autoSend = true
  P.AddEvent(m, { name = "One", at = 10 }); P.AddEvent(m, { name = "Two", at = 20 }); P.AddEvent(m, { name = "Three", at = 30 })
  a.to(a.clock + 3)
  check(a.K.Share.stats.timelines == 0, "not before the edits settle")
  a.to(a.clock + 4)
  check(a.K.Share.stats.timelines == 1 and P.Get(m).ver == 1, "three changes, one send: " .. a.K.Share.stats.timelines)
  local e = b.K.Share.Entry("e:9600")
  check(e and e.m.ver == 1 and #e.m.plan.events == 4 and e.m.author == "Helga", "the follower has version 1 with all four events")
  local told = #b.chat
  a.fire("READY_CHECK", "Helga", 30)
  a.to(a.clock + 2)
  check(a.K.Share.stats.timelines == 2 and b.K.Share.Entry("e:9600").m.ver == 2, "a ready check sends the newest again")
  check(#b.chat == told, "a new version of the same timeline is not announced again")
  a.members = 4
  a.fire("GROUP_ROSTER_UPDATE")
  a.to(a.clock + 6)
  check(a.K.Share.stats.timelines == 2, "a newcomer: not at once")
  a.to(a.clock + 6)
  check(a.K.Share.stats.timelines == 3, "but ten seconds on: " .. a.K.Share.stats.timelines)
  -- a change made in a fight goes out when it ends, with what the fight taught
  local boss = a.units.boss1
  a.pull(40, ENC)
  a.cast(20, boss, a.spells[2201], { hits = { { "raid3", 900 } } })
  a.at(10, function() P.AddEvent(m, { name = "Mid-fight idea", at = 33 }) end)
  a.at(30, function() check(a.K.Share.stats.timelines == 3 and a.addonRefused == 0, "nothing is tried in the fight") end)
  a.finish()
  a.to(a.clock + 6)
  check(a.K.Share.stats.timelines == 4, "sent after the fight: " .. a.K.Share.stats.timelines)
  check(#b.K.Share.Entry("e:9600").m.plan.events == 5, "the follower has the mid-fight idea")
  -- the window says what went out
  a.K.Window.Open("e:9600", "time")
  local v = a.K.Window.vTime
  check(v.auto:IsShown() and v.auto:GetChecked() == true and v.note:GetText() == "Version 4 went out to your group.", "By itself is ticked; the note: " .. v.note:GetText())
  -- a plain member cannot turn it into spam: nothing goes out for them
  local c = raidOf({ name = "Mira", leader = false, world = world })
  c.K.Settings().autoSend = true
  c.K.DB().mobs["e:9600"] = { key = "e:9600", name = "Pyrelord", boss = 9600, pulls = 1, secs = 1, abil = {} }
  c.K.Plan.AddEvent(c.K.DB().mobs["e:9600"], { name = "Mine", at = 3 })
  c.to(c.clock + 8)
  check(c.K.Share.stats.timelines == 0 and c.addonSent == 0, "a member's timeline never goes out by itself")
  noErrors(a); noErrors(b); noErrors(c)
end)

scenario("going over a wipe: marks made in the fight, who died and when, each cast at its time; a mark becomes an event", function()
  local a, m, boss = leaderWithBoss({})
  a.pull(80, ENC)
  for i = 0, 2 do a.cast(20 + i * 20, boss, a.spells[2201], { hits = { { "raid3", 900 } } }) end
  a.at(44.8, function() a.env.SlashCmdList.CUTECOMBAT("mark Adds") end)
  a.at(51, function() a.env.CuteCombat_Mark() end)
  a.at(62.2, function() a.units.raid3.dead = true end)
  a.at(69.6, function() a.units.raid2.dead = true end)
  a.finish()
  noErrors(a)
  check(table.concat(a.chat, "\n"):find("Marked 0:45: Adds%."), "a mark is confirmed in chat")
  local lp = m.lastPull
  check(lp and lp.kill == false and math.abs(lp.dur - 80) < 0.5, "the last pull is kept: a wipe after 1:20")
  local W = a.K.Window
  W.Open("e:9600", "last")
  check(W.vLast:IsShown() and W.vLast.head:GetText():find("^Wipe after 1:20, 2 deaths%."), W.vLast.head:GetText())
  local t = {}
  for _, r in ipairs(W.lastRows) do if r:IsShown() then t[#t + 1] = r.at:GetText() .. " " .. r.text:GetText() .. (r.go:IsShown() and (" [" .. r.go:GetText() .. "]") or "") end end
  check(table.concat(t, " / ") == "0:20 Flame Wave [Action] / 0:40 Flame Wave [Action] / 0:45 Your mark: Adds [Make event] / 0:51 Your mark [Make event] / 1:00 Flame Wave [Action] / 1:02 Brann died (900 Fire) / 1:10 Orren died",
    table.concat(t, " / "))
  -- the mark into an event: the editor opens on the Timeline with its time and name
  local row
  for _, r in ipairs(W.lastRows) do if r:IsShown() and r.line.mark == "Adds" then row = r end end
  row.go.__scripts.OnClick(row.go)
  local e = W.editor
  check(W.view == "time" and e:IsShown() and e.name:GetText() == "Adds" and e.time:GetText() == "0:45", "the editor holds the mark: " .. e.name:GetText() .. " at " .. e.time:GetText())
  e.every:SetText("60")
  e.save.__scripts.OnClick(e.save)
  local ev = a.K.Plan.Get(m).events[1]
  check(ev and ev.name == "Adds" and ev.at == 45 and ev.every == 60, "saved: Adds at 0:45 every 60 s")
  -- an action given from the last pull's line
  W.Open("e:9600", "last")
  W.lastRows[1].go.__scripts.OnClick(W.lastRows[1].go)
  for _, x in ipairs(a.menus[#a.menus]) do if x.text == "Move" then x.fn() end end
  check(a.K.Plan.Ability(m, a.ability("e:9600", 2201)).act == "move" and W.lastRows[1].go:GetText() == "Move", "the wave's action set from here")
  -- a kill reads as one
  a.kill = true
  a.units.raid3.dead, a.units.raid2.dead = nil, nil
  a.pull(60, ENC); a.cast(20, boss, a.spells[2201], { hits = { { "raid3", 900 } } }); a.finish()
  W.Open("e:9600", "last")
  check(W.vLast.head:GetText():find("^Kill after 1:00%."), W.vLast.head:GetText())
  -- out of a fight a mark says so
  a.env.SlashCmdList.CUTECOMBAT("mark")
  check(a.chat[#a.chat]:find("nothing to mark now"), a.chat[#a.chat])
  noErrors(a)
end)


scenario("cost: the timeline's clock with sixty events in a raid of forty", function()
  local c = newClient({ raid = true })
  for i = 1, 40 do c.units["raid" .. i] = { name = "Member" .. i, guid = "Player-1-" .. i, player = true } end
  local m = { key = "e:9700", name = "Big", boss = 9700, pulls = 1, secs = 1, abil = {} }
  c.K.DB().mobs["e:9700"] = m
  for i = 1, 60 do c.K.Plan.AddEvent(m, { name = "Event " .. i, at = i * 5, every = (i % 3 == 0) and 30 or nil, act = "move" }) end
  c.combat = true
  c.fire("ENCOUNTER_START", 9700, "Big", 1, 40)
  c.fire("PLAYER_REGEN_DISABLED")
  local n, t0 = 3000, os.clock()
  for i = 1, n do
    c.clock = c.clock + 0.1
    c.K.Fight.Tick()
  end
  local us = (os.clock() - t0) * 1e6 / n
  noErrors(c)
  check(c.K.Warn.stats.shown >= 60, "every event warned over five minutes: " .. c.K.Warn.stats.shown)
  print(("    %d ticks of a 60-event timeline, 40 members watched for deaths: %.1f us a tick in the mock (ten a second in a fight)"):format(n, us))
  check(us < 200, "a tick stays far under a frame: " .. math.floor(us))
end)


----------------------------------------------------------------------------
-- 0.3.1: timers per phase; what the game shows without a cast bar noted by itself
----------------------------------------------------------------------------
scenario("timers per phase: a wave every 20 s that comes every 8 s in phase 2 has two steady timers; a phase defined after the wipe splits the last pull at once", function()
  local a = raidOf({ name = "Helga" })
  local P, L, W = a.K.Plan, a.K.Learn, a.K.Window
  a.spell(2301, "Flame Wave", 2, { school = 4 })
  local boss = a.mob("Pyrelord", { "boss1" }, { class = "worldboss" })
  local enc = { id = 9800, name = "Pyrelord" }
  local function pull(c, b)
    c.pull(100, enc)
    for _, t in ipairs({ 10, 30, 50, 64, 72, 80, 88 }) do c.cast(t, b, c.spells[2301], { hits = { { "raid3", 900 } } }) end
  end
  -- pull 1, blind: no phases yet, so one timer that fits neither rhythm
  pull(a, boss); a.finish()
  local m = a.mobEntry("e:9800")
  local wave = a.ability("e:9800", 2301)
  local tm = L.Timer(wave)
  check(tm and not tm.regular, "blind, the mixed rhythm is no steady timer")
  -- after the wipe the leader says: phase 2 at 1:00. The last pull is learned again at once
  W.Open("e:9800", "time")
  W.vTime.addPhase.__scripts.OnClick(W.vTime.addPhase)
  local e = W.editor
  e.name:SetText("Phase 2"); e.time:SetText("1:00")
  e.save.__scripts.OnClick(e.save)
  local ph = P.Get(m).phases[1]
  tm = L.Timer(wave)
  check(tm and tm.regular and math.abs(tm.mid - 20) < 0.1, "before the phase: every 20 s, got " .. tostring(tm and tm.mid))
  local seg = wave.ph and wave.ph[ph.id]
  local tm2 = seg and L.TimerOf(seg.gaps)
  check(tm2 and tm2.regular and math.abs(tm2.mid - 8) < 0.1 and math.abs(seg.first.min - 4) < 0.1, "in phase 2: first 4 s in, then every 8 s")
  local lines = {}
  for _, r in ipairs(W.timeRows) do if r:IsShown() then lines[#lines + 1] = r.head:IsShown() and ("# " .. r.head:GetText()) or (r.at:GetText() .. " " .. r.name:GetText() .. " [" .. r.every:GetText() .. "]" .. (r.remove:IsShown() and "" or " (read only)")) end end
  check(table.concat(lines, " / ") == "# From the pull / 0:10 Flame Wave [every 20 s] / # Phase 2: begins at 1:00 / +0:04 Flame Wave [every 8 s] (read only)", table.concat(lines, " / "))
  -- pull 2: the warnings follow each phase's own rhythm
  P.SetAbility(m, wave, "act", "move")
  local seen = {}
  pull(a, boss)
  for _, t in ipairs({ 26, 46, 60.5, 68.5, 76.5 }) do
    a.at(t, function() seen[#seen + 1] = t .. ":" .. tostring(a.env.CuteCombatWarn:IsShown() and a.env.CuteCombatWarn.text:GetText()) end)
  end
  a.finish()
  noErrors(a)
  check(seen[1] == "26:Move: Flame Wave in 5 s" and seen[2] == "46:Move: Flame Wave in 5 s", "phase 1: warned for 0:30 and 0:50: " .. seen[1] .. " / " .. seen[2])
  -- (two things due in one moment are both on screen: the phase's name, and under it the wave)
  check(seen[3] == "60.5:Phase 2\nMove: Flame Wave in 4 s" or seen[3] == "60.5:Phase 2\nMove: Flame Wave in 3 s", "as phase 2 begins its name shows, and the first wave there 4 s away: " .. seen[3])
  check(seen[4] == "68.5:Move: Flame Wave in 5 s" and seen[5] == "76.5:Move: Flame Wave in 5 s", "then every 8 s: " .. seen[4] .. " / " .. seen[5])
  -- a second pull with the phase in place keeps both timers steady
  tm, tm2 = L.Timer(wave), L.TimerOf(wave.ph[ph.id].gaps)
  check(tm.regular and tm2.regular and math.abs(tm2.mid - 8) < 0.1, "both still steady after another pull")
  -- and it travels: a follower who never fought it is warned in phase 2's rhythm
  local world = { a }
  a.opt.world = world
  local b = raidOf({ name = "Brann", leader = false, world = world })
  b.K.Settings().takeShared = true
  b.spell(2301, "Flame Wave", 2, { school = 4 })
  check(a.K.Share.Send(m) == true, "sent")
  a.to(a.clock + 2)
  local got = b.K.Share.For("e:9800")
  check(got and got.abil[1].ph and got.abil[1].ph[got.plan.phases[1].id], "the phase's own timer travelled")
  local bb = b.mob("Pyrelord", { "boss1" }, { class = "worldboss" })
  local bseen = {}
  pull(b, bb)
  for _, t in ipairs({ 68.5, 76.5 }) do b.at(t, function() bseen[#bseen + 1] = tostring(b.env.CuteCombatWarn:IsShown() and b.env.CuteCombatWarn.text:GetText()) end) end
  b.finish()
  noErrors(b)
  check(bseen[1] == "Move: Flame Wave in 5 s" and bseen[2] == "Move: Flame Wave in 5 s", "the follower's phase 2 warnings: " .. tostring(bseen[1]) .. " / " .. tostring(bseen[2]))
end)

scenario("noted by itself: enemies appearing and the boss frames changing show on the last pull, become events, and can begin a phase; a camera turned away does not count", function()
  local a = raidOf({ name = "Helga" })
  local P, W = a.K.Plan, a.K.Window
  a.spell(2401, "Smash", 1.5, { school = 1 })
  local boss = a.mob("Warden", { "boss1" }, { class = "worldboss" })
  local enc = { id = 9900, name = "Warden" }
  local function plates(c, from, to, on)
    for i = from, to do
      if on then c.units["nameplate" .. i] = { name = "Add", ctype = "Undead" } else c.units["nameplate" .. i] = nil end
      c.fire(on and "NAME_PLATE_UNIT_ADDED" or "NAME_PLATE_UNIT_REMOVED", "nameplate" .. i)
    end
  end
  a.pull(90, enc)
  a.cast(10, boss, a.spells[2401], { hits = { { "raid3", 500 } } })
  a.at(1, function() plates(a, 1, 2, true) end)            -- there at the pull: not a wave
  a.at(30, function() plates(a, 3, 6, true) end)           -- four adds arrive
  a.at(40, function() plates(a, 1, 6, false) end)          -- the camera turns away...
  a.at(43, function() plates(a, 1, 6, true) end)           -- ...and back: the same six
  a.at(60, function() a.fire("INSTANCE_ENCOUNTER_ENGAGE_UNIT") end)
  a.finish()
  noErrors(a)
  local m = a.mobEntry("e:9900")
  W.Open("e:9900", "last")
  local t = {}
  for _, r in ipairs(W.lastRows) do if r:IsShown() then t[#t + 1] = r.at:GetText() .. " " .. r.text:GetText() end end
  check(table.concat(t, " / ") == "0:10 Smash / 0:30 4 enemies appeared / 1:00 The boss frames changed", table.concat(t, " / "))
  -- the adds line into an event
  local row
  for _, r in ipairs(W.lastRows) do if r:IsShown() and r.line.adds then row = r end end
  row.go.__scripts.OnClick(row.go)
  check(W.editor:IsShown() and W.editor.name:GetText() == "Adds" and W.editor.time:GetText() == "0:30", "Make event: Adds at 0:30")
  W.editor.cancel.__scripts.OnClick(W.editor.cancel)
  -- phases that begin by themselves
  local p2 = P.AddPhase(m, { name = "Adds phase", how = "adds" })
  local p3 = P.AddPhase(m, { name = "Second boss", how = "frames" })
  check(p2 and p3, "phases by adds and by boss frames")
  local cuts = P.Cuts(m, m.lastPull.lines)
  check(#cuts == 2 and math.abs(cuts[1].t - 30) < 0.5 and math.abs(cuts[2].t - 60) < 0.5, "the last pull is cut where they happened")
  plates(a, 3, 6, false) -- (the adds died with the wipe)
  a.pull(90, enc)
  a.cast(10, boss, a.spells[2401], { hits = { { "raid3", 500 } } })
  a.at(30, function() plates(a, 3, 6, true) end)
  a.at(31, function() check(a.K.Fight.cur.state.phaseAt[p2.id] ~= nil and a.env.CuteCombatWarn.text:GetText() == "Adds phase", "enemies appearing began the phase") end)
  a.at(60, function() a.fire("INSTANCE_ENCOUNTER_ENGAGE_UNIT") end)
  a.at(61, function() check(a.K.Fight.cur.state.phaseAt[p3.id] ~= nil and a.env.CuteCombatWarn.text:GetText() == "Second boss", "the boss frames changing began the next") end)
  a.finish()
  noErrors(a)
  W.Open("e:9900", "time")
  local heads = {}
  for _, r in ipairs(W.timeRows) do if r:IsShown() and r.head:IsShown() then heads[#heads + 1] = r.head:GetText() end end
  check(table.concat(heads, " / ") == "From the pull / Adds phase: begins when enemies appear / Second boss: begins when the boss frames change", table.concat(heads, " / "))
end)


----------------------------------------------------------------------------
-- 0.3.2: what every member's game saw of a pull, pooled where the timeline is written
----------------------------------------------------------------------------
scenario("pooled: an add only one member's game could see reaches the leader's last pull and gets its timer; only who chose to sends, only leaders merge, never late", function()
  local world = {}
  local lead = raidOf({ name = "Helga", world = world })
  local seer = raidOf({ name = "Brann", leader = false, world = world })
  local quiet = raidOf({ name = "Mira", leader = false, world = world })
  local plain = raidOf({ name = "Tove", leader = false, world = world })
  seer.K.Settings().pool = true
  plain.K.Settings().pool = true
  local enc = { id = 10100, name = "Pyrelord" }
  local function teach(c)
    c.spell(2501, "Flame Wave", 2, { school = 4 })
    c.spell(2502, "Dark Mending", 3, { school = 2 })
    return c.mob("Pyrelord", { "boss1" }, { class = "worldboss" })
  end
  local lb, sb, qb, pb = teach(lead), teach(seer), teach(quiet), teach(plain)
  -- everyone has the boss frame; only Brann and Tove have the healer add's name plate
  local function fight(c, boss, seesAdd)
    c.pull(80, enc)
    for i = 0, 2 do c.cast(10 + i * 20, boss, c.spells[2501], { hits = { { "raid3", 900 } } }) end
    if seesAdd then
      local add = c.mob("Cinder Acolyte", { "nameplate7" })
      for i = 0, 3 do c.cast(15 + i * 16, add, c.spells[2502], { hits = { { "raid2", 40 } } }) end
    else
      -- (the raid-wide meter still lists the add's spell for those who saw no cast of it)
      for i = 0, 3 do c.hits(18 + i * 16, { name = "Cinder Acolyte" }, c.spells[2502], { { "raid2", 40 } }) end
    end
  end
  fight(lead, lb, false); fight(seer, sb, true); fight(quiet, qb, true); fight(plain, pb, true)
  lead.finish()
  local m = lead.mobEntry("e:10100")
  local mend = lead.ability("e:10100", 2502)
  check(mend and mend.casts == 0 and lead.K.Learn.Timer(mend) ~= nil, "the leader's game knows the add's spell from the meter and its hits, with no cast seen")
  -- the others' fights end; those who chose to send do, a few seconds on
  seer.finish(); quiet.finish(); plain.finish()
  seer.to(seer.clock + 12); plain.to(plain.clock + 12); quiet.to(quiet.clock + 12)
  check(seer.K.Pool.stats.sent == 1 and plain.K.Pool.stats.sent == 1 and quiet.K.Pool.stats.sent == 0, "only who ticked the option sends")
  check(lead.K.Pool.stats.merged == 2, "the leader merged two members' pulls: " .. lead.K.Pool.stats.merged)
  check(seer.K.Pool.stats.merged == 0 and quiet.K.Pool.stats.merged == 0, "members merge nothing")
  mend = lead.ability("e:10100", 2502)
  check(mend.kind == "cast" and mend.len == 3 and mend.casts == 4, "the add's heal is a 3 s cast seen 4 times now: " .. tostring(mend.kind) .. " " .. tostring(mend.casts))
  local tm = lead.K.Learn.Timer(mend)
  check(tm and tm.regular and math.abs(tm.mid - 16) < 0.2 and mend.first and math.abs(mend.first.min - 15) < 0.2, "with its timer: first at 0:15, every 16 s")
  check(lead.K.Pool.stats.lines == 4, "the second member's same four casts added nothing: " .. lead.K.Pool.stats.lines)
  local wave = lead.ability("e:10100", 2501)
  check(wave.casts == 3 and #wave.gaps == 2, "what the leader saw whole is left as it was")
  local W = lead.K.Window
  W.Open("e:10100", "last")
  check(W.vLast.head:GetText():find("^Wipe after 1:20, with what 2 others saw%."), W.vLast.head:GetText())
  local t = {}
  for _, r in ipairs(W.lastRows) do if r:IsShown() then t[#t + 1] = r.at:GetText() .. " " .. r.text:GetText() end end
  check(table.concat(t, " / ") == "0:10 Flame Wave / 0:15 Dark Mending / 0:30 Flame Wave / 0:31 Dark Mending / 0:47 Dark Mending / 0:50 Flame Wave / 1:03 Dark Mending", table.concat(t, " / "))
  -- on the timeline at once, to give an action and send
  W.Open("e:10100", "time")
  local rows = {}
  for _, r in ipairs(W.timeRows) do if r:IsShown() and not r.head:IsShown() then rows[#rows + 1] = r.at:GetText() .. " " .. r.name:GetText() .. " [" .. r.every:GetText() .. "]" end end
  check(table.concat(rows, " / ") == "0:10 Flame Wave [every 20 s] / 0:15 Dark Mending [every 16 s]", table.concat(rows, " / "))
  -- a pull's data that comes long after is for another pull: not merged
  lead.to(lead.clock + 200)
  lead.fire("CHAT_MSG_ADDON", "CuteCombat", "P9:1:1:P^1^e:10100\nC^2502^cast^3^70", "RAID", "Late-Realm")
  check(lead.K.Pool.stats.late == 1 and lead.ability("e:10100", 2502).casts == 4, "too late: left out")
  lead.env.SlashCmdList.CUTECOMBAT("diag")
  check(table.concat(lead.chat, "\n"):find("Pooling since login: send mine off; sent 0 pulls; merged 2 members' pulls, 4 lines added, 1 too late%."), "the diag's pooling line")
  noErrors(lead); noErrors(seer); noErrors(quiet); noErrors(plain)
end)


----------------------------------------------------------------------------
-- 0.3.3: a line of the timeline for a role or for one player; an ability's own name on it
----------------------------------------------------------------------------
scenario("aimed lines: the loud warning only for whom it is for, dimmed for the rest; chat says for whom; a role the game does not give gets them all", function()
  local world = {}
  local a, m, boss = leaderWithBoss(world, { role = "TANK" })
  local P = a.K.Plan
  P.AddEvent(m, { name = "Taunt swap", at = 8, act = "taunt", aim = "tank" })
  P.AddEvent(m, { name = "Raid cooldown", at = 14, act = "defend", aim = "healer" })
  P.AddEvent(m, { name = "Kick the add", at = 26, act = "kick", aim = "p:Brann" })
  P.AddEvent(m, { name = "Everyone out", at = 32, act = "move" })
  P.Get(m).chat = true
  a.K.Settings().chatGap = 0
  local function listen(c, bossUnit, out)
    c.pull(40, ENC)
    c.cast(20, bossUnit, c.spells[2201], { hits = { { "raid3", 900 } } })
    for _, t in ipairs({ 4, 10, 22, 28 }) do
      c.at(t, function() out[#out + 1] = c.env.CuteCombatWarn and c.env.CuteCombatWarn:IsShown() and c.env.CuteCombatWarn.text:GetText() or "-" end)
    end
  end
  -- the leader is a tank
  local la = {}
  a.said = {}
  listen(a, boss, la)
  a.at(10.2, function()
    a.update()
    local row
    for _, r in ipairs(a.K.Strip.nrows) do if r:IsShown() and r.name:GetText() == "Defend: Raid cooldown" then row = r end end
    check(row ~= nil and row.__alpha == 0.45, "the healers' line is on the tank's overlay, dimmed: " .. tostring(row and row.__alpha))
  end)
  a.finish()
  check(table.concat(la, " / ") == "Taunt: Taunt swap in 5 s / - / - / Move: Everyone out in 5 s" or table.concat(la, " / ") == "Taunt: Taunt swap in 5 s / - / - / Move: Everyone out in 4 s",
    "a tank is warned for the tanks' line and everyone's: " .. table.concat(la, " / "))
  local said = table.concat(a.said, " // ")
  check(said:find("RAID: Tanks: Taunt: Taunt swap in 5 s", 1, true) and said:find("RAID: Healers: Damage reduction: Raid cooldown in 5 s", 1, true)
    and said:find("RAID: Brann: Interrupt: Kick the add in 5 s", 1, true) and said:find("RAID: Move: Everyone out in 5 s", 1, true), "chat names whom each is for: " .. said)
  -- sent: a healer, the named player, and one whose role the game does not say
  check(a.K.Share.Send(m) == true, "sent")
  local function follower(name, role)
    local c = raidOf({ name = name, leader = false, world = world, role = role })
    c.K.Settings().takeShared = true
    c.spell(2201, "Flame Wave", 2, { school = 4 })
    return c, c.mob("Pyrelord", { "boss1" }, { class = "worldboss" })
  end
  local heal, hb = follower("Mira", "HEALER")
  local brann, bb = follower("Brann", "DAMAGER")
  local none, nb = follower("Tove", nil)
  a.to(a.clock + 2)
  local lh, lbn, ln = {}, {}, {}
  listen(heal, hb, lh); heal.finish()
  listen(brann, bb, lbn); brann.finish()
  listen(none, nb, ln); none.finish()
  check(lh[1] == "-" and lh[2] == "Damage reduction: Raid cooldown in 5 s" and lh[3] == "-", "the healer: only the healers' and everyone's: " .. table.concat(lh, " / "))
  check(lbn[1] == "-" and lbn[2] == "-" and lbn[3] == "Interrupt: Kick the add in 5 s", "Brann: the line with his name: " .. table.concat(lbn, " / "))
  check(ln[1] == "Taunt: Taunt swap in 5 s" and ln[2] == "Damage reduction: Raid cooldown in 5 s" and ln[3] == "-", "no role known: every role's, never another player's: " .. table.concat(ln, " / "))
  -- ...until they say it in Options
  none.K.Settings().role = "dps"
  ln = {}
  listen(none, nb, ln); none.finish()
  check(ln[1] == "-" and ln[2] == "-", "a role set in Options: " .. table.concat(ln, " / "))
  noErrors(a); noErrors(heal); noErrors(brann); noErrors(none)
end)

scenario("an ability edited on the timeline: your own name for it, its action, whom it is for; the editor's For menu lists the roles and the group", function()
  local a, m = leaderWithBoss({})
  local W, P = a.K.Window, a.K.Plan
  W.Open("e:9600", "time")
  local row
  for _, r in ipairs(W.timeRows) do if r:IsShown() and r.line.a then row = r end end
  check(row and row.edit:IsShown(), "an ability's row has Edit")
  row.edit.__scripts.OnClick(row.edit)
  local e = W.editor
  check(e:IsShown() and e.title:GetText() == "Your name for Flame Wave" and not e.time:IsShown() and not e.phase:IsShown() and e.act:IsShown() and e.aim:GetText() == "For: Everyone",
    "the editor for an ability: " .. e.title:GetText())
  e.name:SetText("THE WAVE")
  e.aim.__scripts.OnClick(e.aim)
  local menu = a.menus[#a.menus]
  local names = {}
  for _, x in ipairs(menu) do if not x.check then names[#names + 1] = x.text end end
  check(table.concat(names, ", ") == "Everyone, Tanks, Healers, Damage dealers, Brann, Helga, Orren", table.concat(names, ", "))
  for _, x in ipairs(menu) do if x.text == "Tanks" then x.fn() end end
  e.act.__scripts.OnClick(e.act)
  for _, x in ipairs(a.menus[#a.menus]) do if x.text == "Turn away" then x.fn() end end
  e.save.__scripts.OnClick(e.save)
  local s = P.Ability(m, a.ability("e:9600", 2201))
  check(s and s.label == "THE WAVE" and s.act == "turn" and s.aim == "tank", "saved on the ability")
  local shown
  for _, r in ipairs(W.timeRows) do if r:IsShown() and r.line.a then shown = r.name:GetText() end end
  local aimed
  for _, r in ipairs(W.timeRows) do if r:IsShown() and r.line.a then aimed = r.aim:IsShown() and r.aim:GetText() end end
  check(shown == "Turn away: THE WAVE" and aimed == "for Tanks", "the timeline's row: " .. tostring(shown) .. " / " .. tostring(aimed))
  W.Open("e:9600", "abil")
  check(W.abilRows[1].name:GetText() == "THE WAVE  |cff808080(Flame Wave)|r", "the card shows your name and the game's: " .. W.abilRows[1].name:GetText())
  -- the name cleared: the game's again
  W.Open("e:9600", "time")
  for _, r in ipairs(W.timeRows) do if r:IsShown() and r.line.a then r.edit.__scripts.OnClick(r.edit) end end
  check(e.name:GetText() == "THE WAVE" and e.aim:GetText() == "For: Tanks", "the editor opens with what it has")
  e.name:SetText("  ")
  e.save.__scripts.OnClick(e.save)
  check(P.Ability(m, a.ability("e:9600", 2201)).label == nil, "an empty name is the game's name again")
  -- an event for a player
  W.vTime.addEvent.__scripts.OnClick(W.vTime.addEvent)
  e.name:SetText("Soak"); e.time:SetText("0:30")
  e.aim.__scripts.OnClick(e.aim)
  for _, x in ipairs(a.menus[#a.menus]) do if x.text == "Orren" and not x.check then x.fn() end end
  check(e.aim:GetText() == "For: Orren", e.aim:GetText())
  e.save.__scripts.OnClick(e.save)
  check(P.Get(m).events[1].aim == "p:Orren", "an event for one player")
  -- options scroll, and hold the role
  a.env.SlashCmdList.CUTECOMBAT("options")
  local role
  for _, it in ipairs(W.vOpt.items) do if it:GetText() == "What the game says" then role = it end end
  check(role ~= nil and W.vOpt:IsShown(), "Options has My role")
  noErrors(a)
end)


----------------------------------------------------------------------------
-- 0.4.0: whose swing it was; a council's card by boss; an ability's own icon and note; an unnamed one tied to a spell
----------------------------------------------------------------------------
scenario("a council of four: each boss on its own tank has its own melee row with hit size, swing time, crits, crushes and avoidance; two that share a tank with like hits keep a total and say why; the card is grouped by boss", function()
  local c = newClient({ raid = true })
  for i = 1, 6 do c.units["raid" .. i] = { name = "Tank" .. i, guid = "Player-1-T" .. i, player = true } end
  local enc = { id = 11000, name = "The Council" }
  local a1, a2, a3, a4 = { name = "Lord Ash" }, { name = "Lady Vex" }, { name = "Brother Coil" }, { name = "Sister Dusk" }
  local bolt = c.spell(2601, "Shadow Bolt", 2, { school = 32 })
  local ash = c.mob("Lord Ash", { "boss1" })
  local vex = c.mob("Lady Vex", { "boss2" })
  c.fire("INSTANCE_ENCOUNTER_ENGAGE_UNIT") -- (the boss frames are up before the pull: their names are read then)
  c.pull(60, enc)
  c.melee(a1, 1, 58, 2.0, "raid1", 600)          -- Ash on tank 1
  c.melee(a2, 1.3, 58, 1.5, "raid2", 300)        -- Vex on tank 2
  c.melee(a3, 1.1, 58, 2.5, "raid3", 400)        -- Coil and Dusk share tank 3, hitting alike
  c.melee(a4, 1.6, 58, 2.5, "raid3", 410)
  for i = 0, 4 do c.flagged(6 + i * 10, a1, "raid1", 1200, "CRITICAL") end
  for i = 0, 2 do c.flagged(9 + i * 14, a1, "raid1", 900, "CRUSHING") end
  for i = 0, 5 do c.whiff(4 + i * 8, "raid1", i % 2 == 0 and "DODGE" or "PARRY") end
  for i = 0, 2 do c.cast(10 + i * 15, ash, bolt, { hits = { { "raid5", 500 } } }) end
  for i = 0, 1 do c.cast(20 + i * 15, vex, bolt, { hits = { { "raid6", 480 } } }) end
  c.finish()
  noErrors(c)
  local m = c.mobEntry("e:11000")
  local byWho = {}
  for _, a in ipairs(m.abil) do if a.kind == "melee" then byWho[a.src] = a end end
  check(byWho["Lord Ash"] and byWho["Lady Vex"] and byWho["Brother Coil"] and byWho["Sister Dusk"], "four melee rows, one a boss")
  local ashM, vexM = byWho["Lord Ash"].mel, byWho["Lady Vex"].mel
  check(ashM and ashM.crit == 5 and ashM.crush == 3 and ashM.dodge == 3 and ashM.parry == 3, "Ash: 5 crits, 3 crushes, 3 dodged, 3 parried: " .. tostring(ashM and (ashM.crit .. "/" .. ashM.crush .. "/" .. ashM.dodge .. "/" .. ashM.parry)))
  local t = c.text(byWho["Lord Ash"], m)
  check(t:find("^hits %d+ %(600%-1200%)") and t:find("% crits") and t:find("% crushing") and t:find("% missed or avoided"), "Ash's row: " .. t)
  check(vexM and vexM.min >= 300 and vexM.max <= 310 and math.abs(c.K.Learn.Swing(vexM) - 1.5) < 0.05, "Vex: her own hits and a 1.5 s swing")
  check(byWho["Brother Coil"].mel == nil and byWho["Sister Dusk"].mel == nil, "Coil and Dusk on one tank with like hits: nothing claimed")
  t = c.text(byWho["Brother Coil"], m)
  check(t:find("a fight") and t:find("shared a target"), "and their rows say why: " .. t)
  -- the same spell from two bosses is two abilities
  local bolts = 0
  for _, a in ipairs(m.abil) do if a.id == 2601 then bolts = bolts + 1 end end
  check(bolts == 2, "Shadow Bolt from Ash and from Vex are two rows: " .. bolts)
  -- the card: a heading a boss, the one that did the most first
  c.K.Window.Open("e:11000", "abil")
  local order = c.K.Window.AbilityOrder(m)
  local heads = {}
  for _, x in ipairs(order) do if x.head then heads[#heads + 1] = x.head end end
  check(#heads == 4 and heads[1] == "Lord Ash", "grouped by boss: " .. table.concat(heads, ", "))
  -- the same council when the client hides who the boss frames are: the bolt's timing is kept on a row of no creature
  local h2 = newClient({ raid = true })
  for i = 1, 6 do h2.units["raid" .. i] = { name = "Tank" .. i, guid = "Player-1-T" .. i, player = true } end
  local bolt2 = h2.spell(2601, "Shadow Bolt", 2, { school = 32 })
  local ash2, vex2 = h2.mob("Lord Ash", { "boss1" }), h2.mob("Lady Vex", { "boss2" })
  h2.pull(60, enc)
  for i = 0, 2 do h2.cast(10 + i * 15, ash2, bolt2, { hits = { { "raid5", 500 } } }) end
  for i = 0, 1 do h2.cast(20 + i * 15, vex2, bolt2, { hits = { { "raid6", 480 } } }) end
  -- (the boss frames go as the fight ends, as they do: nobody is left to ask for a name afterwards)
  h2.at(59.5, function() h2.units.boss1, h2.units.boss2 = nil, nil; h2.fire("INSTANCE_ENCOUNTER_ENGAGE_UNIT") end)
  h2.finish()
  noErrors(h2)
  local m2 = h2.mobEntry("e:11000")
  local rows = {}
  for _, a in ipairs(m2.abil) do rows[#rows + 1] = (a.src or "nobody") .. ":" .. a.casts end
  table.sort(rows)
  check(table.concat(rows, ", ") == "Lady Vex:0, Lord Ash:0, nobody:5", "hidden casters: each boss keeps its damage, the five casts are nobody's: " .. table.concat(rows, ", "))
  local o2 = h2.K.Window.AbilityOrder(m2)
  check(o2[#o2 - 1].head == "Not placed on one of them" and h2.K.Window.AbilityName(o2[#o2]) == "Shadow Bolt", "and that row is named and under its own heading")
  local shownHeads = 0
  for _, hd in ipairs(c.K.Window.abilHeads) do if hd:IsShown() then shownHeads = shownHeads + 1 end end
  local hs = {}
  for _, hd in ipairs(c.K.Window.abilHeads) do if hd:IsShown() then hs[#hs + 1] = hd:GetText() end end
  check(shownHeads == 4, "four headings drawn: " .. table.concat(hs, ", "))
  noErrors(c)
end)

scenario("an ability's own icon and note; an ability that was timed but never named, tied to its spell, joins what the meter knew of it", function()
  local c = newClient({})
  local W, P = c.K.Window, c.K.Plan
  local wave1 = c.spell(2701, "Flame Wave", 2, { school = 4 })
  local howl = c.spell(2702, "Terrifying Howl", 0, { noMeter = true })
  c.spell(2703, "Fear", 0)
  c.items[5512] = true
  local boss = c.mob("Howler", { "boss1" })
  local enc = { id = 11100, name = "Howler" }
  c.pull(60, enc)
  for i = 0, 2 do c.cast(10 + i * 20, boss, wave1, { hits = { { "player", 700 } } }) end
  for i = 0, 2 do c.instant(15 + i * 20, boss, howl) end
  c.finish()
  local m = c.mobEntry("e:11100")
  local unnamed
  for _, a in ipairs(m.abil) do if a.kind == "instant" and not a.id then unnamed = a end end
  check(unnamed and unnamed.casts == 3, "the howl was timed, with no spell to its name")
  W.Open("e:11100", "abil")
  local row
  for _, r in ipairs(W.abilRows) do if r:IsShown() and r.a == unnamed then row = r end end
  check(row and row.name:GetText() == "Instant" and row.edit:IsShown(), "its row reads Instant and has Edit")
  row.edit.__scripts.OnClick(row.edit)
  local e = W.editor
  check(W.view == "time" and e:IsShown() and e.idLabel:GetText() == "Its spell id" and e.noteBox:IsShown(), "the editor asks for its spell")
  e.idBox:SetText("abc")
  e.save.__scripts.OnClick(e.save)
  check(e.note:GetText() == "A spell id like 12345, or item 12345.", e.note:GetText())
  e.idBox:SetText("999999")
  e.save.__scripts.OnClick(e.save)
  check(e.note:GetText() == "No spell 999999.", e.note:GetText())
  e.idBox:SetText("2702"); e.noteBox:SetText("Tremor totem down first")
  e.save.__scripts.OnClick(e.save)
  check(not e:IsShown() and unnamed.id == 2702 and P.Ability(m, unnamed).note == "Tremor totem down first", "tied to Terrifying Howl, the note kept")
  W.Open("e:11100", "abil")
  local found
  for _, r in ipairs(W.abilRows) do if r:IsShown() and r.a == unnamed then found = r end end
  check(found and found.name:GetText() == "Terrifying Howl" and found.more:GetText():find("^|cffffffffTremor totem down first|r"), "the card names it and leads with the note: " .. tostring(found and found.more:GetText()))
  -- an ability that has its spell: the id is only an icon; an item's too
  local w = c.ability("e:11100", 2701)
  W.EditAbility(w)
  check(e.idLabel:GetText() == "Icon: spell id", e.idLabel:GetText())
  e.idBox:SetText("2703")
  e.save.__scripts.OnClick(e.save)
  check(w.id == 2701 and P.Ability(m, w).icon == 2703, "its own spell stays; the icon is Fear's")
  W.Open("e:11100", "abil")
  for _, r in ipairs(W.abilRows) do if r:IsShown() and r.a == w then check(r.icon.__tex == 130000 + 2703, "the row draws that icon: " .. tostring(r.icon.__tex)) end end
  W.EditAbility(w)
  check(e.idBox:GetText() == "2703", "the editor opens with it")
  e.idBox:SetText("item 5512")
  e.save.__scripts.OnClick(e.save)
  check(P.Ability(m, w).icon == "i:5512", "an item's icon")
  e.idBox:SetText("")
  W.EditAbility(w); e.idBox:SetText(""); e.save.__scripts.OnClick(e.save)
  check(P.Ability(m, w) == nil or P.Ability(m, w).icon == nil, "cleared: the game's icon again")
  noErrors(c)
  -- a tie that meets the meter's own entry for that spell: the two become one
  local d = newClient({})
  local sp = d.spell(2801, "Poison Cloud", 0, { school = 8 })
  local mob = d.mob("Spore", { "target" })
  d.fire("PLAYER_TARGET_CHANGED")
  d.pull(40)
  -- (its instant is seen; its damage comes seconds later with no cast near it, so the two are not joined)
  local quiet = d.spell(2802, "Unseen", 0, { noMeter = true })
  for i = 0, 2 do d.instant(5 + i * 12, mob, quiet) end
  for i = 0, 5 do d.hits(9 + i * 5.5, mob, sp, { { "player", 60 } }) end
  d.finish()
  local dm = d.mobEntry("n:Spore")
  local inst, cloud
  for _, a in ipairs(dm.abil) do if a.kind == "instant" and not a.id then inst = a elseif a.id == 2801 then cloud = a end end
  check(inst and cloud and #dm.abil == 2, "an unnamed instant and the cloud's damage, apart")
  local kept = d.K.Learn.Tie(dm, inst, 2801)
  check(#dm.abil == 1 and kept == cloud and kept.kind == "instant" and kept.casts == 3 and kept.total == 360, "tied: one ability with the casts and the damage")
  noErrors(d)
end)


scenario("a sample out of a fight: /ccombat test shows made-up casts and a warning for sixteen seconds, learns nothing, and a real pull ends it", function()
  local c = newClient({})
  c.env.SlashCmdList.CUTECOMBAT("test")
  local strip = c.env.CuteCombatStrip
  c.to(c.clock + 2); c.update()
  check(strip:IsShown() and strip.title:GetText() == "Sample fight", "the overlay shows a sample")
  local names, nexts = {}, {}
  for _, r in ipairs(c.K.Strip.rows) do if r:IsShown() then names[#names + 1] = r.name:GetText() .. r.count:GetText() end end
  for _, r in ipairs(c.K.Strip.nrows) do if r:IsShown() then nexts[#nexts + 1] = r.name:GetText() .. " " .. r.when:GetText() end end
  check(table.concat(names, " | ") == "Fireballx12 | Shadow Bolt Volley", "the casts: " .. table.concat(names, " | "))
  check(c.env.CuteCombatNext:IsShown() and table.concat(nexts, " | ") == "Move: Flame Wave 6 | Adds: Adds spawn 14 | Kick: Dark Mending 1:13",
    "the timeline, its own overlay: three to come with their countdowns: " .. table.concat(nexts, " | "))
  c.to(c.clock + 2); c.update()
  check(c.env.CuteCombatWarn and c.env.CuteCombatWarn.text:GetText() == "Move: Flame Wave in 5 s", "and a sample warning")
  c.to(c.clock + 14); c.update()
  check(not strip:IsShown() and not c.env.CuteCombatNext:IsShown(), "both gone after sixteen seconds")
  check(next(c.K.DB().mobs) == nil, "nothing of it is kept")
  -- a real pull ends a sample at once
  c.env.SlashCmdList.CUTECOMBAT("test")
  local sp = c.spell(2901, "Smash", 1.5, { school = 1 })
  local mob = c.mob("Ogre", { "target" })
  c.fire("PLAYER_TARGET_CHANGED")
  c.pull(10)
  c.cast(2, mob, sp, { hits = { { "player", 100 } } })
  c.at(3, function()
    c.update()
    check(c.K.Strip.demo == nil and strip.title:GetText() ~= "Sample fight", "the pull took over: " .. strip.title:GetText())
  end)
  c.finish()
  noErrors(c)
end)


scenario("the last pull says what killed whom, and notes raid-wide damage that had no cast bar", function()
  local c = newClient({ raid = true })
  for i = 1, 10 do c.units["raid" .. i] = { name = "Member" .. i, guid = "Player-1-M" .. i, player = true } end
  local sp = c.spell(3001, "Smash", 1.5, { school = 1 })
  local burn = c.spell(3002, "Burning Ground", 0, { school = 4 })
  local boss = c.mob("Pyrelord", { "boss1" }, { class = "worldboss" })
  local ground = { name = "Pyrelord" }
  local enc = { id = 11200, name = "Pyrelord" }
  c.pull(60, enc)
  c.cast(5, boss, sp, { hits = { { "raid1", 800 } } })
  -- fire on eight of ten, every 2 s for 8 s, with no cast; later a single big one
  for i = 0, 4 do
    local hits = {}
    for m = 1, 8 do hits[m] = { "raid" .. m, 300 + m } end
    c.hits(20 + i * 2, ground, burn, hits)
  end
  local all = {}
  for m = 1, 10 do all[m] = { "raid" .. m, 2000 } end
  c.hits(45, ground, burn, all)
  -- member 9 dies to the big one
  c.at(45.2, function() c.units.raid9.dead = true end)
  c.finish()
  noErrors(c)
  local W = c.K.Window
  W.Open("e:11200", "last")
  local t = {}
  for _, r in ipairs(W.lastRows) do if r:IsShown() then t[#t + 1] = r.at:GetText() .. " " .. r.text:GetText() .. (r.go:IsShown() and (" [" .. r.go:GetText() .. "]") or "") end end
  local all2 = table.concat(t, " / ")
  check(all2:find("0:20 Fire hit 8 of you for ~305, 5 times over 8 s, no cast seen [Make event]", 1, true), "the burning ground as one line: " .. all2)
  check(all2:find("0:45 Fire hit 10 of you for ~2000, no cast seen [Make event]", 1, true), "the big hit on its own: " .. all2)
  check(all2:find("Member9 died (2000 Fire)", 1, true), "what killed the member: " .. all2)
  local row
  for _, r in ipairs(W.lastRows) do if r:IsShown() and r.line.wide and r.line.times == 5 then row = r end end
  row.go.__scripts.OnClick(row.go)
  check(W.editor:IsShown() and W.editor.name:GetText() == "Fire damage" and W.editor.time:GetText() == "0:20", "into an event: " .. W.editor.name:GetText() .. " at " .. W.editor.time:GetText())
  noErrors(c)
end)


scenario("addon messages the game throttles are sent again; one it refuses for good is given up and said so; a locked channel is waited out", function()
  local world = {}
  local a, m = leaderWithBoss(world)
  local b = raidOf({ name = "Brann", leader = false, world = world })
  b.K.Settings().takeShared = true
  a.K.Plan.AddEvent(m, { name = "Adds spawn", at = 30, act = "adds" })
  local W = a.K.Window
  -- throttled three times: it still arrives, whole
  a.throttleNext = 3
  check(a.K.Share.Send(m) == true, "sent")
  W.Open("e:9600", "time")
  check(W.vTime.note:GetText() == "Version 1 is on its way.", W.vTime.note:GetText())
  a.to(a.clock + 6)
  check(b.K.Share.Count() == 1 and a.K.Share.stats.throttled == 3, "three throttles, then taken: " .. tostring(a.K.Share.stats.throttled))
  W.Refresh()
  check(W.vTime.note:GetText() == "Version 1 went out to your group.", W.vTime.note:GetText())
  -- refused for good
  a.refuseNext = true
  a.K.Share.Send(m)
  a.to(a.clock + 2)
  W.Refresh()
  check(W.vTime.note:GetText() == "Version 2 did not go out: the game refused it. Send it again.", W.vTime.note:GetText())
  check(b.K.Share.Entry("e:9600").m.ver == 1 and #a.K.Share.queue == 0, "the follower keeps version 1; nothing is left queued")
  -- the game takes no addon messages for a while (out of a fight): waited out
  a.addonLocked = true
  a.K.Share.Send(m)
  a.to(a.clock + 10)
  check(a.K.Share.waiting == true and b.K.Share.Entry("e:9600").m.ver == 1, "locked: it waits")
  a.addonLocked = nil
  a.to(a.clock + 5)
  check(b.K.Share.Entry("e:9600").m.ver == 3, "and goes when the game takes them again: " .. b.K.Share.Entry("e:9600").m.ver)
  a.env.SlashCmdList.CUTECOMBAT("diag")
  check(table.concat(a.chat, "\n"):find("Addon messages: 3 throttled and sent again, %d+ times the game was not taking them, 1 texts given up, 0 waiting now%."), "the diag's line: " .. a.chat[#a.chat - 1])
  noErrors(a); noErrors(b)
end)

scenario("two mobs that begin the same kind of cast in the same moment stay two casts; a boss frame and its own name plate are one; a hidden unit in the event is no loss", function()
  local c = newClient({ secretUnit = true })
  local bolt = c.spell(3101, "Shadow Bolt", 2, { school = 32 })
  local heal = c.spell(3102, "Mend", 2, { noMeter = true })
  -- a boss seen as boss1 and nameplate3, an add seen as nameplate5 only; neither is the target
  local boss = c.mob("Warden", { "boss1", "nameplate3" })
  local add = c.mob("Acolyte", { "nameplate5" })
  local enc = { id = 11300, name = "Warden" }
  c.fire("INSTANCE_ENCOUNTER_ENGAGE_UNIT")
  c.fire("NAME_PLATE_UNIT_ADDED", "nameplate5")
  c.pull(40, enc)
  -- both begin a 2 s cast in the very same moment; the add's is interrupted at 1 s
  c.cast(10, boss, bolt, { hits = { { "player", 500 } } })
  c.cast(10, add, heal, { cutAt = 1 })
  c.cast(20, boss, bolt, { hits = { { "player", 500 } } })
  c.play()
  local recs = c.K.Fight.pending.done.casts
  check(#recs == 3, "three casts: the boss's two (one a token pair) and the add's, got " .. #recs)
  local cut, done = 0, 0
  for _, r in ipairs(recs) do if r.how == "cut" then cut = cut + 1 elseif r.how == "done" then done = done + 1 end end
  check(cut == 1 and done == 2, "the add's interrupt did not cut the boss's cast: " .. cut .. " cut, " .. done .. " done")
  c.finish()
  noErrors(c)
  check(c.K.DB().diag.unitSecret == 0 and c.K.DB().diag.casts == 3, "the hidden unit in the payload cost nothing")
  -- with no cast bar ids to go by, a boss frame and a name plate in one moment are still taken as one
  local d = newClient({ noBarIds = true })
  local bolt2 = d.spell(3101, "Shadow Bolt", 2, { school = 32 })
  local boss2 = d.mob("Warden", { "boss1", "nameplate3" })
  d.pull(20, enc)
  d.cast(5, boss2, bolt2, { hits = { { "player", 500 } } })
  d.play()
  check(#d.K.Fight.pending.done.casts == 1, "one cast under two tokens: " .. #d.K.Fight.pending.done.casts)
  d.finish()
  noErrors(d)
  -- a client without a listener a unit falls back to the events for all
  local o = newClient({ noUnitEvents = true })
  local bolt3 = o.spell(3101, "Shadow Bolt", 2, { school = 32 })
  local m3 = o.mob("Warden", { "target" })
  o.fire("PLAYER_TARGET_CHANGED")
  o.pull(20)
  o.cast(5, m3, bolt3, { hits = { { "player", 500 } } })
  o.finish()
  check(o.ability("n:Warden", 3101) ~= nil, "still learned")
  -- (the fallback's own error, a RegisterUnitEvent that is not there, is caught where it is tried, not reported)
  noErrors(o)
end)


scenario("a rotation: a line that goes round players in turn, for an event's every time and an ability's every cast; chat names whose turn it is; it travels", function()
  local world = {}
  local a, m, boss = leaderWithBoss(world)
  local P, W = a.K.Plan, a.K.Window
  check(P.AimAt("r:Brann,Orren,Tove", 0) == "p:Brann" and P.AimAt("r:Brann,Orren,Tove", 4) == "p:Orren" and P.AimAt("tank", 3) == "tank", "whose turn")
  check(P.AimWord("r:Brann,Orren") == "Brann > Orren", P.AimWord("r:Brann,Orren"))
  -- the editor: tick two members in order
  W.Open("e:9600", "time")
  W.vTime.addEvent.__scripts.OnClick(W.vTime.addEvent)
  local e = W.editor
  e.name:SetText("Kick"); e.time:SetText("0:08"); e.every:SetText("8")
  e.aim.__scripts.OnClick(e.aim)
  local menu = a.menus[#a.menus]
  local texts = {}
  for _, x in ipairs(menu) do texts[#texts + 1] = (x.check and "[] " or "") .. x.text end
  check(table.concat(texts, ", ") == "Everyone, Tanks, Healers, Damage dealers, Brann, Helga, Orren, [] Brann, [] Helga, [] Orren", table.concat(texts, ", "))
  for _, x in ipairs(menu) do if x.check and x.text == "Orren" then x.fn() end end
  for _, x in ipairs(menu) do if x.check and x.text == "Brann" then x.fn() end end
  check(e.aim:GetText() == "For: Orren > Brann", e.aim:GetText())
  e.act.__scripts.OnClick(e.act)
  for _, x in ipairs(a.menus[#a.menus]) do if x.text == "Interrupt" then x.fn() end end
  e.save.__scripts.OnClick(e.save)
  local ev = P.Get(m).events[1]
  check(ev.aim == "r:Orren,Brann", tostring(ev.aim))
  local row
  for _, r in ipairs(W.timeRows) do if r:IsShown() and r.line.ev then row = r end end
  check(row.name:GetText() == "Interrupt: Kick" and row.aim:IsShown() and row.aim:GetText() == "for Orren > Brann", row.name:GetText() .. " / " .. row.aim:GetText())
  -- the ability in turn too: the wave's taunt goes Helga, Orren
  P.SetAbility(m, a.ability("e:9600", 2201), "aim", "r:Helga,Orren")
  P.SetAbility(m, a.ability("e:9600", 2201), "act", "taunt")
  P.Get(m).chat = true
  a.K.Settings().chatGap = 0
  a.said = {}
  check(a.K.Share.Send(m) == true, "sent")
  a.to(a.clock + 2)
  -- the leader (Helga) fights: chat names each turn
  a.pull(64, ENC)
  for i = 0, 2 do a.cast(20 + i * 20, boss, a.spells[2201], { hits = { { "raid3", 900 } } }) end
  a.finish()
  local said = table.concat(a.said, " // ")
  check(said:find("RAID: Orren: Interrupt: Kick in 5 s // RAID: Brann: Interrupt: Kick in 5 s // RAID: Helga: Taunt: Flame Wave in 5 s // RAID: Orren: Interrupt: Kick in 5 s", 1, true),
    "the kicks alternate, the first taunt is Helga's: " .. said)
  check(said:find("RAID: Orren: Taunt: Flame Wave in 5 s", 1, true), "the second wave's taunt is Orren's")
  -- Brann follows: warned on his turns only
  local b = raidOf({ name = "Brann", leader = false, world = world })
  b.K.Settings().takeShared = true
  b.spell(2201, "Flame Wave", 2, { school = 4 })
  a.K.Share.Send(m); a.to(a.clock + 2)
  local bb = b.mob("Pyrelord", { "boss1" }, { class = "worldboss" })
  local seen = {}
  b.pull(30, ENC)
  for _, t in ipairs({ 4, 12, 20, 28 }) do
    b.at(t, function() seen[#seen + 1] = b.env.CuteCombatWarn and b.env.CuteCombatWarn:IsShown() and b.env.CuteCombatWarn.text:GetText() or "-" end)
  end
  b.finish()
  check(seen[1] == "-" and seen[2] == "Interrupt: Kick in 5 s" and seen[3] == "-" and seen[4] == "Interrupt: Kick in 5 s", "Brann's screen: every second kick: " .. table.concat(seen, " / "))
  noErrors(a); noErrors(b)
end)

----------------------------------------------------------------------------
-- The owner's reports of 2026-12-09 on 0.4.0, each reproduced there first:
--   "it only tracked the caster yet I pulled 3-4 different mobs"
--   "it didnt even show caster casting before a long delay"
--   "seems to be also creating its own casts instead of using what is there"
----------------------------------------------------------------------------
local function nextRows(c)
  local out = {}
  for _, r in ipairs(c.K.Strip.nrows) do if r:IsShown() then out[#out + 1] = r.act:GetText() .. r.name:GetText() end end
  return table.concat(out, " | ")
end
local function stripRows(c)
  local out = {}
  for _, r in ipairs(c.K.Strip.rows) do if r:IsShown() then out[#out + 1] = r.act:GetText() .. r.name:GetText() end end
  return table.concat(out, " | ")
end
local function fourMobs(c)
  local bolt = c.spell(901, "Shadow Bolt", 2.5, { school = 32 })
  local caster = c.mob("Defias Conjurer", { "nameplate2" })
  local thug = c.mob("Defias Thug", { "target", "nameplate1" })
  local bandit = c.mob("Defias Bandit", { "nameplate3" })
  local brute = c.mob("Defias Brute", { "nameplate4" })
  for i = 1, 4 do c.fire("NAME_PLATE_UNIT_ADDED", "nameplate" .. i) end
  c.fire("PLAYER_TARGET_CHANGED")
  return bolt, caster, thug, bandit, brute
end
local function fourPull(c, bolt, caster, thug, bandit, brute)
  c.pull(30)
  for i = 0, 3 do c.cast(2 + i * 7, caster, bolt, { hits = { { "player", 300 + i } } }) end
  c.melee(thug, 1, 28, 2.0, "player", 80)
  c.melee(bandit, 1.3, 28, 2.4, "player", 60)
  c.melee(brute, 1.7, 28, 2.8, "player", 120)
end
scenario("four different mobs, one of them a caster, the game's meter switched off: each has its card; the caster's cast shows though you target another; the log uses the name the game showed", function()
  local c = newClient({ meterOff = true })
  local bolt, caster, thug, bandit, brute = fourMobs(c)
  fourPull(c, bolt, caster, thug, bandit, brute)
  local seen
  c.at(3, function() c.update(); seen = stripRows(c) end)
  c.finish()
  noErrors(c)
  local names = {}
  for _, n in ipairs({ "Conjurer", "Thug", "Bandit", "Brute" }) do names[#names + 1] = c.mobEntry("n:Defias " .. n) and n or ("no " .. n) end
  check(table.concat(names, " ") == "Conjurer Thug Bandit Brute", "all four are stored: " .. table.concat(names, " "))
  check(seen == "<secret:Shadow Bolt>", "the conjurer's cast is on the overlay though the thug is your target: " .. tostring(seen))
  local conj = c.mobEntry("n:Defias Conjurer")
  check(conj and #conj.abil == 1 and conj.abil[1].kind == "cast" and conj.abil[1].casts == 4 and conj.abil[1].len == 2.5, "the conjurer: its one cast, four times")
  local t = c.mobEntry("n:Defias Thug")
  local mel = t and t.abil[1]
  check(t and #t.abil == 1 and mel.kind == "melee" and mel.share and mel.share.mobs == 4 and mel.share.n >= 30, "the thug: melee, kept as the four's together")
  if mel then
    local text = c.text(mel, t)
    check(text:find("^hits %d+ %(%d+%-%d+%); Physical; the 4 creatures of that pull together: whose swing was whose is not known$"), "its card says so: " .. text)
  end
  check(t and t.ctype == "Undead" and t.pulls == 1, "who it is and that it was met")
  -- the log: the cast the meter never named reads as the game showed it, name and icon
  c.K.Window.Open("n:Defias Conjurer", "abil")
  local r = c.K.Window.abilRows[1]
  check(r and r.name:GetText() == "<secret:Shadow Bolt>" and r.icon.__tex == "<secret>", "the card's row is the game's own name and icon: " .. tostring(r and r.name:GetText()))
  -- said once, and the game's setting can be turned on from here
  local told = 0
  for _, line in ipairs(c.chat) do if line:find("damage meter is off", 1, true) then told = told + 1 end end
  check(told == 1, "the meter being off is said once, got " .. told)
  check(c.K.Meter.State().on == false, "the meter's state: off")
  check(c.K.Window.where:GetText():find("damage meter is off", 1, true), "the window says so where the card is read: " .. c.K.Window.where:GetText())
  c.env.SlashCmdList.CUTECOMBAT("meter")
  check(c.K.Meter.State().on == true and c.cvars.damageMeterEnabled == "1" and not c.K.Window.where:GetText():find("damage meter", 1, true), "/ccombat meter sets the game's own setting, and the line goes")
  -- the next pull, the meter on: the cast has its name; each melee is its creature's, from the meter; nothing twice
  c.to(c.clock + 20)
  fourPull(c, bolt, caster, thug, bandit, brute)
  c.finish()
  noErrors(c)
  check(c.ability("n:Defias Conjurer", 901) and c.ability("n:Defias Conjurer", 901).casts == 8 and #conj.abil == 1, "named now, the same entry: 8 casts")
  check(#t.abil == 1 and t.abil[1].kind == "melee" and t.abil[1].total > 0, "the thug's melee is the meter's, on the entry it had")
  local told2 = 0
  for _, line in ipairs(c.chat) do if line:find("damage meter is off", 1, true) or line:find("told nothing", 1, true) then told2 = told2 + 1 end end
  check(told2 == 1, "nothing more is said of the meter")
end)

scenario("a mob that only melees, fought alone with the game's meter off: its card and its own swings", function()
  local c = newClient({ meterOff = true })
  local wolf = c.mob("Timber Wolf", { "target", "nameplate1" }, { ctype = "Beast" })
  c.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
  c.fire("PLAYER_TARGET_CHANGED")
  c.pull(30)
  c.melee(wolf, 1, 28, 2.0, "player", 80)
  c.finish()
  noErrors(c)
  local m = c.mobEntry("n:Timber Wolf")
  check(m ~= nil and #m.abil == 1 and m.abil[1].kind == "melee" and m.abil[1].mel and m.abil[1].mel.n == 14, "stored, its 14 swings its own")
  if m and m.abil[1] then
    local text = c.text(m.abil[1], m)
    check(text:find("^hits 84 %(80%-88%); a swing every 2 s; ~42 a second; Physical; from 14 swings$"), "the melee row: " .. text)
  end
  -- a second mob in the fight whose name was never readable: the swings are no longer certainly the wolf's
  local d = newClient({ meterOff = true })
  local wolf2 = d.mob("Timber Wolf", { "target", "nameplate1" }, { ctype = "Beast" })
  d.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
  d.fire("PLAYER_TARGET_CHANGED")
  d.pull(30)
  d.at(5, function() d.mob("Hidden One", { "nameplate2" }); d.fire("NAME_PLATE_UNIT_ADDED", "nameplate2") end)
  d.melee(wolf2, 1, 28, 2.0, "player", 80)
  d.finish()
  noErrors(d)
  local m2 = d.mobEntry("n:Timber Wolf")
  check(m2 ~= nil and not (m2.abil[1] and m2.abil[1].mel), "with an unnamed second mob in the fight the swings are not claimed for the wolf")
end)

scenario("a cast under way as the fight begins (the pull is that cast) has its row at once", function()
  local c = newClient()
  local bolt = c.spell(901, "Shadow Bolt", 2.5, { school = 32 })
  local caster = c.mob("Defias Conjurer", { "target", "nameplate1" })
  c.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
  c.fire("PLAYER_TARGET_CHANGED")
  c.base, c.meter = c.clock, {}
  c.cast(0, caster, bolt, { hits = { { "player", 300 } } })
  local seen
  c.at(1.5, function() c.combat = true; c.fire("PLAYER_REGEN_DISABLED") end)
  c.at(1.75, function() c.update(); seen = stripRows(c) end)
  c.at(20, function() c.combat = false; c.leftAt = c.clock; c.fire("PLAYER_REGEN_ENABLED") end)
  c.finish()
  noErrors(c)
  check(seen == "<secret:Shadow Bolt>", "the cast that began 1.5 s before combat is on the overlay as combat starts: " .. tostring(seen))
  local a = c.ability("n:Defias Conjurer", 901)
  check(a and a.casts == 1 and a.hitN == 1, "and it is learned with its hit")
end)

scenario("the overlay's rows are full of casts that matter: an ordinary mob's cast gets none, and gives its own up to one that matters", function()
  local c = newClient()
  c.K.Settings().rows = 3
  local eb = c.spell(911, "Elite Bolt", 4, { school = 32 })
  local ib = c.spell(912, "Imp Bolt", 4, { school = 4 })
  local E = {}
  for i = 1, 3 do E[i] = c.mob("Elite " .. i, { "nameplate" .. i }, { class = "elite" }) end
  local n1 = c.mob("Imp", { "nameplate4" })
  local n2 = c.mob("Whelp", { "nameplate5" })
  local you = c.mob("Dummy", { "target" })
  for i = 1, 5 do c.fire("NAME_PLATE_UNIT_ADDED", "nameplate" .. i) end
  c.fire("PLAYER_TARGET_CHANGED")
  c.pull(40)
  for i = 1, 3 do c.cast(2 + i * 0.1, E[i], eb, {}) end
  c.cast(2.6, n1, ib, {})
  local full, mixed, after
  c.at(3.5, function() c.update(); full = stripRows(c) end)
  -- later: two ordinary casts have rows, then three that matter come
  c.cast(15, n1, ib, {}); c.cast(15.1, n2, ib, {})
  c.at(15.5, function() c.update(); mixed = stripRows(c) end)
  for i = 1, 3 do c.cast(16 + i * 0.1, E[i], eb, {}) end
  c.at(17, function() c.update(); after = stripRows(c) end)
  c.finish()
  noErrors(c)
  check(full == "<secret:Elite Bolt> | <secret:Elite Bolt> | <secret:Elite Bolt>", "three elites fill three rows, the imp's cast gets none: " .. tostring(full))
  check(mixed == "<secret:Imp Bolt> | <secret:Imp Bolt>", "with room, the ordinary casts show, a row a sort of mob: " .. tostring(mixed))
  check(after == "<secret:Elite Bolt> | <secret:Elite Bolt> | <secret:Elite Bolt>", "the elites' casts take the rows from them: " .. tostring(after))
end)

scenario("an instant used during a cast is an instant of its own at its time, and the cast keeps its hit; the next line is the game's own name", function()
  local c = newClient({ meterOff = true })
  local bolt = c.spell(901, "Shadow Bolt", 2.5, { school = 32 })
  local nova = c.spell(902, "Frost Nova", 0, { school = 16 })
  local caster = c.mob("Defias Conjurer", { "target", "nameplate1" })
  c.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
  c.fire("PLAYER_TARGET_CHANGED")
  local function pull()
    c.pull(40)
    for i = 0, 3 do c.cast(4 + i * 9, caster, bolt, { hits = { { "player", 300 + i } } }) end
    for i = 0, 2 do c.instant(6 + i * 12, caster, nova, { { "player", 90 } }) end
  end
  pull()
  c.finish()
  noErrors(c)
  local m = c.mobEntry("n:Defias Conjurer")
  local cast, inst, other = nil, nil, 0
  for _, a in ipairs(m and m.abil or {}) do
    if a.kind == "cast" then cast = a elseif a.kind == "instant" then inst = a else other = other + 1 end
  end
  check(cast and cast.casts == 4 and cast.hitN == 4 and cast.hitMin == 300 and cast.hitMax == 303 and cast.school == 32, "the cast: four times, its four hits its own")
  check(inst and inst.casts == 3 and inst.hitN == 3 and inst.school == 16 and inst.first and math.abs(inst.first.min - 6) < 0.01, "the instant: three times, the first at 0:06 though a cast was under way")
  check(other == 0 and #m.abil == 2, "nothing made up beside them: " .. #m.abil .. " entries")
  -- the second pull: what comes next is drawn as the game named it, your action word before it
  c.K.Plan.SetAbility(m, cast, "act", "move")
  c.to(c.clock + 20)
  pull()
  local seen
  c.at(9, function() c.update(); seen = nextRows(c) end)
  c.finish()
  noErrors(c)
  check(seen and seen:find("Move: <secret:Shadow Bolt>", 1, true), "the line to come: " .. tostring(seen))
end)

----------------------------------------------------------------------------
-- What the logic review of 2026-12-09 confirmed and 0.5.0 fixed, each kept as a check
----------------------------------------------------------------------------
scenario("review: a spell that is cast and then ticks keeps the cast's timer, not the ticks'", function()
  local c = newClient({ party = 2 })
  local burn = c.spell(4001, "Immolate", 2, { school = 4 })
  local mob = c.mob("Fire Mage", { "target" })
  c.fire("PLAYER_TARGET_CHANGED")
  c.pull(75)
  for i = 0, 2 do
    local t = 10 + i * 20
    c.cast(t, mob, burn, { hits = { { "player", 300 } } })
    for k = 1, 5 do c.hits(t + 2 + k * 3, mob, burn, { { "player", 40 } }) end
  end
  c.finish()
  noErrors(c)
  local m, a = c.mobEntry("n:Fire Mage"), c.ability("n:Fire Mage", 4001)
  local text = a and c.text(a, m) or "?"
  check(a and a.casts == 3 and text:find("every 20 s") and #m.abil == 1, "three casts, every 20 s, one entry: " .. text)
end)

scenario("review: an interrupted cast is seen by the running timeline: the rotation moves on, and pulls where every cast is kicked add no entry", function()
  local a = raidOf({ name = "Helga" })
  local P = a.K.Plan
  a.spell(3001, "Shadow Volley", 2, { school = 32 })
  local boss = a.mob("Lich", { "boss1" }, { class = "worldboss" })
  local enc = { id = 9900, name = "Lich" }
  a.pull(60, enc)
  for i = 0, 4 do a.cast(10 + i * 10, boss, a.spells[3001], { hits = { { "raid3", 900 } } }) end
  a.finish()
  local m, v = a.mobEntry("e:9900"), a.ability("e:9900", 3001)
  P.SetAbility(m, v, "act", "kick")
  P.SetAbility(m, v, "aim", "r:Brann,Orren")
  P.Get(m).chat = true
  a.K.Settings().chatWhat, a.K.Settings().chatGap = "all", 0
  for pull = 2, 3 do
    a.said = {}
    a.pull(58, enc)
    for i = 0, 4 do a.cast(10 + i * 10, boss, a.spells[3001], { cutAt = 1 }) end
    a.finish()
    local who = {}
    for i, line in ipairs(a.said) do who[i] = line:match("^RAID: (%a+): Interrupt") or "?" end
    -- (five casts, and the sixth the timer expects as the fight ends)
    check(table.concat(who, " "):find("^Brann Orren Brann Orren Brann"), "pull " .. pull .. ", every cast kicked: the kicks go round: " .. table.concat(who, " "))
  end
  noErrors(a)
  check(#m.abil == 1 and v.cut == 10 and v.casts == 15, "still one ability, ten of its fifteen casts cut: " .. #m.abil .. " entries, cut " .. v.cut .. " of " .. v.casts)
end)

scenario("review: one author: an assistant who follows the leader does not send their own older timeline over the leader's", function()
  local world = {}
  local a, m, boss = leaderWithBoss(world)
  a.K.Settings().autoSend = true
  a.K.Plan.AddEvent(m, { name = "Leader: adds spawn", at = 10, act = "adds" })
  local o = raidOf({ name = "Orren", leader = false, assist = true, world = world })
  o.K.Settings().takeShared = true
  o.spell(2201, "Flame Wave", 2, { school = 4 })
  local ob = o.mob("Pyrelord", { "boss1" }, { class = "worldboss" })
  o.pull(30, ENC); o.cast(20, ob, o.spells[2201], { hits = { { "raid3", 900 } } }); o.finish()
  o.K.Plan.AddEvent(o.mobEntry("e:9600"), { name = "Assistant: old call", at = 12, act = "move" })
  o.K.Settings().autoSend = true
  o.to(o.clock + 20)
  local b = raidOf({ name = "Brann", leader = false, world = world })
  b.K.Settings().takeShared = true
  b.spell(2201, "Flame Wave", 2, { school = 4 })
  local bb = b.mob("Pyrelord", { "boss1" }, { class = "worldboss" })
  a.to(a.clock + 8); o.to(o.clock + 8); b.to(b.clock + 8)
  check(b.K.Share.Entry("e:9600") and b.K.Share.Entry("e:9600").from == "Helga", "before the pull the follower has the leader's")
  local function fight(c, bossUnit) c.pull(40, ENC); c.cast(20, bossUnit, c.spells[2201], { hits = { { "raid3", 900 } } }) end
  fight(o, ob); fight(a, boss); fight(b, bb)
  a.play(); o.play(); b.play()
  for i = 1, 48 do a.to(a.clock + 0.25); o.to(o.clock + 0.25); b.to(b.clock + 0.25) end
  check(b.K.Share.Entry("e:9600").from == "Helga", "after the pull the follower still runs the leader's: " .. b.K.Share.Entry("e:9600").from)
  a.fire("READY_CHECK", "Helga", 30); o.fire("READY_CHECK", "Helga", 30)
  for i = 1, 12 do a.to(a.clock + 0.25); o.to(o.clock + 0.25); b.to(b.clock + 0.25) end
  check(b.K.Share.Entry("e:9600").from == "Helga" and o.K.Share.stats.timelines == 0, "and after a ready check; the assistant sent " .. o.K.Share.stats.timelines)
  noErrors(a); noErrors(o); noErrors(b)
end)

scenario("review: the pull's clock is the encounter's: a member in combat before it is warned at the same encounter times", function()
  local world = {}
  local a, m = leaderWithBoss(world)
  a.K.Plan.SetAbility(m, a.ability("e:9600", 2201), "act", "move")
  a.K.Plan.AddEvent(m, { name = "Adds spawn", at = 30, act = "adds" })
  local function run(lateBy)
    local b = raidOf({ name = "Brann", leader = false, world = world })
    b.K.Settings().takeShared = true
    b.spell(2201, "Flame Wave", 2, { school = 4 })
    a.K.Share.Send(m); a.to(a.clock + 2)
    local bb = b.mob("Pyrelord", { "boss1" }, { class = "worldboss" })
    b.base = b.clock
    b.meter = {}
    b.at(0, function() b.combat = true; b.fire("PLAYER_REGEN_DISABLED") end)
    b.at(lateBy, function() b.fire("ENCOUNTER_START", ENC.id, ENC.name, 1, 5) end)
    local shown, last = {}, nil
    for t = 0.5, 45, 0.5 do
      b.at(lateBy + t, function()
        local w = b.env.CuteCombatWarn
        local text = w and w:IsShown() and w.text:GetText() or nil
        if text and text ~= last then shown[#shown + 1] = ("%.1f %s"):format(t, text) end
        last = text
      end)
    end
    b.cast(lateBy + 20, bb, b.spells[2201], { hits = { { "raid3", 900 } } })
    b.at(lateBy + 50, function() b.combat = false; b.leftAt = b.clock; b.fire("ENCOUNTER_END", ENC.id, ENC.name, 1, 5, 0); b.fire("PLAYER_REGEN_ENABLED") end)
    b.finish()
    noErrors(b)
    return table.concat(shown, " | ")
  end
  local onTime, late = run(0), run(12)
  check(onTime ~= "" and onTime == late, "the same warnings at the same encounter times: " .. onTime .. "  //  " .. late)
end)

scenario("review: what comes over the wire is checked: a plain raid member's timeline is refused on any channel; a stale half is never finished by another text; no nan is kept", function()
  local world = {}
  local a, m = leaderWithBoss(world)
  a.K.Plan.AddEvent(m, { name = "Leader: adds spawn", at = 10, act = "adds" })
  local taker = raidOf({ name = "Mira", leader = false, world = world })
  taker.K.Settings().takeShared = true
  a.K.Share.Send(m); a.to(a.clock + 2)
  check(taker.K.Share.Entry("e:9600").from == "Helga", "Mira has the leader's")
  local forged = "H^1^e:9600^Pyrelord^5^99^Brann\nE^10^^move^0^Run to the door^"
  taker.fire("CHAT_MSG_ADDON", "CuteCombat", "T1:1:1:" .. forged, "RAID", "Brann-Realm")
  taker.fire("CHAT_MSG_ADDON", "CuteCombat", "T2:1:1:" .. forged, "PARTY", "Brann-Realm")
  check(taker.K.Share.Entry("e:9600").from == "Helga", "a plain member's is refused over RAID and over PARTY")
  -- a half of an old text, then a whole new one under the same number
  local old = "H^1^e:9600^Pyrelord^5^7^Helga^0\nE^10^^move^0^OLD EVENT^"
  local new = "H^1^e:9600^Pyrelord^5^8^Helga^0\nE^10^^move^0^NEW EVENT^"
  taker.fire("CHAT_MSG_ADDON", "CuteCombat", "T5:1:2:" .. old:sub(1, 30), "RAID", "Helga-Realm")
  taker.to(taker.clock + 70)
  taker.fire("CHAT_MSG_ADDON", "CuteCombat", "T5:1:2:" .. new:sub(1, 30), "RAID", "Helga-Realm")
  taker.fire("CHAT_MSG_ADDON", "CuteCombat", "T5:2:2:" .. new:sub(31), "RAID", "Helga-Realm")
  local e = taker.K.Share.Entry("e:9600")
  check(e and e.m.ver == 8 and e.m.plan.events[1] and e.m.plan.events[1].name == "NEW EVENT", "the new text whole, nothing of the stale half: " .. tostring(e and e.m.plan.events[1] and e.m.plan.events[1].name))
  -- numbers that are no numbers
  local bad = "H^1^e:9600^Pyrelord^inf^nan^Helga^0\nA^nan^cast^inf^nan^-inf^move^Wave^^^^\nE^nan^inf^move^0^Bad event^\nE^20^nan^move^0^Good event^"
  taker.fire("CHAT_MSG_ADDON", "CuteCombat", "T6:1:1:" .. bad, "RAID", "Helga-Realm")
  e = taker.K.Share.Entry("e:9600")
  local function clean(t, seen)
    seen = seen or {}
    if seen[t] then return true end
    seen[t] = true
    for k, v in pairs(t) do
      if type(v) == "number" and (v ~= v or v == math.huge or v == -math.huge) then return false end
      if type(v) == "table" and not clean(v, seen) then return false end
    end
    return true
  end
  check(e and clean(e) and e.m.plan.lead == 5 and #e.m.plan.events == 1 and e.m.plan.events[1].name == "Good event" and e.m.plan.events[1].every == nil,
    "no nan or inf is kept; what was sound of it is")
  noErrors(taker); noErrors(a)
end)

scenario("review: a look at a card turns no warnings on; the overlay is kept by its top left corner", function()
  local c = newClient()
  local bolt = c.spell(5001, "Shadow Bolt", 2, { school = 32 })
  local mob = c.mob("Dark Adept", { "target" })
  c.fire("PLAYER_TARGET_CHANGED")
  local function pull() c.pull(50); for i = 0, 3 do c.cast(10 + i * 10, mob, bolt, { hits = { { "player", 200 } } }) end; c.finish(); c.to(c.clock + 5) end
  pull(); pull()
  c.K.Window.Open("n:Dark Adept", "abil"); c.K.Window.Open("n:Dark Adept", "time"); c.K.Window.Toggle()
  local m = c.mobEntry("n:Dark Adept")
  pull()
  check(not (type(m.plan) == "table" and m.plan.warn) and c.env.CuteCombatDB.diag.warned == 0, "looked at, never asked: no warning in the next pull")
  c.K.Plan.SetAbility(m, m.abil[1], "act", "move")
  pull()
  check(m.plan.warn == true and c.env.CuteCombatDB.diag.warned >= 3, "an action given: warned from then on, " .. tostring(c.env.CuteCombatDB.diag.warned) .. " times")
  noErrors(c)
  -- the overlay: dragged, it is kept by its corner and put back by it; an older save is carried over
  local s = c.K.Settings()
  s.locked = false
  c.K.Strip.Refresh()
  local f = c.env.CuteCombatStrip
  f.__left, f.__top = 300, 500
  f.__scripts.OnDragStop(f)
  local pt = f.__points and f.__points[1]
  check(s.pos[1] == "TOPLEFT" and s.pos[2] == 300 and s.pos[3] == 500 and s.pos[4] == 2 and #f.__points == 1 and pt[1] == "TOPLEFT" and pt[3] == "BOTTOMLEFT" and pt[4] == 300 and pt[5] == 500,
    "dragged: kept and anchored by the top left corner")
  local old = newClient()
  old.env.CuteCombatDB = { settings = { pos = { "LEFT", 40, 60 } }, mobs = {} }
  old.K.Strip.Place()
  local os_, op = old.K.Settings(), old.env.CuteCombatStrip.__points
  check(os_.pos[4] == 2 and os_.pos[1] == "TOPLEFT" and #op == 1 and op[1][1] == "TOPLEFT" and op[1][3] == "BOTTOMLEFT", "a place kept by 0.4.0 is carried over to its corner")
  noErrors(old)
end)

----------------------------------------------------------------------------
-- The owner's third round, 2026-12-09: "bunch of mobs pulled individually was not recorded as mobs all just in
-- bloodsail mage and running out of combat lost the whole 3 min fight"; "resisted spells seems to be ignored?";
-- "fighting a low lvl mage in v 4 tracks nothing not even that im in combat"
----------------------------------------------------------------------------
local function storedMobs(c)
  local out = {}
  for k, m in pairs(c.env.CuteCombatDB and c.env.CuteCombatDB.mobs or {}) do out[#out + 1] = k:gsub("^n:", "") .. " x" .. m.pulls end
  table.sort(out)
  return table.concat(out, "; ")
end
scenario("mobs pulled one at a time with others standing by, the game's meter silent: each is its own mob, met once", function()
  local c = newClient({ meterOff = true })
  local bolt = c.spell(901, "Frostbolt", 2.5, { school = 16 })
  local strike = c.spell(902, "Strike", 0, { school = 1 })
  local mage = c.mob("Bloodsail Mage", { "nameplate1" })
  local swash = c.mob("Bloodsail Swashbuckler", { "nameplate2" })
  local raider = c.mob("Bloodsail Raider", { "nameplate3" })
  local all = { mage, swash, raider }
  for i = 1, 3 do c.fire("NAME_PLATE_UNIT_ADDED", "nameplate" .. i) end
  local function pull(m, script)
    for _, x in ipairs(all) do x.idle = x ~= m end
    c.units.target = m; c.fire("PLAYER_TARGET_CHANGED")
    c.pull(26); script(); c.finish(); c.to(c.clock + 10)
  end
  pull(mage, function() for i = 0, 3 do c.cast(2 + i * 6, mage, bolt, { hits = { { "player", 200 + i } } }) end; c.melee(mage, 1, 24, 2.5, "player", 30) end)
  pull(swash, function() c.melee(swash, 1, 24, 2.0, "player", 80) end)
  pull(raider, function() c.melee(raider, 1, 24, 2.2, "player", 70); for i = 0, 2 do c.instant(5 + i * 8, raider, strike, { { "player", 150 } }) end end)
  noErrors(c)
  check(storedMobs(c) == "Bloodsail Mage x1; Bloodsail Raider x1; Bloodsail Swashbuckler x1", "three mobs, each met once: " .. storedMobs(c))
  local s = c.mobEntry("n:Bloodsail Swashbuckler")
  check(s and #s.abil == 1 and s.abil[1].kind == "melee" and s.abil[1].mel and s.abil[1].mel.n == 12, "the swashbuckler's swings are its own")
  local mg = c.mobEntry("n:Bloodsail Mage")
  local kinds = {}
  for _, a in ipairs(mg and mg.abil or {}) do kinds[#kinds + 1] = a.kind end
  table.sort(kinds)
  check(table.concat(kinds, ",") == "cast,melee", "the mage: its cast and its own melee: " .. table.concat(kinds, ","))
  -- a mob another player is fighting nearby is not in your fight
  local d = newClient({ meterOff = true })
  local mine = d.mob("Bloodsail Raider", { "target", "nameplate1" })
  local theirs = d.mob("Bloodsail Deckhand", { "nameplate2" }, { others = true })
  for i = 1, 2 do d.fire("NAME_PLATE_UNIT_ADDED", "nameplate" .. i) end
  d.fire("PLAYER_TARGET_CHANGED")
  d.pull(20); d.melee(mine, 1, 18, 2.0, "player", 70); d.finish()
  noErrors(d)
  check(storedMobs(d) == "Bloodsail Raider x1", "the deckhand someone else fights is no part of it: " .. storedMobs(d))
end)

scenario("three minutes, then you run out of combat with the mobs alive: nothing of it is lost, with names or without", function()
  local function run(named, platesStay)
    local c = newClient({ meterOff = true })
    local bolt = c.spell(901, "Frostbolt", 2.5, { school = 16 })
    local mage = c.mob("Bloodsail Mage", { "nameplate1" })
    local swash = c.mob("Bloodsail Swashbuckler", { "nameplate2" })
    if named then
      for i = 1, 2 do c.fire("NAME_PLATE_UNIT_ADDED", "nameplate" .. i) end
    else
      c.units.nameplate1, c.units.nameplate2 = nil, nil
    end
    c.pull(180)
    if not named then
      -- (the plates come up in the fight, where this client hides who they are)
      c.at(0.5, function() c.units.nameplate1, c.units.nameplate2 = mage, swash; for i = 1, 2 do c.fire("NAME_PLATE_UNIT_ADDED", "nameplate" .. i) end end)
      if not platesStay then
        c.at(179, function() c.units.nameplate1, c.units.nameplate2 = nil, nil; for i = 1, 2 do c.fire("NAME_PLATE_UNIT_REMOVED", "nameplate" .. i) end end)
      end
    end
    for t = 3, 170, 8 do c.cast(t, mage, bolt, { hits = { { "player", 200 } } }) end
    c.melee(swash, 1, 178, 2.0, "player", 80)
    c.finish()
    noErrors(c)
    return c
  end
  local a = run(true)
  check(storedMobs(a) == "Bloodsail Mage x1; Bloodsail Swashbuckler x1", "names known: both stored: " .. storedMobs(a))
  local b = run(false, true)
  check(storedMobs(b) == "Bloodsail Mage x1; Bloodsail Swashbuckler x1" and b.mobEntry("n:Bloodsail Mage").abil[1].casts == 21,
    "names hidden in the fight, the mobs still there after it: named then, the 21 casts the mage's: " .. storedMobs(b))
  local d = run(false, false)
  local dg = d.env.CuteCombatDB.diag or {}
  check(storedMobs(d) == "" and dg.learned == 0 and dg.noName == 2,
    "names never readable, the mobs gone before the end: no made-up entry; the diag says two had no name: '" .. storedMobs(d) .. "', " .. tostring(dg.noName))
end)

scenario("a low mage whose every spell is resisted: the casts count, the card says resisted, the school is known", function()
  for _, form in ipairs({ "its own action", "a wound of nothing" }) do
    local c = newClient({ meterOff = true })
    local bolt = c.spell(901, "Frostbolt", 2.5, { school = 16 })
    local mage = c.mob("Defias Pillager", { "target", "nameplate1" })
    c.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
    c.fire("PLAYER_TARGET_CHANGED")
    c.pull(30)
    local seen
    for i = 0, 3 do
      c.cast(2 + i * 6, mage, bolt, {})
      c.nothing(2 + i * 6 + 2.5 + 0.3, "player", "RESIST", 16, form ~= "its own action")
    end
    c.whiff(5, "player", "DODGE"); c.whiff(11, "player", "MISS")
    c.at(3, function() c.update(); local r = c.K.Strip.rows[1]; seen = r:IsShown() and r.name:GetText() or "(no row)" end)
    c.finish()
    noErrors(c)
    local m = c.mobEntry("n:Defias Pillager")
    local a = m and m.abil[1]
    check(seen == "<secret:Frostbolt>", form .. ": its cast is on the overlay: " .. tostring(seen))
    check(a and a.kind == "cast" and a.casts == 4 and a.none == 4 and a.noneHow.RESIST == 4 and a.school == 16, form .. ": four casts, four resists, Frost")
    if a then
      local text = c.text(a, m)
      check(text:find("^never landed: resisted 4x; every 6 s") and text:find("Frost"), form .. ": the card: " .. text)
    end
  end
  -- some land, some are resisted
  local c = newClient({ meterOff = true })
  local bolt = c.spell(901, "Frostbolt", 2.5, { school = 16 })
  local mage = c.mob("Defias Pillager", { "target" })
  c.fire("PLAYER_TARGET_CHANGED")
  c.pull(30)
  for i = 0, 3 do
    if i % 2 == 0 then c.cast(2 + i * 6, mage, bolt, { hits = { { "player", 200 } }, travel = 0.3 })
    else c.cast(2 + i * 6, mage, bolt, {}); c.nothing(2 + i * 6 + 2.8, "player", "RESIST", 16) end
  end
  c.finish()
  noErrors(c)
  local m = c.mobEntry("n:Defias Pillager")
  local casts, rows = 0, 0
  for _, a in ipairs(m.abil) do if a.kind == "cast" then casts = casts + a.casts; rows = rows + 1 end end
  local a = m.abil[1]
  check(rows == 1 and casts == 4 and a.hitN == 2 and a.none == 2, "two land, two are resisted: one ability, four casts")
  check(c.text(a, m):find("resisted 2x$"), "the card ends with it: " .. c.text(a, m))
end)

scenario("nothing can keep a fight from being finished or the next from starting: a failing meter, a failing step, a boss fight the game never ended", function()
  local c = newClient()
  local bolt = c.spell(901, "Frostbolt", 2.5, { school = 16 })
  local mage = c.mob("Bloodsail Mage", { "target", "nameplate1" })
  c.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
  c.fire("PLAYER_TARGET_CHANGED")
  local function pull() c.pull(20); for i = 0, 2 do c.cast(2 + i * 6, mage, bolt, { hits = { { "player", 200 } } }) end; c.finish(); c.to(c.clock + 5) end
  -- the game's meter raises an error when asked
  local real = c.env.C_DamageMeter.GetCombatSessionFromType
  c.K.Meter.Read = function() error("the meter broke") end
  pull()
  check(c.K.Fight.pending == nil and c.mobEntry("n:Bloodsail Mage") and c.mobEntry("n:Bloodsail Mage").abil[1].casts == 3, "a meter that raises an error: the fight is still learned from what was timed")
  local said = 0
  for _, line in ipairs(c.chat) do if line:find("ran into an error and carried on", 1, true) then said = said + 1 end end
  check(#c.K.errors == 1 and said == 1 and c.env.CuteCombatDB.errors and #c.env.CuteCombatDB.errors == 1, "noted, saved, and said once")
  pull()
  check(c.mobEntry("n:Bloodsail Mage").pulls == 2 and c.mobEntry("n:Bloodsail Mage").abil[1].casts == 6 and said == 1, "and the next fight is tracked as any other")
  -- a step after the learning fails: the rest still runs, the next fight starts
  local e = newClient()
  e.spell(901, "Frostbolt", 2.5, { school = 16 })
  local mage2 = e.mob("Bloodsail Mage", { "target" })
  e.fire("PLAYER_TARGET_CHANGED")
  e.K.Diag.Save = function() error("the diag broke") end
  e.pull(20); for i = 0, 2 do e.cast(2 + i * 6, mage2, e.spells[901], { hits = { { "player", 200 } } }) end; e.finish(); e.to(e.clock + 5)
  e.pull(20); for i = 0, 2 do e.cast(2 + i * 6, mage2, e.spells[901], { hits = { { "player", 200 } } }) end
  local inFight
  e.at(5, function() inFight = e.K.Fight.cur ~= nil and e.env.CuteCombatStrip:IsShown() end)
  e.finish()
  check(inFight == true and e.mobEntry("n:Bloodsail Mage").pulls == 2, "a failing step after a fight does not keep the next one from being tracked and shown")
  -- a boss fight whose end the game never tells: out of combat, no boss frame left: over after ten seconds
  local b = newClient()
  b.spell(901, "Frostbolt", 2.5, { school = 16 })
  local boss = b.mob("Captain Keelhaul", { "boss1", "target" })
  b.fire("PLAYER_TARGET_CHANGED")
  b.base, b.meter = b.clock, {}
  b.at(0, function() b.combat = true; b.fire("ENCOUNTER_START", 4242, "Captain Keelhaul", 1, 5); b.fire("PLAYER_REGEN_DISABLED") end)
  for i = 0, 3 do b.cast(3 + i * 8, boss, b.spells[901], { hits = { { "player", 300 } } }) end
  b.at(60, function() b.combat = false; b.leftAt = b.clock; b.units.boss1 = nil; b.fire("INSTANCE_ENCOUNTER_ENGAGE_UNIT"); b.fire("PLAYER_REGEN_ENABLED") end)
  local at65, at75
  b.at(65, function() at65 = b.K.Fight.cur ~= nil end)
  b.at(75, function() at75 = b.K.Fight.cur ~= nil end)
  b.finish()
  noErrors(b)
  local m = b.mobEntry("e:4242")
  check(at65 == true and at75 == false and m and m.abil[1] and m.abil[1].casts == 4, "five seconds after: still the fight; fifteen after: over, and learned")
  -- then an ordinary mob: tracked, and the overlay is on
  local add = b.mob("Bloodsail Mage", { "target" })
  b.fire("PLAYER_TARGET_CHANGED")
  b.pull(20); b.cast(3, add, b.spells[901], { hits = { { "player", 100 } } })
  local shown
  b.at(4, function() b.update(); shown = b.env.CuteCombatStrip:IsShown() and b.K.Strip.rows[1]:IsShown() end)
  b.finish()
  noErrors(b)
  check(shown == true and b.mobEntry("n:Bloodsail Mage") ~= nil, "the next fight is its own, shown and learned")
end)

scenario("0.5.0 made 'Unnamed creatures' of mobs that plainly had a name: your target is in your fight whatever the game will or will not say", function()
  for _, v in ipairs({ { "the threat list answers nothing", { threatNil = true } }, { "'in combat' is not answered", { combatHidden = true } },
                       { "neither is", { threatNil = true, combatHidden = true } }, { "no threat call at all", { noThreat = true } } }) do
    local opt = { meterOff = true }
    for k, x in pairs(v[2]) do opt[k] = x end
    local c = newClient(opt)
    local swash = c.mob("Bloodsail Swashbuckler", { "target", "nameplate1" })
    local raider = c.mob("Bloodsail Raider", { "nameplate2" })
    local idle = c.mob("Bloodsail Deckhand", { "nameplate3" }, { idle = true })
    for i = 1, 3 do c.fire("NAME_PLATE_UNIT_ADDED", "nameplate" .. i) end
    c.fire("PLAYER_TARGET_CHANGED")
    c.pull(30)
    c.melee(swash, 1, 28, 2.0, "player", 80)
    c.melee(raider, 1.5, 28, 2.4, "player", 60)
    c.finish()
    noErrors(c)
    local got = storedMobs(c)
    check(not got:find("Unnamed", 1, true) and got:find("Bloodsail Swashbuckler x1", 1, true), v[1] .. ": the mob you target has its card, nothing is 'unnamed': " .. got)
    -- where the game does say who is in combat, the second mob is found too and the idle one is not
    if not opt.combatHidden then
      check(got == "Bloodsail Raider x1; Bloodsail Swashbuckler x1", v[1] .. ": both that fought, not the one standing by: " .. got)
    end
  end
  -- nobody targeted and no clear answer: the ones the game was unsure about are taken rather than nobody
  local c = newClient({ meterOff = true, threatNil = true })
  local swash = c.mob("Bloodsail Swashbuckler", { "nameplate1" })
  c.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
  c.pull(30); c.melee(swash, 1, 28, 2.0, "player", 80); c.finish()
  noErrors(c)
  check(storedMobs(c) == "Bloodsail Swashbuckler x1", "no target, a threat list that says nothing: the mob in combat beside you is it: " .. storedMobs(c))
  -- an entry 0.5.0 made is gone on load
  local old = newClient()
  old.env.CuteCombatDB = { settings = {}, mobs = { ["n:Unnamed creatures, Raven Hill"] = { key = "n:Unnamed creatures, Raven Hill", name = "Unnamed creatures, Raven Hill", unnamed = true, abil = {}, pulls = 3, secs = 90 },
                                                  ["n:Real"] = { key = "n:Real", name = "Real", abil = {}, pulls = 1, secs = 10 } } }
  local db = old.K.DB()
  check(db.mobs["n:Real"] ~= nil and db.mobs["n:Unnamed creatures, Raven Hill"] == nil, "0.5.0's 'Unnamed creatures' entries are removed")
end)

----------------------------------------------------------------------------
-- 0.6.0: two overlays (the owner: "overlays are in 2... one for everything incoming that we note, the other one is a
-- timeline, a sleek timeline showing what is coming up, 3 next and how long counting down")
----------------------------------------------------------------------------
scenario("two overlays: the casts and the timeline are frames of their own, placed apart; an ordinary mob has no timeline", function()
  local c = newClient()
  local bolt = c.spell(901, "Shadow Bolt", 2.5, { school = 32 })
  local mob = c.mob("Defias Conjurer", { "target", "nameplate1" })
  c.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
  c.fire("PLAYER_TARGET_CHANGED")
  local casts, line = c.env.CuteCombatStrip, c.env.CuteCombatNext
  local function pull() c.pull(40); for i = 0, 3 do c.cast(4 + i * 9, mob, bolt, { hits = { { "player", 300 } } }) end end
  pull()
  local a1, a2
  c.at(5, function() c.update(); a1 = casts:IsShown() and stripRows(c); a2 = line:IsShown() end)
  c.finish(); c.to(c.clock + 10)
  check(a1 == "<secret:Shadow Bolt>" and a2 == false, "an ordinary mob: its cast on the casts overlay, no timeline overlay: " .. tostring(a1) .. " / " .. tostring(a2))
  -- the same mob with an action of yours: now it has a timeline, on its own overlay
  local m = c.mobEntry("n:Defias Conjurer")
  pull(); c.finish(); c.to(c.clock + 10)
  c.K.Plan.SetAbility(m, c.ability("n:Defias Conjurer", 901), "act", "kick")
  pull()
  local b1, b2, b3, title
  c.at(9, function() c.update(); b1 = stripRows(c); b2 = line:IsShown() and nextRows(c); b3 = c.K.Strip.nrows[1].when:GetText(); title = line.title:GetText() end)
  c.finish()
  noErrors(c)
  check(b2 == "Kick: Shadow Bolt" and b3 == "4" and title == "Next", "with your action on it: the timeline overlay counts down to the next one: " .. tostring(b2) .. " in " .. tostring(b3))
  -- placed apart: each keeps its own corner
  local s = c.K.Settings()
  s.locked = false
  c.K.Strip.Refresh()
  check(casts:IsShown() and line:IsShown() and casts.title:GetText():find("^Casts: drag") and line.title:GetText():find("^Timeline: drag"), "unlocked, both show and say which is which")
  line.__left, line.__top = 700, 600
  line.__scripts.OnDragStop(line)
  casts.__left, casts.__top = 50, 300
  casts.__scripts.OnDragStop(casts)
  check(s.pos2 and s.pos2[2] == 700 and s.pos2[3] == 600 and s.pos[2] == 50 and s.pos[3] == 300, "each is kept where it was dragged")
  local p1, p2 = casts.__points[1], line.__points[1]
  check(p1[4] == 50 and p1[5] == 300 and p2[4] == 700 and p2[5] == 600, "and put back there")
end)

scenario("the casts overlay keeps true: a crowd's row takes the next cast's name, a freed row goes to a cast that waited, no row outlives its cast", function()
  local c = newClient()
  c.K.Settings().rows = 2
  local a = c.spell(911, "Fireball", 3, { school = 4 })
  local b = c.spell(912, "Frostbolt", 6, { school = 16 })
  local m1 = c.mob("Imp", { "nameplate1" })
  local m2 = c.mob("Imp", { "nameplate2" })
  local e1 = c.mob("Elite One", { "nameplate3" }, { class = "elite" })
  local e2 = c.mob("Elite Two", { "nameplate4" }, { class = "elite" })
  local w = c.mob("Whelp", { "nameplate5" })
  for i = 1, 5 do c.fire("NAME_PLATE_UNIT_ADDED", "nameplate" .. i) end
  c.pull(60)
  -- two imps: one row; the first ends, the row goes on with the second imp's spell, by its name
  c.cast(2, m1, a, {}); c.cast(3, m2, b, {})
  local crowd
  c.at(6, function() c.update(); crowd = stripRows(c) end)
  -- two elites fill both rows; a whelp's long cast finds no room, and has its row when an elite's cast is over
  c.cast(20, e1, a, {}); c.cast(20.1, e2, b, {}); c.cast(20.5, w, b, {})
  local full, freed
  c.at(22, function() c.update(); full = stripRows(c) end)
  c.at(26.2, function() c.update(); freed = stripRows(c) end)
  -- a cast whose name plate goes in the middle of it: its row goes too
  c.cast(40, w, b, {})
  local stuck
  c.at(41, function() c.units.nameplate5 = nil; c.fire("NAME_PLATE_UNIT_REMOVED", "nameplate5") end)
  c.at(46, function() c.update(); stuck = stripRows(c) end)
  c.finish()
  noErrors(c)
  check(crowd == "<secret:Frostbolt>", "the imps' row, the first imp's cast over: the second's spell by its own name: " .. tostring(crowd))
  check(full == "<secret:Frostbolt> | <secret:Fireball>", "two elites hold both rows: " .. tostring(full))
  check(freed and freed:find("<secret:Frostbolt>", 1, true) and select(2, freed:gsub("Frostbolt", "")) == 2, "an elite's cast over: the whelp's cast, still going, has the row: " .. tostring(freed))
  check(stuck == "", "the plate gone in the middle of a cast: no row left behind: '" .. tostring(stuck) .. "'")
end)

----------------------------------------------------------------------------
-- 0.6.0: the pull log (the owner: "walking in to a dungeon or raid it should start mapping packs, so pull 1, 2, 3 etc
-- and let me remove a pull if i want, separately as a log to work with for when im making my timeliens")
----------------------------------------------------------------------------
scenario("in a dungeon every fight is a pull of the run: Pull 1, 2, 3 and the boss, each with its mobs and casts in order; one can be removed", function()
  local c = newClient({ instance = "party", zone = "The Deadmines" })
  local bolt = c.spell(901, "Shadow Bolt", 2.5, { school = 32 })
  local smash = c.spell(902, "Smash", 3, { school = 1 })
  local miner = c.mob("Defias Miner", { "nameplate1" })
  local over = c.mob("Defias Overseer", { "nameplate2" })
  local wiz = c.mob("Defias Wizard", { "target", "nameplate3" })
  local all = { miner, over, wiz }
  for i = 1, 3 do c.fire("NAME_PLATE_UNIT_ADDED", "nameplate" .. i) end
  c.fire("PLAYER_TARGET_CHANGED")
  local function pull(who, script)
    for _, x in ipairs(all) do x.idle = true end
    for _, x in ipairs(who) do x.idle = false end
    c.pull(30); script(); c.finish(); c.to(c.clock + 20)
  end
  pull({ miner, wiz }, function()
    for i = 0, 2 do c.cast(3 + i * 8, wiz, bolt, { hits = { { "player", 300 } } }) end
    c.melee(miner, 1, 28, 2, "player", 60)
  end)
  pull({ over }, function() c.cast(5, over, smash, { hits = { { "player", 500 } } }); c.melee(over, 1, 28, 2, "player", 90) end)
  pull({ wiz }, function() c.cast(4, wiz, bolt, { hits = { { "player", 300 } } }) end)
  -- the boss
  local boss = c.mob("Rhahk'Zor", { "boss1" }, { class = "elite" })
  c.kill = true
  c.pull(40, { id = 1144, name = "Rhahk'Zor" })
  for i = 0, 2 do c.cast(5 + i * 10, boss, smash, { hits = { { "player", 700 } } }) end
  c.finish(); c.to(c.clock + 5)
  noErrors(c)
  local R = c.K.Runs
  local runs = R.DB()
  check(#runs == 1 and runs[1].kind == "party" and R.Name(runs[1]) == "The Deadmines (Normal)" and #runs[1].pulls == 4, "one run of four pulls: " .. (runs[1] and R.Name(runs[1]) or "?"))
  local rn = runs[1]
  local titles = {}
  for i = 1, #rn.pulls do titles[i] = R.Title(rn, i) end
  check(table.concat(titles, ", ") == "Pull 1, Pull 2, Pull 3, Rhahk'Zor", "named in order: " .. table.concat(titles, ", "))
  local p1 = rn.pulls[1]
  local names = {}
  for _, mb in ipairs(p1.mobs) do names[#names + 1] = mb.name end
  table.sort(names)
  check(table.concat(names, ", ") == "Defias Miner, Defias Wizard" and #p1.lines == 3 and p1.lines[1].t == 3, "pull 1: its two mobs, the wizard's three casts at their times")
  check(rn.pulls[4].boss == "Rhahk'Zor" and rn.pulls[4].kill == true and R.Summary(rn.pulls[4]) == "Kill in 0:40", "the boss pull says how it went: " .. R.Summary(rn.pulls[4]))
  -- the window: the run leads the list; its page lists the pulls with what was cast; a pull can be removed
  local W = c.K.Window
  W.Open()
  check(W.mobRows[1].name:GetText() == "Pulls: The Deadmines (Normal)" and W.mobRows[1].sub:GetText() == "4 pulls", "the run is first in the list: " .. W.mobRows[1].name:GetText())
  check(W.key ~= "run:" .. rn.id, "the window still opens on a mob")
  W.mobRows[1].__scripts.OnClick(W.mobRows[1])
  local rows = {}
  for _, r in ipairs(W.runRows) do
    if r:IsShown() then rows[#rows + 1] = r.head:IsShown() and ("# " .. r.head:GetText() .. " [" .. r.len:GetText() .. "]") or (r.at:GetText() .. " " .. r.text:GetText() .. (r.who:GetText() ~= "" and (" (" .. r.who:GetText() .. ")") or "")) end
  end
  check(rows[1] == "# Pull 1: Defias Wizard, Defias Miner [0:30]" or rows[1] == "# Pull 1: Defias Miner, Defias Wizard [0:30]", "the page's first head: " .. tostring(rows[1]))
  check(rows[2] == "0:03 Shadow Bolt (Defias Wizard)" and rows[5] == "# Pull 2: Defias Overseer [0:30]" and rows[6] == "0:05 Smash", "casts under their pull, the mob named where there are several: " .. tostring(rows[2]) .. " / " .. tostring(rows[5]) .. " / " .. tostring(rows[6]))
  check(rows[#rows - 3] == "# Rhahk'Zor [kill 0:40]", "the boss as its own pull: " .. tostring(rows[#rows - 3]))
  local probs = layoutProblems(c, W.frame)
  check(#probs == 0, "the page lays out with nothing on anything else: " .. table.concat(probs, "; "))
  -- remove pull 2: the ones after it move up
  local head2
  for _, r in ipairs(W.runRows) do if r:IsShown() and r.pull == 2 then head2 = r end end
  head2.remove.__scripts.OnClick(head2.remove)
  titles = {}
  for i = 1, #rn.pulls do titles[i] = R.Title(rn, i) end
  check(#rn.pulls == 3 and table.concat(titles, ", ") == "Pull 1, Pull 2, Rhahk'Zor" and rn.pulls[2].mobs[1].name == "Defias Wizard", "pull 2 removed, the third is the second now: " .. table.concat(titles, ", "))
  -- back in the same dungeon within hours: the same run goes on; another dungeon is another run; the world rolls
  pull({ wiz }, function() c.cast(4, wiz, bolt, { hits = { { "player", 300 } } }) end)
  check(#R.DB() == 1 and #rn.pulls == 4, "the run goes on")
  c.instance = { name = "Shadowfang Keep", id = 33 }
  pull({ wiz }, function() c.cast(4, wiz, bolt, { hits = { { "player", 300 } } }) end)
  check(#R.DB() == 2 and R.DB()[1].name == "Shadowfang Keep" and #R.DB()[1].pulls == 1, "another dungeon, another run, newest first")
  noErrors(c)
  local w = newClient({ zone = "Stranglethorn Vale" })
  local mage = w.mob("Bloodsail Mage", { "target" })
  w.fire("PLAYER_TARGET_CHANGED")
  for i = 1, 15 do w.pull(10); w.cast(2, mage, w.spell(901, "Frostbolt", 2.5, { school = 16 }), { hits = { { "player", 100 } } }); w.finish(); w.to(w.clock + 5) end
  noErrors(w)
  local wr = w.K.Runs.DB()
  check(#wr == 1 and wr[1].kind == "world" and #wr[1].pulls == 12 and w.K.Runs.Name(wr[1]) == "Stranglethorn Vale", "out in the world a zone keeps its last twelve fights: " .. #wr[1].pulls)
end)

scenario("the window lays out: in every view, with long names, nothing lies on anything else and no caption is cut", function()
  local c = newClient({ raid = true })
  c.units.raid1 = c.units.player
  for i, n in ipairs({ "Brannigan", "Orrenthal", "Tovelund" }) do c.units["raid" .. (i + 1)] = { name = n, guid = "Player-1-00" .. (i + 10), player = true } end
  local ENC = { id = 77, name = "High Warlord Naj'entus" }
  local boss = c.mob(ENC.name, { "boss1", "target" }, { class = "worldboss" })
  c.fire("PLAYER_TARGET_CHANGED")
  local sp = {}
  local names = { "Shadow Bolt Volley", "Summon Shadowfiend Parasite", "Flame Wave", "Needle Spine", "Tidal Shield" }
  for i, n in ipairs(names) do sp[i] = c.spell(3000 + i, n, i % 2 == 0 and 0 or 2 + i * 0.5, { school = 32 }) end
  for pull = 1, 2 do
    c.pull(90, ENC)
    for i, s in ipairs(sp) do
      for t = 5 + i * 3, 85, 20 + i do
        if s.cast > 0 then c.cast(t, boss, s, { hits = { { "raid1", 900 + i }, { "raid2", 910 } } }) else c.instant(t, boss, s, { { "raid1", 400 + i } }) end
      end
    end
    c.at(30, function() c.K.Fight.Mark("adds from the left door") end)
    c.finish()
    c.to(c.clock + 10)
  end
  noErrors(c)
  local K = c.K
  local m = c.mobEntry("e:77")
  local P = K.Plan
  for i, a in ipairs(m.abil) do
    if P.CanTime(a) then
      if i % 2 == 1 then P.SetAbility(m, a, "act", "defend") end
      if i == 1 then P.SetAbility(m, a, "aim", "r:Brannigan,Orrenthal,Tovelund") end
      if i == 2 then P.SetAbility(m, a, "aim", "dps") end
    end
  end
  P.AddEvent(m, { name = "Adds from the left door, tanks pick up", at = 60, every = 60, act = "adds", aim = "tank" })
  local ph = P.AddPhase(m, { name = "Shield phase", how = "time", at = 120 })
  P.AddEvent(m, { name = "Break the shield", at = 5, phase = ph.id, act = "dispel", aim = "p:Orrenthal" })
  local W = K.Window
  local function measure(what)
    local probs = layoutProblems(c, W.frame)
    check(#probs == 0, what .. ": " .. #probs .. " layout problems: " .. table.concat(probs, "; ", 1, math.min(#probs, 4)))
  end
  W.Open("e:77", "abil"); measure("Abilities")
  W.Open("e:77", "time"); measure("Timeline")
  for _, r in ipairs(W.timeRows) do if r:IsShown() and r.line and r.line.ev then W.EditEvent(r.line.ev) break end end
  measure("Timeline, event editor")
  W.EditAbility(m.abil[1]); measure("Timeline, ability editor")
  W.Open("e:77", "last"); measure("Last pull")
  W.Open(nil, "options"); measure("Options")
end)

print(("%d checks, %d failed"):format(checks, failures))
if failures == 0 then print("OK") else os.exit(1) end
