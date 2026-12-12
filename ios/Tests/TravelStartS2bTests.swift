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
        // an E2 near the stop: that one, as the look has it
        XCTAssertEqual(TC.Start.boardingVehicle(look(0, [live("a", line: "158", near: true)])),
                       TC.Boarding(key: "a", line: "158", kind: .bus, level: 2))
        // an E2 away from the stop: none
        XCTAssertNil(TC.Start.boardingVehicle(look(0, [live("a", near: false)])))
        // the best near the stop: an E3 away from it does not hide the E2 at it
        XCTAssertEqual(TC.Start.boardingVehicle(look(0, [gps("g", near: false), live("a", near: true)]))?.key, "a")
        // the best of those near the stop: E3 before E2
        XCTAssertEqual(TC.Start.boardingVehicle(look(0, [live("a", near: true), gps("g", near: true)]))?.level, 3)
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
        XCTAssertEqual(r2.frame.start?.boardingVehicle, TC.Boarding(key: "a", line: "158", kind: .bus, level: 2))
        XCTAssertEqual(r2.violations, [])
        // the canonical frame names it as an object; one without it leaves the key out
        let b = try XCTUnwrap(TravelJSON.start(try XCTUnwrap(r2.frame.start))["boardingVehicle"] as? [String: Any])
        XCTAssertEqual(TravelJSON.canonical(b), "{\"key\":\"a\",\"kind\":\"bus\",\"level\":2,\"line\":\"158\"}")
        XCTAssertNil(TravelJSON.start(try XCTUnwrap(r1.frame.start))["boardingVehicle"])
    }

    /// The dock's projection: "boarding" names the vehicle; speed alone is the pick ask, never the planned line.
    func test_board() {
        var st = TC.StartFrame(place: "board", best: nil, level: nil, tie: [], looks: 0, decision: .wait, key: nil, why: "",
                               ask: nil)
        XCTAssertEqual(TC.Start.board(st, moving: false), TC.Board(state: .none, title: nil))
        XCTAssertEqual(TC.Start.board(st, moving: true), TC.Board(state: .moving, title: "Are you on a bus or train?"))
        XCTAssertEqual(TC.Start.board(nil, moving: true).state, .moving)
        st.boardingVehicle = TC.Boarding(key: "a", line: "305", kind: .bus, level: 2)
        XCTAssertEqual(TC.Start.board(st, moving: false), TC.Board(state: .boarding, title: "On the 305? Checking\u{2026}"))
        XCTAssertEqual(TC.Start.boardName(line: "IC", isTrain: true), "Intercity")
        XCTAssertEqual(TC.Start.boardName(line: "SPR", isTrain: true), "Sprinter")
        XCTAssertEqual(TC.Start.boardName(line: "", isTrain: true), "train")
        XCTAssertEqual(TC.Start.boardName(line: "ICE", isTrain: true), "ICE")
        XCTAssertEqual(TC.Start.boardName(line: "", isTrain: false), "bus")
        XCTAssertEqual(TC.Start.boardName(line: "IC", isTrain: false), "IC")
    }

    func test_inv11() {
        let l = look(0, [live("a", near: false), timetable("t", near: true), live("b", near: true)], ended: ["b"])
        var st = TC.StartFrame(place: "board", best: "a", level: 2, tie: [], looks: 0, decision: .wait, key: nil, why: "", ask: nil)
        st.boardingVehicle = TC.Boarding(key: "a", line: "305", kind: .bus, level: 2)
        let away = TC.Inv.check(frame: TC.Frame(t: 0, start: st), effects: [], look: l)
        XCTAssertEqual(away.map(\.inv), ["INV-11"])
        XCTAssertEqual(away.first?.detail, "not near the stop")
        st.boardingVehicle = TC.Boarding(key: "t", line: "305", kind: .bus, level: 1)
        XCTAssertEqual(TC.Inv.check(frame: TC.Frame(t: 0, start: st), effects: [], look: l).first?.detail, "below E2")
        st.boardingVehicle = TC.Boarding(key: "b", line: "305", kind: .bus, level: 2)
        XCTAssertEqual(TC.Inv.check(frame: TC.Frame(t: 0, start: st), effects: [], look: l).first?.detail, "not a candidate")
        // repair: moving, no vehicle named
        let fixed = TC.Inv.repair(frame: TC.Frame(t: 0, start: st), violations: away, vehicle: nil, look: l)
        XCTAssertNil(fixed.start?.boardingVehicle)
        XCTAssertEqual(TC.Start.board(fixed.start, moving: TC.Start.atSpeed(l)).state, .moving)
        XCTAssertEqual(TC.Inv.repairWords("INV-11"), "moving")
        // the gate's own, as the look has it, and the dock's title naming it: holds; another title does not
        let near = look(0, [live("a", line: "305", near: true)])
        st.boardingVehicle = TC.Boarding(key: "a", line: "305", kind: .bus, level: 2)
        XCTAssertEqual(TC.Inv.check(frame: TC.Frame(t: 0, start: st), effects: [], look: near), [])
        st.boardingVehicle = TC.Boarding(key: "a", line: "306", kind: .bus, level: 2)
        XCTAssertEqual(TC.Inv.check(frame: TC.Frame(t: 0, start: st), effects: [], look: near).first?.detail,
                       "not as the look has it")
        st.boardingVehicle = TC.Boarding(key: "a", line: "305", kind: .bus, level: 2)
        let other = TC.Board(state: .boarding, title: "On the 306? Checking\u{2026}")
        XCTAssertEqual(TC.Inv.check(frame: TC.Frame(t: 0, start: st), effects: [], look: near, board: other).first?.detail,
                       "the title does not name it")
        // "boarding" with no vehicle never shows
        st.boardingVehicle = nil
        let v = TC.Inv.check(frame: TC.Frame(t: 0, start: st), effects: [], look: look(0, []), board: other)
        XCTAssertEqual(v, [TC.Violation(inv: "INV-11", key: "", detail: "boarding without a vehicle")])
    }

    // MARK: rule 8 (dock-12)

    func test_byHand() {
        XCTAssertEqual(TC.Start.byHand(near: true, metresToStop: 20_000), .start)
        XCTAssertEqual(TC.Start.byHand(near: false, metresToStop: 2400), .farStart)
        XCTAssertEqual(TC.Start.byHand(near: false, metresToStop: 1000), .start)
        XCTAssertEqual(TC.Start.byHand(near: false, metresToStop: 1000.5), .farStart)
        XCTAssertEqual(TC.Start.byHand(near: false, metresToStop: nil), .start)
        // (S2b fix) an infinite distance is more than 1000 m, as Android reads rule 8 (nil: not known, never asks)
        XCTAssertEqual(TC.Start.byHand(near: false, metresToStop: .infinity), .farStart)
        XCTAssertEqual(TC.Start.farStartM, 1000)
    }

    /// dock-12: the "your trip" row tapped 2.4 km from its stop with its bus not near you asks "Start anyway?"; said
    /// after that ask, it starts; near, it starts at once (never a long-way refusal).
    func test_handThroughTheGate() {
        var s = TC.State()
        let far = TC.UserIn.Hand(key: "305-0001", line: "305", near: false, metresToStop: 2400)
        let r1 = TC.step(&s, .user(TC.UserIn(t: 0, hand: far)))
        XCTAssertTrue(starts(r1).isEmpty)
        XCTAssertEqual(asks(r1), [TC.AskIn(rows: ["305-0001"], loud: false, why: "far start")])
        XCTAssertEqual(logs(r1), ["ride gate · far start 305·0001 · its stop 2400 m"])
        XCTAssertEqual(r1.frame.start?.place, "hand")
        XCTAssertEqual(r1.frame.start?.decision, .ask)
        XCTAssertNil(r1.frame.start?.key)
        XCTAssertEqual(r1.violations, [])
        // tapped again: the ask again, its line once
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
        XCTAssertEqual(r3.frame.start?.key, "305-0001")
        XCTAssertEqual(r3.violations, [])
        // "Start anyway" again with no new ask: the ask first again
        let r4 = TC.step(&s, .user(TC.UserIn(t: 12, hand: sure)))
        XCTAssertTrue(starts(r4).isEmpty)
        XCTAssertEqual(asks(r4).count, 1)
        // near: at once, on every tap (a tap is its own decision)
        var s2 = TC.State()
        let near = TC.UserIn.Hand(key: "306-0002", line: "306", near: true, metresToStop: 20_000)
        XCTAssertEqual(starts(TC.step(&s2, .user(TC.UserIn(t: 0, hand: near)))).map(\.0), ["306-0002"])
        XCTAssertEqual(starts(TC.step(&s2, .user(TC.UserIn(t: 3, hand: near)))).map(\.0), ["306-0002"])
    }

    /// "Start anyway" said with no far-start ask before (another screen's state): the ask first.
    func test_sureNeedsTheAsk() {
        var s = TC.State()
        let sure = TC.UserIn.Hand(key: "305-0001", line: "305", near: false, metresToStop: 2400, sure: true)
        let r = TC.step(&s, .user(TC.UserIn(t: 0, hand: sure)))
        XCTAssertTrue(starts(r).isEmpty)
        XCTAssertEqual(asks(r).first?.why, "far start")
        XCTAssertTrue(s.start.farAsked.contains("305-0001"))
    }

    /// A start by hand is the gate's pick: the run of looks stays, the next look on it holds the row ("picked") and
    /// starts nothing else; the hand frame keeps the last look's boarding vehicle.
    func test_handIsThePick() {
        var s = TC.State()
        let l0 = look(0, [live("a", near: true), live("b", cost: 12, near: true)], ready: false)
        _ = TC.step(&s, .look(l0))
        let run = s.start.run
        let looks = s.start.looks
        let r1 = TC.step(&s, .user(TC.UserIn(t: 1, hand: TC.UserIn.Hand(key: "b", near: true))))
        XCTAssertEqual(starts(r1).map(\.0), ["b"])
        XCTAssertEqual(r1.frame.start?.boardingVehicle?.key, "a")
        XCTAssertEqual(s.start.run, run)
        XCTAssertEqual(s.start.looks, looks)
        XCTAssertEqual(s.start.started, "b")
        XCTAssertEqual(s.start.picked, "b")
        let r2 = TC.step(&s, .look(look(6, l0.candidates, ready: true)))
        XCTAssertEqual(r2.frame.start?.why, "picked")
        XCTAssertEqual(r2.frame.start?.key, "b")
        XCTAssertTrue(starts(r2).isEmpty)
        XCTAssertEqual(r2.violations, [])
    }

    /// (carried over from the S2a review) A pick stands while its key is one of the look's rows: a third row joining the
    /// tie changes the run but neither asks again nor starts another; a look without the picked row ends the pick.
    func test_pickStandsWhileItsRowIsSeen() {
        var s = TC.State()
        let two: [C] = [live("a", cost: 10), live("b", line: "157", cost: 12)]
        _ = TC.step(&s, .look(look(0, two, ready: true)))
        let p = TC.step(&s, .user(TC.UserIn(t: 2, pick: "b")))
        XCTAssertEqual(starts(p).map(\.0), ["b"])
        let three: [C] = two + [live("c", line: "158", cost: 11)]
        let r1 = TC.step(&s, .look(look(6, three, ready: true)))
        XCTAssertEqual(r1.frame.start?.why, "picked")
        XCTAssertEqual(r1.frame.start?.key, "b")
        XCTAssertTrue(asks(r1).isEmpty)
        XCTAssertEqual(s.start.picked, "b")
        XCTAssertEqual(r1.violations, [])
        // the picked row is gone: the pick ends, the gate runs the rest again
        let r2 = TC.step(&s, .look(look(12, [live("a", cost: 10), live("c", line: "158", cost: 11)], ready: true)))
        XCTAssertNil(s.start.picked)
        XCTAssertNotEqual(r2.frame.start?.why, "picked")
        XCTAssertEqual(r2.violations, [])
    }

    func test_inv12() {
        let far = TC.UserIn.Hand(key: "k", line: "305", near: false, metresToStop: 2400)
        let start: [TC.Effect] = [.startRide(vehicleKey: "k", why: "by hand", allowLongWayRefusal: false)]
        let v = TC.Inv.check(frame: TC.Frame(t: 0), effects: start, hand: far)
        XCTAssertEqual(v.map(\.inv), ["INV-12"])
        XCTAssertEqual(v.first?.detail, "no far start first")
        XCTAssertEqual(TC.Inv.repair(effects: start, violations: v, hand: far),
                       [.ask(TC.AskIn(rows: ["k"], loud: false, why: "far start"))])
        XCTAssertEqual(TC.Inv.repairWords("INV-12"), "asks first")
        // near, or "Start anyway" said after the ask, or another key: no violation
        var near = far
        near.near = true
        XCTAssertEqual(TC.Inv.check(frame: TC.Frame(t: 0), effects: start, hand: near), [])
        var sure = far
        sure.sure = true
        XCTAssertEqual(TC.Inv.check(frame: TC.Frame(t: 0), effects: start, hand: sure, askedBefore: true), [])
        // sure without the ask before, or asked but not sure: still the ask first
        XCTAssertEqual(TC.Inv.check(frame: TC.Frame(t: 0), effects: start, hand: sure).map(\.inv), ["INV-12"])
        XCTAssertEqual(TC.Inv.check(frame: TC.Frame(t: 0), effects: start, hand: far, askedBefore: true).map(\.inv), ["INV-12"])
        let other: [TC.Effect] = [.startRide(vehicleKey: "x", why: "by hand", allowLongWayRefusal: false)]
        XCTAssertEqual(TC.Inv.check(frame: TC.Frame(t: 0), effects: other, hand: far), [])
        XCTAssertTrue(TC.Inv.all.contains("INV-11") && TC.Inv.all.contains("INV-12"))
        // the memory follows the repair: asked, no longer started or picked
        var m = TC.StartMemory()
        m.started = "k"
        m.picked = "k"
        TC.Inv.repairMemory(&m, violations: v, frame: TC.Frame(t: 0))
        XCTAssertNil(m.started)
        XCTAssertNil(m.picked)
        XCTAssertTrue(m.farAsked.contains("k"))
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
    /// liveness wait), so never later than the field log's start, without a vehicle key (the planned ride's times).
    func test_nextLegByTimetable() {
        var s = TC.State()
        let l = look(0, [timetable("bus1", line: "1", planned: true)], place: "nextLeg", ready: true, allowed: true)
        let r = TC.step(&s, .look(l))
        XCTAssertEqual(starts(r).map(\.0), [""])
        XCTAssertEqual(starts(r).first?.1, "next leg by its timetable")
        XCTAssertEqual(r.frame.start?.key, "bus1")
        XCTAssertEqual(logs(r), ["ride gate · start 1·bus1 · next leg by its timetable"])
        XCTAssertTrue(TC.Start.vehicleless(l))
        XCTAssertEqual(r.violations, [])
        // the next look holds it: no second start
        XCTAssertTrue(starts(TC.step(&s, .look(TC.LookIn(t: 6, place: "nextLeg", movingMps: 9, movingS: 60, ready: true,
                                                          timetableAllowed: true, candidates: l.candidates)))).isEmpty)
        // outside the window a start without a vehicle key is refused (INV-09) and asks instead
        let bad: [TC.Effect] = [.startRide(vehicleKey: "", why: "next leg by its timetable", allowLongWayRefusal: false)]
        var out = l
        out.timetableAllowed = false
        let v = TC.Inv.check(frame: TC.Frame(t: 0), effects: bad, look: out)
        XCTAssertEqual(v, [TC.Violation(inv: "INV-09", key: "", detail: "no vehicle key")])
        XCTAssertEqual(TC.Inv.repair(effects: bad, violations: v, look: out),
                       [.ask(TC.AskIn(rows: ["bus1"], loud: false, why: "evidence"))])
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
