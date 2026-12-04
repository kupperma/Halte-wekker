import Foundation

/// (0.54.3, Android 0.21.3 `WayOn`) Field, 2 December, f925c2b0: the 170 docked (9722), you on the 170 before it (9723),
/// at bus speed and fitting it look after look, and three times "not started: no way on from it": the planner, asked
/// from its next stop, didn't give a way that rides 9723. And 4 December, the 157 the same. When the planner has
/// nothing, the bus you're on is still a way on when it is the line of a planned leg going that leg's way, or it calls
/// at a planned exit stop or near where you're going, or it gets you a good deal nearer there. Where to get off: the
/// stop of ITS trip with the shortest walk to the planned exit (the destination on the last leg), `RideStops.nearest`.
/// Refused only when it can't get you nearer at all. Only this "way on"; PickRules, VehicleMatch and the thresholds that
/// find you on board stay as they are. Plain values, tested against docs/way-on-vectors.json (Android checks the same).
enum WayOn {
    /// m: a stop of its trip this near a planned exit (or where you're going) calls there.
    static let nearStop = 500.0
    /// m: toward a place, its stop ahead nearest that place is this much nearer it than you are now.
    static let closerBy = 500.0

    /// A leg of a planned way: its line and kind, and where you get off it.
    struct Leg: Equatable, Sendable {
        var line: String
        var isTrain: Bool
        var to: GeoPoint?
    }

    enum Kind: String, Equatable, Sendable {
        case sameLine = "same line"
        case plannedExit = "planned exit"
        case destination
        case toward
    }

    /// On it from `from` (a call index), off at `exit`; `leg` of way `way` it rides (-1: none), and whether the legs
    /// after it stay.
    struct Pick: Equatable, Sendable {
        var kind: Kind
        var way: Int
        var leg: Int
        var from: Int
        var exit: Int
        var keepsRest: Bool
    }

    /// The call nearest to you: the stop you're at or have just passed (the exit is one after it). -1: no calls.
    static func from(_ calls: [RideStops.Call], here: GeoPoint) -> Int {
        var best: (i: Int, m: Double)? = nil
        for (i, c) in calls.enumerated() {
            let m: Double = Geo.metres(c.point, here)
            if best == nil || m < best!.m { best = (i, m) }
        }
        return best?.i ?? -1
    }

    private static func ahead(_ calls: [RideStops.Call], from: Int) -> [Int] {
        guard from + 1 < calls.count else { return [] }
        return ((from + 1)..<calls.count).filter { calls[$0].arrival != nil }
    }

    private static func nearestAhead(_ calls: [RideStops.Call], from: Int, _ p: GeoPoint) -> Double {
        ahead(calls, from: from).map { Geo.metres(calls[$0].point, p) }.min() ?? .greatestFiniteMagnitude
    }

    /// It calls within `nearStop` of `p` after `from`.
    static func serves(_ calls: [RideStops.Call], from: Int, _ p: GeoPoint) -> Bool { nearestAhead(calls, from: from, p) <= nearStop }

    /// Its stops ahead get you `closerBy` nearer `p` than you are.
    static func toward(_ calls: [RideStops.Call], from: Int, here: GeoPoint, _ p: GeoPoint) -> Bool {
        nearestAhead(calls, from: from, p) <= Geo.metres(here, p) - closerBy
    }

    /// The way on, from the bus or train `line` (`isTrain`) with its trip's `calls`, you at `here`, going to `dest`;
    /// `ways`: the planned ways (each its legs). In this order: a planned leg's own line going its way, a planned exit
    /// it calls at, where you're going, nearer where you're going. Nil: it can't get you there.
    static func pick(ways: [[Leg]], line: String, isTrain: Bool, calls: [RideStops.Call], here: GeoPoint, dest: GeoPoint,
                     speed: Double) -> Pick? {
        let f: Int = from(calls, here: here)
        guard f >= 0, !ahead(calls, from: f).isEmpty else { return nil }
        func onLeg(_ kind: Kind, _ w: Int, _ k: Int) -> Pick? {
            let legs: [Leg] = ways[w]
            guard let to = legs[k].to else { return nil }
            let last: Bool = k == legs.count - 1
            if !last, let i = RideStops.nearest(calls: calls, from: f, current: -1, place: to, speed: speed),
               Geo.metres(calls[i].point, to) <= nearStop {
                return Pick(kind: kind, way: w, leg: k, from: f, exit: i, keepsRest: true)
            }
            guard let i = RideStops.nearest(calls: calls, from: f, current: -1, place: dest, speed: speed) else { return nil }
            return Pick(kind: kind, way: w, leg: k, from: f, exit: i, keepsRest: last)
        }
        for (w, legs) in ways.enumerated() {
            for (k, leg) in legs.enumerated() {
                guard let to = leg.to, leg.isTrain == isTrain, WaitStart.sameLine(leg.line, line) else { continue }
                guard serves(calls, from: f, to) || toward(calls, from: f, here: here, to) else { continue }
                if let p = onLeg(.sameLine, w, k) { return p }
            }
        }
        for (w, legs) in ways.enumerated() {
            for (k, leg) in legs.enumerated() {
                guard let to = leg.to, serves(calls, from: f, to) else { continue }
                if let p = onLeg(.plannedExit, w, k) { return p }
            }
        }
        let kind: Kind
        if serves(calls, from: f, dest) {
            kind = .destination
        } else if toward(calls, from: f, here: here, dest) {
            kind = .toward
        } else {
            return nil
        }
        guard let i = RideStops.nearest(calls: calls, from: f, current: -1, place: dest, speed: speed) else { return nil }
        return Pick(kind: kind, way: -1, leg: -1, from: f, exit: i, keepsRest: false)
    }

    /// "same line as the planned 170, off at Eindhoven, Centraal Station"
    static func logWords(_ p: Pick, plannedLine: String?, exitName: String) -> String {
        let why: String
        switch p.kind {
        case .sameLine: why = "same line as the planned \(plannedLine ?? "?")"
        case .plannedExit: why = "it calls at a planned stop"
        case .destination: why = "it calls near where you're going"
        case .toward: why = "it gets you nearer where you're going"
        }
        return why + ", off at " + exitName
    }
}
