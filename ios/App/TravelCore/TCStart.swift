import Foundation

extension TC {
    /// One matcher look before boarding (SPEC 4.6), as the `match …` log line prints it: where it looked, how you move,
    /// whether the place's own rule (`WaitStart` looks, Go's confirm, the region's count) would start the best now, the
    /// ride watched for you, the rides just ended, and each candidate with its own evidence. No coordinates: only keys,
    /// lines, ages in seconds and metres.
    struct LookIn: Equatable, Sendable {
        /// How a candidate fits you: its own GPS, its live times, its timetable, or your speed alone.
        enum Evidence: String, Equatable, Sendable {
            case gps, live, timetable, speed
        }

        /// The ride watched or docked for you, with its `DueLeft` verdict (`toCome|mayBeLate|left`).
        struct Watched: Equatable, Sendable {
            var rideKey: String
            var line: String
            var verdict: String

            init(rideKey: String, line: String = "", verdict: String) {
                self.rideKey = rideKey
                self.line = line
                self.verdict = verdict
            }
        }

        /// One vehicle the look found, judged on its own evidence (its own GPS age, never the last shared look's).
        struct Candidate: Equatable, Sendable {
            var key: String
            var line: String
            var kind: Kind
            var evidence: Evidence
            /// s off its times (the matcher's cost); nil: not known.
            var costS: Double?
            /// Why it does not fit you ("off its path 311 m"); nil: it fits.
            var fail: String?
            /// s: the age of its own GPS fix in this look's judgement; nil: no position of its own with an age (an NS
            /// position stamped at fetch time, a Belgian train): never E3 (live-14).
            var gpsAgeS: Double?
            var movesWithYou: Bool
            var onYourRoad: Bool
            var planned: Bool
            var docked: Bool
            var nearStop: Bool
            /// Whether its own calls reach the leg's target stop (`OwnCalls.at`): `yes|no|unknown`.
            var callsAtTarget: RideFrame.Calls
            var source: String

            init(key: String, line: String, kind: Kind, evidence: Evidence, costS: Double? = nil, fail: String? = nil,
                 gpsAgeS: Double? = nil, movesWithYou: Bool = false, onYourRoad: Bool = false, planned: Bool = false,
                 docked: Bool = false, nearStop: Bool = false, callsAtTarget: RideFrame.Calls = .unknown,
                 source: String = "") {
                self.key = key
                self.line = line
                self.kind = kind
                self.evidence = evidence
                self.costS = costS
                self.fail = fail
                self.gpsAgeS = gpsAgeS
                self.movesWithYou = movesWithYou
                self.onYourRoad = onYourRoad
                self.planned = planned
                self.docked = docked
                self.nearStop = nearStop
                self.callsAtTarget = callsAtTarget
                self.source = source
            }
        }

        var t: Double
        var tz: Int
        /// `board|confirm|detect|home|wait|region|line|nextLeg`.
        var place: String
        var movingMps: Double
        var movingS: Double
        /// m: the accuracy of your fixes when only rough ones came (nil: good fixes).
        var roughAcc: Double?
        /// The place's own rule would start the best now (`WaitStart` said start, Go's confirm agreed, the region's
        /// count is reached).
        var ready: Bool
        var watched: Watched?
        var justEnded: [String]
        /// `TimetableStart.allowed` for the planned ride.
        var timetableAllowed: Bool
        /// The leg's target stop key (rule 5's equivalence).
        var target: String?
        var candidates: [Candidate]
        /// The one the place's own rule would start now (`WaitStart`'s start, Go's confirmed guess, the dock's held ride,
        /// the home's find); nil: the place names none of its own. When it is another fitting row than the gate's best,
        /// the two disagree, so that row joins the tie (`Start.tied`): the gate asks, and rule 5 settles an unanswered
        /// ask at the 3rd look (the planned or docked row, U4) instead of never starting or starting the other one.
        var pick: String?

        init(t: Double, tz: Int = 3600, place: String, movingMps: Double = 0, movingS: Double = 0,
             roughAcc: Double? = nil, ready: Bool = false, watched: Watched? = nil, justEnded: [String] = [],
             timetableAllowed: Bool = false, target: String? = nil, candidates: [Candidate] = [], pick: String? = nil) {
            self.t = t
            self.tz = tz
            self.place = place
            self.movingMps = movingMps
            self.movingS = movingS
            self.roughAcc = roughAcc
            self.ready = ready
            self.watched = watched
            self.justEnded = justEnded
            self.timetableAllowed = timetableAllowed
            self.target = target
            self.candidates = candidates
            self.pick = pick
        }
    }

    /// What the host's start path did with a `startRide` (SPEC 4.6 rule 6): started (`refused` nil), or why not ("a
    /// long way round", "you just ended a ride on it", …).
    struct StartResultIn: Equatable, Sendable {
        var t: Double
        var key: String
        var refused: String?

