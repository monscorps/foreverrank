#!/usr/bin/env python3
"""Pull ForeverProbe and QuestBank uploads from the Worker and merge their discoveries.

What players' addons noted in game (QuestBankDB.disc: quests, the NPCs who give and take them,
where those stand, the XP each quest showed, which quests an NPC offers at what level, chain
steps, and where each objective of a quest moved on) arrives at the Worker as three kinds of
upload: an FPROBE2 export, a ForeverProbe.lua SavedVariables file (its ["questbank"] block
carries the same notes), or a QuestBank.lua SavedVariables file. QuestBank 3.6.0 also keeps
QuestBankDB.game on the Forever client: the spells and the bag and gear items of each class and
race played, and item tooltips (what ForeverProbe used to note); 3.6.2 adds who dropped what
(QuestBankDB.disc.loot: creature or chest id, item ids, dungeon and difficulty, no names), which
tools/apply_loot.py takes to codex/loot.json. This tool pulls the new rows,
keeps each decoded body under research/probe/, and merges every discovery into
research/questbank/disc.json, which gen_data.py reads (and, from QuestBank 6.2, the work each quest took: "dur", no
character in it): a quest seen in Forever loses its
"Classic only" flag, quests seen in game that are not in the catalog at all are listed in
GAPS.md, and where objectives ticked become the map's "seen in players' games" spots. Votes are
kept, not winners: disc.json records how many uploads reported each XP value, each NPC position
and each objective spot. QuestBank also runs on Classic Era: notes from any client but Forever
are left out.

  python3 tools/probe_pull.py                      # pull what is new, merge, report
  python3 tools/probe_pull.py --merge FILE...       # merge local files (a friend's QuestBank.lua) without the Worker
  python3 tools/probe_pull.py --rebuild             # start disc.json over from the uploads kept in research/probe (no pull)
  python3 tools/probe_pull.py --parse FILE          # print a SavedVariables file or export as JSON
  python3 tools/probe_pull.py --selftest            # the parser and the merge against tools/fixtures/probe/
  python3 tools/probe_pull.py --publish-finds       # send research/questbank/finds.json to the Worker (owner-run)
  python3 tools/probe_pull.py --cutecombat [N]      # print the newest (N) Cute Combat diagnostics pulled so far (no pull)

Every run also writes research/questbank/finds.json: what two players' files agree on (finds_rows), two files sent from
one address counting as one (the pull says where each upload came from; research/probe/where.json keeps it for
--rebuild), the set the Worker serves at /api/finds.json once published, and gen_data.py's D.FIND beside the guides'
seed. QuestBank.lua and Cute_Quest.lua (Cute's copy of the engine, counted as source "cute") are read through the allow-list (strip): the
parts that hold no name. Cute.lua is never read.

The uploader also sends Cute Combat's fight diagnostics (kind cutecombat-diag: CuteCombatDB.diag and .errors, never what
that addon learned, its timelines or a name; strip_combat). They are pulled and kept under research/probe/ like every
other upload, never merged into disc.json, and --cutecombat prints them as the lines /ccombat diag says in game.

The admin key is read from worker/.probe-admin-key (gitignored) or the PROBE_ADMIN_KEY
environment variable; it is never printed. Nothing here writes to the Worker but --publish-finds.
"""
import argparse, base64, collections, datetime, gzip, hashlib, json, os, re, sys, urllib.error, urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
ENDPOINT = "https://foreverrank.andustemme.workers.dev"
KEY_FILE = os.path.join(REPO, "worker", ".probe-admin-key")
OUT = os.path.join(REPO, "research", "questbank", "disc.json")
FINDS_OUT = os.path.join(REPO, "research", "questbank", "finds.json")
RAW_DIR = os.path.join(REPO, "research", "probe")


# ----------------------------------------------------------------------------- Lua SavedVariables
# WoW writes one assignment per saved variable: NAME = { ["key"] = value, [7] = { ... }, "positional", }
# with strings in double quotes (escapes \n \r \t \\ \" and \ddd), numbers, true/false/nil, and
# "-- [n]" comments after positional entries. That is the whole grammar this reads.
_TOKEN = re.compile(r"""
  (?P<ws>\s+|--[^\n]*) |
  (?P<str>"(?:[^"\\]|\\.)*") |
  (?P<num>-?(?:\d+\.?\d*(?:[eE][+-]?\d+)?|\.\d+(?:[eE][+-]?\d+)?)) |
  (?P<name>[A-Za-z_][A-Za-z0-9_]*) |
  (?P<punct>[{}\[\]=,;])
""", re.X)
_ESC = {"n": "\n", "r": "\r", "t": "\t", "\\": "\\", '"': '"', "'": "'", "a": "\a", "b": "\b", "f": "\f", "v": "\v", "\n": "\n"}


def _unescape(body):
    out, i = [], 0
    while i < len(body):
        c = body[i]
        if c != "\\":
            out.append(c); i += 1; continue
        i += 1
        if i >= len(body):
            break
        c = body[i]
        if c.isdigit():
            j = i
            while j < len(body) and j - i < 3 and body[j].isdigit():
                j += 1
            out.append(chr(int(body[i:j]))); i = j
        else:
            out.append(_ESC.get(c, c)); i += 1
    return "".join(out)


class LuaError(ValueError):
    pass


class _Parser:
    def __init__(self, text):
        self.toks = []
        pos = 0
        while pos < len(text):
            m = _TOKEN.match(text, pos)
            if not m:
                raise LuaError("unexpected character %r at %d" % (text[pos:pos + 20], pos))
            pos = m.end()
            if m.lastgroup == "ws":
                continue
            self.toks.append((m.lastgroup, m.group()))
        self.i = 0

    def peek(self):
        return self.toks[self.i] if self.i < len(self.toks) else (None, None)

    def take(self, kind=None, val=None):
        k, v = self.peek()
        if k is None or (kind and k != kind) or (val is not None and v != val):
            raise LuaError("expected %s %s, got %s %r (token %d)" % (kind, val or "", k, v, self.i))
        self.i += 1
        return v

    def file(self):
        out = {}
        while self.peek()[0] is not None:
            name = self.take("name")
            self.take("punct", "=")
            out[name] = self.value()
        return out

    def value(self):
        k, v = self.peek()
        if k == "punct" and v == "{":
            return self.table()
        if k == "str":
            self.i += 1
            return _unescape(v[1:-1])
        if k == "num":
            self.i += 1
            return int(v) if re.fullmatch(r"-?\d+", v) else float(v)
        if k == "name":
            self.i += 1
            if v == "true":
                return True
            if v == "false":
                return False
            if v == "nil":
                return None
            raise LuaError("bare name %r is not a value" % v)
        raise LuaError("unexpected %s %r" % (k, v))

    def table(self):
        self.take("punct", "{")
        out, n = {}, 0
        while True:
            k, v = self.peek()
            if k == "punct" and v == "}":
                self.i += 1
                break
            if k == "punct" and v == "[":
                self.i += 1
                key = self.value()
                self.take("punct", "]")
                self.take("punct", "=")
                out[key] = self.value()
            elif k == "name" and self.i + 1 < len(self.toks) and self.toks[self.i + 1] == ("punct", "="):
                key = self.take("name")
                self.take("punct", "=")
                out[key] = self.value()
            else:
                n += 1
                out[n] = self.value()
            k, v = self.peek()
            if k == "punct" and v in ",;":
                self.i += 1
        return out


def _jsonable(v):
    """Lua tables with keys 1..n become lists; other keys become strings, as JSON has them."""
    if not isinstance(v, dict):
        return v
    if v and all(isinstance(k, int) for k in v) and sorted(v) == list(range(1, len(v) + 1)):
        return [_jsonable(v[i]) for i in range(1, len(v) + 1)]
    out = {}
    for k, x in v.items():
        if isinstance(k, float) and k == int(k):
            k = int(k)
        out[str(k)] = _jsonable(x)
    return out


def parse_savedvariables(text):
    """The file's variables as JSON-shaped Python: {"QuestBankDB": {...}}."""
    return _jsonable(_Parser(text.lstrip("﻿")).file())


# ------------------------------------------------------------------------------------ the uploads
# What may leave a player's PC (docs/superpowers/specs/2026-10-21-cute-windows-design.md, 11.2 and 11.5): one allow-list
# for QuestBank.lua and Cute_Quest.lua alike, applied by the uploader before it sends, by the page's upload script, by
# the Worker before it stores, and here to every upload as it is read (the rows stored before the list existed carry
# the rest: characters by name, their bank, plans, travel, runs, settings). Hand-in times are cut to the minute, as is
# every other ["at"] the client wrote in seconds (time()), and an error keeps its message (which carries the file and
# line) and where it was caught, never its stack or times. The same
# list is written in uploader/QuestBank-Uploader.ps1, worker/src/allow.js and questbank/index.html's upload script;
# --selftest checks they all agree
ALLOW = ("disc", "game", "live", "liveEra", "turnins", "diag", "errors")
ERROR_KEYS = ("msg", "where", "count", "version")
SAVEDVARS = ("questbank-savedvars", "cutequest-savedvars")  # the engine's own file, under QuestBank or under Cute


def _minute(v):
    """A time as the client's time() wrote it (seconds since 1970, ten digits) cut to the minute; any other value as it
    was. Minutes are eight digits until the year 2160, so a time cut once is never cut again."""
    return v // 60 if isinstance(v, int) and not isinstance(v, bool) and 10 ** 9 <= v < 10 ** 10 else v


def _cut_times(v):
    """Every ["at"] in a kept part to the minute (game.snap, game.items, disc.sell, disc.rides, diag.blocked,
    diag.legacy write time()): no time to the second leaves the PC (11.5)."""
    if isinstance(v, dict):
        return {k: (_minute(x) if k == "at" else _cut_times(x)) for k, x in v.items()}
    if isinstance(v, list):
        return [_cut_times(x) for x in v]
    return v


def strip(data):
    """A QuestBankDB or CuteQuestDB as it may be kept: the allow-list's parts only, every time to the minute."""
    if not isinstance(data, dict):
        return data
    out = {k: (_cut_times(data[k]) if k not in ("turnins", "errors") else data[k]) for k in ALLOW if k in data}
    t = out.get("turnins")
    if isinstance(t, list):
        out["turnins"] = [dict(r, at=_at(r["at"])) if isinstance(r, dict) and "at" in r else r for r in t]
    e = out.get("errors")
    if isinstance(e, list):
        out["errors"] = [{k: (r[k][:300] if isinstance(r[k], str) else r[k]) for k in ERROR_KEYS if k in r} for r in e if isinstance(r, dict)]
    elif e is not None:
        out["errors"] = []
    return out


# ------------------------------------------------------------------- Cute Combat's fight diagnostics
# CuteCombat.lua (tools/cutecombat): of CuteCombatDB only diag (what the last fight let the addon read) and errors (its
# last caught Lua errors) are ever kept; its mobs, timelines, what a group shared and its settings hold members' names
# and stay on the PC. The same rule is written in uploader/QuestBank-Uploader.ps1 (Get-CombatDiagText) and
# worker/src/allow.js (stripCombatDiag), and --selftest checks all three against tools/fixtures/probe/CuteCombat.lua:
#   diag    numbers and true/false under a field's own name (a small letter first: no character's name is written so),
#           and three texts: the version, the meter's answer (small letters) and the encounter's name
#   errors  each as its message, version and time; a word of the message shaped like a character's name (a capital,
#           then small letters) and a player's GUID become (?), wherever they stand but in the file and line
#           (Fight.lua:12, and the game's own Interface/AddOns/ before it; any other folder of a path is a word)
# Every time goes to the minute.
COMBAT = "cutecombat-diag"
CC_ALLOW = ("diag", "errors")
CC_STRINGS = ("v", "meter", "boss")
CC_ERROR_KEYS = ("msg", "v", "at")
_CC_FIELD = re.compile(r"[a-z][A-Za-z0-9]{0,23}")
_CC_VERSION = re.compile(r"[0-9][0-9A-Za-z.+-]{0,19}")
_CC_METER = re.compile(r"[a-z ?]{1,40}")
_CC_WORD = re.compile(r"(Interface[/\\]AddOns[/\\]|[A-Za-z0-9_]+\.lua:[0-9]+)|Player-[0-9]+-[0-9A-Fa-f]+|((?:[A-Za-z0-9_]|[^\x00-\x7F])+)")
_CC_NAME = re.compile(r"(?:[A-Z]|[^\x00-\x7F])(?:[a-z]|[^\x00-\x7F])+")


def scrub_message(s):
    """An error's message as it may be kept (the text itself, its escapes already read)."""
    def one(m):
        if m.group(1) is not None:
            return m.group(0)
        if m.group(0).startswith("Player-") or _CC_NAME.fullmatch(m.group(0)):
            return "(?)"
        return m.group(0)
    return _CC_WORD.sub(one, s)


def _number(v):
    return isinstance(v, (int, float)) and not isinstance(v, bool)


def strip_combat(data):
    """A CuteCombatDB as it may be kept: {"diag": {...}, "errors": [...]}, each only when it holds something."""
    out = {}
    d = data.get("diag") if isinstance(data, dict) else None
    if isinstance(d, dict):
        diag = {}
        for k, v in d.items():
            if not _CC_FIELD.fullmatch(k):
                continue
            if isinstance(v, bool):
                diag[k] = v
            elif _number(v):
                diag[k] = _minute(v) if k in ("when", "at") else v
            elif isinstance(v, str) and ((k == "v" and _CC_VERSION.fullmatch(v)) or (k == "meter" and _CC_METER.fullmatch(v))
                                         or (k == "boss" and 1 <= len(v) <= 120)):
                diag[k] = v
        if diag:
            out["diag"] = diag
    e = data.get("errors") if isinstance(data, dict) else None
    if isinstance(e, list):
        errors = []
        for r in e:
            if not isinstance(r, dict) or not isinstance(r.get("msg"), str) or len(r["msg"]) > 1200:
                continue
            one = {"msg": scrub_message(r["msg"])}
            if isinstance(r.get("v"), str) and _CC_VERSION.fullmatch(r["v"]):
                one["v"] = r["v"]
            if isinstance(r.get("at"), int) and not isinstance(r["at"], bool) and r["at"] >= 0:
                one["at"] = _minute(r["at"])
            errors.append(one)
        if errors:
            out["errors"] = errors[-20:]
    return out


# What /ccombat diag says in game of the last fight (tools/cutecombat/CuteCombat/Diag.lua, D.Lines): the sentences it
# builds from diag, each with the fields it reads, in its order. --selftest reads Diag.lua and fails when it says one
# of them otherwise, or says a line of diag that is not here, so these follow the addon's. (Its other lines count the
# session's sharing and pooling: those are not saved, so they are not here.) Uploads come from every version of the
# addon: a sentence none of whose fields an upload has is left out of its lines (debuffs before 0.7), and a sentence
# may stand here before the Diag.lua of this checkout says it.
# To follow a change of Diag.lua (the selftest names what differs):
#   a field Diag.Save writes   add it to tools/fixtures/probe/CuteCombat.lua, then write what goes of that file anew:
#                              node -e "import('./worker/src/allow.js').then(m => process.stdout.write(m.stripCombatDiag(
#                                require('fs').readFileSync('tools/fixtures/probe/CuteCombat.lua', 'utf8'))))" > tools/fixtures/probe/CuteCombat.sent.lua
#   a sentence of D.Lines      its text and the fields it reads, in its order, here; an ending said only of a count
#                              above none in COMBAT_CLAUSES; the lines selftest_combat expects
# and run all three suites: the uploader's and the Worker's tests read the same two files.
COMBAT_LINES = (
    ("Last fight: %s, %d s.", ("boss", "secs")),
    ("Casts: %d timed. Spell readable in the fight: %d, hidden: %d. Unit hidden: %d.", ("casts", "idPlain", "idSecret", "unitSecret")),
    ("Mob names: readable %d, hidden %d. In the fight: %d creatures named, %d with no name; 'in combat' not answered %d times, the threat list %d times%s.",
     ("namePlain", "nameSecret", "mobs", "noName", "combatHidden", "threatHidden", "threatOff")),
    ("Hits: %d events, readable %d, hidden %d, kept %d.", ("hits", "hitsPlain", "hitsSecret", "kept")),
    ("Debuffs on you: %d kept, %d with a field hidden, %d with no caster known, %d of players' left out, %d belonging to no mob let go%s.",
     ("auras", "auraSecret", "auraNoSrc", "auraPlayers", "auraDropped", "auraCapped", "auraUnsure", "auraUnitHidden", "auraLooks", "auraByLook")),
    ("Damage meter after the fight: %s, %d spells, %d never secret. The game's setting for it: %s.", ("meter", "spells", "never", "meterOn")),
    ("Join: %d named, %d 'A or B', %d unnamed, %d spells with no cast, %d groups unplaced, %d mobs learned.",
     ("named", "maybe", "unnamed", "left", "unplaced", "learned")),
    ("Timeline: %d warnings shown, %d lines to chat, %d the client would not send, %d left out for the gap; %d casts asked 'on you'.",
     ("warned", "said", "blocked", "thinned", "aimed")),
)
# What a sentence says only when a count is above none, by that count's field: Diag.lua joins these, in the fields'
# order, into the sentence's last %s. %(field)d is a count said inside one
COMBAT_CLAUSES = {
    "threatOff": ", and it is of no use here",
    "auraCapped": ", %(auraCapped)d past the cap",
    "auraUnsure": ", %(auraUnsure)d let go because the game did not say who made them",
    "auraUnitHidden": ", %(auraUnitHidden)d aura events with the unit hidden",
    "auraLooks": "; the event did not list what was added %(auraLooks)d times, so the members' debuffs were looked through: %(auraByLook)d found that way",
}
_CC_COUNT = re.compile(r"%\((\w+)\)d")


def _minutes_utc(v):
    """A time kept to the minute (or, from a file read here, still in seconds) as "2026-12-09 17:20 UTC"; None for none."""
    if not _number(v) or v <= 0:
        return None
    secs = v * 60 if v < 10 ** 9 else v
    return datetime.datetime.fromtimestamp(secs, datetime.timezone.utc).strftime("%Y-%m-%d %H:%M UTC")


def combat_lines(data):
    """The diagnostics as readable lines: Diag.lua's sentences from diag (one whose fields the upload has none of is
    left out: that Cute Combat did not count it yet), any field they do not read, the saved errors."""
    d = data.get("diag") if isinstance(data.get("diag"), dict) else None
    errors = data.get("errors") if isinstance(data.get("errors"), list) else []
    ver = (d or {}).get("v") or next((e["v"] for e in reversed(errors) if e.get("v")), None) or "?"
    lines = ["Cute Combat %s" % ver]
    if d is None:
        lines.append("No fight seen yet.")
    else:
        began = _minutes_utc(d.get("when"))
        if began:
            lines[0] += ", the fight began %s" % began
        num = lambda k: d[k] if _number(d.get(k)) else 0  # noqa: E731
        said = set(("v", "when"))
        for fmt, fields in COMBAT_LINES:
            said.update(fields)
            if not any(k in d for k in fields):
                continue
            inside = set(n for k in fields if k in COMBAT_CLAUSES for n in _CC_COUNT.findall(COMBAT_CLAUSES[k]))
            args, tail = [], None
            for k in fields:
                if k in COMBAT_CLAUSES:
                    tail = (tail or "") + (COMBAT_CLAUSES[k] % dict((n, num(n)) for n in inside) if num(k) > 0 else "")
                elif k in inside:
                    continue
                elif k == "boss":
                    args.append(d.get("boss") or "no encounter")
                elif k == "meter":
                    args.append(d.get("meter") or "?")
                elif k == "meterOn":
                    args.append("on" if d.get(k) is True else "OFF (Options, Advanced, Enable Damage Meter)" if d.get(k) is False else "not readable")
                else:
                    args.append(num(k))
            lines.append(fmt % tuple(args if tail is None else args + [tail]))
        more = ["%s %s" % (k, json.dumps(d[k])) for k in sorted(d) if k not in said]
        if more:
            lines.append("Also in diag: " + ", ".join(more) + ".")
    if errors:
        lines.append("Errors kept: %d." % len(errors))
        for e in errors:
            lines.append("  %s, %s: %s" % (e.get("v") or "?", _minutes_utc(e.get("at")) or "no time", e["msg"].replace("\n", " / ")))
    else:
        lines.append("No errors kept.")
    return lines


