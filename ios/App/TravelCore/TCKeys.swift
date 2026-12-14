import Foundation

/// (S5, SPEC 4.11, 3.8) Trip identity that survives live times and a relaunch. A ride is known by its trip, its
/// scheduled departure and the stop it is boarded at (`RideKey`); a trip by its rides' keys (`TripKey`). The docked
/// trip changes only by your hand (take, by train, choose, take next, watch again, a switch, a clear) or a `restore`
/// (INV-23); an answer only refreshes its snapshot by key, or, missing it, asks for its own trip (`want`). The core
/// emits the `Memo` the host keeps for a relaunch. Android's twin is travelcore/Keys.kt.
extension TC {
    enum Keys {
        /// (S6b review) `told` keeps a ride's notice ids this long after its scheduled departure (the RideKey's seconds).
        static let toldKeep: Double = 86_400

        /// The scheduled departure in a notice id `dock.<kind>|<trip>|<dep>|<from>[|…]`; nil when that is not a number.
        static func toldDep(_ id: String) -> Int? {
            let parts = id.split(separator: "|", omittingEmptySubsequences: false)
            guard parts.count >= 4 else { return nil }
            return Int(parts[2])
        }

        /// (S6b review) At the start of every step but a restore, `told` drops the ids of rides whose scheduled departure
        /// is more than `toldKeep` before `t` (an id it cannot read stays): no notice of such a ride can come again, and
        /// the set (and the Memo) no longer grows with every ride. A restore takes the Memo's told as it is (INV-37). As
        /// Android's `Keys.pruneTold`.
        static func pruneTold(_ m: inout DockMemory, t: Double) {
            let keep: Set<String> = m.told.filter { id in
                guard let d = toldDep(id) else { return true }
                return !(Double(d) < t - toldKeep)
            }
            if keep.count != m.told.count { m.told = keep }
        }

        /// `trip|<scheduled departure, whole seconds cut toward zero>|from` (the live time never enters it).
        static func rideKey(trip: String, dep: Double, from: String) -> String {
            trip + "|" + String(Num.int(dep)) + "|" + from
        }

        static func rideKey(_ r: DoorTripIn.Ride) -> String {
            rideKey(trip: r.trip, dep: r.dep, from: r.from)
        }

        static func rideKey(_ r: TripSnap.Ride) -> String {
            rideKey(trip: r.trip, dep: Double(r.dep), from: r.from)
        }

        /// The rides' keys joined with "+": two itineraries sharing their first ride are two trips (plan-7).
        static func tripKey(rides: [String]) -> String {
            rides.joined(separator: "+")
        }

        static func tripKey(_ t: DoorTripIn) -> String {
            tripKey(rides: t.rides.map(rideKey))
        }

        /// The trip's rides as the log names them, `305·0001+IC·0002` (never a whole trip id).
        static func short(_ t: DoorTripIn) -> String {
            t.rides.map { Log.label(line: $0.line, key: $0.trip) }.joined(separator: "+")
        }

        static func short(_ t: TripSnap) -> String {
            t.rides.map { Log.label(line: $0.line, key: $0.trip) }.joined(separator: "+")
        }
    }

    /// A trip as the user and dock events carry it: its rides (trip id, line, the boarding stop id, the scheduled
    /// departure `dep`, the current departure `at`, live or not, and the scheduled arrival `arr`), the door start and end.
    struct DoorTripIn: Equatable, Sendable {
        struct Ride: Equatable, Sendable {
            var trip: String
            var line: String
            var kind: String?
            var from: String
            var dep: Double
            /// The current departure (live or scheduled); nil: `dep`.
            var at: Double?
            var arr: Double?

            init(trip: String, line: String = "", kind: String? = nil, from: String, dep: Double, at: Double? = nil,
                 arr: Double? = nil) {
                self.trip = trip
                self.line = line
                self.kind = kind
                self.from = from
                self.dep = dep
                self.at = at
                self.arr = arr
            }

            var current: Double { at ?? dep }
        }