        init(t: Double, key: String, refused: String? = nil) {
            self.t = t
            self.key = key
            self.refused = refused
        }
    }

    /// (S2a: the answer to "Which one?"; S2b adds the by-hand starts) What you did on a screen.
    struct UserIn: Equatable, Sendable {
        /// (S2b, rule 8) A start by hand from a row ("I'm on it", "Yes, I'm on it", a row of the list, the chosen page,
        /// the map's card, a ride's own pick): the row's vehicle or ride, whether that vehicle is near you, and how far
        /// you are from the row's first stop.
        struct Hand: Equatable, Sendable {
            /// The row's vehicle (or the planned ride's trip when no vehicle is known).
            var key: String
            var line: String
            var kind: Kind
            /// Its vehicle is near you (seen with you, standing with it at its stop, its bus within `BoardAsk`'s own-near
            /// radius, one you tapped right with you) or a ride runs already: never asked first.
            var near: Bool
            /// m: you from the row's first stop; nil: not known (never asked first).
            var metresToStop: Double?
            /// "Start anyway" said to the ask (it counts only when the gate made that ask for this key before).
            var sure: Bool

            init(key: String, line: String = "", kind: Kind = .bus, near: Bool, metresToStop: Double? = nil,
                 sure: Bool = false) {
                self.key = key
                self.line = line
                self.kind = kind
                self.near = near
                self.metresToStop = metresToStop
                self.sure = sure
            }
        }

        /// (S5) A switch of the docked trip by the host's own rule (the docked one really left, `DockHold.follows`), and why.
        struct Switch: Equatable, Sendable {
            var to: DoorTripIn
            var why: String
        }

        /// (S5) A question to the planner: `now`, `leave` at a time or `arrive` by a time.
        struct Ask: Equatable, Sendable {
            var mode: String
            var at: Double?
        }

        var t: Double
        /// The vehicle you picked.
        var pick: String?
        /// (S2b) A start by hand (rule 8); nil: the answer to the gate's "Which one?" (`pick`).
        var hand: Hand?
        /// (S5, SPEC 4.11) The handoffs that dock a trip by its TripKey (one per event): Take, By train, a choice from
        /// the dock or the stop's departures, Take next, Watch again, a switch (INV-22, 23).
        var take: DoorTripIn?
        var byTrain: DoorTripIn?
        var choose: DoorTripIn?
        var takeNext: DoorTripIn?
        var watchAgain: DoorTripIn?
        var switchTo: Switch?
        /// (S5) Remind me on a trip: the reminded key (the docked trip unchanged).
        var remind: DoorTripIn?
        /// (S5, dock-9) A time chip on the chosen page: the page only, never the watch nor the docked key.
        var chip: String?
        /// (S5, plan-11) A Plan row tapped while nothing is docked: the watch follows it.
        var select: String?
        /// (S5, plan-18) A question to the planner.
        var ask: Ask?
        /// (S5) The docked trip let go (× in the dock, a close), and why.
        var clear: String?
        /// (S5) The local offset for the `ride plan ·` lines; nil: the last one known.
        var tz: Int?

        init(t: Double, pick: String? = nil, hand: Hand? = nil, take: DoorTripIn? = nil, byTrain: DoorTripIn? = nil,
             choose: DoorTripIn? = nil, takeNext: DoorTripIn? = nil, watchAgain: DoorTripIn? = nil, switchTo: Switch? = nil,
             remind: DoorTripIn? = nil, chip: String? = nil, select: String? = nil, ask: Ask? = nil, clear: String? = nil,
             tz: Int? = nil) {
            self.t = t
            self.pick = pick
            self.hand = hand
            self.take = take
            self.byTrain = byTrain
            self.choose = choose
            self.takeNext = takeNext
            self.watchAgain = watchAgain
            self.switchTo = switchTo
            self.remind = remind
            self.chip = chip
            self.select = select
            self.ask = ask
            self.clear = clear
            self.tz = tz
        }
    }

    /// "Which one?": the rows in the order rule 4 gives them; `loud`: also a heads-up notification (rule 5.3), never the
    /// alarm.
    struct AskIn: Equatable, Sendable {
        var rows: [String]
        var loud: Bool
        var why: String
    }

    /// The start gate's part of the frame (SPEC 4.6).
    struct StartFrame: Equatable, Sendable {
        enum Decision: String, Equatable, Sendable {
            case start, ask, wait, refuse
        }

