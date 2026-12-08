import Foundation

/// (0.54.21) The time you're at your stop on the ride, reconciled with how far there still is to go. Plain values
/// (seconds since 1970, metres), so the rules are tested against docs/ride-eta-vectors.json (Android checks the same).
///
/// Why (8 December, bus 305 Veghel → Eindhoven): the ride's time at your stop was Transitous's (OpenOV's predicted
/// stop time), taken as it came. That prediction lets a late bus make its delay up ("catching up") and goes stale, so
/// at 10:10 it still said 10:09 while the bus was 4.2 km out at 23 km/h: the big number clamped to 0, the bar (by the
/// clock) was full, while the bus's own display said 10:15 and it got there around 10:19.
///
/// Now: the time can't be sooner than now plus the distance left over a realistic speed (the bus's recent moving speed
/// along its road, never slower than a floor, capped on the last city stretch), plus the stops still to come. Once the
/// prediction is clearly sooner than that, the later one shows, steadily.
enum RideEta {
    /// m/s: the speed it goes by is never under this (a stop at a light doesn't make it later)…
    static let busFloor: Double = 30 / 3.6
    static let trainFloor: Double = 60 / 3.6
    /// …nor over this.
    static let busCap: Double = 80 / 3.6
    static let trainCap: Double = 160 / 3.6
    /// The last stretch before your stop is in town: there it goes at most this fast.
    static let cityMetres: Double = 3000
    static let busCity: Double = 35 / 3.6
    static let trainCity: Double = 80 / 3.6
    /// s: each stop still to come before yours.
    static let busDwell: Double = 15
    static let trainDwell: Double = 30
    /// m: this close (along its road) it's at your stop: nothing left to go.
    static let atStop: Double = 50
    /// m: within this of your stop the big number says "Arriving" instead of 0 minutes; further, never 0.
    static let arrivingMetres: Double = 300
    /// s: the soonest time this much later than the prediction overrides it…
    static let showFrom: Double = 90
    /// …until it's less than this later again.
    static let showUntil: Double = 30
    /// s: a new soonest time replaces the one shown only when it moved this much (no jumping about).
    static let deadBand: Double = 45
    /// s: the recent moving speed is over this much of the ride…
    static let speedWindow: Double = 300
    /// …counting only the stretches it moved at this speed or more (m/s)…
    static let movingFrom: Double = 2
    /// …and only once it moved this long in that time (s).
    static let speedMinMoving: Double = 60

    /// One sample of the ride: at `t`, `remaining` metres along its road to your stop.
    struct Sample: Equatable, Sendable {
        var t: Double
        var remaining: Double
    }

    /// The recent average moving speed along its road (m/s): the metres it went over the time it was moving, in the
    /// last `speedWindow`. Nil: it hasn't moved long enough to say.
    static func speed(_ samples: [Sample], now: Double) -> Double? {
        let recent = samples.filter { $0.t >= now - speedWindow && $0.t <= now + 1 }.sorted { $0.t < $1.t }
        guard recent.count >= 2 else { return nil }
        var metres: Double = 0, secs: Double = 0
        for k in 1..<recent.count {
            let dt = recent[k].t - recent[k - 1].t
            let dm = recent[k - 1].remaining - recent[k].remaining
            guard dt > 0, dm > 0, dm / dt >= movingFrom else { continue }
            metres += dm; secs += dt
        }
        guard secs >= speedMinMoving else { return nil }
        return metres / secs
    }

    /// The least time (s) it takes to go `remaining` metres to your stop at `speed` (nil: the floor), with `stopsLeft`
    /// stops on the way.
    static func soonest(remaining: Double, speed: Double?, stopsLeft: Int, isTrain: Bool) -> Double {
        guard remaining.isFinite, remaining > atStop else { return 0 }
        let floor: Double = isTrain ? trainFloor : busFloor
        let cap: Double = isTrain ? trainCap : busCap
        let city: Double = isTrain ? trainCity : busCity
        let v: Double = min(cap, max(floor, speed ?? floor))
        let near: Double = min(remaining, cityMetres)
        let far: Double = remaining - near
        let dwell: Double = Double(max(0, stopsLeft)) * (isTrain ? trainDwell : busDwell)
        return far / v + near / min(v, city) + dwell
    }

    /// The time to show at your stop: the prediction, unless the soonest it can be there is clearly later. Steady: the
    /// soonest shows once it's `showFrom` later than the prediction, stays until it's less than `showUntil` later, and
    /// moves only by `deadBand` or more.
    struct Steady: Equatable, Sendable {
        private(set) var shown: Double?

        /// The time (s since 1970) to show now. `predicted`: the operator's (nil: none known, nothing to show);
        /// `soonest`: now plus `RideEta.soonest` (nil: no distance known).
        mutating func update(predicted: Double?, soonest: Double?) -> Double? {
            guard let p = predicted else { shown = nil; return nil }
            guard let s = soonest else { shown = nil; return p }
            let lead: Double = s - p
            if let was = shown {
                if lead < RideEta.showUntil { shown = nil; return p }
                if abs(s - was) >= RideEta.deadBand { shown = s }
            } else {
                guard lead >= RideEta.showFrom else { return p }
                shown = s
            }
            return max(shown ?? p, p)
        }

        /// The prediction is overridden right now.
        var overrides: Bool { shown != nil }
    }

    /// How far along the leg you are (0…1), by the distance along its road: `remaining` of `total`. Nil: not known.
    static func progress(remaining: Double?, total: Double?) -> Double? {
        guard let r = remaining, let t = total, r.isFinite, t.isFinite, t > 0 else { return nil }
        return min(1, max(0, 1 - r / t))
    }

    /// The field log's line when the reconciled time overrides the prediction:
    /// "eta · 10:19 over predicted 10:09 · 4200 m left · 30 km/h · 3 stops".
    static func log(shown: String, predicted: String, remaining: Double, speed: Double?, stopsLeft: Int) -> String {
        let kmh: String = speed.map { "\(Int(($0 * 3.6).rounded())) km/h" } ?? "no speed"
        return "eta · \(shown) over predicted \(predicted) · \(Int(remaining.rounded())) m left · \(kmh) · \(stopsLeft) stop\(stopsLeft == 1 ? "" : "s")"
    }
}
