# Cute Combat 0.1.0: design

Date: 2026-12-09. Status: waiting for the owner's review.

## Purpose

An in-game overlay that learns what a mob or boss does from watching it. Nothing is preloaded. After one
minute against a new mob the player can read what it did; each further pull, wipes included, refines the
timers. For progression raiding it stores a per-boss timeline locally ("Flame Wave: first at 1:00-1:05,
then every 18-20 s, AoE, avoidable").

## What the client allows

From Blizzard's API docs for build 70338 (research/wow-ui-source, forever branch). Not yet seen in a fight
on the live client; the diag in this version exists to confirm it.

| Signal | In the fight | After the fight |
|---|---|---|
| Combat log (CLEU) | closed to addons | closed |
| UNIT_SPELLCAST_START/STOP/SUCCEEDED/INTERRUPTED/CHANNEL_* for target, focus, bossN, nameplateN | event and time plain; spellID secret; castBarID plain | n/a |
| UnitCastingInfo / UnitChannelInfo name, icon, spellID | secret (drawable, not readable) | n/a |
| UNIT_SPELLCAST_INTERRUPTIBLE / NOT_INTERRUPTIBLE | plain (no payload beyond the unit) | n/a |
| Mob name, GUID, creature type | secret by the docs | plain (to confirm) |
| UNIT_COMBAT for player, pet, party and raid units | each hit: time, kind (wound, miss, block...), crit flag, amount, school mask; no secret mark in the docs; no source | n/a |
| ENCOUNTER_START/END (id, name) | plain | plain |
| C_DamageMeter DamageTaken / AvoidableDamageTaken / EnemyDamageTaken | secret | plain: per creature and spell: spellID, total, creatureName, isAvoidable, isDeadly, per-target amounts |
| C_Spell.GetSpellInfo(id).castTime, C_Secrets.GetSpellCastSecrecy(id) | n/a | plain |
| ENCOUNTER_WARNING | duration and severity plain, text and spell secret | n/a |

Spells flagged "never secret" arrive with a readable ID in the fight and skip the join below.

## How it learns

What matters most on the card (owner, 2026-12-09): the damage a thing does, how often, AoE or not, and the
damage type, for instants as much as for cast-bar spells, from pull 1.

### 1. Cast records (in the fight)

Every enemy cast event becomes a record: time since the pull, unit token, kind (instant, cast, channel),
length (stop minus start), ended how (finished, interrupted, failed), interruptible or not, and the spell
ID when it is plain. The secret name and icon are handed straight to the row's FontString and Texture and
never stored.

One mob is often visible under several tokens (target, boss1, nameplate3). Events inside 0.1 s with the
same kind and castBarID pattern are merged; token priority boss > target > focus > nameplate.

### 1b. Hit records (in the fight)

Every UNIT_COMBAT wound on the player, pet and each party or raid member becomes a record: time, who,
amount, school, crit, and partial marks (block, resist, absorb). Hits on two or more members inside 0.3 s
with the same school form one **wave**; a wave is AoE, a lone hit is single-target. Melee swings are the
steady physical hits on whoever the mob targets and are set aside as "Melee" with their own line.

Hits carry no source, so they are tied to a cast by time: a hit or wave that lands from the moment a cast
ends (or during a channel) up to 1.5 s later belongs to that cast record. An instant gives a
UNIT_SPELLCAST_SUCCEEDED and its hit together. Hits with no cast near them form their own groups by
school, size and rhythm (an aura tick, a ground effect, a mob out of sight).

This gives damage per cast, frequency, AoE and damage type on pull 1, before any join.

If UNIT_COMBAT turns out secret or absent in a fight, the fallback is totals from the damage meter
(per-cast = total / casts seen, AoE = targets in the meter) and the school from a spellID -> school table
generated from the client's SpellMisc (gen_data.py, as Cute Auras does), then the spell's description text.

### 2. Behaviour groups

Records are grouped by how the cast behaves, not by cast length alone (owner, 2026-12-09: two casts that
act differently are different spells unless the log afterwards shows one). A group's fingerprint:

- kind: instant, cast or channel
- length, in 0.1 s buckets with a tolerance for haste and lag
- interruptible or not
- which unit casts it (boss or an add)
- rhythm: its interval and its place in the fight (once at the pull, every N s, only late)
- an ENCOUNTER_WARNING within 0.5 s, with its severity
- its hits: school, single target or wave, size of a hit, one hit or ticks

Two records with the same length but a different fingerprint stay two groups.

### 3. The join (after the fight)

The damage meter gives the creature's spell list. Groups are matched to spells by cast time (looked up
per spell), by school, and by the group's summed hits against the spell's total and targets:

