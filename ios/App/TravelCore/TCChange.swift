import Foundation

extension TC {
    /// (S3a, SPEC 4.8) What the host knows about one change, boundary leg k to leg k+1: the next leg's planned ride, the
    /// rides the planner offered for it, an explicit Switch, and the legs after it (for `frame.trip`). Absolute epoch
    /// seconds, metres. Sent after each change-guide refresh and on each beat at or before a change (SPEC 3.5); on the
    /// last leg with `isLastLeg` (the trip end's walk after).
    struct ChangeIn: Equatable, Sendable {
        /// One ride for leg k+1: the planned one or an option, with its own departure and arrival times.
        struct Ride: Equatable, Sendable {
            /// The RideKey (`tripId`, the planner's ride key).
            var key: String
            var line: String
            var kind: Kind
            var from: StopRef
            var depSched: Double?
            var depTimes: [TimeIn]
            var arrSched: Double?
            var arrTimes: [TimeIn]
            var cancelled: Bool
            /// (S3b) The ride's own GPS says it has left, and how old that is.
            var ownGpsLeft: Bool?
            var ownGpsAgeS: Double?
            /// (options) It calls at the end of leg k+1; nil: not said (the planned ride).
            var callsAtLegEnd: Bool?

            init(key: String, line: String, kind: Kind, from: StopRef, depSched: Double? = nil, depTimes: [TimeIn] = [],
                 arrSched: Double? = nil, arrTimes: [TimeIn] = [], cancelled: Bool = false, ownGpsLeft: Bool? = nil,
                 ownGpsAgeS: Double? = nil, callsAtLegEnd: Bool? = nil) {
                self.key = key
                self.line = line
                self.kind = kind
                self.from = from
                self.depSched = depSched
                self.depTimes = depTimes
                self.arrSched = arrSched
                self.arrTimes = arrTimes
                self.cancelled = cancelled
                self.ownGpsLeft = ownGpsLeft
                self.ownGpsAgeS = ownGpsAgeS
                self.callsAtLegEnd = callsAtLegEnd
            }
        }

        /// When you are at the change: leg k's arrival there (`frame.ride.arrival`), or when you got off.
        struct Arrive: Equatable, Sendable {
            var at: Double
            var live: Bool
            var ageS: Double?

            init(at: Double, live: Bool = false, ageS: Double? = nil) {
                self.at = at
                self.live = live
                self.ageS = ageS
            }
        }

        /// (S3b) Where you are against the next ride's stop.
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

        /// A leg after leg k+1, as planned (for the trip end).
        struct Later: Equatable, Sendable {
            /// 0-based.
            var legNo: Int
            var plannedDep: Double?
            var plannedArr: Double?
            var line: String
            var kind: Kind

            init(legNo: Int, plannedDep: Double? = nil, plannedArr: Double? = nil, line: String = "", kind: Kind = .bus) {
                self.legNo = legNo
                self.plannedDep = plannedDep
                self.plannedArr = plannedArr
                self.line = line
                self.kind = kind
            }
        }

        var t: Double
        var tz: Int
        /// The boundary's first leg, 0-based (leg k to leg k+1).
        var k: Int
        /// Leg k is the trip's last: there is no change (only the trip end).
        var isLastLeg: Bool
        var arrive: Arrive?
        /// Leg k+1's planned ride; nil on the last leg.
        var planned: Ride?
        /// The `ChangeRoom` walk from leg k's stop (or from your position at a change), seconds.
        var walkS: Double?
        var you: You
        /// (S3b) The ride leg k+1 was started on.
        var boardedNextKey: String?
        /// The rides the planner offered for leg k+1 (the change guide's, and the `refreshEta` re-plan's).
        var options: [Ride]
        /// The RideKey of an explicit Switch or Faster.
        var switchedTo: String?
        /// The legs after leg k+1.
        var laterLegs: [Later]
        /// The planned trip's walk after the last leg (its `end − last.arrival`), seconds.
        var walkAfterS: Double?

        init(t: Double, tz: Int, k: Int, isLastLeg: Bool = false, arrive: Arrive? = nil, planned: Ride? = nil,
             walkS: Double? = nil, you: You = You(), boardedNextKey: String? = nil, options: [Ride] = [],
             switchedTo: String? = nil, laterLegs: [Later] = [], walkAfterS: Double? = nil) {
            self.t = t
            self.tz = tz
            self.k = k
            self.isLastLeg = isLastLeg
            self.arrive = arrive
            self.planned = planned
            self.walkS = walkS
            self.you = you
            self.boardedNextKey = boardedNextKey
            self.options = options
            self.switchedTo = switchedTo
            self.laterLegs = laterLegs
            self.walkAfterS = walkAfterS
        }
    }

