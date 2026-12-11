import Foundation

/// The travel core's reducer (SPEC 3.3): one deterministic step from a state and an event to a frame, effects and
/// violations. The same state and event give the same result; there is no clock, store or network here, every time
/// comes from the event. S1a holds the watch life (`watch`, `clock`); S1b the ride (`ride`); S1u the way on adopted
/// (rule 13, U3); later steps add their events, memories and parts of the frame. Android's twin is travelcore/Engine.kt.
extension TC {
    /// The core's memory, owned by exactly one caller (`TravelHost` or a test).
    struct State: Equatable {
        /// S1a: the watch's first and last logged anchor, the docked keys stopped and kept, the last look.
        var watch = WatchMemory()
        /// S1b: the last ride snapshot, the frame's own Trust, Late and samples, the `ride truth` memory.
        var ride = RideMemory()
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

        var t: Double {
            switch self {
            case .watch(let w): return w.t
            case .ride(let r): return r.t
            case .clock(let t, _): return t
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
    }

    /// One step's result.
    struct Step: Equatable {
        let frame: Frame
        let effects: [Effect]
        let violations: [Violation]
    }

    /// One step: the event's rules, then every invariant of the shipped steps on the result (SPEC 5). A violation is
    /// repaired (always a removal or downgrade, SPEC 2.5), listed in `violations`, and logged once per key and invariant.
    static func step(_ s: inout State, _ e: Event) -> Step {
        s.t = TC.Num.whole(e.t)
        var effects: [Effect] = []
        var ride: RideFrame? = s.ride.frame
        switch e {
        case .watch(let w):
            effects = Watch.look(&s.watch, w)
        case .ride(let r):
            s.ride.last = r
            let made = Ride.frame(&s.ride, r, t: e.t, once: &s.once, newInput: true)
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
                let made = Ride.frame(&s.ride, r, t: e.t, once: &s.once, newInput: false)
                ride = made.frame
                effects = made.logs.map { Effect.log(kind: .ride, line: $0) }
            }
        }
        let frame = Frame(t: s.t, watch: s.watch.last.map(Watch.frame), ride: ride)
        // (S1c) the vehicle input of the snapshot the ride frame was made from, for INV-07
        let vehicle: RideIn.Vehicle? = ride != nil ? s.ride.last?.vehicle : nil
        let violations: [Violation] = Inv.check(frame: frame, effects: effects, used: s.ride.used, vehicle: vehicle)
        guard !violations.isEmpty else { return Step(frame: frame, effects: effects, violations: []) }
        var out: [Effect] = Inv.repair(effects: effects, violations: violations)
        let fixed: Frame = Inv.repair(frame: frame, violations: violations, vehicle: vehicle)
        s.ride.frame = fixed.ride
        for v in violations where s.once.insert("guard|" + v.inv + "|" + v.key).inserted {
            out.append(.log(kind: .ride, line: Log.guardLine(v, label: label(s, v))))
        }
        return Step(frame: fixed, effects: out, violations: violations)
    }

    /// The guard line's label: the watch's line for INV-05; the ride's `line·last4` for a ride invariant.
    static func label(_ s: State, _ v: Violation) -> String {
        if v.inv == "INV-05" { return s.watch.last?.line ?? v.key }
        if let f = s.ride.frame { return Log.label(line: f.vehicle.line, key: f.vehicle.key) }
        return v.key
    }
}
