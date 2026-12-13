import Foundation

/// (S6a, SPEC 4.12, 4.7) One dock machine: the docked trip's state, its departure, whether you are at its stop, the
/// ring, the one primary step and the board ask, read by the dock, the chosen page and the home card alike (dock-14,
/// dock-20; INV-26). "Gone" only when Reach says left or cancelled (INV-25); no location is "Allow location", never
/// ended (INV-28). Every state change is one `ride dock ·` line (dock-19). Built from the last S6a `dock` event for the
/// docked key, at every event's time (the clock moves it). Android's twin is travelcore/Dock.kt.
extension TC {
    /// (S6a) The docked trip as the host sees it now: its rides with their own times, where you are against its first
    /// stop, your walk, the location permission and the buses and trains around you.
    struct DockLive: Equatable, Sendable {
        /// A ride of the docked trip with its own departure times at its stop (SPEC 4.2 inputs).
        struct Ride: Equatable, Sendable {
            var key: String
            var line: String
            var kind: Kind
            var from: ChangeIn.Stop?
            var depTimes: [TimeIn]
            var arrSched: Double?
            var cancelled: Bool
            /// The planned and live platform (a train's), nil: not known.
            var platform: Platform?
            /// Minutes of walking before it, as the planner said.
            var walkBefore: Int

            init(key: String, line: String = "", kind: Kind = .bus, from: ChangeIn.Stop? = nil, depTimes: [TimeIn] = [],
                 arrSched: Double? = nil, cancelled: Bool = false, platform: Platform? = nil, walkBefore: Int = 0) {
                self.key = key
                self.line = line
                self.kind = kind
                self.from = from
                self.depTimes = depTimes
                self.arrSched = arrSched
                self.cancelled = cancelled
                self.platform = platform
                self.walkBefore = walkBefore
            }
        }

        struct Platform: Equatable, Sendable {
            var planned: String?
            var live: String?
        }

        /// One position: you to the docked ride's first stop (metres), its accuracy (m) and age (s).
        struct Fix: Equatable, Sendable {
            var metres: Double
            var acc: Double
            var age: Double
        }

        /// You: the fixes the host has (newest first or not: `Reach.best` picks), moving toward the stop, your speed,
        /// and whether you move like a bus or train (`WaitStart`'s rule, the host's).
        struct You: Equatable, Sendable {
            var fixes: [Fix]
            var movingToward: Bool
            var speedMps: Double
            var moving: Bool

            init(fixes: [Fix] = [], movingToward: Bool = false, speedMps: Double = 0, moving: Bool = false) {
                self.fixes = fixes
                self.movingToward = movingToward
                self.speedMps = speedMps
                self.moving = moving
            }
        }

        var tripKey: String
        var rides: [Ride]
        /// The door end; nil: not known.
        var end: Double?
        var walkAfterS: Double
        /// Docked by your hand (Take, a choice), not the dock's own pick.
        var byUser: Bool
        var you: You?
        var walk: WalkIn?
        /// `always`, `inUse` or `denied`.
        var permission: String
        /// The buses and trains on the map around you (the board ask's list).
        var vehicles: [BoardAsk.Vehicle]
        /// A ride runs (the ride screen has it).
        var riding: Bool
        /// You are there, or the host stopped watching by its own rule.
        var ended: Bool
        /// "Looks like you're on the 305 · Yes / No" is up (that asks, not the dock).
        var standing: Bool
        /// Where the docked trip goes ("home", a place's name), for the second line.
        var toName: String

        init(tripKey: String, rides: [Ride], end: Double? = nil, walkAfterS: Double = 0, byUser: Bool = true, you: You? = nil,
             walk: WalkIn? = nil, permission: String = "always", vehicles: [BoardAsk.Vehicle] = [], riding: Bool = false,
             ended: Bool = false, standing: Bool = false, toName: String = "") {
            self.tripKey = tripKey
            self.rides = rides
            self.end = end
            self.walkAfterS = walkAfterS
            self.byUser = byUser
            self.you = you
            self.walk = walk
            self.permission = permission
            self.vehicles = vehicles
            self.riding = riding
            self.ended = ended
            self.standing = standing
            self.toName = toName
        }
    }

