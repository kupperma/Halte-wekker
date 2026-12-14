import Foundation

extension TC {
    /// (S8a, SPEC 4.14) One plan answer as the Plan screen holds it, and the mode it was asked in. Sent by
    /// `PlanTripModel` on each answer and on each 15 s re-read of the live stores (SPEC 3.4): the rows are the answer's
    /// trips with their times as the stores have them now. Android's twin is travelcore/Plan.kt.
    struct PlanIn: Equatable, Sendable {
        struct Row: Equatable, Sendable {
            var id: String
            /// The door start: when you leave your door (or where you are).
            var start: Double
            /// The first ride's timetable departure.
            var dep: Double
            /// The first ride's departure now (live, or a lateness lent to it); nil: `dep`.
            var at: Double?
            /// `at` is a live time.
            var live: Bool
            /// The door end: there, door to door.
            var end: Double
            var cancelled: Bool
            /// m: you to the first ride's stop, from the best fix; nil: not planned from where you are, or no fix.
            var metres: Double?

            init(id: String, start: Double, dep: Double, at: Double? = nil, live: Bool = false, end: Double,
                 cancelled: Bool = false, metres: Double? = nil) {
                self.id = id
                self.start = start
                self.dep = dep
                self.at = at
                self.live = live
                self.end = end
                self.cancelled = cancelled
                self.metres = metres
            }

            var current: Double { at ?? dep }
        }

        var t: Double
        var tz: Int?
        /// "now", "leave" (at `at`) or "arrive" (by `at`, the deadline).
        var mode: String
        var at: Double?
        var rows: [Row]
        /// The question got no answer (the rows are the last good answer's, or none).
        var failed: Bool
        /// Your walk (`WalkIn`), for Reach's pace.
        var walk: WalkIn?

        init(t: Double, tz: Int? = nil, mode: String = "now", at: Double? = nil, rows: [Row] = [], failed: Bool = false,
             walk: WalkIn? = nil) {
            self.t = t
            self.tz = tz
            self.mode = mode
            self.at = at
            self.rows = rows
            self.failed = failed
            self.walk = walk
        }

        /// The deadline: the asked time of an Arrive-by question.
        var deadline: Double? { mode == "arrive" ? at : nil }
    }

    /// (S8a) The last plan answer; the rows' states are made again at every step's time (a row ages into "may be late"
    /// or "departed" without a new answer). Not in the Memo: Plan asks again when it opens.
    struct PlanMemory: Equatable, Sendable {
        var last: PlanIn?
    }

    /// (S8a, SPEC 3.3, 4.14) The Plan screen's rows: each row's state and whether it can be taken, the deadline, "No
    /// trips" and where the chart window opens. The chart, the bottom card, the best and Take read it.
    struct PlanFrame: Equatable, Sendable {
        struct Row: Equatable, Sendable {
            var id: String
            /// `open|mayBeLate|tooLate|departed|cancelled|afterDeadline` (INV-33).
            var state: String
            var takeable: Bool
            var start: Int
            var dep: Int
            var end: Int
        }

        var mode: String
        var deadline: Int?
        var rows: [Row]
        /// A successful answer with no trips: the screen says "No trips" (plan-13).
        var noTrips: Bool
        var failed: Bool
        /// The chart window's start: `floorTick(min(window by the mode, earliest takeable door start))` (plan-17).
        var window: Int
    }

    /// (S8a, SPEC 4.14, INV-33) Plan rows by Reach and the deadline. Pure: no clock, no store.
    enum Plan {
        enum RowState: String, Equatable, Sendable, CaseIterable {
            case open, mayBeLate, tooLate, departed, cancelled, afterDeadline
        }

        /// s: with no metres to the first stop, a row is too late this long after its door start (`LiveKeep.keep`).
        static let doorGrace: Double = 90
        /// s: the chart's ticks are half hours (`ResultsChart.tick`).
        static let tick: Double = 1800
        /// s: the chart window is two hours (`ResultsChart.window`).
        static let window: Double = 7200
        /// s: the earliest window starts at the half hour at or before half an hour ago (`ResultsChart.back`).
        static let back: Double = 1800