def show_combat(raw_dir, n=1):
    """Print the newest n Cute Combat diagnostics kept in raw_dir, the newest last. Returns how many were printed."""
    files = sorted(f for f in os.listdir(raw_dir) if re.fullmatch(r"\d+-%s\.lua" % re.escape(COMBAT), f)) if os.path.isdir(raw_dir) else []
    if not files:
        print("no Cute Combat diagnostics in %s yet: python3 tools/probe_pull.py pulls what the uploader sent" % (
            os.path.relpath(raw_dir, REPO) if raw_dir.startswith(REPO) else raw_dir))
        return 0
    wheres = read_where(raw_dir)
    shown = files[-max(1, n):]
    for f in shown:
        uid = int(f.split("-")[0])
        try:
            kind, data = decode(open(os.path.join(raw_dir, f), encoding="utf-8").read())
        except (ValueError, LuaError, KeyError) as e:
            print("upload #%d could not be read: %s" % (uid, e))
            continue
        print("upload #%d%s" % (uid, ", from " + wheres[str(uid)] if str(uid) in wheres else ""))
        for line in combat_lines(data):
            print("  " + line)
    if len(files) > len(shown):
        print("(%d older kept: --cutecombat %d shows them all)" % (len(files) - len(shown), len(files)))
    return len(shown)


def decode(text):
    """(kind, data): what an upload holds. data is the JSON-shaped content; disc(data) finds the notes. QuestBank.lua and
    Cute_Quest.lua (Cute's copy of the engine) are read through the allow-list; Cute.lua (CuteDB: the guild's roster,
    GUIDs and, on officers' clients, members' Only-you values) is never read."""
    t = text.lstrip("\ufeff").strip()
    if re.match(r"^FPROBE[12]:", t):
        return "export", json.loads(t[t.index(":") + 1:])
    if re.match(r"^ForeverProbeDB\s*=", t):
        return "probe-savedvars", parse_savedvariables(t)["ForeverProbeDB"]
    if re.match(r"^QuestBankDB\s*=", t):
        return "questbank-savedvars", strip(parse_savedvariables(t)["QuestBankDB"])
    if re.match(r"^CuteQuestDB\s*=", t):
        return "cutequest-savedvars", strip(parse_savedvariables(t)["CuteQuestDB"])
    if re.match(r"^CuteCombatDB\s*=", t):
        return COMBAT, strip_combat(parse_savedvariables(t)["CuteCombatDB"])
    if re.match(r"^CuteDB\s*=", t):
        raise ValueError("a Cute.lua (the guild's roster and values): never read")
    raise ValueError("not an FPROBE export or a ForeverProbe/QuestBank SavedVariables file")


def disc_of(kind, data):
    """QuestBankDB.disc wherever the upload keeps it, or None."""
    if not isinstance(data, dict):
        return None
    if kind in SAVEDVARS:
        d = data.get("disc")
    else:
        qb = data.get("questbank")
        d = qb.get("disc") if isinstance(qb, dict) else None
    if isinstance(d, dict) and d.get("v") == 1 and isinstance(d.get("q"), dict):
        return d
    return None


# ------------------------------------------------------------------------------- which client wrote it
# QuestBank also loads on Classic Era (Interface 11507), and the uploader watches every game folder: what an Era
# character saw must not count as seen in Forever. The Forever client's interface numbers are 16xxx.
FIRST_FOREVER_BUILD = 69876  # the oldest Forever build datamined (research/wago/1.60.1.69876): a lower build is another client


def forever_iface(v):
    """True for a Forever interface number, False for another client's, None when there is none."""
    try:
        v = int(v)
    except (TypeError, ValueError):
        return None
    return 16000 <= v <= 16999


def from_forever(data):
    """Whether a QuestBank.lua's notes (disc, turnins, live), or ForeverProbe's copy of the disc, came from the Forever
    client. The interface stamp decides (disc.iface from QuestBank 3.6.0, diag.addons.iface from 3.5.2). An unstamped
    file goes by its build; with no build either it is kept, since every unstamped upload so far came from Forever."""
    disc = data.get("disc") if isinstance(data.get("disc"), dict) else {}
    diag = data.get("diag") if isinstance(data.get("diag"), dict) else {}
    addons = diag.get("addons") if isinstance(diag.get("addons"), dict) else {}
    for v in (disc.get("iface"), addons.get("iface")):
        if forever_iface(v) is not None:
            return forever_iface(v)
    try:
        return int(str(disc.get("build") or addons.get("build")).split(".")[-1]) >= FIRST_FOREVER_BUILD
    except (TypeError, ValueError):
        return True


# --------------------------------------------------------------------------------------- the merge
def empty():
    return {"meta": {"last_id": 0, "uploads": 0, "with_notes": 0, "sources": {}, "pulled": None},
            "q": {}, "npc": {}, "offer": {}, "chain": {}, "item": {}, "seen": {}, "seen_at": {}, "os": {}, "loot": {}}


# ----------------------------------------------------------------------------------- the XP seen
CUT_DAY = "2026-10-02"  # Blizzard's dungeon-XP cut landed with build 70170 late on 2026-10-01; hand-ins dated before this day are pre-cut
AT_CUT = 16  # a hand-in's time is read to the minute ("2026-10-22 18:04"): the uploader cuts the seconds off before it
             # sends, so the dedup of seen_at must not tell a file counted to the second from its minute-cut re-upload


def _at(v):
    """A dated row's time cut to the minute (a date alone stays a date), or the value as it was when it is no string."""
    return v[:AT_CUT] if isinstance(v, str) else v


def cut_seen_at(acc):
    """Once per disc.json: the seen_at keys stored to the second ("qid:at" and "live:qid:xp:at") cut to the minute, as
    merge_seen now reads every time, so an upload counted before the cut is not counted again when it comes back cut.
    meta.seen_at_cut marks it done."""
    meta = acc.setdefault("meta", {})
    if meta.get("seen_at_cut") == AT_CUT:
        return 0
    old = acc.get("seen_at") or {}
    out, moved = {}, 0
    for tag, v in old.items():
        parts = tag.split(":", 3 if tag.startswith("live:") else 1)
        parts[-1] = _at(parts[-1])
        new = ":".join(parts)
        moved += new != tag
        out[new] = v
    acc["seen_at"] = out
    meta["seen_at_cut"] = AT_CUT
    return moved


def merge_seen(acc, kind, data):
    """What the game paid: QuestBankDB.turnins (every hand-in, with the XP the event reported) and the
    player's own quest-window readings in QuestBankDB.live (src npc/log/turnin; party-shared ones are
    someone else's reading and are left out). Votes per quest, keyed "xp:level:build:src:era" where
    build is the client build the upload ran on (disc.build) and era is QuestBankDB.liveEra (the
    addon's purge of pre-cut readings: 0 means the table may still hold them; hand-ins carry 9, each
    one is dated). gen_data.py decides what counts."""
    if kind not in SAVEDVARS or not isinstance(data, dict):
        return 0
    disc = data.get("disc") if isinstance(data.get("disc"), dict) else {}
    try:
        build = int(disc.get("build") or 0)
    except (TypeError, ValueError):
        build = 0
    try:
        era = int(data.get("liveEra") or 0)
    except (TypeError, ValueError):
        era = 0
    seen = acc.setdefault("seen", {})
    cut_seen_at(acc)
    counted = acc.setdefault("seen_at", {})  # "qid:at" of hand-ins already counted: the same growing file comes back upload after upload
    n = 0

    def vote(qid, xp, lvl, src, e, at=None):
        nonlocal n
        try:
            qid, xp, lvl = int(qid), int(xp), int(lvl or 0)
        except (TypeError, ValueError):
            return
        if qid <= 0 or xp <= 0:
            return
        # a dated row speaks for itself: a hand-in before the cut is pre-cut whatever build uploaded it (the client
        # writes the build at login, and QuestBankDB.turnins is never pruned); build 0 marks it
        b = 0 if (isinstance(at, str) and at[:10] < CUT_DAY) else build
        key = "%d:%d:%d:%s:%d" % (xp, lvl, b, src, e)
        q = seen.setdefault(str(qid), {})
        q[key] = q.get(key, 0) + 1
        n += 1

    mine = set()
    for t in data.get("turnins") or []:
        if isinstance(t, dict) and not t.get("hidden") and isinstance(t.get("xp"), (int, float)):
            tag = "%s:%s" % (t.get("id"), _at(t.get("at")))  # to the minute: the same hand-in with or without its seconds
            try:
                mine.add((int(t.get("id")), int(t["xp"])))
            except (TypeError, ValueError):
                pass
            if t.get("at") and tag in counted:
                continue
            counted[tag] = 1
            vote(t.get("id"), t["xp"], t.get("level"), "turnin", 9, t.get("at"))
    live = data.get("live") if isinstance(data.get("live"), dict) else {}
    for qid, v in live.items():
        if isinstance(v, dict) and v.get("src") in ("npc", "log", "turnin") and isinstance(v.get("full"), (int, float)):
            try:
                if (int(qid), int(v["full"])) in mine:
                    continue  # the hand-in's own copy, counted above
            except (TypeError, ValueError):
                pass
            if v.get("at"):  # a dated reading (3.4.6+) counts once across uploads; older ones carry no date
                tag = "live:%s:%s:%s" % (qid, v["full"], _at(v["at"]))
                if tag in counted:
                    continue
                counted[tag] = 1
            vote(qid, v["full"], v.get("lvl"), v["src"], era, v.get("at"))
    return n


def _vote(table, key, value):
    votes = table.setdefault(str(key), {})
    votes[str(value)] = votes.get(str(value), 0) + 1


def merge_disc(acc, d):
    """One upload's notes into the accumulator. Lists are unioned, contested values are counted."""
    for qid, q in (d.get("q") or {}).items():
        if not isinstance(q, dict):
            continue
        a = acc["q"].setdefault(str(qid), {"n": 0, "xp": {}, "from": [], "to": []})
        a["n"] += 1
        if q.get("t"):
            a["t"] = q["t"]
        for f in ("lv", "g"):
            if isinstance(q.get(f), (int, float)) and q[f] > 0:
                a[f] = int(q[f])
        if isinstance(q.get("min"), (int, float)) and 0 < q["min"] < 99:
            a["min"] = min(a.get("min", 99), int(q["min"]))
        if isinstance(q.get("paid"), (int, float)) and q["paid"] > 0:
            a["paid"] = a.get("paid", 0) + int(q["paid"])
        for lvl, xp in (q.get("xp") or {}).items():
            if isinstance(xp, (int, float)) and xp > 0:
                _vote(a["xp"], lvl, int(xp))
        for f in ("from", "to"):
            for who in q.get(f) or []:
                if isinstance(who, str) and who not in a[f]:
                    a[f].append(who)
        # the reward items the quest window showed (QuestBank 3.5.7+): the newest upload's list stands
        rw = q.get("rw")
        if isinstance(rw, dict):
            a["rw"] = {k: [int(x) for x in (rw.get(k) or []) if isinstance(x, (int, float)) or str(x).isdigit()] for k in ("c", "r")}
    for key, n in (d.get("npc") or {}).items():
        if not isinstance(n, dict):
            continue
        a = acc["npc"].setdefault(str(key), {"p": {}})
        if n.get("n"):
            a["n"] = n["n"]
        for spot in n.get("p") or []:
            if isinstance(spot, str):
                a["p"][spot] = a["p"].get(spot, 0) + 1
    for npc, offers in (d.get("offer") or {}).items():
        if not isinstance(offers, dict):
            continue
        a = acc["offer"].setdefault(str(npc), {})
        for qid, lvl in offers.items():
            if isinstance(lvl, (int, float)) and 0 < lvl < 99:
                a[str(qid)] = min(a.get(str(qid), 99), int(lvl))
    for step, flag in (d.get("chain") or {}).items():
        if flag:
            acc["chain"][str(step)] = acc["chain"].get(str(step), 0) + 1
    for item, qid in (d.get("item") or {}).items():
        if isinstance(qid, (int, float)):
            acc["item"][str(item)] = int(qid)


# ----------------------------------------------------------------------------- where objectives tick
# QuestBank 3.6.0 notes, on the Forever client, where the player stood each time an objective of a quest in the log
# moved on: QuestBankDB.disc.os = { [questId] = { [objective index] = { t = "monster", p = { {map, x, y, n}, ... } } } },
# x and y in permille of that map, n the sightings the addon merged into the point (it merges within 15 permille, keeps
# 8 points per objective and 400 quests). Kept in disc.json under "os" in the same shape, each point as
# [map, x, y, n, votes, last]: votes is how many uploads had a point there, n the most sightings one upload had there
# (the same growing file comes back upload after upload, so adding them up would count the same kills again), last the
# upload with spots that last had it (meta.with_spots then). gen_data.py turns them into the map's "seen in players'
# games" spots, weighing each point by n. Next to os the addon keeps osN and osAt, counters it bumps on every sighting
# (which quest it touched last): they are no spot and no note, so neither digest sees them.
SPOT_KEYS = ("os", "osAt", "osN")  # what QuestBankDB.disc keeps for the spots
SPOT_NEAR = 15    # permille: a point this close on the same map is the same point (the addon's own rule)
SPOT_KEEP = 40    # points kept per objective in disc.json; past that the ones no upload has had for longest go, so a
                  # spot that moved in a later build gets in and the old one fades, however many votes it had
SPOT_W = 20       # sightings one point weighs at most on the map (gen_data.py's GAME_W): the tie-break when pruning
SPOT_UPLOAD = (400, 8)  # quests and points per objective the addon keeps: a file over that is read up to it
SPOT_TYPES = {"monster", "item", "object", "event", "areatrigger", "log", "reputation", "player", "progressbar", "spell", "currency"}
# QuestBank 3.6.2 also notes, on the Forever client, who dropped what: QuestBankDB.disc.loot = { ["c<creature id>" or
# "o<object id>"] = { im = instance map, d = difficulty (or m = uiMap outdoors), e = encounter id of the kill it belongs
# to, ex = true when the game's own creature list said so, n = times looted, b = build, i = { [item id] = windows it was
# in } } }, with lootN and lootAt as counters like osN and osAt. Never a name, the player's or the creature's: the site
# names the ids (tools/apply_loot.py). Kept in disc.json under "loot" with votes per upload: u uploads had the source,
# n the most times one upload had looted it (the same growing file comes back, so adding up would count kills again),
# b the newest build, m/im/d/e/ei votes per value (ei: an encounter linked by time, not by the game's list), i per item
# {v uploads, n most windows in one upload}, last the upload with loot that last had it (meta.with_loot then).
LOOT_KEYS = ("loot", "lootAt", "lootN")  # what QuestBankDB.disc keeps for the loot sources
LOOT_UPLOAD = (400, 40)                  # sources, and items per source, the addon keeps: a file over that is read up to it
# QuestBank's quest survey (Survey.lua), on the Forever client: what the game answered when QuestBank asked about a
# quest by id, once per account and client build. QuestBankDB.disc.survey = { [questId] = { t = the quest's title,
# c = { item ids to choose from }, r = { item ids always given } (both missing when the game didn't send the rewards
# whole, both empty when the quest gives no items), xp = the XP at the player's level then, pl = that level, money =
# copper when it pays any, lvl = the quest's level, b = the client build } }, and next to it surveyNo =
# { [questId] = tries that failed on this build }, surveyB, that build, and surveyCheck, whether the game showed the
# items of the quests it checks against. Kept in disc.json under "sv": per quest u uploads that had
# it, b the newest build, and votes per upload for each title (t), level (lv), XP reading ("xp@level"), money (m) and
# reward set (rw: "c1,c2|r1" -> [uploads, newest build]); "sv_no" counts the uploads whose game never answered (three
# tries). Quest titles and numbers only: a player's name is nowhere in it, and nothing else of the record is read.
SURVEY_KEYS = ("survey", "surveyNo", "surveyB", "surveyCheck")
SURVEY_UPLOAD = 8000                     # quests read from one upload at most (the client knows about 6,600)
# QuestBank 6.2's world notes (Finds.lua) and the ones uploaded before and merged by nothing (Camp.lua's sellers,
# Guide.lua's trainers, Walk.lua's trails, Travel.lua's rides): a part with its own digest, each file one voice
WORLD_KEYS = ("find", "flown", "rides", "sell", "trainer", "walk", "qtime")
EXTRA_KEYS = SPOT_KEYS + LOOT_KEYS + SURVEY_KEYS + WORLD_KEYS + ("findAt", "findN", "qtimeAt", "qtimeN", "token")  # what the notes' digest leaves out


def _pairs(v):
    """(key, value) of a Lua table read back as an object, or (keys 1..n) as a list."""
    if isinstance(v, dict):
        return list(v.items())
    if isinstance(v, list):
        return [(i + 1, x) for i, x in enumerate(v)]
    return []


def _whole(v, lo, hi):
    """A number from a saved file as an int in lo..hi, or None (true/false and strings are not numbers here)."""
    if isinstance(v, bool) or not isinstance(v, (int, float)) or v != v or v in (float("inf"), float("-inf")):
        return None
    v = int(v + 0.5) if v >= 0 else -int(-v + 0.5)
    return v if lo <= v <= hi else None


def _key(k, hi):
    """A table key (a quest id, an objective index) as an int in 1..hi, or None."""
    try:
        return _whole(int(k), 1, hi)
    except (TypeError, ValueError):
        return None


def _spot(p):
    """(map, x, y, n) of one point {map, x, y, n}, or None."""
    if isinstance(p, dict):
        p = [p.get(k, p.get(str(i + 1))) for i, k in enumerate("mxyn")]
    if not isinstance(p, list) or len(p) < 3:
        return None
    m, x, y = _whole(p[0], 1, 99999), _whole(p[1], 0, 1000), _whole(p[2], 0, 1000)
    n = 1 if len(p) < 4 or p[3] is None else _whole(p[3], 1, 10 ** 9)
    if None in (m, x, y, n):
        return None
    return m, x, y, min(n, 999)  # one odd file's count can't outweigh everyone's


def _sans_spots(d):
    """The disc without its objective spots and loot sources, and the addon's counters for them (os and loot have a
    digest each): an upload whose only change is new spots or a new loot window, or a sighting the addon left out,
    doesn't count its notes again, and the digests stored before the spots and the loot existed still match."""
    if isinstance(d, dict) and any(k in d for k in EXTRA_KEYS):
        return {k: v for k, v in d.items() if k not in EXTRA_KEYS}
    return d


def merge_spots(acc, spots):
    """One upload's QuestBankDB.disc.os into disc.json's "os". Each stored point gets one vote from an upload however
    many of its points fall on it; a point no stored one is near is added. Only numbers and the game's objective type
    are kept. Over SPOT_KEEP points, the ones no upload has had for longest go (then the least seen): this upload's
    points always stay. Returns the number of points voted for; an upload that votes for any counts in
    meta.with_spots."""
    out = acc.setdefault("os", {})
    meta = acc.setdefault("meta", {})
    stamp = meta.get("with_spots", 0) + 1
    quests = {}  # quest -> its objectives; a quest written twice ([33] and ["033"]) is read once
    for k, objs in _pairs(spots):
        q = _key(k, 999999)
        if q and q not in quests:
            quests[q] = objs
    voted = 0
    for qid in sorted(quests)[:SPOT_UPLOAD[0]]:
        done = set()  # and an objective written twice
        for idx, ob in _pairs(quests[qid]):
            idx = _key(idx, 16)
            if not idx or idx in done or not isinstance(ob, dict):
                continue
            done.add(idx)
            pts = [s for s in (_spot(p) for _, p in _pairs(ob.get("p"))) if s]
            if not pts:
                continue
            pts = sorted(pts, key=lambda s: -s[3])[:SPOT_UPLOAD[1]]
            a = out.setdefault(str(qid), {}).setdefault(str(idx), {"p": []})
            t = ob.get("t")
            if isinstance(t, str) and t.lower() in SPOT_TYPES:
                a["t"] = t.lower()
            stored = a["p"]
            for p in stored:
                p.extend([0] * (6 - len(p)))  # a point stored without its last upload: the stalest
            got = {}  # stored point -> [sightings, x * sightings, y * sightings] from this upload
            for m, x, y, n in pts:
                near, best = None, SPOT_NEAR * SPOT_NEAR
                for i, p in enumerate(stored):
                    d = (p[1] - x) ** 2 + (p[2] - y) ** 2
                    if p[0] == m and d <= best:
                        near, best = i, d
                if near is None:
                    stored.append([m, x, y, 0, 0, 0])
                    near = len(stored) - 1
                g = got.setdefault(near, [0, 0, 0])
                g[0] += n; g[1] += x * n; g[2] += y * n
            for i, (n, sx, sy) in got.items():
                p, v = stored[i], stored[i][4]
                # the place moves to the mean of the uploads that had it, each upload one share
                p[1] = int((p[1] * v + sx / n) / (v + 1) + 0.5)
                p[2] = int((p[2] * v + sy / n) / (v + 1) + 0.5)
                p[3], p[4], p[5] = max(p[3], n), v + 1, stamp
            if len(stored) > SPOT_KEEP:
                stored.sort(key=lambda p: (-p[5], -min(p[3], SPOT_W), -p[4], p[0], p[1], p[2]))
                del stored[SPOT_KEEP:]
            stored.sort(key=lambda p: (-p[4], -p[3], p[0], p[1], p[2]))
            voted += sum(1 for p in stored if p[5] == stamp)
    if voted:
        meta["with_spots"] = stamp
    return voted


