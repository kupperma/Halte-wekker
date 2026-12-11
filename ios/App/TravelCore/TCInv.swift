import Foundation

extension TC {
    /// The invariants (SPEC 5), checked at the end of every step on the frame and the effects. Tests fail on any
    /// violation a scenario does not list; the app repairs it (a removal or downgrade, SPEC 2.5) and logs it once per
    /// key. S1a: INV-05. S1b: INV-01, 02, 03, 04, 06, 08 on the ride. S1c: INV-07, and INV-01/06 over the ride screen,
    /// the current tab, friends and the live link. Android's twin is travelcore/Inv.kt.
    enum Inv {
        /// The invariants this core checks, in order.
        static let all: [String] = ["INV-01", "INV-02", "INV-03", "INV-04", "INV-05", "INV-06", "INV-07", "INV-08"]

        /// Every violation of the frame and the effects, the ride's in the order INV-01, 02, 03, 04, 06, 07, 08 (as
        /// Android's). `used`: the inputs the ride's arrival was made from (INV-02); nil: not known here, so INV-02 is
        /// not checked. `shown`: what the surfaces it names showed as the leg's arrival (INV-01); nil: the frame's own
        /// projections. `vehicle`: the snapshot's vehicle input (INV-07); nil: not known here, so INV-07 is not checked.
        static func check(frame: Frame, effects: [Effect], used: [TimeIn]? = nil, shown: Project.Shown? = nil,
                          vehicle: RideIn.Vehicle? = nil) -> [Violation] {
            var out: [Violation] = []
            if let r = frame.ride {
                if let v = inv01(frame, shown: shown) { out.append(v) }
                if let v = inv02(r, used: used) { out.append(v) }
                if let v = inv03(r) { out.append(v) }
                if let v = inv04(r) { out.append(v) }
            }
            if effects.contains(where: isStop), let v = inv05(frame) { out.append(v) }
            if let r = frame.ride {
                if let v = inv06(r) ?? inv06Share(frame) { out.append(v) }
                if let v = inv07(r, vehicle: vehicle) { out.append(v) }
                if let v = inv08(r) { out.append(v) }
            }
            return out
        }

        /// The effects with every violation's repair applied (the frame's repairs are `repair(frame:violations:)`).
        static func repair(effects: [Effect], violations: [Violation]) -> [Effect] {
            var out: [Effect] = effects
            for v in violations where v.inv == "INV-05" {
                out = out.filter { !isStop($0) }
            }
            return out
        }

        /// The frame with every violation's repair applied: always a removal or a downgrade (SPEC 2.5). `vehicle`: the
        /// snapshot's vehicle input (INV-07's repair takes the vehicle's own values from it).
        static func repair(frame: Frame, violations: [Violation], vehicle: RideIn.Vehicle? = nil) -> Frame {
            guard var r = frame.ride else { return frame }
            for v in violations {
                switch v.inv {
                case "INV-02": r.arrival = nil
                case "INV-03": r = notCalling(r)
                case "INV-04": r.arrival = downgraded(r.arrival)
                case "INV-06": r.arrival = recomputed(r.arrival)
                case "INV-07": r = ownVehicle(r, vehicle: vehicle)
                case "INV-08": r.key = wantKey(r)
                default: break
                }
            }
            var f: Frame = frame
            f.ride = r
            return f
        }

        // MARK: the ride (S1b)

        /// INV-01 One leg time: every surface's leg arrival is the frame's: the dock row, the Live Activity, the
        /// notification (S1b), the ride screen's hero, the current tab, friends and the live link (S1c). A `shown` that
        /// names a few surfaces is checked on those. Repair: the projections are made again from the frame.
        static func inv01(_ f: Frame, shown: Project.Shown? = nil) -> Violation? {
            guard let r = f.ride else { return nil }
            let want: Int? = r.arrival?.at
            let s: Project.Shown = shown ?? Project.shown(f, now: Double(f.t))
            let bad: [String] = Project.Shown.Surface.allCases.filter { s.named.contains($0) && s.at($0) != want }
                .map(\.rawValue)
            guard !bad.isEmpty else { return nil }
            return Violation(inv: "INV-01", key: r.key, detail: bad.joined(separator: ", ") + " differ")
        }

        /// INV-02 Owner binding: every input of the arrival is the vehicle's (the planned trip's before a vehicle is
        /// known) and binds to the target by its call index, else its stop key; before a vehicle is known, or on the
        /// planned ride with unknown calls, the stop key binds too.
        static func inv02(_ r: RideFrame, used: [TimeIn]?) -> Violation? {
            guard r.arrival != nil, let xs = used else { return nil }
            let fallback: Bool = !r.known || (r.planned && r.to.calls == .unknown)
            for x in xs {
                var binds = false
                if x.owner == r.vehicle.key {
                    if let c = x.callIndex, let i = r.to.index, c == i { binds = true }
                    if x.callIndex == nil && x.stopKey == r.to.key { binds = true }
                    if fallback && x.stopKey == r.to.key { binds = true }
                }
                if binds { continue }
                return Violation(inv: "INV-02", key: r.key,
                                 detail: "owner " + Log.short(x.owner) + " ≠ " + Log.short(r.vehicle.key))
            }
            return nil
        }

