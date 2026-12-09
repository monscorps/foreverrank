#!/usr/bin/env python3
"""Draws the final Cute Combat window as standalone HTML pages, at the game's sizes (720 x 480, 1:1).

  python3 -I build.py      -> mock.html ... mock9.html

Every position is a number from spec.md, so the pictures and the spec cannot drift apart. Widths are checked against
the game's own text metrics (6.6 px a character at the normal size, 5.6 px at the small one), not the browser's:
a text that would not fit in the game is reported, and lines are wrapped where the game would wrap them.
Every name is made up."""
import html
import math
import os
import re

HERE = os.path.dirname(os.path.abspath(__file__))
ICONS = "https://wow.zamimg.com/images/wow/icons/medium/%s.jpg"
NW, SW = 6.6, 5.6          # the game's average px per character: normal, small
WARN = []                  # texts that would not fit by those metrics

# the list's columns: every row of every list is 460 px wide and uses these
T_W = 44                   # time, right-aligned                  0..44
IC_X = 48                  # icon slot, 24 wide                  48..72
TX = 78                    # the name and the small lines        78..292 (the small lines run on to 460)
NAME_W = 214
BX, BW = 298, 136          # the line's one button              298..434
GX = 438                   # the line's cog, 22 wide            438..460
SMALL_W = 460 - TX         # 382

CSS = """
* { box-sizing: border-box; }
html, body { margin: 0; background: #0b0a0e; }
body { width: 760px; height: 520px; overflow: hidden; position: relative; }
.win { position: absolute; left: 20px; top: 20px; width: 720px; height: 480px; background: #14110f; border-radius: 4px;
  box-shadow: 0 6px 30px rgba(0,0,0,.6); font-family: "Friz Quadrata TT", "Friz Quadrata", Georgia, serif; color: #f5f5f5; }
.frame { position: absolute; left: 0; top: 0; width: 720px; height: 480px; border: 2px solid #6b5a3a; border-radius: 4px; pointer-events: none; z-index: 30; }
.title { position: absolute; left: 0; width: 720px; top: 0; height: 23px; background: linear-gradient(#3a2d1c, #241b10); border-radius: 4px 4px 0 0;
  border-bottom: 1px solid #6b5a3a; text-align: center; line-height: 23px; color: #ffd100; font-size: 13px; letter-spacing: .2px; }
.x { position: absolute; left: 699px; top: 4px; width: 16px; height: 16px; background: #7a1d14; border: 1px solid #c9a35a; border-radius: 2px;
  color: #ffd100; font: 11px/13px Arial, sans-serif; text-align: center; }
.a { position: absolute; white-space: nowrap; }
.t { font-size: 12.5px; line-height: 14px; letter-spacing: __TLS__px; }
.s { font-size: 10.5px; line-height: 12px; letter-spacing: __SLS__px; }
.L { font-size: 16px; line-height: 20px; color: #ffd100; letter-spacing: .2px; }
.cut { overflow: hidden; text-overflow: ellipsis; }
.gold { color: #ffd100; } .grey { color: #8a8a8a; } .pink { color: #ff99d6; } .teal { color: #80d1c7; } .red { color: #e05c54; }
.white { color: #f5f5f5; } .dim { color: #a8a8a8; }
.dot { color: #5c5c5c; }
.btn { position: absolute; height: 22px; line-height: 20px; padding: 0 4px; background: linear-gradient(#7a1410, #4e0c09);
  border: 1px solid #c9a35a; border-radius: 3px; color: #ffd100; font-size: 12.5px; letter-spacing: __TLS__px; white-space: nowrap;
  text-align: center; overflow: hidden; }
.btn.on { background: linear-gradient(#b0241d, #74140f); color: #fff; }
.btn.sm { font-size: 10.5px; letter-spacing: __SLS__px; }
.btn.val { text-align: left; padding: 0 20px 0 7px; color: #fff; font-size: 10.5px; letter-spacing: __SLS__px; }
.btn.val.ask { color: #ffd100; }
.btn.val::after { content: ""; position: absolute; right: 6px; top: 8px; border: 4px solid transparent; border-top: 5px solid #ffd100; border-bottom: 0; }
.under { position: absolute; height: 2px; background: #ffd100; border-radius: 1px; }
.cb { position: absolute; width: 15px; height: 15px; border: 1px solid #8a7a52; background: #1c1a16; text-align: center;
  color: #ffd100; font: 12px/13px Arial, sans-serif; }
.ed { position: absolute; height: 20px; line-height: 18px; border: 1px solid #5a5a5a; border-radius: 4px; background: #0b0b0b;
  color: #f5f5f5; padding: 0 5px; font-size: 12.5px; letter-spacing: __TLS__px; overflow: hidden; white-space: nowrap; }
.ed .ph { color: #6a6a6a; font-size: 10.5px; letter-spacing: __SLS__px; }
.ed.focus { border-color: #c9a35a; }
.ed.focus::after { content: ""; display: inline-block; width: 1px; height: 12px; background: #f5f5f5; margin-left: 1px; vertical-align: -2px; }
.ic { position: absolute; background-color: #3a3530; background-size: 118%; background-position: center; border: 1px solid #000; }
.gearb { position: absolute; width: 22px; height: 22px; border-radius: 3px; border: 1px solid transparent; }
.gearb.lit { background: rgba(255,209,0,.16); border-color: rgba(255,209,0,.55); }
.gearb svg { position: absolute; left: 1px; top: 1px; }
.pm { position: absolute; width: 16px; height: 16px; background: linear-gradient(#7a1410, #4e0c09); border: 1px solid #c9a35a; border-radius: 2px; }
.pm::before { content: ""; position: absolute; left: 3px; top: 6px; width: 8px; height: 2px; background: #ffd100; }
.pm.plus::after { content: ""; position: absolute; left: 6px; top: 3px; width: 2px; height: 8px; background: #ffd100; }
.search { position: absolute; height: 20px; border: 1px solid #5a5a5a; border-radius: 10px; background: #0b0b0b; color: #777;
  padding: 0 8px 0 22px; line-height: 18px; font-size: 10.5px; letter-spacing: __SLS__px; }
.search::before { content: ""; position: absolute; left: 7px; top: 4px; width: 7px; height: 7px; border: 1.5px solid #777; border-radius: 50%; }
.search::after { content: ""; position: absolute; left: 14px; top: 12px; width: 4px; height: 1.5px; background: #777; transform: rotate(45deg); }
.mob { position: absolute; height: 32px; }
.mob.sel { background: rgba(255,153,214,.18); }
.list { position: absolute; overflow: hidden; }
.inner { position: absolute; top: 0; width: 460px; }
.open { position: absolute; background: rgba(255,153,214,.09); border: 1px solid rgba(255,153,214,.34); border-radius: 2px; }
.band { position: absolute; background: linear-gradient(rgba(255,209,0,.11), rgba(255,209,0,.045)); border-top: 1px solid rgba(255,209,0,.42);
  border-bottom: 1px solid rgba(255,209,0,.10); }
.band.plain { background: rgba(255,255,255,.045); border-top-color: rgba(255,255,255,.20); border-bottom-color: rgba(255,255,255,.05); }
.sep { position: absolute; height: 1px; background: rgba(255,255,255,.055); }
.rule { position: absolute; height: 1px; background: rgba(107,90,58,.55); }
.track { position: absolute; width: 16px; background: #0c0b0a; border: 1px solid #2c261c; border-radius: 2px; }
.arrow { position: absolute; left: -1px; width: 16px; height: 16px; background: linear-gradient(#5a4a2c, #33291a); border: 1px solid #8a7a52; border-radius: 2px; }
.arrow::after { content: ""; position: absolute; left: 3px; top: 5px; border: 4px solid transparent; }
.arrow.up::after { border-bottom: 5px solid #ffd100; border-top: 0; top: 4px; }
.arrow.down::after { border-top: 5px solid #ffd100; border-bottom: 0; }
.thumb { position: absolute; left: 1px; width: 12px; background: linear-gradient(90deg, #8a7a52, #c9a35a, #8a7a52); border-radius: 2px; }
.notice { position: absolute; background: rgba(255,209,0,.07); border: 1px solid rgba(255,209,0,.38); border-radius: 3px; }
.bang { position: absolute; width: 14px; height: 14px; border-radius: 50%; background: #ffd100; color: #14110f; font: bold 11px/14px Arial, sans-serif; text-align: center; }
.vline { position: absolute; width: 1px; background: rgba(107,90,58,.55); }
.menu-pop { position: absolute; background: #0d0c0b; border: 1px solid #8a7a52; border-radius: 4px; box-shadow: 0 4px 18px rgba(0,0,0,.8); z-index: 40; }
.mi { position: absolute; left: 1px; right: 1px; height: 18px; }
.mi.hot { background: rgba(255,255,255,.11); }
.radio { position: absolute; left: 9px; width: 11px; height: 11px; border: 1px solid #8a7a52; border-radius: 50%; background: #1c1a16; }
.radio.sel::after { content: ""; position: absolute; left: 2px; top: 2px; width: 5px; height: 5px; border-radius: 50%; background: #ffd100; }
.mcb { position: absolute; left: 9px; width: 11px; height: 11px; border: 1px solid #8a7a52; background: #1c1a16; color: #ffd100; font: 10px/9px Arial, sans-serif; text-align: center; }
.mtrack { position: absolute; right: 3px; width: 4px; background: #2c261c; border-radius: 2px; }
.mthumb { position: absolute; right: 3px; width: 4px; background: #c9a35a; border-radius: 2px; }
.cursor { position: absolute; z-index: 60; width: 0; height: 0; border-left: 9px solid #f5f5f5; border-top: 4px solid transparent; border-bottom: 9px solid transparent;
  transform: rotate(18deg); filter: drop-shadow(0 0 1px #000) drop-shadow(0 0 1px #000); }
#check { position: absolute; left: 0; top: 0; display: none; }
"""
# letter spacing that draws Georgia at the game's widths or a little over (measured by check.py: see spec.md, 12)
CSS = CSS.replace("__TLS__", ".68").replace("__SLS__", ".86")

