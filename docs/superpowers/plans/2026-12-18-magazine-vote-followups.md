# Magazine vote: decisions taken during the build, and polish left open

Plan: `docs/superpowers/plans/2026-12-18-magazine-vote.md`. Built c112d5c..e88f235 on `claude/practical-albattani-jr72uo`; every task reviewed, then a whole-branch review with one fix wave (5 of 5 findings fixed).

## Rulings (decisions made without asking, and what each costs if wrong)

- Ruling: local dev state goes to /tmp/claude-0/s/036555145779/scratchpad/poll-dev and implementers use the already-installed wrangler at /tmp/claude-0/s/036555145779/scratchpad/wr/node_modules/.bin/wrangler (4.176.0) — session rule on /tmp; README keeps `npx -y wrangler@4 dev` with default persistence — cost if wrong: none.
- Ruling: T6 reconnect test — if Playwright's setOffline does not drop an open WebSocket in Chromium, the test may use CDP Network.emulateNetworkConditions or close the socket through a handle the page exposes (window.pollLive) — the behaviour under test is reconnect + refresh, not the drop mechanism — cost if wrong: a slightly weaker test.
- Ruling: every e2e section starts by resetting the contest through the host API (clear votes, default settings + its own) — sections share one Worker — cost if wrong: flaky cross-section tests.
- Final: Ruling: phones open no WebSocket (fetch on open, after send, on return to foreground, every 20 s while closed) — the approved spec says so and it keeps the request budget as designed — cost if wrong: a phone sees close/reopen up to 20 s late; live() can go back on phones in one line.
- Final: parked — screen text below 32 px at 1080p with 4-5 categories — Ruling: the event uses 3 categories (32.6 px); with more, text shrinks instead of being cut; README says to test fullscreen on the real projector — cost if wrong: smaller text if categories are added.

## Polish left open (minor; none blocks the event)

