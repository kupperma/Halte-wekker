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
            /// (S4) The call's metres along the vehicle's road (`LiveTrip.metres(ofStop:)`), owned with the calls; only
            /// differences count; nil: not known.
            var alongM: Double?

            init(name: String, key: String, lat: Double? = nil, lon: Double? = nil, arr: Double? = nil, sched: Double? = nil,
                 alongM: Double? = nil) {
                self.name = name
                self.key = key
                self.lat = lat
                self.lon = lon
                self.arr = arr
                self.sched = sched
                self.alongM = alongM
            }
        }

        /// A vehicle's calls, owned by its trip.
        struct Calls: Equatable, Sendable {
            var owner: String
            var asOf: Double?
            var origin: TimeIn.Origin
            var list: [Call]
            /// (S4) The calls' `arr` are per-stop live times (the rows take them as they are).
            var live: Bool

            init(owner: String, asOf: Double?, origin: TimeIn.Origin, list: [Call], live: Bool = false) {
                self.owner = owner
                self.asOf = asOf
                self.origin = origin
                self.list = list
                self.live = live
            }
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

        /// (S1u, U3) The host's way on from the vehicle's own calls, owned by the trip whose calls it was planned from:
        /// the stop to get off at (iOS: the `OwnCalls` way-on offer "Get off at 's-Hertogenbosch · bus 306 · home";
        /// Android: the off-plan better-stop card). Rule 13 adopts it; the core finds its call itself.
        struct WayOn: Equatable, Sendable {
            var owner: String
            var name: String
            var short: String
            var key: String
            var lat: Double?
            var lon: Double?

            init(owner: String, name: String, short: String? = nil, key: String, lat: Double? = nil, lon: Double? = nil) {
                self.owner = owner
                self.name = name
                self.short = short ?? name
                self.key = key
                self.lat = lat
                self.lon = lon
            }

            var point: GeoPoint? {
                guard let a = lat, let o = lon, a.isFinite, o.isFinite else { return nil }
                return GeoPoint(lat: a, lon: o)
            }
        }

        /// The host's next stop (kept until S4), owned by a trip.
        struct NextStop: Equatable, Sendable {
            var owner: String
            var name: String
            var at: Double?
        }

        /// (S1c) NS says this train ends early today (`TrainNotice.endsEarly`): where, owned by the trip it was said of.
        struct CutAt: Equatable, Sendable {
            var owner: String
            var stopKey: String
            var name: String

            init(owner: String, stopKey: String = "", name: String) {
                self.owner = owner
                self.stopKey = stopKey
                self.name = name
            }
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
        var boardIndex: Int?
        var times: [TimeIn]
        /// Metres along the vehicle's road to the stop, and the road's owner and whole length (they count only when
        /// the road is the vehicle's own, or its owner is not said).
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
        /// (S1u) The host's way on (rule 13); nil: none (yet).
        var wayOn: WayOn?
        /// (S1c) Where the vehicle ends today when NS says it ends early (rule 2); nil: no such notice.
        var cutAt: CutAt?
        /// (S3a) The planned trip's last arrival and the walk after it (TCTrip, SPEC 4.9); nil: no `frame.trip`.
        var trip: TripIn?
        /// (S4) The vehicle's own GPS fix along its road (TCAlong); nil: none.
        var anchor: Anchor?
        /// (S6b, logs-13) Metres from your best fix to the leg's first stop; nil: no fix. "Continue your trip" reads it.
        var fromBoardM: Double?

        init(t: Double, tz: Int, phase: Phase = .riding, legNo: Int = 0, legCount: Int = 1, leg: Leg,
             vehicle: Vehicle? = nil, calls: Calls? = nil, boardIndex: Int? = nil, times: [TimeIn] = [],
             alongM: Double? = nil, roadOwner: String? = nil, roadM: Double? = nil, straightM: Double? = nil,
             startStraightM: Double? = nil, fixAcc: Double? = nil, fixAge: Double? = nil, speed: Double? = nil,
             stopsLeft: Int? = nil, etaStops: EtaStops? = nil, offPlan: OffPlan? = nil, nextStop: NextStop? = nil,
             legacyArrival: Double? = nil, routeVersion: Int = 0, choosing: Int = 1, stayOnTo: String? = nil,
             wayOn: WayOn? = nil, cutAt: CutAt? = nil, trip: TripIn? = nil, anchor: Anchor? = nil,
             fromBoardM: Double? = nil) {
            self.t = t
            self.tz = tz
            self.phase = phase
            self.legNo = legNo
            self.legCount = legCount
            self.leg = leg
            self.vehicle = vehicle
            self.calls = calls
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
            self.wayOn = wayOn
            self.cutAt = cutAt
            self.trip = trip
            self.anchor = anchor
            self.fromBoardM = fromBoardM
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
            /// (S1c) Not calling because the vehicle ends early at this stop today (NS); nil: no cut.
            var cutAt: String?

            init(name: String, short: String, spoken: String, key: String, calls: Calls, index: Int?, planned: String,
                 offPlan: Bool, cutAt: String? = nil) {
                self.name = name
                self.short = short
                self.spoken = spoken
                self.key = key
                self.calls = calls
                self.index = index
                self.planned = planned
                self.offPlan = offPlan
                self.cutAt = cutAt
            }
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
        /// (S4) The leg's stops by where the vehicle is (SPEC 4.10, INV-19); nil: the vehicle's own calls are not known.
        var stops: [Stop]?
        /// (S4) The vehicle's place the rows were made from; nil with no rows.
        var along: Along?
        /// (S4, ride-14) Where `metres` comes from (the road, or the straight line); nil with no metres.
        var metresBy: MetresBy?
        /// (S6b, logs-13) The snapshot's metres from your best fix to the leg's first stop, whole; nil: not given.
        var fromBoardM: Int? = nil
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
        /// (S1u) The way on adopted and not yet seen in the host's snapshot (rule 13); nil: none.
        var adopted: Adopted?
        /// (S4, INV-21) The lateness seen at the last two stops passed (oldest first), and the newest `asOf` of a live
        /// value it beat (nil: none beaten). Reset with the Trust key.
        var cross: [Double] = []
        var over: Double?
        /// (S4, ride-14) The last "km to go" shown from a good fix: when (its fix), the whole metres and where from (held
        /// until a newer good reading replaces it); the last good-fix reading (shown or held as a spike).
        var shown: MetresShown?
        var reading: MetresReading?
    }

    /// (S4) The last "km to go" shown from a good fix (a poorer one, or a spike, holds it until a good one replaces it).
    struct MetresShown: Equatable, Sendable {
        var t: Double
        var metres: Int
        var by: RideFrame.MetresBy
    }

    /// (S4) A good fix's "km to go" reading as it came (a spike too).
    struct MetresReading: Equatable, Sendable {
        var t: Double
        var x: Double
        var by: RideFrame.MetresBy
    }

    /// (S1u) An adopted way on, waiting for the host's snapshot of the moved leg (`from`: the leg's stop it replaced).
    struct Adopted: Equatable, Sendable {
        var legNo: Int
        var vehicleKey: String
        var stopKey: String
        var short: String
        var from: String
        var isTrain: Bool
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

        /// Rule 2: the calls, when they are the vehicle's own and at least two. Nil: not known. (S1c: `cutIndex` says where
        /// an NS "ends early" notice cuts them.)
        static func calls(_ r: RideIn) -> [RideIn.Call]? {
            guard let c = r.calls, c.owner == vehicleKey(r), c.list.count >= 2 else { return nil }
            return c.list
        }

        /// (S1c, rule 2) The call an NS "ends early" notice cuts the list after: owned by the vehicle (`vehicleKey`),
        /// naming one of its calls after the board call by key, else by station name (`TrainRules.stationKey`). -1: no
        /// cut (another trip's notice, a stop not among its later calls, or the board call itself). Rule 4 then runs on
        /// the calls up to it, so a leg's stop past the cut is not called at (`to.cutAt`). Android: `Ride.cutIndex`.
        static func cutIndex(calls: [RideIn.Call]?, cutAt: RideIn.CutAt?, vehicleKey: String, board: Int) -> Int {
            guard let list = calls, let c = cutAt, c.owner == vehicleKey else { return -1 }
            let from: Int = max(0, board + 1)
            guard from < list.count else { return -1 }
            if !c.stopKey.isEmpty, let i = (from..<list.count).first(where: { list[$0].key == c.stopKey }) { return i }
            let want: String = TrainRules.stationKey(c.name)
            guard !want.isEmpty else { return -1 }
            return (from..<list.count).first { TrainRules.stationKey(list[$0].name) == want } ?? -1
        }

        /// (S1c, rule 2) The vehicle's own calls up to the stop an NS "ends early" notice cuts them at, and that stop's
        /// name; the calls whole and nil without a cut. Rule 4 (the frame) and rule 13 (the way on, S2a carry-over) both
        /// run on what is left, so a way on is never judged against a stop the vehicle doesn't reach today.
        static func cut(_ full: [RideIn.Call]?, _ r: RideIn, vehicleKey: String,
                        board: Int) -> (own: [RideIn.Call]?, cutName: String?) {
            let i: Int = cutIndex(calls: full, cutAt: r.cutAt, vehicleKey: vehicleKey, board: board)
            guard i >= 0, let list = full, let c = r.cutAt else { return (full, nil) }
            return (Array(list[...i]), c.name)
        }

        /// GTFS mode words of a train (`kind(legKind:…)`).
        static let trainModes: [String] = ["RAIL", "TRAIN", "HIGHSPEED", "LONG_DISTANCE", "SUBURBAN"]

        /// (S1c, rule 8, INV-07, match-12) A vehicle's own kind. The NS "bus instead of train" flag or GTFS route type
        /// 714: `replacementBus` (never `train`, also on a train leg); else the route type (0, 900-999 tram; 1, 400-499
        /// metro; 2, 100-199 train; 3, 200-299, 700-799 bus; 4, 1000-1099, 1200 ferry); else the trip's mode words;
        /// else `isTrain`; else the leg's kind. Android: `Ride.kindOf`.
        static func kind(legKind: Kind, mode: String?, routeType: Int?, busInstead: Bool, isTrain: Bool?) -> Kind {
            if busInstead || routeType == 714 { return .replacementBus }
            if let rt = routeType, let k = kind(routeType: rt) { return k }
            let m: String = (mode ?? "").uppercased()
            if !m.isEmpty {
                if m.contains("TRAM") { return .tram }
                if m.contains("SUBWAY") || m.contains("METRO") { return .metro }
                if m.contains("FERRY") { return .ferry }
                if m.contains("BUS") || m.contains("COACH") { return .bus }
                if trainModes.contains(where: { m.contains($0) }) { return .train }
            }
            if let t = isTrain { return t ? .train : .bus }
            return legKind
        }

        /// A GTFS route type's kind (basic and extended types); nil: not one of them.
        static func kind(routeType rt: Int) -> Kind? {
            if rt == 0 || (900...999).contains(rt) { return .tram }
            if rt == 1 || (400...499).contains(rt) { return .metro }
            if rt == 2 || (100...199).contains(rt) { return .train }
            if rt == 3 || (200...299).contains(rt) || (700...799).contains(rt) { return .bus }
            if rt == 4 || (1000...1099).contains(rt) || rt == 1200 { return .ferry }
            return nil
        }

        /// (S1c, rule 11) The source of the vehicle's own times: the overlay (`irail` when `IRail.overlay` patched the
        /// answer), else the answer's own feed; nil: no answer of its own. Android: `Ride.sourceOf`.
        static func source(feed: TimeIn.Feed?, overlay: TimeIn.Feed?) -> TimeIn.Feed? {
            overlay ?? feed
        }

        /// (S1c, rule 6) The words when NS says the vehicle ends before your stop today: "This train ends at
        /// 's-Hertogenbosch today" ("This bus …" for every other kind).
        static func cutWords(isTrain: Bool, cut: String) -> String {
            "This " + (isTrain ? "train" : "bus") + " ends at " + cut + " today"
        }

        /// (S1c, rule 8) The lock and dock title when the vehicle ends before your stop: "Intercity · ends at
        /// 's-Hertogenbosch today" (never "to <planned stop>", INV-03).
        static func cutTitle(title: String, cut: String) -> String {
            title + " · ends at " + cut + " today"
        }

        /// Rule 8's kicker word while candidates are weighed: train for a train, bus for every other kind (match-16c).
        static func checking(_ kind: Kind) -> String {
            kind == .train ? "Checking which train" : "Checking which bus"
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

        /// Rule 4's call: the first run of calls at the leg's stop from `from` (`OwnCalls.at`'s match: within
        /// `TrainRules.stayNear`, or the same station name within `stayNameNear`), and of that run the nearest one (the
        /// lower index on a tie). A stop 344 m before yours on the same street is not taken for yours, so the host's
        /// time at your stop (its own nearest call) binds; a loop still takes its first pass after the board.
        static func targetIndex(_ p: GeoPoint, name: String, in calls: [TrainRules.StayCall], from: Int) -> Int {
            let first: Int = OwnCalls.at(p, name: name, in: calls, from: from)
            guard first >= 0 else { return -1 }
            let key: String = TrainRules.stationKey(name)
            var best: Int = first
            var bestM: Double = Geo.metres(calls[first].p, p)
            var j: Int = first + 1
            while j < calls.count {
                let m: Double = Geo.metres(calls[j].p, p)
                let near: Bool = m <= TrainRules.stayNear
                let named: Bool = !key.isEmpty && m <= TrainRules.stayNameNear && TrainRules.stationKey(calls[j].name) == key
                guard near || named else { break }
                if m < bestM {
                    best = j
                    bestM = m
                }
                j += 1
            }
            return best
        }

        /// Rule 4 (K15, ride-4, live-20): the stop the vehicle really calls at, for every vehicle, the planned ride too.
        /// `cutAt` (S1c): the stop it ends at today when its calls were cut there (rule 2); not calling then says so.
        static func target(calls: [RideIn.Call]?, to legTo: StopRef, board: Int, offPlan: RideIn.OffPlan?,
                           cutAt: String? = nil) -> RideFrame.To {
            let planned: String = legTo.short
            guard let list = calls else {
                return RideFrame.To(name: legTo.name, short: legTo.short, spoken: legTo.spoken, key: legTo.key,
                                    calls: .unknown, index: nil, planned: planned, offPlan: false)
            }
            let p: GeoPoint = legTo.point ?? GeoPoint(lat: 0, lon: 0)
            let i: Int = legTo.point == nil ? -1 : targetIndex(p, name: legTo.name, in: stayCalls(list), from: board + 1)
            if i >= 0 {
                return RideFrame.To(name: legTo.name, short: legTo.short, spoken: legTo.spoken, key: legTo.key,
                                    calls: .yes, index: i, planned: planned, offPlan: false)
            }
            if let o = offPlan, o.callIndex > board, o.callIndex < list.count {
                return RideFrame.To(name: o.name, short: o.short, spoken: o.short, key: o.key,
                                    calls: .yes, index: o.callIndex, planned: planned, offPlan: true)
            }
            return RideFrame.To(name: legTo.name, short: legTo.short, spoken: legTo.spoken, key: legTo.key,
                                calls: .no, index: nil, planned: planned, offPlan: false, cutAt: cutAt)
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

        /// A ride's title by its kind (the planned ride's before a vehicle is known; S1c: a vehicle's own): Intercity,
        /// Sprinter or the line ("Train" without one) for a train; "Bus" for a replacement bus; "Tram 1", "Metro E",
        /// "Ferry F3" (the word alone without a line); "Bus <line>" ("Bus"). Android: `Ride.plannedTitle`.
        static func plannedTitle(line: String, kind: Kind) -> String {
            switch kind {
            case .train:
                if line.isEmpty { return "Train" }
                return line == "IC" ? "Intercity" : line == "SPR" ? "Sprinter" : line
            case .replacementBus:
                return "Bus"
            case .tram, .metro, .ferry, .bus:
                let word: String = kind == .tram ? "Tram" : kind == .metro ? "Metro" : kind == .ferry ? "Ferry" : "Bus"
                return line.isEmpty ? word : word + " " + line
            }
        }

        /// The lock screen's and the dock's titles and the kicker (INV-07, match-12, match-16c). S1c: a vehicle that
        /// ends before your stop today (`to.cutAt`) is "<title> · ends at <cut> today".
        static func titles(title: String, headsign: String, how: String, known: Bool, to: RideFrame.To,
                           legToShort: String, stayOnTo: String?, choosing: Int,
                           isTrain: Bool) -> (lock: String, dock: String, kicker: String?) {
            let notCalling: Bool = to.calls == .no && !to.offPlan
            let lock: String
            let dock: String
            if notCalling, let cut = to.cutAt {
                lock = cutTitle(title: title, cut: cut)
                dock = lock
            } else if notCalling {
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
                    kicker = checking(isTrain ? .train : .bus)
                } else {
                    kicker = "You’re on"
                }
            }
            return (lock, dock, kicker)
        }

        // MARK: the frame

        /// One snapshot into the ride frame, with the memory's Trust, Late and samples (reset on a new key), and the
        /// log lines of this step (INV-02 drops once per key, kind and owner; INV-03 once per key; the `ride truth`
        /// line). `newInput`: a new snapshot (a sample of the distance left and the stops passed are taken); false on a
        /// clock tick (the same snapshot at a later time). (S4) `a`: the stops passed per vehicle key (TCAlong); the
        /// samples are road metres only (INV-20: an impossible reading is dropped and logged once per key).
        static func frame(_ m: inout RideMemory, _ a: inout AlongMemory, _ r: RideIn, t: Double, once: inout Set<String>,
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
            let v: RideFrame.Vehicle = frameVehicle(r, key: vKey)
            let isTrain: Bool = v.kind == .train
            let label: String = Log.label(line: v.line, key: vKey)
            let full: [RideIn.Call]? = calls(r)
            if let c = r.calls, c.owner != vKey, once.insert("inv02calls|" + vKey + "|" + c.owner).inserted {
                logs.append(Log.ownerDrop(kind: "calls", owner: c.owner, vehicleKey: vKey))
            }
            let board: Int = full.map { boardIndex(calls: $0, from: r.leg.from, given: r.boardIndex) } ?? (r.boardIndex ?? 0)
            // (S1c) an NS "ends early" notice cuts the calls after its stop; rule 4 runs on what is left
            let (own, cutName) = cut(full, r, vehicleKey: vKey, board: board)
            let to: RideFrame.To = target(calls: own, to: r.leg.to, board: board, offPlan: r.offPlan, cutAt: cutName)
            let key: String = trustKey(legNo: r.legNo, vehicleKey: vKey, toKey: to.key)
            if key != m.key {
                m.key = key
                m.trust = RideEta.Trust()
                m.late = RideEta.Late()
                m.samples = []
                m.cross = []
                m.over = nil
                m.shown = nil
                m.reading = nil
            }
            let clean: [TimeIn] = Time.finite(r.times)
            let b = bind(clean, vehicleKey: vKey, plannedTripId: r.leg.plannedTripId, vehicleKnown: known,
                         isPlanned: planned, to: to, legToKey: r.leg.to.key)
            for (i, why) in b.dropped where once.insert("inv02|" + key + "|" + why.rawValue + "|" + clean[i].owner).inserted {
                logs.append(Log.ownerDrop(kind: why.rawValue, owner: clean[i].owner, vehicleKey: vKey))
            }
            let used: [TimeIn] = b.used.map { clean[$0] }
            let notCalling: Bool = to.calls == .no
            // the road counts only when it is this vehicle's (or its owner is not said); (S4) the frame's Trust and
            // samples take road metres only (INV-20, logs-6, ride-12, live-18)
            let roadOK: Bool = r.roadOwner == nil || r.roadOwner == vKey
            let along: Double? = roadOK ? finite(r.alongM) : nil
            var stops: [RideEta.Stop] = []
            if let e = r.etaStops, e.owner == vKey { stops = e.list }
            // (S4 review) every reading is timed by its fix (t - fixAge): a snapshot of an old fix is no new reading at t
            let tf: Double = Along.fixTime(fixAge: r.fixAge, t: t)
            if newInput, let x = along {
                if let bad = note(&m, t: t, fixT: tf, along: x, stops: stops, isTrain: isTrain),
                   once.insert("guard|INV-20|" + key).inserted {
                    logs.append("ride guard · INV-20 " + label + " · " + bad + " · dropped")
                }
            }

            var arrival: TimeView?
            var beaten: Double?
            if notCalling {
                arrival = nil
            } else if !known {
                // before a vehicle is known: the planned trip's own answers, else the planner's arrival
                var plan: [TimeIn] = []
                if let a = finite(r.leg.plannedArr) {
                    plan = [TimeIn(owner: r.leg.plannedTripId, stopKey: r.leg.to.key, at: a, scheduled: a, source: .plan,
                                   asOf: nil, origin: .planned)]
                }
                arrival = Time.view(used + plan, t: t, isTrain: isTrain)
            } else {
                let tr = trusted(&m, r, t: t, used: used, planned: planned, remaining: along, isTrain: isTrain,
                                 along: along, stops: stops)
                arrival = tr.view
                beaten = tr.beaten
            }
            m.used = arrival == nil ? [] : used

            let tt = titles(title: v.title, headsign: v.headsign, how: v.how, known: known, to: to,
                            legToShort: r.leg.to.short, stayOnTo: r.stayOnTo, choosing: r.choosing, isTrain: isTrain)
            // (S4, ride-14, F3) "km to go": the road, else the straight line, only from a good fix; a spike or a poorer
            // fix holds the last shown
            let shown: (metres: Int?, by: RideFrame.MetresBy?) = metresShown(&m, r, fixT: tf, along: along,
                                                                              isTrain: isTrain, newInput: newInput,
                                                                              notCalling: notCalling)
            // (S4) the rows by where the vehicle is; "Next" the first of them still to come (without rows: rule 9)
            let made = Along.rows(&a, r, vehicleKey: vKey, own: own, board: board, to: to, arrival: arrival, t: t)
            var next: RideFrame.Next?
            if let x = made {
                next = Along.next(of: x.rows)
            } else if !notCalling {
                next = nextStop(r, own: own, notCalling: false, vehicleKey: vKey, t: t)
            }
            var words: String?
            if notCalling {
                words = notCallingWords(to, isTrain: isTrain, stop: r.leg.to.short)
            } else if let b = beaten, arrival != nil {
                words = Along.beatenWords(b, tz: r.tz)
            }
            let f = RideFrame(key: key, legNo: r.legNo + 1, legCount: r.legCount, phase: r.phase, vehicle: v, known: known,
                              planned: planned, to: to, boardIndex: full == nil ? nil : board, arrival: arrival,
                              metres: shown.metres, distanceText: shown.metres.map { Project.distanceText($0) },
                              progress: progress(r, along: along, arrival: arrival, t: t), nextStop: next,
                              lockTitle: tt.lock, dockTitle: tt.dock, kicker: tt.kicker, words: words,
                              showChange: !notCalling && r.legNo + 1 < r.legCount, tz: r.tz, stops: made?.rows,
                              along: made?.along, metresBy: shown.by)
            m.frame = f
            if notCalling, once.insert("inv03|" + key).inserted {
                logs.append(Log.notCalling(label: label, stop: r.leg.to.short))
            }
            if let line = truth(&m, f, r: r, t: t, label: label) { logs.append(line) }
            return (f, logs)
        }

        /// Rule 6: the words when the vehicle doesn't call at your stop: "This train doesn’t stop at Eindhoven"; with a
        /// cut (S1c) "This train ends at 's-Hertogenbosch today".
        static func notCallingWords(_ to: RideFrame.To, isTrain: Bool, stop: String) -> String {
            if let c = to.cutAt { return cutWords(isTrain: isTrain, cut: c) }
            return OwnCalls.words(isTrain: isTrain, stop: stop)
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

        /// A new snapshot's road reading (S4, INV-20): checked against the last sample (`Along.implausible`); a
        /// dropped one adds no sample and is not noted by Late, and what was wrong is returned for the log. A kept one is
        /// noted by Late along its own stops (a new `passed` is a stop passed: the last two are kept for INV-21) and
        /// becomes a sample at most every 5 s; samples are kept `RideEta.speedWindow + 60` s (before `t`). (S4 review)
        /// The reading is timed by its fix, `fixT` (`Along.fixTime`).
        static func note(_ m: inout RideMemory, t: Double, fixT: Double, along x: Double, stops: [RideEta.Stop],
                         isTrain: Bool) -> String? {
            let cur = RideEta.Sample(t: fixT, remaining: x)
            let bad: String? = m.samples.last.flatMap { Along.implausible($0, cur, isTrain: isTrain) }
            if bad == nil {
                let due: Bool = m.samples.last.map { fixT - $0.t >= sampleEvery } ?? true
                if due { m.samples.append(cur) }
                if !stops.isEmpty {
                    let hit: Bool = crossesStop(m.late, cur, stops: stops)
                    m.late.note(cur, stops: stops)
                    if hit, let p = m.late.passed { m.cross = Array((m.cross + [p]).suffix(2)) }
                }
            }
            m.samples.removeAll { !(t - $0.t <= RideEta.speedWindow + 60) }
            return bad
        }

        /// (S4, INV-21) This note crosses a stop's mark (its metres + `RideEta.atStop`) by `RideEta.Late`'s own rule: a
        /// later reading, not further back than `backSlack`, within `crossGap` of the last. Two passes with the same
        /// lateness are two stops passed.
        static func crossesStop(_ late: RideEta.Late, _ cur: RideEta.Sample, stops: [RideEta.Stop]) -> Bool {
            guard let p = late.last, cur.t.isFinite, cur.remaining.isFinite, cur.t > p.t,
                  cur.remaining <= p.remaining + RideEta.backSlack else { return false }
            let r: Double = min(p.remaining, cur.remaining)
            guard cur.t - p.t <= RideEta.crossGap, p.remaining > r else { return false }
            return stops.contains { p.remaining > $0.remaining + RideEta.atStop && $0.remaining + RideEta.atStop >= r }
        }

        /// (S4, ride-14, F3) The metres shown ("km to go") and where from. A new snapshot's reading counts only from a
        /// fix at most 100 m rough and 60 s old (one with no accuracy or age said counts): the road when it is the
        /// vehicle's, else the straight line. It is shown unless it is a spike (`metresOK`). (S4 review) The last shown
        /// holds until a newer good reading replaces it (same Trust key; ride-14 "not updated": the ride GPS sends no fix
        /// while the vehicle stands, never hidden); readings are timed by their fix, `fixT`. Not calling: none shown
        /// (still noted).
        static func metresShown(_ m: inout RideMemory, _ r: RideIn, fixT: Double, along: Double?, isTrain: Bool,
                                newInput: Bool, notCalling: Bool) -> (metres: Int?, by: RideFrame.MetresBy?) {
            if newInput {
                let accOK: Bool = finite(r.fixAcc).map { $0 <= Along.fixAcc } ?? true
                let ageOK: Bool = finite(r.fixAge).map { $0 <= Along.fixAge } ?? true
                if accOK && ageOK, let x = along ?? finite(r.straightM) {
                    let by: RideFrame.MetresBy = along != nil ? .road : .straight
                    let cur = MetresReading(t: fixT, x: x, by: by)
                    let ok: Bool = metresOK(m, cur, isTrain: isTrain)
                    m.reading = cur
                    if ok { m.shown = MetresShown(t: fixT, metres: TC.Num.whole(x), by: by) }
                }
            }
            guard !notCalling, let s = m.shown else { return (nil, nil) }
            return (s.metres, s.by)
        }

        /// (S4, F3) A good "km to go" reading is shown unless it is a spike: implausible (the INV-20 rule) against both
        /// the reading before it and the last one shown, of the same kind (road or straight), or straight while road
        /// metres were shown in the last 60 s. A change of kind is shown otherwise.
        static func metresOK(_ m: RideMemory, _ cur: MetresReading, isTrain: Bool) -> Bool {
            // road metres shown in the last 60 s: a straight reading doesn't replace them (logs-6, ride-12)
            if cur.by == .straight, let s = m.shown, s.by == .road, cur.t - s.t <= Along.holdMetres { return false }
            var prev: [RideEta.Sample] = []
            if let p = m.reading, p.by == cur.by { prev.append(RideEta.Sample(t: p.t, remaining: p.x)) }
            if let p = m.shown, p.by == cur.by { prev.append(RideEta.Sample(t: p.t, remaining: Double(p.metres))) }
            if prev.isEmpty { return true }
            let c = RideEta.Sample(t: cur.t, remaining: cur.x)
            return prev.contains { Along.implausible($0, c, isTrain: isTrain) == nil }
        }

        /// Rule 6, a known vehicle: the frame's own `RideEta.Trust` over the bound inputs (live > late > timetable,
        /// physics only when impossible). The scheduled time is the bound non-plan one (on the planned ride with none
        /// and no live value: the planner's arrival, shown as `plan`). Lateness counts from 60 s; with less, a last
        /// live value lends its delay, shown as last live. Another vehicle with no time of its own at the target: nil.
        /// (S4, INV-21, live-1) Lateness seen at the last two stops passed at least the live delay + 120 s beats the live
        /// time (`beaten`: the live time beaten, for the words) until a newer live value agrees within 60 s.
        static func trusted(_ m: inout RideMemory, _ r: RideIn, t: Double, used: [TimeIn], planned: Bool,
                            remaining: Double?, isTrain: Bool, along: Double?,
                            stops: [RideEta.Stop]) -> (view: TimeView?, beaten: Double?) {
            let w = Time.winner(used, t: t, isTrain: isTrain)
            var liveIn: TimeIn? = w?.source == .live ? w?.input : nil
            let lastIn: TimeIn? = w?.source == .lastLive ? w?.input : nil
            let sIn: TimeIn? = scheduledArrival(used)
            var sched: Double? = sIn?.scheduled
            var sFeed: TimeIn.Feed? = sIn?.source
            if sched == nil, liveIn == nil, planned, let a = finite(r.leg.plannedArr) {
                sched = a
                sFeed = .plan
            }
            var lateness: Double? = along != nil && !stops.isEmpty ? m.late.lateness(stops: stops, now: t) : nil
            var beaten: TimeIn?
            if let li = liveIn, let s = sched {
                let delay: Double = (li.at ?? s) - s
                let asOf: Double = li.asOf ?? t
                let nowL: Double? = lateness ?? m.cross.last
                if Along.beats(m.cross, liveDelay: delay) {
                    m.over = m.over.map { max($0, asOf) } ?? asOf
                    beaten = li
                } else if let over = m.over {
                    if asOf > over, let l = nowL, abs(delay - l) <= Along.liveAgree {
                        m.over = nil
                    } else {
                        beaten = li
                    }
                }
                if beaten != nil {
                    liveIn = nil
                    lateness = nowL
                }
            }
            let live: Double? = liveIn?.at
            let observed: Bool = (lateness ?? -Double.infinity) >= RideEta.lateFrom
            var lentDelay: Double?
            if let x = lastIn, let a = x.at, let ref = x.scheduled ?? sched { lentDelay = a - ref }
            var fromLent: Bool = !observed && lentDelay != nil
            var late: Double? = observed ? lateness : (lentDelay ?? lateness)
            if beaten != nil {
                late = lateness
                fromLent = false
            }
            let speed: Double? = RideEta.speed(m.samples, now: t) ?? finite(r.speed)
            guard let p = m.trust.update(now: t, live: live, scheduled: sched, late: late, remaining: remaining, speed: speed,
                                         stopsLeft: max(0, r.stopsLeft ?? 0), isTrain: isTrain) else { return (nil, nil) }
            let view: TimeView = trustView(p, t: t, sched: sched, sFeed: sFeed, liveIn: liveIn, lastIn: lastIn,
                                           fromLent: fromLent)
            return (view, p.source == .live ? nil : beaten?.at)
        }

        /// Trust's pick as the frame's time view.
        static func trustView(_ p: RideEta.Pick, t: Double, sched: Double?, sFeed: TimeIn.Feed?, liveIn: TimeIn?,
                              lastIn: TimeIn?, fromLent: Bool) -> TimeView {
            let at: Int = TC.Num.whole(p.eta)
            let s: Int? = sched.map { TC.Num.whole($0) }
            let d: Int? = s.map { Time.delayMin(at: Double(at), scheduled: Double($0)) }
            switch p.source {
            case .live:
                let asOf: Double = liveIn?.asOf ?? t
                return TimeView(at: at, scheduled: s, source: .live, feed: liveIn?.source, asOf: TC.Num.whole(asOf),
                                ageS: TC.Num.whole(t - asOf), live: true, stale: false, delayMin: d,
                                label: Time.label(.live, d))
            case .late:
                if fromLent, let x = lastIn {
                    let stamp: Double? = x.asOf ?? x.fetchedAt
                    return TimeView(at: at, scheduled: s, source: .lastLive, feed: x.source, asOf: x.asOf.map { TC.Num.whole($0) },
                                    ageS: stamp.map { TC.Num.whole(t - $0) }, live: false, stale: true, delayMin: d,
                                    label: Time.label(.lastLive, d))
                }
                return TimeView(at: at, scheduled: s, source: .late, feed: nil, asOf: nil, ageS: nil, live: false, stale: false,
                                delayMin: d, label: Time.label(.late, d))
            case .timetable:
                let k: TimeView.Source = sFeed == .plan ? .plan : .timetable
                return TimeView(at: at, scheduled: s, source: k, feed: sFeed, asOf: nil, ageS: nil, live: false, stale: false,
                                delayMin: 0, label: Time.label(k, 0))
            case .physics:
                return TimeView(at: at, scheduled: s, source: .physics, feed: nil, asOf: nil, ageS: nil, live: false,
                                stale: false, delayMin: d, label: "")
            }
        }

        /// The bound scheduled arrival at the target: the newest answer's, an arrival before a departure, then input
        /// order; never the plan.
        static func scheduledArrival(_ xs: [TimeIn]) -> TimeIn? {
            var best: TimeIn?
            for x in xs where x.scheduled != nil && x.source != .plan && x.origin != .planned {
                guard let b = best else { best = x; continue }
                if x.kind == .arr && b.kind != .arr { best = x; continue }
                if x.kind != b.kind { continue }
                if (x.asOf ?? 0) > (b.asOf ?? 0) { best = x }
            }
            return best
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

        /// Rule 10 (ride-13): along the vehicle's own road when known; else the straight distance against where the leg
        /// began; else the clock between the leg's departure and the arrival. Rounded to 3 decimals.
        static func progress(_ r: RideIn, along: Double?, arrival: TimeView?, t: Double) -> Double? {
            var p: Double? = RideEta.progress(remaining: along, total: finite(r.roadM))
            if p == nil {
                if let s = finite(r.straightM), let s0 = finite(r.startStraightM), s0 > 0 {
                    p = TC.Num.clamp(1 - s / s0, 0, 1)
                } else if let a = arrival, let d = finite(r.leg.plannedDep), Double(a.at) - d > 0 {
                    p = TC.Num.clamp((t - d) / (Double(a.at) - d), 0, 1)
                }
            }
            return p.map { Double(TC.Num.whole($0 * 1000)) / 1000 }
        }

        /// Rule 12: `ride truth · leg 2/3 IC·0002 → Breda HH:MM live 40 s · was HH:MM` when the frame's arrival and the
        /// legacy one differ by 60 s or more (or one is missing), or the source changed; at most once a minute per key.
        /// The first frame of a key only notes its source.
        static func truth(_ m: inout RideMemory, _ f: RideFrame, r: RideIn, t: Double, label: String) -> String? {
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
            return Log.truth(f, was: was, label: label)
        }

        static func finite(_ x: Double?) -> Double? {
            guard let v = x, v.isFinite else { return nil }
            return v
        }
    }
}