    /// (S6a) The dock machine's part of `frame.dock` (nil until an S6a `dock` event for the docked key came).
    struct DockLook: Equatable, Sendable {
        struct Ride: Equatable, Sendable {
            var key: String
            var line: String
            var kind: Kind
            /// Its stop's name; "" not known.
            var from: String
        }

        struct Platform: Equatable, Sendable {
            var planned: String?
            var live: String?
            var changed: Bool
        }

        struct Ring: Equatable, Sendable {
            var target: Int
            var minutes: Int
        }

        /// The fix the dock reads (`Reach.best`), whole metres and seconds; `rough`: only the second tier.
        struct You: Equatable, Sendable {
            var metres: Int
            var acc: Int
            var age: Int
            var rough: Bool
        }

        var ride: Ride
        var departure: TimeView?
        var verdict: String
        var platform: Platform?
        var atStop: Bool
        var you: You?
        var ring: Ring?
        var title: String
        var sub: String
        var primary: String
        var ask: String
        var boardingVehicle: String?
        /// Take next: the next to-come trip of the same way (else the earliest later one) of the last answer.
        var next: String?
        var destAt: Int?
    }

    /// (S6a) What the dock machine keeps: the last live input for the docked key, the at-stop bit, the last logged
    /// state, verdict and ask.
    struct DockMachine: Equatable, Sendable {
        var live: DockLive?
        var atStop = false
        var logged: String?
        var verdict: String?
        var ask: String?
        /// The last answer's trips (for Take next).
        var answer: [DoorTripIn] = []

        init() {}
    }

    // MARK: Reach: the best fix and the at-stop bit (SPEC 4.7, S6a)

    enum DockReach {
        /// m, s: the first tier of `best`.
        static let goodAcc: Double = 100
        static let goodAge: Double = 60
        /// m, s: the second tier (rough).
        static let roughAcc: Double = 300
        static let roughAge: Double = 120
        /// m: at the stop from this close (`TripDock.atStop`)…
        static let enter: Double = 120
        /// …and still until farther than this (`DueLeft.nearMetres`).
        static let leave: Double = 200

        /// The newest fix with `acc ≤ 100` and `age ≤ 60`; else the newest with `acc ≤ 300` and `age ≤ 120`, rough;
        /// else none. Ties on age keep the more accurate, then the first given.
        static func best(_ fixes: [DockLive.Fix]) -> (fix: DockLive.Fix, rough: Bool)? {
            let ok: [DockLive.Fix] = fixes.filter { $0.metres.isFinite && $0.acc.isFinite && $0.age.isFinite && $0.metres >= 0 }
            if let f = newest(ok.filter { $0.acc <= goodAcc && $0.age <= goodAge }) { return (f, false) }
            if let f = newest(ok.filter { $0.acc <= roughAcc && $0.age <= roughAge }) { return (f, true) }
            return nil
        }

        private static func newest(_ xs: [DockLive.Fix]) -> DockLive.Fix? {
            var out: DockLive.Fix?
            for x in xs {
                guard let o = out else { out = x; continue }
                if x.age < o.age || (x.age == o.age && x.acc < o.acc) { out = x }
            }
            return out
        }

        /// The at-stop bit: in at `metres ≤ 120`, out at `> 200`, kept between; no fix keeps it.
        static func atStop(was: Bool, metres: Double?) -> Bool {
            guard let m = metres, m.isFinite else { return was }
            if m <= enter { return true }
            if m > leave { return false }
            return was
        }
    }

    // MARK: the dock machine

    enum DockRules {
        /// s: "Leave now" and the green dock from this close to leaving (`TripDock.leaveSoonWindow`).
        static let leaveSoon: Double = 120

