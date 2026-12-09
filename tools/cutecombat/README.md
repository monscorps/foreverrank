# Cute Combat

Learns what a mob or boss does from watching it: damage, how often, AoE or not, damage type. Nothing is preloaded.
Design: docs/superpowers/specs/2026-12-09-cute-combat-design.md.

| Command | Does |
| --- | --- |
| `luajit tools/cutecombat/harness.lua` | the mock client's scenarios; must end with OK |
| `python3 -I tools/cute/build.py` | packs addons/cute/CuteCombat.zip beside the others and checks the zip is the tree |

The version lives in CuteCombat.toc and Core.lua's K.version (build.py checks they agree).

In the game: `/ccombat` (the window), `/ccombat move` and `/ccombat lock` (the strip), `/ccombat strip` (strip on or
off), `/ccombat diag` (what the client let it read in the last fight), `/ccombat errors`.

Files: Group, Join and Learn hold no client calls (the engine). Watch times enemy casts, Hits records UNIT_COMBAT,
Meter reads C_DamageMeter after a fight, Fight runs a pull from start to join. Strip, Window and Diag are what shows.
