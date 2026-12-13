import Foundation

extension TC {
    /// The projections (SPEC 3.6, 4.5): what each surface shows, as pure functions of the frame and `now`. The words come
    /// from the existing word functions (`RideBar`, `RideAhead`, `OwnCalls`), so their vectors stay valid. A surface on
    /// the frame computes none of these values itself (`LegacyReaderTests`). S1b: the dock's ride row, the Live
    /// Activity and (Android) the ride notification. Shared vectors: docs/travel/tc-project-vectors.json.
    enum Project {
        /// The dock's ride row (S1b): its title, the countdown, the detail line and its next stop.
        struct DockRide: Equatable {
            var title: String
            var countdown: RideAhead.Countdown?
            /// `RideBar.detail` (this platform's layout; the vectors share only what it must and must not contain).
            var detail: String
            /// The next stop's name (nil: none, or waiting to board).
            var next: String?
            /// The next stop is your stop (`nextIsYours`): the detail leaves it out.
            var yours: Bool
            /// The leg's arrival (INV-01: `frame.ride.arrival.at`).
            var arrival: Int?
        }

        /// The Live Activity's ride values (S1b; S3a and S4 add theirs).
        struct Activity: Equatable {
            var legTitle: String
            /// Your stop's spoken name; nil when the vehicle doesn't call there.
            var stopName: String?
            /// The leg's arrival, the Live Activity's `legTo` (INV-01).
            var arrival: Int?
            var distanceText: String?
            /// 0 when not known.
            var progress: Double
            var isTrain: Bool
            /// The next stop's name, while riding.
            var next: String?
            /// Minutes late, while riding, only from a live, last live or late time.
            var delay: Int?
            /// The change ahead (the legacy values until S3a); nil when the frame shows no change.
            var changeText: String?
            var changeLeaves: Int?
        }

        /// The ride notification (S1b, Android's surface; the same words on both platforms).
        struct Notification: Equatable {
            var title: String
            var parts: [String]
            /// The parts joined by " · ".
            var text: String
            /// 0 when not known.
            var progress: Double
            /// The leg's arrival (INV-01).
            var chronometer: Int?
        }

        /// The ride screen's hero (S1c): the frame's arrival with its label and delay, the kicker, the countdown (the
        /// dock's rule) and, when the vehicle doesn't call at your stop, the words instead.
        struct Hero: Equatable {
            /// The leg's arrival (INV-01); nil when not calling or not known.
            var arrival: Int?
            /// The arrival's label (SPEC 4.2): "on time" only for a live time; nil: no arrival.
            var label: String?
            /// Minutes late, only from a live, last live or late time.
            var delay: Int?
            /// "3 min late", "2 min early", "on time" (live only); nil: nothing to say.
            var delayWords: String?
            /// "You’re on", "Checking which train/bus", "You picked"; nil before a vehicle is known (the screen's words).
            var kicker: String?
            var countdown: RideAhead.Countdown?
            /// The vehicle calls at your stop (or at the stop picked instead).
            var calling: Bool
            /// Not calling: "This train doesn’t stop at Eindhoven", "This train ends at 's-Hertogenbosch today".
            var words: String?
            /// How the vehicle is known (`frame.ride.vehicle.how`: gps, live, timetable, hand, location; nil: none yet).
            var how: String?
        }

        /// The current tab of the ride tabs (S1c): the frame's arrival, scheduled time, delay and label.
        struct Tab: Equatable {
            var arrival: Int?
            var scheduled: Int?
            var label: String?
            /// The frame's kicker (the tab's header words; nil before a vehicle is known).
            var kicker: String?
            var delay: Int?
            /// A last live time (the label's words then say "last known").
            var stale: Bool
            var calling: Bool
            /// Your stop's short name; nil when the vehicle doesn't call there.
            var to: String?
        }