        var place: String
        /// The best candidate's key after the refusals and the GPS rule; nil: none left.
        var best: String?
        /// Its evidence level, 0-3 (E0-E3).
        var level: Int?
        /// The keys tied with the best (rule 3), the best first; empty: no tie.
        var tie: [String]
        /// Looks in a row with this best (or tied set), ready, at vehicle speed, not refused (rule 5).
        var looks: Int
        var decision: Decision
        /// The key the decision names (start, refuse); nil for ask and wait.
        var key: String?
        var why: String
        /// The open ask ("Which one?"), loud once rule 5.3 holds; nil: none.
        var ask: AskIn?
        /// A start's `allowLongWayRefusal` (rule 6); false for every other decision.
        var longWay: Bool = false
        /// (S2b, rule 7) The vehicle "boarding" names: the best candidate at E2 or higher near the stop; nil: none (speed
        /// alone is "moving" with the pick ask, never "boarding"). A hand or pick step keeps the last look's.
        var boardingVehicle: Boarding?
    }

    /// (S2b, rule 7) The vehicle "boarding" names, as the look has it.
    struct Boarding: Equatable, Sendable {
        var key: String
        var line: String
        var kind: Kind
        /// Its evidence level (2 or 3).
        var level: Int
    }

    /// (S2b, rule 7) What the dock shows before boarding: "boarding" with the vehicle's name, "moving" with the pick ask
    /// ("Are you on a bus or train?", never the planned line), or nothing.
    struct Board: Equatable, Sendable {
        enum Mode: String, Equatable, Sendable {
            case boarding, moving, none
        }

        var state: Mode
        /// nil for `none`.
        var title: String?
    }

    /// The start gate's memory: the run of looks, the open ask, what was started or refused, the logged lines.
    struct StartMemory: Equatable {
        /// The last look (INV-09/10/38 read it), and the frame it gave.
        var last: LookIn?
        var frame: StartFrame?
        /// The run's identity: the best's key, or the tied keys sorted, joined by "|".
        var run: String = ""
        var looks: Int = 0
        /// The ask open now, and when a loud one was last emitted.
        var ask: AskIn?
        var loudAt: Double?
        /// The last `startRide` emitted (key and flag) not refused since; nil: none.
        var started: String?
        var startedFlag: Bool = false
        /// Refusals by the host per key ("a long way round").
        var refused: [String: Int] = [:]
        /// A pick answered the ask (S2a, `user`): that key, while it is still one of the looks' rows. (S2b) A start by hand
        /// is one.
        var picked: String?
        /// (S2b, rule 8) The keys the far-start ask ("Start anyway?") was made for and not started since.
        var farAsked: Set<String> = []
    }

    /// The start gate before boarding (SPEC 4.6 rules 1-6 and 9; S2b adds 7, 8 and 10): evidence levels, the hard
    /// refusals, GPS over timetable, the tie, who may start, liveness with U4's default and the loud ask, the long-way
    /// flag. Android's twin is travelcore/Start.kt.
    enum Start {
        /// s: a candidate's own GPS fix at most this old, moving with you, is E3 (`WaitStart.gpsFresh`).
        static let gpsFresh: Double = 90
        /// m: a bus is never started on fixes rougher than this (the night fixes).
        static let roughMax: Double = 300
        /// s: two candidates of the same kind and level this close in cost are a tie.
        static let tieS: Double = 20
        /// Looks in a row before liveness starts (INV-10).
        static let liveLooks: Int = 3
        /// s: a loud ask at most this often (INV-38).
        static let loudEvery: Double = 60
        /// m/s and s: at vehicle speed (`WaitStart.vehicleSpeed`, `WaitStart.movingFor`).
        static let vehicleSpeed: Double = 6
        static let movingFor: Double = 30

        // MARK: evidence (the `evidence` vectors)

        /// E3: its own GPS, at most 90 s old in its own judgement, moving with you. E2: its live times fit and it is
        /// on your road (a position with no age of its own counts as live at most). E1: its timetable fits and it is on
        /// your road. E0: anything else (speed only).
        static func level(_ c: LookIn.Candidate) -> Int {
            switch c.evidence {
            case .gps:
                if let a = c.gpsAgeS, a.isFinite, a <= gpsFresh, c.movesWithYou { return 3 }
                return c.onYourRoad ? 2 : 0
            case .live:
                return c.onYourRoad ? 2 : 0
            case .timetable:
                return c.onYourRoad ? 1 : 0
            case .speed:
                return 0
            }
        }

        /// A bus (or a rail-replacement bus): never started on rough fixes.
        static func isBus(_ k: Kind) -> Bool {
            k == .bus || k == .replacementBus
        }

        /// Rule 1: why `c` is refused outright (a ride just ended on it; a bus on fixes rougher than 300 m), else nil.
        static func hardRefusal(_ c: LookIn.Candidate, _ l: LookIn) -> String? {
            if l.justEnded.contains(c.key) { return "you just ended a ride on it" }
            if isBus(c.kind), let a = l.roughAcc, a > roughMax { return "a bus on rough fixes ±" + String(TC.Num.whole(a)) + " m" }
            return nil
        }

        // MARK: filter (the `filter` vectors)

