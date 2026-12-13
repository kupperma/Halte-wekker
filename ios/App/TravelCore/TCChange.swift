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
            /// (S3b) Its own GPS against its stop: true more than 150 m past it, false at or before it; nil: no fresh fix.
            var ownGpsLeft: Bool?
            /// (S3b) How old that fix is, seconds (nil: as fresh as the snapshot).
            var ownGpsAgeS: Double?
            /// (S3b) You to its stop, metres (nil: `you.metresToStop`).
            var metresToStop: Double?
            /// (S3b) The vehicle key the ride frame names it by (nil: its key).
            var trip: String?

            init(key: String, line: String = "", kind: Kind = .bus, from: Stop? = nil, depSched: Double? = nil,
                 depTimes: [TimeIn] = [], arrSched: Double? = nil, arrTimes: [TimeIn] = [], cancelled: Bool = false,
                 callsAtLegEnd: Bool = false, ownGpsLeft: Bool? = nil, ownGpsAgeS: Double? = nil,
                 metresToStop: Double? = nil, trip: String? = nil) {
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
                self.ownGpsLeft = ownGpsLeft
                self.ownGpsAgeS = ownGpsAgeS
                self.metresToStop = metresToStop
                self.trip = trip
            }
        }

        /// (S3b) You at the change: how far from the next ride's stop, going toward it, and the ride the next leg's look
        /// has you moving with.
        struct You: Equatable, Sendable {
            var metresToStop: Double?
            var movingToward: Bool
            var movingWithKey: String?

            init(metresToStop: Double? = nil, movingToward: Bool = false, movingWithKey: String? = nil) {
                self.metresToStop = metresToStop
                self.movingToward = movingToward
                self.movingWithKey = movingWithKey
            }
        }

        /// When you are at the change: leg k's arrival there, or (`off`) when you got off.
        struct Arrive: Equatable, Sendable {
            var at: Double
            var off: Bool
            /// (S3b) The ride you're on (the feeding vehicle): how old its own GPS fix is, seconds; nil: none.
            var gpsAgeS: Double?

            init(at: Double, off: Bool = false, gpsAgeS: Double? = nil) {
                self.at = at
                self.off = off
                self.gpsAgeS = gpsAgeS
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
        /// (S3b) You at the change (nil: not known).
        var you: You?
        /// (S3b) Your walk (SPEC 4.7).
        var walk: WalkIn?
        /// (S3b) The ride (its key) leg k+1's vehicle is: you boarded it.
        var boardedNextKey: String?
        /// (S7, INV-29) The itinerary version the snapshot was made for; an older one than the itinerary's is dropped.
        var version: Int?

        init(t: Double, tz: Int = 3600, nextLeg: Int, legCount: Int, isLastLeg: Bool = false, arrive: Arrive? = nil,
             planned: Ride?, switchedTo: String? = nil, options: [Ride] = [], walkS: Double? = nil, you: You? = nil,
             walk: WalkIn? = nil, boardedNextKey: String? = nil, version: Int? = nil) {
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
            self.you = you
            self.walk = walk
            self.boardedNextKey = boardedNextKey
            self.version = version
        }
    }

    /// (S3a) `frame.change` (SPEC 3.3, 4.8): one next ride, from its own departure, against the window. Leg numbers
    /// 1-based (`fromLeg` = nextLeg, `toLeg` = nextLeg + 1). (S3b) The call and its fields (`Change.called`); an S3a
    /// frame (`Change.frame`) has `fresh` nil and none of them.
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

        /// (S3b) One of the change's choices at the change: a ride you can still make, `yours` the next ride itself,
        /// `run` only at a brisk walk ("Yours · run").
        struct Choice: Equatable, Sendable {
            var key: String
            var line: String
            var kind: Kind
            var name: String
            var from: String?
            var dep: TimeView?
            var arr: TimeView?
            var reach: String
            var yours: Bool
            var run: Bool
        }

        var tz: Int
        var fromLeg: Int
        var toLeg: Int
        /// When you are at the change, whole seconds (the window's middle).
        var anchor: Int
        var ride: Ride
        /// `ride.dep.at ∈ [anchor − back, anchor + 3 h]`.
        var inWindow: Bool
        /// S3a: `pending` or `missed`. S3b: `pending`, `tight`, `lookOut`, `maybe`, `missed`, `cancelled`, `made`.
        var call: String
        /// A missed call's reason: `outsideWindow` (S3a), S3b `onTheWay`, `left` or `gone`; nil otherwise.
        var reason: String?
        var showChange: Bool
        /// Missed (S3b also cancelled or maybe): the rides that call at the leg's end, not cancelled, in the window, ones
        /// you make (S3b: whose Reach is not left, cancelled or too late); by arrival, departure, key.
        var instead: [Row]
        /// The walk at the change, whole seconds.
        var walkS: Int?
        /// (S3b) The call stands on fresh data: the leg's arrival is live, or the feeding vehicle's own GPS is at most
        /// 90 s old (never "a vehicle is known", change-16). Nil: an S3a frame.
        var fresh: Bool? = nil
        /// (S3b) The next ride's `Reach.verdict`.
        var reach: String? = nil
        /// (S3b) Its own GPS against its stop while fresh: `left` or `notLeft`; nil: no read.
        var seen: String? = nil
        /// (S3b) You are within 150 m of its stop.
        var near: Bool? = nil
        /// (S3b) Leg k+1's vehicle is this ride, or you move with it (the call is `made`).
        var aboard: Bool? = nil
        /// (S3b) Leg k+1's vehicle is known (`boardedNextKey`): the change section ends.
        var boarded: Bool? = nil
        /// (S3b) At the change: the rides you can still make (nil on the way).
        var choices: [Choice]? = nil
        /// (S3b) Switch is offered: the section shows, rows instead, and the call is missed, cancelled or maybe.
        var canSwitch: Bool? = nil

        var missed: Bool { call == Change.missed }
        /// (S3b) Its departure is counted down (pending or tight, INV-13): every other call shows words.
        var counted: Bool { Change.counted(call) }
    }

    /// (S3a) The change's memory: the last snapshot, the frame made from it, and the last logged (ride key, call) per
    /// boundary (`toLeg`). (S3b) The hold of a fresh miss and the boundaries whose outcome was told.
    struct ChangeMemory: Equatable {
        struct Logged: Equatable {
            var key: String
            var call: String
        }

        var last: ChangeIn?
        var frame: ChangeFrame?
        var logged: [Int: Logged] = [:]
        /// (S3b) A miss on the way or at the change is held a minute as "maybe" (MissCall.hold), one hold per ride.
        var hold: Change.Hold?
        /// (S3b) The `toLeg`s whose outcome was made (once each, SPEC 4.8).
        var outcomes: Set<Int> = []
    }

    /// (S3a) The next ride and its window (SPEC 4.8; ride-5, change-1, change-2, change-3, change-12, logs-12); (S3b) the
    /// call (change-5..8, change-15..17, change-20, change-22). Pure: no clock, no I/O. As Android's `Change`.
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
        // (S3b) the call's other words and the reasons of a miss (SPEC 4.8)
        static let tight: String = "tight"
        static let lookOut: String = "lookOut"
        static let maybe: String = "maybe"
        static let cancelled: String = "cancelled"
        static let made: String = "made"
        static let onTheWay: String = "onTheWay"
        static let left: String = "left"
        static let gone: String = "gone"
        /// (S3b) An outcome: leg k+1 started on another ride by your own choice (a Switch, Faster or a pick by hand).
        static let tookAnother: String = "tookAnother"
        /// s: (S3b) a ride's own GPS fix is read while at most this old (`MissCall.gpsFresh`), and from 60 s ahead.
        static let gpsFresh: Double = 90
        /// s: (S3b) look out this long after its time (`MissCall.unsure`).
        static let unsure: Int = 180
        /// m: (S3b) near its stop (`MissCall`'s at-change read).
        static let nearStop: Double = 150
        /// s: (S3b) a miss is held this long as "maybe" (`MissCall.hold`).
        static let hold: Int = 60
        /// min: (S3b) short by more than this on the way is a miss (`MissCall.onTheWay`).
        static let margin: Double = 1
        /// s: (S3b) another ride that leaves at most this long after the planned one still made the change
        /// (`ChangeOdds.made`).
        static let madeWithin: Int = 60

        /// (S3b) The departure is counted down: pending or tight.
        static func counted(_ call: String) -> Bool { call == pending || call == tight }

        /// (S3b) Rides instead are offered: missed, cancelled or maybe.
        static func offers(_ call: String) -> Bool { call == missed || call == cancelled || call == maybe }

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
            order(aArr: a.arr?.at, aDep: a.dep.at, aKey: a.key, bArr: b.arr?.at, bDep: b.dep.at, bKey: b.key)
        }

        /// (S3b) Choices in the same order (a ride with no departure as at 0).
        static func before(_ a: ChangeFrame.Choice, _ b: ChangeFrame.Choice) -> Bool {
            order(aArr: a.arr?.at, aDep: a.dep?.at ?? 0, aKey: a.key, bArr: b.arr?.at, bDep: b.dep?.at ?? 0, bKey: b.key)
        }

        private static func order(aArr: Int?, aDep: Int, aKey: String, bArr: Int?, bDep: Int, bKey: String) -> Bool {
            switch (aArr, bArr) {
            case (nil, .some):
                return false
            case (.some, nil):
                return true
            case (.some(let x), .some(let y)) where x != y:
                return x < y
            default:
                break
            }
            if aDep != bDep { return aDep < bDep }
            return Num.bytesLess(aKey, bKey)
        }

        /// The rides offered instead of a missed one: they call at the leg's end, run, are in the window and you make
        /// them (they leave at `reachBy` or later).
        static func instead(_ t: Double, _ c: ChangeIn, rideKey: String, anchor: Int) -> [ChangeFrame.Row] {
            let by: Int = reachBy(t, c)
            let offered: [ChangeIn.Ride] = c.options.filter { $0.key != rideKey && $0.callsAtLegEnd && !$0.cancelled }
            var rows: [ChangeFrame.Row] = []
            for r in offered {
                guard let w = row(t, r), inWindow(w.dep, anchor: anchor), w.dep.at >= by else { continue }
                rows.append(w)
            }
            return rows.sorted(by: before)
        }

        /// The ride the change is about: an explicit Switch's option, else the planned ride.
        static func rideOf(_ c: ChangeIn) -> ChangeIn.Ride? {
            if let k = c.switchedTo, let o = c.options.first(where: { $0.key == k }) { return o }
            return c.planned
        }

        /// `frame.change` (S3a) for `c` at t, given the step's (repaired) ride frame's 1-based `legNo` (nil: no ride
        /// frame) and whether that ride does not call at its stop without an off-plan pick. Nil: no change section.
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
            let walk: Int? = c.walkS.map { Num.whole($0) }
            return ChangeFrame(tz: c.tz, fromLeg: nl, toLeg: nl + 1, anchor: a, ride: next, inWindow: win,
                               call: miss ? missed : pending, reason: miss ? outside : nil,
                               showChange: !(legNo == nl && notCalling),
                               instead: miss ? instead(t, c, rideKey: ride.key, anchor: a) : [], walkS: walk)
        }

        // MARK: S3b: the call (SPEC 4.8)

        /// (S3b) The ride frame as the change reads it: its 1-based leg, whether it does not call at its stop (no
        /// off-plan pick), whether its arrival is live, and its vehicle's key and `how` (`none`: not known).
        struct RideSide: Equatable, Sendable {
            var legNo: Int
            var notCalling: Bool
            var arrivalLive: Bool
            var vehicleKey: String?
            var how: String
            /// (S5, the outcome's fallback) The ride frame's board call index in the vehicle's own calls.
            var boardIndex: Int?

            init(legNo: Int, notCalling: Bool = false, arrivalLive: Bool = false, vehicleKey: String? = nil,
                 how: String = "none", boardIndex: Int? = nil) {
                self.legNo = legNo
                self.notCalling = notCalling
                self.arrivalLive = arrivalLive
                self.vehicleKey = vehicleKey
                self.how = how
                self.boardIndex = boardIndex
            }

            init(_ r: RideFrame) {
                self.init(legNo: r.legNo, notCalling: Project.notCalling(r), arrivalLive: r.arrival?.source == .live,
                          vehicleKey: r.vehicle.key, how: r.vehicle.how, boardIndex: r.boardIndex)
            }
        }

        /// (S3b) The hold of a fresh miss: which ride, since when (whole seconds), and whether it was told.
        struct Hold: Equatable, Sendable {
            var key: String
            var since: Int?
            var told: Bool
        }

        /// (S3b) A fix age that is read: at most `gpsFresh` old, at most 60 s ahead.
        static func freshAge(_ a: Double?) -> Bool {
            guard let a = a, a.isFinite else { return false }
            return a >= -60 && a <= gpsFresh
        }

        /// (S3b) The ride's own GPS while fresh (an age not given counts as fresh).
        static func seen(_ r: ChangeIn.Ride) -> Reach.Seen? {
            guard let l = r.ownGpsLeft else { return nil }
            if r.ownGpsAgeS != nil && !freshAge(r.ownGpsAgeS) { return nil }
            return l ? .left : .notLeft
        }

        /// (S3b) You to the ride's stop: its own metres, else `you.metresToStop`.
        static func metres(_ r: ChangeIn.Ride, _ c: ChangeIn) -> Double? {
            r.metresToStop ?? c.you?.metresToStop
        }

        /// (S3b) The ride's `Reach.verdict` at t (its departure view unless given).
        static func reach(_ t: Double, _ r: ChangeIn.Ride, _ c: ChangeIn, dep: TimeView? = nil) -> Reach.Verdict {
            Reach.verdict(t: t, dep: dep ?? view(t, r, .dep), cancelled: r.cancelled, metres: metres(r, c),
                          movingToward: c.you?.movingToward ?? false, walk: c.walk, seen: seen(r))
        }

        /// (S3b, change-16) Fresh: the leg's arrival is live, or the feeding vehicle's own GPS is read.
        static func fresh(_ c: ChangeIn, arrivalLive: Bool) -> Bool {
            arrivalLive || freshAge(c.arrive?.gpsAgeS)
        }

        /// (S3b) Leg k+1's vehicle is the ride, or you move with it.
        static func aboard(_ c: ChangeIn, _ key: String) -> Bool {
            c.boardedNextKey == key || c.you?.movingWithKey == key
        }

        /// (S3b) One call before the hold: its word, a miss's reason, and whether the window's miss was waived (rule 3).
        struct Raw: Equatable {
            var call: String
            var reason: String?
            var exempt: Bool
        }

        /// (S3b, SPEC 4.8) The call, the first that applies: 1 cancelled (change-6, INV-15); 2 made when leg k+1's
        /// vehicle is the ride or you move with it (change-8, logs-7, INV-17); 3 the S3a window's miss, except at the
        /// change for a departure before the window while its own GPS says not left, or with no live time while you are
        /// near its stop; 4 on the way `MissCall.onTheWay` (short by more than a minute on fresh data: missed; short:
        /// tight); 5 at the change: its own GPS, its time, then `Reach` (no live time: look out until 180 s after it
        /// whatever your distance, change-7; then maybe while it may be late, you are near, or (where you are unknown)
        /// until 300 s after it; else missed).
        static func rawCall(_ t: Double, _ c: ChangeIn, _ f: ChangeFrame, _ r: ChangeIn.Ride, arrivalLive: Bool) -> Raw {
            let dep: TimeView? = f.ride.dep
            let off: Bool = c.arrive?.off ?? false
            let seen: Reach.Seen? = seen(r)
            let m: Double? = metres(r, c)
            let near: Bool = m.map { $0 <= nearStop } ?? false
            let live: Bool = dep?.source == .live
            if r.cancelled { return Raw(call: cancelled, reason: nil, exempt: false) }
            if aboard(c, r.key) { return Raw(call: made, reason: nil, exempt: false) }
            var exempt = false
            if f.call == missed {
                let before: Bool = (dep?.at ?? f.anchor) < f.anchor
                if off && before && (seen == .notLeft || (!live && near)) {
                    exempt = true
                } else {
                    return Raw(call: missed, reason: outside, exempt: false)
                }
            }
            guard let d = dep else { return Raw(call: pending, reason: nil, exempt: exempt) }
            if !off {
                let arrive: Double = c.arrive?.at ?? t
                let need: Double = max(Double(leastNeed), c.walkS ?? 0) / 60
                let short: Double = need - (Double(d.at) - max(arrive, t)) / 60
                if short <= 0 { return Raw(call: pending, reason: nil, exempt: exempt) }
                if short > margin && fresh(c, arrivalLive: arrivalLive) && seen != .notLeft {
                    return Raw(call: missed, reason: onTheWay, exempt: exempt)
                }
                return Raw(call: tight, reason: nil, exempt: exempt)
            }
            let past: Int = Num.whole(t) - d.at
            if seen == .notLeft { return Raw(call: pending, reason: nil, exempt: exempt) }
            if seen == .left && past > -Int(Reach.passGrace) { return Raw(call: missed, reason: gone, exempt: exempt) }
            let v: Reach.Verdict = reach(t, r, c, dep: d)
            if past < 0 { return Raw(call: v == .toCome ? pending : tight, reason: nil, exempt: exempt) }
            if live && past <= Int(Reach.passGrace) { return Raw(call: pending, reason: nil, exempt: exempt) }
            if live {
                if past <= unsure { return Raw(call: near ? lookOut : maybe, reason: nil, exempt: exempt) }
                return Raw(call: missed, reason: left, exempt: exempt)
            }
            if past <= unsure { return Raw(call: lookOut, reason: nil, exempt: exempt) }
            if v == .mayBeLate || near || (m == nil && past <= Int(Reach.grace)) {
                return Raw(call: maybe, reason: nil, exempt: exempt)
            }
            return Raw(call: missed, reason: left, exempt: exempt)
        }

        /// (S3b) The rows instead: the S3a rows whose own Reach is not left, cancelled or too late (change-15, change-20).
        static func insteadS3b(_ t: Double, _ c: ChangeIn, _ f: ChangeFrame, _ r: ChangeIn.Ride) -> [ChangeFrame.Row] {
            instead(t, c, rideKey: r.key, anchor: f.anchor).filter { w in
                guard let o = c.options.first(where: { $0.key == w.key }) else { return false }
                let v: Reach.Verdict = reach(t, o, c, dep: w.dep)
                return v != .left && v != .cancelled && v != .tooLate
            }
        }

        private static func choosable(_ v: Reach.Verdict) -> Bool {
            v == .toCome || v == .mayBeLate || v == .canRun
        }

        private static func choice(_ t: Double, _ r: ChangeIn.Ride, reach v: Reach.Verdict, yours: Bool) -> ChangeFrame.Choice {
            ChangeFrame.Choice(key: r.key, line: r.line, kind: r.kind, name: name(r.kind, r.line), from: from(r),
                               dep: view(t, r, .dep), arr: view(t, r, .arr), reach: v.rawValue, yours: yours,
                               run: v == .canRun)
        }

        /// (S3b, change-5, logs-9, INV-18) The choices at the change: the ride itself while you can make it (in its own
        /// window, waived by rule 3, or with no departure), and every option to the leg's end, not cancelled, in the
        /// window, that you can make; by arrival, departure, key.
        static func choices(_ t: Double, _ c: ChangeIn, _ f: ChangeFrame, _ r: ChangeIn.Ride, exempt: Bool) -> [ChangeFrame.Choice] {
            var out: [ChangeFrame.Choice] = []
            let dep: TimeView? = view(t, r, .dep)
            let mine: Reach.Verdict = reach(t, r, c, dep: dep)
            if choosable(mine) && (rideInWindow(dep, anchor: f.anchor) || exempt || dep == nil) {
                out.append(choice(t, r, reach: mine, yours: true))
            }
            for o in c.options where o.key != r.key && o.callsAtLegEnd && !o.cancelled {
                let d: TimeView? = view(t, o, .dep)
                let v: Reach.Verdict = reach(t, o, c, dep: d)
                if choosable(v) && inWindow(d, anchor: f.anchor) { out.append(choice(t, o, reach: v, yours: false)) }
            }
            return out.sorted(by: before)
        }

        /// (S3b) The hold (MissCall.step): a miss on the way, by the clock or by its own GPS is "maybe" for `hold` s
        /// first, once per ride (told, it stays missed while it is missed); any other call starts the ride's hold again.
        static func held(_ raw: Raw, key: String, t: Double, hold h0: Hold?) -> (Raw, Hold) {
            var raw = raw
            let h: Hold = h0?.key == key ? h0! : Hold(key: key, since: nil, told: false)
            let now: Int = Num.whole(t)
            guard raw.call == missed, let why = raw.reason, why == onTheWay || why == left || why == gone else {
                return (raw, Hold(key: key, since: nil, told: false))
            }
            let since: Int = h.since ?? now
            if h.told || now - since >= hold { return (raw, Hold(key: key, since: since, told: true)) }
            raw.call = maybe
            raw.reason = nil
            return (raw, Hold(key: key, since: since, told: false))
        }

        /// (S3b) `frame.change` with the call (SPEC 4.8) for `c` at t, given the ride frame (`side`; nil: none). With
        /// `holding` (the engine), a fresh miss is held a minute as "maybe" (`hold` in, the new hold out); without it
        /// (the unit vectors) the call is the raw one. Nil: no change section (the hold stays).
        static func called(_ t: Double, _ c: ChangeIn?, side: RideSide?, hold: Hold? = nil,
                           holding: Bool = false) -> (frame: ChangeFrame?, hold: Hold?) {
            guard var f = frame(t, c, legNo: side?.legNo, notCalling: side?.notCalling ?? false), let c = c,
                  let r = rideOf(c) else { return (nil, hold) }
            let live: Bool = side?.arrivalLive ?? false
            var raw: Raw = rawCall(t, c, f, r, arrivalLive: live)
            var h: Hold? = hold
            if holding {
                let x = held(raw, key: r.key, t: t, hold: hold)
                raw = x.0
                h = x.1
            }
            let off: Bool = c.arrive?.off ?? false
            let m: Double? = metres(r, c)
            let boarded: Bool = c.boardedNextKey != nil
            let show: Bool = f.showChange && !boarded
            f.call = raw.call
            f.reason = raw.reason
            f.showChange = show
            f.instead = offers(raw.call) ? insteadS3b(t, c, f, r) : []
            f.fresh = fresh(c, arrivalLive: live)
            f.reach = reach(t, r, c, dep: f.ride.dep).rawValue
            f.seen = seen(r)?.rawValue
            f.near = m.map { $0 <= nearStop } ?? false
            f.aboard = aboard(c, r.key)
            f.boarded = boarded
            if off && show && raw.call != made {
                f.choices = choices(t, c, f, r, exempt: raw.exempt)
            } else if off {
                f.choices = []
            } else {
                f.choices = nil
            }
            f.canSwitch = show && !f.instead.isEmpty && offers(raw.call)
            return (f, h)
        }

        // MARK: S3b: the outcome (change-22, logs-11)

        /// (S3b) Leg `toLeg` is under way: the ride frame is on it (or past it) with a known vehicle, or leg k+1's
        /// vehicle is known.
        static func legStarted(_ side: RideSide?, toLeg: Int, _ c: ChangeIn) -> Bool {
            guard let s = side, s.legNo >= toLeg else { return false }
            return s.how != "none" || c.boardedNextKey != nil
        }

        /// (S3b) How the change went: a Switch or Faster (`switched`): took another; the planned ride: made; another
        /// picked by hand: took another; another one: made when it left at most `madeWithin` after the planned one
        /// (`ChangeOdds.made`), else missed. Nil: no telling (not known which ride, or a departure unknown). Only made and
        /// missed count in your change odds. Shared by the engine and `TripManager.noteBoarding`.
        static func outcome(plannedKey: String, boardedKey: String?, switched: Bool, byHand: Bool, boardedDep: Int?,
                            plannedDep: Int?) -> String? {
            if switched { return tookAnother }
            guard let b = boardedKey else { return nil }
            if b == plannedKey { return made }
            if byHand { return tookAnother }
            guard let bd = boardedDep, let pd = plannedDep else { return nil }
            return bd - pd <= madeWithin ? made : missed
        }

        private static func vehicle(_ r: ChangeIn.Ride) -> String {
            if let k = r.trip, !k.isEmpty { return k }
            return r.key
        }

        /// (S5, carried over from S3b, change-22) The boarded vehicle's own board call, standing in when it is neither
        /// the planned ride nor an option: the ride's own calls (owned by the frame's vehicle key) at the frame's board
        /// index. Its key is `TC.Keys.rideKey(vehicle, sched (else arr), the call's key)`; its departure the call's live
        /// time when the calls are live (and it has one), else its scheduled time (else its time). Nil: no such call.
        static func boardCall(_ side: RideSide, last: RideIn?) -> (key: String, dep: Double)? {
            guard let vk = side.vehicleKey, let bi = side.boardIndex, let calls = last?.calls, calls.owner == vk,
                  bi >= 0, bi < calls.list.count else { return nil }
            let c: RideIn.Call = calls.list[bi]
            guard let sched = c.sched ?? c.arr else { return nil }
            let dep: Double = calls.live && c.arr != nil ? c.arr! : sched
            return (TC.Keys.rideKey(trip: vk, dep: sched, from: c.key), dep)
        }

        /// (S3b) The outcome once leg k+1 is under way: the boarded ride (`boardedNextKey`, else the planned ride or an
        /// option whose vehicle key is the ride frame's; (S5) else the vehicle's own board call, `board`) and the
        /// outcome (nil: none).
        static func outcome(_ t: Double, _ c: ChangeIn, _ side: RideSide,
                            board: (key: String, dep: Double)? = nil) -> (outcome: String?, boardedKey: String?) {
            guard let planned = c.planned else { return (nil, nil) }
            let rides: [ChangeIn.Ride] = [planned] + c.options
            var found: String? = c.boardedNextKey
            if found == nil, let vk = side.vehicleKey { found = rides.first(where: { vehicle($0) == vk })?.key }
            let bk: String? = found ?? board?.key
            if c.switchedTo != nil { return (tookAnother, bk) }
            guard let b = bk else { return (nil, nil) }
            if found == nil, let bc = board {
                // (S5) the vehicle's own board call: made when it left at most `madeWithin` after the planned ride
                if b == planned.key { return (made, b) }
                if side.how == "hand" { return (tookAnother, b) }
                guard let pd = view(t, planned, .dep)?.at else { return (nil, b) }
                return (bc.dep - Double(pd) <= Double(madeWithin) ? made : missed, b)
            }
            let boarded: ChangeIn.Ride? = rides.first(where: { $0.key == b })
            let o: String? = outcome(plannedKey: planned.key, boardedKey: b, switched: false, byHand: side.how == "hand",
                                     boardedDep: boarded.flatMap { view(t, $0, .dep)?.at },
                                     plannedDep: view(t, planned, .dep)?.at)
            return (o, b)
        }

        /// (S3b) "ride change · outcome made · 1→2 bus 9".
        static func outcomeLine(_ o: String, _ c: ChangeIn) -> String {
            let n: String = c.planned.map { name($0.kind, $0.line) } ?? ""
            return "ride change · outcome " + o + " · " + String(c.nextLeg) + "→" + String(c.nextLeg + 1) + " " + n
        }

        // MARK: logs and words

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

        /// What a missed ride's section says (never a countdown), by why it is missed: on the way "You’ll miss the X" (you
        /// get there too late for it); outside the window after the anchor "No X soon" (the data is of another day: no
        /// such ride soon); every other miss "Missed the X" (it left before you got there, or it left or is gone at the
        /// change); with the first ride instead. (S3b review: the ride exists and you missed it, so only the window's miss
        /// after the anchor says "No X soon".)
        static func missedWords(_ c: ChangeFrame) -> String {
            let before: Bool = c.ride.dep.map { $0.at < c.anchor } ?? false
            let n: String = c.ride.name
            var w: String
            if c.reason == onTheWay {
                w = "You’ll miss the " + n
            } else if c.reason == outside && !before {
                w = "No " + n + " soon"
            } else {
                w = "Missed the " + n
            }
            if let i = c.instead.first {
                w += " · take " + i.name + " at " + Num.hhmm(Double(i.dep.at), c.tz)
            }
            return w
        }

        /// (S3b) What the section says for a call that is not counted down: missed as S3a; look out, maybe, cancelled,
        /// made; maybe and cancelled add the first ride instead. Nil for pending and tight.
        static func words(_ c: ChangeFrame) -> String? {
            let n: String = c.ride.name
            var w: String
            switch c.call {
            case pending, tight: return nil
            case missed: return missedWords(c)
            case lookOut: w = "The " + n + " should be leaving now · look out for it"
            case maybe: w = "May have missed the " + n
            case cancelled: w = "The " + n + " is cancelled"
            case made: w = "On the " + n
            default: return nil
            }
            if offers(c.call), let i = c.instead.first {
                w += " · take " + i.name + " at " + Num.hhmm(Double(i.dep.at), c.tz)
            }
            return w
        }
    }
}
