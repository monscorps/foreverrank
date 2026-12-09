# Cute Combat window: "One list"

Designed for a player who opens the window for the first time after one ordinary fight, then checked against a raid
leader's worst case. Pictures (all drawn 1:1 from the numbers below by `build.py`, rendered by `render.sh`):

| File | State |
| --- | --- |
| `mock.png` | The main view, worst case (9 abilities, 3 never timed, 4 reminders, 3 phases), a reminder being changed |
| `mock2.png` | A mob met once, one ability, nothing set, the damage-meter notice |
| `mock3.png` | The same worst case scrolled down: phases, a phase being changed, "Not on the timeline" |
| `mock4.png` | Last pull |
| `mock5.png` | `mock2` after one click on "Add a call": the call menu |
| `mock6.png` | An ability being changed |
| `mock8.png` | The same with its "For" menu open (roles, members, a rotation) |
| `mock7.png` | Options |

## 1. The idea

1. **A mob has one list.** Abilities and Timeline were two views of the same things; they are one list now. A line is
   something that happens in the fight. Its left side says what the game learned (name, numbers); its right side says
   what you will be told (the call). Your own lines and the phases live in the same list, in the order of the fight.
2. **One thing is set in one place.** The call is one button on the line, the same button wherever that ability shows.
   Everything else about a line is behind the cog at its right end, and opens in the line itself: the line grows, its
   fields are labelled, nothing moves to another view and no panel changes meaning.
3. **Three bands, three scopes.** Above the list: how the whole timeline behaves (warn me, how long before, say it in
   chat). In the list: the lines. Under the list: what adds a line (left) and what sends the list (right).
4. **Words on buttons are the help.** A line with no call says "Add a call". A button that holds a choice shows the
   choice in white with a small arrow; a button that does something is gold. There is no explanatory paragraph anywhere.

Words used in the window: a **call** is the shipped "action" (`act`); a **reminder** is one of your own events
(`plan.events`); **for** is the aim (`aim`); the **timeline** is the list. Swap the nouns freely, the layout does not
depend on them.

## 2. The window

720 x 480, `BasicFrameTemplateWithInset`, title "Cute Combat". Coordinates are from the window's top-left corner.
`N` is 26 while the damage-meter notice shows, else 0: everything from the search box down moves by `N` and the lists
lose `N` px of height.

| Part | x | y | w x h | Widget |
| --- | --- | --- | --- | --- |
| Notice (only while the meter is off) | 10 | 27 | 700 x 24 | frame: "!" icon at x 16, small text at x 36, button "Turn it on" 84 wide at x 622 |
| Search | 14 | 30+N | 116 x 20 | `SearchBoxTemplate` |
| Filter | 134 | 29+N | 62 x 22 | menu button: All / Bosses / Elites / Mine |
| Mob rows | 12 | 58+N, every 34 | 184 x 32 | button rows: name (small, gold), under it kind and count (small, grey); the chosen one tinted. Scroll bar at x 194 only when they do not fit |
| Forget this one | 12 | 446 | 112 x 22 | button, hidden in Options |
| Options | 128 | 446 | 68 x 22 | button, lit while Options shows |
| Mob name | 226 | 30+N | up to 296 | `GameFontNormalLarge` |
| Timeline, Last pull | 532, 610 | 29+N | 74, 76 x 22 | the two views; the current one has its highlight locked |
| Who and where | 226 | 53+N | 460 | one small line: "Boss, Elemental · 6 pulls, 24:10 watched · Emberdeep, The Cinder Hall · Volcanic". Word wrap on, two lines at most; what is below anchors to its bottom |
| Warn me | 222 | 68+N | 24 + label | tick |
| 5 s before | 298 | 69+N | 92 x 22 | menu button: 3, 5, 8, 10 s before |
| Say it in raid chat | 404 | 68+N | 24 + label | tick; only for those who lead or assist the group they are in ("party chat" in a party) |
| The list | 226 | 96+N to 440 | 460 x (344-N) | `UIPanelScrollFrameTemplate`, its bar at x 692, hidden when all fits |
| Add a reminder, Add a phase | 226, 342 | 446 | 112, 92 x 22 | buttons; not on a received timeline |
| Send status | 440-584 | 451 | right-aligned | small grey text, 26 characters at most |
| Send to raid | 590 | 446 | 96 x 22 | button; only for those who may send ("Send to party" in a party) |