        /// The S6a input of a `dock` event, kept when it is the docked trip's; the at-stop bit moves with its fix.
        static func take(_ x: inout DockMachine, key: String?, _ d: DockIn) {
            if !d.trips.isEmpty || d.source == "plan" { x.answer = d.trips }
            guard let live = d.live else { return }
            guard let k = key, live.tripKey == k else { return }
            x.live = live
            let b = DockReach.best(live.you?.fixes ?? [])
            x.atStop = DockReach.atStop(was: x.atStop, metres: b?.fix.metres)
        }

        /// The docked key changed (or went): its machine starts again.
        static func reset(_ x: inout DockMachine) {
            let answer: [DoorTripIn] = x.answer
            x = DockMachine()
            x.answer = answer
        }

        /// The dock's look at `t` from the memory (nil without an S6a input for the docked key).
        static func look(_ m: DockMemory, start: StartFrame?, t: Double) -> (state: String, look: DockLook)? {
            guard let k = m.key, let sn = m.snap, let live = m.machine.live, live.tripKey == k else { return nil }
            guard let r = live.rides.first, let first = sn.rides.first else { return nil }
            let tz: Int = m.tz
            let isTrain: Bool = r.kind == .train
            let dep: TimeView? = Time.view(r.depTimes, t: t, isTrain: isTrain) ?? planned(first)
            let b = DockReach.best(live.you?.fixes ?? [])
            let atStop: Bool = m.machine.atStop
            let metres: Double? = b?.fix.metres ?? (atStop ? 0 : nil)
            let toward: Bool = live.you?.movingToward ?? false
            let verdict: Reach.Verdict = Reach.verdict(t: t, dep: dep, cancelled: r.cancelled, metres: metres,
                                                       movingToward: toward, walk: live.walk, seen: nil)
            let walkS: Double = Double(max(0, first.at - sn.start))
            let depAt: Double = dep.map { Double($0.at) } ?? Double(first.at)
            let leave: Double = depAt - walkS
            let bv: Boarding? = start?.boardingVehicle
            let moving: Bool = live.you?.moving ?? false
            let st: String = state(planned: m.planned && t <= Double(sn.start) - Dock.watchLead, live: live, verdict: verdict,
                                   atStop: atStop, boarding: bv != nil, moving: moving, t: t, leave: leave, dep: depAt)
            let own = BoardAsk.Vehicle(tripId: Keys.tripOf(r.key), line: r.line, isTrain: isTrain)
            var askIn = BoardAsk.Input(own: own, departure: depAt, now: t)
            askIn.riding = live.riding
            askIn.docked = st != "planned"
            askIn.standing = live.standing
            askIn.stopMetres = b?.fix.metres
            askIn.atStop = atStop
            askIn.seen = bv != nil
            askIn.moving = moving
            askIn.vehicles = live.vehicles
            if let v = bv { askIn.boarding = BoardAsk.Vehicle(tripId: Keys.tripOf(v.key), line: v.line, isTrain: v.kind == .train) }
            let ask: BoardAsk.Prompt = st == "planned" || st == "needsLocation" ? .nothing : BoardAsk.prompt(askIn)
            let next: String? = st == "gone" ? takeNext(m, answer: m.machine.answer, t: t) : nil
            let ring: DockLook.Ring? = ringOf(st, leave: leave, dep: depAt, t: t)
            let canWalk: Bool = walkS >= DockLine.minWalkSeconds && !atStop
            let primary: String = primaryOf(st, ask: ask, canWalk: canWalk, hasNext: next != nil, atStop: atStop,
                                            leave: leave, t: t)
            let stop: String = r.from.map { $0.short ?? $0.name } ?? ""
            let w = words(st, line: r.line, isTrain: isTrain, dep: depAt, leave: leave, t: t, tz: tz, stop: stop,
                          to: live.toName, end: sn.end.map(Double.init), next: next, boarding: bv, atStop: atStop)
            var plat: DockLook.Platform?
            if let p = r.platform, p.planned != nil || p.live != nil {
                let changed: Bool = p.live != nil && p.planned != nil && p.live != p.planned
                plat = DockLook.Platform(planned: p.planned, live: p.live, changed: changed)
            }
            let you: DockLook.You? = b.map {
                DockLook.You(metres: Num.whole($0.fix.metres), acc: Num.whole($0.fix.acc), age: Num.whole($0.fix.age), rough: $0.rough)
            }
            let destAt: Int? = sn.end.map { $0 + Num.whole(depAt) - first.at }
            let look = DockLook(ride: DockLook.Ride(key: r.key, line: r.line, kind: r.kind, from: stop), departure: dep,
                                verdict: verdict.rawValue, platform: plat, atStop: atStop, you: you, ring: ring,
                                title: w.title, sub: w.sub, primary: primary, ask: ask.rawValue,
                                boardingVehicle: bv?.key, next: next, destAt: destAt)
            return (st, look)
        }

