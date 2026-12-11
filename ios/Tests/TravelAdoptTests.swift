import XCTest

/// S1u (user decision U3): the way on is taken by itself on a confirmed vehicle whose own calls never reach the leg's
/// stop (SPEC 6 S1u, 7.3 U3; `TC.Adopt`), and the host runs it through its own "Do this" (`TripManager.takeBetterStop`).
/// The F1 shape: the Intercity to Zwolle (own-calls-vectors.json's calls: Breda, Tilburg, 's-Hertogenbosch, Oss, Nijmegen,
/// Zwolle) on a leg to Eindhoven, with the way on from 's-Hertogenbosch. Synthetic times on the base day.
final class TravelAdoptTests: XCTestCase {
    private let t0: Double = 1_797_000_000
    private let shb = TC.StopRef(name: "'s-Hertogenbosch", key: "stop:shertogenbosch", lat: 51.690327, lon: 5.293951)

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
    /// offered by the host; `how` and `choosing` as given.
    private func ride(_ t: Double, how: String = "gps", choosing: Int = 1, wayOn: Bool = true,
                      to: TC.StopRef? = nil) -> TC.RideIn {
        let breda = TC.StopRef(name: "Breda", key: "stop:breda", lat: 51.595234, lon: 4.779853)
        let eindhoven = TC.StopRef(name: "Eindhoven Centraal", short: "Eindhoven", key: "stop:eindhoven",
                                   lat: 51.443106, lon: 5.481364)
        let leg = TC.RideIn.Leg(from: breda, to: to ?? eindhoven, kind: .train, line: "IC", plannedTripId: "T-IC-A",
                                plannedDep: t0 - 60, plannedArr: t0 + 2650, headsign: "Zwolle")
        var r = TC.RideIn(t: t, tz: 3600, legNo: 0, legCount: 2, leg: leg, straightM: 29580, routeVersion: 1,
                          choosing: choosing)
        r.vehicle = TC.RideIn.Vehicle(tripId: "T-IC-A", line: "IC", kind: .train, headsign: "Zwolle", title: "Intercity",
                                      how: how)
        r.calls = TC.RideIn.Calls(owner: "T-IC-A", asOf: t0 - 30, origin: .fetched, list: calls())
        if wayOn {
            r.wayOn = TC.RideIn.WayOn(name: "'s-Hertogenbosch", key: "stop:shertogenbosch", callIndex: 2, at: t0 + 1980,
                                      text: "Get off at 's-Hertogenbosch · then bus 306 · home")
        }
        return r
    }

    private func adopts(_ fx: [TC.Effect]) -> [TC.Effect] {
        fx.filter { e in
            if case .adoptWayOn = e { return true }
            if case .notice = e { return true }
            if case .log(_, let line) = e { return line.hasPrefix("ride edit ·") }
            return false
        }
    }

    /// Taken once, with one notice and one `ride edit ·` line; the host then moves the leg, and the way-on stop is the
    /// frame's target (calls yes): no second notice, no violation.
    func test_takenOnceThenTheTarget() {
        var s = TC.State()
        let a = TC.step(&s, .ride(ride(t0)))
        XCTAssertEqual(a.violations, [])
        XCTAssertEqual(a.frame.ride?.to.calls, .no)
        XCTAssertEqual(adopts(a.effects), [
            .log(kind: .ride, line: "ride edit · v1 wayOn → 's-Hertogenbosch · IC·IC-A doesn’t call at Eindhoven · by engine"),
            .adoptWayOn(vehicleKey: "T-IC-A", stopKey: "stop:shertogenbosch", callIndex: 2),
            .notice(id: "ride.wayOn|1|T-IC-A|stop:eindhoven", kind: "wayOn",
                    title: "Your stop changed to 's-Hertogenbosch; the alarm moved",
                    body: "Get off at 's-Hertogenbosch · then bus 306 · home"),
        ])
        // the same snapshot again (the host hasn't moved the leg yet), and a clock tick: nothing again
        XCTAssertEqual(adopts(TC.step(&s, .ride(ride(t0 + 5))).effects), [])
        XCTAssertEqual(adopts(TC.step(&s, .clock(t: t0 + 20, tz: 3600)).effects), [])
        // the host took it ("Do this"): the leg goes to 's-Hertogenbosch, no offer any more
        let moved = TC.step(&s, .ride(ride(t0 + 30, wayOn: false, to: shb)))
        XCTAssertEqual(moved.violations, [])
        XCTAssertEqual(moved.frame.ride?.to.calls, .yes)
        XCTAssertEqual(moved.frame.ride?.to.index, 2)
        XCTAssertEqual(moved.frame.ride?.to.name, "'s-Hertogenbosch")
        XCTAssertEqual(moved.frame.ride?.key, "1|T-IC-A|stop:shertogenbosch")
        XCTAssertEqual(adopts(moved.effects), [])
        XCTAssertEqual(moved.frame.ride?.lockTitle.contains("doesn’t stop"), false)
    }