        var rides: [Ride]
        /// The door start; nil: the first ride's current departure.
        var start: Double?
        /// The door end; nil: the last ride's arrival (else none).
        var end: Double?

        init(rides: [Ride], start: Double? = nil, end: Double? = nil) {
            self.rides = rides
            self.start = start
            self.end = end
        }

        var startAt: Double { start ?? rides.first?.current ?? 0 }
        var endAt: Double? { end ?? rides.last?.arr }
    }

    /// The docked trip as the core keeps it (and the Memo holds it): its key, its rides in whole seconds, start and end.
    struct TripSnap: Equatable, Sendable {
        struct Ride: Equatable, Sendable {
            var trip: String
            var line: String
            var from: String
            var dep: Int
            var at: Int
            var kind: String?
            var arr: Int?

            init(trip: String, line: String, from: String, dep: Int, at: Int, kind: String? = nil, arr: Int? = nil) {
                self.trip = trip
                self.line = line
                self.from = from
                self.dep = dep
                self.at = at
                self.kind = kind
                self.arr = arr
            }
        }

        var key: String
        var rides: [Ride]
        var start: Int
        var end: Int?

        init(key: String, rides: [Ride], start: Int, end: Int? = nil) {
            self.key = key
            self.rides = rides
            self.start = start
            self.end = end
        }

        /// The trip as kept: its numbers whole (`Num.whole`), its key.
        init(_ t: DoorTripIn) {
            key = Keys.tripKey(t)
            rides = t.rides.map {
                Ride(trip: $0.trip, line: $0.line, from: $0.from, dep: Num.int($0.dep), at: Num.whole($0.current),
                     kind: $0.kind, arr: $0.arr.map(Num.whole))
            }
            start = Num.whole(t.startAt)
            end = t.endAt.map(Num.whole)
        }
    }

    /// (S5) One answer the host has for the docked trip's way (Plan's or the dock's own look): its trips, the one it
    /// suggests (`best`, an index) and where it came from (`plan` writes the answer line).
    struct DockIn: Equatable, Sendable {
        var t: Double
        var tz: Int?
        var trips: [DoorTripIn]
        var best: Int?
        /// "plan" or "dock".
        var source: String
        /// (S6a) It carries trips: an answer (S5). Without trips (only a look) the answer part is skipped: the best,
        /// the answer line and the want stay as they were.
        var answer: Bool
        /// (S6a, SPEC 4.12) The dock's look at the docked trip; nil: none in this event.
        var look: DockLookIn?

        init(t: Double, tz: Int? = nil, trips: [DoorTripIn] = [], best: Int? = nil, source: String = "dock",
             answer: Bool = true, look: DockLookIn? = nil) {
            self.t = t
            self.tz = tz
            self.trips = trips
            self.best = best
            self.source = source
            self.answer = answer
            self.look = look
        }
    }

    /// (S5, SPEC 3.8) What the host kept for a relaunch, sent before any other event.
    struct RestoreIn: Equatable, Sendable {
        var t: Double
        var memo: Memo
        var tz: Int?

        init(t: Double, memo: Memo, tz: Int? = nil) {
            self.t = t
            self.memo = memo
            self.tz = tz
        }
    }

    /// (S5, SPEC 3.8) The little the core cannot rebuild from the next snapshot: the docked trip (key and snapshot,
    /// taken as planned or not), the reminded key, the itinerary's version and who planned each leg, the notices told
    /// and the guard lines logged for the current ride key.
    struct Memo: Equatable, Sendable {
        var tripKey: String?
        var snap: TripSnap?
        var planned: Bool
        var remind: String?
        var version: Int
        var plannedBy: [String]
        var told: [String]
        var once: [String]
        /// (S7, SPEC 3.8, 4.13) Once the itinerary holds legs: the legs, your latest version's legs, its version, the
        /// destination and the engine's offer, so a relaunch shows the same itinerary (none of them in the JSON before).
        var legs: [ItinLeg]
        var userLegs: [ItinLeg]
        var userVersion: Int
        var dest: String?
        var offer: ItinOffer?

