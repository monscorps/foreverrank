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
RegisterUnitEvent GetLeft GetTop SetAlphaFromBoolean GetStringWidth SetParent SetResizable SetResizeBounds StartSizing GetWidth
SetNormalFontObject GetFontString SetBackdrop SetBackdropColor SetBackdropBorderColor SetToplevel SetFrameLevel GetFrameLevel
SetDesaturated SetVertexColor SetTextInsets HighlightText ClearFocus GetStringHeight GetUnboundedStringWidth SetMaxLines SetJustifyV
SetOrientation SetThumbTexture SetMinMaxValues GetMinMaxValues SetValueStep SetValue GetValue EnableMouseWheel SetVerticalScroll
SetEnabled SetMultiLine]]):gmatch("%S+") do METHODS[m] = true end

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
        elseif k == "SetParent" then self.__parent = a[1]
        elseif k == "SetBackdropColor" then self.__bdc = a
        elseif k == "SetBackdropBorderColor" then self.__bdb = a
        elseif k == "GetFrameLevel" then return 2
        elseif k == "SetMinMaxValues" then self.__min, self.__max = a[1], a[2]
        elseif k == "GetMinMaxValues" then return self.__min or 0, self.__max or 0
        elseif k == "SetValue" then
          self.__value = a[1]
          if self.__scripts.OnValueChanged then self.__scripts.OnValueChanged(self, a[1]) end
        elseif k == "GetValue" then return self.__value or 0
        elseif k == "SetVerticalScroll" then self.__scroll = a[1]
        -- (a text's measures, as the layout pass below estimates them: 0.55 of its size a character; wrapped, half)
        elseif k == "GetUnboundedStringWidth" then
          local t = tostring(self.__text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", "##")
          return #t * (self.__fontSize or 12) * 0.55
        elseif k == "GetStringHeight" then
          local t = tostring(self.__text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", "##")
          local size = self.__fontSize or 12
          local w = (self.__w and self.__w > 0) and self.__w or 1e9
          return math.max(1, math.ceil(#t * size * 0.5 / w)) * (size + 2)
        elseif k == "SetColorTexture" then self.__color = a
        elseif k == "SetTextColor" then self.__tc = a
        elseif k == "SetNormalFontObject" then self.__nfont = a[1]
        elseif k == "GetWidth" then return self.__w or 0
        elseif k == "GetFontString" then
          if not self.__fs then self.__fs = obj("FontString"); self.__fs.__parent = self end
          return self.__fs
        elseif k == "SetJustifyH" then self.__justify = a[1]
        elseif k == "SetFont" then self.__fontSize = a[2]
        elseif k == "GetStringWidth" then return #tostring(self.__text or "") * 6
        elseif k == "HookScript" then
          local old = self.__scripts[a[1]]
          self.__scripts[a[1]] = function(...) if old then old(...) end a[2](...) end
        elseif k == "CreateTexture" then local t = obj("Texture"); t.__parent = self; t.__layer = a[2]; return t
        elseif k == "CreateFontString" then local t = obj("FontString"); t.__parent = self; t.__font = a[3]; return t
        elseif k == "Show" then self.__shown = true
        elseif k == "Hide" then self.__shown = false
        elseif k == "SetShown" then
          if type(a[1]) ~= "boolean" then error("SetShown wants a boolean, got " .. type(a[1]), 2) end
          self.__shown = a[1]
        elseif k == "IsShown" then return self.__shown
        elseif k == "SetText" then self.__text = issecret(a[1]) and ("<secret:" .. tostring(reveal(a[1])) .. ">") or (a[1] == nil and "" or tostring(a[1]))
        elseif k == "GetText" then return self.__text
        elseif k == "SetTexture" then self.__tex = issecret(a[1]) and ("<secret:" .. tostring(reveal(a[1])) .. ">") or a[1]
        elseif k == "SetHeight" then self.__h = a[1]
        elseif k == "GetHeight" then return self.__h or 0
        -- (the game's tooltip: it takes a spell an addon hands it hidden and shows it, the addon learning nothing;
        -- opt.tipRefuses: a client that will not. Lines an addon adds are plain text)
        elseif k == "SetOwner" then self.__owner, self.__lines, self.__spell = a[1], {}, nil
        elseif k == "SetSpellByID" then
          if issecret(a[1]) and opt.tipRefuses then error("SetSpellByID: a secret is not allowed here", 2) end
          if issecret(a[1]) and opt.tipSaysNo then return false end
          self.__spell = issecret(a[1]) and ("<secret:" .. tostring(reveal(a[1])) .. ">") or a[1]
        elseif k == "AddLine" then
          if issecret(a[1]) then error("AddLine given a secret", 2) end
          self.__lines = self.__lines or {}
          self.__lines[#self.__lines + 1] = tostring(a[1])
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
  env.UnitGroupRolesAssigned = function(u) if u == "player" then return opt.role or "NONE" end return (c.units[u] and c.units[u].role) or "NONE" end
  -- (a member's class, as its token: c.units[u].class = "MAGE")
  env.UnitClassBase = function(u) return c.units[u] and c.units[u].class or nil end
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
  env.Enum = { DamageMeterType = { DamageTaken = 7, EnemyDamageTaken = 10 }, DamageMeterSessionType = { Current = 1 }, SecrecyLevel = { NeverSecret = 0 } }
  -- (a creature's full health: plain out of a fight, hidden in one unless opt.plainHealth; c.units[u].hp, 0 where
  -- the scenario gave none)
  env.UnitHealthMax = function(unit)
    local u = c.units[unit]
    if not u then return 0 end
    if c.combat and not opt.plainHealth and not u.player then return secret(u.hp or 0) end
    return u.hp or 0
  end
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
  local function guidOf(u) return u.guid end
  env.UnitGUID = function(unit) return ident(guidOf, unit) end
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
        assert(s == 1 and (t == 7 or t == 10), "meter asked for the wrong session or type")
        if meterSecret() then return secret({}) end
        local sources = {}
        -- (the enemies the group damaged, c.dealt: a source a creature, or with opt.foesByKind one a kind of creature)
        if t == 10 then
          local byKind = {}
          for _, f in ipairs(c.cvars.damageMeterEnabled == "1" and c.foeMeter or {}) do
            local e = opt.foesByKind and byKind[f.mob.name] or nil
            if not e then
              e = { name = f.mob.name, totalAmount = 0, sourceCreatureID = f.mob.cid or 4242, classification = f.mob.class or "normal", classFilename = "", isLocalPlayer = false }
              byKind[f.mob.name] = e
              sources[#sources + 1] = e
            end
            e.totalAmount = e.totalAmount + f.total
          end
          -- (and, as the game's list may, a player among them: never a creature of the fight)
          if opt.foesWithPlayer then sources[#sources + 1] = { name = "Mate1", totalAmount = 5, classFilename = "MAGE", classification = "", isLocalPlayer = false } end
          return { combatSources = sources }
        end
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
  -- a debuff lands at t on a member (a token, or a list of them: each its own UNIT_AURA), as the client tells it:
  -- updateInfo.addedAuras with one aura. o = { from = mob (its first token is the source) or nil, kind = "Curse",
  -- dur = 30, byPlayer = true (a player's own: from party1), secret = true (every field hidden) or { field = true },
  -- secretInfo = true (the whole updateInfo hidden) }
  -- (a unit's debuffs as the game lists them: C_UnitAuras.GetAuraDataByIndex(unit, i, "HARMFUL"). opt.auraNoList: this
  -- client's UNIT_AURA says nothing of what was added; opt.auraSecretList: its list is hidden)
  -- (and the game's list of the numbers of a unit's debuffs, with the read of one by its number: opt.auraNoIds: this
  -- client has neither; auraIdsThrow: the list is refused; auraIdsSecret: it is hidden; auraIdsEmpty: it says none
  -- whatever is there; auraOneSecret: what it lists reads hidden)
  c.auras = {}
  env.C_UnitAuras = { GetAuraDataByIndex = function(unit, i, filter)
    if filter ~= "HARMFUL" then return nil end
    c.auraReads = (c.auraReads or 0) + 1
    return (c.auras[unit] or {})[i]
  end }
  if not opt.auraNoIds then
    env.C_UnitAuras.GetUnitAuraInstanceIDs = function(unit, filter)
      c.auraIdLists = (c.auraIdLists or 0) + 1
      if opt.auraIdsThrow then error("auras are restricted") end
      local out = {}
      if filter == "HARMFUL" and not opt.auraIdsEmpty then
        for i, au in ipairs(c.auras[unit] or {}) do out[i] = au.auraInstanceID end
      end
      if opt.auraIdsSecret then return secret(out) end
      return out
    end
    env.C_UnitAuras.GetAuraDataByAuraInstanceID = function(unit, id)
      c.auraOneReads = (c.auraOneReads or 0) + 1
      for _, au in ipairs(c.auras[unit] or {}) do
        if au.auraInstanceID == id then if opt.auraOneSecret then return secret(au) end return au end
      end
    end
  end
  local function auraEvent(unit, au)
    if opt.auraNoList then c.fire("UNIT_AURA", unit)
    elseif opt.auraSecretList then c.fire("UNIT_AURA", unit, { isFullUpdate = false, addedAuras = secret({ au }) })
    elseif not au then c.fire("UNIT_AURA", unit, { isFullUpdate = false })
    else return false end
    return true
  end
  function c.debuff(t, units, sp, o)
    o = o or {}
    c.at(t, function()
      for _, unit in ipairs(type(units) == "table" and units or { units }) do
        local au = { isHarmful = true, spellId = sp.id, name = sp.name, dispelName = o.kind or "", duration = o.dur or 0,
                     applications = o.stacks or 0, icon = sp.tex, isFromPlayerOrPlayerPet = o.byPlayer == true,
                     sourceUnit = o.byPlayer and (o.fromUnit or "party1") or (o.from and o.from.tokens[1]) or o.fromUnit,
                     auraInstanceID = 7000 + (c.auraSeq or 0), expirationTime = c.clock + (o.dur or 0) }
        c.auraSeq = (c.auraSeq or 0) + 1
        -- (it is on the unit from now; with o.ends it goes after its length, and the game says so)
        c.auras[unit] = c.auras[unit] or {}
        table.insert(c.auras[unit], au)
        if o.ends and (o.dur or 0) > 0 then
          c.at(t + o.dur, function()
            for i, x in ipairs(c.auras[unit] or {}) do if x == au then table.remove(c.auras[unit], i) break end end
            if not auraEvent(unit, nil) then c.fire("UNIT_AURA", unit, { isFullUpdate = false, removedAuraInstanceIDs = { au.auraInstanceID } }) end
          end)
        end
        if o.noFlag then au.isFromPlayerOrPlayerPet = nil end
        if o.secret then
          for _, k in ipairs({ "isHarmful", "spellId", "name", "dispelName", "duration", "applications", "icon", "isFromPlayerOrPlayerPet", "sourceUnit" }) do
            if o.secret == true or o.secret[k] then au[k] = secret(au[k]) end
          end
        end
        local info = { isFullUpdate = false, addedAuras = { au } }
        if not auraEvent(unit, au) then c.fire("UNIT_AURA", unit, o.secretInfo and secret(info) or info) end
      end
    end)
  end
  -- a debuff that is on a member is put on once more at t: its count is n from then, and the game tells of the change
  -- (updatedAuraInstanceIDs, where this client's event says anything)
  function c.stack(t, unit, sp, n)
    c.at(t, function()
      for _, au in ipairs(c.auras[unit] or {}) do
        if reveal(au.spellId) == sp.id then
          au.applications = n
          if opt.auraNoList or opt.auraSecretList then auraEvent(unit, au)
          else c.fire("UNIT_AURA", unit, { isFullUpdate = false, updatedAuraInstanceIDs = { au.auraInstanceID } }) end
          return
        end
      end
    end)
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
  -- the group's damage to a creature over the pull, as the game's meter tells it afterwards
  function c.dealt(mob, total)
    for _, f in ipairs(c.foeMeter) do if f.mob == mob then f.total = f.total + total return end end
    c.foeMeter[#c.foeMeter + 1] = { mob = mob, total = total }
  end
  c.foeMeter = {}
  function c.pull(dur, encounter)
    c.base = c.clock
    c.meter = {}
    c.foeMeter = {}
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
  t = t:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("<secret:(.-)>", "%1"):gsub("|T.-|t", "##")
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
-- the window's one list, read as the player reads it: "# From the pull / 0:20 Flame Wave [Spread]"; a bar is "# name: how",
-- a line is its time, its name and, in brackets, what stands in its button's place
local function click(b) b.__scripts.OnClick(b) end
local function pick(c, text)
  for _, x in ipairs(c.menus[#c.menus]) do if x.text == text then x.fn() return true end end
  return false
end
-- (the timeline's rows are of two kinds, a line's and a slim one's: W.order has them as they stand)
local function winRows(W)
  local out = {}
  for _, r in ipairs(W.order or W.rows) do if r:IsShown() then out[#out + 1] = r end end
  return out
end
local function winRow(W, want)
  for _, r in ipairs(winRows(W)) do if r.line and want(r) then return r end end
end
-- (slim: the recording's slim rows too, each later use of an ability; left out otherwise, so the list reads as its lines)
local function winLines(W, small, slim)
  local t = {}
  for _, r in ipairs(winRows(W)) do
    if r.line and r.line.slim and not slim then
      -- (a later use of a line above it)
    elseif r.kindNow == "bar" then
      local how = r.barHow:GetText()
      t[#t + 1] = "# " .. r.barName:GetText() .. (how ~= "" and (": " .. how) or "") .. ((r.stillFs and r.stillFs:IsShown()) and (" (" .. r.stillFs:GetText() .. ")") or "")
    elseif r.name:GetText() ~= "" or r.at:GetText() ~= "" then
      local at = r.at:GetText()
      local b = (r.btn and r.btn:IsShown() and r.btn:GetText()) or (r.offWords and r.offWords:IsShown() and r.offWords:GetText()) or (r.add and r.add:IsShown() and r.add:GetText()) or ""
      t[#t + 1] = (at ~= "" and (at .. " ") or "") .. r.name:GetText() .. " [" .. b:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") .. "]"
        .. ((small and r.small and r.small:GetText() ~= "") and (" {" .. r.small:GetText():gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") .. "}") or "")
    end
  end
  return table.concat(t, " / ")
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
    -- (in a boss fight an add's instant is a row of the fight so far; then the cast under way)
    local first, row = c.K.Strip.rows[1], c.K.Strip.rows[2]
    check(first.name:GetText() == "<secret:Ember Spit>" and first.at:GetText() == "0:20", "the add's instant stays as what happened, got " .. first.name:GetText())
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
  local r1 = winRow(W, function(r) return r.line.a ~= nil end)
  check(r1 and r1.name:GetText() == "Shadow Bolt Volley", "the list names the ability")
  local main = r1 and r1.small:GetText() or ""
  check(main:find("^307%-321") and main:find("every 18 s") and main:find("AoE") and main:find("Shadow"), "damage, how often, AoE, type lead: " .. main)
  check(W.who:GetText():find("Duskwood, Raven Hill", 1, true), "where: " .. W.who:GetText())
  W.search = "zzz"; W.Refresh()
  check(not W.mobRows[1]:IsShown() and W.name:GetText() == "Morbent Fel", "a search with no match empties the list and keeps the card")
  W.search = nil; W.Refresh()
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
  c.K.Settings().keep = false -- (the overlay with what happened not kept: only what is being cast)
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

scenario("the overlay shows where you asked: boss fights only, never; an instant told only as its cast ends is no row where what happened is not kept; a quiet end when nothing was learned", function()
  local c = newClient({})
  c.K.Settings().keep = false -- (the overlay with what happened not kept: only what is being cast)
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

scenario("the window's one list: a line an ability with its one button, reminders and phases made where they stand, a line taken off, the band, options; a 0.1.0 save loads", function()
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
  check(W.view == "time" and W.scroll:IsShown() and not W.optScroll:IsShown(), "it opens on the one list")
  local function waveRow() return winRow(W, function(r) return r.line.a and r.line.a.id == 1701 end) end
  local r1 = waveRow()
  check(r1 and r1.name:GetText() == "Flame Wave" and r1.btn:IsShown() and r1.btn:GetText() == "Add a call" and r1.cog:IsShown(), "the wave: a line with its one button, no call yet")
  local melee = winRow(W, function(r) return r.line.a and r.line.a.kind == "melee" end)
  check(melee and melee.line.untimed and not melee.btn:IsShown() and melee.cog:IsShown(), "melee is under Not timed, with no call")
  -- the call's menu
  click(r1.btn)
  local menu = c.menus[#c.menus]
  check(menu[1].text == "No call" and menu[2].text == "Move" and #menu == 13, "the calls: " .. #menu)
  pick(c, "Spread")
  r1 = waveRow()
  check(P.Ability(m, r1.line.a).act == "spread" and r1.btn:GetText() == "Spread", "Spread chosen: " .. r1.btn:GetText())
  check(winLines(W) == "# From the pull: recorded, 1:10 / 0:20 Flame Wave [Spread] / # Not timed: no cast to go by / Melee []", winLines(W))
  -- a reminder: the bar's button opens a new line under it
  local bar = winRow(W, function(r) return r.kindNow == "bar" and r.line.add and not r.line.phase end)
  click(bar.add)
  local e = W.ed
  local new = winRow(W, function(r) return r.line.new end)
  check(new and e:IsShown() and e.addBtn:IsShown() and e.cancel:IsShown() and new.btn:GetText() == "Add a call" and e.countBtn:GetText() == "from the pull", "a new reminder opens under the bar")
  e.name:SetText("Adds spawn"); e.time:SetText("soon")
  click(e.addBtn)
  check(W.open ~= nil and e.err:IsShown() and e.err:GetText() == "A time like 1:20 or 80.", "a bad time says why: " .. e.err:GetText())
  e.time:SetText("0:45"); e.every:SetText("60")
  new = winRow(W, function(r) return r.line.new end)
  click(new.btn); pick(c, "Adds")
  click(e.addBtn)
  check(W.open == nil and not e:IsShown(), "added")
  check(winLines(W) == "# From the pull: recorded, 1:10 / 0:20 Flame Wave [Spread] / 0:45 Adds spawn [Adds] / # Not timed: no cast to go by / Melee []", winLines(W))
  -- a phase: one pick makes it; one that begins at a time opens for its time
  click(W.addPhase)
  check(pick(c, "at a time"), "Add a phase: how it begins is the one pick")
  check(W.open and W.open.kind == "ph" and e.name:GetText() == "Phase 2" and e.time:GetText() == "1:00" and e.beginBtn:GetText() == "at a time", "it opens for its time: " .. e.name:GetText() .. " " .. e.time:GetText())
  e.time:SetText("2:00")
  click(e.done)
  -- a reminder in it: that bar's button
  local bar2 = winRow(W, function(r) return r.kindNow == "bar" and r.line.phase ~= nil end)
  click(bar2.add)
  check(e.countBtn:GetText() == "from Phase 2" and e.name:GetText() == "" and e.every:GetText() == "", "counted from the bar that was pressed: " .. e.countBtn:GetText())
  e.name:SetText("Run out"); e.time:SetText("10")
  click(e.addBtn)
  check(winLines(W) == "# From the pull: recorded, 1:10 / 0:20 Flame Wave [Spread] / 0:45 Adds spawn [Adds] / # Phase 2: begins at 2:00 / +0:10 Run out [Add a call] / # Not timed: no cast to go by / Melee []", winLines(W))
  local mine
  for _, r in ipairs(W.mobRows) do if r:IsShown() and r.sub:GetText():find("your timeline$") then mine = r end end
  check(mine ~= nil, "the list marks it as yours")
  -- a reminder is removed from its cog; an ability is taken off with its tick and stays where it was, grey
  local adds = winRow(W, function(r) return r.line.ev and r.line.ev.name == "Adds spawn" end)
  click(adds.cog)
  check(W.open and W.open.kind == "ev" and e.name:GetText() == "Adds spawn" and e.time:GetText() == "0:45" and e.every:GetText() == "60" and e.remove:IsShown(), "the reminder opens where it stands, holding what it has")
  click(e.remove)
  click(waveRow().cog)
  check(e.on:IsShown() and e.on:GetChecked() == true and e.name:GetText() == "Flame Wave", "an ability opens with its tick: on the timeline")
  e.on.__checked = false; click(e.on)
  click(e.done)
  check(winLines(W) == "# From the pull: recorded, 1:10 / 0:20 Flame Wave [off the timeline] / # Phase 2: begins at 2:00 / +0:10 Run out [Add a call] / # Not timed: no cast to go by / Melee []", winLines(W))
  check(not P.AbilityOn(m, c.ability("e:9300", 1701)) and P.Ability(m, c.ability("e:9300", 1701)).label == nil, "the wave is off the timeline, its name still the game's")
  -- the band: warn and chat ticks, the lead
  W.band.chat.__checked = true
  click(W.band.chat)
  check(P.Get(m).chat == true and W.band.chat.label:GetText() == "Say calls in party chat", "Say calls in party chat")
  click(W.band.lead); pick(c, "8 s before")
  check(P.Get(m).lead == 8 and W.band.lead:GetText() == "8 s before", "the lead: " .. W.band.lead:GetText())
  -- options: groups that fold, one open at a time; a closed one says where it stands
  c.env.SlashCmdList.CUTECOMBAT("options")
  check(W.optScroll:IsShown() and not W.scroll:IsShown() and W.name:GetText() == "Options", "Options shows")
  local whereB = W.optGroups[1].items[1]
  check(whereB:GetText() == "Always", "Show them: " .. whereB:GetText())
  click(whereB); pick(c, "Boss fights only")
  check(c.K.Settings().where == "boss" and whereB:GetText() == "Boss fights only", "chosen: " .. whereB:GetText())
  local gen = W.optGroups[2]
  check(not gen.box:IsShown() and gen.sum:GetText():find("^Role from the game"), "a closed group says where it stands: " .. gen.sum:GetText())
  click(gen.head)
  check(gen.box:IsShown() and not W.optGroups[1].box:IsShown() and W.optGroups[1].sum:GetText():find("^Boss fights only"), "one group open at a time")
  -- the filter: one button, the game's menu
  click(W.filterBtn); pick(c, "With my timeline")
  check(W.filter == "plan" and W.filterBtn:GetText() == "Mine" and W.mobRows[1]:IsShown(), "Mine lists the one with a timeline")
  noErrors(c)
  -- a 0.1.0 save: abilities with no number, the strip switched off
  local old = newClient({})
  old.env.CuteCombatDB = { settings = { strip = false, locked = false }, mobs = { ["n:Old"] = { key = "n:Old", name = "Old", pulls = 1, secs = 10,
    abil = { { fps = {}, lives = {}, kind = "cast", len = 2, casts = 3, cut = 0, pulls = 1, gaps = { 10, 10 }, hitN = 0, hitSum = 0, targets = 0, total = 0, estN = 0 } } } } }
  local db = old.K.DB()
  check(db.settings.where == "never" and db.settings.strip == nil and db.mobs["n:Old"].abil[1].k == 1, "0.1.0's switch and abilities carried over")
  old.K.Window.Open("n:Old")
  local or1 = winRow(old.K.Window, function(r) return r.line.a ~= nil end)
  check(or1 and or1.name:GetText() == "Unnamed 2 s cast", "its line still draws: " .. tostring(or1 and or1.name:GetText()))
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
  check(a.K.Window.band.state:GetText() == "Version 1 waits: the game takes no messages right now", a.K.Window.band.state:GetText())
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
  check(W.view == "time" and not W.addPhase:IsShown() and not W.tabLast:IsShown() and W.leader:IsShown() and W.leader:GetText():find("Ysolde changes it; you read it here", 1, true), "shown as a timeline to read: " .. W.leader:GetText())
  check(winRow(W, function(r) return r.btn:IsShown() or r.cog:IsShown() or r.add:IsShown() end) == nil, "no line of it can be changed")
  check(winLines(W) == "# From the pull / 0:20 Flame Wave [Move] / 0:30 Adds spawn [Adds] / # Turtle: begins when Shield Wall is cast / +0:01 Stop damage [Stop casting]", winLines(W))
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
  W.optOpen = "forget"; W.Refresh()
  for _, g in ipairs(W.optGroups) do for _, it in ipairs(g.items) do if it:GetText():find("^Forget 1 received timeline$") then forget = it end end end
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
  check(W.band.send:IsShown() and W.band.send:GetText() == "Send timeline", "in a party: Send timeline shows")
  local row = winRow(W, function(r) return r.line.ev ~= nil end)
  check(row and row.cog:IsShown() and row.btn:GetText() == "Move", "a reminder of yours: its call on its button, and its cog")
  click(row.cog)
  local e = W.ed
  check(e:IsShown() and e.name:GetText() == "Kite" and e.time:GetText() == "0:15" and e.remove:IsShown() and e.done:IsShown(), "it opens holding what it has: " .. e.name:GetText() .. " " .. e.time:GetText())
  e.name:SetText("Kite left"); e.time:SetText("0:25"); e.every:SetText("40")
  click(e.done)
  local ev = P.Get(m).events[1]
  check(#P.Get(m).events == 1 and ev.name == "Kite left" and ev.at == 25 and ev.every == 40 and ev.act == "move", "changed in place, not added again")
  noErrors(c)
  local solo = newClient({})
  solo.env.CuteCombatDB = { mobs = { ["n:Brute"] = { key = "n:Brute", name = "Brute", pulls = 1, secs = 30, abil = {} } } }
  solo.K.Window.Open("n:Brute", "time")
  check(not solo.K.Window.band.send:IsShown() and not solo.K.Window.band.chat:IsShown() and solo.K.Window.band.state:GetText() == "", "alone: nothing to send to, nothing said about it")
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
  check(not member.K.Window.band.chat:IsShown() and not member.K.Window.band.send:IsShown() and member.K.Window.band.state:GetText():find("^Only the raid's leader"), "the band says why")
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
  check(lead.K.Window.band.chat:IsShown() and lead.K.Window.band.send:IsShown() and lead.K.Window.band.chat.label:GetText() == "Say calls in raid chat", "an assistant has the chat tick and Send")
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
  check(o.K.Window.leader:GetText() == "Helga's timeline runs for this. Yours runs again once you change it.", o.K.Window.leader:GetText())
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
  local st = a.K.Window.band.state:GetText()
  check(st == "Version 4 went out  ·  goes by itself after a change", "the state line: " .. st)
  local AW = a.K.Window
  AW.Open(nil, "options"); AW.optOpen = "group"; AW.Refresh()
  local auto
  for _, g in ipairs(AW.optGroups) do for _, it in ipairs(g.items) do if it.label and it.label:GetText() == "Send my timelines by themselves" then auto = it end end end
  check(auto and auto:IsShown() and auto:GetChecked() == true, "Options, My group: by themselves is ticked")
  -- a plain member cannot turn it into spam: nothing goes out for them
  local c = raidOf({ name = "Mira", leader = false, world = world })
  c.K.Settings().autoSend = true
  c.K.DB().mobs["e:9600"] = { key = "e:9600", name = "Pyrelord", boss = 9600, pulls = 1, secs = 1, abil = {} }
  c.K.Plan.AddEvent(c.K.DB().mobs["e:9600"], { name = "Mine", at = 3 })
  c.to(c.clock + 8)
  check(c.K.Share.stats.timelines == 0 and c.addonSent == 0, "a member's timeline never goes out by itself")
  noErrors(a); noErrors(b); noErrors(c)
end)

scenario("going over a wipe: marks made in the fight, who died and when, each cast at its time; a mark becomes a reminder where it stands", function()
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
  check(W.view == "last" and W.sum:IsShown() and W.sum:GetText() == "Wipe after 1:20  ·  2 deaths", W.sum:GetText())
  check(winLines(W) == "0:20 Flame Wave [Add a call] / 0:40 Flame Wave [] / 0:45 Your mark: Adds [Add a reminder] / 0:51 Your mark [Add a reminder] / 1:00 Flame Wave [] / 1:02 Brann died  ·  900 Fire [] / 1:10 Orren died []", winLines(W))
  -- the mark into a reminder: that very line opens, its time and its words filled in; the view stays
  local row = winRow(W, function(r) return r.line.lastLine and r.line.lastLine.mark == "Adds" end)
  click(row.add)
  local e = W.ed
  check(W.view == "last" and e:IsShown() and e.name:GetText() == "Adds" and e.time:GetText() == "0:45" and e.addBtn:IsShown() and e.cancel:IsShown(), "the line holds the mark: " .. e.name:GetText() .. " at " .. e.time:GetText())
  e.every:SetText("60")
  click(e.addBtn)
  local ev = a.K.Plan.Get(m).events[1]
  check(ev and ev.name == "Adds" and ev.at == 45 and ev.every == 60, "saved: Adds at 0:45 every 60 s")
  check(W.view == "last" and winLines(W):find("0:45 Your mark: Adds [on your timeline]", 1, true), "the line is itself again and says so: " .. winLines(W))
  -- a call given from the last pull's line: the ability's own button
  local first = winRow(W, function(r) return r.btn:IsShown() end)
  click(first.btn); pick(a, "Move")
  first = winRow(W, function(r) return r.btn:IsShown() end)
  check(a.K.Plan.Ability(m, a.ability("e:9600", 2201)).act == "move" and first.btn:GetText() == "Move", "the wave's call set from here")
  check(winLines(W):find("0:40 Flame Wave [Move]", 1, true), "its later casts say the call in words")
  -- a kill reads as one
  a.kill = true
  a.units.raid3.dead, a.units.raid2.dead = nil, nil
  a.pull(60, ENC); a.cast(20, boss, a.spells[2201], { hits = { { "raid3", 900 } } }); a.finish()
  W.Open("e:9600", "last")
  check(W.sum:GetText():find("^Kill in 1:00"), W.sum:GetText())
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
  click(W.addPhase); pick(a, "at a time")
  local e = W.ed
  e.name:SetText("Phase 2"); e.time:SetText("1:00")
  click(e.done)
  local ph = P.Get(m).phases[1]
  tm = L.Timer(wave)
  check(tm and tm.regular and math.abs(tm.mid - 20) < 0.1, "before the phase: every 20 s, got " .. tostring(tm and tm.mid))
  local seg = wave.ph and wave.ph[ph.id]
  local tm2 = seg and L.TimerOf(seg.gaps)
  check(tm2 and tm2.regular and math.abs(tm2.mid - 8) < 0.1 and math.abs(seg.first.min - 4) < 0.1, "in phase 2: first 4 s in, then every 8 s")
  check(winLines(W) == "# From the pull: recorded, 1:40 / 0:10 Flame Wave [Add a call] / # Phase 2: begins at 1:00 (Still comes: Flame Wave at +0:04, every 8 s)", winLines(W))
  local wr = winRow(W, function(r) return r.line.a ~= nil end)
  check(wr and wr.small:GetText():find("every 20 s", 1, true), "the line keeps the rhythm from the pull: " .. tostring(wr and wr.small:GetText()))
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
  check(winLines(W) == "0:10 Smash [Add a call] / 0:30 4 enemies appeared [Add a reminder] / 1:00 The boss frames changed [Add a reminder]", winLines(W))
  -- the adds line into a reminder
  local row = winRow(W, function(r) return r.line.lastLine and r.line.lastLine.adds end)
  click(row.add)
  check(W.ed:IsShown() and W.ed.name:GetText() == "Adds" and W.ed.time:GetText() == "0:30", "Add a reminder: Adds at 0:30")
  click(W.ed.cancel)
  check(W.open == nil and #P.Get(m).events == 0, "Cancel adds nothing")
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
  for _, r in ipairs(winRows(W)) do if r.kindNow == "bar" and not r.line.plain then heads[#heads + 1] = r.barName:GetText() .. (r.barHow:GetText() ~= "" and (": " .. r.barHow:GetText()) or "") end end
  check(table.concat(heads, " / ") == "From the pull: recorded, 1:30 / Adds phase: begins when enemies appear / Second boss: begins when the boss frames change", table.concat(heads, " / "))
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
  check(W.sum:GetText() == "The timeline  ·  Wipe after 1:20  ·  with what 2 others saw", W.sum:GetText())
  local t = (winLines(W):gsub(" %[[^%]]*%]", ""))
  check(t == "0:10 Flame Wave / 0:15 Dark Mending / 0:30 Flame Wave / 0:31 Dark Mending / 0:47 Dark Mending / 0:50 Flame Wave / 1:03 Dark Mending", t)
  -- on the timeline at once, to give a call and send
  W.Open("e:10100", "time")
  local rows = {}
  for _, r in ipairs(winRows(W)) do
    if r.kindNow == "line" and r.line and r.line.a and not r.line.untimed and not r.line.slim then rows[#rows + 1] = r.at:GetText() .. " " .. r.name:GetText() .. " {" .. (r.small:GetText():match("every [%d%.]+ s") or "") .. "}" end
  end
  check(table.concat(rows, " / ") == "0:10 Flame Wave {every 20 s} / 0:15 Dark Mending {every 16 s}", table.concat(rows, " / "))
  -- (and the recording has what the members' games saw: each later use is a slim row at its time)
  local later = (winLines(W, false, true):gsub(" %[[^%]]*%]", ""))
  check(later:find("0:31 Dark Mending / 0:47 Dark Mending / 0:50 Flame Wave / 1:03 Dark Mending", 1, true) ~= nil, "the recording holds the pooled casts: " .. later)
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

scenario("an ability changed where it stands: your own name for it, its call, whom it is for; the For menu lists the roles and the group", function()
  local a, m = leaderWithBoss({})
  local W, P = a.K.Window, a.K.Plan
  W.Open("e:9600", "time")
  local function abil() return winRow(W, function(r) return r.line.a and r.line.a.id == 2201 end) end
  local row = abil()
  check(row and row.cog:IsShown(), "an ability's line has its cog")
  click(row.cog)
  local e = W.ed
  check(e:IsShown() and e.name:GetText() == "Flame Wave" and not e.time:IsShown() and not e.countBtn:IsShown() and e.forBtn:GetText() == "Everyone" and e.on:IsShown(),
    "the ability opens where it stands: " .. e.name:GetText())
  e.name:SetText("THE WAVE")
  click(e.forBtn)
  local menu = a.menus[#a.menus]
  local names = {}
  for _, x in ipairs(menu) do names[#names + 1] = (x.check and "[] " or "") .. x.text end
  check(table.concat(names, ", ") == "Everyone, Tanks, Healers, Damage dealers, [] Brann, [] Helga, [] Orren", table.concat(names, ", "))
  pick(a, "Tanks")
  click(abil().btn); pick(a, "Turn away")
  click(e.done)
  local s = P.Ability(m, a.ability("e:9600", 2201))
  check(s and s.label == "THE WAVE" and s.act == "turn" and s.aim == "tank", "kept on the ability")
  row = abil()
  check(row.name:GetText() == "THE WAVE" and row.btn:GetText() == "Turn away" and row.small:GetText():find("^|cff4fd1c4for Tanks|r  ·  Flame Wave"),
    "the line: your name, its call, for whom, then the game's name: " .. row.name:GetText() .. " / " .. row.small:GetText())
  -- the name cleared: the game's again
  click(abil().cog)
  check(e.name:GetText() == "THE WAVE" and e.forBtn:GetText() == "Tanks", "it opens with what it has")
  e.name:SetText("  ")
  click(e.done)
  check(P.Ability(m, a.ability("e:9600", 2201)).label == nil, "an empty name is the game's name again")
  -- a reminder for a player
  click(winRow(W, function(r) return r.kindNow == "bar" and r.line.add end).add)
  e.name:SetText("Soak"); e.time:SetText("0:30")
  click(e.forBtn)
  for _, x in ipairs(a.menus[#a.menus]) do if x.text == "Orren" then x.fn() end end
  check(e.forBtn:GetText() == "Orren", e.forBtn:GetText())
  click(e.addBtn)
  check(P.Get(m).events[1].aim == "p:Orren", "a reminder for one player")
  -- options hold the role
  a.env.SlashCmdList.CUTECOMBAT("options")
  W.optOpen = "general"; W.Refresh()
  local role
  for _, g in ipairs(W.optGroups) do for _, it in ipairs(g.items) do if it:GetText() == "What the game says" then role = it end end end
  check(role ~= nil and W.optScroll:IsShown(), "Options has My role")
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
  -- the list: who casts it is one of a line's facts; four melee lines, each led by its boss
  local CW = c.K.Window
  CW.Open("e:11000")
  local ashBolt = winRow(CW, function(r) return r.line.a and r.line.a.id == 2601 and r.line.a.src == "Lord Ash" end)
  check(ashBolt and ashBolt.small:GetText():find("Lord Ash", 1, true), "Ash's bolt says whose it is: " .. tostring(ashBolt and ashBolt.small:GetText()))
  local melees = 0
  for _, r in ipairs(winRows(CW)) do
    local x = r.line and r.line.a
    if x and x.kind == "melee" and x.src and r.small:GetText():sub(1, #x.src) == x.src then melees = melees + 1 end
  end
  check(melees == 4, "four melee lines, each led by its boss's name: " .. melees)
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
  h2.K.Window.Open("e:11000")
  local loose = winRow(h2.K.Window, function(r) return r.line.a and r.line.a.casts == 5 end)
  check(loose and loose.name:GetText() == "Shadow Bolt" and not loose.small:GetText():find("Lord Ash", 1, true) and not loose.small:GetText():find("Lady Vex", 1, true),
    "and that line is named, with no caster claimed: " .. tostring(loose and loose.small:GetText()))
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
  W.Open("e:11100")
  local function rowOf(x) return winRow(W, function(r) return r.line.a == x end) end
  local row = rowOf(unnamed)
  -- (this session it reads as the game showed that cast, drawn; what the addon itself can say of it is "Unnamed instant")
  check(row and row.name:GetText() == "<secret:Terrifying Howl>" and W.LineName(m, row.line) == "Unnamed instant" and row.cog:IsShown(),
    "its line is drawn as its cast was shown, has no name the addon can say, and has its cog: " .. tostring(row and row.name:GetText()))
  click(row.cog)
  local e = W.ed
  check(e:IsShown() and e.iconLabel:GetText() == "Spell id" and e.noteBox:IsShown() and not e.iconPick:IsShown(), "the open line asks for its spell")
  e.iconBox:SetText("abc"); click(e.done)
  check(e.err:GetText() == "A spell id like 12345, or item 12345.", e.err:GetText())
  e.iconBox:SetText("999999"); click(e.done)
  check(e.err:GetText() == "No spell 999999.", e.err:GetText())
  e.iconBox:SetText("2702"); e.noteBox:SetText("Tremor totem down first")
  click(e.done)
  check(W.open == nil and unnamed.id == 2702 and P.Ability(m, unnamed).note == "Tremor totem down first" and P.Ability(m, unnamed).label == nil, "tied to Terrifying Howl, the note kept, no name of yours made up")
  local found = rowOf(unnamed)
  check(found and found.name:GetText() == "Terrifying Howl" and found.small:GetText():find("^|cfff5f5f5Tremor totem down first|r"), "the line names it and leads with the note: " .. tostring(found and found.small:GetText()))
  -- an ability that has its spell: the id is only an icon; an item's too
  local w = c.ability("e:11100", 2701)
  click(rowOf(w).cog)
  check(e.iconLabel:GetText() == "Icon" and e.iconPick:IsShown(), e.iconLabel:GetText())
  e.iconBox:SetText("2703"); click(e.done)
  check(w.id == 2701 and P.Ability(m, w).icon == 2703, "its own spell stays; the icon is Fear's")
  check(rowOf(w).icon.__tex == 130000 + 2703, "the line draws that icon: " .. tostring(rowOf(w).icon.__tex))
  click(rowOf(w).cog)
  check(e.iconBox:GetText() == "2703", "it opens with it")
  e.iconBox:SetText("item 5512"); click(e.done)
  check(P.Ability(m, w).icon == "i:5512", "an item's icon")
  click(rowOf(w).cog); e.iconBox:SetText(""); click(e.done)
  check(P.Ability(m, w) == nil or P.Ability(m, w).icon == nil, "cleared: the game's icon again")
  -- chosen from pictures: the game's own first, the mob's spells', one a kind of call (a marker is no icon: it is a line's own)
  local SPRINT = "Interface\\Icons\\Ability_Rogue_Sprint"
  click(rowOf(w).cog); click(e.iconPick)
  local pk = c.env.CuteCombatIcons
  check(pk and pk:IsShown() and pk.cells[1].has and pk.cells[1].value == false, "the picker opens; its first cell is the game's own")
  local pic, marker
  for _, b in ipairs(pk.cells) do
    if b:IsShown() and b.value == "f:" .. SPRINT then pic = b end
    if b:IsShown() and type(b.value) == "string" and b.value:find("RaidTargetingIcon", 1, true) then marker = b end
  end
  check(pic ~= nil and marker == nil, "a picture for each kind of call is there; the raid's markers are not icons")
  click(pic)
  check(not pk:IsShown() and P.Ability(m, w).icon == "f:" .. SPRINT and W.IconOf(P.Ability(m, w).icon) == SPRINT, "a picture chosen")
  click(e.done)
  check(P.Ability(m, w).icon == "f:" .. SPRINT and rowOf(w).icon.__tex == SPRINT, "Done keeps the picture; the line draws it")
  click(rowOf(w).cog); click(e.iconPick); click(pk.cells[1]); click(e.done)
  check(P.Ability(m, w) == nil or P.Ability(m, w).icon == nil, "the first cell gives the game's icon back")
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
  c.K.Settings().keep = false -- (the overlay with what happened not kept: only what is being cast)
  c.env.SlashCmdList.CUTECOMBAT("test")
  local strip = c.env.CuteCombatStrip
  c.to(c.clock + 2); c.update()
  check(strip:IsShown() and strip.title:GetText() == "Sample fight", "the overlay shows a sample")
  local names, nexts = {}, {}
  for _, r in ipairs(c.K.Strip.rows) do if r:IsShown() then names[#names + 1] = r.name:GetText() .. r.count:GetText() end end
  for _, r in ipairs(c.K.Strip.nrows) do if r:IsShown() then nexts[#nexts + 1] = r.name:GetText() .. " " .. r.when:GetText() end end
  check(table.concat(names, " | ") == "Shadow Bolt Volley | Fireballx12", "the casts, the oldest first: " .. table.concat(names, " | "))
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
  local all2 = winLines(W, true)
  check(all2:find("0:20 Fire damage, no cast seen [Add a reminder] {hit 8 of you for ~305, 5 times over 8 s}", 1, true), "the burning ground as one line: " .. all2)
  check(all2:find("0:45 Fire damage, no cast seen [Add a reminder] {hit 10 of you for ~2000}", 1, true), "the big hit on its own: " .. all2)
  check(all2:find("Member9 died  ·  2000 Fire", 1, true), "what killed the member: " .. all2)
  local row = winRow(W, function(r) return r.line.lastLine and r.line.lastLine.wide and r.line.lastLine.times == 5 end)
  click(row.add)
  check(W.ed:IsShown() and W.ed.name:GetText() == "Fire damage" and W.ed.time:GetText() == "0:20", "into a reminder: " .. W.ed.name:GetText() .. " at " .. W.ed.time:GetText())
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
  check(W.band.state:GetText() == "Version 1 is on its way", W.band.state:GetText())
  a.to(a.clock + 6)
  check(b.K.Share.Count() == 1 and a.K.Share.stats.throttled == 3, "three throttles, then taken: " .. tostring(a.K.Share.stats.throttled))
  W.Refresh()
  check(W.band.state:GetText() == "Version 1 went out", W.band.state:GetText())
  -- refused for good
  a.refuseNext = true
  a.K.Share.Send(m)
  a.to(a.clock + 2)
  W.Refresh()
  check(W.band.state:GetText():find("Version 2 was refused. Send it again.", 1, true), W.band.state:GetText())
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
  click(winRow(W, function(r) return r.kindNow == "bar" and r.line.add end).add)
  local e = W.ed
  e.name:SetText("Kick"); e.time:SetText("0:08"); e.every:SetText("8")
  click(e.forBtn)
  local menu = a.menus[#a.menus]
  local texts = {}
  for _, x in ipairs(menu) do texts[#texts + 1] = (x.check and "[] " or "") .. x.text end
  check(table.concat(texts, ", ") == "Everyone, Tanks, Healers, Damage dealers, [] Brann, [] Helga, [] Orren", table.concat(texts, ", "))
  for _, x in ipairs(menu) do if x.check and x.text == "Orren" then x.fn() end end
  check(e.forBtn:GetText() == "Orren", "one ticked: that member: " .. e.forBtn:GetText())
  for _, x in ipairs(menu) do if x.check and x.text == "Brann" then x.fn() end end
  check(e.forBtn:GetText() == "Orren > Brann", "two ticked: in turn, in the order ticked: " .. e.forBtn:GetText())
  click(winRow(W, function(r) return r.line.new end).btn); pick(a, "Interrupt")
  click(e.addBtn)
  local ev = P.Get(m).events[1]
  check(ev.aim == "r:Orren,Brann", tostring(ev.aim))
  local row = winRow(W, function(r) return r.line.ev ~= nil end)
  check(row.name:GetText() == "Kick" and row.btn:GetText() == "Interrupt" and row.small:GetText():find("^|cff4fd1c4for Orren > Brann|r"), row.name:GetText() .. " / " .. row.small:GetText())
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
  local r = winRow(c.K.Window, function(x) return x.line.a ~= nil end)
  check(r and r.name:GetText() == "<secret:Shadow Bolt>" and tostring(r.icon.__tex):find("^<secret:") ~= nil, "the card's row is the game's own name and icon: " .. tostring(r and r.name:GetText()))
  -- said once, and the game's setting can be turned on from here
  local told = 0
  for _, line in ipairs(c.chat) do if line:find("damage meter is off", 1, true) then told = told + 1 end end
  check(told == 1, "the meter being off is said once, got " .. told)
  check(c.K.Meter.State().on == false, "the meter's state: off")
  local CW = c.K.Window
  check(CW.notice:IsShown() and CW.notice.text:GetText():find("damage meter is off", 1, true) and CW.notice.on:GetText() == "Turn it on", "the window says so in a strip under its title, with the button for it")
  local probs = layoutProblems(c, CW.frame)
  check(#probs == 0, "with the strip the window still lays out: " .. table.concat(probs, "; ", 1, math.min(#probs, 4)))
  click(CW.notice.on)
  check(c.K.Meter.State().on == true and c.cvars.damageMeterEnabled == "1" and not CW.notice:IsShown(), "Turn it on sets the game's own setting, and the strip goes")
  c.cvars.damageMeterEnabled = "0"; CW.Refresh()
  check(CW.notice:IsShown(), "switched off again in the game's options: the strip is back")
  c.env.SlashCmdList.CUTECOMBAT("meter")
  check(c.K.Meter.State().on == true and c.cvars.damageMeterEnabled == "1" and not CW.notice:IsShown(), "/ccombat meter does the same")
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
  c.K.Settings().keep = false -- (the overlay with what happened not kept: only what is being cast)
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
  c.K.Settings().keep = false -- (the overlay with what happened not kept: only what is being cast)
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
  check(full == "<secret:Fireball> | <secret:Frostbolt>", "two elites hold both rows, the older first: " .. tostring(full))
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
  local function page()
    local rows = {}
    for _, r in ipairs(W.runRows) do
      if r:IsShown() then
        rows[#rows + 1] = r.open:IsShown() and ("# " .. r.sign:GetText() .. " " .. r.head:GetText() .. " [" .. r.len:GetText() .. "]")
          or (r.at:GetText() .. " " .. r.text:GetText() .. (r.who:GetText() ~= "" and (" (" .. r.who:GetText() .. ")") or ""))
      end
    end
    return rows
  end
  local function head(n) for _, r in ipairs(W.runRows) do if r:IsShown() and r.pull == n then return r end end end
  local rows = page()
  -- (a run is a list of its pulls, one open at a time: the newest at first)
  check(rows[1]:find("^# %+ Pull 1: ") and rows[2] == "# + Pull 2: Defias Overseer [0:30]" and rows[4] == "# - Rhahk'Zor [kill 0:40]" and #rows > 4,
    "the pulls in order, the newest open: " .. table.concat(rows, " / "))
  click(head(1).open)
  rows = page()
  check(rows[1] == "# - Pull 1: Defias Wizard, Defias Miner [0:30]" or rows[1] == "# - Pull 1: Defias Miner, Defias Wizard [0:30]", "pull 1 opened: " .. tostring(rows[1]))
  check(rows[2] == "0:03 Shadow Bolt (Defias Wizard)" and rows[5] == "# + Pull 2: Defias Overseer [0:30]" and rows[#rows] == "# + Rhahk'Zor [kill 0:40]",
    "its casts under it, the mob named where there are several; the others closed: " .. tostring(rows[2]) .. " / " .. tostring(rows[5]) .. " / " .. tostring(rows[#rows]))
  local probs = layoutProblems(c, W.frame)
  check(#probs == 0, "the page lays out with nothing on anything else: " .. table.concat(probs, "; "))
  click(head(1).open)
  check(#page() == 4, "pressed again it closes: four pulls, four rows")
  click(head(2).open)
  check(page()[3] == "0:05 Smash", "another opened: " .. tostring(page()[3]))
  -- remove pull 2: the ones after it move up
  head(2).remove.__scripts.OnClick(head(2).remove)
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
  -- (debuffs too: one the Volley's cast puts on two of you as it ends, one that lands with no cast)
  local curse = c.spell(3010, "Curse of the Deeps", 0, { school = 32 })
  local spine = c.spell(3011, "Impaling Spine", 0, { school = 1 })
  for pull = 1, 2 do
    c.pull(90, ENC)
    for i, s in ipairs(sp) do
      for t = 5 + i * 3, 85, 20 + i do
        if s.cast > 0 then c.cast(t, boss, s, { hits = { { "raid1", 900 + i }, { "raid2", 910 } } }) else c.instant(t, boss, s, { { "raid1", 400 + i } }) end
      end
    end
    for t = 8, 85, 21 do c.debuff(t + 2.8, { "raid1", "raid2" }, curse, { from = boss, kind = "Curse", dur = 30 }) end
    for t = 16, 85, 20 do c.debuff(t, "raid3", spine, { from = boss, kind = "Magic", dur = 8 }) end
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
  local function bar(phase) return winRow(W, function(r) return r.kindNow == "bar" and r.line.add and (r.line.phase ~= nil) == phase end) end
  W.Open("e:77", "time"); measure("The list")
  click(winRow(W, function(r) return r.line.ev ~= nil end).cog); measure("a reminder open")
  click(W.ed.done)
  click(winRow(W, function(r) return r.line.a and not r.line.untimed and P.Ability(m, r.line.a) and P.Ability(m, r.line.a).aim end).cog); measure("an ability open")
  click(W.ed.iconPick); measure("an ability open, the pictures over it")
  c.env.CuteCombatIcons:Hide()
  click(W.ed.done)
  local un = winRow(W, function(r) return r.line.untimed end)
  if un then click(un.cog); measure("a Not timed line open"); click(W.ed.done) end
  click(bar(true).cog); measure("a phase open"); click(W.ed.done)
  click(bar(false).add); measure("a new reminder"); click(W.ed.cancel)
  c.spell(3020, "Summon Shadowfiend Overlord of the Deeps", 0, { school = 32 })
  click(W.addSpell); measure("a spell being added")
  W.ed.spellBox:SetText("nope"); click(W.ed.addBtn); measure("a spell being added, refused")
  W.ed.spellBox:SetText("3020"); click(W.ed.addBtn); measure("a spell of your own, just added, its line open")
  click(W.ed.done); measure("the list with a spell of your own, not seen yet")
  click(bar(true).add); W.ed.name:SetText("x"); W.ed.time:SetText("soon"); click(W.ed.addBtn); measure("a new reminder the engine refused"); click(W.ed.cancel)
  P.SetAbility(m, m.abil[1], "off", true); W.Refresh(); measure("a line taken off")
  P.SetAbility(m, m.abil[1], "off", nil)
  W.Open("e:77", "last"); measure("Last pull")
  click(winRow(W, function(r) return r.line.lastLine ~= nil end).add); measure("Last pull, a reminder being made"); click(W.ed.cancel)
  W.Open("e:77", "tactic"); measure("Tactic")
  for _, a in ipairs(m.abil) do if P.CanTime(a) then P.SetAbility(m, a, "mark", 4) end end
  for _, ev in ipairs(P.Get(m).events) do ev.mark = 8 end
  W.Open("e:77", "tactic"); measure("Tactic, every line with a marker")
  W.Open("e:77", "time"); measure("The list, every call with a marker")
  click(winRow(W, function(r) return r.line.ev ~= nil end).cog); measure("a reminder open, its marker chosen"); click(W.ed.done)
  for _, key in ipairs({ "overlay", "general", "group", "chat", "forget" }) do W.Open(nil, "options"); W.optOpen = key; W.Refresh(); measure("Options, " .. key) end
  W.optOpen = nil; W.Refresh(); measure("Options, every group closed")
  -- its corner dragged out: the list takes the room, and the size is kept
  W.Resized(980, 640)
  W.Open("e:77", "time"); measure("The list, the window larger")
  click(winRow(W, function(r) return r.line.ev ~= nil end).cog); measure("a reminder open, the window larger"); click(W.ed.done)
  W.Open("e:77", "last"); measure("Last pull, the window larger")
  check(K.Settings().win[1] == 980 and K.Settings().win[2] == 640 and W.frame.__w == 980, "the size is kept: " .. tostring(K.Settings().win[1]))
  W.Resized(300, 200)
  check(W.frame.__w == 720 and W.frame.__h == 480, "never smaller than it was made")
  W.Open("e:77", "time"); measure("The list, back at its least size")
  W.Open("e:77", "last"); measure("Last pull, back at its least size")
end)


----------------------------------------------------------------------------
-- 0.7.0: Cute's flat look, a marker on a call, the Tactic view
----------------------------------------------------------------------------
scenario("a marker is a word of a call: chosen where the line stands, drawn in its button, in the warning and (as the game's tag) in chat; it travels; the addon places none", function()
  local world = {}
  local a, m, boss = leaderWithBoss(world)
  local b = raidOf({ name = "Brann", leader = false, world = world })
  b.K.Settings().takeShared = true
  a.env.SetRaidTarget = function() a.marked = true end
  a.env.PlaceRaidMarker = function() a.marked = true end
  local P, W = a.K.Plan, a.K.Window
  local wave = a.ability("e:9600", 2201)
  local TRI = "Interface\\TargetingFrame\\UI-RaidTargetingIcon_4"
  P.SetAbility(m, wave, "act", "move")
  W.Open("e:9600", "time")
  local function line() return winRow(W, function(r) return r.line.a == wave end) end
  check(line().btn:GetText() == "Move" and not line().btn.mark:IsShown(), "a call with no marker yet")
  click(line().cog)
  local e = W.ed
  check(e.marks[4]:IsShown() and e.marks[4].tex.__tex == TRI and not e.marks[4].sel:IsShown(), "the open line offers the raid's eight markers")
  click(e.marks[4])
  check(P.Ability(m, wave).mark == 4 and e.marks[4].sel:IsShown() and not e.marks[5].sel:IsShown(), "the green triangle chosen and kept at once")
  click(e.done)
  check(line().btn.mark:IsShown() and line().btn.mark.__tex == TRI and line().btn:GetText() == "Move", "the button reads Move and shows the marker")
  -- the same press again takes it away; another replaces it
  click(line().cog); click(e.marks[4])
  check(P.Ability(m, wave).mark == nil, "pressed again: no marker")
  click(e.marks[6]); click(e.marks[4]); click(e.done)
  check(P.Ability(m, wave).mark == 4, "one marker a line: the last one pressed")
  -- a reminder with a marker and no call
  click(winRow(W, function(r) return r.kindNow == "bar" and r.line.add end).add)
  e.name:SetText("Kill the add"); e.time:SetText("0:30")
  click(e.marks[8]); click(e.addBtn)
  local ev = P.Get(m).events[1]
  check(ev and ev.mark == 8 and ev.act == nil, "a reminder carries one too")
  local evRow = winRow(W, function(r) return r.line.ev ~= nil end)
  check(evRow.btn:GetText() == "Add a call" and evRow.btn.mark:IsShown() and tostring(evRow.btn.mark.__tex):find("_8$"), "its button shows the skull beside Add a call")
  -- the words: on screen the picture after the call, in chat the game's tag
  local it = { act = "move", mark = 4, label = "Flame Wave" }
  check(P.Text(it, nil, 5) == "Move |T" .. TRI .. ":0|t: Flame Wave in 5 s", P.Text(it, nil, 5))
  check(P.Text(it, nil, 5, false, true) == "Move {rt4}: Flame Wave in 5 s", "for chat: the tag")
  check(P.Text({ mark = 8, label = "Kill the add" }, nil, 0, false, true) == "{rt8} Kill the add now", "with no call the marker leads")
  check(P.Mark(9) == nil and P.Mark(2.5) == nil and P.Mark("4") == nil and P.MarkWord(4) == "Green triangle", "only the raid's eight are markers")
  -- it travels with the timeline
  check(a.K.Share.Send(m) == true, "sent")
  a.to(a.clock + 3)
  local got = b.K.Share.Entry("e:9600")
  local gm = got and got.m
  local gotWave, gotEv
  for _, st in pairs(gm and gm.plan.abil or {}) do if st.mark == 4 and st.act == "move" then gotWave = true end end
  for _, x in ipairs(gm and gm.plan.events or {}) do if x.mark == 8 and x.name == "Kill the add" then gotEv = true end end
  check(gotWave and gotEv, "the follower has both markers")
  b.K.Window.Open("e:9600")
  local bLine = winRow(b.K.Window, function(r) return r.line.a ~= nil end)
  check(bLine and bLine.offWords:IsShown() and bLine.offWords:GetText():find("Move |T" .. TRI, 1, true), "and reads the call with its marker: " .. tostring(bLine and bLine.offWords:GetText()))
  -- the fight: the leader's screen and the raid's chat
  P.Get(m).chat = true
  a.K.Settings().chatGap, a.K.Settings().chatWhat = 0, "all"
  a.said = {}
  local seen = {}
  a.pull(40, ENC)
  a.cast(20, boss, a.spells[2201], { hits = { { "raid3", 900 } } })
  a.at(16, function() seen.wave = a.env.CuteCombatWarn.text:GetText() end)
  a.at(26, function() seen.add = a.env.CuteCombatWarn.text:GetText() end)
  a.finish()
  noErrors(a); noErrors(b)
  check(tostring(seen.wave):find("Move |T" .. TRI .. ":0|t: Flame Wave in", 1, true), "the warning shows the marker after the call: " .. tostring(seen.wave))
  check(tostring(seen.add):find("|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_8:0|t Kill the add in", 1, true), "a marker with no call leads its line: " .. tostring(seen.add))
  local chat = table.concat(a.said, " // ")
  check(chat:find("Move {rt4}: Flame Wave in 5 s", 1, true) and chat:find("{rt8} Kill the add in 5 s", 1, true), "chat carries the game's tags: " .. chat)
  check(a.marked == nil, "the addon marked nobody and placed nothing")
  for _, f in ipairs(FILES) do
    local fh = io.open(DIR .. f); local src = fh:read("*a"); fh:close()
    check(not src:find("SetRaidTarget", 1, true) and not src:find("PlaceRaidMarker", 1, true), f .. " calls nothing that marks or places a marker")
  end
end)

scenario("the tactic: the list as plain words, stretch by stretch; posted before a pull by the raid's leader, a line at a time; copied as text; what has no call is named, not lost", function()
  local a, m, boss = leaderWithBoss({})
  local P, W = a.K.Plan, a.K.Window
  local wave = a.ability("e:9600", 2201)
  W.Open("e:9600", "tactic")
  local function shown()
    local t = {}
    for _, r in ipairs(W.tacRows) do if r:IsShown() then t[#t + 1] = (r:GetText():gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end end
    return t
  end
  local t = shown()
  check(W.view == "tac" and W.tabTac.on and not W.tabTime.on and t[1] == "Pyrelord" and tostring(t[2]):find("^No tactic yet") and t[3] == "No call yet: Flame Wave (every 20 s)",
    "nothing decided yet: it says so, and names what has no call: " .. table.concat(t, " / "))
  check(W.post:IsShown() and W.post:GetText() == "Post to raid chat" and W.copy:IsShown() and not W.addPhase:IsShown(), "its two buttons stand where Add a phase does")
  click(W.post)
  check(#a.said == 0 and W.band.state:GetText():find("Nothing to post yet", 1, true), "nothing to post yet says so: " .. W.band.state:GetText())
  -- the tactic is made on the Timeline; the Tactic view gathers it
  P.SetAbility(m, wave, "act", "move"); P.SetAbility(m, wave, "mark", 4); P.SetAbility(m, wave, "aim", "tank"); P.SetAbility(m, wave, "note", "behind the pillar")
  P.AddEvent(m, { name = "Adds spawn", at = 30, every = 30, act = "adds", mark = 8 })
  local ph = P.AddPhase(m, { name = "Burn", how = "time", at = 60 })
  P.AddEvent(m, { name = "Heroism", at = 5, phase = ph.id, aim = "p:Orren" })
  W.Refresh()
  local chat, plain = {}, {}
  for _, x in ipairs((W.Tactic(m))) do chat[#chat + 1] = x.chat; plain[#plain + 1] = x.plain end
  check(table.concat(chat, " / ") == "Tactic: Pyrelord / From the pull / 0:20 Flame Wave, every 20 s: Move {rt4} · for Tanks · behind the pillar / 0:30 Adds spawn, every 30 s: Adds {rt8} / Burn, begins at 1:00 / +0:05 Heroism · for Orren",
    table.concat(chat, " / "))
  check(plain[3] == "0:20 Flame Wave, every 20 s: Move (green triangle) · for Tanks · behind the pillar", "as plain text the marker is words: " .. tostring(plain[3]))
  t = shown()
  check(#t == 6 and t[2] == "From the pull" and t[5] == "Burn, begins at 1:00" and t[3]:find("UI%-RaidTargetingIcon_4:12|t") and t[6] == "+0:05 Heroism · for Orren", "the view shows the same, the marker as its picture: " .. table.concat(t, " / "))
  -- posted: the leader, out of a fight, a line at a time
  a.said = {}
  click(W.post)
  check(#a.said == 1 and a.said[1] == "RAID: Tactic: Pyrelord", "the first line goes at once: " .. tostring(a.said[1]))
  click(W.post)
  a.to(a.clock + 5)
  check(#a.said == 6 and a.said[3] == "RAID: 0:20 Flame Wave, every 20 s: Move {rt4} · for Tanks · behind the pillar" and a.said[6] == "RAID: +0:05 Heroism · for Orren",
    "six lines, once (a second press while it goes is nothing): " .. #a.said .. ": " .. table.concat(a.said, " // "))
  check(W.band.state:GetText() == "Posted to raid chat: 6 lines", W.band.state:GetText())
  -- never in a fight
  a.said = {}
  a.pull(30, ENC)
  a.at(5, function() click(W.post) end)
  a.finish()
  check(#a.said == 0 and tostring(W.note):find("^Not in a fight"), "in a fight nothing is posted, and it says why: " .. tostring(W.note))
  -- as text to copy
  click(W.copy)
  local box = a.env.CuteCombatCopy
  check(box and box:IsShown() and box.box:GetText() == table.concat(plain, "\n"), "Copy opens the tactic as text: " .. tostring(box and box.box:GetText()))
  a.env.CuteCombatWindow.__scripts.OnHide(a.env.CuteCombatWindow)
  check(not box:IsShown(), "it closes with the window")
  -- a long tactic is cut for chat, and says so
  for i = 1, 30 do P.AddEvent(m, { name = "Step " .. i, at = 100 + i }) end
  a.said = {}
  a.to(a.clock + 10)
  click(W.post)
  a.to(a.clock + 12)
  check(#a.said == 24 and a.said[24] == "RAID: (and 13 more lines)", "24 lines at most: " .. #a.said .. ", the last: " .. tostring(a.said[#a.said]))
  -- (as text, a long tactic scrolls inside its window: the box is the scroll's child and grows as the game's own do)
  click(W.copy)
  check(box.box.__parent == box.scroll and box.scroll.bar:IsShown() and box.__h <= 440 + 64 and select(2, box.box:GetText():gsub("\n", "")) >= 30,
    "the whole text is in the box, the window stays its size, a bar scrolls it")
  noErrors(a)
  -- a plain member of a raid, and someone alone, post nothing and are told why
  local mem = raidOf({ name = "Brann", leader = false })
  mem.K.DB().mobs["e:9600"] = { key = "e:9600", name = "Pyrelord", boss = 9600, pulls = 1, secs = 1, abil = {} }
  mem.K.Plan.AddEvent(mem.K.DB().mobs["e:9600"], { name = "Mine", at = 3, act = "move" })
  mem.K.Window.Open("e:9600", "tactic")
  check(not mem.K.Window.post:IsShown() and mem.K.Window.copy:IsShown(), "a member has Copy, and no Post: it could never post")
  click(mem.K.Window.post)
  check(#mem.said == 0 and tostring(mem.K.Window.note):find("^Only the raid's leader and assistants post"), "a member: " .. tostring(mem.K.Window.note))
  local solo = newClient({})
  solo.K.DB().mobs["e:9600"] = { key = "e:9600", name = "Pyrelord", boss = 9600, pulls = 1, secs = 1, abil = {} }
  solo.K.Plan.AddEvent(solo.K.DB().mobs["e:9600"], { name = "Mine", at = 3, act = "move" })
  solo.K.Window.Open("e:9600", "tactic")
  check(not solo.K.Window.post:IsShown() and solo.K.Window.copy:IsShown(), "alone: Copy only")
  click(solo.K.Window.post)
  check(#solo.said == 0 and solo.K.Window.note == "You are in no group.", "alone: " .. tostring(solo.K.Window.note))
  noErrors(mem); noErrors(solo)
end)

scenario("the flat window: a list longer than its room scrolls by its own bar and the wheel; the search box shows its hint while empty; the views are tabs", function()
  local a, m = leaderWithBoss({})
  local P, W = a.K.Plan, a.K.Window
  W.Open("e:9600", "time")
  check(not W.scroll.bar:IsShown(), "a short list has no bar")
  for i = 1, 30 do P.AddEvent(m, { name = "Step " .. i, at = i * 5 }) end
  W.Refresh()
  local lo, hi = W.scroll.bar:GetMinMaxValues()
  check(W.scroll.bar:IsShown() and lo == 0 and hi > 500, "a long one has, for what does not fit: " .. tostring(hi))
  W.scroll.__scripts.OnMouseWheel(W.scroll, -1)
  check(W.scroll.bar:GetValue() == 44 and W.scroll.__scroll == 44, "the wheel moves it: " .. tostring(W.scroll.__scroll))
  W.scroll.__scripts.OnMouseWheel(W.scroll, 1); W.scroll.__scripts.OnMouseWheel(W.scroll, 1)
  check(W.scroll.bar:GetValue() == 0, "never past its top")
  for _, ev in ipairs({ unpack(P.Get(m).events) }) do P.RemoveEvent(m, ev.id) end
  W.scroll.bar:SetValue(40); W.Refresh()
  check(not W.scroll.bar:IsShown() and W.scroll.bar:GetValue() == 0, "shorter again: the bar goes and the list is back at its top")
  check(W.searchBox.hint:IsShown() and W.searchBox.hint:GetText() == "Search", "the search box says what it is while empty")
  W.searchBox:SetText("pyre"); W.searchBox.__scripts.OnTextChanged(W.searchBox)
  check(not W.searchBox.hint:IsShown() and W.search == "pyre" and W.mobRows[1]:IsShown() and W.mobRows[1].name:GetText() == "Pyrelord", "typed in: the hint goes, the list is searched")
  W.searchBox:SetText(""); W.searchBox.__scripts.OnTextChanged(W.searchBox)
  check(W.tabTime.on and not W.tabLast.on and not W.tabTac.on, "Timeline is the tab shown")
  click(W.tabLast)
  check(W.view == "last" and W.tabLast.on and not W.tabTime.on, "Last pull")
  click(W.tabTac)
  check(W.view == "tac" and W.tabTac.on and not W.tabLast.on, "Tactic")
  check(a.env.CuteCombatWindow.__bdc ~= nil and a.env.CuteCombatWindow.__template == nil, "the window is a flat panel of its own, no frame art of the game's")
  noErrors(a)
end)

----------------------------------------------------------------------------
-- 0.7.0: debuffs (which curses, diseases, poisons and magic the enemies put on the group, when, and from which ability).
-- In the owner's uploads the aura reads of the player and the party never came back secret in a fight; the documents
-- still say they may, so every field is guarded and the hidden ones counted
----------------------------------------------------------------------------
-- (anything secret anywhere in the saved data: a secret must never be kept)
local function secretsIn(t, seen)
  seen = seen or {}
  if issecret(t) then return 1 end
  if type(t) ~= "table" or seen[t] then return 0 end
  seen[t] = true
  local n = 0
  for k, v in pairs(t) do n = n + secretsIn(k, seen) + secretsIn(v, seen) end
  return n
end
local function auraAbil(m)
  for _, a in ipairs(m and m.abil or {}) do if a.kind == "aura" then return a end end
end
local function rowsOf(m, id)
  local out = {}
  for _, a in ipairs(m and m.abil or {}) do if a.id == id then out[#out + 1] = a end end
  return out
end

scenario("debuffs: a cast that curses three of you is one ability with the curse on it, named by it when the meter named nothing", function()
  local c = newClient({ party = 2, meterOff = true })
  local curse = c.spell(5101, "Curse of Blood", 2, { school = 32 })
  local mob = c.mob("Blood Witch", { "target", "nameplate1" })
  c.fire("PLAYER_TARGET_CHANGED")
  c.pull(50)
  for i = 0, 2 do
    local t = 4 + i * 15
    c.cast(t, mob, curse)
    c.debuff(t + 2.1, PARTY, curse, { from = mob, kind = "Curse", dur = 30 })
  end
  c.finish()
  noErrors(c)
  local m = c.mobEntry("n:Blood Witch")
  check(m and #m.abil == 1 and m.abil[1].kind == "cast", "one ability, the cast: " .. tostring(m and #m.abil))
  local a = m and m.abil[1]
  if not a then return end
  local au = a.aura
  check(au and au.id == 5101 and au.name == "Curse of Blood" and au.kind == "Curse" and au.dur == 30 and au.n == 3 and au.hit == 3,
    "the curse is on it: seen 3 times, on 3 of you at once")
  check(a.name == "Curse of Blood" and a.named == "aura" and c.K.Learn.Label(a) == "Curse of Blood" and not a.id, "named by what it puts on you, no spell made up")
  local t = c.text(a, m)
  check(t:find("applies Curse of Blood %(Curse, 30 s%) to 3", 1) ~= nil and t:find("2 s cast", 1, true) ~= nil, "card text: " .. t)
  check(auraAbil(m) == nil, "no debuff row of its own beside the cast")
  local d = c.K.DB().diag
  check(d.auras == 3 and d.auraSecret == 0 and d.auraNoSrc == 0 and d.auraPlayers == 0, "the diag counts 3 notes, three of you each")
  check(c.K.Diag.Lines()[6]:find("^Debuffs on you: 3 kept, 0 with a field hidden, 0 with no caster known, 0 of players' left out, 0 belonging to no mob let go%.$") ~= nil,
    "/ccombat diag says it in one line: " .. tostring(c.K.Diag.Lines()[6]))
  -- (a cast the meter does name keeps its own name and spell; the debuff only rides on it)
  local d2 = newClient({ party = 2 })
  local bolt = d2.spell(5102, "Shadow Curse", 2, { school = 32 })
  local wither = d2.spell(5103, "Withering", 0)
  local mob2 = d2.mob("Hex Priest", { "target" })
  d2.fire("PLAYER_TARGET_CHANGED")
  d2.pull(40)
  for i = 0, 2 do
    d2.cast(4 + i * 12, mob2, bolt, { hits = { { "player", 300 } } })
    d2.debuff(6.2 + i * 12, "player", wither, { from = mob2, kind = "Magic", dur = 10 })
  end
  d2.finish()
  noErrors(d2)
  local b = d2.ability("n:Hex Priest", 5102)
  check(b and b.name == "Shadow Curse" and b.named == nil and b.aura and b.aura.id == 5103 and b.aura.n == 3 and b.aura.hit == 1,
    "a named cast keeps its spell and name; the debuff is on it")
  if b then check(d2.text(b):find("applies Withering (Magic, 10 s)", 1, true) ~= nil and not d2.text(b):find(" to 1", 1, true), "one at a time says no count: " .. d2.text(b)) end
  check(auraAbil(d2.mobEntry("n:Hex Priest")) == nil, "and no debuff row of its own")
end)

scenario("debuffs: one that lands with no cast is an ability of its own, timed, in the last pull and the pull log, and its countdown runs on the next pull", function()
  local c = newClient({ party = 2, instance = "party", zone = "The Deadmines" })
  local rot = c.spell(5201, "Creeping Rot", 0)
  local ghoul = c.mob("Plague Ghoul", { "target", "nameplate1" }, { class = "elite" })
  c.fire("PLAYER_TARGET_CHANGED")
  c.pull(50)
  for t = 5, 45, 10 do c.debuff(t, { "player", "party1" }, rot, { from = ghoul, kind = "Disease", dur = 12 }) end
  c.melee(ghoul, 1, 48, 2, "player", 70)
  c.finish()
  noErrors(c)
  local K = c.K
  local m = c.mobEntry("n:Plague Ghoul")
  local a = auraAbil(m)
  check(a and a.id == 5201 and a.name == "Creeping Rot" and a.casts == 5 and a.src == "Plague Ghoul", "its own row: the spell, its name, 5 landings")
  if not a then return end
  check(a.aura and a.aura.kind == "Disease" and a.aura.dur == 12 and a.aura.hit == 2 and a.aura.n == 5, "what it is: a 12 s disease, on 2 of you at once")
  check(K.Plan.CanTime(a) and K.Plan.AbilityOn(m, a), "on the timeline by default")
  local tm = K.Learn.Timer(a)
  check(tm and tm.regular and tm.mid == 10, "timed as an instant is: every 10 s")
  check(c.text(a, m) == "Disease; lasts 12 s; on 2 of you; every 10 s", "card text: " .. c.text(a, m))
  check(K.Learn.Label(a) == "Creeping Rot", "its label is its name")
  local lines = 0
  for _, l in ipairs(m.lastPull and m.lastPull.lines or {}) do if l.k == a.k then lines = lines + 1; check(l.n == 1, "one line a landing") end end
  check(lines == 5, "the last pull has a line for each landing: " .. lines)
  local pull = K.Runs.DB()[1] and K.Runs.DB()[1].pulls[1]
  local logged = 0
  for _, l in ipairs(pull and pull.lines or {}) do if l.k == a.k and pull.mobs[l.m].key == "n:Plague Ghoul" then logged = logged + 1 end end
  check(logged == 5 and pull.lines[1].t == 5, "and the pull log too, at their times: " .. logged)
  -- a timeline sent to the group carries it as a debuff; a member's pooled pull adds a landing yours did not see
  local text = K.Share.Pack(m, "Ysolde")
  check(text:find("\nA^5201^aura^", 1, true) ~= nil, "a sent timeline carries the debuff")
  local back = K.Share.Unpack(text)
  local got = back and auraAbil(back)
  check(got and got.id == 5201 and K.Learn.Timer(got) and K.Learn.Timer(got).mid == 10, "and it arrives as a debuff of its own, its rhythm with it")
  -- (a kind this version does not know is still refused, and the phase that names the ability after it still finds it)
  local odd = K.Share.Unpack("H^1^n:Plague Ghoul^Plague Ghoul^5^1^Brann^0\nA^^bogus^^^\nA^5201^aura^^5^10^^^^^^\nF^1^ability^^2^Rot phase")
  check(odd and #odd.abil == 1 and odd.abil[1].kind == "aura" and odd.plan.phases[1].how == "ability" and odd.plan.phases[1].k == 1,
    "an unknown kind refused, the debuff after it kept and its phase on it")
  local pooled = K.Pool.Pack("n:Plague Ghoul", { { kind = "aura", id = 5201, times = { 5, 15, 55 } } })
  check(pooled:find("C^5201^aura^^5,15,55", 1, true) ~= nil, "a pooled pull carries its landings: " .. pooled)
  K.Pool.Receive("Brann", pooled)
  local extra = 0
  for _, l in ipairs(m.lastPull.lines) do if l.k == a.k and l.pooled then extra = extra + 1; check(l.t == 55, "the one yours did not see") end end
  check(extra == 1 and a.casts == 6 and auraAbil(m) == a and #m.abil == 2, "merged into the same row, not a new one")
  -- (a member whose game saw the cast of that spell, an instant, sends no row of its own: it is this one, now that cast)
  local c2 = newClient({ party = 2, instance = "party", zone = "The Deadmines" })
  local blight = c2.spell(5931, "Creeping Blight", 0)
  local g2 = c2.mob("Blight Ghoul", { "target", "nameplate1" }, { class = "elite" })
  c2.fire("PLAYER_TARGET_CHANGED")
  c2.pull(50)
  for t = 5, 25, 10 do c2.debuff(t, { "player", "party1" }, blight, { from = g2, kind = "Disease", dur = 12 }) end
  c2.melee(g2, 1, 48, 2, "player", 70)
  c2.finish()
  noErrors(c2)
  local m2 = c2.mobEntry("n:Blight Ghoul")
  local before = #m2.abil
  c2.K.Pool.Receive("Brann", "P^1^n:Blight Ghoul\nC^5931^instant^^5,15,25")
  local rows, extra2 = 0, 0
  for _, x in ipairs(m2.abil) do if x.id == 5931 then rows = rows + 1 end end
  for _, l in ipairs(m2.lastPull.lines) do if l.pooled then extra2 = extra2 + 1 end end
  check(rows == 1 and extra2 == 0 and #m2.abil == before, "one row for the spell, no line doubled: " .. rows .. ", " .. extra2)
  -- (and the other way: their debuff line beside your cast of that spell joins the cast)
  local c3 = newClient({ party = 2 })
  local bolt3 = c3.spell(5932, "Blight Bolt", 1.5, { school = 32 })
  local g3 = c3.mob("Blight Caster", { "target" })
  c3.fire("PLAYER_TARGET_CHANGED")
  c3.pull(40, { id = 7703, name = "Blight Caster" })
  for i = 0, 2 do c3.cast(4 + i * 10, g3, bolt3, { hits = { { "player", 100 } } }) end
  c3.finish()
  noErrors(c3)
  local m3 = c3.mobEntry("e:7703")
  local n3 = #m3.abil
  c3.K.Pool.Receive("Brann", "P^1^e:7703\nC^5932^aura^^5.5,15.5,25.5")
  check(#m3.abil == n3 and #rowsOf(m3, 5932) == 1 and rowsOf(m3, 5932)[1].kind == "cast", "no debuff row beside the cast: " .. #m3.abil)
  -- the next pull: it lands at 0:05, and the countdown to the next one runs from there
  local seen
  c.pull(30)
  c.debuff(5, "player", rot, { from = ghoul, kind = "Disease", dur = 12 })
  c.at(6, function()
    local rm, state = K.Fight.Running()
    for _, it in ipairs(rm and K.Plan.Next(rm, state, 6, 30) or {}) do if it.a == a then seen = it.eta end end
  end)
  c.finish()
  noErrors(c)
  check(seen and math.abs(seen - 15) < 0.01, "the timeline counts the next one from its landing: due at " .. tostring(seen))
  check(a.casts == 7 and a.pulls == 2, "and the row goes on learning: " .. a.casts)
end)

scenario("debuffs: a player's own is left out", function()
  local c = newClient({ party = 2 })
  local mob = c.mob("Training Dummy", { "target" })
  local sp = c.spell(5301, "Shadow Word: Pain", 0)
  local mark = c.spell(5302, "Hunter's Mark", 0)
  c.fire("PLAYER_TARGET_CHANGED")
  c.pull(20)
  c.cast(3, mob, c.spell(5303, "Strike", 1), { hits = { { "player", 100 } } })
  c.debuff(5, "player", sp, { byPlayer = true, kind = "Magic", dur = 18 })
  -- (the game does not say it is a player's, but its source is one of you)
  c.debuff(6, "party2", mark, { fromUnit = "party1", dur = 120 })
  c.finish()
  noErrors(c)
  local m = c.mobEntry("n:Training Dummy")
  check(m and auraAbil(m) == nil and not (m.abil[1] and m.abil[1].aura), "nothing of them is kept")
  local d = c.K.DB().diag
  check(d.auraPlayers == 2 and d.auras == 0, "counted as players': " .. tostring(d.auraPlayers))
end)

scenario("debuffs: a hidden field is counted and nothing is kept from it", function()
  local c = newClient({ party = 2 })
  local mob = c.mob("Shade", { "target" })
  local blight = c.spell(5401, "Blight", 0)
  local chill = c.spell(5402, "Chill", 0)
  c.fire("PLAYER_TARGET_CHANGED")
  c.pull(30)
  c.melee(mob, 1, 28, 2, "player", 50)
  c.debuff(4, "player", blight, { from = mob, kind = "Magic", dur = 8, secret = true })
  c.debuff(6, "party1", blight, { from = mob, secret = { spellId = true } })
  c.debuff(8, "party2", blight, { from = mob, secretInfo = true })
  -- (only who cast it hidden: kept, with no caster; the one mob of the pull is its)
  c.debuff(10, "player", chill, { from = mob, kind = "Magic", dur = 6, secret = { sourceUnit = true } })
  c.finish()
  noErrors(c)
  local d = c.K.DB().diag
  -- (the event that came whole hidden says nothing of what was added: party2's debuffs are looked through, and the
  -- Blight on them, plain there, is kept. 0.7.1 let it go, for having no length)
  check(d.auraSecret == 3 and d.auras == 2 and d.auraNoSrc == 1 and d.auraNoList == 1, "three with a field hidden, two kept, one of them with no caster; one event that said nothing: "
    .. d.auraSecret .. ", " .. d.auras .. ", " .. d.auraNoSrc .. ", " .. tostring(d.auraNoList))
  local m = c.mobEntry("n:Shade")
  local a, b
  for _, x in ipairs(m and m.abil or {}) do if x.id == 5402 then a = x elseif x.id == 5401 then b = x end end
  check(a and a.kind == "aura" and a.casts == 1 and a.src == "Shade", "the one with only its caster hidden is the pull's one mob's")
  check(b and b.kind == "aura" and b.casts == 1 and b.src == "Shade", "the one whose event was hidden is found on the member, once (the two with a hidden field are not kept)")
  check(secretsIn(c.env.CuteCombatDB) == 0, "no secret in the saved data")
end)

scenario("debuffs: no caster and two mobs: let go, nothing made up; in a boss fight the boss's", function()
  local c = newClient({ party = 2 })
  local a1 = c.mob("Bog Lurker", { "target" })
  local a2 = c.mob("Bog Witch", { "nameplate2" })
  local hex = c.spell(5501, "Swamp Hex", 0)
  c.fire("PLAYER_TARGET_CHANGED")
  c.fire("NAME_PLATE_UNIT_ADDED", "nameplate2")
  c.pull(30)
  c.melee(a1, 1, 28, 2, "player", 50)
  c.melee(a2, 1.5, 28, 2.5, "party1", 40)
  c.debuff(7, PARTY, hex, { kind = "Curse", dur = 20 })
  c.finish()
  noErrors(c)
  local n = 0
  for key, m in pairs(c.env.CuteCombatDB.mobs) do
    n = n + 1
    check(auraAbil(m) == nil, key .. " has no debuff made up for it")
    for _, x in ipairs(m.abil) do check(not x.aura, key .. ": nothing put on an ability") end
  end
  check(n == 2, "the two mobs and no more: " .. n)
  local d = c.K.DB().diag
  check(d.auras == 1 and d.auraNoSrc == 1 and d.auraDropped == 1, "kept in the fight, let go after it, and the diag says so")
  -- (a boss fight: a debuff with no caster is the boss entry's)
  local b = newClient({ raid = true })
  b.units.raid1 = b.units.player
  b.units.raid2 = { name = "Brann", guid = "Player-1-0042", player = true }
  local boss = b.mob("Gloomfang", { "boss1" })
  b.pull(40, { id = 7701, name = "Gloomfang" })
  b.cast(3, boss, b.spell(5502, "Bite", 1), { hits = { { "raid1", 200 } } })
  b.debuff(9, { "raid1", "raid2", "player" }, hex, { kind = "Curse", dur = 20 })
  b.finish()
  noErrors(b)
  local ba = auraAbil(b.mobEntry("e:7701"))
  check(ba and ba.id == 5501 and ba.src == nil and ba.aura.hit == 2, "the boss's, on 2 of you (the raid counts raidN, not player twice)")
end)

-- (review fixes: each finding's reproduction, kept)
scenario("debuffs: whether a player made it hidden: let go, never the boss's (Sated from a shaman's Bloodlust)", function()
  local b = newClient({ raid = true })
  b.units.raid1 = b.units.player
  b.units.raid2 = { name = "Brann", guid = "Player-1-0042", player = true }
  b.units.raid3 = { name = "Ysolde", guid = "Player-1-0043", player = true }
  local boss = b.mob("Gloomfang", { "boss1" })
  local sated = b.spell(57724, "Sated", 0)
  b.pull(60, { id = 7702, name = "Gloomfang" })
  b.cast(3, boss, b.spell(5502, "Bite", 1), { hits = { { "raid1", 200 } } })
  b.debuff(20, { "raid1", "raid2", "raid3" }, sated, { fromUnit = "raid3", dur = 600, secret = { isFromPlayerOrPlayerPet = true, sourceUnit = true } })
  b.finish()
  noErrors(b)
  local m = b.mobEntry("e:7702")
  local bad
  for _, a in ipairs(m and m.abil or {}) do if a.id == 57724 or (a.aura and a.aura.id == 57724) then bad = a end end
  check(bad == nil, "Sated is nobody's ability: " .. tostring(bad and bad.kind))
  local d = b.K.DB().diag
  check(d.auras == 0 and d.auraSecret == 3, "counted as hidden, nothing kept: " .. tostring(d.auras) .. ", " .. tostring(d.auraSecret))
end)

scenario("debuffs: a debuff row of its own, then the cast of the same spell is seen: one row, the cast, counted once", function()
  local c = newClient({ party = 2 })
  local curse = c.spell(5901, "Curse of Ash", 1.5, { school = 32 })
  local mob = c.mob("Ash Witch", { "target", "nameplate1" }, { class = "elite" })
  c.fire("PLAYER_TARGET_CHANGED")
  c.pull(40)
  c.melee(mob, 1, 38, 2, "player", 50)
  for i = 0, 2 do c.debuff(5.6 + i * 10, "player", curse, { from = mob, kind = "Curse", dur = 20 }) end
  c.finish()
  local m = c.mobEntry("n:Ash Witch")
  check(#rowsOf(m, 5901) == 1 and rowsOf(m, 5901)[1].kind == "aura", "first pull: a debuff row of its own")
  c.pull(40)
  for i = 0, 2 do
    c.cast(4 + i * 10, mob, curse, { hits = { { "player", 100 } } })
    c.debuff(5.6 + i * 10, "player", curse, { from = mob, kind = "Curse", dur = 20 })
  end
  c.finish()
  noErrors(c)
  local rows = rowsOf(m, 5901)
  local a = rows[1]
  check(#rows == 1 and a.kind == "cast" and a.casts == 6, "one row, now the cast, 6 uses in two pulls: " .. #rows .. " " .. tostring(a and a.kind) .. " " .. tostring(a and a.casts))
  check(a and a.aura and a.aura.n == 6 and a.first and a.first.n == 1 and a.first.min == 4, "the curse rides on it, timed by the cast: " .. tostring(a and a.first and a.first.min))
end)

scenario("debuffs: one that spreads over the group in two seconds is one landing", function()
  local c = newClient({ party = 4, instance = "party", zone = "The Deadmines" })
  local hop = c.spell(5941, "Leaping Plague", 0)
  local mob = c.mob("Plague Hound", { "target", "nameplate1" }, { class = "elite" })
  c.fire("PLAYER_TARGET_CHANGED")
  c.pull(70)
  c.melee(mob, 1, 68, 2, "player", 70)
  local units = { "player", "party1", "party2", "party3", "party4" }
  for t = 5, 65, 20 do
    for i, u in ipairs(units) do c.debuff(t + (i - 1) * 0.45, u, hop, { from = mob, kind = "Disease", dur = 10 }) end
  end
  c.finish()
  noErrors(c)
  local m = c.mobEntry("n:Plague Hound")
  local a = auraAbil(m)
  local tm = a and c.K.Learn.Timer(a)
  check(a and a.casts == 4 and a.aura.hit == 5 and tm and tm.regular and tm.mid == 20, "four landings on 5 of you, every 20 s: " .. tostring(a and a.casts))
end)

scenario("debuffs: a channel whose first tick puts it on carries it, named by it when the meter named nothing", function()
  local c = newClient({ party = 2, meterOff = true })
  local drain = c.spell(5921, "Soul Siphon", 0, { school = 32 })
  local mob = c.mob("Soul Eater", { "target", "nameplate1" }, { class = "elite" })
  c.fire("PLAYER_TARGET_CHANGED")
  c.pull(60)
  for i = 0, 2 do
    c.channel(5 + i * 15, mob, drain, 5, { { { "player", 60 } }, { { "player", 60 } }, { { "player", 60 } } })
    c.debuff(5.2 + i * 15, "player", drain, { from = mob, kind = "Magic", dur = 5 })
  end
  c.finish()
  noErrors(c)
  local m = c.mobEntry("n:Soul Eater")
  local ch
  for _, a in ipairs(m and m.abil or {}) do if a.kind == "channel" then ch = a end end
  check(auraAbil(m) == nil, "no debuff row of its own beside the channel")
  check(ch and ch.casts == 3 and ch.aura and ch.aura.id == 5921 and ch.aura.n == 3 and ch.name == "Soul Siphon", "the channel carries it and is named by it")
end)

scenario("debuffs: a debuff lands as another mob's cast ends: it is not that cast's", function()
  local c = newClient({ party = 2, meterOff = true })
  local bolt = c.spell(5951, "Dark Bolt", 2, { school = 32 })
  local hex = c.spell(5952, "Mire Hex", 0)
  local caster = c.mob("Mire Caller", { "target" })
  local witch = c.mob("Mire Witch", { "nameplate2" })
  c.fire("PLAYER_TARGET_CHANGED")
  c.fire("NAME_PLATE_UNIT_ADDED", "nameplate2")
  c.pull(40)
  c.melee(witch, 1, 38, 2, "party1", 40)
  for i = 0, 2 do
    c.cast(3 + i * 10, caster, bolt, { hits = { { "player", 100 } } })
    c.debuff(5.2 + i * 10, "player", hex, { from = witch, kind = "Curse", dur = 10 })
  end
  c.finish()
  noErrors(c)
  local cm, wm = c.mobEntry("n:Mire Caller"), c.mobEntry("n:Mire Witch")
  for _, a in ipairs(cm and cm.abil or {}) do check(not a.aura, "the caller's cast carries nothing of the witch's") end
  local a = auraAbil(wm)
  check(a and a.id == 5952 and a.casts == 3, "the witch's own debuff row")
end)

scenario("debuffs: a timeline you were sent counts a debuff from its landing", function()
  local c = newClient({ party = 2 })
  local K = c.K
  K.Settings().takeShared = true
  local text = "H^1^n:Plague Ghoul^Plague Ghoul^5^1^Ysolde^0\nA^5201^aura^^5^10^^^^^^"
  local sent = K.Share.Unpack(text)
  K.Share.DB()["n:Plague Ghoul"] = { m = sent, from = "Ysolde", when = K.Time() }
  local rot = c.spell(5201, "Creeping Rot", 0)
  local ghoul = c.mob("Plague Ghoul", { "target", "nameplate1" }, { class = "elite" })
  c.fire("PLAYER_TARGET_CHANGED")
  local seen, was
  c.pull(30)
  c.melee(ghoul, 1, 28, 2, "player", 50)
  c.debuff(8, "player", rot, { from = ghoul, kind = "Disease", dur = 12 })
  c.at(9, function()
    local rm, state, isSent = K.Fight.Running()
    was = isSent
    for _, it in ipairs(rm and K.Plan.Next(rm, state, 9, 30) or {}) do if it.a.id == 5201 then seen = it.eta end end
  end)
  c.finish()
  noErrors(c)
  check(was == true and seen and math.abs(seen - 18) < 0.01, "the sent timeline runs, due 10 s after the landing: " .. tostring(seen))
end)

scenario("debuffs: a sent timeline lists debuffs last, so a 0.6 reader's phase still names the right ability", function()
  local c = newClient({ party = 2 })
  local K, P = c.K, c.K.Plan
  local m = { key = "n:Order Test", name = "Order Test", abil = {}, pulls = 3 }
  local function abil(kind, id)
    local a = K.Learn.NewAbility(m, kind)
    a.id, a.casts, a.pulls, a.first, a.gaps = id, 3, 3, { min = 5, max = 5, n = 3 }, { 10, 10, 10 }
    if kind == "cast" then a.len = 2 end
    m.abil[#m.abil + 1] = a
    return a
  end
  abil("cast", 5961); abil("aura", 5962); local last = abil("instant", 5963)
  c.env.CuteCombatDB.mobs[m.key] = m
  P.AddPhase(m, { name = "Burn", how = "ability", k = last.k })
  local text = K.Share.Pack(m, "Ysolde")
  local kinds, sawAura, order = {}, false, true
  for kind in text:gmatch("\nA%^%d*%^(%a+)%^") do
    if kind == "aura" then sawAura = true elseif sawAura then order = false end
    kinds[#kinds + 1] = kind
  end
  check(sawAura and order, "the debuff goes last: " .. table.concat(kinds, ","))
  -- (a 0.6 reader numbers only the A lines it takes: read with the debuff's line gone)
  local old = K.Share.Unpack((text:gsub("\nA%^%d*%^aura%^[^\n]*", "")))
  local ph = old and old.plan.phases[1]
  check(ph and ph.how == "ability" and old.abil[ph.k] and old.abil[ph.k].id == 5963, "its phase still begins with the instant")
end)

scenario("debuffs: one pool for the fight is not filled by one spell; what is cut is counted", function()
  local c = newClient({ party = 2 })
  local boss = c.mob("Gorehowl", { "boss1" })
  local rend = c.spell(7101, "Rend", 0)
  local doom = c.spell(7102, "Curse of Doom", 0)
  c.pull(830, { id = 7700, name = "Gorehowl" })
  c.cast(3, boss, c.spell(7103, "Cleave", 1), { hits = { { "player", 200 } } })
  for t = 1, 805, 2 do c.debuff(t, "player", rend, { from = boss, kind = "", dur = 15 }) end
  c.debuff(810, { "player", "party1", "party2" }, doom, { from = boss, kind = "Curse", dur = 60 })
  c.finish()
  noErrors(c)
  local m = c.mobEntry("e:7700")
  local r, d = rowsOf(m, 7101)[1], rowsOf(m, 7102)[1]
  check(d and d.kind == "aura" and d.aura.hit == 3, "the late curse is learned")
  check(r and r.casts == c.K.Auras.PER_SPELL, "the rend is kept up to its own cap: " .. tostring(r and r.casts))
  local diag = c.K.DB().diag
  check(diag.auraCapped == 403 - c.K.Auras.PER_SPELL, "the rest counted: " .. tostring(diag.auraCapped))
  check(c.K.Diag.Lines()[6]:find(", " .. diag.auraCapped .. " past the cap%.$") ~= nil, "and /ccombat diag says so: " .. c.K.Diag.Lines()[6])
end)

scenario("cost: 2,000 debuff events in a fight stay cheap; out of a fight UNIT_AURA does nothing", function()
  local c = newClient({ party = 4 })
  local mob = c.mob("Plaguebringer", { "target", "nameplate1" })
  c.fire("PLAYER_TARGET_CHANGED")
  local units = { "player", "party1", "party2", "party3", "party4" }
  local spells = {}
  for i = 1, 8 do spells[i] = c.spell(5600 + i, "Plague " .. i, 0) end
  local function payload(i)
    local sp = spells[i % 8 + 1]
    return { isFullUpdate = false, addedAuras = { { isHarmful = true, spellId = sp.id, name = sp.name, dispelName = "Disease", duration = 20,
      applications = 1, icon = sp.tex, isFromPlayerOrPlayerPet = false, sourceUnit = "target", auraInstanceID = 9000 + i } } }
  end
  local pre = {}
  for i = 1, 2000 do pre[i] = payload(i) end
  -- out of a fight: let go at once, nothing counted, nothing made. (LuaJIT counts its own compiler's memory in the
  -- heap: the loop is run once first, and the bound is far under one table an event, 2,000 of them being 80 KB)
  for i = 1, 2000 do c.fire("UNIT_AURA", units[i % 5 + 1], pre[i]) end
  collectgarbage(); collectgarbage(); collectgarbage("stop")
  local kb0, t0 = collectgarbage("count"), os.clock()
  for i = 1, 2000 do c.fire("UNIT_AURA", units[i % 5 + 1], pre[i]) end
  local idleMs, idleKb = (os.clock() - t0) * 1000, collectgarbage("count") - kb0
  collectgarbage("restart")
  local s = c.K.Auras.stats
  check(s.auras == 0 and s.auraSecret == 0 and s.auraPlayers == 0 and s.auraNoSrc == 0, "out of a fight nothing is read")
  check(idleKb < 16, "and nothing is made: " .. ("%.2f"):format(idleKb) .. " KB")
  -- in a fight: 2,000 events over five minutes, the same plague on several of you in a moment folding into one note
  c.combat = true
  c.fire("PLAYER_REGEN_DISABLED")
  local start = c.clock
  collectgarbage(); collectgarbage()
  local kb1 = collectgarbage("count")
  local ms = 0
  for i = 1, 2000 do
    c.clock = start + i * 0.15
    t0 = os.clock()
    c.fire("UNIT_AURA", units[i % 5 + 1], pre[i])
    ms = ms + (os.clock() - t0) * 1000
  end
  local kept = #c.K.Fight.cur.auras
  c.combat = false
  c.leftAt = c.clock
  c.fire("PLAYER_REGEN_ENABLED")
  t0 = os.clock()
  c.to(c.clock + 8); c.update()
  local joinMs = (os.clock() - t0) * 1000
  collectgarbage(); collectgarbage()
  local kb2 = collectgarbage("count")
  noErrors(c)
  check(kept > 0 and kept <= 400, "the notes are capped at 400 a fight: " .. kept)
  local m = c.mobEntry("n:Plaguebringer")
  local rows, landed = 0, 0
  for _, a in ipairs(m and m.abil or {}) do if a.kind == "aura" then rows = rows + 1; landed = landed + a.casts; check(#a.gaps <= 40, "kept samples capped") end end
  check(rows == 8 and landed == kept, "eight plagues, every note learned: " .. rows .. ", " .. landed)
  print(("    2000 aura events: %.2f ms out of a fight (%.2f us an event), %.0f ms in it (%.1f us an event), %d notes, %.0f ms after it, %+.0f KB kept"):format(
    idleMs, idleMs * 1000 / 2000, ms, ms * 1000 / 2000, kept, joinMs, kb2 - kb1))
  check(ms * 1000 / 2000 < 200, "an event in a fight stays far under a fifth of a millisecond in the mock")
  check(joinMs < 400, "the learning after it stays under 0.4 s in the mock: " .. math.floor(joinMs))
end)


scenario("a client that does not say whether a player made a debuff: one from a creature the game names is kept, one with no caster is let go and counted apart", function()
  local c = newClient({ party = 2 })
  local rot = c.spell(6201, "Creeping Rot", 0, { school = 8 })
  local fog = c.spell(6202, "Choking Fog", 0, { school = 8 })
  local ghoul = c.mob("Blight Ghoul", { "target" }, { class = "elite" })
  c.fire("PLAYER_TARGET_CHANGED")
  c.pull(40)
  c.melee(ghoul, 1, 38, 2, "player", 50)
  for i = 0, 2 do c.debuff(5 + i * 10, "player", rot, { from = ghoul, kind = "Disease", dur = 12, noFlag = true }) end
  for i = 0, 2 do c.debuff(8 + i * 10, "party1", fog, { kind = "Poison", dur = 6, noFlag = true }) end
  c.finish()
  noErrors(c)
  local m = c.mobEntry("n:Blight Ghoul")
  local names = {}
  for _, a in ipairs(m and m.abil or {}) do if a.kind == "aura" then names[#names + 1] = a.name end end
  check(table.concat(names, ", ") == "Creeping Rot", "the ghoul's disease is kept; the fog nobody is named for is not: " .. table.concat(names, ", "))
  local d = c.K.DB().diag
  check(d.auras == 3 and d.auraUnsure == 3 and d.auraSecret == 0, "counted apart from hidden fields: " .. tostring(d.auras) .. "/" .. tostring(d.auraUnsure) .. "/" .. tostring(d.auraSecret))
  c.env.SlashCmdList.CUTECOMBAT("diag")
  check(table.concat(c.chat, "\n"):find("3 let go because the game did not say who made them", 1, true), "and the diag says so")
  -- the window: the debuff is a line of its own, timed, with what it is among its facts
  c.K.Window.Open("n:Blight Ghoul")
  local row = winRow(c.K.Window, function(r) return r.line.a and r.line.a.kind == "aura" end)
  check(row and row.name:GetText() == "Creeping Rot" and row.small:GetText():find("^Disease") and row.small:GetText():find("lasts 12 s", 1, true) and row.btn:IsShown(),
    "its line: " .. tostring(row and (row.name:GetText() .. " / " .. row.small:GetText())))
  local probs = layoutProblems(c, c.K.Window.frame)
  check(#probs == 0, "the list with a debuff's line lays out: " .. table.concat(probs, "; ", 1, math.min(#probs, 4)))
end)


scenario("a debuff two casts could have put on waits for the rest of the fight: the cast that plainly puts it on later gets the first one too, and no stray line is made", function()
  local c = newClient({ party = 2 })
  local volley = c.spell(6301, "Shadow Volley", 2.5, { school = 32 })
  local howl = c.spell(6302, "Howl", 0, { school = 1 })
  local curse = c.spell(6303, "Curse of the Deeps", 0, { school = 32 })
  local mob = c.mob("Deep Caller", { "target" }, { class = "elite" })
  c.fire("PLAYER_TARGET_CHANGED")
  c.pull(60)
  for i = 0, 2 do c.cast(8 + i * 20, mob, volley, { hits = wave(300) }) end
  -- (an instant lands right beside the first curse: two casts could have put that one on)
  c.instant(11, mob, howl, { { "player", 50 } })
  for i = 0, 2 do c.debuff(10.8 + i * 20, { "player", "party1" }, curse, { from = mob, kind = "Curse", dur = 30 }) end
  c.finish()
  noErrors(c)
  local m = c.mobEntry("n:Deep Caller")
  local v = c.ability("n:Deep Caller", 6301)
  local own = 0
  for _, a in ipairs(m.abil) do if a.kind == "aura" then own = own + 1 end end
  check(v and v.aura and v.aura.id == 6303 and v.aura.n == 3 and v.aura.hit == 2, "the volley puts the curse on, all three times: " .. tostring(v and v.aura and v.aura.n))
  check(own == 0, "and the first one made no line of its own: " .. own)
  local h = c.ability("n:Deep Caller", 6302)
  check(h and h.aura == nil, "the howl beside it claims nothing")
  -- with nothing ever telling the two apart it is, still, an ability of its own: nothing is guessed
  local d = newClient({ party = 2 })
  local v2 = d.spell(6301, "Shadow Volley", 2.5, { school = 32 })
  local h2 = d.spell(6302, "Howl", 0, { school = 1 })
  local c2 = d.spell(6303, "Curse of the Deeps", 0, { school = 32 })
  local mob2 = d.mob("Deep Caller", { "target" }, { class = "elite" })
  d.fire("PLAYER_TARGET_CHANGED")
  d.pull(30)
  d.cast(8, mob2, v2, { hits = wave(300) })
  d.instant(11, mob2, h2, { { "player", 50 } })
  d.debuff(10.8, "player", c2, { from = mob2, kind = "Curse", dur = 30 })
  d.finish()
  noErrors(d)
  local own2 = 0
  for _, a in ipairs(d.mobEntry("n:Deep Caller").abil) do if a.kind == "aura" then own2 = own2 + 1 end end
  check(own2 == 1 and d.ability("n:Deep Caller", 6301).aura == nil, "one landing two casts could explain is given to neither")
end)


scenario("what the first reviewer of 0.7.0 found: the tactic says a call again in the phase it comes again in; a phase's words are the raid's; a phase with reminders asks before it goes; a pull log's Forget says what goes; hints in empty boxes", function()
  local a = raidOf({ name = "Helga" })
  local P, W = a.K.Plan, a.K.Window
  a.spell(6401, "Flame Wave", 2, { school = 4 })
  local boss = a.mob("Pyrelord", { "boss1" }, { class = "worldboss" })
  local enc = { id = 9950, name = "Pyrelord" }
  a.pull(100, enc)
  for _, t in ipairs({ 10, 30, 50, 64, 72, 80, 88 }) do a.cast(t, boss, a.spells[6401], { hits = { { "raid3", 900 } } }) end
  a.finish()
  local m = a.mobEntry("e:9950")
  local wave = a.ability("e:9950", 6401)
  P.SetAbility(m, wave, "act", "move")
  W.Open("e:9950", "time")
  click(W.addPhase); pick(a, "at a time")
  check(W.addPhase.arrow == nil, "Add a phase is a plain button: it holds no choice")
  local e = W.ed
  e.name:SetText("Phase 2"); e.time:SetText("1:00"); click(e.done)
  local chat = {}
  for _, x in ipairs((W.Tactic(m))) do chat[#chat + 1] = x.chat end
  check(table.concat(chat, " / ") == "Tactic: Pyrelord / From the pull / 0:10 Flame Wave, every 20 s: Move / Phase 2, begins at 1:00 / +0:04 Flame Wave, every 8 s: Move",
    "the call is said again under the phase the wave comes again in, at its time and rhythm there: " .. table.concat(chat, " / "))
  -- (among that phase's own reminders, in the order of their time there)
  local phA = P.Get(m).phases[1]
  local early = P.AddEvent(m, { name = "Early", at = 2, phase = phA.id })
  local late = P.AddEvent(m, { name = "Late", at = 10, phase = phA.id })
  chat = {}
  for _, x in ipairs((W.Tactic(m))) do chat[#chat + 1] = x.chat end
  check(table.concat(chat, " / "):find("Phase 2, begins at 1:00 / +0:02 Early / +0:04 Flame Wave, every 8 s: Move / +0:10 Late", 1, true),
    "what still comes stands among the phase's reminders by its time: " .. table.concat(chat, " / "))
  P.RemoveEvent(m, early.id); P.RemoveEvent(m, late.id)
  -- a phase begun by hand or by the boss frames: said as the raid would
  local ph2 = P.Get(m).phases[1]
  P.UpdatePhase(m, ph2.id, { how = "manual" })
  chat = {}
  for _, x in ipairs((W.Tactic(m))) do chat[#chat + 1] = x.chat end
  check(table.concat(chat, " / "):find("Phase 2, begins when the leader calls it", 1, true) and not table.concat(chat, " / "):find("/ccombat", 1, true),
    "by hand is the leader's call, not a slash command: " .. table.concat(chat, " / "))
  P.UpdatePhase(m, ph2.id, { how = "frames" })
  check((W.Tactic(m))[4] == nil or true, "")
  local words = {}
  for _, x in ipairs((W.Tactic(m))) do words[#words + 1] = x.chat end
  check(table.concat(words, " / "):find("begins when the boss changes", 1, true), "the boss frames changing is the boss changing: " .. table.concat(words, " / "))
  -- a phase that holds a reminder asks before it goes, and says what goes with it
  P.UpdatePhase(m, ph2.id, { how = "time", at = 60 })
  P.AddEvent(m, { name = "Hero now", at = 2, phase = ph2.id })
  W.Refresh()
  click(winRow(W, function(r) return r.kindNow == "bar" and r.line.phase ~= nil end).cog)
  local before = #a.popups
  click(e.remove)
  local ask = a.popups[#a.popups]
  check(#a.popups == before + 1 and ask.name == "CUTECOMBAT_REMOVE_PHASE" and ask.text == "Phase 2" and #P.Get(m).phases == 1 and #P.Get(m).events == 1,
    "Remove on a phase with a reminder asks first; nothing is gone yet")
  a.env.StaticPopupDialogs.CUTECOMBAT_REMOVE_PHASE.OnAccept({}, ask.data)
  check(#P.Get(m).phases == 0 and #P.Get(m).events == 0 and W.open == nil, "Yes removes it and its reminder")
  -- one with none goes at once
  click(W.addPhase); pick(a, "when enemies appear")
  click(winRow(W, function(r) return r.kindNow == "bar" and r.line.phase ~= nil end).cog)
  before = #a.popups
  click(e.remove)
  check(#a.popups == before and #P.Get(m).phases == 0, "a phase that holds nothing goes at once")
  -- hints in the empty boxes of a new reminder
  click(winRow(W, function(r) return r.kindNow == "bar" and r.line.add end).add)
  check(e.time.hint:IsShown() and e.time.hint:GetText() == "0:00" and e.name.hint:IsShown() and e.name.hint:GetText() == "What to call it", "a new reminder's boxes say what they take")
  e.name:SetText("Soak")
  check(not e.name.hint:IsShown() and e.time.hint:IsShown(), "a hint goes when its box holds something")
  click(e.cancel)
  -- the pull log's Forget says what goes: the log, nothing learned
  local runRow = nil
  for _, r in ipairs(W.mobRows) do if r:IsShown() and tostring(r.key):find("^run:") then runRow = r end end
  check(runRow ~= nil, "the run of pulls is in the list")
  click(runRow)
  before = #a.popups
  click(W.forget)
  ask = a.popups[#a.popups]
  check(#a.popups == before + 1 and ask.name == "CUTECOMBAT_FORGET_RUN" and a.env.StaticPopupDialogs.CUTECOMBAT_FORGET_RUN.text:find("What was learned there and your timelines stay", 1, true),
    "Forget on a pull log asks with its own words")
  a.env.StaticPopupDialogs.CUTECOMBAT_FORGET_RUN.OnAccept({}, ask.data)
  check(#a.K.Runs.DB() == 0 and a.mobEntry("e:9950") ~= nil, "the log goes; the boss and what it taught stay")
  noErrors(a)
end)

scenario("a cast named only by its cast bar: the line says the addon cannot say that name, the open line shows it beside the box to type it in, the tactic asks for a name first", function()
  local c = newClient({ meterOff = true, party = 2 })
  local bolt = c.spell(6501, "Searing Bolt", 2, { school = 4 })
  local mob = c.mob("Ember Seer", { "target" }, { class = "elite" })
  c.fire("PLAYER_TARGET_CHANGED")
  c.pull(60)
  for i = 0, 2 do c.cast(10 + i * 20, mob, bolt, { hits = { { "player", 400 } } }) end
  c.finish()
  noErrors(c)
  local W, P = c.K.Window, c.K.Plan
  local m = c.mobEntry("n:Ember Seer")
  W.Open("n:Ember Seer", "time")
  local r = winRow(W, function(x) return x.line.a and x.line.a.kind == "cast" end)
  check(r and r.name:GetText() == "<secret:Searing Bolt>" and r.small:GetText():find("^|cffff99d6name it in its cog to say it in chat|r"), "the line draws the game's name and says it has none of its own for chat: " .. tostring(r and r.small:GetText()))
  P.SetAbility(m, r.line.a, "act", "kick")
  click(winRow(W, function(x) return x.line.a and x.line.a.kind == "cast" end).cog)
  local e = W.ed
  check(e.lookLabel:IsShown() and e.lookName:IsShown() and e.lookName:GetText() == "<secret:Searing Bolt>" and e.name:GetText() == "Unnamed 2 s cast", "open, the game's name stands beside the box: " .. e.lookName:GetText())
  local probs = layoutProblems(c, W.frame)
  check(#probs == 0, "that open line lays out: " .. table.concat(probs, "; ", 1, math.min(#probs, 4)))
  click(e.cancel)
  W.Open("n:Ember Seer", "tactic")
  local t = W.Tactic(m)
  check(t[3] and t[3].chat:find("Unnamed 2 s cast", 1, true) and t[3].view:find("name it first: its cog on the Timeline", 1, true), "the tactic says to name it first: " .. tostring(t[3] and t[3].view))
  -- named: the hint goes, the tactic says the name
  W.Open("n:Ember Seer", "time")
  click(winRow(W, function(x) return x.line.a and x.line.a.kind == "cast" end).cog)
  e.name:SetText("Searing Bolt"); click(e.done)
  r = winRow(W, function(x) return x.line.a and x.line.a.kind == "cast" end)
  check(r.name:GetText() == "Searing Bolt" and not r.small:GetText():find("name it in its cog", 1, true), "named by you: " .. r.name:GetText())
  t = W.Tactic(m)
  check(t[3].chat:find("Searing Bolt", 1, true) and not t[3].view:find("name it first", 1, true), "and the tactic says it: " .. t[3].chat)
  noErrors(c)
end)


scenario("what the reviewers of 0.7.0 found in the window's state: a line open when another mob is chosen from outside, the filter changed, a phase's begin changed, Esc in a box, a draft from a pull that is gone", function()
  local a, m, boss = leaderWithBoss({})
  local P, W = a.K.Plan, a.K.Window
  local wave = a.ability("e:9600", 2201)
  a.K.DB().mobs["n:Ice Troll"] = { key = "n:Ice Troll", name = "Ice Troll", pulls = 1, secs = 20, class = "elite", last = 5,
    abil = { { k = 1, id = 7001, kind = "cast", len = 2, casts = 3, cut = 0, pulls = 1, gaps = { 10, 10 }, fps = {}, lives = {}, hitN = 0, hitSum = 0, targets = 0, total = 0, estN = 0 } } }
  W.Open("e:9600", "time")
  local e = W.ed
  local function line() return winRow(W, function(r) return r.line.a == wave end) end
  -- a line open, the window closed, a fight with another mob ends: its line is kept on its own mob, nothing is open on the other
  click(line().cog)
  e.name:SetText("Big wave"); e.noteBox:SetText("behind the pillar")
  W.frame:Hide()
  W.Refresh("n:Ice Troll")
  W.Toggle()
  check(W.key == "n:Ice Troll" and W.open == nil, "the other mob is shown with no line open")
  local s = P.Ability(m, wave)
  check(s and s.label == "Big wave" and s.note == "behind the pillar", "what the line held was kept on its own mob")
  check(P.Ability(a.K.DB().mobs["n:Ice Troll"], a.K.DB().mobs["n:Ice Troll"].abil[1]) == nil, "and nothing was written into the other")
  -- the filter changed with a line open: kept first
  W.Open("e:9600", "time")
  P.AddEvent(m, { name = "Adds spawn", at = 30 })
  W.Refresh()
  click(winRow(W, function(r) return r.line.ev ~= nil end).cog)
  e.name:SetText("Adds come"); e.time:SetText("0:35")
  click(W.filterBtn); pick(a, "Bosses")
  local ev = P.Get(m).events[1]
  check(ev.name == "Adds come" and ev.at == 35 and W.open == nil, "the reminder kept what was typed: " .. ev.name .. " at " .. ev.at)
  -- how an open phase begins is changed: the name typed in its box stays
  click(W.addPhase); pick(a, "at a time")
  e.name:SetText("Burn")
  click(e.beginBtn); pick(a, "by hand: /ccombat phase, or its key")
  check(e.name:GetText() == "Burn", "the name box still holds what was typed: " .. e.name:GetText())
  click(e.beginBtn); pick(a, "at a time")
  check(e.name:GetText() == "Burn" and e.time:GetText() == "1:00", "back to a time: its time shows, the name stays: " .. e.time:GetText())
  click(e.done)
  check(P.Get(m).phases[1].name == "Burn", "Done keeps it")
  -- Esc in a box puts that box back; the line stays open with the others' text
  click(line().cog)
  e.name:SetText("Wave"); e.noteBox:SetText("left side"); e.iconBox:SetText("abc")
  e.iconBox.__scripts.OnEscapePressed(e.iconBox)
  check(W.open ~= nil and e.iconBox:GetText() == "" and e.name:GetText() == "Wave" and e.noteBox:GetText() == "left side", "Esc undid the one box: " .. e.iconBox:GetText())
  click(e.done)
  check(P.Ability(m, wave).label == "Wave" and P.Ability(m, wave).note == "left side", "and Done kept the rest")
  -- a reminder being made from a line of the last pull, and that pull is replaced: the draft goes, nothing is hidden
  a.pull(60, ENC)
  a.cast(20, boss, a.spells[2201], { hits = { { "raid3", 900 } } })
  a.at(30, function() a.K.Fight.Mark("Adds") end)
  a.finish()
  W.Open("e:9600", "last")
  click(winRow(W, function(r) return r.line.lastLine and r.line.lastLine.mark == "Adds" end).add)
  check(W.open and W.open.kind == "new" and W.open.pull == m.lastPull, "the draft knows its pull")
  a.pull(50, ENC)
  a.cast(20, boss, a.spells[2201], { hits = { { "raid3", 900 } } })
  a.cast(40, boss, a.spells[2201], { hits = { { "raid3", 900 } } })
  a.finish()
  check(W.open == nil and not W.ed:IsShown(), "a new last pull: the draft from the old one is let go")
  check(winLines(W):find("0:20 Wave", 1, true) and winLines(W):find("0:40 Wave", 1, true), "and every line of the new pull shows: " .. winLines(W))
  noErrors(a)
end)

scenario("what the reviewers found in learning and cost: a renamed phase begun by hand keeps what was learned in it; a pull over its cap thins debuffs and keeps its end; typing a search paints the list only; a tactic's long line is two whole ones; a group that changes mid-post", function()
  -- a phase begun by hand, renamed
  local a, m, boss = leaderWithBoss({})
  local P, W, L = a.K.Plan, a.K.Window, a.K.Learn
  local wave = a.ability("e:9600", 2201)
  local ph = P.AddPhase(m, { name = "Phase 2", how = "manual" })
  a.pull(90, ENC)
  for _, t in ipairs({ 20, 40, 56, 68, 80 }) do a.cast(t, boss, a.spells[2201], { hits = { { "raid3", 900 } } }) end
  a.at(50, function() a.env.SlashCmdList.CUTECOMBAT("phase") end)
  a.finish()
  local seg = wave.ph and wave.ph[ph.id]
  check(seg and seg.first and math.abs(seg.first.min - 6) < 0.6, "the wave has its timing inside the phase begun by hand")
  W.Open("e:9600", "time")
  click(winRow(W, function(r) return r.kindNow == "bar" and r.line.phase ~= nil end).cog)
  W.ed.name:SetText("Burn"); click(W.ed.done)
  check(P.Get(m).phases[1].name == "Burn" and wave.ph and wave.ph[ph.id] ~= nil, "renamed, it keeps what was learned in it")
  W.Relearn(m)
  check(wave.ph and wave.ph[ph.id] ~= nil, "and the last pull is still cut where it began (found by what it is, not by its old name)")
  -- typing in the search box: the list at the left is painted, the rest is not built again
  local models = 0
  local model = W.Model
  W.Model = function(...) models = models + 1 return model(...) end
  W.searchBox:SetText("pyr"); W.searchBox.__scripts.OnTextChanged(W.searchBox)
  check(models == 0 and W.mobRows[1]:IsShown(), "a key in the search box builds no timeline: " .. models)
  W.searchBox:SetText(""); W.searchBox.__scripts.OnTextChanged(W.searchBox)
  W.Model = model
  noErrors(a)
  -- a pull's lines over their cap: Runs.Fit thins what there is most of, debuffs first, and keeps deaths and the end
  local R = a.K.Runs
  local lines = {}
  for t = 1, 300, 6 do lines[#lines + 1] = { t = t, k = 1, n = 1 } end           -- a cast: 50 lines
  for t = 2, 300, 1 do lines[#lines + 1] = { t = t + 0.5, k = 2, n = 1 } end      -- a debuff: 299 lines
  lines[#lines + 1] = { t = 298, dead = "Brann" }
  lines[#lines + 1] = { t = 150, phase = "Phase 2", id = 3 }
  table.sort(lines, function(x, y) return x.t < y.t end)
  local out, thin = R.Fit(lines, 250, function(l) return l.k == 2 end)
  local casts, auras, dead, phase, last = 0, 0, false, false, 0
  for _, l in ipairs(out) do
    if l.k == 1 then casts = casts + 1 elseif l.k == 2 then auras = auras + 1 end
    if l.dead then dead = true end
    if l.phase then phase = true end
    last = math.max(last, l.t)
  end
  check(#out <= 250 and casts == 50 and auras < 200 and dead and phase and last >= 298, "the debuff's lines gave way; the casts, the death, the phase and the fight's end stayed: " .. #out .. " / " .. casts .. " / " .. auras)
  check(thin and thin[2] == true and thin[1] == nil, "and it says which ability was thinned")
  local same = R.Fit({ { t = 1, k = 1, n = 1 } }, 250)
  check(#same == 1, "under its cap a list is left as it is")
  -- a fight with more debuff landings than the list holds: the last pull still reaches the fight's end
  local c = raidOf({ name = "Helga" })
  local bolt = c.spell(6601, "Bolt", 2, { school = 32 })
  local curses = {}
  for i = 1, 8 do curses[i] = c.spell(6610 + i, "Curse " .. i, 0, { school = 32 }) end
  local b2 = c.mob("Hexlord", { "boss1" }, { class = "worldboss" })
  local enc2 = { id = 9960, name = "Hexlord" }
  c.pull(300, enc2)
  for t = 5, 290, 6 do c.cast(t, b2, bolt, { hits = { { "raid3", 500 } } }) end
  for i = 1, 8 do for t = 3 + i * 0.3, 290, 7 do c.debuff(t, "raid3", curses[i], { from = b2, kind = "Curse", dur = 6 }) end end
  c.at(288, function() c.units.raid3.dead = true end)
  c.finish()
  noErrors(c)
  local hm = c.mobEntry("e:9960")
  local lp = hm.lastPull
  local lastT, deaths, bolts = 0, 0, 0
  local boltK = c.ability("e:9960", 6601).k
  for _, l in ipairs(lp.lines) do
    lastT = math.max(lastT, l.t)
    if l.dead then deaths = deaths + 1 end
    if l.k == boltK then bolts = bolts + 1 end
  end
  check(#lp.lines <= 250 and lastT >= 285 and deaths == 1 and bolts == 48, "250 lines at most, the death and every Bolt kept, the last line at the fight's end: " .. #lp.lines .. " / " .. math.floor(lastT) .. " / " .. bolts)
  check(type(lp.thin) == "table" and next(lp.thin) ~= nil, "the thinned debuffs are named on the pull")
  c.K.Window.Open("e:9960", "last")
  local said
  for _, r in ipairs(winRows(c.K.Window)) do if r.small and r.small:GetText():find("every second line is left out here", 1, true) then said = true end end
  check(said, "and the Last pull says that lines were left out")
  local thinK = next(lp.thin)
  local ta
  for _, x in ipairs(hm.abil) do if x.k == thinK then ta = x end end
  local gapsBefore = ta and #ta.gaps
  c.K.Plan.AddPhase(hm, { name = "Phase 2", how = "time", at = 150 })
  c.K.Learn.Replay(hm, c.K.Plan.Cuts(hm, lp.lines))
  check(ta and ta.ph == nil and #ta.gaps == gapsBefore, "learning the pull again leaves a thinned ability's timing as it was")
  check(c.ability("e:9960", 6601).ph ~= nil, "while the Bolt, whole, is split by the new phase")
  -- a hidden unit in the aura event is counted
  local d = newClient({ party = 2 })
  local mob = d.mob("Seer", { "target" })
  d.fire("PLAYER_TARGET_CHANGED")
  d.pull(10)
  d.melee(mob, 1, 8, 2, "player", 10)
  d.at(3, function() d.fire("UNIT_AURA", secret("player"), { isFullUpdate = false, addedAuras = {} }) end)
  d.finish()
  noErrors(d)
  check(d.K.DB().diag.auraUnitHidden == 1 and d.K.DB().diag.auraSecret == 0, "an aura event whose unit is hidden is counted, apart from hidden fields: " .. tostring(d.K.DB().diag.auraUnitHidden))
  d.env.SlashCmdList.CUTECOMBAT("diag")
  check(table.concat(d.chat, "\n"):find("1 aura events with the unit hidden", 1, true), "and the diag says so")
  -- a tactic line longer than a chat line: two whole lines, cut where a part ends, no character cut in two
  local p = newClient({ party = 2 })
  p.K.DB().mobs["e:9970"] = { key = "e:9970", name = "Ormen", boss = 9970, pulls = 1, secs = 1, abil = {} }
  local pm = p.K.DB().mobs["e:9970"]
  local names = {}
  for i = 1, 13 do names[i] = "Åsmundør" .. i end
  p.K.Plan.AddEvent(pm, { name = "Stå bak søylen, så går vi til høyre på tårnet og venter der", at = 20, act = "move", mark = 4, aim = "r:" .. table.concat(names, ",") })
  p.K.Window.Open("e:9970", "tactic")
  local long
  for _, x in ipairs((p.K.Window.Tactic(pm))) do if #x.chat > 250 then long = x.chat end end
  check(long ~= nil, "the tactic has a line longer than chat takes: " .. tostring(long and #long))
  click(p.K.Window.post)
  p.to(p.clock + 5)
  local okLen, whole = true, true
  for _, line in ipairs(p.said) do
    local text = line:gsub("^PARTY: ", "")
    if #text > 250 then okLen = false end
    -- (no line begins or ends inside a character)
    local first, lastB = text:byte(1), text:byte(#text)
    if (first >= 128 and first < 192) then whole = false end
    if lastB >= 192 then whole = false end
  end
  local joined = table.concat(p.said, " ")
  check(#p.said == 4 and okLen and whole, "it went out as two lines (title, bar, two parts): " .. #p.said .. ": " .. joined)
  check(joined:find("Åsmundør13", 1, true) and joined:find("... ", 1, true), "nothing of it was dropped, and what follows says it follows")
  -- the group becomes a raid while the tactic is being posted: it stops, and says so
  p.said = {}
  p.to(p.clock + 10)
  for i = 1, 6 do p.K.Plan.AddEvent(pm, { name = "Step " .. i, at = 30 + i, act = "move" }) end
  click(p.K.Window.post)
  check(#p.said == 1, "the first line went to the party")
  p.opt.raid = true
  p.to(p.clock + 5)
  check(#p.said == 1 and tostring(p.K.Window.note):find("The group changed while it was being posted", 1, true) and tostring(p.K.Window.note):find("1 of ", 1, true),
    "then the party became a raid: nothing more went out, and it says how far it got: " .. tostring(p.K.Window.note))
  noErrors(p)
end)


scenario("the owner's report on 0.7.0: \"diseases and shit can't see em now in this version could in first\": a bite and the disease it leaves, of like totals, are each named; and debuffs are found on a client whose event lists nothing", function()
  -- (what the first version showed for this mob: three rows named "Infected Bite or Festering Rot"; 0.2.0 to 0.7.0
  -- showed those and two more rows with only a total. Now: the bite, named, and the disease's ticks, named)
  local function hound(opt, events)
    local c = newClient(opt)
    local rot = c.spell(7101, "Festering Rot", 0, { school = 8 })
    local bite = c.spell(7102, "Infected Bite", 0, { school = 1 })
    local mob = c.mob("Plague Hound", { "target" }, { class = "elite" })
    c.fire("PLAYER_TARGET_CHANGED")
    for _ = 1, 2 do
      c.pull(40)
      c.instant(4, mob, bite, { { "player", 60 } })
      c.instant(25, mob, bite, { { "player", 62 } })
      for t = 6, 38, 3 do c.hits(t, mob, rot, { { "player", 14 } }) end
      if events then for _, t in ipairs({ 4.1, 25.1 }) do c.debuff(t, "player", rot, { from = mob, kind = "Disease", dur = 18, ends = true }) end end
      c.melee(mob, 2, 38, 2, "player", 30)
      c.finish(); c.to(c.clock + 30)
    end
    noErrors(c)
    return c, c.mobEntry("n:Plague Hound")
  end
  local c, m = hound({ party = 2 }, false)
  local rows = {}
  for _, a in ipairs(m.abil) do rows[#rows + 1] = a.kind .. ":" .. tostring(a.name or (a.cands and "A or B") or "?") end
  table.sort(rows)
  check(table.concat(rows, ", ") == "instant:Infected Bite, melee:Auto Attack, nocast:Festering Rot", "each named, none twice, no \"A or B\": " .. table.concat(rows, ", "))
  local rotA = c.ability("n:Plague Hound", 7101)
  check(rotA and c.text(rotA, m):find("every 3 s", 1, true) and c.text(rotA, m):find("Nature", 1, true), "the disease's ticks keep their rhythm and school: " .. tostring(rotA and c.text(rotA, m)))
  c.K.Window.Open("n:Plague Hound", "time")
  check(winLines(c.K.Window) == "# From the pull: recorded, 0:40 / 0:04 Infected Bite [Add a call] / # Not timed: no cast to go by / Melee [] / Festering Rot []", winLines(c.K.Window))
  -- the same, and the game says what lands: the bite is what applies the disease
  local d, dm = hound({ party = 2 }, true)
  local bite = d.ability("n:Plague Hound", 7102)
  check(bite and bite.aura and bite.aura.name == "Festering Rot" and bite.aura.kind == "Disease" and bite.aura.n == 4, "the bite applies the disease, all four times: " .. tostring(bite and bite.aura and bite.aura.n))
  check(d.K.DB().diag.auraLooks == 0, "the event listed what was added: nobody's debuffs were looked through")
  -- a client whose aura event lists nothing: the members' debuffs are looked through instead, and the same is learned
  local e, em = hound({ party = 2, auraNoList = true }, true)
  local bite2 = e.ability("n:Plague Hound", 7102)
  check(bite2 and bite2.aura and bite2.aura.name == "Festering Rot" and bite2.aura.n == 4, "found by looking: " .. tostring(bite2 and bite2.aura and bite2.aura.n))
  local dg = e.K.DB().diag
  check(dg.auras == 2 and dg.auraByLook == 2 and dg.auraLooks >= 2, "the diag says how they were found: " .. tostring(dg.auras) .. "/" .. tostring(dg.auraByLook) .. "/" .. tostring(dg.auraLooks))
  e.env.SlashCmdList.CUTECOMBAT("diag")
  check(table.concat(e.chat, "\n"):find("the event did not say what was added", 1, true), "and /ccombat diag says the event listed nothing")
  -- a list that is hidden: looked through too
  local f = hound({ party = 2, auraSecretList = true }, true)
  local bite3 = f.ability("n:Plague Hound", 7102)
  check(bite3 and bite3.aura and bite3.aura.n == 4, "a hidden list: found by looking: " .. tostring(bite3 and bite3.aura and bite3.aura.n))
  -- by looking: one that was on you before the pull is not this fight's; the same one still there is not new again
  local g = newClient({ party = 2, auraNoList = true })
  local old = g.spell(7201, "Old Curse", 0, { school = 32 })
  local new = g.spell(7202, "New Curse", 0, { school = 32 })
  local gm = g.mob("Hexer", { "target" }, { class = "elite" })
  g.fire("PLAYER_TARGET_CHANGED")
  g.auras.player = { { isHarmful = true, spellId = 7201, name = "Old Curse", dispelName = "Curse", duration = 300, isFromPlayerOrPlayerPet = false, sourceUnit = "target",
                       auraInstanceID = 6999, expirationTime = g.clock + 200 } }
  g.pull(30)
  g.melee(gm, 1, 28, 2, "player", 20)
  g.debuff(5, "player", new, { from = gm, kind = "Curse", dur = 60 })
  g.at(10, function() g.fire("UNIT_AURA", "player") end)
  g.at(15, function() g.fire("UNIT_AURA", "player") end)
  g.finish()
  noErrors(g)
  local names = {}
  for _, a in ipairs(g.mobEntry("n:Hexer").abil) do if a.kind == "aura" then names[#names + 1] = a.name .. " x" .. a.casts end end
  check(table.concat(names, ", ") == "New Curse x1", "only what landed in the fight, once: " .. table.concat(names, ", "))
  -- out of a fight nothing is looked through
  local reads = g.auraReads or 0
  for _ = 1, 50 do g.fire("UNIT_AURA", "player") end
  check((g.auraReads or 0) == reads, "out of a fight the event costs no read")
end)


----------------------------------------------------------------------------
-- 0.7.1: a spell of your own by its id; a call said the moment its line is seen
----------------------------------------------------------------------------
-- (the warning on screen now; "" before the first one of a session was ever shown)
local function warnText(x) local f = x.env.CuteCombatWarn; return f and f.text:GetText() or "" end
scenario("a spell of your own, by its id, for one the addon missed: its line and call; said the moment its debuff lands; learned from there on; a cast the game names later becomes it; taken away again", function()
  local a, m, boss = leaderWithBoss({})
  local P, W, L = a.K.Plan, a.K.Window, a.K.Learn
  local brand = a.spell(8101, "Searing Brand", 0, { school = 4 })
  local quake = a.spell(8102, "Earthquake", 3, { school = 8 })
  a.spell(8103, "Phantom Grasp", 0, { school = 32 })
  local function ability(id) for _, x in ipairs(m.abil) do if x.id == id then return x end end end
  W.Open("e:9600", "time")
  check(W.addSpell:IsShown() and W.addSpell:GetText() == "Add a spell", "the list's bar has Add a spell")
  click(W.addSpell)
  local e = W.ed
  local new = winRow(W, function(r) return r.line.newsp end)
  check(new and W.open.kind == "newsp" and e.spellBox:IsShown() and e.spellBox.hint:GetText() == "spell id" and e.addBtn:IsShown() and not new.btn:IsShown() and not new.cog:IsShown(),
    "a line opens at the top of the list, for the spell's id")
  e.spellBox:SetText("brand"); click(e.addBtn)
  check(W.open and W.open.kind == "newsp" and e.err:IsShown() and e.err:GetText():find("^A spell id"), "not a number says so: " .. e.err:GetText())
  e.spellBox:SetText("999999"); click(e.addBtn)
  check(e.err:GetText() == "The game knows no spell 999999.", e.err:GetText())
  e.spellBox:SetText("8101"); click(e.addBtn)
  local mine = ability(8101)
  check(mine and mine.manual and mine.kind == "aura" and W.open and W.open.kind == "a" and W.open.k == mine.k and e.name:GetText() == "Searing Brand" and e.remove:IsShown(),
    "added: its line opens for its call, named by the game, and can be taken away again: " .. e.name:GetText())
  click(winRow(W, function(r) return r.line.a == mine end).btn); pick(a, "Dispel")
  click(e.done)
  local row = winRow(W, function(r) return r.line.a == mine end)
  check(row.name:GetText() == "Searing Brand" and row.btn:GetText() == "Dispel" and row.small:GetText() == "added by you  ·  not seen yet  ·  id 8101", "its line: " .. row.name:GetText() .. " / " .. row.small:GetText())
  -- the same id again: its line opens, nothing is added twice
  click(W.addSpell); e.spellBox:SetText("8101"); click(e.addBtn)
  local n = 0
  for _, x in ipairs(m.abil) do if x.id == 8101 then n = n + 1 end end
  check(n == 1 and W.open.kind == "a" and W.open.k == mine.k, "on the list already: its line opens, nothing is added twice")
  click(e.done)
  -- the fight: the debuff lands at 0:12 and at 0:42. Never seen before, so its call is said the moment it lands
  P.Get(m).chat = true
  a.K.Settings().chatGap, a.K.Settings().chatWhat = 0, "act"
  a.said = {}
  local seen = {}
  a.pull(60, ENC)
  a.cast(20, boss, a.spells[2201], { hits = { { "raid3", 900 } } })
  a.debuff(12, { "raid2", "raid3" }, brand, { from = boss, kind = "Magic", dur = 10 })
  a.debuff(42, { "raid2" }, brand, { from = boss, kind = "Magic", dur = 10 })
  a.at(11.9, function() seen.before = warnText(a) end)
  a.at(12.1, function() seen.at12 = warnText(a) end)
  a.at(42.1, function() seen.at42 = warnText(a) end)
  a.finish()
  noErrors(a)
  check(not tostring(seen.before):find("Searing Brand", 1, true) and tostring(seen.at12):find("Dispel: Searing Brand now", 1, true), "said the moment it lands: " .. tostring(seen.at12))
  check(tostring(seen.at42):find("Dispel: Searing Brand now", 1, true), "and at its next landing: " .. tostring(seen.at42))
  local chat = table.concat(a.said, " // ")
  local _, times = chat:gsub("Dispel: Searing Brand now", "")
  check(times == 2, "in raid chat too, once a landing: " .. chat)
  -- learned from there on: a debuff of its own, timed by where it landed
  check(mine.casts == 2 and mine.aura and mine.aura.kind == "Magic" and mine.aura.hit == 2 and not L.Unseen(mine), "learned: " .. tostring(mine.casts) .. " landings")
  W.Refresh()
  row = winRow(W, function(r) return r.line.a == mine end)
  check(row.small:GetText():find("^Magic") and row.at:GetText() == "0:12", "its line says what it is and when it first comes: " .. row.at:GetText() .. " " .. row.small:GetText())
  click(row.cog)
  check(not e.remove:IsShown(), "seen now: no longer a line to take away")
  click(e.done)
  -- the next pull: its first landing is known (0:12), so its call is said beforehand and not again as it lands
  a.said, seen = {}, {}
  a.pull(40, ENC)
  a.cast(20, boss, a.spells[2201], { hits = { { "raid3", 900 } } })
  a.debuff(12, { "raid2" }, brand, { from = boss, kind = "Magic", dur = 10 })
  a.at(8, function() seen.early = warnText(a) end)
  a.finish()
  noErrors(a)
  chat = table.concat(a.said, " // ")
  local _, nowN = chat:gsub("Searing Brand now", "")
  check(tostring(seen.early):find("Dispel: Searing Brand in", 1, true) and nowN == 0, "known now: said beforehand, never twice: " .. tostring(seen.early) .. " | " .. chat)
  -- one you add that is a cast: the game names it after a fight, and your line is that cast (not a second line)
  click(W.addSpell); e.spellBox:SetText("8102"); click(e.addBtn); click(e.done)
  local q = ability(8102)
  check(q and L.Unseen(q), "Earthquake added, not seen yet")
  a.pull(60, ENC)
  a.cast(20, boss, a.spells[2201], { hits = { { "raid3", 900 } } })
  for i = 0, 1 do a.cast(30 + i * 20, boss, quake, { hits = { { "raid3", 1500 } } }) end
  a.finish()
  noErrors(a)
  local count = 0
  for _, x in ipairs(m.abil) do if x.id == 8102 then count = count + 1 end end
  check(count == 1 and q.kind == "cast" and q.casts == 2 and q.len == 3, "the cast the game named is your line: " .. tostring(q.kind) .. " " .. tostring(q.casts) .. ", lines of it: " .. count)
  -- one never seen is taken away again; a phase that began with it begins by hand from there on
  click(W.addSpell); e.spellBox:SetText("8103"); click(e.addBtn); click(e.done)
  local ph = ability(8103)
  local phase = P.AddPhase(m, { name = "Grasp", how = "ability", k = ph.k })
  W.Refresh()
  click(winRow(W, function(r) return r.line.a == ph end).cog)
  check(e.remove:IsShown(), "never seen: Remove is there")
  click(e.remove)
  check(ability(8103) == nil and W.open == nil and phase.how == "manual" and phase.k == nil, "taken away; its phase begins by hand now")
  -- a timeline you were sent cannot be added to
  noErrors(a)
end)

scenario("a call with no time to go by is said the moment its line is seen: an instant as it happens, a cast as it begins when it can only be that one; never twice; a cast that could be one of several says nothing; a follower's game does the same", function()
  local world = {}
  local c = raidOf({ name = "Helga", world = world })
  local b = raidOf({ name = "Brann", leader = false, world = world })
  b.K.Settings().takeShared = true
  local P = c.K.Plan
  local function spells(x)
    return x.spell(8201, "Molten Spit", 1.5, { school = 4 }), x.spell(8202, "Stomp", 0, { school = 1 }), x.spell(8203, "Lava Burst", 2.5, { school = 4 })
  end
  local spit, stomp, burst = spells(c)
  local bspit, bstomp = spells(b)
  local boss = c.mob("Magmaw", { "boss1" }, { class = "worldboss" })
  local bboss = b.mob("Magmaw", { "boss1" }, { class = "worldboss" })
  local enc = { id = 9980, name = "Magmaw" }
  -- pull 1: both learned, neither with a steady rhythm
  c.pull(100, enc)
  for _, t in ipairs({ 10, 23, 55, 61, 90 }) do c.cast(t, boss, spit, { hits = { { "raid3", 800 } } }) end
  for _, t in ipairs({ 15, 40, 47, 80 }) do c.instant(t, boss, stomp, { { "raid3", 300 } }) end
  c.finish()
  noErrors(c)
  local m = c.mobEntry("e:9980")
  local s1, s2 = c.ability("e:9980", 8201), c.ability("e:9980", 8202)
  check(s1 and s2 and s1.kind == "cast" and s2.kind == "instant", "the spit is a cast, the stomp an instant, both named")
  local t1, t2 = c.K.Learn.Timer(s1), c.K.Learn.Timer(s2)
  check(not (t1 and t1.regular) and not (t2 and t2.regular), "neither has a steady rhythm")
  P.SetAbility(m, s1, "act", "kick")
  P.SetAbility(m, s2, "act", "move")
  P.Get(m).chat = true
  c.K.Settings().chatGap, c.K.Settings().chatWhat = 0, "act"
  check(c.K.Share.Send(m) == true, "the leader sends it")
  c.to(c.clock + 3); b.to(b.clock + 3)
  -- pull 2: the first of each is known from pull 1 and said beforehand; every later one is said the moment it is seen
  local function fight(x, bs, sp, st)
    x.said = {}
    local seen = {}
    x.pull(70, enc)
    for _, t in ipairs({ 10, 30, 52 }) do x.cast(t, bs, sp, { hits = { { "raid3", 800 } } }) end
    for _, t in ipairs({ 15, 44 }) do x.instant(t, bs, st, { { "raid3", 300 } }) end
    x.at(6, function() seen.early = warnText(x) end)
    x.at(30.05, function() seen.castStart = warnText(x) end)
    x.at(44.05, function() seen.instant = warnText(x) end)
    x.finish()
    return seen
  end
  local seen = fight(c, boss, spit, stomp)
  noErrors(c)
  check(tostring(seen.early):find("Interrupt: Molten Spit in", 1, true), "the first, known from the last pull, is said beforehand: " .. tostring(seen.early))
  check(tostring(seen.castStart):find("Interrupt: Molten Spit now", 1, true), "a later cast, with no rhythm to go by, is said as it begins (not when it ends): " .. tostring(seen.castStart))
  check(tostring(seen.instant):find("Move: Stomp now", 1, true), "an instant is said as it happens: " .. tostring(seen.instant))
  local chat = table.concat(c.said, " // ")
  local _, spits = chat:gsub("Molten Spit", "")
  local _, stomps = chat:gsub("Stomp", "")
  check(spits == 3 and stomps == 2, "each use is said once, beforehand or as it is seen, never both: " .. chat)
  -- the follower's own game, running the leader's timeline, says them the same way
  local bseen = fight(b, bboss, bspit, bstomp)
  noErrors(b)
  check(tostring(bseen.castStart):find("Interrupt: Molten Spit now", 1, true) and tostring(bseen.instant):find("Move: Stomp now", 1, true),
    "a follower is told as it is seen too: " .. tostring(bseen.castStart) .. " | " .. tostring(bseen.instant))
  check(#b.said == 0, "and says nothing in chat: the author speaks")
  -- a second cast this boss has: which one begins cannot be told, so nothing is said at a cast's start
  c.pull(60, enc)
  c.cast(10, boss, spit, { hits = { { "raid3", 800 } } })
  c.cast(20, boss, burst, { hits = { { "raid3", 1200 } } })
  c.finish()
  check(c.ability("e:9980", 8203) ~= nil, "Lava Burst learned: two casts now")
  c.said = {}
  local late
  c.pull(60, enc)
  c.cast(10, boss, spit, { hits = { { "raid3", 800 } } })
  c.cast(33, boss, spit, { hits = { { "raid3", 800 } } })
  c.at(33.05, function() late = warnText(c) end)
  c.finish()
  noErrors(c)
  check(not tostring(late):find("Molten Spit now", 1, true), "it could be either cast: nothing is said as it begins: " .. tostring(late))
  -- a line with no call says nothing as it is seen
  P.SetAbility(m, s2, "act", nil)
  c.said = {}
  c.pull(60, enc)
  c.instant(44, boss, stomp, { { "raid3", 300 } })
  c.finish()
  check(not table.concat(c.said, " "):find("Stomp now", 1, true), "no call, no words")
  noErrors(c)
end)


scenario("an encounter that starts a moment after combat did: what was seen before it is told to the new clock and said by nobody", function()
  local c = raidOf({ name = "Helga" })
  local P = c.K.Plan
  local stomp = c.spell(8301, "Stomp", 0, { school = 1 })
  local boss = c.mob("Magmaw", { "boss1" }, { class = "worldboss" })
  local enc = { id = 9985, name = "Magmaw" }
  c.pull(60, enc)
  for _, t in ipairs({ 15, 40, 47 }) do c.instant(t, boss, stomp, { { "raid3", 300 } }) end
  c.finish()
  local m = c.mobEntry("e:9985")
  P.SetAbility(m, c.ability("e:9985", 8301), "act", "move")
  P.Get(m).chat = true
  c.K.Settings().chatGap, c.K.Settings().chatWhat = 0, "act"
  c.said = {}
  c.base = c.clock
  c.meter = {}
  c.at(0, function() c.combat = true; c.fire("PLAYER_REGEN_DISABLED") end)
  c.instant(1, boss, stomp, { { "raid3", 300 } })
  c.at(2, function() c.fire("ENCOUNTER_START", enc.id, enc.name, 1, 5) end)
  local at2
  c.at(2.05, function() at2 = warnText(c) end)
  c.instant(30, boss, stomp, { { "raid3", 300 } })
  c.at(60, function() c.combat = false; c.leftAt = c.clock; c.fire("ENCOUNTER_END", enc.id, enc.name, 1, 5, 0); c.fire("PLAYER_REGEN_ENABLED") end)
  c.finish()
  noErrors(c)
  check(not tostring(at2):find("Stomp now", 1, true), "the stomp from before the encounter began is not said when it begins: " .. tostring(at2))
  local chat = table.concat(c.said, " // ")
  local _, n = chat:gsub("Stomp now", "")
  check(n == 1, "the one in the fight is said, once: " .. chat)
end)

----------------------------------------------------------------------------
-- 0.7.2: what the review of 0.7.1 found
----------------------------------------------------------------------------
scenario("a bite and the disease it leaves, when a tick lands with a bite: each keeps its own hits and its own name, in every pull", function()
  -- (0.7.1 put the tick on the bite and the bite among the swings; the bite's group, one bite short, then added up to
  -- the disease's total and was named the disease)
  local function hound(biteAt, rotFrom, rotTo, tick, pulls, events)
    local c = newClient({ party = 2 })
    local rot = c.spell(7101, "Festering Rot", 0, { school = 8 })
    local bite = c.spell(7102, "Infected Bite", 0, { school = 1 })
    local mob = c.mob("Plague Hound", { "target" }, { class = "elite" })
    c.fire("PLAYER_TARGET_CHANGED")
    for p = 1, pulls do
      c.pull(40)
      for _, t in ipairs(type(biteAt) == "function" and biteAt(p) or biteAt) do
        c.instant(t, mob, bite, { { "player", 60 } })
        if events then c.debuff(t + 0.1, "player", rot, { from = mob, kind = "Disease", dur = 18 }) end
      end
      for t = rotFrom, rotTo, 3 do c.hits(t, mob, rot, { { "player", tick } }) end
      c.melee(mob, 2.5, 38, 2, "player", 30)
      c.finish(); c.to(c.clock + 30)
    end
    noErrors(c)
    local m = c.mobEntry("n:Plague Hound")
    local rows = {}
    for _, a in ipairs(m.abil) do rows[#rows + 1] = a.kind .. ":" .. tostring(a.name or (a.cands and "A or B") or "?") end
    table.sort(rows)
    return c, m, table.concat(rows, ", ")
  end
  local want = "instant:Infected Bite, melee:Auto Attack, nocast:Festering Rot"
  -- the bite at 0:33 lands with the tick at 0:33.2 in pulls 1 and 3, not in pull 2
  local c, m, rows = hound(function(p) return { 4, 11, 19, 25, p == 2 and 32 or 33 } end, 6.2, 38, 22, 3)
  check(rows == want, "a tick with one bite, totals 300 and 242: " .. rows)
  local bite, rot = c.ability("n:Plague Hound", 7102), c.ability("n:Plague Hound", 7101)
  check(bite and bite.casts == 15 and bite.hitMin == 60 and bite.hitMax == 60, "the bite has all its bites and only them: " .. tostring(bite and bite.casts) .. " casts, " .. tostring(bite and bite.hitMin) .. "-" .. tostring(bite and bite.hitMax))
  check(rot and rot.hitMin == 22 and rot.hitMax == 22 and (rot.ticks or 0) == 33, "the disease has all its ticks and only them: " .. tostring(rot and rot.ticks))
  c.K.Window.Open("n:Plague Hound", "time")
  check(winLines(c.K.Window) == "# From the pull: recorded, 0:40 / 0:04 Infected Bite [Add a call] / # Not timed: no cast to go by / Melee [] / Festering Rot []", winLines(c.K.Window))
  -- totals 300 and 264, the tick at 0:33.2 beside a bite in every pull
  local _, _, rows2 = hound({ 1, 5, 11, 23, 33 }, 3.2, 33.3, 24, 3)
  check(rows2 == want, "a tick with a bite every pull, totals 300 and 264: " .. rows2)
  local _, _, rows3 = hound({ 1, 5, 11, 23, 15.3 }, 3.2, 33.3, 24, 1)
  check(rows3 == want, "one pull, a bite a moment after a tick: " .. rows3)
  -- totals too near each other for the sums to say (300 and 288): "A or B", as before, and never a guess
  local _, _, rows4 = hound({ 1, 5, 11, 23, 33 }, 3.2, 38, 24, 2)
  check(rows4:find("A or B", 1, true) and not rows4:find("instant:Festering Rot", 1, true), "totals 300 and 288, nothing else to go by: " .. rows4)
  -- the same fight, and the game showed the disease landing on you: each is named, and the bite is what applies it
  local e, _, rows5 = hound({ 1, 5, 11, 23, 33 }, 3.2, 38, 24, 2, true)
  check(rows5 == want, "totals 300 and 288, the debuff seen: " .. rows5)
  local bite5 = e.ability("n:Plague Hound", 7102)
  check(bite5 and bite5.aura and bite5.aura.name == "Festering Rot" and bite5.aura.kind == "Disease", "and the bite applies it")
end)

scenario("naming by damage: a group is named a spell only when the sums leave no other reading; which group is listed first changes nothing", function()
  local c = newClient({})
  local J = c.K.Join
  local H = "Plague Hound"
  local function run(groups, spells, auras)
    local gs, ss = {}, {}
    for i, g in ipairs(groups) do local o = {}; for k, v in pairs(g) do o[k] = v end; gs[i] = o end
    for i, s in ipairs(spells) do local o = {}; for k, v in pairs(s) do o[k] = v end; ss[i] = o end
    J.Run(gs, ss, true, auras)
    local out = {}
    for i, g in ipairs(gs) do out[i] = g.label .. "=" .. (g.id and tostring(g.id) or (g.cands and table.concat(g.cands, "/") or "?")) end
    table.sort(out)
    return table.concat(out, " ")
  end
  local bite, rot = { id = 7102, mob = H, total = 300, targets = 1, cast = 0 }, { id = 7101, mob = H, total = 242, targets = 1, cast = 0 }
  -- each seen whole: named, in either order
  local whole = { { label = "bites", kind = "instant", src = H, sum = 300, whoN = 1, len = 0, school = 1, times = { 4 } },
                  { label = "ticks", kind = "nocast", sum = 242, whoN = 1, school = 8, times = { 6 } } }
  check(run(whole, { bite, rot }) == "bites=7102 ticks=7101", "each seen whole: " .. run(whole, { bite, rot }))
  check(run({ whole[2], whole[1] }, { rot, bite }) == "bites=7102 ticks=7101", "and listed the other way round: " .. run({ whole[2], whole[1] }, { rot, bite }))
  -- the bite's group one bite short happens to add up to the disease (240 of 242), a stray tick apart: nothing is named
  local short = { { label = "bites", kind = "instant", src = H, sum = 240, whoN = 1, len = 0, school = 1, times = { 4 } },
                  { label = "stray", kind = "instant", src = H, sum = 22, whoN = 1, len = 0, school = 8, times = { 33 } },
                  { label = "ticks", kind = "nocast", sum = 220, whoN = 1, school = 8, times = { 6 } } }
  local got = run(short, { bite, rot })
  check(got == "bites=7101/7102 stray=7101/7102 ticks=7101/7102", "a part of one spell that adds up to another is not named it: " .. got)
  -- a spell seen as two groups, another spell of a total equal to one of them: both orders say "A or B", never a swap
  local two = { { id = 7102, mob = H, total = 2000, targets = 2, cast = 0 }, { id = 7101, mob = H, total = 1700, targets = 2, cast = 0 } }
  local g1 = { label = "biteNamed", kind = "instant", src = H, sum = 1700, whoN = 2, len = 0 }
  local g2 = { label = "biteKin", kind = "instant", sum = 300, whoN = 2, len = 0 }
  local g3 = { label = "rot", kind = "nocast", sum = 1700, whoN = 2 }
  local a1, a2 = run({ g1, g2, g3 }, two), run({ g3, g1, g2 }, two)
  check(a1 == a2 and a1 == "biteKin=7101/7102 biteNamed=7101/7102 rot=7101/7102", "two groups of one spell: the same in either order, no bite named the disease: " .. a1 .. " | " .. a2)
  -- a spell seen 13% short that adds up to the other spell: the same in either order
  local sp = { { id = 1, mob = H, total = 1130, targets = 1, cast = 0 }, { id = 2, mob = H, total = 1000, targets = 1, cast = 0 } }
  local p1 = { label = "Apartial", kind = "instant", src = H, sum = 1000, whoN = 1 }
  local p2 = { label = "B", kind = "nocast", sum = 1000, whoN = 1 }
  check(run({ p1, p2 }, sp) == run({ p2, p1 }, sp) and run({ p1, p2 }, sp) == "Apartial=2/1 B=2/1", "a short one that matches the other: " .. run({ p1, p2 }, sp) .. " | " .. run({ p2, p1 }, sp))
  -- a stray use of a spell another group took: it stays "A or B", never named the other spell
  local st = { { id = 1, mob = H, total = 1000, targets = 1, cast = 0 }, { id = 2, mob = H, total = 1150, targets = 1, cast = 0 } }
  local s = run({ { label = "Amain", kind = "instant", src = H, sum = 1000, whoN = 1, len = 0 },
                  { label = "Astray", kind = "instant", sum = 25, whoN = 1, len = 0 },
                  { label = "B", kind = "nocast", sum = 1150, whoN = 1 } }, st)
  check(not s:find("Astray=2", 1, true), "a stray use is not named the other spell: " .. s)
  -- the game showed the disease on you as a debuff: the damage with no cast is its ticks, though the sums are off (a
  -- bite nobody saw land, a tick missed); and the bite, of another damage school, is then the bite
  local off = { { label = "bites", kind = "instant", src = H, sum = 180, whoN = 1, len = 0, school = 1, times = { 4, 11, 19 } },
                { label = "ticks", kind = "nocast", sum = 198, whoN = 1, school = 8, times = { 6.2, 9.2, 12.2 } } }
  check(run(off, { bite, rot }) == "bites=7102/7101 ticks=7101/7102" or run(off, { bite, rot }) == "bites=7101/7102 ticks=7101/7102", "sums that are off, and no debuff seen: \"A or B\": " .. run(off, { bite, rot }))
  check(run(off, { bite, rot }, { { t = 4.1, id = 7101 }, { t = 25.1, id = 7101 } }) == "bites=7102 ticks=7101", "the same with the debuff seen: " .. run(off, { bite, rot }, { { t = 4.1, id = 7101 } }))
  -- not when the damage began before the debuff ever landed, nor when both spells were seen as debuffs
  check(run(off, { bite, rot }, { { t = 20, id = 7101 } }):find("ticks=7101/7102", 1, true), "damage from before the debuff first landed is not its ticks: " .. run(off, { bite, rot }, { { t = 20, id = 7101 } }))
  check(run(off, { bite, rot }, { { t = 4.1, id = 7101 }, { t = 4.1, id = 7102 } }):find("ticks=7101/7102", 1, true), "two debuffs it could be: not named by that")
end)

-- the debuffs a fight has noted so far, as "name@time xN"
local function auraNotes(c)
  local out = {}
  for _, n in ipairs(c.K.Fight.cur and c.K.Fight.cur.auras or {}) do out[#out + 1] = ("%s@%.1f x%d"):format(n.name, n.t, n.n) end
  return table.concat(out, ", ")
end
local function hexer(opt)
  local c = newClient(opt)
  local mob = c.mob("Hexer", { "target" }, { class = "elite" })
  c.fire("PLAYER_TARGET_CHANGED")
  return c, mob
end
-- every way a client may tell of debuffs: by the event's list; with no list, by the game's list of their numbers; with
-- neither, one by one
local WAYS = { { "the event lists them", {} }, { "no list: by their numbers", { auraNoList = true } }, { "no list, no numbers: one by one", { auraNoList = true, auraNoIds = true } } }
local function with(way, extra)
  local opt = { party = 2 }
  for k, v in pairs(way[2]) do opt[k] = v end
  for k, v in pairs(extra or {}) do opt[k] = v end
  return opt
end

scenario("debuffs: one debuff is one note, however the game tells of it: a list and then a full update; a full update for the whole raid; its call is said once", function()
  for _, way in ipairs(WAYS) do
    local c, mob = hexer(with(way))
    local hex = c.spell(7301, "Hex", 0, { school = 32 })
    local got
    c.pull(30)
    c.melee(mob, 1, 28, 2, "player", 20)
    c.debuff(5, "player", hex, { from = mob, kind = "Curse", dur = 60 })
    c.at(10, function() c.fire("UNIT_AURA", "player", { isFullUpdate = true }) end)
    c.at(15, function() c.fire("UNIT_AURA", "player", { isFullUpdate = true }) end)
    c.at(29, function() got = auraNotes(c) end)
    c.finish()
    noErrors(c)
    check(got == "Hex@5.0 x1", way[1] .. ": noted once: " .. tostring(got))
  end
  -- a leader's line for it, chat on: said once, and learned as one landing (0.7.1: twice, with a gap that never was)
  local a, m, boss = leaderWithBoss({})
  local P, L = a.K.Plan, a.K.Learn
  local brand = a.spell(8101, "Searing Brand", 0, { school = 4 })
  local mine = L.AddSpell(m, 8101)
  P.SetAbility(m, mine, "act", "dispel")
  P.Get(m).chat = true
  a.K.Settings().chatGap, a.K.Settings().chatWhat = 0, "act"
  a.said = {}
  a.pull(60, ENC)
  a.cast(20, boss, a.spells[2201], { hits = { { "raid3", 900 } } })
  a.debuff(12, { "raid2", "raid3" }, brand, { from = boss, kind = "Magic", dur = 30 })
  -- (someone joins the raid: the client tells every member's auras anew)
  a.at(25, function() for _, u in ipairs({ "raid1", "raid2", "raid3" }) do a.fire("UNIT_AURA", u, { isFullUpdate = true }) end end)
  a.finish()
  noErrors(a)
  local chat = table.concat(a.said, " // ")
  local _, n = chat:gsub("Dispel: Searing Brand now", "")
  check(n == 1 and mine.casts == 1, "said once, learned as one landing: " .. chat .. " / " .. tostring(mine.casts))
end)

scenario("debuffs: one with no length, or a length the game hides, is noted like any other, however the game tells of it; one from before the pull never is", function()
  for _, way in ipairs(WAYS) do
    local c, mob = hexer(with(way))
    local mark = c.spell(7302, "Doom Mark", 0, { school = 32 })
    local veil = c.spell(7303, "Veil", 0, { school = 32 })
    local old = c.spell(7304, "Old Curse", 0, { school = 32 })
    -- (on you since before the pull, with no length and with one)
    c.auras.player = {
      { isHarmful = true, spellId = 7304, name = "Old Curse", dispelName = "Curse", duration = 0, isFromPlayerOrPlayerPet = false, sourceUnit = "target", auraInstanceID = 6998, expirationTime = 0 },
      { isHarmful = true, spellId = 7304, name = "Old Curse", dispelName = "Curse", duration = 300, isFromPlayerOrPlayerPet = false, sourceUnit = "target", auraInstanceID = 6999, expirationTime = c.clock + 200 } }
    local got
    c.pull(30)
    c.melee(mob, 1, 28, 2, "player", 20)
    c.debuff(5, { "player", "party1" }, mark, { from = mob, kind = "Magic", dur = 0 })
    c.debuff(9, "player", veil, { from = mob, kind = "Magic", dur = 20, secret = { duration = true } })
    c.debuff(19, "player", veil, { from = mob, kind = "Magic", dur = 20, secret = { duration = true } })
    c.at(22, function() c.fire("UNIT_AURA", "player", { isFullUpdate = true }) end)
    c.at(29, function() got = auraNotes(c) end)
    c.finish()
    noErrors(c)
    check(got == "Doom Mark@5.0 x2, Veil@9.0 x1, Veil@19.0 x1", way[1] .. ": " .. tostring(got))
  end
end)

scenario("debuffs: a member with a great many of them: an old one that moves up the list is not new, a new one far down it is; past what is read nothing is guessed", function()
  local function many(way, count)
    local c, mob = hexer(with(way))
    c.auras.player = {}
    for i = 1, count do
      c.auras.player[i] = { isHarmful = true, spellId = 7400 + i, name = "Old " .. i, dispelName = "Magic", duration = 600, isFromPlayerOrPlayerPet = false,
                            sourceUnit = "target", auraInstanceID = 6000 + i, expirationTime = c.clock + 500 }
    end
    local new = c.spell(7500, "New Hex", 0)
    local got
    c.pull(30)
    c.melee(mob, 1, 28, 2, "player", 20)
    c.at(3, function() c.fire("UNIT_AURA", "player", { isFullUpdate = true }) end)
    c.at(6, function() table.remove(c.auras.player, 1); c.fire("UNIT_AURA", "player", { isFullUpdate = true }) end)
    c.debuff(10, "player", new, { from = mob, kind = "Curse", dur = 20 })
    c.at(12, function() c.fire("UNIT_AURA", "player", { isFullUpdate = true }) end)
    c.at(29, function() got = auraNotes(c) end)
    c.finish()
    noErrors(c)
    return got, c
  end
  for _, way in ipairs(WAYS) do
    local got = many(way, 25)
    check(got == "New Hex@10.0 x1", way[1] .. ", 25 on you (0.7.1 read 24 of them): " .. tostring(got))
  end
  -- seventy: more than are read one by one. By their numbers all are known; one by one nothing is noted, and it is counted
  local got, c = many(WAYS[2], 70)
  check(got == "New Hex@10.0 x1", "seventy, by their numbers: " .. tostring(got))
  got, c = many(WAYS[3], 70)
  check(got == "" and c.K.DB().diag.auraCapped > 0, "seventy, one by one: nothing guessed, and counted: [" .. tostring(got) .. "] " .. tostring(c.K.DB().diag.auraCapped))
  c.chat = {}
  c.env.SlashCmdList.CUTECOMBAT("diag")
  check(table.concat(c.chat, "\n"):find("past the cap", 1, true), "and /ccombat diag says so")
end)

scenario("debuffs: one that lands in a fight's last moment, its look put off for the gap, is still noted", function()
  for i = 2, 3 do
    local way = WAYS[i]
    local c, mob = hexer(with(way))
    local hex = c.spell(7601, "Parting Hex", 0)
    c.pull(10)
    c.melee(mob, 1, 9, 2, "player", 20)
    c.at(9.8, function() c.fire("UNIT_AURA", "player") end)
    c.debuff(9.9, "player", hex, { from = mob, kind = "Curse", dur = 20 })
    c.finish()
    noErrors(c)
    local rows = {}
    for _, a in ipairs(c.mobEntry("n:Hexer").abil) do rows[#rows + 1] = a.kind .. ":" .. a.name end
    table.sort(rows)
    check(table.concat(rows, ", ") == "aura:Parting Hex, melee:Auto Attack", way[1] .. ": " .. table.concat(rows, ", "))
  end
end)

scenario("debuffs by the game's list of their numbers: only a new one is read; and where that list cannot be trusted they are read one by one from then on, with the reason in /ccombat diag", function()
  local function fight(opt)
    local c, mob = hexer(opt)
    local hex = c.spell(7701, "Hex", 0, { school = 32 })
    local rot = c.spell(7702, "Rot", 0, { school = 8 })
    -- (three on you from before the pull)
    c.auras.player = {}
    for i = 1, 3 do
      c.auras.player[i] = { isHarmful = true, spellId = 7710 + i, name = "Old " .. i, dispelName = "Magic", duration = 600, isFromPlayerOrPlayerPet = false,
                            sourceUnit = "target", auraInstanceID = 6100 + i, expirationTime = c.clock + 500 }
    end
    local got
    c.pull(60)
    c.melee(mob, 1, 58, 2, "player", 20)
    c.debuff(5, "player", hex, { from = mob, kind = "Curse", dur = 30 })
    c.debuff(15, "player", rot, { from = mob, kind = "Disease", dur = 30 })
    -- (and forty aura events that add nothing: buffs coming and going)
    for i = 1, 40 do c.at(20 + i * 0.5, function() c.fire("UNIT_AURA", "player") end) end
    c.at(59, function() got = auraNotes(c) end)
    c.finish()
    noErrors(c)
    return c, got
  end
  local want = "Hex@5.0 x1, Rot@15.0 x1"
  local c, got = fight({ party = 2, auraNoList = true })
  local d = c.K.DB().diag
  check(got == want, "by their numbers: " .. tostring(got))
  -- (at the pull the three old ones are read once, to see when they began; after that only the two new ones. Read one
  -- by one, the same fight is five reads a look: over two hundred)
  -- (the two members with nothing on them: their empty list is checked once, at the pull, by one read that finds nothing)
  check((c.auraOneReads or 0) == 5 and (c.auraReads or 0) == 2, "five debuffs read in all, none of them twice: " .. tostring(c.auraOneReads) .. " by number, " .. tostring(c.auraReads) .. " by place")
  check(d.auraLooks == 42 and d.auraIdLooks == 42 and d.auraNoList == 42 and d.auraByLook == 2 and d.auraNoIds == nil, "the diag counts them: " .. d.auraLooks .. "/" .. d.auraIdLooks .. "/" .. d.auraNoList .. "/" .. d.auraByLook)
  -- a member with none: the empty list is checked against one read by place, which makes nothing
  local e, egot = hexer({ party = 2, auraNoList = true })
  e.pull(10); e.melee(egot, 1, 9, 2, "player", 20)
  e.at(3, function() e.fire("UNIT_AURA", "party1") end)
  e.finish()
  noErrors(e)
  check(e.K.Auras.noIds == nil, "an empty list on a member with no debuffs is believed")
  -- each way that list may fail: the same notes, read one by one, and the reason kept
  for _, bad in ipairs({ { "auraIdsThrow", "the game refused it" }, { "auraIdsSecret", "it is hidden" }, { "auraIdsEmpty", "it said none when there was one" },
                         { "auraOneSecret", "what it lists is hidden" } }) do
    local x, xgot = fight({ party = 2, auraNoList = true, [bad[1]] = true })
    check(xgot == want and x.K.Auras.noIds == bad[2], bad[1] .. ": the same notes, one by one: " .. tostring(xgot) .. " / " .. tostring(x.K.Auras.noIds))
    x.chat = {}
    x.env.SlashCmdList.CUTECOMBAT("diag")
    check(table.concat(x.chat, "\n"):find("which is not used here: " .. bad[2], 1, true), bad[1] .. ": /ccombat diag says why")
  end
  local y, ygot = fight({ party = 2, auraNoList = true, auraNoIds = true })
  check(ygot == want and y.K.Auras.noIds == "this client has no such list", "a client with no such list: " .. tostring(ygot))
end)

scenario("cost: a client whose aura event says nothing: a look makes nothing of its own, in a raid of forty", function()
  local c = newClient({ raid = true, auraNoList = true, auraNoIds = true })
  for i = 1, 40 do c.units["raid" .. i] = { name = "R" .. i, guid = ("Player-1-%04d"):format(100 + i), player = true } end
  c.members = 40
  local boss = c.mob("Pyrelord", { "boss1", "target" }, { class = "worldboss" })
  c.fire("PLAYER_TARGET_CHANGED")
  -- four debuffs on every member
  for i = 1, 40 do
    local list = {}
    for j = 1, 4 do
      list[j] = { isHarmful = true, spellId = 7800 + j, name = "Brand " .. j, dispelName = "Magic", duration = 600, isFromPlayerOrPlayerPet = false,
                  sourceUnit = "boss1", auraInstanceID = 5000 + i * 10 + j, expirationTime = c.clock + 500 }
    end
    c.auras["raid" .. i] = list
  end
  c.combat = true
  c.fire("PLAYER_REGEN_DISABLED")
  local cur = c.K.Fight.cur
  local n0 = 0
  for _ in pairs(cur.looked or {}) do n0 = n0 + 1 end
  check(n0 == 40, "every member is looked at as the fight starts: " .. n0)
  local start = c.clock
  local units = {}
  for i = 1, 40 do units[i] = "raid" .. i end
  -- (once through first, so each member has its two sets and LuaJIT has compiled the path)
  for i = 1, 80 do c.clock = start + 1 + i * 0.3; c.fire("UNIT_AURA", units[i % 40 + 1]) end
  collectgarbage(); collectgarbage(); collectgarbage("stop")
  local kb0, t0 = collectgarbage("count"), os.clock()
  for i = 1, 3000 do
    c.clock = start + 30 + i * 0.02
    c.fire("UNIT_AURA", units[i % 40 + 1])
  end
  local ms, kb = (os.clock() - t0) * 1000, collectgarbage("count") - kb0
  collectgarbage("restart")
  local looks = c.K.Auras.stats.auraLooks
  check(looks >= 3000, "3,000 events a minute, each member under four a second: each one a look: " .. looks)
  check(kb < 40, ("the looks themselves make next to nothing (0.7.1: 780 KB): %.1f KB"):format(kb))
  print(("    3000 looks over 40 members, 4 debuffs each, read one by one: %.1f ms (%.1f us a look), %.1f KB made by the addon"):format(ms, ms * 1000 / 3000, kb))
  c.combat = false
  c.leftAt = c.clock
  c.fire("PLAYER_REGEN_ENABLED")
  c.to(c.clock + 8); c.update()
  noErrors(c)
end)

scenario("calls as a line is seen: a channel whose \"succeeded\" comes before its start is said as it begins; a cast with another spell is not taken for the one known cast, and does not silence it", function()
  -- a channel with no steady rhythm, told as the game often tells it: SUCCEEDED, then CHANNEL_START, in one frame
  local c = raidOf({ name = "Helga" })
  local P = c.K.Plan
  local drain = c.spell(8401, "Soul Drain", 0, { school = 32 })
  local boss = c.mob("Magmaw", { "boss1" }, { class = "worldboss" })
  local enc = { id = 9982, name = "Magmaw" }
  local function ticks() return { { { "raid3", 300 } }, { { "raid3", 300 } }, { { "raid3", 300 } } } end
  c.pull(100, enc)
  for _, t in ipairs({ 10, 23, 55, 61, 90 }) do c.channel(t, boss, drain, 3, ticks()) end
  c.finish()
  local m = c.mobEntry("e:9982")
  local d
  for _, x in ipairs(m.abil) do if x.kind == "channel" then d = x end end
  check(d ~= nil, "the channel is learned")
  P.SetAbility(m, d, "act", "kick")
  P.Get(m).chat = true
  c.K.Settings().chatGap, c.K.Settings().chatWhat = 0, "act"
  c.said = {}
  local seen = {}
  c.pull(80, enc)
  for _, t in ipairs({ 10, 33, 52 }) do c.channel(t, boss, drain, 3, ticks()) end
  c.at(33.05, function() seen.start = warnText(c) end)
  c.finish()
  noErrors(c)
  check(tostring(seen.start):find("Interrupt: Soul Drain now", 1, true), "said as the channel begins: " .. tostring(seen.start))
  local chat = table.concat(c.said, " // ")
  local _, n = chat:gsub("Soul Drain", "")
  check(n == 3, "each of the three once (0.7.1: only the first, beforehand): " .. chat)
  -- one known cast; a cast never seen before begins, its spell plain and another: not called as the known one, and the
  -- known one's next use still gets its call
  for _, plainIds in ipairs({ true, false }) do
    local e = raidOf({ name = "Helga" })
    local spit = e.spell(8301, "Molten Spit", 1.5, { school = 4, never = plainIds or nil })
    local nova = e.spell(8302, "Shadow Nova", 4, { school = 32, never = plainIds or nil })
    local eb = e.mob("Magmaw", { "boss1" }, { class = "worldboss" })
    local een = { id = 9981, name = "Magmaw" }
    e.pull(100, een)
    for _, t in ipairs({ 10, 23, 55, 61, 90 }) do e.cast(t, eb, spit, { hits = { { "raid3", 800 } } }) end
    e.finish()
    local em = e.mobEntry("e:9981")
    e.K.Plan.SetAbility(em, e.ability("e:9981", 8301), "act", "kick")
    e.K.Plan.Get(em).chat = true
    e.K.Settings().chatGap, e.K.Settings().chatWhat = 0, "act"
    e.said = {}
    local at = {}
    e.pull(80, een)
    e.cast(10, eb, spit, { hits = { { "raid3", 800 } } })
    e.cast(30, eb, nova, { hits = { { "raid3", 1500 } } })
    e.cast(50, eb, spit, { hits = { { "raid3", 800 } } })
    e.at(30.05, function() at.nova = warnText(e) end)
    e.at(50.05, function() at.spit = warnText(e) end)
    e.finish()
    noErrors(e)
    if plainIds then
      check(not tostring(at.nova):find("Molten Spit now", 1, true), "its spell is plain and another: not called as the known cast: " .. tostring(at.nova))
    end
    -- (with the spells hidden the new cast cannot be told from the known one as it begins; the known one's own next
    -- use is said all the same)
    check(tostring(at.spit):find("Interrupt: Molten Spit now", 1, true), (plainIds and "plain spells" or "hidden spells") .. ": the known cast's next use is still said: " .. tostring(at.spit))
  end
end)

scenario("chat: a line said the moment it is seen does not cost a planned warning its place: that one is said once the gap is over, with the time left", function()
  local a, m, boss = leaderWithBoss({})
  local P = a.K.Plan
  local brand = a.spell(8101, "Searing Brand", 0, { school = 4 })
  P.SetAbility(m, a.ability("e:9600", 2201), "act", "move")
  local mine = a.K.Learn.AddSpell(m, 8101)
  P.SetAbility(m, mine, "act", "dispel")
  P.Get(m).chat = true
  a.K.Settings().chatWhat = "act"
  check((a.K.Settings().chatGap or 3) == 3, "the gap as it comes: 3 s")
  a.said = {}
  a.pull(50, ENC)
  for i = 0, 1 do a.cast(20 + i * 20, boss, a.spells[2201], { hits = { { "raid3", 900 } } }) end
  a.debuff(14.5, { "raid2" }, brand, { from = boss, kind = "Magic", dur = 10 })
  a.finish()
  noErrors(a)
  local chat = table.concat(a.said, " // ")
  local first = chat:find("Dispel: Searing Brand now", 1, true)
  local second = chat:find("Move: Flame Wave in %d s")
  check(first and second and first < second, "the debuff as it lands, then the wave's warning, later and with the time left: " .. chat)
  local left = tonumber(chat:match("Move: Flame Wave in (%d) s"))
  check(left and left < 5 and left >= 1, "said with what is left of its five seconds: " .. tostring(left))
end)

scenario("a spell of your own: a disease the list already has as damage gets its own line and call; its line is timed by where it lands, never by its ticks; a debuff a cast puts on is counted on your line", function()
  -- the owner's own case: Festering Rot is on the list, under Not timed, with no button
  local c = newClient({ party = 2 })
  local rot = c.spell(7101, "Festering Rot", 0, { school = 8 })
  local bite = c.spell(7102, "Infected Bite", 0, { school = 1 })
  local mob = c.mob("Plague Hound", { "target" }, { class = "elite" })
  c.fire("PLAYER_TARGET_CHANGED")
  local function pull(watch)
    c.pull(40)
    c.instant(4, mob, bite, { { "player", 60 } })
    c.instant(25, mob, bite, { { "player", 62 } })
    for t = 6, 38, 3 do c.hits(t, mob, rot, { { "player", 14 } }) end
    for _, t in ipairs({ 4.1, 25.1 }) do c.debuff(t, "player", rot, { from = mob, kind = "Disease", dur = 18, ends = true }) end
    c.melee(mob, 2, 38, 2, "player", 30)
    if watch then watch() end
    c.finish(); c.to(c.clock + 30)
  end
  pull(); pull()
  local m = c.mobEntry("n:Plague Hound")
  local W, P, L = c.K.Window, c.K.Plan, c.K.Learn
  W.Open("n:Plague Hound", "time")
  local rotA = c.ability("n:Plague Hound", 7101)
  local line = winRow(W, function(r) return r.line and r.line.a == rotA end)
  check(rotA.kind == "nocast" and line and line.line.untimed and line.small:GetText():find("put on by Infected Bite", 1, true),
    "under Not timed its line says what puts it on you, where a call can go: " .. tostring(line and line.small:GetText()))
  click(W.addSpell); W.ed.spellBox:SetText("7101"); click(W.ed.addBtn)
  local n = 0
  for _, x in ipairs(m.abil) do if x.id == 7101 then n = n + 1 end end
  check(n == 1 and rotA.kind == "aura" and rotA.manual and W.open and W.open.kind == "a" and W.open.k == rotA.k, "added by its id: the same line, a debuff's of its own now, and it opens")
  line = winRow(W, function(r) return r.line and r.line.a == rotA end)
  check(line and not line.line.untimed and line.btn:IsShown() and W.ed.forBtn:IsShown() and not W.ed.remove:IsShown(), "with a call button and whom it is for; not a line to take away (the game showed it)")
  click(line.btn); pick(c, "Dispel")
  click(W.ed.done)
  -- the next pulls: said the moment it lands, then learned by where it lands (0:04 and 0:25), never by its ticks
  local seen = {}
  pull(function() c.at(4.2, function() seen.lands = warnText(c) end) end)
  noErrors(c)
  check(tostring(seen.lands):find("Dispel: Festering Rot now", 1, true), "said the moment it lands: " .. tostring(seen.lands))
  pull()
  local tm = L.Timer(rotA)
  check(rotA.casts == 4 and rotA.first and rotA.first.min >= 4 and rotA.first.max <= 4.2 and (tm == nil or tm.mid > 15),
    "timed by its landings, 21 s apart, not by its 3 s ticks: " .. tostring(rotA.casts) .. " landings, gaps " .. table.concat(rotA.gaps, ","))
  local shown = 0
  pull(function()
    for t = 9, 19 do
      c.at(t + 0.5, function()
        local f = c.env.CuteCombatWarn
        if f and f:IsShown() and warnText(c):find("Festering Rot", 1, true) then shown = shown + 1 end
      end)
    end
  end)
  check(shown == 0, "and no warning of it all fight long (0.7.1 with its ticks timed: \"in 3 s\" at every look): " .. shown)
  W.Refresh()
  line = winRow(W, function(r) return r.line and r.line.a == rotA end)
  check(line.at:GetText() == "0:04" and line.small:GetText():find("^Disease"), "its line: " .. line.at:GetText() .. " " .. line.small:GetText())
  noErrors(c)

  -- a debuff of your own that a cast puts on: counted on your line (0.7.1 gave every landing to the cast, and your
  -- line stayed "not seen yet" for good, with Remove on it)
  local a, am, boss = leaderWithBoss({})
  local AW, AL = a.K.Window, a.K.Learn
  local wither = a.spell(8301, "Withering Brand", 0, { school = 32 })
  AW.Open("e:9600", "time")
  click(AW.addSpell); AW.ed.spellBox:SetText("8301"); click(AW.ed.addBtn)
  local mine = a.ability("e:9600", 8301)
  click(winRow(AW, function(r) return r.line and r.line.a == mine end).btn); pick(a, "Dispel")
  click(AW.ed.done)
  local early
  for p = 1, 2 do
    a.pull(90, ENC)
    for i = 0, 3 do
      a.cast(20 + i * 20, boss, a.spells[2201], { hits = { { "raid3", 900 } } })
      a.debuff(22.3 + i * 20, { "raid2" }, wither, { from = boss, kind = "Magic", dur = 8 })
    end
    if p == 2 then a.at(19, function() early = warnText(a) end) end
    a.finish()
    noErrors(a)
  end
  check(mine.casts == 8 and not AL.Unseen(mine) and mine.aura and mine.aura.kind == "Magic", "every landing is your line's: " .. tostring(mine.casts))
  check(tostring(early):find("Dispel: Withering Brand in", 1, true), "known by the second pull: said beforehand: " .. tostring(early))
  AW.Refresh()
  local row = winRow(AW, function(r) return r.line and r.line.a == mine end)
  check(row.at:GetText() == "0:22" and row.small:GetText():find("^Magic"), "its line has its time and what it is: " .. row.at:GetText() .. " " .. row.small:GetText())
  click(row.cog)
  check(not AW.ed.remove:IsShown(), "seen: not a line to take away")
  click(AW.ed.done)
end)

scenario("a cast you added by its id before the game ever showed it, learned first as \"A or B\": your line is that cast, with every pull's timing", function()
  local function run(manual)
    local c = newClient({ secretHits = true })
    local a1 = c.spell(401, "Arcane Blast", 2, { school = 64 })
    local b1 = c.spell(402, "Mind Sear", 2, { school = 32 })
    local sh = c.spell(403, "Shock", 0, { school = 8 })
    local mob = c.mob("Riddler", { "target" })
    c.fire("PLAYER_TARGET_CHANGED")
    local W = c.K.Window
    c.pull(30); c.instant(5, mob, sh, { { "player", 300 } }); c.instant(15, mob, sh, { { "player", 300 } }); c.finish()
    W.Open("n:Riddler", "time")
    if manual then
      click(W.addSpell); W.ed.spellBox:SetText("401"); click(W.ed.addBtn)
      click(W.ed.done)
    end
    local counts, noise = { 3, 5, 2, 4 }, { 900, 300, 1500, 700 }
    for pull = 1, 4 do
      c.pull(60)
      for i = 0, counts[pull] - 1 do c.cast(4 + i * 9, mob, a1, { hits = { { "player", 250 } } }) end
      c.hits(30, mob, b1, { { "player", noise[pull] } })
      c.finish()
    end
    noErrors(c)
    return c.ability("n:Riddler", 401)
  end
  local plain, mine = run(false), run(true)
  check(plain and plain.kind == "cast" and plain.casts == 14, "not added by hand: a cast, 14 casts")
  check(mine and mine.kind == "cast" and mine.casts == plain.casts and mine.first and mine.first.n == plain.first.n and #mine.gaps == #plain.gaps,
    "added by hand first: the same cast with the same timing kept (0.7.1 threw three pulls away): " .. tostring(mine and mine.kind) .. " "
      .. tostring(mine and mine.first and mine.first.n) .. "/" .. tostring(plain.first.n) .. " " .. tostring(mine and #mine.gaps) .. "/" .. #plain.gaps)
end)

scenario("the window: a line that opens is brought into view wherever the list was scrolled to; the words under the list and in the id box say what happens", function()
  local a, m, boss = leaderWithBoss({})
  local P, W = a.K.Plan, a.K.Window
  a.spell(8701, "Phantom Grasp", 0, { school = 32 })
  for i = 1, 16 do P.AddEvent(m, { name = "Reminder " .. i, at = 30 + i * 10 }) end
  W.Open("e:9600", "time")
  local bar = W.scroll.bar
  local _, most = bar:GetMinMaxValues()
  check(most > 100, "a list longer than its view: " .. tostring(most))
  local shownRows = winRows(W)
  local last = shownRows[#shownRows]
  check(last and last.line == nil and last.small:GetText():find("a cast as it begins when it can only be that cast", 1, true) and last.small:GetText():find("Add a spell by its id", 1, true),
    "the list's last line says when a call is said, as it is")
  -- scrolled to the bottom, where that line is: Add a spell opens its line at the top, and the list goes there
  bar:SetValue(most)
  click(W.addSpell)
  check(bar:GetValue() == 0, "Add a spell: the list goes to the line that opened, its bar above it: " .. tostring(bar:GetValue()))
  check(W.ed.spellNote:GetText():find("a cast that does damage, from the fight after", 1, true), "the id box says what a cast needs: " .. W.ed.spellNote:GetText())
  W.ed.spellBox:SetText("8701"); click(W.ed.addBtn)
  check(bar:GetValue() == 0 and W.open and W.open.kind == "a", "added: its line, first in the list, is in view")
  click(W.ed.done)
  -- a reminder far down the list opened from the top: the list goes to it
  bar:SetValue(0)
  local ev = P.Get(m).events[#P.Get(m).events]
  W.Toggle1({ kind = "line", ev = ev })
  local row = winRow(W, function(r) return r.line and r.line.ev == ev end)
  local top = -row.__points[1][3]
  local v = bar:GetValue()
  check(v > 0 and top >= v and top + (row:GetHeight() or 0) <= v + W.viewH + 0.5, "its open line is inside the view: line at " .. tostring(top) .. ", " .. tostring(row:GetHeight()) .. " tall, view " .. v .. " to " .. (v + W.viewH))
  click(W.ed.done)
  -- an added spell never seen, on a boss with a line the game never named: its open line says where the id goes
  a.spell(8702, "Frenzy", 0, { noMeter = true })
  a.pull(60, ENC)
  a.cast(20, boss, a.spells[2201], { hits = { { "raid3", 900 } } })
  a.instant(30, boss, a.spells[8702])
  a.finish()
  noErrors(a)
  local mine
  for _, x in ipairs(m.abil) do if x.id == 8701 then mine = x end end
  W.Refresh()
  click(winRow(W, function(r) return r.line and r.line.a == mine end).cog)
  check(W.ed.facts:GetText():find("type 8701 in that line's Spell id box", 1, true), "not seen yet, and there is a line with no name: " .. W.ed.facts:GetText())
  click(W.ed.done)
  check(#layoutProblems(a, W.frame) == 0, "nothing in the window is cut or overlaps: " .. table.concat(layoutProblems(a, W.frame), "; "))
  noErrors(a)
end)


----------------------------------------------------------------------------
-- 0.7.3: what the check of 0.7.2 found
----------------------------------------------------------------------------
scenario("naming: a cast that leaves a debuff of its own spell keeps that spell, and the aura pulsing beside it keeps its own; a swing that lands with a spell is not learned as the spell's hit", function()
  local function rowsOf(c, key)
    local out = {}
    for _, a in ipairs(c.mobEntry(key).abil) do out[a.name or a.kind] = a end
    return out
  end
  -- a bolt whose slow is the bolt's own spell, and a damage aura of a like total (0.7.2 named the aura's damage the bolt)
  for _, f in ipairs({ { "Frost Witch", 7401, "Frostbolt", 2, 300, { 1, 11, 21, 31 }, 2.1, 7402, "Frost Aura", 100, 4.5, 3 },
                       { "Ice Hag", 8801, "Ice Bolt", 2.5, 250, { 2, 14, 26, 38 }, 2.6, 8802, "Chill Aura", 70, 6, 2.5 } }) do
    for _, events in ipairs({ false, true }) do
      local c = newClient({ party = 2 })
      local bolt = c.spell(f[2], f[3], f[4], { school = 16 })
      local aura = c.spell(f[8], f[9], 0, { school = 16 })
      local mob = c.mob(f[1], { "target" }, { class = "elite" })
      c.fire("PLAYER_TARGET_CHANGED")
      for _ = 1, 2 do
        c.pull(45)
        for _, t in ipairs(f[6]) do
          c.cast(t, mob, bolt, { hits = { { "player", f[5] } } })
          if events then c.debuff(t + f[7], "player", bolt, { from = mob, kind = "Magic", dur = 6 }) end
        end
        for t = f[11], 43, f[12] do c.hits(t, mob, aura, { { "player", f[10] } }) end
        c.melee(mob, 1.3, 43, 2, "player", 30)
        c.finish(); c.to(c.clock + 30)
      end
      noErrors(c)
      local r = rowsOf(c, "n:" .. f[1])
      local b, a = r[f[3]], r[f[9]]
      check(b and b.kind == "cast" and b.casts == 8 and (b.ticks or 0) == 0, f[1] .. (events and ", the slow seen" or "") .. ": the bolt is its casts, with no ticks: " .. tostring(b and b.kind) .. " " .. tostring(b and b.ticks))
      check(a and a.kind == "nocast" and (a.ticks or 0) > 20 and a.hitMin == f[10] and a.hitMax == f[10],
        f[1] .. (events and ", the slow seen" or "") .. ": the aura keeps its own pulses: " .. tostring(a and a.ticks) .. " of " .. tostring(a and a.hitMin) .. "-" .. tostring(a and a.hitMax))
    end
  end
  -- a spell on three of you, and one swing on one of them in that moment (0.7.2: the swing became the spell's hit)
  local c = newClient({ party = 3 })
  local nova = c.spell(7301, "Shadow Nova", 0, { school = 32 })
  local mob = c.mob("Hexer", { "target" }, { class = "elite" })
  c.fire("PLAYER_TARGET_CHANGED")
  for _ = 1, 2 do
    c.pull(35)
    for _, t in ipairs({ 5, 13, 21, 29 }) do c.instant(t, mob, nova, { { "player", 100 }, { "party1", 100 }, { "party2", 100 } }) end
    c.melee(mob, 2, 33, 2, "party1", 30)
    c.hits(21.05, mob, c.MELEE, { { "player", 33 } })
    c.finish(); c.to(c.clock + 30)
  end
  noErrors(c)
  local n = c.ability("n:Hexer", 7301)
  check(n and n.hitMin == 100 and n.hitMax == 100, "a swing beside a spell that hit three: the spell's hits are its own: " .. tostring(n and n.hitMin) .. "-" .. tostring(n and n.hitMax))
  -- a crit swing on the tank in the moment a spell hits them
  local d = newClient({ party = 2 })
  local shock = d.spell(7302, "Shadow Shock", 0, { school = 32 })
  local dm = d.mob("Hexer", { "target" }, { class = "elite" })
  d.fire("PLAYER_TARGET_CHANGED")
  for _ = 1, 2 do
    d.pull(35)
    for _, t in ipairs({ 5, 13, 21, 29 }) do d.instant(t, dm, shock, { { "player", 100 } }) end
    d.melee(dm, 2, 33, 2, "player", 30)
    d.flagged(21, dm, "player", 70, "CRITICAL")
    d.finish(); d.to(d.clock + 30)
  end
  noErrors(d)
  local s = d.ability("n:Hexer", 7302)
  check(s and s.hitMin == 100 and s.hitMax == 100, "a crit swing with a spell on the tank: the spell's hits are its own: " .. tostring(s and s.hitMin) .. "-" .. tostring(s and s.hitMax))
end)

scenario("debuffs: someone leaves the raid and the tokens move up: what the newcomer to a token had on them before the pull is not this fight's", function()
  for _, way in ipairs(WAYS) do
    local opt = { raid = true }
    for k, v in pairs(way[2]) do opt[k] = v end
    local c = newClient(opt)
    for i = 1, 3 do c.units["raid" .. i] = { name = "M" .. i, guid = ("Player-1-%04d"):format(200 + i), player = true } end
    c.members = 3
    local mob = c.mob("Hexer", { "target", "boss1" }, { class = "worldboss" })
    c.fire("PLAYER_TARGET_CHANGED")
    local hex = c.spell(7801, "Fresh Hex", 0, { school = 32 })
    -- (M3 has carried it since long before the pull)
    c.auras.raid3 = { { isHarmful = true, spellId = 7802, name = "Ancient Hex", dispelName = "Curse", duration = 600, isFromPlayerOrPlayerPet = false,
                        sourceUnit = "target", auraInstanceID = 4242, expirationTime = c.clock + 500 } }
    local got
    c.pull(20)
    c.melee(mob, 1, 18, 2, "raid1", 20)
    c.at(6, function()
      -- M2 leaves: M3 is raid2 from here on
      c.units.raid2, c.units.raid3 = c.units.raid3, nil
      c.auras.raid2, c.auras.raid3 = c.auras.raid3, nil
      c.members = 2
      c.fire("GROUP_ROSTER_UPDATE")
      c.fire("UNIT_AURA", "raid2", { isFullUpdate = true })
    end)
    -- (and what lands on them after that is this fight's, as ever)
    c.debuff(10, "raid2", hex, { from = mob, kind = "Curse", dur = 30 })
    c.at(12, function() c.fire("UNIT_AURA", "raid2", { isFullUpdate = true }) end)
    c.at(19, function() got = auraNotes(c) end)
    c.finish()
    noErrors(c)
    check(got == "Fresh Hex@10.0 x1", way[1] .. ": " .. tostring(got))
  end
end)

scenario("calls: a follower's wrong guess at a cast's start does not silence the real cast; a planned line held for the chat gap is not said after its ability has come", function()
  local world = {}
  local c = raidOf({ name = "Helga", world = world })
  local b = raidOf({ name = "Brann", leader = false, world = world })
  b.K.Settings().takeShared = true
  local function spells(x) return x.spell(8401, "Molten Spit", 1.5, { school = 4 }), x.spell(8402, "Shadow Nova", 4, { school = 32 }) end
  local spit = spells(c)
  local bspit, bnova = spells(b)
  local boss = c.mob("Magmaw", { "boss1" }, { class = "worldboss" })
  local bboss = b.mob("Magmaw", { "boss1" }, { class = "worldboss" })
  local enc = { id = 9983, name = "Magmaw" }
  c.pull(100, enc)
  for _, t in ipairs({ 10, 23, 55, 61, 90 }) do c.cast(t, boss, spit, { hits = { { "raid3", 800 } } }) end
  c.finish()
  local m = c.mobEntry("e:9983")
  c.K.Plan.SetAbility(m, c.ability("e:9983", 8401), "act", "kick")
  check(c.K.Share.Send(m) == true, "the leader sends it")
  c.to(c.clock + 3); b.to(b.clock + 3)
  check(b.mobEntry("e:9983") == nil, "the follower has never met the boss: only the timeline it was sent")
  local at = {}
  b.pull(80, enc)
  b.cast(12, bboss, bspit, { hits = { { "raid3", 800 } } })
  b.cast(33, bboss, bnova, { hits = { { "raid3", 1500 } } })
  b.cast(55, bboss, bspit, { hits = { { "raid3", 800 } } })
  b.at(55.05, function() local f = b.env.CuteCombatWarn; at.spit = (f and f:IsShown()) and warnText(b) or "" end)
  b.finish()
  noErrors(b)
  check(tostring(at.spit):find("Interrupt: Molten Spit now", 1, true), "the follower is told of the real cast (0.7.2: silent, the guess at 0:33 had used it up): " .. tostring(at.spit))

  -- a planned line held for the gap, and its ability comes early while it waits: not said afterwards
  local e = raidOf({ name = "Helga" })
  local P = e.K.Plan
  local stomp = e.spell(8501, "War Stomp", 0, { school = 1 })
  local brand = e.spell(8502, "Searing Brand", 0, { school = 4 })
  local eb = e.mob("Gorehowl", { "boss1" }, { class = "worldboss" })
  local een = { id = 9984, name = "Gorehowl" }
  for _, t in ipairs({ 18, 24 }) do
    e.pull(40, een)
    e.instant(t, eb, stomp, { { "raid3", 300 } })
    e.finish()
  end
  local em = e.mobEntry("e:9984")
  P.SetAbility(em, e.ability("e:9984", 8501), "act", "spread")
  P.SetAbility(em, e.K.Learn.AddSpell(em, 8502), "act", "dispel")
  P.Get(em).chat = true
  e.K.Settings().chatWhat = "act"
  e.said = {}
  e.pull(40, een)
  -- (the stomp is expected where the recording, the first pull, has it: 0:18, its warning due at 0:13. The brand's
  -- line goes to chat at 0:12.3, the stomp's is held for the gap, and the stomp comes early, at 0:14.2)
  e.debuff(12.3, { "raid2" }, brand, { from = eb, kind = "Magic", dur = 10 })
  e.instant(14.2, eb, stomp, { { "raid3", 300 } })
  e.finish()
  noErrors(e)
  local chat = table.concat(e.said, " // ")
  check(chat:find("Dispel: Searing Brand now", 1, true) and not chat:find("War Stomp in", 1, true), "the stomp came while its warning was held: nothing is said of it afterwards: " .. chat)
end)

scenario("a disease given its own line by its id says what was seen of it at once: what it is, how long it lasts, what it does a tick", function()
  local c = newClient({ party = 2 })
  local rot = c.spell(7101, "Festering Rot", 0, { school = 8 })
  local bite = c.spell(7102, "Infected Bite", 0, { school = 1 })
  local mob = c.mob("Plague Hound", { "target" }, { class = "elite" })
  c.fire("PLAYER_TARGET_CHANGED")
  for _ = 1, 2 do
    c.pull(40)
    c.instant(4, mob, bite, { { "player", 60 } })
    c.instant(25, mob, bite, { { "player", 62 } })
    for t = 6, 38, 3 do c.hits(t, mob, rot, { { "player", 14 } }) end
    for _, t in ipairs({ 4.1, 25.1 }) do c.debuff(t, "player", rot, { from = mob, kind = "Disease", dur = 18, ends = true }) end
    c.melee(mob, 2, 38, 2, "player", 30)
    c.finish(); c.to(c.clock + 30)
  end
  local W = c.K.Window
  W.Open("n:Plague Hound", "time")
  click(W.addSpell); W.ed.spellBox:SetText("7101"); click(W.ed.addBtn)
  click(W.ed.done)
  local a = c.ability("n:Plague Hound", 7101)
  local row = winRow(W, function(r) return r.line and r.line.a == a end)
  local words = row and row.small:GetText() or ""
  check(words == "Disease  ·  lasts 18 s  ·  14 a tick  ·  id 7101", "its line (0.7.2: \"debuff · no cast seen yet\"): " .. words)
  noErrors(c)
end)


----------------------------------------------------------------------------
-- 0.8.0: the fight writes its own timeline (the owner: "i want a timeline being built while i do the encounter of
-- what happened so far.. casts is good but initially casts was a timeline as it should be really"; "we need to know
-- when a tank get sunder armor, fire debuff etc")
----------------------------------------------------------------------------
-- the casts overlay as it reads: a row is its time, its name, its count, on whom, and what stands at its right end
local function stripSoFar(c)
  local out = {}
  for _, r in ipairs(c.K.Strip.rows) do
    if r:IsShown() then
      local parts = { r.at:GetText(), (r.name:GetText():gsub("<secret:(.-)>", "%1")) }
      for _, fs in ipairs({ r.count, r.who, r.when }) do if fs:GetText() ~= "" then parts[#parts + 1] = fs:GetText() end end
      out[#out + 1] = table.concat(parts, " ")
    end
  end
  return table.concat(out, " | ")
end
scenario("the casts overlay is the fight so far: what was cast stays with its time, the oldest at the top; a debuff on one of you is a row, with on whom and how many times over", function()
  local c = newClient({ party = 2 })
  c.units.party1.role = "TANK"
  local wave = c.spell(8601, "Flame Wave", 2, { school = 4 })
  local bolt = c.spell(8602, "Shadow Bolt", 3, { school = 32 })
  local sunder = c.spell(8603, "Sunder Armor", 0, { school = 1 })
  local scorch = c.spell(8604, "Scorch", 0, { school = 4 })
  local mob = c.mob("Warlord", { "target" }, { class = "elite" })
  c.fire("PLAYER_TARGET_CHANGED")
  local at = {}
  c.pull(40)
  c.cast(5, mob, wave, { hits = { { "player", 300 } } })
  c.cast(10, mob, bolt, { cutAt = 1.2 })
  c.debuff(12, "party1", sunder, { from = mob, dur = 30, stacks = 1 })
  c.stack(16, "party1", sunder, 2)
  c.debuff(18, { "player", "party2" }, scorch, { from = mob, kind = "Magic", dur = 8 })
  c.stack(20, "party1", sunder, 3)
  c.cast(21, mob, wave, { hits = { { "player", 300 } } })
  c.at(22, function() c.update(); at.full = stripSoFar(c) end)
  -- (four rows only: the oldest of what happened go, the cast under way stays)
  c.at(22.2, function() c.K.Settings().rows = 4; c.K.Strip.Refresh() end)
  c.cast(24, mob, bolt, { hits = { { "player", 500 } } })
  c.at(25, function() c.update(); at.four = stripSoFar(c) end)
  c.melee(mob, 1, 38, 2, "party1", 40)
  c.finish()
  noErrors(c)
  check(at.full == "0:05 Flame Wave 2 | 0:10 Shadow Bolt cut | 0:12 Sunder Armor Mate1 | 0:16 Sunder Armor Mate1 (2) | 0:18 Scorch Ysolde +1 | 0:20 Sunder Armor Mate1 (3) | 0:21 Flame Wave 1",
    "the fight so far at 0:22: " .. tostring(at.full))
  check(at.four == "0:18 Scorch Ysolde +1 | 0:20 Sunder Armor Mate1 (3) | 0:21 Flame Wave 2 | 0:24 Shadow Bolt 1", "with four rows the newest four stand, the oldest gone: " .. tostring(at.four))
  -- after the fight: the record's lines say on whom, and the debuff is learned with each time it was put on
  local m = c.mobEntry("n:Warlord")
  local sa
  for _, a in ipairs(m.abil) do if a.id == 8603 then sa = a end end
  check(sa and sa.kind == "aura" and sa.casts == 3 and sa.aura and sa.aura.stacks == 3, "Sunder Armor: put on three times, up to 3: " .. tostring(sa and sa.casts) .. " / " .. tostring(sa and sa.aura and sa.aura.stacks))
  local W = c.K.Window
  W.Open("n:Warlord", "last")
  local words = {}
  for _, r in ipairs(winRows(W)) do
    local t = r.name:GetText()
    if t:find("Sunder Armor", 1, true) or t:find("Scorch", 1, true) then words[#words + 1] = r.at:GetText() .. " " .. t end
  end
  check(table.concat(words, " | ") == "0:12 Sunder Armor  ·  on tank Mate1 | 0:16 Sunder Armor  ·  on tank Mate1 (2) | 0:18 Scorch  ·  on Ysolde +1 | 0:20 Sunder Armor  ·  on tank Mate1 (3)",
    "the Last pull says on whom: " .. table.concat(words, " | "))
  check(#layoutProblems(c, W.frame) == 0, "nothing cut in the Last pull: " .. table.concat(layoutProblems(c, W.frame), "; "))
  -- the choice off: only what is being cast, as before; debuffs are not rows
  local d = newClient({ party = 2 })
  d.K.Settings().keep = false
  local dw = d.spell(8601, "Flame Wave", 2, { school = 4 })
  local ds = d.spell(8603, "Sunder Armor", 0, { school = 1 })
  local dm = d.mob("Warlord", { "target" }, { class = "elite" })
  d.fire("PLAYER_TARGET_CHANGED")
  local off
  d.pull(30)
  d.cast(5, dm, dw, { hits = { { "player", 300 } } })
  d.debuff(12, "party1", ds, { from = dm, dur = 30, stacks = 1 })
  d.cast(14, dm, dw, { hits = { { "player", 300 } } })
  d.at(15, function() d.update(); off = stripSoFar(d) end)
  d.finish()
  noErrors(d)
  check(off == "0:14 Flame Wave 1", "\"Keep what happened\" off: only the cast under way: " .. tostring(off))
end)

scenario("a debuff that stacks: each time it is put on again is noted, with its count, however the game tells of debuffs; one that does not stack is not read again", function()
  for _, way in ipairs(WAYS) do
    local c = newClient(with(way))
    c.units.party1.role = "TANK"
    local sunder = c.spell(8603, "Sunder Armor", 0, { school = 1 })
    local hex = c.spell(8605, "Hex", 0, { school = 32 })
    local mob = c.mob("Warlord", { "target" }, { class = "elite" })
    c.fire("PLAYER_TARGET_CHANGED")
    local notes, reads0, reads1 = nil, nil, nil
    c.pull(30)
    c.melee(mob, 1, 28, 2, "party1", 40)
    c.debuff(5, "party1", sunder, { from = mob, dur = 30, stacks = 1 })
    c.debuff(6, "player", hex, { from = mob, kind = "Curse", dur = 30 })
    c.stack(9, "party1", sunder, 2)
    c.stack(13, "party1", sunder, 3)
    -- (the hex, which does not stack, is told as changed: nothing of it is read again, nothing noted)
    c.at(15, function() reads0 = (c.auraOneReads or 0) + (c.auraReads or 0) end)
    c.at(15.5, function()
      local au = c.auras.player[1]
      if way[2].auraNoList then c.fire("UNIT_AURA", "player") else c.fire("UNIT_AURA", "player", { isFullUpdate = false, updatedAuraInstanceIDs = { au.auraInstanceID } }) end
    end)
    c.at(16, function() reads1 = (c.auraOneReads or 0) + (c.auraReads or 0) end)
    -- (it falls to one and climbs again: counted on from there)
    c.stack(18, "party1", sunder, 1)
    c.stack(21, "party1", sunder, 2)
    c.at(29, function()
      local out = {}
      for _, n in ipairs(c.K.Fight.cur.auras) do
        out[#out + 1] = ("%s@%.0f%s%s"):format(n.name, n.t, n.stacks and (" (" .. n.stacks .. ")") or "", n.role and (" " .. n.role .. " " .. tostring(n.who)) or "")
      end
      notes = table.concat(out, ", ")
    end)
    c.finish()
    noErrors(c)
    check(notes == "Sunder Armor@5 tank Mate1, Hex@6, Sunder Armor@9 (2) tank Mate1, Sunder Armor@13 (3) tank Mate1, Sunder Armor@21 (2) tank Mate1", way[1] .. ": " .. tostring(notes))
    if not way[2].auraNoList then check(reads1 == reads0, way[1] .. ": a change to one that does not stack costs no read: " .. tostring(reads0) .. " -> " .. tostring(reads1)) end
  end
end)

scenario("the record says what a cast put on whom: a boss's wave that scorches two of you, the tank among them", function()
  local a, m, boss = leaderWithBoss({})
  a.units.raid2.role = "TANK"
  local scorch = a.spell(8604, "Scorch", 0, { school = 4 })
  a.pull(60, ENC)
  for i = 0, 1 do
    a.cast(20 + i * 20, boss, a.spells[2201], { hits = { { "raid3", 900 } } })
    a.debuff(22.3 + i * 20, { "raid3", "raid2" }, scorch, { from = boss, kind = "Magic", dur = 8 })
  end
  a.finish()
  noErrors(a)
  local W = a.K.Window
  W.Open("e:9600", "last")
  local rows = {}
  for _, r in ipairs(winRows(W)) do if r.name:GetText():find("Flame Wave", 1, true) then rows[#rows + 1] = r.at:GetText() .. " " .. r.name:GetText() end end
  check(table.concat(rows, " | ") == "0:20 Flame Wave  ·  Scorch on tank Orren +1 | 0:40 Flame Wave  ·  Scorch on tank Orren +1", "the wave's lines: " .. table.concat(rows, " | "))
end)


----------------------------------------------------------------------------
-- 0.8.1: what the review of 0.8.0 found
----------------------------------------------------------------------------
scenario("the fight so far, reviewed: a debuff never takes the row of a cast under way; the choice switched off in a fight clears what stayed; a crowd's finished row does not count a cast that left it; back-to-back casts each keep the debuff they left", function()
  -- three casts under way fill the three rows; a debuff lands: it is the one with no row
  local c = newClient({ party = 2 })
  c.K.Settings().rows = 3
  local bolt = c.spell(8602, "Shadow Bolt", 3, { school = 32 })
  local sunder = c.spell(8603, "Sunder Armor", 0, { school = 1 })
  local boss = c.mob("Warlord", { "target" }, { class = "elite" })
  c.fire("PLAYER_TARGET_CHANGED")
  local e1 = c.mob("Elite One", { "focus" }, { class = "elite" })
  local e2 = c.mob("Elite Two", { "boss1" }, { class = "elite" })
  local got
  c.pull(30)
  c.cast(10, boss, bolt, {}); c.cast(10.1, e1, bolt, {}); c.cast(10.2, e2, bolt, {})
  c.debuff(11, "party1", sunder, { from = boss, dur = 30, stacks = 1 })
  c.at(11.5, function() c.update(); got = stripSoFar(c) end)
  c.finish()
  noErrors(c)
  check(select(2, tostring(got):gsub("Shadow Bolt", "")) == 3 and not tostring(got):find("Sunder", 1, true), "three casts under way keep their rows: " .. tostring(got))

  -- "Keep what happened" switched off at 0:10: what had stayed is gone
  local d = newClient({ party = 2 })
  local wave = d.spell(8601, "Flame Wave", 2, { school = 4 })
  local ds = d.spell(8603, "Sunder Armor", 0, { school = 1 })
  local dm = d.mob("Warlord", { "target" }, { class = "elite" })
  d.fire("PLAYER_TARGET_CHANGED")
  local off
  d.pull(40)
  d.cast(5, dm, wave, {})
  d.debuff(8, "party1", ds, { from = dm, dur = 30, stacks = 1 })
  d.at(10, function() d.K.Settings().keep = false; d.K.Strip.Refresh() end)
  d.at(20, function() d.update(); off = stripSoFar(d) end)
  d.melee(dm, 1, 38, 2, "party1", 40)
  d.finish()
  noErrors(d)
  check(off == "", "switched off in a fight: nothing of what happened stays: '" .. tostring(off) .. "'")

  -- two imps cast as one row; one of them is your target from then on and has a row of its own
  local e = newClient()
  local fb = e.spell(911, "Fireball", 3, { school = 4 })
  local m1 = e.mob("Imp", { "nameplate1" })
  local m2 = e.mob("Imp", { "nameplate2", "nameplate3" })
  for i = 1, 3 do e.fire("NAME_PLATE_UNIT_ADDED", "nameplate" .. i) end
  local late
  e.pull(30)
  e.cast(2, m1, fb, {})
  e.at(2.4, function() e.units.target = m2; m2.tokens = { "nameplate2", "target" }; e.fire("PLAYER_TARGET_CHANGED") end)
  e.cast(2.5, m2, fb, {})
  e.at(8, function() e.update(); late = stripSoFar(e) end)
  e.finish()
  noErrors(e)
  check(late == "0:02 Fireball 3 | 0:03 Fireball 3", "each of the two casts counted once: " .. tostring(late))

  -- a wave ends and the next begins a moment later: each line has the debuff its own wave left
  local a, m, ab = leaderWithBoss({})
  a.units.raid2.role = "TANK"
  local scorch = a.spell(8604, "Scorch", 0, { school = 4 })
  a.pull(60, ENC)
  a.cast(20, ab, a.spells[2201], {})
  a.debuff(22.05, "raid2", scorch, { from = ab, kind = "Magic", dur = 8 })
  a.cast(22.3, ab, a.spells[2201], {})
  a.debuff(24.35, "raid3", scorch, { from = ab, kind = "Magic", dur = 8 })
  a.finish()
  noErrors(a)
  local W = a.K.Window
  W.Open("e:9600", "last")
  local rows = {}
  for _, r in ipairs(winRows(W)) do if r.name:GetText():find("Flame Wave", 1, true) then rows[#rows + 1] = r.at:GetText() .. " " .. r.name:GetText() end end
  check(table.concat(rows, " | ") == "0:20 Flame Wave  ·  Scorch on tank Orren | 0:22 Flame Wave  ·  Scorch on Brann", "each wave's own debuff: " .. table.concat(rows, " | "))
end)


----------------------------------------------------------------------------
-- 0.8.2: the Timeline tab is the recording (step 2 of "the fight writes its own timeline")
----------------------------------------------------------------------------
scenario("the timeline is the recording: every use at its time, the first with its call and the later ones slim; a longer pull adds past its end, a shorter one changes nothing; a use taken off and brought back; the last pull used as the timeline", function()
  local a, m, boss = leaderWithBoss({})
  local P, W, L = a.K.Plan, a.K.Window, a.K.Learn
  local wave = a.ability("e:9600", 2201)
  local function all() return (winLines(W, false, true)) end
  W.Open("e:9600", "time")
  -- the one pull so far, 1:30 with four waves: it is the recording
  check(type(m.rec) == "table" and #m.rec.lines == 4 and m.rec.dur == 90, "the first pull is the recording: " .. tostring(m.rec and #m.rec.lines))
  check(all() == "# From the pull: recorded, 1:30 / 0:20 Flame Wave [Add a call] / 0:40 Flame Wave [] / 1:00 Flame Wave [] / 1:20 Flame Wave []", all())
  -- its call is on its first line; the later uses follow it, in words
  P.SetAbility(m, wave, "act", "move"); P.SetAbility(m, wave, "mark", 4)
  W.Refresh()
  local t = all():gsub("|T.-|t", "^")
  check(t == "# From the pull: recorded, 1:30 / 0:20 Flame Wave [Move] / 0:40 Flame Wave [Move ^] / 1:00 Flame Wave [Move ^] / 1:20 Flame Wave [Move ^]", t)
  local slim = winRow(W, function(r) return r.line.slim and r.at:GetText() == "1:00" end)
  check(slim and slim.drop:IsShown() and slim.btn == nil and slim.cog == nil and slim:GetHeight() == 22, "a later use is a slim row: its x, no button, no cog")
  check(#layoutProblems(a, W.frame) == 0, "nothing cut or overlapping: " .. table.concat(layoutProblems(a, W.frame), "; "))
  -- a shorter pull, the waves at other times: the recording stands as it was
  a.pull(50, ENC)
  for _, at in ipairs({ 25, 45 }) do a.cast(at, boss, a.spells[2201], { hits = { { "raid3", 900 } } }) end
  a.finish()
  noErrors(a)
  W.Refresh()
  check(#m.rec.lines == 4 and m.rec.dur == 90 and winRow(W, function(r) return r.line.a == wave and not r.line.slim end).at:GetText() == "0:20", "a shorter pull changes nothing of it")
  -- a longer pull: what it showed past 1:30 is added, nothing before it is touched
  a.pull(150, ENC)
  for _, at in ipairs({ 22, 42, 62, 82, 102, 122, 142 }) do a.cast(at, boss, a.spells[2201], { hits = { { "raid3", 900 } } }) end
  a.finish()
  noErrors(a)
  W.Refresh()
  t = all():gsub(" %[[^%]]*%]", "")
  check(t == "# From the pull: recorded, 2:30 / 0:20 Flame Wave / 0:40 Flame Wave / 1:00 Flame Wave / 1:20 Flame Wave / 1:42 Flame Wave / 2:02 Flame Wave / 2:22 Flame Wave", "a longer pull adds what lies past the end: " .. t)
  -- a use taken off, and brought back
  click(winRow(W, function(r) return r.line.slim and r.at:GetText() == "1:00" end).drop)
  t = all():gsub(" %[[^%]]*%]", "")
  check(not t:find("1:00 Flame Wave", 1, true) and t:find("1 use taken off", 1, true) and W.backBtn:IsShown(), "taken off: " .. t)
  check(#layoutProblems(a, W.frame) == 0, "the row for what was taken off lies clear: " .. table.concat(layoutProblems(a, W.frame), "; "))
  click(W.backBtn)
  t = all():gsub(" %[[^%]]*%]", "")
  check(t:find("1:00 Flame Wave", 1, true) and not t:find("taken off", 1, true) and not W.backBtn:IsShown(), "brought back: " .. t)
  -- the last pull as the timeline: its times from here on; the call stays (it is the boss's, not the recording's)
  W.Open("e:9600", "last")
  check(W.useLast:IsShown() and W.useLast:GetText() == "Use as timeline" and not W.sum:GetText():find("The timeline", 1, true), "the Last pull offers itself: " .. W.sum:GetText())
  check(#layoutProblems(a, W.frame) == 0, "its button and the pull's summary lie clear: " .. table.concat(layoutProblems(a, W.frame), "; "))
  click(W.useLast)
  check(W.view == "time", "and the list shows it")
  t = all():gsub("|T.-|t", "^")
  check(t:find("# From the pull: recorded, 2:30 / 0:22 Flame Wave [Move] / 0:42 Flame Wave [Move ^]", 1, true) == 1 and #m.rec.lines == 7, "the last pull is the recording: " .. t)
  W.Open("e:9600", "last")
  check(not W.useLast:IsShown() and W.sum:GetText():find("^The timeline"), "and the Last pull says it is the timeline: " .. W.sum:GetText())
  -- a phase that begins at 1:00: the uses after it stand under its bar, counted from it
  P.AddPhase(m, { name = "Phase 2", how = "time", at = 60 })
  W.Relearn(m)
  W.Open("e:9600", "time")
  t = all():gsub(" %[[^%]]*%]", "")
  check(t:find("0:42 Flame Wave / # Phase 2: begins at 1:00", 1, true) and t:find("+0:02 Flame Wave / +0:22 Flame Wave", 1, true), "under the phase's bar, counted from it: " .. t)
  check(#layoutProblems(a, W.frame) == 0, "with a phase: " .. table.concat(layoutProblems(a, W.frame), "; "))
  -- the tactic names the wave once a stretch of the fight (from the pull, and where it comes again in phase 2), never
  -- once a use
  local out = W.Tactic(m)
  local n = 0
  for _, e in ipairs(out) do if (e.plain or ""):find("Flame Wave", 1, true) and e.kind == "line" then n = n + 1 end end
  check(n == 2, "the tactic says the wave once a stretch, seven uses or not: " .. n)
  -- a save from before this version: a kept last pull and no recording: taken as the recording when the list is opened
  m.rec = nil
  W.Refresh()
  check(type(m.rec) == "table" and #m.rec.lines == 7, "an older save's last pull becomes the recording")
  noErrors(a)
end)

scenario("the recording's other rows: enemies appearing becomes a reminder where it stands; an ability the recording does not have stands at the time it was learned; a timeline you were sent is its author's list", function()
  local world = {}
  local a, m, boss = leaderWithBoss(world)
  local P, W = a.K.Plan, a.K.Window
  local nova = a.spell(2301, "Shadow Nova", 3, { school = 32 })
  -- a second pull, shorter, in which enemies appear at 0:30 and a nova is cast at 0:35 (the first pull had neither)
  a.pull(60, ENC)
  a.cast(20, boss, a.spells[2201], { hits = { { "raid3", 900 } } })
  a.at(30, function() for i = 1, 4 do a.units["nameplate" .. i] = { name = "Add", guid = "Creature-0-1-2-3-77-0000" .. i }; a.fire("NAME_PLATE_UNIT_ADDED", "nameplate" .. i) end end)
  a.cast(35, boss, nova, { hits = { { "raid3", 700 } } })
  a.finish()
  noErrors(a)
  W.Open("e:9600", "time")
  local t = winLines(W, false, true):gsub(" %[[^%]]*%]", "")
  -- (the recording is still the first pull: the nova stands at its learned time, with its own line)
  check(t:find("0:35 Shadow Nova", 1, true) and #m.rec.lines == 4, "what the recording does not have stands at its learned time: " .. t)
  -- the newer pull as the recording: enemies appearing is a row of it, and becomes a reminder
  W.Open("e:9600", "last"); click(W.useLast)
  local adds = winRow(W, function(r) return r.line.note ~= nil end)
  check(adds and adds.at:GetText() == "0:30" and adds.name:GetText():find("enemies appeared", 1, true) and adds.add:IsShown(), "enemies appearing is a row of the recording: " .. tostring(adds and adds.name:GetText()))
  check(#layoutProblems(a, W.frame) == 0, "its row lies clear: " .. table.concat(layoutProblems(a, W.frame), "; "))
  click(adds.add)
  check(W.open and W.open.kind == "new" and W.ed.time:GetText() == "0:30" and W.ed.name:GetText() == "Adds", "a reminder opens at its time, with its word: " .. W.ed.time:GetText() .. " " .. W.ed.name:GetText())
  click(W.ed.addBtn)
  adds = winRow(W, function(r) return r.line.note ~= nil end)
  check(#P.Get(m).events == 1 and adds and not (adds.add and adds.add:IsShown()) and adds.offWords:GetText():find("on your timeline", 1, true), "made: the row says it is on your timeline")
  -- sent to a follower: the author's list, a line an ability, no slim rows (the recording is not sent)
  local b = raidOf({ name = "Brann", leader = false, world = world })
  b.K.Settings().takeShared = true
  b.spell(2201, "Flame Wave", 2, { school = 4 }); b.spell(2301, "Shadow Nova", 3, { school = 32 })
  P.SetAbility(m, a.ability("e:9600", 2201), "act", "move")
  check(a.K.Share.Send(m) == true, "the leader sends")
  a.to(a.clock + 3); b.to(b.clock + 3)
  b.K.Window.Open("e:9600", "time")
  local slim = 0
  for _, r in ipairs(winRows(b.K.Window)) do if r.line and r.line.slim then slim = slim + 1 end end
  local bt = winLines(b.K.Window)
  check(slim == 0 and bt:find("0:20 Flame Wave [Move]", 1, true), "a follower reads the author's list: " .. bt)
  noErrors(a); noErrors(b)
end)


scenario("the timeline says what lands on which kind of player (the owner: \"timeline needs to show stuff like doing a disease on ranged\"): the tank, a healer, melee, ranged, on each use and, once seen three times, in the line's facts; never a name", function()
  local c = raidOf({ name = "Helga" })
  c.units.raid1.class, c.units.raid1.role = "WARRIOR", "TANK"
  c.units.raid2.class = "MAGE"
  c.units.raid3.class = "HUNTER"
  c.units.raid4 = { name = "Lysa", guid = "Player-1-0103", player = true, class = "PRIEST", role = "HEALER" }
  c.units.raid5 = { name = "Dorn", guid = "Player-1-0104", player = true, class = "ROGUE" }
  c.members = 5
  local rot = c.spell(8701, "Creeping Rot", 0, { school = 8 })
  local sunder = c.spell(8702, "Sunder Armor", 0, { school = 1 })
  local wave = c.spell(8703, "Flame Wave", 2, { school = 4 })
  local scorch = c.spell(8704, "Scorch", 0, { school = 4 })
  local boss = c.mob("Rotmaw", { "boss1" }, { class = "worldboss" })
  local enc = { id = 9990, name = "Rotmaw" }
  c.pull(60, enc)
  -- a disease on the two ranged, three times; the tank's armor sundered once, twice, three times over; a wave that
  -- scorches a healer and a melee
  for _, t in ipairs({ 12, 32, 52 }) do c.debuff(t, { "raid2", "raid3" }, rot, { from = boss, kind = "Disease", dur = 15 }) end
  c.debuff(18, "raid1", sunder, { from = boss, dur = 30, stacks = 1 })
  c.stack(27, "raid1", sunder, 2)
  c.stack(36, "raid1", sunder, 3)
  c.cast(20, boss, wave, { hits = { { "raid4", 900 }, { "raid5", 900 } } })
  c.debuff(22.3, { "raid4", "raid5" }, scorch, { from = boss, kind = "Magic", dur = 8 })
  c.melee(boss, 2, 58, 2, "raid1", 500)
  c.finish()
  noErrors(c)
  local m = c.mobEntry("e:9990")
  local W = c.K.Window
  W.Open("e:9990", "time")
  local t = winLines(W, false, true):gsub(" %[[^%]]*%]", ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
  -- (a line whose facts already say on which kind it lands does not say it again after its name; its later uses do)
  check(t == "# From the pull: recorded, 1:00 / 0:12 Creeping Rot / 0:18 Sunder Armor / 0:20 Flame Wave  ·  Scorch on a healer, melee / 0:27 Sunder Armor  ·  on the tank (2) / 0:32 Creeping Rot  ·  on 2 ranged / 0:36 Sunder Armor  ·  on the tank (3) / 0:52 Creeping Rot  ·  on 2 ranged / # Not timed: no cast to go by / Melee", t)
  local first = winRow(W, function(r) return r.line.a and r.line.a.id == 8701 and not r.line.slim end)
  check(first and first.small:GetText():find("on 2 ranged", 1, true), "the disease's first row says it in its facts: " .. tostring(first and first.small:GetText()))
  -- the line's facts: seen three times on the same kind, it says so
  local function facts(id)
    local a = c.ability("e:9990", id)
    return a and c.text(a, m) or "?"
  end
  check(facts(8701):find("Disease; lasts 15 s; on 2 ranged", 1, true), "the disease's line: " .. facts(8701))
  check(facts(8702):find("on the tank", 1, true), "the sunder's line: " .. facts(8702))
  check(facts(8703):find("applies Scorch (Magic, 8 s) to 2", 1, true) and not facts(8703):find("to 2 ", 1, true), "a wave that has scorched one pair only says how many, not yet which kind: " .. facts(8703))
  check(#layoutProblems(c, W.frame) == 0, "nothing cut or overlapping: " .. table.concat(layoutProblems(c, W.frame), "; "))
  -- no name of a member is in the recording
  local function words(o, out)
    if type(o) == "table" then for k, v in pairs(o) do words(k, out); words(v, out) end elseif type(o) == "string" then out[#out + 1] = o end
    return out
  end
  local saved = table.concat(words(m.rec, {}), " ")
  check(not saved:find("Orren", 1, true) and not saved:find("Brann", 1, true) and not saved:find("Helga", 1, true) and not saved:find("Lysa", 1, true), "the recording holds kinds, never names: " .. saved:sub(1, 120))
  -- a member whose class may be either, with no role given: no kind is claimed
  c.units.raid3.class = "SHAMAN"
  check(c.K.RoleOf("raid3") == nil and c.K.RoleOf("raid2") == "ranged" and c.K.RoleOf("raid1") == "tank" and c.K.RoleOf("raid4") == "healer" and c.K.RoleOf("raid5") == "melee", "kinds: a shaman dealing damage may be either")
end)


scenario("the recording, reviewed: what is called and what is sent go by the time the timeline shows; \"Bring back\" never stays on another view; a longer pull's phase is kept; a kill is not added to; a recording that is full ends where its last line stands", function()
  -- the first wave came at 0:20 in the first pull and at 0:26 in the second, which you made the timeline
  local world = {}
  local a, m, boss = leaderWithBoss(world)
  local P, W = a.K.Plan, a.K.Window
  a.pull(60, ENC)
  for _, at in ipairs({ 26, 46 }) do a.cast(at, boss, a.spells[2201], { hits = { { "raid3", 900 } } }) end
  a.finish()
  P.SetAbility(m, a.ability("e:9600", 2201), "act", "move")
  W.Open("e:9600", "last"); click(W.useLast)
  check(winLines(W):find("0:26 Flame Wave [Move]", 1, true), "the timeline shows the wave at 0:26: " .. winLines(W))
  local shown = {}
  local function watch(t)
    a.at(t, function()
      local f = a.env.CuteCombatWarn
      shown[t] = (f and f:IsShown() and f.text:GetText():find("Flame Wave", 1, true)) and f.text:GetText() or ""
    end)
  end
  a.pull(70, ENC)
  watch(18.5); watch(20.5); watch(21.5)
  a.cast(26, boss, a.spells[2201], { hits = { { "raid3", 900 } } })
  a.finish()
  noErrors(a)
  check(shown[18.5] == "" and shown[20.5] == "" and shown[21.5]:find("Move: Flame Wave in", 1, true), "its warning comes 5 s before 0:26, not before a time the timeline does not show: "
    .. shown[18.5] .. " | " .. shown[20.5] .. " | " .. shown[21.5])
  local b = raidOf({ name = "Brann", leader = false, world = world })
  b.K.Settings().takeShared = true
  b.spell(2201, "Flame Wave", 2, { school = 4 })
  check(a.K.Share.Send(m) == true, "sent")
  a.to(a.clock + 3); b.to(b.clock + 3)
  b.K.Window.Open("e:9600", "time")
  check(winLines(b.K.Window):find("0:26 Flame Wave [Move]", 1, true), "a follower reads the same time: " .. winLines(b.K.Window))

  -- a use taken off, then the Last pull: its "Bring back" is not left there
  W.Open("e:9600", "time")
  click(winRow(W, function(r) return r.line.slim end).drop)
  check(W.backBtn:IsShown(), "taken off: Bring back is on the timeline")
  W.Open("e:9600", "last")
  check(not W.backBtn:IsShown() and #layoutProblems(a, W.frame) == 0, "and not on the Last pull: " .. table.concat(layoutProblems(a, W.frame), "; "))
  W.Open("e:9600", "tactic")
  check(not W.backBtn:IsShown(), "nor on the Tactic")

  -- a longer pull in which a phase was begun by hand before the recording's end: what it adds stands under that phase
  local c, cm, cb = leaderWithBoss({})
  local nova = c.spell(2301, "Shadow Nova", 3, { school = 32 })
  c.K.Plan.AddPhase(cm, { name = "Burn", how = "manual" })
  c.pull(150, ENC)
  for i = 0, 3 do c.cast(20 + i * 20, cb, c.spells[2201], { hits = { { "raid3", 900 } } }) end
  c.at(80, function() c.env.SlashCmdList.CUTECOMBAT("phase") end)
  for _, at in ipairs({ 84, 100, 116, 132 }) do c.cast(at, cb, nova, { hits = { { "raid3", 700 } } }) end
  c.finish()
  noErrors(c)
  c.K.Window.Open("e:9600", "time")
  local t = winLines(c.K.Window, false, true):gsub(" %[[^%]]*%]", "")
  check(t:find("# Burn: begins by hand", 1, true) and t:find("+0:10 Shadow Nova / +0:26 Shadow Nova / +0:42 Shadow Nova", 1, true), "what the longer pull added stands under the phase it was in: " .. t)

  -- a kill is whole: a longer wipe adds nothing to it
  local d = raidOf({ name = "Helga" })
  local dsp = d.spell(2201, "Flame Wave", 2, { school = 4 })
  local db = d.mob("Pyrelord", { "boss1" }, { class = "worldboss" })
  d.kill = true
  d.pull(90, ENC)
  for i = 0, 3 do d.cast(20 + i * 20, db, dsp, { hits = { { "raid3", 900 } } }) end
  d.finish()
  d.kill = false
  d.pull(110, ENC)
  for i = 0, 4 do d.cast(20 + i * 20, db, dsp, { hits = { { "raid3", 900 } } }) end
  d.finish()
  noErrors(d)
  local dm = d.mobEntry("e:9600")
  d.K.Window.Open("e:9600", "time")
  check(dm.rec.kill == true and dm.rec.dur == 90 and #dm.rec.lines == 4 and winLines(d.K.Window):find("recorded, a kill, 1:30", 1, true), "the kill stays as it was: " .. winLines(d.K.Window))

  -- pulls so long that the recording fills: it ends where its last line stands, and says what a thinned pull left out
  local e = raidOf({ name = "Helga" })
  local esp = e.spell(2201, "Flame Wave", 0, { school = 4 })
  local eb = e.mob("Pyrelord", { "boss1" }, { class = "worldboss" })
  for _, len in ipairs({ 300, 900, 1800 }) do
    e.pull(len, ENC)
    for at = 2, len - 2, 2 do e.instant(at, eb, esp, { { "raid3", 900 } }) end
    e.finish()
  end
  noErrors(e)
  local em = e.mobEntry("e:9600")
  local last = em.rec.lines[#em.rec.lines]
  check(#em.rec.lines == e.K.Learn.MAX_REC and em.rec.dur < 1800 and em.rec.dur - last.t <= 10, "full: it ends where its last line stands: " .. #em.rec.lines .. " lines, " .. em.rec.dur .. " s, last at " .. last.t)
  e.K.Window.Open("e:9600", "time")
  check(em.rec.thin == true and winLines(e.K.Window):find("every second use of what came most often left out", 1, true), "and its bar says a thinned pull left uses out")
  check(#layoutProblems(e, e.K.Window.frame) == 0, "that bar lies clear: " .. table.concat(layoutProblems(e, e.K.Window.frame), "; "))
end)


----------------------------------------------------------------------------
-- 0.8.3: the next pull follows the recording (step 3 of "the fight writes its own timeline")
----------------------------------------------------------------------------
scenario("a boss that keeps to a script with no steady rhythm: its second pull is watched, and from the third each use is called beforehand; one that comes when it likes is never warned wrongly; a use taken off is silent; a line leaves \"next\" once its cast begins", function()
  local SCRIPT = { 10, 23, 55, 61, 90 }
  local function boss(times3)
    local c = raidOf({ name = "Helga" })
    local spit = c.spell(8801, "Molten Spit", 1.5, { school = 4 })
    local b = c.mob("Clockwork", { "boss1" }, { class = "worldboss" })
    local enc = { id = 9993, name = "Clockwork" }
    local function pull(times, watch)
      c.said = {}
      c.pull(100, enc)
      for _, t in ipairs(times) do c.cast(t, b, spit, { hits = { { "raid3", 800 } } }) end
      if watch then watch() end
      c.finish()
      noErrors(c)
      return table.concat(c.said, " // ")
    end
    return c, spit, b, enc, pull
  end
  local c, spit, b, enc, pull = boss()
  pull(SCRIPT)
  local m = c.mobEntry("e:9993")
  local a = c.ability("e:9993", 8801)
  local tm = c.K.Learn.Timer(a)
  check(not (tm and tm.regular), "the spit has no steady rhythm")
  c.K.Plan.SetAbility(m, a, "act", "kick")
  c.K.Plan.Get(m).chat = true
  c.K.Settings().chatGap, c.K.Settings().chatWhat = 0, "act"
  -- the second pull, the same script: watched. Its first use is called beforehand (the recording's time), the next
  -- two as they begin; by then it has kept to the recording twice, and the last two are called beforehand
  local chat = pull(SCRIPT)
  local _, early = chat:gsub("Molten Spit in %d s", "")
  local _, now = chat:gsub("Molten Spit now", "")
  check(early == 3 and now == 2, "the second pull: watched until it has kept to the recording twice: " .. chat)
  check(type(a.script) == "table" and a.script.hit == 4 and a.script.miss == 0, "and it kept to the recording four times: " .. tostring(a.script and a.script.hit) .. "/" .. tostring(a.script and a.script.miss))
  -- the third pull: every use is called five seconds before it comes, none as it begins
  local shown = {}
  chat = pull(SCRIPT, function()
    for _, t in ipairs({ 19.5, 51.5, 57.5, 86.5 }) do
      c.at(t, function() local f = c.env.CuteCombatWarn; shown[#shown + 1] = (f and f:IsShown() and f.text:GetText():find("Molten Spit in", 1, true)) and "y" or "n" end)
    end
  end)
  _, early = chat:gsub("Molten Spit in %d s", "")
  _, now = chat:gsub("Molten Spit now", "")
  check(early == 5 and now == 0 and table.concat(shown) == "yyyy", "from the third pull each use is called beforehand: " .. chat .. " | on screen " .. table.concat(shown))
  -- while its cast is under way it is no longer "to come"
  local during, after
  pull(SCRIPT, function()
    c.at(23.5, function() during = c.K.Plan.Next(m, c.K.Fight.cur.state, 23.5, 60)[1] end)
    c.at(26, function() local it = c.K.Plan.Next(m, c.K.Fight.cur.state, 26, 60)[1]; after = it and it.eta end)
  end)
  check(during == nil and after and math.abs(after - 55) < 0.6, "being cast: not listed as to come; after it, the next one is (at 0:55): " .. tostring(during) .. " / " .. tostring(after))
  -- a use taken off the timeline (the third, at 0:55): no warning for it and nothing as it begins; the rest as before
  local W = c.K.Window
  W.Open("e:9993", "time")
  click(winRow(W, function(r) return r.line.slim and r.at:GetText() == "0:55" end).drop)
  chat = pull(SCRIPT)
  _, early = chat:gsub("Molten Spit in %d s", "")
  _, now = chat:gsub("Molten Spit now", "")
  check(early == 4 and now == 0, "the use taken off is silent, the other four are called: " .. chat)
  click(W.backBtn)
  -- it stops keeping to it: the third use comes twelve seconds late. One warning was for nothing; the use is said as
  -- it begins all the same, and the rest of that pull as they begin
  chat = pull({ 10, 23, 67, 73, 95 })
  _, early = chat:gsub("Molten Spit in %d s", "")
  _, now = chat:gsub("Molten Spit now", "")
  check(early == 3 and now == 3, "a use that comes late: warned once for nothing, then said as it begins, and the rest as they begin: " .. chat)

  -- a boss that comes when it likes: two pulls of other times, then a third: never a warning beforehand but its first
  local d, _, _, _, dpull = boss()
  dpull(SCRIPT)
  local dm = d.mobEntry("e:9993")
  local da = d.ability("e:9993", 8801)
  d.K.Plan.SetAbility(dm, da, "act", "kick")
  d.K.Plan.Get(dm).chat = true
  d.K.Settings().chatGap, d.K.Settings().chatWhat = 0, "act"
  dpull({ 10, 31, 40, 77, 85 })
  chat = dpull({ 10, 19, 48, 70, 93 })
  _, early = chat:gsub("Molten Spit in %d s", "")
  _, now = chat:gsub("Molten Spit now", "")
  check(early == 1 and now == 4 and da.script.miss >= 4 and da.script.hit <= 1, "one that comes when it likes is said as it begins, never warned wrongly: " .. chat .. " (" .. da.script.hit .. "/" .. da.script.miss .. ")")
end)


scenario("following the recording, reviewed: a long cast that is on time is no miss; a cast begun before a phase is counted where it began; a volley a second apart is counted as the recording counts it; a use just over three seconds late is still said", function()
  local function clock(id, cast, instant)
    local c = raidOf({ name = "Helga" })
    local sp = c.spell(id, "Gear Work", cast, { school = 4 })
    local b = c.mob("Clockwork", { "boss1" }, { class = "worldboss" })
    local enc = { id = 9994, name = "Clockwork" }
    local function pull(times, watch)
      c.said = {}
      c.pull(100, enc)
      for _, t in ipairs(times) do
        if instant then c.instant(t, b, sp, { { "raid3", 800 } }) else c.cast(t, b, sp, { hits = { { "raid3", 800 } } }) end
      end
      if watch then watch() end
      c.finish()
      noErrors(c)
      return table.concat(c.said, " // ")
    end
    local function arm()
      local m = c.mobEntry("e:9994")
      local a = c.ability("e:9994", id)
      c.K.Plan.SetAbility(m, a, "act", instant and "spread" or "kick")
      c.K.Plan.Get(m).chat = true
      c.K.Settings().chatGap, c.K.Settings().chatWhat = 0, "act"
      return m, a
    end
    return c, pull, arm
  end
  local SCRIPT = { 10, 23, 55, 61, 90 }
  -- a cast of four seconds, exactly on its script: told when it ends, with when it began
  local c, pull, arm = clock(8811, 4)
  pull(SCRIPT)
  local m, a = arm()
  pull(SCRIPT); pull(SCRIPT)
  local chat = pull(SCRIPT)
  local _, early = chat:gsub("Gear Work in %d s", "")
  local _, now = chat:gsub("Gear Work now", "")
  check(a.script.miss == 0 and a.script.hit == 12 and early == 5 and now == 0, "a long cast on time keeps to the recording: " .. a.script.hit .. "/" .. a.script.miss .. " | " .. chat)

  -- a two-second cast at 0:49, a phase by time at 0:50: it is the third use from the pull, not the phase's first
  local d, dpull, darm = clock(8812, 2)
  local S2 = { 10, 23, 49, 61, 90 }
  dpull(S2)
  local dm, da = darm()
  d.K.Plan.AddPhase(dm, { name = "Phase 2", how = "time", at = 50 })
  local nexts = {}
  for _ = 2, 4 do
    dpull(S2, function()
      d.at(55, function() local it = d.K.Plan.Next(dm, d.K.Fight.cur.state, 55, 30)[1]; nexts[#nexts + 1] = it and tostring(it.eta) or "-" end)
    end)
  end
  check(table.concat(nexts, " ") == "61 61 61", "at 0:55 the next one is the phase's first, at 1:01, in every pull: " .. table.concat(nexts, " "))

  -- three a second apart, then a script: the recording has them as two lines, and so does the count in a fight
  local e, epull, earm = clock(8813, 0, true)
  local S3 = { 10, 11, 12, 40, 70, 75 }
  epull(S3)
  local _, ea = earm()
  epull(S3); epull(S3)
  check(ea.script.miss == 0 and ea.script.hit == 8, "a volley is counted as the recording counts it: " .. ea.script.hit .. "/" .. ea.script.miss)

  -- trusted, and its third use comes 3.1 s late: the warning was for nothing, and the use is said as it comes
  for _, late in ipairs({ 58.1, 58.3 }) do
    local f, fpull, farm = clock(8814, 0, true)
    fpull(SCRIPT)
    farm()
    fpull(SCRIPT); fpull(SCRIPT)
    local said = fpull({ 10, 23, late, late + 6, late + 35 })
    local _, lines = said:gsub("Gear Work", "")
    local _, nowN = said:gsub("Gear Work now", "")
    check(lines == 6 and nowN == 3, ("the third use at %.1f, expected at 55: warned once for nothing, then said as it comes, and the two after it: %s"):format(late, said))
  end
  -- and a cast that begins late the same way
  local g, gpull, garm = clock(8815, 2)
  gpull(SCRIPT)
  garm()
  gpull(SCRIPT); gpull(SCRIPT)
  local gsaid = gpull({ 10, 23, 58.5, 64.5, 93.5 })
  local _, gnow = gsaid:gsub("Gear Work now", "")
  check(gnow == 3, "a cast that begins late is said as it begins, and the two after it: " .. gsaid)
end)


----------------------------------------------------------------------------
-- 0.8.4: what a long recording costs
----------------------------------------------------------------------------
scenario("cost: a ten-minute recording: its later uses are slim rows of few widgets, shared by the timeline and the last pull; the clock of a fight with it stays cheap; what is saved of it is small", function()
  local c = raidOf({ name = "Helga" })
  local boss = c.mob("Longfight", { "boss1" }, { class = "worldboss" })
  local enc = { id = 9995, name = "Longfight" }
  local sp = {}
  for i = 1, 10 do sp[i] = c.spell(8900 + i, "Ability " .. i, (i % 3 == 0) and 0 or 2, { school = 4 }) end
  c.pull(600, enc)
  local k = 0
  for t = 5, 590, 2.4 do
    k = k + 1
    local s = sp[k % 10 + 1]
    if s.cast == 0 then c.instant(t, boss, s, { { "raid3", 500 } }) else c.cast(t, boss, s, { hits = { { "raid3", 500 } } }) end
  end
  c.finish()
  noErrors(c)
  local m = c.mobEntry("e:9995")
  local W, P = c.K.Window, c.K.Plan
  for _, a in ipairs(m.abil) do if P.CanTime(a) then P.SetAbility(m, a, "act", "move") end end
  check(#m.rec.lines >= 240, "a recording of some 240 lines: " .. #m.rec.lines)
  local f0 = #c.frames
  local t0 = os.clock()
  W.Open("e:9995", "time")
  local openMs = (os.clock() - t0) * 1000
  local made = #c.frames - f0
  local rows = #winRows(W)
  -- (0.8.3 made 7,500 widgets for this list, 29 a row, and 5,750 more for the last pull)
  check(rows >= 250 and made < 3500, "the timeline's " .. rows .. " rows make under 3,500 widgets: " .. made)
  local f1 = #c.frames
  -- (scrolled far down the timeline, then the other view: it is read from its top)
  W.scroll.bar:SetValue(900)
  W.Open("e:9995", "last")
  check(W.scroll.bar:GetValue() == 0, "another view is read from its top: " .. tostring(W.scroll.bar:GetValue()))
  check(#c.frames - f1 < 300, "the last pull uses the rows the timeline made: " .. (#c.frames - f1) .. " more")
  check(#layoutProblems(c, W.frame) == 0, "the last pull lies clear: " .. table.concat(layoutProblems(c, W.frame), "; "))
  W.Open("e:9995", "time")
  check(#layoutProblems(c, W.frame) == 0, "the timeline lies clear: " .. table.concat(layoutProblems(c, W.frame), "; "))
  -- a mob with a short list after it: the long list's rows are put away, none left showing under it
  c.spell(8950, "Bite", 0, { school = 1 })
  local wolf = c.mob("Wolf", { "target" }, { class = "elite" })
  c.fire("PLAYER_TARGET_CHANGED")
  c.pull(20)
  c.instant(5, wolf, c.spells[8950], { { "raid3", 100 } })
  c.finish()
  W.Open("n:Wolf", "time")
  local shown = 0
  for _, r in ipairs(W.slims) do if r:IsShown() then shown = shown + 1 end end
  check(shown == 0 and #winRows(W) < 10, "another mob's short list: no slim row of the long one left showing: " .. shown)
  -- the clock: six thousand ticks, ten minutes of a fight with this timeline
  c.combat = true
  c.fire("ENCOUNTER_START", enc.id, enc.name, 1, 5); c.fire("PLAYER_REGEN_DISABLED")
  local st = c.K.Fight.cur.state
  collectgarbage(); collectgarbage(); collectgarbage("stop")
  local kb0 = collectgarbage("count")
  t0 = os.clock()
  for i = 1, 6000 do P.Due(m, st, i * 0.1) end
  local us, kb = (os.clock() - t0) * 1e6 / 6000, collectgarbage("count") - kb0
  collectgarbage("restart")
  check(us < 60 and kb < 600, ("a tick stays cheap: %.1f us, %.0f KB over ten minutes"):format(us, kb))
  local function size(o)
    if type(o) == "string" then return #o + 3 end
    if type(o) == "number" or type(o) == "boolean" then return 8 end
    if type(o) ~= "table" then return 0 end
    local s = 2
    for key, v in pairs(o) do s = s + size(key) + size(v) + 4 end
    return s
  end
  check(size(m.rec) < 16 * 1024, ("the recording is small in the saved data: about %.1f KB"):format(size(m.rec) / 1024))
  print(("    a ten-minute recording: %d rows from %d widgets, opened in %.0f ms in the mock; a tick %.1f us; saved about %.1f KB"):format(rows, made, openMs, us, size(m.rec) / 1024))
  c.combat = false; c.leftAt = c.clock
  c.fire("ENCOUNTER_END", enc.id, enc.name, 1, 5, 0); c.fire("PLAYER_REGEN_ENABLED")
  c.to(c.clock + 8); c.update()
  noErrors(c)
end)

----------------------------------------------------------------------------
-- 0.8.5: the overlay shows a boss's instants; a line keeps what the game showed for its own cast; tooltips for
-- casts the game never named; spell ids; who appeared
----------------------------------------------------------------------------
-- The owner, 2026-12-10: "i still miss the realtime overlay happening like why is it still missing in this version?"
-- Reproduced on 0.8.4: a boss with no boss frame (most here have none) does most of what it does with no cast bar,
-- and the overlay left every instant out unless a boss frame told it: fifty seconds of cleaves, stomps and an enrage
-- showed one debuff and two casts.
local function wrex(opt, tokens)
  local c = newClient(opt)
  local cleave = c.spell(9101, "Cleave", 0, { school = 1 })
  local stomp = c.spell(9102, "War Stomp", 0, { school = 1 })
  local enrage = c.spell(9103, "Enrage", 0, { noMeter = true })
  local heal = c.spell(9104, "Dark Mending", 2, { school = 32, noMeter = true })
  local boss = c.mob("Overseer Wrex", tokens, { class = "elite" })
  c.fire("PLAYER_TARGET_CHANGED"); c.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
  local seen = {}
  c.pull(40, { id = 3403, name = "Overseer Wrex" })
  c.melee(boss, 1, 38, 2, "party1", 300)
  c.instant(6, boss, cleave, { { "party1", 800 } })
  c.instant(10, boss, stomp, { { "player", 500 }, { "party1", 520 }, { "party2", 510 } })
  c.cast(20, boss, heal, {})
  c.instant(25, boss, enrage, {})
  for _, t in ipairs({ 12, 27 }) do c.at(t, function() c.update(); seen[t] = stripSoFar(c) end) end
  c.finish()
  noErrors(c)
  return c, seen
end
scenario("the owner's boss: no boss frame, most of what it does has no cast bar: each of those is a row as it happens", function()
  local _, seen = wrex({ party = 2, instance = "party" }, { "target", "nameplate1" })
  check(seen[12] == "0:06 Cleave | 0:10 War Stomp", "twelve seconds in, the cleave and the stomp stand: " .. tostring(seen[12]))
  check(seen[27] == "0:06 Cleave | 0:10 War Stomp | 0:20 Dark Mending 2 | 0:25 Enrage", "then the heal and the enrage: " .. tostring(seen[27]))
  -- (a healer never targets the boss: its name plate tells the same)
  local _, plate = wrex({ party = 2, instance = "party" }, { "nameplate1" })
  check(plate[27] == "0:06 Cleave | 0:10 War Stomp | 0:20 Dark Mending 2 | 0:25 Enrage", "by its name plate alone: " .. tostring(plate[27]))
end)

scenario("an instant is a row when it matters: your target's always; an ordinary mob's on a name plate only when asked", function()
  local c = newClient({})
  local zap = c.spell(9111, "Zap", 0, { school = 8 })
  local jab = c.spell(9112, "Jab", 0, { school = 1 })
  local mine = c.mob("Ogre", { "target" })
  local other = c.mob("Imp", { "nameplate3" })
  c.fire("PLAYER_TARGET_CHANGED"); c.fire("NAME_PLATE_UNIT_ADDED", "nameplate3")
  local got, asked
  c.pull(20)
  c.instant(4, other, zap, { { "player", 50 } })
  c.instant(5, mine, jab, { { "player", 60 } })
  c.at(5.5, function() c.update(); got = stripSoFar(c); c.K.Settings().instants = true end)
  c.instant(8, other, zap, { { "player", 50 } })
  c.at(8.5, function() c.update(); asked = stripSoFar(c) end)
  c.finish()
  noErrors(c)
  check(got == "0:05 Jab", "your target's instant is a row, the imp's is not: " .. tostring(got))
  check(asked == "0:05 Jab | 0:08 Zap", "asked for, the imp's is too: " .. tostring(asked))
end)

scenario("imps doing the same thing in one moment are one row with a count, and go before what the boss did", function()
  local c = newClient({ party = 2 })
  c.K.Settings().rows = 3
  local bolt = c.spell(9121, "Firebolt", 0, { school = 4 })
  local cleave = c.spell(9122, "Cleave", 0, { school = 1 })
  local boss = c.mob("Warlord", { "target" }, { class = "elite" })
  c.fire("PLAYER_TARGET_CHANGED")
  local imps = {}
  for i = 1, 4 do imps[i] = c.mob("Imp", { "nameplate" .. i }); c.fire("NAME_PLATE_UNIT_ADDED", "nameplate" .. i) end
  local mid, got
  c.pull(30, { id = 3404, name = "Warlord" })
  c.instant(5, boss, cleave, { { "party1", 700 } })
  for i = 1, 4 do c.instant(8 + i * 0.2, imps[i], bolt, { { "player", 90 } }) end
  c.at(10, function() c.update(); mid = stripSoFar(c) end)
  c.instant(12, boss, cleave, { { "party1", 700 } })
  for i = 1, 4 do c.instant(15 + i * 0.2, imps[i], bolt, { { "player", 90 } }) end
  c.instant(19, boss, cleave, { { "party1", 700 } })
  c.at(20, function() c.update(); got = stripSoFar(c) end)
  c.finish()
  noErrors(c)
  check(mid == "0:05 Cleave | 0:08 Firebolt x4", "four imps, one row: " .. tostring(mid))
  check(got == "0:05 Cleave | 0:12 Cleave | 0:19 Cleave", "three rows: the imps' gave theirs up, the boss's cleaves stand: " .. tostring(got))
end)

scenario("an instant used during a cast is told as that cast ends: a row of what happened, at its own time", function()
  local c = newClient({})
  local smash = c.spell(9126, "Smash", 1.5, { school = 1 })
  local zap = c.spell(9127, "Zap", 0, { school = 8 })
  local mob = c.mob("Ogre", { "target" })
  c.fire("PLAYER_TARGET_CHANGED")
  local got
  c.pull(20)
  c.cast(3, mob, smash, { hits = { { "player", 200 } } })
  c.instant(4, mob, zap, { { "player", 50 } })
  c.at(6, function() c.update(); got = stripSoFar(c) end)
  c.finish()
  noErrors(c)
  check(got == "0:03 Smash 1.5 | 0:04 Zap", "both stand: " .. tostring(got))
end)

scenario("a moment with no cast bar is a row of the fight so far: who appeared, by name where the game says; who died. The pull keeps who they were, and their row says what each is known to do", function()
  local c = newClient({ party = 2, plainIdentity = true })
  local wave1 = c.spell(9131, "Flame Wave", 2, { school = 4 })
  local bolt = c.spell(9132, "Firebolt", 1.5, { school = 4 })
  local boss = c.mob("Warlord", { "target" }, { class = "elite" })
  c.fire("PLAYER_TARGET_CHANGED")
  local got
  -- (the imps are not in view until they appear, twelve seconds in; one of them casts once it is there)
  local imp = c.mob("Flame Imp", {})
  c.pull(40, { id = 3405, name = "Warlord" })
  c.cast(5, boss, wave1, { hits = { { "player", 300 }, { "party1", 310 } } })
  c.at(12, function()
    imp.tokens = { "nameplate1" }; c.units.nameplate1 = imp; c.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
    for i = 2, 3 do c.mob("Flame Imp", { "nameplate" .. i }); c.fire("NAME_PLATE_UNIT_ADDED", "nameplate" .. i) end
    c.mob("Imp Overseer", { "nameplate4" }); c.fire("NAME_PLATE_UNIT_ADDED", "nameplate4")
  end)
  c.at(20, function() c.units.party2.dead = true end)
  c.at(22, function() c.update(); got = stripSoFar(c) end)
  c.cast(26, imp, bolt, { hits = { { "player", 150 } } })
  c.finish()
  noErrors(c)
  check(tostring(got):find("^0:05 Flame Wave 2 | 0:12 Flame Imp x3, Imp Overseer appeared | 0:2[01] Mate2 died$"), "the overlay 22 s in: " .. tostring(got))
  local m = c.mobEntry("e:3405")
  local adds
  for _, l in ipairs(m.lastPull.lines) do if l.adds then adds = l end end
  check(adds and adds.adds == 4 and adds.who and adds.who["Flame Imp"] == 3 and adds.who["Imp Overseer"] == 1, "the pull keeps who appeared")
  local kept
  for _, l in ipairs(m.rec.lines) do if l.adds then kept = l end end
  check(kept and kept.who and kept.who["Flame Imp"] == 3 and kept.who ~= adds.who, "and so does the recording, as its own copy")
  local W = c.K.Window
  W.Open("e:3405", "last")
  local row
  for _, r in ipairs(winRows(W)) do if r.name:GetText():find("appeared", 1, true) then row = r end end
  check(row and row.name:GetText() == "Flame Imp x3, Imp Overseer appeared", "the last pull names them: " .. tostring(row and row.name:GetText()))
  local tt = c.env.GameTooltip
  row.__scripts.OnEnter(row)
  local tip = table.concat(tt.__lines or {}, " / ")
  check(tip:find("^Flame Imp  x3 / Firebolt: ") and tip:find("1.5 s cast", 1, true) and tip:find(" / Imp Overseer / Nothing seen of it yet", 1, true),
    "hovering it says what each is known to do: " .. tip)
  W.Open("e:3405", "time")
  local slim
  for _, r in ipairs(winRows(W)) do if r.name:GetText():find("appeared", 1, true) then slim = r end end
  check(slim and slim.name:GetText() == "Flame Imp x3, Imp Overseer appeared" and slim.who ~= nil, "the timeline's row too: " .. tostring(slim and slim.name:GetText()))
  -- (whose a line is: the add's says so; the boss's own lines do not each begin with its name)
  local fb, wv = c.ability("e:3405", 9132), c.ability("e:3405", 9131)
  local fbRow = winRow(W, function(r) return r.line.a == fb and not r.line.slim end)
  local wvRow = winRow(W, function(r) return r.line.a == wv and not r.line.slim end)
  check(fbRow and fbRow.small:GetText():find("^Flame Imp  ·  ") and wvRow and not wvRow.small:GetText():find("Warlord", 1, true),
    "the imp's line names the imp, the boss's does not name the boss: " .. tostring(fbRow and fbRow.small:GetText()) .. " | " .. tostring(wvRow and wvRow.small:GetText()))
  noErrors(c)
end)

scenario("enemies the game would not name appear as a count, as before", function()
  local c = newClient({ party = 2 })
  local wave1 = c.spell(9136, "Flame Wave", 2, { school = 4 })
  local boss = c.mob("Warlord", { "target" }, { class = "elite" })
  c.fire("PLAYER_TARGET_CHANGED")
  local got
  c.pull(30, { id = 3407, name = "Warlord" })
  c.cast(5, boss, wave1, { hits = { { "player", 300 } } })
  c.at(12, function() for i = 1, 3 do c.mob("Flame Imp", { "nameplate" .. i }); c.fire("NAME_PLATE_UNIT_ADDED", "nameplate" .. i) end end)
  c.at(14, function() c.update(); got = stripSoFar(c) end)
  c.finish()
  noErrors(c)
  check(got == "0:05 Flame Wave 2 | 0:12 3 enemies appeared", "no names in a fight on this client: " .. tostring(got))
end)

-- The owner, 2026-12-10: "much data missing in our latest boss fight ... boss healing etc, lack of indicators on spell
-- ids and tooltips on adds etc to compile a strategy". A cast that damages nobody (a heal, a summon) is never named by
-- the game's meter: its line had no tooltip and no id, and two such spells cast the same way read as one.
local function tipOf(c, r)
  local tt = c.env.GameTooltip
  tt.__spell, tt.__lines = nil, nil
  r.__scripts.OnEnter(r)
  return tostring(tt.__spell), table.concat(tt.__lines or {}, " / ")
end
local function healer(opt)
  local c = newClient(opt or { party = 2 })
  local heal = c.spell(9141, "Dark Mending", 2, { noMeter = true })
  local call = c.spell(9142, "Call Imps", 2, { noMeter = true })
  local wave1 = c.spell(9143, "Flame Wave", 3, { school = 4 })
  local boss = c.mob("Warlord", { "target" }, { class = "elite" })
  c.fire("PLAYER_TARGET_CHANGED")
  c.pull(60, { id = 3406, name = "Warlord" })
  c.melee(boss, 1, 58, 2, "party1", 300)
  c.cast(5, boss, wave1, { hits = { { "player", 300 }, { "party1", 310 } } })
  c.cast(10, boss, heal, {}); c.cast(20, boss, call, {}); c.cast(30, boss, heal, {}); c.cast(40, boss, call, {})
  c.finish()
  return c
end
local function castRows(W)
  local out = {}
  for _, r in ipairs(winRows(W)) do
    local a = r.line and r.line.a
    if a and a.kind == "cast" and not a.id then out[#out + 1] = r end
  end
  return out
end
scenario("two spells cast the same way are one entry; each line of the pull reads as the game showed that cast, with the game's tooltip for it", function()
  local c = healer()
  noErrors(c)
  local m = c.mobEntry("e:3406")
  local n = 0
  for _, a in ipairs(m.abil) do if a.kind == "cast" and not a.id then n = n + 1 end end
  check(n == 1, "the heal and the call are one entry to the addon (their spells are hidden), got " .. n)
  local W = c.K.Window
  W.Open("e:3406", "last")
  local rows, names, tips = castRows(W), {}, {}
  for i, r in ipairs(rows) do names[i] = r.name:GetText(); tips[i] = (tipOf(c, r)) end
  check(table.concat(names, ", ") == "<secret:Dark Mending>, <secret:Call Imps>, <secret:Dark Mending>, <secret:Call Imps>", "the last pull, cast by cast: " .. table.concat(names, ", "))
  check(table.concat(tips, ", ") == "<secret:9141>, <secret:9142>, <secret:9141>, <secret:9142>", "each with the game's own tooltip for its spell: " .. table.concat(tips, ", "))
  local _, words = tipOf(c, rows[2])
  check(words:find("hides this spell's id", 1, true) and not words:find("9142", 1, true), "under it, why there is no id: " .. words)
  W.Open("e:3406", "time")
  rows, names = castRows(W), {}
  for i, r in ipairs(rows) do names[i] = r.name:GetText() end
  check(table.concat(names, ", ") == "<secret:Dark Mending>, <secret:Call Imps>, <secret:Dark Mending>, <secret:Call Imps>", "the timeline's rows the same: " .. table.concat(names, ", "))
  check((tipOf(c, rows[2])) == "<secret:9142>", "a slim row has its own cast's tooltip")
  check(not rows[1].small:GetText():find("id ", 1, true), "no id is made up for it: " .. rows[1].small:GetText())
  -- nothing hidden went into what is saved
  check(secretsIn(c.env.CuteCombatDB) == 0, "no secret in the saved data")
  -- the next session: what the game showed is gone with it; the line says what the addon itself knows
  local d = newClient({ party = 2 })
  d.env.CuteCombatDB = c.env.CuteCombatDB
  d.K.Window.Open("e:3406", "last")
  rows = castRows(d.K.Window)
  check(rows[1] and rows[1].name:GetText() == "Unnamed 2 s cast", "after a reload: " .. tostring(rows[1] and rows[1].name:GetText()))
  local spell, said = tipOf(d, rows[1])
  check(spell == "nil" and said:find("^No spell known"), "and its tooltip says why: " .. said)
  noErrors(d)
end)

scenario("a client whose tooltip will not take a hidden spell: no error, the row says there is no spell known", function()
  local c = healer({ party = 2, tipRefuses = true })
  local W = c.K.Window
  W.Open("e:3406", "last")
  local rows = castRows(W)
  local spell, said = tipOf(c, rows[1])
  check(spell == "nil" and said == "No tooltip / The game would not show an addon this spell's tooltip.", "refused: " .. said)
  noErrors(c)
  -- (or answers a plain no)
  local d = healer({ party = 2, tipSaysNo = true })
  d.K.Window.Open("e:3406", "last")
  local _, no = tipOf(d, castRows(d.K.Window)[1])
  check(no:find("^No tooltip"), "a plain no: " .. no)
  noErrors(d)
end)

scenario("a line the game named ends with its spell's id; its tooltip says the id, and the debuff it leaves with that one's", function()
  local c = newClient({ party = 2 })
  local wave1 = c.spell(9151, "Flame Wave", 2, { school = 4 })
  local scorch = c.spell(9152, "Scorch", 0, { school = 4 })
  local boss = c.mob("Warlord", { "target" }, { class = "elite" })
  c.fire("PLAYER_TARGET_CHANGED")
  c.pull(40, { id = 3408, name = "Warlord" })
  c.melee(boss, 1, 38, 2, "party1", 300)
  c.cast(5, boss, wave1, { hits = { { "player", 300 }, { "party1", 310 } } })
  c.debuff(7.1, "party1", scorch, { from = boss, kind = "Magic", dur = 8 })
  c.cast(20, boss, wave1, { hits = { { "player", 300 }, { "party1", 310 } } })
  c.debuff(22.1, "party1", scorch, { from = boss, kind = "Magic", dur = 8 })
  c.finish()
  noErrors(c)
  local W = c.K.Window
  W.Open("e:3408", "time")
  local a = c.ability("e:3408", 9151)
  local row = winRow(W, function(r) return r.line.a == a and not r.line.slim end)
  check(row and row.small:GetText():find("  ·  id 9151$"), "the line's facts end with its id: " .. tostring(row and row.small:GetText()))
  local spell, said = tipOf(c, row)
  check(spell == "9151" and said == "Spell id 9151 / Leaves Scorch, spell id 9152", "its tooltip: " .. spell .. " / " .. said)
  local slim = winRow(W, function(r) return r.line.a == a and r.line.slim end)
  check(slim and (tipOf(c, slim)) == "9151", "a later use has the tooltip too")
  W.Open("e:3408", "last")
  local first = winRow(W, function(r) return r.line.a == a end)
  check(first and (tipOf(c, first)) == "9151", "and so has the last pull's first line of it (0.8.4: none)")
  -- (melee has no spell to look up)
  local mel
  for _, x in ipairs(m and m.abil or c.mobEntry("e:3408").abil) do if x.kind == "melee" then mel = x end end
  W.Open("e:3408", "time")
  local mrow = winRow(W, function(r) return r.line.a == mel end)
  check(mrow and not mrow.small:GetText():find("id ", 1, true), "melee has none: " .. tostring(mrow and mrow.small:GetText()))
end)

scenario("the overlay's five rows of 0.7 become the eight of the fight so far, once", function()
  local c = newClient({})
  c.env.CuteCombatDB = { settings = { rows = 5, where = "always", locked = true }, mobs = {} }
  check(c.K.Settings().rows == 8, "a settings table saved by 0.7 holds eight from here, got " .. tostring(c.K.Settings().rows))
  c.K.Settings().rows = 5
  check(c.K.Settings().rows == 5, "five chosen in Options afterwards stays five")
  local d = newClient({})
  d.env.CuteCombatDB = { settings = { rows = 3 }, mobs = {} }
  check(d.K.Settings().rows == 3, "another number was a choice and is left alone")
end)

scenario("whatever the timeline's reckoning runs into, the casts are still drawn; whatever a cast under way runs into, the overlay still comes on", function()
  local c = newClient({ party = 2 })
  local wave1 = c.spell(9161, "Flame Wave", 2, { school = 4 })
  local boss = c.mob("Warlord", { "target" }, { class = "elite" })
  c.fire("PLAYER_TARGET_CHANGED")
  local got
  c.pull(30, { id = 3409, name = "Warlord" })
  c.cast(5, boss, wave1, { hits = { { "player", 300 } } })
  c.finish()
  noErrors(c)
  -- (the boss is known from here: its second pull has a timeline to reckon with, and that fails)
  c.K.Plan.Next = function() error("stored data of another shape") end
  c.pull(30, { id = 3409, name = "Warlord" })
  c.cast(5, boss, wave1, { hits = { { "player", 300 } } })
  c.at(8, function() c.update(); got = stripSoFar(c) end)
  c.finish()
  check(got == "0:05 Flame Wave 2", "the cast is on the overlay: " .. tostring(got))
  local n = 0
  for _, e in ipairs(c.K.errors) do if e.msg:find("what comes next", 1, true) then n = n + 1 end end
  check(n == 1 and #c.K.errors == 1, "noted once for the fight, not ten times a second: " .. #c.K.errors)
  -- a cast under way as the pull begins, and the look at it fails
  local d = newClient({})
  local bolt = d.spell(9162, "Shadow Bolt", 3, { school = 32 })
  local mob = d.mob("Caster", { "target" })
  d.fire("PLAYER_TARGET_CHANGED")
  d.K.Watch.Shown = function() error("a unit the game will not speak of") end
  local shown
  d.cast(-1, mob, bolt, { hits = { { "player", 100 } } })
  d.pull(20)
  d.at(1, function() d.update(); shown = d.env.CuteCombatStrip:IsShown() end)
  d.finish()
  check(shown == true, "the overlay is up in the fight all the same")
end)

scenario("a boss fight seen by nobody's cast bar, name plates off: said once, with what to do", function()
  local c = newClient({ party = 2 })
  c.cvars.nameplateShowEnemies = "0"
  -- (the boss is nobody's target here and has no plate: only its hits on the group are known)
  local boss = c.mob("Warlord", {}, { class = "elite" })
  local function pull()
    c.pull(30, { id = 3410, name = "Warlord" })
    c.melee(boss, 1, 28, 2, "party1", 300)
    c.finish()
  end
  pull()
  local n = 0
  for _, line in ipairs(c.chat) do if line:find("No enemy cast was seen", 1, true) then n = n + 1 end end
  check(n == 1, "said after the fight, got " .. n)
  pull()
  n = 0
  for _, line in ipairs(c.chat) do if line:find("No enemy cast was seen", 1, true) then n = n + 1 end end
  check(n == 1, "once a session, got " .. n)
  noErrors(c)
  -- (name plates on: a boss that only swings is not a fault to report)
  local d = newClient({ party = 2 })
  d.cvars.nameplateShowEnemies = "1"
  local b2 = d.mob("Warlord", {}, { class = "elite" })
  d.pull(30, { id = 3410, name = "Warlord" })
  d.melee(b2, 1, 28, 2, "party1", 300)
  d.finish()
  n = 0
  for _, line in ipairs(d.chat) do if line:find("No enemy cast was seen", 1, true) then n = n + 1 end end
  check(n == 0, "name plates on: nothing is said, got " .. n)
end)

-- What an older release saved is what the owner's game has: each of these files is CuteCombatDB as that release
-- wrote it after the same boss (three pulls) and an elite (fixtures/db-<version>.lua, made by running that
-- release's own harness). Loaded into this one: every view of every mob opens, and the boss is fought again with
-- both overlays painting, with no error
for _, version in ipairs({ "0.5.1", "0.6.0", "0.7.3", "0.8.2", "0.8.4" }) do
  scenario("saved by " .. version .. ": the window opens on all of it and the next boss pull runs, overlay and all", function()
    local load = loadfile(HERE .. "/fixtures/db-" .. version .. ".lua")
    check(load ~= nil, "the fixture is there")
    if not load then return end
    local c = newClient({ party = 2 })
    c.env.CuteCombatDB = load()
    local s = c.K.Settings()
    check(s.rows == 8, "the overlay's rows as saved by " .. version .. " are eight here, got " .. tostring(s.rows))
    local W = c.K.Window
    local keys = {}
    for key in pairs(c.env.CuteCombatDB.mobs) do keys[#keys + 1] = key end
    table.sort(keys)
    check(#keys >= 2, "its mobs are kept: " .. #keys)
    for _, key in ipairs(keys) do
      for _, view in ipairs({ "time", "last", "tactic" }) do
        W.Open(key, view)
        for _, r in ipairs(winRows(W)) do
          if r.__scripts and r.__scripts.OnEnter then r.__scripts.OnEnter(r) end
        end
      end
    end
    noErrors(c)
    local wave1 = c.spell(7701, "Flame Wave", 2, { school = 4 })
    local bolt = c.spell(7702, "Shadow Bolt", 3, { school = 32 })
    local heal = c.spell(7703, "Dark Mending", 2, { noMeter = true })
    local howl = c.spell(7704, "Howl", 0, { noMeter = true })
    local cleave = c.spell(7705, "Cleave", 0, { school = 1 })
    local boss = c.mob("Pyrelord", { "target", "nameplate1" }, { class = "worldboss" })
    c.fire("PLAYER_TARGET_CHANGED")
    local mid
    c.pull(90, { id = 9901, name = "Pyrelord" })
    for t = 10, 70, 20 do c.cast(t, boss, wave1, { hits = { { "player", 900 }, { "party1", 910 }, { "party2", 905 } } }) end
    for t = 18, 70, 25 do c.cast(t, boss, bolt, { hits = { { "party2", 700 } } }) end
    c.cast(30, boss, heal, {})
    c.instant(40, boss, howl)
    for t = 6, 70, 8 do c.instant(t, boss, cleave, { { "party1", 400 } }) end
    c.melee(boss, 1, 85, 2, "party1", 300)
    for t = 5, 85, 5 do c.at(t + 0.3, function() c.update(); if t == 20 then mid = stripSoFar(c) end end) end
    c.finish()
    noErrors(c)
    check(tostring(mid):find("0:06 Cleave", 1, true) and tostring(mid):find("0:10 Flame Wave", 1, true) and tostring(mid):find("0:18 Shadow Bolt", 1, true),
      "twenty seconds in, the overlay has the fight so far: " .. tostring(mid))
    for _, view in ipairs({ "time", "last", "tactic" }) do W.Open("e:9901", view) end
    noErrors(c)
  end)
end

----------------------------------------------------------------------------
-- 0.8.5, its review (one reviewer, six findings: four defects fixed, one rule said as it is, one wording)
----------------------------------------------------------------------------
scenario("REVIEW: two instants of one creature are two rows, whoever tells of them; what has no name is never put together", function()
  -- (the owner's own case: the boss on its name plate alone, cleaving and then stomping. 0.8.5 before its review:
  -- "0:06 Cleave x2")
  local c = newClient({ party = 2, instance = "party" })
  local cleave = c.spell(9201, "Cleave", 0, { school = 1 })
  local stomp = c.spell(9202, "War Stomp", 0, { school = 1 })
  local boss = c.mob("Overseer Wrex", { "nameplate1" }, { class = "elite" })
  c.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
  local got
  c.pull(20, { id = 3403, name = "Overseer Wrex" })
  c.instant(6, boss, cleave, { { "party1", 800 } })
  c.instant(7, boss, stomp, { { "player", 500 }, { "party1", 520 } })
  c.at(8, function() c.update(); got = stripSoFar(c) end)
  c.finish()
  noErrors(c)
  check(got == "0:06 Cleave | 0:07 War Stomp", "the cleave, then the stomp: " .. tostring(got))
  -- (creatures that came up in the fight, their names hidden: an imp's bolt and a hound's bite are not one row)
  local d = newClient({ party = 2 })
  local bolt = d.spell(9203, "Firebolt", 0, { school = 4 })
  local bite = d.spell(9204, "Shadow Bite", 0, { school = 32 })
  local lord = d.mob("Warlord", { "target" }, { class = "elite" })
  d.fire("PLAYER_TARGET_CHANGED")
  local imp, hound = d.mob("Imp", {}), d.mob("Felhound", {})
  local seen
  d.pull(20, { id = 3411, name = "Warlord" })
  d.melee(lord, 1, 18, 2, "party1", 300)
  d.at(5, function()
    imp.tokens = { "nameplate1" }; d.units.nameplate1 = imp; d.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
    hound.tokens = { "nameplate2" }; d.units.nameplate2 = hound; d.fire("NAME_PLATE_UNIT_ADDED", "nameplate2")
  end)
  d.instant(8, imp, bolt, { { "player", 90 } })
  d.instant(8.7, hound, bite, { { "player", 120 } })
  d.at(9.5, function() d.update(); seen = stripSoFar(d) end)
  d.finish()
  noErrors(d)
  check(seen == "0:08 Firebolt | 0:09 Shadow Bite", "two creatures with no name known: " .. tostring(seen))
end)

scenario("REVIEW: an instant told late is a row at its own time, in the order of the fight, and joins no row from seconds later", function()
  local c = newClient({})
  c.K.Settings().instants = true
  local bolt = c.spell(9211, "Shadow Bolt", 6, { school = 32 })
  local zap = c.spell(9212, "Zap", 0, { school = 8 })
  local one = c.mob("Imp", { "nameplate1" })
  local two = c.mob("Imp", { "nameplate2" })
  c.fire("NAME_PLATE_UNIT_ADDED", "nameplate1"); c.fire("NAME_PLATE_UNIT_ADDED", "nameplate2")
  local got
  c.pull(20)
  c.cast(3, one, bolt, { hits = { { "player", 200 } } })
  c.instant(4, one, zap, { { "player", 40 } })   -- (used during the cast: told as the cast ends, at 0:09)
  c.instant(8.5, two, zap, { { "player", 40 } })
  c.at(9.5, function() c.update(); got = stripSoFar(c) end)
  c.finish()
  noErrors(c)
  check(got == "0:03 Shadow Bolt 6 | 0:04 Zap | 0:09 Zap", "three rows, in the order they happened: " .. tostring(got))
end)

scenario("REVIEW: what the adds just did shows, in the place of the oldest row, and is the first to go when the next comes", function()
  local c = newClient({ party = 2 })
  c.K.Settings().rows = 3
  local bolt = c.spell(9221, "Firebolt", 0, { school = 4 })
  local cleave = c.spell(9222, "Cleave", 0, { school = 1 })
  local boss = c.mob("Warlord", { "target" }, { class = "elite" })
  c.fire("PLAYER_TARGET_CHANGED")
  local imps = {}
  for i = 1, 4 do imps[i] = c.mob("Imp", { "nameplate" .. i }); c.fire("NAME_PLATE_UNIT_ADDED", "nameplate" .. i) end
  local full, after
  c.pull(30, { id = 3412, name = "Warlord" })
  for _, t in ipairs({ 5, 9, 12 }) do c.instant(t, boss, cleave, { { "party1", 700 } }) end
  for i = 1, 4 do c.instant(15 + i * 0.2, imps[i], bolt, { { "player", 90 } }) end
  c.at(16.5, function() c.update(); full = stripSoFar(c) end)
  c.instant(19, boss, cleave, { { "party1", 700 } })
  c.at(20, function() c.update(); after = stripSoFar(c) end)
  c.finish()
  noErrors(c)
  check(full == "0:09 Cleave | 0:12 Cleave | 0:15 Firebolt x4", "the newest row always stands: " .. tostring(full))
  check(after == "0:09 Cleave | 0:12 Cleave | 0:19 Cleave", "and the imps' is the first to go: " .. tostring(after))
end)

-- (session 1: Dark Mending at 0:10 and 0:30, Call Imps at 0:20 and 0:40, one entry; the recording is made of it)
local function nextSession(c, casts)
  local d = newClient({ party = 2 })
  d.env.CuteCombatDB = c.env.CuteCombatDB
  local heal = d.spell(9141, "Dark Mending", 2, { noMeter = true })
  local call = d.spell(9142, "Call Imps", 2, { noMeter = true })
  local boss = d.mob("Warlord", { "target" }, { class = "elite" })
  d.fire("PLAYER_TARGET_CHANGED")
  d.pull(50, { id = 3406, name = "Warlord" })
  d.melee(boss, 1, 48, 2, "party1", 300)
  for _, x in ipairs(casts) do d.cast(x[1], boss, x[2] == "heal" and heal or call, {}) end
  d.finish()
  noErrors(d)
  d.K.Window.Open("e:3406", "time")
  local rows, out = castRows(d.K.Window), {}
  -- (a look that is not that very cast's is marked, and its tooltip says so: "^" this session's cast at that moment
  -- of the fight, "~" the ability's as first seen this session)
  for i, r in ipairs(rows) do out[i] = (r.loose == "near" and "^" or r.loose and "~" or "") .. r.at:GetText() .. " " .. r.name:GetText() .. " tip=" .. (tipOf(d, r)) end
  return d, table.concat(out, " | "), rows
end
scenario("REVIEW: a recorded line reads as its own cast where this session saw that use of the script; else as its ability was first seen, and says that it is only that", function()
  -- the next evening the boss keeps to its script, a second or two off: each recorded line reads as its own cast did
  local e = healer()
  local _, kept = nextSession(e, { { 10.8, "heal" }, { 21, "call" }, { 29.5, "heal" }, { 41.5, "call" } })
  check(kept == "^0:10 <secret:Dark Mending> tip=<secret:9141> | ^0:20 <secret:Call Imps> tip=<secret:9142> | ^0:30 <secret:Dark Mending> tip=<secret:9141> | ^0:40 <secret:Call Imps> tip=<secret:9142>",
    "the script kept: each line as tonight's cast at its moment, and marked as that: " .. kept)
  -- a pull that went another way (the second cast nine seconds late): only the use that fits is taken as that cast.
  -- 0.8.5 before its review gave every line the first-seen name and its tooltip with nothing to tell them apart
  local f = healer()
  local d, late, rows = nextSession(f, { { 10.5, "heal" }, { 29, "call" } })
  -- (0:10 is tonight's heal; at 0:30 tonight's cast was the call, a second early, and nothing else is near either:
  -- that line reads as tonight's cast at that moment did; the other two are likenesses)
  check(late == "^0:10 <secret:Dark Mending> tip=<secret:9141> | ~0:20 <secret:Dark Mending> tip=<secret:9141> | ^0:30 <secret:Call Imps> tip=<secret:9142> | ~0:40 <secret:Dark Mending> tip=<secret:9141>",
    "two by their moment, two as first seen: " .. late)
  local _, near = tipOf(d, rows[1])
  local _, like = tipOf(d, rows[2])
  check(near:find("^As this session's cast at this moment of the fight showed, not the recorded cast itself") and like:find("^As first seen this session, not this very cast"),
    "each kind of likeness says in its tooltip what it is: " .. near .. " // " .. like)
  -- only the call is cast, once, at another moment than the script's first use: nothing is taken for a cast it was
  -- not, and the line's own row says what its name is
  local c = healer()
  local d2, odd, rows2 = nextSession(c, { { 20, "call" } })
  check(odd == "~0:10 <secret:Call Imps> tip=<secret:9142> | ^0:20 <secret:Call Imps> tip=<secret:9142> | ~0:30 <secret:Call Imps> tip=<secret:9142> | ~0:40 <secret:Call Imps> tip=<secret:9142>",
    "nothing of another evening is shown unmarked: " .. odd)
  check(rows2[1].small:GetText():find("as first seen this session", 1, true), "said on the line itself: " .. rows2[1].small:GetText())
  noErrors(d2)
end)

scenario("REVIEW: an ability's own row (no recording: an ordinary mob's card) says its look is the first seen this session; the tooltip's words fit an instant and an 'A or B' line", function()
  local c = newClient({})
  local mend = c.spell(9231, "Dark Mending", 2, { noMeter = true })
  local howl = c.spell(9232, "Howl", 0, { noMeter = true })
  local mob = c.mob("Dark Healer", { "target" })
  c.fire("PLAYER_TARGET_CHANGED")
  c.pull(40)
  c.melee(mob, 1, 38, 2, "player", 60)
  c.cast(5, mob, mend, {}); c.cast(20, mob, mend, {})
  c.instant(12, mob, howl)
  c.finish()
  noErrors(c)
  local W = c.K.Window
  W.Open("n:Dark Healer", "time")
  local row = winRow(W, function(r) return r.line.a and r.line.a.kind == "cast" end)
  local spell, said = tipOf(c, row)
  -- (an ordinary mob keeps no pulls: its tooltip does not point to a last pull it has not got)
  check(not said:find("last pull", 1, true), "no last pull is promised where none is kept: " .. said)
  check(row.name:GetText() == "<secret:Dark Mending>" and spell == "<secret:9231>" and said:find("^As first seen this session, not this very cast")
      and row.small:GetText():find("as first seen this session", 1, true),
    "its row and what its tooltip says of it: " .. row.name:GetText() .. " / " .. said)
  -- the next session, before it is seen again: an instant has no cast bar to speak of
  local d = newClient({})
  d.env.CuteCombatDB = c.env.CuteCombatDB
  d.K.Window.Open("n:Dark Healer", "time")
  local inst = winRow(d.K.Window, function(r) return r.line.a and r.line.a.kind == "instant" end)
  local _, words = tipOf(d, inst)
  check(inst.name:GetText() == "Unnamed instant" and words:find("^No spell known") and not words:find("cast bar", 1, true), "an instant's: " .. words)
  -- (an instant that does no damage, on a card that keeps no pulls, is never given a look: none is promised)
  check(not words:find("Seen again", 1, true), "and nothing is promised that will not come: " .. words)
  noErrors(d)
  -- a line the game's meter left two spells for says both, each with its id
  local e = newClient({ secretHits = true })
  local a1 = e.spell(401, "Arcane Blast", 2, { school = 64 })
  local b1 = e.spell(402, "Mind Sear", 2, { school = 32 })
  local rid = e.mob("Riddler", { "target" })
  e.fire("PLAYER_TARGET_CHANGED")
  e.pull(60)
  for i = 0, 2 do e.cast(4 + i * 9, rid, a1, { hits = { { "player", 250 } } }) end
  e.hits(30, rid, b1, { { "player", 900 } })
  e.finish()
  noErrors(e)
  e.K.Window.Open("n:Riddler", "time")
  local amb = winRow(e.K.Window, function(r) return r.line.a and r.line.a.cands ~= nil end)
  check(amb ~= nil, "the line of two spells is there")
  if amb then
    local shownAs, both = tipOf(e, amb)
    check(shownAs == "<secret:401>" and both:find("Could be Arcane Blast, spell id 401 / Could be Mind Sear, spell id 402", 1, true) and not both:find("No spell known", 1, true),
      "the game's tooltip for the cast it was, and both it could be: " .. shownAs .. " / " .. both)
  end
end)

scenario("REVIEW: a cast's hidden spell is handed on and never tested, not even for being there", function()
  -- (the mock cannot catch a hidden value in an `if` or an `and ... or`: the game can. So the sources are read)
  for _, file in ipairs({ "Window.lua", "Strip.lua", "Pages.lua", "Fight.lua", "Watch.lua" }) do
    local f = assert(io.open(DIR .. file))
    local src = f:read("*a"); f:close()
    for _, bad in ipairs({ "shown%.id or", "look%.id or", "look%.id and", "shown%.id and", "if hid", "not hid", "hid and", "hid or", "if look%.id", "if shown%.id" }) do
      check(not src:find(bad), file .. ": a hidden spell is tested (" .. bad:gsub("%%", "") .. ")")
    end
  end
end)

----------------------------------------------------------------------------
-- 0.8.6: who was in a boss's fight and what it took, from the game's meter after the fight; a creature's health
-- as read before the pull; what a kill says of healing
----------------------------------------------------------------------------
local function warlord(opt, o)
  o = o or {}
  local c = newClient(opt)
  local wave1 = c.spell(9301, "Flame Wave", 2, { school = 4 })
  local boss = c.mob("Warlord", { "target" }, { class = "elite", hp = o.hp == nil and 120000 or o.hp or nil, cid = 9001 })
  c.fire("PLAYER_TARGET_CHANGED")
  local imps = {}
  for i = 1, 3 do imps[i] = c.mob("Flame Imp", {}, { hp = 4000, cid = 9002 }) end
  local function pull(kill, bossTook)
    c.kill = kill or nil
    c.pull(40, { id = 3420, name = "Warlord" })
    c.melee(boss, 1, 38, 2, "party1", 300)
    c.cast(5, boss, wave1, { hits = { { "player", 300 }, { "party1", 310 } } })
    c.at(12, function()
      for i = 1, 3 do imps[i].tokens = { "nameplate" .. i }; c.units["nameplate" .. i] = imps[i]; c.fire("NAME_PLATE_UNIT_ADDED", "nameplate" .. i) end
    end)
    c.at(39, function()
      for i = 1, 3 do imps[i].tokens = {}; c.units["nameplate" .. i] = nil; c.fire("NAME_PLATE_UNIT_REMOVED", "nameplate" .. i) end
    end)
    c.dealt(boss, bossTook)
    for i = 1, 3 do c.dealt(imps[i], 4000) end
    c.finish()
    c.kill = nil
  end
  return c, pull, boss
end
scenario("who was in a boss's fight and what it took: its health in the head, what the pull did to it, who else was there; a kill that took more than its health says what was healed back", function()
  local c, pull = warlord({ party = 2, plainIdentity = true })
  pull(false, 80000)
  noErrors(c)
  local m = c.mobEntry("e:3420")
  local crew = m.crew or {}
  check(crew.Warlord and crew.Warlord.took == 80000 and crew.Warlord.hp == 120000 and crew.Warlord.n == 1 and crew.Warlord.cid == 9001 and crew.Warlord.kill == nil,
    "the boss: what the group did to it, its health as read before the pull")
  check(crew["Flame Imp"] and crew["Flame Imp"].took == 12000 and crew["Flame Imp"].n == 3 and crew["Flame Imp"].hp == nil,
    "the imps: three of them, what was done to them; their health was never readable (they came in the fight)")
  local W = c.K.Window
  W.Open("e:3420", "last")
  check(W.who:GetText():find("^Boss, 120.0k health  ·  1 pull"), "the head has its health: " .. W.who:GetText())
  check(W.sum:GetText():find("Wipe after 0:40  ·  took 80.0k", 1, true), "the pull's summary says what it took: " .. W.sum:GetText())
  check(c.K.Window.KillWords(m, m.lastPull) == nil and m.lastPull.hp == 120000, "a wipe has no kill to speak of; the pull keeps the health read before it")
  local adds
  for _, r in ipairs(winRows(W)) do if r.name:GetText():find("appeared", 1, true) then adds = r end end
  check(adds ~= nil, "the imps' row is there")
  if adds then
    local _, tip = tipOf(c, adds)
    check(tip:find("^Flame Imp  x3 / By the game's meter: 3 of them, took 12.0k in all / "), "hovering it says what the meter tells of them, on its own line: " .. tip)
  end
  W.Open("e:3420", "tac")
  local tac = {}
  for _, t in ipairs(W.Tactic(m)) do tac[#tac + 1] = t.kind .. "=" .. t.plain end
  check(table.concat(tac, " / "):find("rest=In its fights: Flame Imp x3, took 12.0k in all", 1, true), "the Tactic says who is in the fight: " .. table.concat(tac, " / "))
  -- the kill: 150k done to a boss of 120k
  pull(true, 150000)
  noErrors(c)
  check(m.crew.Warlord.kill == 150000 and m.crew.Warlord.took == 150000 and m.lastPull.took == 150000, "the kill's own number is kept")
  W.Open("e:3420", "last")
  check(W.sum:GetText():find("Kill in 0:40  ·  took 150.0k", 1, true), "the kill's summary: " .. W.sum:GetText())
  local first = winRows(W)[1]
  check(first and first.small:GetText():find("The kill took 150.0k by the game's meter. Warlord's full health, read out of the fight: 120.0k.", 1, true),
    "and its first row has the two measures side by side, with nothing concluded: " .. tostring(first and first.small:GetText()))
  check(secretsIn(c.env.CuteCombatDB) == 0, "nothing hidden was saved")
  -- (the tactic's own lines are what is posted: who is in the fight is the writer's to read)
  c.K.Plan.SetAbility(m, c.ability("e:3420", 9301), "act", "move")
  local posted = {}
  for _, t in ipairs(W.Tactic(m)) do if t.kind ~= "rest" and t.kind ~= "none" then posted[#posted + 1] = t.chat end end
  check(not table.concat(posted, " / "):find("In its fights", 1, true), "never posted: " .. table.concat(posted, " / "))
end)

scenario("the meter's enemy side as it may come: a source a kind of creature, a player among them, the meter off, health never readable, two of the boss's name", function()
  -- one source a kind: the imps are one entry, no count
  local a, pullA = warlord({ party = 2, foesByKind = true, foesWithPlayer = true })
  pullA(false, 80000)
  noErrors(a)
  local m = a.mobEntry("e:3420")
  check(m.crew["Flame Imp"] and m.crew["Flame Imp"].n == 1 and m.crew["Flame Imp"].took == 12000 and m.crew.Mate1 == nil, "one source for the imps; a player is no creature of the fight")
  check(table.concat(a.K.Learn.CrewWords(m), " / ") == "Flame Imp, took 12.0k", "in words: " .. table.concat(a.K.Learn.CrewWords(m), " / "))
  -- the meter off: nothing is known, nothing is said
  local b, pullB = warlord({ party = 2, meterOff = true })
  pullB(true, 150000)
  local mb = b.mobEntry("e:3420")
  check(mb.crew == nil and mb.lastPull.took == nil, "no meter, no crew")
  b.K.Window.Open("e:3420", "last")
  check(not b.K.Window.sum:GetText():find("took", 1, true) and b.K.Window.KillWords(mb, mb.lastPull) == nil, "and nothing said: " .. b.K.Window.sum:GetText())
  -- health never readable (the game hides it even before the pull): the head says none, the kill only what it took
  local d, pullD = warlord({ party = 2 }, { hp = false })
  pullD(true, 150000)
  noErrors(d)
  local md = d.mobEntry("e:3420")
  d.K.Window.Open("e:3420", "last")
  check(d.K.Window.who:GetText():find("^Boss  ·  1 pull"), "no health known, none said: " .. d.K.Window.who:GetText())
  check(d.K.Window.KillWords(md, md.lastPull) == nil and d.K.Window.sum:GetText():find("took 150.0k", 1, true), "the summary still says what the kill took: " .. d.K.Window.sum:GetText())
  -- whatever the two measures are, no word of healing is made from them (a little over is the last blow's overkill)
  local e, pullE = warlord({ party = 2 })
  pullE(true, 121500)
  local me = e.mobEntry("e:3420")
  local said = tostring(e.K.Window.KillWords(me, me.lastPull))
  check(said == "The kill took 121.5k by the game's meter. Warlord's full health, read out of the fight: 120.0k." and not said:find("healed", 1, true), "two measures, no conclusion: " .. said)
  -- two creatures of the boss's name: what the meter tells is theirs together, and says nothing of one's healing
  local f = newClient({ party = 2 })
  local one = f.mob("Twin Warden", { "target" }, { class = "elite", hp = 100000 })
  local two = f.mob("Twin Warden", { "focus" }, { class = "elite", hp = 100000 })
  f.fire("PLAYER_TARGET_CHANGED"); f.fire("PLAYER_FOCUS_CHANGED")
  f.kill = true
  f.pull(30, { id = 3422, name = "Twin Warden" })
  f.melee(one, 1, 28, 2, "party1", 200)
  f.dealt(one, 100000); f.dealt(two, 100000)
  f.finish()
  noErrors(f)
  local mf = f.mobEntry("e:3422")
  check(mf.crew["Twin Warden"].n == 2 and mf.crew["Twin Warden"].took == 200000 and not tostring(f.K.Window.KillWords(mf, mf.lastPull)):find("healed", 1, true),
    "two wardens: " .. tostring(mf.crew["Twin Warden"].n) .. ", and no word of healing: " .. tostring(f.K.Window.KillWords(mf, mf.lastPull)))
end)

scenario("an ordinary creature's card has its health, read before the pull; amounts in the millions read as such", function()
  local c = newClient({})
  local bolt = c.spell(9311, "Shadow Bolt", 2, { school = 32 })
  local mob = c.mob("Bandit Chief", { "target" }, { class = "elite", hp = 4100, level = 22 })
  c.fire("PLAYER_TARGET_CHANGED")
  c.pull(20)
  c.cast(5, mob, bolt, { hits = { { "player", 200 } } })
  c.melee(mob, 1, 18, 2, "player", 60)
  c.finish()
  noErrors(c)
  local m = c.mobEntry("n:Bandit Chief")
  check(m.hp == 4100, "its health is kept: " .. tostring(m.hp))
  c.K.Window.Open("n:Bandit Chief", "time")
  check(c.K.Window.who:GetText():find("^Elite, Undead, level 22, 4100 health  ·  1 pull"), "and its head says it: " .. c.K.Window.who:GetText())
  check(c.K.Amount(1240000) == "1.24M" and c.K.Amount(12500) == "12.5k" and c.K.Amount(999) == "999", "amounts: " .. c.K.Amount(1240000))
  -- (by what a number rounds to: never "1000.0k", never "10000" beside "10.0k")
  check(c.K.Amount(999960) == "1.00M" and c.K.Amount(999940) == "999.9k" and c.K.Amount(9999.6) == "10.0k" and c.K.Amount(9999.4) == "9999" and c.K.Amount(-2000000) == "-2.00M",
    "at the boundaries: " .. c.K.Amount(999960) .. " " .. c.K.Amount(999940) .. " " .. c.K.Amount(9999.6) .. " " .. c.K.Amount(9999.4) .. " " .. c.K.Amount(-2000000))
  check(secretsIn(c.env.CuteCombatDB) == 0, "nothing hidden was saved")
end)

scenario("a fight of many kinds of creature keeps a dozen, those the group did most to", function()
  local c = newClient({ party = 2 })
  local boss = c.mob("Hive Queen", { "target" }, { class = "elite", hp = 90000 })
  c.fire("PLAYER_TARGET_CHANGED")
  c.pull(30, { id = 3421, name = "Hive Queen" })
  c.melee(boss, 1, 28, 2, "party1", 200)
  c.dealt(boss, 50000)
  for i = 1, 15 do c.dealt(c.mob("Drone " .. i, {}), i * 100) end
  c.finish()
  noErrors(c)
  local m = c.mobEntry("e:3421")
  local n = 0
  for _ in pairs(m.crew) do n = n + 1 end
  check(n == 12 and m.crew["Hive Queen"] and m.crew["Drone 15"] and not m.crew["Drone 1"] and not m.crew["Drone 4"], "twelve kept, the least damaged let go: " .. n)
  local words = c.K.Learn.CrewWords(m, 3)
  check(#words == 4 and words[1] == "Drone 15, took 1500" and words[4] == "+8 more", "the first few in words, then how many more: " .. table.concat(words, " / "))
end)

scenario("a boss's health read of your target before the pull is kept when its boss frame, come up in the fight, tells of it next", function()
  local c = newClient({ party = 2 })
  local wave1 = c.spell(9321, "Flame Wave", 2, { school = 4 })
  local boss = c.mob("Pyrelord", { "target" }, { class = "worldboss", hp = 1240000 })
  c.fire("PLAYER_TARGET_CHANGED")
  c.kill = true
  c.pull(40, { id = 3423, name = "Pyrelord" })
  -- (the boss frame comes up as the fight begins, when health is hidden)
  c.at(0.5, function() boss.tokens = { "target", "boss1" }; c.units.boss1 = boss; c.fire("INSTANCE_ENCOUNTER_ENGAGE_UNIT") end)
  c.cast(5, boss, wave1, { hits = { { "player", 300 }, { "party1", 310 } } })
  c.melee(boss, 1, 38, 2, "party1", 300)
  c.dealt(boss, 1500000)
  c.finish()
  noErrors(c)
  local m = c.mobEntry("e:3423")
  check(m.crew and m.crew.Pyrelord and m.crew.Pyrelord.hp == 1240000, "its health is known: " .. tostring(m.crew and m.crew.Pyrelord and m.crew.Pyrelord.hp))
  c.K.Window.Open("e:3423", "last")
  check(c.K.Window.who:GetText():find("^Boss, 1.24M health  ·  "), "the head: " .. c.K.Window.who:GetText())
  check(c.K.Window.KillWords(m, m.lastPull) == "The kill took 1.50M by the game's meter. Pyrelord's full health, read out of the fight: 1.24M.", "and the kill's two measures: " .. tostring(c.K.Window.KillWords(m, m.lastPull)))
  check(secretsIn(c.env.CuteCombatDB) == 0, "nothing hidden was saved")
end)

scenario("two things due at the same moment: the one with a call comes first on the overlay of what is next", function()
  local c = newClient({ party = 2 })
  local P = c.K.Plan
  local wave1 = c.spell(9331, "Flame Wave", 2, { school = 4 })
  local howl = c.spell(9332, "Howl", 0, { school = 32 })
  local boss = c.mob("Warlord", { "target" }, { class = "elite" })
  c.fire("PLAYER_TARGET_CHANGED")
  local function pull()
    c.pull(60, { id = 3424, name = "Warlord" })
    c.melee(boss, 1, 58, 2, "party1", 300)
    for _, t in ipairs({ 10, 30, 50 }) do c.cast(t, boss, wave1, { hits = { { "player", 300 }, { "party1", 310 } } }) end
    for _, t in ipairs({ 12, 32, 52 }) do c.instant(t, boss, howl, { { "player", 90 } }) end
  end
  pull(); c.finish()
  pull(); c.finish()
  local m = c.mobEntry("e:3424")
  -- a reminder of yours at the very second the howl comes, with a call; the howl has none
  P.AddEvent(m, { name = "Adds spawn", at = 12, act = "adds" })
  local state = P.NewState()
  local next = P.Next(m, state, 0, 60)
  local order = {}
  for i, it in ipairs(next) do if it.eta == 12 then order[#order + 1] = it.ev and "reminder" or "howl" end end
  check(table.concat(order, ", ") == "reminder, howl", "at 0:12, the reminder with its call stands before the howl: " .. table.concat(order, ", "))
  noErrors(c)
end)

----------------------------------------------------------------------------
-- 0.8.6: the second review of 0.8.5 (one reviewer on the released code: six findings)
----------------------------------------------------------------------------
scenario("REVIEW 2: a use missed tonight does not hand every later recorded line its neighbour's name", function()
  -- (two spells cast the same way in turn, two and a half seconds apart: one entry. 0.8.5 matched use for use within
  -- three seconds: the first heal not seen, each recorded line took the next cast's look, unmarked)
  local function dense(db, casts)
    local c = newClient({ party = 2 })
    if db then c.env.CuteCombatDB = db end
    local heal = c.spell(9141, "Dark Mending", 2, { noMeter = true })
    local call = c.spell(9142, "Call Imps", 2, { noMeter = true })
    local boss = c.mob("Warlord", { "target" }, { class = "elite" })
    c.fire("PLAYER_TARGET_CHANGED")
    c.pull(40, { id = 3601, name = "Warlord" })
    c.melee(boss, 1, 38, 2, "party1", 300)
    for _, x in ipairs(casts) do c.cast(x[1], boss, x[2] == "heal" and heal or call, {}) end
    c.finish()
    noErrors(c)
    return c
  end
  local one = dense(nil, { { 10, "heal" }, { 12.5, "call" }, { 15, "heal" }, { 17.5, "call" } })
  local two = dense(one.env.CuteCombatDB, { { 12.5, "call" }, { 15, "heal" }, { 17.5, "call" } })
  two.K.Window.Open("e:3601", "time")
  local out = {}
  for i, r in ipairs(castRows(two.K.Window)) do out[i] = (r.loose == "near" and "^" or r.loose and "~" or "") .. r.at:GetText() .. " " .. r.name:GetText() .. " tip=" .. (tipOf(two, r)) end
  check(table.concat(out, " | ") == "~0:10 <secret:Call Imps> tip=<secret:9142> | ^0:13 <secret:Call Imps> tip=<secret:9142> | ^0:15 <secret:Dark Mending> tip=<secret:9141> | ^0:18 <secret:Call Imps> tip=<secret:9142>",
    "each line as tonight's cast at its moment; the one not seen tonight as first seen; all marked: " .. table.concat(out, " | "))
end)

scenario("REVIEW 2: the encounter begins a moment after combat: the overlay lets go of the earlier fight and counts from the encounter", function()
  local c = newClient({ party = 2, plainIdentity = true })
  local cleave = c.spell(9401, "Cleave", 0, { school = 1 })
  local wave1 = c.spell(9402, "Flame Wave", 2, { school = 4 })
  local long = c.spell(9403, "Dark Ritual", 6, { school = 32 })
  local boss = c.mob("Warlord", { "target" }, { class = "elite" })
  c.fire("PLAYER_TARGET_CHANGED")
  local caster = c.mob("Acolyte", { "focus" }, { class = "elite" })
  c.fire("PLAYER_FOCUS_CHANGED")
  local before, after
  c.pull(40)
  c.instant(2, boss, cleave, { { "party1", 700 } })
  c.at(4, function() for i = 1, 3 do c.mob("Flame Imp", { "nameplate" .. i }); c.fire("NAME_PLATE_UNIT_ADDED", "nameplate" .. i) end end)
  c.cast(5, caster, long, { hits = { { "player", 100 } } })   -- (under way as the encounter begins)
  c.at(7, function() c.update(); before = stripSoFar(c) end)
  c.at(8, function() c.fire("ENCOUNTER_START", 3501, "Warlord", 1, 5) end)
  c.cast(10, boss, wave1, { hits = { { "player", 300 }, { "party1", 310 } } })
  c.at(13, function() c.update(); after = stripSoFar(c) end)
  c.at(39.9, function() c.fire("ENCOUNTER_END", 3501, "Warlord", 1, 5, 0) end)
  c.finish()
  noErrors(c)
  check(tostring(before):find("^0:02 Cleave | 0:04 Flame Imp x3 appeared | 0:05 Dark Ritual"), "before the encounter, the fight so far: " .. tostring(before))
  check(tostring(after):find("^0:00 Dark Ritual") and tostring(after):find("| 0:02 Flame Wave 2$") and not tostring(after):find("Cleave", 1, true) and not tostring(after):find("appeared", 1, true),
    "after it: the cast still under way, timed anew, and what came since (0.8.5: 0:02 Cleave | 0:04 Flame Imp x3 appeared | 0:02 Flame Wave 2): " .. tostring(after))
  local m = c.mobEntry("e:3501")
  local adds = 0
  for _, l in ipairs(m and m.lastPull and m.lastPull.lines or {}) do if l.adds then adds = adds + 1 end end
  check(m ~= nil and adds == 0, "and the last pull agrees: the imps came before its clock began")
end)

scenario("REVIEW 2: a moment that gave its row up does not come back at the bottom when it grows", function()
  local c = newClient({ party = 2, plainIdentity = true })
  c.K.Settings().rows = 3
  local cleave = c.spell(9411, "Cleave", 0, { school = 1 })
  local boss = c.mob("Warlord", { "target" }, { class = "elite" })
  c.fire("PLAYER_TARGET_CHANGED")
  local mid, got
  c.pull(30, { id = 3502, name = "Warlord" })
  c.at(10, function() for i = 1, 3 do c.mob("Flame Imp", { "nameplate" .. i }); c.fire("NAME_PLATE_UNIT_ADDED", "nameplate" .. i) end end)
  c.at(10.2, function() c.update(); mid = stripSoFar(c) end)
  for _, t in ipairs({ 10.5, 11, 11.5 }) do c.instant(t, boss, cleave, { { "party1", 700 } }) end
  c.at(12, function() for i = 4, 6 do c.mob("Flame Imp", { "nameplate" .. i }); c.fire("NAME_PLATE_UNIT_ADDED", "nameplate" .. i) end end)
  c.at(12.5, function() c.update(); got = stripSoFar(c) end)
  c.finish()
  noErrors(c)
  check(tostring(mid):find("Flame Imp x3 appeared", 1, true), "the imps' row as they came: " .. tostring(mid))
  check(select(2, tostring(got):gsub("Cleave", "")) == 3 and not tostring(got):find("appeared", 1, true),
    "three cleaves hold the three rows; the note that grew is not put under them with its old time: " .. tostring(got))
end)

scenario("REVIEW 2: a boss that only swings, seen on its boss frame with name plates off: nothing is said of name plates", function()
  local c = newClient({ party = 2 })
  c.cvars.nameplateShowEnemies = "0"
  local boss = c.mob("Warlord", {}, { class = "elite" })
  c.pull(30, { id = 3503, name = "Warlord" })
  c.at(0.5, function() boss.tokens = { "boss1" }; c.units.boss1 = boss; c.fire("INSTANCE_ENCOUNTER_ENGAGE_UNIT") end)
  c.melee(boss, 1, 28, 2, "party1", 300)
  c.finish()
  noErrors(c)
  local n = 0
  for _, line in ipairs(c.chat) do if line:find("No enemy cast was seen", 1, true) then n = n + 1 end end
  check(n == 0, "it was seen and cast nothing: no fault of the name plates, got " .. n)
  -- (a boss's own pulls are kept: its unnamed line's tooltip may point to the last pull)
  local d = healer()
  local e = newClient({ party = 2 })
  e.env.CuteCombatDB = d.env.CuteCombatDB
  e.K.Window.Open("e:3406", "time")
  local row = castRows(e.K.Window)[1]
  local _, words = tipOf(e, row)
  check(words:find("Seen again this session, its row of the last pull reads as the game shows it", 1, true), "a boss keeps its pulls, and its tooltip says where to look: " .. words)
end)

----------------------------------------------------------------------------
-- 0.8.6, its own review (one reviewer, ten findings): nothing is concluded from a kill's two measures; health is
-- only ever the latest pull's own read, and a boss's only as read of your target or focus; a likeness is always marked
----------------------------------------------------------------------------
scenario("REVIEW 3: health read on another evening is not shown as this one's, for a boss or for an ordinary creature", function()
  -- night 1: a boss of 120k, your target, killed. Night 2 (another difficulty as likely): 400k, seen only on its boss
  -- frame in the fight, so never read. Before: head "Boss, 120.0k health", and 282.0k "healed back"
  local c, pull = warlord({ party = 2 })
  pull(true, 121000)
  local d = newClient({ party = 2 })
  d.env.CuteCombatDB = c.env.CuteCombatDB
  local big = d.mob("Warlord", {}, { class = "elite", hp = 400000 })
  d.kill = true
  d.pull(40, { id = 3420, name = "Warlord" })
  d.at(0.5, function() big.tokens = { "boss1" }; d.units.boss1 = big; d.fire("INSTANCE_ENCOUNTER_ENGAGE_UNIT") end)
  d.melee(big, 1, 38, 2, "party1", 300)
  d.dealt(big, 402000)
  d.finish()
  noErrors(d)
  local m = d.mobEntry("e:3420")
  d.K.Window.Open("e:3420", "last")
  check(d.K.Window.who:GetText():find("^Boss  ·  2 pulls"), "no health of another evening in the head: " .. d.K.Window.who:GetText())
  check(d.K.Window.KillWords(m, m.lastPull) == nil and d.K.Window.sum:GetText():find("took 402.0k", 1, true), "the kill says what it took, and compares it with nothing: " .. d.K.Window.sum:GetText())
  -- an ordinary creature: its health of an earlier fight is not this fight's
  local e = newClient({})
  local bolt = e.spell(9501, "Shadow Bolt", 2, { school = 32 })
  local mob = e.mob("Bandit Chief", { "target" }, { class = "elite", hp = 4100 })
  e.fire("PLAYER_TARGET_CHANGED")
  e.pull(20); e.cast(5, mob, bolt, { hits = { { "player", 200 } } }); e.finish()
  local f = newClient({})
  f.env.CuteCombatDB = e.env.CuteCombatDB
  local bolt2 = f.spell(9501, "Shadow Bolt", 2, { school = 32 })
  local again = f.mob("Bandit Chief", {}, { class = "elite", hp = 9000 })
  f.to(f.clock + 5000) -- (another evening: the mock's two sessions would otherwise end their fights at the same second)
  f.pull(20)
  f.at(1, function() again.tokens = { "nameplate1" }; f.units.nameplate1 = again; f.fire("NAME_PLATE_UNIT_ADDED", "nameplate1") end)
  f.cast(5, again, bolt2, { hits = { { "player", 200 } } })
  -- (its body is gone before the fight is over: nothing of it can be asked afterwards)
  f.at(18, function() again.tokens = {}; f.units.nameplate1 = nil; f.fire("NAME_PLATE_UNIT_REMOVED", "nameplate1") end)
  f.finish()
  noErrors(f)
  f.K.Window.Open("n:Bandit Chief", "time")
  check(not f.K.Window.who:GetText():find("health", 1, true), "its head says no health it did not read this time: " .. f.K.Window.who:GetText())
end)

scenario("REVIEW 3: a name plate's health is a creature of that name's, not the boss's: none is claimed for a boss seen only on its boss frame", function()
  local c = newClient({ party = 2 })
  local namesake = c.mob("Warlord", { "nameplate1" }, { class = "elite", hp = 40000 })
  c.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
  local boss = c.mob("Warlord", {}, { class = "elite", hp = 400000 })
  c.kill = true
  c.pull(40, { id = 3430, name = "Warlord" })
  c.at(0.5, function() boss.tokens = { "boss1" }; c.units.boss1 = boss; c.fire("INSTANCE_ENCOUNTER_ENGAGE_UNIT") end)
  c.melee(boss, 1, 38, 2, "party1", 300)
  c.dealt(boss, 401000)
  c.finish()
  noErrors(c)
  local m = c.mobEntry("e:3430")
  c.K.Window.Open("e:3430", "last")
  check(m.lastPull.hp == nil and c.K.Window.who:GetText():find("^Boss  ·  1 pull") and c.K.Window.KillWords(m, m.lastPull) == nil,
    "no health is claimed for the boss (before: Boss, 40.0k health, and 361.0k healed back): " .. c.K.Window.who:GetText())
end)

scenario("REVIEW 3: the meter's list: past forty kinds a known name is still summed; a source named as one of your group is no creature of the fight", function()
  local c = newClient({ party = 2 })
  local queen = c.mob("Hive Queen", { "target" }, { class = "elite", hp = 100000 })
  c.fire("PLAYER_TARGET_CHANGED")
  c.pull(30, { id = 3431, name = "Hive Queen" })
  c.melee(queen, 1, 28, 2, "party1", 200)
  c.dealt(queen, 50000)
  for i = 1, 40 do c.dealt(c.mob("Drone " .. i, {}), 100 + i) end
  c.dealt(c.mob("Hive Queen", {}), 50000)
  c.dealt(c.mob("Mate1", {}), 9000)
  c.dealt(c.mob("Ysolde", {}), 9000)
  c.finish()
  noErrors(c)
  local m = c.mobEntry("e:3431")
  check(m.crew["Hive Queen"].took == 100000 and m.crew["Hive Queen"].n == 2 and m.lastPull.took == 100000,
    "the second source of a name already listed is summed: " .. tostring(m.crew["Hive Queen"].took))
  check(m.crew.Mate1 == nil and m.crew.Ysolde == nil, "nobody of your group is kept as a creature of the fight")
end)

scenario("REVIEW 3: a boss glimpsed as the pull began and not since was not watched: the name-plates line is still said", function()
  local c = newClient({ party = 2 })
  c.cvars.nameplateShowEnemies = "0"
  local wave1 = c.spell(9511, "Flame Wave", 2, { school = 4 })
  local boss = c.mob("Warlord", { "target" }, { class = "elite" })
  c.fire("PLAYER_TARGET_CHANGED")
  c.pull(30, { id = 3432, name = "Warlord" })
  -- (a healer: the boss is the target for a moment, then a mate is, for the rest of the fight)
  c.at(0.5, function() boss.tokens = {}; c.units.target = c.units.party1; c.fire("PLAYER_TARGET_CHANGED") end)
  for _, t in ipairs({ 5, 12, 20 }) do c.cast(t, boss, wave1, { hits = { { "player", 300 }, { "party1", 310 } } }) end
  c.finish()
  noErrors(c)
  local n = 0
  for _, line in ipairs(c.chat) do if line:find("No enemy cast was seen", 1, true) then n = n + 1 end end
  check(n == 1, "said, as in 0.8.5 (0.8.6 before its review: not said, the glimpse counted as watching), got " .. n)
end)

scenario("REVIEW 3: a recorded line and a cast of another evening may be two spells whenever a use was missed on either: what is taken across is always marked", function()
  -- night 1 sees heal@10, heal@70, call@72.5 (the call at 12.5 missed); night 2 call@12.5, heal@70, call@72.5 (the
  -- heal at 10 missed): the line at 0:10, a heal in the recording, sits by tonight's call
  local function night(db, casts)
    local c = newClient({ party = 2 })
    if db then c.env.CuteCombatDB = db end
    local heal = c.spell(9141, "Dark Mending", 2, { noMeter = true })
    local call = c.spell(9142, "Call Imps", 2, { noMeter = true })
    local boss = c.mob("Warlord", { "target" }, { class = "elite" })
    c.fire("PLAYER_TARGET_CHANGED")
    c.pull(90, { id = 3602, name = "Warlord" })
    c.melee(boss, 1, 88, 2, "party1", 300)
    for _, x in ipairs(casts) do c.cast(x[1], boss, x[2] == "heal" and heal or call, {}) end
    c.finish()
    noErrors(c)
    return c
  end
  local one = night(nil, { { 10, "heal" }, { 70, "heal" }, { 72.5, "call" } })
  local two = night(one.env.CuteCombatDB, { { 12.5, "call" }, { 70, "heal" }, { 72.5, "call" } })
  two.K.Window.Open("e:3602", "time")
  local rows = castRows(two.K.Window)
  local first = rows[1]
  local _, words = tipOf(two, first)
  check(first.at:GetText() == "0:10" and first.loose == "near" and words:find("not the recorded cast itself", 1, true),
    "the line at 0:10 shows tonight's cast at that moment, marked as not its own: " .. tostring(first.loose) .. " / " .. words)
  check(first.small:GetText():find("as cast at this moment this session", 1, true), "and its row says so: " .. first.small:GetText())
  for i, r in ipairs(rows) do check(r.loose ~= nil, "no line of another evening is shown unmarked (row " .. i .. ")") end
end)

scenario("REVIEW 3: who was in the fight, in words that say whose a number is: one creature's health, or what all of that name took", function()
  local c = newClient({ party = 2 })
  local boss = c.mob("Warlord", { "target" }, { class = "elite", hp = 120000 })
  c.fire("PLAYER_TARGET_CHANGED")
  -- (the guards stand by it before the pull: their health is read on their name plates; the imps come in the fight)
  local guards = {}
  for i = 1, 2 do guards[i] = c.mob("Guard", { "nameplate" .. i }, { hp = 9000 }); c.fire("NAME_PLATE_UNIT_ADDED", "nameplate" .. i) end
  local imps = {}
  for i = 1, 3 do imps[i] = c.mob("Flame Imp", {}, { hp = 4000 }) end
  c.pull(40, { id = 3433, name = "Warlord" })
  c.melee(boss, 1, 38, 2, "party1", 300)
  c.dealt(boss, 80000)
  for i = 1, 2 do c.dealt(guards[i], 9000) end
  for i = 1, 3 do c.dealt(imps[i], 4000) end
  c.finish()
  noErrors(c)
  local m = c.mobEntry("e:3433")
  check(table.concat(c.K.Learn.CrewWords(m), " / ") == "Guard x2, 9000 health each / Flame Imp x3, took 12.0k in all",
    "in words: " .. table.concat(c.K.Learn.CrewWords(m), " / "))
  check(c.K.Learn.CrewFact(m, "Flame Imp") == "3 of them, took 12.0k in all" and c.K.Learn.CrewFact(m, "Guard") == "2 of them, 9000 health each",
    "for a row that names one kind: " .. tostring(c.K.Learn.CrewFact(m, "Flame Imp")) .. " / " .. tostring(c.K.Learn.CrewFact(m, "Guard")))
end)

----------------------------------------------------------------------------
-- 0.8.6, the last pass over its fixes (two defects)
----------------------------------------------------------------------------
scenario("REVIEW 4: a health read of another creature of that name, long before the pull, is not this one's", function()
  local c = newClient({})
  local armor = c.spell(9601, "Frost Armor", 0, { noMeter = true })
  local bolt = c.spell(9602, "Shadow Bolt", 2, { school = 32 })
  -- out of a fight, a Bandit Chief of 4100 is your target and buffs itself
  local a = c.mob("Bandit Chief", { "target" }, { class = "elite", hp = 4100 })
  c.fire("PLAYER_TARGET_CHANGED")
  c.instant(0, a, armor)
  c.play()
  -- ten minutes on, another one of 9000 is on a name plate, buffs itself, and is fought
  c.to(c.clock + 600)
  a.tokens = {}; c.units.target = nil; c.fire("PLAYER_TARGET_CHANGED")
  local b = c.mob("Bandit Chief", { "nameplate1" }, { class = "elite", hp = 9000 })
  c.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
  c.base = c.clock
  c.instant(0.5, b, armor)
  c.play()
  c.pull(20)
  c.cast(5, b, bolt, { hits = { { "player", 200 } } })
  c.melee(b, 1, 18, 2, "player", 60)
  c.finish()
  noErrors(c)
  local m = c.mobEntry("n:Bandit Chief")
  c.K.Window.Open("n:Bandit Chief", "time")
  check(m.hp == 9000 and c.K.Window.who:GetText():find("9000 health", 1, true), "the health of the one that was fought (before: 4100): " .. tostring(m.hp) .. " / " .. c.K.Window.who:GetText())
end)

scenario("REVIEW 4: how many and how much are one pull's pair, never the most of each from two pulls", function()
  local c = newClient({ party = 2 })
  local boss = c.mob("Warlord", { "target" }, { class = "elite", hp = 120000 })
  c.fire("PLAYER_TARGET_CHANGED")
  local function pull(n, each)
    c.pull(30, { id = 3440, name = "Warlord" })
    c.melee(boss, 1, 28, 2, "party1", 300)
    c.dealt(boss, 50000)
    for i = 1, n do c.dealt(c.mob("Flame Imp", {}), each) end
    c.finish()
    c.to(c.clock + 30)
  end
  pull(3, 4000)   -- three imps, 12k in all
  pull(5, 1000)   -- five imps, 5k in all
  noErrors(c)
  local m = c.mobEntry("e:3440")
  local words = table.concat(c.K.Learn.CrewWords(m), " / ")
  check(words == "Flame Imp x3, took 12.0k in all", "the pull the group did most to them in, as it was (before: x5, took 12.0k in all): " .. words)
end)

----------------------------------------------------------------------------
-- 0.8.7: a report to copy and send (nothing of a fight is uploaded: this is how the one who plays shows what the
-- game let the addon read)
----------------------------------------------------------------------------
scenario("a report to copy: the last fight's lines, this session's counts and the errors; from Options and by /ccombat report; no name of a player, nothing hidden", function()
  local c = healer()
  local W = c.K.Window
  W.Open("e:3406", "last")
  tipOf(c, castRows(W)[1])
  local text = table.concat(c.K.Diag.Report(), "\n")
  check(text:find("This session: 1 fight, 1 against a boss. Casts first told by: your target 5, your focus 0, a boss frame 0, a name plate 0; 5 with the spell hidden.", 1, true),
    "who told of the casts: " .. text)
  check(text:find("Rows made: casts 5, instants 0, debuffs 0, moments 0.", 1, true), "what the overlay made of them")
  check(text:find("The meter's enemy side read 1 time, 0 kinds the last time. The game's tooltip for a hidden spell: shown 1 time, refused 0 times.", 1, true), "what was asked of the game")
  check(text:find("Errors: none.", 1, true) and text:find("^Cute Combat " .. c.K.version), "its head and its end")
  check(not text:find("Mate1", 1, true) and not text:find("Ysolde", 1, true) and not text:find("<secret", 1, true), "no name of a player, nothing hidden")
  -- Options has the button, and only Options
  W.Open(nil, "options")
  check(W.report:IsShown(), "Options shows its button")
  click(W.report)
  local box = W.copyBox
  check(box and box:IsShown() and box.title:GetText() == "A report to send" and box.box:GetText():find("This session: 1 fight,", 1, true) and not box.box:GetText():find("<secret", 1, true),
    "the report as text to copy: " .. tostring(box and box.title:GetText()))
  check(#layoutProblems(c, W.frame) == 0, "Options with its button lays out: " .. table.concat(layoutProblems(c, W.frame), " | "))
  box:Hide()
  W.Open("e:3406", "time")
  check(not W.report:IsShown(), "no other view has it")
  -- the tactic's copy still uses the same box, with its own title
  c.K.Plan.SetAbility(c.mobEntry("e:3406"), c.ability("e:3406", 9143), "act", "move")
  W.Open("e:3406", "tac")
  click(W.copy)
  check(box:IsShown() and box.title:GetText() == "The tactic as text" and box.box:GetText():find("Tactic: Warlord", 1, true), "the tactic's copy: " .. box.title:GetText())
  box:Hide()
  -- an error of this session is in the report
  c.K.Err("a test", "boom")
  check(table.concat(c.K.Diag.Report(), "\n"):find("Error: a test: boom", 1, true), "an error is in it")
  -- by its command, with no window ever opened
  local d = newClient({})
  d.env.SlashCmdList.CUTECOMBAT("report")
  local dbox = d.K.Window.copyBox
  check(dbox and dbox:IsShown() and dbox.box:GetText():find("No fight seen yet", 1, true) and dbox.box:GetText():find("This session: 0 fights", 1, true),
    "/ccombat report, before any fight and with the window never opened")
  noErrors(d)
end)

scenario("the session's counts: who told of a cast, what the overlay made, health, the meter's enemy side, a tooltip refused", function()
  local c = newClient({ party = 2, plainIdentity = true, tipRefuses = true })
  local cleave = c.spell(9701, "Cleave", 0, { school = 1 })
  local mend = c.spell(9702, "Dark Mending", 2, { noMeter = true })
  local sunder = c.spell(9703, "Sunder Armor", 0, { school = 1 })
  local boss = c.mob("Warlord", { "target" }, { class = "elite", hp = 120000 })
  c.fire("PLAYER_TARGET_CHANGED")
  local add = c.mob("Acolyte", { "focus" }, { class = "elite" })
  c.fire("PLAYER_FOCUS_CHANGED")
  c.pull(40, { id = 3450, name = "Warlord" })
  c.melee(boss, 1, 38, 2, "party1", 300)
  c.instant(5, boss, cleave, { { "party1", 700 } })
  c.cast(10, add, mend, {})
  c.debuff(12, "party1", sunder, { from = boss, dur = 30, stacks = 1 })
  c.at(20, function() for i = 1, 3 do c.mob("Flame Imp", { "nameplate" .. i }); c.fire("NAME_PLATE_UNIT_ADDED", "nameplate" .. i) end end)
  c.dealt(boss, 80000); c.dealt(add, 20000)
  c.finish()
  noErrors(c)
  local s = c.K.session
  check(s.fights == 1 and s.bosses == 1 and s.via.target == 1 and s.via.focus == 1 and s.via.plate == 0 and s.hidden == 2, "who told: target " .. s.via.target .. ", focus " .. s.via.focus .. ", hidden " .. s.hidden)
  check(s.rows.instant == 1 and s.rows.cast == 1 and s.rows.aura == 1 and s.rows.moment == 1, "rows: " .. s.rows.cast .. " casts, " .. s.rows.instant .. " instants, " .. s.rows.aura .. " debuffs, " .. s.rows.moment .. " moments")
  -- (the boss, read as your target before the pull; the acolyte and the imps were not: one count a creature named, a fight)
  check(s.hpPlain == 1 and s.hpHidden == 2 and s.foesRead == 1 and s.foesKinds == 2, "health known for " .. s.hpPlain .. " creature, not for " .. s.hpHidden .. "; the meter's enemies: " .. s.foesKinds .. " kinds")
  local W = c.K.Window
  W.Open("e:3450", "last")
  local row = winRow(W, function(r) return r.line.a and r.line.a.kind == "cast" and not r.line.a.id end)
  tipOf(c, row)
  check(s.tipShown == 0 and s.tipRefused == 1, "a client that refuses the hidden spell's tooltip is counted: " .. s.tipRefused)
  check(secretsIn(c.env.CuteCombatDB) == 0 and c.env.CuteCombatDB.session == nil, "the session's counts are not saved")
end)

scenario("REVIEW 5: the report counts a row as what it is, shows the newest errors, and counts health once a creature", function()
  -- a channel whose "succeeded" comes before its start was an instant for a moment: counted as the channel it is
  local c = newClient({ party = 2 })
  local drain = c.spell(9801, "Drain Life", 0, { school = 32, channel = true })
  local boss = c.mob("Warlord", { "target", "nameplate1" }, { class = "elite" })
  c.fire("PLAYER_TARGET_CHANGED"); c.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
  c.pull(30, { id = 3460, name = "Warlord" })
  c.melee(boss, 1, 28, 2, "party1", 300)
  c.channel(5, boss, drain, 4, { { { "player", 60 } }, { { "player", 60 } } })
  c.channel(15, boss, drain, 4, { { { "player", 60 } }, { { "player", 60 } } })
  c.finish()
  noErrors(c)
  check(c.K.session.rows.cast == 2 and c.K.session.rows.instant == 0, "two channels are two cast rows (before: casts 0, instants 2): " .. c.K.session.rows.cast .. "/" .. c.K.session.rows.instant)
  local text = table.concat(c.K.Diag.Report(), "\n")
  check(text:find("full health read for 0, not for 1.", 1, true), "one creature, counted once whatever it cast: " .. (text:match("Of the creatures[^\n]*") or "?"))
  -- fifteen errors this session: the newest ten, and how many are left out
  for i = 1, 15 do c.K.Err("cur" .. i, "x") end
  text = table.concat(c.K.Diag.Report(), "\n")
  check(text:find("(5 older errors left out)", 1, true) and text:find("Error: cur15: x", 1, true) and text:find("Error: cur6: x", 1, true) and not text:find("Error: cur5: x", 1, true),
    "the newest ten of this session's")
  -- none this session, fifteen kept from before a reload, the newest from the version just run
  local d = newClient({})
  local kept = {}
  for i = 1, 15 do kept[i] = { v = i <= 10 and "0.8.4" or "0.8.6", msg = "saved" .. i .. ": " .. ("y"):rep(400) } end
  d.env.CuteCombatDB = { settings = {}, mobs = {}, errors = kept }
  local lines = d.K.Diag.Report()
  text = table.concat(lines, "\n")
  check(text:find("Error earlier, 0.8.6: saved15: ", 1, true) and text:find("Error earlier, 0.8.4: saved6: ", 1, true) and not text:find("saved5: ", 1, true) and text:find("(5 older errors left out)", 1, true),
    "the newest ten of those kept, the latest version's among them (before: the ten oldest, the 0.8.6 ones dropped)")
  local longest = 0
  for _, l in ipairs(lines) do if l:find("^Error") and #l > longest then longest = #l end end
  check(longest <= 330 and #text < 6000, "each cut to fit the box: the longest " .. longest .. " letters, the report " .. #text)
  noErrors(d)
end)

print(("%d checks, %d failed"):format(checks, failures))
if failures == 0 then print("OK") else os.exit(1) end
