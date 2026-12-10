import Foundation

extension TC {
    /// A public stop as a leg or a vehicle's calls name it (SPEC 4.3 `StopRef`). Stop coordinates are public; the user's
    /// own position never enters the core (only metres).
    struct StopRef: Equatable, Sendable {
        var name: String
        var short: String
        var spoken: String
        var key: String
        var lat: Double?
        var lon: Double?

        init(name: String, short: String? = nil, spoken: String? = nil, key: String, lat: Double? = nil, lon: Double? = nil) {
            self.name = name
            self.short = short ?? name
            self.spoken = spoken ?? short ?? name
            self.key = key
            self.lat = lat
            self.lon = lon
        }

        var point: GeoPoint? {
            guard let a = lat, let o = lon, a.isFinite, o.isFinite else { return nil }
            return GeoPoint(lat: a, lon: o)
        }
    }

    /// What a vehicle is: its own kind (a rail-replacement bus on a train leg is `replacementBus`, never `train`).
    enum Kind: String, Equatable, Sendable {
        case train, bus, tram, metro, ferry, replacementBus
    }

    /// The full snapshot of the leg a host sends (SPEC 4.3): every value with its owner and its own age. Times are
    /// absolute epoch seconds, distances metres.
    struct RideIn: Equatable, Sendable {
        enum Phase: String, Equatable, Sendable {
            case idle, boarding, riding, transfer, ended
        }

        /// The leg as planned: its stops, its mode and the ride it was planned with.
        struct Leg: Equatable, Sendable {
            var from: StopRef
            var to: StopRef
            var kind: Kind
            var line: String
            var plannedTripId: String
            var plannedDep: Double?
            var plannedArr: Double?
            var headsign: String

            init(from: StopRef, to: StopRef, kind: Kind, line: String = "", plannedTripId: String = "",
                 plannedDep: Double? = nil, plannedArr: Double? = nil, headsign: String = "") {
                self.from = from
                self.to = to
                self.kind = kind
                self.line = line
                self.plannedTripId = plannedTripId
                self.plannedDep = plannedDep
                self.plannedArr = plannedArr
                self.headsign = headsign
            }
        }

        /// The vehicle you're on, as the host knows it (its own kind, title and where it goes).
        struct Vehicle: Equatable, Sendable {
            var tripId: String
            var line: String
            var kind: Kind
            var headsign: String
            var title: String
            /// How it is known: gps, live, timetable, hand, location, none (the host's words; `hand` is a pick by hand).
            var how: String
            /// The source of its own times (S1c); nil: not said.
            var source: TimeIn.Feed?

            init(tripId: String, line: String, kind: Kind, headsign: String = "", title: String, how: String = "gps",
                 source: TimeIn.Feed? = nil) {
                self.tripId = tripId
                self.line = line
                self.kind = kind
                self.headsign = headsign
                self.title = title
                self.how = how
                self.source = source
            }
        }

        /// One call of a vehicle: a public stop and its times there.
        struct Call: Equatable, Sendable {
            var name: String
            var key: String
            var lat: Double?
            var lon: Double?
            var arr: Double?
            var sched: Double?

            init(name: String, key: String, lat: Double? = nil, lon: Double? = nil, arr: Double? = nil, sched: Double? = nil) {
                self.name = name
                self.key = key
                self.lat = lat
                self.lon = lon
                self.arr = arr
                self.sched = sched
            }
        }

        /// A vehicle's calls, owned by its trip.
        struct Calls: Equatable, Sendable {
            var owner: String
            var asOf: Double?
            var origin: TimeIn.Origin
            var list: [Call]
        }

        /// An NS "ends early" notice for this vehicle (S1c): the train ends at that stop today.
        struct Cut: Equatable, Sendable {
            var owner: String
            var stopKey: String
            var name: String
        }

        /// The leg's stops along the vehicle's road with their timetable times (`RideEta.Late`), owned by its trip.
        struct EtaStops: Equatable, Sendable {
            var owner: String
            var list: [RideEta.Stop]
        }

        /// The existing off-plan pick (an `OwnCalls.hub` reroute, a better stop, stay on): another call of the vehicle.
        struct OffPlan: Equatable, Sendable {
            var name: String
            var short: String
            var key: String
            var callIndex: Int
        }