    /// Not a confirmed vehicle: picked by hand, by its timetable alone, by your location, or one of several being
    /// chosen between. The offer stays for "Do this".
    func test_onlyOnAConfirmedVehicle() {
        for how in ["hand", "timetable", "location", "none"] {
            var s = TC.State()
            XCTAssertEqual(adopts(TC.step(&s, .ride(ride(t0, how: how))).effects), [], how)
        }
        var live = TC.State()
        XCTAssertEqual(adopts(TC.step(&live, .ride(ride(t0, how: "live"))).effects).count, 3, "live data of its own")
        var choosing = TC.State()
        XCTAssertEqual(adopts(TC.step(&choosing, .ride(ride(t0, choosing: 2))).effects), [], "still choosing")
        var none = TC.State()
        var r = ride(t0)
        r.vehicle = nil
        XCTAssertEqual(adopts(TC.step(&none, .ride(r)).effects), [], "no vehicle yet")
        XCTAssertFalse(TC.Adopt.confirmed(r))
    }

    /// Only when it never reaches the leg's stop, only riding, only a call after the board that is still to come.
    func test_onlyAWayOnStillAhead() {
        let tilburg = TC.StopRef(name: "Tilburg", key: "stop:tilburg", lat: 51.560562, lon: 5.083632)
        var calling = TC.State()
        XCTAssertEqual(adopts(TC.step(&calling, .ride(ride(t0, to: tilburg))).effects), [], "it calls at the leg's stop")
        for phase in [TC.RideIn.Phase.boarding, .transfer] {
            var s = TC.State()
            var r = ride(t0)
            r.phase = phase
            XCTAssertEqual(adopts(TC.step(&s, .ride(r)).effects), [], phase.rawValue)
        }
        var behind = TC.State()
        var r = ride(t0)
        r.boardIndex = 2
        XCTAssertEqual(adopts(TC.step(&behind, .ride(r)).effects), [], "not after the board")
        var passed = TC.State()
        XCTAssertEqual(adopts(TC.step(&passed, .ride(ride(t0 + 1980))).effects), [], "the vehicle is there already")
        var past = TC.State()
        var outside = ride(t0)
        outside.wayOn?.callIndex = 9
        XCTAssertEqual(adopts(TC.step(&past, .ride(outside)).effects), [], "not one of its calls")
        var off = TC.State()
        var picked = ride(t0)
        picked.offPlan = TC.RideIn.OffPlan(name: "Oss", short: "Oss", key: "stop:oss", callIndex: 3)
        XCTAssertEqual(adopts(TC.step(&off, .ride(picked)).effects), [], "an off-plan pick is already the target")
        var other = TC.State()
        var wrongOwner = ride(t0)
        wrongOwner.calls?.owner = "T-IC-B"
        XCTAssertEqual(adopts(TC.step(&other, .ride(wrongOwner)).effects), [], "calls of another trip: not known")
    }

    /// Without the offer's words the notice says why: "This train doesn’t stop at Eindhoven".
    func test_noticeWithoutWords() {
        var s = TC.State()
        var r = ride(t0)
        r.wayOn?.text = nil
        let fx = TC.step(&s, .ride(r)).effects
        XCTAssertTrue(fx.contains(.notice(id: "ride.wayOn|1|T-IC-A|stop:eindhoven", kind: "wayOn",
                                          title: "Your stop changed to 's-Hertogenbosch; the alarm moved",
                                          body: "This train doesn’t stop at Eindhoven")))
    }

