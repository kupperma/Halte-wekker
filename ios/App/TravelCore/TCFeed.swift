import Foundation

extension TC {
    /// (S8b, SPEC 4.14) TCFeed: the feeds keep their own ages and their delays reach every later time. Delay
    /// propagation (live-2), the fed first ride that moves the trip end (live-4, INV-34, `frame.fed`), NS's board time
    /// with NS's own age (live-13, INV-35), each answer's flags (live-19) and the positions keep (live-16). Vectors:
    /// docs/travel/tc-feed-vectors.json (its `about` holds the rules), INV-34 and INV-35 in tc-inv-vectors.json.
    /// Android's twin is travelcore/Feed.kt (`Feeds`).
    enum Feed {
        /// s: an empty or unreadable positions answer keeps non-empty fixes younger than this (live-16).
        static let posKeep: Double = 120

        // MARK: propagate (live-2)

        /// One StopTimeUpdate event (GTFS-RT): its predicted time and/or delay, seconds.
        struct Event: Equatable, Sendable {
            var time: Double?
            var delay: Double?

            init(time: Double? = nil, delay: Double? = nil) {
                self.time = time
                self.delay = delay
            }
        }

        /// One StopTimeUpdate of a trip: its stop sequence (when the feed has it), stop, arrival, departure, skipped.
        struct Update: Equatable, Sendable {
            var seq: Int?
            var stopKey: String
            var arr: Event?
            var dep: Event?
            var skipped: Bool

            init(seq: Int? = nil, stopKey: String, arr: Event? = nil, dep: Event? = nil, skipped: Bool = false) {
                self.seq = seq
                self.stopKey = stopKey
                self.arr = arr
                self.dep = dep
                self.skipped = skipped
            }
        }

        /// `propagate`'s answer: the time (nil: none) and how it came (own, earlier, none).
        struct Propagated: Equatable, Sendable {
            var at: Double?
            var how: String
        }

        /// (live-2) The predicted time at `stopKey` (`kind` dep or arr): the stop's own update as before, else the delay
        /// of the nearest earlier update (by the asked `seq` when known, else by each update's own timetable time,
        /// strictly before: the same timetable time is another stop of the trip, docs/due-left-vectors.json), lateness
        /// only: an early bus waits at the later stops, so an early delay is never lent (S8b review).
        static func propagate(_ updates: [Update], cancelled: Bool = false, stopKey: String, seq: Int?, scheduled: Double,
                              kind: TimeIn.Kind) -> Propagated {
            let none = Propagated(at: nil, how: "none")
            if cancelled { return none }
            if let own = updates.first(where: { $0.stopKey == stopKey }) {
                if own.skipped { return none }
                let order: [Event?] = kind == .dep ? [own.dep, own.arr] : [own.arr, own.dep]
                for case let ev? in order {
                    if let t = ev.time { return Propagated(at: t, how: "own") }
                    if let d = ev.delay { return Propagated(at: scheduled + d, how: "own") }
                }
            }
            var best: (rank: Double, index: Int, delay: Double)? = nil
            for (idx, u) in updates.enumerated() {
                if u.stopKey == stopKey || u.skipped { continue }
                guard let d = delayOf(u) else { continue }
                let rank: Double
                if let s = seq {
                    guard let us = u.seq, us < s else { continue }
                    rank = Double(us)
                } else {
                    guard let st = schedOf(u), st < scheduled else { continue }
                    rank = st
                }
                if let b = best, !(rank > b.rank || (rank == b.rank && idx > b.index)) { continue }
                best = (rank, idx, d)
            }
            guard let b = best else { return none }
            return Propagated(at: scheduled + max(0, b.delay), how: "earlier")
        }

        /// The delay an update lends the stops after it: its departure's, else its arrival's (GTFS-RT).
        private static func delayOf(_ u: Update) -> Double? {
            if let d = u.dep?.delay { return d }
            return u.arr?.delay
        }

        /// An update's own timetable time: an event's time less its delay, the departure first.
        private static func schedOf(_ u: Update) -> Double? {
            for case let ev? in [u.dep, u.arr] {
                guard let t = ev.time, let d = ev.delay else { continue }
                return t - d
            }
            return nil
        }

        // MARK: fedEnd (live-4, INV-34)

        /// `frame.fed`: the docked trip's door end moved by the first ride's fed lateness, or the planned one.
        struct FedFrame: Equatable, Sendable {
            var destAt: Int
            var source: String
            var lateS: Int
        }