        /// The host's next stop (kept until S4), owned by a trip.
        struct NextStop: Equatable, Sendable {
            var owner: String
            var name: String
            var at: Double?
        }

        var t: Double
        var tz: Int
        var phase: Phase
        /// 0-based.
        var legNo: Int
        var legCount: Int
        var leg: Leg
        var vehicle: Vehicle?
        var calls: Calls?
        var cutAt: Cut?
        var boardIndex: Int?
        var times: [TimeIn]
        /// Metres along the vehicle's road to the stop, and the road's owner and whole length.
        var alongM: Double?
        var roadOwner: String?
        var roadM: Double?
        /// Metres in a straight line to the stop now, and when the leg began.
        var straightM: Double?
        var startStraightM: Double?
        var fixAcc: Double?
        var fixAge: Double?
        /// m/s, the newest fix's.
        var speed: Double?
        var stopsLeft: Int?
        var etaStops: EtaStops?
        var offPlan: OffPlan?
        var nextStop: NextStop?
        /// The legacy `shownArrival`, only for the `ride truth` line: it never enters the frame.
        var legacyArrival: Double?
        var routeVersion: Int
        /// How many vehicles are still being chosen between (1: none).
        var choosing: Int
        /// The leg stays on the vehicle past a planned change ("Stay on to Eindhoven"); nil: no such change.
        var stayOnTo: String?

        init(t: Double, tz: Int, phase: Phase = .riding, legNo: Int = 0, legCount: Int = 1, leg: Leg,
             vehicle: Vehicle? = nil, calls: Calls? = nil, cutAt: Cut? = nil, boardIndex: Int? = nil, times: [TimeIn] = [],
             alongM: Double? = nil, roadOwner: String? = nil, roadM: Double? = nil, straightM: Double? = nil,
             startStraightM: Double? = nil, fixAcc: Double? = nil, fixAge: Double? = nil, speed: Double? = nil,
             stopsLeft: Int? = nil, etaStops: EtaStops? = nil, offPlan: OffPlan? = nil, nextStop: NextStop? = nil,
             legacyArrival: Double? = nil, routeVersion: Int = 0, choosing: Int = 1, stayOnTo: String? = nil) {
            self.t = t
            self.tz = tz
            self.phase = phase
            self.legNo = legNo
            self.legCount = legCount
            self.leg = leg
            self.vehicle = vehicle
            self.calls = calls
            self.cutAt = cutAt
            self.boardIndex = boardIndex
            self.times = times
            self.alongM = alongM
            self.roadOwner = roadOwner
            self.roadM = roadM
            self.straightM = straightM
            self.startStraightM = startStraightM
            self.fixAcc = fixAcc
            self.fixAge = fixAge
            self.speed = speed
            self.stopsLeft = stopsLeft
            self.etaStops = etaStops
            self.offPlan = offPlan
            self.nextStop = nextStop
            self.legacyArrival = legacyArrival
            self.routeVersion = routeVersion
            self.choosing = choosing
            self.stayOnTo = stayOnTo
        }
    }

    /// The ride part of the frame (SPEC 3.3): one leg, one target, one time. Whole seconds and metres.
    struct RideFrame: Equatable, Sendable {
        enum Calls: String, Equatable, Sendable {
            case yes, no, unknown
        }

        struct Vehicle: Equatable, Sendable {
            var key: String
            var line: String
            var kind: Kind
            var headsign: String
            var title: String
            var how: String
            var source: TimeIn.Feed?
        }

        struct To: Equatable, Sendable {
            var name: String
            var short: String
            var spoken: String
            var key: String
            var calls: Calls
            var index: Int?
            /// The planned stop's short name (`leg.to`), also when the target is another one.
            var planned: String
            var offPlan: Bool
            /// With an "ends early" notice: the stop it ends at today.
            var cutAt: String?
        }

        struct Next: Equatable, Sendable {
            var name: String
            var at: Int?
        }