        /// What the live-bus sheet prints for one vehicle at your stop (S1c, live-11; vectors `bus` `sheet`).
        struct Sheet: Equatable {
            /// The vehicle's trip id.
            var key: String
            /// The time it prints there.
            var at: Int?
            /// That time is the vehicle's own live answer.
            var live: Bool
            /// Its minutes against the timetable there.
            var delayMin: Int?
            /// (iOS host) The sheet's stop, when the host knows it: the ride's own time is shown only at the ride's own
            /// stop (its key, else its station name). Nil: not said (the shared vectors), so the key alone decides.
            var stopKey: String?
            var stopName: String?

            init(key: String, at: Int?, live: Bool, delayMin: Int?, stopKey: String? = nil, stopName: String? = nil) {
                self.key = key
                self.at = at
                self.live = live
                self.delayMin = delayMin
                self.stopKey = stopKey
                self.stopName = stopName
            }
        }

        /// The live-bus sheet's line at your stop (S1c): the time, its label (SPEC 4.2) and the kicker (the frame's for
        /// the ride's own vehicle; nil otherwise), with the words and minutes the sheet prints.
        struct Bus: Equatable {
            /// The sheet shows the ride's own vehicle (at the ride's own stop): the frame's time and label.
            var own: Bool
            var arrival: Int?
            var label: String?
            var kicker: String?
            /// Minutes late, only from a live, last live or late time.
            var delay: Int?
            /// "3 min late", "2 min early", "on time" (live only); nil: nothing to say.
            var words: String?
        }

        /// Friends and the live link, the leg you're on (S1c; S3a adds the change and the trip end).
        struct Share: Equatable {
            /// Your stop's short name; nil when the vehicle doesn't call there.
            var to: String?
            var eta: Int?
            /// Minutes late (negative: early): from a live time, or a last live or late one that is not 0; nil otherwise.
            var late: Int?
            /// What the live link's page gets (0: "on time", only from a live time; it shows no "early"): `late` when
            /// 1 or more (at most 600), 0 for a live time at or before its timetable, else nil.
            var pageLate: Int?
        }

        /// Each surface's leg arrival (INV-01): they all show the frame's.
        struct Shown: Equatable {
            /// The surfaces INV-01 looks at (the shared vectors' `shown` keys).
            enum Surface: String, CaseIterable, Sendable {
                case dockRide, activity, notification, rideHero, tab, friends, liveLink
            }

            var dockRide: Int?
            var activity: Int?
            var notification: Int?
            /// (S1c) the ride screen's hero, the current tab, friends and the live link.
            var rideHero: Int?
            var tab: Int?
            var friends: Int?
            var liveLink: Int?
            /// The surfaces that were looked at; INV-01 checks only these (a vector case may name a few).
            var named: Set<Surface>

            init(dockRide: Int? = nil, activity: Int? = nil, notification: Int? = nil, rideHero: Int? = nil,
                 tab: Int? = nil, friends: Int? = nil, liveLink: Int? = nil,
                 named: Set<Surface> = Set(Surface.allCases)) {
                self.dockRide = dockRide
                self.activity = activity
                self.notification = notification
                self.rideHero = rideHero
                self.tab = tab
                self.friends = friends
                self.liveLink = liveLink
                self.named = named
            }

            /// One surface's leg arrival.
            func at(_ s: Surface) -> Int? {
                switch s {
                case .dockRide: return dockRide
                case .activity: return activity
                case .notification: return notification
                case .rideHero: return rideHero
                case .tab: return tab
                case .friends: return friends
                case .liveLink: return liveLink
                }
            }

            /// The same values on `surfaces` only (the others left out).
            func only(_ surfaces: Set<Surface>) -> Shown {
                func pick(_ s: Surface) -> Int? { surfaces.contains(s) ? at(s) : nil }
                return Shown(dockRide: pick(.dockRide), activity: pick(.activity), notification: pick(.notification),
                             rideHero: pick(.rideHero), tab: pick(.tab), friends: pick(.friends),
                             liveLink: pick(.liveLink), named: surfaces)
            }
        }