        /// (live-4, INV-34) The docked trip's door end for the dock's departure: not fed (a source other than live or
        /// last live): the end, plan. One ride: the end moved by the lateness against the snapshot's current departure
        /// (`at`: the snapshot's end goes with it). More: the end is the later rides' (as planned), so the lateness is
        /// the fed departure against the timetable one (`dep`), the same as the change test; the end is moved only when
        /// the first ride's fed arrival comes after the second ride's planned departure (the change is gone), else the
        /// end as planned (labelled plan: the later rides run as planned). A dock answer that carries the fed `at`
        /// never makes a gone change look made.
        static func fedEnd(rides: [TripSnap.Ride], end: Int, departure: TimeView?) -> FedFrame {
            let plan = TimeView.Source.plan.rawValue
            guard let r0 = rides.first, let dep = departure, dep.source == .live || dep.source == .lastLive else {
                return FedFrame(destAt: end, source: plan, lateS: 0)
            }
            let base: Int = rides.count == 1 ? r0.at : r0.dep
            let late: Int = dep.at - base
            if rides.count == 1 { return FedFrame(destAt: end + late, source: dep.source.rawValue, lateS: late) }
            if let arr = r0.arr, arr + (dep.at - r0.dep) > rides[1].at {
                return FedFrame(destAt: end + late, source: dep.source.rawValue, lateS: late)
            }
            return FedFrame(destAt: end, source: plan, lateS: late)
        }

        /// `frame.fed` for the dock frame `d` and the docked snapshot (nil without a departure or an end).
        static func fedOf(_ snap: TripSnap?, _ d: DockFrame?) -> FedFrame? {
            guard let dep = d?.departure, let end = d?.end, let sn = snap else { return nil }
            return fedEnd(rides: sn.rides, end: end, departure: dep)
        }

        /// INV-34, stated on its own (never through `fedEnd` or `fedOf`, so a slip in either shows; Android's
        /// `Feeds.check34`): the end moves by the first ride's lateness exactly when that is fed and reaches the end (one
        /// ride, or the change gone); the lateness is against `at` for one ride, against `dep` for more.
        static func check34(_ snap: TripSnap?, _ d: DockFrame?, _ fed: FedFrame?) -> [Violation] {
            guard let dep = d?.departure, let end = d?.end, let rides = snap?.rides else { return [] }
            let key: String = d?.tripKey ?? ""
            guard let f = fed else { return [Violation(inv: "INV-34", key: key, detail: "missing")] }
            let isFed: Bool = !rides.isEmpty && (dep.source == .live || dep.source == .lastLive)
            var late: Int = 0
            if isFed { late = dep.at - (rides.count == 1 ? rides[0].at : rides[0].dep) }
            var reaches: Bool = isFed && rides.count == 1
            if isFed && rides.count > 1, let arr = rides[0].arr { reaches = arr + late > rides[1].at }
            let dest: Int = reaches ? end + late : end
            let src: String = reaches ? dep.source.rawValue : TimeView.Source.plan.rawValue
            var out: [Violation] = []
            if f.destAt != dest { out.append(Violation(inv: "INV-34", key: key, detail: "destAt \(f.destAt), want \(dest)")) }
            if f.source != src { out.append(Violation(inv: "INV-34", key: key, detail: "source " + f.source + ", want " + src)) }
            if out.isEmpty && f.lateS != late {
                out.append(Violation(inv: "INV-34", key: key, detail: "lateS \(f.lateS), want \(late)"))
            }
            return out
        }

        // MARK: nsMerge (live-13, INV-35)

        /// One NS board answer for a train: its planned and actual time, cancelled flag and the board's own fetch time.
        struct NsBoard: Equatable, Sendable {
            var planned: Double
            var actual: Double?
            var cancelled: Bool
            var asOf: Double

            init(planned: Double, actual: Double? = nil, cancelled: Bool = false, asOf: Double) {
                self.planned = planned
                self.actual = actual
                self.cancelled = cancelled
                self.asOf = asOf
            }
        }

        /// (live-13) The NS board's time for one call as a time input: NS's own times whole (its actual, else its
        /// planned time; never a delay laid over another feed's timetable), with the board's own asOf (never now); and
        /// the board's cancelled flag of this answer.
        static func nsMerge(owner: String, stopKey: String?, board: NsBoard,
                            kind: TimeIn.Kind = .dep) -> (time: TimeIn, cancelled: Bool) {
            let t = TimeIn(owner: owner, stopKey: stopKey, at: board.actual ?? board.planned, scheduled: board.planned, kind: kind,
                           source: .ns, asOf: board.asOf, origin: .fetched)
            return (t, board.cancelled)
        }