        init(tripKey: String? = nil, snap: TripSnap? = nil, planned: Bool = false, remind: String? = nil, version: Int = 0,
             plannedBy: [String] = [], told: [String] = [], once: [String] = [], legs: [ItinLeg] = [],
             userLegs: [ItinLeg] = [], userVersion: Int = 0, dest: String? = nil, offer: ItinOffer? = nil) {
            self.tripKey = tripKey
            self.snap = snap
            self.planned = planned
            self.remind = remind
            self.version = version
            self.plannedBy = plannedBy
            self.told = told
            self.once = once
            self.legs = legs
            self.userLegs = userLegs
            self.userVersion = userVersion
            self.dest = dest
            self.offer = offer
        }
    }

    /// (S5) Something the core wants asked through the host's existing limiters: `tripAnswer` for the docked first
    /// ride (`rideKey`) when an answer lacks the docked trip (a via trip `tripsFrom` never asks).
    struct WantIn: Equatable, Sendable {
        var what: String
        var rideKey: String
    }

    /// (S5) The docked trip on the frame: `none` without a key, `planned` while taken as planned and more than 20 min
    /// before you leave, else `watching`; what the watch follows (`watchKey`: the docked key, else a Plan row tapped,
    /// else the answer's suggestion; never a chip).
    struct DockFrame: Equatable, Sendable {
        struct Row: Equatable, Sendable {
            var key: String
            var line: String
            var at: Int
        }

        var state: String
        var tripKey: String?
        var rides: [Row]?
        var dep: Int?
        var start: Int?
        var end: Int?
        var inAnswer: Bool?
        var remindKey: String?
        var watchKey: String?
        var selected: String?
        var tapped: String?
        var best: String?
        var told: [String]?
        /// (S6a, SPEC 4.12) The dock machine's part, only with a docked key and a look (nil otherwise): the
        /// departure, Reach's verdict, the at-stop bit, the permission, the board ask, the one primary step, the ring,
        /// the best fix (metres, its age, rough), moving toward the stop, the start gate's boarding vehicle, Take next.
        var departure: TimeView?
        var verdict: String?
        var atStop: Bool?
        var permission: String?
        var ask: String?
        var primary: String?
        var ring: DockRing?
        var metres: Int?
        var fixAge: Int?
        var rough: Bool?
        var toward: Bool?
        var boardingVehicle: Boarding?
        var next: String?
        /// (S6b, SPEC 4.12, INV-27) The one leave time (whole seconds) and its words ("Leave in 4 min"), with the part.
        var leaveAt: Int?
        var leaveWords: String?
    }

    /// (S5; S7 grows it) The itinerary's version (+1 for each new trip taken, S7: and for each edit) and who planned each
    /// leg. (S7, SPEC 4.13) Once the itinerary holds legs: the version you planned last, the destination, the legs
    /// (absolute numbers), `meant` (your latest version's rides, by leg number - 1: INV-30) and the engine's offer; nil
    /// before (the S5 shape).
    struct ItinFrame: Equatable, Sendable {
        var version: Int
        var plannedBy: [String]
        var userVersion: Int? = nil
        var dest: String? = nil
        var legs: [ItinLeg]? = nil
        var meant: [String]? = nil
        var offer: ItinOffer? = nil
    }

