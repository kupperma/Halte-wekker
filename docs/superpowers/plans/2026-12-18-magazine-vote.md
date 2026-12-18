# Magazine Vote Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A Cloudflare Worker of its own (`poll/`) where phones vote for the best magazine (1..N) in each category, a
projector shows the standings and an overall winner live, and a host page runs the contest.

**Architecture:** One Durable Object (`Contest`, SQLite-backed, key-value API) holds settings and ballots; its logic
lives in `ContestCore` (plain JS, testable in Node with fakes, like `relay/`). Pure rules (settings, ballots, tallies,
ranking, CSV) live in `model.js`. A thin Worker router (`app.js`) serves three pages and a QR SVG and forwards `/api/*`
to the object. The screen and host pages get pushed state over a hibernating WebSocket.

**Tech Stack:** Cloudflare Workers + Durable Objects (no npm dependencies, no build step), vanilla HTML/CSS/JS pages
as template strings, vendored `qrcode-generator` 2.0.4 (MIT). Tests: `node poll/test-poll.mjs` (Node 22, fakes) and
`node poll/test-e2e.mjs <url> <hostKey>` (Playwright against `wrangler dev` or a deployed Worker).

**Spec:** `docs/superpowers/specs/2026-12-17-magazine-vote-design.md`

## Global Constraints

- Nothing in `relay/`, `ios/`, `android/`, `index.html` changes. `poll/` has no `package.json` (Workers Builds then
  deploys it as-is).
- Worker name `haltewekker-poll`; Durable Object binding `CONTEST`, class `Contest`, migration tag `v1`,
  `new_sqlite_classes: ["Contest"]`; `compatibility_date` `"2025-01-01"`; one instance via `idFromName("contest")`.
- Host password: Worker secret `HOST_KEY`. Unset → host routes answer 503 `{"error":"not_configured"}`.
- Defaults: title `Best magazine`; categories `Category 1`, `Category 2`, `Category 3`; 37 magazines; no names;
  askOwn on; voting open; results shown.
- Limits: title 1–80 chars; 1–5 categories of 1–40 chars; 2–200 magazines; names ≤ 60 chars (lines past N dropped);
  vote body ≤ 2048 bytes; settings body ≤ 16384 bytes; ≤ 600 new voter codes per hour per network address (address
  hashed in memory, never stored); ≤ 5000 ballots; voter code `/^[A-Za-z0-9_-]{22}$/`.
- Broadcast at most once per 1000 ms. Ballots deleted 60 days (5,184,000,000 ms) after the last accepted vote.
- Public results: top 5 rows per column with votes > 0. Ranking: votes desc, then number asc; rank = 1 + number of
  magazines with strictly more votes; tied ranks show `=` before the rank (`=2`). Overall = sum of a magazine's votes
  over all categories; the Overall column comes first.
- Stored per ballot: `{picks, at}` only. The voter's own number is checked and never stored. CSV holds totals only.
- Pages load nothing from other origins; every value from the server or the host is set with `textContent` (never
  `innerHTML` with data). English copy. Tokens from `design/tokens.json`, light and dark via `prefers-color-scheme`.
- Copy (exact): `Which magazine is yours?`, `I didn't make one`, `Next: <category>`, `Check my votes`,
  `Send my votes`, `Your votes are in`, `Change my votes`, `Voting is closed`, `1 person voted` / `<n> people voted`,
  `Anonymous: this phone keeps a random code, not your name.`, `yours`, `Scan to vote`, `Overall`,
  `Results hidden until the reveal`, `Save changes`, `Close voting` / `Open voting`, `Hide results on screens` /
  `Show results on screens`, `Download results (CSV)`, `Clear all votes`, `Type CLEAR to delete every vote`.

## Review Focus

1. **Names with HTML or quotes** (`<img src=x onerror=alert(1)>`, `"Mag" & Co`): shown literally on every page and
   escaped in the CSV; nothing executes. → Task 1 (CSV), Tasks 5–7 (e2e).