    /// (S3a) The change part of the frame (SPEC 4.8): the one next ride, from its own departure, against the window.
    struct ChangeFrame: Equatable, Sendable {
        /// S3a: `pending` or `missed` (reason `outsideWindow`); S3b adds the rest.
        enum Call: String, Equatable, Sendable {
            case pending, missed
        }

        /// One ride of leg k+1 as the surfaces show it.
        struct Ride: Equatable, Sendable {
            var key: String
            var line: String
            var kind: Kind
            var from: StopRef
            /// Its departure (live when fresh), made again on every change and clock event.
            var dep: TimeView?
            var arr: TimeView?
            var cancelled: Bool
            /// The planned ride (not a Switch or an option).
            var planned: Bool
        }

        /// The boundary's first leg, 0-based.
        var k: Int
        /// The next ride: the Switch's, else the planned one (never swapped silently).
        var ride: Ride
        /// `max(t, arrive.at)`, whole seconds.
        var anchor: Int
        /// `ride.dep.at ∈ [anchor − 60, anchor + 3 h]`.
        var inWindow: Bool
        var call: Call
        /// `outsideWindow` with a `missed` call (S3a); nil otherwise.
        var reason: String?
        var showChange: Bool
        /// The rides offered instead: calling at the leg's end, not cancelled, in the window, by arrival, departure, key.
        var instead: [Ride]
        /// The walk at the change, seconds (the tight check's).
        var walkS: Int?
        var tz: Int
    }

    /// (S3a) What the change part remembers: the host's last change snapshot, and the change and trip parts last made.
    struct ChangeMemory: Equatable {
        var last: ChangeIn?
        var frame: ChangeFrame?
        var trip: TripFrame?
    }

    /// (S3a) The next ride and its window (SPEC 4.8; ride-5, change-1, change-2, change-3, change-12, logs-12).
    enum Change {
        /// s: a ride may leave this long before the anchor and still be the next one.
        static let early: Double = 60
        /// s: and at most this long after it (3 h).
        static let late: Double = 3 * 3600
        static let outsideWindow: String = "outsideWindow"

        /// The change part at `t`; nil on the last leg, or once the ride is past leg k (the boundary is behind you).
        /// `ride`: the ride part of the same frame (its target says whether the change is shown).
        static func frame(_ c: ChangeIn, t: Double, ride: RideFrame?) -> ChangeFrame? {
            guard !c.isLastLeg, let planned = c.planned else { return nil }
            if let r = ride, r.legNo - 1 > c.k { return nil }
            let isPlanned: Bool = c.switchedTo == nil || c.switchedTo == planned.key
            let chosen: ChangeIn.Ride = isPlanned ? planned : (c.options.first(where: { $0.key == c.switchedTo }) ?? planned)
            let next: ChangeFrame.Ride = view(chosen, t: t, planned: chosen.key == planned.key)
            let a: Double = anchor(c, t: t)
            let inside: Bool = next.dep.map { inWindow(Double($0.at), anchor: a) } ?? false
            let missed: Bool = next.dep != nil && !inside
            let instead: [ChangeFrame.Ride] = offered(c, t: t, anchor: a, not: next.key)
            let walk: Int? = c.walkS.flatMap { $0.isFinite ? TC.Num.whole($0) : nil }
            return ChangeFrame(k: c.k, ride: next, anchor: TC.Num.whole(a), inWindow: inside,
                               call: missed ? .missed : .pending, reason: missed ? outsideWindow : nil,
                               showChange: show(c, ride: ride), instead: instead, walkS: walk, tz: c.tz)
        }

        /// `max(t, arrive.at)`.
        static func anchor(_ c: ChangeIn, t: Double) -> Double {
            guard let a = c.arrive?.at, a.isFinite else { return t }
            return max(t, a)
        }

        /// `at ∈ [anchor − 60, anchor + 3 h]`, absolute times.
        static func inWindow(_ at: Double, anchor: Double) -> Bool {
            at >= anchor - early && at <= anchor + late
        }