        /// The dock's ride row: the frame's dock title; the minutes (`RideAhead.countdown`) to the frame's arrival,
        /// else the metres; the next stop. Not calling: no countdown, only "Next stop X". Waiting to board: no countdown
        /// and no next stop (as on main). `stopName`: the host's display form of a stop's name.
        static func dockRide(_ f: Frame, now: Double, stopName: (String) -> String = { $0 }) -> DockRide? {
            guard let r = f.ride else { return nil }
            let boarding: Bool = r.phase == .boarding
            let calling: Bool = r.to.calls != .no
            var c: RideAhead.Countdown?
            if calling && !boarding {
                c = RideAhead.countdown(eta: r.arrival.map { Date(timeIntervalSince1970: Double($0.at)) },
                                        metres: r.metres.map { Double($0) }, now: Date(timeIntervalSince1970: now))
            }
            let next: String? = boarding ? nil : r.nextStop.map { stopName($0.name) }
            let yours: Bool = calling && nextIsYours(r)
            let arrive: String? = calling ? r.arrival.map { TC.Num.hhmm(Double($0.at), r.tz) } : nil
            let detail: String = RideBar.detail(next: next, yours: yours, countdown: c, arrive: arrive)
            return DockRide(title: r.dockTitle, countdown: c, detail: detail, next: next, yours: yours, arrival: r.arrival?.at)
        }

        /// The next stop is your stop, by the frame alone: its time is the arrival's, or it has your stop's station
        /// name (the ride screen's own test without the coordinates; S4's rows replace it).
        static func nextIsYours(_ r: RideFrame) -> Bool {
            guard let n = r.nextStop else { return false }
            if let a = n.at, let b = r.arrival?.at, a == b { return true }
            let k: String = TrainRules.stationKey(n.name)
            return !k.isEmpty && k == TrainRules.stationKey(r.to.name)
        }

        /// The Live Activity: the lock title, your stop (none when the vehicle doesn't call there), the frame's arrival,
        /// distance and bar; while riding the next stop and the delay; the change only while the frame shows one
        /// (`legacyChange`: the legacy change line and its departure until S3a).
        static func activity(_ f: Frame, now: Double, legacyChange: (text: String?, leaves: Double?)?) -> Activity? {
            guard let r = f.ride else { return nil }
            let calling: Bool = r.to.calls != .no
            let riding: Bool = r.phase == .riding
            return Activity(legTitle: r.lockTitle, stopName: calling ? r.to.spoken : nil, arrival: r.arrival?.at,
                            distanceText: r.distanceText, progress: r.progress ?? 0, isTrain: r.vehicle.kind == .train,
                            next: riding ? r.nextStop?.name : nil, delay: riding ? delay(r.arrival) : nil,
                            changeText: r.showChange ? legacyChange?.text : nil,
                            changeLeaves: r.showChange ? legacyChange?.leaves.map { TC.Num.whole($0) } : nil)
        }

        /// The minutes late shown: only from a live, last live or late time.
        static func delay(_ a: TimeView?) -> Int? {
            guard let x = a, x.source == .live || x.source == .lastLive || x.source == .late else { return nil }
            return x.delayMin
        }

        /// "3 min late", "2 min early", "on time" (only from a live time); nil: nothing to say.
        static func delayWords(_ a: TimeView?) -> String? {
            guard let x = a else { return nil }
            return words(source: x.source, delay: x.delayMin)
        }