CHECK = r"""
<script>
/* file://...#check : measures what overlaps, what is cut and how wide the text is drawn; read by check.py */
if (location.hash === '#check') addEventListener('load', function () {
  var win = document.querySelector('.win'), out = { overlap: [], cut: [], tight: [], t: [], s: [] };
  function textWidth(e) { var r = document.createRange(); r.selectNodeContents(e); return r.getBoundingClientRect().width; }
  var els = [].slice.call(win.querySelectorAll('.a,.btn,.ed,.cb,.gearb,.ic,.pm,.search')), vis = [];
  els.forEach(function (e) {
    var r = e.getBoundingClientRect();
    if (r.width < 1 || r.height < 1) return;
    var list = e.closest('.list');
    var c = null;
    if (list) { c = list.getBoundingClientRect(); if (r.bottom <= c.top + 1 || r.top >= c.bottom - 1) return; }
    var words = (e.textContent || '').trim();
    var box = { l: r.left, r: r.right, t: c ? Math.max(r.top, c.top) : r.top, b: c ? Math.min(r.bottom, c.bottom) : r.bottom };
    if (e.classList.contains('a') && words && !e.style.width) { box.r = r.left + textWidth(e); }
    if (e.classList.contains('a') && e.style.width && e.style.textAlign === 'right') { box.l = r.right - textWidth(e); }
    else if (e.classList.contains('a') && e.style.width) { box.r = Math.min(r.right, r.left + textWidth(e)); }
    vis.push({ e: e, r: box, pop: !!e.closest('.menu-pop'), words: words.slice(0, 44), cls: e.className });
  });
  for (var i = 0; i < vis.length; i++) for (var j = i + 1; j < vis.length; j++) {
    var a = vis[i], b = vis[j];
    if (a.pop !== b.pop || a.e.contains(b.e) || b.e.contains(a.e)) continue;
    var w = Math.min(a.r.r, b.r.r) - Math.max(a.r.l, b.r.l), h = Math.min(a.r.b, b.r.b) - Math.max(a.r.t, b.r.t);
    if (w > 0.6 && h > 0.6) out.overlap.push([a.cls + ' "' + a.words + '"', b.cls + ' "' + b.words + '"', Math.round(w), Math.round(h)]);
  }
  vis.forEach(function (v) {
    var e = v.e, cs = getComputedStyle(e);
    if (e.classList.contains('btn') || e.classList.contains('ed') || e.classList.contains('cut')) {
      var room = e.clientWidth - parseFloat(cs.paddingLeft) - parseFloat(cs.paddingRight), need = textWidth(e);
      if (v.words && need > room + 0.5) out.cut.push([v.cls, v.words, Math.round(need), Math.round(room)]);
      else if (v.words && e.classList.contains('btn') && room - need < 4) out.tight.push([v.cls, v.words, Math.round(need), Math.round(room)]);
    }
    if (e.classList.contains('a') && v.words.length >= 14 && !e.querySelector('*')) {
      var per = textWidth(e) / (e.textContent || '').length;
      if (e.classList.contains('t')) out.t.push(per); else if (e.classList.contains('s')) out.s.push(per);
    }
  });
  var pre = document.createElement('pre'); pre.id = 'check'; pre.textContent = JSON.stringify(out); document.body.appendChild(pre);
});
</script>
"""

TINT = {"Fire": "#8a3a14", "Shadow": "#4b3277", "Nature": "#2f6a2f", "Physical": "#6d6040", None: "#4a4540"}
DOT = ' <span class="dot">·</span> '


def esc(s):
    return html.escape(s, quote=False)


def fit(s, width, small=False, what=""):
    """The game's metric, not the browser's: does s fit in width px?"""
    need = len(s) * (SW if small else NW)
    if need > width + 0.5:
        WARN.append("%s: %r needs %d px, has %d" % (what or "text", s, need, width))
    return need <= width + 0.5


def wrap(parts, width, sep=" · ", small=True):
    """Joins parts on lines no wider than width px by the game's metric."""
    per = SW if small else NW
    lines, cur = [], []
    for p in parts:
        trial = sep.join(cur + [p])
        if cur and len(trial.replace("\x01", "").replace("\x02", "")) * per > width:
            lines.append(cur)
            cur = [p]
        else:
            cur.append(p)
    if cur:
        lines.append(cur)
    return lines