        /// The snapshot's departure as the plan's time (no S6a times for it).
        static func planned(_ r: TripSnap.Ride) -> TimeView {
            TimeView(at: r.at, scheduled: r.dep, source: .plan, feed: .plan, asOf: nil, ageS: nil, live: false, stale: false,
                     delayMin: nil, label: "")
        }

        /// The first that applies: planned; boarding (the gate names a vehicle); moving (you move like a vehicle);
        /// gone (Reach left or cancelled, INV-25); needs location (permission denied, INV-28); ended; may be late; at
        /// the stop; leave soon; walking (past the leave time); watching.
        static func state(planned: Bool, live: DockLive, verdict: Reach.Verdict, atStop: Bool, boarding: Bool,
                          moving: Bool, t: Double, leave: Double, dep: Double) -> String {
            if planned { return "planned" }
            if boarding { return "boarding" }
            if moving { return "moving" }
            if verdict == .left || verdict == .cancelled { return "gone" }
            if live.permission == "denied" { return "needsLocation" }
            if live.ended { return "ended" }
            if verdict == .mayBeLate { return "mayBeLate" }
            if atStop { return "atStop" }
            if leave - t <= leaveSoon && dep > t { return "leaveSoon" }
            if t >= leave { return "walking" }
            return "watching"
        }

        /// What the ring counts to: the departure once at the stop (boarding, may be late), else when you leave;
        /// none while planned, gone, ended or without location.
        static func ringOf(_ st: String, leave: Double, dep: Double, t: Double) -> DockLook.Ring? {
            switch st {
            case "planned", "gone", "ended", "needsLocation", "moving": return nil
            default:
                let target: Double = st == "atStop" || st == "boarding" || st == "mayBeLate" ? dep : leave
                return DockLook.Ring(target: Num.whole(target), minutes: DockLine.minutes(target: target, now: t))
            }
        }

        /// The legacy dock state the button rule reads.
        static func legacy(_ st: String, leave: Double, t: Double) -> TripDock.State {
            switch st {
            case "watching": return leave - t <= TripDock.watchWindow ? .watching : .picked
            case "leaveSoon": return .leaveSoon
            case "walking": return .watching
            case "atStop", "mayBeLate": return .atStop
            case "boarding", "moving": return .boarding
            case "gone": return .gone
            case "ended": return .ended
            default: return .empty
            }
        }

        /// The one primary step (`DockLine.primary`): "allowLocation" without location; the pick ask always opens the
        /// list (dock-13: never "I'm on the <planned line>").
        static func primaryOf(_ st: String, ask: BoardAsk.Prompt, canWalk: Bool, hasNext: Bool, atStop: Bool,
                              leave: Double, t: Double) -> String {
            if st == "needsLocation" { return "allowLocation" }
            let p: DockLine.Primary = DockLine.primary(state: legacy(st, leave: leave, t: t), ask: ask, canWalk: canWalk,
                                                       hasNext: hasNext, planned: st == "planned", atStop: atStop)
            if ask == .pick { return DockLine.Primary.pick.rawValue }
            return p.rawValue
        }