    /// (S5) The dock's memory: the docked trip and what the Memo holds, plus what the events rebuild (the answer's
    /// suggestion, a tap, a chip, whether the last answer held the docked key, the answer last logged, the last want per
    /// ride key, the time zone).
    struct DockMemory: Equatable, Sendable {
        var key: String?
        var snap: TripSnap?
        var planned = false
        var remind: String?
        var version = 0
        var plannedBy: [String] = []
        var told: Set<String> = []
        var best: String?
        var tapped: String?
        var selected: String?
        var inAnswer: Bool?
        /// The answer last logged: its number of trips and its suggestion.
        var answerN: Int?
        var answerBest: String?
        var answerLogged = false
        var wantAt: [String: Double] = [:]
        /// The last emitted (or restored) Memo.
        var memo: Memo?
        var tz: Int = 3600
        /// (S8a, LOW 7 of the S6b review) The docked key a tap just set and the tap's time, until its first look (never
        /// in the Memo).
        var seenKey: String?
        var seenAt: Double?
        /// (S6a) The last look and its time (never in the Memo), the at-stop bit, the (state, verdict, ask) last logged.
        var look: DockLookIn?
        var lookT: Double?
        var atStop = false
        var logged: DockLogged?
        /// (S7, SPEC 4.13) The itinerary's edits: the legs now, the legs of your latest version (`meant` is derived
        /// from them, INV-30) and its version, the destination, the engine's offer.
        var legs: [ItinLeg] = []
        var userLegs: [ItinLeg] = []
        var userVersion = 0
        var dest: String?
        var offer: ItinOffer?

        init() {}

        var isEmpty: Bool {
            key == nil && remind == nil && version == 0 && best == nil && tapped == nil && selected == nil
                && inAnswer == nil && told.isEmpty
        }
    }

    /// (S5) The dock's rules: the user's handoffs, an answer, a restore; the dock frame and the Memo.
    enum Dock {
        /// A Take more than 3 h ahead docks as planned (plan-10), watched from 20 min before you leave.
        static let far: Double = 10_800
        static let watchLead: Double = 1_200
        /// At most one `want` per ride key a minute.
        static let wantEvery: Double = 60

        /// The take-like members of a user event (each changes the docked key), in the order they are read.
        enum Take: String, CaseIterable {
            case take, byTrain, choose, takeNext, watchAgain, switchTo

            var verb: String {
                switch self {
                case .take: return "take"
                case .byTrain: return "by train"
                case .choose: return "choose"
                case .takeNext: return "take next"
                case .watchAgain: return "watch again"
                case .switchTo: return "switch"
                }
            }
        }

        /// (S8a, LOW finding 7 of the S6b review) The taps whose screen showed the leave time and the delay (not the
        /// dock's own switch), how long after the tap its first look still counts as that screen, and the notices it
        /// then holds back (they join `told` unposted, with a `ride dock · seen` line each).
        static let tapTakes: Set<Take> = [.take, .byTrain, .choose, .takeNext, .watchAgain]
        static let seenWindow: Double = 60
        static let seenKinds: Set<String> = ["timeToGo", "late", "early", "onTimeAgain"]

        static func take(_ u: UserIn) -> (Take, DoorTripIn)? {
            if let t = u.take { return (.take, t) }
            if let t = u.byTrain { return (.byTrain, t) }
            if let t = u.choose { return (.choose, t) }
            if let t = u.takeNext { return (.takeNext, t) }
            if let t = u.watchAgain { return (.watchAgain, t) }
            if let s = u.switchTo { return (.switchTo, s.to) }
            return nil
        }

        /// The user event holds an S5 member (else it is the S2a pick or the S2b hand).
        static func isS5(_ u: UserIn) -> Bool {
            take(u) != nil || u.remind != nil || u.chip != nil || u.select != nil || u.ask != nil || u.clear != nil
        }

        /// "HH:MM" of `t` rounded to the whole second first (`Num.round`), as Android's Keys.kt `hhmm`: x:59.5 s is the
        /// next minute on both platforms.
        static func hhmm(_ t: Double, _ tz: Int) -> String {
            Num.hhmm(Num.round(t), tz)
        }

        /// "HH:MM→HH:MM" (the start alone without an end).
        static func span(_ t: DoorTripIn, tz: Int) -> String {
            let s: String = hhmm(t.startAt, tz)
            guard let e = t.endAt else { return s }
            return s + "→" + hhmm(e, tz)
        }

        static func state(_ m: DockMemory, t: Double) -> String {
            guard m.key != nil, let sn = m.snap else { return "none" }
            if m.planned && t <= Double(sn.start) - watchLead { return "planned" }
            return "watching"
        }

