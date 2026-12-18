# Magazine vote

A small Cloudflare Worker of its own (`haltewekker-poll`) where phones vote for the best magazine (number 1 to N) in
each category, a projector shows the standings and an overall winner live, and a host page runs the contest. It is
separate from the bus app's relay: a bug or bad deploy here cannot take the relay down. No npm dependencies, no build
step, no `package.json`.

## The three addresses

Replace `<worker>` with the address Cloudflare gives the Worker (`haltewekker-poll.<account>.workers.dev`).

| Address | Who | What |
|---|---|---|
| `https://<worker>/` | Everyone with a phone | Vote. The QR code on the screen points here. |
| `https://<worker>/screen` | The projector | Standings per category and Overall, live, with the QR code. |
| `https://<worker>/host` | The organiser | Password page: title, categories, magazine count and names, close voting, hide results, CSV, clear. |

`/qr.svg` is the QR code; it follows the page's own address.

## Setup (once, in the Cloudflare dashboard)

1. Workers & Pages, Create, Import a repository, pick this repo. Name it `haltewekker-poll` and set the root
   directory to `poll`. Deploy.
   Check: the build log ends with a deployed Worker, and `https://<worker>/api/state` answers JSON.
2. Open the new Worker, Settings, Variables and Secrets, add a **secret** named `HOST_KEY` (the host password), then
   deploy again if Cloudflare asks.
   Check: `https://<worker>/host` accepts the password. Until the secret exists the host routes answer 503
   `{"error":"not_configured"}`.
3. The Worker builds from its production branch (default `main`), so the `poll/` folder has to be on that branch.
   Check: Settings, Build, shows the branch you expect.
4. Before the event, open the vote page on the school Wi-Fi with a phone and vote once, watch it appear on `/screen`,
   then press **Clear all votes** on the host page.
   Some school networks block `*.workers.dev` or WebSockets. If that happens, use a custom domain (next section).
5. Before the event, open `/screen` on the real projector in fullscreen (F11; Ctrl+Cmd+F on a Mac) and check that
   every number and vote count is visible. The text shrinks to fit smaller screens, so a full-screen window shows it
   largest. With four or five categories, use a 1920x1080 screen.

### Custom domain fallback

On a domain that is in the same Cloudflare account: Worker, Settings, Domains & Routes, Add, Custom domain. Nothing in
the code changes; the QR code uses the address the screen page was opened on, so open `/screen` on the custom domain.

## Running locally

From `poll/` (background; ready when `curl -s --noproxy '*' http://127.0.0.1:8787/api/state` answers):

```
npx -y wrangler@4 dev --port 8787 --ip 127.0.0.1 --var HOST_KEY:test-key --persist-to /tmp/poll-dev
```

Then open `http://127.0.0.1:8787/`, `/screen` and `/host` (password `test-key`).

## Tests

```
node poll/test-poll.mjs                                      # rules, API, router; Node 22, fakes, no network
node poll/test-e2e.mjs http://127.0.0.1:8787 test-key        # Playwright (Chromium) against a running Worker
```

The e2e run needs Playwright and a Chromium install, and a Worker running as above (or a deployed one with its real
host key). Each section resets the contest through the host API first, so run it against a throwaway deployment, not
during the event.

## What is stored, and for how long

- Per voter: a random code the phone keeps (not a name), the picks and the time. Nothing else.
- Not stored: the voter's own magazine number (checked, then dropped), IP addresses (a hash of the address is kept in
  memory only, for the flood limit), names.
- Votes stay until the host presses **Clear all votes**; the Worker deletes every ballot 60 days after the last
  accepted vote.
- The CSV holds totals only.

## Free plan

The poll stays well under the free plan's daily allowance (about 100,000 Worker requests a day), but that allowance is
shared with the relay on the same account. A hibernating WebSocket costs no duration and messages to the screen are
free. Durable Objects with SQLite storage are on the free plan.