def wrap_words(s, width, small=False):
    per = SW if small else NW
    lines, cur = [], ""
    for word in s.split(" "):
        trial = (cur + " " + word).strip()
        if cur and len(trial) * per > width:
            lines.append(cur)
            cur = word
        else:
            cur = trial
    lines.append(cur)
    return lines


def at(cls, x, y, inner, w=None, h=None, style="", raw=False):
    st = "left:%gpx;top:%gpx;" % (x, y)
    if w is not None:
        st += "width:%gpx;" % w
    if h is not None:
        st += "height:%gpx;" % h
    return '<div class="%s" style="%s%s">%s</div>' % (cls, st, style, inner if raw else esc(inner))


def txt(x, y, s, cls="t", w=None, right=False, raw=False, cut=True):
    style = "text-align:right;" if right else ""
    return at("a " + cls + (" cut" if (w is not None and cut) else ""), x, y, s, w=w, style=style, raw=raw)


def btn(x, y, w, label, on=False):
    """A button that does something: gold words at the normal size."""
    fit(label, w - 12, what="button")
    return at("btn" + (" on" if on else ""), x, y, label, w=w)


def sbtn(x, y, w, label, on=False):
    """A button that does something, inside a list: gold words at the small size."""
    fit(label, w - 12, small=True, what="small button")
    return at("btn sm" + (" on" if on else ""), x, y, label, w=w)


def val(x, y, w, label, ask=False, on=False):
    """A button that holds a choice: its value in small white words and a small arrow; it opens a menu.
    ask: nothing is chosen yet, the words say what to do, in gold."""
    fit(label, w - 28, small=True, what="value button")
    return at("btn val" + (" ask" if ask else "") + (" on" if on else ""), x, y, label, w=w)


def val_w(words, least=100, most=360):
    """A value button as wide as its words need."""
    return min(most, max(least, int(math.ceil(len(words) * 6.1)) + 32))


def tick(x, y, checked, label, cls="s white"):
    """The game's 24 px tick box at (x, y): its visible square, then its label."""
    return at("cb", x + 4, y + 4, "✓" if checked else "") + txt(x + 24, y + 6, label, cls)


def edit(x, y, w, value="", ph="", focus=False):
    if value:
        fit(value, w - 10, what="edit box")
    elif ph:
        fit(ph, w - 10, small=True, what="edit box hint")
    inner = esc(value) if value else '<span class="ph">%s</span>' % esc(ph)
    return at("ed" + (" focus" if focus else ""), x, y, inner, w=w, raw=True)


def icon(x, y, size, name, tint=None, dim=False):
    return '<div class="ic" style="left:%gpx;top:%gpx;width:%gpx;height:%gpx;background-color:%s;background-image:url(%s)%s"></div>' % (
        x, y, size, size, TINT.get(tint, tint or TINT[None]), ICONS % name, ";opacity:.45" if dim else "")


def gear(x, y, lit=False):
    """The cog at a line's right end, a 22 x 22 button: this line's settings."""
    c = "#ffd100" if lit else "#a8966a"
    pts = []
    for k in range(8):
        for r, da in ((5.9, -14), (8.2, -9), (8.2, 9), (5.9, 14)):
            a = math.radians(k * 45 + da)
            pts.append("%.2f,%.2f" % (9 + r * math.sin(a), 9 - r * math.cos(a)))
    hole = "M9 6.1a2.9 2.9 0 1 0 0 5.8 2.9 2.9 0 0 0 0-5.8z"
    svg = '<svg width="18" height="18" viewBox="0 0 18 18"><path fill="%s" fill-rule="evenodd" d="M%s Z %s"/></svg>' % (c, " L".join(pts), hole)
    return '<div class="gearb%s" style="left:%gpx;top:%gpx">%s</div>' % (" lit" if lit else "", x, y, svg)


def scrollbar(x, top, bottom, total, visible, offset):
    if total <= visible:
        return ""
    h = bottom - top
    out = '<div class="track" style="left:%gpx;top:%gpx;height:%gpx">' % (x, top, h)
    out += '<div class="arrow up" style="top:-1px"></div><div class="arrow down" style="bottom:-1px"></div>'
    room = h - 2 - 32
    th = max(18, room * visible / float(total))
    ty = 16 + (room - th) * (offset / float(max(1, total - visible)))
    return out + '<div class="thumb" style="top:%gpx;height:%gpx"></div></div>' % (ty, th)


def cursor(x, y):
    return '<div class="cursor" style="left:%gpx;top:%gpx"></div>' % (x, y)