        /// (S6a) What the watch follows: the docked key, else a Plan row tapped, else the answer's suggestion; while the
        /// dock is taken as planned and more than 20 min before you leave, not the docked key (tapped, else best; the
        /// carried-over S5 fix: a planned dock is not watched).
        static func watchKey(_ m: DockMemory, t: Double) -> String? {
            if DockRules.planned(m, t: t) { return m.tapped ?? m.best }
            return m.key ?? m.tapped ?? m.best
        }

        /// (S6a) The look goes (a key change, a clear, a restore): the at-stop bit and the last logged with it.
        static func dropLook(_ m: inout DockMemory) {
            m.look = nil
            m.lookT = nil
            m.atStop = false
            m.logged = nil
        }

        /// A user handoff. One `ride plan ·` line for a take-like, a remind, an ask, the clear of a docked trip.
        static func user(_ m: inout DockMemory, _ u: UserIn) -> [Effect] {
            let tz: Int = u.tz ?? m.tz
            if case let (k, tr)? = take(u) {
                let key: String = Keys.tripKey(tr)
                if key != m.key {
                    m.version += 1
                    dropLook(&m)
                }
                m.key = key
                m.snap = TripSnap(tr)
                m.planned = (tr.rides.first?.current ?? u.t) - u.t > far
                m.plannedBy = Array(repeating: "user", count: tr.rides.count)
                m.tapped = nil
                m.selected = nil
                m.inAnswer = nil
                // (S6a) the switch record is the dock's: "ride dock · switch <short> <span> · <why>"
                if k == .switchTo, let sw = u.switchTo {
                    return [.log(kind: .ride, line: "ride dock · switch " + Keys.short(tr) + " " + span(tr, tz: tz) + " · "
                                 + (sw.why.isEmpty ? "switched" : sw.why))]
                }
                return [.log(kind: .ride, line: "ride plan · " + k.verb + " " + Keys.short(tr) + " " + span(tr, tz: tz)
                             + " · docked as " + (m.planned ? "planned" : "watch"))]
            }
            if let tr = u.remind {
                m.remind = Keys.tripKey(tr)
                return [.log(kind: .ride, line: "ride plan · remind " + Keys.short(tr) + " " + span(tr, tz: tz))]
            }
            if let c = u.chip {
                m.selected = c
                return []
            }
            if let k = u.select {
                m.tapped = k
                return []
            }
            if let a = u.ask {
                let what: String
                switch a.mode {
                case "leave": what = "leave " + hhmm(a.at ?? u.t, tz)
                case "arrive": what = "arrive by " + hhmm(a.at ?? u.t, tz)
                default: what = "now"
                }
                m.answerLogged = false
                m.answerN = nil
                m.answerBest = nil
                return [.log(kind: .ride, line: "ride plan · ask " + what)]
            }
            if let why = u.clear {
                guard m.key != nil, let sn = m.snap else { return [] }
                let line: String = "ride plan · clear " + Keys.short(sn) + " · " + (why.isEmpty ? "cleared" : why)
                dropLook(&m)
                m.key = nil
                m.snap = nil
                m.planned = false
                m.inAnswer = nil
                return [.log(kind: .ride, line: line)]
            }
            return []
        }

        /// "ride plan · answer 7 trips · best <line>·0001 <HH:MM>" ("answer no trips"; without a suggestion "answer 7 trips").
        static func answerLine(_ trips: [DoorTripIn], best: Int?, tz: Int) -> String {
            let n: Int = trips.count
            if n == 0 { return "ride plan · answer no trips" }
            let word: String = n == 1 ? "trip" : "trips"
            guard let b = best else { return "ride plan · answer " + String(n) + " " + word }
            return "ride plan · answer " + String(n) + " " + word + " · best " + Keys.short(trips[b]) + " "
                + hhmm(trips[b].startAt, tz)
        }

