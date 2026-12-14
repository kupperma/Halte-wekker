import Foundation

/// The travel core's reducer (SPEC 3.3): one deterministic step from a state and an event to a frame, effects and
/// violations. The same state and event give the same result; there is no clock, store or network here, every time
/// comes from the event. S1a holds the watch life (`watch`, `clock`); S1b the ride (`ride`); S1u the way on adopted
/// (rule 13, U3); S2a the start gate before boarding (`look`, `startResult`, `user` pick); S2b the in-ride looks, the
/// vehicle "boarding" names and the starts by hand (`user` hand); later steps add their events,
/// memories and parts of the frame. Android's twin is travelcore/Engine.kt.
extension TC {
    /// The core's memory, owned by exactly one caller (`TravelHost` or a test).
    struct State: Equatable {
        /// S1a: the watch's first and last logged anchor, the docked keys stopped and kept, the last look.
        var watch = WatchMemory()
        /// S1b: the last ride snapshot, the frame's own Trust, Late and samples, the `ride truth` memory.
        var ride = RideMemory()
        /// (S4) The vehicle key the rows belong to and the highest call index passed (TCAlong, INV-19).
        var along = AlongMemory()
        /// S2a: the start gate's run of looks, its open ask, what was started or refused.
        var start = StartMemory()
        /// (S3a) The last change snapshot, its frame and log memory; the trip end's frame.
        var change = ChangeMemory()
        var trip = TripMemory()
        /// (S5) The docked trip by its TripKey, the reminded key, the itinerary's version, the Memo last emitted.
        var dock = DockMemory()
        /// (S8a) The last plan answer (TCPlan).
        var plan = PlanMemory()
        /// Once-per-key memory of the guard lines (`guard|INV-xx|<key>`).
        var once: Set<String> = []
        /// The last event's time, whole seconds (the frame's `t`).
        var t: Int = 0

        init() {}
    }

    /// What a host tells the core (S1a: a watch look and the clock; S1b: the ride snapshot).
    enum Event: Equatable {
        /// One look of the watching (SPEC 4.4), on every run-loop look and detect pass.
        case watch(WatchIn)
        /// The ride's snapshot (SPEC 3.4, 4.3) at each of the host's ride sites.
        case ride(RideIn)
        /// Whatever the existing loops deliver (SPEC 3.5): only the time moves; no new timer sends it.
        case clock(t: Double, tz: Int)
        /// (S2a) One matcher look before boarding, at each start site (SPEC 3.7, 4.6).
        case look(LookIn)
        /// (S2a) What the host's start path did with a `startRide`.
        case startResult(StartResultIn)
        /// (S2a: the answer to "Which one?") What you did on a screen.
        case user(UserIn)
        /// (S3a) The change snapshot at t (SPEC 3.4: `TripManager` on each beat of a ride, outside the trip-fetch gate).
        case change(ChangeIn)
        /// (S5) One answer for the docked trip's way (`GoStore` after each look and answer; Plan's answer).
        case dock(DockIn)
        /// (S5, SPEC 3.8) The relaunch: the Memo the host kept, before any other event.
        case restore(RestoreIn)
        /// (S7, SPEC 4.13) A rebuild the host is about to make; it writes it only on the step's `edit` effect.
        case edit(EditIn)
        /// (S8a, SPEC 4.14) One plan answer and its mode (`PlanTripModel` on each answer and each re-read of the stores).
        case plan(PlanIn)

        var t: Double {
            switch self {
            case .watch(let w): return w.t
            case .ride(let r): return r.t
            case .clock(let t, _): return t
            case .look(let l): return l.t
            case .startResult(let r): return r.t
            case .user(let u): return u.t
            case .change(let c): return c.t
            case .dock(let d): return d.t
            case .restore(let r): return r.t
            case .edit(let ed): return ed.t
            case .plan(let p): return p.t
            }
        }
    }

    /// Which field-log kind a line goes to (exported as today).
    enum LogKind: String, Equatable, Sendable {
        case ride, match
    }

