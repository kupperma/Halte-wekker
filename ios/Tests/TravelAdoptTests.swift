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
        XCTAssertNotNil(try SourceScan.finds("phase\\s*==\\s*\\.sleeping\\s*\\|\\|\\s*phase\\s*==\\s*\\.awake", adopt),
                        "never while the alarm rings")
        XCTAssertNotNil(try SourceScan.finds("o\\.stop\\.key\\s*==\\s*stopKey", adopt))
        XCTAssertNotNil(try SourceScan.finds("sendTravel\\(\\)", adopt), "the moved leg to the core")
        let notice = try body("private func wayOnNotice\\(")
        XCTAssertNil(try SourceScan.finds("\\.sound\\s*=\\s*\\.", notice), "a quiet notice: no sound")
        let snap = try body("func travelSnapshot\\(")
        XCTAssertNotNil(try SourceScan.finds("wayOn\\s*=\\s*travelWayOn\\(\\)", snap))
        let way = try body("private func travelWayOn\\(")
        XCTAssertNotNil(try SourceScan.finds("owner:\\s*o\\.vehicleId", way))
        let look = try body("private func lookForBetterStop\\(")
        XCTAssertNotNil(try SourceScan.finds("TravelSnap\\.notCalling\\(", look))
        XCTAssertNotNil(try SourceScan.finds("owner:\\s*v\\.tripId", look), "the way on's owner: the calls' trip")
        let offer = try body("private func offerBetterStop\\(")
        XCTAssertNotNil(try SourceScan.finds("wayOnPending\\s*==\\s*nil", offer), "no offer notice when taken by itself")
    }
}