        /// The first ride's departure as Reach reads it: live when the row says so, else the timetable's (a lateness
        /// lent to it counts in `at`, SPEC 4.7).
        static func departure(_ r: PlanIn.Row) -> TimeView {
            let at: Int = Num.whole(r.current)
            let dep: Int = Num.whole(r.dep)
            let delay: Int = Num.whole(Double(at - dep) / 60)
            return TimeView(at: at, scheduled: dep, source: r.live ? .live : .timetable, feed: r.live ? .transitous : nil,
                            asOf: nil, ageS: nil, live: r.live, stale: false, delayMin: delay,
                            label: r.live ? (delay > 0 ? "+" + String(delay) : (delay < 0 ? String(delay) : "on time")) : "")
        }

        /// A row's state at t, the first that applies: cancelled; Reach's verdict on the first ride `left`: departed;
        /// an Arrive-by row there after the deadline: afterDeadline (plan-3); Reach `mayBeLate` (a no-live late bus you
        /// can still reach, plan-4) or `tooLate`; else, without metres to the stop, the door start more than 90 s ago:
        /// tooLate (keep by door start, plan-6); else open.
        static func state(t: Double, row r: PlanIn.Row, deadline: Double?, walk: WalkIn?) -> RowState {
            if r.cancelled { return .cancelled }
            let m: Double? = r.metres.flatMap { $0.isFinite ? $0 : nil }
            let v: Reach.Verdict = Reach.verdict(t: t, dep: departure(r), cancelled: false, metres: m, movingToward: false,
                                                 walk: walk, seen: nil)
            switch v {
            case .cancelled: return .cancelled
            case .left: return .departed
            default: break
            }
            if let d = deadline, r.end > d { return .afterDeadline }
            switch v {
            case .mayBeLate: return .mayBeLate
            case .tooLate: return .tooLate
            default: break
            }
            if m == nil, r.start < t - doorGrace { return .tooLate }
            return .open
        }

        /// Only an open or may-be-late row can be taken (INV-33).
        static func takeable(_ s: RowState) -> Bool { s == .open || s == .mayBeLate }

        /// (plan-6) The rows still worth a place in the answer, by door start and Reach (it replaces `LiveKeep.keep` by
        /// first departure): those you can still take, the deadline aside.
        static func keep(t: Double, row: PlanIn.Row, walk: WalkIn?) -> Bool {
            takeable(state(t: t, row: row, deadline: nil, walk: walk))
        }

        /// (plan-6) The ids of the rows no other row beats outright by door start: another leaves your door no earlier
        /// and is there sooner. In the given order.
        static func useful(_ rows: [PlanIn.Row]) -> [String] {
            rows.filter { r in !rows.contains { $0.id != r.id && $0.start >= r.start && $0.end < r.end } }.map(\.id)
        }

        // MARK: the window (plan-17)

        static func floorTick(_ t: Double, tz: Int) -> Double {
            floor((t + Double(tz)) / tick) * tick - Double(tz)
        }

        static func ceilTick(_ t: Double, tz: Int) -> Double {
            ceil((t + Double(tz)) / tick) * tick - Double(tz)
        }

        /// Where the window opens by the mode (`ResultsChart.initialStart`): now, the half hour at or before t; leave at
        /// a time, the half hour at or before it; arrive by a time, the two hours up to the half hour after it; never
        /// before the earliest window.
        static func modeStart(t: Double, mode: String, at: Double?, tz: Int) -> Double {
            let s: Double
            switch (mode, at) {
            case ("leave", let a?): s = floorTick(a, tz: tz)
            case ("arrive", let a?): s = ceilTick(a, tz: tz) - window
            default: s = floorTick(t, tz: tz)
            }
            return max(s, floorTick(t - back, tz: tz))
        }

        /// The window: `floorTick(min(mode start, earliest takeable door start))`, never before the earliest window, so
        /// a row you can still take whose door start is just before the half hour has its row (plan-17).
        static func windowStart(t: Double, mode: String, at: Double?, tz: Int, takeableStarts: [Double]) -> Int {
            let base: Double = modeStart(t: t, mode: mode, at: at, tz: tz)
            guard let e = takeableStarts.filter({ $0.isFinite }).min(), e < base else { return Num.whole(base) }
            return Num.whole(max(floorTick(e, tz: tz), floorTick(t - back, tz: tz)))
        }