    /// What the host does for the core, through its existing code paths.
    enum Effect: Equatable {
        /// One field-log line.
        case log(kind: LogKind, line: String)
        /// Stop watching (S1a), through the host's own stop and its notice.
        case stopWatching(why: String)
        /// (S1u, U3) Take the way on at `stopKey` (the vehicle's call `callIndex`) through the host's existing way-on
        /// edit (iOS "Do this" for the `OwnCalls` offer, Android `takeBetterStop`); that moves the wake target. `legNo`
        /// is 0-based.
        case adoptWayOn(id: String, legNo: Int, vehicleKey: String, stopKey: String, name: String, callIndex: Int)
        /// (S1u; S6b adds the dock's) A notice for the host to post once (`kind`: `wayOn`).
        case notice(id: String, kind: String, title: String, body: String)
        /// (S2a) Start the ride on `vehicleKey` through the host's existing start path; it may refuse "a long way round"
        /// only with `allowLongWayRefusal` (SPEC 4.6 rule 6), and says what it did with `startResult`.
        case startRide(vehicleKey: String, why: String, allowLongWayRefusal: Bool)
        /// (S2a) "Which one?" through the host's existing ask; a loud one also as a heads-up notice (never the alarm).
        case ask(AskIn)
        /// (S3b) How the change to leg `toLeg` (1-based) went, once that leg is under way: `made`, `missed` or
        /// `tookAnother` (SPEC 4.8, change-22); `boardedKey` the ride it started on. Only made and missed count in the
        /// change odds (the host's `noteBoarding` records them with the same `Change.outcome`).
        case outcome(toLeg: Int, outcome: String, plannedKey: String, boardedKey: String?)
        /// (S5) Ask through the host's existing limiters (`tripAnswer`: the docked first ride's own trip).
        case want(WantIn)
        /// (S5, SPEC 3.8) The host keeps it for a relaunch (`TravelMemoStore`); nothing else writes it.
        case memo(Memo)
        /// (S7, SPEC 4.13) The edit `what` was applied as version `version` (by `user` or `engine`): the host makes its
        /// existing route writes for it (U9), then sends the ride and the change again in the same pass (change-21).
        case edit(what: String, version: Int, by: String)
        /// (S7) An engine edit `what` that passed the gate, offered for version `version` (one "Do this"; nothing applied).
        case offer(what: String, version: Int)
    }

    /// A broken invariant (SPEC 5): which, for what key, and what was wrong.
    struct Violation: Equatable {
        let inv: String
        let key: String
        let detail: String
    }

    /// The only screen input (SPEC 3.3). S1a: the time and the watch. S1b: the ride.
    struct Frame: Equatable {
        var t: Int = 0
        var watch: WatchFrame?
        var ride: RideFrame?
        /// (S2a) The start gate's last decision; nil before the first look.
        var start: StartFrame?
        /// (S3a) The next ride at the change; nil on the last leg, without a ride or a change snapshot.
        var change: ChangeFrame?
        /// (S3a) The one trip end; nil without a ride or the snapshot's trip input.
        var trip: TripFrame?
        /// (S5) The docked trip by its key; nil while the dock memory holds nothing.
        var dock: DockFrame?
        /// (S5) The itinerary's version and who planned each leg; with the dock frame. (S7) Its edits' legs, `meant`.
        var itinerary: ItinFrame?
        /// (S8a) The Plan screen's rows by Reach and the deadline; nil while no plan is held.
        var plan: PlanFrame?
        /// (S8b) The docked trip's door end moved by the first ride's fed lateness (INV-34, `TC.Feed.fedEnd`); nil without
        /// a dock departure or an end.
        var fed: Feed.FedFrame?
    }

    /// One step's result.
    struct Step: Equatable {
        let frame: Frame
        let effects: [Effect]
        let violations: [Violation]
    }

