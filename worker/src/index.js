/**
 * LevelPace API — Cloudflare Worker + D1.
 *
 * Replaces the Python server that ran on a Mac behind a quick tunnel whose URL
 * changed on every restart.
 *
 * The security model, stated plainly:
 *
 *   - Enrolment issues a random key. Only sha256(key) is stored, so a database
 *     dump contains nothing usable and there is no root secret to leak.
 *   - char_id is DERIVED from name@realm server-side. A client-supplied charId
 *     is ignored: it was previously client-chosen AND publicly enumerable,
 *     which let any enrolled user overwrite anyone's rows with a valid key.
 *   - First install to submit a character owns it. Every write carries
 *     `WHERE char_id = ? AND owner_install = ?`.
 *
 * What this does NOT do: stop you faking your own numbers. The data is
 * produced by a client the player controls, in a file they can edit. Nothing
 * here makes "is this number true" answerable, and nothing in this file should
 * ever claim otherwise.
 */

import { stripSavedVariables, stripCombatDiag } from './allow.js';

const WCL_BANDS = [
  { min: 100, band: 'gold' },
  { min: 99, band: 'pink' },
  { min: 95, band: 'orange' },
  { min: 75, band: 'purple' },
  { min: 50, band: 'blue' },
  { min: 25, band: 'green' },
  { min: 0, band: 'grey' },
];

const LIMITS = {
  enrol: { n: 5, windowMs: 3600_000 },
  submit: { n: 60, windowMs: 3600_000 },
  legacy: { n: 10, windowMs: 3600_000 },
  probe: { n: 40, windowMs: 3600_000 },
};

// Bounds. Reject the impossible; flag the merely implausible. Deliberately
// wide: this is a private server with custom XP rates and custom items, so a
// "surely nobody levels that fast" bound would reject honest players.
const BOUNDS = {
  levelMin: 1,
  levelMax: 80,
  // Reject-impossible only. The floor was 30s, which sounded safe and was
  // not: this targets private servers with boosted XP rates, where level 1->2
  // at x5 is two or three kills and legitimately finishes in well under 30
  // seconds. A 30s floor would have silently rejected the first levels of
  // exactly the fresh-character test it was about to be used for. Five
  // seconds is genuinely impossible -- less time than killing two mobs --
  // and everything between 5s and 30s is merely flagged.
  secondsMin: 5,
  secondsFlag: 30,
  secondsMax: 60 * 60 * 24 * 30,
  npcIdMax: 0xffffff, // 24-bit creature entry
  hkMax: 5_000_000,
};

const json = (data, status = 200, extra = {}) =>
  new Response(JSON.stringify(data), {
    status,
    headers: {
      'content-type': 'application/json; charset=utf-8',
      'access-control-allow-origin': '*',
      'cache-control': 'no-store',
      ...extra,
    },
  });

const now = () => Math.floor(Date.now() / 1000);

async function sha256Hex(s) {
  const buf = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(s));
  return [...new Uint8Array(buf)].map((b) => b.toString(16).padStart(2, '0')).join('');
}