        /// `legNo|vehicleKey|to.key` (1-based leg): the Trust key (INV-08).
        var key: String
        /// 1-based, for display.
        var legNo: Int
        var legCount: Int
        var phase: RideIn.Phase
        var vehicle: Vehicle
        /// A vehicle is known (else `vehicle` is the planned ride's).
        var known: Bool
        /// No vehicle yet, or the one the leg was planned with.
        var planned: Bool
        var to: To
        var boardIndex: Int?
        var arrival: TimeView?
        var metres: Int?
        var distanceText: String?
        var progress: Double?
        var nextStop: Next?
        var lockTitle: String
        var dockTitle: String
        var kicker: String?
        var words: String?
        var showChange: Bool
        /// The timezone offset of the snapshot, for the projections' clock text.
        var tz: Int
    }

    /// What the ride part of the core remembers (SPEC 3.3 `RideMemory`): the last snapshot, the frame's own Trust,
    /// Late and samples for one key, the last frame, and when the `ride truth` line was last written per key.
    struct RideMemory: Equatable {
        var last: RideIn?
        var key: String = ""
        var trust = RideEta.Trust()
        var late = RideEta.Late()
        var samples: [RideEta.Sample] = []
        var frame: RideFrame?
        /// The inputs the last frame's arrival used (INV-02 checks them).
        var used: [TimeIn] = []
        /// Per key: the time and source of the last `ride truth` line.
        var truthAt: [String: Double] = [:]
        var truthSource: [String: String] = [:]
    }

    /// The leg, its target and its one time (SPEC 4.3; K15, ride-4, ride-9, ride-11, ride-13, live-9, live-10, live-20).
    enum Ride {
        /// m: a call this near the leg's first stop is where you got on.
        static let boardNear: Double = 1500
        /// s: a sample of the distance left at most this often.
        static let sampleEvery: Double = 5

        // MARK: rule 1-5: vehicle, calls, board, target, binding

        /// Rule 1: the vehicle's trip, else the planned ride's.
        static func vehicleKey(_ r: RideIn) -> String {
            r.vehicle?.tripId ?? r.leg.plannedTripId
        }

        /// Rule 1: no vehicle yet, or the one the leg was planned with.
        static func isPlanned(_ r: RideIn) -> Bool {
            guard let v = r.vehicle else { return true }
            return v.tripId == r.leg.plannedTripId
        }

        /// Rule 2: the calls, when they are the vehicle's own and at least two; cut after an "ends early" stop owned by
        /// the vehicle. Nil: not known.
        static func calls(_ r: RideIn) -> [RideIn.Call]? {
            guard let c = r.calls, c.owner == vehicleKey(r), c.list.count >= 2 else { return nil }
            guard let cut = r.cutAt, cut.owner == vehicleKey(r),
                  let i = c.list.firstIndex(where: { $0.key == cut.stopKey }) else { return c.list }
            return Array(c.list[0...i])
        }

        /// Rule 3: where you got on: the host's index; else the call nearest the leg's first stop within 1500 m (the
        /// lower index on a tie); else 0.
        static func boardIndex(calls: [RideIn.Call], from: StopRef, given: Int?) -> Int {
            if let g = given { return g }
            guard let p = from.point else { return 0 }
            var best: Int = 0
            var bestM: Double?
            for (i, c) in calls.enumerated() {
                guard let q = point(c) else { continue }
                let m: Double = Geo.metres(q, p)
                guard m <= boardNear else { continue }
                if let b = bestM, !(m < b) { continue }
                best = i
                bestM = m
            }
            return best
        }

        /// A call's place; a call without one is far from everything.
        static func point(_ c: RideIn.Call) -> GeoPoint? {
            guard let a = c.lat, let o = c.lon, a.isFinite, o.isFinite else { return nil }
            return GeoPoint(lat: a, lon: o)
        }

        static func stayCalls(_ calls: [RideIn.Call]) -> [TrainRules.StayCall] {
            calls.map { c in
                let p: GeoPoint = point(c) ?? GeoPoint(lat: 0, lon: 0)
                return TrainRules.StayCall(name: c.name, p: p, arrival: c.arr.map { Date(timeIntervalSince1970: $0) })
            }
        }