2. **Double-tap on Send / two sends at once from one phone**: one ballot, tallies counted once. → Task 2.
3. **Host changes settings after votes are in** (fewer magazines, a category removed or added): counts ignore picks
   out of range, nothing crashes, a phone's saved ballot still opens. → Tasks 1, 2, 5.
4. **The screen's connection drops** (laptop sleep, Wi-Fi blip, Worker redeploy): it reconnects and shows the current
   state without a reload. → Task 6.
5. **Phone without working `localStorage`** (private mode, storage blocked): voting still works for that visit. →
   Task 5.

---

## File structure

| File | Responsibility |
|---|---|
| `poll/model.js` | Pure rules: defaults, limits, `cleanSettings`, `checkBallot`, `Tally`, `rankRows`, `columns`, `toCSV` |
| `poll/contest.js` | `ContestCore`: storage, HTTP API, host auth, flood guard, cleanup alarm, WebSockets, broadcast |
| `poll/qr.js` + `poll/qrcode.mjs` | `qrSvg(text)`; vendored library |
| `poll/app.js` | Worker router: pages, `/qr.svg`, forwarding `/api/*`, security headers |
| `poll/worker.js` | `Contest extends DurableObject` wrapping `ContestCore`; default export `{ fetch: handle }` |
| `poll/wrangler.jsonc`, `poll/.gitignore` | Worker config; ignore `.wrangler/`, `.dev.vars` |
| `poll/pages/base.js` | Shared CSS (tokens), `page()` shell, client helpers (`api`, `store`, `live`) |
| `poll/pages/vote.js`, `screen.js`, `host.js` | One page each: `VOTE_PAGE`, `SCREEN_PAGE`, `HOST_PAGE` strings |
| `poll/test-poll.mjs` | Node tests with fakes (model, core, router) |
| `poll/test-e2e.mjs` | Playwright tests against a running Worker |
| `poll/README.md` | Setup, local run, tests, custom domain fallback |

**Running locally (used by Tasks 4–8):** from `poll/`:
`npx -y wrangler@4 dev --port 8787 --ip 127.0.0.1 --var HOST_KEY:test-key --persist-to /tmp/poll-dev`
(run in the background; ready when `curl -s --noproxy '*' http://127.0.0.1:8787/api/state` answers). E2E:
`node poll/test-e2e.mjs http://127.0.0.1:8787 test-key`. Load Playwright with
`createRequire(import.meta.url)("playwright")` (it resolves through `NODE_PATH`).

---

### Task 1: Pure rules (`model.js`)

**Files:**
- Create: `poll/model.js`, `poll/test-poll.mjs` (model section)

**Interfaces:**
- Produces:
  - `DEFAULTS = {title, categories, magazines, names: [], askOwn: true}` and `LIMITS` (values from Global Constraints).
  - `cleanSettings(input) -> {settings: {title, categories, magazines, names, askOwn}} | {error: "bad_settings", field}`
    — trims strings; `names` padded/cut to `magazines` entries of strings (`""` = no name); `field` is the key at fault.
  - `checkBallot(body, settings) -> {picks: number[]} | {error}` — errors `bad_voter`, `bad_own`, `bad_pick`,
    `own_pick`, `bad_request`. With `askOwn` off, `own` is ignored.
  - `class Tally { add(picks); remove(picks); clear(); count(catIndex, number) -> number }` (a `Map` per category
    index; never bounded by N).
  - `rankRows(entries: {number, votes}[], names: string[]) -> {rank, tie, number, name, votes}[]`.
  - `columns(tally, settings, {top}) -> {key, title, rows}[]` — `top: 5` gives the public view (rows with votes > 0, at
    most 5); `top: Infinity` gives every magazine 1..N. First column `{key: "overall", title: "Overall"}`, then
    `{key: "c0".., title: category}`.
  - `toCSV(cols) -> string` — header `category,rank,number,name,votes`, category columns in order then Overall; rank
    written `=2` when tied; fields with `,` `"` or newline quoted with `""` doubling; a name starting with `=`, `+`,
    `-` or `@` gets a leading `'`; lines end `\r\n`.

