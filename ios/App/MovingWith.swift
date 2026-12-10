import Foundation

/// What moves with you by its own GPS, when your own fixes are too rough for the matcher (0.42.25). From the field
/// report of 30 November: on a train for 13 minutes at 45 to 75 km/h while Fastest trip watched, every look said
/// "moving 12–21 m/s · no candidates · held by no bus or train fits your gps". In a train the phone's fixes are often
/// 165 m or worse; the matcher only judges fixes under 150 m (`VehicleMatch.maxAccuracy`), so it asked for nothing and
/// found nothing, while NS knew where every train was. Now, with too few good fixes but moving like a bus or train
/// (`WaitStart.movingRule` on every fix, rough ones too):
/// - each vehicle near you with a fresh fix of its own (NS's trains by their number, OVapi's buses by their trip) is
///   judged against your newest fix: how far apart less your accuracy and the way you went since (`gap`), within
///   `trainReach` (a train) or `busReach` (a bus); going your way (their bearing, or from their fix before, against
///   yours over the last `window`: `minCos`); not standing while you go on at `goOnSpeed`;
/// - its cost is the gap in seconds at your speed (as the matcher's: seconds off), `unknownWay` more when either way
///   isn't known;
/// - when none fits, a line says why per source: "no candidates · ns 0 (3 far) · ovapi 0 (not asked) · transitous 4".
/// Plain values, tested against docs/moving-with-vectors.json (Android checks the same). Foundation only.
enum MovingWith {
    /// m: a train this far from you (less your accuracy and the way you went since its fix) still fits.
    static let trainReach: Double = 1000
    /// m: …a bus.
    static let busReach: Double = 500
    /// s: its own fix at most this old (`RealPositions.matchFresh`).
    static let fresh: TimeInterval = 90
    /// Going your way: the cosine between its bearing and yours at least this (60 degrees).
    static let minCos: Double = 0.5
    /// m: your fixes up to this poor still count.
    static let roughAccuracy: Double = 2000
    /// s of your fixes looked at.
    static let window: TimeInterval = 120
    /// m: your way is known once two fixes are this far apart, and further than both their accuracies.
    static let wayBaseline: Double = 200
    /// m: its fix before its newest says its way when this far apart.
    static let theirBaseline: Double = 50
    /// s more cost when either way isn't known.
    static let unknownWay: TimeInterval = 30
    /// m/s: standing (its own speed) while you go on this fast: not the one you're on.
    static let goOnSpeed: Double = 8
    static let standing: Double = 2
    /// m: (0.54.29) your newest fix worse than this judges no bus: a rough fix never starts a bus. Night fix of 9
    /// December: on IC 0517 (no GPS of its own) with fixes of ±1103 m, every bus within 2 km came out at 0 m, and the
    /// ride started on bus 3 by a tie-break. On a bus your fixes are good; a rough one is a train's.
    static let busAccuracy: Double = 150
    /// m: (0.54.29) at most this much of your accuracy is taken off the distance (a ±1 km fix doesn't put you next to
    /// everything within a km)…
    static let accuracyCap: Double = 300
    /// m: …and at most this much of the way you went since its fix.
    static let shiftCap: Double = 600
    /// s: (0.54.29) the best two this close: it can't tell them apart, so none (`settle`).
    static let tie: TimeInterval = 10

    /// A vehicle's own GPS fix (with the one before it, when the feed had one).
    struct Vehicle: Equatable, Sendable {
        let id: String
        let isTrain: Bool
        let point: GeoPoint
        let at: Date
        var bearing: Double? = nil
        var speed: Double? = nil
        var previous: GeoPoint? = nil
    }

    /// You, by your rough fixes: the newest, how fast and which way (nil: not known).
    struct You: Equatable, Sendable {
        let point: GeoPoint
        let at: Date
        let accuracy: Double
        let speed: Double
        let bearing: Double?
    }

    enum Miss: String, Error, Equatable, Sendable, CaseIterable {
        case old = "old fix", far, otherWay = "other way", standing, rough = "rough fix", tie = "can't tell"
    }

    struct Fit: Equatable, Sendable {
        let id: String
        let gap: Double             // m
        let cost: Double            // s
        let sameWay: Bool?          // nil: a way not known
        let gpsAge: TimeInterval
    }

    private static func usable(_ fixes: [Fix], now: Date) -> [Fix] {
        fixes.filter { f in
            f.accuracy.isFinite && f.accuracy >= 0 && f.accuracy < roughAccuracy
                && now.timeIntervalSince(f.t) <= window && f.t <= now.addingTimeInterval(5)
        }.sorted { $0.t < $1.t }
    }