        /// Rule 4 (K15, ride-4, live-20): the stop the vehicle really calls at, for every vehicle, the planned ride too.
        static func target(calls: [RideIn.Call]?, to legTo: StopRef, board: Int, offPlan: RideIn.OffPlan?,
                           cutAt: RideIn.Cut?) -> RideFrame.To {
            let planned: String = legTo.short
            guard let list = calls else {
                return RideFrame.To(name: legTo.name, short: legTo.short, spoken: legTo.spoken, key: legTo.key,
                                    calls: .unknown, index: nil, planned: planned, offPlan: false, cutAt: nil)
            }
            let p: GeoPoint = legTo.point ?? GeoPoint(lat: 0, lon: 0)
            let i: Int = legTo.point == nil ? -1 : OwnCalls.at(p, name: legTo.name, in: stayCalls(list), from: board + 1)
            if i >= 0 {
                return RideFrame.To(name: legTo.name, short: legTo.short, spoken: legTo.spoken, key: legTo.key,
                                    calls: .yes, index: i, planned: planned, offPlan: false, cutAt: nil)
            }
            if let o = offPlan, o.callIndex > board, o.callIndex < list.count {
                return RideFrame.To(name: o.name, short: o.short, spoken: o.short, key: o.key,
                                    calls: .yes, index: o.callIndex, planned: planned, offPlan: true, cutAt: nil)
            }
            return RideFrame.To(name: legTo.name, short: legTo.short, spoken: legTo.spoken, key: legTo.key,
                                calls: .no, index: nil, planned: planned, offPlan: false, cutAt: cutAt?.name)
        }

        /// Why a time was left out (the `<kind>` of the `ride guard · INV-02` line).
        enum Drop: String, Equatable, Sendable {
            case owner, call, stop
        }

        /// Rule 5 (INV-02): the times owned by the vehicle at its target (by call index, else by stop key); before a
        /// vehicle is known, or on the planned ride with unknown calls, also the planned trip's at the leg's stop.
        static func bind(_ times: [TimeIn], vehicleKey: String, plannedTripId: String, vehicleKnown: Bool,
                         isPlanned: Bool, to: RideFrame.To, legToKey: String) -> (used: [Int], dropped: [(Int, Drop)]) {
            var used: [Int] = []
            var dropped: [(Int, Drop)] = []
            let fallback: Bool = !vehicleKnown || (isPlanned && to.calls == .unknown)
            for (i, x) in times.enumerated() {
                var why: Drop = .owner
                if x.owner == vehicleKey {
                    if let c = x.callIndex {
                        if let want = to.index, c == want {
                            used.append(i)
                            continue
                        }
                        why = .call
                    } else if x.stopKey == to.key {
                        used.append(i)
                        continue
                    } else {
                        why = .stop
                    }
                }
                if fallback && x.owner == plannedTripId && x.stopKey == legToKey {
                    used.append(i)
                    continue
                }
                dropped.append((i, why))
            }
            return (used, dropped)
        }

        /// Rule 7 (INV-08, ride-11): leg (1-based) | vehicle | target; no route version.
        static func trustKey(legNo: Int, vehicleKey: String, toKey: String) -> String {
            String(legNo + 1) + "|" + vehicleKey + "|" + toKey
        }

        // MARK: rule 8: titles and kicker

        /// The planned ride's title before a vehicle is known (iOS `Vehicle.title`'s rule).
        static func plannedTitle(line: String, kind: Kind) -> String {
            let train: Bool = kind == .train
            if line.isEmpty { return train ? "Train" : "Bus" }
            if train { return line == "IC" ? "Intercity" : line == "SPR" ? "Sprinter" : line }
            return "Bus " + line
        }

        /// The lock screen's and the dock's titles and the kicker (INV-07, match-12, match-16c).
        static func titles(title: String, headsign: String, how: String, known: Bool, to: RideFrame.To,
                           legToShort: String, stayOnTo: String?, choosing: Int,
                           isTrain: Bool) -> (lock: String, dock: String, kicker: String?) {
            let notCalling: Bool = to.calls == .no && !to.offPlan
            let lock: String
            let dock: String
            if notCalling {
                lock = OwnCalls.lockHeadline(vehicle: title, headsign: headsign, stop: legToShort)
                dock = lock
            } else {
                lock = TrainRules.lockHeadline(vehicle: title, headsign: headsign, legEnd: to.short, stayOnTo: stayOnTo)
                dock = RideBar.title(vehicle: known ? title : nil, to: to.short)
            }
            var kicker: String?
            if known {
                if how == "hand" {
                    kicker = "You picked"
                } else if choosing > 1 {
                    kicker = isTrain ? "Checking which train" : "Checking which bus"
                } else {
                    kicker = "You’re on"
                }
            }
            return (lock, dock, kicker)
        }