        /// The ride notification: the lock title; "Next: X" while riding; the delay's words; "last known HH:MM" for a
        /// last live time; "N to go" from the frame's metres; "there HH:MM" from its arrival.
        static func notification(_ f: Frame, now: Double) -> Notification? {
            guard let r = f.ride else { return nil }
            let a: TimeView? = r.arrival
            var parts: [String] = []
            if r.phase == .riding, let n = r.nextStop?.name { parts.append("Next: " + n) }
            if let w = delayWords(a) { parts.append(w) }
            if let x = a, x.stale, let asOf = x.asOf { parts.append("last known " + TC.Num.hhmm(Double(asOf), r.tz)) }
            if let d = r.distanceText { parts.append(d + " to go") }
            if let x = a { parts.append("there " + TC.Num.hhmm(Double(x.at), r.tz)) }
            return Notification(title: r.lockTitle, parts: parts, text: parts.joined(separator: " · "),
                                progress: r.progress ?? 0, chronometer: a?.at)
        }

        /// What each surface shows as the leg's arrival (INV-01).
        static func shown(_ f: Frame, now: Double) -> Shown {
            Shown(dockRide: dockRide(f, now: now)?.arrival, activity: activity(f, now: now, legacyChange: nil)?.arrival,
                  notification: notification(f, now: now)?.chronometer, rideHero: rideHero(f, now: now)?.arrival,
                  tab: tab(f)?.arrival, friends: friends(f)?.eta, liveLink: liveLink(f)?.eta)
        }

        // MARK: S1c

        /// The vehicle doesn't call at your stop and no other stop was picked (a cut included).
        static func notCalling(_ r: RideFrame) -> Bool {
            r.to.calls == .no && !r.to.offPlan
        }

        /// The ride screen's hero: the frame's arrival, label, delay and kicker; the countdown by the dock's rule (minutes
        /// to the arrival, else the metres; none while waiting to board or not calling); not calling: the words.
        static func rideHero(_ f: Frame, now: Double) -> Hero? {
            guard let r = f.ride else { return nil }
            let calling: Bool = !notCalling(r)
            let a: TimeView? = r.arrival
            var c: RideAhead.Countdown?
            if calling && r.phase != .boarding {
                c = RideAhead.countdown(eta: a.map { Date(timeIntervalSince1970: Double($0.at)) },
                                        metres: r.metres.map { Double($0) }, now: Date(timeIntervalSince1970: now))
            }
            return Hero(arrival: a?.at, label: a?.label, delay: delay(a), delayWords: delayWords(a), kicker: r.kicker,
                        countdown: c, calling: calling, words: calling ? nil : r.words, how: r.known ? r.vehicle.how : nil)
        }

        /// The current tab: the frame's arrival, scheduled time, delay and label (never the leg's own live flag).
        static func tab(_ f: Frame) -> Tab? {
            guard let r = f.ride else { return nil }
            let calling: Bool = !notCalling(r)
            let a: TimeView? = r.arrival
            return Tab(arrival: a?.at, scheduled: a?.scheduled, label: a?.label, kicker: r.kicker, delay: delay(a),
                       stale: a?.stale ?? false, calling: calling, to: calling ? r.to.short : nil)
        }

        /// The live-bus sheet's line at your stop (live-11): the ride's own vehicle shows the frame's time, label and
        /// kicker (the hero's); any other its own printed time, labelled as a live time when it is one ("on time" only
        /// then), else "timetable". iOS host: with the sheet's stop given, the frame's time only at the ride's own stop.
        static func bus(_ f: Frame, now: Double, sheet: Sheet) -> Bus {
            if let r = f.ride, r.vehicle.key == sheet.key, sameStop(r.to, sheet), let h = rideHero(f, now: now) {
                return Bus(own: true, arrival: h.arrival, label: h.label, kicker: h.kicker, delay: h.delay,
                           words: h.delayWords)
            }
            let d: Int = sheet.live ? (sheet.delayMin ?? 0) : 0
            let source: TimeView.Source = sheet.live ? .live : .timetable
            return Bus(own: false, arrival: sheet.at, label: Time.label(source, d), kicker: nil,
                       delay: sheet.live ? d : nil, words: words(source: source, delay: d))
        }

