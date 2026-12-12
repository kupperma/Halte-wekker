import Foundation

extension TC {
    /// (S4) What the along part remembers (SPEC 3.3 `AlongMemory`): the vehicle key its rows belong to, the highest
    /// call index passed kept (INV-19: it never goes back within a key; `Along.keepPassed`) and whether a place (your
    /// own or the vehicle's metres) was ever known for the key. A new vehicle key starts it afresh (ride-10).
    struct AlongMemory: Equatable {
        var key: String?
        var passed: Int?
        var placed: Bool = false
    }

    /// (S4) Stops by where the vehicle is (SPEC 4.10; ride-2, live-1, live-6, ride-10, logs-6, ride-12, ride-14, live-18,
    /// live-20 rows): its place along its calls, the passed stops and the rows, the one metres series, and observed
    /// lateness against an early live time. Android's twin is travelcore/Along.kt; the shared rules are
    /// docs/travel/tc-along-vectors.json and tc-scenarios-s4.json.
    enum Along {
        /// m: a call this far behind the vehicle along its road is passed.
        static let passM: Double = 50
        /// s: by time, a call this long past its row time (scheduled + delay) is passed.
        static let passS: Double = 30
        /// m: once the vehicle moved this far from where you got on, that stop is passed (never "next").
        static let boardMoved: Double = 200
        /// s: the vehicle's own GPS anchor counts while at most this old (and at most `anchorSkew` ahead of the event).
        static let anchorFresh: Double = 90
        static let anchorSkew: Double = 60
        /// m, s: your own fix counts for the vehicle's place, and for "km to go", at most this rough and old.
        static let fixAcc: Double = 100
        static let fixAge: Double = 60
        /// m/s: a road reading that needs more than this is dropped (bus and every other kind; train).
        static let busMax: Double = 31
        static let trainMax: Double = 70
        /// m, s: a forward move (metres left going down) of more than `jumpM` in under `jumpS` is dropped.
        static let jumpM: Double = 500
        static let jumpS: Double = 10
        /// m, s: (S4 decision, F3) a move back (metres left going up) of more than `backM` within `backS` is dropped: on
        /// the road a vehicle doesn't drive back, that is a projection onto another part of it.
        static let backM: Double = 150
        static let backS: Double = 60
        /// s: observed lateness at the last two stops passed this much over the live delay beats the live time.
        static let lateOver: Double = 120
        /// s: a newer live time this close to the lateness seen is believed again.
        static let liveAgree: Double = 60
        /// s: straight metres are not shown within this long of road metres shown (ride-12).
        static let holdMetres: Double = 60
        /// s: (S4 review) two readings under this far apart are too close for a speed (the jump and back rules still hold).
        static let minDt: Double = 1
        /// The vehicle is confirmed (your own place along its road counts for it).
        static let youHow: Set<String> = ["gps", "live", "hand"]

        // MARK: the vehicle's place, the rows, the next stop

        /// The vehicle's metres along its road and where they come from, the first that applies: your own place on its
        /// road ("you": the ride calls at your stop, the vehicle is confirmed, the road is its own, the target call's
        /// metres are known, your fix at most 100 m rough and 60 s old, both said); its own GPS anchor at most 90 s old
        /// ("vehicle"); else none ("time").
        static func vehicleAlong(_ r: RideIn, vehicleKey: String, own: [RideIn.Call], to: RideFrame.To,
                                 t: Double) -> (metres: Double?, by: RideFrame.Along.By) {
            let roadOK: Bool = r.roadOwner == nil || r.roadOwner == vehicleKey
            let along: Double? = roadOK ? finite(r.alongM) : nil
            if to.calls == .yes, let i = to.index, i >= 0, i < own.count, let v = r.vehicle, youHow.contains(v.how),
               let a = along, let acc = finite(r.fixAcc), acc <= fixAcc, let age = finite(r.fixAge), age <= fixAge,
               let m = finite(own[i].alongM) {
                return (m - a, .you)
            }
            if let x = r.anchor, x.owner == vehicleKey, let m = finite(x.alongM), let at = finite(x.asOf) {
                let age: Double = t - at
                if age >= -anchorSkew, age <= anchorFresh { return (m, .vehicle) }
            }
            return (nil, .time)
        }

