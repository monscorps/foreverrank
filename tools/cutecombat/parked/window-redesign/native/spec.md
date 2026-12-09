# Cute Combat window: the "native" design

Lens: built as the game would have built it. The page of a boss is the Encounter Journal's ability list; its stretches
are headed by the bars of this client's own Reputation and Skills frames; a line opens in place the way a Journal
ability does; what belongs to the whole thing sits in one row along the bottom, where the game puts its buttons; the
options are laid out as the game's Settings are.

## 1. The idea

There is one list per mob: its **timeline**. Every line is something that happens in the fight: an ability the addon
learned, or an event of your own. A line shows, at rest and as plain text, when it comes, what it is, what was
learned about it, the call and whom the call is for. **Click a line and its controls open under it**; click it again,
or another line, and they close. Phases are bars across the list; a new event starts from the bar it belongs under.
Everything about the whole timeline (warn me, raid chat, how early, send) is one band at the bottom, apart from the
list. There is no Abilities view, no editor at the bottom, no Edit button.

Pictures (all 720 x 480, 1:1, written by `build.py` in this folder; `python3 -I build.py render` redraws them):

| File | State |
| --- | --- |
| `mock.png` | The worst case, top of the list: a raid leader's boss, the line "Shadow Bolt Volley" being changed |
| `mock2.png` | A mob met once, the damage meter off: one unnamed ability, nothing set, the notice |
| `mock3.png` | The same worst case at the list's end: Add event pressed on a phase, and what is never on the timeline |
| `mock4.png` (extra) | Last pull, a mark being turned into an event |
| `mock5.png` (extra) | Options |
| `mock6.png` (extra) | A timeline the leader sent for a boss not met: read-only |
| `mock7.png` (extra) | The "For" menu open on a line under Phase 2 |

The mocks' font is Georgia standing in for the game's, tracked out to the game's measured widths (6.6 px a character
at the normal size, 5.6 px at the small one), so what fits in the pictures fits in the game.

## 2. The frame

Coordinates are from the window's top left corner, y downward (a `SetPoint("TOPLEFT", x, -y)`). The window is
`BasicFrameTemplateWithInset`, 720 x 480, as shipped.

| Part | x | y | w | h | Notes |
| --- | --- | --- | --- | --- | --- |
| Notice | 12 | 28 | 696 | 26 | Only while the damage meter is off. Everything below moves down 28, the two lists lose 28 of height |
| Search | 12 | 30 | 116 | 20 | `SearchBoxTemplate` |
| Filter | 132 | 29 | 80 | 22 | Menu button, shows its value: All / Bosses / Elites / Mine |
| Mob list | 12 | 58 | 200 | 380 | Scroll frame; its bar shows only when the list is longer than the frame (rows are then 180 wide) |
| Options | 12 | 446 | 76 | 22 | |
| Forget this one | 92 | 446 | 120 | 22 | Acts on the chosen mob; asks to confirm, as shipped |
| Divider | 219 | 29 | 1 | 439 | |
| Name | 226 | 28 | up to 482 | 22 | `GameFontNormalLarge`. When it would run into the two info lines, they are hidden: the name wins |
| Info, line 1 | right edge at 708 | 31 | | 12 | "Boss, Elemental · 6 pulls, 24:10 watched", small white |
| Info, line 2 | right edge at 708 | 44 | | 12 | "Emberdeep, The Cinder Hall · Volcanic", small grey |
| Tab: Timeline | 226 | 55 | 80 | 22 | Plain buttons; the shown one keeps its highlight locked |
| Tab: Last pull | 310 | 55 | 80 | 22 | Greyed for a timeline of a boss not met |
| Tab line | right edge at 708 | 60 | up to 310 | 12 | One small line about the view shown, see 8 |
| List | 226 | 82 | 460 | 342 | Scroll frame, `UIPanelScrollFrameTemplate`; its bar at x 690, 16 wide |
| Band: divider | 226 | 428 | 482 | 1 | |
| Band: state | right edge at 708 | 433 | up to 482 | 12 | Small grey, one line |
| Band: Warn me | 222 | 445 | 24 + label | 24 | Tick box |
| Band: Say it in raid chat | 8 after the label | 445 | 24 + label | 24 | Tick box; leader and assistants |
| Band: how early | 10 after the label | 446 | 90 | 22 | Menu button "5 s before" |
| Band: Send to raid | 606 | 446 | 102 | 22 | Leader and assistants |