- [ ] **Step 1: Write the failing tests** in `poll/test-poll.mjs` (plain `node:assert/strict`, a small `test(name, fn)`
  runner that prints `ok`/`FAIL` and sets `process.exitCode = 1` on failure):
  - `cleanSettings(DEFAULTS)` round-trips; `cleanSettings({...DEFAULTS, magazines: 1})` → `{error, field: "magazines"}`;
    6 categories → field `categories`; a 41-char category → `categories`; 81-char title → `title`; `names` of 38
    lines with `magazines: 37` → 37 names; `names` shorter → padded with `""`.
  - `checkBallot({voter: "a".repeat(22), own: 4, picks: [1, 2, 3]}, DEFAULTS)` → `{picks: [1, 2, 3]}`;
    voter of 21 chars → `bad_voter`; picks `[1, 2]` → `bad_pick`; pick `38` or `0` or `1.5` → `bad_pick`;
    own `4` with pick `4` → `own_pick`; same with `askOwn: false` → accepted; own `38` → `bad_own`.
  - Ranking: votes `{12:9, 4:5, 30:5, 7:1}` → ranks `1, =2, =2, 4`, order `12, 4, 30, 7`.
  - Overall: picks `[12,12,23]` and `[12,7,23]` → Overall row 1 is `#12` with 3 votes; `#23` 2; `#7` 1.
  - Out of range: settings with `magazines: 10` and a tallied pick `12` → no row for 12 in any column; settings with 2
    categories and ballots of 3 picks → 3rd pick ignored, Overall counts only 2 categories.
  - Public view: 7 magazines with votes → 5 rows; a column with no votes → `rows: []`. Full view: N rows, zeros included.
  - CSV: name `=SUM(A1)` → `'=SUM(A1)`; name `"Mag", & Co` → `"""Mag"", & Co"`; Overall rows after category rows.

- [ ] **Step 2: Run** `node poll/test-poll.mjs` — Expected: FAIL (`Cannot find module './model.js'`).
- [ ] **Step 3: Implement `poll/model.js`** with the interfaces above.
- [ ] **Step 4: Run** `node poll/test-poll.mjs` — Expected: every line `ok`, exit code 0.
- [ ] **Step 5: Commit** `git add poll/model.js poll/test-poll.mjs && git commit -m "Magazine vote: the rules (settings, ballots, ranking, CSV)"`

### Task 2: The contest object's HTTP API (`contest.js`)

**Files:**
- Create: `poll/contest.js`
- Modify: `poll/test-poll.mjs` (fakes + core section)

**Interfaces:**
- Consumes: everything from Task 1.
- Produces: `class ContestCore { constructor(ctx, env, opts = {}); fetch(request) -> Promise<Response>; alarm() }`
  with `opts = {now: () => number, setTimer: (fn, ms) => any}` (defaults `Date.now`, `setTimeout`).
  - Storage keys: `settings` → `{...cleanSettings result, open, showResults}`; `b:<voter>` → `{picks, at}`.
  - Load once inside `ctx.blockConcurrencyWhile`: settings (or defaults) and every `b:` ballot into a `Tally`.
  - `publicState()` → `{type: "state", title, categories, magazines, names, askOwn, open, showResults, voters,
    results: showResults ? {columns: columns(..., {top: 5})} : null}`.
  - `hostState()` → same with `host: true` and `results: {columns: columns(..., {top: Infinity})}` always.
  - `changed()` — called after every change; Task 3 makes it broadcast. Here it is a no-op hook.
  - Routes (all JSON, `Cache-Control: no-store`):
    - `GET /api/state` → `publicState()`.
    - `GET /api/ballot?voter=<code>` → `{picks}` or `{picks: null}`.
    - `POST /api/vote` `{voter, own, picks}` → `{ok: true, voters}`; 400 `{error}` from `checkBallot`; 409
      `closed`; 409 `full` (5000 ballots and this voter is new); 413 `too_big`; 429 `slow_down` (601st new voter
      code in an hour from one `CF-Connecting-IP`, missing header counts as `"local"`). A re-send replaces the
      ballot: remove the old picks from the tally, add the new ones, **synchronously before any `await`**, then
      `storage.put`, then `storage.setAlarm(now + 5_184_000_000)`.
    - `/api/host/*` needs `Authorization: Bearer <HOST_KEY>` (compare SHA-256 digests): 503 `not_configured`,
      401 `unauthorized`.
      `GET /api/host/state` → `hostState()`; `POST /api/host/settings` → `{ok: true, state: hostState()}` or 400
      `{error: "bad_settings", field}`; `POST /api/host/voting {open}`; `POST /api/host/results {show}`;
      `GET /api/host/export.csv` → `text/csv; charset=utf-8`, `Content-Disposition: attachment;
      filename="magazine-vote-results.csv"`, body `toCSV(columns(..., {top: Infinity}))`;
      `POST /api/host/clear {confirm: "CLEAR"}` → deletes every `b:` key, clears the tally, deletes the alarm.
  - `alarm()` → same clean-up as clear.

