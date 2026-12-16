# Haltewekker: power-saving plan

Built from reading the code. Nothing is measured yet, so savings are guesses. One rule holds for every item: the wake alarm never rings later, and never less surely.

*Full GPS*: the GPS chip on all the time, the costliest thing the app does. *Cheap location*: Wi-Fi and phone masts. *Fix*: one GPS position. *Shared vectors*: test cases both apps must pass.

## 1. Where the battery goes today

Ranked by likely cost per day. *(guess)* = least sure until measured.

1. **Watching before a trip, on full GPS.** Before a trip, both, twice a day. Android: up to 3 h from docking. iPhone: the last 12 min, the walk and the wait.
2. **All the country's bus times (2 MB) to read one bus.** Before and on a ride, both. Each minute while you wait: 20–30 MB.
3. **Watches that never stop.** Background, both. Up to 3 h of full GPS, each time.
4. **A silent sound all trip.** Ride, iPhone, every trip. *(guess)*
5. **The bus look after you leave home or school.** Background, both. 6 min of full GPS per exit, even on foot.
6. **Wake-ups that do nothing.** Ride, both. A checker every second; hidden screens asking every 10–60 s.
7. **Android ride waste.** Ride, every ride. Cheap location next to GPS; bus searches while you stand.
8. **Widgets, day and night.** Idle, both. Every 10–15 min. *(guess)*
9. **Background wakes, no trip.** Idle, both. About hourly. *(guess)*
10. **Trips nobody is on.** Background, Android. Rare, but hours.

## 2. Measure first

Build these first. All show in Settings › Battery & data and in the opt-in log share.

- The 2 MB file as its own row; every request counted ("What it asked for") [ios-net-L17, measure-L7, and-net-L22] → MB per wait.
- A cost line per watch (new "Watching" rows) [measure-L10] → full-GPS minutes per watch.
- Right Android GPS labels (GPS bars) [measure-L8, and-gps-L12] → full-GPS minutes per ride and exit.
- Wakes per reason (new "Background wakes today") [measure-L4] → wakes per day.
- A daily line; "behind" counts only real running; skip hidden charges (day bars) [measure-L3, measure-L5, measure-L6] → battery %/h outside rides.
- Lock-screen updates by cause (ride list) [measure-L9] → updates per minute.
- The phone's own meters (day line) [measure-L1, measure-L2] → GPS-chip, radio and silent-sound minutes.

Then compare two weeks before and after, per version [measure-L12]; keep ride tests as budgets [measure-L15]; measure Android's home circles before touching them [miss-L5].

## 3. The plan

Each item: platform · saving: why · what could break → guard · effort · shared vectors · [ids].

### Wave 1: safe quick wins

**1.1 End the "just looking" watch when you leave the app.** iPhone · High: it never stops, up to 3 h of full GPS · no auto-start if you then board → start by hand, or tap "Keep looking" · S · no · [ios-gps-L2]

**1.2 Android copies the iPhone "standing still" rule.** Android · High: cheap location while you stand with over 12 min to go, not GPS every 3 s for hours · an earlier bus seen 20–40 s later → full GPS the moment you move, or at 12 min · M · yes · [and-gps-L1]

**1.3 The 2 MB file every 3 min, not 1, when the screen is off or the bus is far.** Both · High: about 15 MB less per wait · "may be late" up to 3 min old → the ride's own arrival check stays as is · S · yes · [ios-net-L1, miss-L4]

**1.4 Hidden screens stop asking for updates.** Both · Medium Android, low iPhone: fetches every 10–60 s behind the lock screen · stale for a moment → refresh when shown; a waiting trip keeps its own refresh; Fastest trip auto-opens on return · S–M · no · [ios-net-L8, ios-net-L11, ios-ui-L2, and-net-L11, and-ui-L6]

**1.5 No wake-ups that do nothing.** iPhone · Medium: a checker wakes every second all ride; timers fire with no work · place-guessing between fixes starts late → a test proves it is never later · S · no · [ios-net-L3, ios-ui-L1, ios-net-L4, ios-ui-L6]

**1.6 Less waste on rides.** Android · Medium: no bus search while standing; cheap location only as GPS backup; no place-guessing in cheap modes; GPS off at the end · a bus found seconds later → the alarm uses good GPS fixes, which stay · S · no · [miss-L1, and-gps-L5, and-gps-L8, and-gps-L9]

**1.7 Small fixes, low saving each.** S · no (log share: yes) · shown data a bit older → no alarm input touched. iPhone: dock closes on any trip start, empty line watches end, lighter walking GPS, fixes and plans reused [ios-gps-L11, ios-gps-L5, ios-gps-L7, ios-gps-L9, ios-net-L10]. Both: logs saved only when changed; "changed?" checks [ios-net-L16, measure-L11, ios-net-L12]. Android: fewer widget plans and forecasts, one train board, board memo, lighter school plans, speech only when needed, log share on Wi-Fi [and-net-L7, and-net-L6, and-ui-L3, and-ui-L7, and-net-L19, and-net-L20, and-ui-L11, and-net-L18].

