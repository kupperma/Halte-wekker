import XCTest

/// S2a fix: the place's own pick in the start gate's look (`TC.LookIn.pick`) and what the hosts tell the gate about it
/// (`GatePick`), on the shapes of the review's cases: bunched buses where `WaitStart` picks the planned one behind
/// another line (it never started, no liveness either), the line 2 against the docked 370 (Go's confirm started the 2),
/// the home's on-board tie and the region's tie (both asked loudly for ever), and an NS train's GPS age. Every look goes
/// through `TC.step`, so INV-09, 10 and 38 hold on each.
final class TravelGatePickTests: XCTestCase {
    private typealias C = TC.LookIn.Candidate

    private func live(_ key: String, line: String, cost: Double?, planned: Bool = false, docked: Bool = false,
                      calls: TC.RideFrame.Calls = .unknown, kind: TC.Kind = .bus) -> C {
        C(key: key, line: line, kind: kind, evidence: .live, costS: cost, onYourRoad: true, planned: planned, docked: docked,
          callsAtTarget: calls)
    }

    private func gps(_ key: String, line: String, age: Double, cost: Double) -> C {
        C(key: key, line: line, kind: .bus, evidence: .gps, costS: cost, gpsAgeS: age, movesWithYou: true, onYourRoad: true)
    }

    private func tt(_ key: String, line: String, cost: Double?, planned: Bool = false) -> C {
        C(key: key, line: line, kind: .bus, evidence: .timetable, costS: cost, onYourRoad: true, planned: planned)
    }

    /// A look at 9 m/s (it counts toward liveness when ready).
    private func look(_ t: Double, _ cs: [C], pick: String?, ready: Bool = true, place: String = "board",
                      moving: Double = 9, tt: Bool = false) -> TC.LookIn {
        TC.LookIn(t: t, place: place, movingMps: moving, movingS: moving >= 6 ? 60 : 0, ready: ready, timetableAllowed: tt,
                  candidates: cs, pick: pick)
    }

    private func starts(_ r: TC.Step) -> [(key: String, why: String)] {
        r.effects.compactMap { e in
            if case .startRide(let k, let why, _) = e { return (key: k, why: why) }
            return nil
        }
    }

    private func asks(_ r: TC.Step) -> [TC.AskIn] {
        r.effects.compactMap { e in
            if case .ask(let a) = e { return a }
            return nil
        }
    }

    // MARK: the gate's ready for a pick

    func test_readyForThePick() {
        let cs: [C] = [live("O", line: "375", cost: 1), live("P", line: "305", cost: 30)]
        XCTAssertTrue(TC.Start.ready(look(0, cs, pick: nil)), "no pick: the yes is for the best, as before")
        XCTAssertFalse(TC.Start.ready(look(0, cs, pick: nil, ready: false)))
        XCTAssertTrue(TC.Start.ready(look(0, cs, pick: "P")), "a fitting pick behind the best")
        XCTAssertFalse(TC.Start.ready(look(0, cs, pick: "P", ready: false)))
        XCTAssertFalse(TC.Start.ready(look(0, cs, pick: "X")), "a pick that is no row")
        var unfit = cs
        unfit[1].fail = "not your way"
        XCTAssertFalse(TC.Start.ready(look(0, unfit, pick: "P")), "a yes for a pick that does not fit is no yes")
        var ended = look(0, cs, pick: "P")
        ended.justEnded = ["P"]
        XCTAssertFalse(TC.Start.ready(ended), "nor for one a ride just ended on")
        // the pick joins the best as a tie, in the run's order (the best, then the pick)
        XCTAssertEqual(TC.Start.tied(look(0, cs, pick: "P")).map(\.key), ["O", "P"])
        XCTAssertEqual(TC.Start.tied(look(0, cs, pick: "O")).map(\.key), [], "the place picks the best: no tie")
        XCTAssertEqual(TC.Start.tied(look(0, cs, pick: "P", ready: false)).map(\.key), [], "not ready: no tie of its own")
    }