    /// One step: the event's rules, then every invariant of the shipped steps on the result (SPEC 5). A violation is
    /// repaired (always a removal or downgrade, SPEC 2.5), listed in `violations`, and logged once per key and invariant.
    /// (S5) The dock's events (`dock`, `restore`, the S5 members of `user`) run the dock's rules and leave the rest of
    /// the frame as it was; every event then carries the dock frame and the itinerary, INV-22, 23, 24 and 37 are checked
    /// on it, and the Memo is emitted when it changed (SPEC 3.8).
    static func step(_ s: inout State, _ e: Event) -> Step {
        let t: Double = e.t
        // (S6b review) told forgets the notice ids of rides that left more than a day ago (never on a restore)
        if case .restore = e {} else { Keys.pruneTold(&s.dock, t: t) }
        // (S8a) Plan's question and answer into the plan memory; the step is then an empty one of the dock (the ride and
        // the rest of the frame as they were), `frame.plan` made at its end
        if case .plan(let p) = e { Plan.take(&s.plan, p, dockTz: s.dock.tz) }
        // (S7) an edit: the edit and its own checks (INV-31, 32) first; a change snapshot of an older version: dropped
        // (INV-29); either is then an empty step of the dock
        var effects7: [Effect] = []
        var violations7: [Violation] = []
        if case .edit(let ed) = e {
            Itinerary.step(&s, ed, effects: &effects7, violations: &violations7)
        } else if case .change(let c) = e, Itinerary.stale(c, s.dock) {
            let v = Violation(inv: "INV-29", key: c.planned?.key ?? "",
                              detail: "change of v" + String(c.version ?? 0) + " at v" + String(s.dock.version))
            violations7.append(v)
            if s.once.insert("guard|INV-29|" + v.key).inserted {
                effects7.append(.log(kind: .ride, line: Log.guardLine(v, label: v.key.isEmpty ? "none" : v.key)))
            }
        }
        let empty7: Bool = !violations7.isEmpty || { if case .edit = e { return true }; return false }()
        let prev: DockFrame? = Dock.frame(s.dock, t: t, start: s.start.frame)
        let prevItin: ItinFrame? = prev != nil ? Dock.itinerary(s.dock) : nil
        let before: (key: String?, snap: TripSnap?, planned: Bool) = (s.dock.key, s.dock.snap, s.dock.planned)
        var bitBefore: Bool = s.dock.atStop
        let toldBefore: Set<String> = s.dock.told
        var frame: Frame
        var effects: [Effect]
        var violations: [Violation]
        if empty7 {
            // (S7) the rest of an edit step, or a dropped change snapshot: the frame as it is (the edit already dropped
            // the change and the trip end), the dock's rules on it
            s.t = TC.Num.whole(t)
            effects = effects7
            frame = Frame(t: s.t, ride: s.ride.frame, start: s.start.frame, change: s.change.frame, trip: s.trip.frame)
            violations = violations7
        } else if isDockEvent(e) {
            s.t = TC.Num.whole(t)
            switch e {
            case .user(let u):
                let k0: String? = s.dock.key
                effects = Dock.user(&s.dock, u)
                // (S7) a take of another trip starts a new itinerary
                if Dock.take(u) != nil, s.dock.key != k0 { Itinerary.clear(&s.dock) }
            case .dock(let d): effects = Dock.dock(&s.dock, d)
            case .plan:
                // (S8a) taken into the plan memory above; the dock and the ride are left as they were
                effects = []
            case .restore(let r):
                effects = Dock.restore(&s.dock, once: &s.once, r)
                bitBefore = false
            default: effects = []
            }
            frame = Frame(t: s.t, watch: s.watch.last.map(Watch.frame), ride: s.ride.frame, start: s.start.frame,
                          change: s.change.frame, trip: s.trip.frame)
            violations = []
        } else {
            let made: Step = stepRide(&s, e)
            frame = made.frame
            effects = made.effects
            violations = made.violations
        }
        if s.dock.key != before.key { bitBefore = false }
        let df: DockFrame? = Dock.frame(s.dock, t: t, start: s.start.frame)
        if let d = df {
            frame.dock = d
            frame.itinerary = Dock.itinerary(s.dock)
        }
        if df != nil || prev != nil {
            let found: [Violation] = Dock.check(prev: prev, prevItin: prevItin, frame: frame, event: e, effects: effects)
            if !found.isEmpty {
                let fixed = Dock.repair(prev: prev, frame: frame, event: e, effects: effects, found: found)
                frame = fixed.frame
                effects = fixed.effects
                for v in found {
                    violations.append(v)
                    switch v.inv {
                    case "INV-23":
                        s.dock.key = before.key
                        s.dock.snap = before.snap
                        s.dock.planned = before.planned
                        Dock.dropLook(&s.dock)
                    case "INV-22":
                        if case .user(let u) = e {
                            if Dock.take(u) != nil {
                                s.dock.key = frame.dock?.tripKey
                            } else if u.remind != nil {
                                s.dock.remind = frame.dock?.remindKey
                            }
                        }
                    case "INV-37":
                        if case .restore(let r) = e { _ = Dock.restore(&s.dock, once: &s.once, r) }
                    default:
                        break
                    }
                    if s.once.insert("guard|" + v.inv + "|" + v.key).inserted {
                        effects.append(.log(kind: .ride, line: Log.guardLine(v, label: v.key.isEmpty ? "none" : v.key)))
                    }
                }
            }
        }
        // (S8a, LOW 7 of the S6b review) a tap that changed the docked key marks it; any other change of it (or a
        // restore) drops the mark
        if case .restore = e {
            s.dock.seenKey = nil
            s.dock.seenAt = nil
        } else if s.dock.key != before.key {
            var tap = false
            if case .user(let u) = e, case let (k, _)? = Dock.take(u), Dock.tapTakes.contains(k) { tap = true }
            s.dock.seenKey = tap ? s.dock.key : nil
            s.dock.seenAt = tap && s.dock.key != nil ? Double(s.t) : nil
        }
        // (S6a) the dock machine: INV-25, 26, 28 on its part (repaired by downgrading), then the at-stop bit kept and one
        // `ride dock ·` line when its (state, verdict, ask) changed (dock-19)
        let canWalk: Bool = s.dock.look?.canWalk ?? false
        let found6: [Violation] = DockRules.check(frame.dock, t: frame.t, bitBefore: bitBefore, canWalk: canWalk)
        if !found6.isEmpty, var d = frame.dock {
            DockRules.repair(&d, found: found6, bitBefore: bitBefore, canWalk: canWalk)
            frame.dock = d
            for v in found6 {
                violations.append(v)
                if s.once.insert("guard|" + v.inv + "|" + v.key).inserted {
                    effects.append(.log(kind: .ride, line: Log.guardLine(v, label: v.key.isEmpty ? "none" : v.key)))
                }
            }
        }
        if let at = frame.dock?.atStop {
            s.dock.atStop = at
        } else if s.dock.look == nil {
            s.dock.atStop = false
        }
        if let ln = DockRules.line(&s.dock, frame.dock) { effects.append(.log(kind: .ride, line: ln)) }
        // (S6b) INV-27 on the leave clock and the step's notices (never on a restore step), repaired by recomputing the
        // words and dropping a broken notice; then each notice with its `ride dock · notice` line, its id joins `told`
        // (kept in the Memo, which comes last)
        var ns: [Effect] = []
        if case .restore = e {} else { ns = DockRules.notices(s.dock, frame.dock, t: frame.t) }
        let found27: [Violation] = DockRules.check27(frame.dock, t: frame.t, tz: s.dock.tz, notices: ns, toldBefore: toldBefore)
        if !found27.isEmpty, var d = frame.dock {
            DockRules.repair27(&d, notices: &ns, found: found27, t: frame.t, tz: s.dock.tz)
            frame.dock = d
            for v in found27 {
                violations.append(v)
                if s.once.insert("guard|" + v.inv + "|" + v.key).inserted {
                    effects.append(.log(kind: .ride, line: Log.guardLine(v, label: v.key.isEmpty ? "none" : v.key)))
                }
            }
        }
        // (S8a, LOW 7) the first look after the tap (within 60 s) is what the tapped screen showed: its Time to go and
        // live-delay notices join told unposted, with a seen line each; cancelled, left and too late still post
        var quiet: [Effect] = []
        if let sk = s.dock.seenKey, let sa = s.dock.seenAt {
            if sk != s.dock.key || Double(frame.t) - sa > Dock.seenWindow {
                s.dock.seenKey = nil
                s.dock.seenAt = nil
            } else if frame.dock?.leaveAt != nil, s.dock.look != nil {
                quiet = ns.filter { if case .notice(_, let k, _, _) = $0 { return Dock.seenKinds.contains(k) }; return false }
                ns = ns.filter { if case .notice(_, let k, _, _) = $0 { return !Dock.seenKinds.contains(k) }; return true }
                s.dock.seenKey = nil
                s.dock.seenAt = nil
            }
        }
        if !ns.isEmpty || !quiet.isEmpty, var d = frame.dock {
            for n in ns {
                guard case .notice(let id, let kind, _, _) = n else { continue }
                effects.append(n)
                effects.append(.log(kind: .ride, line: DockRules.noticeLine(s.dock, d, kind: kind)))
                s.dock.told.insert(id)
            }
            for n in quiet {
                guard case .notice(let id, let kind, _, _) = n else { continue }
                effects.append(.log(kind: .ride, line: DockRules.seenLine(s.dock, d, kind: kind)))
                s.dock.told.insert(id)
            }
            d.told = s.dock.told.sorted(by: Num.bytesLess)
            frame.dock = d
        }
        if frame.dock != nil {
            let mo: Memo = Dock.memo(s.dock, once: s.once, rideKey: s.ride.frame?.key)
            if case .restore = e {
                s.dock.memo = mo
            } else if mo != s.dock.memo {
                s.dock.memo = mo
                effects.append(.memo(mo))
            }
        }
        // (S6b, logs-13) the ride frame's fromBoardM from the last snapshot, after every check
        if frame.ride != nil, let fb = s.ride.last?.fromBoardM, fb.isFinite { frame.ride?.fromBoardM = Num.whole(fb) }
        // (S7) INV-29 (an offer of another version) and INV-30 (meant) on the final itinerary; the Memo again if a repair
        // moved it
        var restoring = false
        if case .restore = e { restoring = true }
        Itinerary.tail(&s, &frame, &effects, &violations, restore: restoring)
        // (S8a) the Plan rows at this step's time from the plan memory (a restore drops it), then INV-33 (repaired by
        // recomputing)
        Plan.tail(&s, e, into: &frame, effects: &effects, violations: &violations)
        // (S8b) INV-35 on the dock's departure (downgraded), `frame.fed` from the docked snapshot, INV-34 (recomputed)
        Feed.tail(&s, into: &frame, effects: &effects, violations: &violations)
        return Step(frame: frame, effects: effects, violations: violations)
    }

