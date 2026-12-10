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

## 0.7.0 (2026-12-09, late night): the window rebuilt in Cute's look; a marker on a call; the Tactic; debuffs

The owner, in their words: "the menus are almost now confusing to understand how to work"; "the timeline building
makes 0 sense and is in no way built intuitive and heck even buttons overlap"; "let me resize the 'pokedex' abit too
and option to choose from icons"; "lets modernize it we dont need these old dirty classic ui, we can make it
minimalistic like cute design colors"; "use the icons too in case we wanna mark people with names and or place
markers on ground or mobs"; "i dont want addon to put them but if we put them down addon might tell u 'move green'
with the marker icon showing"; "we need to fully gather from our pokedex and make it easy for the raid leader to
compile the boss tactic from that"; "how can we start taking note of curses etc? and diseases debuffs u say we cant
but in some way surley we can utilize them after combat?"

- **The window is one list** (Window.lua; the design four designers proposed and three judges chose is kept at
  `tools/cutecombat/parked/window-redesign/final/spec.md`). The chosen mob's right side is a single list in the order
  of the fight: a line is an ability the game learned or a reminder of your own; bars cut it into stretches ("From
  the pull", then a bar a phase). A line has ONE button, its call ("Add a call" until it has one). Everything else
  about a line is behind its cog and is changed where the line stands (the line grows): your name for it, whom it is
  for (a role, a member, or several in turn), its marker, its icon (a box for a spell id or "item 123", or a pick
  from pictures), a note, on or off the timeline; a reminder's time, "counted from", "then every"; a phase's name and
  how it begins. A bar carries "Add a reminder" (the bar you press is the stretch it counts from); "Add a phase" is
  one menu pick. What belongs to the whole timeline is one band under the list (Warn me, how early, "Say calls in
  raid chat" for the fight, "Send timeline" to those of the group who take timelines). The old Abilities / Timeline
  split, the three places to edit one thing and the separate editor are gone. A cast the game named only on its cast
  bar is drawn under that name, says "name it in its cog to say it in chat", and shows the game's name beside the box
  when its line is open: the addon can draw that name but never say it.
- **Cute's look** (Look.lua: the kit; the colours and pieces are tools/cute's): flat near-black panels, one-pixel
  edges, hairlines, the client's narrow face; white for what a thing is, grey for what is known of it, pink for what
  is yours (reminders, a call still to choose, the open line), teal for whom. No frame art of the game's. The menus
  that open from a button with an arrow are still the game's own. The window resizes by its corner (720 x 480 at
  least; the size is kept) and every text that wraps is measured by the game (FontString:GetStringHeight), so rows
  are as tall as their words.