        /// INV-03 Reachable target: with the vehicle's own calls known, the target is a call after the board, or it
        /// doesn't call there; then no time, no metres, no change, and no title "to <planned stop>".
        static func inv03(_ r: RideFrame) -> Violation? {
            if let c = r.to.cutAt, r.to.calls != .no {
                return Violation(inv: "INV-03", key: r.key, detail: "ends at " + c + " but calls")
            }
            if r.to.calls == .yes, let b = r.boardIndex, let i = r.to.index, !(i > b) {
                return Violation(inv: "INV-03", key: r.key, detail: "target " + String(i) + " not after board " + String(b))
            }
            guard r.to.calls == .no, !r.to.offPlan else { return nil }
            let to: String = "to " + r.to.planned
            let titled: Bool = r.lockTitle.contains(to) || r.dockTitle.contains(to)
            guard r.arrival != nil || r.metres != nil || r.showChange || titled else { return nil }
            return Violation(inv: "INV-03", key: r.key, detail: "doesn’t call at " + r.to.planned)
        }

        /// INV-04 Freshness: a live arrival has an age of its own within its source's limit; a last live one is at
        /// most 900 s old.
        static func inv04(_ r: RideFrame) -> Violation? {
            guard let a = r.arrival else { return nil }
            if a.live || a.source == .live {
                var fresh = false
                if let age = a.ageS, a.asOf != nil, let f = a.feed, let lim = Time.limit(f) { fresh = Double(age) <= lim }
                if !fresh {
                    let age: String = a.ageS.map { String($0) + " s" } ?? "no age"
                    return Violation(inv: "INV-04", key: r.key, detail: "live " + age)
                }
            }
            if a.stale, let age = a.ageS, Double(age) > Time.lastLiveMax {
                return Violation(inv: "INV-04", key: r.key, detail: "last live " + String(age) + " s")
            }
            return nil
        }

        /// INV-06 One delay and label: the delay is the rounded minutes from the scheduled time (0 on a timetable or
        /// planned time), and the label 4.2's.
        static func inv06(_ r: RideFrame) -> Violation? {
            guard let a = r.arrival else { return nil }
            let want: Int? = wantDelay(a)
            if a.delayMin != want {
                let got: String = a.delayMin.map { String($0) } ?? "none"
                return Violation(inv: "INV-06", key: r.key, detail: "delay " + got)
            }
            if a.label != Time.label(a.source, a.delayMin) {
                return Violation(inv: "INV-06", key: r.key, detail: "label " + a.label)
            }
            return nil
        }

        /// INV-06 (S1c) friends and the live link: `late` follows 4.5 (0 only from a live time; from a last live or late
        /// time only when not 0), and the page gets 0 only from a live time.
        static func inv06Share(_ f: Frame) -> Violation? {
            guard let r = f.ride, let s = Project.friends(f) else { return nil }
            let a: TimeView? = r.arrival
            let live: Bool = a?.source == .live
            if let l = s.late, l == 0, !live { return Violation(inv: "INV-06", key: r.key, detail: "friends on time from " + (a?.source.rawValue ?? "none")) }
            if s.pageLate == 0, !live { return Violation(inv: "INV-06", key: r.key, detail: "live link on time from " + (a?.source.rawValue ?? "none")) }
            return nil
        }

        /// The kickers that name a kind (rule 8).
        static let checkingKickers: Set<String> = ["Checking which train", "Checking which bus"]

        /// INV-07 Kind from the vehicle: on a known vehicle with its snapshot input, the frame's kind, line, title,
        /// headsign and source are the input's (a replacement bus is never a train), and a "Checking which …" kicker
        /// names its kind's word.
        static func inv07(_ r: RideFrame, vehicle: RideIn.Vehicle?) -> Violation? {
            guard r.known, let v = vehicle else { return nil }
            let f: RideFrame.Vehicle = r.vehicle
            var bad: [String] = []
            if f.kind != v.kind { bad.append("kind " + f.kind.rawValue + " ≠ " + v.kind.rawValue) }
            if f.line != v.line { bad.append("line") }
            if f.title != v.title { bad.append("title") }
            if f.headsign != v.headsign { bad.append("headsign") }
            if f.source != v.source { bad.append("source") }
            if let k = r.kicker, checkingKickers.contains(k), k != Ride.checking(f.kind) { bad.append("kicker " + k) }
            guard !bad.isEmpty else { return nil }
            return Violation(inv: "INV-07", key: r.key, detail: bad.joined(separator: ", "))
        }