    /// (S5) The event is the dock's: `dock`, `restore`, or a `user` event with an S5 member.
    static func isDockEvent(_ e: Event) -> Bool {
        switch e {
        case .dock, .restore, .edit, .plan: return true
        case .user(let u): return Dock.isS5(u)
        default: return false
        }
    }

    /// The rules of S1a..S4 for one event (the ride, the watch, the start gate, the change, the stops), their
    /// invariants and repairs.
    private static func stepRide(_ s: inout State, _ e: Event) -> Step {
        s.t = TC.Num.whole(e.t)
        var effects: [Effect] = []
        var ride: RideFrame? = s.ride.frame
        // (S4) the rows' memory before this step, for INV-19 (the passed index never goes back within a vehicle key)
        let alongBefore: AlongMemory = s.along
        // (S2b) the far-start ask was made for the hand's key before this step (INV-12)
        var askedBefore = false
        switch e {
        case .watch(let w):
            effects = Watch.look(&s.watch, w)
        case .ride(let r):
            s.ride.last = r
            let made = Ride.frame(&s.ride, &s.along, r, t: e.t, once: &s.once, newInput: true)
            ride = made.frame
            effects = made.logs.map { Effect.log(kind: .ride, line: $0) }
            // S1u: then rule 13, the way on adopted (U3)
            effects += Ride.adopt(&s.ride, once: &s.once, r)
        case .clock:
            // S1a: a clock tick moves the frame's time only. Every time rule of S1a needs a fresh look (the verdict and
            // hold are the host's for that look's time), so the stop comes at the first look past its threshold.
            // S1b: the ride frame is made again at the new time (a live time ages into last live, then out), from the
            // last snapshot; no new sample is taken.
            if let r = s.ride.last {
                let made = Ride.frame(&s.ride, &s.along, r, t: e.t, once: &s.once, newInput: false)
                ride = made.frame
                effects = made.logs.map { Effect.log(kind: .ride, line: $0) }
            }
        case .look(let l):
            effects = Start.look(&s.start, once: &s.once, l).effects
        case .startResult(let r):
            effects = Start.result(&s.start, once: &s.once, r)
        case .user(let u):
            // (S2a) the answer to the gate's "Which one?"; else (S2b) a start by hand through rule 8. Both in one event
            // (no host sends that): the pick, as Android's `TC.step`.
            if let k = u.pick {
                effects = Start.pick(&s.start, once: &s.once, k).effects
            } else if let h = u.hand {
                let made = Start.hand(&s.start, once: &s.once, h)
                effects = made.effects
                askedBefore = made.asked
            }
        case .change(let c):
            // (S3a) the host's change snapshot; the frame is made below
            s.change.last = c
        case .dock, .restore, .edit, .plan:
            // (S5, S7, S8a) the dock's, the itinerary's and the plan's own rules (`step`)
            break
        }
        let frame = Frame(t: s.t, watch: s.watch.last.map(Watch.frame), ride: ride, start: s.start.frame,
                          change: s.change.frame, trip: s.trip.frame)
        // (S1c) the vehicle input of the snapshot the ride frame was made from, for INV-07
        let vehicle: RideIn.Vehicle? = ride != nil ? s.ride.last?.vehicle : nil
        // (S2a) the look the start part was made from, for INV-09/10/38; only on a look (a result or a pick decides
        // nothing of the gate's own). A gate event leaves the ride as it was: only the start invariants are checked on it.
        var look: LookIn?
        var hand: UserIn.Hand?
        var gate = false
        // (S3a) a change step checks only the change and the trip (below)
        var changeStep = false
        // (S4) a ride or clock step checks the stops by position, the metres series and the lateness seen (INV-19..21)
        var alongStep = false
        switch e {
        case .look(let l):
            look = l
            gate = true
        case .user(let u):
            hand = u.pick == nil ? u.hand : nil
            gate = true
        case .startResult:
            gate = true
        case .change:
            changeStep = true
        case .ride, .clock:
            alongStep = true
        case .watch, .dock, .restore, .edit, .plan:
            break
        }
        var violations: [Violation]
        if changeStep {
            violations = []
        } else if gate {
            violations = Inv.check(frame: Frame(t: frame.t, start: frame.start), effects: effects, look: look,
                                   hand: hand, askedBefore: askedBefore)
        } else {
            violations = Inv.check(frame: frame, effects: effects, used: s.ride.used, vehicle: vehicle, look: look)
        }
        var out: [Effect] = effects
        var fixed: Frame = frame
        if !violations.isEmpty {
            out = Inv.repair(effects: effects, violations: violations, frame: frame, look: look, hand: hand)
            fixed = Inv.repair(frame: frame, violations: violations, vehicle: vehicle, look: look)
            s.ride.frame = fixed.ride
            s.start.frame = fixed.start
            Inv.repairMemory(&s.start, violations: violations, frame: fixed)
        }
        // (S4) INV-19, 20, 21 on the (repaired) ride: rows rebuilt, samples dropped, an early live made late
        if alongStep, let r = fixed.ride {
            let found: [Violation] = Inv.checkAlong(r, before: alongBefore, samples: s.ride.samples, cross: s.ride.cross)
            if !found.isEmpty {
                let isTrain: Bool = r.vehicle.kind == .train
                fixed.ride = Inv.repairAlong(r, violations: found, before: alongBefore,
                                             lateness: s.ride.late.lateness(stops: [], now: e.t) ?? s.ride.cross.last)
                if found.contains(where: { $0.inv == "INV-20" }) {
                    s.ride.samples = Along.kept(s.ride.samples, isTrain: isTrain).kept
                }
                s.ride.frame = fixed.ride
                // (S4 review) INV-19's repair is kept under the rows' own keep rule (a time pass shown is not kept)
                if found.contains(where: { $0.inv == "INV-19" }), let p = fixed.ride?.along {
                    Along.keepPassed(&s.along, p.passed, by: p.by, boardP: nil)
                }
                violations += found
            }
        }
        if !violations.isEmpty {
            for v in violations where s.once.insert("guard|" + v.inv + "|" + v.key).inserted {
                out.append(.log(kind: .ride, line: Log.guardLine(v, label: label(s, v, hand: hand))))
            }
        }
        // (S3a) the change and the trip end, made again at this time from the step's (repaired) ride frame on every
        // ride, clock and change event (the next ride's departure never freezes at the change, change-2), then INV-13,
        // 14, 36; the other events carry them as they were
        var all: [Violation] = violations
        switch e {
        case .change, .ride, .clock:
            all += changeAndTrip(&s, e, ride: fixed.ride, frame: fixed, out: &out)
        case .watch, .look, .startResult, .user, .dock, .restore, .edit, .plan:
            break
        }
        fixed.change = s.change.frame
        fixed.trip = s.trip.frame
        return Step(frame: fixed, effects: out, violations: all)
    }

