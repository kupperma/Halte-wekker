import Foundation

/// (travel S1b, SPEC 3.4, 4.3 rule 5) The times at your stop as `TripManager.travelSnapshot` hands them to the travel
/// core, each with its owner and the index of the call it is the time of. `TripManager` keeps the values themselves
/// (the alarm and the wake-up read them, rule A0); this only says whose they are and where. Plain values, Foundation
/// only (tested: TravelSnapTests, with a public stop list where the stop before yours is 344 m away).
enum TravelSnap {
    /// Two calls this close are one place: a loop passing it twice, or the same stop in two lists.
    static let samePlace: Double = 50

    /// The vehicle's answer `noteWakeTrip` used: whose it is, its time at your stop (live; nil: none) and when it was
    /// had, whether it is the copy saved on the phone, and which of its stops is yours (`pass`).
    struct Wake: Equatable, Sendable {
        var owner: String
        var arrival: Double?
        var asOf: Double?
        var saved: Bool
        var stop: Pass?
    }

    /// OVapi's trip update for your stop (no live time from Transitous): whose it is, the time, when it was had.
    struct Ov: Equatable, Sendable {
        var owner: String
        var arrival: Double
        var asOf: Double
    }

    /// Your stop in an answer's stop list: where it is and how many stops at that same place came before it.
    struct Pass: Equatable, Sendable {
        var point: GeoPoint
        var nth: Int
    }

    /// Your stop (`mine`, an index into `stops`) as a place and its pass of that place.
    static func pass(of mine: Int, in stops: [GeoPoint]) -> Pass? {
        guard stops.indices.contains(mine) else { return nil }
        let p: GeoPoint = stops[mine]
        let nth: Int = stops.indices.filter { $0 < mine && Geo.metres(stops[$0], p) < samePlace }.count
        return Pass(point: p, nth: nth)
    }

    /// Your stop's index in the vehicle's calls (`vehicleAllStops`, owned by `callsOwner`) for an answer of `owner`: the
    /// same place, the same pass of it. Nil when the calls are another trip's, the answer is another trip's, or the
    /// place isn't found: the time then binds by its stop key alone.
    static func callIndex(owner: String, wake: Wake?, callsOwner: String?, calls: [GeoPoint]) -> Int? {
        guard let w = wake, let s = w.stop, owner == w.owner, owner == callsOwner else { return nil }
        let hits: [Int] = calls.indices.filter { Geo.metres(calls[$0], s.point) < samePlace }
        return s.nth < hits.count ? hits[s.nth] : nil
    }

    /// (travel S1u) A stop of the vehicle's calls, or the way-on stop the host's offer gets you off at: its name, where
    /// it is and when the vehicle is there.
    struct Stop: Equatable, Sendable {
        var name: String
        var point: GeoPoint
        var arrival: Double?
    }

    /// (travel S1u, U3) The way-on stop's index in the vehicle's calls (`vehicleAllStops`): the offer's own index when
    /// that call is the same place; else the call at that place with the same time (within a minute: a loop passes the
    /// same place twice); else the one call at that place. Nil: none, or a pass of a loop that can't be told: then
    /// nothing is taken by itself and the offer stays for "Do this".
    static func wayOnIndex(_ s: Stop, hint: Int?, in calls: [Stop]) -> Int? {
        func same(_ c: Stop) -> Bool { Geo.metres(c.point, s.point) < samePlace }
        if let h = hint, calls.indices.contains(h), same(calls[h]) { return h }
        let here: [Int] = calls.indices.filter { same(calls[$0]) }
        if let a = s.arrival, let i = here.first(where: { j in calls[j].arrival.map { abs($0 - a) < 60 } ?? false }) {
            return i
        }
        return here.count == 1 ? here[0] : nil
    }

    /// (travel S1u) The frame says the vehicle you're on (`tripId`) never reaches the leg's stop, by its own calls (the
    /// planned ride too, which the legacy `notStopping` leaves out, rule A0): the way on is then looked for from its
    /// calls, as for `notStopping`.
    static func notCalling(_ f: TC.RideFrame?, tripId: String) -> Bool {
        guard let r = f, r.known, r.vehicle.key == tripId else { return false }
        return r.to.calls == .no && !r.to.offPlan
    }

    /// The times at your stop (`toKey`), each with its owner: the vehicle's own answer (live, else its timetable `sched`;
    /// the copy saved on the phone is never live) and OVapi's trip update for it (with the answer's timetable time when
    /// it is the same trip's).
    static func times(toKey: String, sched: Double?, wake: Wake?, ov: Ov?, callsOwner: String?, calls: [GeoPoint]) -> [TC.TimeIn] {
        var out: [TC.TimeIn] = []
        if let w = wake, w.arrival != nil || sched != nil {
            out.append(TC.TimeIn(owner: w.owner, callIndex: callIndex(owner: w.owner, wake: wake, callsOwner: callsOwner, calls: calls),
                                 stopKey: toKey, at: w.arrival, scheduled: sched, source: .transitous, asOf: w.asOf,
                                 origin: w.saved ? .saved : .fetched))
        }
        if let o = ov {
            out.append(TC.TimeIn(owner: o.owner, callIndex: callIndex(owner: o.owner, wake: wake, callsOwner: callsOwner, calls: calls),
                                 stopKey: toKey, at: o.arrival, scheduled: o.owner == wake?.owner ? sched : nil,
                                 source: .ovapi, asOf: o.asOf))
        }
        return out
    }
}