- [ ] **Step 1: Write the failing tests.** Fakes: `FakeStorage` (copy from `relay/test-live.mjs`, plus `setAlarm`,
  `getAlarm`, `deleteAlarm`), `FakeCtx {storage, blockConcurrencyWhile(fn) {return fn()}}`, a clock you move.
  Tests (each builds a fresh core with `env.HOST_KEY = "k"`):
  - Fresh state equals defaults, `voters: 0`, `results.columns` has 4 columns with `rows: []`.
  - Vote, then `GET /api/ballot` returns the picks; `voters: 1`.
  - Re-send with other picks: `voters` stays 1, old picks no longer counted.
  - **Two sends at once** (`Promise.all` of two votes from one voter) → `voters: 1`, each column's total votes = 1.
  - Closed → 409 `closed`; reopened → accepted.
  - Hidden results: `GET /api/state` has `results: null` and the body text contains no magazine count; host state
    still has full columns.
  - Host: no key → 401; `env.HOST_KEY` unset → 503; settings with 6 categories → 400 field `categories`.
  - **Settings changed after votes**: lower `magazines` to 10 with a ballot on 12 → state renders, 12 absent; the
    voter's `GET /api/ballot` still returns `[12, ...]`.
  - Flood: 600 new voter codes from `CF-Connecting-IP: 1.2.3.4` accepted, the 601st → 429; a re-send from a known
    code is still accepted; another address is accepted; after the clock moves 1 hour the address is accepted again.
  - 5000 ballots → the next new voter → 409 `full`.
  - Body of 2049 bytes → 413.
  - CSV: header line and `Content-Disposition`.
  - Clear needs `confirm: "CLEAR"`; after it `voters: 0` and storage has no `b:` keys.
  - Alarm is set to `now + 5_184_000_000` after a vote; `alarm()` empties the ballots, settings stay.
  - A core rebuilt on the same storage reloads the same tallies.
- [ ] **Step 2: Run** `node poll/test-poll.mjs` — Expected: FAIL (`Cannot find module './contest.js'`).
- [ ] **Step 3: Implement `poll/contest.js`.** Flood guard: in-memory `Map(hash → {n, since})`, `hash` = hex
  SHA-256 of a per-instance random salt + address; reset an entry when `now - since >= 3_600_000`.
- [ ] **Step 4: Run** `node poll/test-poll.mjs` — Expected: all `ok`.
- [ ] **Step 5: Commit** `git add poll/contest.js poll/test-poll.mjs && git commit -m "Magazine vote: the contest object's API"`

### Task 3: Live updates over a hibernating WebSocket

**Files:**
- Modify: `poll/contest.js`, `poll/test-poll.mjs`

**Interfaces:**
- Consumes: `ContestCore`, `publicState()`, `hostState()`, `changed()` from Task 2.
- Produces: `GET /api/live` with `Upgrade: websocket` → 101 response; `webSocketMessage(ws, msg)`,
  `webSocketClose(ws)`. New `opts`: `socketPair: () => [client, server]` (default from `new WebSocketPair()`),
  `upgradeResponse: (client) => Response` (default `new Response(null, {status: 101, webSocket: client})`).
  - On connect: `ctx.acceptWebSocket(server)`, `server.serializeAttachment({host: false})`, send
    `JSON.stringify(publicState())`.
  - Message `{"type":"host","key":"..."}` with the right key → attachment `{host: true}`, send `hostState()`; wrong
    or missing `HOST_KEY` → `ws.close(4001, "unauthorized")`. Any other message is ignored.
  - `changed()`: if ≥ 1000 ms since the last broadcast, send now; else one timer for the rest of the gap (no second
    timer while one is pending). A broadcast sends `publicState()` to non-host sockets and `hostState()` to host
    sockets from `ctx.getWebSockets()`; a `send` that throws is skipped.

