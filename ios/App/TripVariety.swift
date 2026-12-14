import Foundation

/// (0.53.2) Plan's results show the other ways too, not five of the same bus. The planner (Transitous) answers its
/// Pareto set: from Veghel to BUas that's the 305 via Eindhoven every time, because a 306 via Den Bosch that leaves a
/// minute sooner and is there 11 min later never makes it in. So the results ask it once more by way of the last stop
/// of each other line at your first stop that heads your way (`vias`), and the chart's rows take the best trip, then
/// the best one of each first line, then the rest by when they're there (`pick`). Plain values, Foundation only
/// (tested; the same rules on Android, docs/trip-variety-vectors.json).
enum TripVariety {
    /// A trip's first line as said ("bus 305", "IC"); none without a ride.
    static func key(_ t: ResultsChart.Trip) -> String { t.legs.first.map(ResultsChart.word) ?? "" }

    private static func before(_ a: ResultsChart.Trip, _ b: ResultsChart.Trip, open: (ResultsChart.Trip) -> Bool) -> Bool {
        let oa: Int = open(a) ? 0 : 1
        let ob: Int = open(b) ? 0 : 1
        if oa != ob { return oa < ob }
        if a.arrive != b.arrive { return a.arrive < b.arrive }
        if a.depart != b.depart { return a.depart > b.depart }
        return a.id < b.id
    }

    /// At most `max` of `trips`: the best one (while you can catch it), then the soonest there of each first line, then
    /// the rest by when they're there (the ones you can still catch first); by when they leave.
    /// (travel S8a) `open`: whether a trip can still be taken, as the Plan frame says (`frame.plan`, INV-33); nil: the
    /// chart's own rule at `now` (the vectors' rows).
    static func pick(_ trips: [ResultsChart.Trip], now: Double, best: String?, max mx: Int,
                     open: ((ResultsChart.Trip) -> Bool)? = nil) -> [ResultsChart.Trip] {
        let can: (ResultsChart.Trip) -> Bool = open ?? { ResultsChart.catchable($0, now: now) }
        let order: [ResultsChart.Trip] = trips.sorted { before($0, $1, open: can) }
        var chosen: [ResultsChart.Trip] = []
        var keys = Set<String>()
        if mx > 0, let b = order.first(where: { $0.id == best && can($0) }) {
            chosen.append(b)
            keys.insert(key(b))
        }
        for t in order where chosen.count < mx && !keys.contains(key(t)) {
            chosen.append(t)
            keys.insert(key(t))
        }
        for t in order where chosen.count < mx && !chosen.contains(where: { $0.id == t.id }) {
            chosen.append(t)
        }
        return chosen.sorted { a, b in
            if a.depart != b.depart { return a.depart < b.depart }
            if a.arrive != b.arrive { return a.arrive < b.arrive }
            return a.id < b.id
        }
    }

    /// A departure at your first stop: its line and where it ends.
    struct Departure: Equatable {
        let line: String
        let toId: String
        let toLat: Double
        let toLon: Double
    }

    /// Metres between two points (haversine).
    static func distance(_ aLat: Double, _ aLon: Double, _ bLat: Double, _ bLon: Double) -> Double {
        let r: Double = 6_371_000
        let p1: Double = aLat * .pi / 180
        let p2: Double = bLat * .pi / 180
        let dp: Double = p2 - p1
        let dl: Double = (bLon - aLon) * .pi / 180
        let s1: Double = sin(dp / 2)
        let s2: Double = sin(dl / 2)
        let h: Double = s1 * s1 + cos(p1) * cos(p2) * s2 * s2
        return 2 * r * asin(min(1, h.squareRoot()))
    }

    /// The stops to ask the planner to go via (at most `max`, soonest line first): the last stops of the lines at your
    /// first stop that end a kilometre or more nearer where you're going (none that turn back or end within 2 km of
    /// you), not within 500 m of where a ride in the answer already takes you (`covered`), nor of one already picked.
    static func vias(_ deps: [Departure], fromLat: Double, fromLon: Double, toLat: Double, toLon: Double,
                     covered: [(lat: Double, lon: Double)], max mx: Int = 2) -> [String] {
        let d0: Double = distance(fromLat, fromLon, toLat, toLon)
        var out: [String] = []
        var pts: [(lat: Double, lon: Double)] = covered
        for d in deps where out.count < mx && !d.toId.isEmpty {
            if distance(d.toLat, d.toLon, fromLat, fromLon) < 2000 { continue }
            if distance(d.toLat, d.toLon, toLat, toLon) >= d0 - 1000 { continue }
            if pts.contains(where: { distance(d.toLat, d.toLon, $0.lat, $0.lon) < 500 }) { continue }
            out.append(d.toId)
            pts.append((d.toLat, d.toLon))
        }
        return out
    }
}