        /// The rows from where you got on (`board`) to the last row (your stop when the ride calls at it; else the last
        /// call of the, maybe cut, list) and the vehicle's place, or nil without the vehicle's own calls. Updates the
        /// kept passed index: never lower within the vehicle key (INV-19), afresh on a new key (ride-10), by
        /// `keepPassed`.
        static func rows(_ mem: inout AlongMemory, _ r: RideIn, vehicleKey: String, own: [RideIn.Call]?, board: Int,
                         to: RideFrame.To, arrival: TimeView?,
                         t: Double) -> (rows: [RideFrame.Stop], along: RideFrame.Along)? {
            guard let list = own else { return nil }
            let calling: Bool = to.calls == .yes
            let last: Int? = calling ? to.index : list.count - 1
            guard let n = last, n >= board, board >= 0, board < list.count, n < list.count else { return nil }
            let d: Double = Double(arrival?.delayMin ?? 0)
            let live: Bool = r.calls?.live ?? false
            var base: [Double?] = []
            var ms: [Double?] = []
            for i in board...n {
                let c: RideIn.Call = list[i]
                let s: Double? = finite(c.sched) ?? finite(c.arr)
                if live, let a = finite(c.arr) {
                    base.append(a)
                } else if let x = s {
                    base.append(x + 60 * d)
                } else {
                    base.append(nil)
                }
                ms.append(finite(c.alongM))
            }
            let place = vehicleAlong(r, vehicleKey: vehicleKey, own: list, to: to, t: t)
            var p: Int?
            for k in base.indices {
                if let va = place.metres {
                    if let m = ms[k], m < va - passM { p = board + k }
                } else if let b = base[k], b < t - passS {
                    p = board + k
                }
            }
            var moved: Double?
            if let va = place.metres, let m0 = ms[0] {
                moved = va - m0
            } else if let s0 = finite(r.startStraightM), let s1 = finite(r.straightM) {
                moved = s0 - s1
            }
            let boardP: Int? = (moved.map { $0 > boardMoved } ?? false) ? board : nil
            if let b = boardP { p = max(p ?? b, b) }
            if mem.key != vehicleKey {
                mem.key = vehicleKey
                mem.passed = nil
                mem.placed = false
            }
            if let kept = mem.passed { p = max(p ?? kept, kept) }
            if place.metres != nil { mem.placed = true }
            keepPassed(&mem, p, by: place.by, boardP: boardP)
            let yours: Int? = calling ? to.index : nil
            var out: [RideFrame.Stop] = []
            for k in base.indices {
                let i: Int = board + k
                // (INV-01) your stop's row says the frame's arrival or nothing
                let at: Int? = i == yours ? nil : base[k].map { Num.whole($0) }
                out.append(RideFrame.Stop(index: i, name: list[i].name, key: list[i].key, lat: finite(list[i].lat),
                                          lon: finite(list[i].lon), state: .ahead, at: at, m: ms[k].map { Num.whole($0) }))
            }
            let yat: Int? = calling ? arrival?.at : nil
            out = states(evenTimes(out, yours: yours, yoursAt: yat), passed: p, yours: yours)
            let along = RideFrame.Along(key: vehicleKey, by: place.by, m: place.metres.map { Num.whole($0) }, passed: p,
                                        moved: moved.map { Num.whole($0) })
            return (out, along)
        }

        /// Row states: your stop `yours`; up to the passed index `passed`; then the first other `next`, the rest `ahead`.
        static func states(_ rows: [RideFrame.Stop], passed: Int?, yours: Int?) -> [RideFrame.Stop] {
            var out: [RideFrame.Stop] = rows
            var seen = false
            for k in out.indices {
                let i: Int = out[k].index
                if let y = yours, i == y {
                    out[k].state = .yours
                } else if let p = passed, i <= p {
                    out[k].state = .passed
                } else if !seen {
                    out[k].state = .next
                    seen = true
                } else {
                    out[k].state = .ahead
                }
            }
            return out
        }

        /// Row times never go back (a running maximum, unknown skipped); then your stop's row is the frame's arrival
        /// (INV-01) and no row is later than it. Night trips past midnight keep counting up (absolute times).
        static func evenTimes(_ rows: [RideFrame.Stop], yours: Int?, yoursAt: Int?) -> [RideFrame.Stop] {
            var out: [RideFrame.Stop] = rows
            var hi: Int?
            for k in out.indices {
                guard var a = out[k].at else { continue }
                if let h = hi, a < h { a = h }
                hi = a
                out[k].at = a
            }
            for k in out.indices {
                if let y = yours, out[k].index == y {
                    out[k].at = yoursAt
                } else if let yat = yoursAt, let a = out[k].at, a > yat {
                    out[k].at = yat
                }
            }
            return out
        }

        /// "Next:": the first `next` row; none when the next is your stop or every row is passed.
        static func next(of rows: [RideFrame.Stop]) -> RideFrame.Next? {
            rows.first(where: { $0.state == .next }).map { RideFrame.Next(name: $0.name, at: $0.at) }
        }

        // MARK: the one metres series (INV-20)

        /// m/s: the speed cap of this kind.
        static func cap(isTrain: Bool) -> Double {
            isTrain ? trainMax : busMax
        }

        /// (S4 review) The kept passed index after a step whose rows show `p` (`by` you | vehicle | time; `boardP` the
        /// board index when the vehicle moved more than 200 m, else nil). A place pass, the board rule and a time pass
        /// while no place was ever known for the key are kept; once a place was known, a time pass is shown but not kept,
        /// so the place undoes it when it comes back (a late bus standing with no fix is not moved past its next stop for
        /// good). INV-19 compares with this index. Android's `Along.keepPassed`.
        static func keepPassed(_ mem: inout AlongMemory, _ p: Int?, by: RideFrame.Along.By, boardP: Int?) {
            if by != .time || !mem.placed {
                mem.passed = p
            } else if let b = boardP {
                mem.passed = max(mem.passed ?? b, b)
            }
        }