        /// One answer: the suggestion; Plan's answer line when it differs from the last logged; the docked trip's
        /// snapshot refreshed by key, or kept with a `want` for its own trip (at most once a minute per ride key).
        /// Never a key change (INV-23).
        static func dock(_ m: inout DockMemory, _ d: DockIn) -> [Effect] {
            var out: [Effect] = []
            let tz: Int = d.tz ?? m.tz
            m.tz = tz
            // (S6a) a look with no trips is not an answer: the best, the answer line and the want stay as they were
            if let lk = d.look, m.key != nil {
                m.look = lk
                m.lookT = d.t
            }
            guard d.answer else { return [] }
            let keys: [String] = d.trips.map(Keys.tripKey)
            var bi: Int? = d.best
            if let b = bi, b < 0 || b >= d.trips.count { bi = nil }
            m.best = bi.map { keys[$0] }
            if d.source == "plan" {
                if !m.answerLogged || m.answerN != d.trips.count || m.answerBest != m.best {
                    m.answerLogged = true
                    m.answerN = d.trips.count
                    m.answerBest = m.best
                    out.append(.log(kind: .ride, line: answerLine(d.trips, best: bi, tz: tz)))
                }
            }
            if let k = m.key, let sn = m.snap {
                if let i = keys.firstIndex(of: k) {
                    m.snap = TripSnap(d.trips[i])
                    m.inAnswer = true
                } else {
                    m.inAnswer = false
                    if let first = sn.rides.first {
                        let rk: String = Keys.rideKey(first)
                        if let last = m.wantAt[rk], d.t - last < wantEvery {
                            // asked within the minute
                        } else {
                            m.wantAt[rk] = d.t
                            out.append(.want(WantIn(what: "tripAnswer", rideKey: rk)))
                        }
                    }
                }
            }
            return out
        }

        /// A relaunch: the memories from the Memo, its guard lines into `once`; one `ride restore ·` line.
        static func restore(_ m: inout DockMemory, once: inout Set<String>, _ r: RestoreIn) -> [Effect] {
            let mm: Memo = r.memo
            if let tz = r.tz { m.tz = tz }
            m.key = mm.tripKey
            m.snap = mm.tripKey != nil ? mm.snap : nil
            m.planned = mm.planned
            m.remind = mm.remind
            m.version = mm.version
            m.plannedBy = mm.plannedBy
            m.told = Set(mm.told)
            Itinerary.clear(&m)
            if !mm.legs.isEmpty {
                m.legs = mm.legs
                m.userLegs = mm.userLegs
                m.userVersion = mm.userVersion
                m.dest = mm.dest
                m.offer = mm.offer
            }
            dropLook(&m)
            for x in mm.once { once.insert(x) }
            return [.log(kind: .ride, line: restoreLine(m))]
        }

        static func restoreLine(_ m: DockMemory) -> String {
            let name: String = m.key != nil ? m.snap.map(Keys.short) ?? "none" : "none"
            return "ride restore · " + name + " v" + String(m.version) + " · " + String(m.told.count) + " told"
        }

        /// The dock frame; nil while the memory holds nothing.
        static func frame(_ m: DockMemory, t: Double, start: StartFrame? = nil) -> DockFrame? {
            guard !m.isEmpty else { return nil }
            var f = DockFrame(state: state(m, t: t))
            if let k = m.key, let sn = m.snap {
                f.tripKey = k
                f.rides = sn.rides.map { DockFrame.Row(key: Keys.rideKey($0), line: $0.line, at: $0.at) }
                f.dep = sn.rides.first?.at
                f.start = sn.start
                f.end = sn.end
                f.inAnswer = m.inAnswer
            }
            f.remindKey = m.remind
            f.watchKey = watchKey(m, t: t)
            f.selected = m.selected
            f.tapped = m.tapped
            f.best = m.best
            if !m.told.isEmpty { f.told = m.told.sorted(by: Num.bytesLess) }
            // (S6a) the dock machine's part, with a docked key and a look
            if let p = DockRules.part(m, t: t, start: start) { DockRules.apply(p, to: &f) }
            return f
        }

