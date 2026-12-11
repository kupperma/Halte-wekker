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

    /// (travel S1u) The frame says the vehicle you're on (`tripId`) never reaches the stop of this leg (`legIndex`,
    /// 0-based; the frame's `legNo` is 1-based), by its own calls (the planned ride too, which the legacy `notStopping`
    /// leaves out, rule A0): the way on is then looked for from its calls, as for `notStopping`. A frame of another leg
    /// says nothing about this one.
    static func notCalling(_ f: TC.RideFrame?, tripId: String, legIndex: Int) -> Bool {
        guard let r = f, r.known, r.vehicle.key == tripId, r.legNo == legIndex + 1 else { return false }
        return r.to.calls == .no && !r.to.offPlan
    }

    /// (travel S1u review, U3) How the vehicle you're on is known now, by the host's own evidence and never by the path
    /// the ride started on (a matcher pick judged by its times alone is a guess): picked by hand; its own GPS fitted
    /// you lately (`ownGPS`: `TripManager.gpsWithYou`); its own live data bound to your stop (`ownLive`) when the
    /// matcher, not the "took the planned one" fallback (`byTimetable`), chose it; else by its times. The core adopts a
    /// way on only for "gps" and "live" (`TC.Ride.confirmed`).
    static func how(byHand: Bool, byTimetable: Bool, ownGPS: Bool, ownLive: Bool) -> String {
        if byHand { return "hand" }
        if ownGPS { return "gps" }
        if ownLive, !byTimetable { return "live" }
        return "timetable"
    }

    /// (travel S1u review) Why the host doesn't take a way on the core adopted (nil: it takes it, "Do this"): the offer
    /// is no longer that one, you're on another vehicle, the alarm rings (`riding` false), the vehicle you're on isn't
    /// confirmed by its own GPS or live data now (`how`), or it reaches that stop within `TC.Ride.wayOnAhead` or already
    /// passed it (`reachesIn`, s from now).
    static func wayOnRefusal(sameOffer: Bool, sameVehicle: Bool, riding: Bool, how: String, reachesIn: Double) -> String? {
        if !sameOffer { return "the offer moved on" }
        if !sameVehicle { return "another vehicle now" }
        if !riding { return "the alarm rings" }
        if !TC.Ride.confirmed.contains(how) { return "not confirmed by its own GPS or live data (" + how + ")" }
        if !(reachesIn > TC.Ride.wayOnAhead) { return "it reaches that stop within a minute, or passed it" }
        return nil
    }

    /// (travel S1u review) m: a vehicle whose own calls come this close to the leg's stop is a near miss (a stop under
    /// another name, or across the road; `noteWakeTrip` takes such a call as your stop), not one that never gets there:
    /// its way on is not taken by itself.
    static let nearMiss: Double = 1500

    /// Some call comes within `nearMiss` of the leg's stop.
    static func passesNear(_ calls: [GeoPoint], stop: GeoPoint) -> Bool {
        calls.contains { Geo.metres($0, stop) < nearMiss }
    }

    /// (travel S1u review) Live data of the vehicle `owner` bound to your stop: one of the snapshot's times at your stop
    /// is its own, fetched (never the copy saved on the phone) and within its source's limit (`TC.Time.isLive`).
    static func ownLive(_ times: [TC.TimeIn], owner: String, t: Double) -> Bool {
        times.contains { $0.owner == owner && TC.Time.isLive($0, t: t) }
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