        /// The sheet's stop is the ride's target: not said (true); the same key; else the same station name.
        static func sameStop(_ to: RideFrame.To, _ s: Sheet) -> Bool {
            if let k = s.stopKey, !k.isEmpty, !to.key.isEmpty, k == to.key { return true }
            guard let n = s.stopName else { return s.stopKey == nil }
            let k: String = TrainRules.stationKey(n)
            return !k.isEmpty && (k == TrainRules.stationKey(to.name) || k == TrainRules.stationKey(to.short))
        }

        /// Friends, the leg you're on: your stop (none when the vehicle doesn't call there), the frame's arrival and how
        /// late (the share rule of 4.5).
        static func friends(_ f: Frame) -> Share? {
            guard let r = f.ride else { return nil }
            let a: TimeView? = r.arrival
            let late: Int? = shareLate(a)
            return Share(to: notCalling(r) ? nil : r.to.short, eta: a?.at, late: late,
                         pageLate: pageLate(late, live: a?.source == .live))
        }

        /// The live link, the leg you're on: as friends (4.5); the page gets `pageLate`.
        static func liveLink(_ f: Frame) -> Share? { friends(f) }

        /// (S6b, SPEC 4.12) The widget's docked-trip entry: `{tripKey, leaveAt, leaveWords, departure}` of the dock
        /// frame while docked with a leave clock; nil otherwise (the widget keeps its own plan).
        struct Widget: Equatable, Sendable {
            var tripKey: String
            var leaveAt: Int
            var leaveWords: String
            var departure: TimeView?
        }

        static func widget(_ f: Frame) -> Widget? {
            guard let d = f.dock, let k = d.tripKey, let la = d.leaveAt else { return nil }
            return Widget(tripKey: k, leaveAt: la, leaveWords: d.leaveWords ?? "", departure: d.departure)
        }

        /// (S6b, SPEC 3.5) GoPace.planWait's `leaveIn`: the dock's leave time less the frame's time (s; negative once
        /// it has passed); nil without a leave clock (the host keeps its own).
        static func planWait(_ f: Frame) -> Int? {
            guard let la = f.dock?.leaveAt else { return nil }
            return la - f.t
        }

        /// m: "Continue your trip" is offered this far from the leg's first stop without a confirmed vehicle (logs-13).
        static let resumeFar: Int = 500

        /// (S6b, logs-13, F17) "Continue your trip" after a ride ends: with a confirmed vehicle (known, and its `how` is
        /// gps or live: S1u) or more than 500 m from the leg's first stop (`fromBoardM`); nil without a ride frame.
        static func resume(_ f: Frame) -> Bool? {
            guard let r = f.ride else { return nil }
            let confirmed: Bool = r.known && (r.vehicle.how == "gps" || r.vehicle.how == "live")
            let far: Bool = (r.fromBoardM ?? 0) > resumeFar
            return confirmed || far
        }

        /// 4.5: minutes late from a live time; from a last live or late time only when not 0; nil otherwise.
        static func shareLate(_ a: TimeView?) -> Int? {
            guard let x = a, let d = x.delayMin else { return nil }
            switch x.source {
            case .live: return d
            case .lastLive, .late: return d != 0 ? d : nil
            default: return nil
            }
        }

        /// The live link page's minutes: 1 or more as they are (at most 600); 0 ("on time") only from a live time at or
        /// before its timetable; else nil (the page shows nothing).
        static func pageLate(_ late: Int?, live: Bool) -> Int? {
            guard let l = late else { return nil }
            if l >= 1 { return min(600, l) }
            return live ? 0 : nil
        }

        /// A delay's words by its source: "3 min late", "2 min early" from a live, last live or late time; "on time"
        /// only from a live one; nil otherwise.
        static func words(source: TimeView.Source, delay d: Int?) -> String? {
            guard let d, source == .live || source == .lastLive || source == .late else { return nil }
            if d >= 1 { return String(d) + " min late" }
            if d <= -1 { return String(-d) + " min early" }
            return source == .live ? "on time" : nil
        }