# ----------------------------------------------------------------------------
# the right side's list: rows are built top-down; every row is 460 px wide
# ----------------------------------------------------------------------------
class List:
    def __init__(self, readonly=False):
        self.readonly = readonly
        self.y = 0
        self.out = []
        self.marks = {}

    def put(self, s):
        self.out.append(s)

    def time(self, t, y, cls="t white"):
        if t:
            fit(t, T_W, what="time")
            self.put(at("a " + cls, 0, y, t, w=T_W, style="text-align:right;"))

    def small_lines(self, parts, y, width=SMALL_W, x=TX):
        """The small grey line(s) under a name, wrapped by the game's metric. 'deadly' is red, a note white."""
        lines = wrap(parts, width)
        for i, line in enumerate(lines):
            spans = []
            for p in line:
                if p == "deadly":
                    spans.append('<span class="red">deadly</span>')
                elif p.startswith("\x01"):
                    spans.append('<span class="white">%s</span>' % esc(p[1:]))
                elif p.startswith("\x02"):
                    spans.append('<span class="teal">%s</span>' % esc(p[1:]))
                else:
                    spans.append(esc(p))
            self.put(txt(x, y + i * 12, DOT.join(spans), "s grey", raw=True))
        return 12 * len(lines)

    def sep(self):
        self.put('<div class="sep" style="left:0;top:%gpx;width:460px"></div>' % (self.y - 1))

    def call(self, y, call, hot=False):
        """The line's one button: its call, or 'Add a call' while it has none."""
        if self.readonly:
            if call:
                self.put(txt(BX + 8, y + 5, call, "s gold"))
            return
        self.put(val(BX, y, BW, call or "Add a call", ask=not call, on=hot))

    def who(self, who):
        """Whom a line is for leads its small line, in teal; nothing when it is for everyone."""
        if not who:
            return []
        fit("for " + who, SMALL_W, small=True, what="for whom")
        return ["\x02for " + who]

    # a stretch of the fight: "From the pull", a phase, "Not timed" ----------
    def bar(self, name, begins=None, add=True, cog=False, carry=None, opened=None, key=None, plain=False, hot=False):
        """A bar across the list. add: its own 'Add a reminder'. cog: a phase's settings. carry: abilities from
        before that still come in this phase, with their rhythm here."""
        y = self.y
        if key:
            self.marks[key] = y
        fit(name, 132, what="phase name")           # 20 characters
        clines = wrap(carry, 448) if carry else []
        two = bool(begins) and not opened and len(name) * NW + len(" · " + begins) * SW > 286
        h = 28 + (9 if two else 0) + (28 if opened else 0) + ((12 * len(clines) + 5) if clines else 0)
        self.put(at("band" + (" plain" if plain else ""), 0, y + 4, "", w=460, h=h))
        if opened:
            self.put(at("open", -3, y + 3, "", w=466, h=58))
            self.put(edit(2, y + 8, 150, name, "Its name", focus=opened.get("focus", False)))
        else:
            inner = '<span class="gold">%s</span>' % esc(name)
            if begins and not two:
                inner += '<span class="s grey" style="line-height:14px">%s%s</span>' % (DOT, esc(begins))
            self.put(txt(6, y + (9 if two else 11), inner, "t", raw=True))
            if two:
                fit(begins, 286, small=True, what="how a phase begins")
                self.put(txt(6, y + 25, begins, "s grey"))
        if not self.readonly:
            if add:
                self.put(sbtn(BX, y + 7, BW, "Add a reminder", on=hot))
            if cog:
                self.put(gear(GX, y + 7, lit=bool(opened)))
        yy = y + 4 + 28 + (9 if two else 0)
        if opened:
            self.put(txt(6, yy + 6, "begins", "s grey"))
            how = opened["how"]
            w = val_w(how, 100, 280)
            self.put(val(46, yy + 1, w, how))
            if opened.get("at") is not None:
                self.put(edit(46 + w + 6, yy + 2, 46, opened["at"], "1:00"))
            new = opened.get("new", False)
            self.put(btn(330, yy + 1, 66, "Cancel" if new else "Remove"))
            self.put(btn(400, yy + 1, 60, "Add" if new else "Done"))
            yy += 28
        if clines:
            self.small_lines(carry, yy + 1, 448, 6)
        self.y += h + 7

    # an ability of the mob --------------------------------------------------
    def ability(self, t, ico, name, call, facts, who=None, opened=None, tint=None, key=None, hot=False, note=None):
        y = self.y
        if key:
            self.marks[key] = y
        fit(name, NAME_W, what="ability name")
        if opened is not None:
            return self.ability_open(t, ico, name, call, facts, who, opened, tint)
        if note:
            facts = ["\x01" + note] + facts
        self.time(t, y + 4)
        self.put(icon(IC_X, y + 6, 24, ico, tint))
        self.put(txt(TX, y + 4, name, "t white", w=NAME_W))
        self.call(y, call, hot)
        if not self.readonly:
            self.put(gear(GX, y))
        h = 23 + self.small_lines(self.who(who) + facts, y + 23) + 1
        self.y += max(36, h)
        self.sep()

    def ability_open(self, t, ico, name, call, facts, who, opened, tint):
        """Being changed: the same line, grown. Each thing is changed where it stands: the name is a box, the
        'for' line is a button; then the facts, the two rare boxes, and whether it is on the timeline at all."""
        y = self.y
        flines = wrap(facts, SMALL_W)
        timed = opened.get("timed", True)
        h = 27 + (27 if timed else 0) + 12 * len(flines) + 6 + 26 + 26 + 3
        self.put(at("open", -3, y - 1, "", w=466, h=h))
        self.time(t, y + 4)
        self.put(icon(IC_X, y + 6, 24, ico, tint))
        self.put(edit(TX - 5, y + 1, NAME_W + 5, opened.get("label", name), focus=opened.get("focus", False)))
        if timed:
            self.call(y, call)
        self.put(gear(GX, y, lit=True))
        yy = y + 27
        if timed:
            words = who or "Everyone"
            self.put(txt(TX, yy + 5, "For", "s grey"))
            self.put(val(TX + 22, yy, val_w(words), words, on=opened.get("for_hot", False)))
            self.marks["for"] = yy
            yy += 27
        yy += self.small_lines(facts, yy) + 6
        idl = opened.get("id_label", "Icon")
        idw = int(math.ceil(len(idl) * SW)) + 5
        self.put(txt(TX, yy + 5, idl, "s grey"))
        self.put(edit(TX + idw, yy + 1, 128, opened.get("icon", ""), opened.get("id_ph", "spell id or item 123")))
        nx = TX + idw + 128 + 12
        self.put(txt(nx, yy + 5, "Note", "s grey"))
        self.put(edit(nx + 32, yy + 1, 460 - nx - 32, opened.get("note", "")))
        yy += 26
        if timed:
            self.put(tick(TX - 4, yy - 1, opened.get("on", True), "On the timeline"))
        self.put(btn(400, yy, 60, "Done"))
        self.y += h
        self.sep()

    # a reminder of your own -------------------------------------------------
    def reminder(self, t, name, rhythm, call, who=None, opened=None, key=None):
        """Its name in pink; under it whom it is for and how often it comes."""
        y = self.y
        if key:
            self.marks[key] = y
        fit(name, 40 * NW, what="reminder name")
        if opened is not None:
            return self.reminder_open(t, name, call, who, opened)
        lines = wrap_words(name, NAME_W)
        self.time(t, y + 4)
        self.put(icon(IC_X + 3, y + 3, 18, "inv_misc_note_01", "#6b5a3a"))
        for i, line in enumerate(lines):
            self.put(txt(TX, y + 4 + i * 14, line, "t pink"))
        self.call(y, call)
        if not self.readonly:
            self.put(gear(GX, y))
        h = 23 + 14 * (len(lines) - 1)
        h += self.small_lines(self.who(who) + [rhythm], y + h) + 1
        self.y += h
        self.sep()

    def reminder_open(self, t, name, call, who, opened, log=False):
        """Being changed, or being made: the time and the name are boxes where they stood; whom it is for; what it
        is counted from and how often it comes again; remove."""
        y = self.y
        h = 106
        self.put(at("open", -3, y - 1, "", w=466, h=h))
        self.put(edit(0, y + 1, 46, opened.get("at", ""), "0:00", focus=opened.get("focus") == "at"))
        self.put(icon(IC_X + 3, y + 3, 18, opened.get("ico", "inv_misc_note_01"), opened.get("tint", "#6b5a3a")))
        self.put(edit(TX - 5, y + 1, NAME_W + 5, name, "What to call it", focus=opened.get("focus") == "name"))
        self.call(y, call)
        if not log:
            self.put(gear(GX, y, lit=True))
        yy = y + 27
        words = who or "Everyone"
        self.put(txt(TX, yy + 5, "For", "s grey"))
        self.put(val(TX + 22, yy, val_w(words), words))
        yy += 26
        frm = "from " + opened.get("frm", "the pull")
        fit(frm, 170 - 28, small=True, what="counted from")
        self.put(txt(TX, yy + 5, "Counted", "s grey"))
        self.put(val(TX + 48, yy, 170, frm))
        self.put(txt(TX + 226, yy + 5, "then every", "s grey"))
        self.put(edit(TX + 290, yy + 1, 40, opened.get("every", "")))
        self.put(txt(TX + 334, yy + 5, "s", "s grey"))
        yy += 26
        new = opened.get("new", False)
        self.put(btn(TX, yy, 66, "Cancel" if new else "Remove"))
        self.put(btn(400, yy, 60, "Add" if new else "Done"))
        self.y += h
        self.sep()

    # an ability you took off the timeline: one grey row, where it was -----------
    def off_line(self, t, ico, name, tint=None, key=None):
        y = self.y
        if key:
            self.marks[key] = y
        self.time(t, y + 5, "t grey")
        self.put(icon(IC_X + 3, y + 3, 18, ico, tint, dim=True))
        self.put(txt(TX, y + 5, name, "t grey", w=NAME_W))
        self.put(txt(BX + 8, y + 6, "off the timeline", "s grey"))
        self.put(gear(GX, y + 1))
        self.y += 24
        self.sep()

    # what has no cast to time: melee, damage with no cast ---------------------
    def untimed(self, ico, name, facts, tint=None):
        y = self.y
        self.put(icon(IC_X, y + 6, 24, ico, tint))
        self.put(txt(TX, y + 4, name, "t dim", w=NAME_W))
        if not self.readonly:
            self.put(gear(GX, y))
        h = 23 + self.small_lines(facts, y + 23) + 1
        self.y += max(36, h)
        self.sep()

    # the Last pull's lines ------------------------------------------------------
    def log(self, t, ico, words, cls="t white", small=None, add=False, call=None, said=None, made=False, tint=None, key=None, hot=False):
        """words at the normal size; small: a second, small line; add: 'Add a reminder'; call: the ability's own
        call button (the first time it shows); said: its call as plain words (every later time); made: it is a
        reminder of yours already."""
        y = self.y
        if key:
            self.marks[key] = y
        fit(re.sub(r"<[^>]+>", "", words), NAME_W, what="last pull line")
        self.time(t, y + 4)
        if ico:
            self.put(icon(IC_X + 3, y + 2, 18, ico, tint))
        self.put(txt(TX, y + 4, words, cls, w=NAME_W, raw="<" in words))
        h = 22
        if small:
            fit(small, SMALL_W, small=True, what="last pull small line")
            self.put(txt(TX, y + 20, small, "s grey"))
            h = 36
        if made:
            self.put(txt(BX + 8, y + 5, "on your timeline", "s pink"))
        elif add:
            self.put(sbtn(BX, y, BW, "Add a reminder", on=hot))
        elif call is not None:
            self.put(val(BX, y, BW, call or "Add a call", ask=not call))
        elif said:
            self.put(txt(BX + 8, y + 5, said, "s grey"))
        self.y += h
        self.sep()

    def log_phase(self, name):
        y = self.y
        self.put(at("band", 0, y + 3, "", w=460, h=20))
        self.put(txt(6, y + 6, name + " began", "t gold"))
        self.y += 27

    def foot(self, words):
        fit(words, 460, small=True, what="list foot")
        self.put(txt(TX, self.y + 6, words, "s grey"))
        self.y += 24

    def html(self, x, top, bottom, offset=0):
        return ('<div class="list" style="left:%gpx;top:%gpx;width:466px;height:%gpx">'
                '<div class="inner" style="left:3px;top:%gpx">%s</div></div>') % (x - 3, top, bottom - top, -offset, "".join(self.out))


