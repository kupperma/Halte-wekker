import Foundation

extension TC {
    /// The invariants (SPEC 5), checked at the end of every step on the frame and the effects. Tests fail on any
    /// violation a scenario does not list; the app repairs it (a removal or downgrade, SPEC 2.5) and logs it once per
    /// key. S1a: INV-05. S1b: INV-01, 02, 03, 04, 06, 08 on the ride. S1c: INV-07, and INV-01/06 over the ride screen,
    /// the current tab, friends and the live link. S2a: INV-09, 10 and 38 on the start gate's look. S2b: INV-11 on the
    /// look's boarding vehicle, INV-12 on a start by hand. S5: INV-22, 23, 24 and 37 on the docked trip, checked by
    /// `TC.Dock.check` (TCKeys.swift). S6b: INV-27 on the one leave clock and the dock's notices, checked by
    /// `TC.DockRules.check27` (TCDock.swift). S7: INV-29..32 on the itinerary and its edits, checked by `TC.Itinerary`
    /// (TCItinerary.swift). S8a: INV-33 on the Plan rows, checked by `TC.Plan.check33` (TCPlan.swift). S8b: INV-34
    /// (`frame.fed`) and INV-35 (the dock's departure), checked by `TC.Feed` (TCFeed.swift). Android's twin is
    /// travelcore/Inv.kt.
    enum Inv {
        /// The invariants this core checks, in order.
        static let all: [String] = ["INV-01", "INV-02", "INV-03", "INV-04", "INV-05", "INV-06", "INV-07", "INV-08",
                                    "INV-09", "INV-10", "INV-11", "INV-12", "INV-13", "INV-14", "INV-36", "INV-38",
                                    "INV-15", "INV-16", "INV-17", "INV-18", "INV-19", "INV-20", "INV-21",
                                    "INV-22", "INV-23", "INV-24", "INV-37", "INV-25", "INV-26", "INV-28", "INV-27",
                                    "INV-29", "INV-30", "INV-31", "INV-32", "INV-33", "INV-34", "INV-35"]
        /// (S3b) Vector sections that amend an invariant of `all` (tc-inv-vectors.json `INV-14b`: INV-14 amended).
        static let amended: [String: String] = ["INV-14b": "INV-14"]
        /// The start gate's (S2a; S2b INV-11 and INV-12).
        static let startInvs: Set<String> = ["INV-09", "INV-10", "INV-11", "INV-12", "INV-38"]

        /// Every violation of the frame and the effects, the ride's in the order INV-01, 02, 03, 04, 06, 07, 08 (as
        /// Android's). `used`: the inputs the ride's arrival was made from (INV-02); nil: not known here, so INV-02 is
        /// not checked. `shown`: what the surfaces it names showed as the leg's arrival (INV-01); nil: the frame's own
        /// projections. `vehicle`: the snapshot's vehicle input (INV-07); nil: not known here, so INV-07 is not checked.
        /// `look`: the start gate's look of this step (INV-09, 10, 38, 11); nil: not a look, so they are not checked.
        /// `board`: what the dock showed before boarding (INV-11); nil: the projection of this frame. `hand`: this step's
        /// start by hand (INV-12), `askedBefore`: the far-start ask for its key was made before this step; nil: none.
        static func check(frame: Frame, effects: [Effect], used: [TimeIn]? = nil, shown: Project.Shown? = nil,
                          vehicle: RideIn.Vehicle? = nil, look: LookIn? = nil, board: Board? = nil,
                          hand: UserIn.Hand? = nil, askedBefore: Bool = false) -> [Violation] {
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
            if let l = look {
                if let v = inv09(l, effects: effects) { out.append(v) }
                if let st = frame.start {
                    if let v = inv10(st, l) { out.append(v) }
                    if let v = inv38(st, l, effects: effects) { out.append(v) }
                    if let v = inv11(st, l, moving: Start.atSpeed(l), shown: board) { out.append(v) }
                }
            }
            if let h = hand, let v = inv12(h, effects: effects, asked: askedBefore) { out.append(v) }
            return out
        }

