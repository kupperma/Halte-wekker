import XCTest

/// S1u (user decision U3): rule 13, the way on adopted on a confirmed vehicle whose own calls never reach the leg's stop
/// (SPEC 6 S1u; `TC.Ride.adopt`, the shared vectors are tc-ride-vectors.json `wayOn` and tc-scenarios-s1u.json), and the
/// host runs it through its own "Do this" (`TripManager.takeBetterStop`). The F1 shape: the Intercity to Zwolle
/// (own-calls-vectors.json's calls: Breda, Tilburg, 's-Hertogenbosch, Oss, Nijmegen, Zwolle) on a leg to Eindhoven, with
/// the way on from 's-Hertogenbosch. Synthetic times on the base day.
final class TravelAdoptTests: XCTestCase {
    private let t0: Double = 1_797_000_000
    private let shb = TC.StopRef(name: "'s-Hertogenbosch", key: "stop:shertogenbosch", lat: 51.690327, lon: 5.293951)
    private let id = "ride.wayOn|1|T-IC-A|stop:shertogenbosch"

    private func calls() -> [TC.RideIn.Call] {
        [TC.RideIn.Call(name: "Breda", key: "stop:breda", lat: 51.595234, lon: 4.779853, arr: t0 - 60, sched: t0 - 60),
         TC.RideIn.Call(name: "Tilburg", key: "stop:tilburg", lat: 51.560562, lon: 5.083632, arr: t0 + 900, sched: t0 + 900),
         TC.RideIn.Call(name: "'s-Hertogenbosch", key: "stop:shertogenbosch", lat: 51.690327, lon: 5.293951,
                        arr: t0 + 1980, sched: t0 + 1980),
         TC.RideIn.Call(name: "Oss", key: "stop:oss", lat: 51.765186, lon: 5.531079, arr: t0 + 2940, sched: t0 + 2940),
         TC.RideIn.Call(name: "Nijmegen", key: "stop:nijmegen", lat: 51.844013, lon: 5.853047, arr: t0 + 3900, sched: t0 + 3900),
         TC.RideIn.Call(name: "Zwolle", key: "stop:zwolle", lat: 52.50454, lon: 6.091076, arr: t0 + 8580, sched: t0 + 8580)]
    }

    /// The F1 shape at `t`: riding the planned IC, which never calls at Eindhoven, the way on from 's-Hertogenbosch
    /// offered by the host from its calls; `how` and `choosing` as given; `to` the leg's stop once the host moved it.
    private func ride(_ t: Double, how: String = "gps", choosing: Int = 1, wayOn: Bool = true, legNo: Int = 0,
                      to: TC.StopRef? = nil) -> TC.RideIn {
        let breda = TC.StopRef(name: "Breda", key: "stop:breda", lat: 51.595234, lon: 4.779853)
        let eindhoven = TC.StopRef(name: "Eindhoven Centraal", short: "Eindhoven", key: "stop:eindhoven",
                                   lat: 51.443106, lon: 5.481364)
        let leg = TC.RideIn.Leg(from: breda, to: to ?? eindhoven, kind: .train, line: "IC", plannedTripId: "T-IC-A",
                                plannedDep: t0 - 60, plannedArr: t0 + 2650, headsign: "Zwolle")
        var r = TC.RideIn(t: t, tz: 3600, legNo: legNo, legCount: 2, leg: leg, straightM: 29580, routeVersion: 1,
                          choosing: choosing)
        r.vehicle = TC.RideIn.Vehicle(tripId: "T-IC-A", line: "IC", kind: .train, headsign: "Zwolle", title: "Intercity",
                                      how: how)
        r.calls = TC.RideIn.Calls(owner: "T-IC-A", asOf: t0 - 30, origin: .fetched, list: calls())
        if wayOn {
            r.wayOn = TC.RideIn.WayOn(owner: "T-IC-A", name: "'s-Hertogenbosch", key: "stop:shertogenbosch",
                                      lat: 51.690327, lon: 5.293951)
        }
        return r
    }

