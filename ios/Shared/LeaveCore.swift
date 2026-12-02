import Foundation

// 0.42.18: when to walk out the door. The "Next leave" widget (home screen and lock screen) and the "Leave now"
// notification both go by these rules: the next ride of your commute leg (home to school in the morning, school to
// home later), the time to leave (its live departure, less your walk, less a small buffer), and the words. Plain values
// (Foundation only), shared by the app, the widget and the tests (`LeaveCoreTests`, docs/leave-busy-vectors.json;
// Android has the same rules: `widget/LeaveCore.kt`, `LeaveCoreTest`).

enum LeaveCore {
    /// One way to go: its first bus or train, and the walk to it from your door.
    struct Option: Equatable, Hashable, Codable, Sendable {
        let line: String            // "305", "IC", "SPR"
        let train: Bool
        let from: String            // the stop you get on at
        let departure: Date         // live when known, else planned
        let scheduled: Date
        let arrival: Date           // at the end of the leg
        let live: Bool
        let cancelled: Bool
        var walk: Int               // minutes from your door to the stop
        var tripId: String = ""

        /// Minutes late (negative: early); 0 without live times.
        var delay: Int {
            guard live else { return 0 }
            let s: Double = departure.timeIntervalSince(scheduled) / 60
            return Int(s.rounded())
        }
    }

    /// The buffer (minutes) on top of your walk, unless you set another: 0 to 10.
    static let defaultBuffer = 1
    static let maxBuffer = 10
    /// A leave time this far gone still counts (you may be on your way out).
    static let grace: TimeInterval = 60
    /// The widget's default: before this hour you go to school, from it home.
    static let switchHour = 12

    static func buffer(_ b: Int) -> Int { min(maxBuffer, max(0, b)) }

    /// To school (true) or home (false) at this minute of the day.
    static func toSchool(minute: Int, switchAt: Int) -> Bool { minute < switchAt }

    /// When to walk out the door: the departure, less the walk, less the buffer.
    static func leaveAt(_ o: Option, buffer b: Int) -> Date {
        let mins: Int = max(0, o.walk) + buffer(b)
        return o.departure.addingTimeInterval(-Double(mins) * 60)
    }

    /// The ride to take: of those not cancelled whose leave time hasn't gone (`grace`), the latest that still gets you
    /// there by `beThere` (with a minute's slack); with no be-there time, or none in time, the first you can still make.
    static func pick(_ options: [Option], now: Date, buffer b: Int, beThere: Date?) -> Option? {
        let open: [Option] = options
            .filter { !$0.cancelled && leaveAt($0, buffer: b).addingTimeInterval(grace) >= now }
            .sorted { $0.departure < $1.departure }
        if let by = beThere {
            let inTime: [Option] = open.filter { $0.arrival <= by.addingTimeInterval(60) }
            if let last = inTime.last { return last }
        }
        return open.first
    }

    /// The one after `o` (the medium widget's "Then 07:52").
    static func after(_ o: Option, in options: [Option]) -> Option? {
        options.filter { !$0.cancelled && $0.departure > o.departure }.min { $0.departure < $1.departure }
    }

    /// The moments the widget changes: now, and just after each leave time passes (the next ride shows then).
    static func changes(_ options: [Option], now: Date, buffer b: Int, until: Date, most: Int = 12) -> [Date] {
        var out: [Date] = [now]
        let times: [Date] = options.filter { !$0.cancelled }.map { leaveAt($0, buffer: b).addingTimeInterval(grace) }.sorted()
        for t in times where t > now && t < until && out.count < most {
            if let last = out.last, t.timeIntervalSince(last) < 20 { continue }
            out.append(t)
        }
        return out
    }

    // MARK: the words

    /// "bus 305", "IC", "SPR".
    static func what(_ o: Option) -> String { o.train ? o.line : "bus \(o.line)" }

    /// Minutes until you leave (0 when it's time).
    static func minutesLeft(_ o: Option, now: Date, buffer b: Int) -> Int {
        let s: Double = leaveAt(o, buffer: b).timeIntervalSince(now) / 60
        return max(0, Int(s.rounded(.up)))
    }

    /// "Leave now", "Leave in 6 min", "Leave 07:33" (an hour or more away).
    static func leaveText(_ o: Option, now: Date, buffer b: Int, hhmm: (Date) -> String) -> String {
        let m: Int = minutesLeft(o, now: now, buffer: b)
        if m <= 0 { return "Leave now" }
        if m < 60 { return "Leave in \(m) min" }
        return "Leave " + hhmm(leaveAt(o, buffer: b))
    }

    /// "+3 min", "1 min early", "On time", "Cancelled"; "" without live times.
    static func delayText(_ o: Option) -> String {
        if o.cancelled { return "Cancelled" }
        guard o.live else { return "" }
        let d: Int = o.delay
        if d > 0 { return "+\(d) min" }
        if d < 0 { return "\(-d) min early" }
        return "On time"
    }

    // MARK: the "Leave now" notification

    /// When it says "Leave now": the live departure, less your walk, less the buffer.
    static func pushAt(departure: Date, walk: Int, buffer b: Int) -> Date {
        let mins: Int = max(0, walk) + buffer(b)
        return departure.addingTimeInterval(-Double(mins) * 60)
    }