        /// The Live Activity's distance words (`Fmt.distance`'s rule on whole metres): "180 m", "4.2 km", "120 km".
        static func distanceText(_ m: Int) -> String {
            let x: Int = max(0, m)
            if x < 1000 { return String(TC.Num.whole(Double(x) / 10) * 10) + " m" }
            if x < 100_000 {
                let tenths: Int = TC.Num.whole(Double(x) / 100)
                return String(tenths / 10) + "." + String(tenths % 10) + " km"
            }
            return String(TC.Num.whole(Double(x) / 1000)) + " km"
        }

        // MARK: S3a: the next ride and the trip end (SPEC 3.6, 4.8, 4.9)

        /// The next ride every surface shows (INV-13): dep, label and arr only while counted down (pending, S3b also
        /// tight); every other call has words (S3a missed; S3b look out, maybe, cancelled, made).
        struct Next: Equatable {
            var key: String
            var line: String
            var kind: Kind
            var name: String
            var from: String?
            var dep: Int?
            var label: String?
            var arr: Int?
            var call: String
            var words: String?
        }

        /// Nil without a change, or when the change is not shown.
        static func next(_ f: Frame) -> Next? {
            guard let c = f.change, c.showChange else { return nil }
            let r: ChangeFrame.Ride = c.ride
            let counted: Bool = c.counted
            let dep: TimeView? = counted ? r.dep : nil
            return Next(key: r.key, line: r.line, kind: r.kind, name: r.name, from: r.from, dep: dep?.at,
                        label: dep?.label, arr: counted ? r.arr?.at : nil, call: c.call,
                        words: counted ? nil : Change.words(c))
        }

        /// "Then bus 9 at HH:MM from Stop B" for a counted-down next ride with a departure (no " from …" without a stop).
        static func nextText(_ f: Frame) -> String? {
            guard let n = next(f), let dep = n.dep, Change.counted(n.call) else { return nil }
            let tz: Int = f.change?.tz ?? 3600
            let from: String = n.from.map { " from " + $0 } ?? ""
            return "Then " + n.name + " at " + TC.Num.hhmm(Double(dep), tz) + from
        }

        /// The change section's words: the core's for a call with words, else the host's own; S1b's rule without a
        /// change.
        static func changeText(_ f: Frame, legacy: String?) -> String? {
            guard f.change != nil else { return f.ride?.showChange == true ? legacy : nil }
            guard let n = next(f) else { return nil }
            return n.words ?? legacy
        }

        /// The Live Activity's S3a part: the next line, the change words, the departure counted down (pending only)
        /// and the trip end at the last stop (station kind).
        struct ActivityS3a: Equatable {
            var nextText: String?
            var changeText: String?
            var changeLeaves: Int?
            var arrival: Int?
        }

        static func activityS3a(_ f: Frame, now: Double, legacyChangeText: String?) -> ActivityS3a {
            let n: Next? = next(f)
            let leaves: Int? = n.flatMap { Change.counted($0.call) ? $0.dep : nil }
            return ActivityS3a(nextText: nextText(f), changeText: changeText(f, legacy: legacyChangeText),
                               changeLeaves: leaves, arrival: f.trip?.end?.at)
        }

        /// (S4) The Live Activity's stop marks: where the stops along the way are on the track (0…1).
        struct ActivityS4: Equatable {
            var stops: [Double]
        }

        /// (S4, SPEC 3.6 LA `stops`, replaces `TripManager.stopMarks`) The frame's rows between where you got on and your
        /// stop (only when the ride calls at it, at least 3 rows): every one for a train (more than 6: 6 picked evenly);
        /// for a bus the first stop in each new town and the stations, at most 4. Each at its place along the road, else
        /// by its row time, else evenly; 3 decimals.
        static func activityS4(_ f: Frame) -> ActivityS4 {
            guard let r = f.ride else { return ActivityS4(stops: []) }
            return ActivityS4(stops: stopMarks(r))
        }