        /// The effects with every violation's repair applied (the frame's repairs are `repair(frame:violations:)`).
        /// `frame` and `look`: the step's (the start gate's repairs need them).
        static func repair(effects: [Effect], violations: [Violation], frame: Frame? = nil, look: LookIn? = nil,
                           hand: UserIn.Hand? = nil) -> [Effect] {
            var out: [Effect] = effects
            for v in violations {
                switch v.inv {
                case "INV-05":
                    out = out.filter { !isStop($0) }
                case "INV-12":
                    // the start by hand far from the stop asks first ("Start anyway?")
                    out = out.map { e in
                        guard case .startRide(let k, let why, _) = e, k == v.key, why == Start.handWhy else { return e }
                        return .ask(AskIn(rows: [k], loud: false, why: Start.farWhy))
                    }
                case "INV-09" where v.key.isEmpty:
                    // (rule 10) a start without a vehicle key the look does not allow: an ask for the best
                    let rows: [String] = look.map { evidenceRows($0) } ?? []
                    out = out.map { e in
                        guard case .startRide(let k, _, _) = e, k.isEmpty else { return e }
                        return .ask(AskIn(rows: rows, loud: false, why: "evidence"))
                    }
                case "INV-09":
                    // the start becomes an ask
                    out = out.map { e in
                        guard case .startRide(let k, _, _) = e, k == v.key else { return e }
                        return .ask(AskIn(rows: [k], loud: false, why: "evidence"))
                    }
                case "INV-10":
                    // the liveness start replaces this step's starts and asks
                    out = out.filter { !isStartOrAsk($0) }
                    out.append(.startRide(vehicleKey: v.key, why: livenessWhy, allowLongWayRefusal: false))
                case "INV-38":
                    // the tied rows' starts and this step's asks give way to one loud ask (rows by rule 4)
                    let order: [LookIn.Candidate] = look.map { Start.rows(Start.tied($0)) } ?? []
                    let tied: Set<String> = Set(order.map(\.key))
                    out = out.filter { e in
                        switch e {
                        case .startRide(let k, _, _): return !tied.contains(k)
                        case .ask: return false
                        default: return true
                        }
                    }
                    let rows: [String] = order.map(\.key)
                    out.append(.ask(AskIn(rows: rows, loud: true, why: String(rows.count) + " go different ways")))
                default:
                    break
                }
            }
            return out
        }

        /// The frame with every violation's repair applied: always a removal or a downgrade (SPEC 2.5). `vehicle`: the
        /// snapshot's vehicle input (INV-07's repair takes the vehicle's own values from it). `look`: the step's look
        /// (the start gate's repairs).
        static func repair(frame: Frame, violations: [Violation], vehicle: RideIn.Vehicle? = nil, look: LookIn? = nil) -> Frame {
            var g: Frame = frame
            if var st = frame.start {
                for v in violations {
                    switch v.inv {
                    case "INV-09":
                        st.decision = .ask
                        st.key = nil
                        st.longWay = false
                        st.why = "evidence"
                        let rows: [String] = v.key.isEmpty ? (look.map { evidenceRows($0) } ?? []) : [v.key]
                        st.ask = AskIn(rows: rows, loud: false, why: "evidence")
                    case "INV-10":
                        st.decision = .start
                        st.key = v.key
                        st.longWay = false
                        st.why = livenessWhy
                        st.ask = nil
                    case "INV-11":
                        // "boarding" names no vehicle it may not: moving, with the pick ask
                        st.boardingVehicle = nil
                    case "INV-12":
                        // the start by hand far from the stop becomes the far-start ask
                        st.decision = .ask
                        st.key = nil
                        st.longWay = false
                        st.why = Start.farWhy
                        st.ask = AskIn(rows: [v.key], loud: false, why: Start.farWhy)
                    case "INV-38":
                        st.decision = .ask
                        st.key = nil
                        st.longWay = false
                        let rows: [String] = look.map { Start.rows(Start.tied($0)).map(\.key) } ?? st.tie
                        st.ask = AskIn(rows: rows, loud: true, why: String(rows.count) + " go different ways")
                        st.why = st.ask?.why ?? ""
                    default:
                        break
                    }
                }
                g.start = st
            }
            return repairRide(frame: g, violations: violations, vehicle: vehicle)
        }

        /// The start memory after the repairs: a start the repair emitted (INV-10) is the one started; a start the
        /// repair dropped (INV-09, INV-38) was never emitted.
        static func repairMemory(_ m: inout StartMemory, violations: [Violation], frame: Frame) {
            for v in violations {
                switch v.inv {
                case "INV-10":
                    m.started = v.key
                    m.startedFlag = false
                case "INV-09", "INV-38":
                    if m.started == v.key || v.inv == "INV-38" || v.key.isEmpty { m.started = nil }
                    m.ask = frame.start?.ask
                case "INV-12":
                    // the far-start ask was made; the key is no longer started or picked
                    m.farAsked.insert(v.key)
                    if m.started == v.key { m.started = nil }
                    if m.picked == v.key { m.picked = nil }
                default:
                    break
                }
            }
        }