    /// Moved enough to set it again (a minute or more).
    static func moved(_ old: Date?, _ new: Date) -> Bool {
        guard let o = old else { return true }
        return abs(new.timeIntervalSince(o)) >= 60
    }

    /// "Leave now: bus 305 at 07:41" / "6 min walk to Veghel, Busstation · 3 min late".
    static func pushWords(_ o: Option, hhmm: (Date) -> String) -> (title: String, body: String) {
        var body: String = "\(max(0, o.walk)) min walk to \(o.from)"
        if o.delay > 0 { body += " · \(o.delay) min late" }
        return ("Leave now: \(what(o)) at \(hhmm(o.departure))", body)
    }

    /// The ride you'd take is cancelled: say so, and the next good one.
    static func cancelledWords(_ o: Option, next: Option?, buffer b: Int, hhmm: (Date) -> String) -> (title: String, body: String) {
        let title: String = "The \(what(o)) at \(hhmm(o.scheduled)) is cancelled"
        guard let n = next else { return (title, "No other way found just now. Open Haltewekker to look again.") }
        return (title, "Next: \(what(n)) at \(hhmm(n.departure)) · leave \(hhmm(leaveAt(n, buffer: b)))")
    }

    // MARK: Transitous's planner (the widget asks it itself)

    static func planURL(from: String, to: String, at: Date, count: Int = 5) -> URL? {
        var c = URLComponents(string: StopBoardCore.base + "/v5/plan")
        c?.queryItems = [.init(name: "fromPlace", value: from), .init(name: "toPlace", value: to),
                         .init(name: "time", value: StopBoardCore.isoString(at)),
                         .init(name: "numItineraries", value: String(count)), .init(name: "maxTransfers", value: "3"),
                         .init(name: "detailedTransfers", value: "false"), .init(name: "detailedLegs", value: "false")]
        return c?.url
    }

    /// The planner's answer (`/v5/plan`) as options: each way's first bus or train, and when it gets you to the end.
    /// `walk`: the walk to its first stop (the planner goes from stop to stop here); nil (0.42.19: from an address or a
    /// place) the planner's own walk, from the start of the way to its first bus or train. `toDoor`: it ends at an
    /// address or a place, so the arrival is the way's end (the walk there included).
    static func parsePlan(_ data: Data, walk: Int?, toDoor: Bool = false) -> [Option] {
        guard let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let its = j["itineraries"] as? [[String: Any]] else { return [] }
        var out: [Option] = []
        for it in its {
            if let o = option(it, walk: walk, toDoor: toDoor) { out.append(o) }
        }
        return out.sorted { $0.departure < $1.departure }
    }

    /// The planner's walk to the first ride: from the way's start to its departure, in whole minutes (rounded).
    static func walkMinutes(start: Date?, departure: Date) -> Int {
        guard let s = start else { return 0 }
        let m: Double = departure.timeIntervalSince(s) / 60
        return min(90, max(0, Int(m.rounded())))
    }

    private static func option(_ it: [String: Any], walk: Int?, toDoor: Bool) -> Option? {
        let legs: [[String: Any]] = (it["legs"] as? [[String: Any]]) ?? []
        let rides: [[String: Any]] = legs.filter { l in
            let m: String = (l["mode"] as? String) ?? ""
            let a: Double = StopBoardCore.date(l["startTime"])?.timeIntervalSince1970 ?? 0
            let b: Double = StopBoardCore.date(l["endTime"])?.timeIntervalSince1970 ?? a
            let f: String? = (l["from"] as? [String: Any])?["stopId"] as? String
            let t: String? = (l["to"] as? [String: Any])?["stopId"] as? String
            return LineLabel.isRide(mode: m, start: a, end: b, fromId: f, toId: t)
        }
        guard let l = rides.first, let last = rides.last else { return nil }
        guard let dep = StopBoardCore.date(l["startTime"]) else { return nil }
        let rideEnd: Date? = StopBoardCore.date(last["endTime"])
        let wayEnd: Date? = StopBoardCore.date(it["endTime"])
        let arr: Date = (toDoor ? (wayEnd ?? rideEnd) : (rideEnd ?? wayEnd)) ?? dep
        let w: Int = walk ?? walkMinutes(start: StopBoardCore.date(it["startTime"]), departure: dep)
        let mode: String = (l["mode"] as? String) ?? "BUS"
        let bus: Bool = mode.contains("BUS") || mode.contains("COACH") || mode.contains("TRAM") || mode.contains("SUBWAY") || mode.contains("METRO")
        // (0.52.3) never "?": `LineLabel.label`
        let label: String = LineLabel.label(l, mode: mode, train: !bus)
        let from: [String: Any] = (l["from"] as? [String: Any]) ?? [:]
        let cancelled: Bool = ((l["cancelled"] as? Bool) ?? false) || ((it["cancelled"] as? Bool) ?? false)
        return Option(line: label, train: !bus, from: (from["name"] as? String) ?? "",
                      departure: dep, scheduled: StopBoardCore.date(l["scheduledStartTime"]) ?? dep, arrival: arr,
                      live: (l["realTime"] as? Bool) ?? false, cancelled: cancelled, walk: w,
                      tripId: (l["tripId"] as? String) ?? "")
    }
}
