# Cute Combat window, final design: "One list, one button a line"

Built from the top-ranked proposal ("firsttime"), with every defect the three judges found in it fixed, and four
grafts: the in-place "Add a reminder" of the Last pull (minimal), bars that carry their own "Add a reminder" and one
band for the whole timeline (native), "Add a phase" as one menu pick and a "still comes" line in place of echo rows
(leader), Options as folding groups that say where they stand (leader).

Pictures, all drawn 1:1 from the numbers below by `build.py` (`render.sh` renders, `check.py` measures):

| File | State |
| --- | --- |
| `mock.png` | The main view, worst case (9 abilities on the timeline, one taken off, 3 never timed, 4 reminders, 3 phases; longest names), a reminder being changed |
| `mock2.png` | A mob met once: one ability, nothing set, the damage-meter notice |
| `mock3.png` | Last pull, one line being made a reminder where it stands, one line already "on your timeline" |
| `mock4.png` | Options, one group open |
| `mock5.png` | The end of the worst case: a phase being changed, a line taken off, "Not timed" |
| `mock6.png` | An ability being changed; the line that says the leader's timeline runs |
| `mock7.png` | The same with its For menu open (three 12-letter members in turn) |
| `mock8.png` | "Add a phase": the one menu |
| `mock9.png` | A timeline the leader sent for a boss not fought yet (read only) |
| `mock10.png` | `mock2` after one click on "Add a call" |
| `mock11.png` | The end of the worst case at rest: a phase bar on two lines, "Still comes" |

## 1. The idea

1. **A mob has one list**, in the order of the fight. A line is something that happens: an ability the game learned,
   or a reminder of your own. The Abilities view, the Timeline view and the editor panel are gone.
2. **A line has one button.** It reads "Add a call" in gold until the line has a call, then the call in white. That
   is the whole act of building a timeline, and the empty button is its own instruction.
3. **Everything else about a line is behind its cog, and is changed where it stands.** The line grows: its name
   becomes a box, its "for ..." words a button, a reminder's time a box. Nothing jumps to another view, no panel
   changes meaning, one thing is set in one place.
4. **Bars cut the list into stretches of the fight** ("From the pull", then a bar a phase). A bar carries
   "Add a reminder": the bar you press is the stretch it is counted from.
5. **What belongs to the whole timeline is one band under the list**, apart from it: Warn me, how early, Say it in
   raid chat, the state of sending, Send.
6. **Two kinds of button, never mixed.** Gold words: it does something. Small white words and a small arrow: it
   holds a choice and opens the game's menu. ("Add a call" is the second kind with nothing chosen: gold, arrow.)

Words in the window: a **call** is the shipped "action" (`act`); a **reminder** is one of your own events
(`plan.events`); **for** is the aim (`aim`); a **phase** is a phase.

## 2. The window

720 x 480, `BasicFrameTemplateWithInset`, title "Cute Combat". Coordinates are from the window's top-left corner.
`N` is 26 while the damage-meter notice shows, else 0: everything marked `+N` moves down by it and the two lists lose
`N` px of height.