### Wave 2: medium effort

**2.1 Cheap location while you stand, until 3 min before the bus.** Both · Medium: iPhone keeps full GPS for the last 12 min, even at home; both keep it at the first stop · an earlier bus seen seconds later → full GPS on any movement, bus speed or "in a vehicle" · M · yes · [ios-gps-L1, ios-gps-L6, and-gps-L6]

**2.2 End watches and trips nobody needs.** Both · Medium: a watch you cycled away from runs 3 h; a forgotten Android trip runs for hours · ending one you still need → watches only away from their stops and below bus speed; trips only when you stand or are off the route, never near a departure · M · yes · [ios-gps-L3, and-gps-L2, and-gps-L3, and-gps-L4]

**2.3 A short bus look when you leave on foot.** Both · Medium: 6 min of useless full GPS per exit · auto-start a bit later → full GPS at bus speed, or when motion is unknown · S iPhone, M Android · no · [ios-gps-L4, and-gps-L7]

**2.4 Quieter widgets.** Both · Medium Android, low iPhone (already limited): rare reloads when the next leave is far, and at night · up to 2 h old at night → "Not refreshed" note stays · M · yes · [ios-gps-L10, ios-net-L13, ios-ui-L3, and-net-L5, and-ui-L1, and-ui-L2, and-net-L8, and-ui-L4]

**2.5 Background wakes only when something is due.** Both · Medium: iPhone wakes every 50 min for nearly everyone; Android plans hourly on free days · a moved class seen later → today's pace from 3 h before the alarm (iPhone), 42 h before class (Android) · S · yes · [ios-net-L7, measure-L13, ios-ui-L11, and-net-L2, and-net-L4]

**2.6 Calendar changes re-plan only changed days.** Android, then iPhone · Medium: any change re-plans all 8 days · a cancelled class waits 14 min → moved classes still re-plan at once; check cancellations first · S · yes · [miss-L2, and-net-L1, and-net-L17]

**2.7 Low Power Mode and Battery Saver quiet the extras.** Both · Medium, for those users · slower updates → a fixed list; never ride or alarm requests · M · yes · [ios-net-L14, and-net-L14, and-net-L21, and-ui-L9]

**2.8 Cheaper screens while you look.** Both · Medium: maps redraw every second; some animations never stop · a less smooth glide → display only · M · no · [ios-ui-L4, and-ui-L8, ios-ui-L5, ios-ui-L9, and-ui-L9, ios-net-L9, ios-gps-L8, and-gps-L10]

**2.9 Music, Friends and lock screen on the ride's clock.** Both · Low: fewer radio wakes and far-away updates · a song 30 s late → friend cards stay under 150 s old; near the stop nothing changes · S–M · yes · [ios-net-L5, ios-ui-L7, miss-L3, ios-net-L6, and-net-L16, ios-ui-L8, and-ui-L10]

### Wave 3: bigger changes

**3.1 The app's own server sends only your bus.** Both · High: 2 MB becomes 2 KB · server down, or it learns your trip → fall back to the full file; read it exactly as now (it feeds the alarm); new privacy text · L · yes · [ios-net-L2, and-net-L12]

**3.2 A light start when no screen is on.** Android · Low: each start re-adds 6 home circles · auto-start breaks → re-add only when changed or missing; test reboot and update · M · no · [and-net-L9, and-ui-L12, and-gps-L11]

**3.3 Connections and the music listener.** Both · Low: one connection per server; Android drops the music listener outside trips · slower urgent asks, a late first song → measure first; test on a phone · M · no · [and-net-L15, ios-net-L15, and-net-L10, and-ui-L13]

**3.4 The silent sound only near the stop.** iPhone · Medium, unmeasured · the alarm sound may not start → only if its minutes are big and field tests prove it always rings · M · no · [ios-ui-L10]

## 4. Not doing

- **Let the phone pause GPS, or use "big move" alerts** [ios-gps-L12]: minutes late; breaks the wake.
- **Cheaper GPS mid-way on short rides** [ios-gps-L13]: risks the wake for little gain.
- **Watch docked trips only from 20 min before** [and-gps-L13]: misses earlier buses; 1.2 saves most.
- **Re-plan tomorrow's school trip less often** [and-net-L3, ios-net-L7 part c]: a less sure alarm.
- **The 2 MB file less often on a ride** [and-net-L13]: it feeds the alarm; 3.1 is safer.
- **Hold widgets with the screen off** [and-ui-L5]: mostly covered; medium risk.
- **Change "Save battery on long rides"** [measure-L14]: already on by default.

## 5. Open questions for the owner

1. **May Low Power Mode and Battery Saver make the app quieter?** Say no live bus dots, slower Friends, widgets every 30 min. Decides 2.7.
2. **Which Friends and music bits may slow down with the screen off?** Say friend cards 2 min old, songs 30 s late. Decides 2.9 and 3.3.
3. **May the lively bits calm down?** Bus glide, breathing ring and bobbing dot stop after a few seconds. Decides 2.8.