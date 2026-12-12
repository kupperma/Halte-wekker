import XCTest

/// S2b (SPEC 4.6 rules 7, 8, 10; INV-11, INV-12): the vehicle "boarding" names (dock-11), a start by hand through
/// `byHand` (dock-12, the "your trip" row far from its stop) and the in-ride places, through `TC.step` so the start
/// invariants hold on every event. The shared vectors (tc-start-vectors.json, tc-scenarios-s2b.json) are read by
/// TravelStartTests and TravelScenarioTests.
final class TravelStartS2bTests: XCTestCase {
    private typealias C = TC.LookIn.Candidate

    private func live(_ key: String, line: String = "305", cost: Double = 10, near: Bool = false, planned: Bool = false) -> C {
        C(key: key, line: line, kind: .bus, evidence: .live, costS: cost, onYourRoad: true, planned: planned, nearStop: near)
    }

    private func gps(_ key: String, line: String = "305", cost: Double = 10, near: Bool = false) -> C {
        C(key: key, line: line, kind: .bus, evidence: .gps, costS: cost, gpsAgeS: 10, movesWithYou: true, onYourRoad: true,
          nearStop: near)
    }

    private func timetable(_ key: String, line: String = "305", near: Bool = false, planned: Bool = false) -> C {
        C(key: key, line: line, kind: .bus, evidence: .timetable, onYourRoad: true, planned: planned, nearStop: near)
    }

    private func speed(_ key: String, near: Bool = true) -> C {
        C(key: key, line: "305", kind: .bus, evidence: .speed, nearStop: near)
    }

    private func look(_ t: Double, _ cs: [C], place: String = "board", ready: Bool = false, allowed: Bool = false,
                      ended: [String] = []) -> TC.LookIn {
        TC.LookIn(t: t, place: place, movingMps: 9, movingS: 60, ready: ready, justEnded: ended, timetableAllowed: allowed,
                  candidates: cs)
    }

    private func starts(_ r: TC.Step) -> [(String, String, Bool)] {
        r.effects.compactMap { e in
            if case .startRide(let k, let why, let f) = e { return (k, why, f) }
            return nil
        }
    }

    private func asks(_ r: TC.Step) -> [TC.AskIn] {
        r.effects.compactMap { e in
            if case .ask(let a) = e { return a }
            return nil
        }
    }

    private func logs(_ r: TC.Step) -> [String] {
        r.effects.compactMap { e in
            if case .log(_, let l) = e { return l }
            return nil
        }
    }

    // MARK: rule 7 (dock-11)

    func test_boardingVehicle() {
        // at bus speed near the stop with nothing that fits: no vehicle, so never "boarding"
        XCTAssertNil(TC.Start.boardingVehicle(look(0, [])))
        XCTAssertNil(TC.Start.boardingVehicle(look(0, [speed("s")])))
        // a fit by the timetable alone, near the stop: still not
        XCTAssertNil(TC.Start.boardingVehicle(look(0, [timetable("t", near: true, planned: true)])))
        // an E2 near the stop: that one
        XCTAssertEqual(TC.Start.boardingVehicle(look(0, [live("a", near: true)]))?.key, "a")
        // an E2 away from the stop: none
        XCTAssertNil(TC.Start.boardingVehicle(look(0, [live("a", near: false)])))
        // the best near the stop: an E3 away from it does not hide the E2 at it
        XCTAssertEqual(TC.Start.boardingVehicle(look(0, [gps("g", near: false), live("a", near: true)]))?.key, "a")
        // the best of those near the stop: E3 before E2
        XCTAssertEqual(TC.Start.boardingVehicle(look(0, [live("a", near: true), gps("g", near: true)]))?.key, "g")
        // a ride just ended on it is no candidate (rule 1)
        XCTAssertNil(TC.Start.boardingVehicle(look(0, [live("a", near: true)], ended: ["a"])))
        // one that does not fit you (`fail`) is not either
        var off = live("a", near: true)
        off.fail = "not your way"
        XCTAssertNil(TC.Start.boardingVehicle(look(0, [off])))
    }

    func test_boardingInTheFrame() throws {
        var s = TC.State()
        let r1 = TC.step(&s, .look(look(0, [speed("s")])))
        XCTAssertNil(r1.frame.start?.boardingVehicle)
        XCTAssertEqual(r1.violations, [])
        let r2 = TC.step(&s, .look(look(5, [live("a", line: "158", near: true), timetable("t", planned: true)])))
        XCTAssertEqual(r2.frame.start?.boardingVehicle, "a")
        XCTAssertEqual(r2.violations, [])
        // the canonical frame names it; one without it leaves the key out
        XCTAssertEqual(TravelJSON.start(try XCTUnwrap(r2.frame.start))["boardingVehicle"] as? String, "a")
        XCTAssertNil(TravelJSON.start(try XCTUnwrap(r1.frame.start))["boardingVehicle"])
    }