        /// INV-07's repair: the vehicle's kind, line, title, headsign and source from its input again, and a
        /// "Checking which …" kicker's word from that kind.
        static func ownVehicle(_ r: RideFrame, vehicle: RideIn.Vehicle?) -> RideFrame {
            var x: RideFrame = r
            if let v = vehicle {
                x.vehicle.kind = v.kind
                x.vehicle.line = v.line
                x.vehicle.title = v.title
                x.vehicle.headsign = v.headsign
                x.vehicle.source = v.source
            }
            if let k = x.kicker, checkingKickers.contains(k) { x.kicker = Ride.checking(x.vehicle.kind) }
            return x
        }

        /// The delay a view must carry: 0 on a timetable or planned time; else the rounded minutes from its scheduled
        /// time when known, else whatever it has (nothing to check against).
        static func wantDelay(_ a: TimeView) -> Int? {
            if a.source == .timetable || a.source == .plan { return 0 }
            guard let s = a.scheduled else { return a.delayMin }
            return Time.delayMin(at: Double(a.at), scheduled: Double(s))
        }

        /// INV-08 Trust key: the frame's key is leg | vehicle | target (never the route version). Repair: that key.
        static func inv08(_ r: RideFrame) -> Violation? {
            let want: String = wantKey(r)
            guard r.key != want else { return nil }
            return Violation(inv: "INV-08", key: r.key, detail: "key ≠ " + want)
        }

        /// The frame's key as INV-08 wants it (`legNo` is already 1-based in the frame).
        static func wantKey(_ r: RideFrame) -> String {
            String(r.legNo) + "|" + r.vehicle.key + "|" + r.to.key
        }

        /// INV-03's repair: no time, no metres, no change, the own-calls words and titles (S1c: with a cut, "ends at
        /// <cut> today").
        static func notCalling(_ r: RideFrame) -> RideFrame {
            var x: RideFrame = r
            x.to.calls = .no
            x.to.index = nil
            x.arrival = nil
            x.metres = nil
            x.distanceText = nil
            x.showChange = false
            let isTrain: Bool = x.vehicle.kind == .train
            if let cut = x.to.cutAt {
                x.lockTitle = Ride.cutTitle(title: x.vehicle.title, cut: cut)
            } else {
                x.lockTitle = OwnCalls.lockHeadline(vehicle: x.vehicle.title, headsign: x.vehicle.headsign, stop: x.to.planned)
            }
            x.dockTitle = x.lockTitle
            x.words = Ride.notCallingWords(x.to, isTrain: isTrain, stop: x.to.planned)
            return x
        }

        /// INV-04's repair: a live time past its limit is last live (up to 900 s), else nothing.
        static func downgraded(_ a: TimeView?) -> TimeView? {
            guard var x = a else { return nil }
            guard let age = x.ageS, x.asOf != nil, Double(age) <= Time.lastLiveMax else { return nil }
            if x.live || x.source == .live {
                x.source = .lastLive
                x.live = false
                x.stale = true
                x.label = Time.label(.lastLive, x.delayMin)
            }
            return x
        }

        /// INV-06's repair: the delay and the label made again from the time.
        static func recomputed(_ a: TimeView?) -> TimeView? {
            guard var x = a else { return nil }
            x.delayMin = wantDelay(x)
            x.label = Time.label(x.source, x.delayMin)
            return x
        }

        // MARK: the watch (S1a)

        /// INV-05 Watch life, for a frame with a `stopWatching`: the ride docked now has left (verdict left), nothing
        /// holds it (hold none), its own anchor is at least 20 minutes ago, you moved under 300 m and no deadline is
        /// ahead. Nil: the stop is allowed. Repair: the effect is dropped and the watching goes on.
        static func inv05(_ frame: Frame) -> Violation? {
            guard let w = frame.watch else { return Violation(inv: "INV-05", key: "", detail: "no watch") }
            let why: String
            if w.verdict != .left {
                why = "verdict " + w.verdict.rawValue
            } else if w.hold != .none {
                why = "hold " + w.hold.rawValue
            } else if let a = w.anchor {
                if frame.t - a < TC.Num.whole(GoPace.missedAfter) {
                    why = "anchor +" + String(frame.t - a) + " s"
                } else if w.moved {
                    why = "moved " + String(TC.Num.whole(GoPace.movedEnough)) + " m"
                } else if let dl = w.deadline, frame.t < dl {
                    why = "deadline ahead"
                } else {
                    return nil
                }
            } else {
                why = "no anchor"
            }
            return Violation(inv: "INV-05", key: w.dockedKey ?? "", detail: why)
        }

        /// What the release repair did, for the `ride guard ·` line.
        static func repairWords(_ inv: String) -> String {
            switch inv {
            case "INV-05": return "keeps watching"
            case "INV-01": return "projections rebuilt"
            case "INV-02": return "dropped"
            case "INV-03": return "no countdown"
            case "INV-04": return "downgraded"
            case "INV-06": return "recomputed"
            case "INV-07": return "recomputed"
            case "INV-08": return "reset"
            default: return "repaired"
            }
        }

        static func isStop(_ e: Effect) -> Bool {
            if case .stopWatching = e { return true }
            return false
        }
    }
}
