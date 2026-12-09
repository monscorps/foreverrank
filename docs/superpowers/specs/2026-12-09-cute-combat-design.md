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
