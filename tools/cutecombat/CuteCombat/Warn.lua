-- SPDX-License-Identifier: GPL-3.0-or-later
-- Warn: a timeline's warning on your screen (one line near the top, gone after a few seconds, the game's raid
-- warning sound if you keep sounds on) and, when you chose it for that timeline, the same words in your group's chat.
-- The client may close chat to addons in a boss fight (C_ChatInfo.InChatMessagingLockdown): then the line is not
-- sent, and the diag counts it. Your own screen's warning never depends on chat.
local _, K = ...
local W = K.Part("Warn", { stats = { shown = 0, said = 0, blocked = 0, thinned = 0 }, lastSay = -100 })

local function build()
  local f = CreateFrame("Frame", "CuteCombatWarn", UIParent)
  W.frame = f
  f:SetSize(600, 30)
  f:SetPoint("TOP", UIParent, "TOP", 0, -170)
  f:SetFrameStrata("HIGH")
  f.text = f:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
  f.text:SetPoint("CENTER")
  f.text:SetTextColor(1, 0.6, 0.84)
  f:Hide()
  f:SetScript("OnUpdate", K.Safe(function(self)
    local left = (W.untilT or 0) - K.Now()
    if left <= 0 then self:Hide() return end
    self:SetAlpha(left < 0.6 and left / 0.6 or 1)
  end, "warning"))
end

function W.Show(text)
  if not W.frame then build() end
  W.stats.shown = W.stats.shown + 1
  W.frame.text:SetText(text)
  W.frame:SetAlpha(1)
  W.untilT = K.Now() + 3.5
  W.frame:Show()
  if K.Settings().sound and type(PlaySound) == "function" then
    pcall(PlaySound, SOUNDKIT and SOUNDKIT.RAID_WARNING or 8959, "Master")
  end
end
-- the same words to your party or raid; false when the client would not take it
-- Only the raid's leader and assistants (a party's leader) speak: so a timeline forty players run is said once.
-- Never two lines closer than the gap you set: the later one is left out (your screen still shows it), and counted.
function W.Say(text)
  local inRaid = K.InRaid()
  if not K.Leads() then return false end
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
  if pcall(send, text, chan) then
    W.stats.said = W.stats.said + 1
    W.lastSay = K.Now()
    return true
  end
  W.stats.blocked = W.stats.blocked + 1
  return false
end
