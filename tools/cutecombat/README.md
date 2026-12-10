# Cute Combat

Learns what a mob or boss does from watching it: damage, how often, AoE or not, damage type. Nothing is preloaded.
Design: docs/superpowers/specs/2026-12-09-cute-combat-design.md.

| Command | Does |
| --- | --- |
| `luajit tools/cutecombat/harness.lua` | the mock client's scenarios; must end with OK |
| `python3 -I tools/cute/build.py` | packs addons/cute/CuteCombat.zip beside the others and checks the zip is the tree |

The version lives in CuteCombat.toc and Core.lua's K.version (build.py checks they agree).

The harness lays the window out (`layoutProblems`): controls on one another, cut texts, anything outside the window.
A report from a player is first reproduced against the shipped code, then kept as a scenario (the last sections of
harness.lua). `fixtures/db-<version>.lua` is what an older release saved (made by that release's own harness): each
is loaded into the current code, opened in every view and fought on. A default that changes needs a line in
`K.DB()`: what a release once wrote into saved settings stays there. `parked/` holds work that is not loaded (Signals.lua: boss emotes and tank swaps as triggers) and the
window's design (window-redesign/: four designs, the judges, the chosen spec).

| `python3 -I tools/cutecombat/window_pics.py [dir]` | pictures of every view of the window and of the two overlays in a fight, drawn from their real layout (the harness's rectangles); `--page` also writes the window and the overlays into mock.html |
| `python3 -I tools/cutecombat/render.py` | the page's picture, mock.html to addons/cute/img/combat.webp (headless Chrome) |
| `python3 tools/cutecombat/make_logo.py` | its emblem, Cute's girl on a storm-violet aura, from Cute's art (not with -I: Pillow, numpy, scipy) |

In the game: `/ccombat` (the log), `/ccombat options`, `/ccombat move` and `/ccombat lock` (the overlay),
`/ccombat meter` (turns on the game's own damage meter, which names the spells), `/ccombat test` (a sample on the
overlay, to look at it and place it), `/ccombat phase` (the next phase of a timeline
that begins by hand), `/ccombat mark [name]` (a mark at this moment of
the fight; both also as key bindings, Bindings.xml), `/ccombat diag`, `/ccombat errors`, `/ccombat report` (both and
this session's counts as text to copy: Options' "Copy a report").

Files: Group, Join, Learn, Melee and Plan hold no client calls (the engine). Runs keeps the log of pulls (a dungeon
or raid run's Pull 1, 2, 3, a zone's last fights). Watch times enemy casts, Hits records
UNIT_COMBAT, Auras the debuffs that land on the group (what UNIT_AURA says was just added, else a look at what the member has; in a fight only), Meter reads
C_DamageMeter after a fight, Fight runs a pull from start to join and the timeline's clock, Warn shows and says a
timeline's warnings. What shows: Strip (the two overlays), Look (the flat kit: Cute's colours, buttons, ticks, boxes,
lists), Window (the one list, the line opened in place, the last pull), Pages (the Tactic, a run's pulls, Options),
Minimap and Diag.

A window change is looked at before it ships: `window_pics.py` draws every view from the rectangles the addon itself
set, and the layout scenario must report nothing on anything else and no caption cut.
