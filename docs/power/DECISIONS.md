# Power-saving build: decisions

The owner said: "Just start building without my yes." So the open questions in PLAN.md section 5 were decided
for them, as below. They can overrule any of these later.

D1 (PLAN Q1) Low Power Mode (iOS) and Battery Saver (Android) MAY make the app quieter, but ONLY for extras and
   ONLY while no trip is docked, starting or riding: widgets refresh at most every 30 min, Friends polling at half
   speed, music lookups off while the screen is off, map vehicle dots refresh only while the map is on screen.
   While a trip is docked, starting or riding, nothing changes because of Low Power Mode. Never any request or timer
   that feeds the dock, boarding, the ride, the alarm or the Live Activity / ride notification.
D2 (PLAN Q2) With the screen off: friend cards may be up to 150 s old; a song may show up to 30 s late. Near the
   stop (inside the wake distance plus 2 km) nothing slows down.
D3 (PLAN Q3) The lively bits may calm down: animations that loop forever stop after a few seconds (or after one
   cycle) and stay still; Reduce Motion is respected. Their meaning stays (a still state says the same thing).
   Use the school-design-rules skill.
D4 (PLAN 3.1) The relay may send only the vehicles asked for, but the app asks by operator/line set only, never by
   trip, stop, place or location, so the relay learns no more than which lines someone watches; the app falls back
   to the full feed whenever the relay answer is missing, old or fails. The ride reads the answer exactly as it
   reads the full feed today. Privacy text says so.
D5 (PLAN 3.4) The silent sound stays as it is for now: there is no field proof that the alarm always rings without
   it. Revisit after measurement (wave P1) shows its minutes.
D6 Waves and versions: P1 measure (Android 0.23.0 (111), iOS 0.56.0 (238)); P2 wave 1 (0.23.1 (112), 0.56.1 (239));
   P3 wave 2 (0.23.2 (113), 0.56.2 (240)); P4 wave 3 (0.23.3 (114), 0.56.3 (241)). If a wave fails to ship on one
   platform, that platform's next wave takes the next free number (read main first).

## Calls made during wave P2 (iOS fixer, after review)

D7 (P2, iOS) The iPhone also holds the opt-in log and GPS share on mobile data (`LogShareNet`, the same rule and
   vectors as Android), although PLAN 1.7 lists "log share on Wi-Fi" [and-net-L18] for Android only: the shared
   docs/logs-export.md says iOS 0.56.1 does it, and keeping that doc true won. The iOS P2 ship commit's release note
   must say it in plain words: on mobile data the log and GPS share now waits for Wi-Fi (sent anyway after 3 days, or
   when many GPS points wait); never during a trip, as before.