# ----------------------------------------------------------------------------
# the window around it
# ----------------------------------------------------------------------------
def window(body, what):
    return ('<!doctype html>\n<html lang="en">\n<head>\n<meta charset="utf-8">\n<title>Cute Combat: %s</title>\n'
            '<!-- Cute Combat, the window redesigned (final): %s. Drawn 1:1 at the game\'s 720 x 480 by build.py;\n'
            '     every position is a number from spec.md. Icons from Wowhead\'s image CDN. Every name is made up. -->\n'
            '<style>%s</style>\n</head>\n<body>\n<div class="win">\n<div class="title">Cute Combat</div><div class="x">x</div>\n%s\n'
            '<div class="frame"></div>\n</div>\n%s</body>\n</html>\n') % (esc(what), esc(what), CSS, body, CHECK)


def notice(n):
    """The one line for when the game's own damage meter is off: across the whole window, under the title."""
    if not n:
        return ""
    words = "The game's damage meter is off: spells stay unnamed and mobs that only melee are not told apart."
    fit(words, 614 - 36, small=True, what="notice")
    return at("notice", 10, 27, "", w=700, h=24) + at("bang", 16, 32, "!") + txt(36, 33, words, "s") + btn(622, 28, 84, "Turn it on")


def left(n, mobs, selected=0, filt="All", options=False):
    """The mobs: one line of search and filter, the list, and under it Options and what acts on the chosen one."""
    y = 30 + n
    out = at("search", 14, y, "Search", w=116) + val(134, y - 1, 62, filt)
    for i, (name, sub) in enumerate(mobs):
        ry = y + 28 + i * 34
        if ry + 32 > 440:
            break
        fit(name, 176, small=True, what="mob name")
        fit(sub, 176, small=True, what="mob sub")
        out += '<div class="mob%s" style="left:12px;top:%gpx;width:184px"></div>' % (" sel" if i == selected and not options else "", ry)
        out += txt(16, ry + 3, name, "s gold", w=176) + txt(16, ry + 17, sub, "s grey", w=176)
    out += btn(12, 446, 68, "Options", on=options)
    if options:
        out += at("under", 14, 469, "", w=64)
    else:
        out += btn(84, 446, 112, "Forget this one")
    return out + '<div class="vline" style="left:211px;top:%gpx;height:%gpx"></div>' % (30 + n, 440 - n)


def header(n, name, sub):
    y = 30 + n
    return txt(226, y, name, "L", w=460) + txt(226, y + 23, sub, "s", w=460, raw=True)


def sub_line(*parts):
    """Who it is, how much was watched, where: one small line."""
    fit(" · ".join(p for p, _ in parts), 460, small=True, what="who and where")
    return DOT.join('<span class="%s">%s</span>' % (c, esc(p)) for p, c in parts)


def toolbar(n, view="time", add_phase=True, summary=None, hot=False):
    """Which list (the timeline, or the last pull), and what adds a stretch to the timeline."""
    y = 70 + n
    out = btn(226, y, 74, "Timeline", on=view == "time") + btn(304, y, 76, "Last pull", on=view == "last")
    out += at("under", 228 if view == "time" else 306, y + 23, "", w=70 if view == "time" else 72)
    if add_phase:
        out += btn(590, y, 96, "Add a phase", on=hot)
    if summary:
        fit(" · ".join(p for p, _ in summary), 686 - 388, small=True, what="pull summary")
        out += txt(388, y + 5, DOT.join('<span class="%s">%s</span>' % (c, esc(p)) for p, c in summary), "s", w=298, right=True, raw=True, cut=False)
    return out


def band(warn=True, lead="5 s before", chat=None, send=None, state=None, state_cls="grey", chat_word="raid"):
    """About the whole timeline, apart from the list: warn me, how early, say it in chat; the state of sending, and Send."""
    out = '<div class="rule" style="left:226px;top:428px;width:460px"></div>'
    out += tick(222, 445, warn, "Warn me") + val(300, 446, 92, lead)
    if chat is not None:
        out += tick(402, 445, chat, "Say it in %s chat" % chat_word)
    if send:
        out += btn(590, 446, 96, send)
    if state:
        fit(state, 460, small=True, what="state line")
        out += txt(226, 431, state, "s " + state_cls, w=460, right=True, cut=False)
    return out


