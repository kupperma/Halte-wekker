import Foundation

/// The ride you chose in Plan, which Fastest trip then keeps as your trip (it doesn't swap in the fastest), and the
/// place you searched, which the home then keeps as where you're going until your school schedule takes over again.
/// Plain values (no stores, no SwiftUI), so the rules are tested.
enum ChosenRide {
    /// The option to hand to Fastest trip as chosen: the one you took, always. (night fix, plan-1) It was nil for the
    /// one Plan suggested ("Take the 07:46"), and Fastest trip then docked its own pick by another rule (`Risk.score`,
    /// a saved answer): another departure or another line. Nil: nothing taken.
    static func pinned(focused: String?, suggested: String?) -> String? {
        focused
    }

    /// (travel S5, SPEC 4.11, plan-7, dock-21) Which of `list` (each a trip's `TripKey`, `DoorTrip.key`) is the ride
    /// you chose: the one with the same key, the whole of it. It used to take one that only started with the same first
    /// ride (another itinerary: the dock swapped a via trip for another one with the same first ride). Nil: it isn’t there,
    /// and the ride you chose is kept as it was (a via trip the answers never hold) until its own times say it left.
    static func match(_ chosen: String, in list: [String]) -> Int? {
        guard !chosen.isEmpty else { return nil }
        return list.firstIndex(of: chosen)
    }

    /// (travel S5 fix) The docked trip as an answer has it. The trip with the same whole key (`match`) as it is; else,
    /// when an answer trip starts with the same first ride (the same `RideKey`: the planner now pairs that bus with
    /// another train, say a later one after the bus went late), the docked trip with that ride's times (`withFirst`):
    /// its rides after the first and its key stay. Nil: neither (it is kept as it was, and its own trip is asked).
    /// Without the second rule the first bus's live time froze while the dock held it (its Time to go too).
    static func asAnswered<T>(_ docked: T, in list: [T], key: (T) -> String, firstKey: (T) -> String,
                              withFirst: (T, T) -> T) -> T? {
        if let i = match(key(docked), in: list.map(key)) { return list[i] }
        let f: String = firstKey(docked)
        guard !f.isEmpty, let o = list.first(where: { firstKey($0) == f }) else { return nil }
        return withFirst(docked, o)
    }

    /// (travel S5 fix) The departure a docked first ride takes from its own trip's answer at its stop (`GoStore.want`):
    /// the stop's time whenever that answer's times are live and it differs from the one shown, or the shown one was
    /// not live; so a delay that drops back to 0 brings it back to its timetable time. Nil: nothing to change (no time
    /// there, or no live times in that answer: a timetable time never replaces what it has).
    static func ownDeparture(shown: Date, shownLive: Bool, stopLive: Bool, stopDeparture: Date?) -> Date? {
        guard stopLive, let d = stopDeparture else { return nil }
        return d != shown || !shownLive ? d : nil
    }

    /// Why the ride you chose went: Fastest trip then picks the fastest again, as without a choice. (travel S5) Only by
    /// its own times: missing from answers is no reason any more (a via trip is never in them, plan-7).
    enum Gone: String, Equatable {
        case cancelled      // it, or a ride of it, is cancelled
        case left           // it left (without you), by its own times
    }

    /// The short note it leaves on the screen (no notification: the switch itself tells you, as before).
    static func goneNote(_ g: Gone) -> String {
        switch g {
        case .cancelled: return "The ride you chose is cancelled: back to the fastest way."
        case .left: return "The ride you chose has left: back to the fastest way."
        }
    }

    /// A way that beats the one you chose outright: it leaves no earlier (give or take a minute) and gets you there at
    /// least two minutes sooner. Only that is told, once, as a note; your choice stays. (An earlier one you passed over
    /// in Plan isn't news.)
    static func beats(start: Date, end: Date, chosenStart: Date, chosenEnd: Date) -> Bool {
        start >= chosenStart.addingTimeInterval(-60) && end <= chosenEnd.addingTimeInterval(-120)
    }

    /// The other ways against the one you chose: "your pick", "same time", "+6 min", "4 min sooner".
    static func against(chosenEnd: Date, _ end: Date, isChosen: Bool) -> String {
        if isChosen { return "your pick" }
        let m = Int((end.timeIntervalSince(chosenEnd) / 60).rounded())
        if m == 0 { return "same time" }
        return m > 0 ? "+\(m) min" : "\(-m) min sooner"
    }
}

/// The home's destination (0.20.2): by your schedule (school or home, by the direction), or a place you picked
/// (searched in Plan, a recent one, one of your places). A picked place stays, across launches, until you change it or
/// until the next school window opens (the one in which Fastest trip opens by itself for your class): then it's back
/// to your schedule. School alarms, the trip that opens by itself and planned trips never use the picked place.
enum HomeDest {
    /// When the school window opens: the alarm, or 45 minutes before you leave, whichever is first (the start of
    /// `GoStore.schoolWindowOpen`). Nil: the school alarm is off, or there's no time to leave yet.
    static func windowStart(on: Bool, leave: Date?, alarm: Date?) -> Date? {
        guard on, let l = leave else { return nil }
        return min(l.addingTimeInterval(-45 * 60), alarm ?? l)
    }

    /// Is the place picked at `chosenAt` over? It is once the first school window that opens after the pick has
    /// opened. `until`: that window's start as last seen (kept, so a window that came while the app was closed still
    /// ends it); `windowStart`: the next window as known now (it follows a schedule that moved). Gives the `until` to
    /// keep. No school window known: the place stays until you change it.
    static func resolve(chosenAt: Date, until: Date?, windowStart: Date?, now: Date) -> (over: Bool, until: Date?) {
        if let u = until, now >= u { return (true, u) }
        var u = until
        if let w = windowStart, w > chosenAt { u = w }
        return (u.map { now >= $0 } ?? false, u)
    }

    /// The last few places you searched, for the destination chip: newest first, once each, without the ones that are
    /// one of your places already (within 150 m), at most `max`. Gives their ids.
    static func recents(_ list: [(id: String, lat: Double, lon: Double)], saved: [(lat: Double, lon: Double)], max: Int = 3) -> [String] {
        var out: [String] = []
        for r in list where !out.contains(r.id) {
            guard !saved.contains(where: { metres(r.lat, r.lon, $0.lat, $0.lon) < 150 }) else { continue }
            out.append(r.id)
            if out.count >= max { break }
        }
        return out
    }

    /// Roughly how far apart two spots are, in metres (fine for "the same place").
    static func metres(_ la1: Double, _ lo1: Double, _ la2: Double, _ lo2: Double) -> Double {
        let dy = (la2 - la1) * 111_320
        let dx = (lo2 - lo1) * 111_320 * cos((la1 + la2) / 2 * .pi / 180)
        return (dx * dx + dy * dy).squareRoot()
    }
}
