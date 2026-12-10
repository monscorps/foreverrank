-- SPDX-License-Identifier: GPL-3.0-or-later
-- Diag: what the client let the addon read in the last fight (/ccombat diag), kept in CuteCombatDB.diag over a
-- reload. The design rests on API documents, not on a fight seen on the live client: these lines say which parts held.
local _, K = ...
local D = K.Part("Diag", {})

function D.Save(last)
  local w, h, mt, au = K.Watch.stats, K.Hits.stats, K.Meter.stats or {}, K.Auras.stats
  local named, maybe, unnamed = 0, 0, 0
  for _, g in ipairs(last.groups) do
    if g.kind ~= "melee" and g.kind ~= "nocast" and g.kind ~= "aura" then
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
    auras = au.auras, auraSecret = au.auraSecret, auraNoSrc = au.auraNoSrc, auraPlayers = au.auraPlayers, auraCapped = au.auraCapped, auraUnsure = au.auraUnsure, auraUnitHidden = au.auraUnitHidden, auraByLook = au.auraByLook, auraLooks = au.auraLooks,
    auraIdLooks = au.auraIdLooks, auraNoList = au.auraNoList, auraNoIds = K.Auras.noIds or nil,
    auraDropped = last.res and last.res.auraDropped or 0,
  }
  for k in pairs(au) do au[k] = 0 end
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
  lines[#lines + 1] = ("Debuffs on you: %d kept, %d with a field hidden, %d with no caster known, %d of players' left out, %d belonging to no mob let go%s."):format(
    d.auras or 0, d.auraSecret or 0, d.auraNoSrc or 0, d.auraPlayers or 0, d.auraDropped or 0,
    ((d.auraCapped or 0) > 0 and (", " .. d.auraCapped .. " past the cap") or "")
      .. ((d.auraUnsure or 0) > 0 and (", " .. d.auraUnsure .. " let go because the game did not say who made them") or "")
      .. ((d.auraUnitHidden or 0) > 0 and (", " .. d.auraUnitHidden .. " aura events with the unit hidden") or "")
      .. ((d.auraLooks or 0) > 0 and ("; the event did not say what was added " .. (d.auraNoList or d.auraLooks) .. " times, so the members' debuffs were looked through "
        .. d.auraLooks .. " times (" .. (d.auraIdLooks or 0) .. " by the game's list of them"
        .. (d.auraNoIds and (", which is not used here: " .. tostring(d.auraNoIds)) or "") .. "): " .. (d.auraByLook or 0) .. " found that way") or ""))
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
-- The report to copy and send (Options, "Copy a report"; /ccombat report): the last fight's lines, what this session
-- saw of the things the addon rests on (each unproven on the live client until one of these says so), and the
-- errors. Counts and the game's own words only: no name of a player
function D.Report()
  local lines = D.Lines()
  local s, x = K.session, K.Settings()
  local function times(n) return n .. (n == 1 and " time" or " times") end
  lines[#lines + 1] = ("This session: %d %s, %d against a boss. Casts first told by: your target %d, your focus %d, a boss frame %d, a name plate %d; %d with the spell hidden."):format(
    s.fights, s.fights == 1 and "fight" or "fights", s.bosses, s.via.target, s.via.focus, s.via.boss, s.via.plate, s.hidden)
  lines[#lines + 1] = ("Overlay: shown '%s', %d rows, keeps what happened %s, ordinary mobs' instants %s. Rows made: casts %d, instants %d, debuffs %d, moments %d."):format(
    tostring(x.where), x.rows or 0, x.keep ~= false and "yes" or "no", x.instants and "yes" or "no", s.rows.cast, s.rows.instant, s.rows.aura, s.rows.moment)
  lines[#lines + 1] = ("Of the creatures fought and named, a fight each: full health read for %d, not for %d. The meter's enemy side read %s, %d kinds the last time. The game's tooltip for a hidden spell: shown %s, refused %s."):format(
    s.hpPlain, s.hpHidden, times(s.foesRead), s.foesKinds, times(s.tipShown), times(s.tipRefused))
  if s.blind > 0 then lines[#lines + 1] = "A boss fight with no enemy in view and name plates off was told of " .. times(s.blind) .. "." end
  local old = K.DB().errors
  old = type(old) == "table" and old or {}
  if #K.errors == 0 and #old == 0 then lines[#lines + 1] = "Errors: none."
  else
    -- (the newest ten, the oldest of them first, each cut to three hundred letters: the box holds six thousand.
    -- This session's; with none of its own, those kept from before the last reload)
    local list, lead = K.errors, "Error: "
    if #list == 0 then list, lead = old, "Error earlier, " end
    local from = math.max(1, #list - 9)
    if from > 1 then lines[#lines + 1] = "(" .. (from - 1) .. " older errors left out)" end
    for i = from, #list do
      local e = list[i]
      local msg = type(e) == "table" and tostring(e.msg) or tostring(e)
      lines[#lines + 1] = lead .. ((lead ~= "Error: " and type(e) == "table") and (tostring(e.v) .. ": ") or "") .. msg:sub(1, 300)
        .. ((type(e) == "table" and (e.n or 1) > 1) and (" (" .. e.n .. " times)") or "")
    end
  end
  return lines
end