        /// (S4 review) When a reading's fix was taken: `t - fixAge` (the age known and above 0), else `t`.
        static func fixTime(fixAge: Double?, t: Double) -> Double {
            if let a = finite(fixAge), a > 0 { return t - a }
            return t
        }

        /// Nil when a road reading may follow the sample before it; else what is wrong with it ("+356 m in 2 s": the
        /// metres left went up 356 m in 2 s). Wrong: faster than the cap, forward more than 500 m in under 10 s, or back
        /// more than 150 m in under 60 s. Times are fix times (`fixTime`); a reading of the same fix (dt ≤ 0) is never
        /// judged; the speed cap needs dt ≥ `minDt`.
        static func implausible(_ prev: RideEta.Sample, _ cur: RideEta.Sample, isTrain: Bool) -> String? {
            let dt: Double = cur.t - prev.t
            guard dt > 0 else { return nil }
            let dm: Double = cur.remaining - prev.remaining
            let tooFast: Bool = dt >= minDt && abs(dm) / dt > cap(isTrain: isTrain)
            let jump: Bool = -dm > jumpM && dt < jumpS
            let back: Bool = dm > backM && dt < backS
            guard tooFast || jump || back else { return nil }
            return (dm >= 0 ? "+" : "-") + String(Num.whole(abs(dm))) + " m in " + String(Num.whole(dt)) + " s"
        }

        /// The samples that keep one series, each against the one kept before it, and what was wrong with each one
        /// left out ("<t> +356 m in 2 s").
        static func kept(_ samples: [RideEta.Sample], isTrain: Bool) -> (kept: [RideEta.Sample], details: [String]) {
            let r = kept(samples.map { Reading(sample: $0, by: "road") }, isTrain: isTrain)
            return (r.kept.map(\.sample), r.details)
        }

        /// A metres reading and how it was measured ("road", "straight").
        struct Reading: Equatable, Sendable {
            var sample: RideEta.Sample
            var by: String
        }

        /// INV-20's repair over readings that say how they were measured: one not on the road is left out
        /// ("<t> straight"), each road one against the one kept before it as above.
        static func kept(_ readings: [Reading], isTrain: Bool) -> (kept: [Reading], details: [String]) {
            var kept: [Reading] = []
            var details: [String] = []
            for x in readings {
                if x.by != "road" {
                    details.append(String(Int(x.sample.t)) + " " + x.by)
                    continue
                }
                if let k = kept.last, let bad = implausible(k.sample, x.sample, isTrain: isTrain) {
                    details.append(String(Int(x.sample.t)) + " " + bad)
                    continue
                }
                kept.append(x)
            }
            return (kept, details)
        }

        // MARK: observed lateness (INV-21)

        /// "live says HH:MM, running later" (live-1): the live time the lateness seen beat.
        static func beatenWords(_ at: Double, tz: Int) -> String {
            "live says " + Num.hhmm(at, tz) + ", running later"
        }

        /// The lateness seen at the last two stops passed is at least the live delay + 120 s.
        static func beats(_ cross: [Double], liveDelay: Double) -> Bool {
            guard cross.count >= 2 else { return false }
            return min(cross[cross.count - 2], cross[cross.count - 1]) >= liveDelay + lateOver
        }

        static func finite(_ x: Double?) -> Double? {
            guard let v = x, v.isFinite else { return nil }
            return v
        }
    }
}

extension TC.RideFrame {
    /// (S4) One row of the leg's stops (SPEC 4.10): the call's index in the vehicle's calls, its stop, where it is against
    /// the vehicle, its row time (whole seconds) and its metres along the road (whole metres; nil: not known).
    struct Stop: Equatable, Sendable {
        enum State: String, Equatable, Sendable {
            case passed, next, ahead, yours
        }

        var index: Int
        var name: String
        var key: String
        var lat: Double?
        var lon: Double?
        var state: State
        var at: Int?
        var m: Int?
    }

    /// (S4) The vehicle's place the rows were made from: its key, where the place comes from, its metres along the road,
    /// the highest call index passed and how far it moved from where you got on (nil: not known).
    struct Along: Equatable, Sendable {
        enum By: String, Equatable, Sendable {
            case you, vehicle, time
        }

        var key: String
        var by: By
        var m: Int?
        var passed: Int?
        var moved: Int?
    }

    /// (S4, ride-14) Where "km to go" comes from: the vehicle's road, or the straight line.
    enum MetresBy: String, Equatable, Sendable {
        case road, straight
    }
}

extension TC.RideIn {
    /// (S4) The vehicle's own GPS fix along its road (the same origin as the calls' `alongM`): its owner, its metres and
    /// when it was fixed.
    struct Anchor: Equatable, Sendable {
        var owner: String
        var alongM: Double
        var asOf: Double
    }
}