D8 (P2) The relay part of ios-net-L12 (an ETag / 304 on the relay's /ns/vehicles in relay/worker.js) is done by
   neither app branch: it is a relay deploy, shared by both apps. Carried over to a relay change in wave P3 (with 3.1's
   relay work at the latest). The P2 ship notes say so. The calendar-link and NS board parts of ios-net-L12 are done in P2 (iOS).
D9 (P2, iOS) `FedRecheck`, an iPhone guard on top of the shared `tripUpdatesPace`: while an asked bus's kept OVapi
   time is 120 s or less away (or past), the 2 MB feed is asked every 60 s whatever the screen, as before P2. Reason: an
   OVapi time is taken as the truth (DueLeft / the core's Reach: "left" 60 s after it, however late, no hold at the
   stop), so with 3 minutes between asks a bus that kept getting later could be called "left" while it was still to
   come (the dock dropped it, no "waiting" hold). Buses with no OVapi time keep the shared pace (their timetable time
   has the dock's own "may be late" hold), so the shared budget (busWaitFeeds 6 / 14) is unchanged. Android has the same
   hazard in RideService.freshen: fold this into the shared `tripUpdatesPace` vectors (both apps) in the Android fix or
   wave P3; until then the iPhone asks a little more often than the vectors say in the last 2 minutes, never less.
D10 (P2, iOS) The home's on-board look (where you are + the live times every 30 s, which can start a trip by itself
   with its wake alarm) keeps running behind the screen as it did (rule 5); only the weather and outfit stop there.

## Calls made during wave P2 (Android fixer, second review)

D11 (P2, Android) D9 folded into the shared vectors: `tripUpdatesPace.fedRecheck` in docs/power-save-vectors.json
   (constants soonIn 120 / passGrace 60, rows `pace`, `inputs`, `dueFor`). Android reads any kept OVapi time for it
   (as `DockFresh.live` takes it, whatever its age): never less often than iOS. Android's paced fetch may come up to
   30 s early (`TripUpdatesPace.FETCH_SLACK`, not after a failure), because Android decides the pace on the look's clock
   and the fetch's wait counted from when the download came back; the ride's arrival ask has no slack (as before).
D12 (P2, Android only) The watch's rough tier hears the network with no distance filter and trusts standing only on a
   fix heard within 40 s (phone clock); a rough stretch that ends untrusted holds the best GPS 5 min, doubling per watch
   to 30 min. Not in the shared vectors: iOS's rough tier is GPS (its silence means you did not move).
D13 (P2, Android) The calendar-link conditional GET (ios-net-L12) is done on Android too, with iOS's keep(saved:) guard;
   Android also drops the old validators (committed to disk) before writing a new text. No shared vectors (unit tests
   mirror iOS's cases). The relay /ns/vehicles ETag stays with P3 (D8); the Android release note says so.

## Calls made during wave P2 (iOS fixer, second review)

D14 (P2, iOS) The NS board part of ios-net-L12 (one shared ask per station while one is on its way) is taken back out:
   the shared unstructured Task kept running for callers that were cancelled or timed out (Net.within / withPartials
   wait for their children), so the dock's and the watch's plan bounds could run ~15 s long on a slow line near a
   station. NSStore.board is main's again (its 45 s memo stays). This corrects D8: only the calendar-link part of
   ios-net-L12 ships in iOS P2; the ship note should not claim the NS board part.
D15 (P2, iOS) LookEnd (1.1) never ends a look that sees you getting on or riding (some time at bus speed, moving like
   one, a bus it thinks you're on, the one it found you on, the on-board check, "Which one?", standing with a bus, a
   start on its way); its minute counts from the last such sign. A look you only looked at while simply waiting at the
   stop still ends a minute after leaving the app, as PLAN 1.1 accepts (start by hand, or "Keep looking").

## Calls made during wave P3 (Android fixer, after review)

D16 (P3, Android) 2.2 trip end at a change keys on the leg (a leg after the trip's first, asleep, no vehicle:
   `TripEnd.where`) and counts from `legStart` (when you got there), not on `changeArrived` (the change walk clears it at
   the next stop). Before ending there it reads the next ride's stop's board itself (kept 2 min, at most every 2 min) and
   never ends from 1 min before to 3 min after any departure on it. After the alarm, "near where the trip began" is the
   trip's start only (never the leg's first stop). The first leg (never boarded) never ends while you stand within 200 m
   (beyond the fix's accuracy) of its first stop, however long after it left: you may be waiting there for a later one.
   Shared vectors: `tripEnd.notBoarded` gains `fromStop` and the constant `atStop` 200; iOS mirrors the pure rule.
D17 (P3, Android only) 2.3 the look after leaving goes to the GPS chip every 10 s with no distance filter (not network
   location) once on foot 3 looks, and stays there only while each look still says on foot; a look that can't tell, a fix
   at 2.5 m/s or more (iOS `RegionLookGPS.busSpeed`), a bus or train's speed, moving like one, a find, or a new region exit
   brings the best GPS back at once with 2 extra looks. Never slow while a watch before a trip runs (the watch owns the GPS).
D18 (P3, Android only, as D12) 2.1 the first stop's rough wait is the watch's network tier (every 20 s, no distance
   filter), only with a network provider and only on a fix heard within 40 s better than 200 m; a quiet network holds the
   best 5 min, doubling. The shared goGPS text no longer says the leg's alarm needs the vehicle first (on Android any good
   fix may ring it). The change wait's own (older, 0.10.9) tier is unchanged in P3.
D19 (P3) 2.9: the screen-off friends' trip put and read go every 80 s (was 110), so a card as a friend sees it (the put,
   the ride's tick, the friend's 30 s Friends read) stays within 150 s (shared `rideClock.friendsPoll` 30). The Friends
   inbox on the ride's tick (chat, buddy alerts, shared-ride delays) stays at 55 s; only the trips' read waits. A friend
   with Battery Saver on (D1, Friends at half speed, 60 s) can still see "may have moved on" for up to ~20 s in the worst
   case while you ride far from the stop with the screen off. `RideClock.lockGap` never slows in the notification's own
   last 5 minutes (`cadenceNear` alone is enough), whatever near's other inputs say.
D20 (P3, Android) 2.5: the school-plan job stays hourly while a calendar link is set (it is the link's only background
   read; far days still make no planner call); every 6 h only with no class within 42 h and no link. Shared vectors:
   `backgroundPace.planEvery(classIn, linked)`.

## Calls made before wave P4 (owner's stand-in)

D21 (P4, 3.1) The relay's trip-updates route answers in the same GTFS-RT FeedMessage format as OVapi (the source
   feed's header and timestamp kept, only the entities of the asked lines/operators left in), so both apps parse the
   answer with exactly the code that parses the full feed today (it feeds the alarm). The app asks by operator + line
   set only (D4), never trip, stop or place. The app falls back to the direct OVapi feed whenever the relay answer is
   missing, fails, is not a valid feed, is older than the full feed would be (header timestamp), or the app cannot name
   the line set with certainty. The relay keeps one copy of the source feed for at most 60 s for everyone. Check the
   relay's CPU limit (wrangler.jsonc, existing routes): if parsing the 2 MB feed per minute does not fit, say so and
   leave 3.1 out rather than ship a relay route that fails (the apps would fall back anyway, but it must not slow or
   break the existing routes). Relay changes deploy when main is pushed, so they ship with the Android ship; the iOS
   app must work against both the old and the new relay. The D8 ETag/304 on /ns/vehicles ships in the same relay change.
   Privacy text in both apps (and docs where privacy is described) says what the relay now learns: which lines you watch.
D22 (P4, 3.3) Without a phone to test on, only the low-risk part ships: Android's relay clients share one OkHttp
   connection pool and dispatcher (and-net-L15), keeping retryOnConnectionFailure(false) and their own timeouts on
   signed requests. iOS's split lanes (ios-net-L15) and the music listener unbind (and-net-L10 / and-ui-L13) stay as
   they are until someone measures them on a device.
D23 (P4, 3.4) The silent sound stays (D5): P1's measurements need field logs this session cannot read
   (no LOGS_ADMIN_KEY). Item 3.4 is not built.