function randomKey() {
  const bytes = new Uint8Array(32);
  crypto.getRandomValues(bytes);
  return btoa(String.fromCharCode(...bytes))
    .replace(/\+/g, '-')
    .replace(/\//g, '_')
    .replace(/=+$/, '');
}

/** Derived, never client-supplied. Realm is part of the key so two players
 *  genuinely named Thrall on different realms do not collide. */
async function charIdFor(name, realm) {
  const key = `${String(name).toLowerCase()}@${String(realm).toLowerCase()}`;
  return (await sha256Hex(key)).slice(0, 16);
}

/**
 * Coerce to an array.
 *
 * Lua cannot distinguish an empty array from an empty table, so the addon's
 * JSON encoder emits `"levels": {}` rather than `[]` when a player has no
 * level records yet. Iterating that throws, and it throws on exactly the blob
 * a NEW player sends -- the worst possible case to get wrong.
 */
function asArray(v) {
  if (Array.isArray(v)) return v;
  if (v && typeof v === 'object') return Object.values(v);
  return [];
}

async function auth(req, env) {
  const header = req.headers.get('authorization') || '';
  const m = header.match(/^Bearer\s+(.+)$/i);
  if (!m) return null;
  const hash = await sha256Hex(m[1]);
  const row = await env.DB.prepare('SELECT install_id FROM installs WHERE key_hash = ?')
    .bind(hash)
    .first();
  return row ? row.install_id : null;
}

/** Fixed-window limiter kept in D1 so it survives isolate churn. Coarse on
 *  purpose: this exists to stop board-stuffing, not to be a precise quota. */
async function rateLimited(env, bucket, id, spec) {
  const since = now() - Math.floor(spec.windowMs / 1000);
  const row = await env.DB.prepare(
    'SELECT COUNT(*) AS n FROM audit WHERE kind = ? AND detail = ? AND at > ?'
  )
    .bind(`rl:${bucket}`, id, since)
    .first();
  if ((row?.n ?? 0) >= spec.n) return true;
  await env.DB.prepare('INSERT INTO audit (install_id, kind, detail, at) VALUES (?, ?, ?, ?)')
    .bind(null, `rl:${bucket}`, id, now())
    .run();
  return false;
}

function bandFor(pct) {
  if (pct == null) return null;
  for (const b of WCL_BANDS) if (pct >= b.min) return b.band;
  return 'grey';
}

/**
 * Percentile of `value` within `all`, EXCLUDING the player's own entry.
 *
 * The divisor is n-1, not n. With n as the divisor the faster of two players
 * caps at 50%, which is wrong and was a real bug. A population of one returns
 * null: there is nothing to compare against, and 100 would be a lie.
 */
function percentile(value, all) {
  const others = all.length - 1;
  if (others <= 0) return null;
  let below = 0;
  for (const v of all) if (v < value) below++;
  return Math.max(0, Math.min(100, (below / others) * 100));
}

// ---------------------------------------------------------------------------
// Validation
// ---------------------------------------------------------------------------

/**
 * The addon emits `elapsed`; this used to read only `seconds`, so every level
 * uploaded cleanly and was rejected as "non-positive time". The client name
 * is already in the wild, so accept both rather than requiring everyone to
 * update in lockstep.
 */
function levelSeconds(row) {
  const v = row.elapsed != null ? row.elapsed : row.seconds;
  return Number(v);
}

/** XP is split by source in the addon; the board wants the total. */
function levelXP(row) {
  if (row.xp != null) return Number(row.xp) || 0;
  return (Number(row.kill) || 0) + (Number(row.quest) || 0) +
         (Number(row.explore) || 0) + (Number(row.unknown) || 0);
}

function inspectLevel(row) {
  const flags = [];
  const level = Number(row.level);
  const seconds = levelSeconds(row);
  if (!Number.isFinite(level) || level < BOUNDS.levelMin || level > BOUNDS.levelMax)
    return { reject: `level out of range: ${row.level}` };
  if (!Number.isFinite(seconds) || seconds <= 0) return { reject: 'non-positive time' };
  if (seconds < BOUNDS.secondsMin) return { reject: `level in ${seconds}s is not playable` };
  if (seconds < BOUNDS.secondsFlag) flags.push('very-fast');
  if (seconds > BOUNDS.secondsMax) flags.push('very-slow');
  return { flags };
}

function inspectRare(row) {
  const npc = Number(row.npc);
  if (!Number.isFinite(npc) || npc <= 0 || npc > BOUNDS.npcIdMax)
    return { reject: `npc id out of 24-bit range: ${row.npc}` };
  const t = Number(row.t);
  if (!Number.isFinite(t) || t <= 0) return { reject: 'missing timestamp' };
  // Small tolerance for clock skew; anything further ahead is not a real kill.
  if (t > now() + 3600) return { reject: 'timestamp in the future' };
  return { flags: row.learned ? ['learned-only'] : [] };
}

// ---------------------------------------------------------------------------
// Routes
// ---------------------------------------------------------------------------

async function handleEnrol(req, env) {
  const ip = req.headers.get('cf-connecting-ip') || 'unknown';
  if (await rateLimited(env, 'enrol', ip, LIMITS.enrol))
    return json({ error: 'too many enrolments from this address' }, 429);

  const key = randomKey();
  const hash = await sha256Hex(key);
  const installId = crypto.randomUUID();
  await env.DB.prepare('INSERT INTO installs (install_id, key_hash, created) VALUES (?, ?, ?)')
    .bind(installId, hash, now())
    .run();

  // The key is returned exactly once and never stored in recoverable form.
  return json({
    installId,
    key,
    note: 'Keep this key. It is not recoverable: losing it means you can no longer add to your own history.',
  });
}

/**
 * A heartbeat.
 *
 * Enrolment used to happen only when there was something to send, so a
 * companion that was running perfectly but had nothing to upload was
 * indistinguishable from one that had never been installed. Two days were
 * spent guessing at a client that was alive the whole time and could not say
 * so. This is that channel: it reports what the companion can and cannot see,
 * so a failure is visible to the operator instead of only in a log file on
 * someone else's machine.
 */
async function handleHello(req, env) {
  const installId = await auth(req, env);
  if (!installId) return json({ error: 'unauthorised' }, 401);

  const body = await req.json().catch(() => ({}));
  const t = now();
  await env.DB.prepare(
    `INSERT INTO clients (install_id, version, wow_found, addon_found, blob_found,
                          detail, first_seen, last_seen)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?)
     ON CONFLICT(install_id) DO UPDATE SET
       version = excluded.version, wow_found = excluded.wow_found,
       addon_found = excluded.addon_found, blob_found = excluded.blob_found,
       detail = excluded.detail, last_seen = excluded.last_seen`
  )
    .bind(installId, String(body.version || '?').slice(0, 32),
          body.wowFound ? 1 : 0, body.addonFound ? 1 : 0, body.blobFound ? 1 : 0,
          String(body.detail || '').slice(0, 300), t, t)
    .run();

  return json({ ok: true, seen: t });
}

/** Coarse client health. Names nothing about the player -- only whether a
 *  companion is alive and which of its three preconditions are met. */
async function handleClients(env) {
  const rs = await env.DB.prepare(
    `SELECT version, wow_found, addon_found, blob_found, detail, last_seen
       FROM clients ORDER BY last_seen DESC LIMIT 50`
  ).all();
  return json({
    clients: (rs.results || []).map((c) => ({
      version: c.version,
      wowFound: !!c.wow_found,
      addonFound: !!c.addon_found,
      blobFound: !!c.blob_found,
      detail: c.detail || null,
      lastSeen: c.last_seen,
    })),
  });
}

async function handleSubmit(req, env) {
  const installId = await auth(req, env);
  const body = await req.json().catch(() => null);
  if (!body) return json({ error: 'invalid JSON' }, 400);

  // Legacy v1 clients: accepted so nobody's upload silently fails during the
  // transition, but quarantined. They never create ownership and never rank.
  if (!installId) {
    const legacy = req.headers.get('x-levelpace-token');
    if (legacy && env.LEGACY_TOKEN && legacy === env.LEGACY_TOKEN) {
      // This path used to return BEFORE any rate limiting, and the token it
      // accepts shipped inside every download -- so anyone holding it could
      // write unlimited 100KB rows into D1 forever. It is a transition
      // courtesy, not a trusted caller, and is limited accordingly.
      const ip = req.headers.get('cf-connecting-ip') || 'unknown';
      if (await rateLimited(env, 'legacy', ip, LIMITS.legacy))
        return json({ error: 'too many legacy submissions' }, 429);

      await env.DB.prepare(
        'INSERT INTO quarantine (payload, reason, received) VALUES (?, ?, ?)'
      )
        .bind(JSON.stringify(body).slice(0, 20_000), 'legacy-token', now())
        .run();
      return json({
        ok: true,
        quarantined: true,
        message: 'Accepted but not ranked. Update your companion to appear on the board.',
      });
    }
    return json({ error: 'unauthorised' }, 401);
  }

  if (await rateLimited(env, 'submit', installId, LIMITS.submit))
    return json({ error: 'too many submissions' }, 429);

  const blobs = Array.isArray(body) ? body : [body];  // a companion may batch several characters
  const results = [];

  for (const blob of blobs) {
   // One malformed character must not abort the rest of the batch, and must
   // not leave the caller unsure what landed. Without this, a blob that threw
   // halfway had already claimed the character -- so a retry looked like an
   // impersonation attempt against the caller's own first attempt.
   try {
    const name = blob.name;
    const realm = blob.realm;
    if (!name || !realm) {
      results.push({ error: 'blob is missing name or realm' });
      continue;
    }

    const charId = await charIdFor(name, realm);

    // First writer owns the character.
    const existing = await env.DB.prepare(
      'SELECT owner_install FROM characters WHERE char_id = ?'
    )
      .bind(charId)
      .first();

    if (existing && existing.owner_install !== installId) {
      await env.DB.prepare(
        'INSERT INTO audit (install_id, kind, detail, at) VALUES (?, ?, ?, ?)'
      )
        .bind(installId, 'ownership-conflict', charId, now())
        .run();
      results.push({
        char: name,
        error: 'This character is already claimed by another installation.',
      });
      continue;
    }

    const t = now();
    if (!existing) {
      await env.DB.prepare(
        `INSERT INTO characters
           (char_id, name, realm, display, show_realm, class, faction, level,
            server, alive, owner_install, first_seen, updated)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
      )
        .bind(
          charId, name, realm, blob.display || name,
          blob.showRealm === false ? 0 : 1,
          blob.class || null, blob.faction || null, blob.level || null,
          blob.server || null, blob.alive === false ? 0 : 1, installId, t, t
        )
        .run();
    } else {
      await env.DB.prepare(
        `UPDATE characters SET display = ?, show_realm = ?, class = ?, faction = ?,
                               level = ?, server = ?, alive = ?, updated = ?
         WHERE char_id = ? AND owner_install = ?`
      )
        .bind(
          blob.display || name, blob.showRealm === false ? 0 : 1,
          blob.class || null, blob.faction || null, blob.level || null,
          blob.server || null, blob.alive === false ? 0 : 1, t,
          charId, installId
        )
        .run();
    }

    const accepted = { levels: 0, rares: 0 };
    const rejected = [];

    for (const lv of asArray(blob.levels)) {
      const v = inspectLevel(lv);
      if (v.reject) { rejected.push(v.reject); continue; }
      await env.DB.prepare(
        `INSERT INTO levels (char_id, level, seconds, xp, deaths, flags, updated)
         VALUES (?, ?, ?, ?, ?, ?, ?)
         ON CONFLICT(char_id, level) DO UPDATE SET
           seconds = excluded.seconds, xp = excluded.xp,
           deaths = excluded.deaths, flags = excluded.flags,
           updated = excluded.updated`
      )
        .bind(charId, lv.level, levelSeconds(lv), levelXP(lv), lv.deaths ?? 0,
              (v.flags || []).join(',') || null, t)
        .run();
      accepted.levels++;
    }

    // The addon exports UnitLevel("player") on PLAYER_LEVEL_UP, and on 3.3.5a
    // that still returns the OLD level at that instant -- so a character with
    // a finished level 5 arrived labelled "level 5". A finished level N means
    // the character is at least N+1; never display less than that.
    await env.DB.prepare(
      `UPDATE characters
          SET level = MAX(COALESCE(level, 0),
                          (SELECT COALESCE(MAX(level), 0) + 1 FROM levels WHERE char_id = ?))
        WHERE char_id = ?`
    ).bind(charId, charId).run();

    // Prefer the Nemesis payload (schema 2). blob.pvp is the older PvP
    // module's shape and uses different field names, so it is mapped rather
    // than read directly -- reading blob.pvp.honorableKills would silently
    // record zero for every legacy client.
    const nem = blob.nemesis;
    const legacyPvp = blob.pvp;
    const pvp = nem
      ? {
          honorableKills: nem.honorableKills ?? 0,
          wins: nem.wins ?? 0,
          losses: nem.losses ?? 0,
          longestStreak: nem.longestStreak ?? 0,
          itemLevel: legacyPvp?.itemLevel ?? null,
          nemeses: asArray(nem.nemeses),
        }
      : legacyPvp
        ? {
            honorableKills: legacyPvp.lifetimeKills ?? 0,
            wins: 0,
            losses: 0,
            longestStreak: legacyPvp.bestStreak ?? 0,
            itemLevel: legacyPvp.itemLevel ?? null,
            nemeses: [],
          }
        : null;
    if (pvp) {
      await env.DB.prepare(
        `INSERT INTO bg_stats
           (char_id, honorable_kills, wins, losses, longest_streak, item_level, updated)
         VALUES (?, ?, ?, ?, ?, ?, ?)
         ON CONFLICT(char_id) DO UPDATE SET
           honorable_kills = excluded.honorable_kills, wins = excluded.wins,
           losses = excluded.losses, longest_streak = excluded.longest_streak,
           item_level = excluded.item_level, updated = excluded.updated`
      )
        .bind(charId, Math.min(pvp.honorableKills ?? 0, BOUNDS.hkMax),
              pvp.wins ?? 0, pvp.losses ?? 0, pvp.longestStreak ?? 0,
              pvp.itemLevel ?? null, t)
        .run();

      for (const n of asArray(pvp.nemeses)) {
        if (!n.name) continue;
        await env.DB.prepare(
          `INSERT INTO nemeses (char_id, enemy_name, kills, deaths, guild)
           VALUES (?, ?, ?, ?, ?)
           ON CONFLICT(char_id, enemy_name) DO UPDATE SET
             kills = excluded.kills, deaths = excluded.deaths, guild = excluded.guild`
        )
          .bind(charId, n.name, n.kills ?? 0, n.deaths ?? 0, n.guild ?? null)
          .run();
      }
    }

    for (const r of asArray(blob.rares)) {
      const v = inspectRare(r);
      if (v.reject) { rejected.push(v.reject); continue; }
      await env.DB.prepare(
        `INSERT OR IGNORE INTO rare_kills
           (char_id, npc_id, npc_name, killed_at, mine, learned)
         VALUES (?, ?, ?, ?, ?, ?)`
      )
        .bind(charId, r.npc, r.name ?? null, r.t, r.mine ? 1 : 0, r.learned ? 1 : 0)
        .run();
      accepted.rares++;
    }

    if (rejected.length) {
      await env.DB.prepare(
        'INSERT INTO audit (install_id, kind, detail, at) VALUES (?, ?, ?, ?)'
      )
        .bind(installId, 'rejected', rejected.slice(0, 5).join('; '), now())
        .run();
    }

    results.push({ char: name, accepted, rejected: rejected.length });
   } catch (err) {
    await env.DB.prepare(
      'INSERT INTO audit (install_id, kind, detail, at) VALUES (?, ?, ?, ?)'
    )
      .bind(installId, 'blob-error', String(err && err.message).slice(0, 500), now())
      .run();
    results.push({ char: blob && blob.name, error: 'could not be processed' });
   }
  }

  await env.DB.prepare(
    'UPDATE installs SET last_seen = ?, submits = submits + 1 WHERE install_id = ?'
  )
    .bind(now(), installId)
    .run();

  await recomputeParse(env);
  // Deterministic from the clock rather than Math.random: same effect, and it
  // cannot accidentally fire on every request in a bad run.
  if (now() % 50 === 0) await pruneAudit(env);
  return json({ ok: true, results });
}

/**
 * Recompute rankings on WRITE, not on read: D1 bills rows read, and a board is
 * read far more often than it is written.
 */
/**
 * The audit table backs rate limiting AND grows forever. D1 bills rows read,
 * so an unpruned table makes every single request progressively more
 * expensive and slower -- a cost leak rather than a crash, which is why it
 * would have gone unnoticed.
 *
 * Pruned opportunistically rather than on a schedule: no cron to forget, and
 * the work lands on roughly one request in fifty.
 */
async function pruneAudit(env) {
  const cutoff = now() - 7 * 24 * 3600;
  await env.DB.prepare('DELETE FROM audit WHERE at < ?').bind(cutoff).run();
  await env.DB.prepare('DELETE FROM quarantine WHERE received < ?').bind(cutoff).run();
}

async function recomputeParse(env) {
  const t = now();

  // Levelling: levels per hour, overall.
  const lv = await env.DB.prepare(
    `SELECT char_id, SUM(seconds) AS s, COUNT(*) AS n FROM levels GROUP BY char_id`
  ).all();
  const rates = (lv.results || [])
    .filter((r) => r.s > 0)
    .map((r) => ({ char_id: r.char_id, metric: (r.n / r.s) * 3600 }));
  await writeParse(env, 'levelling', 'overall', rates, t);

  // PvP: honorable kills.
  const bg = await env.DB.prepare(
    `SELECT char_id, honorable_kills AS metric FROM bg_stats WHERE honorable_kills > 0`
  ).all();
  await writeParse(env, 'pvp', 'overall', bg.results || [], t);

  // Rares: kill COUNT, exactly as asked. A count rewards volume -- that is a
  // real property and it is noted in the spec -- but the requested board is a
  // count board with colour bands, so that is what is built.
  const rare = await env.DB.prepare(
    `SELECT char_id, COUNT(*) AS metric FROM rare_kills GROUP BY char_id`
  ).all();
  await writeParse(env, 'rares', 'overall', rare.results || [], t);
}

async function writeParse(env, board, scope, rows, t) {
  if (!rows.length) return;
  const all = rows.map((r) => r.metric);
  const stmts = rows.map((r) => {
    const pct = percentile(r.metric, all);
    return env.DB.prepare(
      `INSERT INTO parse (board, scope, char_id, metric, pct, band, updated)
       VALUES (?, ?, ?, ?, ?, ?, ?)
       ON CONFLICT(board, scope, char_id) DO UPDATE SET
         metric = excluded.metric, pct = excluded.pct,
         band = excluded.band, updated = excluded.updated`
    ).bind(board, scope, r.char_id, r.metric, pct, bandFor(pct), t);
  });
  await env.DB.batch(stmts);
}

async function handleLeaderboard(url, env) {
  const board = url.searchParams.get('board') || 'levelling';
  const scope = url.searchParams.get('scope') || 'overall';
  const limit = Math.min(Number(url.searchParams.get('limit')) || 50, 200);

  const rs = await env.DB.prepare(
    `SELECT p.char_id, p.metric, p.pct, p.band,
            c.display, c.realm, c.show_realm, c.class, c.faction, c.level, c.server, c.alive,
            (SELECT COUNT(*) FROM levels l WHERE l.char_id = p.char_id) AS levels
       FROM parse p JOIN characters c ON c.char_id = p.char_id
      WHERE p.board = ? AND p.scope = ?
      ORDER BY ${
        // The levelling board is a RACE ladder: a character at 80 outranks a
        // character at 6 no matter how quick the 6's levels were. Speed
        // breaks ties within a level; the colour band stays the lvl/hr
        // percentile. A player levelled 1-80 in three days and sat below a
        // level-6 twink -- that is what this ordering fixes.
        board === 'levelling' ? 'c.level DESC, p.metric DESC' : 'p.metric DESC'
      }
      LIMIT ?`
  )
    .bind(board, scope, limit)
    .all();

  return json({
    board,
    scope,
    updated: now(),
    entries: (rs.results || []).map((r, i) => ({
      rank: i + 1,
      name: r.display,
      realm: r.show_realm ? r.realm : null,
      class: r.class,
      faction: r.faction,
      level: r.level,
      metric: r.metric,
      percentile: r.pct,
      band: r.band,
      levels: r.levels,
      server: r.server,
      alive: !!r.alive,
    })),
  });
}

async function handleRareLog(url, env) {
  const limit = Math.min(Number(url.searchParams.get('limit')) || 50, 200);
  const before = Number(url.searchParams.get('before')) || now() + 1;
  const rs = await env.DB.prepare(
    `SELECT r.npc_id, r.npc_name, r.killed_at, r.mine, r.learned, c.display
       FROM rare_kills r JOIN characters c ON c.char_id = r.char_id
      WHERE r.killed_at < ?
      ORDER BY r.killed_at DESC
      LIMIT ?`
  )
    .bind(before, limit)
    .all();
  const rows = rs.results || [];
  return json({
    kills: rows.map((r) => ({
      npc: r.npc_id,
      name: r.npc_name,
      at: r.killed_at,
      by: r.display,
      witnessed: !r.mine,
      learned: !!r.learned,
    })),
    // Keyset pagination: an unbounded ORDER BY over the kill log is the one
    // query here that could plausibly exhaust D1's free rows-read allowance.
    nextBefore: rows.length === limit ? rows[rows.length - 1].killed_at : null,
  });
}

/**
 * The global distribution the addon's in-game percentile gauge compares
 * against. Served from the live tables so it can never be a stale export:
 * `overall` is one levels-per-hour figure per ranked character; `byLevel` is
 * one figure per recorded level, keyed by level, so a 47 is measured against
 * other 47s rather than against the cheap early levels. Flagged rows are left
 * out -- a baseline is exactly where an implausible number does most damage.
 */
async function handleBaseline(env) {
  const ov = await env.DB.prepare(
    `SELECT metric FROM parse WHERE board = 'levelling' AND scope = 'overall'
      ORDER BY metric DESC LIMIT 2000`
  ).all();
  const lv = await env.DB.prepare(
    `SELECT level, seconds FROM levels
      WHERE seconds > 0 AND (flags IS NULL OR flags = '')
      ORDER BY updated DESC LIMIT 20000`
  ).all();
  const byLevel = {};
  for (const r of lv.results || []) {
    (byLevel[r.level] = byLevel[r.level] || []).push(3600 / r.seconds);
  }
  const overall = (ov.results || []).map((r) => r.metric);
  return json(
    { schema: 1, fetched: now(), players: overall.length, overall, byLevel },
    200,
    // Public and recomputed at most on writes: let every companion in the
    // same five minutes share one read of the levels table.
    { 'cache-control': 'public, max-age=300' }
  );
}

async function handleStats(env) {
  const q = async (sql) => (await env.DB.prepare(sql).first()) || {};
  const chars = await q('SELECT COUNT(*) AS n FROM characters');
  const levels = await q('SELECT COUNT(*) AS n FROM levels');
  const rares = await q('SELECT COUNT(*) AS n FROM rare_kills');
  const installs = await q('SELECT COUNT(*) AS n FROM installs');
  const quar = await q('SELECT COUNT(*) AS n FROM quarantine');
  return json({
    ok: true,
    characters: chars.n ?? 0,
    levels: levels.n ?? 0,
    rareKills: rares.n ?? 0,
    installs: installs.n ?? 0,
    quarantined: quar.n ?? 0,
    updated: now(),
  });
}

/* ------------------------------------------------------------------------
 * QuestBank uploads: what players saw in the game, crowdsourced.
 *
 * Anyone may POST. What is accepted: QuestBank.lua and Cute_Quest.lua (Cute's
 * copy of QuestBank) straight from WoW's SavedVariables, and from the retired
 * ForeverProbe (old trays never update, so these stay accepted for good) its
 * export ("FPROBE2:" + JSON) or its ForeverProbe.lua. Everything else is
 * refused, Cute.lua (the guild's roster) by name. A QuestBank.lua or
 * Cute_Quest.lua is cut to the allow-list before anything is kept (allow.js:
 * the parts that hold no name), so a page or an old tray that sends the whole
 * file stores no more than the uploader sends. The text is stored gzipped in
 * D1 with a short summary; the merge into QuestBank's data happens offline
 * (tools/probe_pull.py, behind PROBE_ADMIN_KEY). Uploads carry no account
 * identity: only what the addon noted. Duplicates (same bytes once cut) are
 * acknowledged, not stored twice.
 *
 * A CuteCombat.lua (the Cute Combat addon) is taken as a kind of its own,
 * cutecombat-diag, for its diagnostics alone: what the last fight let the
 * addon read and its caught errors (allow.js, stripCombatDiag). What it
 * learned, the timelines and what a group shared hold members' names and are
 * cut away before anything is kept; the pull tool never merges this kind
 * into QuestBank's data (tools/probe_pull.py --cutecombat prints it).
 * ---------------------------------------------------------------------- */
const PROBE_MAX_TEXT = 6 * 1024 * 1024;   // bytes of text accepted
const PROBE_MAX_GZ = 900 * 1024;           // bytes stored per row (D1 keeps rows under 1 MB)
const PROBE_KINDS = {
  export: /^FPROBE[12]:/,
  'probe-savedvars': /^\s*ForeverProbeDB\s*=/,
  'questbank-savedvars': /^\s*QuestBankDB\s*=/,
  'cutequest-savedvars': /^\s*CuteQuestDB\s*=/,
  'cutecombat-diag': /^\s*CuteCombatDB\s*=/,
};
const NEVER = /^\s*CuteDB\s*=/;           // Cute.lua: the guild's roster, GUIDs and members' Only-you values
const STRIPPED = new Set(['questbank-savedvars', 'cutequest-savedvars']);

async function gzipText(text) {
  const cs = new CompressionStream('gzip');
  const w = cs.writable.getWriter();
  w.write(new TextEncoder().encode(text));
  w.close();
  return new Uint8Array(await new Response(cs.readable).arrayBuffer());
}

async function gunzipToText(bytes) {
  const ds = new DecompressionStream('gzip');
  const w = ds.writable.getWriter();
  w.write(bytes);
  w.close();
  return await new Response(ds.readable).text();
}

/** A few facts for the listing: character, level, build, versions, how much was noted. */
function probeSummary(kind, text) {
  const out = { kind };
  const grab = (re) => { const m = text.match(re); return m ? m[1] : null; };
  if (kind === 'export') {
    try {
      const data = JSON.parse(text.slice(text.indexOf(':') + 1));
      const snaps = asArray(data.snapshots);
      const last = snaps[snaps.length - 1] || {};
      out.char = last.char || last.name || null;
      out.level = last.level ?? null;
      out.build = last.build || null;
      out.addon = data.meta && data.meta.addon || null;
      out.snapshots = snaps.length;
      out.trainers = asArray(data.trainers).length;
      const disc = data.questbank && data.questbank.disc;
      if (disc) {
        out.questbank = data.questbank.version || null;
        out.quests = Object.keys(disc.q || {}).length;
        out.npcs = Object.keys(disc.npc || {}).length;
      }
    } catch (e) {
      out.parse = 'export JSON did not parse';
    }
  } else if (kind === 'cutecombat-diag') {
    // (the text is the one stripCombatDiag wrote: one field a line)
    out.addon = grab(/\["v"\]\s*=\s*"([^"]+)"/);
    out.fight = /^\t\["diag"\] = \{$/m.test(text);
    out.meter = grab(/^\t\t\["meter"\] = "([^"]+)",$/m);
    out.errors = (text.match(/^\t\t\t\["msg"\] = /gm) || []).length;
  } else {
    // a SavedVariables file: a light read, no Lua parsing here
    out.build = grab(/\["build"\]\s*=\s*"([^"]+)"/);
    out.addon = grab(/\["addon"\]\s*=\s*"([^"]+)"/) || grab(/\["ver"\]\s*=\s*"([^"]+)"/);
    out.quests = discQuests(text);
    if (kind === 'questbank-savedvars' && out.quests == null) out.note = 'no discoveries table in this file';
  }
  return out;
}

// The client writes SavedVariables with no indentation, so a table is found by walking its braces. One native
// regex steps over strings and the "-- [n]" comments the client writes after array items.
/** Where the Lua table whose "{" is at open closes, and the commas directly inside it (the client ends every
 *  entry with one). null when the braces never close: a cut-off file. */
function luaTable(text, open) {
  const token = /"(?:[^"\\]|\\.)*"|--[^\n]*|[{},]/g;
  const commas = [];
  let depth = 0;
  token.lastIndex = open;
  for (let m; (m = token.exec(text)); ) {
    if (m[0] === '{') depth++;
    else if (m[0] === '}') { if (--depth === 0) return { close: m.index, commas }; }
    else if (m[0] === ',' && depth === 1) commas.push(m.index);
  }
  return null;
}

/** How many quests QuestBank noted: the entries of disc["q"] (QuestBankDB.disc in QuestBank.lua, under
 *  ["questbank"] in ForeverProbe.lua). null when the file has none. */
function discQuests(text) {
  const disc = /\["disc"\]\s*=\s*\{/g;
  for (let d; (d = disc.exec(text)); ) {
    const open = d.index + d[0].length - 1;
    const t = luaTable(text, open);
    if (!t) return null;
    // ["q"] directly inside disc: right after its "{" or after one of its own commas. A comment runs to its
    // line end, so a run of dashes has one reading (no backtracking blow-up) and a comment never hides the key.
    const head = /(?:\s|--[^\n]*\n)*\["q"\]\s*=\s*\{/y;
    for (const at of [open, ...t.commas]) {
      head.lastIndex = at + 1;
      if (!head.test(text)) continue;
      const q = luaTable(text, head.lastIndex - 1);
      if (!q) return null;
      const last = q.commas.length ? q.commas[q.commas.length - 1] : head.lastIndex - 1;
      // a last entry written without its comma still counts
      return q.commas.length + (text.slice(last + 1, q.close).replace(/--[^\n]*/g, '').trim() ? 1 : 0);
    }
    disc.lastIndex = t.close;
  }
  return null;
}

async function handleProbeUpload(req, env, ctx) {
  const ip = req.headers.get('cf-connecting-ip') || 'unknown';
  const ipHash = (await sha256Hex('probe:' + ip)).slice(0, 16);
  if (await rateLimited(env, 'probe', ipHash, LIMITS.probe))
    return json({ error: 'too many uploads from here for now; try again in an hour' }, 429);
  const declared = Number(req.headers.get('content-length') || 0);
  if (declared > PROBE_MAX_TEXT + 4096) return json({ error: 'too large (6 MB at most)' }, 413);

  let text = null, filename = null, source = 'paste';
  const ct = req.headers.get('content-type') || '';
  if (ct.startsWith('multipart/form-data')) {
    const form = await req.formData().catch(() => null);
    if (!form) return json({ error: 'bad form' }, 400);
    const f = form.get('file');
    if (f && typeof f !== 'string') { text = await f.text(); filename = String(f.name || '').slice(0, 80); }
    else text = String(form.get('text') || f || '');
    source = String(form.get('source') || 'page').slice(0, 24);
  } else {
    text = await req.text();
    source = String(req.headers.get('x-probe-source') || 'paste').slice(0, 24);
  }
  if (!text || text.length > PROBE_MAX_TEXT) return json({ error: text ? 'too large (6 MB at most)' : 'nothing to upload' }, text ? 413 : 400);
  // the addon's copy box is one line; a pasted SavedVariables file is many. Trim only the ends.
  let trimmed = text.replace(/^\uFEFF/, '').trim();
  if (NEVER.test(trimmed)) return json({ error: 'Cute.lua is never accepted: it holds your guild\'s roster. Send Cute_Quest.lua.' }, 400);
  const kind = Object.keys(PROBE_KINDS).find((k) => PROBE_KINDS[k].test(trimmed));
  if (!kind) return json({ error: 'not a QuestBank.lua file (it is in WTF\\Account\\<account>\\SavedVariables under the game folder)' }, 400);
  if (STRIPPED.has(kind)) {
    const cut = stripSavedVariables(trimmed);
    if (!cut) return json({ error: 'that file is cut short: log out once so the game writes it whole, then send it again' }, 400);
    trimmed = cut.trim();
  }
  if (kind === 'cutecombat-diag') {
    const cut = stripCombatDiag(trimmed);
    if (cut === null) return json({ error: 'that file is cut short: log out once so the game writes it whole, then send it again' }, 400);
    if (!cut) return json({ error: 'that CuteCombat.lua holds no fight and no error yet: nothing to send' }, 400);
    trimmed = cut.trim();
  }

  const hash = await sha256Hex(trimmed);
  const dup = await env.DB.prepare('SELECT id, received FROM probe_uploads WHERE hash = ?').bind(hash).first();
  if (dup) return json({ ok: true, duplicate: true, id: dup.id, message: 'Already received, thanks. Nothing new since then.' });

  const gz = await gzipText(trimmed);
  if (gz.byteLength > PROBE_MAX_GZ) return json({ error: 'too large once compressed (900 KB at most); please tell the Discord' }, 413);
  const summary = probeSummary(kind, trimmed);
  const res = await env.DB.prepare(
    'INSERT INTO probe_uploads (received, ip_hash, source, kind, filename, size, hash, summary, body) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)'
  )
    .bind(now(), ipHash, source, kind, filename, trimmed.length, hash, JSON.stringify(summary), gz.buffer.slice(gz.byteOffset, gz.byteOffset + gz.byteLength))
    .run();
  const id = res.meta && res.meta.last_row_id;

  // a one-line note to ForeverRank's own Discord (a locked channel), when one is configured; the file itself never goes there
  if (env.PROBE_WEBHOOK && /^https:\/\/discord\.com\/api\/webhooks\//.test(env.PROBE_WEBHOOK)) {
    const bits = kind === 'cutecombat-diag'
      ? ['Cute Combat ' + (summary.addon || '?'), summary.meter ? `meter: ${summary.meter}` : null, `${summary.errors} error(s)`].filter(Boolean)
      : [summary.char || 'someone', summary.level != null ? `level ${summary.level}` : null,
        summary.quests != null ? `${summary.quests} quests noted` : null, summary.build ? `build ${summary.build}` : null].filter(Boolean);
    const line = `ForeverRank upload #${id} (${kind}, ${source}): ${bits.join(', ')}`;
    const post = fetch(env.PROBE_WEBHOOK, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ content: line }) }).catch(() => {});
    if (ctx && ctx.waitUntil) ctx.waitUntil(post);
  }
  return json({ ok: true, id, kind, summary,
    message: kind === 'cutecombat-diag' ? 'Received, thank you.' : 'Received, thank you. It goes into the next QuestBank data release.' });
}

async function handleProbeStats(env) {
  const row = await env.DB.prepare('SELECT COUNT(*) AS n, MAX(received) AS last FROM probe_uploads').first();
  const kinds = await env.DB.prepare('SELECT kind, COUNT(*) AS n FROM probe_uploads GROUP BY kind').all();
  return json({ uploads: row?.n ?? 0, last: row?.last ?? null, kinds: Object.fromEntries((kinds.results || []).map((r) => [r.kind, r.n])) },
    200, { 'cache-control': 'public, max-age=120' });
}

/* ---------- page views ----------
 * Each page of the site sends one beacon when it loads (nav.js): its path and the address of the page the reader came
 * from. Kept: a count per day and path, and per day and referring site (host only). Not kept: IP addresses, user agents,
 * cookies or anything else about a reader, so the numbers are page views, not people. Requests that say they are bots,
 * or that don't come from the site, are not counted. Read back only with the admin key (tools/visits.py). */
const HIT_ORIGIN = /^https:\/\/(www\.)?foreverrank\.com$/;
const HIT_PATH = /^\/[a-z0-9\-\/]{0,90}$/;
const HIT_BOT = /bot|crawl|spider|slurp|headless|lighthouse|preview|python|curl|wget|httpclient/i;
const HIT_TABLES = [
  'CREATE TABLE IF NOT EXISTS page_views (day TEXT NOT NULL, path TEXT NOT NULL, n INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (day, path))',
  'CREATE TABLE IF NOT EXISTS page_refs (day TEXT NOT NULL, host TEXT NOT NULL, n INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (day, host))',
];

/** A page path as the count keeps it: no query or hash, "/x/index.html" as "/x/", lower case; null when it isn't one. */
export function hitPath(p) {
  let path = String(p || '').split(/[?#]/)[0].toLowerCase().replace(/\/index\.html$/, '/');
  if (path && !path.endsWith('/')) path += '/';
  return HIT_PATH.test(path) ? path.replace(/\/{2,}/g, '/') : null;
}

/** The referring site's host, without "www."; null for the site itself, a missing referrer or a malformed one. */
export function hitRef(r) {
  try {
    const host = new URL(String(r || '')).hostname.toLowerCase().replace(/^www\./, '');
    if (!host || host === 'foreverrank.com' || !/^[a-z0-9.\-]{1,80}$/.test(host)) return null;
    return host;
  } catch { return null; }
}

async function handleHit(req, env) {
  const origin = req.headers.get('origin') || '';
  let from = origin;
  if (!from) { try { from = new URL(req.headers.get('referer') || '').origin; } catch { from = ''; } }
  const quiet = new Response(null, { status: 204 });
  if (!HIT_ORIGIN.test(from) || HIT_BOT.test(req.headers.get('user-agent') || '')) return quiet;
  let body;
  try { body = JSON.parse((await req.text()).slice(0, 1000)); } catch { return quiet; }
  const path = hitPath(body && body.p);
  if (!path) return quiet;
  const host = hitRef(body && body.r);
  const day = new Date().toISOString().slice(0, 10);
  const write = () => env.DB.batch([
    env.DB.prepare('INSERT INTO page_views (day, path, n) VALUES (?, ?, 1) ON CONFLICT(day, path) DO UPDATE SET n = n + 1').bind(day, path),
    ...(host ? [env.DB.prepare('INSERT INTO page_refs (day, host, n) VALUES (?, ?, 1) ON CONFLICT(day, host) DO UPDATE SET n = n + 1').bind(day, host)] : []),
  ]);
  try {
    await write();
  } catch (err) {
    // the first view after a deploy makes the two tables (they are in schema.sql too)
    if (!/no such table/i.test(String(err && err.message))) throw err;
    await env.DB.batch(HIT_TABLES.map((sql) => env.DB.prepare(sql)));
    await write();
  }
  return quiet;
}

/** Page views for the last N days (1-365): per day, per page and per referring site. Only with the admin key. */
async function handleHits(req, url, env) {
  const key = req.headers.get('x-admin-key') || '';
  if (!env.PROBE_ADMIN_KEY || !key || (await sha256Hex(key)) !== (await sha256Hex(env.PROBE_ADMIN_KEY)))
    return json({ error: 'unauthorised' }, 401);
  const days = Math.min(365, Math.max(1, Number(url.searchParams.get('days') || 30)));
  const since = new Date(Date.now() - (days - 1) * 86400000).toISOString().slice(0, 10);
  const q = async (sql) => {
    try { return (await env.DB.prepare(sql).bind(since).all()).results || []; }
    catch (err) { if (/no such table/i.test(String(err && err.message))) return []; throw err; }
  };
  const perDay = await q('SELECT day, SUM(n) AS n FROM page_views WHERE day >= ? GROUP BY day ORDER BY day');
  const perPage = await q('SELECT path, SUM(n) AS n FROM page_views WHERE day >= ? GROUP BY path ORDER BY n DESC LIMIT 60');
  const perRef = await q('SELECT host, SUM(n) AS n FROM page_refs WHERE day >= ? GROUP BY host ORDER BY n DESC LIMIT 40');
  return json({ since, days, total: perDay.reduce((a, r) => a + r.n, 0), perDay, perPage, perRef });
}

/* ---------- the finds, back to players ----------
 * What players' files agree on (two files or more: a book's place, an object opened with the key Lock.csv names, an
 * object looted and what kind its items are, a rare and its level), as tools/probe_pull.py merges it offline and
 * publishes with the admin key (python3 tools/probe_pull.py --publish-finds). The QuestBank Uploader fetches it once a
 * day into the QuestBank_Finds addon. The shape is checked here as the uploader checks it again: numbers, the four
 * kinds, short titles; nothing else is stored or served. */
const FINDS_MAX = 2 * 1024 * 1024;
const FINDS_ROWS = 5000;
const FINDS_TABLE = 'CREATE TABLE IF NOT EXISTS finds_data (id INTEGER PRIMARY KEY CHECK (id = 1), body TEXT NOT NULL, updated INTEGER NOT NULL)';

const whole = (v, lo, hi) => Number.isInteger(v) && v >= lo && v <= hi;
const utf8 = new TextEncoder();
/** null when the set is the shape the uploader writes from, else why not. */
export function findsProblem(data) {
  if (!data || typeof data !== 'object' || Array.isArray(data)) return 'not an object';
  for (const k of Object.keys(data)) if (!['v', 'at', 'rows'].includes(k)) return 'a field outside the shape: ' + k;
  if (data.v !== 1) return 'not version 1';
  if (!whole(data.at, 20260101, 20991231)) return 'no date';
  if (!Array.isArray(data.rows) || data.rows.length > FINDS_ROWS) return 'no rows, or too many';
  for (const r of data.rows) {
    if (!Array.isArray(r) || r.length !== 6) return 'a row of another shape';
    const [map, kind, id, spots, votes, extra] = r;
    if (!whole(map, 1, 99999) || !whole(id, 0, 99999999) || !whole(votes, 0, 9999)) return 'a number out of range';
    if (!['b', 'k', 'h', 'r'].includes(kind)) return 'a kind outside the shape';
    if (typeof spots !== 'string' || !/^\d{1,4},\d{1,4}(;\d{1,4},\d{1,4}){0,3}$/.test(spots)) return 'a spot list that isn\'t one';
    if (kind === 'b' && !(typeof extra === 'string' && extra.trim() && utf8.encode(extra).length <= 60 && !/[|;=\u0000-\u001f\u007f]/.test(extra))) return 'a title outside the shape';
    if (kind === 'h' && !(typeof extra === 'string' && /^\d{1,2}\.\d{1,3}$/.test(extra))) return 'a kind of items outside the shape';
    if (kind === 'k' && !whole(extra, 0, 99999999)) return 'a key outside the shape';
    if (kind === 'r' && !whole(extra, 0, 100)) return 'a level outside the shape';
  }
  return null;
}

async function handleFindsGet(env) {
  let row = null;
  try { row = await env.DB.prepare('SELECT body, updated FROM finds_data WHERE id = 1').first(); }
  catch (err) { if (!/no such table/i.test(String(err && err.message))) throw err; }
  // none published yet: an empty set dated today, so the uploader writes it and asks again tomorrow
  const today = Number(new Date().toISOString().slice(0, 10).replace(/-/g, ''));
  const body = row ? row.body : JSON.stringify({ v: 1, at: today, rows: [] });
  return new Response(body, { headers: { 'content-type': 'application/json; charset=utf-8', 'access-control-allow-origin': '*',
    'cache-control': 'public, max-age=3600' } });
}

async function handleFindsPost(req, env) {
  const key = req.headers.get('x-admin-key') || '';
  if (!env.PROBE_ADMIN_KEY || !key || (await sha256Hex(key)) !== (await sha256Hex(env.PROBE_ADMIN_KEY)))
    return json({ error: 'unauthorised' }, 401);
  const text = await req.text();
  if (text.length > FINDS_MAX) return json({ error: 'too large' }, 413);
  let data;
  try { data = JSON.parse(text); } catch { return json({ error: 'not JSON' }, 400); }
  const why = findsProblem(data);
  if (why) return json({ error: why }, 400);
  const body = JSON.stringify({ v: 1, at: data.at, rows: data.rows });
  await env.DB.prepare(FINDS_TABLE).run();
  await env.DB.prepare('INSERT INTO finds_data (id, body, updated) VALUES (1, ?, ?) ON CONFLICT(id) DO UPDATE SET body = excluded.body, updated = excluded.updated')
    .bind(body, now()).run();
  return json({ ok: true, rows: data.rows.length, at: data.at });
}

/** The merge tool's read: rows after an id, bodies as base64 gzip, and where each came from as the rate limit's hash of
 * the address (ip_hash, never the address): probe_pull.py counts two files sent from one address as one witness of a
 * find, however many tokens they carry. Only with the admin key. */
async function handleProbePull(req, url, env) {
  const key = req.headers.get('x-admin-key') || '';
  if (!env.PROBE_ADMIN_KEY || !key || (await sha256Hex(key)) !== (await sha256Hex(env.PROBE_ADMIN_KEY)))
    return json({ error: 'unauthorised' }, 401);
  const after = Math.max(0, Number(url.searchParams.get('after') || 0));
  const limit = Math.min(20, Math.max(1, Number(url.searchParams.get('limit') || 10)));
  const withBody = url.searchParams.get('body') !== '0';
  const rows = await env.DB.prepare(
    `SELECT id, received, ip_hash, source, kind, filename, size, hash, summary${withBody ? ', body' : ''} FROM probe_uploads WHERE id > ? ORDER BY id LIMIT ?`
  ).bind(after, limit).all();
  const out = [];
  for (const r of rows.results || []) {
    const item = { id: r.id, received: r.received, ip_hash: r.ip_hash || null, source: r.source, kind: r.kind, filename: r.filename, size: r.size, hash: r.hash,
      summary: (() => { try { return JSON.parse(r.summary); } catch { return null; } })() };
    if (withBody && r.body) {
      const bytes = new Uint8Array(r.body);
      let bin = '';
      for (let i = 0; i < bytes.length; i += 0x8000) bin += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
      item.body_gzip_base64 = btoa(bin);
    }
    out.push(item);
  }
  return json({ rows: out, next: out.length ? out[out.length - 1].id : after });
}

export default {
  async fetch(req, env, ctx) {
    const url = new URL(req.url);

    if (req.method === 'OPTIONS') {
      return new Response(null, {
        headers: {
          'access-control-allow-origin': '*',
          'access-control-allow-methods': 'GET, POST, OPTIONS',
          'access-control-allow-headers': 'authorization, content-type, x-levelpace-token, x-probe-source, x-admin-key',
        },
      });
    }

    try {
      if (url.pathname === '/api/enrol' && req.method === 'POST')
        return await handleEnrol(req, env);
      if (url.pathname === '/api/submit' && req.method === 'POST')
        return await handleSubmit(req, env);
      if (url.pathname === '/api/hello' && req.method === 'POST')
        return await handleHello(req, env);
      if (url.pathname === '/api/clients') return await handleClients(env);
      if (url.pathname === '/api/leaderboard') return await handleLeaderboard(url, env);
      if (url.pathname === '/api/rares') return await handleRareLog(url, env);
      if (url.pathname === '/api/baseline') return await handleBaseline(env);
      if (url.pathname === '/api/stats') return await handleStats(env);
      if (url.pathname === '/api/probe' && req.method === 'POST') return await handleProbeUpload(req, env, ctx);
      if (url.pathname === '/api/probe/stats') return await handleProbeStats(env);
      if (url.pathname === '/api/probe/pull') return await handleProbePull(req, url, env);
      if (url.pathname === '/api/finds.json' && req.method === 'GET') return await handleFindsGet(env);
      if (url.pathname === '/api/finds' && req.method === 'POST') return await handleFindsPost(req, env);
      if (url.pathname === '/api/hit' && req.method === 'POST') return await handleHit(req, env);
      if (url.pathname === '/api/hits') return await handleHits(req, url, env);
      if (url.pathname === '/' || url.pathname === '/api')
        return json({
          service: 'foreverrank',
          routes: ['/api/stats', '/api/leaderboard', '/api/baseline', '/api/rares', '/api/enrol', '/api/submit', '/api/hello', '/api/clients', '/api/probe', '/api/probe/stats', '/api/finds.json', '/api/hit'],
          board: 'https://foreverrank.com',
        });
      return json({ error: 'not found' }, 404);
    } catch (err) {
      return json({ error: 'server error', detail: String(err && err.message) }, 500);
    }
  },
};