        // MARK: the frame

        /// One snapshot into the ride frame, with the memory's Trust, Late and samples (reset on a new key), and the
        /// log lines of this step (INV-02 drops once per key and kind; the `ride truth` line).
        static func frame(_ m: inout RideMemory, _ r: RideIn, t: Double, once: inout Set<String>,
                          newInput: Bool) -> (frame: RideFrame?, logs: [String]) {
            var logs: [String] = []
            guard r.phase != .idle, r.phase != .ended else {
                m.frame = nil
                m.used = []
                return (nil, logs)
            }
            let vKey: String = vehicleKey(r)
            let known: Bool = r.vehicle != nil
            let planned: Bool = isPlanned(r)
            let own: [RideIn.Call]? = calls(r)
            if let c = r.calls, c.owner != vKey, once.insert("inv02calls|" + vKey + "|" + c.owner).inserted {
                logs.append(Log.ownerDrop(kind: "calls", owner: c.owner, vehicleKey: vKey))
            }
            let board: Int = own.map { boardIndex(calls: $0, from: r.leg.from, given: r.boardIndex) } ?? (r.boardIndex ?? 0)
            let to: RideFrame.To = target(calls: own, to: r.leg.to, board: board, offPlan: r.offPlan, cutAt: r.cutAt)
            let key: String = trustKey(legNo: r.legNo, vehicleKey: vKey, toKey: to.key)
            if key != m.key {
                m.key = key
                m.trust = RideEta.Trust()
                m.late = RideEta.Late()
                m.samples = []
            }
            let clean: [TimeIn] = Time.finite(r.times)
            let b = bind(clean, vehicleKey: vKey, plannedTripId: r.leg.plannedTripId, vehicleKnown: known,
                         isPlanned: planned, to: to, legToKey: r.leg.to.key)
            for (i, why) in b.dropped where once.insert("inv02|" + key + "|" + why.rawValue + "|" + clean[i].owner).inserted {
                logs.append(Log.ownerDrop(kind: why.rawValue, owner: clean[i].owner, vehicleKey: vKey))
            }
            let used: [TimeIn] = b.used.map { clean[$0] }
            let isTrain: Bool = (r.vehicle?.kind ?? r.leg.kind) == .train
            let notCalling: Bool = to.calls == .no
            let remaining: Double? = finite(r.alongM) ?? finite(r.straightM)
            if newInput { note(&m, r, t: t, remaining: remaining, vehicleKey: vKey) }

            var arrival: TimeView?
            if notCalling {
                arrival = nil
            } else if !known {
                arrival = Time.view(used, t: t, isTrain: isTrain) ?? planView(r.leg.plannedArr)
            } else {
                arrival = trusted(&m, r, t: t, used: used, planned: planned, remaining: remaining, isTrain: isTrain,
                                  vehicleKey: vKey)
            }
            m.used = arrival == nil ? [] : used

            let v: RideFrame.Vehicle = frameVehicle(r, key: vKey)
            let tt = titles(title: v.title, headsign: v.headsign, how: v.how, known: known, to: to,
                            legToShort: r.leg.to.short, stayOnTo: r.stayOnTo, choosing: r.choosing, isTrain: isTrain)
            var words: String?
            if notCalling {
                if let cut = to.cutAt {
                    words = "This train ends at " + cut + " today"
                } else {
                    words = OwnCalls.words(isTrain: isTrain, stop: r.leg.to.short)
                }
            }
            let metresD: Double? = notCalling ? nil : remaining
            let metres: Int? = metresD.map { TC.Num.whole($0) }
            let f = RideFrame(key: key, legNo: r.legNo + 1, legCount: r.legCount, phase: r.phase, vehicle: v, known: known,
                              planned: planned, to: to, boardIndex: own == nil ? nil : board, arrival: arrival, metres: metres,
                              distanceText: metres.map { Project.distanceText($0) },
                              progress: progress(r, arrival: arrival, t: t),
                              nextStop: nextStop(r, own: own, notCalling: notCalling, vehicleKey: vKey, t: t),
                              lockTitle: tt.lock, dockTitle: tt.dock, kicker: tt.kicker, words: words,
                              showChange: !notCalling && r.legNo + 1 < r.legCount, tz: r.tz)
            m.frame = f
            if let line = truth(&m, f, r: r, t: t) { logs.append(line) }
            return (f, logs)
        }