        /// Rules 1-2: the candidates left after the hard refusals and the ones that do not fit (`fail`), and with an E3
        /// among them, without the E1 and E0 ones (GPS over timetable, logs-17, match-9).
        static func filter(_ l: LookIn) -> [LookIn.Candidate] {
            let fit: [LookIn.Candidate] = l.candidates.filter { $0.fail == nil && hardRefusal($0, l) == nil }
            guard fit.contains(where: { level($0) == 3 }) else { return fit }
            return fit.filter { level($0) >= 2 }
        }

        /// The best first: evidence level, then cost (unknown last), then the key bytewise.
        static func ranked(_ cs: [LookIn.Candidate]) -> [LookIn.Candidate] {
            cs.sorted { a, b in
                let la: Int = level(a), lb: Int = level(b)
                if la != lb { return la > lb }
                let ca: Double = a.costS ?? .infinity, cb: Double = b.costS ?? .infinity
                if ca != cb { return ca < cb }
                return TC.Num.bytesLess(a.key, b.key)
            }
        }

        // MARK: tie (the `tie` vectors)

        /// Rule 3: the candidates tied with the best (the best included, the best first): the same kind and evidence
        /// level, costs within 20 s (two unknown costs tie). Fewer than two: no tie. E3 against E2 is never a tie.
        static func tie(_ ranked: [LookIn.Candidate]) -> [LookIn.Candidate] {
            guard let b = ranked.first else { return [] }
            let lb: Int = level(b)
            let tied: [LookIn.Candidate] = ranked.filter { c in
                guard c.kind == b.kind, level(c) == lb else { return false }
                if c.key == b.key { return true }
                switch (c.costS, b.costS) {
                case let (x?, y?): return abs(x - y) <= tieS
                case (nil, nil): return true
                default: return false
                }
            }
            return tied.count >= 2 ? tied : []
        }

        /// The place's own pick (`LookIn.pick`) among the look's candidates; nil when none is given or it is not there.
        static func pickOf(_ l: LookIn) -> LookIn.Candidate? {
            guard let p = l.pick else { return nil }
            return l.candidates.first { $0.key == p }
        }

        /// Rule 5's ready: the place's own rule said start (`l.ready`) for its pick, and that pick fits you (`fail` nil)
        /// and is not refused outright (rule 1): a yes for a refused or unfit pick is no yes. No pick given: the yes is
        /// for the gate's best, as before.
        static func ready(_ l: LookIn) -> Bool {
            guard l.ready else { return false }
            guard l.pick != nil else { return true }
            guard let c = pickOf(l) else { return false }
            return c.fail == nil && hardRefusal(c, l) == nil
        }

        /// The run's rows: the tie of `left` (`ranked(filter(l))`, rule 3), else the best alone; plus the place's own pick
        /// when the gate ranks it apart (below the best, not tied with it) and the look is ready (`ready`): when it is left
        /// after rule 2, or, dropped by rule 2 (E1 under an E3), when rule 4 lets it start on its own (planned or docked
        /// inside the timetable window). The place and the gate disagree (bunched buses: `WaitStart` on the planned one by
        /// its live times 30 s off, another line 1 s off; the dock holding its ride while another line fits by its times),
        /// so neither waits on the other: two rows or more are run as a tie, asked, and settled by rule 5 at the 3rd look.
        static func group(_ l: LookIn, _ left: [LookIn.Candidate]) -> [LookIn.Candidate] {
            guard let best = left.first else { return [] }
            let t: [LookIn.Candidate] = tie(left)
            let base: [LookIn.Candidate] = t.isEmpty ? [best] : t
            guard ready(l), let p = pickOf(l), !base.contains(where: { $0.key == p.key }) else { return base }
            if left.contains(where: { $0.key == p.key }) || mayStart(p, l) { return base + [p] }
            return base
        }

        /// The rows rule 5 runs on as a tie (`group`, two or more), else none.
        static func tied(_ l: LookIn, _ left: [LookIn.Candidate]) -> [LookIn.Candidate] {
            let g: [LookIn.Candidate] = group(l, left)
            return g.count >= 2 ? g : []
        }

        /// `tied` on the look's own candidates after rules 1-2.
        static func tied(_ l: LookIn) -> [LookIn.Candidate] {
            tied(l, ranked(filter(l)))
        }

        /// Rule 4's order of the rows of an ask: planned, docked, E3, cost, key.
        static func rows(_ cs: [LookIn.Candidate]) -> [LookIn.Candidate] {
            cs.sorted { a, b in
                if a.planned != b.planned { return a.planned }
                if a.docked != b.docked { return a.docked }
                let a3: Bool = level(a) == 3, b3: Bool = level(b) == 3
                if a3 != b3 { return a3 }
                let ca: Double = a.costS ?? .infinity, cb: Double = b.costS ?? .infinity
                if ca != cb { return ca < cb }
                return TC.Num.bytesLess(a.key, b.key)
            }
        }