        /// The ride's repairs (S1b, S1c).
        static func repairRide(frame: Frame, violations: [Violation], vehicle: RideIn.Vehicle?) -> Frame {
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

        // MARK: the start gate (S2a)

        /// The why of a start by liveness (rule 5).
        static let livenessWhy: String = "liveness " + String(Start.liveLooks) + " looks"

        /// A start caused by liveness or an unanswered tie (rule 5) or a pick: INV-09 does not ask evidence of it.
        static func byLiveness(_ why: String) -> Bool {
            why.hasPrefix("liveness") || why.hasPrefix("tie unanswered") || why == "picked"
        }

        static func isStartOrAsk(_ e: Effect) -> Bool {
            switch e {
            case .startRide, .ask: return true
            default: return false
            }
        }

        /// INV-09 Start evidence: a start is never on a ride just ended or a bus on rough fixes; one not caused by
        /// liveness is on the single top candidate at E3 or E2, or E1 for the planned or docked ride inside
        /// `TimetableStart.allowed`, with the place's rule ready (never a timetable-only one beside an E3: rule 2).
        /// Repair: the start becomes an ask.
        static func inv09(_ l: LookIn, effects: [Effect]) -> Violation? {
            var fixed: [Effect] = []
            for e in effects {
                guard let k = keyed(e, l) else { return Violation(inv: "INV-09", key: "", detail: "no vehicle key") }
                fixed.append(k)
            }
            for e in fixed {
                guard case .startRide(let key, let why, _) = e else { continue }
                if l.justEnded.contains(key) { return Violation(inv: "INV-09", key: key, detail: "a ride just ended on it") }
                if let c = l.candidates.first(where: { $0.key == key }), let h = Start.hardRefusal(c, l) {
                    return Violation(inv: "INV-09", key: key, detail: h)
                }
                if byLiveness(why) { continue }
                let left: [LookIn.Candidate] = Start.ranked(Start.filter(l))
                guard let best = left.first, best.key == key else {
                    return Violation(inv: "INV-09", key: key, detail: "not the top candidate")
                }
                if !Start.tied(l, left).isEmpty { return Violation(inv: "INV-09", key: key, detail: "a tie") }
                let ready: Bool = Start.ready(l)
                if !(ready && Start.mayStart(best, l)) {
                    return Violation(inv: "INV-09", key: key, detail: "E" + String(Start.level(best)) + (ready ? "" : " not ready"))
                }
            }
            return nil
        }

        /// (S2b, rule 10) A `startRide` without a vehicle key read as the look's planned ride (its evidence start, why
        /// "E1") when the look allows it: a `nextLeg` look whose single best is the planned ride at E1, ready, inside the
        /// timetable window; nil: it does not. Every other effect as it is.
        static func keyed(_ e: Effect, _ l: LookIn) -> Effect? {
            guard case .startRide(let k, _, let flag) = e, k.isEmpty else { return e }
            let left: [LookIn.Candidate] = Start.ranked(Start.filter(l))
            guard let best = left.first, Start.tied(l, left).isEmpty, Start.ready(l), Start.mayStart(best, l),
                  Start.nextLegByTimetable(l, best) else { return nil }
            return .startRide(vehicleKey: best.key, why: "E1", allowLongWayRefusal: flag)
        }

        /// The rows of INV-09's ask for a start without a vehicle key: the look's best, if any.
        static func evidenceRows(_ l: LookIn) -> [String] {
            Start.ranked(Start.filter(l)).first.map { [$0.key] } ?? []
        }

        /// The key liveness starts on a look (rule 5): the best without a tie; in a tie the planned or docked row, else
        /// the first row when every row calls at the target; nil in rule 5.3's tie (INV-38's) or with nothing left.
        static func livenessKey(_ l: LookIn) -> String? {
            let left: [LookIn.Candidate] = Start.ranked(Start.filter(l))
            let tied: [LookIn.Candidate] = Start.tied(l, left)
            if tied.isEmpty { return left.first?.key }
            if Start.loudTie(tied) { return nil }
            let rows: [LookIn.Candidate] = Start.rows(tied)
            return (rows.first(where: { $0.planned || $0.docked }) ?? rows.first)?.key
        }

        /// INV-10 Start liveness: from the 3rd look in a row with the same best (or tied set), ready at vehicle speed,
        /// the gate starts it, never with a long-way refusal; except rule 5.3's tie (INV-38) or a pick. Repair: the start.
        static func inv10(_ st: StartFrame, _ l: LookIn) -> Violation? {
            guard st.looks >= Start.liveLooks, st.why != "picked", let k = livenessKey(l) else { return nil }
            if st.decision == .start, st.key == k, !st.longWay { return nil }
            return Violation(inv: "INV-10", key: k, detail: "no start by look " + String(st.looks))
        }

        /// INV-38 Loud ask in a non-equivalent tie: from the 3rd look the ask is loud and no tied row is started.
        /// Repair: the ask; the start dropped.
        static func inv38(_ st: StartFrame, _ l: LookIn, effects: [Effect]) -> Violation? {
            guard st.looks >= Start.liveLooks, st.why != "picked" else { return nil }
            let tied: [LookIn.Candidate] = Start.tied(l)
            guard Start.loudTie(tied) else { return nil }
            let keys: Set<String> = Set(tied.map(\.key))
            for e in effects {
                if case .startRide(let k, _, _) = e, keys.contains(k) {
                    return Violation(inv: "INV-38", key: k, detail: "start in a tie that goes different ways")
                }
            }
            if st.decision != .ask || st.ask?.loud != true {
                return Violation(inv: "INV-38", key: tied.first?.key ?? "", detail: "no loud ask")
            }
            return nil
        }

        // MARK: S2b

        /// INV-11 Boarding names its vehicle: the frame's boarding vehicle is a candidate left after rules 1-2, at E2 or
        /// higher, near the stop, as the look has it (key, line, kind, level), and the dock's "boarding" names its line;
        /// "boarding" without one never shows (speed alone is "moving" with the pick ask). `moving`: you move like a
        /// vehicle; `shown`: what the dock showed (nil: the projection of this frame). Repair: none named.
        static func inv11(_ st: StartFrame, _ l: LookIn, moving: Bool, shown: Board? = nil) -> Violation? {
            let b: Board = shown ?? Start.board(st, moving: moving)
            guard let bv = st.boardingVehicle else {
                if b.state == .boarding { return Violation(inv: "INV-11", key: "", detail: "boarding without a vehicle") }
                return nil
            }
            guard let c = Start.ranked(Start.filter(l)).first(where: { $0.key == bv.key }) else {
                return Violation(inv: "INV-11", key: bv.key, detail: "not a candidate")
            }
            if Start.level(c) < 2 { return Violation(inv: "INV-11", key: bv.key, detail: "below E2") }
            if !c.nearStop { return Violation(inv: "INV-11", key: bv.key, detail: "not near the stop") }
            if bv != Boarding(key: c.key, line: c.line, kind: c.kind, level: Start.level(c)) {
                return Violation(inv: "INV-11", key: bv.key, detail: "not as the look has it")
            }
            if b.state != .boarding || b.title != Start.boardingTitle(bv) {
                return Violation(inv: "INV-11", key: bv.key, detail: "the title does not name it")
            }
            return nil
        }

        /// INV-12 FarStart: a start by hand from a row whose vehicle is not near you, more than 1000 m from its first stop,
        /// needs "Start anyway" said to the far-start ask made before this step (`asked`). Repair: the start becomes that
        /// ask.
        static func inv12(_ h: UserIn.Hand, effects: [Effect], asked: Bool) -> Violation? {
            guard Start.byHand(near: h.near, metresToStop: h.metresToStop) == .farStart, !(h.sure && asked) else { return nil }
            for e in effects {
                if case .startRide(let k, let why, _) = e, k == h.key, why == Start.handWhy {
                    return Violation(inv: "INV-12", key: k, detail: "no far start first")
                }
            }
            return nil
        }

        // MARK: the change and the trip (S3a, S3b): one next ride, its window, its call, one trip end

        /// A frame after the change repairs, and what was found.
        struct Checked: Equatable {
            var frame: Frame
            var violations: [Violation]
        }

        /// INV-13, INV-14, INV-36 (S3a), then INV-15, 16, 17, 18 (S3b) on `frame.change` and `frame.trip` (checked on
        /// every ride, clock and change step, after the ride's own), in that order. `shown13`/`shown36`: what each
        /// surface showed (nil: the projections of this frame). Repair degrades only: INV-14 drops rows outside the
        /// window and calls the ride missed (not a waived call); INV-36 makes doorEnd again; INV-13 rebuilds the
        /// projections (the frame stays); INV-15 calls it cancelled; INV-16 hides the section with its choices and
        /// Switch; INV-17 calls it made; INV-18 puts the ride back in the choices. Vectors: tc-inv-vectors.json
        /// `aboutS3a`, `aboutS3b`.
        static func checkChange(frame: Frame, shown13: [String: Project.Shown13]? = nil,
                                shown36: [String: Int?]? = nil) -> Checked {
            let found: [Violation] = [inv13(frame, shown: shown13), inv14(frame), inv36(frame, shown: shown36),
                                      inv15(frame), inv16(frame), inv17(frame), inv18(frame)].compactMap { $0 }
            if found.isEmpty { return Checked(frame: frame, violations: []) }
            var g: Frame = frame
            for v in found {
                switch v.inv {
                case "INV-36":
                    guard var tr = g.trip else { continue }
                    tr.doorEnd = tr.end.map { $0.at + tr.walkAfterS }
                    g.trip = tr
                case "INV-14", "INV-15", "INV-16", "INV-17", "INV-18":
                    guard var c = g.change else { continue }
                    repairChange(&c, v.inv)
                    g.change = c
                default:
                    break
                }
            }
            return Checked(frame: g, violations: found)
        }

        /// (S3a) The same check (S3a frames have none of the S3b fields, so INV-15..18 never fire on them).
        static func checkS3a(frame: Frame, shown13: [String: Project.Shown13]? = nil,
                             shown36: [String: Int?]? = nil) -> Checked {
            checkChange(frame: frame, shown13: shown13, shown36: shown36)
        }

        private static func repairChange(_ c: inout ChangeFrame, _ inv: String) {
            switch inv {
            case "INV-14":
                let a: Int = c.anchor
                c.instead = c.instead.filter { Change.inWindow($0.dep, anchor: a) }
                if c.ride.dep != nil && !Change.rideInWindow(c.ride.dep, anchor: a) && !exempt14(c) {
                    c.call = Change.missed
                    c.reason = Change.outside
                    c.inWindow = false
                }
                if c.instead.isEmpty && c.canSwitch != nil { c.canSwitch = false }
            case "INV-15":
                c.call = Change.cancelled
                c.reason = nil
            case "INV-16":
                c.showChange = false
                if c.choices != nil { c.choices = [] }
                c.canSwitch = false
            case "INV-17":
                c.call = Change.made
                c.reason = nil
                c.instead = []
                c.canSwitch = false
            case "INV-18":
                let r: ChangeFrame.Ride = c.ride
                let reach: String = c.reach ?? ""
                let row = ChangeFrame.Choice(key: r.key, line: r.line, kind: r.kind, name: r.name, from: r.from,
                                             dep: r.dep, arr: r.arr, reach: reach, yours: true,
                                             run: reach == Reach.Verdict.canRun.rawValue)
                c.choices = ((c.choices ?? []) + [row]).sorted(by: Change.before)
            default:
                break
            }
        }

        private static func none(_ x: Int?) -> String {
            x.map { String($0) } ?? "none"
        }

        /// (S3b) INV-14's amendment: a ride outside its own window may also be called look out or maybe (at the change,
        /// near its stop, no live time) or pending or tight (its own GPS says not left), cancelled or made.
        static func exempt14(_ c: ChangeFrame) -> Bool {
            if c.call == Change.missed || c.call == Change.cancelled || c.call == Change.made { return true }
            let live: Bool = c.ride.dep?.source == .live
            if c.near == true && !live && (c.call == Change.lookOut || c.call == Change.maybe) { return true }
            if c.seen == Reach.Seen.notLeft.rawValue && c.counted { return true }
            return false
        }

        /// (S3b) INV-15 Cancelled is never to come: a ride whose Reach is cancelled is never counted down.
        static func inv15(_ frame: Frame) -> Violation? {
            guard let c = frame.change, c.reach == Reach.Verdict.cancelled.rawValue, c.counted else { return nil }
            return Violation(inv: "INV-15", key: c.ride.key, detail: c.ride.key + " cancelled, call " + c.call)
        }

        /// (S3b) INV-16 No change section after the end: none once leg k+1 is boarded, and no choices or Switch without
        /// the section.
        static func inv16(_ frame: Frame) -> Violation? {
            guard let c = frame.change else { return nil }
            let late: Bool = c.boarded == true && c.showChange
            let stray: Bool = !c.showChange && (!(c.choices ?? []).isEmpty || c.canSwitch == true)
            guard late || stray else { return nil }
            return Violation(inv: "INV-16", key: c.ride.key, detail: c.ride.key + " after the end")
        }

        /// (S3b) INV-17 Made when aboard: never look out, maybe or missed while leg k+1's vehicle is the ride or you move
        /// with it.
        static func inv17(_ frame: Frame) -> Violation? {
            guard let c = frame.change, c.aboard == true else { return nil }
            guard c.call == Change.lookOut || c.call == Change.maybe || c.call == Change.missed else { return nil }
            return Violation(inv: "INV-17", key: c.ride.key, detail: c.ride.key + " aboard, call " + c.call)
        }

        /// (S3b) INV-18 Planned kept while reachable: while choices are offered and the ride can be made (Reach to come,
        /// may be late or can run; not missed, cancelled or made), it is one of them.
        static func inv18(_ frame: Frame) -> Violation? {
            guard let c = frame.change, let rows = c.choices, c.showChange, c.boarded != true else { return nil }
            let ok: [String] = [Reach.Verdict.toCome.rawValue, Reach.Verdict.mayBeLate.rawValue, Reach.Verdict.canRun.rawValue]
            guard let reach = c.reach, ok.contains(reach) else { return nil }
            if c.call == Change.missed || c.call == Change.cancelled || c.call == Change.made { return nil }
            if rows.contains(where: { $0.key == c.ride.key }) { return nil }
            return Violation(inv: "INV-18", key: c.ride.key, detail: c.ride.key + " not in choices")
        }

        /// The surfaces INV-13 reads, in its order.
        static let surfaces13: [String] = ["tab", "activity", "notification", "friends", "liveLink"]
        /// The surfaces INV-36 reads, in its order.
        static let surfaces36: [String] = ["activity", "notification", "friends", "liveLink", "tabs"]

        /// INV-13 One next ride: every surface shows the next ride's departure while it is pending, none otherwise, and
        /// a surface with a key shows the next ride's key.
        static func inv13(_ frame: Frame, shown: [String: Project.Shown13]? = nil) -> Violation? {
            let n: Project.Next? = Project.next(frame)
            let seen: [String: Project.Shown13] = shown ?? Project.shown13(frame)
            let wantKey: String? = n?.key
            let wantDep: Int? = n.flatMap { Change.counted($0.call) ? $0.dep : nil }
            for name in surfaces13 {
                guard let v = seen[name] else { continue }
                if let want = wantDep {
                    let otherKey: Bool = v.key != nil && v.key != wantKey
                    if v.dep != want || otherKey {
                        return Violation(inv: "INV-13", key: wantKey ?? "", detail: name + " " + none(v.dep) + " ≠ " + String(want))
                    }
                } else if let d = v.dep {
                    return Violation(inv: "INV-13", key: wantKey ?? "", detail: name + " " + String(d) + " ≠ none")
                }
            }
            return nil
        }

        /// INV-14 Next ride window: every row offered instead departs in `[anchor − 60, anchor + 3 h]`; a ride with a
        /// departure outside the window is called missed.
        static func inv14(_ frame: Frame) -> Violation? {
            guard let c = frame.change else { return nil }
            for i in c.instead where !Change.inWindow(i.dep, anchor: c.anchor) {
                return Violation(inv: "INV-14", key: i.key, detail: "instead " + i.key + " outside")
            }
            let d: TimeView? = c.ride.dep
            if d != nil && !Change.rideInWindow(d, anchor: c.anchor) && !exempt14(c) {
                return Violation(inv: "INV-14", key: c.ride.key, detail: c.ride.key + " outside, call " + c.call)
            }
            return nil
        }

        /// INV-36 One trip end: `doorEnd == end.at + walkAfterS` (both nil without an end); the Live Activity shows the
        /// station end, the notification, friends, the live link and the tabs the door end.
        static func inv36(_ frame: Frame, shown: [String: Int?]? = nil) -> Violation? {
            guard let t = frame.trip else { return nil }
            let wantDoor: Int? = t.end.map { $0.at + t.walkAfterS }
            if t.doorEnd != wantDoor {
                return Violation(inv: "INV-36", key: "trip", detail: "doorEnd " + none(t.doorEnd) + " ≠ " + none(wantDoor))
            }
            let seen: [String: Int?] = shown ?? Project.shown36(frame)
            let want: [String: Int?] = ["activity": t.end?.at, "notification": wantDoor, "friends": wantDoor,
                                        "liveLink": wantDoor, "tabs": wantDoor]
            for name in surfaces36 {
                guard let got = seen[name] else { continue }
                let w: Int? = want[name] ?? nil
                if got != w {
                    return Violation(inv: "INV-36", key: "trip", detail: name + " " + none(got) + " ≠ " + none(w))
                }
            }
            return nil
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
            case "INV-09": return "asks instead"
            case "INV-10": return "started"
            case "INV-11": return "moving"
            case "INV-12": return "asks first"
            case "INV-38": return "asks loudly"
            case "INV-13": return "projections rebuilt"
            case "INV-14": return "missed"
            case "INV-36": return "projections rebuilt"
            case "INV-15": return "cancelled"
            case "INV-16": return "cleared"
            case "INV-17": return "made"
            case "INV-18": return "inserted"
            case "INV-19": return "rebuilt"
            case "INV-20": return "dropped"
            case "INV-21": return "late"
            case "INV-22": return "set to the tapped trip"
            case "INV-23": return "previous trip kept"
            case "INV-24": return "one line"
            case "INV-37": return "restored"
            case "INV-25": return "may be late"
            case "INV-26": return "at-stop recomputed"
            case "INV-28": return "needs location"
            case "INV-27": return "recomputed"
            case "INV-29": return "dropped"
            case "INV-30": return "recomputed"
            case "INV-31": return "restored"
            case "INV-32": return "edit refused"
            case "INV-33": return "recomputed"
            case "INV-34": return "recomputed"
            case "INV-35": return "downgraded"
            default: return "repaired"
            }
        }