        static func itinerary(_ m: DockMemory) -> ItinFrame {
            Itinerary.frame(m)
        }

        /// The Memo of the memory; `once` holds the guard lines of the current ride key (`guard|INV-xx|<ride key>`).
        static func memo(_ m: DockMemory, once: Set<String>, rideKey: String?) -> Memo {
            var g: [String] = []
            if let rk = rideKey {
                g = once.filter { x in
                    guard x.hasPrefix("guard|") else { return false }
                    let parts = x.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
                    return parts.count == 3 && String(parts[2]) == rk
                }.sorted(by: Num.bytesLess)
            }
            var mo = Memo(tripKey: m.key, snap: m.key != nil ? m.snap : nil, planned: m.planned, remind: m.remind,
                          version: m.version, plannedBy: m.plannedBy, told: m.told.sorted(by: Num.bytesLess), once: g)
            if !m.legs.isEmpty {
                mo.legs = m.legs
                mo.userLegs = m.userLegs
                mo.userVersion = m.userVersion
                mo.dest = m.dest
                mo.offer = m.offer
            }
            return mo
        }

        // MARK: invariants (INV-22, 23, 24, 37)

        /// The S5 lines of a step.
        static func lines(_ effects: [Effect]) -> [Int] {
            effects.indices.filter { i in
                if case .log(_, let l) = effects[i] {
                    return l.hasPrefix("ride plan ·") || l.hasPrefix("ride restore ·") || l.hasPrefix("ride dock · switch ")
                }
                return false
            }
        }

        /// (lo, hi): the S5 lines this step must write.
        static func linesNeeded(_ e: Event, prev: DockFrame?) -> (Int, Int) {
            switch e {
            case .restore: return (1, 1)
            case .dock: return (0, 1)
            case .user(let u):
                if take(u) != nil || u.remind != nil || u.ask != nil { return (1, 1) }
                if u.clear != nil {
                    let n: Int = prev?.tripKey != nil ? 1 : 0
                    return (n, n)
                }
                return (0, 0)
            default: return (0, 0)
            }
        }

        /// The S5 invariants on a step, in the order 22, 23, 24, 37. `prev`: the dock frame before the step.
        static func check(prev: DockFrame?, prevItin: ItinFrame?, frame: Frame, event e: Event,
                          effects: [Effect]) -> [Violation] {
            var found: [Violation] = []
            let fd: DockFrame? = frame.dock
            let pk: String? = prev?.tripKey, nk: String? = fd?.tripKey
            var u: UserIn?
            if case .user(let x) = e { u = x }
            let tk: (Take, DoorTripIn)? = u.flatMap(take)
            if case let (_, tr)? = tk {
                let want: String = Keys.tripKey(tr)
                if nk != want {
                    found.append(Violation(inv: "INV-22", key: want, detail: "docked " + (nk ?? "none") + ", not the tapped trip"))
                }
            } else if let tr = u?.remind {
                let want: String = Keys.tripKey(tr)
                if fd?.remindKey != want {
                    found.append(Violation(inv: "INV-22", key: want,
                                           detail: "reminded " + (fd?.remindKey ?? "none") + ", not the tapped trip"))
                }
            } else if let c = u?.chip {
                if fd?.watchKey != prev?.watchKey || nk != pk {
                    found.append(Violation(inv: "INV-22", key: c, detail: "a chip moved the watch to " + (fd?.watchKey ?? "none")))
                }
            }
            var allowed = false
            if case .restore = e { allowed = true }
            if tk != nil || u?.clear != nil { allowed = true }
            if nk != pk && !allowed {
                found.append(Violation(inv: "INV-23", key: pk ?? "", detail: "docked key moved to " + (nk ?? "none") + " without a take"))
            }
            let (lo, hi) = linesNeeded(e, prev: prev)
            let n: Int = lines(effects).count
            if n < lo || n > hi {
                found.append(Violation(inv: "INV-24", key: nk ?? pk ?? "",
                                       detail: String(n) + " plan lines, want " + (lo == hi ? String(lo) : String(lo) + "-" + String(hi))))
            }
            if case .restore(let r) = e {
                let mm: Memo = r.memo
                let it: ItinFrame? = frame.itinerary
                if nk != mm.tripKey || (it?.version ?? 0) != mm.version || (it?.plannedBy ?? []) != mm.plannedBy
                    || (fd?.told ?? []) != mm.told.sorted(by: Num.bytesLess) {
                    found.append(Violation(inv: "INV-37", key: mm.tripKey ?? "", detail: "restored frame differs from the memo"))
                }
            }
            let told: Set<String> = Set(fd?.told ?? [])
            for x in effects {
                if case .notice(let id, _, _, _) = x, told.contains(id) {
                    found.append(Violation(inv: "INV-37", key: id, detail: "notice " + id + " told before"))
                    break
                }
            }
            return found
        }