        /// Rule 4: the single top candidate may be started on its evidence (E3, E2; E1 only for the planned or docked
        /// ride inside `TimetableStart.allowed`).
        static func mayStart(_ c: LookIn.Candidate, _ l: LookIn) -> Bool {
            let lv: Int = level(c)
            if lv >= 2 { return true }
            return lv == 1 && (c.planned || c.docked) && l.timetableAllowed
        }

        /// Rule 5: a look that counts toward liveness: the place's rule is ready and you move at vehicle speed.
        static func counts(_ l: LookIn) -> Bool {
            ready(l) && (l.movingMps >= vehicleSpeed || l.movingS >= movingFor)
        }

        /// Rule 6: a start may be refused as "a long way round" only while the ride watched for you is still to come
        /// (or may be late) and the start is not on E3.
        static func longWayFlag(_ c: LookIn.Candidate, _ l: LookIn) -> Bool {
            guard let w = l.watched, w.verdict == "toCome" || w.verdict == "mayBeLate" else { return false }
            return level(c) < 3
        }

        /// Rule 5.3: a tie with no planned or docked row whose rows do not all call at the target.
        static func loudTie(_ tied: [LookIn.Candidate]) -> Bool {
            guard tied.count >= 2 else { return false }
            if tied.contains(where: { $0.planned || $0.docked }) { return false }
            return !tied.allSatisfy { $0.callsAtTarget == .yes }
        }

        // MARK: decide (the `decide` and `liveness` vectors)

        /// One look through the gate: the frame's start part and the effects (`startRide`, `ask`, `ride gate ·` lines).
        static func look(_ m: inout StartMemory, once: inout Set<String>, _ l: LookIn) -> (frame: StartFrame, effects: [Effect]) {
            m.last = l
            var out: [Effect] = []
            // rule 1: the hard refusals, logged once per key and why
            var refusedTop: (key: String, why: String)?
            for c in ranked(l.candidates) where c.fail == nil {
                guard let why = hardRefusal(c, l) else { continue }
                if refusedTop == nil { refusedTop = (c.key, why) }
                // (once per key and kind of refusal: a bus on rough fixes is one line, however rough they get)
                let kindOf: String = why.components(separatedBy: " ±").first ?? why
                if once.insert("gate|refuse|" + c.key + "|" + kindOf).inserted {
                    out.append(.log(kind: .ride, line: Log.gateRefuse(label: Log.label(line: c.line, key: c.key), why: why)))
                }
            }
            let left: [LookIn.Candidate] = ranked(filter(l))
            guard let best = left.first else {
                m.run = ""
                m.looks = 0
                m.ask = nil
                m.picked = nil
                var f: StartFrame
                if let r = refusedTop {
                    f = StartFrame(place: l.place, best: nil, level: nil, tie: [], looks: 0, decision: .refuse, key: r.key,
                                   why: r.why, ask: nil)
                } else {
                    f = StartFrame(place: l.place, best: nil, level: nil, tie: [], looks: 0, decision: .wait,
                                   key: nil, why: "nothing fits", ask: nil)
                }
                // rule 7 (nil here: none is left after rules 1-2)
                f.boardingVehicle = boardingVehicle(l)
                m.frame = f
                return (f, out)
            }
            let tied: [LookIn.Candidate] = Start.tied(l, left)
            let run: String = tied.isEmpty ? best.key : tied.map(\.key).sorted { TC.Num.bytesLess($0, $1) }.joined(separator: "|")
            if run != m.run {
                // another best or another tied set: the run of looks and the ask start again
                m.run = run
                m.looks = 0
                m.ask = nil
                m.loudAt = nil
                // (S2b, carried over from the S2a review) a pick (or a start by hand) stands while its key is still one of
                // the look's rows (left after rules 1-2, or in the run's tie): a row joining or leaving does not ask again
                if let p = m.picked, !left.contains(where: { $0.key == p }), !tied.contains(where: { $0.key == p }) {
                    m.picked = nil
                }
            }
            if counts(l) { m.looks += 1 } else { m.looks = 0 }
            let lv: Int = level(best)
            var f = StartFrame(place: l.place, best: best.key, level: lv, tie: tied.map(\.key), looks: m.looks,
                               decision: .wait, key: nil, why: "", ask: nil)
            f.boardingVehicle = boardingVehicle(l)
            // a pick answered the ask: that one
            if let p = m.picked, let c = (left + tied).first(where: { $0.key == p }) {
                f.decision = .start
                f.key = c.key
                f.why = "picked"
                out += emitStart(&m, once: &once, c, why: "picked", flag: false)
                m.frame = f
                return (f, out)
            }
            if !tied.isEmpty {
                let order: [LookIn.Candidate] = rows(tied)
                if !ready(l) {
                    // no ask before the place's own rule is ready: you are on neither yet
                    m.ask = nil
                    f.why = "not ready"
                } else if m.looks >= liveLooks {
                    // rule 5, the tie unanswered at the 3rd look: the planned or docked row (U4); rows equivalent for
                    // the wake: the first; else a loud ask on this look and every look after, no start
                    if let p = order.first(where: { $0.planned || $0.docked }) {
                        let why: String = p.planned ? "tie unanswered · the planned ride" : "tie unanswered · the docked ride"
                        f.decision = .start
                        f.key = p.key
                        f.why = why
                        out += emitStart(&m, once: &once, p, why: why, flag: false)
                    } else if !loudTie(tied), let first = order.first {
                        let why: String = "tie unanswered · all call at your stop"
                        f.decision = .start
                        f.key = first.key
                        f.why = why
                        out += emitStart(&m, once: &once, first, why: why, flag: false)
                    } else {
                        let a = AskIn(rows: order.map(\.key), loud: true, why: String(order.count) + " go different ways")
                        f.decision = .ask
                        f.why = a.why
                        f.ask = a
                        out += emitAsk(&m, once: &once, a, order, t: l.t)
                    }
                } else {
                    let a = AskIn(rows: order.map(\.key), loud: false, why: "equal fit")
                    f.decision = .ask
                    f.why = a.why
                    f.ask = a
                    out += emitAsk(&m, once: &once, a, order, t: l.t)
                }
                m.frame = f
                return (f, out)
            }
            m.ask = nil
            if m.looks >= liveLooks {
                // rule 5: the same best, ready at vehicle speed for 3 looks: a ride, never a long-way refusal (INV-10)
                let why: String = "liveness " + String(liveLooks) + " looks"
                f.decision = .start
                f.key = best.key
                f.why = why
                out += emitStart(&m, once: &once, best, why: why, flag: false)
            } else if ready(l) && mayStart(best, l) {
                if nextLegByTimetable(l, best) {
                    // rule 10: the next leg's planned ride by its timetable starts without a vehicle key (ride-7)
                    f.decision = .start
                    f.key = best.key
                    f.why = nextLegWhy
                    out += emitStart(&m, once: &once, best, why: nextLegWhy, flag: false, effectKey: "")
                } else {
                    let why: String = "E" + String(lv)
                    f.decision = .start
                    f.key = best.key
                    f.why = why
                    f.longWay = longWayFlag(best, l)
                    out += emitStart(&m, once: &once, best, why: why, flag: f.longWay)
                }
            } else {
                f.why = ready(l) ? "E" + String(lv) + " · " + String(m.looks) + " of " + String(liveLooks) + " looks" : "not ready"
            }
            m.frame = f
            return (f, out)
        }

