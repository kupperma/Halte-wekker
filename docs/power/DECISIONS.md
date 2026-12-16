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
