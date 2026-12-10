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

        /// Each surface's leg arrival (INV-01): they all show the frame's.
        struct Shown: Equatable {
            var dockRide: Int?
            var activity: Int?
            var notification: Int?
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
            guard let x = a, let d = delay(x) else { return nil }
            if d >= 1 { return String(d) + " min late" }
            if d <= -1 { return String(-d) + " min early" }
            return x.source == .live ? "on time" : nil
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
                  notification: notification(f, now: now)?.chronometer)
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