    func test_inv11() {
        let l = look(0, [live("a", near: false), timetable("t", near: true), live("b", near: true)], ended: ["b"])
        var st = TC.StartFrame(place: "board", best: "a", level: 2, tie: [], looks: 0, decision: .wait, key: nil, why: "", ask: nil)
        st.boardingVehicle = "a"
        let away = TC.Inv.check(frame: TC.Frame(t: 0, start: st), effects: [], look: l)
        XCTAssertEqual(away.map(\.inv), ["INV-11"])
        XCTAssertEqual(away.first?.detail, "not near the stop")
        st.boardingVehicle = "t"
        XCTAssertEqual(TC.Inv.check(frame: TC.Frame(t: 0, start: st), effects: [], look: l).first?.detail, "E1")
        st.boardingVehicle = "b"
        XCTAssertEqual(TC.Inv.check(frame: TC.Frame(t: 0, start: st), effects: [], look: l).first?.detail, "not a candidate that fits")
        // repair: moving, no vehicle named
        let fixed = TC.Inv.repair(frame: TC.Frame(t: 0, start: st), violations: away, vehicle: nil, look: l)
        XCTAssertNil(fixed.start?.boardingVehicle)
        XCTAssertEqual(TC.Inv.repairWords("INV-11"), "moving")
    }

    // MARK: rule 8 (dock-12)

    func test_byHand() {
        XCTAssertEqual(TC.Start.byHand(near: true, metresToStop: 20_000), .start)
        XCTAssertEqual(TC.Start.byHand(near: false, metresToStop: 2400), .farStart)
        XCTAssertEqual(TC.Start.byHand(near: false, metresToStop: 1000), .start)
        XCTAssertEqual(TC.Start.byHand(near: false, metresToStop: 1000.5), .farStart)
        XCTAssertEqual(TC.Start.byHand(near: false, metresToStop: nil), .start)
        XCTAssertEqual(TC.Start.byHand(near: false, metresToStop: .infinity), .start)
        XCTAssertEqual(TC.Start.byHand(TC.UserIn.Hand(key: "k", near: false, metresToStop: 2400, sure: true)), .start)
        XCTAssertEqual(TC.Start.farStartM, 1000)
    }

    /// dock-12: the "your trip" row tapped 2.4 km from its stop with its bus not near you asks "Start anyway?"; said,
    /// it starts; near, it starts at once (never a long-way refusal).
    func test_handThroughTheGate() {
        var s = TC.State()
        let far = TC.UserIn.Hand(key: "305-0001", line: "305", near: false, metresToStop: 2400)
        let r1 = TC.step(&s, .user(TC.UserIn(t: 0, hand: far)))
        XCTAssertTrue(starts(r1).isEmpty)
        XCTAssertEqual(asks(r1), [TC.AskIn(rows: ["305-0001"], loud: false, why: "far from the stop")])
        XCTAssertEqual(logs(r1), ["ride gate · far start 305·0001 · its stop 2400 m"])
        XCTAssertEqual(r1.violations, [])
        // asked again: the ask again, its line once
        let r2 = TC.step(&s, .user(TC.UserIn(t: 5, hand: far)))
        XCTAssertEqual(asks(r2).count, 1)
        XCTAssertEqual(logs(r2), [])
        var sure = far
        sure.sure = true
        let r3 = TC.step(&s, .user(TC.UserIn(t: 9, hand: sure)))
        XCTAssertEqual(starts(r3).map(\.0), ["305-0001"])
        XCTAssertEqual(starts(r3).first?.1, "by hand")
        XCTAssertEqual(starts(r3).first?.2, false)
        XCTAssertEqual(logs(r3), ["ride gate · start 305·0001 · by hand"])
        XCTAssertEqual(r3.violations, [])
        // near: at once
        var s2 = TC.State()
        let near = TC.UserIn.Hand(key: "306-0002", line: "306", near: true, metresToStop: 20_000)
        XCTAssertEqual(starts(TC.step(&s2, .user(TC.UserIn(t: 0, hand: near)))).map(\.0), ["306-0002"])
    }

