import Foundation

// 2026-12-09, a field report: "Ignatiusstraat is my stop". The trip to BUas got off the bus at Breda, Nassausingel
// (the planner's stop for the 0.21 school point), while St.Ignatiusstraat, one stop on, is the one you use. My stop is
// School's own stop to get off at (Settings › School & mornings › My stop): the stops near School are offered, and a
// trip whose last bus calls there gets off there when that's at most 2 min later than the planner's way. Only where
// you get off changes: the same buses, the planner's other rules as they were. Plain rules (Foundation only), tested
// in `MyStopTests` against docs/my-stop-vectors.json; Android has the same (`data/MyStop.kt`, `MyStopTest`).
enum MyStop {
    /// The stops offered: within this of the place (straight).
    static let near: Double = 600
    /// A trip to your stop may get you there this much later than the planner's way.
    static let slack: TimeInterval = 120
    /// A saved stop this far from the place isn't used (the place moved).
    static let keepWithin: Double = 1000
    /// A call within this of your stop is your stop (another id for it).
    static let sameStop: Double = 60
    /// Seven at most (Miller): one choice per name.
    static let most = 7

    /// Your stop: its name, every platform's id with that name near the place, and the nearest platform.
    struct Stop: Codable, Equatable, Hashable, Sendable {
        var name: String
        var ids: [String]
        var lat: Double
        var lon: Double

        var point: GeoPoint { GeoPoint(lat: lat, lon: lon) }