- [ ] **Step 1: Write the failing tests.** Extend `FakeCtx` with `acceptWebSocket(ws)`/`getWebSockets()`; a
  `FakeSocket {sent: [], send, close, serializeAttachment, deserializeAttachment}`; `setTimer` that records
  `(fn, ms)` so the test can run it. Tests:
  - Connect → the socket received one public state.
  - Host handshake with `"k"` → receives a state with `host: true`; wrong key → closed with 4001.
  - Vote → public socket gets a state with `voters: 1`; host socket gets full columns; with results hidden the public
    message has `results: null`.
  - Three votes within 1000 ms → one immediate broadcast, one timer of the remaining gap, and after running it one
    more broadcast carrying `voters: 3`; no second timer is scheduled while the first is pending.
  - A socket whose `send` throws does not stop others from receiving.
- [ ] **Step 2: Run** — Expected: FAIL on the new tests.
- [ ] **Step 3: Implement** in `poll/contest.js`.
- [ ] **Step 4: Run** — Expected: all `ok`.
- [ ] **Step 5: Commit** `git commit -am "Magazine vote: live state pushed to screens and the host page"`

### Task 4: Worker shell, router, QR code, config

**Files:**
- Create: `poll/app.js`, `poll/worker.js`, `poll/wrangler.jsonc`, `poll/.gitignore`, `poll/qr.js`,
  `poll/qrcode.mjs` (copy of `qrcode-generator@2.0.4/dist/qrcode.mjs`, header kept; add one line above it:
  `// Vendored from qrcode-generator 2.0.4 (MIT, Kazuhiko Arase), unchanged.`), `poll/pages/base.js`,
  `poll/pages/vote.js`, `poll/pages/screen.js`, `poll/pages/host.js` (each exports its constant built with
  `page()` and an empty `<main>`; Tasks 5–7 fill them), `poll/test-e2e.mjs` (routes section)
- Modify: `poll/test-poll.mjs` (router section)