    /// A start by hand leaves the look's run alone: a ride started by hand without its vehicle still finds it.
    func test_handLeavesTheRun() {
        var s = TC.State()
        _ = TC.step(&s, .look(look(0, [live("a")], ready: false)))
        let before = s.start
        _ = TC.step(&s, .user(TC.UserIn(t: 1, hand: TC.UserIn.Hand(key: "a", near: true))))
        XCTAssertEqual(s.start.run, before.run)
        XCTAssertEqual(s.start.started, before.started)
        XCTAssertEqual(s.start.looks, before.looks)
    }

    func test_inv12() {
        let far = TC.UserIn.Hand(key: "k", line: "305", near: false, metresToStop: 2400)
        let start: [TC.Effect] = [.startRide(vehicleKey: "k", why: "by hand", allowLongWayRefusal: false)]
        let v = TC.Inv.check(frame: TC.Frame(t: 0), effects: start, hand: far)
        XCTAssertEqual(v.map(\.inv), ["INV-12"])
        XCTAssertEqual(v.first?.detail, "by hand 2400 m from the stop, not asked first")
        XCTAssertEqual(TC.Inv.repair(effects: start, violations: v, hand: far),
                       [.ask(TC.AskIn(rows: ["k"], loud: false, why: "far from the stop"))])
        XCTAssertEqual(TC.Inv.repairWords("INV-12"), "asks first")
        // near, or "Start anyway" said, or another key: no violation
        var near = far
        near.near = true
        XCTAssertEqual(TC.Inv.check(frame: TC.Frame(t: 0), effects: start, hand: near), [])
        var sure = far
        sure.sure = true
        XCTAssertEqual(TC.Inv.check(frame: TC.Frame(t: 0), effects: start, hand: sure), [])
        let other: [TC.Effect] = [.startRide(vehicleKey: "x", why: "by hand", allowLongWayRefusal: false)]
        XCTAssertEqual(TC.Inv.check(frame: TC.Frame(t: 0), effects: other, hand: far), [])
        XCTAssertTrue(TC.Inv.all.contains("INV-11") && TC.Inv.all.contains("INV-12"))
    }

    // MARK: rule 10 (in-ride places)

    func test_inRidePlaces() {
        XCTAssertTrue(TC.Start.inRide("nextLeg"))
        XCTAssertTrue(TC.Start.inRide("detect"))
        XCTAssertFalse(TC.Start.inRide("board"))
        // the same rules: a ready E2 starts at once at a change
        var s = TC.State()
        let r = TC.step(&s, .look(look(0, [live("n", line: "1")], place: "nextLeg", ready: true)))
        XCTAssertEqual(starts(r).map(\.0), ["n"])
        XCTAssertEqual(r.frame.start?.place, "nextLeg")
        XCTAssertNil(r.frame.start?.boardingVehicle)
        XCTAssertEqual(r.violations, [])
    }

    /// F10's shape: the next leg's planned bus by its timetable, inside its window, ready: it starts on that look (no
    /// liveness wait), so never later than the field log's start.
    func test_nextLegByTimetable() {
        var s = TC.State()
        let l = look(0, [timetable("bus1", line: "1", planned: true)], place: "nextLeg", ready: true, allowed: true)
        let r = TC.step(&s, .look(l))
        XCTAssertEqual(starts(r).map(\.0), ["bus1"])
        XCTAssertTrue(TC.Start.vehicleless(l))
        XCTAssertEqual(r.violations, [])
    }

    func test_vehicleless() {
        let planned = timetable("p", planned: true)
        XCTAssertTrue(TC.Start.vehicleless(look(0, [planned], place: "nextLeg", allowed: true)))
        // outside its timetable window, or in another place: no start with no vehicle
        XCTAssertFalse(TC.Start.vehicleless(look(0, [planned], place: "nextLeg", allowed: false)))
        XCTAssertFalse(TC.Start.vehicleless(look(0, [planned], place: "detect", allowed: true)))
        XCTAssertFalse(TC.Start.vehicleless(look(0, [planned], place: "board", allowed: true)))
        // the best is another one, live: not the planned ride by its timetable
        XCTAssertFalse(TC.Start.vehicleless(look(0, [planned, live("x")], place: "nextLeg", allowed: true)))
        // the planned ride seen live is E2, not by its timetable
        XCTAssertFalse(TC.Start.vehicleless(look(0, [live("p", planned: true)], place: "nextLeg", allowed: true)))
        // one that does not go where the leg goes does not count against it
        var away = live("x")
        away.fail = "not your way"
        XCTAssertTrue(TC.Start.vehicleless(look(0, [planned, away], place: "nextLeg", allowed: true)))
        XCTAssertFalse(TC.Start.vehicleless(look(0, [], place: "nextLeg", allowed: true)))
    }
}
