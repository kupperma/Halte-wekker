import Foundation

/// Starting the ride by itself sooner, on the one you're on (0.43.2). From the field logs of 30 November, replayed with
/// `tools/replay --boarding` (the time from the first moment you were clearly on a bus or train to `ride start`):
/// - **A stop near, more legs after it** (`refuses`): on the planned bus 1 to a change 470 m on, "start bus 1" was
///   refused four times in two minutes ("its stop is where you are"), and on a bus to Breda station three times. That
///   rule (0.18.2) is for buses standing at a bus station while you walk among them: each new leg ended at once at the
///   stop you stood at. Moving now (100 m in the last 30 s) on a leg with more after it, the ride starts: it is at its
///   stop at once and the change takes over (the next leg's own start). The last leg near its stop, or not moving now:
///   refused as before.
/// - **The way it watched** (`way`): the planned bus, seen with you by its own GPS, was refused five times with "no way
///   on from it": the screen's best had gone (a refresh), so the way it watched wasn't among the ways on screen, and a
///   new plan from the bus found none. The way it watched rides it: that one.
/// - **On its route** (`onRoute`): a late 305 (9 minutes) had no GPS of its own and its times put it 4.5 km away, so
///   Transitous didn't list it near you; 76 s at 40 km/h said "no bus or train fits your gps". Moving like a bus,
///   from the planned ride's stop (where you started moving: within `fromWithin`), along its stops (each of your last
///   3 fixes within `routeOff` of the line through them, or 1.5 times the fix's accuracy) `alongMin` or more its way,
///   from `early` before its planned time to `late` after it, with nothing else fitting: the planned ride, after
///   `routeLooks` looks in a row (a car on the same road from the same stop at that time is rare, not impossible).
///   Buses only (a train's stops are stations far apart: their straight lines aren't its track).
/// Plain values, tested against docs/board-start-vectors.json (Android checks the same). Foundation only.
enum BoardStart {
    // MARK: a stop near, more legs after it

    /// m in `movingWindow` s: moving now (as `RideGuards.movingNow`).
    static let movingMetres: Double = RideGuards.movingMetres
    static let movingWindow: TimeInterval = RideGuards.movingWindow
    static let movingSpan: TimeInterval = RideGuards.movingSpan

    /// Moving now: 100 m or more between the first and the newest of your fixes of the last 30 s (under 150 m), once
    /// they span 20 s (`RideGuards.movingNow`).
    static func movingNow(_ fixes: [Fix], now: Date) -> Bool { RideGuards.movingNow(fixes, now: now) }

    /// A start by itself refused because the leg's stop is where you are (`RideGuards.startsAtItsStop`): not while you
    /// move now on a leg with more after it (`legsLeft`: this one and the ones after it).
    static func refuses(stopMetres d: Double?, accuracy: Double, legsLeft: Int, movingNow: Bool) -> Bool {
        guard RideGuards.startsAtItsStop(targetMetres: d, accuracy: accuracy) else { return false }
        return !(legsLeft > 1 && movingNow)
    }

    // MARK: the way it watched

    /// The way that rides `tripId`: one on screen, else the way it watched when that one rides it. Nil: none.
    static func way<T>(_ tripId: String, onScreen: [T], watched: T?, firstTrip: (T) -> String) -> T? {
        if let w = onScreen.first(where: { firstTrip($0) == tripId }) { return w }
        if let w = watched, firstTrip(w) == tripId { return w }
        return nil
    }

    // MARK: on its route

    /// m: each of your last fixes this near the line through its stops (or `accuracyFactor` times its accuracy).
    static let routeOff: Double = 200
    static let accuracyFactor: Double = 1.5
    /// m: where you started moving, this near the stop it leaves from.
    static let fromWithin: Double = 300
    /// m along its stops, its way, from where you started moving.
    static let alongMin: Double = 300
    /// s before its planned departure (an earlier one of its line, late) to s after it.
    static let early: TimeInterval = 15 * 60
    static let late: TimeInterval = 30 * 60
    /// Looks in a row (`WaitStart.needed` for one by its route).
    static let routeLooks: Int = 3
    /// s of fixes it looks at; at least `routeFixes` of them under 150 m.
    static let fixWindow: TimeInterval = 60
    static let routeFixes: Int = 3

    struct Route: Equatable, Sendable {
        let fits: Bool
        let why: String         // "fits", "not its time", "not from its stop", "off its route 260 m", …
        let along: Double       // m along its stops from where you started moving (0: not known)
    }

    /// Whether you move along the planned ride's stops from its stop at about its time (the caller has checked you
    /// move like a bus: `WaitStart.movingRule`). `stops`: its trip's stops in order; `from`: where the planned ride
    /// leaves; `started`: where you started moving (`WaitStart.startedMoving`).
    static func onRoute(stops: [GeoPoint], from: GeoPoint, departure: Date, started: GeoPoint?, fixes: [Fix], now: Date) -> Route {
        func no(_ why: String, _ along: Double = 0) -> Route { Route(fits: false, why: why, along: along) }
        let dt: TimeInterval = now.timeIntervalSince(departure)
        guard dt >= -early, dt <= late else { return no("not its time") }
        guard let s = started, Geo.metres(s, from) <= fromWithin else { return no("not from its stop") }
        guard let b = stops.indices.min(by: { Geo.metres(stops[$0], from) < Geo.metres(stops[$1], from) }) else { return no("no stops") }
        let path: [GeoPoint] = Array(stops[b...])
        guard path.count >= 2, Geo.length(path) > 0 else { return no("no stops") }
        let good: [Fix] = fixes.filter { f in
            f.accuracy >= 0 && f.accuracy < 150 && now.timeIntervalSince(f.t) <= fixWindow && f.t <= now.addingTimeInterval(5)
        }.sorted { $0.t < $1.t }
        guard good.count >= routeFixes else { return no("too few fixes") }
        let last: [Fix] = Array(good.suffix(routeFixes))
        var alongs: [Double] = []
        for f in last {
            guard let p = Geo.project(f.p, on: path) else { return no("no stops") }
            let limit: Double = max(routeOff, accuracyFactor * f.accuracy)
            if p.crossTrack > limit { return no("off its route \(Int((p.crossTrack / 10).rounded()) * 10) m") }
            alongs.append(p.along)
        }
        guard let first = alongs.first, let newest = alongs.last else { return no("too few fixes") }
        guard newest >= first - 50 else { return no("the other way") }
        let from0: Double = Geo.project(s, on: path)?.along ?? 0
        let along: Double = newest - from0
        guard along >= alongMin else { return no("\(Int(max(0, along).rounded())) m along it", along) }
        return Route(fits: true, why: "fits", along: along)
    }

    /// "by its route · 40 km/h for 34 s · 420 m along it": how the ride started, for the field log's `ride start` line.
    static func how(_ m: WaitStart.Moving, along: Double) -> String {
        let kmh: Int = Int((max(0, m.speed) * 3.6).rounded())
        let secs: Int = Int(m.seconds.rounded())
        let metres: Int = Int((max(0, along) / 10).rounded()) * 10
        return "by its route · \(kmh) km/h for \(secs) s · \(metres) m along it"
    }
}
