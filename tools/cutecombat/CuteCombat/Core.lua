-- SPDX-License-Identifier: GPL-3.0-or-later
-- Cute Combat: learns what a mob or boss does from watching it. Nothing is preloaded. In a fight it times every enemy
-- cast and every hit the group takes; after the fight it reads the game's own damage meter and joins the two into a
-- card per mob: damage, how often, AoE or not, damage type. Design: docs/superpowers/specs/2026-12-09-cute-combat-design.md
-- This file: the namespace, the guards for the client's secret values, the saved data, events and the slash command.
-- The combat log (COMBAT_LOG_EVENT_UNFILTERED) is closed to addons on this client and is never registered.
local ADDON, K = ...
K.version = "0.4.0"
K.NAME = "Cute Combat"
CuteCombat = K

----------------------------------------------------------------------------
-- secret values: in a fight the client hides some answers. A secret is never compared, indexed, concatenated or used
-- as a key: plain() turns it into nil. A secret may only be handed to a widget to draw
----------------------------------------------------------------------------
local issecret = issecretvalue
-- (asked before anything else is done with the value: even "is it nil" is a comparison)
local function plain(v)
  if issecret and issecret(v) then return nil end
  return v
end
K.Plain = plain
function K.IsSecret(v)
  if issecret and issecret(v) then return true end
  return false
end
-- a call's answers, nil where it failed
function K.Call(fn, ...)
  if type(fn) ~= "function" then return nil end
  return select(2, pcall(fn, ...))
end
-- a call's first answer when it is plain; a plain false stays false
function K.Ask(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, v = pcall(fn, ...)
  if not ok then return nil end
  return plain(v)
end
function K.Now() return GetTime and GetTime() or 0 end
function K.Time() return type(time) == "function" and time() or 0 end
-- who may speak for the group: in a raid its leader and assistants, in a party its leader. So one voice announces a
-- timeline and one hand sends it, never forty
function K.InRaid() return type(IsInRaid) == "function" and K.Ask(IsInRaid) == true end
function K.InGroup() return K.InRaid() or (type(IsInGroup) == "function" and K.Ask(IsInGroup) == true) end
function K.Leads()
  if not K.InGroup() then return false end
  if type(UnitIsGroupLeader) == "function" and K.Ask(UnitIsGroupLeader, "player") == true then return true end
  return K.InRaid() and type(UnitIsGroupAssistant) == "function" and K.Ask(UnitIsGroupAssistant, "player") == true
end
-- you, for a timeline's lines aimed at a role or a player: your name, and your role (the one you set in Options, else
-- the one the game gives you in this group; nil when it gives none)
local ROLE = { TANK = "tank", HEALER = "healer", DAMAGER = "dps" }
local me = {}
function K.Me()
  me.name = me.name or K.Ask(UnitName, "player")
  local set = K.Settings().role
  if set == "tank" or set == "healer" or set == "dps" then me.role = set
  else me.role = type(UnitGroupRolesAssigned) == "function" and ROLE[K.Ask(UnitGroupRolesAssigned, "player") or ""] or nil end
  return me
end
-- a member by name: do they lead or assist (asked of the roster, out of a fight)
function K.LeadsByName(name)
  if not K.InRaid() then return true end -- (a party of five: any of its members)
  for i = 1, 40 do
    local unit = "raid" .. i
    local n = K.Ask(UnitName, unit)
    if n == nil then
      if not (UnitExists and K.Ask(UnitExists, unit)) then break end
    elseif n == name then
      return K.Ask(UnitIsGroupLeader, unit) == true or K.Ask(UnitIsGroupAssistant, unit) == true
    end
  end
  return false
end