    /// The host's index of the way-on stop in the vehicle's calls: the offer's own when it is that place; else by time
    /// on a loop; a loop pass that can't be told gives none (nothing is taken by itself).
    func test_wayOnIndex() {
        let a = GeoPoint(lat: 51.690327, lon: 5.293951)
        let b = GeoPoint(lat: 51.765186, lon: 5.531079)
        let calls: [TravelSnap.Stop] = [TravelSnap.Stop(name: "A", point: a, arrival: 100),
                                        TravelSnap.Stop(name: "B", point: b, arrival: 200),
                                        TravelSnap.Stop(name: "A", point: a, arrival: 300)]
        XCTAssertEqual(TravelSnap.wayOnIndex(TravelSnap.Stop(name: "B", point: b, arrival: 200), hint: 1, in: calls), 1)
        XCTAssertEqual(TravelSnap.wayOnIndex(TravelSnap.Stop(name: "B", point: b, arrival: nil), hint: 0, in: calls), 1,
                       "the hint is another place: the one call there")
        XCTAssertEqual(TravelSnap.wayOnIndex(TravelSnap.Stop(name: "A", point: a, arrival: 310), hint: nil, in: calls), 2)
        XCTAssertNil(TravelSnap.wayOnIndex(TravelSnap.Stop(name: "A", point: a, arrival: nil), hint: nil, in: calls),
                     "a loop pass that can't be told")
        XCTAssertNil(TravelSnap.wayOnIndex(TravelSnap.Stop(name: "C", point: GeoPoint(lat: 52, lon: 6), arrival: 200),
                                           hint: 1, in: calls))
    }

    /// The frame's "never reaches the leg's stop" for the vehicle you're on (the planned ride too).
    func test_notCalling() {
        var s = TC.State()
        let f = TC.step(&s, .ride(ride(t0, wayOn: false))).frame.ride
        XCTAssertTrue(TravelSnap.notCalling(f, tripId: "T-IC-A"))
        XCTAssertFalse(TravelSnap.notCalling(f, tripId: "T-IC-B"))
        XCTAssertFalse(TravelSnap.notCalling(nil, tripId: "T-IC-A"))
        let shbFrame = TC.step(&s, .ride(ride(t0 + 30, wayOn: false, to: shb))).frame.ride
        XCTAssertFalse(TravelSnap.notCalling(shbFrame, tripId: "T-IC-A"))
    }

    /// The host: the snapshot carries the offer, the effect runs "Do this" (never while it rings, only for that offer
    /// and vehicle) after the step that sent it, and the way on is looked for when the frame says it never gets there.
    func test_hostTakesItThroughDoThis() throws {
        let text = try TravelFiles.source("ios/App/TripManager.swift")
        func body(_ decl: String) throws -> String { try XCTUnwrap(try SourceScan.body(text, decl), decl) }
        let send = try body("func sendTravel\\(")
        XCTAssertNotNil(try SourceScan.finds("runTravel\\(", send))
        let run = try body("private func runTravel\\(")
        XCTAssertNotNil(try SourceScan.finds("\\.adoptWayOn", run))
        XCTAssertNotNil(try SourceScan.finds("Task\\s*\\{\\s*@MainActor", run), "after the step, not inside it")
        let adopt = try body("private func adoptWayOn\\(")
        XCTAssertNotNil(try SourceScan.finds("takeBetterStop\\(byItself:\\s*true\\)", adopt))
        XCTAssertNotNil(try SourceScan.finds("phase\\s*==\\s*\\.sleeping\\s*\\|\\|\\s*phase\\s*==\\s*\\.awake", adopt),
                        "never while the alarm rings")
        XCTAssertNotNil(try SourceScan.finds("o\\.stop\\.key\\s*==\\s*stopKey", adopt))
        XCTAssertNil(try SourceScan.finds("\\.sound\\s*=\\s*\\.", adopt), "a quiet notice: no sound")
        let snap = try body("func travelSnapshot\\(")
        XCTAssertNotNil(try SourceScan.finds("wayOn\\s*=\\s*travelWayOn\\(\\)", snap))
        let look = try body("private func lookForBetterStop\\(")
        XCTAssertNotNil(try SourceScan.finds("TravelSnap\\.notCalling\\(", look))
        let offer = try body("private func offerBetterStop\\(")
        XCTAssertNotNil(try SourceScan.finds("wayOnPending\\s*==\\s*nil", offer), "no offer notice when taken by itself")
    }
}