        /// The dock's two lines.
        static func words(_ st: String, line: String, isTrain: Bool, dep: Double, leave: Double, t: Double, tz: Int,
                          stop: String, to: String, end: Double?, next: String?, boarding: Boarding?,
                          atStop: Bool) -> (title: String, sub: String) {
            let time: String = Num.hhmm(Num.round(dep), tz)
            let title0: String = DockLine.title(line: line, isTrain: isTrain, time: time)
            let place: String = to.isEmpty ? "home" : to
            let endWords: String = end.map { place + " " + Num.hhmm(Num.round($0), tz) } ?? ""
            let leaveW: String = TripDock.leaveWords(leave: leave, now: t, time: Num.hhmm(Num.round(leave), tz))
            let stopName: String = stop.isEmpty ? "the stop" : stop
            func join(_ a: String, _ b: String) -> String { b.isEmpty ? a : a + " · " + b }
            switch st {
            case "planned":
                return (title0, join(leaveW, endWords))
            case "boarding":
                return (title0, boarding.map(Start.boardingTitle) ?? "Checking you’re on it")
            case "moving":
                return (title0, Start.movingTitle)
            case "gone":
                return ("Your " + time + " has left", next == nil ? "No next one found yet" : "Take the next one")
            case "needsLocation":
                return (title0, "Allow location so the dock can see you at the stop")
            case "ended":
                return (title0, "Stopped watching")
            case "mayBeLate":
                // "At <stop>" only with the at-stop bit (INV-26); on your way: the stop's name
                let endTime: String = end.map { Num.hhmm(Num.round($0), tz) } ?? ""
                let title: String = DueLeft.title(name: DockLine.name(line: line, isTrain: isTrain))
                if atStop { return (title, DueLeft.sub(stop: stopName, arrive: place, time: endTime, next: nil)) }
                return (title, join(stopName, endWords))
            case "atStop":
                return (title0, join("At " + stopName, endWords))
            default:
                return (title0, join(leaveW, endWords))
            }
        }

        /// Take next: the first trip of the last answer whose first ride leaves after the docked one and is still to
        /// come (the same line first, else the earliest later one); nil: none.
        static func takeNext(_ m: DockMemory, answer: [DoorTripIn], t: Double) -> String? {
            guard let sn = m.snap, let first = sn.rides.first else { return nil }
            let later: [DoorTripIn] = answer.filter { tr in
                guard let r = tr.rides.first else { return false }
                return r.current > Double(first.at) && r.current > t && Keys.tripKey(tr) != sn.key
            }
            let byTime: (DoorTripIn, DoorTripIn) -> Bool = { a, b in
                let x: Double = a.rides.first?.current ?? 0, y: Double = b.rides.first?.current ?? 0
                return x != y ? x < y : Num.bytesLess(Keys.tripKey(a), Keys.tripKey(b))
            }
            let same: [DoorTripIn] = later.filter { $0.rides.first?.line == first.line && $0.rides.first?.from == first.from }
            if let n = same.sorted(by: byTime).first { return Keys.tripKey(n) }
            return later.sorted(by: byTime).first.map(Keys.tripKey)
        }

        // MARK: the log (dock-19, plan-16)

        /// `ride dock · watching → atStop · 305·0001 HH:MM timetable · you 85 m (fix 12 s)`; without a fix
        /// `you ? m`. `from` is the state logged before ("none" at first).
        static func line(from: String, to: String, _ l: DockLook, tz: Int) -> String {
            let label: String = Log.label(line: l.ride.line, key: Keys.tripOf(l.ride.key))
            var s: String = "ride dock · " + from + " → " + to + " · " + label
            if let d = l.departure { s += " " + Num.hhmm(Double(d.at), tz) + " " + d.source.rawValue }
            if let y = l.you {
                s += " · you " + String(y.metres) + " m (fix " + String(y.age) + " s)"
            } else {
                s += " · you ? m"
            }
            return s
        }