----------------------------------------------------------------------------
-- errors: a part's error stops that call alone and lands in /ccombat errors
----------------------------------------------------------------------------
K.errors = {}
local seen = {}
function K.Safe(fn, where)
  return function(...)
    local ok, err = pcall(fn, ...)
    if ok then return end
    local msg = (where or "?") .. ": " .. (K.IsSecret(err) and "(a secret value)" or tostring(err))
    local e = seen[msg]
    if e then e.n = e.n + 1 return end
    if #K.errors >= 20 then seen[table.remove(K.errors, 1).msg] = nil end
    e = { msg = msg, n = 1 }
    K.errors[#K.errors + 1] = e
    seen[msg] = e
  end
end

----------------------------------------------------------------------------
-- saved data: CuteCombatDB.settings, .mobs (what was learned, by mob key), .diag (the last fight's secret/plain report)
----------------------------------------------------------------------------
K.DEFAULTS = {
  where = "always", -- the overlay shows: "always", "instance" (dungeons and raids), "boss" (boss fights only), "never"
  who = "focus",    -- whose casts: "focus" (your target, focus, bosses, elites and rares) or "all"
  rows = 5,         -- casts shown at once, at most (1 to 8)
  instants = false, -- instant casts too
  predict = true,   -- lines for what a known mob does next
  locked = true,    -- the overlay stays where it is (/ccombat move unlocks it)
  scale = 1,
  sound = true,     -- a timeline's warning plays the raid warning sound
  say = false,      -- a chat line after a fight that taught something
  minimap = true,   -- the minimap button
  takeShared = false, -- keep and run timelines your group sends you (never without this)
  chatWhat = "act",   -- what a timeline says in chat: "act" (lines with an action, and phases), "mine" (your own events and phases), "all"
  chatChannel = "RAID", -- in a raid: "RAID" (raid chat) or "RAID_WARNING" (a raid warning)
  chatGap = 3,        -- seconds between two lines to chat, at least
  follow = true,      -- a timeline your leader sent you runs in place of your own, unless yours was changed after it came
  autoSend = false,   -- leader and assistants: your timelines go to the group by themselves (a change, a ready check, a newcomer)
  pool = false,       -- after a boss pull, what your game saw of it goes to your raid's leader and assistants
  role = "auto",      -- your role for lines aimed at one: "auto" (what the game says), "tank", "healer", "dps"
}
function K.DB()
  if type(CuteCombatDB) ~= "table" then CuteCombatDB = {} end
  local db = CuteCombatDB
  if type(db.settings) ~= "table" then db.settings = {} end
  if type(db.mobs) ~= "table" then db.mobs = {} end
  local s = db.settings
  -- (0.1.0's "strip" switch became "where"; its strip was unlocked until moved)
  if s.strip == false and s.where == nil then s.where = "never" end
  s.strip = nil
  for k, v in pairs(K.DEFAULTS) do if s[k] == nil then s[k] = v end end
  -- (0.1.0's abilities had no number of their own: the timeline's settings are kept by it)
  if not db.keyed then
    db.keyed = true
    for _, m in pairs(db.mobs) do
      if type(m) == "table" and type(m.abil) == "table" then
        for _, a in ipairs(m.abil) do
          if type(a) == "table" and not a.k then m.nextK = (m.nextK or 0) + 1; a.k = m.nextK end
        end
      end
    end
  end
  return db
end
function K.Settings() return K.DB().settings end

----------------------------------------------------------------------------
-- events
----------------------------------------------------------------------------
local frame = CreateFrame("Frame")
local handlers = {}
frame:SetScript("OnEvent", function(_, event, ...)
  local list = handlers[event]
  if list then for i = 1, #list do list[i](event, ...) end end
end)
function K.On(event, fn, where)
  if not handlers[event] then
    handlers[event] = {}
    pcall(frame.RegisterEvent, frame, event)
  end
  local list = handlers[event]
  list[#list + 1] = K.Safe(fn, where or event)
end
function K.After(seconds, fn, where)
  local safe = K.Safe(fn, where or "timer")
  if C_Timer and C_Timer.After then C_Timer.After(seconds, safe) else safe() end
end

K.parts = {}
function K.Part(name, part)
  part.name = name
  K.parts[#K.parts + 1] = part
  K[name] = part
  return part
end
K.On("PLAYER_LOGIN", function()
  K.DB()
  for _, p in ipairs(K.parts) do
    if p.Init then K.Safe(function() p:Init() end, p.name .. ": start")() end
  end
  K.ready = true
end)

function K.Say(msg)
  if DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage("|cffff9ad5Cute Combat|r " .. tostring(msg)) end
end

----------------------------------------------------------------------------
-- words shared by the card and the chat line
----------------------------------------------------------------------------
local SCHOOLS = { { 1, "Physical" }, { 2, "Holy" }, { 4, "Fire" }, { 8, "Nature" }, { 16, "Frost" }, { 32, "Shadow" }, { 64, "Arcane" } }
K.SCHOOL_COLOR = { [1] = { 0.86, 0.80, 0.62 }, [2] = { 1, 0.9, 0.5 }, [4] = { 1, 0.5, 0.2 }, [8] = { 0.45, 0.85, 0.45 },
  [16] = { 0.5, 0.8, 1 }, [32] = { 0.7, 0.55, 1 }, [64] = { 1, 0.6, 0.84 } }
-- a school mask's name: the client's own word where it has one, else the schools joined ("Frost + Fire")
function K.School(mask)
  if type(mask) ~= "number" or mask <= 0 then return nil end
  local words = {}
  for _, s in ipairs(SCHOOLS) do
    if math.floor(mask / s[1]) % 2 == 1 then words[#words + 1] = s[2] end
  end
  if #words == 1 and C_Spell and C_Spell.GetSchoolString then
    local w = K.Ask(C_Spell.GetSchoolString, mask)
    if type(w) == "string" and w ~= "" then return w end
  end
  if #words == 0 then return nil end
  return table.concat(words, " + ")
end
function K.Clock(t)
  t = math.max(0, math.floor((t or 0) + 0.5))
  return ("%d:%02d"):format(math.floor(t / 60), t % 60)
end
-- a number for a card: 1 decimal under 10, whole above
function K.Secs(v)
  if v == nil then return "?" end
  if v < 10 and math.abs(v - math.floor(v + 0.5)) > 0.05 then return ("%.1f"):format(v) end
  return tostring(math.floor(v + 0.5))
end
function K.Amount(v)
  if v == nil then return "?" end
  if v >= 10000 then return ("%.1fk"):format(v / 1000) end
  return tostring(math.floor(v + 0.5))
end

----------------------------------------------------------------------------
-- /ccombat: the window; move or lock: the overlay's place; options; phase: the next phase that begins by hand; diag; errors
----------------------------------------------------------------------------
SLASH_CUTECOMBAT1, SLASH_CUTECOMBAT2 = "/ccombat", "/cutecombat"
SlashCmdList = SlashCmdList or {}
SlashCmdList.CUTECOMBAT = K.Safe(function(msg)
  local said = (type(msg) == "string" and msg or ""):gsub("^%s+", ""):gsub("%s+$", "")
  msg = said:lower()
  local s = K.Settings()
  if msg == "diag" then if K.Diag then K.Diag.Print() end
  elseif msg == "move" or msg == "lock" then
    s.locked = not s.locked
    if K.Strip then K.Strip.Refresh() end
    K.Say(s.locked and "Overlay locked." or "Overlay unlocked: drag it, then /ccombat lock.")
  elseif msg == "mark" or msg:find("^mark ") then
    -- (the mark's name as you typed it)
    if K.Fight then K.Fight.Mark(said:match("^%a+%s+(.+)$")) end
  elseif msg == "phase" then
    if not (K.Fight and K.Fight.NextPhase()) then K.Say("No phase of this fight's timeline begins by hand.") end
  elseif msg == "options" then if K.Window then K.Window.Open(nil, "options") end
  elseif msg == "test" then
    if not (K.Strip and K.Strip.Demo()) then K.Say("The sample is for out of a fight.") end
  elseif msg == "errors" then
    if #K.errors == 0 then K.Say("No errors.") end
    for _, e in ipairs(K.errors) do K.Say(e.msg .. (e.n > 1 and (" (" .. e.n .. " times)") or "")) end
  else if K.Window then K.Window.Toggle() end end
end, "slash command")
function CuteCombat_OnCompartment() if K.Window then K.Window.Toggle() end end
-- key bindings (Bindings.xml): a mark at this moment of the fight; the next phase that begins by hand
BINDING_HEADER_CUTECOMBAT = "Cute Combat"
BINDING_NAME_CUTECOMBAT_MARK = "Mark this moment of the fight"
BINDING_NAME_CUTECOMBAT_PHASE = "Begin the next phase (by hand)"
CuteCombat_Mark = K.Safe(function() if K.Fight then K.Fight.Mark() end end, "key: mark")
CuteCombat_Phase = K.Safe(function() if K.Fight then K.Fight.NextPhase() end end, "key: phase")