- One spell fits one group: named.
- One spell fits several groups: the groups are the same spell in two patterns (a phase, a different
  rhythm). They are merged under the spell and both patterns are kept.
- Several spells fit several groups of the same length: candidates are kept ("A or B") and solved across
  pulls: for each assignment, total damage divided by the casts seen must give a steady per-cast figure
  from pull to pull. The assignment that stays steady wins; until then the card shows both names.
- A group with no spell in the log: kept as an unnamed ability ("instant, every ~30 s, no damage"). The
  player still saw its name live.
- A spell in the log with no group: damage without a cast bar seen (a melee proc, an aura tick, a mob out
  of sight). Listed with its totals, no timer.

### 4. Refining

Stored per creature (creature ID, or encounter ID for a boss): for each ability the first-use window, the
interval range, sample count, per-cast damage estimate, targets hit (2+ players = AoE), avoidable, deadly.
A timer is shown as a range. It tightens as samples agree, splits when two patterns appear (a phase), and
is dropped when it stops holding. Boss health is secret, so a phase is detected from a broken pattern.

Identity (name, creature type) is read before the pull when plain, else after the fight from the damage
meter. Zone and biome come from the player's place (the area lookup Cute Auras uses, copied, not shared).

## What the player sees

- **Strip (in a fight):** newest at the top; a row per cast with icon, name, cast bar, and marks for
  instant/channel and not interruptible. For a known mob, predicted rows count down ("~6 s") above it.
- **Card (after a fight, and from the window):** the mob's name, type, zone and biome; per ability, in this
  order: damage per hit (range), how often, AoE or single target, damage type; then cast or instant,
  interruptible, avoidable and deadly marks; pulls seen. Instants are listed like any other ability. Uncertain joins read "A or B".
- **Window:** every mob and boss learned, searchable, newest first. Forget one, forget all.
- `/ccombat` opens the window; `/ccombat diag` prints what was secret and what was plain in the last
  fight (cast IDs, names, GUIDs, creature type, UNIT_COMBAT amounts and schools, damage meter after the fight, never-secret count).

UI follows the Cute rules: the game's own controls, game icons, state always visible, strip movable and
scalable, hidden out of a fight unless a card is open.

## Units

| File | Does | Depends on |
|---|---|---|
| Core.lua | events, pull start/end, saved variables | all |
| Watch.lua | cast events to records, token merge | none |
| Hits.lua | UNIT_COMBAT to hit records and waves | none |
| Group.lua | cast and hit records to behaviour groups (pure) | none |
| Meter.lua | reads the damage meter after a fight into plain tables | none |
| Join.lua | groups + meter spells to named abilities (pure) | Group |
| Learn.lua | merges a fight into the stored creature, timer ranges (pure) | Join |
| Strip.lua | the in-fight overlay; takes secrets only to draw | Watch, Learn |
| Card.lua, Window.lua | the card and the list | Learn |
| Diag.lua | the secret/plain report | Watch, Meter |

Group, Join and Learn hold no client calls and are tested alone.

## Rules

- Never register COMBAT_LOG_EVENT_UNFILTERED. Every event argument and unit read goes through
  `issecretvalue` before a comparison, string op or table key.
- No preloaded mob or spell lists. No Classic knowledge.
- Local only in 0.1.0: no addon messages, no upload.
- Its own saved variable (CuteCombatDB), capped (oldest trash mobs dropped first; bosses kept).