    /// The effects of rule 13: `adoptWayOn`, `notice` and the `ride edit ·` lines.
    private func adopts(_ fx: [TC.Effect]) -> [TC.Effect] {
        fx.filter { e in
            if case .adoptWayOn = e { return true }
            if case .notice = e { return true }
            if case .log(_, let line) = e { return line.hasPrefix("ride edit ·") }
            return false
        }
    }

    /// Adopted once with one `ride edit ·` line; the frame stays the host's (calls no) until the host moved the leg; the
    /// first snapshot of the moved leg gives the one notice, and the way-on stop is the frame's target (calls yes).
    func test_adoptedThenNoticedOnceTheLegMoved() {
        var s = TC.State()
        let a = TC.step(&s, .ride(ride(t0)))
        XCTAssertEqual(a.violations, [])
        XCTAssertEqual(a.frame.ride?.to.calls, .no)
        XCTAssertEqual(adopts(a.effects), [
            .adoptWayOn(id: id, legNo: 0, vehicleKey: "T-IC-A", stopKey: "stop:shertogenbosch", name: "'s-Hertogenbosch",
                        callIndex: 2),
            .log(kind: .ride, line: "ride edit · wayOn → 's-Hertogenbosch · IC·IC-A doesn’t call at Eindhoven · by engine"),
        ])
        XCTAssertEqual(s.ride.adopted?.stopKey, "stop:shertogenbosch")
        // the same snapshot again (the host hasn't moved the leg yet), and a clock tick: nothing again
        XCTAssertEqual(adopts(TC.step(&s, .ride(ride(t0 + 5))).effects), [])
        XCTAssertEqual(adopts(TC.step(&s, .clock(t: t0 + 20, tz: 3600)).effects), [])
        // the host took it ("Do this"): the leg goes to 's-Hertogenbosch, no offer any more
        let moved = TC.step(&s, .ride(ride(t0 + 30, wayOn: false, to: shb)))
        XCTAssertEqual(moved.violations, [])
        XCTAssertEqual(adopts(moved.effects), [
            .notice(id: id, kind: "wayOn", title: "Your stop changed to 's-Hertogenbosch; the alarm moved",
                    body: "This train doesn’t stop at Eindhoven"),
        ])
        XCTAssertEqual(moved.frame.ride?.to.calls, .yes)
        XCTAssertEqual(moved.frame.ride?.to.index, 2)
        XCTAssertEqual(moved.frame.ride?.key, "1|T-IC-A|stop:shertogenbosch")
        XCTAssertNil(s.ride.adopted)
        XCTAssertEqual(adopts(TC.step(&s, .ride(ride(t0 + 60, wayOn: false, to: shb))).effects), [], "said once")
    }

    /// Adopted, but the next snapshot is another leg (or vehicle): dropped unsaid, also when that leg ends there too.
    func test_anotherLegDropsIt() {
        var s = TC.State()
        XCTAssertEqual(adopts(TC.step(&s, .ride(ride(t0))).effects).count, 2)
        XCTAssertEqual(adopts(TC.step(&s, .ride(ride(t0 + 30, wayOn: false, legNo: 1, to: shb))).effects), [])
        XCTAssertNil(s.ride.adopted)
        XCTAssertEqual(adopts(TC.step(&s, .ride(ride(t0 + 60, wayOn: false, to: shb))).effects), [], "gone for good")
        var v = TC.State()
        XCTAssertEqual(adopts(TC.step(&v, .ride(ride(t0))).effects).count, 2)
        var other = ride(t0 + 30, wayOn: false, to: shb)
        other.vehicle?.tripId = "T-IC-B"
        other.calls?.owner = "T-IC-B"
        XCTAssertEqual(adopts(TC.step(&v, .ride(other)).effects), [])
        XCTAssertNil(v.ride.adopted)
    }

    /// Not a confirmed vehicle: picked by hand, by its timetable alone, by your location, or one of several being
    /// chosen between. The offer stays for "Do this".
    func test_onlyOnAConfirmedVehicle() {
        for how in ["hand", "timetable", "location", "none"] {
            var s = TC.State()
            XCTAssertEqual(adopts(TC.step(&s, .ride(ride(t0, how: how))).effects), [], how)
            XCTAssertNil(TC.Ride.wayOn(ride(t0, how: how)), how)
        }
        var live = TC.State()
        XCTAssertEqual(adopts(TC.step(&live, .ride(ride(t0, how: "live"))).effects).count, 2, "live data of its own")
        var choosing = TC.State()
        XCTAssertEqual(adopts(TC.step(&choosing, .ride(ride(t0, choosing: 2))).effects), [], "still choosing")
        var none = TC.State()
        var r = ride(t0)
        r.vehicle = nil
        XCTAssertEqual(adopts(TC.step(&none, .ride(r)).effects), [], "no vehicle yet")
    }