    /// You by your fixes of the last `window`, rough ones too (nil: none). The speed is `WaitStart.moving`'s, or the
    /// newest fix's own when more; the way from the oldest fix far enough from the newest.
    static func you(_ fixes: [Fix], now: Date) -> You? {
        let list: [Fix] = usable(fixes, now: now)
        guard let last = list.last else { return nil }
        let moving: Double = WaitStart.moving(fixes, now: now).speed
        let own: Double = last.speed.isFinite && last.speed >= 0 ? last.speed : 0
        let speed: Double = max(moving, own)
        var way: Double?
        for f in list.dropLast() {
            let d: Double = Geo.metres(f.p, last.p)
            if d >= max(wayBaseline, f.accuracy + last.accuracy) { way = Geo.bearing(f.p, last.p); break }
        }
        return You(point: last.p, at: last.t, accuracy: last.accuracy, speed: max(0, speed), bearing: way)
    }

    /// Its way: its own bearing, else from its fix before.
    static func way(_ v: Vehicle) -> Double? {
        if let b = v.bearing, b.isFinite { return b }
        if let p = v.previous, Geo.metres(p, v.point) >= theirBaseline { return Geo.bearing(p, v.point) }
        return nil
    }

    static func cosine(_ a: Double, _ b: Double) -> Double { cos((a - b) * .pi / 180) }

    /// One vehicle against you.
    static func judge(_ v: Vehicle, you y: You, now: Date) -> Result<Fit, Miss> {
        let age: TimeInterval = now.timeIntervalSince(v.at)
        guard age <= fresh, age >= -30 else { return .failure(.old) }
        if !v.isTrain, !(y.accuracy >= 0 && y.accuracy <= busAccuracy) { return .failure(.rough) }
        let shift: Double = min(shiftCap, y.speed * abs(v.at.timeIntervalSince(y.at)))
        let slack: Double = min(accuracyCap, max(0, y.accuracy))
        let gap: Double = max(0, Geo.metres(y.point, v.point) - slack - shift)
        guard gap <= (v.isTrain ? trainReach : busReach) else { return .failure(.far) }
        let theirs: Double? = way(v)
        var same: Bool?
        if let a = theirs, let b = y.bearing {
            guard cosine(a, b) >= minCos else { return .failure(.otherWay) }
            same = true
        }
        if let s = v.speed, s.isFinite, s >= 0, s < standing, y.speed >= goOnSpeed { return .failure(.standing) }
        let cost: Double = gap / max(y.speed, 5) + (same == nil ? unknownWay : 0)
        return .success(Fit(id: v.id, gap: gap, cost: cost, sameWay: same, gpsAge: max(0, age)))
    }

    /// The ones that fit, the best first, and how many missed why.
    static func pick(_ vs: [Vehicle], you fixes: [Fix], now: Date) -> (fits: [Fit], misses: [Miss: Int]) {
        guard let y = you(fixes, now: now) else { return ([], [:]) }
        var fits: [Fit] = []
        var misses: [Miss: Int] = [:]
        for v in vs {
            switch judge(v, you: y, now: now) {
            case .success(let f): fits.append(f)
            case .failure(let m): misses[m, default: 0] += 1
            }
        }
        fits.sort { $0.cost < $1.cost || ($0.cost == $1.cost && $0.id < $1.id) }
        return (fits, misses)
    }

    /// (0.54.29) The fits (the best first) as the look may take them: none when the best two are within `tie` of each
    /// other (your fixes can't tell which one you're on), with how many it couldn't tell apart.
    static func settle(_ fits: [Fit]) -> (fits: [Fit], tied: Int) {
        let sorted: [Fit] = fits.sorted { $0.cost < $1.cost || ($0.cost == $1.cost && $0.id < $1.id) }
        guard sorted.count >= 2 else { return (sorted, 0) }
        let best: Double = sorted[0].cost
        let tied: Int = sorted.filter { $0.cost - best < tie }.count
        return tied >= 2 ? ([], tied) : (sorted, 0)
    }

    /// One source's part of the line: "ns 2", "ns 0 (3 far, 1 other way)", "ovapi 0 (not in)".
    static func part(_ name: String, count: Int, misses: [Miss: Int] = [:], why: String? = nil) -> String {
        var reasons: [String] = []
        if let w = why, !w.isEmpty { reasons.append(w) }
        for m in Miss.allCases { if let n = misses[m], n > 0 { reasons.append("\(n) \(m.rawValue)") } }
        return reasons.isEmpty ? "\(name) \(count)" : "\(name) \(count) (\(reasons.joined(separator: ", ")))"
    }

    /// The look's line when nothing fits: "no candidates · ns 0 (3 far) · ovapi 0 (not in) · transitous 0 (none near)".
    static func emptyLine(ns: String, ovapi: String, transitous: String) -> String {
        "no candidates · \(ns) · \(ovapi) · \(transitous)"
    }
}
