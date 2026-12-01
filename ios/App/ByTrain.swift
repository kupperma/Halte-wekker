import Foundation

/// (0.47.0, overhaul 3.1) Plan by train time in one level: Plan › When › "By train" lists the day's trains, a tap on one
/// plans the trip around it (`Planner.set`, the same as before) and docks it. A trip for later waits in the dock as
/// Picked until it is time to watch for it. Plain values, Foundation only (tested; the same rules on Android,
/// docs/bytrain-vectors.json).
enum ByTrain {
    /// One train: its first ride's trip id, its line ("IC"), when it leaves and when it gets there (seconds since 1970).
    struct Train: Equatable, Sendable {
        var id: String
        var line: String
        var dep: Double
        var arr: Double
    }

    /// The time a plan by train is made on: to school the arrival at the far station, home the departure from it
    /// (as `Planner.refresh` reads it).
    static func ref(_ t: Train, out: Bool) -> Double { out ? t.arr : t.dep }

    /// The day's trains as rows: the ones still to leave (one leaving within the minute stays), whose time falls in the
    /// day [`from`, `to`), each train once (the same first ride from another answer, or via a change, is a repeat),
    /// soonest first, at most `max`.
    static func rows(_ trains: [Train], out: Bool, now: Double, from: Double, to: Double, max: Int) -> [Train] {
        let sorted: [Train] = trains.sorted { a, b in
            if a.dep != b.dep { return a.dep < b.dep }
            if a.arr != b.arr { return a.arr < b.arr }
            return a.id < b.id
        }
        var seen = Set<String>()
        var out2: [Train] = []
        for t in sorted {
            guard t.dep > now - 60 else { continue }
            let r: Double = ref(t, out: out)
            guard r >= from, r < to else { continue }
            guard seen.insert(t.id).inserted else { continue }
            out2.append(t)
            if out2.count >= max { break }
        }
        return out2
    }

    /// Where to ask from: today from ten minutes ago (not before the day), another day from five in the morning.
    static func askAt(day: Int, now: Double, dayStart: Double) -> Double {
        if day == 0 { return Swift.max(now - 600, dayStart) }
        return dayStart + 5 * 3600
    }

    /// A planned trip in the dock: today as the dock says it ("Leave in 18 min", "Leave at 23:10"); another day with the
    /// day ("Leave at 06:31 · tomorrow").
    static func status(leave: Double, now: Double, time: String, day: String?) -> String {
        guard let d = day, !d.isEmpty else { return TripDock.leaveWords(leave: leave, now: now, time: time) }
        return "Leave at \(time) · \(d)"
    }

    /// The planned trip shows in the dock: not taken off it, and its first ride hasn't gone (as `TripDock.goneAfter`).
    static func shows(departure: Double, now: Double, hidden: Bool) -> Bool {
        !hidden && departure > now - TripDock.goneAfter
    }

    /// It is time to watch for the planned trip (the dock turns into Fastest trip made small): from 20 minutes before
    /// you leave until 5 minutes after its first ride left (as `GoPace.autoOpen`).
    static let watchLead: Double = 20 * 60
    static func watchesNow(leave: Double, departure: Double, now: Double) -> Bool {
        now > leave - watchLead && now < departure + 5 * 60
    }

    /// The list's head: "Trains to Breda · tomorrow", "Trains from Breda · today".
    static func title(out: Bool, far: String, day: String) -> String {
        "\(out ? "Trains to" : "Trains from") \(far) · \(day)"
    }

    /// A row read out: "IC 07:43 from Eindhoven, at Breda 08:28, Sam’s train".
    static func a11y(line: String, dep: String, from: String, arr: String, to: String, friend: String?) -> String {
        var s: String = "\(line) \(dep) from \(from), at \(to) \(arr)"
        if let f = friend, !f.isEmpty { s += ", \(f)’s train" }
        return s
    }
}
