# The ForeverRank Worker

`src/index.js` is the Cloudflare Worker behind foreverrank.com's API (`wrangler.jsonc`: the `foreverrank` Worker and its
D1 database). Only the owner deploys it; nothing in the repository's tools does.

## Test before deploying

    node worker/test.mjs

Node 18 or later, no network and no wrangler: D1 is a stand-in. It checks the allow-list (`src/allow.js`), that a
`Cute_Quest.lua` is taken and stored cut to it, that a `Cute.lua` is refused, that of a `CuteCombat.lua` only the fight
diagnostics are stored, and the finds endpoints.
`python3 tools/probe_pull.py --selftest` checks that `src/allow.js`, the uploader and `probe_pull.py` keep the same list.

## Deploying Cute Combat's diagnostics (kind `cutecombat-diag`)

The uploader from this round also sends, of each `CuteCombat.lua`, `CuteCombatDB.diag` and `.errors` and nothing else
(no mobs, timelines, shared timelines or settings; an error's message with every name-shaped word as `(?)`). The Worker
live before it answers that file with 400 "not a QuestBank.lua file", and every uploader pass would then log a failed
send, so the Worker goes first:

1. `node worker/test.mjs`, then `cd worker && npx wrangler deploy`. No new table, no new secret: the rows go into
   `probe_uploads` under their own kind, with the same size limit, duplicate check and rate limit.
2. Rebuild the uploaders: `python3 tools/build_uploader.py --test`, then `python3 tools/build_uploader.py` and
   `python3 tools/build_uploader.py --cute` (and whatever packs them into the downloads, as in the finds round below).
3. A PC sends them once the new uploader is installed there (the download's Install.bat again); its Status window then
   shows a `CuteCombat.lua` line.
4. Reading them: `python3 tools/probe_pull.py` pulls as usual and keeps each under `research/probe/` (never merged
   into `disc.json`); `python3 tools/probe_pull.py --cutecombat` prints the newest as the lines `/ccombat diag` says
   in game, plus the saved errors (`--cutecombat 5` for the newest five).

## Deploying the finds round (QuestBank 6.2, Cute's uploader)

The QuestBank page on this round asks for `Cute_Quest.lua` (the upload box cuts it to the allow-list), which only this
Worker takes: the one live before it answers every `Cute_Quest.lua` with 400 "not a QuestBank.lua file". Pages publishes
main on push, and this Worker goes live only by the owner's deploy, so the release goes in this order:

1. Deploy the Worker (the deploy, below) and check `/api/finds.json` answers.
2. Rebuild the uploaders from `uploader/` as it is now: `python3 tools/build_uploader.py` (QuestBank-Uploader.zip,
   which reads `Cute_Quest.lua` too) and `python3 tools/build_uploader.py --cute` (Cute-Uploader.zip, Cute's second
   download; `python3 tools/cute/build.py` packs it with Cute.zip, and with `--online` stops while the live Worker has
   no finds round).
3. `python3 -I tools/questbank/build_page.py --online`: it stops while the zip does not read `Cute_Quest.lua` or the
   live Worker has no finds round.
4. Only then push main.

The deploy:

1. `cd worker && npx wrangler deploy` (the code: the `cutequest-savedvars` kind, Cute.lua refused, every QuestBank.lua and
   Cute_Quest.lua cut to the allow-list before it is stored, `GET /api/finds.json`, `POST /api/finds`, and the pull's
   `ip_hash`: `probe_pull.py` counts two files sent from one address as one witness of a find, and an upload pulled
   from a Worker that does not say where it came from counts as one with every other such upload).
2. The `finds_data` table is created on the first publish; to make it by hand:
   `npx wrangler d1 execute levelpace-forever --remote --command "CREATE TABLE IF NOT EXISTS finds_data (id INTEGER PRIMARY KEY CHECK (id = 1), body TEXT NOT NULL, updated INTEGER NOT NULL)"`.
3. `python3 tools/probe_pull.py` as usual (it pulls, merges and writes `research/questbank/finds.json`), then
   `python3 tools/probe_pull.py --publish-finds` sends that file to `POST /api/finds` with the admin key
   (`worker/.probe-admin-key` or `PROBE_ADMIN_KEY`). Until the first publish, `/api/finds.json` answers an empty set
   dated today, which the uploader writes and asks again for the next day.
4. Check: `curl https://foreverrank.andustemme.workers.dev/api/finds.json` shows `{"v":1,"at":...,"rows":[...]}`.

Rows stored before the allow-list keep the parts it drops (characters by name, travel, runs): `probe_pull.py` cuts them
as it reads them. They are kept until after launch; then, owner-run, `disc.flown` is backfilled from their `travel`,
their `runs` exported for the run-times round, and only then are the dropped parts purged from D1.