        /// A `startRide`, unless the same key and flag were emitted and not refused since (one start per decision); a
        /// `ride gate · start` line once per key and why. `effectKey`: (rule 10) "" for a start without a vehicle key (the
        /// memory keeps the ride's key).
        static func emitStart(_ m: inout StartMemory, once: inout Set<String>, _ c: LookIn.Candidate, why: String,
                              flag: Bool, effectKey: String? = nil) -> [Effect] {
            var out: [Effect] = []
            if m.started != c.key || m.startedFlag != flag {
                m.started = c.key
                m.startedFlag = flag
                out.append(.startRide(vehicleKey: effectKey ?? c.key, why: why, allowLongWayRefusal: flag))
            }
            if once.insert("gate|start|" + c.key + "|" + why).inserted {
                out.append(.log(kind: .ride, line: Log.gateStart(label: Log.label(line: c.line, key: c.key), why: why)))
            }
            return out
        }

        /// An ask: the effect on every look it holds (the host's "Which one?" stays up); a loud one at most once per 60 s,
        /// a plain one between; a `ride gate · ask` line once per tied set (and once more when it turns loud).
        static func emitAsk(_ m: inout StartMemory, once: inout Set<String>, _ a: AskIn, _ order: [LookIn.Candidate],
                            t: Double) -> [Effect] {
            var out: [Effect] = []
            var emitted: AskIn = a
            if a.loud {
                if let at = m.loudAt, t - at < loudEvery {
                    emitted.loud = false
                } else {
                    m.loudAt = t
                }
            }
            m.ask = a
            out.append(.ask(emitted))
            let labels: [String] = order.map { Log.label(line: $0.line, key: $0.key) }
            let set: String = order.map(\.key).sorted { TC.Num.bytesLess($0, $1) }.joined(separator: "|")
            if a.loud {
                if once.insert("gate|loud|" + set).inserted { out.append(.log(kind: .ride, line: Log.gateLoud(a.why))) }
            } else if once.insert("gate|ask|" + set).inserted {
                let costs: [Double] = order.compactMap(\.costS)
                let gap: Int? = costs.count == order.count ? TC.Num.whole((costs.max() ?? 0) - (costs.min() ?? 0)) : nil
                out.append(.log(kind: .ride, line: Log.gateAsk(labels: labels, gapS: gap)))
            }
            return out
        }

