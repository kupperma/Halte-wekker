import Foundation

extension TC {
    /// (S8a, SPEC 4.14) The `plan` event: Plan's question (`mode` now|leave|arrive, `at`) and its answer. With `rows` or
    /// `ok == false` it is an ask (false: it failed; the last good rows stay); with neither a re-read (the host's own
    /// look at its stores: a new `moved`, the rows judged again at its t). `moved`: metres you moved since the place of
    /// the last ask (the host's). `closed`: Plan closed (the plan memory goes). Sent by `PlanTripModel` on each answer,
    /// on each 15 s re-read while Plan is open and when it closes. Android's twin is travelcore/Plan.kt `PlanIn`.
    struct PlanIn: Equatable, Sendable {
        /// One row of the answer: `start` the door start (when you set off), `dep` the first ride's departure now (live
        /// or timetable; nil for a walk only), `live` whether `dep` is a fresh live time, `arrive` at the door, `metres`
        /// the straight line from your best fix to the first ride's stop (nil without a fix).
        struct Row: Equatable, Sendable {
            var id: String
            var start: Double
            var arrive: Double
            var dep: Double?
            var live: Bool
            var cancelled: Bool
            var metres: Double?

            init(id: String, start: Double, arrive: Double, dep: Double? = nil, live: Bool = false, cancelled: Bool = false,
                 metres: Double? = nil) {
                self.id = id
                self.start = start
                self.arrive = arrive
                self.dep = dep
                self.live = live
                self.cancelled = cancelled
                self.metres = metres
            }
        }

        var t: Double
        var mode: String
        var at: Double?
        var ok: Bool
        var rows: [Row]?
        var moved: Double?
        var walk: WalkIn?
        var tz: Int?
        var closed: Bool
        /// (S8b, LOW lastMainAsk) A later page of the same question: its rows count as an answer's, but the last ask and
        /// failed stay the main ask's.
        var page: Bool

        init(t: Double, mode: String = "now", at: Double? = nil, ok: Bool = true, rows: [Row]? = nil, moved: Double? = nil,
             walk: WalkIn? = nil, tz: Int? = nil, closed: Bool = false, page: Bool = false) {
            self.t = t
            self.mode = mode
            self.at = at
            self.ok = ok
            self.rows = rows
            self.moved = moved
            self.walk = walk
            self.tz = tz
            self.closed = closed
            self.page = page
        }
    }

    /// (S8a) The plan memory: Plan's last question, the last answer's rows (nil before the first answer, empty after an
    /// empty one), whether the last ask failed, the walk, the metres moved and the last ask's time. Never kept in the
    /// Memo (a relaunch drops it; Plan asks again).
    struct PlanMemory: Equatable, Sendable {
        var held = false
        var mode = "now"
        var at: Double?
        var tz = 3600
        var rows: [PlanIn.Row]?
        var failed = false
        var walk: WalkIn?
        var moved: Double = 0
        var lastAsk: Double?
    }

    /// (S8a, SPEC 3.3, 4.14) `frame.plan`: every row of the answer judged at t (state and whether it can be taken), the
    /// kept ids, the chart window, "No trips", whether the last ask failed, whether a re-ask is due and when the last
    /// was. The chart, the bottom card, the best, Take and the refresh read it. Android's twin is `PlanFrame`.
    struct PlanFrame: Equatable, Sendable {
        struct Row: Equatable, Sendable {
            var id: String
            /// `open|mayBeLate|tooLate|departed|cancelled|afterDeadline` (INV-33).
            var state: String
            var takeable: Bool
        }

        var mode: String
        var at: Int?
        var rows: [Row]
        var keep: [String]
        /// The chart window's start (plan-17).
        var window: Int
        /// "No trips": the last answer was empty and the last ask did not fail (plan-13).
        var words: String?
        var failed: Bool
        /// A re-ask is due (plan-5, `PlanRefresh.due`).
        var askDue: Bool
        var lastAsk: Int?
    }

    /// (S8a, SPEC 4.14, INV-33) TCPlan: Plan rows by Reach, the door start and the deadline. Vectors:
    /// docs/travel/tc-plan-vectors.json (its `about` holds the rules) and tc-inv-vectors.json INV-33. Pure: Reach's and
    /// ResultsChart's rules, no clock, no store.
    enum Plan {
        static let open = "open"
        static let mayBeLate = "mayBeLate"
        static let tooLate = "tooLate"
        static let departed = "departed"
        static let cancelled = "cancelled"
        static let afterDeadline = "afterDeadline"
        static let takeable: Set<String> = [open, mayBeLate]
        static let kept: Set<String> = [open, mayBeLate, afterDeadline]

        /// s: LiveKeep's door start rule (set off more than 90 s ago), used only without a fix.
        static let startLate: Double = 90
        /// s and m: re-ask at most every 2 min, or at once on a 150 m move (plan-5).
        static let askEvery: Double = 120
        static let askMoved: Double = 150
        static let noTrips = "No trips"