        /// A ride's departure and arrival views at `t`: its own times, else its planned ones (source `plan`).
        static func view(_ x: ChangeIn.Ride, t: Double, planned: Bool) -> ChangeFrame.Ride {
            let train: Bool = x.kind == .train
            let dep: TimeView? = Time.view(x.depTimes + plan(x.depSched, owner: x.key, kind: .dep), t: t, isTrain: train)
            let arr: TimeView? = Time.view(x.arrTimes + plan(x.arrSched, owner: x.key, kind: .arr), t: t, isTrain: train)
            return ChangeFrame.Ride(key: x.key, line: x.line, kind: x.kind, from: x.from, dep: dep, arr: arr,
                                    cancelled: x.cancelled, planned: planned)
        }

        /// The planned time as a `plan` input (nil: none).
        static func plan(_ at: Double?, owner: String, kind: TimeIn.Kind) -> [TimeIn] {
            guard let a = at, a.isFinite else { return [] }
            return [TimeIn(owner: owner, at: a, scheduled: a, kind: kind, source: .plan, asOf: nil, origin: .planned)]
        }

        /// The rides offered instead (S3a part of 4.8 `instead`): calling at the leg's end, not cancelled, departing in
        /// the window, not the next ride itself; by arrival, then departure, then key bytewise.
        static func offered(_ c: ChangeIn, t: Double, anchor a: Double, not key: String) -> [ChangeFrame.Ride] {
            var out: [ChangeFrame.Ride] = []
            var seen: Set<String> = [key]
            for o in c.options where o.callsAtLegEnd == true && !o.cancelled && !seen.contains(o.key) {
                let v: ChangeFrame.Ride = view(o, t: t, planned: o.key == c.planned?.key)
                guard let d = v.dep, inWindow(Double(d.at), anchor: a) else { continue }
                seen.insert(o.key)
                out.append(v)
            }
            return out.sorted(by: before)
        }

        /// Arrival, then departure, then key bytewise (a ride with no arrival last).
        static func before(_ x: ChangeFrame.Ride, _ y: ChangeFrame.Ride) -> Bool {
            let xa: Int = x.arr?.at ?? Int.max
            let ya: Int = y.arr?.at ?? Int.max
            if xa != ya { return xa < ya }
            let xd: Int = x.dep?.at ?? Int.max
            let yd: Int = y.dep?.at ?? Int.max
            if xd != yd { return xd < yd }
            return TC.Num.bytesLess(x.key, y.key)
        }

        /// The change is shown: not on the last leg, and not when the vehicle doesn't call at your stop (INV-03).
        static func show(_ c: ChangeIn, ride: RideFrame?) -> Bool {
            if c.isLastLeg { return false }
            if let r = ride, Project.notCalling(r) { return false }
            return true
        }

        /// The surfaces' words for a ride: "bus 1", "tram 2", "Intercity" (a train by its title).
        static func name(_ r: ChangeFrame.Ride) -> String {
            let title: String = Ride.plannedTitle(line: r.line, kind: r.kind)
            guard r.kind != .train, let first = title.first else { return title }
            return first.lowercased() + title.dropFirst()
        }

        /// The Live Activity's next line: "Then bus 1 at HH:MM from Stop B" for a ride to come; a missed ride never shows
        /// its time ("Missed bus 1 · bus 8 at HH:MM instead", or "Missed bus 1"). Nil when the change is not shown.
        static func nextText(_ f: ChangeFrame) -> String? {
            guard f.showChange else { return nil }
            let r: ChangeFrame.Ride = f.ride
            if f.call == .missed {
                guard let o = f.instead.first, let d = o.dep else { return "Missed " + name(r) }
                return "Missed " + name(r) + " · " + name(o) + " at " + TC.Num.hhmm(Double(d.at), f.tz) + " instead"
            }
            guard let d = r.dep else { return nil }
            return "Then " + name(r) + " at " + TC.Num.hhmm(Double(d.at), f.tz) + " from " + r.from.short
        }

        /// The departure the surfaces count down to: the next ride's while it is to come; a missed one is never counted
        /// down, the first ride offered instead is (nil: none offered). Nil when the change is not shown.
        static func leaves(_ f: ChangeFrame) -> Int? {
            guard f.showChange else { return nil }
            if f.call == .missed { return f.instead.first?.dep?.at }
            return f.ride.dep?.at
        }
    }
}
