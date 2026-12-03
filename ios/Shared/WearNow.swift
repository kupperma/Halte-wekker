import Foundation

/// (0.52.x) What to wear's "Now": the trip you're on or about to take, before Out and Back. The current trip is, in this
/// order, the ride that's running, the trip in the dock (watched or Picked), else a planned trip that leaves within
/// about two hours (`soon`). The options are Now | Out | Back, only the ones there are (Out or Back drops out when it is
/// the Now trip), with the picker only for two or more. Pure (Foundation only): the app, the widget and the tests
/// (docs/wear-now-vectors.json, as Android's `WearNow`). Times are minutes after midnight.
enum WearNow {
    /// A planned trip counts as now when it leaves within this many minutes (or left at most `late` ago).
    static let soon: Int = 120
    static let late: Int = 5

    enum Source: String, Sendable { case ride, dock, planned }

    struct Candidate: Equatable, Sendable {
        var id: String
        var source: Source
        var leave: Int
        var end: Int
        var toHome: Bool
    }

    /// A ride shown under one option (enough to tell two the same).
    struct Ref: Equatable, Sendable {
        var id: String
        var toHome: Bool
        var leave: Int
    }

    enum Option: String, Sendable { case now = "Now", out = "Out", back = "Back" }

    /// The current trip: a running ride, then the dock (the sooner), then the soonest planned trip leaving within `soon`.
    /// One that has ended is not current.
    static func current(_ trips: [Candidate], now: Int) -> Candidate? {
        let open: [Candidate] = trips.filter { $0.end > now }
        if let r = open.first(where: { $0.source == .ride }) { return r }
        let docks: [Candidate] = open.filter { $0.source == .dock }
        if let d = docks.min(by: { $0.leave < $1.leave }) { return d }
        let planned: [Candidate] = open.filter { $0.source == .planned && $0.leave >= now - late && $0.leave <= now + soon }
        return planned.min { $0.leave < $1.leave }
    }

    /// The same ride twice: the same trip, or the same way within two minutes (planned again).
    static func same(_ a: Ref, _ b: Ref) -> Bool {
        a.id == b.id || (a.toHome == b.toHome && abs(a.leave - b.leave) <= 2)
    }

    /// The options there are, in the order Now | Out | Back; Out or Back drops out when it is the Now trip.
    static func options(now: Ref?, out: Ref?, back: Ref?) -> [Option] {
        var list: [Option] = []
        if now != nil { list.append(.now) }
        if let o = out, !(now.map { same($0, o) } ?? false) { list.append(.out) }
        if let b = back, !(now.map { same($0, b) } ?? false) { list.append(.back) }
        return list
    }

    /// The Now | Out | Back picker: only with two options or more (one is just the header line).
    static func picker(_ count: Int) -> Bool { count > 1 }

    /// "Now · on your way home · leave 20:49"; once you've left, "… · arrive 21:40".
    static func lead(toHome: Bool, dest: String, leave: Int, arrive: Int, now: Int) -> String {
        let way: String = toHome ? "on your way home" : (dest.isEmpty ? "on your way" : "on your way to \(dest)")
        let when: String = leave >= now ? "leave \(WearDay.clock(leave))" : "arrive \(WearDay.clock(arrive))"
        return "Now · \(way) · \(when)"
    }

    /// The part of a trip still ahead: from which ride (`legs` as departure and arrival), and where it starts. Not left
    /// yet: all of it, the walk too. On a ride: from that ride. Waiting at a change: from the ride before (so the wait
    /// shows). `walk` false: no walk to the first stop. `from == legs.count`: only the walk at the end is left.
    static func trim(legs: [(dep: Int, arr: Int)], start: Int, now: Int) -> (from: Int, start: Int, walk: Bool) {
        guard let f = legs.first, f.dep <= now else { return (0, start, true) }
        guard var i = legs.firstIndex(where: { $0.arr > now }) else { return (legs.count, now, false) }
        if i > 0 && legs[i].dep > now { i -= 1 }
        return (i, legs[i].dep, false)
    }
}