        static func stopMarks(_ r: RideFrame) -> [Double] {
            guard let rows = r.stops, r.to.calls == .yes, rows.count >= 3 else { return [] }
            let mid: [RideFrame.Stop] = Array(rows.dropFirst().dropLast())
            var pick: [RideFrame.Stop] = []
            if r.vehicle.kind == .train {
                pick = mid.count <= 6 ? mid : (0..<6).map { mid[$0 * (mid.count - 1) / 5] }
            } else {
                func town(_ n: String) -> String {
                    (n.components(separatedBy: ",").first ?? n).trimmingCharacters(in: .whitespacesAndNewlines)
                }
                var last: String = town(rows[0].name)
                for x in mid {
                    let tn: String = town(x.name)
                    if tn != last || x.name.lowercased().contains("station") {
                        pick.append(x)
                        last = tn
                    }
                }
                pick = Array(pick.prefix(4))
            }
            let a: RideFrame.Stop = rows[0], b: RideFrame.Stop = rows[rows.count - 1]
            var out: [Double] = []
            for (k, x) in pick.enumerated() {
                var fr: Double = Double(k + 1) / Double(pick.count + 1)
                if let ta = a.at, let tb = b.at, let tx = x.at, tb > ta {
                    fr = TC.Num.clamp(Double(tx - ta) / Double(tb - ta), 0, 1)
                }
                if let ma = a.m, let mb = b.m, let mx = x.m, mb > ma {
                    fr = TC.Num.clamp(Double(mx - ma) / Double(mb - ma), 0, 1)
                }
                out.append(Double(TC.Num.whole(fr * 1000)) / 1000)
            }
            return out
        }

        /// (S4, SPEC 3.6 "Stops, bar dots, Next:") The ride screen's stops from the frame's rows, never by the clock
        /// (ride-2, live-6): the rows still to come before the last (`next`, then `ahead`; the row where you got on is
        /// one while it is next, so the list starts where "Next:" says, as Android's `TravelScreens.ahead`), the last row
        /// (your stop; when the vehicle doesn't call there, its last call of the, maybe cut, list), the bar's dots for the
        /// rows to come after the first past `progress` (by road metres between the first and the last row, else by row
        /// time), and the first run of `runGap` or more with no stop from the vehicle's spot (`now`, kept within the rows'
        /// times) over the rows to come after the first to the last row (Android's `dots`, `longRun`).
        struct RideRows: Equatable {
            var ahead: [RideFrame.Stop]
            var last: RideFrame.Stop?
            var dots: [Double]
            var gap: Run?
        }

        /// A long run with no stop: from the row it starts at (nil: from where the vehicle is), to the row it ends at
        /// (nil: the last row), in whole minutes.
        struct Run: Equatable {
            var from: String?
            var to: String?
            var minutes: Int
        }

        /// s: a run this long with no stop is said under the bar (`RideStops.gapLabel`).
        static let runGap: Double = 600

        static func rideRows(_ f: Frame, progress: Double?, now: Double) -> RideRows? {
            guard let r = f.ride, let rows = r.stops, rows.count >= 2 else { return nil }
            let last: RideFrame.Stop = rows[rows.count - 1]
            let ahead: [RideFrame.Stop] = rows.dropLast().filter { $0.state == .next || $0.state == .ahead }
            // (S4 review) the bar's dots and its long run never count the first row, where you got on (Android's
            // `afterBoard`, `rows.drop(1)`)
            let after: [RideFrame.Stop] = rows.dropLast().dropFirst().filter { $0.state == .next || $0.state == .ahead }
            let first: RideFrame.Stop = rows[0]
            let endAt: Int? = r.to.calls == .yes ? (r.arrival?.at ?? last.at) : last.at
            var dots: [Double] = []
            for x in after {
                var fr: Double?
                if let ma = first.m, let mb = last.m, let mx = x.m, mb > ma {
                    fr = Double(mx - ma) / Double(mb - ma)
                } else if let ta = first.at, let tb = endAt, let tx = x.at, tb > ta {
                    fr = Double(tx - ta) / Double(tb - ta)
                }
                guard let v = fr else { continue }
                let c: Double = TC.Num.clamp(v, 0, 1)
                if let p = progress, c <= p { continue }
                dots.append(c)
            }
            return RideRows(ahead: ahead, last: last, dots: dots, gap: gap(after, first: first, endAt: endAt, now: now))
        }