    /// The review's blocker on the field shape (bunched buses): `WaitStart` picks the planned 305 by its live times 30 s
    /// off (one look is enough for the planned ride) while the 375 fits its live times 1 s off. Before the fix the look
    /// was never ready (the place's yes was for a row that was not the gate's best): no start, no liveness, for as long as
    /// the two stayed apart. Now the two are asked about, and the planned 305 starts at the 3rd unanswered look (U4).
    func test_bunchedBuses_waitStartToGate() {
        let rules = WaitStart.Rules(oneLook: 60, close: 40)
        var o = WaitStart.Candidate(id: "375·0001", label: "375·0001", line: "375", cost: 1)
        o.reaches = true
        var p = WaitStart.Candidate(id: "305·0002", label: "305·0002", line: "305", cost: 30)
        p.reaches = true
        p.planned = true
        p.plannedLine = true
        var ws = WaitStart.State()
        var s = TC.State()
        var started: [(key: String, why: String)] = []
        for k in 0..<3 {
            let out = WaitStart.step(ws, moving: WaitStart.Moving(seconds: 60, speed: 9), motion: .vehicle, candidates: [o, p],
                                     rules: rules)
            ws = out.state
            let pick: String? = { if case .start(let id) = out.call { return id } else { return nil } }()
            XCTAssertEqual(pick, "305·0002", "WaitStart's own rule starts the planned one")
            let cs: [C] = [live(o.id, line: "375", cost: o.cost), live(p.id, line: "305", cost: p.cost, planned: true)]
            let r = TC.step(&s, .look(look(100 + Double(k) * 6, cs, pick: pick, ready: pick != nil)))
            XCTAssertEqual(r.violations, [])
            XCTAssertEqual(r.frame.start?.tie, ["375·0001", "305·0002"])
            if k < 2 {
                XCTAssertEqual(asks(r).map(\.rows), [["305·0002", "375·0001"]], "Which one? the planned row first")
                XCTAssertEqual(asks(r).map(\.loud), [false])
            }
            started += starts(r)
        }
        XCTAssertEqual(started.map { $0.key }, ["305·0002"], "never the 375")
        XCTAssertEqual(started.map { $0.why }, ["tie unanswered · the planned ride"])
    }

    /// The place picks the planned E2 while another line is E3 by its own GPS: run as a tie, the planned one at look 3.
    /// A timetable-only pick under an E3 is dropped by rule 2 (the E3 starts at once) unless rule 4 lets it start on its
    /// own (planned inside its timetable window): then it is asked about too.
    func test_pickUnderAnE3() {
        var s = TC.State()
        let cs: [C] = [gps("306·0003", line: "306", age: 12, cost: 5), live("305·0002", line: "305", cost: 30, planned: true)]
        var got: [String] = []
        for k in 0..<3 {
            let r = TC.step(&s, .look(look(100 + Double(k) * 6, cs, pick: "305·0002")))
            XCTAssertEqual(r.violations, [])
            got += starts(r).map { $0.key }
        }
        XCTAssertEqual(got, ["305·0002"])
        // not planned, by its timetable: dropped by rule 2, the E3 starts on the first look
        var t = TC.State()
        let r1 = TC.step(&t, .look(look(100, [tt("165·0004", line: "165", cost: 2), gps("306·0003", line: "306", age: 12, cost: 40)],
                                        pick: "165·0004", tt: true)))
        XCTAssertEqual(r1.violations, [])
        XCTAssertEqual(starts(r1).map { $0.key }, ["306·0003"])
        // planned inside its window: asked about
        var u = TC.State()
        let r2 = TC.step(&u, .look(look(100, [gps("306·0003", line: "306", age: 12, cost: 5), tt("305·0002", line: "305", cost: 30, planned: true)],
                                        pick: "305·0002", tt: true)))
        XCTAssertEqual(r2.violations, [])
        XCTAssertEqual(starts(r2).count, 0)
        XCTAssertEqual(asks(r2).map(\.rows), [["305·0002", "306·0003"]])
    }

    // MARK: the dock's held ride (Go's confirm and board looks)

