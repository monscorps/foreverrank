# Cute Combat window: the "leader" design

Lens: the raid leader in the four minutes after a wipe. Every decision below was made by counting clicks from
"the window is open on the boss we just fought" to "the raid has the calls".

## The idea

**One list is the whole job.** Every line of the fight sits in it once, in fight order, in the same five columns:
On, At, What, Call, For. A line the boss taught (an ability) and a line you add (a moment) are the same row.
Everything is set where it stands: a tick, two menu buttons, and a click on the line itself for the rest.
There is no Abilities view, no editor panel, and nothing jumps to another view.

- **Timeline** (the main view): that list. Phases are headers inside it.
- **Last pull**: the same columns, in the order things happened. One button turns what was seen into a moment.
- **Options**: five groups behind one button under the mob list.
- **The whole timeline** (warn me, raid chat, how early, send, where sending stands) is one footer line.

Pictures (all drawn 1:1, 720 x 480, text tracked to the game's widths: 6.6 px a character normal, 5.6 px small):

| File | Shows |
| --- | --- |
| `mock.png` | Timeline, worst case (9 + 3 abilities, 4 moments, 3 phases), the "Adds" moment being changed |
| `mock2.png` | A new player's first mob: one unnamed ability, nothing set, the damage-meter notice |
| `mock3.png` | Last pull, a cast's line opened, three lines that can become moments |
| `mock4.png` | Add a moment was pressed: the new line, born at the top |
| `mock5.png` | The same list's lower end: a phase being changed, "Goes on", abilities with no cast to time |
| `mock6.png` | Options |
| `mock7.png` | A timeline received for a boss not met yet (read only) |
| `menus.png` | The three menus: Call, For (a raid of twenty), how a phase begins |

`gen.py` draws them, `render.sh` renders them and reports cut text, overlaps and missing icons (all clean).

## The window, region by region

Pixels from the frame's top-left corner. `Y0` is 28; while the damage-meter notice shows, `Y0` is 58 and both lists
are 30 px shorter (anchor everything below the title to the notice's bottom when it is shown).

| Region | Where | Holds |
| --- | --- | --- |
| Title bar | 0..22 | "Cute Combat", close button (BasicFrameTemplateWithInset) |
| Notice strip | x 8..712, y 26..52 | Only while `Meter.State().on == false`: a yellow alert icon, the one line "The game's damage meter is off: spells stay unnamed and mobs that only melee are not told apart." (small, 96 characters = 538 px in 560), button "Turn it on" 86 px (calls `Meter.TurnOn`) |
| Search | 14, Y0+1, 120 x 20 | SearchBoxTemplate |
| Filter | 138, Y0, 60 x 22 | Menu button showing the filter in force: All, Bosses, Elites, Mine (radio lines) |
| Mob list | 12, Y0+28, 188 wide, down to y 434 | Rows 34 px: name (small, gold), one small grey line ("Boss · 6 pulls · your timeline", "Timeline from Orren"). Newest first, the newest chosen on opening |
| Options | 12, 446, 84 x 22 | Lit while the options are shown |
| Name | 226, Y0, 370 wide | GameFontNormalLarge |
| Forget this one | 610, Y0, 96 x 22 | Small font. Confirm popup as today |
| Facts line | 226, Y0+23, 480 wide | Small: "Boss, Elemental · Emberdeep, The Cinder Hall · Volcanic · 6 pulls, 24:10 watched" |
| Whose-timeline line | 226, Y0+37, 480 wide | Small, teal, only when a leader's timeline runs instead of yours: "Orren's timeline runs for this boss. Yours runs again once you change it." Everything below moves down 14 px while it shows |
| View buttons | y Y0+40 | Timeline 226 (80 wide), Last pull 310 (84 wide); the one in use is lit (LockHighlight). Right: Add a moment 500 (104 wide), Add a phase 608 (98 wide). In Last pull the two Add buttons give way to one right-aligned small line: "Wipe after 1:26 · 14 deaths · 2 marks · seen by 4 of you" |
| Column words | y Y0+68, hairline at Y0+82 | Small, grey: On 227, At (right-aligned, ends 282), What 309, Call 502, For 604 |
| List | 226, Y0+84, 460 wide, down to y 434 (322 px) | UIPanelScrollFrameTemplate, bar at x 691..705 |
| Footer | hairline y 437, controls y 446..468 | See "The footer" |

## The row (adds up to 460)

| Column | x | Width | Holds |
| --- | --- | --- | --- |
| On | 0 | 18 | Tick box (CheckButton 20 x 20 at x -1) |
| At | 18 | 38 | Time, right-aligned, normal font: "0:18", "+0:12" inside a phase, "–" when not timed yet |
| gap | 56 | 3 | |
| Icon | 59 | 20 | 20 x 20 |
| gap | 79 | 4 | |
| What | 83 | 185 | Name, normal font, one line (27 characters) |
| gap | 268 | 4 | |
| Call | 272 | 100 | Menu button, small font: "No call", "Move" ... "Damage reduction" |
| gap | 372 | 2 | |
| For | 374 | 86 | Menu button, small font: "Everyone", "Tanks", "Damage dealers", a member's name, "3 in turn" |
| | 460 | | 18 + 38 + 3 + 20 + 4 + 185 + 4 + 100 + 2 + 86 = 460 |

Under the first line, from x 59 to 460 (401 px = 71 small characters), small font:

1. always: the facts, flags first: `deadly` (red), `avoidable` (teal), damage, how often, AoE or single target, school
   (in the school's colour), cast length, interruptible or not. One line, cut with "..." only past 401 px
2. only for a rotation: `In turn: Thistlewhack > Orren > Tovelind` (teal). Three names of 12 characters fit
3. only when there is one: your note (white)

Row kinds and heights:

| Kind | Height | Differences |
| --- | --- | --- |
| Ability | 38 (+13 rotation, +13 note) | Name white. Off (unticked): the whole row at 42 % alpha, tick stays live |
| Moment of your own | 38 (+13 if its name takes two lines) | Name pink, pocket-watch icon, the name wraps inside its 185 px (40 characters = two lines). Under it "once" or "every 60 s" |
| Section header | 22 first, 28 after | "From the pull" (shown only once a phase exists), then per phase: name (gold) + how it begins (small grey), then "No cast to time" |
| Goes on | 5 + 13 a line | Under a phase's rows, small grey, wrapped: "Goes on: Flame Wave every 19 s · Ember Rain every 20 s" = abilities first seen earlier that keep coming here, with their rhythm in this phase |
| No cast to time | 38 | Melee and damage with no cast: icon, name, facts. No tick, no time, no buttons |
| Moment open, or being made | 56 | Below |
| Ability open | 24 + 13 a facts line + 54 | Below |
| Phase open | 36 | Below |

Button looks, so the list can be read at a glance: a Call or For that is set is lit (LockHighlight, white text);
"No call" and "Everyone" are the same button at 60 % alpha with the normal gold text. What will be called stands out.

An ability's row sits under the first phase it was seen in ("From the pull" if before any), its time counted from that
phase's start. A name the game could not give ("2 s cast", "Damage with no cast") is drawn in the soft colour.
A fight against several named creatures puts the creature's name first in the facts line.

## What each click does

| Click | Does |
| --- | --- |
| A line's tick | On or off the timeline, at once (`P.SetAbility(m, a, "off", ...)`; a moment: see "What the engine needs") |
| A line's Call button | The game's menu, 13 radio lines (No call + the 12). The pick is kept at once |
| A line's For button | Menu: radio lines Everyone, Tanks, Healers, Damage dealers; divider; title "One member, or several in turn"; one tick line a member, by name. One tick = that member (`p:Name`), more = in turn in the order ticked (`r:a,b,c`). The menu stays open while ticking; the line's "In turn:" text follows |
| Anywhere else on a line | Opens it in place (one open at a time); again, or another line: closes it |
| Add a moment | A new line at the top of the list (list scrolled to the top), open, the time box focused. Tab: time, name, every. Enter or Add makes it and sorts it into place; Escape or Cancel drops it |
| Add a phase | Menu "The phase begins": at a time / when enemies appear / when the boss frames change / by hand; then "when this is first cast": one line per ability. The pick makes the phase at once, named "Phase 2", "Phase 3"...; its header appears open, the name selected (for "at a time": the time box focused, and it is made on Enter) |
| A phase's header | Opens it: name box, a button that reads how it begins (the same menu, as radio lines), a time box beside it when it begins at a time, Remove (asks only if it holds moments: "Remove Phase 2? Its 2 moments go with it.") |
| Last pull: a cast's line | That ability's own row opens there, with the same tick, Call, For, facts and boxes |
| Last pull: Add as a moment | A moment exists at that line's time, named from the line ("Adds", "Boss change", "Fire damage", the mark's name); the line becomes that moment's row, open, name selected. An unnamed mark asks for the name first (Cancel / Add) |
| Send to raid | `Share.Send`; the words left of it say where it stands |
| Forget this one | The confirm popup, then gone |
| Options | The right side becomes the options; Options again, or any mob: back |

Typing: a box keeps its text on Enter (the row closes) and when the click goes elsewhere; Escape puts the old text
back. A text that will not do ("A time like 1:20 or 80.") shows as one red small line under the row's boxes and the
box keeps the focus. Ticks and menus are kept at once; nothing has Save.

### An open moment (56 px; `mock.png`, and being made in `mock4.png`)

Line 1: tick 1 | time box 18 (39 wide) | icon 59 | name box 82 (187 wide) | Call 272 | For 374.
Line 2 (y 29): "then every" 59 | box 119 (36 wide) | "s" 159 | "from" 181 | menu button 209 (140 wide: "The pull" or a
phase's name; hidden while there is no phase) | Remove 396 (64 wide). While it is being made: Cancel 353 (54 wide) and
Add 409 (51 wide) in place of Remove. An empty "then every" is once.

### An open ability (`mock3.png`)

Line 1 as at rest. Then every fact, wrapped over as many small lines as it needs (first-use window and times seen
included), the rotation's line, and two lines of boxes: "Rename" 59, box 108 (164 wide, the game's name as grey
instructions) | "Icon" 284, box 314 (146 wide, instructions "a spell id, or item 123"); "Note" 59, box 108
(352 wide). For an ability the game could not name the second box is labelled "Spell id" and ties it to that spell
(`L.Tie`), as today.

### An open phase (36 px; `mock5.png`)

Name box 5 (117 wide) | button 126 (262 wide; 206 wide plus a time box at 336, 48 wide, when it begins at a time) that
reads "begins when Cinder Shell is first cast" | Remove 396 (64 wide).

## The footer: the whole timeline in one line

`Warn [x] me  [x] raid chat  [5 s before]            Changed since version 4  [Send to raid]`

| Piece | x | Notes |
| --- | --- | --- |
| "Warn" | 226 | Small |
| Tick "me" | 256, label 276 | `plan.warn`. Unticked until the first change, as today |
| Tick "raid chat" | 298, label 318 (58 wide) | `plan.chat`. "party chat" in a party, "group chat" alone. Hidden in a raid you do not lead |
| Lead button | 380 (70 wide) | Shows "5 s before"; menu 3 / 5 / 8 / 10 s |
| State words | right-aligned, 456..594 (138 px, 24 small characters) | "Not sent yet", "Version 4 went out", "Changed since version 4" (gold), "Version 5 is waiting", "Version 5 was refused" (red), "By itself: version 4" when sending by itself is on |
| Send to raid | 602 (104 wide) | "Send to party" in a party. Hidden when you cannot send; then the words take its room: "Sending is for the raid's leader and assistants.", or "From Orren, version 3" on a received timeline |

## The Last pull (`mock3.png`)

Same columns, same widths. Lines are 24 px (37 with a small second line):

| Line | Looks | At the right |
| --- | --- | --- |
| A cast | time, icon, name ("x3" when several at once); an ability that is off is dimmed | Its call and for whom as small words in the Call and For columns (blank when none). Click: its row opens |
| Your mark | pink diamond, "Your mark: stack" (pink) | Add as a moment (112 wide at 348) |
| Enemies appeared / boss frames changed | teal | Add as a moment |
| Raid-wide damage with no cast | teal, "Fire hit 14 of you for ~3200", small grey "3 times over 6 s, no cast seen" | Add as a moment |
| A phase began | gold | |
| A death | skull, red: "Tovelind died (14.2k Shadow)" | |
| A line already made a moment | that moment's row; its small line ends with what was seen ("every 60 s · 4 enemies appeared") | tick, Call, For |

With no pull kept: one grey line, "No pull kept yet. After the next fight with it, what happened shows here in order."
With no mark in the pull, one grey line ends the list: "Mark a moment in a fight with /ccombat mark or its key."

## Options (`mock6.png`)

Title "Options", small line with the version, then five group lines of 28 px (the game's plus/minus box, the group's
name in gold at x 26, and at x 112 one small line, 65 characters at most, that says where every setting in it stands). One group open at a time;
the largest is 162 px, so nothing scrolls. Inside: label at 26, its menu button at 180; ticks at 26.

| Group | Closed, it reads | Open, it holds |
| --- | --- | --- |
| The overlay | Dungeons and raids · 5 casts · instants · what comes next · locked | Show it (menu, 4) · Whose casts (menu, 2) · Casts at once (3/5/8) · tick Instant casts too · tick What comes next, for a mob met before · buttons Move the overlay / Lock the overlay, Show a sample |
| Raid chat | Lines with a call, and phases · as a raid warning · 3 s apart | What is said (menu, 3) · In a raid, as (raid chat / raid warning) · Between two lines (0/3/5/10 s) |
| You | Role from the game · sound · a line after a fight · minimap button | My role (menu, 4) · tick A sound with a warning · tick A chat line after a fight · tick Minimap button |
| Sharing | Takes and follows timelines · shares what I saw · sends by hand | tick Take timelines my group sends me · tick Follow my leader's over my own · tick Send my timelines by themselves · tick Send what my game saw of a boss pull to my raid's leaders |
| Forgetting | 41 mobs and bosses learned · 3 timelines received | buttons Forget 3 received timelines, Forget everything learned (confirm) |

## Other states

- **A received timeline, boss not met** (`mock7.png`): the facts line reads, in teal, "Orren's timeline, version 3.
  You have not fought this yet: it warns you from the pull." No view buttons (the list starts 26 px higher), no ticks,
  Call and For as words, footer: Warn me, how early, "From Orren, version 3". Forget this one stays.
- **Untouched timeline** (`mock2.png`): one grey line ends the list: "Pick a call or add a moment: it warns you from
  the next pull." It goes with the first change.
- **Nothing learned yet**: the right side holds only "Nothing here yet. Fight a mob or a boss: it appears here after
  the fight."

## Where each of the 16 functions lives

Clicks are counted from the window open on that mob (as it is after a fight). "+ typing" means keys, no more clicks.

| # | Function | Where | Clicks |
| --- | --- | --- | --- |
| 1 | An ability's facts | Its line's second line; first-use time in the At column; the full list (first-use window, times seen, anything cut) when the line is open | 0 (1 for the full list) |
| 2 | On or off the timeline | The line's tick | 1 |
| 3 | Its call | The line's Call button, then the menu line | 2 |
| 4 | Whom it is for | The line's For button, then the menu: everyone, a role or one member | 2; a rotation of three: 4 |
| 5 | Own name, own icon, note, spell id | Click the line: Rename, Icon (or Spell id), Note boxes | 1 + typing |
| 6 | Moments: add, change, remove | Add a moment: the line is born with boxes. Change: click the line. Remove: click the line, Remove | add 1 + typing; change 1 + typing; remove 2 |
| 7 | Phases: add, how it begins, remove; rhythm inside a phase | Add a phase and its menu. Its header opens for name, how, Remove. Rhythm: the row under its phase, and "Goes on" lines | add 2; change how 3; remove 2 (3 with the confirm) |
| 8 | Warn me, group chat, seconds before | Footer: two ticks, one menu button | 1, 1, 2 |
| 9 | Send, its state, by itself | Footer: Send to raid; the words left of it; "by itself" is in Options > Sharing and shows in those words | send 1 (0 when by itself); state 0; by itself 3 |
| 10 | The leader's timeline runs instead of yours | One teal line under the facts line | 0 |
| 11 | Received timeline, boss not met | The same list, read only, chosen in the mob list | 1 |
| 12 | Last pull; call from a line; mark to moment | Last pull button; click a cast's line, then its Call; Add as a moment on a mark, adds, boss change or raid damage | view 1; call 4; moment 2 |
| 13 | Forget this mob | Forget this one, beside its name; confirm | 2 |
| 14 | Mob list, search, filters | Left side: search box, one filter menu button | 0 + typing; filter 2 |
| 15 | Options, all of them | Options, a group, the control | 3 |
| 16 | Damage-meter notice | Strip under the title, Turn it on | 1 |

The leader's four, in the same count:

- Give an ability a call: **2** (Call button, menu line).
- "Adds at 1:00, every 60 s": **1** click (Add a moment), then `1:00` Tab `Adds` Tab `60` Enter. From the Last pull
  line "4 enemies appeared": **2** clicks (Last pull, Add as a moment), then Tab `60` Enter.
- Add a phase: **2** (Add a phase, how it begins). It names itself.
- Send to the raid: **1**; 0 when "Send my timelines by themselves" is on.

Controls on screen at rest, list rows aside: 12 (search, filter, Options, Forget this one, Timeline, Last pull,
Add a moment, Add a phase, two ticks, lead button, Send to raid). Today: 17, plus up to 8 in the editor.

## Removed or merged, and why

| Was | Now | Why |
| --- | --- | --- |
| Abilities view and Timeline view | One list | The same ability stood in two lists with different buttons; that is where "what sets what" got lost |
| Action button in three places | The line's Call button; the Last pull opens that same row | One control, one place |
| Edit button that jumps to the Timeline's editor | Click the line: it opens where it stands | No jump |
| Editor panel with three hidden modes | Each kind of line has its own boxes, in the line | Nothing changes meaning |
| Save / Cancel | Ticks and menus keep at once, a box keeps on Enter; Cancel / Add only on a line that does not exist yet | Fewer buttons, nothing half-saved |
| Remove on every row | The tick (off) on every row; Remove inside an open moment or phase | 16 fewer buttons; off is not gone |
| "On the timeline" tick with a tooltip | A column, "On" | State without a hover |
| "5 s before", Warn me, chat tick beside Add event / Add phase | Footer, with Send | Adding lines above the list, the whole timeline below it |
| "By itself" tick beside Send | Options > Sharing; its state in the footer's words | Set once, ever; it is also an option, so it stood twice |
| Note line under the Timeline's top row | The words beside Send | Next to the button they are about |
| Four filter buttons | One menu button that shows the filter | Three controls fewer, one more row of mobs; the newest boss is on top anyway |
| Phase editor: name, how, time, ability, Save | One menu pick; the name is given ("Phase 2") and can be typed over | 2 clicks instead of 6 |
| Phase sections repeating every ability as a read-only row | The row lives under its first phase; later phases say "Goes on: ..." in one wrapped line | Each ability once |
| Options: 20 controls in one scrolling column | Five lines that say where they stand; one opens | Nobody reads twenty lines |
| View buttons Forget this one and Options between the views | Forget beside the name it forgets, Options under the list | They are not views |

## What the engine needs (small)

1. `P.UpdatePhase(m, id, { name, how, at, k })`, then `W.Relearn(m)`: a phase could only be added or removed.
2. A new phase's name when none is typed: "Phase " .. (#phases + 2).
3. A moment's tick: `ev.off`; `P.Next` skips it, sending leaves it out. If that is not wanted, draw no tick on a
   moment's row and change nothing else.
4. A Last pull line remembers the moment made from it (`line.ev = id`), so it is drawn as that moment while it exists.
5. Caps so nothing is cut: a note 70 characters (was 80), a phase's name 24 (was 40).
6. Row buttons use the small font object; ability rows, moment rows and Last pull lines share one row frame.

## The three weakest points

1. **The row is full to the pixel.** Name 185, Call 100 ("Damage reduction"), For 86 ("Damage dealers"): no slack.
   A name past 27 characters is cut at rest, a rotation's names and a note each cost a line, so rows have four
   heights and the worst case is 835 px of rows in a 322 px list: two and a half screens, later phases below the fold.
2. **The For menu is as long as the raid** (26 lines for twenty members, 46 for forty; `menus.png`). The order of a
   rotation shows only on the line behind the menu, and a wrong order is fixed by unticking and ticking again.
3. **A line opens by a click on the line itself.** No visible control says so (a new moment is born open, which
   teaches it), an opened line pushes the ones under it down, and in the Last pull a cast's call costs one click more
   than on the Timeline because its row has to be opened first.