_LOOT_KEY = re.compile(r"^[co]\d{1,8}$")


def merge_loot(acc, loot):
    """One upload's QuestBankDB.disc.loot into disc.json's "loot". One vote per upload per fact (a source had, a map,
    a difficulty, an encounter, an item), and a max rather than a sum for the counts, since the same growing file comes
    back upload after upload. Only keys of the addon's shape and numbers in range are read, up to the addon's own caps;
    a string anywhere is left out, so no name gets in whatever a file holds. Returns the number of sources voted for;
    an upload that votes for any counts in meta.with_loot."""
    out = acc.setdefault("loot", {})
    meta = acc.setdefault("meta", {})
    stamp = meta.get("with_loot", 0) + 1
    sources = {}
    for k, rec in _pairs(loot):
        if isinstance(k, str) and _LOOT_KEY.match(k) and k not in sources and isinstance(rec, dict):
            sources[k] = rec
    voted = 0
    for key in sorted(sources)[:LOOT_UPLOAD[0]]:
        rec = sources[key]
        items = {}
        for iid, n in _pairs(rec.get("i")):
            iid, n = _key(iid, 999999), _whole(n, 1, 10 ** 9)
            if iid and n and iid not in items:
                items[iid] = min(n, 999)
        if not items:
            continue  # a source with no item is no loot record
        a = out.setdefault(key, {"u": 0, "n": 0, "b": 0, "m": {}, "im": {}, "d": {}, "e": {}, "ei": {}, "i": {}, "last": 0})
        a["u"] += 1
        n = _whole(rec.get("n"), 1, 10 ** 9)
        a["n"] = max(a["n"], min(n, 999) if n else 1)  # one odd file's count can't outweigh everyone's
        a["b"] = max(a["b"], _whole(rec.get("b"), 1, 9999999) or 0)
        for f, hi in (("m", 99999), ("im", 99999), ("d", 9999)):
            v = _whole(rec.get(f), 0 if f == "d" else 1, hi)
            if v is not None:
                a[f][str(v)] = a[f].get(str(v), 0) + 1
        e = _whole(rec.get("e"), 1, 999999)
        if e:
            f = "e" if rec.get("ex") is True else "ei"
            a[f][str(e)] = a[f].get(str(e), 0) + 1
        for iid in sorted(items, key=lambda i: (-items[i], i))[:LOOT_UPLOAD[1]]:
            it = a["i"].setdefault(str(iid), {"v": 0, "n": 0})
            it["v"] += 1
            it["n"] = max(it["n"], items[iid])
        a["last"] = stamp
        voted += 1
    if voted:
        meta["with_loot"] = stamp
    return voted


def _ids(v):
    """A list of item ids from a saved file (a Lua array reads back as a list, an empty table as {}), or None."""
    if isinstance(v, dict) and not v:
        return []
    if isinstance(v, dict):
        v = [x for _, x in sorted(((int(k), x) for k, x in v.items() if str(k).isdigit()))]
    if not isinstance(v, list):
        return None
    out = []
    for x in v:
        x = _whole(x, 1, 9999999)
        if x is None:
            return None  # a hidden or odd slot: the list isn't whole
        if x not in out:
            out.append(x)
    return out


def merge_survey(acc, survey, no=None):
    """One upload's QuestBankDB.disc.survey (and surveyNo) into disc.json's "sv" (and "sv_no"). One vote per upload per
    fact; a reward set also keeps the newest build that read it, since Blizzard changes rewards between builds. A title
    is kept only as the quest's own (a short string with no escape codes). Returns the number of quests voted for."""
    out = acc.setdefault("sv", {})
    quests = {}
    for k, rec in _pairs(survey):
        q = _key(k, 999999)
        if q and q not in quests and isinstance(rec, dict):
            quests[q] = rec
    voted = 0
    for qid in sorted(quests)[:SURVEY_UPLOAD]:
        rec = quests[qid]
        a = out.setdefault(str(qid), {"u": 0, "b": 0, "t": {}, "lv": {}, "xp": {}, "m": {}, "rw": {}})
        a["u"] += 1
        b = _whole(rec.get("b"), 1, 99999999) or 0
        a["b"] = max(a["b"], b)
        t = rec.get("t")
        if isinstance(t, str) and 0 < len(t.strip()) <= 120 and "|" not in t and not any(ord(ch) < 32 for ch in t):
            t = " ".join(t.split())
            a["t"][t] = a["t"].get(t, 0) + 1
        lv = _whole(rec.get("lvl"), 1, 200)
        if lv:
            a["lv"][str(lv)] = a["lv"].get(str(lv), 0) + 1
        xp, pl = _whole(rec.get("xp"), 1, 10 ** 7), _whole(rec.get("pl"), 1, 200)
        if xp and pl:
            k = "%d@%d" % (xp, pl)
            a["xp"][k] = a["xp"].get(k, 0) + 1
        m = _whole(rec.get("money"), 0, 10 ** 9)
        if m is not None:
            a["m"][str(m)] = a["m"].get(str(m), 0) + 1
        c, r = _ids(rec.get("c")), _ids(rec.get("r"))
        if c is not None and r is not None:
            k = ",".join(str(x) for x in c) + "|" + ",".join(str(x) for x in r if x not in c)
            v = a["rw"].setdefault(k, [0, 0])
            v[0], v[1] = v[0] + 1, max(v[1], b)
        voted += 1
    if no is not None:
        out_no = acc.setdefault("sv_no", {})
        for k, n in _pairs(no):
            q, n = _key(k, 999999), _whole(n, 0, 99)
            if q and n is not None and n >= 3:
                out_no[str(q)] = out_no.get(str(q), 0) + 1
    return voted


def merge_probe(acc, kind, data):
    """What players' games showed, without a name in it: the spells a class (and the racials a race) had learned and the
    lowest level a character was seen with each, the XP each level needs, the item ids in bags and gear, item tooltips,
    and what trainers' windows offered (rank, level, cost, whether it could be learned then). Two sources: QuestBankDB.game (QuestBank 3.6.0+, written on the Forever client only: one reading per
    class and race, and tooltips) and ForeverProbe's own snapshots and tooltips (ForeverProbe.lua and FPROBE2 exports
    from installs that still have it). Kept in disc.json under "probe" (research/, never published);
    tools/apply_probe_spells.py takes the spells to the site's spellbook, tools/scavenge_items.py the items and tooltips."""
    if not isinstance(data, dict):
        return
    if kind in SAVEDVARS:
        g = data.get("game")
        if not isinstance(g, dict) or forever_iface(g.get("iface")) is not True:
            return  # no block, or another client's: QuestBank writes it on Forever only, and an odd file is skipped all the same
        snaps, tips_in, trainers = g.get("snap"), g.get("items"), None
    elif kind in ("probe-savedvars", "export"):
        snaps, tips_in, trainers = data.get("snapshots"), data.get("items"), data.get("trainers")
    else:
        return
    pr = acc.setdefault("probe", {"spells": {}, "racials": {}, "items": {}, "trainers": {}})
    if any(not isinstance(v, dict) or "s" not in v for v in (pr.get("trainers") or {}).values()):
        # disc.json before 2026-10-09 kept only cost votes per service name; --rebuild reads the uploads again
        pr["trainers"] = {}
    snaps = list(snaps.values()) if isinstance(snaps, dict) else (snaps if isinstance(snaps, list) else [])
    had = set()  # the item ids this upload showed: each counts once, however many characters or readings carried it
    xpmax = set()  # (level, XP the level needs) pairs this upload showed, once each like the items
    for sn in snaps:
        if not isinstance(sn, dict) or forever_iface(sn.get("interface")) is False:
            continue
        cls, race, lvl = str(sn.get("class") or "").upper(), str(sn.get("race") or ""), sn.get("level")
        if not cls or not isinstance(lvl, (int, float)) or lvl < 1:
            continue
        if isinstance(sn.get("xpMax"), (int, float)) and sn["xpMax"] > 0:
            xpmax.add((str(int(lvl)), str(int(sn["xpMax"]))))
        book = pr["spells"].setdefault(cls, {})
        for sid in sn.get("spells") or []:
            try:
                sid = str(int(sid.get("id") if isinstance(sid, dict) else sid))
            except (TypeError, ValueError):
                continue
            book[sid] = min(book.get(sid, 99), int(lvl))
            if race:
                pr["racials"].setdefault(race, {})[sid] = 1
        for it in sn.get("items") or []:
            try:
                had.add(str(int(it.get("id") if isinstance(it, dict) else it)))
            except (TypeError, ValueError):
                continue
    for iid in had:
        pr["items"][iid] = pr["items"].get(iid, 0) + 1
    for lv, need in xpmax:
        votes = pr.setdefault("xpmax", {}).setdefault(lv, {})
        votes[need] = votes.get(need, 0) + 1
    # item tooltips as the game showed them: the newest build's copy of each wins, then the newest reading; English
    # clients only, since the site parses the game's English wording. cv is the client version ("1.60.1") from the
    # tooltip's own b ("1.60.1.70205"). A b that is a build alone carries none: ForeverProbe wrote those, and QuestBank
    # keeps them as they were when it copies ForeverProbe's tooltips in, while QuestBankDB.game.client is whatever
    # client wrote the file last, not the one that read the tooltip
    tips = pr.setdefault("tips", {})
    for iid, it in (tips_in.items() if isinstance(tips_in, dict) else []):
        if not isinstance(it, dict) or not it.get("n"):
            continue
        if it.get("lc") and str(it["lc"]) not in ("enUS", "enGB"):
            continue
        x = it.get("x")
        x = x if isinstance(x, list) else ([] if isinstance(x, dict) and not x else None)
        if not x:  # no lines: an older addon's half-read record, or an empty table; never a tooltip worth keeping
            continue
        parts = str(it.get("b") or "0").split(".")
        try:
            b = int(parts[-1])
        except ValueError:
            b = 0
        cv = ".".join(parts[:-1]) if len(parts) == 4 else None
        if b and b < FIRST_FOREVER_BUILD:
            continue  # an older client's tooltip (an Era ForeverProbe.lua or export): not Forever's numbers
        at = _minute(it.get("at")) if isinstance(it.get("at"), (int, float)) else 0
        old = tips.get(str(iid))
        if old and (int(old.get("b") or 0), _minute(old.get("at") or 0)) > (b, at):
            continue  # (a reading kept before the cut to the minute is in seconds: compared in minutes)
        tips[str(iid)] = {"b": b, "at": at, "n": it["n"], "q": it.get("q"), "l": it.get("l"), "r": it.get("r"), "el": it.get("el"),
                          "c": it.get("c"), "u": it.get("u"), "e": it.get("e"), "ic": it.get("ic"), "x": [str(v) for v in x][:40]}
        if cv:
            tips[str(iid)]["cv"] = cv
    # trainer windows: per trainer (NPC name and zone, and its id where the addon noted one) and per service (name and
    # rank) the level, cost and availability it showed, as votes. One visit votes once, however often its file arrives
    # again. A record's "chars" names the characters who opened the window: never read, never kept.
    for tr in list(trainers.values()) if isinstance(trainers, dict) else (trainers if isinstance(trainers, list) else []):
        if not isinstance(tr, dict):
            continue
        npc, zone = str(tr.get("npc") or "").strip(), str(tr.get("zone") or "").strip()
        svcs = [sv for sv in tr.get("services") or [] if isinstance(sv, dict) and (sv.get("n") or sv.get("name"))]
        if not npc or not svcs:
            continue
        rec = pr["trainers"].setdefault(npc + "|" + zone, {"npc": npc, "zone": zone, "visits": [], "s": {}})
        if isinstance(tr.get("id"), (int, str)) and str(tr["id"]).strip():
            rec["id"] = str(tr["id"]).strip()
        visit = _digest({"at": tr.get("at")} if tr.get("at") else {"s": svcs})[:12]
        if visit in rec["visits"]:
            continue
        rec["visits"].append(visit)
        for sv in svcs:
            name, rank = str(sv.get("n") or sv.get("name")), str(sv.get("r") or "")
            s = rec["s"].setdefault(name + "|" + rank, {"n": name, "r": rank, "lvl": {}, "c": {}, "t": {}})
            cost = sv.get("c") if sv.get("c") is not None else sv.get("cost")
            for key, val in (("lvl", sv.get("lvl")), ("c", cost), ("t", sv.get("t"))):
                if isinstance(val, (int, float)) and not isinstance(val, bool):
                    val = str(int(val))
                elif isinstance(val, str) and val:
                    val = val[:20]
                else:
                    continue
                s[key][val] = s[key].get(val, 0) + 1


def class_books(path=None):
    """Each class's spell names from the site's spellbooks (plan/plan-data.json), for telling class trainers apart."""
    path = path or os.path.join(REPO, "plan", "plan-data.json")
    if not os.path.exists(path):
        return {}
    out = {}
    for c in json.load(open(path)).get("classes") or []:
        bk = c.get("book") or {}
        names = {s[0] for t in bk.get("tabs") or [] for s in t.get("spells") or []} | {s[0] for s in bk.get("general") or []}
        ranks = {}
        for n, hdr in (bk.get("hdr") or {}).items():
            for a, b in hdr:
                m = re.match(r"Ranks (\d+)$", str(b or "")) or (re.match(r"(\d+)$", str(b or "")) if a == "Ranks" else None)
                if m:
                    ranks[n] = int(m.group(1))
        out[str(c.get("cls")).upper()] = {"names": names, "ranks": ranks}
    return out