def menu(x, y, w, items, scroll=None):
    """The game's own menu, as it opens from a button. items: ('title', text) | ('radio', text, selected) |
    ('check', text, mark) | ('plain', text) | ('line',); a last field True draws the line under the mouse."""
    inner, yy = "", 5
    for it in items:
        kind = it[0]
        if kind == "line":
            inner += '<div style="position:absolute;left:8px;right:8px;top:%gpx;height:1px;background:#3a3428"></div>' % (yy + 3)
            yy += 8
            continue
        hot = (len(it) > 3 and it[3] is True) if kind in ("radio", "check") else (len(it) > 2 and it[2] is True)
        inner += '<div class="mi%s" style="top:%gpx"></div>' % (" hot" if hot else "", yy)
        if kind == "title":
            fit(it[1], w - 18, small=True, what="menu title")
            inner += txt(9, yy + 4, it[1], "s gold")
        elif kind == "plain":
            fit(it[1], w - 26, what="menu line")
            inner += txt(17, yy + 2, it[1], "t white")
        elif kind == "radio":
            fit(it[1], w - 36, what="menu line")
            inner += '<div class="radio%s" style="top:%gpx"></div>' % (" sel" if it[2] else "", yy + 3)
            inner += txt(27, yy + 2, it[1], "t white")
        elif kind == "check":
            inner += '<div class="mcb" style="top:%gpx">%s</div>' % (yy + 3, "✓" if it[2] else "")
            inner += txt(27, yy + 2, it[1], "t white")
            if isinstance(it[2], str) and it[2]:
                inner += txt(w - 40, yy + 4, it[2], "s gold", w=30, right=True, cut=False)
        yy += 18
    if scroll:
        inner += '<div class="mtrack" style="top:%gpx;height:%gpx"></div><div class="mthumb" style="top:%gpx;height:%gpx"></div>' % (
            scroll[0], scroll[1], scroll[0], scroll[2])
    return '<div class="menu-pop" style="left:%gpx;top:%gpx;width:%gpx;height:%gpx">%s</div>' % (x, y, w, yy + 5, inner)


CALLS = ["Move", "Group up", "Spread", "Dispel", "Stop casting", "Turn away", "Taunt", "Damage reduction", "Potion",
         "Interrupt", "Heal", "Adds"]


def call_menu(x, y, current=None, hot=None):
    items = [("title", "What to do when it comes"), ("radio", "No call", current is None, hot == "No call")]
    for c in CALLS:
        items.append(("radio", c, current == c, hot == c))
    return menu(x, y, 176, items)


# ----------------------------------------------------------------------------
# the boss of the worst case: 9 abilities on the timeline (and one taken off), 3 never on it, 4 reminders, 3 phases
# ----------------------------------------------------------------------------
BOSS_MOBS = [
    ("Pyrelord Vexa", "Boss, 6 pulls, your timeline"),
    ("Emberdeep Flamecaller", "Elite, 14 fights"),
    ("Cinderscale Broodling", "22 fights"),
    ("Warden Halrik", "Boss, 3 pulls, your timeline"),
    ("Slagheap Brute", "Elite, 9 fights"),
    ("The Drowned Choir", "Timeline from Orren"),
    ("Magma Leech", "31 fights"),
    ("Gravemaw", "Boss, 1 pull"),
    ("Ashen Colossus", "Rare, 2 fights"),
    ("Thornwood Stalker", "48 fights"),
    ("Gravelhide Basilisk", "17 fights"),
]
BOSS_SUB = (("Boss, Elemental", "white"), ("6 pulls, 24:10 watched", "white"), ("Emberdeep, The Cinder Hall", "grey"), ("Volcanic", "grey"))
MELEE = ["hits 3050 (2800-3300) Physical", "a swing every 2 s", "~1525 a second", "4% crits", "12% missed or avoided", "from 212 swings"]
TURN = "Thistlewhisk > Marrowgrinde > Underbramble"      # three members of 12 letters, in turn


def boss_list(opened=None, extra=None):
    """The whole timeline of the worst case. opened: 'adds' (a reminder), 'burn' (a phase) or 'mending' (an ability)."""
    extra = extra or {}
    L = List()
    L.bar("From the pull", key="top")
    L.reminder("0:10", "Stack on the star marker for the big hit", "once", "Group up")
    L.ability("0:15", "spell_holy_heal", "Dark Mending", "Interrupt",
              ["no damage seen", "every 32 s", "2 s cast", "interrupted 2x"], tint="Shadow", who=TURN,
              opened=extra if opened == "mending" else None, key="mending", note="Kick late")
    L.ability("0:20", "spell_shadow_shadowbolt", "Shadow Bolt Volley", "Damage reduction",
              ["900-1100 Shadow", "AoE (10 hit)", "every 18 s", "2 s cast"], tint="Shadow", who="Healers", key="volley")
    L.ability("0:40", "spell_shadow_shadowfiend", "Summon Shadowfiend Parasite", None,
              ["no damage seen", "every 45 s", "instant"], tint="Shadow")
    L.reminder("1:00", "Adds from the side doors", "every 60 s", "Adds", who="Tanks",
               opened={"at": "1:00", "every": "60"} if opened == "adds" else None, key="adds")
    L.ability("1:02", "spell_fire_selfdestruct", "Flame Wave", "Move",
              ["3100-3400 Fire", "AoE (25 hit)", "every 19 s", "3 s cast", "deadly"], tint="Fire", key="wave")
    L.ability("1:25", "spell_fire_soulburn", "Searing Brand", "Taunt",
              ["1800-2100 Fire", "single target", "every 25 s", "instant"], tint="Fire", who="Tanks")
    L.ability("1:45", "spell_fire_moltenblood", "Molten Spit", None,
              ["2400-2600 Fire", "single target", "no steady timer (8-30 s)", "instant"], tint="Fire", key="spit")
    L.bar("Phase 2", "begins when Cinder Shell is cast", cog=True, key="p2",
          carry=["Still comes: Shadow Bolt Volley at +0:05, every 12 s", "Flame Wave every 14 s"])
    L.ability("+0:00", "spell_fire_firearmor", "Cinder Shell", "Stop casting",
              ["no damage seen", "seen once", "4 s channel", "not interruptible"], tint="Fire")
    L.reminder("+0:12", "Embers on the floor", "every 20 s", "Spread", key="embers")
    L.ability("+0:25", "spell_shadow_rainoffire", "Ember Storm", "Damage reduction",
              ["1500-1700 Fire", "AoE (25 hit)", "every 30 s", "6 s channel"], tint="Fire", who="Thistlewhisk", key="storm")
    L.off_line("+0:40", "spell_fire_flamebolt", "Ember Bolt", "Fire", key="bolt")
    L.bar("Intermission", "begins when enemies appear", cog=True, key="inter")
    L.reminder("+0:00", "Adds to the east doors", "once", "Adds", who="Tanks")
    L.bar("Burn", "begins when Pyroclastic Annihilation is cast", cog=True, key="burn",
          carry=["Still comes: Flame Wave every 9 s", "Shadow Bolt Volley every 10 s"],
          opened={"how": "when Pyroclastic Annihilation is cast"} if opened == "burn" else None)
    L.ability("+0:00", "spell_fire_volcano", "Pyroclastic Annihilation", "Group up",
              ["9800-11.2k Fire", "AoE (25 hit)", "seen once", "8 s cast", "deadly"], tint="Fire")
    L.bar("Not timed", "no cast to go by", add=False, plain=True, key="not")
    L.untimed("ability_meleedamage", "Melee", MELEE, "Physical")
    L.untimed("spell_fire_incinerate", "Lava Pool", ["600-900 Fire", "AoE (6 hit)", "no cast seen", "avoidable"], "Fire")
    L.untimed("spell_fire_immolation", "Smoldering Aura", ["~400 Fire", "AoE (25 hit)", "no cast seen"], "Fire")
    return L