Mob row second line: "Boss, 6 pulls, your timeline", "Elite, 14 fights", "22 fights", "Timeline from Orren" (creature
type and level moved to the header line: they did not fit 184 px beside the count).

## 3. The Timeline view (the main and default view)

### 3.1 Sections, top to bottom
1. From the pull: no heading. Lines in time order.
2. One section per phase, under its phase line.
3. "Not on the timeline" (small gold heading, only when it has lines): melee, damage with no cast, and abilities you
   took off.

An ability has **one line of its own**, in the first stretch of the fight it was seen in (`a.first` puts it in "from
the pull", else the first phase that has `a.ph[id]`). Where a later phase has its own rhythm for it, that phase shows a
grey **echo line** (read only). A reminder sits in the stretch it is counted from. Inside a section: by time, then by
name; lines with no time last.

The **time column** exists when any line of this mob has a time (a known first use, or a reminder). For a mob nothing
is timed for yet (`mock2.png`) the rows start at the icon: x 0 instead of x 43.

### 3.2 A line at rest: 460 px

**An ability** (two rows of text, 36 px)

| Piece | x | Width | Notes |
| --- | --- | --- | --- |
| Time | 0 | 40 | right-aligned, normal size: "1:02", in a phase "+0:12" |
| gap | 40 | 3 | |
| Icon | 43 | 24 | 24 x 24 at y 6 |
| gap | 67 | 5 | |
| Name | 72 | 230 | normal size, white. 34 characters; a longer one (your own name for it) wraps to a second line (+14 px), never cut |
| gap | 302 | 6 | |
| Call | 308 | 132 | menu button, 22 high at y 0. Its call in white, or "Add a call" in gold |
| gap | 440 | 4 | |
| Cog | 444 | 16 | 16 x 16 at y 3: this line's settings |
| **Sum** | | **460** | 40+3+24+5+230+6+132+4+16 |

With no time column: icon 0-24, gap 5, name 29-302 (273), then the same: 24+5+273+6+132+4+16 = 460.

Under the name, from x 72 to 460 (388 px, 69 small characters):
- **for whom**, only when it is not everyone: small, teal, "for Tanks", "for Brann > Orren > Tove" (+14 px). Three
  12-letter names need 258 px.
- **the facts**: small, grey. Word wrap on, two lines at most (+12 px for the second); never cut.

Height: 36, +14 with a "for" line, +12 for a second facts line, +14 for a wrapped name.

**A reminder** (one row of text, 24 px): the same columns, with an 18 x 18 note icon (`INV_Misc_Note_01`) at x 46,
y 2. Its name is pink; how often it comes ("once", "every 60 s") follows the name on the same line, small and grey,
when the two fit in the 230 px together, and goes under the name when they do not (+13 px). A name longer than
230 px wraps (+14 px). A "for" line as above (+14 px).

A faint 1 px line under each row. Rows with one row of text (reminders, echo lines, Last pull lines) carry 18 px
icons; abilities carry 24 px ones.

**The facts, in this order**, joined by " · ": your note (white) · the game's name if you renamed it · in a fight
against several named creatures, the one that casts it (`a.src`) · damage and school in the school's colour
("3100-3400 Fire") · "AoE (25 hit)" or "single target" · the rhythm ("every 19 s",
"every 17-21 s", "no steady timer (8-30 s)", "seen once", "seen 3 times") · how it is cast ("3 s cast", "4 s channel",
"instant") · "not interruptible" or "interrupted 2x" · "deadly" (red) · "avoidable". The first use is the time column;
when it is a range the facts add "first at 1:00-1:05". An ability the game could not name is called "Unnamed 2 s cast"
and its facts skip the cast length.

**Clicks on a line at rest**
- Call button: the call menu (4.1). A choice applies at once. (The first change to a timeline turns "Warn me" on, as
  now: `P.Touch`.)
- Cog, or anywhere else on the row: the line opens, "being changed" (3.4). One line is open at a time.
- Hovering an ability shows the spell's own tooltip, as now. Nothing is only in a tooltip.

### 3.3 The other lines

**Phase line** (28 px; a thin gold rule above it): name (normal, gold) then " · begins when Cinder Shell is cast" (small,
grey) from x 0 to 436; cog at x 444. If both together are wider than 436 px the "begins" part drops to a second line.
The words: "begins at 6:00", "begins when X is cast", "begins when enemies appear", "begins when the boss frames
change", "begins by hand: your key, or /ccombat phase".

**Echo line** (20 px, no controls): time 0-40 (grey) · icon 18 x 18 at x 46 · from x 72 the name (grey) and " · every
12 s" (small) · the ability's call as small grey words, right-aligned in 308-440. Click: scrolls to that ability's own
line and opens it.

**A line under "Not on the timeline"** (36 px or more): icon, name (grey-white), facts as above; in the call's place
either small grey words "no cast to time" (melee, damage with no cast) or a button "Put it back" (132 wide; an ability
you took off); cog at x 444.

### 3.4 A line being changed (the line itself, grown; pink tint and border)

Menus and ticks apply at once. A box applies on Enter, on Tab, and when the line closes. The line closes on Done, on
Enter, on Esc, on its cog, when another line opens, and when another mob or view is chosen. A value the engine refuses
keeps the line open and adds one small red line under the fields with the engine's own words ("A time like 1:20 or
80.").

**Reminder, 76 px** (`mock.png`)

| Line | Contents (x) |
| --- | --- |
| 1, y 0 | time · icon · the name as an edit box where the name stood (68-302) · call button (308) · cog, lit |
| 2, y 27 | "At" (72) box 46 wide (88) · "then every" (142) box 40 wide (202) "s" (246) · "counted from" (266) menu button 122 wide (338): The pull, or a phase |
| 3, y 51 | "For" (72) menu button (94, as wide as its words, 110 to 234) · Remove (336, 60 wide) · Done (400, 60 wide) |

An empty "then every" is once. A new reminder is the same row with Cancel and Add in place of Remove and Done, the
cursor in the name box; it is added when Add or Enter finds a name and a time, and is nothing until then.

**Ability, 126 px** (`mock6.png`; +12 for a second facts line)

| Line | Contents (x) |
| --- | --- |
| 1, y 0 | as at rest; cog lit |
| 2, y 27 | "For" (72) menu button (94, as wide as its words, 110 to 320) |
| 3, y 54 | the facts, as at rest |
| 4, y 72 | "My name" (72) box 142 wide (126) · "Icon" (280) box to 460, its grey hint "spell id or item 123". For an ability the game could not name the label is "Spell id": it takes that spell's name, icon and tooltip (`L.Tie`) |
| 5, y 96 | "Note" (72) box 170 wide (100) · Off the timeline (278, 118 wide) · Done (400, 60 wide) |

For melee and damage with no cast: lines 1, 3, 4, 5 only, and no "Off the timeline" (they are never on it).

**Phase, 52 px** (`mock3.png`)

| Line | Contents (x) |
| --- | --- |
| 1, y 5 | name box 150 wide (0) · "begins" (158) menu button 216 wide (196) · cog, lit (444) |
| 2, y 28 | what the choice needs: "ability" (0) menu button 210 wide (46), or "at" (0) box 46 wide (18), or nothing · Remove (336) · Done (400) |

Remove asks first only when the phase holds reminders ("Remove Phase 2? Its 2 reminders go with it."). A new phase is
the same row with Cancel and Add, its name box filled with "Phase 2" (the next number) and selected.

### 3.5 Under the list
- **Add a reminder**: a new reminder row opens at the top of the list (the list scrolls there). After Add it takes its
  place by time and the list scrolls to it.
- **Add a phase**: a new phase row opens at the end of the timeline, above "Not on the timeline" (the list scrolls
  there). After Add the last pull is learned again stretch by stretch (`W.Relearn`), so lines may move under it.
- **Send to raid**: sends now (`K.Share.Send`). The small text left of it is its state, one of: "Not sent yet",
  "Changed since version 4", "Version 4 is on its way", "Version 4 is waiting", "Version 4 went out", "Version 4 was
  refused"; and while timelines go by themselves: "Goes out by itself" before the first, "Version 4 went by itself"
  after. Whether it goes by itself is one tick in Options (it was in both places); these words keep it in sight.
- What Send answers when it cannot send shows in that place, in red, for 8 seconds.
- In a raid without lead or assist there is no Send button; the text reads "Only leaders and assistants send it."
  Alone: nothing on the right.

## 4. Menus (the game's context menu; a choice applies at once)

1. **Call** (on a line's call button): title "What to do when it comes"; radio "No call"; radios Move, Group up,
   Spread, Dispel, Stop casting, Turn away, Taunt, Damage reduction, Potion, Interrupt, Heal, Adds.
2. **For** (`mock8.png`): title "Who it is for"; radios Everyone, Tanks, Healers, Damage dealers; divider; title
   "Members: one, or several in turn"; one tick line per member of the group, by name (and anyone already chosen who
   is not here now). One tick is that member; several are a rotation in the order ticked, each ticked line ending with
   its turn ("1st", "2nd", "3rd"). A radio clears the ticks, a tick clears the radio. The menu stays open while
   ticking (`MenuResponse.Refresh`); give it a scroll height for a 40-member raid. This replaces the two member lists
   of today (one of radios, one of ticks) with one.
3. **5 s before**: radios 3, 5, 8, 10 s before.
4. **Filter**: radios All, Bosses, Elites and bosses, With my timeline. The button shows All, Bosses, Elites, Mine.
5. **Counted from** (reminder): radios The pull, then each phase.
6. **Begins** (phase): radios At a time, When an ability is first cast, When enemies appear, When the boss frames
   change, By hand (a key). **Ability** (phase): a radio per ability that can be timed.

## 5. The Last pull view (`mock4.png`)

Same header. In place of the "Warn me" line, one small line at y 72+N: "Wipe after 4:12 · 9 deaths · with what 6
others saw" ("Kill", "Fight"). List from y 92+N to 440. Bottom bar: small grey text "Mark a moment in a fight:
/ccombat mark, or its key." and no buttons. Rows are 22 px (36 with a second small line):

| Piece | x | Width |
| --- | --- | --- |
| Time | 0 | 40 |
| Icon 18 x 18 | 46 | 18 |
| Words | 72 | 248 (wraps to a second line when longer) |
| Button | 328 | 132 |
| **Sum** | | 40+6+18+8+248+8+132 = **460** |

| Line | Words | Right side |
| --- | --- | --- |
| A cast, the first time that ability shows | name, white ("x12" after it when several cast at once) | that ability's call button: the same button, the same menu, the same setting as on the timeline |
| The same ability again | name, grey | its call as small grey words |
| Your mark | "Your mark: Pre-pot", pink | Make a reminder |
| Enemies appeared, boss frames changed | teal | Make a reminder |
| Raid-wide damage with no cast | "Fire damage, no cast seen", teal; second line small: "hit 14 of you for ~1200, 3 times over 6 s" | Make a reminder |
| A phase began (26 px) | "Phase 2 began", gold, a rule above | |
| A death | "Tove died · 3400 Fire", red | |

**Make a reminder** switches to Timeline and opens a new reminder row with the time and a name already in it ("Adds",
"Boss change", "Fire damage", or the mark's name); Enter adds it.

## 6. Options (`mock7.png`)

The Options button swaps the right side for one page that does not scroll: "Options" (large), the version under it,
then two columns of 220 px (x 226 and x 466), six groups, six lines at most in a group. Choosing a mob leaves it.
A choice of two became a tick.

| Group | Lines |
| --- | --- |
| The overlay in a fight | Show it [Always / In dungeons and raids / Boss fights only / Never] · Cast rows [3 / 5 / 8] · tick "Only my target, focus, bosses and elites" · tick "Instant casts too" · tick "What comes next (mobs met before)" · buttons "Move the overlay" ("Lock the overlay" while it moves) and "Show a sample" |
| Warnings | tick "A sound with a warning" · My role [What the game says / Tank / Healer / Damage dealer] |
| Everything else | tick "A chat line after a fight that taught something" · tick "Minimap button" |
| My group | tick "Take timelines my group sends me" · tick "Follow my leader's over my own" · tick "Send my timelines by themselves" · tick "Send what my game saw of a boss pull to my raid's leaders" |
| Saying it in chat (leader and assistants) | Say [Lines with a call, phases / My reminders and phases / Everything] · Gap [No gap / 3 s / 5 s / 10 s between lines] · tick "In a raid, as a raid warning" |
| Forgetting | button "Forget 3 received timelines" (hidden at 0) · button "Forget everything learned" (asks) |

## 7. The other states

- **The game's damage meter is off** (function 16): the notice line across the window, under the title, for as long as
  it is off: "The game's damage meter is off: spells stay unnamed and mobs that only melee are not told apart." and
  the button "Turn it on". It is the only thing that can sit there. 578 px of room for 538 px of text.
- **Your leader's timeline runs instead of yours** (function 10): one small pink line under the who-and-where line,
  "Orren's timeline runs for this. Yours runs again once you change it."; what is below moves down 14 px. The list
  stays yours and stays changeable.
- **A received timeline for a boss not met** (function 11): in the mob list as "Timeline from Orren". Chosen: the
  header line reads "A timeline from Orren, version 2 · you have not fought this yet"; only the Timeline view; the
  same rows without call buttons and cogs (the call is gold words in the button's place, the rhythm is the small
  line); "Warn me" and "5 s before" stay yours; the bottom bar has no buttons, only "It runs on your screen from the
  pull." "Forget this one" forgets it.
- **Nothing learned yet**: the right side is one grey line, "Nothing here yet. Fight a mob or a boss: it shows here
  after the fight."
- **Forget this one**: the confirm popup of today, for the mob chosen in the list.

## 8. Where each function lives

Clicks are counted from the open window with the mob already chosen (the newest is, on opening).

| # | Function | Where | Clicks |
| --- | --- | --- | --- |
| 1 | An ability's facts | The small line under its name; all of them, wrapped | 0 |
| 2 | On or off the timeline | Off: cog, "Off the timeline". On again: "Put it back" on its line under "Not on the timeline" | 2 / 1 |
| 3 | An ability's call | The button on its line (also on its first line in Last pull) | 2 |
| 4 | Whom a line is for | Cog, "For" menu. Shown at rest as the teal "for ..." line | 3; a rotation 2 + one per member |
| 5 | Own name, icon, note, spell id | Cog: three labelled boxes | 1, then typing |
| 6 | Reminders (own moments) | Add: "Add a reminder". Change: its cog. Remove: cog, Remove | 1 + typing / 1 / 2 |
| 7 | Phases | Add: "Add a phase". Change: its cog. Remove: cog, Remove. Rhythm inside a phase: the ability's line there, or its grey echo line | 1 + typing (+2 for how, +2 for which ability) / 1 / 2 |
| 8 | Warn me, say it in chat, seconds before | The line above the list | 1 / 1 / 2 |
| 9 | Send, its state, by itself | "Send to raid" and the words beside it. By itself: Options, My group | 1 / 0 / 2 |
| 10 | The leader's timeline runs | A line under the mob's header | 0 |
| 11 | A received timeline, not met | In the mob list; read only | 1 |
| 12 | Last pull | "Last pull". A call from a line: its button. A reminder from a line: "Make a reminder" | 1 / +2 / +1 |
| 13 | Forget this mob | "Forget this one" under the mob list, then Yes | 2 |
| 14 | Mobs, search, filters | Left column. Filter: one menu button | 0 / typing / 2 |
| 15 | Options | "Options" under the mob list | 1 |
| 16 | Damage meter notice | Under the title, only while it is off. "Turn it on" | 0 / 1 |

Controls on screen at rest, list rows aside: 12 for a raid leader (search, filter, Forget this one, Options,
Timeline, Last pull, Warn me, 5 s before, Say it in raid chat, Add a reminder, Add a phase, Send to raid), 10 for a
player alone. Shipped: 17.

## 9. Removed or merged, and why

| Was | Now | Why |
| --- | --- | --- |
| Abilities view and Timeline view | One list | They showed the same abilities twice; every confusion started there |
| The editor panel under the list, three modes | Each line grows in place, with its own labelled fields | Its meaning hung on a hidden mode, and "Edit" jumped views |
| Action set in three places (card, editor, last pull) | One call button, shown wherever the ability has a line | One thing, one place |
| Per line: tick, Action, Edit, or Edit and Remove | Per line: the call button and a cog | Half the red buttons; removal sits with the rest of the line's settings |
| The tick "on the timeline"; "Remove" on an ability's line | "Off the timeline" in the open line; "Put it back" under "Not on the timeline" | "Remove" on an ability read as delete; now the taken-off ones have a visible home |
| "By itself" tick beside Send | Options, My group; the words beside Send say when it goes by itself | It was the same setting in two places |
| The note line (five meanings) | Short words beside Send; the leader's-timeline line under the header | Each state where it belongs |
| Four filter buttons | One menu button that shows the filter | Four buttons before any content, for a list that starts with one mob |
| Two member lists in the "for whom" menu | One list of ticks: one ticked is that member, several are a rotation | Half the menu, one rule |
| "Forget this one" and "Options" in the row of views | Under the mob list | One acts on the list's choice, one is not about a mob at all |
| Two header lines (who; where) | One line, wrapping when long | 14 px for the list |
| "From the pull" heading | Gone | The first lines need no title; phases have theirs |
| "Whose casts", "In a raid, as" menus of two | Ticks | A tick shows both states at once |
| "Tell my group's chat" shown to a player alone | Hidden until you lead or assist a group; its value is kept | It means nothing alone, and it is the first thing a new player would ask about |
| The Abilities view's headings per creature (a council) | The caster's name leads that ability's facts | The list is in the fight's order, not grouped by caster |
| New: changing a phase after it is made | Its cog | Today a phase can only be removed and made again. Needs `P.UpdatePhase(m, id, fields)` |

## 10. The three weakest points

1. **The worst case is long.** With the facts beside the call an ability takes two rows of text: the worst case is
   about 770 px of list in a 344 px view, a little over two screens of scrolling for a leader between pulls. There is
   no compact mode; the shipped Timeline showed more lines at once (without the facts).
2. **"For whom" is one layer down, behind a 16 px cog.** A role costs 3 clicks and a leader has to guess that the cog
   (or the row) opens. The teal "for ..." line shows the state but does not look like a way in. A rotation of three
   long names does not fit the reminder's "For" button (234 px): it shows "Thistlewhisk +2 in turn" there; the full
   order is in the menu's turns and in the line at rest.
3. **An ability that comes in several phases shows twice**: its own line where it was first seen, a grey echo line in
   later phases. Only one of them changes anything, and making a phase can move lines to another section. An ability
   taken off the timeline goes to the bottom of a long list, out of sight until scrolled to.

Smaller: "Make a reminder" in Last pull jumps to the Timeline view (the new line has to be made where it will live);
a reminder name over about 35 characters scrolls inside its box while being changed (at rest it wraps); "goes by
itself" is two clicks away in Options.

## 11. Notes for the build

- The engine calls stay: `P.SetAbility(m, a, "act" | "aim" | "off" | "label" | "icon" | "note", v)`, `P.AddEvent`,
  `P.UpdateEvent`, `P.RemoveEvent`, `P.AddPhase`, `P.RemovePhase`, `L.Tie`, `W.Relearn`, `K.Share.Send`. New:
  `P.UpdatePhase`; a way to turn the game's damage meter on for the notice's button.
- One pooled row frame per kind (line, echo, phase, heading, log line). Row height comes from the wrapped strings
  (`GetStringHeight`) plus the fixed parts above; rows are laid out top-down each refresh.
- A value button is `UIPanelButtonTemplate` with `GameFontHighlight` text, left-aligned, and a small arrow texture at
  its right; "Add a call" uses `GameFontNormal`. The cog is a 16 px button with the game's gear texture.
- `build.py` checks every text in the pictures against the game's metrics (6.6 px and 5.6 px a character), wraps
  where the game would wrap and reports what does not fit. Nothing is reported now.
