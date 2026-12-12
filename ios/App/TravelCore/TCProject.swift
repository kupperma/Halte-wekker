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
            /// The change ahead; nil when the frame shows no change. (S3a) `changeLeaves` is the next ride's departure
            /// (`frame.change`, INV-13), never a missed ride's; the words are the host's change line.
            var changeText: String?
            var changeLeaves: Int?
            /// (S3a) "Then bus 1 at HH:MM from Stop B" (`frame.change`, INV-13); nil when the frame shows no change.
            var nextText: String? = nil
            /// (S3a) The trip end at the last stop (`frame.trip.end.at`, station kind, INV-36).
            var tripArrival: Int? = nil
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
            /// (S3a) The change line (`frame.change`, INV-13); nil when the frame shows no change.
            var change: String? = nil
            /// (S3a) The trip end at the door (`frame.trip.doorEnd`, INV-36).
            var tripEnd: Int? = nil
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
            /// (S3a) At a change, the next ride's departure (`frame.change`, INV-13; never a missed ride's).
            var dep: Int? = nil
            /// (S3a) The trip end at the door (`frame.trip.doorEnd`, INV-36).
            var end: Int? = nil
        }

        /// (S3a) Tab k+1 and the change footer: the next ride's line and times (`frame.change`, INV-13). A missed ride
        /// shows no time of its own (it is never counted down or offered); the rides offered instead follow.
        struct NextTab: Equatable {
            struct Offer: Equatable {
                var key: String
                var line: String
                var kind: Kind
                var dep: Int?
                var arr: Int?
            }

            var key: String
            var line: String
            var kind: Kind
            var from: String
            /// The departure shown: the next ride's own (live when fresh); nil for a missed ride.
            var dep: Int?
            var depScheduled: Int?
            var depLabel: String?
            /// Minutes late at the departure, only from a live, last live or late time.
            var delay: Int?
            var arr: Int?
            /// The departure shown is a live time.
            var live: Bool
            var cancelled: Bool
            var missed: Bool
            var planned: Bool
            var showChange: Bool
            /// The rides offered instead, in their order.
            var instead: [Offer]
        }

        /// (S3a) Each surface's next-ride departure (INV-13) and trip end (INV-36): what the projections show.
        struct ChangeShown: Equatable {
            /// The next ride's departure on the countdown surfaces: the Live Activity, friends, the live link.
            var activity: Int?
            var friends: Int?
            var liveLink: Int?
            /// Tab k+1's ride key and departure.
            var tabKey: String?
            var tab: Int?
            /// The trip end: the Live Activity's (station kind); the notification's, friends', the live link's (door).
            var activityEnd: Int?
            var notificationEnd: Int?
            var friendsEnd: Int?
            var liveLinkEnd: Int?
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
        /// (S3a) With a change part, the change shows by its rule and counts down to the next ride's departure only.
        static func activity(_ f: Frame, now: Double, legacyChange: (text: String?, leaves: Double?)?) -> Activity? {
            guard let r = f.ride else { return nil }
            let calling: Bool = r.to.calls != .no
            let riding: Bool = r.phase == .riding
            let show: Bool = f.change.map { $0.showChange } ?? r.showChange
            let leaves: Int?
            if let c = f.change {
                leaves = Change.leaves(c)
            } else {
                leaves = show ? legacyChange?.leaves.map { TC.Num.whole($0) } : nil
            }
            var a = Activity(legTitle: r.lockTitle, stopName: calling ? r.to.spoken : nil, arrival: r.arrival?.at,
                             distanceText: r.distanceText, progress: r.progress ?? 0, isTrain: r.vehicle.kind == .train,
                             next: riding ? r.nextStop?.name : nil, delay: riding ? delay(r.arrival) : nil,
                             changeText: show ? legacyChange?.text : nil, changeLeaves: leaves)
            a.nextText = f.change.flatMap(Change.nextText)
            a.tripArrival = f.trip?.end?.at
            return a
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
            var n = Notification(title: r.lockTitle, parts: parts, text: parts.joined(separator: " · "),
                                 progress: r.progress ?? 0, chronometer: a?.at)
            n.change = f.change.flatMap(Change.nextText)
            n.tripEnd = f.trip?.doorEnd
            return n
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
            var s = Share(to: notCalling(r) ? nil : r.to.short, eta: a?.at, late: late,
                          pageLate: pageLate(late, live: a?.source == .live))
            s.dep = f.change.flatMap(Change.leaves)
            s.end = f.trip?.doorEnd
            return s
        }

        /// (S3a) Tab k+1 and the change footer, from `frame.change` (INV-13); nil without a change part.
        static func nextTab(_ f: Frame) -> NextTab? {
            guard let c = f.change else { return nil }
            let r: ChangeFrame.Ride = c.ride
            let missed: Bool = c.call == .missed
            let d: TimeView? = missed ? nil : r.dep
            let offers: [NextTab.Offer] = c.instead.map {
                NextTab.Offer(key: $0.key, line: $0.line, kind: $0.kind, dep: $0.dep?.at, arr: $0.arr?.at)
            }
            let arr: Int? = missed ? nil : r.arr?.at
            return NextTab(key: r.key, line: r.line, kind: r.kind, from: r.from.short, dep: d?.at,
                           depScheduled: d?.scheduled, depLabel: d?.label, delay: delay(d), arr: arr,
                           live: d?.source == .live, cancelled: r.cancelled, missed: missed, planned: r.planned,
                           showChange: c.showChange, instead: offers)
        }

        /// (S3a) What each surface shows as the next ride's departure and the trip end (INV-13, INV-36).
        static func changeShown(_ f: Frame, now: Double) -> ChangeShown {
            let a: Activity? = activity(f, now: now, legacyChange: nil)
            let fr: Share? = friends(f)
            let ll: Share? = liveLink(f)
            let tab: NextTab? = nextTab(f)
            let n: Notification? = notification(f, now: now)
            return ChangeShown(activity: a?.changeLeaves, friends: fr?.dep, liveLink: ll?.dep, tabKey: tab?.key,
                               tab: tab?.dep, activityEnd: a?.tripArrival, notificationEnd: n?.tripEnd,
                               friendsEnd: fr?.end, liveLinkEnd: ll?.end)
        }

        /// The live link, the leg you're on: as friends (4.5); the page gets `pageLate`.
        static func liveLink(_ f: Frame) -> Share? { friends(f) }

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
    }
}