        static func isStop(_ e: Effect) -> Bool {
            if case .stopWatching = e { return true }
            return false
        }
    }
}

extension TC.Inv {
    // MARK: the stops by position (S4, TCAlong; SPEC 5 INV-19, 20, 21)

    /// (S4) INV-19, 20 and 21 on a ride frame, in that order. `before`: the rows' memory before the step (the vehicle
    /// key and the passed index kept); `samples`: the frame memory's road samples of this key; `cross`: the lateness
    /// seen at the last two stops passed.
    static func checkAlong(_ r: TC.RideFrame, before: TC.AlongMemory, samples: [RideEta.Sample],
                           cross: [Double]) -> [TC.Violation] {
        let road: [TC.Along.Reading] = samples.map { TC.Along.Reading(sample: $0, by: "road") }
        return checkAlong(r, before: before, readings: road, cross: cross)
    }

    /// (S4) The same over readings that say how they were measured (a straight-line one breaks INV-20 too).
    static func checkAlong(_ r: TC.RideFrame, before: TC.AlongMemory, readings: [TC.Along.Reading],
                           cross: [Double]) -> [TC.Violation] {
        var out: [TC.Violation] = []
        if let d = inv19(r, before: before) { out.append(TC.Violation(inv: "INV-19", key: r.key, detail: d)) }
        let det: [String] = TC.Along.kept(readings, isTrain: r.vehicle.kind == .train).details
        if let d = det.first { out.append(TC.Violation(inv: "INV-20", key: r.key, detail: d)) }
        if inv21Holds(r.arrival, cross: cross), let a = r.arrival {
            let lo: Double = min(cross[cross.count - 2], cross[cross.count - 1])
            let d: Int = a.delayMin ?? 0
            let detail: String = "live " + (d >= 0 ? "+" : "") + String(d) + " min, passed "
                + String(TC.Num.whole(lo)) + " s late"
            out.append(TC.Violation(inv: "INV-21", key: r.key, detail: detail))
        }
        return out
    }