TOP, BOT = 98, 425         # the list: 327 px


def page_boss(what, opened, start, extra=None, over=None, lead_line=None, state="Version 4 went out 0:12 ago", nudge=0, hot_phase=False):
    """The main view, the worst case. start: the mark the list is scrolled to."""
    L = boss_list(opened, extra)
    top = TOP + (16 if lead_line else 0)
    offset = max(0, min(L.marks[start] + nudge, L.y - (BOT - top)))
    body = left(0, BOSS_MOBS) + header(0, "Pyrelord Vexa", sub_line(*BOSS_SUB)) + toolbar(0, "time", hot=hot_phase)
    if lead_line:
        fit(lead_line, 460, small=True, what="leader's line")
        body += txt(226, 98, lead_line, "s pink")
    body += L.html(226, top, BOT, offset) + scrollbar(692, top, BOT, L.y, BOT - top, offset)
    body += band(True, "5 s before", chat=True, send="Send to raid", state=state)
    if over:
        body += over(L, top - offset)
    return window(body, what), L, offset


FIRST_MOBS = [("Gravelhide Basilisk", "1 fight")]
FIRST_SUB = (("Beast, level 24", "white"), ("1 fight, 0:38 watched", "white"), ("Thornwood Vale, Mossy Hollow", "grey"), ("Forest", "grey"))


def page_first(what, menu_open=False):
    """A mob met once, the damage meter off: what a new player sees first."""
    n = 26
    L = List()
    L.bar("From the pull")
    L.ability(None, "inv_misc_questionmark", "Unnamed 2 s cast", None, ["41-56 Nature", "single target", "every 9 s"],
              tint="#4a4540", hot=menu_open, key="cast")
    body = notice(n) + left(n, FIRST_MOBS) + header(n, "Gravelhide Basilisk", sub_line(*FIRST_SUB)) + toolbar(n, "time")
    body += L.html(226, TOP + n, BOT) + band(False, "5 s before")
    if menu_open:
        y = TOP + n + L.marks["cast"] + 23
        body += call_menu(226 + BX, y, None, "Interrupt") + cursor(226 + BX + 96, y + 5 + 18 * 11 + 6)
    return window(body, what), L


def page_last(what):
    """What happened in the last pull, in order. An ability carries its call button the first time it shows; what
    the game saw without a cast, and your marks, carry 'Add a reminder', which opens in that very line."""
    L = List()
    L.log("0:10", "inv_misc_note_01", "Your mark: stack on the star", "t pink", made=True, tint="#6b5a3a")
    L.log("0:16", "spell_holy_heal", "Dark Mending", call="Interrupt", tint="Shadow")
    L.log("0:21", "spell_shadow_shadowbolt", "Shadow Bolt Volley", call="Damage reduction", tint="Shadow")
    L.log("0:39", "spell_shadow_shadowbolt", "Shadow Bolt Volley", "t dim", said="Damage reduction", tint="Shadow")
    L.log("0:41", "spell_shadow_shadowfiend", "Summon Shadowfiend Parasite", call="", tint="Shadow")
    y = L.y
    L.marks["new"] = y
    L.reminder_open("0:58", "Adds", None, "Tanks", {"at": "0:58", "every": "60", "new": True, "focus": "name",
                                                    "ico": "spell_shadow_raisedead", "tint": "#2c5a55"}, log=True)
    L.log("1:03", "spell_fire_selfdestruct", "Flame Wave", call="Move", tint="Fire")
    L.log("1:05", "spell_fire_fire", "Fire damage, no cast seen", "t teal", small="hit 14 of you for ~1200, 3 times over 6 s",
          add=True, tint="Fire")
    L.log("1:14", "inv_misc_bone_humanskull_01", 'Tove died <span class="s grey">· 3400 Fire</span>', "t red", tint="#4a4540")
    L.log("1:22", "spell_fire_selfdestruct", "Flame Wave", "t dim", said="Move", tint="Fire")
    L.log("1:26", "spell_fire_soulburn", "Searing Brand", call="Taunt", tint="Fire")
    L.log("1:47", "spell_fire_moltenblood", "Molten Spit", call="", tint="Fire")
    L.log("2:02", "inv_misc_note_01", "Your mark", "t pink", add=True, tint="#6b5a3a")
    L.log_phase("Phase 2")
    L.log("2:31", "spell_fire_firearmor", "Cinder Shell", call="Stop casting", tint="Fire")
    L.log("2:36", "spell_shadow_shadowbolt", "Shadow Bolt Volley", "t dim", said="Damage reduction", tint="Shadow")
    L.log("2:43", "spell_fire_selfdestruct", "Flame Wave", "t dim", said="Move", tint="Fire")
    L.log("2:56", "spell_shadow_rainoffire", "Ember Storm", call="Damage reduction", tint="Fire")
    L.log("3:01", "inv_misc_bone_humanskull_01", 'Orren died <span class="s grey">· 1650 Fire</span>', "t red", tint="#4a4540")
    L.log("3:02", "inv_misc_bone_humanskull_01", 'Pipwick died <span class="s grey">· 1700 Fire</span>', "t red", tint="#4a4540")
    L.log("3:40", "spell_shadow_raisedead", "6 enemies appeared", "t teal", add=True, tint="#2c5a55")
    L.log_phase("Intermission")
    L.log("4:12", "inv_misc_bone_humanskull_01", 'Brann died <span class="s grey">· 3300 Physical</span>', "t red", tint="#4a4540")
    L.foot("Mark a moment in a fight with /ccombat mark, or its key.")
    summary = (("Wipe after 4:12", "white"), ("9 deaths", "white"), ("with what 6 others saw", "grey"))
    body = left(0, BOSS_MOBS) + header(0, "Pyrelord Vexa", sub_line(*BOSS_SUB)) + toolbar(0, "last", add_phase=False, summary=summary)
    body += L.html(226, TOP, BOT, 0) + scrollbar(692, TOP, BOT, L.y, BOT - TOP, 0)
    body += band(True, "5 s before", chat=True, send="Send to raid", state="Changed since version 4")
    return window(body, what), L