**Interfaces:**
- Produces:
  - `qrSvg(text) -> string` — type number 0 (auto), level `M`, `createSvgTag({cellSize: 8, margin: 4, scalable: true})`,
    dark modules `#000`, white background.
  - `handle(request, env) -> Promise<Response>`: `GET /` → `VOTE_PAGE`, `/screen` → `SCREEN_PAGE`, `/host` →
    `HOST_PAGE` (`text/html; charset=utf-8`, `Cache-Control: no-cache`); `GET /qr.svg` → `qrSvg(origin + "/")`
    (`image/svg+xml`); `/api/*` → `env.CONTEST.get(env.CONTEST.idFromName("contest")).fetch(request)`; anything
    else 404. Every response gets `X-Content-Type-Options: nosniff`, `Referrer-Policy: no-referrer`; pages also
    `Content-Security-Policy: default-src 'self'; script-src 'unsafe-inline'; style-src 'unsafe-inline';
    img-src 'self' data:; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'`.
  - `pages/base.js` exports:
    - `page({title, body, script, css = ""}) -> string` — `<!doctype html><html lang="en">`, viewport meta,
      `<meta name="color-scheme" content="light dark">`, `theme-color` light `#F1F3F5` / dark `#111417`, shared
      CSS, `body`, then `<script>` with `CLIENT` + `script`.
    - `CSS`: custom properties from `design/tokens.json` (`--page`, `--surface`, `--surface2`, `--surface3`,
      `--divider`, `--text`, `--secondary`, `--accent`, `--accent-text`, `--accent-soft`, `--accent-soft-text`,
      `--danger`, `--danger-soft`, `--on-accent`) for light and `@media (prefers-color-scheme: dark)`; system font
      stack (`-apple-system, BlinkMacSystemFont, "SF Pro Text", Roboto, "Segoe UI", sans-serif`); type classes
      `.t-large` 28/34 bold, `.t-title` 22/28 bold, `.t-headline` 17/22 bold, `.t-body` 17/22, `.t-sub` 15/20,
      `.t-foot` 13/18; spacing on 4/8 with 16 px edge; `.card` radius 24 padding 16 on `--surface`; `.cta` height
      56, radius 16, `--accent` fill, `--on-accent` text, full width; buttons ≥ 44 px; focus ring 2 px
      `--accent-text`.
    - `CLIENT` (a string of browser JS) defining `api(path, {method, body, key})` (JSON, 10 s timeout, throws
      `{status, error}`), `store` (`get/set/remove` over `localStorage`, falling back to an in-memory object when
      `localStorage` throws), `el(tag, className, text)`, `live({hostKey, onState, onStatus})` (connects
      `ws(s)://<host>/api/live`, sends the host handshake when `hostKey` is set, reconnects after 1 s doubling to
      30 s, fetches `/api/state` — or `/api/host/state` with the key — every 10 s while disconnected and on every
      reconnect), `peopleVoted(n)` (`1 person voted` / `<n> people voted`).
  - `worker.js`: `export class Contest extends DurableObject` delegating `fetch`, `alarm`, `webSocketMessage`,
    `webSocketClose` to `ContestCore`; `export default { fetch: (req, env) => handle(req, env) }`.
  - `wrangler.jsonc` as in Global Constraints with `"main": "worker.js"`; `.gitignore`: `.wrangler/`, `.dev.vars`.

- [ ] **Step 1: Write the failing tests.** Node (`test-poll.mjs`): with a fake `env.CONTEST` whose stub forwards to a
  `ContestCore`, `GET /` → 200 `text/html` with the CSP header; `/api/state` → JSON; `/nope` → 404; `/qr.svg` →
  starts with `<svg`. E2E (`test-e2e.mjs`, section `routes`): `/`, `/screen`, `/host` load in Chromium with no
  console errors; `/qr.svg` rendered on a page decodes — skip with a printed `skip: jsqr not installed` unless
  `createRequire` finds `jsqr` — to `<url>/`.
- [ ] **Step 2: Run** `node poll/test-poll.mjs` — Expected: FAIL (`Cannot find module './app.js'`).
- [ ] **Step 3: Implement** the files above.
- [ ] **Step 4: Run** `node poll/test-poll.mjs` (all `ok`), then start `wrangler dev` (see Running locally) and
  `node poll/test-e2e.mjs http://127.0.0.1:8787 test-key` — Expected: `routes` all `ok`.
- [ ] **Step 5: Commit** `git add poll && git commit -m "Magazine vote: the Worker, its router and the QR code"`

### Task 5: Vote page (phone)

**Files:**
- Modify: `poll/pages/vote.js`, `poll/test-e2e.mjs` (section `vote`)

**Interfaces:**
- Consumes: `page`, `CLIENT` (`api`, `store`, `el`, `peopleVoted`); `GET /api/state`, `GET /api/ballot`,
  `POST /api/vote` (Task 2).