    /// (S2a carry-over, rule 13 with an NS "ends early" cut) The leg goes to Nijmegen, which the IC calls at on its
    /// timetable, but it ends at 's-Hertogenbosch today: the way on is judged on the calls the cut leaves, as the frame's
    /// target is, so the way on from 's-Hertogenbosch is adopted; a way on past the cut (Oss) never is; another trip's
    /// cut changes nothing. Before this the core built its target from the uncut calls, so the leg's stop still "called"
    /// and nothing was adopted while the frame said "ends at 's-Hertogenbosch today".
    func test_wayOnWithCutAt() {
        let nijmegen = TC.StopRef(name: "Nijmegen", key: "stop:nijmegen", lat: 51.844013, lon: 5.853047)
        var cut = ride(t0, to: nijmegen)
        XCTAssertNil(TC.Ride.wayOn(cut), "no cut: it calls at Nijmegen")
        cut.cutAt = TC.RideIn.CutAt(owner: "T-IC-A", stopKey: "stop:shertogenbosch", name: "'s-Hertogenbosch")
        XCTAssertEqual(TC.Ride.wayOn(cut), 2, "the cut stop is the way on")
        var s = TC.State()
        let a = TC.step(&s, .ride(cut))
        XCTAssertEqual(a.frame.ride?.to.calls, .no)
        XCTAssertEqual(a.frame.ride?.to.cutAt, "'s-Hertogenbosch")
        XCTAssertEqual(a.effects.filter { if case .adoptWayOn = $0 { return true } else { return false } }.count, 1)
        var past = cut
        past.wayOn = TC.RideIn.WayOn(owner: "T-IC-A", name: "Oss", key: "stop:oss", lat: 51.765186, lon: 5.531079)
        XCTAssertNil(TC.Ride.wayOn(past), "a way on past the cut is not one")
        var other = cut
        other.cutAt?.owner = "T-IC-B"
        XCTAssertNil(TC.Ride.wayOn(other), "another trip's notice cuts nothing")
    }

    /// Only when it never reaches the leg's stop, only riding, only a call of its own after the board.
    func test_onlyAWayOnOfItsOwnCallsAhead() {
        let tilburg = TC.StopRef(name: "Tilburg", key: "stop:tilburg", lat: 51.560562, lon: 5.083632)
        XCTAssertNil(TC.Ride.wayOn(ride(t0, to: tilburg)), "it calls at the leg's stop")
        for phase in [TC.RideIn.Phase.boarding, .transfer] {
            var r = ride(t0)
            r.phase = phase
            XCTAssertNil(TC.Ride.wayOn(r), phase.rawValue)
        }
        var behind = ride(t0)
        behind.boardIndex = 2
        XCTAssertNil(TC.Ride.wayOn(behind), "not after the board")
        var far = ride(t0)
        far.wayOn?.lat = 52.0
        far.wayOn?.lon = 6.0
        XCTAssertNil(TC.Ride.wayOn(far), "not one of its calls")
        var picked = ride(t0)
        picked.offPlan = TC.RideIn.OffPlan(name: "Oss", short: "Oss", key: "stop:oss", callIndex: 3)
        XCTAssertNil(TC.Ride.wayOn(picked), "an off-plan pick is already the target")
        var wrongCalls = ride(t0)
        wrongCalls.calls?.owner = "T-IC-B"
        XCTAssertNil(TC.Ride.wayOn(wrongCalls), "calls of another trip: not known")
        var wrongWayOn = ride(t0)
        wrongWayOn.wayOn?.owner = "T-IC-B"
        XCTAssertNil(TC.Ride.wayOn(wrongWayOn), "planned from another trip's calls")
        XCTAssertEqual(TC.Ride.wayOn(ride(t0)), 2)
    }