def trainer_classes(acc, books):
    """Which class a trainer teaches: the class whose book holds most of its services by name and rank (a service whose
    name more than one class's book carries does not vote). The trainer gets "cls", each service it teaches from that
    book gets "cls" too; a profession trainer matches no book and gets none."""
    for rec in ((acc.get("probe") or {}).get("trainers") or {}).values():
        votes = {}
        for s in rec["s"].values():
            m = re.match(r"Rank (\d+)$", s["r"])
            own = [c for c, b in books.items() if s["n"] in b["names"] and (not m or int(m.group(1)) <= b["ranks"].get(s["n"], 99))]
            if len(own) == 1:
                votes[own[0]] = votes.get(own[0], 0) + 1
        best = max(votes, key=votes.get) if votes else None
        rec.pop("cls", None)
        for s in rec["s"].values():
            s.pop("cls", None)
        if best and votes[best] >= max(3, len(rec["s"]) // 2):
            rec["cls"] = best
            for s in rec["s"].values():
                if s["n"] in books[best]["names"]:
                    s["cls"] = best


def _digest(v):
    return hashlib.sha256(json.dumps(v, sort_keys=True, default=str).encode("utf-8")).hexdigest()[:20]


# ----------------------------------------------------------------------------------- the work a quest takes
# QuestBank's Timer.lua (6.2) notes per character the seconds of work at each quest's objectives: w over k looks of the
# log where its objectives moved. The characters' table never leaves the PC (the allow-list), so Finds.lua copies each
# completion measured in DUR_K looks or more into QuestBankDB.disc.qtime = { [quest id] = { w, k, lv, w, k, lv, ... } }
# (three numbers a completion) with no character and no time of day. Each is one sample: disc.json "dur" = { quest id: { sample: seconds } }, the sample
# named by a digest of the file's voice (below), the quest and its own numbers, so the same completion sent again is one
# sample. gen_data.py takes the median as the quest's work once three samples stand (DUR_MIN there). More than DUR_MAX
# seconds is no measure of a quest's work
DUR_K, DUR_MAX = 3, 4 * 3600


def merge_dur(acc, qtime, voter=""):
    """One upload's disc.qtime into disc.json's "dur"; returns how many samples were new."""
    out = acc.setdefault("dur", {})
    added = 0
    for qid, flat in _pairs(qtime):
        q = _key(qid, 999999)
        flat = [x for _, x in _pairs(flat)]
        if not q:
            continue
        for i in range(0, len(flat) - 2, 3):
            w, k, lv = flat[i], _whole(flat[i + 1], 1, 10 ** 6), _whole(flat[i + 2], 0, 200)
            if isinstance(w, bool) or not isinstance(w, (int, float)) or not k or k < DUR_K or not 0 < w <= DUR_MAX:
                continue
            key = _digest({"v": voter, "q": q, "w": round(w, 1), "k": k, "lv": lv})[:12]
            d = out.setdefault(str(q), {})
            if key not in d:
                d[key] = round(float(w), 1)
                added += 1
    return added


# ------------------------------------------------------------------------------------- one file, one voice
# QuestBank 6.2 (and Cute_Quest) keeps disc.token, a random token made once per saved file: what follows votes once per
# file however often its growing copy comes back. The voice is a digest of the token, never the token itself. Files
# from before 6.2 have none and share one voice, "u": however many there are, they count as one witness
def voice(disc):
    tok = disc.get("token") if isinstance(disc, dict) else None
    if isinstance(tok, str) and re.fullmatch(r"[0-9a-f]{16}", tok):
        return "t" + hashlib.sha256(("token:" + tok).encode()).hexdigest()[:11]
    return "u"


VOICES = 64  # voices kept per find, crossing, seller or trainer: past that the one heard longest ago goes
SOURCES = 16  # addresses kept per voice: past that the one heard from longest ago goes


# ------------------------------------------------------------------------------- one address, one witness
# A token is the file's, and one player can make two (two saved files, or one edited). The Worker keeps each upload's
# address as a hash (the rate limit's ip_hash) and its pull says it; what is kept here is a digest of that hash, never
# the hash or the address. disc.json "where" = { voice: { source: stamp } }: the addresses each voice's uploads came
# from. A find counts its witnesses, not its voices (witnesses): two files sent from one address are one
def source_of(ip_hash):
    """An upload's source from the pull's ip_hash (16 hex characters): "w" and a digest of it; "?" when the Worker did not
    say (a pull before it told, or a row without one): every such upload is one source together."""
    if isinstance(ip_hash, str) and re.fullmatch(r"[0-9a-f]{16}", ip_hash):
        return "w" + hashlib.sha256(("where:" + ip_hash).encode()).hexdigest()[:11]
    return "?"


def _heard_from(acc, who, where, stamp):
    """Voice who's upload came from source where (source_of's), at most SOURCES a voice."""
    srcs = acc.setdefault("where", {}).setdefault(who, {})
    srcs[where] = stamp
    if len(srcs) > SOURCES:
        for old in sorted(srcs, key=lambda x: (srcs[x], x))[:len(srcs) - SOURCES]:
            del srcs[old]


def witnesses(where, voices):
    """How many independent witnesses voices are: each matched to a source of its own (a bipartite matching), so two
    files from one address count once however many tokens they carry, and a player who moved still counts once. A voice
    no source was noted for (a file merged here with --merge, or by the selftests) is its own source."""
    srcs = {v: sorted(where.get(v) or {v: 0}) for v in voices}
    holder = {}

    def take(v, tried):
        for x in srcs[v]:
            if x not in tried:
                tried.add(x)
                if x not in holder or take(holder[x], tried):
                    holder[x] = v
                    return True
        return False
    return sum(1 for v in sorted(voices) if take(v, set()))


def _voted(table, key, who, rec, stamp):
    """rec as voice who's word on key (its latest replaces its earlier), at most VOICES voices."""
    votes = table.setdefault(key, {})
    rec["at"] = stamp
    votes[who] = rec
    if len(votes) > VOICES:
        for old in sorted(votes, key=lambda v: (votes[v].get("at", 0), v))[:len(votes) - VOICES]:
            del votes[old]


def _clean_title(t):
    """A title as the addon cleans it (Finds.lua, Cute's S.LABEL_MAX): one line, no escape codes or separators, at most
    60 bytes on a whole character; None when nothing is left or it isn't a string."""
    if not isinstance(t, str):
        return None
    t = re.sub(r"\s+", " ", re.sub(r"[\x00-\x1f\x7f]", " ", re.sub(r"[|;=]", "", t))).strip()
    b = t.encode("utf-8")[:60]
    t = b.decode("utf-8", "ignore").strip()
    return t or None


# ------------------------------------------------------------------------------------------------ finds
# QuestBank 6.2's Finds.lua notes what the world holds beyond quests: QuestBankDB.disc.find = { ["o<object>"|
# "c<creature>"|"i<item>"] = { p = { {uiMap, x, y, n}, ... } where the player stood (thousandths), h = { "class.subclass"
# = n } the kinds of the items an object gave, k = { item ids } the key-class items in the bags when it was opened,
# b = a book's title, r = a rare's level, n, v = build } }. disc.json "find" keeps each file's latest word per find:
# { key: { voice: { p, h, k, b, r, v, at } } }; finds_rows() below says what two files agree on
FIND_KEY = re.compile(r"^[oci]\d{1,9}$")
FIND_UPLOAD = 600   # finds read from one file at most (the addon keeps 400 objects and 200 rares)


def merge_find(acc, find, who, stamp):
    out = acc.setdefault("find", {})
    n = 0
    for key, rec in sorted(_pairs(find), key=lambda kv: str(kv[0]))[:FIND_UPLOAD]:
        if not (isinstance(key, str) and FIND_KEY.match(key) and isinstance(rec, dict)):
            continue
        r = {}
        pts = [s for s in (_spot(p) for _, p in _pairs(rec.get("p"))) if s][:40]
        if pts:
            r["p"] = [list(s) for s in pts]
        h = {}
        for k, c in _pairs(rec.get("h")):
            c = _whole(c, 1, 10 ** 6)
            if isinstance(k, str) and re.fullmatch(r"\d{1,2}\.\d{1,3}", k) and c:
                h[k] = c
        if h:
            r["h"] = dict(sorted(h.items(), key=lambda kv: -kv[1])[:6])
        keys = list(dict.fromkeys(x for x in (_whole(v, 1, 99999999) for _, v in _pairs(rec.get("k"))) if x))[:8]  # (the addon's order: most likely first)
        if keys:
            r["k"] = keys
        b = _clean_title(rec.get("b"))
        if b:
            r["b"] = b
        lv = _whole(rec.get("r"), 1, 100)
        if lv and key[0] == "c":
            r["r"] = lv
        v = _whole(rec.get("v"), 1, 99999999)
        if v:
            r["v"] = v
        if not (r.get("p") or r.get("b")):
            continue  # nothing placed and nothing read: no find
        _voted(out, key, who, r, stamp)
        n += 1
    return n


def lock_keys(path=None):
    """{key item id: [lock ids]} from the newest Forever client's Lock.csv: a lock's Type 1 entries name an item."""
    if path is None:
        wago = os.path.join(REPO, "research", "wago")
        builds = sorted((int(d.split(".")[-1]), d) for d in os.listdir(wago) if re.match(r"^1\.60\.\d+\.\d+$", d)
                        and os.path.exists(os.path.join(wago, d, "Lock.csv"))) if os.path.isdir(wago) else []
        if not builds:
            return {}
        path = os.path.join(wago, builds[-1][1], "Lock.csv")
    import csv
    out = {}
    for r in csv.DictReader(open(path, encoding="utf-8")):
        for i in range(8):
            if r.get("Type_%d" % i) == "1":
                item = int(r.get("_Index_%d" % i) or 0)
                if item > 0:
                    out.setdefault(item, []).append(int(r["ID"]))
    return out


FIND_NEAR = SPOT_NEAR  # thousandths: two files' points this close on one map are the same place (the addon's OS_NEAR)
# the secret chains' keys past their first step (docs/superpowers/specs/2026-10-21-forever-secrets-research.md, sections
# 2 and 3: the Keystone chain's three Fragments and its Stone Key, the Dormant Runestone, the Tome of Dalaran's Black
# Tome). What one of them opens is a chain's next step, shown only once you or two guild mates found it: never in
# finds.json, the site's /api/finds.json or D.FIND (gen_data.py reads this set too)
SECRET_KEYS = frozenset({281350, 284092, 284093, 281358, 281359, 276561})


def _key_spread(finds):
    """{key: how many finds, in every file, carry it among their key candidates}: a keyring carried everywhere is in
    many, a key in the few it opens."""
    spread = collections.Counter()
    for votes in finds.values():
        spread.update({x for rec in votes.values() for x in rec.get("k") or []})
    return spread


def finds_rows(acc, keys=None):
    """What two files agree on: [[uiMap, kind, id, "x,y;x,y", files, extra], ...], kind b (a book: extra its title), k (an
    object opened with a key Lock.csv names: extra that key), h (an object looted: extra its items' kind) or r (a rare:
    extra its level). A place ships when points of two files or more lie within FIND_NEAR of each other on one map (their
    mean, at most four places a map); a book's title or a level when two of those files say it. A key Lock.csv names
    when it was among the candidates of every one of those files that opened it by key (two at least: the key that
    opened it was in each one's bags) and, of those, is carried at the fewest finds (_key_spread); a tie names none, and
    the object stands as looted. An object a secret chain's key may have opened (SECRET_KEYS among any one file's
    candidates, wherever it stood) ships no row at all. Files count as witnesses (witnesses): two sent from one address
    are one, for a place, a title or a level and a key alike. Sorted."""
    keys = lock_keys() if keys is None else keys
    finds = acc.get("find") or {}
    where = acc.get("where") or {}
    spread = _key_spread(finds)
    rows = []
    for key, votes in sorted(finds.items()):
        kind0, fid = key[0], int(key[1:])
        if kind0 == "i":
            continue  # an item read has no place
        # (a secret chain's next step: one file that opened it with such a key is enough, wherever it stood; the files
        # that agree on a place may only have looted it, their opening not caught)
        if SECRET_KEYS & {x for rec in votes.values() for x in rec.get("k") or []}:
            continue
        by_map = {}
        for who, rec in votes.items():
            for m, x, y, _n in [tuple(p[:4]) for p in rec.get("p") or []]:
                by_map.setdefault(m, []).append((x, y, who))
        for m in sorted(by_map):
            pts, places = by_map[m], []
            # clusters: each point joins the first place within FIND_NEAR of its mean, else starts one
            for x, y, who in sorted(pts):
                for pl in places:
                    if (pl["x"] - x) ** 2 + (pl["y"] - y) ** 2 <= FIND_NEAR ** 2:
                        pl["pts"].append((x, y, who))
                        pl["x"] = sum(p[0] for p in pl["pts"]) / len(pl["pts"])
                        pl["y"] = sum(p[1] for p in pl["pts"]) / len(pl["pts"])
                        break
                else:
                    places.append({"x": x, "y": y, "pts": [(x, y, who)]})
            for pl in places:
                pl["w"] = witnesses(where, {p[2] for p in pl["pts"]})
            agreed = [pl for pl in places if pl["w"] >= 2]
            if not agreed:
                continue
            agreed.sort(key=lambda pl: (-pl["w"], pl["x"], pl["y"]))
            agreed = agreed[:4]
            who_here = {p[2] for pl in agreed for p in pl["pts"]}
            spots = ";".join("%d,%d" % (int(pl["x"] + 0.5), int(pl["y"] + 0.5)) for pl in agreed)
            files = max(pl["w"] for pl in agreed)

            def said(field, ok=lambda v: True):
                by = collections.defaultdict(set)
                for who in who_here:
                    v = votes[who].get(field)
                    for x in (v if isinstance(v, list) else [v]):
                        if x is not None and ok(x):
                            by[x].add(who)
                best = sorted(((x, witnesses(where, ws)) for x, ws in by.items()), key=lambda kv: (-kv[1], str(kv[0])))
                return best[0][0] if best and best[0][1] >= 2 else None
            if kind0 == "c":
                lv = said("r")
                rows.append([m, "r", fid, spots, files, lv or 0])
                continue
            keyed = sorted(who for who in who_here if votes[who].get("k"))
            both = set.intersection(*[set(votes[who]["k"]) for who in keyed]) if witnesses(where, set(keyed)) >= 2 else set()
            title = said("b")
            if title:
                rows.append([m, "b", fid, spots, files, title])
                continue
            best = sorted((x for x in both if x in keys), key=lambda x: (spread[x], x))
            if best and (len(best) == 1 or spread[best[0]] != spread[best[1]]):
                rows.append([m, "k", fid, spots, files, best[0]])
                continue
            kinds = collections.Counter()
            for who in who_here:
                for kk, c in (votes[who].get("h") or {}).items():
                    kinds[kk] += 1
            if kinds:
                rows.append([m, "h", fid, spots, files, sorted(kinds.items(), key=lambda kv: (-kv[1], kv[0]))[0][0]])
    return rows


# ------------------------------------------------------------------------------- what else a file shares
# The rest of QuestBank's world notes, each file's latest word per thing (votes per voice, as the finds):
#   "flown"  { "<TaxiNodes>><TaxiNodes>": { voice: [seconds, flights, Frequent Flier rank] } }  (disc.flown, 6.2)
#   "rides"  { "<kind>:<town>><town>" or "x:<map>:<x>,<y>><map>:<x>,<y>": { voice: { t, n, b, l, f } } }  (disc.rides: the
#            boat legs D.LINK knows, and 6.2's crossings no row knows, with the side that took them)
#   "sell"   { npc key: { voice: { n, p "uiMap:x,y", i [camp goods] } } }  (disc.sell, Camp.lua's camp-goods sellers)
#   "trainer" { npc key: { voice: { n, cl, m, x, y } } }  (disc.trainer: the class trainers players opened, Guide.lua)
#   "walk"   { voice: { continent: [cells] } }  (disc.walk: every 50-yard cell a file's trails pass through)
# Only numbers, ids, map places and the NPCs' own names are read: never anything of a player's
WALK_CELL = 50


def _place(v):
    """(c, wx, wy) of a {c, wx, wy} list, or None."""
    if not isinstance(v, (list, dict)):
        return None
    v = [x for _, x in _pairs(v)]
    if len(v) < 3:
        return None
    c, x, y = _whole(v[0], 0, 99999), _whole(v[1], -99999, 99999), _whole(v[2], -99999, 99999)
    return None if None in (c, x, y) else [c, x, y]


def merge_world(acc, d, who, stamp):
    """One upload's disc.flown, disc.rides, disc.sell, disc.trainer and disc.walk; returns how many things it spoke of."""
    n = 0
    for key, e in _pairs(d.get("flown")):
        if isinstance(key, str) and re.fullmatch(r"\d{1,5}>\d{1,5}", key) and isinstance(e, dict):
            secs, cnt = _whole(e.get("secs"), 1, 3600), _whole(e.get("n"), 1, 10 ** 6)
            if secs and cnt:
                _voted(acc.setdefault("flown", {}), key, who, {"s": secs, "n": cnt, "ff": _whole(e.get("ff"), 0, 9) or 0}, stamp)
                n += 1
    for key, e in _pairs(d.get("rides")):
        if not (isinstance(key, str) and isinstance(e, dict) and len(key) <= 120):
            continue
        if not (re.fullmatch(r"x:\d{1,6}:\d{1,4},\d{1,4}>\d{1,6}:\d{1,4},\d{1,4}", key) or re.fullmatch(r"[a-z]:[^|;=\n]{1,40}>[^|;=\n]{1,40}", key)):
            continue
        t, cnt = _whole(e.get("t"), 1, 7200), _whole(e.get("n"), 1, 10 ** 6)
        b, l = _place(e.get("b")), _place(e.get("l"))
        if t and cnt:
            rec = {"t": t, "n": cnt}
            if b:
                rec["b"] = b
            if l:
                rec["l"] = l
            if e.get("f") in ("A", "H"):
                rec["f"] = e["f"]  # the side that took it (6.2's crossings): a city's portal is one side's
            _voted(acc.setdefault("rides", {}), key, who, rec, stamp)
            n += 1
    for key, e in _pairs(d.get("sell")):
        if isinstance(key, str) and re.fullmatch(r"c\d{1,9}", key) and isinstance(e, dict):
            p = e.get("p")
            items = sorted({x for x in (_whole(v, 1, 99999999) for _, v in _pairs(e.get("i"))) if x})[:20]
            if isinstance(p, str) and re.fullmatch(r"\d{1,6}:\d{1,3}(\.\d+)?,\d{1,3}(\.\d+)?", p) and items:
                _voted(acc.setdefault("sell", {}), key, who, {"n": _clean_title(e.get("n")), "p": p, "i": items}, stamp)
                n += 1
    for key, e in _pairs(d.get("trainer")):
        if isinstance(key, str) and re.fullmatch(r"c\d{1,9}", key) and isinstance(e, dict):
            cl, m = _whole(e.get("cl"), 1, 20), _whole(e.get("m"), 1, 99999)
            x, y = e.get("x"), e.get("y")
            if cl and m and all(isinstance(v, (int, float)) and not isinstance(v, bool) and 0 <= v <= 100 for v in (x, y)):
                _voted(acc.setdefault("trainer", {}), key, who, {"n": _clean_title(e.get("n")), "cl": cl, "m": m,
                                                                  "x": round(x, 1), "y": round(y, 1)}, stamp)
                n += 1
    cells = {}
    for c, trails in _pairs(d.get("walk")):
        c = _whole(int(c), 0, 99999) if str(c).isdigit() else None
        if c is None:
            continue
        got = set()
        for _, tr in _pairs(trails):
            xs = [x for _, x in _pairs(tr)]
            for i in range(0, len(xs) - 1, 2):
                x, y = _whole(xs[i], -99999, 99999), _whole(xs[i + 1], -99999, 99999)
                if x is not None and y is not None:
                    got.add((x // WALK_CELL + 2000) * 10000 + (y // WALK_CELL + 2000))
                if len(got) >= 20000:
                    break
        if got:
            cells[str(c)] = sorted(got)
    if cells:
        walk = acc.setdefault("walk", {})
        if who == "u":  # (the files before 6.2, one voice: their cells together)
            old = walk.get(who) or {}
            cells = {c: sorted(set(old.get(c) or []) | set(v)) for c, v in cells.items()}
            cells.update({c: v for c, v in old.items() if c not in cells and c != "at"})
        walk[who] = dict(cells, at=stamp)
        n += 1
    return n


def merge_upload(acc, text, source="local", where=None):
    """Decode one upload and merge it. Returns (kind, had_notes). where is the upload's source (source_of: where the
    Worker says it came from, "?" when it did not say), None for a file merged here, its voice its own witness. The
    same notes arriving again (an unchanged file re-sent, or ForeverProbe's copy of QuestBank's notes next to
    QuestBank's own file) are merged once. A QuestBank.lua has three
    parts with a digest each, its notes (disc, turnins, live), where its objectives ticked (disc.os) and QuestBankDB.game,
    so a file where only a tooltip or a spot changed still brings that, and one where only the notes changed doesn't
    count its items or vote for its spots again. Notes from a client other than Forever are left out, spots too."""
    kind, data = decode(text)
    if kind == COMBAT:
        return kind, False  # (Cute Combat's diagnostics: kept beside the others, no part of QuestBank's data)
    if kind == "cutequest-savedvars":
        source = "cute"  # (Cute's copy of the engine: counted apart, merged the same)
    meta = acc["meta"]
    meta["uploads"] += 1
    meta["sources"][source] = meta["sources"].get(source, 0) + 1
    seen_hashes = meta.setdefault("hashes", [])
    fresh = spotted = False
    if kind in SAVEDVARS and isinstance(data, dict):
        g = data.get("game")
        if isinstance(g, dict) and g:
            h = _digest({"game": g})
            if h not in seen_hashes:
                seen_hashes.append(h)
                merge_probe(acc, kind, data)
                fresh = True
        if not from_forever(data):
            meta["other_client"] = meta.get("other_client", 0) + 1
            return kind, False
        # the spots come from QuestBank's own file only: ForeverProbe's copy of the disc carries the same ones, and an
        # old tray still sends both files
        spots = (disc_of(kind, data) or {}).get("os")
        if spots:
            h = _digest({"os": spots})
            if h not in seen_hashes:
                seen_hashes.append(h)
                spotted = merge_spots(acc, spots) > 0
                fresh = True
        # who dropped what (QuestBank 3.6.2+), a part of its own the same way: a new loot window votes without the
        # notes counting again, and new notes don't vote for the same windows again
        loot = (disc_of(kind, data) or {}).get("loot")
        if loot:
            h = _digest({"loot": loot})
            if h not in seen_hashes:
                seen_hashes.append(h)
                spotted = merge_loot(acc, loot) > 0 or spotted
                fresh = True
        # what the world holds (Finds.lua: objects, rares, books), the flights, crossings, sellers, trainers and trails,
        # and the work quests took (Timer.lua, by way of disc.qtime): each file's latest word, one voice a file
        disc = disc_of(kind, data) or {}
        world = {k: disc.get(k) for k in WORLD_KEYS if disc.get(k)}
        if world:
            who = voice(disc)
            h = _digest({"world": world, "voice": who})  # (two files with the same notes are two voices)
            if h not in seen_hashes:
                seen_hashes.append(h)
                meta["with_world"] = meta.get("with_world", 0) + 1
                n = merge_find(acc, disc.get("find"), who, meta["with_world"]) + merge_world(acc, disc, who, meta["with_world"])
                n += merge_dur(acc, disc.get("qtime"), who)
                if where:
                    _heard_from(acc, who, where, meta["with_world"])
                spotted = n > 0 or spotted
                fresh = True
        # what the game told the quest survey (Survey.lua), a part of its own the same way
        disc = disc_of(kind, data) or {}
        if disc.get("survey") or disc.get("surveyNo"):
            h = _digest({"survey": disc.get("survey"), "surveyNo": disc.get("surveyNo")})
            if h not in seen_hashes:
                seen_hashes.append(h)
                spotted = merge_survey(acc, disc.get("survey"), disc.get("surveyNo")) > 0 or spotted
                fresh = True
        # the notes' digest is the one earlier pulls stored, so a rebuild isn't needed for old uploads to stay merged once
        h = _digest({k: _sans_spots(data.get(k)) if k == "disc" else data.get(k) for k in ("disc", "turnins", "live", "liveEra")})
        if h in seen_hashes:
            if not fresh:
                meta["repeats"] = meta.get("repeats", 0) + 1
            return kind, spotted
        seen_hashes.append(h)
        merge_seen(acc, kind, data)
    else:
        merge_probe(acc, kind, data)
    d = disc_of(kind, data)
    if d is None:
        return kind, spotted
    if kind not in SAVEDVARS and not from_forever({"disc": d}):
        # ForeverProbe's copy of the notes carries QuestBank's own stamps: one loaded on Era as an out-of-date addon copies Era's
        meta["other_client"] = meta.get("other_client", 0) + 1
        return kind, False
    h = _digest(_sans_spots(d))
    if h in seen_hashes:
        if not fresh:
            meta["repeats"] = meta.get("repeats", 0) + 1
        return kind, spotted
    seen_hashes.append(h)
    meta["with_notes"] += 1
    merge_disc(acc, d)
    return kind, True


def summary(acc):
    contested = sum(1 for q in acc["q"].values() for votes in q["xp"].values() if len(votes) > 1)
    sightings = sum(sum(v.values()) for v in (acc.get("seen") or {}).values())
    pr = acc.get("probe") or {}
    out = "%d uploads (%d with notes): %d quests, %d NPCs, %d offering NPCs, %d chain steps, %d item starts; %d XP readings disagree; %d XP sightings on %d quests" % (
        acc["meta"]["uploads"], acc["meta"]["with_notes"], len(acc["q"]), len(acc["npc"]), len(acc["offer"]),
        len(acc["chain"]), len(acc["item"]), contested, sightings, len(acc.get("seen") or {}))
    out += "; games: spells of %d classes and %d races, %d items had, %d tooltips" % (
        len(pr.get("spells") or {}), len(pr.get("racials") or {}), len(pr.get("items") or {}), len(pr.get("tips") or {}))
    trs = (pr.get("trainers") or {}).values()
    out += "; trainer windows: %d trainers (%d class), %d services, %d visits" % (
        len(trs), sum(1 for t in trs if t.get("cls")), sum(len(t["s"]) for t in trs), sum(len(t["visits"]) for t in trs))
    spots = acc.get("os") or {}
    out += "; objective spots: %d points on %d objectives of %d quests, from %d upload(s)" % (
        sum(len(o.get("p") or []) for q in spots.values() for o in q.values()), sum(len(q) for q in spots.values()),
        len(spots), acc["meta"].get("with_spots", 0))
    loot = acc.get("loot") or {}
    out += "; loot: %d sources, %d items, from %d upload(s)" % (
        len(loot), sum(len(s.get("i") or {}) for s in loot.values()), acc["meta"].get("with_loot", 0))
    sv = acc.get("sv") or {}
    if sv or acc.get("sv_no"):
        out += "; quest survey: %d quests, %d with a whole reward list, %d the game never answered" % (
            len(sv), sum(1 for a in sv.values() if a.get("rw")), len(acc.get("sv_no") or {}))
    voices = set()
    for part in ("find", "flown", "rides", "sell", "trainer"):
        for v in (acc.get(part) or {}).values():
            voices.update(v)
    voices.update(acc.get("walk") or {})
    if voices:
        rows = finds_rows(acc)
        out += ("; finds: %d noted, %d two files agree on; %d flights, %d crossings and boat legs (%d x:), %d camp-goods sellers, "
                "%d trainers, trails of %d file(s); %d voices") % (
            len(acc.get("find") or {}), len(rows), len(acc.get("flown") or {}), len(acc.get("rides") or {}),
            sum(1 for k in acc.get("rides") or {} if k.startswith("x:")), len(acc.get("sell") or {}), len(acc.get("trainer") or {}),
            len(acc.get("walk") or {}), len(voices))
    if acc.get("dur"):
        out += "; the work of %d quests (%d samples)" % (len(acc["dur"]), sum(len(v) for v in acc["dur"].values()))
    if acc["meta"].get("other_client"):
        out += "; %d upload(s) from another client left out" % acc["meta"]["other_client"]
    return out


# ----------------------------------------------------------------------------------------- the pull
def admin_key():
    key = os.environ.get("PROBE_ADMIN_KEY", "").strip()
    if not key and os.path.exists(KEY_FILE):
        key = open(KEY_FILE).read().strip()
    if not key:
        sys.exit("no admin key: put it in %s (gitignored) or PROBE_ADMIN_KEY" % os.path.relpath(KEY_FILE, REPO))
    return key


WHERE_FILE = "where.json"  # in raw_dir: { "<upload id>": source (source_of) } for the uploads the Worker said came from


def read_where(raw_dir):
    """raw_dir's where.json: each pulled upload's source, so --rebuild counts witnesses as the pull did."""
    path = os.path.join(raw_dir, WHERE_FILE)
    try:
        got = json.load(open(path))
    except (OSError, ValueError):
        return {}
    return {k: v for k, v in got.items() if isinstance(k, str) and isinstance(v, str)} if isinstance(got, dict) else {}


def pull(acc, endpoint, key, raw_dir, limit=20):
    after = acc["meta"].get("last_id", 0)
    new = 0
    os.makedirs(raw_dir, exist_ok=True)
    wheres = read_where(raw_dir)
    while True:
        # a named user agent: Cloudflare answers the bare Python one with 403 before the Worker runs
        req = urllib.request.Request("%s/api/probe/pull?after=%d&limit=%d" % (endpoint.rstrip("/"), after, limit),
                                     headers={"x-admin-key": key, "user-agent": "foreverrank-probe-pull/1.0 (tools/probe_pull.py)"})
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                page = json.load(r)
        except urllib.error.HTTPError as e:
            body = e.read().decode("utf-8", "replace")[:200]
            if e.code == 401:
                sys.exit("the Worker refused the admin key (401): check worker/.probe-admin-key against the PROBE_ADMIN_KEY secret")
            sys.exit("HTTP %d from %s: %s" % (e.code, endpoint, body or e.reason))
        rows = page.get("rows") or []
        if not rows:
            break
        for row in rows:
            text = gzip.decompress(base64.b64decode(row["body_gzip_base64"])).decode("utf-8", "replace")
            ext = "txt" if row["kind"] == "export" else "lua"
            open(os.path.join(raw_dir, "%05d-%s.%s" % (row["id"], row["kind"], ext)), "w", encoding="utf-8").write(text)
            where = source_of(row.get("ip_hash"))
            if where != "?":
                wheres[str(row["id"])] = where
                json.dump(wheres, open(os.path.join(raw_dir, WHERE_FILE), "w"), sort_keys=True)
            try:
                kind, notes = merge_upload(acc, text, row.get("source") or "unknown", where=where)
            except (ValueError, LuaError, KeyError) as e:
                print("  upload #%d (%s) could not be read: %s" % (row["id"], row["kind"], e))
                kind, notes = row["kind"], False
            s = row.get("summary") or {}
            if kind == COMBAT:
                print("  #%d %s from %s: Cute Combat %s, %s error(s) (--cutecombat prints it)" % (
                    row["id"], kind, row.get("source"), s.get("addon") or "?", s.get("errors", "?")))
            else:
                print("  #%d %s from %s: %s%s" % (row["id"], kind, row.get("source"), s.get("char") or s.get("addon") or "", "" if notes else " (no QuestBank notes)"))
            after = row["id"]
            new += 1
        acc["meta"]["last_id"] = after
        if len(rows) < limit:
            break
    return new


# ------------------------------------------------------------------------------------- the selftest
def selftest():
    fx = os.path.join(HERE, "fixtures", "probe")
    qb = parse_savedvariables(open(os.path.join(fx, "QuestBank.lua")).read())["QuestBankDB"]
    assert qb["disc"]["q"]["7"]["t"] == "Kobold Camp Cleanup", qb["disc"]["q"]["7"]
    assert qb["disc"]["q"]["7"]["xp"] == {"3": 250, "2": 250}
    assert qb["disc"]["q"]["7"]["from"] == ["c197"], "positional entries become a list"
    assert qb["disc"]["q"]["2158"]["xp"] == {}, "an empty table stays an object"
    assert qb["disc"]["npc"]["c197"]["p"] == ["1429:48.2,42.1", "1429:48.3,42.0"]
    assert qb["disc"]["offer"]["c197"] == {"7": 2, "15": 3}, "numeric keys read back as strings"
    assert qb["disc"]["chain"] == {"7>15": True}
    assert qb["disc"]["item"] == {"1000": 2158}
    assert qb["settings"]["escaped"] == 'He said "hi"\\n|cffffffffwhite|r', qb["settings"]["escaped"]
    assert qb["settings"]["neg"] == -1.5 and qb["settings"]["big"] == 1e15 and qb["settings"]["arrow"] is False
    assert qb["errors"] == {}
    assert _sans_spots(qb["disc"]) is qb["disc"], "a disc with no spots digests as it always did"
    assert _sans_spots({"v": 1, "q": {}, "os": {}, "osN": 3, "osAt": {"7": 3}}) == {"v": 1, "q": {}}, "nor do the addon's spot counters"
    assert _sans_spots({"v": 1, "q": {}, "loot": {"c1": {}}, "lootN": 1, "lootAt": {"c1": 1}}) == {"v": 1, "q": {}}, "nor its loot sources"
    fp = parse_savedvariables(open(os.path.join(fx, "ForeverProbe.lua")).read())["ForeverProbeDB"]
    assert fp["snapshots"][0]["name"] == "Helga" and fp["meta"]["addon"] == "0.4.0"
    assert fp["questbank"]["disc"]["q"]["176"]["t"] == 'Wanted: "Hogger"'
    kind, data = decode(open(os.path.join(fx, "export.txt")).read())
    assert kind == "export" and disc_of(kind, data)["q"]["62"]["xp"] == {"7": 650, "8": 650}
    try:
        decode("hello there")
        raise AssertionError("junk was accepted")
    except ValueError:
        pass

    acc = empty()
    for name in ("QuestBank.lua", "ForeverProbe.lua", "export.txt"):
        k, notes = merge_upload(acc, open(os.path.join(fx, name)).read(), "fixture")
        assert notes, name
    q7 = acc["q"]["7"]
    assert q7["n"] == 3 and q7["xp"]["3"] == {"250": 2, "260": 1} and q7["xp"]["2"] == {"250": 1}, q7
    assert q7["from"] == ["c197"] and q7["to"] == ["c197"] and q7["paid"] == 2 and q7["min"] == 2
    assert acc["chain"] == {"7>15": 2, "15>18": 1, "62>76": 1}, acc["chain"]
    assert acc["npc"]["c197"]["p"] == {"1429:48.2,42.1": 2, "1429:48.3,42.0": 1}
    assert acc["npc"]["c240"]["n"] == "Marshal Dughan"
    assert acc["offer"]["c197"] == {"7": 2, "15": 3} and acc["offer"]["c240"] == {"62": 6}
    assert acc["item"] == {"1000": 2158} and acc["q"]["2158"]["from"] == ["i1000", "c823"]
    assert acc["meta"]["uploads"] == 3 and acc["meta"]["with_notes"] == 3 and acc["meta"]["sources"] == {"fixture": 3}
    # trainer windows: a visit votes once (the export carries ForeverProbe's visit again), a later visit votes again, and
    # the characters who opened the window are not kept anywhere
    trs = acc["probe"]["trainers"]
    assert set(trs) == {"Brother Sammuel|Elwynn Forest", "Tomas|Elwynn Forest"}, sorted(trs)
    bs = trs["Brother Sammuel|Elwynn Forest"]
    assert len(bs["visits"]) == 2 and set(bs) == {"npc", "zone", "visits", "s"}, bs
    assert bs["s"]["Seal of Righteousness|Rank 3"] == {"n": "Seal of Righteousness", "r": "Rank 3", "lvl": {"18": 2}, "c": {"300": 2},
                                                        "t": {"unavailable": 1, "available": 1}}, bs["s"]
    assert bs["s"]["Plate Mail|"]["lvl"] == {"40": 1} and bs["s"]["Blessing of Might|Rank 2"]["c"] == {"100": 1}
    assert "Helga" not in json.dumps(acc) and "Brann" not in json.dumps(acc), "no character name reaches disc.json"
    books = {"PALADIN": {"names": {"Seal of Righteousness", "Holy Light", "Blessing of Might", "Attack"}, "ranks": {"Holy Light": 9}},
             "WARRIOR": {"names": {"Battle Shout", "Attack"}, "ranks": {}}}
    trainer_classes(acc, books)
    assert bs["cls"] == "PALADIN" and bs["s"]["Holy Light|Rank 4"]["cls"] == "PALADIN" and "cls" not in bs["s"]["Plate Mail|"]
    assert "cls" not in trs["Tomas|Elwynn Forest"], "a profession trainer matches no class book"
    books["PALADIN"]["ranks"]["Holy Light"] = 3
    trainer_classes(acc, books)
    assert "cls" not in bs and "cls" not in bs["s"]["Holy Light|Rank 4"], "a rank the book does not have is no match; two are too few"
    # what a level needs, as players' games showed it: once per upload; Era's snapshot is left out
    assert acc["probe"]["xpmax"] == {"20": {"23200": 1}, "21": {"25200": 2}}, acc["probe"]["xpmax"]
    # a disc.json from before trainers kept their services starts its trainers over
    old = {"probe": {"trainers": {"Artisan Mining": {"45000": 57}}}}
    merge_probe(old, "export", {"trainers": []})
    assert old["probe"]["trainers"] == {}
    # what the game paid: hand-ins and own window readings vote, party readings and hidden numbers don't
    acc2 = empty()
    upload = {
        "disc": {"v": 1, "q": {}, "build": 70170}, "liveEra": 3,
        "turnins": [{"id": 971, "xp": 6550, "level": 22, "at": "2026-10-02 03:10:05"}, {"id": 971, "xp": 6550, "level": 22, "at": "2026-10-02 03:10:05"},
                    {"id": 971, "xp": 6550, "level": 22, "at": "2026-10-02 04:00:00"}, {"id": 5, "xp": 0, "level": 3, "at": "2026-10-02 01:00:00"},
                    {"id": 166, "xp": 9750, "level": 20, "at": "2026-09-30 22:00:00"},
                    {"id": 1200, "xp": None, "level": 24, "hidden": True, "at": "2026-10-02 05:00:00"}],
        "live": {"386": {"full": 4200, "lvl": 22, "src": "npc", "at": "2026-10-02"}, "971": {"full": 6550, "lvl": 22, "src": "turnin"},
                 "1200": {"full": 8007, "lvl": 20, "src": "party"}}}
    n = merge_seen(acc2, "questbank-savedvars", upload)
    # the two identical dated rows count once, the second hand-in counts, the pre-cut one is keyed build 0, the live
    # copy of a counted hand-in is skipped, party readings and hidden numbers are left out
    assert n == 4 and acc2["seen"] == {"971": {"6550:22:70170:turnin:9": 2}, "166": {"9750:20:0:turnin:9": 1}, "386": {"4200:22:70170:npc:3": 1}}, acc2["seen"]
    assert merge_seen(acc2, "questbank-savedvars", upload) == 0, "the same file uploaded again adds no votes"
    assert merge_seen(acc2, "export", {"turnins": [{"id": 1, "xp": 5, "level": 1}]}) == 0, "exports carry no hand-ins"
    # hand-in times to the minute: the uploader cuts them (never the second leaves the client), so a file counted with
    # seconds and sent again cut to the minute is one vote; two players' hand-ins of a quest a minute apart are two
    secs = {"disc": {"v": 1, "q": {}, "build": 70338}, "turnins": [{"id": 300, "xp": 900, "level": 12, "at": "2026-10-22 18:04:31"}]}
    cut = {"disc": {"v": 1, "q": {}, "build": 70338}, "turnins": [{"id": 300, "xp": 900, "level": 12, "at": "2026-10-22 18:04"}]}
    mate = {"disc": {"v": 1, "q": {}, "build": 70338}, "turnins": [{"id": 300, "xp": 900, "level": 12, "at": "2026-10-22 18:05"}]}
    acc8 = empty()
    assert merge_seen(acc8, "questbank-savedvars", secs) == 1 and merge_seen(acc8, "questbank-savedvars", cut) == 0, acc8["seen_at"]
    assert merge_seen(acc8, "questbank-savedvars", mate) == 1 and acc8["seen"]["300"] == {"900:12:70338:turnin:9": 2}, acc8["seen"]
    assert set(acc8["seen_at"]) == {"300:2026-10-22 18:04", "300:2026-10-22 18:05"}, acc8["seen_at"]
    # a disc.json counted before the cut keeps its keys to the second: they are cut to the minute once, the first time
    # it merges, so a file it counted then is not counted again when it comes back cut
    old = empty()
    old["seen_at"] = {"300:2026-10-22 18:04:31": 1, "live:386:4200:2026-10-02": 1, "live:9:50:2026-10-02 10:11:12": 1}
    assert merge_seen(old, "questbank-savedvars", cut) == 0 and old["meta"]["seen_at_cut"] == 16, old["seen_at"]
    assert set(old["seen_at"]) == {"300:2026-10-22 18:04", "live:386:4200:2026-10-02", "live:9:50:2026-10-02 10:11"}, old["seen_at"]
    old["seen_at"]["300:2026-10-22 18:06:59"] = 1  # written after the migration: left alone, the migration ran once
    assert merge_seen(old, "questbank-savedvars", secs) == 0 and "300:2026-10-22 18:06:59" in old["seen_at"], old["seen_at"]

    # what players' games showed: an old ForeverProbe file still merges, then QuestBank 3.6.0's game block on Forever;
    # a QuestBank.lua from Classic Era adds nothing, its notes and its game block alike
    fp_text, qb_text, era_text = (open(os.path.join(fx, n)).read() for n in ("ForeverProbe.lua", "QuestBank-forever.lua", "QuestBank-era.lua"))
    acc3 = empty()
    assert merge_upload(acc3, fp_text, "fixture")[1]
    assert merge_upload(acc3, qb_text, "fixture") == ("questbank-savedvars", True)
    assert merge_upload(acc3, era_text, "fixture") == ("questbank-savedvars", False)
    pr = acc3["probe"]
    assert pr["spells"] == {"PALADIN": {"635": 12, "20271": 12, "20594": 12, "2481": 12}, "MAGE": {"133": 5, "168": 5, "20580": 5}}, pr["spells"]
    assert set(pr["racials"]) == {"Dwarf", "NightElf"} and pr["racials"]["NightElf"] == {"133": 1, "168": 1, "20580": 1}, pr["racials"]
    # once per upload: two ForeverProbe snapshots and two QuestBank readings carry 2361, 45 and 159; Era's 25 and 159 don't count
    assert pr["items"] == {"2361": 2, "45": 2, "2589": 1, "159": 1, "35": 1, "6096": 1}, pr["items"]
    t = pr["tips"]
    assert set(t) == {"2361", "45", "159", "2589"}, "the German, the Era and the lineless tooltips are left out: %s" % sorted(t)
    assert "2590" not in t, "a tooltip with no lines (a half-read from an older addon) is never kept"
    assert t["2361"]["b"] == 70205 and t["2361"]["cv"] == "1.60.1" and t["2361"]["x"][1] == "6 - 11 Damage\tSpeed 2.90", t["2361"]
    assert "cv" not in t["45"] and t["159"]["cv"] == "1.60.0" and t["159"]["b"] == 69990, "the tooltip's own version, never the block's"
    assert "cv" not in t["2589"] and t["2589"]["x"] == ["Sell Price: 13c"], "ForeverProbe's tooltips carry no client version"
    assert "33" in acc3["q"] and "783" not in acc3["q"] and "c823" not in acc3["npc"], "Era's notes are left out"
    assert set(acc3["seen"]) == {"33"} and acc3["seen"]["33"] == {"170:2:70205:turnin:9": 1}, acc3["seen"]
    assert acc3["meta"]["other_client"] == 1 and acc3["meta"].get("repeats", 0) == 0, acc3["meta"]
    # where objectives ticked: numbers and the game's objective type only (the fixture's odd type, name and values are
    # left out), the two points one upload has close together are one point voted for once; Era's spots stay out
    spots = {"33": {"1": {"t": "item", "p": [[1429, 472, 395, 6, 1, 1], [1429, 526, 386, 3, 1, 1]]}},
             "7": {"1": {"t": "monster", "p": [[1429, 493, 363, 9, 1, 1], [1429, 500, 500, 1, 1, 1]]}},
             "60005": {"2": {"p": [[2482, 300, 701, 2, 1, 1], [2482, 410, 620, 1, 1, 1]]}}}
    assert acc3["os"] == spots and acc3["meta"]["with_spots"] == 1, acc3["os"]
    # who dropped what: one vote per upload, the counts as the file had them, the encounter under e since the game's own
    # list said so; Era's loot stays out with its notes
    shade = {"u": 1, "n": 2, "b": 70205, "im": {"2959": 1}, "d": {"1": 1}, "e": {"3303": 1}, "ei": {}, "m": {},
             "i": {"273031": {"v": 1, "n": 2}, "273032": {"v": 1, "n": 1}}, "last": 1}
    assert acc3["loot"]["c246020"] == shade, acc3["loot"]
    assert acc3["loot"]["c197"] == {"u": 1, "n": 1, "b": 70205, "im": {}, "d": {}, "e": {}, "ei": {}, "m": {"1429": 1},
                                    "i": {"2589": {"v": 1, "n": 1}}, "last": 1}, acc3["loot"]
    assert set(acc3["loot"]) == {"c246020", "c197"} and acc3["meta"]["with_loot"] == 1, "Era's c823 is left out"
    # the same file again is a repeat; a new tooltip reading merges the game block alone (its items count again, once);
    # new notes merge the notes alone
    assert merge_upload(acc3, qb_text, "fixture") == ("questbank-savedvars", False)
    assert acc3["meta"]["repeats"] == 1 and pr["items"]["2361"] == 2 and acc3["loot"]["c246020"] == shade
    tip_text = qb_text.replace('["at"] = 1791100000,', '["at"] = 1791100600,')
    assert tip_text != qb_text
    assert merge_upload(acc3, tip_text, "fixture") == ("questbank-savedvars", False)
    assert acc3["meta"]["repeats"] == 1 and pr["items"]["2361"] == 3 and pr["items"]["159"] == 2 and t["2361"]["at"] == 1791100600 // 60
    assert acc3["q"]["33"]["n"] == 1 and acc3["seen"]["33"] == {"170:2:70205:turnin:9": 1}, "the notes were not merged again"
    # (with an undated quest-window reading, as QuestBank before 3.4.6 wrote them: it counts each time the notes merge)
    notes_text = tip_text.replace('["lv"] = 2,\n\t\t\t\t["min"] = 1,', '["lv"] = 3,\n\t\t\t\t["min"] = 1,').replace(
        '\t["turnins"] = {', '\t["live"] = {\n\t\t[7] = {\n\t\t\t["full"] = 250,\n\t\t\t["lvl"] = 2,\n\t\t\t["src"] = "npc",\n\t\t},\n\t},\n\t["turnins"] = {', 1)
    assert notes_text.count('["live"]') == 1
    assert merge_upload(acc3, notes_text, "fixture") == ("questbank-savedvars", True)
    assert acc3["q"]["33"]["n"] == 2 and acc3["q"]["33"]["lv"] == 3 and pr["items"]["2361"] == 3, "the game block was not merged again"
    assert acc3["os"] == spots, "a repeat, a tooltip or new notes vote for no spot again"
    # every sighting bumps the addon's counters (osN, and osAt of the quest), also one it left out of a full objective:
    # with nothing else new that is a repeat
    def ticked(text, quest, was, to):
        out = text.replace('["osN"] = %d,' % was, '["osN"] = %d,' % to, 1)
        out = re.sub(r'(\["osAt"\] = \{[^}]*?\[%d\] = )\d+,' % quest, r"\g<1>%d," % to, out, count=1)
        assert out.count('= %d,' % to) == 2, "osN and osAt[%d] both moved" % quest
        return out
    left_out = ticked(notes_text, 7, 21, 22)
    assert merge_upload(acc3, left_out, "fixture") == ("questbank-savedvars", False) and acc3["meta"]["repeats"] == 2
    assert acc3["q"]["33"]["n"] == 2 and acc3["seen"]["7"] == {"250:2:70205:npc:0": 1} and acc3["os"] == spots
    # new spots alone merge the spots alone: each point of the upload gets one more vote, the most sightings stand
    spots_text = ticked(re.sub(r"(395, -- \[3\]\s+)6(, -- \[4\])", r"\g<1>7\2", left_out, count=1), 33, 22, 23)
    assert merge_upload(acc3, spots_text, "fixture") == ("questbank-savedvars", True)
    assert acc3["q"]["33"]["n"] == 2 and acc3["seen"]["33"] == {"170:2:70205:turnin:9": 1} and acc3["meta"]["repeats"] == 2
    assert acc3["seen"]["7"] == {"250:2:70205:npc:0": 1} and acc3["meta"]["with_notes"] == 3, "the notes were not merged again"
    assert acc3["os"]["33"]["1"]["p"] == [[1429, 472, 395, 7, 2, 2], [1429, 526, 386, 3, 2, 2]] and acc3["meta"]["with_spots"] == 2, acc3["os"]
    assert acc3["os"]["60005"]["2"]["p"] == [[2482, 300, 701, 2, 2, 2], [2482, 410, 620, 1, 2, 2]], acc3["os"]
    assert merge_upload(acc3, spots_text, "fixture") == ("questbank-savedvars", False) and acc3["meta"]["repeats"] == 3
    assert all(set(o) <= {"t", "p"} for q in acc3["os"].values() for o in q.values())
    assert acc3["loot"]["c246020"] == shade and acc3["meta"]["with_loot"] == 1, "a repeat, a tooltip, new notes or new spots vote for no loot again"
    # a loot window alone (the Shade looted once more, a new item in it) merges the loot alone: the source and its items
    # get one more vote, the most times stand; the addon's counters moving by themselves is a repeat, like osN
    loot_text = spots_text.replace('["n"] = 2,\n\t\t\t\t["b"] = 70205,\n\t\t\t\t["i"] = {\n\t\t\t\t\t[273031] = 2,',
                                   '["n"] = 3,\n\t\t\t\t["b"] = 70291,\n\t\t\t\t["i"] = {\n\t\t\t\t\t[273031] = 2,\n\t\t\t\t\t[273035] = 1,', 1)
    assert loot_text != spots_text
    assert merge_upload(acc3, loot_text, "fixture") == ("questbank-savedvars", True)
    assert acc3["loot"]["c246020"] == dict(shade, u=2, n=3, b=70291, last=2, im={"2959": 2}, d={"1": 2}, e={"3303": 2},
                                           i={"273031": {"v": 2, "n": 2}, "273032": {"v": 2, "n": 1}, "273035": {"v": 1, "n": 1}}), acc3["loot"]
    assert acc3["loot"]["c197"]["u"] == 2 and acc3["meta"]["with_loot"] == 2
    assert acc3["meta"]["with_notes"] == 3 and acc3["meta"]["with_spots"] == 2 and pr["items"]["2361"] == 3 and acc3["meta"]["repeats"] == 3, "nothing else merged again"
    counters = loot_text.replace('["lootN"] = 3,\n\t\t["lootAt"] = {\n\t\t\t["c246020"] = 3,', '["lootN"] = 4,\n\t\t["lootAt"] = {\n\t\t\t["c246020"] = 4,', 1)
    assert counters != loot_text
    assert merge_upload(acc3, counters, "fixture") == ("questbank-savedvars", False) and acc3["meta"]["repeats"] == 4
    assert acc3["loot"]["c246020"]["u"] == 2 and acc3["meta"]["with_loot"] == 2
    # merge_loot alone: only the addon's shape gets in (keys c<id>/o<id>, numbers in range, ex exactly true), read up to
    # its caps (the 40 most-seen items of a source, the first 400 sources), a source without items is no record
    acc7 = empty()
    odd = {"c197": {"m": 1429, "n": "12", "b": True, "i": {"2589": 1, "x": 1, "0": 1, "2590": "2", "2591": 0, "1000000": 1}},
           "o2843": {"im": 36, "d": 0, "e": 2741, "ex": "true", "n": 2.4, "i": {"5440": 3}},
           "x1": {"i": {"1": 1}}, "c-3": {"i": {"1": 1}}, "c": {"i": {"1": 1}}, "c12": {"n": 4}, "c13": "junk",
           "c14": {"e": 3303, "ex": True, "i": {"7": 1}}, "c15": {"im": 2959, "e": "3303", "i": {"7": 1}}}
    assert merge_loot(acc7, odd) == 4, acc7["loot"]
    assert acc7["loot"]["c197"] == {"u": 1, "n": 1, "b": 0, "m": {"1429": 1}, "im": {}, "d": {}, "e": {}, "ei": {}, "i": {"2589": {"v": 1, "n": 1}}, "last": 1}, acc7["loot"]["c197"]
    assert acc7["loot"]["o2843"] == {"u": 1, "n": 2, "b": 0, "m": {}, "im": {"36": 1}, "d": {"0": 1}, "e": {}, "ei": {"2741": 1}, "i": {"5440": {"v": 1, "n": 3}}, "last": 1}, acc7["loot"]["o2843"]
    assert acc7["loot"]["c14"]["e"] == {"3303": 1} and acc7["loot"]["c15"]["e"] == {} and acc7["loot"]["c15"]["ei"] == {}
    assert set(acc7["loot"]) == {"c197", "o2843", "c14", "c15"} and acc7["meta"]["with_loot"] == 1
    assert merge_loot(acc7, {"c197": {"i": {"2589": 1000}}}) == 1 and acc7["loot"]["c197"]["i"]["2589"] == {"v": 2, "n": 999} and acc7["loot"]["c197"]["u"] == 2
    full = {"c20": {"n": 1, "i": {str(1000 + i): i + 1 for i in range(41)}}}
    assert merge_loot(acc7, full) == 1 and len(acc7["loot"]["c20"]["i"]) == LOOT_UPLOAD[1] and "1000" not in acc7["loot"]["c20"]["i"] and "1040" in acc7["loot"]["c20"]["i"]
    assert merge_loot(acc7, {"c%d" % i: {"i": {"1": 1}} for i in range(100000, 100500)}) == LOOT_UPLOAD[0]
    assert "c100399" in acc7["loot"] and "c100400" not in acc7["loot"] and acc7["meta"]["with_loot"] == 4
    assert merge_loot(acc7, {"c1": {"i": {}}, "c2": {"n": 3}}) == 0 and acc7["meta"]["with_loot"] == 4
    assert "Shade" not in json.dumps(acc7) and all(isinstance(v, (int, dict)) for s in acc7["loot"].values() for v in s.values()), "numbers and votes only"
    assert "loot: 2 sources, 4 items, from 2 upload(s)" in summary(acc3), summary(acc3)
    json.dumps(acc7)
    # merge_spots alone: a near point on the same map is the same place (moved to the uploads' mean), another map's is
    # not; a file over the addon's caps is read up to them, a quest or objective written twice is read once
    acc5 = empty()
    assert merge_spots(acc5, {"7": [{"t": "MONSTER", "p": [[1429, 493, 363, 9]]}]}) == 1
    assert merge_spots(acc5, {"7": {"1": {"t": "monster", "p": [[1429, 500, 370, 4], [1430, 493, 363, 1], [1429, 600, 600, True], [1429, 600, 600, -1]]}}}) == 2
    assert acc5["os"]["7"]["1"] == {"t": "monster", "p": [[1429, 497, 367, 9, 2, 2], [1430, 493, 363, 1, 1, 2]]}, acc5["os"]
    assert merge_spots(acc5, {"7": {"1": {"p": [[1430, 493, 363, 1]]}, "01": {"p": [[1430, 493, 363, 1]]}}, "007": {"1": {"p": [[1430, 493, 363, 1]]}}}) == 1
    assert acc5["os"]["7"]["1"]["p"][1] == [1430, 493, 363, 1, 2, 3] and acc5["meta"]["with_spots"] == 3, acc5["os"]
    many = {"1": {"t": "item", "p": [[1429, 30 * i, 0, i + 1] for i in range(10)]}, "17": {"p": [[1429, 1, 1, 1]]}, "0": {"p": [[1429, 1, 1, 1]]}}
    assert merge_spots(acc5, {"92": many, "x": many, "-3": many}) == 8
    assert list(acc5["os"]["92"]) == ["1"] and [p[1] for p in acc5["os"]["92"]["1"]["p"]] == [270, 240, 210, 180, 150, 120, 90, 60]
    assert merge_spots(acc5, {q: {"1": {"p": [[1429, 1, 1, 1]]}} for q in range(1000, 1500)}) == 400
    assert "1399" in acc5["os"] and "1400" not in acc5["os"]
    # past 40 points an objective loses the points no upload has had for longest, however many votes they had: five
    # players' 8 points each, every file sent twice, fill it; a sixth player's spots (a later build moved them) get in
    # and the first player's go; a player who sends again keeps theirs, and the next new spots push out the stalest
    for row in range(5):
        for _ in range(2):
            assert merge_spots(acc5, {"93": {"1": {"t": "monster", "p": [[1429, 40 * i + 5, 100 * row + 50, 3] for i in range(8)]}}}) == 8
    p93 = acc5["os"]["93"]["1"]["p"]
    assert len(p93) == SPOT_KEEP and min(p[4] for p in p93) == 2
    assert merge_spots(acc5, {"93": {"1": {"p": [[1429, 40 * i + 5, 900, 200] for i in range(8)]}}}) == 8
    assert len(p93) == SPOT_KEEP and sorted({p[2] for p in p93}) == [150, 250, 350, 450, 900], sorted({p[2] for p in p93})
    assert merge_spots(acc5, {"93": {"1": {"p": [[1429, 40 * i + 5, 150, 3] for i in range(8)]}}}) == 8
    assert merge_spots(acc5, {"93": {"1": {"p": [[1429, 40 * i + 5, 800, 1] for i in range(8)]}}}) == 8
    assert len(p93) == SPOT_KEEP and sorted({p[2] for p in p93}) == [150, 350, 450, 800, 900], sorted({p[2] for p in p93})
    assert [p[2] for p in p93[:8]] == [150] * 8 and [p[3:5] for p in p93[24:33]] == [[200, 1]] * 8 + [[1, 1]], "by votes, then sightings"
    # ForeverProbe's copy of the notes goes by the disc's own stamp: a copy made on Era adds no notes, its snapshots still
    # go by their own interface
    acc4 = empty()
    ex_text = open(os.path.join(fx, "export.txt")).read()
    stamp = lambda iface: (fp_text.replace('["disc"] = {\n\t\t\t["v"] = 1,', '["disc"] = {\n\t\t\t["iface"] = %d,\n\t\t\t["v"] = 1,' % iface),
                           ex_text.replace('"disc":{"v":1,', '"disc":{"v":1,"iface":%d,' % iface))
    era_fp, era_ex = stamp(11507)
    assert era_fp != fp_text and era_ex != ex_text
    assert merge_upload(acc4, era_fp, "fixture") == ("probe-savedvars", False)
    assert merge_upload(acc4, era_ex, "fixture") == ("export", False)
    assert acc4["q"] == {} and acc4["meta"]["with_notes"] == 0 and acc4["meta"]["other_client"] == 2, acc4["meta"]
    assert acc4["probe"]["spells"]["PALADIN"], "the Forever snapshots in the same file still count"
    assert [merge_upload(acc4, t, "fixture")[1] for t in stamp(16001)] == [True, True] and "62" in acc4["q"]
    # ForeverProbe's copy of the disc brings no spots (QuestBank.lua does), and they don't change its digest
    acc6 = empty()
    fp_os = fp_text.replace('["disc"] = {\n\t\t\t["v"] = 1,', '["disc"] = {\n\t\t\t["os"] = { [176] = { { ["t"] = "monster", ["p"] = { { 1429, 300, 300, 2 } } } } },'
                            '\n\t\t\t["osN"] = 2,\n\t\t\t["osAt"] = { [176] = 2 },\n\t\t\t["v"] = 1,')
    assert fp_os != fp_text and merge_upload(acc6, fp_text, "fixture")[1]
    assert merge_upload(acc6, fp_os, "fixture") == ("probe-savedvars", False) and acc6["meta"]["repeats"] == 1 and acc6["os"] == {}
    # which client wrote an unstamped file: its build, else Forever
    assert from_forever({"disc": {"v": 1, "q": {}, "build": "70058"}}) is True
    assert from_forever({"disc": {"v": 1, "q": {}, "build": "61582"}}) is False, "older than Forever's first build"
    assert from_forever({"disc": {"v": 1, "q": {}}}) is True and from_forever({}) is True
    assert from_forever({"disc": {"build": "70205"}, "diag": {"addons": {"iface": 11507}}}) is False, "the stamp decides over the build"
    assert from_forever({"disc": {"build": "61582", "iface": 16001}}) is True
    json.dumps(acc), json.dumps(acc3), json.dumps(acc4), json.dumps(acc5)  # everything JSON-clean
    # the quest survey (Survey.lua): a part of its own with its own digest, so new answers don't count the notes again
    # and new notes don't vote for the answers again; titles and numbers only, never a name or an escape code
    sv_text = open(os.path.join(fx, "QuestBank-survey.lua")).read()
    assert _sans_spots({"v": 1, "q": {}, "survey": {}, "surveyNo": {}, "surveyB": 1, "surveyCheck": {}}) == {"v": 1, "q": {}}, "the survey stays out of the notes' digest"
    acc6 = empty()
    assert merge_upload(acc6, sv_text, "fixture") == ("questbank-savedvars", True)
    sv = acc6["sv"]
    assert sv["99999"] == {"u": 1, "b": 70338, "t": {"Shimmerwine Shakedown": 1}, "lv": {"51": 1}, "xp": {"6150@50": 1}, "m": {"4500": 1},
                           "rw": {"276903|": [1, 70338]}}, sv["99999"]
    assert sv["10"]["rw"] == {"2470,2435|2471": [1, 70338]} and sv["99997"]["rw"] == {"|": [1, 70338]}, "an empty pair: no item rewards"
    assert sv["99996"]["rw"] == {} and sv["99995"]["rw"] == {} and sv["99995"]["t"] == {}, "no lists, a name in a slot, an escape code: left out"
    assert acc6["sv_no"] == {"99001": 1} and "Brann" not in json.dumps(acc6), "three unanswered tries count; no name gets in"
    assert merge_upload(acc6, sv_text, "fixture") == ("questbank-savedvars", False) and sv["99999"]["u"] == 1, "the same file again is a repeat"
    grown = sv_text.replace('["money"] = 4500,', '["money"] = 4500,\n\t\t\t\t["g"] = 0,').replace(
        '[99997] = {', '[99994] = {\n\t\t\t\t["t"] = "Later Read",\n\t\t\t\t["lvl"] = 12,\n\t\t\t\t["b"] = 70400,\n\t\t\t},\n\t\t\t[99997] = {')
    assert merge_upload(acc6, grown, "fixture") == ("questbank-savedvars", True)
    assert sv["99999"]["u"] == 2 and sv["99999"]["rw"]["276903|"] == [2, 70338] and sv["99994"]["b"] == 70400
    assert acc6["meta"]["with_notes"] == 1, "a new survey answer merges the survey alone, not the notes again"
    # the work quests took: the characters' timer rows are never read (the allow-list drops chars, with the names in
    # its keys); 6.2's disc.qtime brings the samples, a complete quest seen move in three looks or more, named by no
    # character; the same file again adds none, a new completion one
    dur_text = notes_text.replace("QuestBankDB = {", """QuestBankDB = {
	["chars"] = {
		["Helga-ForeverNormal"] = {
			["timer"] = {
				["quests"] = {
					[127] = {
						["a"] = 1760000000,
						["w"] = 512.5,
						["k"] = 12,
						["c"] = 1760000900,
						["lv"] = 21,
					},
				},
			},
		},
	},""", 1)
    acc7 = empty()
    merge_upload(acc7, dur_text, "fixture")
    assert not acc7.get("dur"), "a character's timer rows are never read: %r" % acc7.get("dur")
    qt = notes_text.replace('\t["disc"] = {', """\t["disc"] = {
		["token"] = "0123456789abcdef",
		["qtime"] = {
			[127] = {
				512.5, -- [1]
				12, -- [2]
				21, -- [3]
			},
			[34] = {
				40, -- [1]
				2, -- [2]
				0, -- [3]
			},
		},""", 1)
    assert qt != notes_text
    merge_upload(acc7, qt, "fixture")
    assert acc7["dur"] == {"127": {list(acc7["dur"]["127"])[0]: 512.5}}, acc7["dur"]
    assert "Helga" not in json.dumps(acc7) and "0123456789abcdef" not in json.dumps(acc7), "no character, and the token only as a digest"
    more = qt.replace("40, -- [1]\n\t\t\t\t2, -- [2]", "40, -- [1]\n\t\t\t\t5, -- [2]", 1)
    assert more != qt and merge_upload(acc7, more, "fixture")[1]
    assert len(acc7["dur"]["127"]) == 1 and len(acc7["dur"]["34"]) == 1, "the same completion again is one sample; a new quest's is new"
    again = qt.replace("21, -- [3]\n", "21, -- [3]\n\t\t\t\t300, -- [4]\n\t\t\t\t5, -- [5]\n\t\t\t\t21, -- [6]\n", 1)
    assert again != qt and merge_upload(acc7, again, "fixture")[1] and len(acc7["dur"]["127"]) == 2, "a new completion is a new sample"
    selftest_finds()
    selftest_combat()
    print("selftest OK:", summary(acc))
    print("selftest OK:", summary(acc3))


def _lua(v, ind=1):
    """A JSON-shaped value as the client writes a saved variable (for the selftest's made-up files)."""
    t = "\t" * ind
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float)):
        return repr(v)
    if isinstance(v, str):
        return '"' + v.replace("\\", "\\\\").replace('"', '\\"') + '"'
    if isinstance(v, list):
        return "{\n" + "".join("%s%s, -- [%d]\n" % (t, _lua(x, ind + 1), i + 1) for i, x in enumerate(v)) + "\t" * (ind - 1) + "}"
    out = "{\n"
    for k, x in v.items():
        key = "[%d]" % k if isinstance(k, int) else '["%s"]' % k
        out += "%s%s = %s,\n" % (t, key, _lua(x, ind + 1))
    return out + "\t" * (ind - 1) + "}"


def selftest_finds():
    """The allow-list, Cute's files, and 6.2's world notes: finds, flights, crossings, sellers, trainers, trails."""
    def sv(name, db):
        return "%s = %s\n" % (name, _lua(db))
    names = {"Helga-ForeverNormal": {"level": 20}}
    full = {"disc": {"v": 1, "q": {}, "build": "70338", "iface": 16001, "sell": {"c1234": {"n": "Innkeeper Farley", "at": 1791100031}},
                     "rides": {"b:Menethil Harbor>Theramore": {"n": 1, "t": 290, "at": 1791100059}}},
            "game": {"iface": 16001, "snap": {"MAGE": {"class": "MAGE", "level": 20, "at": 1791100001}},
                     "items": {"2589": {"b": "1.60.1.70338", "at": 1791100000, "n": "Linen Cloth"}}}, "live": {}, "liveEra": 3,
            "turnins": [{"id": 300, "xp": 900, "level": 12, "at": "2026-10-22 18:04:31"}],
            "diag": {"addons": {"iface": 16001}, "blocked": [{"fn": "X", "at": 1791100002}], "legacy": {"reads": 1, "at": 1791100003}},
            "errors": [{"msg": "Interface/AddOns/QuestBank/Finds.lua:12: oops", "stack": "Helga's stack", "where": "finds", "count": 2,
                        "first": "2026-10-22 18:04:31", "last": "2026-10-22 18:05:59", "version": "6.2.0"}],
            "bank": {"Helga": 1}, "chars": names, "plans": {"Helga": 1}, "held": {}, "travel": {"gHelga": {}}, "runs": {}, "lock": {},
            "run": {}, "settings": {"x": 1}, "profiles": {}, "reports": {}, "trace": {"lines": ["Helga"]}, "imported": True, "newKey": {"Helga": 1}}
    for name, kind in (("QuestBankDB", "questbank-savedvars"), ("CuteQuestDB", "cutequest-savedvars")):
        k, data = decode(sv(name, full))
        assert k == kind and sorted(data) == sorted(ALLOW), (k, sorted(data))
        assert data["turnins"][0]["at"] == "2026-10-22 18:04" and data["errors"] == [
            {"msg": "Interface/AddOns/QuestBank/Finds.lua:12: oops", "where": "finds", "count": 2, "version": "6.2.0"}], data["errors"]
        assert "Helga" not in json.dumps(data), "no name past the allow-list"

        def seconds(v):  # every whole number the size of a time in seconds (10 digits) left in the kept parts
            if isinstance(v, dict):
                return [x for k in v for x in seconds(v[k])] + (["at"] if isinstance(v.get("at"), int) and v["at"] >= 10 ** 9 else [])
            return [x for e in v for x in seconds(e)] if isinstance(v, list) else []
        assert seconds(data) == [], "no time to the second: %r" % seconds(data)
        assert data["game"]["items"]["2589"]["at"] == 1791100000 // 60 and data["disc"]["sell"]["c1234"]["at"] == 1791100031 // 60 \
            and data["diag"]["blocked"][0]["at"] == 1791100002 // 60, "times to the minute"
    try:
        decode(sv("CuteDB", {"roster": {"Helga": {}}}))
        raise AssertionError("Cute.lua was read")
    except ValueError as e:
        assert "Cute.lua" in str(e)
    acc = empty()
    assert merge_upload(acc, sv("CuteQuestDB", full), "uploader")[0] == "cutequest-savedvars" and acc["meta"]["sources"] == {"cute": 1}

    # finds: two files that agree ship, one alone never does; a file sent again is the same voice
    def file(tok, find, **more):
        d = {"v": 1, "q": {}, "build": "70338", "iface": 16001, "find": find}
        if tok:
            d["token"] = tok
        d.update(more)
        return sv("QuestBankDB", {"disc": d})
    chest = lambda x, y, n=1: {"p": [[1429, x, y, n]], "h": {"7.5": n}, "n": n, "v": 70338}  # noqa: E731
    acc = empty()
    keys = {216523: [3732]}
    merge_upload(acc, file("aaaaaaaaaaaaaaaa", {"o2843": chest(412, 654)}), "t")
    assert finds_rows(acc, keys) == [], "one file is no agreement"
    merge_upload(acc, file("aaaaaaaaaaaaaaaa", {"o2843": chest(414, 650, 2)}), "t")
    assert finds_rows(acc, keys) == [] and len(acc["find"]["o2843"]) == 1, "the same file again: one voice"
    merge_upload(acc, file(None, {"o2843": chest(420, 660)}), "t")
    merge_upload(acc, file(None, {"o2843": chest(418, 658)}), "t")
    assert len(acc["find"]["o2843"]) == 2, "files before 6.2 share one voice"
    merge_upload(acc, file("bbbbbbbbbbbbbbbb", {"o2843": chest(408, 656),
                                               "o424080": {"p": [[1435, 610, 220, 1]], "k": [216523, 282406]},
                                               "o410001": {"p": [[1429, 654, 701, 1]], "b": "Archmage Theocritus' Research Journal"},
                                               "c6582": {"p": [[1438, 300, 300, 1]], "r": 35},
                                               "i281347": {"b": "Torn Page"},
                                               "x1": {"p": [[1429, 1, 1, 1]]}, "o9": "junk", "o10": {"b": "|cffff0000Red|r=;"}}), "t")
    rows = finds_rows(acc, keys)
    assert rows == [[1429, "h", 2843, "413,655", 3, "7.5"]], rows
    merge_upload(acc, file("cccccccccccccccc", {"o424080": {"p": [[1435, 600, 225, 1]], "k": [216523]},
                                               "o410001": {"p": [[1429, 650, 700, 1]], "b": "Archmage Theocritus' Research Journal"},
                                               "c6582": {"p": [[1438, 306, 296, 1]], "r": 35}}), "t")
    rows = finds_rows(acc, keys)
    assert [1429, "b", 410001, "652,701", 2, "Archmage Theocritus' Research Journal"] in rows, rows
    assert [1435, "k", 424080, "605,223", 2, 216523] in rows and [1438, "r", 6582, "303,298", 2, 35] in rows, rows
    assert acc["find"]["o10"]["t" + hashlib.sha256(b"token:bbbbbbbbbbbbbbbb").hexdigest()[:11]]["b"] == "cffff0000Redr", "a title cleaned"
    assert "x1" not in acc["find"] and "o9" not in acc["find"] and "i281347" in acc["find"], "only the addon's keys"
    # a key Lock.csv doesn't name is no key: the object stands as looted (or not at all)
    assert not [r for r in finds_rows(acc, {}) if r[1] == "k"]

    # keys: the file's order kept (the addon's most likely first), never the lowest ids; the key is in the bags of every
    # file that opened the object, and of those the one carried at the fewest finds; a tie names none, and the object
    # stands as looted
    ring = [277136, 18249, 13704, 12382, 11000, 7146, 6893, 5396, 4882]
    kacc = empty()
    merge_find(kacc, {"o600001": {"p": [[1424, 300, 300, 1]], "k": ring}}, "tK", 1)
    assert list(kacc["find"]["o600001"].values())[0]["k"] == ring[:8], "the file's order, the oldest Classic key out"
    lk = {277136: [4467], 18249: [1], 5396: [84], 6893: [2], 216523: [3732], 281350: [4572], 281358: [4580]}
    chest = lambda x, y, k: {"p": [[1427, x, y, 1]], "h": {"15.0": 1}, "k": k}  # noqa: E731
    kacc = empty()
    for who, dx in (("tP", 0), ("tQ", 3)):
        # each file: two chests and the prison opened by key with the same keyring, the Brooch and the Key to Searing
        # Gorge: which key opened which, nobody can say
        merge_find(kacc, {"o700001": chest(400 + dx, 400, [277136, 5396]), "o700002": chest(600 + dx, 600, [277136, 5396]),
                          "o600001": {"p": [[1424, 300 + dx, 300, 1]], "k": [277136, 5396]}}, who, 1)
    rows = finds_rows(kacc, lk)
    got = {r[2]: r for r in rows}
    assert got[700001][1] == "h" and got[700002][1] == "h" and 600001 not in got, \
        "a keyring carried at every opening names nothing: the chests stand as looted, the prison not at all: %r" % rows
    kacc = empty()
    for who, dx in (("tP", 0), ("tQ", 3)):
        # the Key to Searing Gorge at every opening, the Brooch at the prison's alone; two keys at one chest alone
        merge_find(kacc, {"o700001": chest(400 + dx, 400, [5396]), "o700002": chest(600 + dx, 600, [18249, 6893, 5396]),
                          "o700003": chest(800 + dx, 800, [5396]),
                          "o600001": {"p": [[1424, 300 + dx, 300, 1]], "k": [277136, 5396]}}, who, 1)
    got = {r[2]: r for r in finds_rows(kacc, lk)}
    assert got[600001][1:3] == ["k", 600001] and got[600001][5] == 277136, "the Brooch opened the prison: %r" % got[600001]
    assert got[700002][1] == "h", "two keys, neither the better one: looted, no key: %r" % got[700002]
    # a secret chain's step past its first (the satchel the Keystone Fragment opens) is never shipped: no row at all
    kacc = empty()
    for who, dx in (("tP", 0), ("tQ", 3)):
        merge_find(kacc, {"o800001": {"p": [[1428, 500 + dx, 500, 1]], "h": {"13.0": 1}, "k": [281350]},
                          "o800002": {"p": [[1428, 700 + dx, 700, 1]], "b": "A Burnt Page", "k": [281358, 216523]}}, who, 1)
    assert [r for r in finds_rows(kacc, lk) if r[2] in (800001, 800002)] == [], "a secret chain's step: never shipped"
    assert SECRET_KEYS >= {281350, 284092, 284093, 281358, 281359, 276561}
    # (fix-data) one file opened it with a secret key among its candidates, the other only looted it (its opening came
    # outside OPEN_S, so it noted no keys): still a secret chain's step. So is one whose key-carrying file stood elsewhere
    kacc = empty()
    merge_find(kacc, {"o800003": {"p": [[1428, 300, 300, 1]], "h": {"13.0": 1}, "k": [281358, 5396]},
                      "o800004": {"p": [[1429, 100, 100, 1]], "h": {"15.0": 1}, "k": [281350]}}, "tP", 1)
    merge_find(kacc, {"o800003": {"p": [[1428, 303, 301, 1]], "h": {"13.0": 1}},
                      "o800004": {"p": [[1428, 600, 600, 1]], "h": {"15.0": 1}}}, "tQ", 2)
    merge_find(kacc, {"o800004": {"p": [[1428, 602, 601, 1]], "h": {"15.0": 1}}}, "tR", 3)
    assert [r for r in finds_rows(kacc, lk) if r[2] in (800003, 800004)] == [], \
        "a secret key in one file's candidates hides the object: %r" % finds_rows(kacc, lk)
    merge_find(kacc, {"o800005": {"p": [[1428, 300, 300, 1]], "h": {"13.0": 1}, "k": [5396]}}, "tP", 4)
    merge_find(kacc, {"o800005": {"p": [[1428, 303, 301, 1]], "h": {"13.0": 1}}}, "tQ", 5)
    assert [r[1] for r in finds_rows(kacc, lk) if r[2] == 800005] == ["h"], "an ordinary key, one file: looted, as before"
    assert "aaaaaaaaaaaaaaaa" not in json.dumps(acc), "the token itself is never kept"

    # the world: flights, crossings and boat legs, sellers, trainers, trails; one voice a file
    world = {"flown": {"12>34": {"n": 3, "secs": 118, "ff": 1}, "bad": {"n": 1, "secs": 5}},
             "rides": {"x:1429:300,400>1438:555,888": {"n": 2, "t": 8, "b": [0, -9000, 100], "l": [1, 9000, 900], "at": 29000000, "f": "A"},
                       "b:Menethil Harbor>Theramore": {"n": 1, "t": 290, "b": [0, -3905, -586], "l": [1, -4016, -4741]},
                       "x:junk": {"n": 1, "t": 1}},
             "sell": {"c1234": {"n": "Innkeeper Farley", "p": "1429:43.8,65.8", "c": 0, "wx": 1, "wy": 2, "i": [4470, 4471], "at": 1760000000}},
             "trainer": {"c5497": {"n": "Jennea Cannon", "cl": 8, "m": 1453, "x": 38.6, "y": 79.6}},
             "walk": {0: [[-9000, 100, -9015, 100, -9030, 100], [-9500, 900]], 1: [[9000, 900]]}}
    acc = empty()
    d = dict({"v": 1, "q": {}, "build": "70338", "iface": 16001, "token": "dddddddddddddddd"}, **world)
    merge_upload(acc, sv("QuestBankDB", {"disc": d}), "t")
    merge_upload(acc, sv("QuestBankDB", {"disc": dict(d, token="eeeeeeeeeeeeeeee")}), "t")
    assert len(acc["flown"]["12>34"]) == 2 and list(acc["flown"]) == ["12>34"], acc["flown"]
    assert set(acc["rides"]) == {"x:1429:300,400>1438:555,888", "b:Menethil Harbor>Theramore"} and len(acc["rides"]["x:1429:300,400>1438:555,888"]) == 2
    one = list(acc["rides"]["x:1429:300,400>1438:555,888"].values())[0]
    assert one["t"] == 8 and one["b"] == [0, -9000, 100] and one["f"] == "A" and "at" in one and one["at"] < 1000, "votes, the side, no time of day: %r" % one
    assert list(acc["sell"]["c1234"].values())[0] == {"n": "Innkeeper Farley", "p": "1429:43.8,65.8", "i": [4470, 4471], "at": 1}
    assert list(acc["trainer"]["c5497"].values())[0]["cl"] == 8
    w = list(acc["walk"].values())[0]
    assert len(acc["walk"]) == 2 and len(w["0"]) == 3 and len(w["1"]) == 1, w
    s = summary(acc)
    assert "finds:" in s and "2 voices" in s, s
    # one list in three places: the uploader's PowerShell and the Worker's allow.js say the same as ALLOW and ERROR_KEYS
    ps1 = open(os.path.join(REPO, "uploader", "QuestBank-Uploader.ps1"), encoding="ascii").read()
    js = open(os.path.join(REPO, "worker", "src", "allow.js"), encoding="utf-8").read()
    lists = lambda pat, text: [re.findall(r'"(\w+)"|\'(\w+)\'', m) for m in re.findall(pat, text)]  # noqa: E731
    flat = lambda found: [a or b for a, b in found[0]] if found else None  # noqa: E731
    assert flat(lists(r"\$Allow\s*=\s*@\(([^)]*)\)", ps1)) == list(ALLOW), "the uploader's allow-list"
    assert flat(lists(r"\$ErrorKeys\s*=\s*@\(([^)]*)\)", ps1)) == list(ERROR_KEYS), "the uploader's error fields"
    assert flat(lists(r"export const ALLOW = \[([^\]]*)\]", js)) == list(ALLOW), "the Worker's allow-list"
    assert flat(lists(r"export const ERROR_KEYS = \[([^\]]*)\]", js)) == list(ERROR_KEYS), "the Worker's error fields"
    # (merge2) and the QuestBank page's upload script, which carries its own copy of allow.js (worker/ is no part of the site)
    page = open(os.path.join(REPO, "questbank", "index.html"), encoding="utf-8").read()
    assert flat(lists(r"const ALLOW = \[([^\]]*)\]", page)) == list(ALLOW), "the page's allow-list"
    assert flat(lists(r"const ERROR_KEYS = \[([^\]]*)\]", page)) == list(ERROR_KEYS), "the page's error fields"
    print("selftest OK: the allow-list, Cute's files and the world notes")

    # (fix-data) two files sent from one address are one witness, however many tokens they carry: a made-up title from
    # two of one player's files ships nothing; a third file from elsewhere makes two. An upload whose address the Worker
    # did not tell ("?") is one witness with every other such upload; a file merged here (no address) its own
    book = lambda x: {"o900001": {"p": [[1429, x, 500, 1]], "b": "Made Up"}}  # noqa: E731
    ip1, ip2 = "0123456789abcdef", "fedcba9876543210"
    assert source_of(ip1) != source_of(ip2) and source_of(ip1).startswith("w") and source_of(None) == "?" and source_of("junk") == "?"
    wacc = empty()
    merge_upload(wacc, file("1111111111111111", book(500)), "uploader", where=source_of(ip1))
    merge_upload(wacc, file("2222222222222222", book(503)), "uploader", where=source_of(ip1))
    assert len(wacc["find"]["o900001"]) == 2 and finds_rows(wacc, keys) == [], "two tokens from one address: one witness: %r" % finds_rows(wacc, keys)
    merge_upload(wacc, file("3333333333333333", book(506)), "uploader", where=source_of(ip2))
    rows = finds_rows(wacc, keys)
    assert rows == [[1429, "b", 900001, "503,500", 2, "Made Up"]], "a file from another address: two witnesses: %r" % rows
    assert ip1 not in json.dumps(wacc) and ip2 not in json.dumps(wacc), "the address's hash itself is never kept"
    # one address's two files about another place: nothing placed there
    merge_upload(wacc, file("1111111111111111", {"o900002": {"p": [[1429, 100, 100, 1]], "b": "Said Twice"}}), "uploader", where=source_of(ip1))
    merge_upload(wacc, file("2222222222222222", {"o900002": {"p": [[1429, 102, 101, 1]], "b": "Said Twice"}}), "uploader", where=source_of(ip1))
    assert not [r for r in finds_rows(wacc, keys) if r[2] == 900002], "one address's two files place nothing"
    # a player who moved: one token sent from two addresses, the other from one of them: two witnesses all the same
    macc = empty()
    merge_upload(macc, file("1111111111111111", book(500)), "uploader", where=source_of(ip1))
    merge_upload(macc, file("1111111111111111", book(501)), "uploader", where=source_of(ip2))
    merge_upload(macc, file("2222222222222222", book(503)), "uploader", where=source_of(ip1))
    assert [r[4] for r in finds_rows(macc, keys)] == [2], finds_rows(macc, keys)
    uacc = empty()
    merge_upload(uacc, file("4444444444444444", book(500)), "uploader", where=source_of(None))
    merge_upload(uacc, file("5555555555555555", book(503)), "uploader", where=source_of(None))
    assert finds_rows(uacc, keys) == [], "two uploads of unknown address: one witness"
    merge_upload(uacc, file("6666666666666666", book(506)), "local")
    assert [r[4] for r in finds_rows(uacc, keys)] == [2], "a file merged here is its own witness"
    assert witnesses({}, {"tA", "tB"}) == 2 and witnesses({"tA": {"w1": 1}, "tB": {"w1": 2}}, {"tA", "tB"}) == 1
    assert witnesses({"tA": {"w1": 1, "w2": 1}, "tB": {"w1": 2}, "tC": {"w1": 1}}, {"tA", "tB", "tC"}) == 2
    # the pull: each row's ip_hash becomes its upload's source and lands in where.json for --rebuild (a stand-in for
    # the Worker; nothing leaves this machine)
    import io, tempfile

    def row(i, tok, x, ip):
        body = base64.b64encode(gzip.compress(file(tok, book(x)).encode())).decode()
        return {"id": i, "kind": "questbank-savedvars", "source": "uploader", "ip_hash": ip, "body_gzip_base64": body}
    pages = [{"rows": [row(1, "7777777777777777", 500, ip1), row(2, "8888888888888888", 503, ip1)]},
             {"rows": [row(3, "9999999999999999", 506, None)]}, {"rows": []}]
    real = urllib.request.urlopen
    urllib.request.urlopen = lambda req, timeout=None: io.BytesIO(json.dumps(pages.pop(0)).encode())
    try:
        with tempfile.TemporaryDirectory() as raw:
            pacc = empty()
            with open(os.devnull, "w") as quiet:
                keep, sys.stdout = sys.stdout, quiet
                try:
                    assert pull(pacc, "https://worker.invalid", "k", raw, limit=2) == 3
                finally:
                    sys.stdout = keep
            assert read_where(raw) == {"1": source_of(ip1), "2": source_of(ip1)}, read_where(raw)
            assert ip1 not in open(os.path.join(raw, WHERE_FILE)).read()
            assert [r[4] for r in finds_rows(pacc, keys)] == [2], "rows 1 and 2 from one address are one witness, row 3 (unknown) another"
            pacc2 = empty()
            for i, f in enumerate(sorted(x for x in os.listdir(raw) if re.match(r"^\d+-", x))):
                merge_upload(pacc2, open(os.path.join(raw, f)).read(), "rebuild", where=read_where(raw).get(str(i + 1), "?"))
            assert pacc2["where"] == pacc["where"], "a rebuild counts as the pull did"
    finally:
        urllib.request.urlopen = real
    print("selftest OK: a secret key in one file hides the object; one address is one witness")


def selftest_combat():
    """Cute Combat's diagnostics: the fixture through the filter, the three copies of the rule, the pull, the lines."""
    import contextlib, io, tempfile
    fx = os.path.join(HERE, "fixtures", "probe")
    full = open(os.path.join(fx, "CuteCombat.lua"), encoding="utf-8").read()
    sent = open(os.path.join(fx, "CuteCombat.sent.lua"), encoding="utf-8").read()
    whole = parse_savedvariables(full)["CuteCombatDB"]
    assert whole["mobs"]["e:663"]["plan"]["events"][0]["aim"] == "p:Helga" and whole["shared"]["e:663"]["from"] == "Brann-ForeverNormal", \
        "the fixture holds what a real file holds: members' names in the timelines and in what was shared"
    kind, data = decode(full)
    assert kind == COMBAT and sorted(data) == ["diag", "errors"], (kind, sorted(data))
    assert decode(sent) == (COMBAT, data), "what the uploader and the Worker keep of the fixture (CuteCombat.sent.lua) reads as the same"
    assert strip_combat(data) == data, "cut again it is the same"
    assert decode(full.replace("\n", "\r\n")) == (COMBAT, data), "with the line ends Windows writes (CRLF) it is the same"
    kept = json.dumps(data, ensure_ascii=False)
    for word in ("Helga", "Tove", "Brann", "Orren", "Bj", "e:663", "plan", "shared", "settings", "lastPull", "stack", "lastTarget", "byPlayer", "Player-"):
        assert word not in kept, "%r in what is kept" % word
    d = data["diag"]
    assert d["v"] == "0.7.1" and d["when"] == 1791100000 // 60 and d["meterOn"] is False and d["ratio"] == 0.75 \
        and d["meter"] == "damage meter off" and d["boss"] == "Blutf\u00fcrst Mandokir" and d["idSecret"] == 27, d
    assert d["mobs"] == 3 and isinstance(whole["mobs"], dict), "diag's count of creatures goes (a counter 0.5.1 added); the learned mobs never"
    assert (d["auras"], d["auraCapped"], d["auraUnitHidden"], d["auraLooks"], d["auraDropped"]) == (6, 0, 5, 2, 1), \
        "the counts of the debuffs on you go as every number does (Cute Combat 0.7 added them)"
    assert data["errors"] == [
        {"msg": "after the fight: pooling: Interface/AddOns/CuteCombat/Pool.lua:120: attempt to index local 'lp' (a nil value)",
         "v": "0.7.1", "at": 1791100031 // 60},
        {"msg": 'CHAT_MSG_ADDON: Interface/AddOns/CuteCombat/Share.lua:365: bad sender "(?)-ForeverNormal" ((?))\n(?) said so, UnitName too',
         "v": "0.7.1", "at": 1791100092 // 60}], data["errors"]
    assert scrub_message('Share: start: bad sender "Helga-ForeverNormal" (Player-5139-00A1B2C3)\nTove, UNIT_DIED, UnitName, K') == \
        '(?): start: bad sender "(?)-ForeverNormal" ((?))\n(?), UNIT_DIED, UnitName, K'
    assert scrub_message("from Bj\u00f8rn at Interface\\AddOns\\CuteCombat\\Share.lua:12") == "from (?) at Interface\\AddOns\\CuteCombat\\Share.lua:12"
    assert scrub_message("C:\\Users\\Helga\\WoW\\Interface\\AddOns\\CuteCombat\\Fight.lua:12: oops, ...ace/AddOns/Cute/Window.lua:7") == \
        "C:\\(?)\\(?)\\WoW\\Interface\\AddOns\\CuteCombat\\Fight.lua:12: oops, ...ace/AddOns/(?)/Window.lua:7", "a folder of the PC's own is a word like any other"
    assert strip_combat({"mobs": {"n:Helga": {}}, "settings": {}}) == {} and strip_combat({"diag": "Helga", "errors": {"Helga": 1}}) == {}
    assert strip_combat({"errors": [{"msg": "x", "v": "Helga", "at": True}] * 25}) == {"errors": [{"msg": "x"}] * 20}, "the last twenty, each field by its shape"

    # one rule in three places: the uploader's PowerShell and the Worker's allow.js name the same parts and fields
    ps1 = open(os.path.join(REPO, "uploader", "QuestBank-Uploader.ps1"), encoding="ascii").read()
    js = open(os.path.join(REPO, "worker", "src", "allow.js"), encoding="utf-8").read()
    words = lambda pat, text: re.findall(r"[\"'](\w+)[\"']", re.search(pat, text).group(1))  # noqa: E731
    for name, want in (("CombatAllow", CC_ALLOW), ("CombatStrings", CC_STRINGS), ("CombatErrorKeys", CC_ERROR_KEYS)):
        assert words(r"\$%s\s*=\s*@\(([^)]*)\)" % name, ps1) == list(want), "the uploader's $" + name
    for name, want in (("CC_ALLOW", CC_ALLOW), ("CC_STRINGS", CC_STRINGS), ("CC_ERROR_KEYS", CC_ERROR_KEYS)):
        assert words(r"export const %s = \[([^\]]*)\]" % name, js) == list(want), "the Worker's " + name
    assert "'%s': /^\\s*CuteCombatDB\\s*=/" % COMBAT in open(os.path.join(REPO, "worker", "src", "index.js"), encoding="utf-8").read(), "the Worker's kind"

    # never a part of QuestBank's data: merged, rebuilt or pulled, disc.json's content stays as it was
    acc = empty()
    before = json.dumps(acc, sort_keys=True)
    assert merge_upload(acc, full, "uploader") == (COMBAT, False) and json.dumps(acc, sort_keys=True) == before

    # the addon's own files: every field Diag.Save writes is one the rule lets through (and the fixture has it), and an
    # error is saved under the three fields kept. A field added there under another shape stops here, not on a PC
    lua = open(os.path.join(HERE, "cutecombat", "CuteCombat", "Diag.lua"), encoding="utf-8").read()
    saved = re.search(r"K\.DB\(\)\.diag = \{(.*?)\n  \}", lua, re.S).group(1)
    fields = re.findall(r"(?:^|,)\s*(\w+) = ", saved, re.M)
    assert len(fields) >= 29 and all(_CC_FIELD.fullmatch(k) for k in fields), fields
    assert set(fields) <= set(whole["diag"]), "Diag.lua saves %r: add them to tools/fixtures/probe/CuteCombat.lua (how: above COMBAT_LINES in tools/probe_pull.py)" % (
        sorted(set(fields) - set(whole["diag"])))
    assert set(fields) <= set(d), "a field Diag.lua saves is cut: %r" % sorted(set(fields) - set(d))
    core = open(os.path.join(HERE, "cutecombat", "CuteCombat", "Core.lua"), encoding="utf-8").read()
    one = re.search(r"db\.errors\[#db\.errors \+ 1\] = \{([^}]*)\}", core).group(1)
    assert re.findall(r"(\w+) = ", one) == list(CC_ERROR_KEYS), "Core.lua saves an error as %r" % one
    # the lines: Diag.lua's own sentences, read from the addon's file so that these follow it. A sentence it says reads
    # the fields named here and ends as COMBAT_CLAUSES says; it says no line of diag that is not here. A sentence of
    # COMBAT_LINES it does not say is in order only while it saves none of that sentence's fields: this Diag.lua is
    # then older than the sentence (or has dropped it), and uploads of the other versions still read
    def call_of(at, fmt):  # the arguments of ("fmt"):format( at lua[at], to the end of that statement
        return re.split(r"\n  \S", lua[at + len(fmt) + 4:], 1)[0]

    def reads(call):  # the fields of diag a call reads, each once, in its order
        seen = re.findall(r"\bd\.(\w+)", call)
        return [k for i, k in enumerate(seen) if k not in seen[:i]]

    def parts(call):  # a call's texts and the fields of diag it reads, as they follow one another
        return [("text", m.group(1)) if m.group(1) is not None else ("count", m.group(2)) for m in re.finditer(r'"((?:[^"\\]|\\.)*)"|\bd\.(\w+)', call)]
    for fmt, names in COMBAT_LINES:
        at = lua.find('("%s"):format(' % fmt)
        if at < 0:
            assert not set(names) & set(fields), "Diag.lua no longer says %r, and still saves %r: COMBAT_LINES in tools/probe_pull.py is to follow it" % (
                fmt, sorted(set(names) & set(fields)))
            continue
        call = call_of(at, fmt)
        assert reads(call) == list(names), "Diag.lua reads %r for %r, COMBAT_LINES says %r" % (reads(call), fmt, names)
        have = parts(call)
        for k in names:
            if k in COMBAT_CLAUSES:  # asked of d.k, then its texts and counts joined in this order
                clause = [("count", k)] + [("count", p[2:-2]) if _CC_COUNT.fullmatch(p) else ("text", p)
                                           for p in re.split(r"(%\(\w+\)d)", COMBAT_CLAUSES[k]) if p]
                assert any(have[i:i + len(clause)] == clause for i in range(len(have))), \
                    "Diag.lua no longer ends %r with %r: COMBAT_CLAUSES in tools/probe_pull.py is to follow it" % (fmt, COMBAT_CLAUSES[k])
    for m in re.finditer(r'\("((?:[^"\\]|\\.)*)"\):format\(', lua):
        assert not reads(call_of(m.start(), m.group(1))) or m.group(1) in [fmt for fmt, _ in COMBAT_LINES], \
            "Diag.lua says a line of diag that COMBAT_LINES in tools/probe_pull.py does not have: %r" % m.group(1)
    want = [
        "Cute Combat 0.7.1, the fight began 2026-10-04 07:46 UTC",
        "Last fight: Blutf\u00fcrst Mandokir, 187 s.",
        "Casts: 31 timed. Spell readable in the fight: 4, hidden: 27. Unit hidden: 0.",
        "Mob names: readable 31, hidden 0. In the fight: 3 creatures named, 1 with no name; 'in combat' not answered 0 times, the threat list 2 times, and it is of no use here.",
        "Hits: 412 events, readable 0, hidden 412, kept 0.",
        "Debuffs on you: 6 kept, 1 with a field hidden, 2 with no caster known, 4 of players' left out, 1 belonging to no mob let go, "
        "3 let go because the game did not say who made them, 5 aura events with the unit hidden; "
        "the event did not list what was added 2 times, so the members' debuffs were looked through: 3 found that way.",
        "Damage meter after the fight: damage meter off, 0 spells, 0 never secret. The game's setting for it: OFF (Options, Advanced, Enable Damage Meter).",
        "Join: 0 named, 1 'A or B', 5 unnamed, 0 spells with no cast, 0 groups unplaced, 1 mobs learned.",
        "Timeline: 3 warnings shown, 1 lines to chat, 0 the client would not send, 0 left out for the gap; 2 casts asked 'on you'.",
        "Also in diag: ratio 0.75.",
        "Errors kept: 2.",
        "  0.7.1, 2026-10-04 07:47 UTC: after the fight: pooling: Interface/AddOns/CuteCombat/Pool.lua:120: attempt to index local 'lp' (a nil value)",
        '  0.7.1, 2026-10-04 07:48 UTC: CHAT_MSG_ADDON: Interface/AddOns/CuteCombat/Share.lua:365: bad sender "(?)-ForeverNormal" ((?)) / (?) said so, UnitName too',
    ]
    assert combat_lines(data) == want, "\n".join(combat_lines(data))
    assert combat_lines({"errors": [{"msg": "x", "v": "0.5.2"}]}) == ["Cute Combat 0.5.2", "No fight seen yet.", "Errors kept: 1.", "  0.5.2, no time: x"]
    old = combat_lines({"diag": {"v": "0.5.0", "secs": 9, "casts": 2, "namePlain": 2}})
    assert old[1:4] == ["Last fight: no encounter, 9 s.", "Casts: 2 timed. Spell readable in the fight: 0, hidden: 0. Unit hidden: 0.",
                        "Mob names: readable 2, hidden 0. In the fight: 0 creatures named, 0 with no name; 'in combat' not answered 0 times, the threat list 0 times."], \
        "an upload from a Cute Combat before a counter existed reads as none of it"
    assert old[4:] == ["No errors kept."], "and a sentence none of whose counts it has is left out: before 0.7 no debuff was watched, which is not 'none kept'"
    assert combat_lines({"diag": {"v": "0.7.1", "auras": 2, "auraCapped": 7}})[1:] == [
        "Debuffs on you: 2 kept, 0 with a field hidden, 0 with no caster known, 0 of players' left out, 0 belonging to no mob let go, 7 past the cap.", "No errors kept."]
    assert combat_lines({"diag": {"v": "0.7.1", "auras": 0, "auraLooks": 4, "auraByLook": 0}})[1] == \
        "Debuffs on you: 0 kept, 0 with a field hidden, 0 with no caster known, 0 of players' left out, 0 belonging to no mob let go; " \
        "the event did not list what was added 4 times, so the members' debuffs were looked through: 0 found that way.", "an ending is said of its own count; one inside it may be none"
    assert combat_lines({"diag": {"v": "0.7.1", "auras": 1, "auraByLook": 3}})[1].endswith("let go."), "and not said of another's"

    # the pull keeps the body under raw_dir like every other upload, merges nothing of it, and --cutecombat prints it
    # (a stand-in for the Worker; nothing leaves this machine)
    gz = lambda text: base64.b64encode(gzip.compress(text.encode())).decode()  # noqa: E731
    later = sent.replace('["secs"] = 187,', '["secs"] = 211,')
    pages = [{"rows": [{"id": 4, "kind": COMBAT, "source": "uploader", "ip_hash": "0123456789abcdef", "summary": {"addon": "0.7.1", "errors": 2},
                        "body_gzip_base64": gz(sent.strip())},
                       {"id": 5, "kind": COMBAT, "source": "uploader", "ip_hash": None, "summary": {"addon": "0.7.1", "errors": 2},
                        "body_gzip_base64": gz(later.strip())}]}, {"rows": []}]
    real = urllib.request.urlopen
    urllib.request.urlopen = lambda req, timeout=None: io.BytesIO(json.dumps(pages.pop(0)).encode())
    try:
        with tempfile.TemporaryDirectory() as raw:
            said = io.StringIO()
            with contextlib.redirect_stdout(said):
                assert show_combat(raw) == 0
            assert "no Cute Combat diagnostics" in said.getvalue()
            pacc = empty()
            said = io.StringIO()
            with contextlib.redirect_stdout(said):
                assert pull(pacc, "https://worker.invalid", "k", raw, limit=2) == 2
            assert "#4 cutecombat-diag from uploader: Cute Combat 0.7.1, 2 error(s)" in said.getvalue(), said.getvalue()
            assert sorted(f for f in os.listdir(raw) if f != WHERE_FILE) == ["00004-cutecombat-diag.lua", "00005-cutecombat-diag.lua"]
            assert open(os.path.join(raw, "00004-cutecombat-diag.lua"), encoding="utf-8").read() == sent.strip()
            assert dict(pacc["meta"], last_id=0) == empty()["meta"] and pacc["meta"]["last_id"] == 5 and pacc["q"] == {}, pacc["meta"]
            said = io.StringIO()
            with contextlib.redirect_stdout(said):
                assert show_combat(raw) == 1
            out = said.getvalue().split("\n")
            assert out[0] == "upload #5" and out[2] == "  Last fight: Blutf\u00fcrst Mandokir, 211 s." and out[-2] == "(1 older kept: --cutecombat 2 shows them all)", out
            said = io.StringIO()
            with contextlib.redirect_stdout(said):
                assert show_combat(raw, 5) == 2
            assert said.getvalue().startswith("upload #4, from " + source_of("0123456789abcdef") + "\n  Cute Combat 0.7.1"), said.getvalue()[:80]
            # a rebuild reads the folder again: these files are passed over
            racc = empty()
            for f in sorted(x for x in os.listdir(raw) if re.match(r"^\d+-", x)):
                merge_upload(racc, open(os.path.join(raw, f), encoding="utf-8").read(), "rebuild")
            assert json.dumps(racc, sort_keys=True) == before
    finally:
        urllib.request.urlopen = real
    print("selftest OK: Cute Combat's diagnostics: diag and errors only, no name; kept beside the uploads, never merged")


def write_finds(acc, path):
    """finds.json: { v: 1, at: the day (yyyymmdd, UTC), rows: finds_rows() }, the shape the Worker serves. Returns the rows."""
    rows = finds_rows(acc)
    day = int(datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%d"))
    json.dump({"v": 1, "at": day, "rows": rows}, open(path, "w"), separators=(",", ":"))
    return len(rows)


def publish_finds(endpoint, key, path=FINDS_OUT):
    """POST finds.json to the Worker (/api/finds, admin key): the set the uploaders fetch once a day."""
    if not os.path.exists(path):
        sys.exit("no %s: run python3 tools/probe_pull.py first" % os.path.relpath(path, REPO))
    body = open(path, "rb").read()
    req = urllib.request.Request(endpoint.rstrip("/") + "/api/finds", data=body, method="POST",
                                 headers={"x-admin-key": key, "content-type": "application/json",
                                          "user-agent": "foreverrank-probe-pull/1.0 (tools/probe_pull.py)"})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            print("published:", json.load(r))
    except urllib.error.HTTPError as e:
        sys.exit("HTTP %d from %s: %s" % (e.code, endpoint, e.read().decode("utf-8", "replace")[:200]))


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--endpoint", default=ENDPOINT, help="Worker base URL (default %s)" % ENDPOINT)
    ap.add_argument("--out", default=OUT, help="merged discoveries (default research/questbank/disc.json)")
    ap.add_argument("--raw-dir", default=RAW_DIR, help="where decoded uploads are kept (default research/probe)")
    ap.add_argument("--merge", nargs="+", metavar="FILE", help="merge these local files instead of pulling")
    ap.add_argument("--parse", metavar="FILE", help="print one file as JSON and exit")
    ap.add_argument("--selftest", action="store_true")
    ap.add_argument("--rebuild", action="store_true",
                    help="start over from the decoded uploads in --raw-dir, without pulling (run plain afterwards for what is new)")
    ap.add_argument("--publish-finds", action="store_true",
                    help="send research/questbank/finds.json to the Worker's /api/finds (admin key; the owner runs it)")
    ap.add_argument("--cutecombat", nargs="?", type=int, const=1, metavar="N",
                    help="print the newest (N) Cute Combat fight diagnostics kept in --raw-dir as /ccombat diag's lines; pulls nothing")
    a = ap.parse_args()
    if a.selftest:
        return selftest()
    if a.cutecombat is not None:
        show_combat(a.raw_dir, a.cutecombat)
        return
    if a.publish_finds:
        return publish_finds(a.endpoint, admin_key())
    if a.parse:
        kind, data = decode(open(a.parse, encoding="utf-8").read())
        print(json.dumps({"kind": kind, "data": data}, indent=1, ensure_ascii=False))
        return
    acc = json.load(open(a.out)) if os.path.exists(a.out) else empty()
    moved = cut_seen_at(acc)
    if moved:
        print("hand-ins counted before: %d key(s) cut to the minute, once" % moved)
    stamp = lambda t: datetime.datetime.fromtimestamp(t, datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    pulled = stamp(datetime.datetime.now(datetime.timezone.utc).timestamp())
    if a.rebuild:
        # a rebuild alone pulls nothing, so the pull date GAPS.md gives stays the last pull's; with no disc.json, the
        # newest decoded upload's, since pull() writes each one as it arrives
        if not a.merge:
            raw = [os.path.getmtime(os.path.join(a.raw_dir, f)) for f in os.listdir(a.raw_dir) if re.match(r"^\d+-", f)]
            pulled = acc["meta"].get("pulled") or (stamp(max(raw)) if raw else None)
        acc = empty()
        wheres = read_where(a.raw_dir)
        for f in sorted(os.listdir(a.raw_dir)):
            m = re.match(r"^(\d+)-", f)
            if not m:
                continue
            acc["meta"]["last_id"] = max(acc["meta"]["last_id"], int(m.group(1)))
            try:
                kind, notes = merge_upload(acc, open(os.path.join(a.raw_dir, f), encoding="utf-8").read(), "rebuild",
                                           where=wheres.get(str(int(m.group(1))), "?"))
            except (ValueError, KeyError) as e:
                print("  %s could not be read, skipped: %s" % (f, e))
        print("rebuilt from %d decoded upload(s) up to #%d" % (acc["meta"]["uploads"], acc["meta"]["last_id"]))
    if a.merge:
        for f in a.merge:
            kind, notes = merge_upload(acc, open(f, encoding="utf-8").read(), "local")
            print("  %s: %s%s" % (os.path.basename(f), kind, "" if notes else " (no QuestBank notes)"))
    elif not a.rebuild:
        new = pull(acc, a.endpoint, admin_key(), a.raw_dir)
        print("pulled %d new upload(s) after #%d" % (new, acc["meta"]["last_id"]))
    acc["meta"]["pulled"] = pulled
    trainer_classes(acc, class_books())
    os.makedirs(os.path.dirname(a.out), exist_ok=True)
    json.dump(acc, open(a.out, "w"), indent=0, sort_keys=True)
    print("wrote %s: %s" % (os.path.relpath(a.out, REPO) if a.out.startswith(REPO) else a.out, summary(acc)))
    if a.out == OUT:
        rows = write_finds(acc, FINDS_OUT)
        print("wrote %s: %d finds two files agree on (python3 tools/probe_pull.py --publish-finds sends them)" % (
            os.path.relpath(FINDS_OUT, REPO), rows))


if __name__ == "__main__":
    main()
