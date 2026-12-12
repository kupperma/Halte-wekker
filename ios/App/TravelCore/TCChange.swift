import Foundation

extension TC {
    /// (S3a, SPEC 4.8) The host's change snapshot: the next ride at the change from leg k to k+1, the rides offered for
    /// it and an explicit Switch. Absolute epoch seconds. Sent by `TripManager` on each beat of a ride with a change
    /// ahead (SPEC 3.4), and once with `isLastLeg` on the last leg. Vectors: docs/travel/tc-change-vectors.json.
    struct ChangeIn: Equatable, Sendable {
        /// A stop of the change: where a ride leaves from.
        struct Stop: Equatable, Sendable {
            var name: String
            var short: String?
            var key: String

            init(name: String, short: String? = nil, key: String) {
                self.name = name
                self.short = short
                self.key = key
            }
        }

        /// A ride of the change (`planned` or an option): its RideKey, its own departure and arrival times at the change.
        struct Ride: Equatable, Sendable {
            /// The RideKey: `trip|scheduled dep|from key`.
            var key: String
            var line: String
            var kind: Kind
            var from: Stop?
            var depSched: Double?
            var depTimes: [TimeIn]
            var arrSched: Double?
            var arrTimes: [TimeIn]
            var cancelled: Bool
            /// It calls at the end of leg k+1.
            var callsAtLegEnd: Bool

            init(key: String, line: String = "", kind: Kind = .bus, from: Stop? = nil, depSched: Double? = nil,
                 depTimes: [TimeIn] = [], arrSched: Double? = nil, arrTimes: [TimeIn] = [], cancelled: Bool = false,
                 callsAtLegEnd: Bool = false) {
                self.key = key
                self.line = line
                self.kind = kind
                self.from = from
                self.depSched = depSched
                self.depTimes = depTimes
                self.arrSched = arrSched
                self.arrTimes = arrTimes
                self.cancelled = cancelled
                self.callsAtLegEnd = callsAtLegEnd
            }
        }

        /// When you are at the change: leg k's arrival there, or (`off`) when you got off.
        struct Arrive: Equatable, Sendable {
            var at: Double
            var off: Bool

            init(at: Double, off: Bool = false) {
                self.at = at
                self.off = off
            }
        }

        /// The snapshot's time (the event's `t`).
        var t: Double
        var tz: Int
        /// The 0-based index of the next ride's leg (as `RideIn.legNo`).
        var nextLeg: Int
        var legCount: Int
        /// No change ahead (nothing else is read).
        var isLastLeg: Bool
        var arrive: Arrive?
        /// The next leg's planned ride; nil only with `isLastLeg`.
        var planned: Ride?
        /// The RideKey of an explicit Switch or Faster.
        var switchedTo: String?
        /// The rides the planner offered for leg k+1.
        var options: [Ride]
        /// The walk at the change, seconds.
        var walkS: Double?

        init(t: Double, tz: Int = 3600, nextLeg: Int, legCount: Int, isLastLeg: Bool = false, arrive: Arrive? = nil,
             planned: Ride?, switchedTo: String? = nil, options: [Ride] = [], walkS: Double? = nil) {
            self.t = t
            self.tz = tz
            self.nextLeg = nextLeg
            self.legCount = legCount
            self.isLastLeg = isLastLeg
            self.arrive = arrive
            self.planned = planned
            self.switchedTo = switchedTo
            self.options = options
            self.walkS = walkS
        }
    }

    /// (S3a) `frame.change` (SPEC 3.3, 4.8): one next ride, from its own departure, against the window. Leg numbers
    /// 1-based (`fromLeg` = nextLeg, `toLeg` = nextLeg + 1).
    struct ChangeFrame: Equatable, Sendable {
        /// The next ride as every surface shows it.
        struct Ride: Equatable, Sendable {
            var key: String
            var line: String
            var kind: Kind
            /// "bus 9", "Intercity" (`Change.name`).
            var name: String
            /// Its stop's short name (else its name); nil: not known.
            var from: String?
            /// Its departure (live while fresh), made again on every change, ride and clock event.
            var dep: TimeView?
            var arr: TimeView?
            /// An explicit Switch (not the planned ride).
            var switched: Bool
        }

        /// A ride offered instead of a missed one.
        struct Row: Equatable, Sendable {
            var key: String
            var line: String
            var kind: Kind
            var name: String
            var from: String?
            var dep: TimeView
            var arr: TimeView?
        }

        var tz: Int
        var fromLeg: Int
        var toLeg: Int
        /// When you are at the change, whole seconds (the window's middle).
        var anchor: Int
        var ride: Ride
        /// `ride.dep.at ∈ [anchor − 60, anchor + 3 h]`.
        var inWindow: Bool
        /// `pending` or `missed` (S3a; S3b adds the rest).
        var call: String
        /// `outsideWindow` with a missed call; nil otherwise.
        var reason: String?
        var showChange: Bool
        /// Missed only: the rides that call at the leg's end, not cancelled, in the window; by arrival, departure, key.
        var instead: [Row]
        /// The walk at the change, whole seconds.
        var walkS: Int?

