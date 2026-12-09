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
harness.lua). `parked/` holds work that is not loaded (Signals.lua: debuffs, boss emotes, tank swaps as triggers).

| `python3 -I tools/cutecombat/render.py` | the page's picture, mock.html to addons/cute/img/combat.webp (headless Chrome) |
| `python3 tools/cutecombat/make_logo.py` | its emblem, Cute's girl on a storm-violet aura, from Cute's art (not with -I: Pillow, numpy, scipy) |

In the game: `/ccombat` (the log), `/ccombat options`, `/ccombat move` and `/ccombat lock` (the overlay),
`/ccombat meter` (turns on the game's own damage meter, which names the spells), `/ccombat test` (a sample on the
overlay, to look at it and place it), `/ccombat phase` (the next phase of a timeline
that begins by hand), `/ccombat mark [name]` (a mark at this moment of
the fight; both also as key bindings, Bindings.xml), `/ccombat diag`, `/ccombat errors`.

Files: Group, Join, Learn, Melee and Plan hold no client calls (the engine). Runs keeps the log of pulls (a dungeon
or raid run's Pull 1, 2, 3, a zone's last fights). Watch times enemy casts, Hits records
UNIT_COMBAT, Meter reads C_DamageMeter after a fight, Fight runs a pull from start to join and the timeline's clock,
Warn shows and says a timeline's warnings. Strip (the overlay), Window (the log, timelines, options), Minimap and Diag
are what shows.