    /// The field ride of 0.54.29: the dock held the 370 (you at its stop as it was due); Go's confirm look listed only the
    /// 2, fitting by its live times, confirmed it, and the 2 started. You were on the 370. Now the docked 370 is a row
    /// (by its timetable when the matcher left it out) and the look's pick: asked, then the docked one at look 3.
    func test_line2AgainstTheDocked370() {
        let two: C = live("2·0005", line: "2", cost: 10, calls: .yes)
        let row: C = GatePick.dockedRow(key: "370·0006", line: "370", isTrain: false, planned: false)
        XCTAssertEqual(TC.Start.level(row), 1)
        XCTAssertTrue(row.docked)
        var s = TC.State()
        var started: [(key: String, why: String)] = []
        for k in 0..<3 {
            var l = look(100 + Double(k) * 5, [two, row], pick: "2·0005", place: "confirm")
            let held: String? = GatePick.held(l, docked: "370·0006", held: true)
            XCTAssertEqual(held, "370·0006")
            l.pick = held
            let r = TC.step(&s, .look(l))
            XCTAssertEqual(r.violations, [])
            if k < 2 { XCTAssertEqual(asks(r).map(\.rows), [["370·0006", "2·0005"]]) }
            started += starts(r)
        }
        XCTAssertEqual(started.map { $0.key }, ["370·0006"], "never the 2 by itself")
        XCTAssertEqual(started.map { $0.why }, ["tie unanswered · the docked ride"])
        // standing at the stop (no vehicle speed): it asks on every look and starts nothing
        var w = TC.State()
        for k in 0..<4 {
            let r = TC.step(&w, .look(look(100 + Double(k) * 5, [two, row], pick: "370·0006", place: "confirm", moving: 0)))
            XCTAssertEqual(r.violations, [])
            XCTAssertEqual(starts(r).count, 0)
            XCTAssertEqual(r.frame.start?.decision, .ask)
        }
    }

    /// When the dock's ride is not held against the best: nothing held; the docked ride is the best itself; the best moves
    /// with you by its own GPS (E3: GPS over times); the same line (another run of it); the docked row does not fit or
    /// was just ended.
    func test_heldOnlyAgainstAnotherLineBelowE3() {
        let two: C = live("2·0005", line: "2", cost: 10)
        let row: C = GatePick.dockedRow(key: "370·0006", line: "370", isTrain: false, planned: false)
        let l = look(0, [two, row], pick: "2·0005")
        XCTAssertNil(GatePick.held(l, docked: "370·0006", held: false))
        XCTAssertNil(GatePick.held(l, docked: nil, held: true))
        XCTAssertNil(GatePick.held(l, docked: "370·0009", held: true), "not a row of the look")
        XCTAssertNil(GatePick.held(look(0, [live("370·0006", line: "370", cost: 3, docked: true), two], pick: nil),
                                   docked: "370·0006", held: true), "the docked ride is the best")
        XCTAssertNil(GatePick.held(look(0, [gps("2·0005", line: "2", age: 8, cost: 10), row], pick: nil), docked: "370·0006", held: true),
                     "the 2 by its own GPS moving with you")
        XCTAssertNil(GatePick.held(look(0, [live("370·0007", line: "370", cost: 4), row], pick: nil), docked: "370·0006", held: true),
                     "another run of the same line")
        var unfit = row
        unfit.fail = "not your way"
        XCTAssertNil(GatePick.held(look(0, [two, unfit], pick: nil), docked: "370·0006", held: true))
        var ended = l
        ended.justEnded = ["370·0006"]
        XCTAssertNil(GatePick.held(ended, docked: "370·0006", held: true))
    }

    // MARK: the home's look