- **A marker is a word of a call** (Plan.lua `P.MARKS`, `s.mark` on an ability's settings, `ev.mark` on a reminder,
  1 to 8). Chosen in the open line from the raid's eight; drawn in the line's button beside its call ("Move" and the
  green triangle), in the warning on screen, in the next-overlay, and in chat as `{rt4}`, which the game turns into
  the icon for every reader. It travels with a sent timeline (a thirteenth field of an ability's record, an eighth
  of a reminder's; older versions skip them). **The addon places no marker and marks nobody**: the harness checks no
  file names the calls that would (`SetRaidTarget`, `PlaceRaidMarker`); both are restricted for addons in the
  client's documents anyway. The leader puts the markers down; the tactic names them.
- **The Tactic** (Pages.lua, a third view beside Timeline and Last pull): the list compiled into plain words, stretch
  by stretch: every reminder and every line that has a call, a marker, someone it is for or a note
  ("0:22 Flame Wave, every 19 s: Move {green} · for Tanks"). A call is said again under each later phase its
  ability comes again in, at its time and rhythm there; a phase is worded for the raid ("begins when the leader
  calls it", never a slash command). What has no call yet is named in one last line of the view only, so nothing
  learned is lost when the tactic is written. **Post to raid chat** (shown only to who can: the group's leader, a
  raid's assistants) says it a line each 0.35 s, 24 lines at most, all in the channel it began in, never in a fight
  (`Warn.Line`; the game takes no chat from an addon there); a line longer than a chat line goes out as two whole
  ones. **Copy** opens it as text, the markers as words ("(green triangle)"), in a box that scrolls.
- **Debuffs** (Auras.lua, Learn.Auras). The owner's own uploads settled that they can be read: QuestBank's probe
  read the first harmful aura on the player and the party at UNIT_AURA 512,227 times over 6,741 fights and 579 boss
  pulls, and its name, spell id, caster and type never came back secret. So in a fight every debuff that lands on a
  group member (only what the event says was just added; never a scan; nothing at all out of a fight) is noted with
  its time, type as the game names it (Curse, Disease, Magic, Poison), length, caster and how many of you it hit;
  the same spell landing on several of you within a second and a half is one note. A player's own (Forbearance,
  Sated) is left out. After the fight a note goes to the cast that put it there (one that ended up to 0.7 s before,
  an instant within 0.4 s, a channel during its span): the ability gains "applies Curse of Blood (Curse, 30 s) to
  3", and **a cast the meter never named takes the debuff's name**. A debuff with no cast is an ability of its own
  (kind "aura"), timed like an instant, so it can be on the timeline with a call (Dispel) and its countdown runs. A
  landing two casts could explain waits for the rest of the fight and is given to neither if nothing settles it.
  Nothing is invented: a note with no mob it can belong to is dropped and counted. Caps: 400 notes a fight, 40 of
  one spell. Every field is still read through `K.Plain` (the documents mark aura reads secret when restricted);
  `/ccombat diag` prints what was kept, hidden, without a caster, a player's, or let go.
- **How it was checked**: the harness (675 checks at 0.7.0, 722 at 0.7.1) with every view of the window laid out at its least and a larger
  size with long names (0 overlaps, 0 cut captions); pictures of every view drawn from the addon's own rectangles
  (`tools/cutecombat/window_pics.py`: the page's picture is made the same way); the debuff work built in its own
  copy, gone over by three reviewers (7 findings, all held, all fixed) and merged; then five reviewers on the whole
  change (use and words, logic and state, secrets, cost, the client's API), each finding challenged by a skeptic
  before it counted: 26 findings, none refuted, all fixed and kept as scenarios. Among them: a line left open when a
  fight's end chose another mob wrote its text into that mob; the Tactic dropped a call in later phases; removing a
  phase took its reminders without asking; a pull over its line cap lost the fight's end to debuff lines (now what
  there is most of thins, debuffs first: `Runs.Fit`, and a thinned ability's timing is not rebuilt from half its
  lines); a run's page made a frame for every line of every pull (now one pull is open at a time); every key in the
  search box rebuilt the whole right side; Esc in a box threw the whole line away.
- **Not seen in the game yet** (the mock is the only client it ran on): the flat widgets on the real client (the
  kit follows Cute's, which is live); `GetStringHeight` as the measure of a wrapped text; the UNIT_AURA payload's
  fields beyond the four the probe read (`isHarmful`, `isFromPlayerOrPlayerPet`, `duration`, `applications`); debuffs
  on raid members beyond the party; chat turning `{rt4}` into the icon on this client.

### 0.7.1 (2026-12-10): what the owner met in 0.7.0

The owner, in their words: "I need to be able to add my own spell id and triggers on a boss in case addons miss it
not just edit existing ones"; "all diseases and shit can't see em now in this version could in first".

- **The disease report, reproduced on the shipped versions first.** One fight (a hound whose bite leaves a disease
  that ticks; the meter lists the two spells with totals 122 and 154) run through the harnesses of 0.1.0, 0.2.0,
  0.6.0 and 0.7.0. 0.1.0 showed three rows, each named "Infected Bite or Festering Rot". 0.2.0 to 0.7.0 showed those
  and two more with only a total ("Festering Rot ~154 a fight · no cast seen"): five rows for two spells, none plainly
  the disease. Cause: Join named a group only when its best spell was within 0.15 and the next beyond 0.35 (log of
  the damage ratio), so two spells within about 40% of each other never came apart, and since 0.2.0 every meter spell
  also has a row of its own. Fix (Join.lua): hits that add up to one spell's total within 3%, on as many members,
  with no other spell within 0.12, are that spell. Now two rows: "Infected Bite · applies Festering Rot (Disease,
  18 s)" and "Festering Rot · 14 · every 3 s · Nature". Kept as a scenario.
- **Debuffs are read a second way** (Auras.lua `look`). 0.7.0 took only what UNIT_AURA's own list says was added;
  whether this client sends that list in a fight was never seen (the owner's uploads proved the other read:
  `C_UnitAuras.GetAuraDataByIndex(unit, i, "HARMFUL")`, plain 512,227 times). So when the event lists nothing (no
  update info, a full update, a hidden list) the member's harmful auras are looked through with that proven call and
  the ones not there at the last look are new: at most four looks a second a member, a trailing look when one was
  too soon, the first look taking only what began in the fight, nothing at all out of a fight. `/ccombat diag` says
  how many were found which way.
- **A call is said the moment its line is seen** when it could not be said beforehand (Plan `P.Unsaid`, `P.Began`;
  Fight `F.Began`, `sayNow`). Until now a call was only ever said N seconds before a time the addon had learned: a
  line with no steady rhythm, or seen for the first time, never spoke. Now an instant or a debuff with a call is
  said as it happens ("Dispel: Searing Brand now"), and a cast or channel as it BEGINS when it can only be that
  ability (the one such cast the mob has, else the one the timeline expects within three seconds; which spell a
  cast is, the game hides, so with several candidates nothing is said). One use is said once: the same key as the
  warning said beforehand. Only a line with a call or a marker speaks, only by the timeline that runs (a follower's
  game says the leader's).
- **A spell of your own, by its id** ("Add a spell" beside "Add a phase"; `Learn.AddSpell`). For what the addon
  missed: the id's name and icon come from the game, the line takes a call, whom it is for and a marker like any
  other and stands first in the list until it is seen. A debuff that lands with that spell is the line at once (and
  its call is said as it lands); a cast the game's meter names with that spell after a fight becomes the line, timed
  by its casts. One never seen can be removed again; what the game showed is not removed line by line. With these
  two, a "trigger" is a line with a call: the addon says it before its time when that is known, else when it sees it.
- **Not seen in the game yet**: which of the two debuff reads this client needs; a cast's start as the moment for
  its call; the rest of 0.7.0's list.

### 0.7.2 (2026-12-10): the review of 0.7.1

Five reviewers went over 0.7.1's four changes, a skeptic challenged every finding: 22 held, none was refuted. Each is
fixed and kept as a scenario (801 checks). 0.7.1 was handed over as a zip and never published; 0.7.2 replaces it.

- **Naming a bite and its disease** (Join.lua, Group.lua). 0.7.1's rule (hits that add up to one spell's total
  within 3%) named the bite the disease when a tick landed with one bite: Group put the tick on the bite and the bite
  among the swings, and the bite's group, one bite short, then added up to the disease. Now:
  - Group: a physical hit that is no swing by its size, beside another school's hit on the same member in that
    moment, is the cast's own blow; the other is damage that was ticking already and goes back to the damage with
    no cast.
  - Join names by sums only when they leave no other reading: no other open group adds up to that spell too, and
    every other spell the group could be has a group of its own that adds up to it. The result no longer depends on
    which group is listed first. A stray part of a spell another group took stays "A or B" (unless that group is of
    another damage school).
  - Join also uses what the game showed: damage with no cast, one of whose candidate spells (only one) was read as
    a debuff on the group this fight, none of it before that debuff first landed, is that debuff ticking. So a bite
    and its disease come apart even when the sums are off, as long as the debuff was seen. `J.Run(groups, spells,
    hasHits, auras)`.
- **The debuff reader** (Auras.lua).
  - One debuff is one note: what an event's list told is remembered by the game's number for it (`cur.noted`), so a
    full update or a look never takes it for new (0.7.1 noted it again, and said its call again in raid chat).
  - `A.Begin` looks at every member as the fight starts: what is on them then is not this fight's. After that a
    look is a plain difference, so a debuff with no length, or one whose length the game hides, is noted like any
    other (0.7.1 dropped it on a member's first look).
  - Which debuffs a member has: the game's own list of their numbers (`GetUnitAuraInstanceIDs`), one small list a
    look, and only a new one is read (`GetAuraDataByAuraInstanceID`). That list is NOT proven on the live client:
    where it is missing, refused, hidden, says "none" when a read by place finds one, or lists what reads hidden,
    the proven read by place is used for the rest of the session and `/ccombat diag` says why (`A.noIds`).
  - Read by place: up to 64 (was 24); a look that could not read them all notes nothing, nor does the next; one
    that cannot be read is passed over, not the end of the look.
  - A look put off for the gap is taken at the fight's end (`A.Flush`). A look makes nothing of its own: a
    member's two sets are used in turn (3,000 looks over 40 members: 0 KB, was 780 KB).
  - The diag counts the events that did not say what was added (`auraNoList`) apart from the looks.
- **Calls as a line is seen** (Watch.lua, Fight.lua, Warn.lua). A channel whose "succeeded" comes before its start
  is said as it begins. A cast whose spell is plain and another's is not taken for the one known cast; a call said
  for a cast that ends as another ability is given back, so the real next use is not silent. A planned warning held
  back by the chat gap after a line said the moment it was seen is said once the gap is over, with the time left
  (two planned lines inside the gap are as before: the later one is left out).
- **A spell of your own** (Learn.lua). Adding the id of damage the list already has with no cast (a disease
  ticking) makes it a debuff's line of its own, with a call. A debuff's line is timed by where it lands, never by
  its ticks. A debuff you added that a cast puts on is counted on your line, not given to the cast. A cast you
  added that is first learned as "A or B" keeps every pull's timing. Under Not timed, damage that one of the mob's
  abilities puts on you says so ("put on by Infected Bite"): that line is where its call goes.
- **The window.** A line that opens is brought into view wherever the list was scrolled to (`Look.Scroll`'s
  `Reveal`). The list's last line and the id box say what the code does; an added line never seen, on a mob with a
  line the game never named, says where its id goes.
- **Not seen in the game yet**: everything in 0.7.0's and 0.7.1's lists, and the game's list of debuff numbers.

### 0.7.3 (2026-12-09, late): the check of 0.7.2

Four reviewers (naming, the debuff reader, calls and own spells, the window as drawn), a skeptic per finding: six
held, none refuted, all in what 0.7.2 itself added. Each fixed and kept as a scenario that fails on 0.7.2 (819 checks).

- **Join's debuff rule** took a spell that a group of its own already explained: a bolt that leaves a slow of its
  own spell, beside a damage aura of a like total, had the aura's pulses named the bolt. The rule now leaves a spell
  alone when another open group has it as its only candidate, or adds up to it more nearly.
- **Group's "blow"** took a swing for the cast's own hit when the swing was a crit (no swing by its size) or landed
  on one of several members a spell hit. A blow is the cast's own only when it carries no flag and the other
  school's hit is on nobody the blow did not strike.
- **A raid's tokens move up when someone leaves**: the reader kept what it knew by token, so the newcomer to a
  token had their old debuffs noted as new. What is kept for a token is now kept for its member (`cur.who`, by
  GUID); a token that is another's starts anew.
- **A follower's wrong guess** at a cast's start was never given back (only the author's was), so the real cast was
  silent on every follower running a sent timeline.
- **A line held for the chat gap** was said once the gap was over even when its ability had come in between ("in
  3 s" after it happened). It is dropped when its ability was seen since it was held.
- **A disease given its own line** read "debuff · no cast seen yet" until the next pull. It takes what the game
  showed of the debuff from the ability that puts it on, and says what it does a tick.

## 0.8.0 (2026-12-09, night): the fight writes its own timeline

The owner, in their words: "how do we solve the fact that i want a timeline being 'built' while i do the encounter
of what happened so far.. casts is good but initially casts was a timeline as it should be really.. the 'timeline'
is the boss tactic when encounter is recorded once with or without modifications to it"; then, to the proposal:
"great yes, we need to know when a tank get sunder armor, fire debuff etc"; "build it".

The design they agreed to, in three steps:

1. **The overlay is the fight so far** (this version). What 0.1.0's overlay was (a running list, newest cast with its
   time) plus what 0.6.0 added (what comes next).
2. **The Timeline tab is the recording**: every use at its time, in order, from the first full pull; an ability's
   first use carries its call, later uses are slim rows; a longer pull only adds past its end, nothing you changed is
   overwritten, "Record again" replaces it. Today's one-line-an-ability list goes away; its facts stay on each
   ability's first row. NOT BUILT YET.
3. **The next pull follows the recording**: each line is expected where the recording has it, counted from the line
   before it, so a boss with a fixed script but no steady rhythm gets its calls beforehand. NOT BUILT YET.

### Step 1, as built

- **Strip.lua**: the casts overlay keeps what happened. Rows stand oldest first; each has its time in the pull in a
  column of its own (the Timeline overlay's rows too: placed one under the other they read as one timeline). A
  finished cast stays, dimmed, with how it ended (its length, or "cut" in red); an instant, where instants are shown,
  is a row at once. A crowd's finished row says how many of them there were at most. At most `rows` rows (now 3, 5,
  8 or 12; 8 where nothing was chosen): what is finished gives its row up first, the oldest of it, so a cast under
  way that matters always has one. Options: "Keep what happened" (on); off, it is the overlay of 0.6. The overlay is
  20 px wider (240). Ten paints a second touch a row only when its place, alpha or bar is another one.
- **A debuff on one of you is a row** (amber): its name and icon (plain), on whom ("Orren", "Orren +1", "3 of you"),
  how many times over ("(3)"). `Strip.Aura(note)`, told by `Fight.Aura`.
- **Auras.lua**: a note says on whom (`who`, the first of you; a tank among those it landed on in the same moment is
  the one named) and their role (`role`: tank or healer, from UnitGroupRolesAssigned; your own from Options). A
  debuff that stacks (the game counts its applications from 1; 0 means it does not stack) is followed while it is on
  a member (`cur.stk`): each time its count goes up it was put on again, and that is a note like a landing, with
  `stacks`. Told by `updatedAuraInstanceIDs` where the event says anything; found by reading the followed ones
  again on a look. One that does not stack is never read again.
- **The record**: `Learn.Auras` hands back on whom each note landed (`res.marks`), and the pull's lines carry it
  (`who`, `role`, `st`, `on`, and `deb` when the line is the cast that put the debuff there). Last pull reads
  "Sunder Armor · on tank Orren (3)", "Flame Wave · Scorch on tank Orren +1". Members' names are kept in the saved
  last pull as a death's already was; nothing of it is uploaded (the uploader sends the diag and the errors only).
- **Calls**: a debuff put on again counts as that line seen once more, as its first landing does. A call "from N
  stacks" is not built.
- **Pictures**: `window_pics.py` draws the two overlays 42 s into a pull from their real layout (it honours alpha
  now, and the mock keeps what a secret texture was, for the picture only); `--page` writes them into mock.html, so
  nothing but the warning line is drawn by hand any more.
- 830 checks. Not run in the game.

### 0.8.1 (2026-12-09, night): the review of step 1

One reviewer over 0.8.0's change, with reproductions: four defects, each fixed and kept as a check that fails on
0.8.0 (834 checks).

- A debuff's row took the row of a cast still being cast when every row was one (`trim`): the new row, itself
  something that happened, is now the one with no row.
- The Last pull put a cast's end-of-cast debuff on the NEXT cast's line when the two were back to back (a line was
  matched by time, with half a second of grace). `Learn.Auras` now tells which cast put it there (`ct`), and the
  line is that cast's; only where no cast is known is it matched by time, and a cast that takes time cannot have
  begun after what it left.
- "Keep what happened" switched off in the middle of a fight left the kept rows up until the fight ended.
- A crowd's finished row counted a cast that had left it for a row of its own.

### 0.8.2 (2026-12-09, night): step 2, the Timeline tab is the recording

- **The recording** (`Learn.Record`, `m.rec = { when, dur, kill, lines }`): a pull's lines less what belongs to that
  evening alone (who died, your marks, on whom a debuff landed). The first pull is it. A later pull more than 5 s
  longer adds what it showed past the recording's end and changes nothing before it. "Use as timeline" on the Last
  pull makes that pull the recording (`Window.UseLast`). What members' games pooled into the pull reaches it too
  (`Learn.RecordPooled`). A save with a kept last pull and no recording takes that pull as it, once. Your calls,
  reminders and phases are the mob's, not the recording's: none of this touches them. At most 400 lines.
- **The list** (`Window.Model` chooses: `recModel` where the mob has a recording, else the list as before, which a
  mob with no kept pull and a timeline you were sent still use). Bars stand where your phases begin IN the recording
  (`Plan.Cuts` over its lines, so a phase defined afterwards cuts it at once); a phase it never reached has its bar
  last. An ability's first use is its line as before (facts, call, cog); each later use is a slim row at its time
  that says the call it follows, with an x that takes that one use off (`gone`; "N uses taken off · Bring back"
  stands at the list's end). Enemies appearing, the boss frames changing and damage with no cast are slim rows that
  become a reminder where they stand. What the recording does not have (an ability met in another pull, a spell
  you added) stands at the time it was learned. The first bar says which pull it is: "recorded, 2:30".
- **Not changed**: the Tactic says a line once a stretch, never once a use; what is sent to the raid is the
  abilities, reminders and phases, as before (a follower reads the author's list); warnings still go by what was
  learned of each ability, not by the recording: that is step 3.
- `window_pics.py` draws a scrolled list where the scroll has it, and two more views (the list's middle and end).
- **On which kind of player** (the owner, on seeing the pictures: "looks right, but timeline needs to show stuff
  like doing a disease on ranged etc"). `Core.RoleOf(unit)`: tank or healer as the game has the member's role (your
  own from Options); else by class, "ranged" (mage, warlock, hunter, priest) or "melee" (rogue, warrior, paladin);
  nothing for a druid or a shaman dealing damage, which may be either. The classes are the game's own few, the one
  list this addon carries. A debuff's note counts the kinds it landed on (`roles`); the pull's lines and the
  recording carry them (never names: who it was is that evening's). The Timeline's rows say it: "Searing Brand · on
  2 ranged", "Sunder Armor · on the tank (2)", "Flame Wave · Scorch on a healer, melee". Once a debuff has landed
  three times and four landings in five were on one kind, its line's facts say so ("Disease · lasts 15 s · on 2
  ranged"; "applies Scorch (Magic, 8 s) to the tank"), and its first row no longer repeats it after its name.
- **What is called is what is shown** (the review's main finding): where the recording has an ability's first use
  in a stretch, that is when it is expected there (`Plan.RecFirst`, used by `Plan.Next`), ahead of the window
  learned over all pulls; what is sent to the raid carries the same time. Later uses still go by the learned
  rhythm: following the recording use by use is step 3.
- **The review of step 2** (one reviewer, five findings, each a check that fails on the code before): "Bring back"
  stayed on the Last pull's rows; a longer pull that was already in a phase at the recording's end lost that phase
  (it now begins at the seam); a kill was added to by a longer wipe; a recording that was full still moved its end
  to the pull's (it ends where its last line stands), and one taken from a thinned pull did not say so (its bar
  does). 881 checks.

### 0.8.3 (2026-12-09, night): step 3, the next pull follows the recording

- **Where each use is expected** (`Plan.RecSeq`: per ability and stretch, its recorded times and which uses were
  taken off). The first use in a stretch: where the recording has it (0.8.2), unless what was learned over two or
  more pulls says its first use moves by more than six seconds. A later use: by its steady rhythm where it has one,
  as before; else where the recording has it, counted from the use before it, so a late cast moves what follows.
- **Only once it has kept to it.** Every later use is compared with the recording's gap (`a.script = { hit, miss }`,
  within three seconds or not), said or not. A warning is given by it only when the ability has kept to the
  recording twice at least and three times in four. So a boss with a script and no steady rhythm is watched for two
  uses of its second pull and called beforehand from there on, and one that comes when it likes is said as it is
  seen, as before, and never warned wrongly. A warned use that does not come is taken back (said when it does
  come), and that ability is said as seen for the rest of the pull. The newest pulls weigh most (both counts halve
  past 24).
- **A use you took off** (its x) has no warning and says nothing when it comes.
- **A line whose cast has begun** is no longer listed as "to come" (the Timeline overlay showed "now" beside the
  cast's own bar).
- A timeline you were sent has no recording: it goes by what its author sent (first use, steady rhythm), and what
  cannot be timed is said as it is seen. Sending the script itself is not built.
- **The review of step 3** (one reviewer, four findings, each a check that fails on the code before): a cast of
  three seconds or more that was on time was counted as a miss (a cast is told at its end; a cast under way has not
  failed to come, and an unidentified one waits its length out); a cast begun just before a phase was counted in the
  phase it ended in (a use belongs to the stretch it BEGAN in, as the recording files it); a volley a second apart
  was grouped otherwise than the recording groups it (a second and a half from the first of them); a warned use
  that came just over three seconds late was never said. 895 checks.
- Known and left: a use that follows less than five seconds after a long cast ends is warned late ("in 2 s"),
  because a cast counts when it ends.

### 0.8.4 (2026-12-10): what a long recording costs

Measured in the mock on a ten-minute boss (244 recorded lines, ten abilities): opening its Timeline made 7,511
widgets, 29 a row, and the Last pull 5,750 more; what a list has made, the game keeps for the session.

- **Slim rows are their own kind of row** (`Window.slimRow`, the pool `W.slims`): a time, an icon and a name; the
  words of the call it follows, its x and "Add a reminder" only once a row needs them. The Timeline's later uses and
  the Last pull's repeats both use them, so the second view makes nothing new. The same boss: 2,868 widgets for
  both views together. The x is a quiet letter that lights up under the mouse, no longer a box in every row.
- A list is read from its top when the view or the mob changes (it kept the scroll of the one before).
- Measured and left as they are: the clock of a fight with that recording (under a microsecond a tick in the mock,
  0.3 MB made over ten minutes); what is saved of the boss (about 33 KB: the recording 11, the last pull 15).
- A check keeps it: `cost: a ten-minute recording`. 904 checks.


### 0.8.5 (2026-12-10): two reports from play

The owner, on a boss fight: "much data missing in our latest boss fight ... boss healing etc, lack of indicators on
spell ids and tooltips on adds etc to compile a strategy", and: "i still miss the realtime overlay happening like
why is it still missing in this version?". No upload of that fight exists (the uploader sends QuestBank's notes and,
once the rebuilt one is installed, Cute Combat's diag and errors; never a fight), so both were reproduced in the mock
on the shipped 0.8.4.

**The overlay was all but empty in a boss fight.** An instant was a row only when a boss frame told of it. Most
bosses here have no boss frame and do most of what they do with no cast bar: fifty seconds of cleaves, stomps and an
enrage showed one debuff and two casts. And the five rows of 0.7 were still in every saved settings table, so the
eight of "the fight so far" reached nobody who had run an older version.

- An instant is a row when it matters: in a boss fight every one; outside, those of your target, your focus, a boss
  frame, an elite or a rare. An ordinary mob's only with the Options tick ("Instants of ordinary mobs too").
- One moment's instants of several creatures of one name are one row with a count (ten imps, one row): only
  creatures the game named, each once, a second and a half either way. Two instants of one creature are two rows.
- The rows stand in the order of the fight: an instant used during a cast, told only as that cast ends, goes in at
  its own time.
- Over the limit the newest row always stands; to make room a finished row of an ordinary mob goes first, then the
  oldest finished row. So what the adds just did shows, and is the first to go.
- Moments with no cast bar are rows too (`Strip.Moment`): enemies appeared, the boss frames changed, one of you died.
- `rows` 5 becomes 8 once (`db.rows8`).
- Nothing the timeline's reckoning runs into can keep the casts from being drawn (`lookAhead` in a pcall, noted once
  a fight), nor a cast under way keep the overlay from coming on.
- A boss fight in which no cast was seen while enemy name plates are off says so once a session, with the reason:
  the game shows an addon an enemy's casts only through your target, your focus, boss frames and name plates.

**What the game showed for a cast is kept with that cast.** The game's meter names only what damages the group, so a
heal, a summon or an add's buff had no name the addon could keep, no tooltip and no id, and two such spells cast the
same way (one entry: their spells are hidden and cannot be compared) all read as the first one's name.

- Watch keeps the cast's spell beside its name and icon, hidden as the game gave it. After the fight each line of
  the last pull, and of the recording made from it, keeps its own cast's look for the session (`K.lineLook`, keyed by
  the line, weak: a pull that is replaced takes its looks with it; nothing of it is saved).
- A recording from an earlier session has no looks. Its line takes that of this session's pull when the two are the
  same use of the same entry (its first, its second) no more than three seconds apart, the measure by which a boss
  is said to keep to its script. Any other line reads as its ability was first seen this session, a likeness: the
  line says "as first seen this session" and its tooltip that it is not that very cast.
- A row's tooltip is the game's own for that spell: the hidden id is handed to `GameTooltip:SetSpellByID`, which the
  client's tooltip code takes from an addon (TooltipDataHandler.lua's `CheckAllowSecretArguments`;
  `C_TooltipInfo.GetSpellByID` is `AllowedWhenTainted`). The addon reads nothing back and never tests the value
  (`shown and shown.id`, never `... or nil`: the harness reads the sources for that). A client that refuses gets a
  line of text instead.
- Under the game's tooltip: "Spell id N" where the id is known, the debuff the cast leaves with that one's id, the
  spells an "A or B" line could be with theirs, or that the game hides the id. A line's facts end with "id N".
- Enemies that appear are noted with who they were where the game names them ("Flame Imp x3, Imp Overseer
  appeared": the name plates that came in those two seconds), kept in the pull, the recording and the pull log;
  hovering the row says what each is known to do. On a boss's card a line says whose it is only when that is not
  the boss.

Not possible, and said so in the tooltip: a spell id for a cast that damages nobody. The id stays hidden after the
fight; the journal has no data for these bosses (no JournalEncounter rows in the datamine). What would name more,
not built: buffs on enemies read as debuffs on the group are (unproven on this client); same-shaped casts told
apart by whether they can be interrupted; the creatures of a fight from the meter's EnemyDamageTaken.

**Its review** (one reviewer, a slim copy, nine minutes): four defects in what the round had added, each kept as a
scenario that fails on the code before. Different instants of one creature within a second and a half were one row
named after the first, the owner's own case on a name plate ("Cleave x2" for a cleave and a stomp), and unnamed
creatures' instants were all one sort; an instant told late joined a row from seconds later; a recorded line with
no look of its own took another cast's name and now its tooltip too, with nothing to say so; a hidden spell was
tested for being there (`or nil`), which the game may refuse. One finding was the rule said wrongly, not done
wrongly (the newest row stands, an ordinary mob's included), and one was wording (a tooltip spoke of an instant's
cast bar). Saved data of five older releases (`fixtures/db-*.lua`, each made by that release's own harness) is
loaded, opened in every view and fought on. 1031 checks.

### 0.8.6 (2026-12-10): who was in the fight, and what it took

What the game shows an addon of a heal is its cast and nothing of its effect: a boss's health is hidden in a fight.
Two things are plain around the fight, and they are kept side by side for the one who writes the tactic.

- **The game's meter, enemy side** (`Meter.Enemies`: `C_DamageMeter`, type EnemyDamageTaken, read after the fight
  with the rest): every creature the group damaged, by name, with what was done to it, its creature id and what the
  game classes it as. A source is a creature when its class is plainly empty (or absent, with a creature id);
  anything else, and any source named as one of the group, is left out. Forty kinds at most; a name already listed
  is always summed.
- **A creature's full health**, read while the game says (`UnitHealthMax` in `Watch.identify`, with `hpOwn`: read of
  your target, your focus or a boss frame) and kept across a name's tokens (`Fight.Mob`, an own read winning over a
  name plate's).
- **Health is only ever the latest fight's own read.** An ordinary mob's `m.hp` and a crew entry's `c.hp` carry when
  they were read (`hpAt`) and are shown only while that is the latest fight; a boss's is `m.lastPull.hp`, and only as
  read of your target or focus before that pull: a name plate's may be another creature of its name, and another
  evening's another difficulty's.
- A boss's card keeps who was in its fight (`m.crew[name] = { took, n, kill, hp, hpAt, cid, class }`, a dozen kinds
  at most). The head says "Boss, 1.24M health"; the Last pull's summary says what the pull did to it; the Tactic
  says who else has been in its fights, for its writer (never posted): "Guard x2, 9000 health each", "Flame Imp
  x3, took 12.0k in all" (how many and how much are one pull's own pair, the pull the group did most to that name
  in); the row of enemies that appeared has "By the game's meter: 3 of them, took 12.0k in all" in its tooltip.
- **A kill says its two measures and concludes nothing** (`Window.KillWords`): "The kill took 1.50M by the game's
  meter. Pyrelord's full health, read out of the fight: 1.24M." The first build of this said "about that much was healed
  back"; its review showed four ways that sentence could be false (a health of another evening or difficulty, a
  namesake's, two creatures told as one source, a last blow's overkill or an absorb). The difference is the
  reader's to weigh.
- Two things due at the same moment on the overlay of what is next: the one with a call first.

By the documents, unproven on the live client: that the meter's enemy list reads plain after a fight as its
damage-taken list does, and that full health reads plain before a pull.

**The second review of 0.8.5** (a second reviewer, on the released code, because the first review's fixes had had
none): six findings, each kept as a scenario that fails on 0.8.5.

- A recorded line with no look of its own was matched to tonight's cast use for use (its first, its second) within
  three seconds: one use not seen tonight, and with two spells cast in turn a few seconds apart every later line took
  its neighbour's name and tooltip, unmarked. It now takes tonight's cast of that entry only where neither can be
  mistaken: the nearest in time, at most three seconds away (d), with no other cast of the entry this pull and no
  other recorded line of it within 2d + 1 seconds. And it is marked all the same (`K.lineNear`: "as cast at this
  moment this session"): a use missed on either evening makes the two different spells, and no rule of times can
  know. Only a line's own cast is shown unmarked.
- An encounter that begins a moment after combat restarts the fight's clock; the overlay kept the earlier fight's
  rows with their old times, out of order, and a row of enemies that the pull itself had let go. `Strip.Restart`:
  the rows go but for a cast still under way and the pull's last three seconds, which are timed anew.
- A moment's row that had been given up came back at the bottom, with its old time, when the note grew (more
  enemies within four seconds). A note has its row once.
- Three texts said what was not so: a likeness pointed to a last pull an ordinary mob does not keep; "seen again, it
  reads as the game shows it" was promised for an instant that does no damage, which is never given a look on a
  card with no pulls; the name-plates line was said of a boss that was seen on its boss frame and simply cast
  nothing. And the Options tick now says what it does: "Ordinary mobs' instants outside boss fights too".

**0.8.6's own review** (ten findings, four that would have put wrong information on screen): the healing sentence
and stale or misattributed health, above; a line of another evening shown unmarked; the name-plates line lost when
the boss was glimpsed as the pull began (it is now by how much of the fight an enemy was in view: fewer than a
third of the once-a-second looks); the meter's cap dropping a known name; a source named as a group member; amounts
at their boundaries ("1000.0k"); whose a number is ("each", "in all"). Each is a scenario, "REVIEW 3". 1088 checks.

**The last pass over those fixes** (a fourth reviewer, five minutes): two more. What was told of a creature's name
out of a fight was kept with no age, so the health of another creature of that name, your target ten minutes ago,
stood in for the one fought now (`Fight.Mob` takes from before a pull only its last three seconds, as the pull
itself does). And a crew entry kept the most damage and the most creatures as two maxima, which put side by side a
fight that never was ("x5, took 12.0k in all"). Known and left: a namesake you target while the boss is seen only on
its boss frame gives the boss the namesake's health. 1090 checks.

### 0.8.7 (2026-12-10): a report to copy and send

Nothing of a fight is uploaded, the owner has never pasted `/ccombat diag`, and everything since 0.6.0 rests on
documents and the mock. So the addon hands over its own evidence in one press: Options has "Copy a report" beside
the version (`/ccombat report` where the window itself is what is broken), a box of text to copy
(`Window.CopyText`, the Tactic's own box made general).

- `Diag.Report`: the last fight's lines as `/ccombat diag` says them; this session's counts (`K.session`, in memory,
  never saved): fights and boss fights, through which token a cast was first told (your target, your focus, a boss
  frame, a name plate), how many came with the spell hidden, the rows the overlay made by kind, health read plain or
  not, the meter's enemy side, the game's tooltip for a hidden spell shown or refused; then the errors. Counts and
  the game's own words: no name of a player.
- These are the lines that say which of 0.8.5's and 0.8.6's unproven reads hold on the live client.
- Its quick review (one reviewer, four minutes, three findings, a scenario: "REVIEW 5"): a channel whose "succeeded"
  came before its start was counted as an instant; of the errors the ten oldest were shown and the newest dropped;
  health was counted once a cast, not once a creature a fight. 1112 checks.