        /// The vehicle's own values; before one is known, the planned ride's.
        static func frameVehicle(_ r: RideIn, key: String) -> RideFrame.Vehicle {
            if let v = r.vehicle {
                return RideFrame.Vehicle(key: key, line: v.line, kind: v.kind, headsign: v.headsign, title: v.title,
                                         how: v.how, source: v.source)
            }
            return RideFrame.Vehicle(key: key, line: r.leg.line, kind: r.leg.kind, headsign: r.leg.headsign,
                                     title: plannedTitle(line: r.leg.line, kind: r.leg.kind), how: "none", source: nil)
        }

        /// The planner's arrival as a `plan` view (no vehicle yet and no answer at all).
        static func planView(_ at: Double?) -> TimeView? {
            guard let a = finite(at) else { return nil }
            let x = TimeIn(owner: "", at: a, scheduled: a, source: .plan, asOf: nil, origin: .planned)
            return Time.view([x], t: a, isTrain: false)
        }

        /// A sample of the distance left (at most every 5 s, kept `RideEta.speedWindow + 60` s) and the stops it passed
        /// (`RideEta.Late`, only along its own road, with its own stops).
        static func note(_ m: inout RideMemory, _ r: RideIn, t: Double, remaining: Double?, vehicleKey: String) {
            if let x = remaining {
                let due: Bool = m.samples.last.map { t - $0.t >= sampleEvery } ?? true
                if due { m.samples.append(RideEta.Sample(t: t, remaining: x)) }
                m.samples.removeAll { t - $0.t > RideEta.speedWindow + 60 }
            }
            if let along = finite(r.alongM), let s = r.etaStops, s.owner == vehicleKey, !s.list.isEmpty {
                m.late.note(RideEta.Sample(t: t, remaining: along), stops: s.list)
            }
        }

        /// Rule 6, a known vehicle: the frame's own `RideEta.Trust` over the bound inputs (live > late > timetable,
        /// physics only when impossible). Another vehicle with no time of its own at the target: nil.
        static func trusted(_ m: inout RideMemory, _ r: RideIn, t: Double, used: [TimeIn], planned: Bool,
                            remaining: Double?, isTrain: Bool, vehicleKey: String) -> TimeView? {
            let view: TimeView? = Time.view(used, t: t, isTrain: isTrain)
            let liveIn: TimeIn? = view?.source == .live ? winner(used, view) : nil
            let lastIn: TimeIn? = view?.source == .lastLive ? winner(used, view) : nil
            let live: Double? = liveIn?.at
            var sched: Double? = scheduledArrival(used)
            if sched == nil, live == nil, planned { sched = finite(r.leg.plannedArr) }
            var late: Double?
            if let s = r.etaStops, s.owner == vehicleKey, !s.list.isEmpty, finite(r.alongM) != nil {
                late = m.late.lateness(stops: s.list, now: t)
            }
            var lent = false
            if late == nil, let x = lastIn, let a = x.at, let s0 = x.scheduled {
                late = a - s0
                lent = true
            }
            if live == nil && sched == nil { return nil }
            let speed: Double? = RideEta.speed(m.samples, now: t) ?? finite(r.speed).flatMap { $0 > RideEta.movingFrom ? $0 : nil }
            let pick: RideEta.Pick? = m.trust.update(now: t, live: live, scheduled: sched, late: late, remaining: remaining,
                                                     speed: speed, stopsLeft: max(0, r.stopsLeft ?? 0), isTrain: isTrain)
            guard let p = pick else { return nil }
            var source: TimeView.Source
            var from: TimeIn?
            switch p.source {
            case .live:
                source = .live
                from = liveIn
            case .late:
                source = lent ? .lastLive : .late
                from = lent ? lastIn : nil
            case .timetable:
                source = .timetable
            case .physics:
                source = .physics
            }
            let at: Int = TC.Num.whole(p.eta)
            let s: Int? = sched.map { TC.Num.whole($0) }
            var d: Int?
            if let sc = sched { d = Time.delayMin(at: p.eta, scheduled: sc) }
            if source == .timetable { d = 0 }
            let asOf: Double? = from?.asOf
            return TimeView(at: at, scheduled: s, source: source, feed: from?.source, asOf: asOf.map { TC.Num.whole($0) },
                            ageS: asOf.map { TC.Num.whole(t - $0) }, live: source == .live,
                            stale: source == .lastLive, delayMin: d, label: Time.label(source, d))
        }