Two kinds of red button, told apart at a glance and used the same way everywhere:

- **a button that does something**: yellow words, `GameFontNormal` (Add event, Send to raid, Take it off);
- **a button that holds a value and opens the game's menu**: the value in white, `GameFontHighlightSmall`, left
  aligned, and a small gold arrow at its right edge (All, 5 s before, Interrupt, 3 in turn).

## 3. Left: the mobs

A row is 200 x 32, rows 2 apart. Line 1 at (6, 2): the name, `GameFontNormal`. Line 2 at (6, 17): small grey,
"Boss · 6 pulls · your timeline" (188 px hold 33 letters); for a timeline you were sent and have not fought:
"Timeline from Orren". A name over 28 letters is cut here and whole in the page's title. The chosen row keeps the
shipped tint; the others light up under the mouse. Newest first, as shipped.

Filter menu (radio lines): All, Bosses, Bosses and elites, With my timeline.

## 4. Right: the timeline list

Top to bottom: the bar "From the pull" and its lines; one bar per phase, in order, and its lines; the bar "Not on
the timeline" and its lines (only when there are any). In a stretch, lines go by time; those with no time yet go
last, by name. An ability that is cast in a phase has a line under that phase too, with the time and rhythm learned
there: the same ability, the same call.

### The bar (460 x 26; 4 above it, 2 below)

| x | w | What |
| --- | --- | --- |
| 0 | 8 | padding |
| 8 | by its text | title, `GameFontNormal`: "From the pull", the phase's name (16 letters at most), "Not on the timeline" |
| +8 | by its text | a phase's bar only: how it begins, small grey: "when Cinder Shell is cast", "at 6:00", "when enemies appear", "when the boss frames change", "by hand" |
| stretch | | |
| right | 80 each, 4 apart | "From the pull": Add event, Add phase. A phase: Add event. "Not on the timeline": none |
| 459 | 1 | padding |

Longest case: 8 + 106 (16 letters) + 8 + 224 ("when Summon Shadowfiend Parasite is cast") + 4 + 80 + 1 = 431 of 460.

A phase's bar is itself a line: click it (not its button) and the phase's controls open under it. "From the pull"
and "Not on the timeline" do not open.

### The row (460 wide; 34 high, 13 more for each extra line)

| x | w | What |
| --- | --- | --- |
| 0 | 38 | time, right aligned, `GameFontHighlight`, y 4: "1:02"; under a phase "+0:12"; empty while no first time is known |
| 38 | 4 | gap |
| 42 | 22 | icon 22 x 22, y 6: the ability's (your own if you set one); an event of yours: `INV_Misc_Note_01` |
| 64 | 6 | gap |
| 70 | 388 | the text column: line 1 at y 3 (15 high), line 2 at y 18 (13 high), then extra lines of 13 only when needed |
| 458 | 2 | padding |

38 + 4 + 22 + 6 + 388 + 2 = 460.

The text column:

| Line | Left | Right (right aligned) |
| --- | --- | --- |
| 1 | The name, `GameFontNormal`: an ability yellow, an event of yours in the shipped pink (1, 0.6, 0.84), anything under "Not on the timeline" dimmed. Then the Journal's own flags, 12 px, 5 apart: deadly, can be interrupted | The call, `GameFontHighlight`: "Move". With none: "No call", small grey. Nothing under "Not on the timeline" |
| 2 | What was learned, small, (0.66, 0.64, 0.60): how often, damage and its school (the school's word in its colour), AoE or single target. An event: "once" or "every 60 s" | Whom it is for, `GameFontHighlightSmall`: the game's role icon and "Tanks"; a member's name; members in turn as "Brann > Orren > Tove". Nothing when it is for everyone |
| extra | | Whom it is for, when line 2 has no room for both (three long names in turn are 235 px) |
| extra | Your note for the ability, if you wrote one (60 letters, 336 px) | |

Nothing is cut in the middle of a word. Whom takes a line of its own only when
`facts:GetStringWidth() + 8 + whom:GetStringWidth()` is over 388. The name is given 388 - 8 - the call's width; with
the longest of each (a 40 letter event, 264, and "Damage reduction", 106) that is 378 of 388. Line 2's facts are at
most "no cast seen yet · 2,400-2,900 Shadowflame · single target", 58 letters, 325 px; should they still not fit
(a long caster's name in front, see below), whole facts are left off from the end and wait in the open line.

What line 2 says of an ability, in this order, and what waits for the open line:

| On the line | Wording |
| --- | --- |
| How often | "every 18 s", "every 18-19 s", "12-40 s apart" (no steady timer), "seen once", "seen 6 times", "no cast seen yet" |
| Damage | "900-1100 Fire", "~260 a tick Fire", "no damage seen" |
| Spread | "AoE (10 hit)", "single target" |
| In a fight against several named creatures | the caster's name leads the line: "Choirmaster · every 22 s · ..." (this replaces the shipped grouping by creature) |

First use as a range, cast length, "interrupted 3x" or "not interruptible", "deadly", "avoidable" and the game's own
name (when you gave it yours) are the first line of the open line. Deadly and interruptible also show at rest as the
two flags. Hovering a line still shows the spell's own tooltip, as shipped; it now ends the way the game's own
tooltips teach a click, with two green lines: "<Click to change>" and "<Right-click for its call>".

## 5. A line being changed

Clicking a line opens its controls directly under it, inside one lighter panel with a thin border that wraps the line
and the controls (460 wide, 1 px border; the controls padded 13 left, 8 right: 437 to lay out in; each line of
controls 26 high). The line itself stays as it was and shows every change at once. One line is open at a time.
Opening another keeps the clicked line where it is on screen (the scroll is corrected by the height that closed).

Nothing has a Save button. A menu's choice applies when chosen. An edit box applies on Enter or when the cursor
leaves it; Escape puts the old text back. A wrong entry leaves the box red with one small red line in place of the
facts ("A time like 1:20 or 80.", "A spell id like 12345, or item 12345.", "No spell 12345.").

### An ability (2 lines of controls; 4 while its names are open)

| Line | Layout, left to right | Widths |
| --- | --- | --- |
| A | the rest of what was learned (small, wraps to two lines of 12) · stretch · **Name, icon, note** | 318 · · 108 |
| B | "Call" · menu · "For" · menu · stretch · **Take it off** | 30, 4, 120, 10, 22, 4, 128 · · 86 = 404 of 437 |
| C (after Name, icon, note) | "Name" · edit box (26 letters) · "Icon" · edit box | 30, 4, 170, 10, 26, 4, 110 |
| D | "Note" · edit box (60 letters) | 30, 4, 403 |

- **Call** menu: No call, Move, Group up, Spread, Dispel, Stop casting, Turn away, Taunt, Damage reduction, Potion,
  Interrupt, Heal, Adds. Right-clicking a line opens this menu straight away (a shortcut, nothing depends on it).
- **For** menu, one list where the shipped menu had two: radio lines Everyone, Tanks, Healers, Damage dealers; a
  divider; the title "Members, in turn if several"; then one tick line per member of the group. One member ticked:
  the line is for that member. Several ticked: they take it in turn, in the order ticked, and each ticked name shows
  its number. A role chosen clears the ticks. The menu stays open while ticking. Members already in the turn come
  first, in their order; the list keeps its order while it is open; members of a stored turn who are not here now
  stay listed. Past 12 names the menu scrolls (`rootDescription:SetScrollMode`, as the client's own voice menu
  does). The button shows "Everyone", "Tanks", a name, or "3 in turn" (the names are on the line above it).
- **Take it off** moves the line under "Not on the timeline". There the same slot reads **Put it back**, and Call
  and For are not shown. Melee and damage with no cast have only line A.
- **Icon** takes a spell id or "item 123". For an ability the game could not name the label reads "Spell id": the
  id names it and joins it with what the meter knows, as shipped.

### An event of yours (2 lines of controls)

| Line | Layout | Widths |
| --- | --- | --- |
| A | "Name" · edit box (40 letters) · "At" · edit box · "then every" · edit box · "s" | 30, 4, 196, 10, 14, 4, 54, 10, 58, 4, 38, 4, 8 = 434 of 437 |
| B | "Call" · menu · "For" · menu · stretch · **Remove** | 30, 4, 120, 10, 22, 4, 128 · · 70 |

"At" takes 1:20 or 80; under a phase it shows and takes "+0:12" (its box holds "+10:30"). "then every" empty means
once.

**Add event** on a bar opens the same two lines directly under that bar, empty, the cursor in Name, with **Add**
and **Cancel** (46 + 4 + 64) in place of Remove; the pressed button stays lit. The event belongs to the bar it was
added under: there is no phase menu. Enter in any box is Add. Once added the line takes its place by time, the list
scrolls to it and it lights up once. Opening another line, or choosing another mob, is Cancel.

### A phase (its bar, then 1 or 2 lines of controls)

| Line | Layout | Widths |
| --- | --- | --- |
| A | "Name" · edit box (16 letters) · "Begins" · menu · stretch · **Remove** | 30, 4, 96, 10, 40, 4, 176 · · 70 = 430 of 437 |
| B | by what Begins says: "At" · edit box 54 / "Ability" · menu 190 / one small grey line / nothing | |

Begins: At a time, When an ability is first cast, When enemies appear, When the boss frames change, By hand (a key).
By hand shows: "Press your Next phase key (Key Bindings, Cute Combat) or type /ccombat phase." Remove asks first
when the phase has events of its own ("Remove Phase 2 and its 2 events?").

**Add phase** (on "From the pull") opens the same lines under that bar, with Add and Cancel at the right of line B.
The new bar is added after the last phase, the list scrolls to it and it lights up once.

## 6. The band: the whole timeline

One row at the bottom and one small line above it, the same on both tabs.

| You are | The row | The line above |
| --- | --- | --- |
| alone | Warn me, how early | |
| in a party | Warn me, Say it in party chat (the party's leader), how early, Send to party | as for a leader |
| leader or assistant of a raid | Warn me, Say it in raid chat, how early, Send to raid | "Version 4 went out 0:12 ago" / "Version 5 is on its way" / "Version 5 waits: the game takes no addon messages right now" / "Version 5 did not go out: the game refused it" (the button then reads Send again) / "Not sent yet"; then, when timelines go by themselves, " · goes by itself after a change" |
| a member of a raid | Warn me, how early | "Sending and raid chat are the leader's and assistants'. Yours still warns you." While the leader's runs: "Yours runs again once you change it." |
| looking at a timeline you were sent | Warn me, how early | "It runs on your screen from the pull." |

"Warn me" is off until the first change to a timeline, as shipped, and shows it. Whether timelines go by themselves
is set in one place, Options, Sharing; the band only says so.

## 7. Last pull

The other tab: the same list frame, lines one line high (460 x 24): time 38, gap 6, icon 18, gap 8, text, and at the
right what the timeline has for that line; 38 + 6 + 18 + 8 + 388 + 2 = 460. The tab line reads "Wipe after 4:32 ·
3 deaths · with what 2 others saw". After the last line, one small grey line: "Mark a moment in a fight with
/ccombat mark or its key: it shows here at its time."

| Line | Text | At the right | Clicking it |
| --- | --- | --- | --- |
| a cast | icon, the ability's name, "x12" small when several cast at once | its call, or "No call" | opens the ability's controls of 5, the same ones |
| your mark | "Your mark: fire under melee", pink | "No event" small grey; once made: "Event: Adds" small white | opens the event's two lines, filled with the mark's name and time, with Add and Cancel |
| enemies appeared, the boss frames changed | "4 enemies appeared" | as a mark | as a mark, named "Adds" / "Boss change" |
| damage on many with no cast | two lines high: "Shadow damage with no cast", then small "hit 9 of you for ~800, 3 times over 6 s" | as a mark | as a mark, named "Shadow damage" |
| a phase began | a slim bar, 22 high: the time, then the phase's name | | |
| a death | "Tovelisse died (1,412 Shadow)", red | | |

An event added here goes under the stretch that was running at that time, counted from that stretch's start.
Nothing here jumps to the other tab.

## 8. One-line notices

- **The damage meter is off** (new): the strip at 12, 28 across the whole window, on every view, only while
  `C_DamageMeter.IsDamageMeterAvailable()` says no: the alert icon (`Interface\DialogFrame\UI-Dialog-Icon-AlertNew`,
  16), then small "The game's damage meter is off: spells stay unnamed and mobs that only melee are not told
  apart." (538 px at the game's widths, 562 free), then **Turn it on** at the right, which sets the game's own
  `damageMeterEnabled`. When the game gives a reason the meter cannot be had at all, the strip shows that reason and
  no button.
- **The tab line** (right of the tabs, one small line, pink when it is a notice):
  - your leader's timeline runs in place of yours: "Orren's timeline runs for this boss, not yours." (308 px
    with a 12 letter name);
  - a timeline you were sent for a boss not met: "Sent by Orren, version 3 · read-only"; the info line reads "Not
    fought yet". Its page is the same list; no line opens, the bars have no buttons, Last pull is greyed.
  - on Last pull: the pull's summary, grey.
- **The first-time hint**: while the chosen mob has nothing set at all, one small grey line closes the list:
  "Click a line to give it a call, like Interrupt. It warns you 5 s before."
- Nothing learned yet: the right side is one grey line, "Nothing here yet. Fight a mob or a boss: it shows here
  after the fight."

## 9. Options

Options (bottom left) turns the window into the game's Settings in small: the left column lists four groups in the
mob rows' own shape (a name and one grey line saying what is inside), the right side shows the chosen group, six
lines at most, nothing scrolls. Back (bottom left) returns to the log; so does `/ccombat`.

Left: the word Options at (18, 28) in the large font; the groups from y 58, rows of 200 x 32 like the mobs'; Back at
(12, 446), 76 x 22. Right: the group's name at (226, 28), the addon's version small grey at the right edge, a divider
at y 54; then lines 28 high from y 60: a label at x 226 with its menu button at x 376, or a tick box at x 222 with
its label.

| Group (grey line) | Lines |
| --- | --- |
| Overlay (The casts, and what comes next) | Show it [Always / In dungeons and raids / Boss fights only / Never] 250 · Whose casts [My target, focus, bosses and elites / Everything nearby] 250 · Casts at once [3 / 5 / 8] 60 · tick Instant casts too · tick What comes next, for a mob met before · tick Locked in place, and beside it the button Show a sample |
| Warnings (Sound, my role, raid chat) | tick A sound with a warning · My role [What the game says / Tank / Healer / Damage dealer] 160 · sub-heading "In raid chat, as leader or assistant" · What is said [Lines with a call, and phases / My own events and phases / Everything on the timeline] 250 · In a raid, as [Raid chat / Raid warning] 120 · Between two lines [No gap / 3 s / 5 s / 10 s] 80 |
| Sharing (Timelines to and from my group) | tick Take timelines my group sends me · tick Follow my leader's timeline over my own · tick Send my timelines by themselves · tick Send what my game saw of a boss pull to my raid's leaders · button Forget 3 received timelines (shown when there are any) |
| General (Minimap button, forgetting) | tick Minimap button · tick A chat line after a fight that taught something · button Forget everything learned (asks first) |

Every shipped option is here; "Move the overlay / Lock the overlay" became the tick "Locked in place".
`/ccombat options` opens this view, as shipped.

## 10. Where each function lives

Clicks are counted from the window just opened on the mob (it opens on the Timeline tab of the mob last fought).

| # | Function | Where | Clicks |
| --- | --- | --- | --- |
| 1 | An ability's facts | How often, damage, school, AoE on its line; deadly and interruptible as flags; the rest on the first line of the open line | 0; the rest 1 |
| 2 | On or off the timeline | Open line, Take it off; under "Not on the timeline", Put it back. Shown by the bar it sits under | 2 |
| 3 | The call | Open line, Call, the call. Shown at the right of the line | 3 (2 with a right-click) |
| 4 | Whom it is for | Open line, For, the choice; in turn: one tick a member. Shown under the call | 3; a turn of three 5 |
| 5 | Own name, icon, note, spell id | Open line, Name, icon, note, then type | 2 |
| 6 | Events of your own | Add event on the bar it belongs under, type, Enter or Add. Change: open its line. Remove: open, Remove | add 1 or 2; change 1; remove 2 |
| 7 | Phases | Add phase on "From the pull". Change: click its bar. Remove: bar, Remove. Rhythm inside each phase: the lines under its bar | add 4 to 6; change 1; remove 2 |
| 8 | Warn me, chat, how early | The band | 1, 1, 2 |
| 9 | Send, its state, by itself | Band: Send to raid; the line above it says the state and whether it goes by itself (set in Options, Sharing) | 1; state 0; setting 3 |
| 10 | The leader's timeline runs instead | The tab line, one line at the right of the tabs | 0 |
| 11 | A received timeline, boss not met | Its row in the list ("Timeline from Orren"); its page read-only | 1 |
| 12 | Last pull | The tab. A cast: open, Call, the call. A mark, enemies, damage with no cast: open, Add | 1; a call 4; an event 3 |
| 13 | Forget this mob | Forget this one, bottom left, then Yes | 2 |
| 14 | The mobs, search, filter | Left column | 0; filter 2 |
| 15 | Options | Options, the group, the control | 3 (Overlay 2) |
| 16 | Damage meter notice | The strip under the title | 0; Turn it on 1 |

## 11. Removed or merged, and why

| Shipped | Now | Why |
| --- | --- | --- |
| Abilities view and Timeline view | one list | They were two pictures of the same lines; the call was set in one and read in the other |
| The editor at the bottom, three shapes | each line's controls under the line itself | What is being changed is the line the controls hang from; no mode to guess |
| Edit, Remove and Action buttons on every row; the tick with a tooltip | no buttons on rows; click the line | The list reads as a plan; one way to change anything |
| The call set in three places | one menu, the line's own, reached the same way from the timeline and from a cast of the last pull | |
| The event's phase menu | the bar whose Add event was pressed | One control less; where you click is where it goes. The cost: to move an event to another phase, remove it and add it there |
| "For" menu: every member listed twice | one list: a role, or members ticked, one or several | Half the length; one member is a turn of one |
| Warn me, chat, how early, Send, By itself in the list's band, beside Add event | the band at the bottom; Add event and Add phase on the bars | What is about the whole timeline is apart from what builds it |
| "By itself" tick beside Send | Options, Sharing; the band says the state | One home for a setting that is the same for every timeline |
| Five buttons in a row (three views, Forget this one, Options) | two tabs; Forget this one and Options at the bottom left | The row mixed views of the mob, an action on the mob and the window's settings |
| Four filter buttons | one menu button that shows its value | Three controls fewer; the choice is still on screen |
| Options: one scrolling column | four groups, listed as the game's Settings lists its own | Nobody reads twenty lines to find one |
| Two lines of small text under the name | two lines at the name's right | The list starts 26 higher |
| "no steady timer (12-40 s)", "first at 1:02" on the line | "12-40 s apart"; the time column | The line's facts stay under 60 letters |
| Abilities grouped under each creature of a council | the caster's name leads the facts | A timeline is ordered by time |
| The chat tick shown while alone | shown only in a group, to those who may speak; its value is kept | Alone it has nobody to tell |

## 12. The three weakest points

1. **A line does not say it opens, and a call is three clicks.** At rest a line is text: no button, no sign. A
   player learns it from one grey line shown only while a mob has nothing set, from the light under the mouse and
   the tooltip's last lines, and from the habit of the game's own lists (Reputation, Skills, the quest log open a
   row the same way). Giving nine abilities a call is 27 clicks, 18 with the right-click. A menu button for the call
   on every line would make it two clicks and was drawn: thirteen red buttons of 124 px down the right edge crowd
   the names and make a form of the plan, so it was left out.
2. **The list is long.** Two lines a row means the worst boss is about three windows of scrolling; an ability cast
   in three phases is three lines that share one call, so a change in one changes the other two; Add phase is at the
   top of the list while the new phase appears at its end (the list scrolls to it).
3. **"For" in a full raid, and two things that cost more than before.** With 25 members the menu is a long ticked
   list that scrolls; the order of a turn is the order of ticking, so changing who goes second means unticking and
   ticking again. An event cannot be moved between phases. Options take the left column over, so the log is not in
   sight while they are open.

## 13. Notes for building it

- Widgets used: the frame, `UIPanelButtonTemplate` (22 high), `UICheckButtonTemplate` (24), `InputBoxTemplate`,
  `SearchBoxTemplate`, `UIPanelScrollFrameTemplate`, `MenuUtil.CreateContextMenu` with radio, checkbox, title and
  divider lines (a checkbox line returns `MenuResponse.Refresh` to stay open), the tooltip, `StaticPopup`. No drag,
  no slider, no dropdown list in place, no multi-line box. Rows and bars are plain frames with a colour texture
  behind them (bar: 0.14, 0.12, 0.10 with a 1 px edge 0.30, 0.27, 0.21; open panel: 0.13, 0.105, 0.08 with a 1 px
  edge 0.42, 0.35, 0.23) and the shipped white highlight under the mouse.
- Textures the client already has (checked in research/wow-ui-source, branch forever): role icons
  `roleicon-tiny-tank`, `roleicon-tiny-healer`, `roleicon-tiny-dps` (PlayerFrame.lua); the Journal's flags
  `icons_16x16_deadly`, `icons_16x16_interrupt` (Blizzard_EncounterJournal.lua; ask `C_Texture.GetAtlasExists`
  first and leave the flag out when it is missing, the words are in the open line); the alert icon
  `Interface\DialogFrame\UI-Dialog-Icon-AlertNew`; the menu buttons' arrow `Interface\MoneyFrame\Arrow-Right-Up`
  turned to point down and tinted gold. The flags and role icons in the mocks are sketches of these.
- Text: no character outside the game font's Western set. The middle dot and ">" are in it; arrows, ticks and
  flags are textures.
- Fonts: names and bar titles `GameFontNormal`; times, calls, tick and option labels `GameFontHighlight`; whom and
  menu values `GameFontHighlightSmall`; facts the same small font coloured (0.66, 0.64, 0.60); "No call", "No
  event" and hints `GameFontDisableSmall`.
- The list is one pool of rows (24 high on Last pull; 34, 47 or 60 on the timeline), a pool of bars, and one frame
  of controls that is re-anchored under the open line and laid out for an ability, an event or a phase. Heights are summed on every
  refresh (the mock client does not lay out).
- Limits that keep text from being cut: an event's name 40 letters, a phase's name 16, your own name for an ability
  26 (shipped: 60), a note 60 (shipped: 80).