        /// The first ride's departure as Reach reads it: live when the row says so, else the timetable's.
        static func departure(_ r: PlanIn.Row) -> TimeView? {
            guard let d = r.dep, d.isFinite else { return nil }
            return TimeView(at: Num.whole(d), scheduled: nil, source: r.live ? .live : .timetable, feed: nil, asOf: nil,
                            ageS: nil, live: r.live, stale: false, delayMin: nil, label: "")
        }

        /// A row's state at t: cancelled; Reach's left as departed and tooLate as too late; to come or at a run with no
        /// fix and the door start more than 90 s ago too late; an Arrive-by row there after the deadline afterDeadline
        /// (plan-3); Reach's mayBeLate (plan-4); a no-live departure not yet `passGrace` past its time that you reach only
        /// after it (`onlyIfLate`) may be late too; else open.
        static func rowState(t: Double, row r: PlanIn.Row, mode: String, at: Double?, walk: WalkIn?) -> String {
            if r.cancelled { return cancelled }
            let m: Double? = r.metres.flatMap { $0.isFinite ? $0 : nil }
            let dep: TimeView? = departure(r)
            let v: Reach.Verdict = Reach.verdict(t: t, dep: dep, cancelled: false, metres: m, movingToward: false,
                                                 walk: walk, seen: nil)
            if v == .left { return departed }
            if v == .tooLate { return tooLate }
            if v == .toCome || v == .canRun, m == nil, t > r.start + startLate { return tooLate }
            if mode == "arrive", let a = at, r.arrive > a { return afterDeadline }
            if v == .mayBeLate { return mayBeLate }
            if onlyIfLate(t: t, dep: dep, metres: m, walk: walk) { return mayBeLate }
            return open
        }

        /// (S8a review, plan-4) Before `passGrace` past its time Reach judges a departure with no live time by its time
        /// plus `grace` (it may be late), so one you reach a few minutes after its timetable time is still to come. On
        /// time it leaves before you get there: you catch it only if it runs late. True when the departure has no live
        /// time, t is at most `passGrace` past it and a brisk walk does not get you to its stop by its own time.
        static func onlyIfLate(t: Double, dep: TimeView?, metres m: Double?, walk: WalkIn?) -> Bool {
            guard let d = dep, d.source != .live else { return false }
            let at: Double = Double(d.at)
            guard t <= at + Reach.passGrace else { return false }
            return Reach.by(t, at, metres: m, walk: walk) == .tooLate
        }

        /// B (open) is better than A: sets off no sooner and is there no later, and one of them strictly (plan-6, by door
        /// start).
        static func dominates(_ b: PlanIn.Row, _ a: PlanIn.Row) -> Bool {
            b.start >= a.start && b.arrive <= a.arrive && (b.start > a.start || b.arrive < a.arrive)
        }

        /// The kept ids, in answer order: open, mayBeLate or afterDeadline, less every row an open row is better than.
        static func keep(t: Double, rows: [PlanIn.Row], mode: String, at: Double?, walk: WalkIn?) -> [String] {
            var st: [String: String] = [:]
            for r in rows { st[r.id] = rowState(t: t, row: r, mode: mode, at: at, walk: walk) }
            let k: [PlanIn.Row] = rows.filter { kept.contains(st[$0.id] ?? "") }
            let opens: [PlanIn.Row] = k.filter { st[$0.id] == open }
            return k.filter { a in !opens.contains { b in b.id != a.id && dominates(b, a) } }.map(\.id)
        }

        /// The chart window (plan-17): the question's own start (now's tick, a leave-at tick, two hours to the half hour
        /// after an arrive-by time), earlier when a kept takeable row sets off before it (its tick), never before half an
        /// hour ago (`ResultsChart.minStart`). `tz`: the local offset (the ticks are local half hours).
        static func window(t: Double, tz: Int, mode: String, at: Double?, rows: [PlanIn.Row], walk: WalkIn?) -> Int {
            var base: Double
            if mode == "arrive", let a = at {
                base = ResultsChart.ceilTick(a, off: tz) - ResultsChart.window
            } else if mode == "leave", let a = at {
                base = ResultsChart.floorTick(a, off: tz)
            } else {
                base = ResultsChart.floorTick(t, off: tz)
            }
            let ids: Set<String> = Set(keep(t: t, rows: rows, mode: mode, at: at, walk: walk))
            let e: Double? = rows.filter {
                ids.contains($0.id) && takeable.contains(rowState(t: t, row: $0, mode: mode, at: at, walk: walk))
            }.map(\.start).min()
            if let e = e { base = min(base, ResultsChart.floorTick(e, off: tz)) }
            return Num.whole(max(ResultsChart.minStart(now: t, off: tz), base))
        }

        /// (plan-5, `PlanRefresh.due`) A re-ask is due: no ask yet, 2 min since the last, or a 150 m move since its place.
        static func refreshDue(lastAsk: Double?, now: Double, moved: Double?) -> Bool {
            guard let l = lastAsk else { return true }
            return now - l >= askEvery || (moved ?? 0) >= askMoved
        }