        /// The lines of this step: one per state change, verdict change or new ask (none on an unchanged tick).
        static func track(_ x: inout DockMachine, state: String?, look: DockLook?, tz: Int) -> [Effect] {
            guard let st = state, let l = look else {
                if state == nil { x.logged = nil; x.verdict = nil; x.ask = nil }
                return []
            }
            var out: [Effect] = []
            let was: String = x.logged ?? "none"
            if was != st {
                out.append(.log(kind: .ride, line: line(from: was, to: st, l, tz: tz)))
            } else if x.verdict != nil && x.verdict != l.verdict {
                out.append(.log(kind: .ride, line: line(from: was, to: st, l, tz: tz) + " · verdict " + l.verdict))
            } else if x.ask != nil && x.ask != l.ask && l.ask != BoardAsk.Prompt.nothing.rawValue {
                out.append(.log(kind: .ride, line: line(from: was, to: st, l, tz: tz) + " · ask " + l.ask))
            }
            x.logged = st
            x.verdict = l.verdict
            x.ask = l.ask
            return out
        }

        // MARK: invariants (INV-25, 26, 28)

        static func check(_ d: DockFrame?, live: DockLive?, t: Double) -> [Violation] {
            guard let d = d, let l = d.look else { return [] }
            var out: [Violation] = []
            let key: String = l.ride.key
            if d.state == "gone" && l.verdict != Reach.Verdict.left.rawValue && l.verdict != Reach.Verdict.cancelled.rawValue {
                out.append(Violation(inv: "INV-25", key: key, detail: "gone while Reach says " + l.verdict))
            }
            if d.state == "mayBeLate", let dep = l.departure, dep.source == .live {
                out.append(Violation(inv: "INV-25", key: key, detail: "may be late with a fresh live time"))
            }
            if !l.atStop && (d.state == "atStop" || atStopWords(l.sub)) {
                out.append(Violation(inv: "INV-26", key: key, detail: "at the stop without the at-stop bit"))
            }
            if live?.permission == "denied" && d.state == "ended" {
                out.append(Violation(inv: "INV-28", key: key, detail: "ended without location"))
            }
            return out
        }

        static func atStopWords(_ s: String) -> Bool { s.hasPrefix("At ") }

        /// The repairs (SPEC 2.5, downgrades only): gone without left becomes may be late (at the stop) or watching;
        /// may be late with a live time becomes at the stop or watching; at-stop words follow `atStop`; ended without
        /// location becomes needs location.
        static func repair(_ d: inout DockFrame, found: [Violation]) {
            guard var l = d.look else { return }
            for v in found {
                switch v.inv {
                case "INV-25":
                    if d.state == "gone" {
                        d.state = l.verdict == Reach.Verdict.mayBeLate.rawValue ? "mayBeLate" : l.atStop ? "atStop" : "watching"
                        l.next = nil
                        if l.primary == DockLine.Primary.takeNext.rawValue { l.primary = DockLine.Primary.none.rawValue }
                    } else if d.state == "mayBeLate" {
                        d.state = l.atStop ? "atStop" : "watching"
                    }
                case "INV-26":
                    if d.state == "atStop" && !l.atStop { d.state = "watching" }
                    if !l.atStop && atStopWords(l.sub) { l.sub = "" }
                case "INV-28":
                    d.state = "needsLocation"
                    l.primary = "allowLocation"
                default:
                    break
                }
            }
            d.look = l
        }
    }
}

extension TC.Keys {
    /// The trip id of a RideKey (`trip|dep|from`): everything before the last two `|` parts.
    static func tripOf(_ rideKey: String) -> String {
        let parts = rideKey.split(separator: "|", omittingEmptySubsequences: false)
        guard parts.count >= 3 else { return rideKey }
        return parts.dropLast(2).joined(separator: "|")
    }
}
