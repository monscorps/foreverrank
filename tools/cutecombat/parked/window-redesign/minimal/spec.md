# Cute Combat's window as one list ("minimal")

The lens: subtraction. Fewest controls on screen at rest, every function still reachable, nothing set in two places.

## 0. The design in short

- **The mob's page is one list, in time order.** An ability and an event of your own are the same kind of line:
  time, icon, name, and **one control: its call** (a dropdown that shows the call). Phases are headers in that list.
  The old Abilities view, Timeline view and bottom editor are gone.
- **A line opens where it is.** Click a line: it grows in place and shows the rest (whom it is for; your name, icon
  and note for an ability; an event's time, rhythm and Remove). One line open at a time. No Edit button, no editor
  panel, no jump to another view, no mode.
- **Adding puts a new line into the list**, already open: "Add event", "Add phase".
- **What belongs to the whole timeline sits apart**, in one footer line: one dropdown (warn me, chat, seconds
  before), the state of sending, "Send to group".
- Outside the lists the worst case shows **9 controls** (17 in 0.4.0): Search, filter, Options, Timeline, Last pull,
  Add event, Add phase, the warning dropdown, Send to group.

Pictures (all 1:1, 720 x 480 on a 760 x 520 page; drawn by `_work/build.py` and `_work/extra.py`):

| File | State |
|---|---|
| `mock.png` | Timeline, the worst-case boss, first screen, one ability's line open |
| `mock2.png` | a mob met once, nothing set, the damage-meter notice |
| `mock3.png` | the same boss further down: phases, a new event being added inside Phase 2, what is off the timeline |
| `mock4.png` | (extra) an ordinary mob, the call's menu open: what one click on a line's dropdown shows |
| `mock5.png` | (extra) Last pull |
| `mock6.png` | (extra) Options, one group open |
| `mock7.png` | (extra) a phase open in place; under it what is switched off and what is never on the timeline |
| `unrolled.png` | (extra) the worst case's whole list, every line at rest: 896 px of list, 338 px in view at a time |

## 1. The frame, in the window's own pixels (origin top left, y down)

`BasicFrameTemplateWithInset`, 720 x 480, title "Cute Combat". `RX = 226`, `RW = 460` as today.

| Part | x | y | w x h | Widget |
|---|---|---|---|---|
| Notice (only while the damage meter is off) | 10 | 27 | 700 x 26 | tinted strip: alert icon 16 at (17, 32), text at (40, 34) 560 wide, button "Turn it on" 90 x 22 at (614, 29) |
| Search | 12 | 32 | 104 x 20 | `SearchBoxTemplate` |
| Filter | 122 | 31 | 84 x 22 | dropdown: All, Bosses, Elites, Timelines |
| Mob list | 12 | 60 | 180 x 376 | scroll frame, rows of 34; its bar at 198..214 |
| Options | 12 | 446 | 80 x 22 | button; lit while the options show |
| Name | 226 | 30 | 460 x 18 | `GameFontNormalLarge` |
| Sub line | 226 | 51 | 460 x 12 | `GameFontDisableSmall`: "Boss, Elemental · 6 pulls, 24:10 watched · zone, subzone · biomes" (cut at the end) |
| Timeline / Last pull | 226 / 310 | 70 | 80 / 84 x 22 | buttons, the shown one lit (`LockHighlight`) |
| Add event / Add phase | 510 / 600 | 70 | 86 / 86 x 22 | buttons (Timeline view, your own timeline) |
| One-line state (only when the leader's timeline runs) | 226 | 96 | 460 x 12 | text; the list then starts at 114 |
| The list | 222 | 98 | 466 x 338 | scroll frame; its child is 460 wide at x + 4 (so an open line's tint has 4 px around it); bar at 694..710 |
| Hairline | 222 | 440 | 488 x 1 | |
| Warning dropdown | 226 | 446 | 204 x 22 | dropdown |
| State of sending | 438 | 451 | 136 x 12 | text, right-aligned (248 wide when there is no Send button) |
| Send to group | 582 | 446 | 104 x 22 | button |

Toolbar: 80 + 4 + 84 + 116 (free) + 86 + 4 + 86 = 460. Footer: 204 + 8 + 136 + 8 + 104 = 460.
While the notice shows, everything under it moves down 28 px and both lists are 28 px shorter.
Both scroll frames set `scrollBarHideable`: no bar while nothing scrolls (mock2, mock4).

Two kinds of control, never mixed: **a red panel button does something now** (Add event, Send to group, Remove, a
view); **a dropdown holds a value and shows it** (a call, whom, a filter, how a phase begins).

## 2. The Timeline view (the main view)

### 2.1 What the list holds, in order

1. Header "From the pull", only if the timeline has a phase.
2. The lines from the pull: every ability that is on the timeline (at its usual first use) and your own events
   counted from the pull, by time; those with no time yet ("?") last.
3. Per phase, in order: a header "Phase 2 · begins when Cinder Shell is cast"; your events of that phase
   ("+0:12"); then one small read-only line per ability seen inside that phase: its time into the phase, its rhythm
   there, its call as plain words. Those echo lines have no control: an ability's call is set on its one line above.
4. Header "Not on the timeline · switched off, or nothing is cast to time", only if it has lines: abilities you
   switched off (dimmed, their dropdown reads "Off the timeline"), then melee and damage with no cast (dimmed, no
   dropdown: there is nothing to choose).

### 2.2 A line at rest: 40 px high (53 with someone named)

x inside the list's 460:

| Column | x | w | What |
|---|---|---|---|
| time | ..34 | 34 | `GameFontHighlight`, anchored by its RIGHT edge at 34 and given no width, so "+12:05" is never cut (it may use the 4 px margin) |
| gap | 34 | 4 | |
| icon | 38 | 20 | the spell's; your own icon if set; a note (`INV_Misc_Note_01`) for an event; y + 4 |
| gap | 58 | 4 | |
| name | 62 | 264 | `GameFontHighlight`: white for an ability, pink (1, .6, .84) for an event of yours; "Your name (its own name)" when renamed |
| gap | 326 | 4 | |
| call | 330 | 130 | dropdown, y + 2: "No call" (grey), a call (white), "Off the timeline" (grey) |

34 + 4 + 20 + 4 + 264 + 4 + 130 = **460**.

- Line 2, y + 25, x 62..460 (398 px = 71 small characters), `GameFontDisableSmall`:
  an ability's facts, most telling first: `deadly · avoidable · damage · how often · AoE (n hit) | single target ·
  school · cast length · not interruptible | interrupted nx`; your note leads it in white. "first at" is left out:
  it is the line's time. An event: "once" or "every 60 s". Longer than the row: cut with "...", in full when open.
  In a fight against several named creatures the caster's name leads the line.
- Line 3, y + 38, same x, teal (.5, .82, .78), only when it is for someone: "for Tanks",
  "for Thistlewhisk > Underbramble > Quillfeather".
- The whole line is one button (highlight on hover); hovering shows the game's own spell tooltip with one
  instruction line, "Click: whom it is for, your name for it, a note" (`GameTooltip_AddInstructionLine`).

Lengths by the brief's rule (6.6 px normal, 5.6 px small):

| Text | Needs | Has |
|---|---|---|
| ability name, 27 characters | 178 | 264 |
| event name, 40 characters | 264 | 264 |
| "Damage reduction" in the call dropdown | 90 + 33 of art | 130 |
| "for " + three names of 12 | 258 | 398 |
| the same rotation in the "For" dropdown | 235 + 33 | 300 |
| facts, 70 characters | 392 | 398 |
| "Warn me and chat: 10 s before" | 162 + 33 | 204 |
| the notice, 96 characters | 538 | 560 |

### 2.3 The call's dropdown (the one control of a line)

Its menu, radio lines: `No call` · `Move` · `Group up` · `Spread` · `Dispel` · `Stop casting` · `Turn away` ·
`Taunt` · `Damage reduction` · `Potion` · `Interrupt` · `Heal` · `Adds`; divider; `Off the timeline` (abilities
only); divider; a plain line `For whom, name, note...` (an event: `Change or remove...`) that opens the line.

- Picking a call or "No call" sets it at once and, for a switched-off ability, puts it back on the timeline.
- "Off the timeline" replaces the old tick: the line dims and moves under "Not on the timeline".
- "No call" still warns ("Flame Wave in 5 s"); a call leads the warning ("Move: Flame Wave in 5 s").
- The menu hangs from the dropdown's right edge, so it stays inside the window.

### 2.4 An ability's line, open: 103 px (mock.png)

Line 1 as at rest. Then:

| y | Parts (x, w) |
|---|---|
| + 26 | the facts in full (398 wide; a second line of 12 px if needed) |
| + 44 | label "For" (62, 24) · dropdown (88, 300) |
| + 72 | label "Rename" (62, 46) · box (110, 80) · label "Icon" (198, 34) · box (234, 66, hint "spell id") · label "Note" (308, 30) · box (340, 120) |

- "For" menu: radio `Everyone` · `Tanks` · `Healers` · `Damage dealers`; divider; title "Or by name (several
  take turns)"; one tick line per member of your group. One member ticked: that member. More: in turn, in the
  order ticked; the menu stays open while ticking and the dropdown shows "A > B > C". Picking a radio clears the
  ticks. (One list of names instead of today's two; `SetScrollMode(320)` for a raid.)
- "Rename": your name for it; empty = the game's. "Icon": a spell id or "item 123"; for an ability the game gave
  no spell the label reads "Spell" and the id ties it to that spell (name, icon, tooltip), as `L.Tie` does today.
- Boxes save on Enter and on leaving the box; Escape puts the old text back. What cannot be saved is said in one
  red line under the boxes ("A spell id like 12345, or item 12345.") and the row is 14 px taller meanwhile.
- Click the line again, or another line: it closes.

### 2.5 An event's line, open or new: 82 px (mock3.png)

| y | Parts (x, w) |
|---|---|
| + 3 | time box (-2, 37, hint "0:00") · icon (38, 20) · name box (61, 265, hint "What happens") · the call dropdown (330, 130) |
| + 28 | "every" (62, 34) · box (98, 36) · "s" (137, 10) · "after" (158, 34) · dropdown (194, 144): `the pull`, `Phase 2 begins`, ... · **Remove** (396, 64); a new one instead: **Add** (344, 48) · **Cancel** (396, 64) |
| + 54 | "For" (62, 24) · dropdown (88, 300), the same menu as an ability's |

The line's own texts become boxes in the same places: nothing moves when it opens. Box rectangles are the box as
drawn (`InputBoxTemplate` draws 5 px left of its EditBox).

- **Add event** puts a new line, open, under the header of the section that is in view (so "after" is already that
  phase), with the cursor in the time box. Tab goes time, name, every. Enter or "Add" adds it; it then moves to its
  place by time and the list follows it. "every" empty = once. What is missing is said in one red line
  ("Give it a name.", "A time like 1:20 or 80."). An unfinished new line is kept until Add or Cancel.
- An existing event saves box by box like an ability's boxes. "Remove" removes it at once.

### 2.6 A phase: header 22 px; open or new 60 px (mock7.png)

At rest: name in gold (`GameFontNormal`) + " · begins at 2:00 | when Cinder Shell is cast | when enemies appear |
when the boss frames change | by hand: its key, or /ccombat phase" in small grey; a hairline above. Click: opens.

| y | Parts (x, w) |
|---|---|
| + 4 | name box (0, 74) · dropdown (80, 172): `At a time` · `When an ability is cast` · `When enemies appear` · `When boss frames change` · `By hand` · then, by that choice: a time box (258, 44), or a dropdown of the mob's abilities (258, 202), or nothing |
| + 30 | a hint in small grey when by hand ("Begin it in the fight with its key, or /ccombat phase.") · **Remove** (396, 64); a new one: **Add** (344, 48) · **Cancel** (396, 64) |

74 + 6 + 172 + 6 + 202 = 460.

- **Add phase** puts a new header, open, after the last phase: named "Phase 2" (next number), "By hand". Enter or
  "Add" keeps it as it stands; the dropdown changes how it begins first.
- "Remove" asks only when the phase has events ("Remove Phase 2 and its 2 events?").
- Changing a phase relearns the last pull at once (`W.Relearn`), as adding one does today.

### 2.7 The small lines

- Echo line inside a phase, 18 px: time (right edge 34, small grey) · icon 14 at x 41 · "Flame Wave · every 12 s"
  (62, 264, small grey) · its call as words (338, 122, small, dim gold). No click.
- Section header, 22 px: text at y + 4, hairline above (not above the first).

## 3. The footer: the whole timeline

- **The warning dropdown** shows all three settings in its words: `Warn me: 5 s before` · `Warn me and chat: 5 s
  before` · `Chat only: 5 s before` · `Warn me: off`. Its menu: tick `Warn me`; tick `Say it in my group's chat`
  (shown to those who may: raid leader and assistants, a party's leader, or alone for later); divider; title "How
  long before"; radio `3 seconds` · `5 seconds` · `8 seconds` · `10 seconds`.
- **The state**, right beside Send, always one of: `Not sent yet` · `Version 4 went out` · `Version 4 is on its
  way` · `Version 4 is waiting` · `Version 4 was refused` (red) · `Changed since version 4` (gold: yours is newer
  than what the group has). With "send by themselves" on, a change shows as "went out" a moment later.
- **Send to group**: only for who may send (leader and assistants in a raid, anyone in a party) and only on your
  own timeline. Others in a raid read `Only leader and assistants can send` there instead.
- "By itself" is no longer here: it is a setting of yours, not of this timeline (Options, My group).
- The footer stays in the Last pull view: both views change the same timeline.

## 4. Lines that appear only when they apply

- **Damage meter off** (function 16): the strip under the title, across the window, with the brief's sentence and
  "Turn it on" (`K.Meter.State().on == false`, `K.Meter.TurnOn()`; greyed in a fight). Gone once it is on.
- **The leader's timeline runs instead of yours** (10): one teal line above the list, "Orren's timeline runs for
  this. Yours runs again once you change it." The list under it is still yours.
- **A received timeline for a boss not yet met** (11): the sub line reads "A timeline from Orren, version 3. You
  have not fought this yet."; no toolbar; the lines show their call as plain gold words where the dropdown would
  be, do not open, and there is no Send; the footer keeps the warning dropdown and says `Runs on your screen from
  the pull`.
- Nothing learned yet: "Nothing here yet. Fight a mob or a boss: it shows here after the fight."

## 5. The left column

- Search, and beside it **one dropdown instead of four buttons**: `All` · `Bosses` · `Elites` · `Timelines` (those
  with a timeline of yours, and those you were sent).
- A row, 34 px: name (small gold; 168 px, 150 on the chosen row), sub line (small grey): rank, pulls, "your
  timeline" in pink; a received one: "Timeline from Orren" in teal. Creature type and level are in the header only.
- The chosen row has the tint and, at its right end (x + 162, y + 2, 14 x 14), the game's red x
  (`common-icon-redx`): **Forget this one**, with the confirm popup as today. Tooltip "Forget this one".
- **Options** bottom left: it is about the addon, not about the mob, so it left the mob's button row.

## 6. Last pull (mock5.png)

Toolbar: the two view buttons; in place of the Add buttons one line, right-aligned (398..686):
"Wipe after 4:12 · 3 deaths · with 2 others' logs". A line is 24 px (36 with a second small line):

| Column | x | w | What |
|---|---|---|---|
| time | ..34 | 34 | |
| icon | 40 | 16 | casts; a note for your marks |
| text | 62 | 264 | white a cast ("Flame Wave x2"); pink your mark; teal enemies appeared, boss frames changed, damage with no cast (its numbers on a second line); gold a phase; red a death |
| right | 330 | 130 | a cast: **the ability's own call dropdown**, the same widget as on the timeline · a mark, adds, frames, raid damage: button "Add event" (374, 86), or the words "on your timeline" in pink once an event sits at that time |

- "Add event" opens that line in place as a new event (section 2.5) with the time filled in and the name
  suggested ("Adds", "Fire damage", the mark's words): Enter adds it, the line then says "on your timeline".
  No jump to the other view.
- The last line of the log, in grey: "Mark a moment in a fight with its key, or /ccombat mark."

## 7. Options (mock6.png)

"Options" bottom left replaces the right side: name "Options", sub line the version, four groups that fold (the
game's plus and minus buttons, `UI-PlusButton-Up` / `UI-MinusButton-Up`). One is open at a time; **a closed group
says where it stands** in small grey at its right. Opens on the group used last ("The overlay" the first time).
Click Options again, or a mob: back. Header row 28 px, control rows 26 px; labels at x 248, dropdowns at x 402,
ticks at x 244.

| Group | Controls | Closed, it reads |
|---|---|---|
| The overlay | Show it (Always / In dungeons and raids / Boss fights only / Never) · Casts at once (3 / 5 / 8) · tick Instant casts too · tick What comes next, for a mob met before · button Move the overlay / Lock the overlay · button Show a sample | in dungeons and raids · 5 rows · locked |
| Warnings | tick A sound with a warning · My role, for lines meant for a role (What the game says / Tank / Healer / Damage dealer) · under a small line "In my group's chat, as leader or assistant": It says (Lines with a call, and phases / My own events and phases / Everything on the timeline) · In a raid, as (Raid chat / Raid warning) · Between two lines (No gap / 3 s / 5 s / 10 s) | sound · role from the game · chat: lines with a call |
| My group | tick Take timelines my group sends me · tick Follow my leader's timeline over my own · tick Send my timelines by themselves · tick Send what my game saw of a boss pull to my raid's leaders | takes timelines · follows my leader · sends nothing |
| Everything else | tick Minimap button · tick A chat line after a fight that taught something · button Forget 2 received timelines (only when there are any) · button Forget everything learned (asks) | minimap button · 2 received timelines |

6 + 5 + 4 + 4 = all 19.

## 8. Where each function lives

Clicks counted from the window as it opens (on the mob fought last, Timeline view). Typing is named apart.

| # | Function | Where | Clicks |
|---|---|---|---|
| 1 | an ability's facts | line 2 of its line; in full when the line is open; the game's spell tooltip on hover | 0 (1 for a facts line longer than the row) |
| 2 | on or off the timeline | the line's dropdown, last choice "Off the timeline"; back on: any other choice | 2 |
| 3 | its call | the line's dropdown | 2 |
| 4 | whom it is for | open the line, "For" | 3 (a rotation of three: 5) |
| 5 | own name, icon, note; spell id | open the line: three boxes | 2 + typing |
| 6 | own events | "Add event": time, name, every, Enter · change: open it, a box · remove: open it, Remove | add 1 + typing · change 2 · remove 2 |
| 7 | phases | "Add phase", Add · how it begins: its dropdown · remove: open the header, Remove · rhythm inside a phase: the echo lines | add 2 (by hand; 4 another way, 6 with an ability) · remove 2 (3 if it has events) · rhythm 0 |
| 8 | warn me, chat, seconds before | the footer's dropdown | 2 each; the state: 0 |
| 9 | send; its state; by itself | "Send to group"; the words beside it; Options, My group | 1 · 0 · 3 |
| 10 | the leader's runs instead | one line above the list | 0 |
| 11 | a received timeline, read-only | its row in the mob list | 1 |
| 12 | last pull; a call from a line; a mark into an event | "Last pull"; the line's dropdown; the line's "Add event", Enter | 1 · 3 · 2 + Enter |
| 13 | forget this mob | the x on its row, then the popup | 2 |
| 14 | list, search, filters | left column | 0 · 1 + typing · 2 |
| 15 | options | "Options": four groups | 2 in the open group, 3 in another (one more for a dropdown's choice) |
| 16 | damage-meter notice | the strip under the title | 0; "Turn it on" 1 |

The owner's four: a call for an ability **2**; "Adds at 1:00, every 60 s" **1 click**, then `1:00` Tab `Adds` Tab
`60` Enter; a phase **2**; send **1**.

## 9. Removed or merged, and why

| Was | Now | Why |
|---|---|---|
| Abilities view + Timeline view | one list | an ability is a line of the timeline; its facts and its call belong side by side |
| the editor at the bottom, three modes | a line opens in place | what is being changed is the line you clicked; no mode to read |
| "Edit" (jumped to another view), "Remove" per row | click the line; Remove inside it | no jump; a destructive button is not at rest on every row |
| the tick "on the timeline" per row | the last choice of the call's dropdown | one control per line answers "what happens at this line" |
| the action in three places | one widget, the line's dropdown (the Last pull shows that same widget on a cast's line; echo lines show words) | one place per thing |
| Warn me, Tell my group's chat, "5 s before" | one dropdown whose words give all three | three rare settings, one control, the state still readable |
| the tick "By itself" beside Send | Options only | it is a setting of yours for all timelines; it was in two places |
| the note line under the buttons | short words beside Send; one line above the list only when the leader's runs | the state sits by the control it is about |
| four filter buttons | one dropdown | changed once a session; three controls fewer. It costs a click, and the choices are no longer all in sight |
| "Forget this one" in the mob's button row | an x on the chosen row of the mob list | rare and destructive: out of the working row, where the thing to forget is listed |
| Options among the mob's views, 20 lines | a button bottom left, four folding groups | it is not about the mob; nobody reads twenty lines |
| three header lines | two | type, pulls, place and biome fit one line |
| names in the school's colour | white names, the school's word coloured in the facts | pink is then free to mean "yours" (Arcane's colour is the same pink) |
| "first at 1:02" in the facts | the line's time | said once |
| scroll bars always | only while something scrolls | a new player's window is emptier |

## 10. Building it

Checked in the client's own source (`wow-ui-source`, branch `forever`, 1.60.1.70450):

- `DropdownButton` with `WowStyle1DropdownTemplate` exists (`Blizzard_Menu/Classic/MenuTemplates.xml`): the
  game's box and arrow (24 px high as shipped: `SetHeight(22)` here), opens the same menu `MenuUtil` builds, shows
  the chosen radio's text by itself. `SetupMenu(generator)`, `OverrideText`, `SetSelectionText`, `SetMenuAnchor`
  (`DropdownButton.lua`, `MenuTemplates.lua`). Set `Text:SetJustifyH("LEFT")`. The brief's widget list names the red
  button with the game's menu, not this template. **If it may not be used**: a `UIPanelButtonTemplate` of the
  same rectangle with `GameFontHighlightSmall` and the arrow `common-dropdown-classic-a-buttonDown` at its right,
  opening `MenuUtil.CreateContextMenu` as `choose()` does today. Every rectangle in this spec holds for both.
- Menus: tick lines keep the menu open (`MenuResponse.Refresh` is their default), radio lines close it; a plain
  line is `CreateButton`; long menus `SetScrollMode`. Sub-menus exist but are not needed.
- `InputBoxInstructionsTemplate` gives the grey hints ("0:00", "What happens"); `scrollBarHideable` on
  `UIPanelScrollFrameTemplate`; atlas `common-icon-redx`; `UI-Dialog-Icon-AlertNew` for the notice.

New code this needs outside the layout:

- `P.UpdatePhase(m, id, fields)` (today a phase can only be added or removed), then `W.Relearn`.
- "Changed since version N": compare the plan's `edited` with the time of the last send (`K.Share.last[key]`).
- "on your timeline" in the Last pull: an event from the pull within a second of the line's time.
- Which section is in view (the last header at or above the top of the scroll view), for where a new event goes.
- A refresh (a fight ends while the window is open) must keep the open line and what is being typed: rows are
  found again by the ability's `k`, the event's or phase's `id`.
- Words: `L.Label` for a cast the game did not name reads "Unnamed cast" here (mock2), matching the notice's
  "spells stay unnamed"; its length is in the facts.
- Harness: a `DropdownButton` in the mock client; `layoutProblems` on Timeline (at rest, an ability open, an event
  open, a phase open, a new event), Last pull, Options (each group open), with and without the notice, with the
  longest names of section 2.2.

The mocks were checked the same two ways: `_work/build.py` refuses a text that does not fit its box by the
brief's widths or two parts that share a pixel, and each page reports what the browser really drew
(`<pre id="report">`: every page says "no problem").

## 11. The three weakest points

1. **Nothing on a line at rest says it opens.** Whom a line is for, renaming, and changing or removing an event
   are one click on the line away, and the only visible hints are the hover highlight, the tooltip's instruction
   line and the last line of the call's menu. A leader who never clicks a line never finds rotations. A plus
   button per line (as in Options) would show it, at the price of thirteen more marks on screen: left out.
2. **One list is long.** The worst case is 896 px of list in a 338 px view, 2.7 screens: phases and what is off
   the timeline are never on screen together with the first casts, and a line that opens pushes the rest down.
   Two views would each be shorter; that is the trade made for "one place".
3. **Several meanings ride on one control's words.** "No call" (still warns) and "Off the timeline" (does not)
   are neighbours in one dropdown, and a switched-off line leaves its place for the bottom of the list; the
   footer's "Warn me and chat: 5 s before" packs three settings into a label; Forget is an x with no word; the
   four filters are behind one dropdown although the owner prefers choices in sight. Each is terse on first
   meeting.

Also open: the list leans on the client's own dropdown template rather than the red button (fallback above), and
thirteen dropdown boxes down the right edge are quiet in controls but not in ink.