    /// INV-19 Stops by position, the first thing wrong (nil: none): the rows are another vehicle's; the passed index
    /// went back within the vehicle key; a row still to come lies more than 50 m behind the vehicle; the board stop is
    /// `next` after the vehicle moved 200 m; a row time goes back; `nextStop` is not the first `next` row.
    static func inv19(_ r: TC.RideFrame, before: TC.AlongMemory) -> String? {
        guard let al = r.along, let rows = r.stops else { return nil }
        let vk: String = r.vehicle.key
        if al.key != vk { return "rows of " + TC.Log.short(al.key) }
        let p: Int? = al.passed
        if before.key == vk, let kept = before.passed, (p ?? Int.min) < kept {
            return "passed " + (p.map { String($0) } ?? "none") + " < " + String(kept)
        }
        if let m = al.m {
            for x in rows where x.state == .next || x.state == .ahead {
                if let xm = x.m, Double(xm) < Double(m) - TC.Along.passM { return x.name + " behind the vehicle" }
            }
        }
        if let mv = al.moved, Double(mv) > TC.Along.boardMoved {
            for x in rows where x.index == r.boardIndex && x.state == .next {
                return x.name + " next after " + String(mv) + " m"
            }
        }
        var hi: Int?
        for x in rows {
            guard let a = x.at else { continue }
            if let h = hi, a < h { return x.name + " at " + String(a) + " before " + String(h) }
            hi = a
        }
        let want: TC.RideFrame.Next? = TC.Along.next(of: rows)
        let have: TC.RideFrame.Next? = r.nextStop
        if want != have { return "next " + (want?.name ?? "none") + ", not " + (have?.name ?? "none") }
        return nil
    }

