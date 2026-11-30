import Foundation

/// Moving at bus or train speed, by your fixes (0.42.21). From the field report of 30 November: on a train from Den
/// Bosch past Kleinder-Liempde, Fastest trip went on saying "Go to Platform 6 · Boxtel, 37 min walk" for minutes. With
/// long to go before you leave, its GPS was rough (100 m, `GoGPS.coarse`); a rough fix in a train says speed 0 or
/// unknown, comes rarely and is often worse than 150 m, so every look said "moving 0 m/s 0 s · held by standing" and
/// the GPS stayed rough because you seemed to stand. Now:
/// - a step's speed is the GPS's own, or the distance's when that says more (`stepSpeed`: a rough fix's 0 isn't a stop);
/// - a long stretch counts too: two fixes `minBaseline` or more apart, as poor as `roughAccuracy`, whose distance less
///   both accuracies over the time is `railSpeed` (40 km/h) or more is a ride for that long (`stretch`);
/// - `suspect`: a fix's own speed or such a lower bound at `suspectSpeed` (29 km/h): the GPS goes to its best at once,
///   so the next half minute (`hold`) decides; it never stays rough while you might be on board;
/// - over `railOnly` (130 km/h) no bus goes: only a train fits (`kind`);
/// - none of the matcher's ones takes you on to your stops: one that heads your way still does (`heading`): its stops
///   ahead come at least `closerBy` nearer the goal than you are (an earlier train to the change, another line).
/// Plain values, tested against docs/vehicle-speed-vectors.json (Android checks the same). Foundation only.
enum VehicleSpeed {
    /// m/s: a fix's own speed or a lower bound this fast: suspected (the best GPS now).
    static let suspectSpeed: Double = 8
    /// m/s: a long stretch's lower bound this fast is riding a bus or train for that long.
    static let railSpeed: Double = 11
    /// m/s: no bus goes this fast: a train.
    static let railOnly: Double = 36
    /// s at bus speed before it's a ride (as `WaitStart.movingFor`).
    static let hold: TimeInterval = 30
    /// m: fixes up to this poor still bound the speed over a long stretch.
    static let roughAccuracy: Double = 2000
    /// m: a good fix.
    static let goodAccuracy: Double = 150
    /// m/s: faster than this between two fixes is a jump, not a ride.
    static let maxSpeed: Double = 70
    /// s: a long stretch is at least this long.
    static let minBaseline: TimeInterval = 30
    /// s of fixes `suspect` looks at.
    static let suspectWindow: TimeInterval = 180
    /// s: `suspect` needs at least this between two fixes.
    static let suspectStep: TimeInterval = 5
    /// m: a vehicle heads your way when its stops ahead come this much nearer the goal than you are (or `closerShare`).
    static let closerBy: Double = 2000
    static let closerShare: Double = 0.2

    /// What could carry you at that speed.
    enum Kind: String, Equatable, Sendable { case any, train }

    private static func ok(_ f: Fix, worst: Double) -> Bool {
        f.accuracy.isFinite && f.accuracy >= 0 && f.accuracy < worst
    }

    /// The least you can have gone between two fixes, per second: the distance less both accuracies over the time.
    /// Nil: no time between them, or faster than `maxSpeed` (a jump).
    static func lowerBound(_ a: Fix, _ b: Fix) -> Double? {
        let dt: TimeInterval = b.t.timeIntervalSince(a.t)
        guard dt > 0 else { return nil }
        let d: Double = Geo.metres(a.p, b.p)
        let accA: Double = max(0, a.accuracy), accB: Double = max(0, b.accuracy)
        let raw: Double = d / dt
        guard raw <= maxSpeed else { return nil }
        return max(0, (d - accA - accB) / dt)
    }

    /// The speed between two fixes: the GPS's own when it has one, but the distance's lower bound when that says more
    /// (a rough fix in a train says 0); with none, the distance over the time when that's more than their accuracy.
    static func stepSpeed(_ a: Fix, _ b: Fix) -> Double {
        let dt: TimeInterval = b.t.timeIntervalSince(a.t)
        guard dt > 0 else { return 0 }
        let d: Double = Geo.metres(a.p, b.p)
        if d / dt > maxSpeed { return 0 }
        if b.speed.isFinite && b.speed >= 0 {
            let low: Double = lowerBound(a, b) ?? 0
            return max(b.speed, low)
        }
        let acc: Double = max(a.accuracy, b.accuracy)
        return d > acc ? d / dt : 0
    }