        /// The host's start path answered a `startRide`: started, or refused (logged once per key and why); a refusal
        /// lets the next decision emit its start again.
        static func result(_ m: inout StartMemory, once: inout Set<String>, _ r: StartResultIn) -> [Effect] {
            guard let why = r.refused else {
                m.started = r.key
                return []
            }
            m.refused[r.key, default: 0] += 1
            if m.started == r.key { m.started = nil }
            let line: String = m.last?.candidates.first(where: { $0.key == r.key })?.line ?? ""
            guard once.insert("gate|refused|" + r.key + "|" + why).inserted else { return [] }
            return [.log(kind: .ride, line: Log.gateRefused(label: Log.label(line: line, key: r.key), why: why))]
        }

        // MARK: S2b (rules 7, 8, 10)

        /// m: a start by hand from a row whose vehicle is not near you asks first ("Start anyway?") beyond this far from
        /// the row's first stop (`FarStart.far`).
        static let farStartM: Double = 1000
        /// The pick ask the dock shows when you move like a vehicle and no vehicle boards (rule 7).
        static let movingTitle: String = "Are you on a bus or train?"

        /// Rule 7 (dock-11): the vehicle "boarding" names: of the candidates left after rules 1-2, the best at E2 or
        /// higher that is near the stop; nil: none (speed alone, or only timetable fits, or none near the stop).
        static func boardingVehicle(_ l: LookIn) -> Boarding? {
            guard let c = ranked(filter(l)).first(where: { level($0) >= 2 && $0.nearStop }) else { return nil }
            return Boarding(key: c.key, line: c.line, kind: c.kind, level: level(c))
        }

        /// What the dock calls a vehicle (`BoardAsk.name`): a train's IC is "Intercity", SPR "Sprinter", no line
        /// "train"; a bus is its line, or "bus".
        static func boardName(line: String, isTrain: Bool) -> String {
            if isTrain {
                switch line {
                case "IC": return "Intercity"
                case "SPR": return "Sprinter"
                case "": return "train"
                default: return line
                }
            }
            return line.isEmpty ? "bus" : line
        }

        /// "On the 305? Checking…": the title that names the boarding vehicle.
        static func boardingTitle(_ b: Boarding) -> String {
            "On the " + boardName(line: b.line, isTrain: b.kind == .train) + "? Checking\u{2026}"
        }

        /// Rule 7's projection for the dock: "boarding" names the frame's boarding vehicle; without one, "moving" (you
        /// move like a vehicle: the host's own `moving`) with the pick ask; else none.
        static func board(_ st: StartFrame?, moving: Bool) -> Board {
            if let b = st?.boardingVehicle { return Board(state: .boarding, title: boardingTitle(b)) }
            if moving { return Board(state: .moving, title: movingTitle) }
            return Board(state: .none, title: nil)
        }

        /// You move like a vehicle on this look (`WaitStart.vehicleSpeed`, `WaitStart.movingFor`).
        static func atSpeed(_ l: LookIn) -> Bool {
            l.movingMps >= vehicleSpeed || l.movingS >= movingFor
        }

        /// Rule 8's answer for a start by hand.
        enum ByHand: String, Equatable, Sendable {
            case start, farStart
        }

        /// Rule 8 (dock-12): a start by hand from a row whose vehicle is not near you, more than 1000 m from the row's
        /// first stop, asks first (`farStart`); else it starts. An unknown distance (nil) never asks; an infinite one is
        /// more than 1000 m, as Android's `Start.byHand` reads the rule (the hosts send nil when they do not know).
        static func byHand(near: Bool, metresToStop: Double?) -> ByHand {
            guard !near, let m = metresToStop, m > farStartM else { return .start }
            return .farStart
        }

        /// The why of a start by hand, of the ask before one far from the stop, and of rule 10's start without a vehicle.
        static let handWhy: String = "by hand"
        static let farWhy: String = "far start"
        static let nextLegWhy: String = "next leg by its timetable"