        /// The first long run: from the vehicle's spot (`now`, no earlier than the first row's time and no later than
        /// the end) over the rows still to come with a time, to the end.
        static func gap(_ ahead: [RideFrame.Stop], first: RideFrame.Stop, endAt: Int?, now: Double) -> Run? {
            guard let end = endAt.map({ Double($0) }) else { return nil }
            let start: Double = first.at.map { Double($0) } ?? now
            guard end > start else { return nil }
            var prev: (name: String?, at: Double) = (nil, max(start, min(now, end)))
            var marks: [(name: String?, at: Double)] = ahead.compactMap { x in x.at.map { (name: x.name, at: Double($0)) } }
            marks.append((name: nil, at: end))
            for x in marks {
                if x.at - prev.at >= runGap {
                    return Run(from: prev.name, to: x.name, minutes: TC.Num.whole((x.at - prev.at) / 60))
                }
                prev = x
            }
            return nil
        }

        /// The ride notification's S3a part: the change line (as `changeText`) and the trip end at the door.
        struct NotificationS3a: Equatable {
            var change: String?
            var end: Int?
        }

        static func notificationS3a(_ f: Frame, now: Double, legacyChangeLine: String?) -> NotificationS3a {
            NotificationS3a(change: changeText(f, legacy: legacyChangeLine), end: f.trip?.doorEnd)
        }

        /// Friends, the live link and the tabs at a change: the next ride's departure (pending only) and the door end.
        struct End: Equatable {
            var dep: Int?
            var end: Int?
        }

        struct LegsS3a: Equatable {
            var friends: End
            var liveLink: End
            var tabs: End
        }

        static func legsS3a(_ f: Frame) -> LegsS3a {
            let n: Next? = next(f)
            let e = End(dep: n.flatMap { Change.counted($0.call) ? $0.dep : nil }, end: f.trip?.doorEnd)
            return LegsS3a(friends: e, liveLink: e, tabs: e)
        }

        /// INV-13's surfaces: each one's (key, dep) as these projections make them.
        struct Shown13: Equatable {
            var key: String?
            var dep: Int?
        }

        static func shown13(_ f: Frame) -> [String: Shown13] {
            let k: String? = next(f)?.key
            let a: ActivityS3a = activityS3a(f, now: Double(f.t), legacyChangeText: nil)
            let l: LegsS3a = legsS3a(f)
            return ["tab": Shown13(key: k, dep: l.tabs.dep), "activity": Shown13(key: k, dep: a.changeLeaves),
                    "notification": Shown13(key: k, dep: a.changeLeaves), "friends": Shown13(key: k, dep: l.friends.dep),
                    "liveLink": Shown13(key: k, dep: l.liveLink.dep)]
        }

        /// INV-36's surfaces: the activity the station end; the notification, friends, the live link and the tabs the
        /// door end.
        static func shown36(_ f: Frame) -> [String: Int?] {
            let a: ActivityS3a = activityS3a(f, now: Double(f.t), legacyChangeText: nil)
            let n: NotificationS3a = notificationS3a(f, now: Double(f.t), legacyChangeLine: nil)
            let l: LegsS3a = legsS3a(f)
            return ["activity": a.arrival, "notification": n.end, "friends": l.friends.end,
                    "liveLink": l.liveLink.end, "tabs": l.tabs.end]
        }
    }
}