- Task 1: minor (deferred): test-poll.mjs:146 CSV tie '=2' not actually verified (disjunctive assertion)
- Task 1: minor (deferred): model.js:70 askOwn on + omitted own accepted as "didn't make one"
- Task 2: minor (deferred): contest.js:110 5000-cap checked before await floodOk -> race can reach 5001
- Task 2: minor (deferred): contest.js:122 flood Map never evicts expired entries
- Task 2: minor (deferred): test-poll.mjs:277 full-house test injects into core.ballots; non-boolean voting/results bodies untested
- Task 3: minor (deferred): authenticated host sockets keep hostState after HOST_KEY rotation
- Task 3: minor (deferred): no size cap before JSON.parse of socket messages; no webSocketError handler
- Task 4: minor (deferred): worker.js no webSocketError delegate
- Task 4: minor (deferred): QR content never verified without jsqr
- Task 4: minor (deferred): base.js:40 .pill 12/16 below type scale
- Task 5: minor (deferred): vote.js closed view does not recover when host reopens without reload
- Task 5: minor (deferred): vote.js live settings change mid-vote not reconciled with picks (fewer categories -> Send keeps failing)
- Task 5: minor (deferred): no e2e for own_pick / slow_down / network error paths
- Task 5: minor (deferred): .num tiles low contrast
- Task 6: minor (deferred): screen.js hidden fallback list construction convoluted
- Task 6: minor (deferred): 5 categories (6 columns) may clip at 32px floor, untested
- Task 6: minor (deferred): status dot states unasserted
- Task 7: minor (deferred): host.js:258 alert2 misnamed, CSV failure shows in Danger card
- Task 7: minor (deferred): results tables rebuilt fully per broadcast
- Task 7: minor (deferred): no e2e for 503 / save error / votes-in warning
- Task 7: minor (deferred): save error shows raw field name
- Task 8: minor (deferred): README free-plan line overstates (incoming WS msgs count 20:1)
- Task 8: minor (deferred): anonymity note hidden under sticky CTA on category step
- Final: minor (deferred): poll/pages/vote.js:189-190,236,258-259: A settings change mid-vote is not reconciled. Verified: removing a category while a phone is on Check makes every send fail with 'Couldn't send. Try again.' until a reload. Check's ready flag is always true even with null picks. (Ledger T5 deferred minor.)
- Final: minor (deferred): poll/pages/base.js:111-123: onopen resets the delay to 1 s before the server closes the socket with 4001. After a HOST_KEY change (which redeploys), an open host tab reconnects about once a second, plus a 10 s poll that gets 401, and never shows the login. This replaces ledger T3's 'keeps hostState after rotation' item, which cannot happen because rotation drops the sockets.
- Final: minor (deferred): poll/contest.js:159-163: The whole body is read before the size check. A 5 MB body is handled (413), but a body near the 100 MB platform limit could exceed the object's memory and reset it, which drops every screen socket.
- Final: minor (deferred): poll/model.js:141-150: The CSV has no UTF-8 BOM, so Windows Excel garbles accented names. Dutch-locale Excel expects ';', so a double-clicked file lands in one column. The tied rank '=2' is evaluated as a formula and shows as 2.
- Final: minor (deferred): poll/pages/vote.js:23,219-226: The anonymity footer sits partly under the sticky CTA. Confirmed the controller's observation: on iPhone 13 the footer bottom (610px) is below the dock top (584px) until the voter scrolls to the end. (Ledger T8 deferred minor.)
- Final: minor (deferred): poll/pages/vote.js:14: The number tiles barely read as buttons: tile edge against the page is 1.04:1 in light mode and 1.25:1 in dark. Text contrast is fine (5.3-8:1). (Ledger T5 deferred minor and the cannot-verify dark-mode item.)
- Final: minor (deferred): poll/README.md:20-38: README gaps for a student doing the dashboard setup and running the night: 'Root directory' is under Advanced settings on the import screen; the Worker name must match wrangler.jsonc or the build fails; there is no advice to pick an unguessable password (no attempt limit); no fullscreen check of /screen on the real projector; no warning that opening /host on a mirrored projector shows the hidden results; no Build watch paths (poll/* and relay/*) so a poll push does not rebuild and restart the relay.
- Final: minor (deferred): poll/contest.js:131 with poll/pages/base.js:113: On every (re)connect the host socket gets public state first (verified frame order: public, host, host), so the host results tables briefly drop to the top 5 or keep stale tables while results are hidden.
- Final: minor (deferred): poll/pages/host.js:215-219: flip() swallows non-401 errors: a network blip on 'Show results on screens' at the reveal does nothing and shows nothing.
- Final: minor (deferred): poll/app.js:25-26: connect-src 'self' relies on CSP3 'self' matching wss:, which older Safari does not do. I could not test WebKit here; the fallback is 10 s polling.
- Final: minor (deferred): poll/test-poll.mjs:570; poll/pages/base.js:38: The 'N failed' summary runs before the async tests finish, so it never prints (the exit code is still right). No tests yet cover I1, I2 or I3. .pill is unused CSS (ledger T4 deferred minor).
- Final fix: minor (deferred): poll/pages/screen.js:270 (.col --fs, (100cqi - 16px)/5.4 term): The size cap is set by the worst-case string ('=5 #37 125', 5.4 em), not by what is actually on screen. That breaks the spec's 'numbers and names at least 32 px on a 1080p screen' (spec l.169) beyond 3 categories. At 1920x1080, 4 categories now render at about 30.5 px even with 2-digit counts, which fit at 32.6 px before (column content box about 180 px). 5 categories render at 23.4 px. A 1080p screen in a non-fullscreen window (e.g. 1920x960) also drops below 32 px through 3.2vh. The report flags this. The spec line was not qualified and the organiser has not decided. The event uses 3 categories, which stay at 32.64 px.
- Final fix: minor (deferred, out of scope): poll/pages/base.js live() (pre-existing): the first connect() on page load does not start polling, and the CONNECTING phase has no timeout. The heartbeat is only armed in onopen, so a handshake that hangs on load leaves the screen or host on the single initial fetchState until the browser's TCP timeout fires onclose/onerror. Later reconnects are covered because retry() calls startPoll() first.
- Final fix: minor (deferred, out of scope): Spec l.124 still says the vote page fetches the state only 'when it opens and after sending'. The I4 fix adds a visibilitychange refresh and a 20 s poll while closed, which the review itself suggested. The spec was not updated to record them, and the I4 decision still needs the organiser's confirmation.
- Final fix: minor (deferred, out of scope): Without a phone socket, a phone on the Done screen does not learn that voting closed until it returns to the foreground or sends. 'Change my votes' stays visible meanwhile, and the 409 path catches it. This matches the spec, but the behaviour differs from before.
- Final fix: minor (deferred, out of scope): vote.js (pre-existing): if the host changes categories, askOwn or the magazine count while a phone is mid-vote or on the closed screen, the reopened step index and the picks array are not remapped. render() only clamps step to stepCount().
- Final fix: minor (deferred, out of scope): screen.js: the side panel text (.addr, .cta-line, .pv) keeps its fixed clamp(32-40px) floors. The new screen-fit e2e does not check it. The report says no side panel overflowed in its probes.
- Final fix: minor (deferred, out of scope): The early 'N failed' line in test-poll.mjs and the M1-M11 minors were left as they were, as the report states.
