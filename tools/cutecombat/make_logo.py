#!/usr/bin/env python3
"""Cute Combat's emblem (the owner, 2026-12-09: "a distinct cute icon thats different than the other 2"): Cute's girl
in front of a storm-violet aura. Cute's own disc is dark teal and Cute Auras' is rose; this one runs from a near-black
indigo at the ring through violet to a pale lightning blue, so the three buttons read apart side by side on the
minimap. (An ember orange was tried first: at 28 px it ran into her auburn hair and the gold ring.)

  python3 tools/cutecombat/make_logo.py
      (tools/cute/Cute/art/logo.png -> tools/cutecombat/CuteCombat/art/logo.png)

It is Cute Auras' recipe (tools/cuteauras/make_logo.py: find the teal disc, un-mix its soft edge, paint the aura,
lift the clipped letters, cut round) with another colour ramp, so her face, hair and clothes keep their exact pixels.
Needs Pillow, numpy and scipy (the user site-packages, so no -I: it reads only our own art). Deterministic.
"""
import importlib.util
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
SRC = os.path.join(ROOT, "tools", "cute", "Cute", "art", "logo.png")
OUT = os.path.join(HERE, "CuteCombat", "art", "logo.png")

# dark to light: the ring's near-black indigo, deep violet, storm violet, a pale lightning blue never quite reached
STORM = [
    (0.00, (10, 6, 30)),
    (0.18, (28, 16, 78)),
    (0.40, (62, 40, 150)),
    (0.62, (112, 92, 226)),
    (0.82, (170, 170, 255)),
    (1.00, (226, 232, 255)),
]


def main():
    recipe = os.path.join(ROOT, "tools", "cuteauras", "make_logo.py")
    argv = sys.argv
    sys.argv = [recipe, SRC, OUT]
    try:
        spec = importlib.util.spec_from_file_location("cuteauras_make_logo", recipe)
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        mod.STOPS = STORM
        mod.gradient_map.__defaults__ = (STORM,)
        mod.main()
    finally:
        sys.argv = argv
    print("wrote", OUT)


if __name__ == "__main__":
    main()