        /// (S2b) A start by hand through rule 8. Far from the stop and not "Start anyway" after the gate's own ask for
        /// this key: that ask (one row, not loud), the key remembered as asked. Else a `startRide` on every tap (a tap is
        /// its own decision; never refused as a long way round), and the key is the gate's pick: the next looks hold it
        /// while it is one of their rows, also when the run changes. The frame: place "hand", no best, tie or looks, the
        /// last look's boarding vehicle; the run of looks is left alone. A line once per key (far) and once per key and
        /// why (start).
        /// `asked`: the far-start ask was made for this key before this step (INV-12).
        static func hand(_ m: inout StartMemory, once: inout Set<String>, _ h: UserIn.Hand)
            -> (frame: StartFrame, effects: [Effect], asked: Bool) {
            let asked: Bool = m.farAsked.contains(h.key)
            let label: String = Log.label(line: h.line, key: h.key)
            var out: [Effect] = []
            var f = StartFrame(place: "hand", best: nil, level: nil, tie: [], looks: 0, decision: .start, key: nil,
                               why: "", ask: nil)
            f.boardingVehicle = m.frame?.boardingVehicle
            if byHand(near: h.near, metresToStop: h.metresToStop) == .farStart && !(h.sure && asked) {
                m.farAsked.insert(h.key)
                let a = AskIn(rows: [h.key], loud: false, why: farWhy)
                out.append(.ask(a))
                if once.insert("gate|far|" + h.key).inserted {
                    out.append(.log(kind: .ride, line: Log.gateFar(label: label, metres: TC.Num.whole(h.metresToStop ?? 0))))
                }
                f.decision = .ask
                f.why = farWhy
                f.ask = a
            } else {
                m.farAsked.remove(h.key)
                m.started = h.key
                m.startedFlag = false
                m.picked = h.key
                m.ask = nil
                out.append(.startRide(vehicleKey: h.key, why: handWhy, allowLongWayRefusal: false))
                if once.insert("gate|start|" + h.key + "|" + handWhy).inserted {
                    out.append(.log(kind: .ride, line: Log.gateStart(label: label, why: handWhy)))
                }
                f.key = h.key
                f.why = handWhy
            }
            m.frame = f
            return (f, out, asked)
        }

        /// Rule 10: the in-ride places (`nextLeg` at a change, `detect` on a ride with no vehicle yet) use the same rules,
        /// with `planned` the next leg's (resp. this leg's) planned ride.
        static func inRide(_ place: String) -> Bool {
            place == "nextLeg" || place == "detect"
        }

        /// Rule 10: a `nextLeg` look whose best is the planned ride at E1 inside `TimetableStart.allowed`: its evidence
        /// start is a start without a vehicle key.
        static func nextLegByTimetable(_ l: LookIn, _ best: LookIn.Candidate) -> Bool {
            l.place == "nextLeg" && best.planned && level(best) == 1 && l.timetableAllowed
        }

        /// Rule 10 on the look's best (the host's check that a next leg may start with no vehicle of its own).
        static func vehicleless(_ l: LookIn) -> Bool {
            guard let best = ranked(filter(l)).first else { return false }
            return nextLegByTimetable(l, best)
        }

        /// (S2a) You picked one of the ask's rows: that one starts now (a pick is never refused as a long way round).
        static func pick(_ m: inout StartMemory, once: inout Set<String>, _ key: String) -> (frame: StartFrame?, effects: [Effect]) {
            m.picked = key
            m.ask = nil
            let line: String = m.last?.candidates.first(where: { $0.key == key })?.line ?? ""
            let c = LookIn.Candidate(key: key, line: line, kind: m.last?.candidates.first(where: { $0.key == key })?.kind ?? .bus,
                                     evidence: .speed)
            let out: [Effect] = emitStart(&m, once: &once, c, why: "picked", flag: false)
            guard var f = m.frame else { return (nil, out) }
            f.decision = .start
            f.key = key
            f.why = "picked"
            f.ask = nil
            f.longWay = false
            m.frame = f
            return (f, out)
        }
    }
}

extension TC.Log {
    /// `ride gate · start 305·0001 · E3` (once per key and why).
    static func gateStart(label: String, why: String) -> String {
        "ride gate · start " + label + " · " + why
    }

    /// `ride gate · ask 157·0001 vs 305·0002 · equal fit 9 s` (once per tied set).
    static func gateAsk(labels: [String], gapS: Int?) -> String {
        var s: String = "ride gate · ask " + labels.joined(separator: " vs ") + " · equal fit"
        if let g = gapS { s += " " + String(g) + " s" }
        return s
    }

    /// `ride gate · ask loud · 2 go different ways` (once per tied set).
    static func gateLoud(_ why: String) -> String {
        "ride gate · ask loud · " + why
    }

    /// `ride gate · refuse 3·0001 · a bus on rough fixes ±1103 m` (rule 1, once per key and why).
    static func gateRefuse(label: String, why: String) -> String {
        "ride gate · refuse " + label + " · " + why
    }

    /// (S2b) `ride gate · far start 305·0001 · its stop 2400 m` (a start by hand asks first; once per key).
    static func gateFar(label: String, metres: Int) -> String {
        "ride gate · far start " + label + " · its stop " + String(metres) + " m"
    }

    /// `ride gate · refused 305·0001 · a long way round` (the host's start path said no; one line per refusal).
    static func gateRefused(label: String, why: String) -> String {
        "ride gate · refused " + label + " · " + why
    }
}
