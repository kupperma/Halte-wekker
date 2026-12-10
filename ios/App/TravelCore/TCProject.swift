import Foundation

extension TC {
    /// The projections (SPEC 3.6, 4.5): what each surface shows, as pure functions of the frame and `now`. The words come
    /// from the existing word functions (`RideBar`, `RideAhead`, `OwnCalls`), so their vectors stay valid. A surface on
    /// the frame computes none of these values itself (`LegacyReaderTests`). S1b: the dock's ride row, the Live
    /// Activity and (Android) the ride notification.
    enum Project {
        /// The dock's ride row (S1b): its title, the countdown, the detail line and what VoiceOver reads.
        struct DockRide: Equatable {
            var title: String
            var countdown: RideAhead.Countdown?
            var detail: String
            /// The next stop's name (nil: none, or waiting to board).
            var next: String?
            /// The next stop is your stop.
            var yours: Bool
            /// The leg's arrival (INV-01: `frame.ride.arrival.at`).
            var arrival: Int?
        }

        /// The Live Activity's ride values (S1b; S3a and S4 add theirs).
        struct Activity: Equatable {
            var legTitle: String
            /// Your stop's spoken name; nil when the vehicle doesn't call there.
            var stopName: String?
            /// The leg's arrival (INV-01).
            var legTo: Int?
            var distanceText: String?
            var progress: Double
            var isTrain: Bool
            var nextStop: String?
            /// Minutes late, only from a live, last live or late time.
            var delay: Int?
            /// The change ahead (the legacy values until S3a); nil when the frame shows no change.
            var changeText: String?
            var changeLeaves: Int?
        }

        /// The ride notification (S1b, Android): the title, its parts, the bar and the chronometer.
        struct Notification: Equatable {
            var title: String
            var parts: [String]
            var progress: Double
            /// The leg's arrival (INV-01).
            var chronometer: Int?
        }

        /// The dock's ride row: the frame's dock title; the minutes (`RideAhead.countdown`) to the frame's arrival,
        /// else the metres; the next stop. Not calling: no countdown, only "Next stop X". Waiting to board: no countdown
        /// and no next stop (as on main).
        static func dockRide(_ f: Frame, now: Double) -> DockRide? {
            guard let r = f.ride else { return nil }
            let boarding: Bool = r.phase == .boarding
            let calling: Bool = r.to.calls != .no
            let at: Double? = r.arrival.map { Double($0.at) }
            var c: RideAhead.Countdown?
            if calling && !boarding {
                c = RideAhead.countdown(eta: at.map { Date(timeIntervalSince1970: $0) }, metres: r.metres.map { Double($0) },
                                        now: Date(timeIntervalSince1970: now))
            }
            let next: String? = boarding ? nil : r.nextStop?.name
            let yours: Bool = calling && isYours(r)
            let arrive: String? = r.arrival.map { TC.Num.hhmm(Double($0.at), r.tz) }
            let detail: String = RideBar.detail(next: next, yours: yours, countdown: c, arrive: calling ? arrive : nil)
            return DockRide(title: r.dockTitle, countdown: c, detail: detail, next: next, yours: yours,
                            arrival: r.arrival?.at)
        }

        /// The next stop is your stop: its time is the arrival's, or its name is your stop's station.
        static func isYours(_ r: RideFrame) -> Bool {
            guard let n = r.nextStop else { return false }
            if let a = n.at, let b = r.arrival?.at, a == b { return true }
            let k: String = TrainRules.stationKey(n.name)
            return !k.isEmpty && k == TrainRules.stationKey(r.to.name)
        }

        /// The Live Activity while riding: the lock title, your stop (none when the vehicle doesn't call there), the
        /// frame's arrival, distance and bar, the kind, the next stop and the delay; the change only while the frame
        /// shows one (`legacyChange`: the legacy change line and its departure until S3a).
        static func activity(_ f: Frame, now: Double, legacyChange: (text: String?, leaves: Double?)?) -> Activity? {
            guard let r = f.ride else { return nil }
            let calling: Bool = r.to.calls != .no
            var delay: Int?
            if let a = r.arrival, a.source == .live || a.source == .lastLive || a.source == .late { delay = a.delayMin }
            let riding: Bool = r.phase == .riding
            let next: String? = riding ? r.nextStop?.name : nil
            let text: String? = r.showChange ? legacyChange?.text : nil
            let leaves: Double? = r.showChange ? legacyChange?.leaves : nil
            return Activity(legTitle: r.lockTitle, stopName: calling ? r.to.spoken : nil, legTo: r.arrival?.at,
                            distanceText: r.distanceText, progress: r.progress ?? 0,
                            isTrain: r.vehicle.kind == .train, nextStop: next, delay: riding ? delay : nil,
                            changeText: text, changeLeaves: leaves.map { TC.Num.whole($0) })
        }

        /// The ride notification (Android's surface, the same words on both platforms): the lock title; "Next: X"
        /// while riding; the delay's label; "N to go" from the frame's metres; "there HH:MM" from its arrival.
        static func notification(_ f: Frame, now: Double) -> Notification? {
            guard let r = f.ride else { return nil }
            var parts: [String] = []
            if r.phase == .riding, let n = r.nextStop?.name { parts.append("Next: " + n) }
            if let a = r.arrival, a.source == .live || a.source == .lastLive || a.source == .late, !a.label.isEmpty {
                parts.append(a.label)
            }
            if let d = r.distanceText { parts.append(d + " to go") }
            if let a = r.arrival { parts.append("there " + TC.Num.hhmm(Double(a.at), r.tz)) }
            return Notification(title: r.lockTitle, parts: parts, progress: r.progress ?? 0, chronometer: r.arrival?.at)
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