        /// (iOS host, live-13) NS's board is laid over a way's own time: the board is live at `t` (its own age within NS's
        /// limit) and, when the way's own time is live, newer than the answer that gave it (`answered`).
        static func nsLays(boardAsOf: Double?, wayLive: Bool, answered: Double?, t: Double) -> Bool {
            guard let b = boardAsOf, let lim = Time.limit(.ns), t - b <= lim else { return false }
            if wayLive, let a = answered, b <= a { return false }
            return true
        }

        // MARK: flags (live-19)

        /// One answer's flags (NS): cancelled, platform changed, at its time `t`.
        struct FeedFlags: Equatable, Sendable {
            var t: Double
            var cancelled: Bool
            var platformChanged: Bool

            init(t: Double, cancelled: Bool = false, platformChanged: Bool = false) {
                self.t = t
                self.cancelled = cancelled
                self.platformChanged = platformChanged
            }
        }

        /// (live-19) The newest answer's flags (by t; a tie: the later in the list); nil: none heard. Never sticky.
        static func flags(_ answers: [FeedFlags]) -> FeedFlags? {
            var last: FeedFlags? = nil
            for a in answers where last == nil || a.t >= (last?.t ?? 0) { last = a }
            return last
        }

        // MARK: positionsKeep (live-16)

        /// (live-16) True: keep the old positions (an empty or unreadable answer, `new` 0 or nil, and non-empty old fixes
        /// younger than `posKeep`).
        static func keepFixes(old: Int, oldAt: Double?, new: Int?, now: Double) -> Bool {
            guard new == nil || new == 0, old > 0, let at = oldAt else { return false }
            return now - at < posKeep
        }

        // MARK: INV-35

        /// INV-35 on one fed time at `t`: the detail of a break, or nil. A live time carries its own asOf, its age is
        /// t - asOf, within its feed's limit.
        static func check35(_ v: TimeView?, t: Int) -> String? {
            guard let v, v.live else { return nil }
            guard let asOf = v.asOf else { return "live without asOf" }
            let want: Int = t - asOf
            // the view's age is whole(t - asOf) of the unrounded times, `t` and `asOf` here each rounded: one second
            // apart is that rounding (the host's times have fractions), not an age from another clock
            guard let age = v.ageS, abs(age - want) <= 1 else {
                return "age " + (v.ageS.map { String($0) } ?? "null") + ", want \(want)"
            }
            let lim: Double? = v.feed.flatMap { Time.limit($0) }
            guard let l = lim, Double(want) <= l else {
                return "age \(want) over " + (lim.map { String(Num.whole($0)) } ?? "none")
            }
            return nil
        }

        /// INV-35's repair: lent (lastLive) while asOf is at most 900 s old, else the timetable time.
        static func downgrade(_ v: TimeView, t: Int) -> TimeView {
            var out: TimeView = v
            out.live = false
            if let a = v.asOf, Double(t - a) <= Time.lastLiveMax {
                out.source = .lastLive
                out.stale = true
                out.ageS = t - a
                out.label = Time.label(.lastLive, v.delayMin)
                return out
            }
            out.at = v.scheduled ?? v.at
            out.source = .timetable
            out.stale = false
            out.asOf = nil
            out.ageS = nil
            out.delayMin = 0
            out.label = Time.label(.timetable, 0)
            return out
        }

        // MARK: the step's tail

        /// The S8b part of every step, after S8a's: INV-35 on the dock's departure (downgraded), then `frame.fed` from
        /// the docked snapshot, then INV-34 (recomputed); a guard line once per (inv, key).
        static func tail(_ s: inout State, into out: inout Frame, effects: inout [Effect], violations: inout [Violation]) {
            var d: DockFrame? = out.dock
            var found: [Violation] = []
            if var df = d, let dep = df.departure, let bad = check35(dep, t: out.t) {
                found.append(Violation(inv: "INV-35", key: df.tripKey ?? "", detail: bad))
                df.departure = downgrade(dep, t: out.t)
                d = df
            }
            let snap: TripSnap? = s.dock.key != nil ? s.dock.snap : nil
            var fed: FedFrame? = fedOf(snap, d)
            let broken: [Violation] = check34(snap, d, fed)
            if !broken.isEmpty {
                found += broken
                fed = fedOf(snap, d)
            }
            for v in found {
                violations.append(v)
                if s.once.insert("guard|" + v.inv + "|" + v.key).inserted {
                    effects.append(.log(kind: .ride, line: Log.guardLine(v, label: v.key.isEmpty ? "none" : v.key)))
                }
            }
            out.dock = d
            out.fed = fed
        }
    }
}
