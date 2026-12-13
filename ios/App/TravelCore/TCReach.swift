import Foundation

extension TC {
    /// (S3b, SPEC 4.7) Your walk as `WalkPlan.mine` builds it (`FromStopViews.swift`): your learned speed
    /// (`Habits.walkSpeed`), how many walks it was learned from, and the planner's speed (`HabitStore.pedestrianSpeed()`,
    /// else `Habits.plannerWalk`). The host passes it; the core never reads the habit store.
    struct WalkIn: Equatable, Sendable {
        var speedMps: Double?
        var walks: Int
        var plannerSpeedMps: Double

        init(speedMps: Double? = nil, walks: Int = 0, plannerSpeedMps: Double = 0) {
            self.speedMps = speedMps
            self.walks = walks
            self.plannerSpeedMps = plannerSpeedMps
        }
    }

    /// (S3b, SPEC 4.7) Can you still make a ride: the one rule every "has it left" and "can I still get there" reads
    /// (S3b the change call; S6a the dock's best and at-stop; S6b the leave clock). Pure: no clock, no store. As
    /// Android's `Reach`. Vectors: docs/travel/tc-reach-vectors.json.
    enum Reach {
        enum Verdict: String, Equatable, Sendable {
            case cancelled, left, mayBeLate, tooLate, canRun, toCome
        }

        /// The ride's own GPS against its stop, read only while fresh: `left` past it, `notLeft` at or before it.
        enum Seen: String, Equatable, Sendable {
            case left, notLeft
        }

        /// s: a live departure has left this long after it (`DueLeft.passGrace`).
        static let passGrace: Double = 60
        /// s: with no live time it may be late this long after its time (`DueLeft.grace`).
        static let grace: Double = 300
        /// m: at its stop (`DueLeft.nearMetres`).
        static let nearMetres: Double = 200
        /// m/s: a brisk walk (`DockHold.brisk`).
        static let brisk: Double = 1.7
        /// Streets against the straight line (`DockHold.streets`).
        static let streets: Double = 1.3
        /// Walks before your own pace counts (`WalkPlan.walksNeeded`).
        static let walksNeeded: Int = 5

        /// Your pace, m/s: your own speed once `walksNeeded` walks are learned, else the planner's; with neither (or no
        /// walk at all) a brisk walk, so nothing is "only at a run".
        static func pace(_ w: WalkIn?) -> Double {
            guard let w = w else { return brisk }
            if w.walks >= walksNeeded, let v = w.speedMps, v.isFinite, v > 0 { return v }
            let p: Double = w.plannerSpeedMps
            return p.isFinite && p > 0 ? p : brisk
        }

        /// By time `d`: unknown metres or at its stop: to come; not even at a brisk walk: too late; not at your pace:
        /// can run; else to come.
        static func by(_ t: Double, _ d: Double, metres: Double?, walk: WalkIn?) -> Verdict {
            guard let m = metres, m.isFinite, m > nearMetres else { return .toCome }
            let left: Double = d - t
            if m * streets / brisk > left { return .tooLate }
            if m * streets / pace(walk) > left { return .canRun }
            return .toCome
        }

        /// At its stop, or there by `until` at a brisk walk (`DockHold.reach`).
        static func reachable(_ m: Double, until: Double, t: Double) -> Bool {
            m <= nearMetres || m * streets / brisk <= until - t
        }

        /// SPEC 4.7's verdict, the first that applies: cancelled; its own GPS past the stop: left; no departure: to come;
        /// its own GPS at or before the stop: to come once its time is past, else by its time. A live departure: left
        /// `passGrace` after it, else by its time. No live time (a lent lateness counts in `dep.at`): left `grace` after
        /// it; after `passGrace` may be late while you are at its stop or can be there by `grace` after it at a brisk walk
        /// (unknown metres: left, as DueLeft; moving toward it never disqualifies, K10); before that by `grace` after it.
        static func verdict(t: Double, dep: TimeView?, cancelled: Bool, metres: Double?, movingToward: Bool,
                            walk: WalkIn?, seen: Seen?) -> Verdict {
            if cancelled { return .cancelled }
            if seen == .left { return .left }
            guard let dep = dep else { return .toCome }
            let at: Double = Double(dep.at)
            if seen == .notLeft { return t > at ? .toCome : by(t, at, metres: metres, walk: walk) }
            if dep.source == .live {
                if t > at + passGrace { return .left }
                return by(t, at, metres: metres, walk: walk)
            }
            if t > at + grace { return .left }
            if t > at + passGrace {
                guard let m = metres, m.isFinite else { return .left }
                return reachable(m, until: at + grace, t: t) ? .mayBeLate : .left
            }
            return by(t, at + grace, metres: metres, walk: walk)
        }

        // MARK: the leave clock (S6b, SPEC 4.7, INV-27)

        /// m/s: the planner's walking pace when the host passes none (`Habits.PLANNER_WALK`, Android's twin).
        static let plannerWalk: Double = 1.2

        /// (S6b review, SPEC 4.7 "streets x 1.3 as DockHold.streets") The walk's length from the best fix's straight
        /// metres: along streets, `streets` (1.3) times the straight line, whole metres (as `by` and `reachable` walk it).
        /// `WalkPlan` takes the walk's own length, so the straight line alone made the walk short and the leave time late.
        static func streetMetres(_ metres: Int?) -> Double? {
            metres.map { Num.round(Double($0) * streets) }
        }

        /// `WalkPlan.shown` over the host-passed walk inputs (never `WalkPlan.mine`) and the best fix's metres along
        /// streets (`streetMetres`): `walkBefore` is the planner's walk to the first ride's stop in whole minutes.
        static func shown(walkBefore: Int, metres: Int?, walk: WalkIn?) -> WalkPlan.Shown {
            let pace: Double = walk.map { $0.plannerSpeedMps > 0 ? $0.plannerSpeedMps : plannerWalk } ?? plannerWalk
            return WalkPlan.shown(planned: walkBefore, metres: streetMetres(metres), speed: walk?.speedMps,
                                  walks: walk?.walks ?? 0, plannerSpeed: pace)
        }

        /// (S6b) The one leave time every surface reads: `WalkPlan.leave(depAt - walkBefore * 60, WalkPlan.shown(...))`,
        /// the planner's walk before the departure (live when there is one), later by what your learned walk saves
        /// beyond the 2 min spare; never earlier than the planner's. Whole seconds.
        static func leaveAt(depAt: Int, walkBefore: Int, metres: Int?, walk: WalkIn?) -> Int {
            depAt - walkBefore * 60 + shown(walkBefore: walkBefore, metres: metres, walk: walk).later * 60
        }

        /// (S6b) The words of the leave clock: `TripDock.leaveWords(leaveAt, t, HH:MM of leaveAt)` ("Leave now" at most
        /// 30 s to go, "Leave in N min" with the minutes rounded up, "Leave at HH:MM" from 60 minutes).
        static func leaveWords(_ leaveAt: Int, t: Double, tz: Int) -> String {
            TripDock.leaveWords(leave: Double(leaveAt), now: t, time: Num.hhmm(Double(leaveAt), tz))
        }
    }
}