        var missed: Bool { call == Change.missed }
    }

    /// (S3a) The change's memory: the last snapshot, the frame made from it, and the last logged (ride key, call) per
    /// boundary (`toLeg`).
    struct ChangeMemory: Equatable {
        struct Logged: Equatable {
            var key: String
            var call: String
        }

        var last: ChangeIn?
        var frame: ChangeFrame?
        var logged: [Int: Logged] = [:]
    }

    /// (S3a) The next ride and its window (SPEC 4.8; ride-5, change-1, change-2, change-3, change-12, logs-12). Pure: no
    /// clock, no I/O. As Android's `Change`.
    enum Change {
        /// s: a ride whose departure is live (fresh) may leave this long before the anchor and still be the next one.
        static let windowBack: Int = 60
        /// s: a departure that is not live (a lent last-live time, a timetable or the plan) gets the look-out grace of
        /// `MissCall.unsure` (180 s): such a bus is often still there, so the window never calls it missed sooner (S3a fix).
        static let windowBackUnsure: Int = 180
        /// s: and at most this long after it (3 h).
        static let windowAhead: Int = 10_800
        /// s: a ride offered instead leaves at least this long after you are there (the walk, if longer).
        static let leastNeed: Int = 60
        static let pending: String = "pending"
        static let missed: String = "missed"
        static let outside: String = "outsideWindow"

        /// The words of a ride's line: train IC Intercity, SPR Sprinter; bus N; tram N.
        static func name(_ kind: Kind, _ line: String) -> String {
            switch kind {
            case .train:
                switch line {
                case "IC": return "Intercity"
                case "SPR": return "Sprinter"
                case "": return "train"
                default: return line
                }
            case .bus, .replacementBus:
                return line.isEmpty ? "bus" : "bus " + line
            case .tram, .metro, .ferry:
                return line.isEmpty ? kind.rawValue : kind.rawValue + " " + line
            }
        }

        private static func plan(_ owner: String, at: Double, kind: TimeIn.Kind, stopKey: String?) -> TimeIn {
            TimeIn(owner: owner, stopKey: stopKey, at: at, scheduled: at, kind: kind, source: .plan, asOf: nil,
                   origin: .planned)
        }

        /// The ride's departure (or arrival) view at t: its own times of that kind plus the plan time (TCTime.view).
        static func view(_ t: Double, _ r: ChangeIn.Ride, _ kind: TimeIn.Kind) -> TimeView? {
            let all: [TimeIn] = kind == .dep ? r.depTimes : r.arrTimes
            let own: [TimeIn] = all.filter { $0.kind == kind }
            let sched: Double? = kind == .dep ? r.depSched : r.arrSched
            var inputs: [TimeIn] = own
            if let s = sched { inputs.append(plan(r.key, at: s, kind: kind, stopKey: r.from?.key)) }
            return Time.view(inputs, t: t, isTrain: r.kind == .train)
        }

        /// round(t) without arrive; round(arrive.at) once off; round(max(t, arrive.at)) otherwise.
        static func anchor(_ t: Double, _ a: ChangeIn.Arrive?) -> Int {
            guard let a = a else { return Num.whole(t) }
            if a.off { return Num.whole(a.at) }
            return Num.whole(max(t, a.at))
        }

        /// An offered ride's window (INV-14): `[anchor − 60, anchor + 3 h]`.
        static func inWindow(_ v: TimeView?, anchor: Int) -> Bool {
            guard let v = v else { return false }
            return v.at >= anchor - windowBack && v.at <= anchor + windowAhead
        }

        /// How long before the anchor the next ride may leave: 60 s when its departure is live, else 180 s.
        static func back(_ v: TimeView) -> Int {
            v.source == .live ? windowBack : windowBackUnsure
        }

        /// The next ride's own window (`frame.change.inWindow`): `[anchor − back(dep), anchor + 3 h]`.
        static func rideInWindow(_ v: TimeView?, anchor: Int) -> Bool {
            guard let v = v else { return false }
            return v.at >= anchor - back(v) && v.at <= anchor + windowAhead
        }

        /// When an offered ride must leave at the earliest to be one you make: you are there at `max(t, arrive.at)` (now,
        /// once you got off) and need the walk at the change, at least `leastNeed`.
        static func reachBy(_ t: Double, _ c: ChangeIn) -> Int {
            let there: Int = Num.whole(max(t, c.arrive?.at ?? t))
            let need: Int = max(leastNeed, Num.whole(max(0, c.walkS ?? 0)))
            return there + need
        }

        private static func from(_ r: ChangeIn.Ride) -> String? {
            guard let f = r.from else { return nil }
            return f.short ?? f.name
        }