        /// The release repairs (removals or the previous values, SPEC 2.5) of the frame and the effects.
        static func repair(prev: DockFrame?, frame: Frame, event e: Event, effects: [Effect],
                           found: [Violation]) -> (frame: Frame, effects: [Effect]) {
            var x: Frame = frame
            var eff: [Effect] = effects
            for v in found {
                switch v.inv {
                case "INV-22":
                    guard case .user(let u) = e else { break }
                    var d: DockFrame = x.dock ?? DockFrame(state: "none")
                    if u.chip != nil {
                        d.watchKey = prev?.watchKey
                        d.tripKey = prev?.tripKey
                    } else if u.remind != nil {
                        d.remindKey = v.key
                    } else {
                        d.tripKey = v.key
                        d.watchKey = v.key
                    }
                    x.dock = d
                case "INV-23":
                    var d: DockFrame = x.dock ?? DockFrame(state: "none")
                    d.tripKey = prev?.tripKey
                    d.rides = prev?.rides
                    d.dep = prev?.dep
                    d.start = prev?.start
                    d.end = prev?.end
                    d.watchKey = prev?.watchKey
                    d.state = prev?.state ?? d.state
                    x.dock = d
                case "INV-24":
                    let idx: [Int] = lines(eff)
                    let (lo, hi) = linesNeeded(e, prev: prev)
                    if idx.count > hi {
                        let drop: Set<Int> = Set(idx[hi...])
                        eff = eff.indices.filter { !drop.contains($0) }.map { eff[$0] }
                    } else if idx.count < lo {
                        eff.append(.log(kind: .ride, line: missingLine(e, x)))
                    }
                case "INV-37":
                    if case .restore(let r) = e, v.key == (r.memo.tripKey ?? "") {
                        let mm: Memo = r.memo
                        var d: DockFrame = x.dock ?? DockFrame(state: "none")
                        d.tripKey = mm.tripKey
                        d.told = mm.told.isEmpty ? nil : mm.told.sorted(by: Num.bytesLess)
                        x.dock = d
                        x.itinerary = ItinFrame(version: mm.version, plannedBy: mm.plannedBy)
                    }
                    let told: Set<String> = Set(x.dock?.told ?? [])
                    eff = eff.filter { f in
                        if case .notice(let id, _, _, _) = f { return !told.contains(id) }
                        return true
                    }
                default:
                    break
                }
            }
            return (x, eff)
        }

        /// The line INV-24 adds when a decision wrote none.
        static func missingLine(_ e: Event, _ frame: Frame) -> String {
            if case .restore = e {
                let v: Int = frame.itinerary?.version ?? 0
                let n: Int = frame.dock?.told?.count ?? 0
                return "ride restore · " + (frame.dock?.tripKey ?? "none") + " v" + String(v) + " · " + String(n) + " told"
            }
            guard case .user(let u) = e else { return "ride plan · clear" }
            if case let (k, _)? = take(u) { return "ride plan · " + k.verb }
            if u.remind != nil { return "ride plan · remind" }
            if u.ask != nil { return "ride plan · ask" }
            return "ride plan · clear"
        }
    }
}