    /// The frame's "never reaches the leg's stop" for the vehicle you're on (the planned ride too), on this leg only.
    func test_notCalling() {
        var s = TC.State()
        let f = TC.step(&s, .ride(ride(t0, wayOn: false))).frame.ride
        XCTAssertTrue(TravelSnap.notCalling(f, tripId: "T-IC-A", legIndex: 0))
        XCTAssertFalse(TravelSnap.notCalling(f, tripId: "T-IC-A", legIndex: 1), "a frame of another leg")
        XCTAssertFalse(TravelSnap.notCalling(f, tripId: "T-IC-B", legIndex: 0))
        XCTAssertFalse(TravelSnap.notCalling(nil, tripId: "T-IC-A", legIndex: 0))
        let shbFrame = TC.step(&s, .ride(ride(t0 + 30, wayOn: false, to: shb))).frame.ride
        XCTAssertFalse(TravelSnap.notCalling(shbFrame, tripId: "T-IC-A", legIndex: 0))
    }

    /// (review, high) The `how` the host sends comes from its own evidence now, never from the path the ride started
    /// on. The reviewer's case: the matcher's best was a candidate judged by its times alone (no GPS of its own, no live
    /// data), started with `byTimetable` false. It used to go as "gps" and the core
    /// moved the wake target to a stop on that guessed vehicle's route; now it goes as "timetable" and the offer waits
    /// for "Do this".
    func test_howIsTheHostsOwnEvidence() {
        let guess: String = TravelSnap.how(byHand: false, byTimetable: false, ownGPS: false, ownLive: false)
        XCTAssertEqual(guess, "timetable")
        var s = TC.State()
        XCTAssertEqual(adopts(TC.step(&s, .ride(ride(t0, how: guess))).effects), [], "a guess: no adoption")
        XCTAssertNil(s.ride.adopted)
        // its own GPS fitted you lately: confirmed, adopted (the F1 shape)
        let gps: String = TravelSnap.how(byHand: false, byTimetable: false, ownGPS: true, ownLive: false)
        XCTAssertEqual(gps, "gps")
        var g = TC.State()
        XCTAssertEqual(adopts(TC.step(&g, .ride(ride(t0, how: gps))).effects).count, 2)
        // its own fresh live data at your stop, chosen by the matcher: confirmed
        XCTAssertEqual(TravelSnap.how(byHand: false, byTimetable: false, ownGPS: false, ownLive: true), "live")
        // "took the planned one" with no match: live data of that trip says nothing about you being on it
        XCTAssertEqual(TravelSnap.how(byHand: false, byTimetable: true, ownGPS: false, ownLive: true), "timetable")
        // ...until its own GPS fits you
        XCTAssertEqual(TravelSnap.how(byHand: false, byTimetable: true, ownGPS: true, ownLive: false), "gps")
        // by hand stays by hand (the kicker "You picked"; never adopted)
        XCTAssertEqual(TravelSnap.how(byHand: true, byTimetable: false, ownGPS: true, ownLive: true), "hand")
    }

    /// (review) Live data bound to your stop: the vehicle's own time there, fetched and within its source's limit; the
    /// copy saved on the phone, another trip's time, an old time or a timetable time are not.
    func test_ownLive() {
        func wake(_ owner: String = "T-IC-A", at: Double? = 1_797_002_000, asOf: Double, origin: TC.TimeIn.Origin = .fetched)
            -> TC.TimeIn {
            TC.TimeIn(owner: owner, stopKey: "stop:x", at: at, scheduled: 1_797_001_900, source: .transitous, asOf: asOf,
                      origin: origin)
        }
        XCTAssertTrue(TravelSnap.ownLive([wake(asOf: t0 - 240)], owner: "T-IC-A", t: t0), "at the limit")
        XCTAssertFalse(TravelSnap.ownLive([wake(asOf: t0 - 241)], owner: "T-IC-A", t: t0), "older than its limit")
        XCTAssertFalse(TravelSnap.ownLive([wake(asOf: t0 - 10, origin: .saved)], owner: "T-IC-A", t: t0), "saved copy")
        XCTAssertFalse(TravelSnap.ownLive([wake("T-IC-B", asOf: t0 - 10)], owner: "T-IC-A", t: t0), "another trip")
        XCTAssertFalse(TravelSnap.ownLive([wake(at: nil, asOf: t0 - 10)], owner: "T-IC-A", t: t0), "timetable only")
        XCTAssertFalse(TravelSnap.ownLive([], owner: "T-IC-A", t: t0), "nothing")
        let ov = TC.TimeIn(owner: "T-IC-A", stopKey: "stop:x", at: t0 + 600, scheduled: nil, source: .ovapi, asOf: t0 - 300)
        XCTAssertTrue(TravelSnap.ownLive([ov], owner: "T-IC-A", t: t0), "OVapi's trip update within 300 s")
    }