    /// INV-19's repair: the rows rebuilt from themselves (the passed index raised to the kept one, to every row more
    /// than 50 m behind the vehicle and to the board stop after 200 m; the states; the times; `nextStop`). Rows of
    /// another vehicle are removed, with their place and `nextStop`.
    static func rebuild(_ r: TC.RideFrame, before: TC.AlongMemory) -> TC.RideFrame {
        guard var al = r.along, let rows = r.stops else { return r }
        var x: TC.RideFrame = r
        if al.key != r.vehicle.key {
            x.stops = nil
            x.along = nil
            x.nextStop = nil
            return x
        }
        var p: Int? = al.passed
        if before.key == al.key, let kept = before.passed { p = max(p ?? kept, kept) }
        if let m = al.m {
            let behind: [Int] = rows.filter { s in s.m.map { Double($0) < Double(m) - TC.Along.passM } ?? false }.map(\.index)
            if let b = behind.max() { p = max(p ?? b, b) }
        }
        if let b = r.boardIndex, let mv = al.moved, Double(mv) > TC.Along.boardMoved { p = max(p ?? b, b) }
        let yours: Int? = r.to.calls == .yes ? r.to.index : nil
        let yat: Int? = yours.flatMap { y in rows.first(where: { $0.index == y })?.at }
        let fixed: [TC.RideFrame.Stop] = TC.Along.states(TC.Along.evenTimes(rows, yours: yours, yoursAt: yat), passed: p,
                                                         yours: yours)
        al.passed = p
        x.along = al
        x.stops = fixed
        x.nextStop = TC.Along.next(of: fixed)
        return x
    }

