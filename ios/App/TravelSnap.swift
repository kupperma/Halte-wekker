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

    /// (travel S1c, rule 2) The vehicle's own stops up to the one NS says it ends at today (`cutAt`, by its station
    /// name; the first such stop); all of them with no cut, or a cut stop not among them.
    static func ownCalls<T>(_ list: [T], names: (T) -> String, cutAt: String?) -> [T] {
        guard let c = cutAt else { return list }
        let k: String = TrainRules.stationKey(c)
        guard !k.isEmpty, let i = list.firstIndex(where: { TrainRules.stationKey(names($0)) == k }) else { return list }
        return Array(list[...i])
    }

    /// (travel S1c, match-14) How the ride screen says the vehicle is known, by the frame's `vehicle.how` (never the
    /// legacy `byTimetable`/`matchMeters`, which a switch leaves set): its own GPS, its own live times at your stop, or
    /// its times (live when the leg's arrival is a live time). Nil: not known yet, by hand (said elsewhere) or by your
    /// location.
    static func howWords(_ how: String?, live: Bool) -> String? {
        switch how {
        case "gps": return "Recognised by its own GPS."
        case "live": return "Recognised by its live times at your stop."
        case "timetable": return live ? "Going by its live times." : "Going by its timetable."
        default: return nil
        }
    }

    /// (travel S1c, rule 11) Where the vehicle `owner`'s own times come from: the feed of its newest own time at your
    /// stop (by `asOf`; not the plan's); nil: none of its own.
    static func ownFeed(_ times: [TC.TimeIn], owner: String) -> TC.TimeIn.Feed? {
        times.filter { $0.owner == owner && $0.source != .plan }.max { ($0.asOf ?? -1) < ($1.asOf ?? -1) }?.source
    }

    /// (travel S1c, rules 8 and 11) The vehicle you're on as the core takes it: its own kind (`TC.Ride.kind`), its title
    /// by that kind (`TC.Ride.plannedTitle`: "Bus" for a replacement bus, never "Intercity") and the source of its own
    /// times (`irail` when `IRail.overlay` patched its answer, else the feed of its newest own time). iOS knows no route
    /// type or NS "bus instead of train" flag of the vehicle, so a bus on a train leg counts as the bus that runs instead
    /// of that train (`busInstead`) only when it carries the leg's own train line (a bus "IC" on an IC leg); another bus
    /// taken instead (the 305) stays a bus with its own line.
    static func vehicle(tripId: String, line: String, isTrain: Bool, legIsTrain: Bool, legLine: String, headsign: String,
                        how: String, times: [TC.TimeIn], overlaid: Bool) -> TC.RideIn.Vehicle {
        let kind: TC.Kind = TC.Ride.kind(legKind: legIsTrain ? .train : .bus, mode: nil, routeType: nil,
                                         busInstead: busInstead(isTrain: isTrain, line: line, legIsTrain: legIsTrain,
                                                                legLine: legLine),
                                         isTrain: isTrain)
        let source: TC.TimeIn.Feed? = TC.Ride.source(feed: ownFeed(times, owner: tripId), overlay: overlaid ? .irail : nil)
        return TC.RideIn.Vehicle(tripId: tripId, line: line, kind: kind, headsign: headsign,
                                 title: TC.Ride.plannedTitle(line: line, kind: kind), how: how, source: source)
    }

    /// (travel S1c) A bus that runs instead of the leg's train: a bus on a train leg with that train's own line.
    static func busInstead(isTrain: Bool, line: String, legIsTrain: Bool, legLine: String) -> Bool {
        guard !isTrain, legIsTrain else { return false }
        let a: String = line.trimmingCharacters(in: .whitespaces).uppercased()
        let b: String = legLine.trimmingCharacters(in: .whitespaces).uppercased()
        return !a.isEmpty && a == b
    }

    /// (travel S1c, rule 2) NS's "ends early" for the planned train of this leg (`TrainNotice.endsEarly` on its
    /// departure board), owned by the planned trip: the core cuts the calls only while that trip is the one you're on.
    static func cutAt(_ notices: [TrainNotice.Notice], plannedTripId: String) -> TC.RideIn.CutAt? {
        guard !plannedTripId.isEmpty, let e = TrainNotice.early(notices), let st = e.station,
              !st.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return TC.RideIn.CutAt(owner: plannedTripId, name: st)
    }

    /// (travel S1c review) The cut kept for one leg's planned train (`key`: the leg, its trip and planned departure).
    struct KeptCut: Equatable, Sendable {
        var key: String
        var cut: TC.RideIn.CutAt
    }

    /// (travel S1c review) The cut for this snapshot, and what to keep. NS's board stops listing a train once it has left,
    /// and each read of the board replaces the last, so a cut seen once (`fresh`) is kept for the leg while the board no
    /// longer lists the train (`listed` false). A read that still lists it says what holds now: a newer notice replaces
    /// the cut, a withdrawn one clears it. Another leg or train (`key`) starts afresh.
    static func keepCut(_ fresh: TC.RideIn.CutAt?, listed: Bool, key: String,
                        kept: KeptCut?) -> (cut: TC.RideIn.CutAt?, kept: KeptCut?) {
        if let f = fresh { return (f, KeptCut(key: key, cut: f)) }
        guard let k = kept, k.key == key, !listed else { return (nil, nil) }
        return (k.cut, k)
    }

    /// (travel S1c review) The vehicle's calls the way on is looked for from (`lookForBetterStop`): its own up to where
    /// NS says it ends today when this leg's frame says it doesn't call at your stop (rule 2's cut), so your stop past
    /// the cut is not found among them and the look is the "it doesn't stop there" one, from the stops it does reach;
    /// all of them otherwise.
    static func lookCalls<T>(_ list: [T], names: (T) -> String, frame: TC.RideFrame?, tripId: String, legIndex: Int) -> [T] {
        guard notCalling(frame, tripId: tripId, legIndex: legIndex) else { return list }
        return ownCalls(list, names: names, cutAt: frame?.to.cutAt)
    }

    /// (travel S1c review) The vehicle you're on counts as found for sharing your trip with friends
    /// (`TravelShareRules.confirmed`) as on main: the matcher's own pick (`matcherPick`: not the "took the planned one"
    /// fallback by its times) with none left to choose between; and also once its own GPS or live data confirm it (the
    /// frame's `vehicle.how`), which a switch can't leave stale.
    static func shareMatched(hasVehicle: Bool, choosing: Int, matcherPick: Bool, how: String?) -> Bool {
        guard hasVehicle, choosing <= 1 else { return false }
        return matcherPick || how.map { TC.Ride.confirmed.contains($0) } == true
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

    /// (travel S4 review) Whether the vehicle's calls carry per-stop live times (`TC.RideIn.Calls.live`; the core then
    /// takes each call's `arr` as it is, else its timetable time plus the frame's delay). From the vehicle's own trip
    /// answer with these very calls (`tripLive`, nil: no such answer); without one, its calls came from the same
    /// answer `noteWakeTrip` read for this vehicle (`wakeOwner`), which had a live arrival at your stop (`wakeLive`) only
    /// when that answer was live: then its `arr` times are already live (never from the copy saved on the phone),
    /// so the delay is not counted twice.
    static func callsLive(tripLive: Bool?, usingSaved: Bool, owner: String, wakeOwner: String?, wakeLive: Bool,
                          wakeSaved: Bool) -> Bool {
        guard !usingSaved else { return false }
        if let l = tripLive { return l }
        return wakeOwner == owner && wakeLive && !wakeSaved
    }

    /// (travel S4 review) The gentle wake card's line under its title (`GentleArriveView`): "There at 10:10 · 1.2 km to
    /// go", or the part that is known; nil: nothing known. Without metres there is no "to go" part (never "0 m").
    static func gentleLine(there: String?, toGo: String?) -> String? {
        switch (there, toGo) {
        case let (t?, m?): return "There at " + t + " · " + m + " to go"
        case let (t?, nil): return "There at " + t
        case let (nil, m?): return m + " to go"
        case (nil, nil): return nil
        }
    }

    /// (travel S3b review, change-22, SPEC 4.8 `switchedTo`) A Switch rewrote the next leg onto the ride you chose
    /// (`switchedKey` for leg `switchedLeg`, 0-based): the core is told it was chosen (`switchedTo` = the planned ride, as
    /// Android sends it), so the outcome once that leg runs is "took another", never "made". The planned ride keeps its own
    /// times and its own GPS read: the copy of it among the options is dropped (the core would take that one, without
    /// them). A pick at the change (Faster) is sent as `switchedTo` already and stays as it is.
    static func switched(_ c: TC.ChangeIn, switchedLeg: Int?, switchedKey: String?) -> TC.ChangeIn {
        guard c.switchedTo == nil, !c.isLastLeg, let p = c.planned, let leg = switchedLeg, let key = switchedKey,
              leg == c.nextLeg, key == p.key else { return c }
        var out = c
        out.switchedTo = p.key
        out.options.removeAll { $0.key == p.key }
        return out
    }
}