    /// (review) A vehicle whose own calls come within 1500 m of the leg's stop is a near miss (another name, across the
    /// road), where "it never gets there" may be a wrong verdict: not taken by itself. The F1 shape is far from it.
    func test_nearMiss() {
        let eindhoven = GeoPoint(lat: 51.443106, lon: 5.481364)
        let ic: [GeoPoint] = calls().map { GeoPoint(lat: $0.lat ?? 0, lon: $0.lon ?? 0) }
        XCTAssertFalse(TravelSnap.passesNear(ic, stop: eindhoven), "the IC to Zwolle never comes near Eindhoven")
        let across = GeoPoint(lat: 51.443106 + 0.0072, lon: 5.481364)       // about 800 m north
        XCTAssertTrue(TravelSnap.passesNear(ic + [across], stop: eindhoven))
        let further = GeoPoint(lat: 51.443106 + 0.0144, lon: 5.481364)      // about 1600 m north
        XCTAssertFalse(TravelSnap.passesNear([further], stop: eindhoven))
        XCTAssertFalse(TravelSnap.passesNear([], stop: eindhoven))
    }

    /// (review) The host takes an adopted way on only for that offer and vehicle, riding (not while it rings), on a
    /// vehicle confirmed now, and a stop still more than a minute ahead; else the offer stays, and it says why.
    func test_hostRefusal() {
        func why(sameOffer: Bool = true, sameVehicle: Bool = true, riding: Bool = true, how: String = "gps",
                 reachesIn: Double = 600) -> String? {
            TravelSnap.wayOnRefusal(sameOffer: sameOffer, sameVehicle: sameVehicle, riding: riding, how: how,
                                    reachesIn: reachesIn)
        }
        XCTAssertNil(why())
        XCTAssertNil(why(how: "live"))
        XCTAssertEqual(why(sameOffer: false), "the offer moved on")
        XCTAssertEqual(why(sameVehicle: false), "another vehicle now")
        XCTAssertEqual(why(riding: false), "the alarm rings")
        XCTAssertEqual(why(how: "timetable"), "not confirmed by its own GPS or live data (timetable)")
        XCTAssertEqual(why(how: "hand"), "not confirmed by its own GPS or live data (hand)")
        XCTAssertEqual(why(reachesIn: 60), "it reaches that stop within a minute, or passed it")
        XCTAssertEqual(why(reachesIn: -300), "it reaches that stop within a minute, or passed it", "already passed")
        XCTAssertNil(why(reachesIn: 61))
    }