## Testing

`tools/cutecombat/harness.lua` (luajit, own mock client): cast events with secret IDs, a damage meter
that is secret in a fight and plain after, never-secret spells, several tokens on one mob. Scenarios:
single spell; two lengths; same length with different behaviour and two spells in the log; same length,
different behaviour, one spell in the log (merge); ambiguity solved on the third pull; a phase split;
an unnamed instant; an instant with damage on pull 1; a wave on five members; ticks with no cast;
UNIT_COMBAT secret (fallback path); damage with no cast; interrupted casts; a wipe; a secret GUID and name throughout.

## Not in 0.1.0

Sharing in the guild, debuffs on the player, sounds or warnings, Blizzard's own encounter timeline.

## Open until the first live fight

Whether enemy cast IDs are secret in the open world or only in instances; whether name and creature type
are plain before the pull; whether UNIT_COMBAT amounts and schools are plain in a fight and in a raid; whether the damage meter lists trash mobs per creature ID outside instances.

## As built in 0.1.0 (2026-12-09)

Differences from the text above:

- A group's fingerprint has no rhythm part: kind, length (0.25 s buckets), interruptible, caster and damage school
  only. Two rhythms of one fingerprint are one ability with an irregular timer.
- No phase split: a timer that stops holding reads "no steady timer" and gives no prediction.
- Join also compares how many members a group hit with how many the meter lists for the spell.
- With hits hidden there is no damage type (the SpellMisc school table is not generated yet).
- Biome is asked of Cute Auras when it is loaded; without it the card has zone and subzone only.
- Fight.lua (a pull from start to join) was added; Card.lua is part of Window.lua. No minimap button or emblem.
- Cute's page has a short #combat section (download, install, no picture yet) so testers can fetch the zip.
- Harness: 14 scenarios, 58 checks.

## 0.2.0 (2026-12-09, after the owner's first fights)

The owner: the overlay is "visually messy and chaotic when im pulling 20+++ mobs"; some spells were not named; "Mobs
that only meleed didnt seem to register as its own unit"; a distinct icon; timelines to edit and keep per mob and
boss, with manual events (a name, a time from the pull, recurring), phases, actions (move, group, spread, dispel, stop
cast, turn, taunt, damage reduction, potion), every ability on the timeline by default, melee never, and announcing.

- **The meter is the backbone.** Every spell the damage meter lists for a creature becomes one of its abilities,
  whether a cast was tied to it or not (Learn.addSpell). Timed groups then add casts, rhythm and hits to it. Before,
  melee of several mobs was pooled and pinned on one, and an "A or B" spell was stored nowhere.
- **Crowds.** Simultaneous swings on several members are no longer read as a physical AoE; a cast group none of whose
  hits were tied to it takes the spell its neighbours took; one spell may be several partial groups. Matching hits to
  casts is a sorted lookup (44 ms -> 8 ms for 2,934 casts in the mock).
- **The overlay** is not a log: a fixed number of rows (5), your target, focus, bosses, elites and rares only unless
  "Everything nearby", the rest collapsed into one row a kind with a count, finished casts gone after 2.5 s, instants
  off unless asked, nothing after a fight that taught nothing. Show it: always, in dungeons and raids, boss fights
  only, never. Locked by default.