- Produces: `VOTE_PAGE`. Stored keys: `poll.voter` (22-char code from `crypto.getRandomValues`, base64url),
  `poll.own` (number; `0` = didn't make one).

Behaviour (spec, Vote page): steps rendered one at a time in one `<main>`; header row: title (`.t-headline`) left,
`<i> of <total>` (`.t-sub`, `--secondary`) right; step title `.t-large`; number grid `grid-template-columns:
repeat(6, 1fr)` (`repeat(5, 1fr)` under 360 px), gap 8, buttons min 44 px tall, radius 16, `--surface2`; selected
`--accent` / `--on-accent`; own number disabled with a small `yours` under it; the tapped number's name below the grid
as `✓ 12 · Urban Pulse` (number only when no name); sticky bottom CTA. Own step (askOwn) has an extra full-width
`I didn't make one` button above the grid. Back link `‹ Back` on steps after the first. Check step: one row per
category `Category · 12 Urban Pulse` that jumps to that step. Done: `Your votes are in`, the picks, `peopleVoted(n)`,
`Change my votes` while open. Closed: `Voting is closed` and the phone's picks. Errors: `own_pick` → back to the
category with a line saying that is your own magazine; `slow_down`/network → `Couldn't send. Try again.` with the CTA
still enabled; the CTA is disabled while a send is in flight (prevents double-taps). Footer `.t-foot`: the
Anonymous line. A saved ballot whose picks are out of range shows `–` for those and starts the steps on Change.

- [ ] **Step 1: Write the failing e2e tests** (iPhone 13 device profile; host API used to reset and set up):
  - Clear votes; set names with magazine 12 = `<img src=x onerror=alert(1)>`; open `/`; choose own `4`; in category 1
    the `4` button is disabled and shows `yours`; tap `12` → the text `✓ 12 · <img src=x onerror=alert(1)>` is
    visible literally and no `dialog` event fires; finish three categories; Check shows three rows; `Send my votes` →
    `Your votes are in` and `1 person voted`; host state `voters` = 1.
  - Reload → Done screen with the same picks; `Change my votes` → pick another number in category 2 → send →
    `voters` still 1, new pick counted.
  - Double-tap `Send my votes` (two `click`s without waiting) → `voters` = 1.
  - askOwn off (host settings) → no own step; step count `1 of 4`.
  - Close voting → reload → `Voting is closed`.
  - **No localStorage**: a context with an init script making `localStorage` getters throw → can still vote (voters
    + 1).
  - **Settings changed after a vote**: set magazines to 10 with a saved pick of 12 → the page opens and shows `–`.
- [ ] **Step 2: Run** e2e — Expected: FAIL in `vote`.
- [ ] **Step 3: Implement `VOTE_PAGE`.**
- [ ] **Step 4: Run** e2e — Expected: `routes` and `vote` all `ok`.
- [ ] **Step 5: Commit** `git commit -am "Magazine vote: the vote page"`

### Task 6: Screen page (projector)

**Files:**
- Modify: `poll/pages/screen.js`, `poll/test-e2e.mjs` (section `screen`)

**Interfaces:**
- Consumes: `page`, `CLIENT.live`, `GET /qr.svg`, public state shape (Task 2).
- Produces: `SCREEN_PAGE`.

Layout (spec, Screen page) at 1920×1080: grid `61.8fr 38.2fr` (golden ratio); left: title (`clamp(40px, 3.4vw,
64px)`, bold) over four columns in a row — Overall first on `--accent-soft` with `--accent-soft-text` title, then the
categories on `--surface`; each row: rank (`=2` style), `#12`, name with `text-overflow: ellipsis`, bar (width =
votes / leader votes in that column, `--accent`), votes; row text ≥ 32 px at 1080p (use `vw`/`clamp`). Right: white
card with `<img src="/qr.svg">` as big as the panel allows (square), the vote address under it (`location.origin` without
scheme), `Scan to vote` (or `Voting is closed`), and `peopleVoted(n)`. Hidden results → each column shows `Results
hidden until the reveal`. A small status dot top-right: `--accent` connected, `--secondary` reconnecting. Bars
animate width over 380 ms ease-out (tokens `move`), none when `prefers-reduced-motion`.

- [ ] **Step 1: Write the failing e2e tests** (viewport 1920×1080):
  - With results shown, open `/screen`, vote from another page → within 2 s the Overall column's first row shows the
    voted number and `1 person voted`.
  - Hide results via host → within 2 s every column shows `Results hidden until the reveal` and no row is present;
    show again → rows return.
  - Close voting → `Voting is closed` within 2 s; QR image still visible with natural width > 0.
  - **Reconnect**: `context.setOffline(true)` for 3 s, vote via the host-side request context meanwhile, then
    `setOffline(false)` → within 12 s the screen shows the new count, without `page.reload`.
  - A name `<b>bold</b>` appears literally.
- [ ] **Step 2: Run** e2e — Expected: FAIL in `screen`.
- [ ] **Step 3: Implement `SCREEN_PAGE`.**
- [ ] **Step 4: Run** e2e — Expected: all sections so far `ok`.
- [ ] **Step 5: Commit** `git commit -am "Magazine vote: the projector screen"`

### Task 7: Host page

**Files:**
- Modify: `poll/pages/host.js`, `poll/test-e2e.mjs` (section `host`)

**Interfaces:**
- Consumes: `page`, `CLIENT` (`api` with `key`, `live` with `hostKey`, `store`), host routes (Task 2).
- Produces: `HOST_PAGE`. Stored key: `poll.hostKey`.

Behaviour (spec, Host page): without a saved key, a card with a password field and `Open the host page`; a 401 shows
`That password is wrong.`, 503 shows `HOST_KEY is not set in Cloudflare yet.` Then one column (max-width 720) of
cards: **Contest** (Title; Categories textarea one per line; Number of magazines; Magazine names textarea one per line
with a live note `<k> names for <n> magazines` and, when k > n, `the last <k-n> are ignored`; switch `Ask voters which
magazine is theirs`; `Save changes`; when voters > 0 a note `<n> votes are in; changing the categories or the number
of magazines can change the count. Clear all votes first if this is a fresh start.`); **Voting** (`Close voting` /
`Open voting`, `Hide results on screens` / `Show results on screens`, live `peopleVoted`); **Results** (a table per
column, all magazines, and `Download results (CSV)` which fetches with the key and saves via a blob link); **Links**
(vote and screen addresses); **Danger** (`Clear all votes` in `--danger`, needs the text `CLEAR` typed in a field
labelled `Type CLEAR to delete every vote`); `Sign out` forgets the key.

- [ ] **Step 1: Write the failing e2e tests:**
  - Wrong password → `That password is wrong.`; right one → cards show; reload keeps it.
  - Save title `Expo vote`, categories `Cover`/`Layout`/`Story`, 30 magazines, 31 name lines → note says `the last 1
    is ignored`; after save `/api/state` has those values and 30 names.
  - Close/Open voting and Hide/Show results flip `/api/state` flags; button labels flip.
  - A vote from another context appears in the host results table within 2 s.
  - `Download results (CSV)` → a download whose text starts with `category,rank,number,name,votes`.
  - `Clear all votes` disabled until `CLEAR` typed; after it `voters` = 0.
- [ ] **Step 2: Run** e2e — Expected: FAIL in `host`.
- [ ] **Step 3: Implement `HOST_PAGE`.**
- [ ] **Step 4: Run** e2e — Expected: all sections `ok`.
- [ ] **Step 5: Commit** `git commit -am "Magazine vote: the host page"`

### Task 8: README, screenshots, final check

**Files:**
- Create: `poll/README.md`
- Modify: nothing else

- [ ] **Step 1: Write `poll/README.md`**: what it is; the three addresses; setup in the Cloudflare dashboard (spec,
  Setup, steps 1–4: Workers & Pages → Create → Import a repository → this repo, name `haltewekker-poll`, root directory
  `poll`; Settings → Variables and Secrets → secret `HOST_KEY`; production branch; the school Wi-Fi test); custom
  domain fallback (Worker → Settings → Domains & Routes → Add → Custom domain, on a domain in the same Cloudflare
  account; the QR code follows the page address); running locally and both test commands; what is stored and for how
  long; the free-plan note (stays well under the daily allowance; shares it with the relay).
- [ ] **Step 2: Run** `node poll/test-poll.mjs` and the full e2e against `wrangler dev` — Expected: all `ok`.
- [ ] **Step 3: Screenshots** (scratchpad, not committed): vote page steps (own, category, check, done) at iPhone 13 in
  light and dark; screen at 1920×1080 with sample names and votes, results shown and hidden; host page. Check each
  against the school design rules (grid, golden ratio split, colour reasons, CTA labels, QR dark on white).
- [ ] **Step 4: Commit** `git add poll/README.md && git commit -m "Magazine vote: setup guide"` and push the branch.
