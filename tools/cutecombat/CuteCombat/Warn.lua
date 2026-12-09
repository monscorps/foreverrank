-- SPDX-License-Identifier: GPL-3.0-or-later
-- Warn: a timeline's warning on your screen (near the top, gone after a few seconds, the game's raid warning sound if
-- you keep sounds on; up to three lines when several are due together) and, when you chose it for that timeline, the
-- same words in your group's chat.
-- The client may close chat to addons in a boss fight (C_ChatInfo.InChatMessagingLockdown): then the line is not
-- sent, and the diag counts it. Where the game blocks a chat line from an addon outright (it says so with
-- ADDON_ACTION_BLOCKED), no more are tried this session. Your own screen's warning never depends on chat.
-- Also here: "On you", for a cast aimed at you. Whom an enemy's cast is aimed at is hidden from addons, but the game
-- lets a widget be shown by that answer: the line is always written, and the game shows it only to the one it is for.
local _, K = ...
local W = K.Part("Warn", { stats = { shown = 0, said = 0, blocked = 0, thinned = 0, aimed = 0 }, lastSay = -100, lines = {},
                           you = setmetatable({}, { __mode = "k" }) })

local function build()
  local f = CreateFrame("Frame", "CuteCombatWarn", UIParent)
  W.frame = f
  f:SetSize(600, 30)
  f:SetPoint("TOP", UIParent, "TOP", 0, -170)
  f:SetFrameStrata("HIGH")
  f.text = f:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
  f.text:SetPoint("TOP")
  f.text:SetTextColor(1, 0.6, 0.84)
  f:Hide()
  f:SetScript("OnUpdate", K.Safe(function(self)
    local now = K.Now()
    local dropped
    for i = #W.lines, 1, -1 do if W.lines[i].untilT <= now then table.remove(W.lines, i); dropped = true end end
    if #W.lines == 0 then self:Hide() return end
    if dropped then W.Draw() end
    local left = W.lines[#W.lines].untilT - now
    self:SetAlpha(left < 0.6 and left / 0.6 or 1)
  end, "warning"))
end
function W.Draw()
  local t = {}
  for i, l in ipairs(W.lines) do t[i] = l.text end
  W.frame.text:SetText(table.concat(t, "\n"))
end
-- a warning: under the ones still showing (three at most, the oldest goes), each for three and a half seconds; the
-- sound once for lines that come in the same moment
function W.Show(text)
  if not W.frame then build() end
  W.stats.shown = W.stats.shown + 1
  local now = K.Now()
  for i = #W.lines, 1, -1 do if W.lines[i].untilT <= now then table.remove(W.lines, i) end end
  while #W.lines >= 3 do table.remove(W.lines, 1) end
  W.lines[#W.lines + 1] = { text = text, untilT = now + 3.5 }
  W.Draw()
  W.frame:SetAlpha(1)
  W.frame:Show()
  if K.Settings().sound and type(PlaySound) == "function" and W.soundAt ~= now then
    W.soundAt = now
    pcall(PlaySound, SOUNDKIT and SOUNDKIT.RAID_WARNING or 8959, "Master")
  end
end

----------------------------------------------------------------------------
-- "On you: <the cast>"
----------------------------------------------------------------------------
local STRONG = { elite = true, rareelite = true, rare = true, worldboss = true }
local function buildAimed()
  local f = CreateFrame("Frame", "CuteCombatAimed", UIParent)
  W.aimed = f
  f:SetSize(400, 26)
  f:SetPoint("TOP", UIParent, "TOP", 0, -140)
  f:SetFrameStrata("HIGH")
  -- (the inner frame is shown by the game's answer; the outer one by time)
  f.inner = CreateFrame("Frame", nil, f)
  f.inner:SetAllPoints()
  f.label = f.inner:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  f.label:SetPoint("RIGHT", f.inner, "CENTER", -4, 0)
  f.label:SetText("On you:")
  f.label:SetTextColor(1, 0.3, 0.3)
  f.name = f.inner:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  f.name:SetPoint("LEFT", f.inner, "CENTER", 4, 0)
  f:Hide()
  f:SetScript("OnUpdate", K.Safe(function(self) if K.Now() >= (self.untilT or 0) then self:Hide() end end, "on you"))
end
-- the game's answer to "is this unit's cast aimed at you", kept for the cast while it lasts (a secret, or true/false);
-- nil where the client has no such answer
function W.You(rec) return W.you[rec] end
-- a cast began (Watch): the answer is kept for the overlay's row; the line itself for a boss's, an elite's or your
-- target's cast, when you want it and are no tank (a tank is the target of nearly every cast)
function W.Cast(rec, unit, spellID)
  if type(PlayerIsSpellTarget) ~= "function" then return end
  local ok, flag = pcall(PlayerIsSpellTarget, unit)
  if not ok or not (K.IsSecret(flag) or type(flag) == "boolean") then return end
  W.you[rec] = flag
  if not K.Settings().aimed or K.Me().role == "tank" then return end
  if not (unit == "target" or unit == "focus" or unit:find("^boss%d") or STRONG[K.Ask(UnitClassification, unit) or ""]) then return end
  if not W.aimed then buildAimed() end
  local f = W.aimed
  local name
  local info = rec.kind == "channel" and UnitChannelInfo or UnitCastingInfo
  if type(info) == "function" then
    local got, a = pcall(info, unit)
    if got then name = a end
  end
  if not (K.IsSecret(name) or name ~= nil) and C_Spell and (K.IsSecret(spellID) or spellID ~= nil) then
    local got, a = pcall(C_Spell.GetSpellName, spellID)
    if got then name = a end
  end
  if not ((K.IsSecret(name) or name ~= nil) and pcall(f.name.SetText, f.name, name)) then f.name:SetText("a cast") end
  K.ShowIf(f.inner, flag)
  f.rec = rec
  f.untilT = K.Now() + 4
  f:Show()
  W.stats.aimed = W.stats.aimed + 1
end
function W.CastOver(rec)
  W.you[rec] = nil
  if W.aimed and W.aimed.rec == rec then W.aimed.rec = nil; W.aimed:Hide() end
end

-- the same words to your party or raid; false when the client would not take it
-- Only the raid's leader and assistants (a party's leader) speak: so a timeline forty players run is said once.
-- Never two lines closer than the gap you set: the later one is left out (your screen still shows it), and counted.
function W.Say(text)
  local inRaid = K.InRaid()
  if not K.Leads() then return false end
  if W.chatOff then W.stats.blocked = W.stats.blocked + 1 return false end
  local s = K.Settings()
  if K.Now() - W.lastSay < (s.chatGap or 3) then
    W.stats.thinned = W.stats.thinned + 1
    return false
  end
  local CI = C_ChatInfo
  if CI and type(CI.InChatMessagingLockdown) == "function" and K.Ask(CI.InChatMessagingLockdown) == true then
    W.stats.blocked = W.stats.blocked + 1
    return false
  end
  local send = CI and CI.SendChatMessage or SendChatMessage
  if type(send) ~= "function" then return false end
  local chan = inRaid and (s.chatChannel == "RAID_WARNING" and "RAID_WARNING" or "RAID") or "PARTY"
  -- (a lone | is the client's escape character: a chat line with one is refused)
  text = text:gsub("|", "/")
  W.triedAt = K.Now()
  if pcall(send, text, chan) then
    W.stats.said = W.stats.said + 1
    W.lastSay = K.Now()
    return true
  end
  W.stats.blocked = W.stats.blocked + 1
  return false
end

function W:Init()
  -- the game blocked something this addon did, right as a chat line was tried: chat is closed to addons here. No more
  -- lines are tried this session (each try would raise the game's own "blocked" notice); warnings on screen go on
  K.On("ADDON_ACTION_BLOCKED", function(_, addon)
    addon = K.Plain(addon)
    if addon ~= "CuteCombat" or W.chatOff then return end
    if W.triedAt and K.Now() - W.triedAt <= 1 then
      W.chatOff = true
      W.stats.blocked = W.stats.blocked + 1
      K.Say("The game blocked a chat line from an addon here. The timeline's lines are no longer sent to chat this session; the warnings on screen go on.")
    end
  end, "a blocked action")
end