- **The log** has filters (All, Bosses, Elites, Mine), and per mob two views: Abilities (a tick puts one on the
  timeline, a button gives it an action) and Timeline (your events, phases, Warn me, Tell my group's chat, the lead).
  Options is the third view.
- **Timelines** (Plan.lua, m.plan): events relative to the pull or to a phase, once or every N s; phases that begin at
  a time, when an ability is first cast, or by hand (/ccombat phase). Boss health is secret, so no "at 30%".
- **Warnings** (Warn.lua): a line on your screen and the raid warning sound; your group's chat when that timeline
  says so, skipped while C_ChatInfo.InChatMessagingLockdown is true (counted in the diag).
- **Emblem**: Cute's girl on storm violet (make_logo.py); a minimap button.

Not built yet: sending a timeline to your group so their own clients warn them (the client closes addon messages in a
fight, so the plan must travel before the pull and run locally from the encounter's start); the page's picture;
renaming an ability or editing an event in place (remove and add again).

## 0.2.1 (2026-12-09)

- **Share.lua.** "Send to group" on a timeline, out of a fight: the plan flattened to timed lines (your events; each
  ability on the timeline as first-at and every, with its spell id; phases) in addon messages of 220 bytes, prefix
  CuteCombat. A member keeps it only with "Take timelines my group sends me" ticked (off by default), and it runs on
  their client from the encounter's start with no message in the fight. Their own timeline for the same mob wins. A
  phase that begins with a spell begins for a reader only if their client can read that cast (they learned the
  ability, or the spell is never secret). A received timeline never talks in the reader's chat.
- **Edit** on an event's row changes it in place (Plan.UpdateEvent).
- Watch: with both spell ids readable and different, a SUCCEEDED during a cast is an instant, not that cast's end.
- The page has its picture (mock.html, render.py).

## 0.3.0 (2026-12-09): one author, a raid that follows

The owner: "our raid will be going in blind. Quicker we can build a functioning synergized timeline ... the smoother";
"only one person creating the tactic and timeline"; "latency lag accuracy and all that is key"; "Raid lead and assist
is only ones who can announce need settings for it so it doesnt spam or clutter"; send "on auto if in raid lead or
assist"; Forget this one asks first.

- **Who speaks and sends.** In a raid only its leader and assistants announce to chat and send a timeline, and a
  member takes one only from them (a party: its leader announces, any member sends). Chat settings: what is said
  (lines with an action and phases / your own events and phases / everything), raid chat or raid warning, a gap
  between two lines (3 s; a line inside it is left out and counted), lines due together are one line.
- **Follow.** With "Take timelines" on, the newer of your own and the one you were sent runs (Options: follow, on).
  A timeline you were sent never talks in your chat, so the voice is whoever wrote the one that runs.
- **By itself** (autoSend, leader and assistants): a send 5 s after the last change, at a ready check, 10 s after
  someone joins, and after a fight (the timers it taught). Never in a fight. Each send is a new version.
- **Accuracy.** Nothing is sent in a fight; every client counts from its own ENCOUNTER_START, ten times a second.
  Abilities travel with how they are cast (kind, length, spell id when known), so a follower's client recognises the
  cast when the boss does it (Share.Match) and counts the next from there.
- **Marks.** /ccombat mark [name] or its key drops a mark at the fight's clock.
- **Last pull** (m.lastPull, bosses, elites, rares and mobs with a timeline): each cast at its time (a crowd within
  1.5 s as one line with a count), your marks, phases that began, who of the group died (UnitIsDeadOrGhost twice a
  second), kill or wipe. A cast's button gives it an action; a mark's makes an event at its time.
- Forget this one asks first.

Not built: pooling what every member's client learned after a pull; events aimed at a role or a player; melee detail
by who was hit and a council's card grouped by boss; renaming an ability, an icon by id, notes.

## 0.3.1 (2026-12-09): timers per phase, notes the game gives by itself

From playing a blind raid night out on paper (Black Temple as the script): the largest gaps were timers that differ by
phase, and phases or adds with no cast bar.

- **Per phase.** Learn.Times cuts a pull at the moments your own timeline's phases began: before the first phase into
  the ability itself, inside a phase into a.ph[phaseId] (first use since the phase began, the gaps inside it; a gap
  never spans a phase's start). Plan.Next uses the running phase's rhythm. Share sends them (T lines).
- **Replay.** Adding or removing a phase learns the last pull again in its stretches (Learn.Replay, Plan.Cuts), so a
  phase defined after the wipe splits the timers at once. What earlier pulls mixed is let go for those abilities.
- **Notes by itself.** Enemy name plates are counted (Watch tells Fight of each that comes and goes); a count three or
  more over the most seen between eight and two seconds ago is "N enemies appeared". INSTANCE_ENCOUNTER_ENGAGE_UNIT
  after the first three seconds is "The boss frames changed". Both are lines on the Last pull view with Make event,
  and both are ways a phase can begin (how = adds, frames). Unverified on the live client: whether name plates of
  units off screen are removed (a long look away would then read as a wave), and when the boss-frames event fires.

Not built: pooling every member's learning after a pull; events aimed at a role or a player; a council's card grouped
by boss with melee by victim; renaming an ability, an icon by id, notes; boss yells and emotes as triggers (their
readability in a fight is unknown).

## 0.3.2 (2026-12-09): pooled after a pull

- **Pool.lua.** After a boss pull a member who ticked "Send what my game saw of a boss pull to my raid's leaders"
  (off by default) sends that pull's casts (spell id when known, kind, length, times) and its notes (enemies appeared,
  boss frames changed), 1.5 to 9.25 s after the fight at an offset made from their name, never in a fight. Only the
  leader and assistants merge, and only into a pull that ended within two minutes: a cast with no line within 1.2 s
  becomes a line; an ability that gained any is learned again from the pull's full list (cuts respected); an ability
  known only from the meter gets its kind and length. The Last pull view says "with what N others saw".
- Messages are led by a kind letter (T a timeline, P a pull).
- Hits with no cast seen no longer count as casts (a.ticks).
- Watch: each token says "succeeded" once for a cast; a second from the same token, or one with another readable
  spell, is an instant used in the same moment. A hit as near to an instant as to a cast's end is the instant's.
- The raw cast and hit records are let go once a fight is processed.

## 0.3.3 (2026-12-09): for whom

- **Aim.** An event, and an ability's own setting, may be for a role (tank, healer, dps) or one player ("p:Name").
  The loud warning shows only for whom it is for (Plan.ForMe); everyone sees the line on the overlay, dimmed when it
  is not theirs. Chat leads with whom ("Tanks: Taunt: ..."). Your role is what the game gives you in the group
  (UnitGroupRolesAssigned) or what you set in Options; with neither you get every role's lines. Aims travel with a
  sent timeline.
- **An ability's row on the Timeline has Edit**: your own name for it (shown with the game's on the card, used in
  warnings and sent), its action, whom it is for. Its timing stays learned.
- The Options view scrolls (it had grown past the window).

Not built: a council's card grouped by boss with melee by victim; an icon by id and notes for an ability.

## 0.4.0 (2026-12-09): whose swing; a council; your own icon and note

- **Melee.lua** (pure). The physical hits no cast explains are split by who was hit, against the meter's per-member
  melee (Meter keeps e.by[member] for melee): a member one creature swung at gives it all their hits when the sum
  agrees within 15%; two creatures on one member are told apart only when the hits fall in two clear sizes and each
  size's sum agrees. Else nothing is claimed and the row says why. Stored on the melee ability (a.mel): hit count,
  sum, min, max, crits, crushing blows, swing gaps (hits and misses in order on one member), misses, dodges, parries,
  blocks. Hits.lua keeps a hit's flag and the swings that did not land. The row reads "hits 84 (80-88); a swing
  every 2.2 s; ~38 a second; Physical; 12% crits; from 27 swings".
- **A council.** One spell from two differently named creatures of an encounter is two abilities; the Abilities view
  groups them under a heading a creature, the one that did the most first. Where the client hides who cast, the
  timing is kept on a row under "Not placed on one of them", never on one boss's.
- **Edit on a card's row**: your own name, an icon by spell id or "item <id>", a note (leads the row's small line).
  For an ability that was timed but never named, the id ties it to that spell (Learn.Tie): it takes the name, icon
  and tooltip, and merges with the entry the meter made for that spell's damage. The icon travels with a timeline.