    /// INV-21 Observed lateness beats an early live: a live arrival while the lateness seen at the last two stops
    /// passed is at least its delay + 120 s.
    static func inv21Holds(_ a: TC.TimeView?, cross: [Double]) -> Bool {
        guard let x = a, x.source == .live, let s = x.scheduled else { return false }
        return TC.Along.beats(cross, liveDelay: Double(x.at - s))
    }

    /// INV-21's repair: the arrival from the lateness seen (`late`, at the scheduled time + `lateness`), the words
    /// "live says HH:MM, running later", your stop's row time with it.
    static func lateFix(_ r: TC.RideFrame, lateness: Double) -> TC.RideFrame {
        guard let a = r.arrival, let s = a.scheduled else { return r }
        var x: TC.RideFrame = r
        let at: Int = TC.Num.whole(Double(s) + lateness)
        let d: Int = TC.Time.delayMin(at: Double(at), scheduled: Double(s))
        x.words = TC.Along.beatenWords(Double(a.at), tz: r.tz)
        x.arrival = TC.TimeView(at: at, scheduled: s, source: .late, feed: nil, asOf: nil, ageS: nil, live: false,
                                stale: false, delayMin: d, label: TC.Time.label(.late, d))
        if let rows = x.stops, !rows.isEmpty, x.to.calls == .yes, let y = x.to.index {
            let even: [TC.RideFrame.Stop] = TC.Along.evenTimes(rows, yours: y, yoursAt: at)
            x.stops = even
            x.nextStop = TC.Along.next(of: even)
        }
        return x
    }

    /// The S4 repairs in the order of the violations (INV-19, INV-21 on the frame; INV-20's is on the samples, which
    /// the engine drops). `lateness`: the lateness seen for INV-21 (nil: the frame stays).
    static func repairAlong(_ r: TC.RideFrame, violations: [TC.Violation], before: TC.AlongMemory,
                            lateness: Double?) -> TC.RideFrame {
        var x: TC.RideFrame = r
        for v in violations {
            switch v.inv {
            case "INV-19": x = rebuild(x, before: before)
            case "INV-21": if let l = lateness { x = lateFix(x, lateness: l) }
            default: break
            }
        }
        return x
    }
}
