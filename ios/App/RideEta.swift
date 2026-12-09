import Foundation

/// (0.54.21) The time you're at your stop on the ride, reconciled with how far there still is to go. Plain values
/// (seconds since 1970, metres), so the rules are tested against docs/ride-eta-vectors.json (Android checks the same).
///
/// Why (8 December, bus 305 Veghel → Eindhoven): the ride's time at your stop was Transitous's (OpenOV's predicted
/// stop time), taken as it came. That prediction lets a late bus make its delay up ("catching up") and goes stale, so
/// at 10:10 it still said 10:09 while the bus was 4.2 km out at 23 km/h: the big number clamped to 0, the bar (by the
/// clock) was full, while the bus's own display said 10:15 and it got there around 10:19.
///
/// Then (0.54.21): the time couldn't be sooner than now plus the distance left over a realistic speed (the bus's recent
/// moving speed along its road, never slower than a floor, capped on the last city stretch), plus the stops still to
/// come; once the prediction was clearly sooner than that, the later one showed, steadily.
///
/// (0.54.25) That only for a time that can't be (`impossible`): the order of trust is `Trust` (9 December, the 158).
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

    // MARK: (0.54.25) the order of trust

    /// Why (9 December, bus 158 Veghel → 's-Hertogenbosch CS, no live time from Transitous): at 08:50 the ride said
    /// "+11 min · There at 09:44 (was 09:33)" while OVapi had it 92 s late and the bus's own screen said 09:35. That
    /// was `soonest` overriding the timetable: 23.2 km of road over the 30 km/h floor (it went 27 km/h in Veghel) plus
    /// 31 stops at 15 s is 54 min, where the timetable's own 43 min for that stretch already holds every stop and
    /// 60–80 km/h between the villages. So the floor only ever corrects a time that can't be (`impossible`), and a
    /// delay is shown only when live data or the stops it passed late say so (`Pick.delay`).
    ///
    /// The order: a live time for this trip at your stop (Transitous's, else OVapi's trip updates), else the timetable,
    /// later by how late it passed its last stops (`Late`). The distance left moves that only when it's impossible:
    /// faster than this on average to your stop (m/s), or due while it's further than `arrivingMetres` away.
    static let busImpossible: Double = 100 / 3.6
    static let trainImpossible: Double = 200 / 3.6
    /// s: late at the stops it passed by less than this is on time (the timetable's whole minutes, a fix every 5 s).
    static let lateFrom: Double = 60
    /// m: a fix this far back along its road from the last one is a bad fix: it doesn't time a stop (a bus doesn't reverse).
    static let backSlack: Double = 100
    /// s: a stop passed between two looks this far apart at most is timed (further apart: when is a guess).
    static let crossGap: Double = 180
    /// s: the last look this old says nothing about which stop it's at now.
    static let lookFresh: Double = 120
    /// s: OVapi's trip update for your stop is asked this often on the ride (the feed itself at most once a minute for
    /// everyone, about 2 MB), and counts as live this long.
    static let ovEvery: Double = 120
    static let ovFresh: Double = 300

    /// Where the time shown comes from.
    enum Source: String, Sendable {
        case live           // a live time for this trip at your stop
        case late           // the timetable, later by how late it passed its last stops
        case timetable      // the timetable
        case physics        // the one it had can't be, by the distance left (`impossible`): `soonest`
    }

    /// A stop of the leg: `remaining` metres along its road to your stop, `scheduled` its timetable time (s since 1970).
    struct Stop: Equatable, Sendable {
        var remaining: Double
        var scheduled: Double
    }

    /// How late it is against the timetable by the stops it was seen to pass: when it got within `atStop` of one
    /// (between two looks at most `crossGap` apart, by the distance left at each), against that stop's time. A look
    /// further back along the road than the last (`backSlack`) is a bad fix: nothing is timed across it.
    struct Late: Equatable, Sendable {
        private(set) var last: Sample?
        /// s: how late it passed the last stop it was seen to pass (negative: early).
        private(set) var passed: Double?

        mutating func note(_ s: Sample, stops: [Stop]) {
            guard s.t.isFinite, s.remaining.isFinite else { return }
            guard let p = last else { last = s; return }
            guard s.t > p.t else { return }
            if s.remaining > p.remaining + RideEta.backSlack { last = nil; return }
            let r: Double = min(p.remaining, s.remaining)
            if s.t - p.t <= RideEta.crossGap, p.remaining > r {
                var best: Stop?
                var at: Double = 0
                for st in stops {
                    let mark: Double = st.remaining + RideEta.atStop
                    guard p.remaining > mark, r <= mark else { continue }
                    if let b = best, b.remaining <= st.remaining { continue }
                    let f: Double = (p.remaining - mark) / (p.remaining - r)
                    best = st
                    at = p.t + f * (s.t - p.t)
                }
                if let b = best { passed = at - b.scheduled }
            }
            last = Sample(t: s.t, remaining: r)
        }

        /// s late now: as it passed its last stop, and at least as late as the time of the next stop it hasn't reached
        /// yet that has gone by (it isn't there). Nil: nothing seen.
        func lateness(stops: [Stop], now: Double) -> Double? {
            var l: Double? = passed
            if let a = last, now - a.t <= RideEta.lookFresh {
                let ahead: [Stop] = stops.filter { $0.remaining < a.remaining - RideEta.atStop }
                if let n = ahead.max(by: { $0.remaining < $1.remaining }), now > n.scheduled {
                    l = max(l ?? 0, now - n.scheduled)
                }
            }
            return l
        }
    }

    /// It can't be at your stop by `eta`: due (or gone) while further than `arrivingMetres`, or only on average faster
    /// than `busImpossible` (`trainImpossible`). Never within `arrivingMetres`, never without a distance.
    static func impossible(eta: Double, now: Double, remaining: Double?, isTrain: Bool) -> Bool {
        guard let r = remaining, r.isFinite, r > arrivingMetres else { return false }
        let left: Double = eta - now
        guard left > 0 else { return true }
        return r / left > (isTrain ? trainImpossible : busImpossible)
    }

    /// The time by the order of trust, before the distance left: live, else the timetable later by `late` (when it's
    /// `lateFrom` or more), else the timetable. Nil: neither.
    static func base(live: Double?, scheduled: Double?, late: Double?) -> (eta: Double, source: Source)? {
        if let l = live { return (l, .live) }
        guard let s = scheduled else { return nil }
        if let x = late, x >= lateFrom { return (s + x, .late) }
        return (s, .timetable)
    }

    /// The time to show and where it comes from. `delay`: the minutes late to say ("+2"), only from live data or the
    /// stops it passed late; nil with the timetable or the distance left.
    struct Pick: Equatable, Sendable {
        let eta: Double
        let source: Source
        let delay: Int?
    }

    /// The time shown, steadily: the order of trust; the distance left (`soonest`, held by `Steady`) only while the
    /// trusted time is `impossible`.
    struct Trust: Equatable, Sendable {
        private(set) var steady = Steady()

        /// `live`: a live time at your stop; `scheduled`: the timetable's; `late`: `Late.lateness`; `remaining`,
        /// `speed`, `stopsLeft` as `soonest` takes them.
        mutating func update(now: Double, live: Double?, scheduled: Double?, late: Double?, remaining: Double?, speed: Double?,
                             stopsLeft: Int, isTrain: Bool) -> Pick? {
            guard let b = RideEta.base(live: live, scheduled: scheduled, late: late) else { steady = Steady(); return nil }
            var delay: Int?
            switch b.source {
            case .live: delay = scheduled.map { Int(((b.eta - $0) / 60).rounded()) }
            case .late: delay = late.map { Int(($0 / 60).rounded()) }
            case .timetable, .physics: delay = nil
            }
            guard let r = remaining, RideEta.impossible(eta: b.eta, now: now, remaining: r, isTrain: isTrain) else {
                steady = Steady()
                return Pick(eta: b.eta, source: b.source, delay: delay)
            }
            let soon: Double = now + RideEta.soonest(remaining: r, speed: speed, stopsLeft: stopsLeft, isTrain: isTrain)
            let shown: Double = steady.update(predicted: b.eta, soonest: soon) ?? b.eta
            guard steady.overrides else { return Pick(eta: b.eta, source: b.source, delay: delay) }
            return Pick(eta: shown, source: .physics, delay: nil)
        }
    }

    /// The field log's line when the time shown comes from somewhere else: "eta · 09:35 live (was timetable 09:33)".
    static func sourceLog(_ p: Pick, shown: String, was: Source?, wasShown: String?) -> String {
        var d: String = ""
        if let m = p.delay { d = m == 0 ? " · on time" : (m > 0 ? " · +\(m) min" : " · \(m) min") }
        var before: String = ""
        if let w = was {
            let at: String = wasShown.map { " " + $0 } ?? ""
            before = " (was " + w.rawValue + at + ")"
        }
        return "eta · " + shown + " " + p.source.rawValue + d + before
    }

    /// The field log's line when the reconciled time overrides the prediction:
    /// "eta · 10:19 over predicted 10:09 · 4200 m left · 30 km/h · 3 stops".
    static func log(shown: String, predicted: String, remaining: Double, speed: Double?, stopsLeft: Int) -> String {
        let kmh: String = speed.map { "\(Int(($0 * 3.6).rounded())) km/h" } ?? "no speed"
        return "eta · \(shown) over predicted \(predicted) · \(Int(remaining.rounded())) m left · \(kmh) · \(stopsLeft) stop\(stopsLeft == 1 ? "" : "s")"
    }

    // MARK: (0.54.26) one time for the leg on the whole ride screen

    /// Why (9 December, the IC 09:41 Den Bosch → Breda, leg 2 of 3, on 0.54.23): at 09:46 the big number and your stop's
    /// row said "31 min to Breda · there at 10:17" (the distance left over the train's recent 68 km/h out of Den Bosch,
    /// 0.54.21's `Steady` over the train's own 10:10), while the bar and the change row ("3 min to change", bus 1 at
    /// 10:13) went by 10:10. The trip's own end, Breda Nassausingel, is 10:17 too, so it looked like the two were mixed
    /// up. Now every part of the screen about the leg goes by one time (`leg`): the trusted one (`Trust`: it would be
    /// 10:10 there, 35 km in 24 min isn't impossible for a train), else the prediction for your stop; the trip's end
    /// only on the destination card (`destination`).
    struct Screen: Equatable, Sendable {
        var leg: Double?            // the big number and "there at", your stop's row, the bar's end, the change row
        var destination: Double?    // the destination card only
    }

    /// `trusted`: `Trust`'s time (nil: none yet); `legArrival`/`legTo`: the vehicle's own time at your stop, the plan's
    /// for the leg; `tripArrival`: when the whole trip gets there.
    static func screen(trusted: Double?, legArrival: Double?, legTo: Double?, tripArrival: Double?) -> Screen {
        Screen(leg: trusted ?? legArrival ?? legTo, destination: tripArrival)
    }
}