        /// One plan event into the memory: closed clears it; an ask sets lastAsk; a failed one keeps the last rows. `tz`:
        /// the event's, else the memory's, else the dock memory's.
        static func take(_ m: inout PlanMemory, _ e: PlanIn, dockTz: Int) {
            if e.closed {
                m = PlanMemory()
                return
            }
            m.tz = e.tz ?? (m.held ? m.tz : dockTz)
            m.held = true
            m.mode = e.mode
            m.at = e.at
            m.walk = e.walk
            m.moved = e.moved ?? 0
            // (S8b, LOW lastMainAsk) a later page of the same question: its rows as an answer's, but lastAsk and failed
            // stay the main ask's, and a failed page changes nothing
            if e.page {
                if e.ok, let rows = e.rows {
                    var once = Set<String>()
                    m.rows = rows.filter { once.insert($0.id).inserted }
                }
                return
            }
            if !e.ok {
                m.failed = true
                m.lastAsk = e.t
            } else if let rows = e.rows {
                // (S8a review) the answer's rows once each: of a repeated id the first counts, as INV-33 checks it
                var once = Set<String>()
                m.rows = rows.filter { once.insert($0.id).inserted }
                m.failed = false
                m.lastAsk = e.t
            }
        }

        /// `frame.plan` at t; nil while no plan is held.
        static func frame(_ m: PlanMemory, t: Double) -> PlanFrame? {
            guard m.held else { return nil }
            let rows: [PlanIn.Row] = m.rows ?? []
            let fr: [PlanFrame.Row] = rows.map { r in
                let s: String = rowState(t: t, row: r, mode: m.mode, at: m.at, walk: m.walk)
                return PlanFrame.Row(id: r.id, state: s, takeable: takeable.contains(s))
            }
            let empty: Bool = m.rows?.isEmpty ?? false
            return PlanFrame(mode: m.mode, at: m.at.map(Num.whole), rows: fr,
                             keep: keep(t: t, rows: rows, mode: m.mode, at: m.at, walk: m.walk),
                             window: window(t: t, tz: m.tz, mode: m.mode, at: m.at, rows: rows, walk: m.walk),
                             words: empty && !m.failed ? noTrips : nil, failed: m.failed,
                             askDue: refreshDue(lastAsk: m.lastAsk, now: t, moved: m.moved), lastAsk: m.lastAsk.map(Num.whole))
        }

        // MARK: INV-33

        /// INV-33 on a plan frame against the memory (tc-inv-vectors.json aboutS8a): a row not in the answer, a state
        /// that is not `rowState`'s, takeable not as the wanted state, a kept row whose wanted state is not kept (each
        /// keyed by the row id); an empty successful answer with rows, kept rows or words other than "No trips" (key
        /// `plan`).
        static func check33(t: Double, _ m: PlanMemory, _ f: PlanFrame?) -> [Violation] {
            guard let f = f else { return [] }
            var rows: [String: PlanIn.Row] = [:]
            for r in m.rows ?? [] where rows[r.id] == nil { rows[r.id] = r }
            var out: [Violation] = []
            for fr in f.rows {
                guard let r = rows[fr.id] else {
                    out.append(Violation(inv: "INV-33", key: fr.id, detail: "not in the answer"))
                    continue
                }
                let want: String = rowState(t: t, row: r, mode: m.mode, at: m.at, walk: m.walk)
                if fr.state != want {
                    out.append(Violation(inv: "INV-33", key: fr.id, detail: "state " + fr.state + ", want " + want))
                }
                let tw: Bool = takeable.contains(want)
                if fr.takeable != tw {
                    out.append(Violation(inv: "INV-33", key: fr.id,
                                         detail: "takeable " + String(fr.takeable) + ", want " + String(tw)))
                }
            }
            for i in f.keep {
                guard let r = rows[i] else { continue }
                let want: String = rowState(t: t, row: r, mode: m.mode, at: m.at, walk: m.walk)
                if !kept.contains(want) { out.append(Violation(inv: "INV-33", key: i, detail: "kept when " + want)) }
            }
            if m.rows?.isEmpty ?? false, !m.failed, !f.rows.isEmpty || !f.keep.isEmpty || f.words != noTrips {
                out.append(Violation(inv: "INV-33", key: "plan", detail: "empty answer not No trips"))
            }
            return out
        }

        /// The tail of every step (SPEC 3.3; a `plan` event was taken into the memory before the step's rules): a
        /// restore drops it; `frame.plan` from the memory at the step's t, INV-33 on it (the frame recomputed; a guard
        /// line once per key).
        static func tail(_ s: inout State, _ e: Event, into out: inout Frame, effects: inout [Effect],
                         violations: inout [Violation]) {
            if case .restore = e { s.plan = PlanMemory() }
            let t = Double(out.t)
            guard let f = Plan.frame(s.plan, t: t) else {
                out.plan = nil
                return
            }
            let found: [Violation] = check33(t: t, s.plan, f)
            out.plan = found.isEmpty ? f : Plan.frame(s.plan, t: t)
            for v in found {
                violations.append(v)
                if s.once.insert("guard|" + v.inv + "|" + v.key).inserted {
                    effects.append(.log(kind: .ride, line: Log.guardLine(v, label: v.key)))
                }
            }
        }
    }
}