    /// The longest stretch in the last `window` (two fixes `minBaseline` or more apart, as poor as `roughAccuracy`)
    /// whose lower bound is `railSpeed` or more: its seconds (0: none) and that speed.
    static func stretch(_ fixes: [Fix], now: Date, window: TimeInterval) -> (seconds: TimeInterval, speed: Double) {
        let list: [Fix] = fixes.filter { f in
            ok(f, worst: roughAccuracy) && now.timeIntervalSince(f.t) <= window && f.t <= now.addingTimeInterval(5)
        }.sorted { $0.t < $1.t }
        var best: (seconds: TimeInterval, speed: Double) = (0, 0)
        guard list.count >= 2 else { return best }
        for i in 0..<(list.count - 1) {
            for j in (i + 1)..<list.count {
                let dt: TimeInterval = list[j].t.timeIntervalSince(list[i].t)
                guard dt >= minBaseline, dt > best.seconds, let v = lowerBound(list[i], list[j]), v >= railSpeed else { continue }
                best = (dt, v)
            }
        }
        return best
    }

    /// Maybe on board: the newest good fix's own speed (of the last half minute), or a lower bound between two fixes of
    /// the last `suspectWindow`, at `suspectSpeed` or more. The GPS goes to its best for it.
    static func suspect(_ fixes: [Fix], now: Date) -> Bool {
        let list: [Fix] = fixes.filter { f in
            ok(f, worst: roughAccuracy) && now.timeIntervalSince(f.t) <= suspectWindow && f.t <= now.addingTimeInterval(5)
        }.sorted { $0.t < $1.t }
        if let g = list.last(where: { ok($0, worst: goodAccuracy) }), now.timeIntervalSince(g.t) <= 30,
           g.speed.isFinite, g.speed >= suspectSpeed {
            return true
        }
        guard list.count >= 2 else { return false }
        for i in 0..<(list.count - 1) {
            for j in (i + 1)..<list.count {
                let dt: TimeInterval = list[j].t.timeIntervalSince(list[i].t)
                guard dt >= suspectStep, let v = lowerBound(list[i], list[j]) else { continue }
                if v >= suspectSpeed { return true }
            }
        }
        return false
    }

    /// What could carry you: over `railOnly` (now, or over a long stretch) only a train.
    static func kind(speed: Double, stretchSpeed: Double) -> Kind {
        max(speed, stretchSpeed) >= railOnly ? .train : .any
    }

    /// A vehicle of this kind could be the one you're on.
    static func fits(_ k: Kind, isTrain: Bool) -> Bool { k == .any || isTrain }

    /// It heads your way: of its stops ahead (from the one nearest to you, or the next when you are past it; not one it
    /// passed more than 2 minutes ago), the nearest to `goal` is `closerBy` (or `closerShare` of the way) nearer to it
    /// than you are.
    static func heading(_ stops: [WaitStart.Stop], here: GeoPoint, goal: GeoPoint, now: Date) -> Bool {
        guard !stops.isEmpty else { return false }
        let mine: Double = Geo.metres(here, goal)
        var from: Int = stops.indices.min { Geo.metres(stops[$0].point, here) < Geo.metres(stops[$1].point, here) } ?? 0
        // past the nearest one already (nearer the next than it is): from the next
        if from + 1 < stops.count {
            let toNext: Double = Geo.metres(here, stops[from + 1].point)
            let gap: Double = Geo.metres(stops[from].point, stops[from + 1].point)
            if toNext < gap { from += 1 }
        }
        var nearest: Double = .infinity
        for i in from..<stops.count {
            if let t = stops[i].time, t < now.addingTimeInterval(-120) { continue }
            nearest = min(nearest, Geo.metres(stops[i].point, goal))
        }
        guard nearest.isFinite else { return false }
        let need: Double = min(closerBy, mine * closerShare)
        return mine - nearest >= max(need, 1)
    }

    /// None of the candidates about as good as the best takes you on: the best of them that heads your way (and isn't
    /// known not to). Nil: none.
    static func anyHeading(_ near: [WaitStart.Candidate]) -> WaitStart.Candidate? {
        near.first { $0.toward == true && $0.reaches != true }
    }

    /// "by speed · 52 km/h for 40 s": how the ride started, for the field log's `ride start` line.
    static func how(_ m: WaitStart.Moving, kind: Kind) -> String {
        let kmh: Int = Int((max(0, m.speed) * 3.6).rounded())
        let secs: Int = Int(m.seconds.rounded())
        return "by speed · \(kmh) km/h for \(secs) s" + (kind == .train ? " · train only" : "")
    }
}
