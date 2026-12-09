/**
 * What may leave a player's PC: one allow-list for QuestBank.lua and Cute_Quest.lua alike
 * (docs/superpowers/specs/2026-10-21-cute-windows-design.md, 11.2 and 11.5). The same list is applied by the
 * uploader before it sends (uploader/QuestBank-Uploader.ps1), by the page's upload script, by the Worker before it
 * stores (this file), and by tools/probe_pull.py to every stored row as it reads it; probe_pull.py --selftest checks
 * the lists agree. Kept: the notes about the world (disc), the client's items and spells (game), the XP the game
 * showed (live, liveEra, turnins) and the client's diagnostics and errors (an error as its message, where it was
 * caught, its count and version). Every time goes to the minute: hand-ins' dates, and each ["at"] the client wrote in
 * seconds. Everything else of the file stays on the PC: characters by
 * name, their bank, plans, travel, runs, settings, reports, the trace.
 *
 * Plain JavaScript with no imports, so the page can carry the same function.
 */
export const ALLOW = ['disc', 'game', 'live', 'liveEra', 'turnins', 'diag', 'errors'];
export const ERROR_KEYS = ['msg', 'where', 'count', 'version'];

const HEAD = /^\s*(QuestBankDB|CuteQuestDB)\s*=\s*\{/;
const TOKEN = /"(?:[^"\\]|\\.)*"|--[^\n]*|[{},]/g;
const KEY = /^\s*(?:--[^\n]*\n\s*)*\["([^"\\]*)"\]\s*=/;
const AT = /(\["at"\]\s*=\s*"\d{4}-\d{2}-\d{2} \d{2}:\d{2}):\d{2}"/g;
// a time the client wrote with time() (seconds since 1970, ten digits) under ["at"]: game.snap, game.items, disc.sell,
// disc.rides, diag.blocked and diag.legacy have them. Cut to the minute (eight digits until 2160, never cut twice)
const SECONDS = /(\["at"\]\s*=\s*)(\d{10})(?![\d.eE])/g;
const ERROR_FIELD = new RegExp(
  '\\["(?!(?:' + ERROR_KEYS.join('|') + ')")[^"\\\\]*"\\]\\s*=\\s*(?:"(?:[^"\\\\]|\\\\.)*"|-?\\d+(?:\\.\\d+)?(?:[eE][-+]?\\d+)?|true|false|nil)\\s*,?',
  'g');

/** The entries directly inside the Lua table whose "{" is at open, each as its text, or null when the table never
 *  closes (a file cut short). Strings and "--" comments are stepped over; the client ends every entry with a comma. */
export function tableEntries(text, open) {
  let depth = 0, start = open + 1;
  const raw = [];
  TOKEN.lastIndex = open;
  for (let t; (t = TOKEN.exec(text)); ) {
    const v = t[0];
    if (v === '{') depth++;
    else if (v === '}') {
      if (--depth === 0) {
        const last = text.slice(start, t.index);
        if (last.trim()) raw.push(last);
        return raw;
      }
    } else if (v === ',' && depth === 1) {
      raw.push(text.slice(start, t.index));
      start = t.index + 1;
    }
  }
  return null;
}

/** The top-level entries of the table a SavedVariables file assigns to its one variable (QuestBankDB or CuteQuestDB;
 *  with head, another): { name, entries: [{ key, text }] }, or null for any other file or one cut short. */
export function savedEntries(text, head = HEAD) {
  const m = head.exec(text);
  if (!m) return null;
  const raw = tableEntries(text, m.index + m[0].length - 1);
  if (!raw) return null;
  const entries = [];
  for (const e of raw) {
    const k = KEY.exec(e);
    if (k) entries.push({ key: k[1], text: e.trim() });
  }
  return { name: m[1], entries };
}

/** The file as it may be kept: the allow-list's entries only, in the file's order, every time to the minute,
 *  errors without their stack or times. null when the text is no whole QuestBank or Cute_Quest file. */
export function stripSavedVariables(text) {
  const sv = savedEntries(text.replace(/^\uFEFF/, ''));
  if (!sv) return null;
  let out = sv.name + ' = {\n';
  for (const e of sv.entries) {
    if (!ALLOW.includes(e.key)) continue;
    let body = e.text;
    if (e.key === 'turnins') body = body.replace(AT, '$1"');
    if (e.key === 'errors') body = body.replace(ERROR_FIELD, '');
    else body = body.replace(SECONDS, (_, k, n) => k + Math.floor(Number(n) / 60));
    out += '\t' + body + ',\n';
  }
  return out + '}\n';
}

/* ------------------------------------------------------------------------
 * Cute Combat's fight diagnostics (CuteCombat.lua). Of CuteCombatDB only two parts are ever kept: diag (what the last
 * fight let the addon read: counts, the damage meter's answer, the encounter's name) and errors (the last caught Lua
 * errors). What it learned (mobs), the timelines, what was shared and the settings hold members' names and stay on
 * the PC. Both parts are rebuilt entry by entry, so nothing that is not read here rides along:
 *   diag    numbers and true/false under a field's own name (a small letter first: no character's name is written
 *           so), and three texts: the version, the meter's answer (small letters) and the encounter's name
 *   errors  each as its message, version and time; a word of the message shaped like a character's name (a capital,
 *           then small letters) and a player's GUID become (?), wherever they stand but in the file and line
 *           (Fight.lua:12, and the game's own Interface/AddOns/ before it; any other folder of a path is a word)
 * Every time goes to the minute. The same rule is written in uploader/QuestBank-Uploader.ps1 (Get-CombatDiagText)
 * and tools/probe_pull.py (strip_combat); tools/fixtures/probe/CuteCombat.lua and CuteCombat.sent.lua hold a file
 * and what must come out of it, byte for byte, here and in the uploader.
 * ---------------------------------------------------------------------- */
export const CC_ALLOW = ['diag', 'errors'];
export const CC_STRINGS = ['v', 'meter', 'boss'];
export const CC_ERROR_KEYS = ['msg', 'v', 'at'];

const CC_HEAD = /^\s*(CuteCombatDB)\s*=\s*\{/;
const CC_TABLE = /^\s*(?:--[^\n]*\n\s*)*(?:\["[^"\\]*"\]\s*=\s*)?\{/;
const CC_FIELD = /^\s*(?:--[^\n]*\n\s*)*\["([a-z][A-Za-z0-9]{0,23})"\]\s*=\s*(?:(-?[0-9]+(?:\.[0-9]+)?(?:[eE][-+]?[0-9]+)?|true|false)|"((?:[^"\\]|\\.)*)")\s*$/;
const CC_VERSION = /^[0-9][0-9A-Za-z.+-]{0,19}$/;
const CC_METER = /^[a-z ?]{1,40}$/;
const CC_WORD = /(Interface(?:\/|\\\\)AddOns(?:\/|\\\\)|[A-Za-z0-9_]+\.lua:[0-9]+)|Player-[0-9]+-[0-9A-Fa-f]+|\\(?![0-9])[\s\S]|((?:[A-Za-z0-9_]|[^\x00-\x7F]|\\[0-9]{1,3})+)/g;
const CC_NAME = /^(?:[A-Z]|[^\x00-\x7F]|\\[0-9]{1,3})(?:[a-z]|[^\x00-\x7F]|\\[0-9]{1,3})+$/;

/** An error's message as it may be kept (the inside of its Lua string, escapes as written: \ddd counts as a letter,
 *  any other escape stays as it is). */
export function scrubMessage(s) {
  return s.replace(CC_WORD, (all, path, word) => {
    if (path !== undefined) return all;
    if (all.startsWith('Player-')) return '(?)';
    return word !== undefined && CC_NAME.test(all) ? '(?)' : all;
  });
}

const ccMinute = (key, n) => ((key === 'when' || key === 'at') && /^[0-9]{10}$/.test(n) ? String(Math.floor(Number(n) / 60)) : n);

/** A CuteCombat.lua as it may be kept: diag and errors only, as above. null when the text is no whole
 *  CuteCombat.lua, '' when it holds neither a fight nor an error. */
export function stripCombatDiag(text) {
  const sv = savedEntries(text.replace(/^\uFEFF/, ''), CC_HEAD);
  if (!sv) return null;
  const diag = new Map();
  let errors = [];
  for (const e of sv.entries) {
    if (!CC_ALLOW.includes(e.key)) continue;
    const h = CC_TABLE.exec(e.text);
    const inner = h && tableEntries(e.text, h.index + h[0].length - 1);
    if (!inner) continue;
    if (e.key === 'diag') {
      for (const raw of inner) {
        const f = CC_FIELD.exec(raw);
        if (!f) continue;
        const [, k, plain, str] = f;
        if (plain !== undefined) diag.set(k, ccMinute(k, plain));
        else if ((k === 'v' && CC_VERSION.test(str)) || (k === 'meter' && CC_METER.test(str)) || (k === 'boss' && str.length >= 1 && str.length <= 120))
          diag.set(k, '"' + str + '"');
      }
    } else {
      for (const raw of inner) {
        const h2 = CC_TABLE.exec(raw);
        const fields = h2 && tableEntries(raw, h2.index + h2[0].length - 1);
        if (!fields) continue;
        const one = {};
        for (const r2 of fields) {
          const f = CC_FIELD.exec(r2);
          if (!f) continue;
          const [, k, plain, str] = f;
          if (k === 'msg' && str !== undefined && str.length <= 1200) one.msg = '"' + scrubMessage(str) + '"';
          else if (k === 'v' && str !== undefined && CC_VERSION.test(str)) one.v = '"' + str + '"';
          else if (k === 'at' && plain !== undefined && /^[0-9]+$/.test(plain)) one.at = ccMinute(k, plain);
        }
        if (one.msg) errors.push(one);
      }
      errors = errors.slice(-20);
    }
  }
  let out = '';
  if (diag.size) {
    out += '\t["diag"] = {\n';
    for (const k of [...diag.keys()].sort()) out += '\t\t["' + k + '"] = ' + diag.get(k) + ',\n';
    out += '\t},\n';
  }
  if (errors.length) {
    out += '\t["errors"] = {\n';
    for (const one of errors) {
      out += '\t\t{\n';
      for (const k of CC_ERROR_KEYS) if (one[k] !== undefined) out += '\t\t\t["' + k + '"] = ' + one[k] + ',\n';
      out += '\t\t},\n';
    }
    out += '\t},\n';
  }
  return out ? sv.name + ' = {\n' + out + '}\n' : '';
}