- Unverified live: the flag text for crushing blows and blocks in UNIT_COMBAT, and that the meter's per-member
  breakdown names the creature for melee.
- **A sample**: /ccombat test (Options: Show a sample) plays sixteen seconds of made-up casts and two warnings on the
  overlay, out of a fight, so it can be looked at and placed. Nothing of it is learned; a real pull ends it.

### After an independent review against the client's API (2026-12-09)

A reviewer with no part in the build read the addon against research/wow-ui-source and confirmed three real-client
bugs the mock could not show, all fixed:

- **A refused addon message was counted as sent.** SendAddonMessage answers a result (0 taken, 3 and 8 throttled, 11
  locked); it does not raise. Share now queues messages, reads each answer, sends a throttled one again, waits out a
  lock, gives a refused text up and says so on the Timeline. A send made in a fight waits and goes as it ends.
- **Two mobs casting in one frame were merged.** UnitIsUnit answers nothing for a pair like nameplate3 and boss1.
  Watch now decides twins by token sort (two plates or two boss frames are two units), by UnitIsUnit where it
  answers, else by the cast bar's id; and each token has its own listener (RegisterUnitEvent), so the unit is never
  read from an event's payload.
- **A swing wholly absorbed or blocked** arrives as a wound of nothing and was dropped; it now counts as a swing.