def page_options(what):
    """Every option in five folding groups. A closed group says in one line where its settings stand."""
    out = left(0, BOSS_MOBS, options=True)
    out += txt(226, 30, "Options", "L") + txt(226, 53, "Cute Combat 0.5.0", "s grey")
    out += '<div class="rule" style="left:226px;top:72px;width:460px"></div>'
    groups = [
        ("The overlay", "In dungeons and raids · 5 rows · what comes next", True),
        ("General", "Role from the game · sound · chat line · minimap button", False),
        ("My group", "Takes and follows timelines · sends by hand · keeps pulls", False),
        ("Raid chat", "Lines with a call, and phases · raid warning · 3 s apart", False),
        ("Forgetting", "41 mobs and bosses learned · 3 timelines received", False),
    ]
    y = 80
    for name, summary, is_open in groups:
        if is_open:
            out += at("open", 223, y - 2, "", w=466, h=28 + 134)
        out += '<div class="pm%s" style="left:228px;top:%gpx"></div>' % ("" if is_open else " plus", y + 5)
        out += txt(252, y + 6, name, "t gold")
        if not is_open:
            fit(summary, 686 - 330, small=True, what="group summary")
            out += txt(330, y + 7, summary, "s grey")
        y += 28
        if is_open:
            lx, cx = 252, 400
            out += txt(lx, y + 5, "Show it", "s white") + val(cx, y, 160, "In dungeons and raids"); y += 26
            out += txt(lx, y + 5, "Cast rows", "s white") + val(cx, y, 56, "5"); y += 26
            out += tick(lx - 4, y - 1, False, "Instant casts too"); y += 26
            out += tick(lx - 4, y - 1, True, "What comes next, for a mob met before"); y += 26
            out += btn(lx, y, 124, "Move the overlay") + btn(lx + 128, y, 112, "Show a sample"); y += 30
    return window(out, what)


RAID = ["Brann", "Glimmerwick", "Orren", "Pipwick", "Quillfeather", "Sable", "Tove", "Wrenna"]


def for_menu(L, origin):
    """The 'For' menu: everyone, a role, or members: one, or several who take it in turn in the order ticked.
    Those already in the turn come first, each with its turn."""
    y = origin + L.marks["for"] + 23
    items = [("title", "Who it is for"), ("radio", "Everyone", False), ("radio", "Tanks", False), ("radio", "Healers", False),
             ("radio", "Damage dealers", False), ("line",), ("title", "Members: one, or several in turn"),
             ("check", "Thistlewhisk", "1st"), ("check", "Marrowgrinde", "2nd"), ("check", "Underbramble", "3rd", True)]
    items += [("check", n, "") for n in RAID[:4]]
    x = 226 + TX + 22
    top = 5 + 18 * 5 + 8 + 18
    return menu(x, y, 214, items, scroll=(top, 18 * 7, 52)) + cursor(x + 120, y + top + 18 * 2 + 6)


def phase_menu(L, origin):
    """'Add a phase': one pick says how it begins, makes it and names it."""
    items = [("title", "The new phase begins"), ("plain", "at a time"), ("plain", "when enemies appear"),
             ("plain", "when the boss frames change"), ("plain", "by hand: /ccombat phase, or its key"), ("line",),
             ("title", "when this is first cast"), ("plain", "Dark Mending"), ("plain", "Shadow Bolt Volley"),
             ("plain", "Summon Shadowfiend Parasite"), ("plain", "Flame Wave"), ("plain", "Searing Brand"),
             ("plain", "Molten Spit"), ("plain", "Cinder Shell"), ("plain", "Ember Storm", True),
             ("plain", "Pyroclastic Annihilation")]
    x, y = 686 - 264, 70 + 23
    return menu(x, y, 264, items) + cursor(x + 110, y + 5 + 18 * 5 + 8 + 18 * 8 + 6)


def page_received(what):
    """A timeline the leader sent for a boss you have not fought: to read, not to change."""
    L = List(readonly=True)
    L.bar("From the pull")
    L.ability("0:12", "spell_frost_frostnova", "Drowning Chorus", "Move", ["every 30 s"], tint="#24506e")
    L.ability("0:20", "spell_shadow_shadowwordpain", "Dirge of the Deep", "Dispel", ["every 24 s"], tint="Shadow", who="Healers")
    L.reminder("0:45", "Bloodlust on the second verse", "once", "Damage reduction")
    L.ability("1:00", "spell_frost_summonwaterelemental", "Call the Tide", "Adds", ["every 60 s"], tint="#24506e", who="Tanks")
    L.ability("1:10", "spell_shadow_psychicscream", "Shrill Crescendo", "Interrupt", ["every 20 s"], tint="Shadow", who="Orren > Sable > Tove")
    L.bar("Phase 2", "begins when Final Refrain is cast")
    L.ability("+0:00", "spell_shadow_requiem", "Final Refrain", "Group up", ["seen once"], tint="Shadow")
    L.reminder("+0:30", "Spread for the echo", "every 40 s", "Spread")
    mobs = BOSS_MOBS
    sub = sub_line(("A timeline from Orren, version 2", "white"), ("you have not fought this yet", "grey"))
    body = left(0, mobs, selected=5) + header(0, "The Drowned Choir", sub)
    words = "It runs on your screen from the pull. Orren changes it; you read it here."
    fit(words, 460, small=True, what="received line")
    body += txt(226, 76, words, "s pink")
    body += L.html(226, TOP, BOT, 0) + scrollbar(692, TOP, BOT, L.y, BOT - TOP, 0)
    body += band(True, "5 s before")
    return window(body, what), L


def write(name, text):
    with open(os.path.join(HERE, name), "w") as f:
        f.write(text)
    print("wrote", name)


def main():
    page, L, off = page_boss("the main view, the worst case, a reminder being changed", "adds", "top")
    write("mock.html", page)
    print("  worst case: list %d px high, %d visible, scrolled to %d; marks %r" % (L.y, BOT - TOP, off, L.marks))
    L0 = boss_list()
    print("  worst case at rest: list %d px high" % L0.y)
    page, L = page_first("a mob met once, nothing set yet, the damage meter off")
    write("mock2.html", page)
    page, L = page_last("the last pull, a line being made a reminder where it stands")
    write("mock3.html", page)
    print("  last pull: list %d px high" % L.y)
    write("mock4.html", page_options("the options, one group open"))
    page, L, off = page_boss("the worst case scrolled to its phases, a phase being changed", "burn", "bolt")
    write("mock5.html", page)
    print("  scrolled: list %d px high, scrolled to %d" % (L.y, off))
    page, L, off = page_boss("an ability being changed", "mending", "top", extra={"note": "Kick late"},
                             lead_line="Orren's timeline runs for this. Yours runs again once you change it.",
                             state="Changed since version 4 · goes by itself after a change")
    write("mock6.html", page)
    page, L, off = page_boss("an ability being changed, its For menu open", "mending", "top",
                             extra={"for_hot": True, "note": "Kick late"}, over=for_menu)
    write("mock7.html", page)
    page, L, off = page_boss("Add a phase: one pick", None, "volley", over=phase_menu, hot_phase=True)
    write("mock8.html", page)
    page, L = page_received("a timeline your leader sent, for a boss not fought yet")
    write("mock9.html", page)
    page, L = page_first("a mob met once, the call menu open", menu_open=True)
    write("mock10.html", page)
    page, L, off = page_boss("the end of the worst case at rest: phases, what still comes, what is not timed", None, "bolt")
    write("mock11.html", page)
    for w in WARN:
        print("DOES NOT FIT:", w)
    if not WARN:
        print("every text fits by the game's metrics (%.1f px and %.1f px a character)" % (NW, SW))


if __name__ == "__main__":
    main()