        // Postel: a stop without ids still reads.
        enum CodingKeys: String, CodingKey { case name, ids, lat, lon }
        init(name: String, ids: [String], lat: Double, lon: Double) { self.name = name; self.ids = ids; self.lat = lat; self.lon = lon }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try c.decode(String.self, forKey: .name)
            ids = (try? c.decode([String].self, forKey: .ids)) ?? []
            lat = try c.decode(Double.self, forKey: .lat)
            lon = try c.decode(Double.self, forKey: .lon)
        }
    }

    /// A stop near the place, as the map's stops give it.
    struct Near: Equatable, Sendable {
        var id: String
        var name: String
        var lat: Double
        var lon: Double
    }

    /// One choice: the stop, about how far it is to walk (metres along the streets, rounded to 10) and the minutes.
    struct Offer: Equatable, Sendable, Identifiable {
        var stop: Stop
        var metres: Int
        var walk: Int
        var id: String { stop.name }
    }

    private static func key(_ s: String) -> String { s.trimmingCharacters(in: .whitespaces).lowercased() }
    private static func round10(_ m: Double) -> Int { Int((m / 10).rounded()) * 10 }

    /// Minutes from a stop to the place (`HomeAlight`'s rule: straight times the streets, at your speed, up, ≥ 1).
    static func walkMinutes(_ a: GeoPoint, _ b: GeoPoint, speed: Double) -> Int { HomeAlight.walkMinutes(a, b, speed: speed) }

    /// The stops to offer: one per name (its nearest platform, with every platform's id), within `near` of the place,
    /// nearest first, `most` at most.
    static func offers(_ stops: [Near], place: GeoPoint, speed: Double) -> [Offer] {
        var order: [String] = []
        var groups: [String: [(m: Double, s: Near)]] = [:]
        for s in stops {
            let k: String = key(s.name)
            guard !k.isEmpty else { continue }
            if groups[k] == nil { order.append(k); groups[k] = [] }
            groups[k]?.append((Geo.metres(place, GeoPoint(lat: s.lat, lon: s.lon)), s))
        }
        var out: [(m: Double, name: String, offer: Offer)] = []
        for k in order {
            let g = (groups[k] ?? []).sorted { $0.m < $1.m }
            guard let best = g.first, best.m <= near else { continue }
            var ids: [String] = []
            for x in g where !x.s.id.isEmpty && !ids.contains(x.s.id) { ids.append(x.s.id) }
            let name: String = best.s.name.trimmingCharacters(in: .whitespaces)
            let stop = Stop(name: name, ids: ids, lat: best.s.lat, lon: best.s.lon)
            let walk: Int = walkMinutes(stop.point, place, speed: speed)
            out.append((best.m, name, Offer(stop: stop, metres: round10(best.m * HomeAlight.streets), walk: walk)))
        }
        out.sort { a, b in a.m != b.m ? a.m < b.m : a.name < b.name }
        return Array(out.prefix(most).map(\.offer))
    }

    /// Your saved stop while it's still near the place (nil: none, or the place moved away from it).
    static func usable(_ s: Stop?, place: GeoPoint) -> Stop? {
        guard let s, Geo.metres(s.point, place) <= keepWithin else { return nil }
        return s
    }

    /// A call is your stop: one of its ids, its name, or within `sameStop` of it.
    static func isMine(id: String, name: String, point: GeoPoint, _ s: Stop) -> Bool {
        if !id.isEmpty && s.ids.contains(id) { return true }
        let n: String = key(name)
        if !n.isEmpty && n == key(s.name) { return true }
        return Geo.metres(point, s.point) <= sameStop
    }

    /// Where to get off instead of the planner's `plannerTo`: your stop among the calls after you got on (`from`, the
    /// first with a time), when the planner's stop isn't it already, and only when that gets you to the place at most
    /// `slack` later than the planner's way (`plannerEnd`) and, arriving by a time, not after `latest`. With when
    /// you're there then. Nil: keep the planner's.
    static func pick(calls: [HomeAlight.Call], from: Int, plannerTo: Int, stop: Stop, place: GeoPoint, speed: Double,
                     plannerEnd: Date, latest: Date?) -> (index: Int, end: Date)? {
        guard from >= 0, from < calls.count else { return nil }
        func mine(_ c: HomeAlight.Call) -> Bool { isMine(id: c.id, name: c.name, point: c.point, stop) }
        guard let i = calls.indices.first(where: { $0 > from && calls[$0].arrival != nil && mine(calls[$0]) }), i != plannerTo else { return nil }
        if plannerTo >= 0, plannerTo < calls.count, mine(calls[plannerTo]) { return nil }
        guard let at = calls[i].arrival else { return nil }
        let end: Date = at.addingTimeInterval(Double(walkMinutes(calls[i].point, place, speed: speed)) * 60)
        guard end <= plannerEnd.addingTimeInterval(slack) else { return nil }
        if let l = latest, end > l { return nil }
        return (i, end)
    }

    /// A stop's own name, without its town ("Breda, St.Ignatiusstraat" → "St.Ignatiusstraat"); a station's stays whole.
    static func short(_ n: String) -> String {
        let t: String = n.trimmingCharacters(in: .whitespaces)
        guard let r = t.range(of: ", ") else { return t }
        let rest = String(t[r.upperBound...])
        return rest.lowercased().contains("station") ? t : rest
    }

    /// The trip's end on its card: the place and the stop together, "BUas" over "get off at St.Ignatiusstraat · 3 min
    /// walk" (`line`: the two in one, for VoiceOver). Without a place (or when it is the stop): the stop over "get off here".
    static func card(place: String?, stop: String, walk: Int) -> (title: String, sub: String, line: String) {
        let s: String = short(stop)
        let p: String = (place ?? "").trimmingCharacters(in: .whitespaces)
        let walked: String = walk > 0 ? " · \(walk) min walk" : ""
        let title: String
        let sub: String
        if !p.isEmpty && key(p) != key(stop) && key(p) != key(s) {
            title = p; sub = "get off at \(s)\(walked)"
        } else {
            title = stop.trimmingCharacters(in: .whitespaces); sub = "get off here\(walked)"
        }
        return (title, sub, "\(title) · \(sub)")
    }

    /// Which of your places a stop is near (the nearest within `near`), with how far: for the card when the screen
    /// doesn't know where the trip goes, and for the field log.
    static func placeAt(_ p: GeoPoint, places: [(name: String, point: GeoPoint)]) -> (name: String, metres: Double)? {
        var best: (name: String, metres: Double)? = nil
        for x in places {
            let m: Double = Geo.metres(p, x.point)
            if m <= near && (best == nil || m < best!.metres) { best = (x.name, m) }
        }
        return best
    }

    /// The field log's line at the start of a ride: the stop you get off at and how far it is from your place (its
    /// role, "School" or "Home"; never a coordinate). "dest · off at Breda, St.Ignatiusstraat · 120 m from School".
    static func logLine(stop: String, at p: GeoPoint, places: [(name: String, point: GeoPoint)]) -> String {
        let base: String = "dest · off at \(stop.trimmingCharacters(in: .whitespaces))"
        guard let b = placeAt(p, places: places) else { return base }
        return "\(base) · \(round10(b.metres)) m from \(b.name)"
    }

    /// The field log's line when a trip got off at your stop instead.
    static func switchLine(stop: String, walk: Int, was: String) -> String {
        "plan · off at \(stop.trimmingCharacters(in: .whitespaces)) (your stop, \(walk) min walk) instead of \(was.trimmingCharacters(in: .whitespaces))"
    }
}