    /// The home found you on the 305 and can't tell it from the 375 (bunched, both by their live times): before the
    /// fix the tie had no planned row and unknown calls, so it asked loudly from the 3rd look on for ever (the home starts
    /// no other one than its find). Its find counts as planned: it starts at the 3rd look.
    func test_homeTie() {
        let cs: [C] = [live("375·0001", line: "375", cost: 1), live("305·0002", line: "305", cost: 9)]
        var before = TC.State()
        var r = TC.step(&before, .look(look(100, cs, pick: "305·0002", place: "home")))
        for k in 1..<3 { r = TC.step(&before, .look(look(100 + Double(k) * 30, cs, pick: "305·0002", place: "home"))) }
        XCTAssertEqual(r.frame.start?.ask?.loud, true, "without the home's plan: a loud ask")
        XCTAssertEqual(starts(r).count, 0)
        let home: [C] = GatePick.home(cs, found: "305·0002")
        XCTAssertEqual(home.map(\.planned), [false, true])
        XCTAssertEqual(home.map(\.callsAtTarget), [.unknown, .yes])
        var s = TC.State()
        var started: [String] = []
        for k in 0..<3 {
            let x = TC.step(&s, .look(look(100 + Double(k) * 30, home, pick: "305·0002", place: "home")))
            XCTAssertEqual(x.violations, [])
            started += starts(x).map { $0.key }
        }
        XCTAssertEqual(started, ["305·0002"])
    }

    // MARK: the region's look

    /// Two bunched runs left the station with you, a tie by their live times: the region knew no calls, so it asked
    /// loudly for ever. Each tied row's way from here: both get you off at the same stop, so they call at it and the
    /// first starts at the 3rd look; one on no way of yours does not fit; ways to different stops stay a loud ask.
    func test_regionWays() {
        let cs: [C] = [live("305·0001", line: "305", cost: 3), live("306·0002", line: "306", cost: 9)]
        let l = look(100, cs, pick: "305·0001", place: "region")
        let same = GatePick.region(l, ways: ["305·0001": "denbosch", "306·0002": "denbosch"])
        XCTAssertEqual(same.candidates.map(\.callsAtTarget), [.yes, .yes])
        XCTAssertEqual(same.target, "denbosch")
        var s = TC.State()
        var started: [(key: String, why: String)] = []
        for k in 0..<3 {
            var x = same
            x.t = 100 + Double(k) * 35
            let r = TC.step(&s, .look(x))
            XCTAssertEqual(r.violations, [])
            started += starts(r)
        }
        XCTAssertEqual(started.map { $0.key }, ["305·0001"])
        XCTAssertEqual(started.map { $0.why }, ["tie unanswered · all call at your stop"])
        // the 306 on no way of yours: it does not fit, the 305 alone starts at once (E2)
        let one = GatePick.region(l, ways: ["305·0001": "denbosch", "306·0002": ""])
        XCTAssertEqual(one.candidates.map(\.fail), [nil, "not your way"])
        XCTAssertEqual(TC.Start.tied(one).count, 0)
        var t = TC.State()
        XCTAssertEqual(starts(TC.step(&t, .look(one))).map { $0.key }, ["305·0001"])
        // different stops, or one not known: as it was (the loud ask, rule 5.3)
        XCTAssertEqual(GatePick.region(l, ways: ["305·0001": "denbosch", "306·0002": "eindhoven"]), l)
        XCTAssertEqual(GatePick.region(l, ways: ["305·0001": "denbosch"]), l)
    }

    // MARK: an NS train's GPS age

    /// live-14: an NS train's position has no age of its own (stamped when fetched): the gate gets none (E2 at most);
    /// `WaitStart` keeps the judgement's age (`Match.gpsAge`), as before 0.55.3.
    func test_gateAge() {
        XCTAssertNil(GatePick.gateAge(byGPS: false, gpsAge: 10, noOwnAge: false))
        XCTAssertNil(GatePick.gateAge(byGPS: true, gpsAge: 10, noOwnAge: true))
        XCTAssertNil(GatePick.gateAge(byGPS: true, gpsAge: nil, noOwnAge: false))
        XCTAssertNil(GatePick.gateAge(byGPS: true, gpsAge: .infinity, noOwnAge: false))
        XCTAssertEqual(GatePick.gateAge(byGPS: true, gpsAge: 12, noOwnAge: false), 12)
        XCTAssertEqual(GatePick.gateAge(byGPS: true, gpsAge: -3, noOwnAge: false), 0)
        let ns = C(key: "IC·0008", line: "IC", kind: .train, evidence: .gps, costS: 4,
                   gpsAgeS: GatePick.gateAge(byGPS: true, gpsAge: 5, noOwnAge: true), movesWithYou: true, onYourRoad: true)
        XCTAssertEqual(TC.Start.level(ns), 2)
    }
}