| Part | x | y | w x h | Widget and words |
| --- | --- | --- | --- | --- |
| Notice (function 16; only while the game's meter is off) | 10 | 27 | 700 x 24 | a gold-edged strip: "!" at x 16, small text at x 36 "The game's damage meter is off: spells stay unnamed and mobs that only melee are not told apart." (543 px of 578), button **Turn it on** at x 622, 84 wide |
| Search | 14 | 30+N | 116 x 20 | `SearchBoxTemplate` |
| Filter | 134 | 29+N | 62 x 22 | value button: **All** / **Bosses** / **Elites** / **Mine** |
| Mob rows | 12 | 58+N, one every 34 | 184 x 32 | clickable rows: name (small, gold) at +3, under it at +17 small grey "Boss, 6 pulls, your timeline" / "Elite, 14 fights" / "22 fights" / "Timeline from Orren". The chosen one tinted pink. A scroll bar at x 194 only when they do not fit (rows then 170 wide) |
| Options | 12 | 446 | 68 x 22 | button; lit with a gold line under it while Options shows |
| Forget this one | 84 | 446 | 112 x 22 | button; hidden while Options shows |
| Divider | 211 | 30+N to 470 | 1 | |
| Mob name | 226 | 30+N | 460 | `GameFontNormalLarge`, one line |
| Who and where | 226 | 53+N | 460 | one small line: "Boss, Elemental · 6 pulls, 24:10 watched · Emberdeep, The Cinder Hall · Volcanic" (kind, creature type or level, white; place and biome, grey). Too long: the place is cut with "..." |
| Timeline, Last pull | 226, 304 | 70+N | 74, 76 x 22 | the two views. The shown one: `LockHighlight`, white words, and a 2 px gold line under it (y 93+N) |
| Add a phase | 590 | 70+N | 96 x 22 | button, opens one menu (4.6). Timeline view of your own timeline only |
| Leader's line (function 10) | 226 | 98+N | 460 | one small pink line, only when it applies; the list then starts 16 px lower |
| The list | 226 | 98+N to 425 | 460 x (327-N) | `UIPanelScrollFrameTemplate`; its bar at x 692, shown only when the list does not fit |
| Rule | 226 | 428 | 460 x 1 | |
| State line | 226..686 | 431 | right-aligned | small grey, one line (5.3) |
| Warn me | 222 | 445 | 24 + label | tick (`plan.warn`) |
| 5 s before | 300 | 446 | 92 x 22 | value button: 3 / 5 / 8 / 10 s before (`plan.lead`) |
| Say it in raid chat | 402 | 445 | 24 + label (to x 534) | tick (`plan.chat`); only for those who lead or assist the group they are in; "Say it in party chat" in a party |
| Send to raid | 590 | 446 | 96 x 22 | button; only for those who may send; "Send to party" in a party |

Controls on screen at rest, list rows aside: 11 for a raid leader (Search, filter, Options, Forget this one,
Timeline, Last pull, Add a phase, Warn me, 5 s before, Say it in raid chat, Send to raid), 9 for a player alone.
Shipped: 17.

### Buttons

| Kind | Build | Looks |
| --- | --- | --- |
| Does something | `UIPanelButtonTemplate`, `GameFontNormal`; inside the lists `GameFontNormalSmall` ("Add a reminder") | gold words, centred |
| Holds a choice ("value button") | `UIPanelButtonTemplate`, `GameFontHighlightSmall`, text left-aligned at 8 px, a 9 px gold arrow texture 6 px from its right edge; 28 px of its width are not for text | small white words and an arrow; its click opens `MenuUtil.CreateContextMenu` |
| Holds a choice, none made | the same with `GameFontNormalSmall` | "Add a call" in gold, with the arrow |
| Cog | a 22 x 22 `Button`, the game's gear texture 18 px in its middle, `ButtonHilight-Square` on hover | soft gold; while its line is open: bright, `LockHighlight` |
| Tick | `UICheckButtonTemplate` 24 x 24, label `GameFontHighlightSmall` 2 px right of it | |
| Box | `InputBoxTemplate` 20 high; a grey hint (`GameFontDisableSmall`) while empty | |

## 3. The Timeline view (the main and default view)

### 3.1 What is in the list, top to bottom

1. The bar **From the pull**, then its lines.
2. A bar for each phase, in the order they were made, then its lines.
3. The plain bar **Not timed** (only when it has lines): melee and damage with no cast.

An ability has **one line**, in the first stretch of the fight it was seen in (`a.first` puts it under "From the
pull", else the first phase that has `a.ph[id]`). Where a later phase has its own rhythm for it, that phase's bar says
so in words ("Still comes: ..."); there are no second lines for it. A reminder sits under the bar it is counted from.
Under a bar: by time, then by name; lines with no time last. A line you took off the timeline stays where it was, as
one grey row.

### 3.2 The columns: every row of both lists is 460 px

| Piece | x | Width | Notes |
| --- | --- | --- | --- |
| Time | 0 | 44 | right-aligned, `GameFontHighlight`: "1:02"; inside a phase "+0:12" ("+10:30" is 40 px); blank when not known |
| gap | 44 | 4 | |
| Icon | 48 | 24 | 24 x 24 at y 6 (an ability); 18 x 18 at x 51, y 3 (a reminder, a grey row, a Last pull line) |
| gap | 72 | 6 | |
| Name | 78 | 214 | `GameFontHighlight`, 32 characters. "Summon Shadowfiend Parasite" is 178 px |
| gap | 292 | 6 | |
| The line's button | 298 | 136 | value button, 22 high at y 0. "Damage reduction" is 90 px in 108 |
| gap | 434 | 4 | |
| Cog | 438 | 22 | 22 x 22 at y 0 |
| **Sum** | | **460** | 44 + 4 + 24 + 6 + 214 + 6 + 136 + 4 + 22 |

**The small lines** run under the name from x 78 to 460 (382 px, 68 small characters), `GameFontDisableSmall`, word
wrap on, three lines at most, 12 px a line. Each fact keeps its words together (no-break spaces inside a fact), so a
line breaks only at a " · ".

### 3.3 The rows at rest

**An ability** (36 px; 48 with a second small line)
- y 4: time, name (white). y 0: its button, its cog. y 6: icon.
- y 23: the small line: **for whom** first, in teal, only when it is not everyone ("for Healers", "for Thistlewhisk >
  Marrowgrinde > Underbramble": 46 characters, 258 px), then **the facts** in grey, joined by " · ", in this order:
  your note (white) · the game's name if you renamed it · in a fight against several named creatures, the one that
  casts it (`a.src`) · damage and school ("3100-3400 Fire") · "AoE (25 hit)" or "single target" · the rhythm ("every
  19 s", "every 17-21 s", "no steady timer (8-30 s)", "seen once", "seen 3 times") · how it is cast ("3 s cast", "4 s
  channel", "instant") · "not interruptible" or "interrupted 2x" · "deadly" (red) · "avoidable". The first use is the
  time column; when it is a range the facts add "first at 1:00-1:05".
- An ability the game could not name is called "Unnamed 2 s cast" (its facts skip the cast length), with the "?" icon.
- Height: 23 + 12 a small line + 1, 36 at least. A 1 px faint line under every row.

**A reminder** (36 px; 50 when its name takes two lines)
- The same columns. Icon: the note (`INV_Misc_Note_01`), 18 px. Name in pink, `GameFontHighlight`; a name over 214 px
  wraps to a second line (40 characters are two lines), never cut.
- The small line: "for Tanks" (teal) · "once" or "every 60 s" (grey).

**A bar** (a band 28 px high, 4 px under the row before it and 3 px over the next: 35 px in all)

| Piece | x | Width | Notes |
| --- | --- | --- | --- |
| pad | 0 | 6 | |
| Name and how it begins | 6 | 286 | name `GameFontNormal` (gold, 20 characters at most), then small grey " · begins when Cinder Shell is cast". When the two are over 286 px together, "begins ..." goes to a second small line (band 37 px; `mock11.png`) |
| gap | 292 | 6 | |
| Add a reminder | 298 | 136 | button, small gold words, at y 3 of the band |
| gap | 434 | 4 | |
| Cog | 438 | 22 | a phase's bar only |
| **Sum** | | **460** | 6 + 286 + 6 + 136 + 4 + 22 |

- "From the pull": Add a reminder, no cog. A phase: both. "Not timed · no cast to go by": a plain grey band, neither.
- How a phase begins, in words: "begins at 6:00", "begins when Cinder Shell is cast", "begins when enemies appear",
  "begins when the boss frames change", "begins by hand: /ccombat phase, or its key".
- **Still comes** (inside the band, under its first line, x 6 to 454, small grey, wrapped, 12 px a line + 5):
  the abilities whose own line is under an earlier bar and that come again in this phase, with what was learned
  inside it: "Still comes: Shadow Bolt Volley at +0:05, every 12 s · Flame Wave every 14 s". No controls, no click:
  their call is on their own line.

**A line taken off the timeline** (24 px): time, 18 px icon (dimmed), name, all grey; in the button's place the small
grey words "off the timeline" at x 306; cog.

**A line under "Not timed"** (36 px or 48): 24 px icon, name (soft white), the facts; no time, no button; cog.

**Clicks on a row at rest**
- Its button: the call menu (4.1). The choice is kept at once (`P.SetAbility(m, a, "act", v)` /
  `P.UpdateEvent`). The first change to a timeline turns "Warn me" on, as now (`P.Touch`).
- Its cog: the line opens (3.4). One line is open at a time; opening one closes the other and the list keeps the
  clicked line where it is on screen (the scroll is corrected by the height that closed above it).
- Add a reminder (on a bar): a new reminder opens as the first row under that bar (3.4), counted from that bar.
- Nothing else on a row is clickable. Hovering an ability shows the spell's own tooltip, as now.

### 3.4 A line being changed (the line itself, grown; pink tint and a 1 px pink border)

Menus and ticks are kept at once. A box is kept on Enter, on Tab and when the line closes; Esc puts its old text
back. The line closes on Done, on Enter, on its cog, when another line opens and when another mob or view is chosen.
A value the engine refuses keeps the line open and adds one small red line under its fields with the engine's own
words ("A time like 1:20 or 80.", "A spell id like 12345, or item 12345.", "No spell 12345.").

**A reminder, 106 px** (`mock.png`; being made: `mock3.png`)

| Row | Contents (x) |
| --- | --- |
| 1, y 0 | time box 0..46 (hint "0:00"; typed without the "+") · note icon 51 · name box 73..292 (219 wide, 40 letters, hint "What to call it") · its button 298 · cog 438, lit. 46 + 5 + 18 + 4 + 219 + 6 + 136 + 4 + 22 = 460 |
| 2, y 27 | "For" (78) · value button at 100, as wide as its words (6.1 px a letter + 32; 100 px at least, 360 at most; three 12-letter names in turn are 289) |
| 3, y 53 | "Counted" (78) · value button 126..296 "from the pull" / "from Phase 2" (4.5) · "then every" (304) · box 368..408 · "s" (412). An empty "then every" is once |
| 4, y 79 | **Remove** 78..144 · **Done** 400..460 |

A new reminder is the same row with **Cancel** and **Add** in place of Remove and Done. The cursor starts in the time
box (Tab: time, name, then every); it is added when Add or Enter finds a name and a time, takes its place by time, and
is nothing until then. Remove asks nothing.

**An ability, 127 px** (`mock6.png`; +12 for each further facts line)

| Row | Contents (x) |
| --- | --- |
| 1, y 0 | time · icon · name box 73..292 (30 letters): it holds the name shown; change it and that is your name for it, empty it and the game's name is back · its button · cog, lit |
| 2, y 27 | "For" (78) · value button at 100, as in a reminder |
| 3, y 54 | the facts, without "for" and without the note |
| 4, +18 | "Icon" (78) · box 106..234, hint "spell id or item 123" · "Note" (246) · box 278..460 (80 letters). For an ability the game could not name the first label is "Spell id" (box 128..256, Note box 300..460): the id gives it that spell's name, icon and tooltip (`L.Tie`) |
| 5, +26 | tick **On the timeline** (74) · **Done** 400..460 |

Unticking "On the timeline" makes it the grey row at once (the line stays open); ticking puts it back.
A line under "Not timed" opens with rows 1, 3, 4 and Done only (no button, no For, no tick): 100 px.

**A phase** (its bar, 28 px taller; `mock5.png`)

| Row | Contents (x) |
| --- | --- |
| 1 | name box 2..152 (20 letters) · Add a reminder 298 · cog 438, lit |
| 2, +28 | "begins" (6) · value button at 46, as wide as its words, 280 at most ("when Summon Shadowfiend Parasite is cast" is 276), the same choices as 4.6 as radio lines · when it begins at a time: a time box 46 wide, 6 px right of it · **Remove** 330..396 · **Done** 400..460 |

Remove asks only when the phase holds reminders: "Remove Phase 2? Its 2 reminders go with it." After any change to
a phase the last pull is learned again stretch by stretch (`W.Relearn`), so lines may move to another bar.

## 4. Menus (the game's context menu; a choice is kept at once)

1. **A line's button**: title "What to do when it comes"; radios **No call**, Move, Group up, Spread, Dispel, Stop
   casting, Turn away, Taunt, Damage reduction, Potion, Interrupt, Heal, Adds (`mock10.png`).
2. **For** (`mock7.png`): title "Who it is for"; radios Everyone, Tanks, Healers, Damage dealers; divider; title
   "Members: one, or several in turn"; one tick line a member. One ticked: it is for that member (`p:Name`). Several:
   they take it in turn in the order ticked (`r:a,b,c`), and each ticked line ends with its turn in gold ("1st",
   "2nd", "3rd"). Those in the turn come first, in their order, then the group by name (and anyone chosen who is not
   here now); the list keeps its order while the menu is open. A radio clears the ticks, a tick clears the radio.
   The menu stays open while ticking (`MenuResponse.Refresh`); past 12 names it scrolls (`SetScrollMode`).
3. **5 s before**: radios "3 s before", "5 s before", "8 s before", "10 s before".
4. **Filter**: radios "All", "Bosses", "Elites and bosses", "With my timeline".
5. **Counted** (a reminder): radios "from the pull", then "from " and each phase's name.
6. **Add a phase** (`mock8.png`): title "The new phase begins"; lines "at a time", "when enemies appear", "when the
   boss frames change", "by hand: /ccombat phase, or its key"; divider; title "when this is first cast"; one line for
   each ability that can be timed. The pick makes the phase at once, named "Phase 2", "Phase 3"... (`P.AddPhase`),
   after the last phase; the list scrolls to its bar. Only "at a time" opens the bar, the cursor in its time box, with
   Cancel and Add. Its name is changed from its cog.

## 5. Around the list

### 5.1 The toolbar row
**Timeline** and **Last pull** choose the list. **Add a phase** is 4.6. In the Last pull, the pull's summary stands
in the place of "Add a phase", right-aligned, small: "Wipe after 4:12 · 9 deaths · with what 6 others saw" ("Kill",
"Fight"; 298 px of room).

### 5.2 The band: the whole timeline (functions 8 and 9)
It stays the same in both views. **Warn me**: your own warnings. **5 s before**: how early. **Say it in raid chat**:
the lines are also said in the group's chat (what and how: Options, Raid chat). **Send to raid**: sends now
(`K.Share.Send`).

### 5.3 The state line (small, right-aligned above Send; 460 px of room)

| When | Words |
| --- | --- |
| may send, never sent | "Not sent yet" |
| changed after the last send | "Changed since version 4" |
| on its way | "Version 5 is on its way" |
| the game takes no addon messages now | "Version 5 waits: the game takes no messages right now" |
| out | "Version 4 went out 0:12 ago" |
| refused | "Version 5 was refused. Send it again." (red) |
| timelines go by themselves (Options) | the first, second and fifth end with " · goes by itself after a change" |
| Send answered that it cannot | that answer, red, for 8 seconds |
| in a raid without lead or assist | "Only the raid's leader and assistants send a timeline. Yours still warns you." (no Send, no chat tick) |
| alone | nothing |

### 5.4 Other states
- **Your leader's timeline runs instead of yours** (function 10; `mock6.png`): one small pink line above the list,
  "Orren's timeline runs for this. Yours runs again once you change it." The list stays yours.
- **A received timeline for a boss not met** (function 11; `mock9.png`): in the mob list as "Timeline from Orren".
  Chosen: the line under its name reads "A timeline from Orren, version 2 · you have not fought this yet"; in place
  of the toolbar row one small pink line, "It runs on your screen from the pull. Orren changes it; you read it here.";
  the same rows with no buttons and no cogs (the call is small gold words at x 306, the rhythm is the small line);
  the band keeps Warn me and how early, which are yours. Forget this one forgets it.
- **Nothing learned yet**: the right side is one grey line, "Nothing here yet. Fight a mob or a boss: it shows here
  after the fight."
- **Forget this one**: the popup "Forget Pyrelord Vexa? What it taught and your timeline for it go." Yes / No.

## 6. The Last pull view (`mock3.png`)

The same columns (3.2), the cog's column empty. Lines are 22 px (36 with a small second line), 18 px icons.

| Line | Words (x 78) | In the button's column |
| --- | --- | --- |
| A cast, the first time that ability shows | its name, white ("x12" after it when several cast at once) | **that ability's own button**: the same call, the same menu, the same setting as on the timeline |
| The same ability again | its name, grey | its call as small grey words at x 306 |
| Your mark | "Your mark: stack on the star" / "Your mark", pink | **Add a reminder** |
| Enemies appeared, the boss frames changed | "4 enemies appeared", teal | **Add a reminder** |
| Raid-wide damage with no cast | "Fire damage, no cast seen", teal; small line "hit 14 of you for ~1200, 3 times over 6 s" | **Add a reminder** |
| Any of the three once it is a reminder of yours | the same | small pink words "on your timeline" |
| A phase began | a 20 px gold band: "Phase 2 began" | |
| A death | "Tove died · 3400 Fire", red | |
| The last line | small grey: "Mark a moment in a fight with /ccombat mark, or its key." | |

**Add a reminder** opens that very line as a new reminder (3.4, without a cog): its time filled in and counted from
the phase it fell in, its name filled in and selected ("Adds", "Boss change", "Fire damage", or the mark's words; an
unnamed mark: empty), Cancel and Add. After Add the line is itself again and reads "on your timeline" (a reminder of
yours within one second of it, in the same stretch); the view does not change. With no pull kept: one grey line, "No
pull kept yet. After the next fight with it, what happened shows here in order."

## 7. Options (`mock4.png`)

The Options button swaps the right side for one page; the mob list stays, choosing a mob or pressing Options again
leaves it. "Options" (large) at y 30, "Cute Combat 0.5.0" (small grey) at y 53, a rule at y 72, then five group
lines of 28 px from y 80: the game's plus/minus box (16 px, x 228), the group's name (gold, x 252) and, while it is
closed, one small grey line at x 330 (356 px, 63 characters) that says where its settings stand. One group is open at
a time (the last one opened is remembered); the largest is 134 px, so nothing scrolls. Inside: labels at x 252,
their value buttons at x 400, ticks at x 248, 26 px a line.

| Group | Closed, it reads (in this order; the parts in brackets only when on) | Open, it holds |
| --- | --- | --- |
| The overlay | "In dungeons and raids · 5 rows [· instants] [· what comes next]" | **Show it** [Always / In dungeons and raids / Boss fights only / Never] · **Cast rows** [3 / 5 / 8] · tick **Instant casts too** · tick **What comes next, for a mob met before** · buttons **Move the overlay** ("Lock the overlay" while it moves) and **Show a sample** |
| General | "Role from the game · sound [· chat line] [· minimap button]" ("no sound") | **My role** [What the game says / Tank / Healer / Damage dealer] · tick **A sound with a warning** · tick **A chat line after a fight that taught something** · tick **Minimap button** |
| My group | "Takes and follows timelines · sends by hand · keeps pulls" ("Takes timelines", "Takes no timelines"; "sends by itself"; "shares pulls") | tick **Take timelines my group sends me** · tick **Follow my leader's over my own** · tick **Send my timelines by themselves** · tick **Send what my game saw of a boss pull to my raid's leaders** |
| Raid chat | "Lines with a call, and phases · raid warning · 3 s apart" ("raid chat"; "no gap") | one small grey line "For the raid's leader and assistants: what \"Say it in raid chat\" says." · **What is said** [Lines with a call, and phases / My reminders and phases / Everything on the timeline] · **In a raid, as** [Raid chat / Raid warning] · **Between two lines** [No gap / 3 s / 5 s / 10 s] |
| Forgetting | "41 mobs and bosses learned · 3 timelines received" | buttons **Forget 3 received timelines** (hidden at 0) and **Forget everything learned** (asks: "Forget every mob and boss Cute Combat has learned, and your timelines for them?") |

## 8. Where each function lives

Clicks are counted from the open window with the mob already chosen (the newest is, on opening).

| # | Function | Where | Clicks |
| --- | --- | --- | --- |
| 1 | An ability's facts | The small line under its name; all of them, wrapped. First use: the time column | 0 |
| 2 | On or off the timeline | Its cog, tick "On the timeline". Off, it is a grey row in its place | 2 either way |
| 3 | An ability's call | The button on its line (the same button on its first line in the Last pull) | 2 |
| 4 | Whom a line is for | Its cog, "For", the choice. Shown at rest in teal, first on the small line | 3; three members in turn: 5 |
| 5 | Own name, icon, note, spell id | Its cog: the name box where the name stands, "Icon" (or "Spell id"), "Note" | 1, then typing |
| 6 | Reminders | Add: "Add a reminder" on the bar it is counted from; time, name, every; Enter. Change: its cog. Remove: cog, Remove | 1 + typing · 1 · 2 |
| 7 | Phases | Add: "Add a phase", the pick. Change (name, how it begins): its cog. Remove: cog, Remove. Rhythm inside a phase: the ability's own line under that bar, or the bar's "Still comes" | 2 (a timed one: + typing) · 1 · 2 (3 when it holds reminders) · 0 |
| 8 | Warn me, say it in chat, seconds before | The band | 1 · 1 · 2 |
| 9 | Send, its state, by itself | "Send to raid"; the state line; by itself: Options, My group, the tick | 1 · 0 · 3 |
| 10 | The leader's timeline runs | The pink line above the list | 0 |
| 11 | A received timeline, not met | In the mob list; read only | 1 |
| 12 | Last pull | "Last pull". A call from a line: its button. A reminder from a line: "Add a reminder", Enter | 1 · +2 · +1 |
| 13 | Forget this mob | "Forget this one" under the mob list, Yes | 2 |
| 14 | Mobs, search, filter | The left column | 0 · typing · 2 |
| 15 | Options | "Options" under the mob list; a group; the control | 1 · 2 · 3 |
| 16 | Damage meter notice | The strip under the title, only while it is off; "Turn it on" | 0 · 1 |

A raid leader's four jobs: a call 2 clicks; "Adds at 1:00 every 60 s" 1 click, typing and Enter (3 with its call, 5
with "for Tanks"); a phase that begins on an ability 2; send 1.

## 9. What happens to each control of the shipped window

| Shipped (Window.lua) | Now |
| --- | --- |
| Filter buttons All, Bosses, Elites, Mine | **merged** into one value button at the search box's right |
| Search box | **kept** (116 wide, left of the filter) |
| Mob rows | **kept**; creature type and level moved to the line under the mob's name |
| Mob name; "who" line; "where" line | **kept**; the two small lines merged into one |
| View button Abilities, and its view | **removed**: merged with Timeline into the one list |
| View buttons Timeline, Last pull | **kept**, in the toolbar row; the shown one underlined |
| View button Options | **moved** under the mob list |
| Forget this one | **moved** under the mob list; the same popup |
| Abilities row: icon, name, facts line, second line | **merged** into the line: icon, name, small line(s). The name is white (the school is a word in the facts) |
| Abilities row: tick "on the timeline" | **moved** into the open line: tick "On the timeline" |
| Abilities row: "Action" | **kept** as the line's one button ("Add a call" / the call) |
| Abilities row: "Edit" (jumped to Timeline) | **removed**: the line's cog opens it in place |
| Abilities view: a heading a creature (a council) | **removed**: the caster's name is a fact of the ability |
| Timeline: tick "Warn me" | **moved** to the band |
| Timeline: tick "Tell my group's chat" | **moved** to the band as "Say it in raid chat"; hidden unless you lead or assist |
| Timeline: "5 s before" | **moved** to the band |
| Timeline: "Add event" | **moved** onto every bar as "Add a reminder" |
| Timeline: "Add phase" | **kept** in the toolbar row as "Add a phase": one menu |
| Timeline: "Send to group" | **moved** to the band as "Send to raid" / "Send to party" |
| Timeline: tick "By itself" | **moved** to Options, My group: "Send my timelines by themselves"; the state line says when it does |
| Timeline: the note line (five meanings) | **split**: the state line (sending), the pink line above the list (the leader's runs), the pink line of a received timeline |
| Timeline row: time, "Action: name", "every 18 s" | **merged** into the line (the call is the button, the rhythm a fact) |
| Timeline row: "Edit" | **removed**: the cog |
| Timeline row: "Remove" (a reminder) | **moved** into the open reminder |
| Timeline row: "Remove" (an ability: took it off) | **merged** into the tick "On the timeline" |
| Timeline: phase heading with "Remove" | **kept** as a bar; Remove moved behind its cog. New: a phase can be renamed and changed |
| Timeline: an ability's read-only line inside a phase | **merged** into that bar's "Still comes" line |
| Timeline: "From the pull" heading | **kept** as a bar, now with "Add a reminder" |
| Editor panel (three modes), its title and red note | **removed**: each line grows in place; the red line shows under the open line |
| Editor: name box | **moved** to where the name stands (a reminder, an ability's own name, a phase) |
| Editor: time box, "Every (s)" box | **moved** into the open reminder: the time where it stands, "then every [ ] s" |
| Editor: phase button ("From the pull" / a phase) | **kept** in the open reminder as "Counted [from the pull]"; filled in by the bar pressed |
| Editor: action button | **merged** into the line's one button |
| Editor: "For: ..." button, with a radio list and a second tick list of the same members | **kept** in the open line as "For"; one list of members |
| Editor: "how a phase begins" button and "ability" button | **merged** into one menu ("Add a phase", and "begins" in the open phase) |
| Editor: "Icon: spell id" / "Its spell id" box; Note box | **moved** into the open ability: "Icon" / "Spell id", "Note" |
| Editor: Save, Cancel | **removed** for changes (kept at once; Done closes); **kept** as Add and Cancel while a reminder or a timed phase is being made |
| Last pull: the heading line | **split**: the summary in the toolbar row, the mark hint as the list's last line |
| Last pull row: "Action" | **kept** as the ability's own button, the first time it shows |
| Last pull row: "Make event" (jumped to Timeline) | **kept** as "Add a reminder", which opens in that line |
| Options: Show it, Casts at once, Instant casts too, What comes next, Move the overlay, Show a sample | **kept** in the group "The overlay" ("Casts at once" reads "Cast rows") |
| Options: What is said, In a raid as, Between two lines | **kept** in the group "Raid chat" |
| Options: A sound with a timeline's warning, A chat line after a fight, Minimap button, My role | **kept** in the group "General" |
| Options: Take timelines, Follow my leader's, Send what my game saw | **kept** in the group "My group" |
| Options: Forget N received timelines, Forget everything learned | **kept** in the group "Forgetting" |
| (new) | the damage-meter notice and "Turn it on"; the grey row of a line taken off; "Still comes"; a phase's cog |

## 10. The judges' findings on the starting design, and what was done

| Finding | Now |
| --- | --- |
| "Make a reminder" in the Last pull jumped to the Timeline | It opens in that line; the line then reads "on your timeline" |
| On and off the timeline in two places; a line taken off sank to the bottom | One tick in the open line; the line stays where it was, grey |
| A grey echo line a phase, which jumped the list when clicked | One "Still comes" line inside the phase's bar; nothing to click |
| For whom behind a 16 px cog; three long names did not fit the For button ("Thistlewhisk +2 in turn") | The cog is a 22 px button; For has a row of its own, 360 px at most; three 12-letter names are drawn at rest and open |
| A reminder's name sat 4 px under its time; its time showed twice while open | One baseline; the time is a box where it stood |
| The label "ability" hugged the open phase's border; two menus for one phase; 5 clicks | One menu; a phase is 2 clicks; the open phase has one "begins" button |
| Whole-timeline controls in two bands; Send beside the Add buttons; five buttons along the bottom | One band under the list; adding is on the bars and in the toolbar |
| Add buttons at the bottom, new lines at the top or the end | A reminder opens under the bar pressed; a phase is one pick |
| Timeline / Last pull told apart only by a brighter red | The shown one is also underlined in gold, its words white |
| Twenty options on one page, wrapped tick labels | Five folding groups; a closed group says where it stands |
| "Damage reduction" had no room at the game's widths; "counted from" could not hold a phase's name | Value buttons use the small font: 18 px to spare in 136; "from " and 20 letters fit in 170 |
| Two row layouts (with and without a time column) | One |
| Red buttons and three text colours a row | Small-font value buttons; the school is a word, not a colour; "for" shares the facts' line |
| Received timeline and the leader's line not drawn; the worst-case rotation not drawn | `mock9.png`, `mock6.png`, `mock.png` |

## 11. The three weakest points

1. **Whom a line is for is one layer down.** A role is 3 clicks (cog, For, the role), three members in turn 5, where
   a second button on every row would make it 2 and 4. That is the price of one button a line; a leader pays about
   one click more on each aimed line.
2. **The worst case is long.** 868 px of list in a 327 px view: two and a half windows of scrolling between pulls.
   A line is two rows of text because the facts stand beside the call; there is no compact mode.
3. **"Add a phase" is in the toolbar while the new phase lands at the end of the list** (the list scrolls to it),
   and after a phase is made the last pull is learned again, so lines can move under another bar. An ability that
   carries on into a later phase is words on that bar, not a line at its time there.

Smaller: a list cut by its frame shows half a row at its bottom edge; the order of a turn is the order of ticking
(to change who goes second: untick and tick); the time box holds 5 characters ("10:30") in sight; the mark hint is
the last line of the Last pull, out of sight until scrolled to.

## 12. Notes for the build

- Engine calls stay: `P.SetAbility(m, a, "act" | "aim" | "off" | "label" | "icon" | "note", v)`, `P.AddEvent`,
  `P.UpdateEvent`, `P.RemoveEvent`, `P.AddPhase`, `P.RemovePhase`, `L.Tie`, `W.Relearn`, `K.Share.Send`. New:
  `P.UpdatePhase(m, id, fields)` (name, how, at, k); a call that turns the game's damage meter on and one that says
  whether it is off; the time of the last send for "0:12 ago".
- One pooled row frame a kind (line, bar, grey row, log line). A row's height comes from its wrapped strings
  (`GetStringHeight`) plus the fixed parts above; rows are laid out top-down on each refresh. The open line's fields
  are one frame, made once and re-anchored into whichever row is open.
- Letter limits: a reminder's name 40, an ability's own name 30, a phase's name 20, a note 80, a time 6.
- `build.py` checks every text against the game's widths (6.6 px and 5.6 px a character), wraps where the game would
  wrap, and reports what does not fit: nothing now. `check.py` opens each page in Chrome and measures it: no boxes
  overlap, no text is cut, no button's words have under 4 px to spare, and the text is drawn at the game's widths or
  wider (6.2 to 6.9 px normal, 5.6 to 5.7 px small).