Could not be verified and were made safe anyway: a value is asked "are you secret" before any comparison, nil
included; chat lines due together are joined with " / " (a lone | is the client's escape character). Open: whether
an NPC's name is hidden out of a fight too (then trash is named from the meter alone).

Also added: the last pull says what killed each member (their last hit) and notes damage on much of the group that
no cast explains ("Fire hit 8 of you for ~305, 5 times over 8 s, no cast seen").
- **Rotations.** A line's aim may be a rotation, "r:Brann,Orren,Tove": it goes round those players, one each time
  the line comes (an event's n-th time, an ability's n-th cast of the pull): Plan.AimAt. In the editor's For menu,
  under the single choices, the group's members can be ticked in the order they take it. Chat names whose turn it
  is; the timeline's row reads "Orren > Brann". It travels as any aim.

## 0.5.0 (2026-12-09): what the owner met in play, and the logic review

The owner played 0.4.0 and reported, in their words: "it only tracked the caster yet I pulled 3-4 different mobs";
"it didnt even show caster casting before a long delay"; "seems to be also creating its own casts instead of using
what is there"; "bunch of mobs pulled individually was not recorded as mobs all just in bloodsail mage and running
out of combat lost the whole 3 min fight"; "resisted spells seems to be ignored?"; "the menus are almost now
confusing"; "the timeline building makes 0 sense ... even buttons overlap". Each was reproduced on 0.4.0 in the mock
first and is kept as a scenario at the end of harness.lua.

- **Every mob of a fight has its entry, with or without the game's meter.** Watch.Sweep (fight start, then once a
  second) registers each attackable unit in combat that has one of the group on its threat list. With the meter
  silent a lone mob's swings are its own (Melee.Lone); several mobs' swings are kept as theirs together (`a.share`).
  The meter is a setting of the game (Options, Advanced, Enable Damage Meter; CVar `damageMeterEnabled`): `/ccombat
  meter` turns it on, the window and one chat line a session say when it is off.
- **No fight is dropped.** A fight in which no creature could be named is kept under "Unnamed creatures, <place>";
  names are asked again after the fight for tokens that are still the same unit (a generation per token). Nothing in
  the end of a fight may throw: the meter read and each step after the learning run on their own, an error is kept
  (also in the saved data) and said once. A boss fight the game never ends (4 of 579 on the owner's client) is over
  after ten seconds out of combat with no boss frame.
- **The overlay shows what is cast.** A cast of an ordinary mob that is not the target shows while there is room,
  never takes a row from a cast that matters and gives its own up first; the cast that began the pull has its row;
  predicted lines only for bosses, elites, rares and mobs with a timeline. The "Whose casts" choice is gone.
- **The game's own names.** The cast bar's name and icon (secrets) are kept per cast and drawn for abilities the
  meter did not name (`K.looks`, this session only). An instant used during a cast is recorded at its own time; an
  instant that hit nobody no longer joins the ones that did damage.
- **Outcomes of nothing count.** A resist, a full absorb, an immune, a miss beside a cast that hit nobody is that
  cast's outcome (`a.none`, `a.noneHow`): "never landed: resisted 4x".
- **The logic review's 31 confirmed defects** (timers from ticks, cut casts never seen by the timeline, phantom
  abilities, one author not kept, chunk reassembly, crafted messages, two warnings at once, the editor writing into
  another mob, the overlay's anchor, the 10 Hz clock's garbage, a look turning warnings on, ...) are fixed; ten are
  kept as scenarios.