        static func row(_ t: Double, _ r: ChangeIn.Ride) -> ChangeFrame.Row? {
            guard let dep = view(t, r, .dep) else { return nil }
            return ChangeFrame.Row(key: r.key, line: r.line, kind: r.kind, name: name(r.kind, r.line), from: from(r),
                                   dep: dep, arr: view(t, r, .arr))
        }

        /// By arrival (unknown last), then departure, then key bytes.
        static func before(_ a: ChangeFrame.Row, _ b: ChangeFrame.Row) -> Bool {
            switch (a.arr, b.arr) {
            case (nil, .some):
                return false
            case (.some, nil):
                return true
            case (.some(let x), .some(let y)) where x.at != y.at:
                return x.at < y.at
            default:
                break
            }
            if a.dep.at != b.dep.at { return a.dep.at < b.dep.at }
            return Num.bytesLess(a.key, b.key)
        }

        /// The rides offered instead of a missed one: they call at the leg's end, run, are in the window and you make
        /// them (they leave at `reachBy` or later).
        static func instead(_ t: Double, _ c: ChangeIn, rideKey: String, anchor: Int) -> [ChangeFrame.Row] {
            let by: Int = reachBy(t, c)
            let offered: [ChangeIn.Ride] = c.options.filter { $0.key != rideKey && $0.callsAtLegEnd && !$0.cancelled }
            let rows: [ChangeFrame.Row] = offered.compactMap { row(t, $0) }
            return rows.filter { inWindow($0.dep, anchor: anchor) && $0.dep.at >= by }.sorted(by: before)
        }

        /// `frame.change` for `c` at t, given the step's (repaired) ride frame's 1-based `legNo` (nil: no ride frame)
        /// and whether that ride does not call at its stop without an off-plan pick. Nil: no change section.
        static func frame(_ t: Double, _ c: ChangeIn?, legNo: Int?, notCalling: Bool) -> ChangeFrame? {
            guard let c = c, !c.isLastLeg, let legNo = legNo, let planned = c.planned else { return nil }
            let nl: Int = c.nextLeg
            if legNo > nl + 1 { return nil }
            let chosen: ChangeIn.Ride? = c.switchedTo.flatMap { k in c.options.first(where: { $0.key == k }) }
            let ride: ChangeIn.Ride = chosen ?? planned
            let a: Int = anchor(t, c.arrive)
            let dep: TimeView? = view(t, ride, .dep)
            let arr: TimeView? = view(t, ride, .arr)
            let win: Bool = rideInWindow(dep, anchor: a)
            let miss: Bool = dep != nil && !win
            let next = ChangeFrame.Ride(key: ride.key, line: ride.line, kind: ride.kind, name: name(ride.kind, ride.line),
                                        from: from(ride), dep: dep, arr: arr, switched: chosen != nil)
            let rows: [ChangeFrame.Row] = miss ? instead(t, c, rideKey: ride.key, anchor: a) : []
            let walk: Int? = c.walkS.map { Num.whole($0) }
            return ChangeFrame(tz: c.tz, fromLeg: nl, toLeg: nl + 1, anchor: a, ride: next, inWindow: win,
                               call: miss ? missed : pending, reason: miss ? outside : nil,
                               showChange: !(legNo == nl && notCalling), instead: rows, walkS: walk)
        }

        /// "ride change · 1→2 bus 9 HH:MM · pending" when the boundary's (ride key, call) changes (SPEC 7.3); when only
        /// the call changed, "… · pending → missed".
        static func log(_ m: inout ChangeMemory, _ c: ChangeFrame?) -> [String] {
            guard let c = c else { return [] }
            let r: ChangeFrame.Ride = c.ride
            let at: String = r.dep.map { " " + Num.hhmm(Double($0.at), c.tz) } ?? ""
            let head: String = "ride change · " + String(c.fromLeg) + "→" + String(c.toLeg) + " " + r.name + at + " · "
            let tail: String = c.reason == outside ? " · outside the window" : ""
            let was: ChangeMemory.Logged? = m.logged[c.toLeg]
            let now = ChangeMemory.Logged(key: r.key, call: c.call)
            if was == now { return [] }
            m.logged[c.toLeg] = now
            if let w = was, w.key == r.key { return [head + w.call + " → " + c.call + tail] }
            return [head + c.call + tail]
        }

        /// What a missed ride's section says (never a countdown).
        static func missedWords(_ c: ChangeFrame) -> String {
            // (missed before the window, else after it: another day's)
            let before: Bool = c.ride.dep.map { $0.at < c.anchor } ?? false
            var w: String = before ? "Missed the " + c.ride.name : "No " + c.ride.name + " soon"
            if let i = c.instead.first {
                w += " · take " + i.name + " at " + Num.hhmm(Double(i.dep.at), c.tz)
            }
            return w
        }
    }
}
