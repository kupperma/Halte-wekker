# Magazine vote: live voting on its own Cloudflare Worker

Date: 2026-12-17. Status: design, waiting for approval. Event: in a few weeks (built in full, in this order).

## Intent

A class event. 37 magazines lie on tables, each with a number (1 to 37). People vote on their phones for the best
magazine in each of three categories (the criteria; their names come later). A projector shows the standings growing
live, and there is also one overall winner: the magazine with the most votes across all three categories together.
A host page lets the organiser type in the category and magazine names, open and close voting, hide the results
for a reveal, and download everything for the teacher.

It is built here rather than with Mentimeter or Microsoft Forms so that it looks like the organiser's own design
(Halte-wekker's tokens, the school design rules), costs nothing, and is fully under their control.

## Goals

- **Vote page (phone)**: scan the QR code, (optionally) say which magazine is yours, pick one magazine per category
  from a number grid, see the name of the number you tapped, send. Change your picks until voting closes.
- **Screen page (projector)**: the top 5 of each category with bars, an **Overall** column (the top 5 by votes in all
  categories added up), how many people voted, and a big QR code to the vote page. Updates within about a second of a vote, without anyone touching it.
- **Host page (private)**: edit the title, the category names, the number of magazines and their names (one paste,
  one per line); turn the "which magazine is yours?" question on or off; open/close voting; show/hide results;
  download the results as CSV; clear all votes (for after a test run).
- Works for a full room on one school Wi-Fi network, where every phone shares one internet address.

## Non-goals

- Not a general poll tool. One contest per Worker; "Clear all votes" starts it over.
- No accounts and no voter names.
- Not fraud-proof. One ballot per phone is kept with a random code stored on the phone; a private tab or a second
  phone can vote again. Fine for a class vote; the organiser knows this.
- No change to `relay/`, the bus app, or its Cloudflare Worker.

## Anti-goals (would make it a failure even if it works)

- Anything that can break or slow the bus app's relay (`haltewekker-relay`) or eat its free-plan allowance.
- Voters blocked or rate-limited because they share one school internet address.
- Results visible on phones while the host has hidden them (hiding must happen on the server, not only on screen).
- Votes lost, or counted twice, when a phone sends again.
- Storing anything that identifies a voter (no IP addresses, no names).

## Constraints

- **Cloudflare free plan**: about 100,000 Worker requests a day for the whole account, shared with the relay. Durable
  Objects with SQLite storage are on the free plan (the relay already uses four). A hibernating WebSocket costs no
  duration; messages from the server to the screen are free.
- **Deploy**: the relay is deployed by Cloudflare's GitHub integration (Workers Builds) from the `relay` folder. The
  poll is a second Worker from the same repo with root folder `poll`. Creating it and setting its secret is a one-time
  dashboard step the organiser does; nothing here has Cloudflare access. It deploys from the Worker's production
  branch (by default `main`).
- **Design**: `design/tokens.json` (colours light and dark, type sizes, 4/8 spacing, 16 pt edge, 44 pt hit, 56 pt CTA,
  radii) and the school design rules (`.claude/skills/school-design-rules/SKILL.md`): every colour has a reason, a
  strict grid for web, golden ratio where it fits, action-named CTAs, QR codes only on the screen seen from a distance.
- **Language**: English, like the app (`index.html` is `lang="en"`). Organiser's texts (title, categories, names)
  are whatever they type.
- **No outside services at run time**: the pages load nothing from other sites (school Wi-Fi, privacy). The QR code is
  drawn by a vendored copy of `qrcode-generator` (MIT, 2.0.4, `dist/qrcode.mjs`), credited in the file.

## Approaches

- **A. Its own Worker in a new `poll/` folder (picked by the organiser).** Fully separate from the bus app's relay: a
  bug or bad deploy in the poll cannot take the relay down. Costs one 5-minute dashboard setup and a secret.
- B. Routes on the existing relay (`/poll/...`). No setup, but the poll shares a deploy with the bus app; one bad
  commit or Durable Object migration breaks Halte-wekker for real users. The council advised against it.
- C. Cloudflare Pages with a D1 database. More pieces, and no live push to the screen without extra work. No gain.

## Design

### Addresses

The vote page is the root, so the QR code and the address are as short as possible.

| Path | What |
|---|---|
| `/` | Vote page (phone) |
| `/screen` | Projector page |
| `/host` | Host page; asks for the host password once and keeps it on that device |
| `GET /api/state` | Public state: title, categories, magazine count and names, `askOwn`, `open`, `showResults`, voter count, and the tallies only when `showResults` is on |
| `GET /api/ballot?voter=<id>` | This phone's own ballot, to restore its picks |
| `POST /api/vote` | `{voter, own, picks}`; replaces this phone's ballot |
| `GET /api/live` | WebSocket for the screen and host pages |
| `/api/host/*` | Host actions, with `Authorization: Bearer <HOST_KEY>`: read full state, save settings, open/close, show/hide, export CSV, clear votes |

The host password is the Worker secret `HOST_KEY`. Without it set, host routes answer 503 `not_configured` and the
public pages still work with the defaults.

### Storage

One Durable Object, `Contest`, one instance (`idFromName("contest")`), SQLite-backed, using the key-value storage API
(`ctx.storage.get/put/list/delete`), as the relay does, so tests can fake it the same way.

- `settings`: `{title, categories: [names], magazines: N, names: [N strings], askOwn, open, showResults}`.
  Defaults: title "Best magazine", categories "Category 1/2/3", 37 magazines with no names, askOwn on, open, results
  shown.
- `b:<voter>`: `{picks: [one number per category], at}`. `voter` is a random 22-character base64url code made by
  the phone (kept in `localStorage`). The voter's own magazine number is **not stored** on the server (my call): with
  one maker per magazine it would work as a name next to their picks. The phone keeps it and sends it with every vote;
  the server checks it and forgets it.
- Overall score of a magazine = the sum of its votes in every category (the organiser's choice: both a winner per
  category and one overall). It is computed from the category tallies, never stored.
- Tallies are kept in memory and rebuilt from the `b:` keys when the object starts; each vote adjusts them by
  subtracting the phone's old ballot and adding the new one, so a re-send never counts twice.

### Voting rules (enforced on the server)

- One ballot per voter code; sending again replaces it, while voting is open. Closed: 409 `closed`.
- Every category needs a pick; each pick is a whole number from 1 to N. With askOwn on, `own` must be 0..N and no pick
  may equal `own` (400 `own_pick`).
- Changing settings after votes exist: tallies ignore picks above N; categories added later start empty for earlier
  ballots; removing a category drops its picks from the count. The host page warns "N votes are in; changing the
  categories or the number of magazines can change the count. Clear all votes first if this is a fresh start."
- Flood guard only, never a per-person limit: in memory, at most 600 new voter codes per hour per network address
  (hashed, never stored), at most 5,000 ballots in all, request bodies at most 2 KB. A class of 37 plus visitors on one
  school address stays far below this.

### Live updates

- The screen and host pages open a WebSocket (`/api/live`), accepted with the hibernation API. After a vote or a
  settings change the object sends the public state to every screen socket and the full state to host sockets (a host
  socket is marked after it sends the password as its first message), at most once a second (votes in that second are
  combined).
- If the WebSocket drops, the page reconnects with a growing wait and fetches `/api/state` every 10 s meanwhile.
- Phones do not open a WebSocket: the vote page fetches the state when it opens and after sending ("24 people voted").
- Rough cost of an evening: 100 voters x about 6 requests, plus a few sockets: well under 1% of the daily allowance.

### Vote page (phone)

Steps, one per screen, with a step count at the top and the CTA at the bottom (56 pt, full width):

1. *(only with askOwn)* "Which magazine is yours?": the number grid plus **I didn't make one**. CTA **Next: <category 1>**.
2. One step per category: the category name as the title, a grid of the numbers 1..N (6 columns, 5 below 360 px width,
   buttons at least 44 pt, 8 pt gaps). The tapped number fills with the accent; its name appears under the grid
   ("12 · Urban Pulse"). Your own number is greyed out and labelled "yours". CTA **Next: <next category>**, the last
   one **Check my votes**. A back link on every step.
3. Check: one row per category ("Cover · 12 Urban Pulse", tap to change). CTA **Send my votes**.
4. Done: "Your votes are in", the picks, "24 people voted", and **Change my votes** while open.
- Opening the page again shows step 4 with the phone's saved ballot. Closed: "Voting is closed" and the phone's picks.
- Footer, small: "Anonymous: this phone keeps a random code, not your name."

```
Best magazine                    2 of 4
Cover
[ 1][ 2][ 3][ 4][ 5][ 6]
[ 7][ 8][ 9][10][11][12]
 ...                  [37]
✓ 12 · Urban Pulse
[        Next: Layout         ]
```

### Screen page (projector, 16:9)

```
Best magazine                                     ┌──────────┐
                                                  │ QR code  │
Overall       Cover        Layout       Story      │          │
#12 Urb ██ 17 #12 ... ██ 9  #7 ...  ██ 6  #23 ... ██ 5 └──────────┘
#4  ...     ██   5   ...            ...            Scan to vote
...                                                24 voted
```
- Results area and QR panel split by the golden ratio (61.8% : 38.2% of the width), so the QR code is big enough to
  scan from the back of the room. QR code dark on a white card in both themes (rule 6).
- Top 5 per column; equal votes share a rank ("=2"). Bars scale to the leader within each column.
- **Overall** is the first column and the focal point (rule 1, emphasis): its card sits on `accentSoft` with a heavier
  title; the three categories follow in the organiser's order on plain `surface` cards. Long names are cut with an
  ellipsis; the number is always shown in full.
- Results hidden: each column, Overall included, shows "Results hidden until the reveal" (the host can reveal before or after closing) and the screen keeps the live count.
- Voting closed: "Voting is closed" replaces "Scan to vote"; the QR code stays (it shows people their votes).
- Type sized for distance: the numbers and names at least 32 px on a 1080p screen.

### Host page

One column of cards: **Contest** (title, categories one per line, number of magazines, magazine names one per line,
"Ask voters which magazine is theirs" switch, **Save changes**); **Voting** (**Close voting** / **Open voting**,
**Hide results on screens** / **Show results on screens**, live count); **Results** (full list per category and
overall, all magazines, and **Download results (CSV)**); **Danger** (**Clear all votes**, asks to type CLEAR). Links to the vote and
screen pages. The CSV has one row per category and magazine, then the Overall rows: category (or "Overall"), rank, number, name,
votes. Totals only, never single
ballots (my call: a ballot list could show how a classmate voted).

### Look

Tokens from `design/tokens.json`, light and dark by `prefers-color-scheme`; system font stack like the app. Accent
green `#0E7A55` for the chosen number, CTAs and bars: brand consistency with Halte-wekker, and green reads as quality
(rule 3). Everything else neutral (`page`, `surface`, `text`, `secondary`) so the accent keeps the emphasis (rule 4).
`danger` only for **Clear all votes**. Spacing on the 4/8 scale, 16 pt edges, card radius 24.

### Privacy

Stored: the random voter code, the picks and the time. Not the voter's own magazine number, no IP address, no name. Votes stay until the host clears
them, and the object deletes all ballots 60 days after the last vote (alarm).

### Setup (the organiser, once)

1. Cloudflare dashboard → Workers & Pages → Create → Import a repository → this repo; name `haltewekker-poll`;
   root directory `poll`; deploy.
2. The new Worker → Settings → Variables and Secrets → add secret `HOST_KEY` (the host password).
3. It builds from its production branch (default `main`), so the `poll/` folder has to be on that branch.
4. Before the event, open the vote page on the school Wi-Fi with a phone and vote once (then **Clear all votes**).
   Some school networks block `*.workers.dev` or WebSockets; if so, the README says how to add a custom domain on the
   Cloudflare account (the QR code follows the page's own address, so nothing in the code changes).
`poll/README.md` repeats these steps with what to check after each.

### Files

`poll/wrangler.jsonc` (name `haltewekker-poll`, Durable Object `Contest`, migration `v1` new SQLite class),
`poll/worker.js` (routes), `poll/contest.js` (the object's logic, exported for tests), `poll/pages.js` (the three
pages), `poll/qrcode.mjs` (vendored), `poll/test-poll.mjs` (`node poll/test-poll.mjs [url]`, local fakes like
`relay/test-live.mjs`, or a deployed Worker), `poll/README.md`.

### Testing

- `node poll/test-poll.mjs`: rules (picks in range, own pick refused, closed refused, re-send replaces and never
  double-counts, hidden results not in `/api/state`), host auth, settings changes, CSV, clear, flood guard, 60-day
  clean-up.
- A local run with `wrangler dev` and Playwright: vote from several phone-sized pages, see the screen update over the
  WebSocket within about a second, hide/show and close from the host page; screenshots of all three pages in light
  and dark for the organiser.

## Left to the builder

Exact flood numbers within the limits above, how votes in one second are combined, reconnect timing, CSS details
within the tokens, the shape of the host-socket handshake, and the test file's structure.