- Also: "On you:" for a cast aimed at you, shown by the game from an answer the addon never reads
  (PlayerIsSpellTarget, SetAlphaFromBoolean); chat lines stop for the session once the game blocks one.
- The harness lays the window out (`layoutProblems`). The window itself is the same as 0.4.0 but for the overlaps:
  its redesign as one list is next. Parked: tools/cutecombat/parked/Signals.lua.

### 0.5.1 (the same evening): no "Unnamed creatures"

0.5.0 kept a fight in which nobody could be named under an entry "Unnamed creatures, <place>". On the owner's client
that showed for mobs that plainly had names ("I dont get why creatures are unnamed, makes 0 sense"; "worked way
better in v1 then we fetched all mob names no issues"): the sweep's "in your fight" test leaned on the game's combat
flag and threat list, and when those did not answer as the documents say, nobody was registered and the made-up entry
took the fight. Now: your target and focus are in your fight unless the game plainly says they are out of combat; a
threat list that says "not yours" about your own target is not trusted for the others; a unit with no clear answer is
a "maybe", taken when the fight ends with nobody else; there is no made-up entry (0.5.0's are removed on load), a
fight with no nameable creature is left out as before 0.5.0 and counted in the diag, which now also says how often
"in combat" and the threat list went unanswered.

## 0.6.0 (2026-12-09, night): two overlays, the pull log, the second review

The owner, in their words: "overlays are in 2... one for everything incoming that we note, the other one is a
timeline, a sleek timeline showing what is coming up, 3 next and how long counting down"; "walking in to a dungeon or
raid it should start mapping packs, so pull 1, 2, 3 etc and let me remove a pull if i want, separately as a log to
work with for when im making my timeliens".

- **Two overlays** (Strip.lua): `CuteCombatStrip`, the casts being cast now under a slim head (mob, clock), and
  `CuteCombatNext`, the timeline: the next three things of the timeline that runs with their countdowns (60 s ahead,
  "1:13" past a minute), headed by the phase. The timeline shows only where there is one worth counting down. Each is
  kept by its own corner (`settings.pos`, `settings.pos2`); `/ccombat move` unlocks both.
- **The pull log** (Runs.lua, `CuteCombatDB.runs`): in a dungeon, raid or scenario every fight that was learned from
  is a pull of that run (same instance within four hours: the run goes on); out in the world a zone keeps its last
  twelve fights. A pull holds its mobs and its lines (casts at their times by mob and ability number, marks, phases,
  deaths). The window lists the runs first ("Pulls: <name>"); a run's page lists the pulls in order, each with Remove.
- **The second review** (28 findings on 0.5.0's changes, each reproduced, most verified by a skeptic): a token that
  comes to a mob in the middle of its cast no longer turns the cast's end into a made-up instant (a stand-in record);
  a cast told by two tokens takes its source from either; a cast whose last token goes is closed, so no row is stuck;
  a channel told by two tokens is one; a cast that stops before it succeeds is told to the timeline once; creatures
  are counted as creatures (packs of one name, your target's own plate, boss frames); a mob's timeline runs with other
  creatures in the fight (the one caster); a bleed with the meter on is no melee; "On you" has a line a cast; the
  game's name for a cast stays with its card.
- The window is still the 0.4 structure (widths fixed so every view passes the layout check, which is now a scenario).
  Its redesign as one list (four designs judged: "one list, the call on each line, a cog for the rare things"), the
  resizable frame and the icon picker are next; Signals stay parked.

