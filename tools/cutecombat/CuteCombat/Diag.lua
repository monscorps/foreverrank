-- SPDX-License-Identifier: GPL-3.0-or-later
-- Diag: what the client let the addon read in the last fight (/ccombat diag), kept in CuteCombatDB.diag over a
-- reload. The design rests on API documents, not on a fight seen on the live client: these lines say which parts held.
local _, K = ...
local D = K.Part("Diag", {})

function D.Save(last)
  local w, h, mt = K.Watch.stats, K.Hits.stats, K.Meter.stats or {}
  local named, maybe, unnamed = 0, 0, 0
  for _, g in ipairs(last.groups) do
    if g.kind ~= "melee" and g.kind ~= "nocast" then
      if g.id then named = named + 1 elseif g.cands then maybe = maybe + 1 else unnamed = unnamed + 1 end
    end
  end
  local meter = last.meter
  K.DB().diag = {
    v = K.version, when = last.fight.when, secs = math.floor((last.fight.dur or 0) + 0.5),
    boss = last.fight.encounter and last.fight.encounter.name or nil,
    casts = w.casts, idPlain = w.idPlain, idSecret = w.idSecret, unitSecret = w.unitSecret,
    namePlain = w.namePlain, nameSecret = w.nameSecret,
    mobs = (function() local n = 0 for _ in pairs(last.fight.mobs or {}) do n = n + 1 end return n end)(), noName = last.fight.unnamed or 0,
    combatHidden = w.combatHidden or 0, threatHidden = w.threatHidden or 0, threatOff = K.Watch.noThreat and 1 or 0,
    hits = h.n, hitsPlain = h.plain, hitsSecret = h.secret, kept = #last.fight.hits,
    meter = meter and (meter.ok and "read" or (meter.why or "?")) or "not asked", spells = mt.spells or 0, never = mt.never or 0,
    meterOn = K.Meter.State().on, aimed = K.Warn.stats.aimed or 0,
    named = named, maybe = maybe, unnamed = unnamed, left = #last.left,
    unplaced = last.res and last.res.unplaced or 0, learned = last.res and #last.res.keys or 0,
    warned = K.Warn.stats.shown, said = K.Warn.stats.said, blocked = K.Warn.stats.blocked, thinned = K.Warn.stats.thinned,
  }
  for k in pairs(K.Warn.stats) do K.Warn.stats[k] = 0 end
  for k in pairs(w) do w[k] = 0 end
  for k in pairs(h) do h[k] = 0 end
end

function D.Lines()
  local d = K.DB().diag
  local lines = { "Cute Combat " .. K.version .. ", client " .. tostring(K.Ask(GetBuildInfo) or "?") }
  if type(d) ~= "table" then
    lines[#lines + 1] = "No fight seen yet. Fight a mob, then /ccombat diag again."
    return lines
  end
  lines[#lines + 1] = ("Last fight: %s, %d s."):format(d.boss or "no encounter", d.secs or 0)
  lines[#lines + 1] = ("Casts: %d timed. Spell readable in the fight: %d, hidden: %d. Unit hidden: %d."):format(d.casts, d.idPlain, d.idSecret, d.unitSecret)
  lines[#lines + 1] = ("Mob names: readable %d, hidden %d. In the fight: %d creatures named, %d with no name; 'in combat' not answered %d times, the threat list %d times%s."):format(
    d.namePlain, d.nameSecret, d.mobs or 0, d.noName or 0, d.combatHidden or 0, d.threatHidden or 0, (d.threatOff or 0) > 0 and ", and it is of no use here" or "")
  lines[#lines + 1] = ("Hits: %d events, readable %d, hidden %d, kept %d."):format(d.hits, d.hitsPlain, d.hitsSecret, d.kept)
  lines[#lines + 1] = ("Damage meter after the fight: %s, %d spells, %d never secret. The game's setting for it: %s."):format(d.meter, d.spells, d.never,
    d.meterOn == true and "on" or d.meterOn == false and "OFF (Options, Advanced, Enable Damage Meter)" or "not readable")
  lines[#lines + 1] = ("Join: %d named, %d 'A or B', %d unnamed, %d spells with no cast, %d groups unplaced, %d mobs learned."):format(
    d.named, d.maybe, d.unnamed, d.left, d.unplaced, d.learned)
  lines[#lines + 1] = ("Timeline: %d warnings shown, %d lines to chat, %d the client would not send, %d left out for the gap; %d casts asked 'on you'."):format(
    d.warned or 0, d.said or 0, d.blocked or 0, d.thinned or 0, d.aimed or 0)
  local sh = K.Share.stats
  lines[#lines + 1] = ("Sharing since login: take them %s; sent %d messages, received %d, unreadable %d, kept %d."):format(
    K.Settings().takeShared and "on" or "off", sh.sent, sh.got, sh.refused, K.Share.Count())
  lines[#lines + 1] = ("Addon messages: %d throttled and sent again, %d times the game was not taking them, %d texts given up, %d waiting now."):format(
    sh.throttled or 0, sh.lockedOut or 0, sh.failed or 0, #K.Share.queue)
  local po = K.Pool.stats
  lines[#lines + 1] = ("Pooling since login: send mine %s; sent %d pulls; merged %d members' pulls, %d lines added, %d too late."):format(
    K.Settings().pool and "on" or "off", po.sent, po.merged, po.lines, po.late)
  return lines
end
function D.Print() for _, l in ipairs(D.Lines()) do K.Say(l) end end