    /// The host: the snapshot carries the offer with its owner, the effect runs "Do this" (never while it rings, only
    /// for that offer and vehicle) after the step that sent it, then the moved leg goes to the core, whose notice is
    /// posted quietly; and the way on is looked for when the frame says it never gets there.
    func test_hostTakesItThroughDoThis() throws {
        let text = try TravelFiles.source("ios/App/TripManager.swift")
        func body(_ decl: String) throws -> String { try XCTUnwrap(try SourceScan.body(text, decl), decl) }
        let send = try body("func sendTravel\\(")
        XCTAssertNotNil(try SourceScan.finds("runTravel\\(", send))
        let run = try body("private func runTravel\\(")
        XCTAssertNotNil(try SourceScan.finds("\\.adoptWayOn", run))
        XCTAssertNotNil(try SourceScan.finds("Task\\s*\\{\\s*@MainActor", run), "after the step, not inside it")
        XCTAssertNotNil(try SourceScan.finds("wayOnNotice\\(", run))
        let adopt = try body("private func adoptWayOn\\(")
        XCTAssertNotNil(try SourceScan.finds("takeBetterStop\\(byItself:\\s*true\\)", adopt))
        XCTAssertNotNil(try SourceScan.finds("how\\s*=\\s*travelHow\\(", adopt), "confirmed by its evidence now (review)")
        XCTAssertNotNil(try SourceScan.finds("TravelSnap\\.wayOnRefusal\\(", adopt))
        XCTAssertNotNil(try SourceScan.finds("postBetterStopNotice\\(", adopt), "not taken: its quiet word after all")
        XCTAssertNotNil(try SourceScan.finds("phase\\s*==\\s*\\.sleeping\\s*\\|\\|\\s*phase\\s*==\\s*\\.awake", adopt),
                        "never while the alarm rings")
        XCTAssertNotNil(try SourceScan.finds("o\\.stop\\.key\\s*==\\s*stopKey", adopt))
        XCTAssertNotNil(try SourceScan.finds("sendTravel\\(\\)", adopt), "the moved leg to the core")
        let notice = try body("private func wayOnNotice\\(")
        XCTAssertNil(try SourceScan.finds("\\.sound\\s*=\\s*\\.", notice), "a quiet notice: no sound")
        let snap = try body("func travelSnapshot\\(")
        XCTAssertNotNil(try SourceScan.finds("wayOn\\s*=\\s*travelWayOn\\(now:", snap))
        XCTAssertNotNil(try SourceScan.finds("how:\\s*String\\s*=\\s*travelHow\\(", snap), "the host's evidence (review)")
        let snapRange: ClosedRange<Int> = try XCTUnwrap(try SourceScan.bodyRange(text, "func travelSnapshot\\("))
        let snapRaw: String = SourceScan.slice(text, snapRange)
        XCTAssertNil(try SourceScan.finds("byTimetable\\s*\\?\\s*\"timetable\"\\s*:\\s*\"gps\"", snapRaw),
                     "never \"gps\" by the start path")
        let how = try body("private func travelHow\\(")
        XCTAssertNotNil(try SourceScan.finds("WrongBus\\.sure\\(gpsRuns\\[v\\.tripId\\]", how), "its own GPS, sure")
        XCTAssertNotNil(try SourceScan.finds("TravelSnap\\.ownLive\\(", how))
        XCTAssertNotNil(try SourceScan.finds("TravelSnap\\.how\\(", how))
        let way = try body("private func travelWayOn\\(")
        XCTAssertNotNil(try SourceScan.finds("owner:\\s*o\\.vehicleId", way))
        XCTAssertNotNil(try SourceScan.finds("phase\\s*==\\s*\\.sleeping\\s*\\|\\|\\s*phase\\s*==\\s*\\.awake", way),
                        "no way on while it rings (review)")
        XCTAssertNotNil(try SourceScan.finds("TC\\.Ride\\.wayOnAhead", way), "no way on to a stop behind (review)")
        XCTAssertNotNil(try SourceScan.finds("TravelSnap\\.passesNear\\(", way), "no way on taken by itself on a near miss")
        XCTAssertNotNil(try SourceScan.finds("vehicleStopsOwner\\s*==\\s*o\\.vehicleId", way))
        let take = try body("func takeBetterStop\\(")
        let check = try XCTUnwrap(take.range(of: "betterStopApplies("), "plan checked by itself (review)")
        let clear = try XCTUnwrap(take.range(of: "betterOffer = nil"))
        XCTAssertLessThan(check.lowerBound, clear.lowerBound, "checked before the offer is cleared")
        let look = try body("private func lookForBetterStop\\(")
        XCTAssertNotNil(try SourceScan.finds("TravelSnap\\.notCalling\\(", look))
        XCTAssertNotNil(try SourceScan.finds("owner:\\s*v\\.tripId", look), "the way on's owner: the calls' trip")
        let offer = try body("private func offerBetterStop\\(")
        XCTAssertNotNil(try SourceScan.finds("wayOnPending\\s*==\\s*nil", offer), "no offer notice when taken by itself")
    }
}