        /// The input a view was made from (same at, asOf and feed).
        static func winner(_ xs: [TimeIn], _ v: TimeView?) -> TimeIn? {
            guard let v else { return nil }
            return xs.first { x in
                guard let a = x.at, x.source == v.feed else { return false }
                return TC.Num.whole(a) == v.at && x.asOf.map { TC.Num.whole($0) } == v.asOf
            }
        }

        /// The bound scheduled arrival at the target: the newest answer's, an arrival before a departure.
        static func scheduledArrival(_ xs: [TimeIn]) -> Double? {
            var best: TimeIn?
            for x in xs where x.scheduled != nil && x.source != .plan && x.origin != .planned {
                guard let b = best else { best = x; continue }
                if x.kind == .arr && b.kind != .arr { best = x; continue }
                if x.kind != b.kind { continue }
                if (x.asOf ?? 0) > (b.asOf ?? 0) { best = x }
            }
            return best?.scheduled
        }

        /// Rule 9 (S1b only): not calling, the vehicle's next call by its own times; else the host's next stop when it
        /// is the vehicle's.
        static func nextStop(_ r: RideIn, own: [RideIn.Call]?, notCalling: Bool, vehicleKey: String,
                             t: Double) -> RideFrame.Next? {
            if notCalling {
                guard let list = own else { return nil }
                let i: Int = OwnCalls.next(stayCalls(list), now: Date(timeIntervalSince1970: t))
                guard i >= 0 else { return nil }
                return RideFrame.Next(name: list[i].name, at: list[i].arr.map { TC.Num.whole($0) })
            }
            guard let n = r.nextStop, n.owner == vehicleKey else { return nil }
            return RideFrame.Next(name: n.name, at: finite(n.at).map { TC.Num.whole($0) })
        }

        /// Rule 10 (ride-13): along the road when known; else the straight distance against where the leg began; else
        /// the clock between the leg's departure and the arrival.
        static func progress(_ r: RideIn, arrival: TimeView?, t: Double) -> Double? {
            if let p = RideEta.progress(remaining: finite(r.alongM), total: finite(r.roadM)) { return p }
            if let s = finite(r.straightM), let s0 = finite(r.startStraightM), s0 > 0 {
                return TC.Num.clamp(1 - s / s0, 0, 1)
            }
            if let a = arrival, let d = finite(r.leg.plannedDep), Double(a.at) - d > 0 {
                return TC.Num.clamp((t - d) / (Double(a.at) - d), 0, 1)
            }
            return nil
        }

        /// Rule 12: `ride truth · leg 2/3 IC·0002 → Breda HH:MM live 40 s · was HH:MM` when the frame's arrival and the
        /// legacy one differ by 60 s or more, or the source changed; at most once a minute per key.
        static func truth(_ m: inout RideMemory, _ f: RideFrame, r: RideIn, t: Double) -> String? {
            let src: String = f.arrival?.source.rawValue ?? "none"
            let was: Double? = finite(r.legacyArrival)
            var differs = false
            if let a = f.arrival, let w = was { differs = abs(Double(a.at) - w) >= 60 }
            if (f.arrival == nil) != (was == nil) { differs = true }
            let changed: Bool = m.truthSource[f.key].map { $0 != src } ?? false
            if m.truthSource[f.key] == nil { m.truthSource[f.key] = src }
            guard differs || changed else { return nil }
            if let at = m.truthAt[f.key], t - at < 60 { return nil }
            m.truthAt[f.key] = t
            m.truthSource[f.key] = src
            return Log.truth(f, was: was, label: Log.label(line: f.vehicle.line, key: f.vehicle.key))
        }

        static func finite(_ x: Double?) -> Double? {
            guard let v = x, v.isFinite else { return nil }
            return v
        }
    }
}