    /// (S3a) `frame.change` and `frame.trip` of this step into the state, their log lines and guard lines into `out`;
    /// returns the change invariants' violations (repaired in the frames). A ride step that leaves no ride frame forgets
    /// the change snapshot, its log memory, its hold and its told outcomes. (S3b) Once leg k+1 is under way the change's
    /// outcome is told once (an effect and a log line) and the change is over: its snapshot and hold are dropped, so the
    /// new leg never shows the old change for a step (no one-step "missed" line, no trip-end flicker). The call is
    /// `Change.called` with the engine's hold.
    private static func changeAndTrip(_ s: inout State, _ e: Event, ride: RideFrame?, frame: Frame,
                                      out: inout [Effect]) -> [Violation] {
        if case .ride = e, ride == nil {
            s.change.last = nil
            s.change.logged = [:]
            s.change.hold = nil
            s.change.outcomes = []
        }
        let side: Change.RideSide? = ride.map { Change.RideSide($0) }
        var cIn: ChangeIn? = s.change.last
        if cIn?.isLastLeg == true { cIn = nil }
        if let c = cIn, let sd = side, Change.legStarted(sd, toLeg: c.nextLeg + 1, c) {
            let toLeg: Int = c.nextLeg + 1
            if s.change.outcomes.insert(toLeg).inserted {
                let o = Change.outcome(e.t, c, sd, board: Change.boardCall(sd, last: s.ride.last))
                if let x = o.outcome, let p = c.planned {
                    out.append(.outcome(toLeg: toLeg, outcome: x, plannedKey: p.key, boardedKey: o.boardedKey))
                    out.append(.log(kind: .ride, line: Change.outcomeLine(x, c)))
                }
            }
            s.change.last = nil
            s.change.hold = nil
            cIn = nil
        }
        var cf: ChangeFrame?
        if let c = cIn {
            let made = Change.called(e.t, c, side: side, hold: s.change.hold, holding: true)
            cf = made.frame
            s.change.hold = made.hold
        } else {
            s.change.hold = nil
        }
        for l in Change.log(&s.change, cf) { out.append(.log(kind: .ride, line: l)) }
        var tf: TripFrame?
        if let r = ride, let tripIn = s.ride.last?.trip {
            tf = Trip.frame(e.t, legNo: r.legNo, legCount: r.legCount, arrival: r.arrival, trip: tripIn, change: cf)
        }
        var g: Frame = frame
        g.change = cf
        g.trip = tf
        let checked: Inv.Checked = Inv.checkChange(frame: g)
        for v in checked.violations where s.once.insert("guard|" + v.inv + "|" + v.key).inserted {
            let label: String = ride.map { Log.label(line: $0.vehicle.line, key: $0.vehicle.key) } ?? v.key
            out.append(.log(kind: .ride, line: Log.guardLine(v, label: label)))
        }
        s.change.frame = checked.frame.change
        s.trip.frame = checked.frame.trip
        return checked.violations
    }

    /// The guard line's label: the watch's line for INV-05; the hand's row for INV-12; the vehicle's `line·last4` for a
    /// start invariant (INV-09, 10, 11, 38); the ride's `line·last4` for a ride invariant.
    static func label(_ s: State, _ v: Violation, hand: UserIn.Hand? = nil) -> String {
        if v.inv == "INV-05" { return s.watch.last?.line ?? v.key }
        if v.inv == "INV-12", let h = hand { return Log.label(line: h.line, key: h.key) }
        if Inv.startInvs.contains(v.inv) {
            let line: String = s.start.last?.candidates.first(where: { $0.key == v.key })?.line ?? ""
            return v.key.isEmpty ? "gate" : Log.label(line: line, key: v.key)
        }
        if let f = s.ride.frame { return Log.label(line: f.vehicle.line, key: f.vehicle.key) }
        return v.key
    }
}