        // MARK: the frame

        /// The frame at t from the last answer; nil before any.
        static func frame(_ m: PlanMemory, t: Double) -> PlanFrame? {
            guard let p = m.last else { return nil }
            let tz: Int = p.tz ?? 3600
            let deadline: Double? = p.deadline
            let rows: [PlanFrame.Row] = p.rows.map { r in
                let s: RowState = state(t: t, row: r, deadline: deadline, walk: p.walk)
                return PlanFrame.Row(id: r.id, state: s.rawValue, takeable: takeable(s), start: Num.whole(r.start),
                                     dep: Num.whole(r.dep), end: Num.whole(r.end))
            }
            let starts: [Double] = zip(p.rows, rows).filter { $0.1.takeable }.map { $0.0.start }
            return PlanFrame(mode: p.mode, deadline: deadline.map(Num.whole), rows: rows,
                             noTrips: p.rows.isEmpty && !p.failed, failed: p.failed,
                             window: windowStart(t: t, mode: p.mode, at: p.at, tz: tz, takeableStarts: starts))
        }

        /// The step's part (SPEC 3.3): a `plan` event keeps its answer; every step makes the frame at its time.
        static func step(_ m: inout PlanMemory, _ e: Event) {
            if case .plan(let p) = e { m.last = p }
        }

        // MARK: INV-33

        /// INV-33: every row's state is Reach's and the deadline's (recomputed from the answer); a takeable row is open
        /// or may be late; an Arrive-by row there after the deadline is not takeable; an empty successful answer leaves
        /// no row. Key: the row id ("" for the answer).
        static func check(_ f: PlanFrame?, _ m: PlanMemory, t: Double) -> [Violation] {
            guard let f = f else { return [] }
            var out: [Violation] = []
            let p: PlanIn? = m.last
            for (i, r) in f.rows.enumerated() {
                var want: RowState?
                if let p = p, i < p.rows.count, p.rows[i].id == r.id {
                    want = state(t: t, row: p.rows[i], deadline: p.deadline, walk: p.walk)
                }
                if let w = want, w.rawValue != r.state {
                    out.append(Violation(inv: "INV-33", key: r.id, detail: "state " + r.state + ", Reach " + w.rawValue))
                    continue
                }
                let s: RowState? = RowState(rawValue: r.state)
                if r.takeable && !(s.map(takeable) ?? false) {
                    out.append(Violation(inv: "INV-33", key: r.id, detail: r.state + " takeable"))
                } else if r.takeable, let d = f.deadline, r.end > d {
                    out.append(Violation(inv: "INV-33", key: r.id, detail: "takeable after the deadline"))
                }
            }
            if f.noTrips, !f.rows.isEmpty {
                out.append(Violation(inv: "INV-33", key: "", detail: "no trips with " + String(f.rows.count) + " rows"))
            }
            return out
        }

        /// The repair (SPEC 2.5, only degrades): each broken row takes the recomputed state, and is takeable only when
        /// that state is and it is there by the deadline; "No trips" with rows drops the rows.
        static func repair(_ f: PlanFrame, _ m: PlanMemory, t: Double, found: [Violation]) -> PlanFrame {
            var out: PlanFrame = f
            let keys: Set<String> = Set(found.map(\.key))
            if keys.contains("") && out.noTrips { out.rows = [] }
            for i in out.rows.indices where keys.contains(out.rows[i].id) {
                var s: RowState = RowState(rawValue: out.rows[i].state) ?? .tooLate
                if let p = m.last, i < p.rows.count, p.rows[i].id == out.rows[i].id {
                    s = state(t: t, row: p.rows[i], deadline: p.deadline, walk: p.walk)
                }
                if let d = out.deadline, out.rows[i].end > d, takeable(s) { s = .afterDeadline }
                out.rows[i].state = s.rawValue
                out.rows[i].takeable = out.rows[i].takeable && takeable(s)
            }
            return out
        }
    }
}
