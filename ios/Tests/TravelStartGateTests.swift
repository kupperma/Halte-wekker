import XCTest

/// S2a (SPEC 4.6): the start gate's rules on the shapes of VECTORS-PLAN's S2a rows, through `TC.step` (so INV-09, 10
/// and 38 hold on every look): evidence levels with each candidate's own GPS age (match-15, live-14), GPS over timetable
/// (logs-17, match-9), the tie and its ask (logs-4, F13), liveness after a long-way refusal (logs-10), the loud ask of a
/// tie that goes different ways at most once a minute, and a pick. The shared vectors (tc-start-vectors.json) are read by
/// TravelStartTests.
final class TravelStartGateTests: XCTestCase {
    private typealias C = TC.LookIn.Candidate

    private func gps(_ key: String, line: String = "305", age: Double?, cost: Double = 10, kind: TC.Kind = .bus) -> C {
        C(key: key, line: line, kind: kind, evidence: .gps, costS: cost, gpsAgeS: age, movesWithYou: true, onYourRoad: true)
    }

    private func live(_ key: String, line: String, cost: Double, docked: Bool = false, calls: TC.RideFrame.Calls = .unknown) -> C {
        C(key: key, line: line, kind: .bus, evidence: .live, costS: cost, onYourRoad: true, docked: docked, callsAtTarget: calls)
    }

    private func look(_ t: Double, _ cs: [C], ready: Bool = true, watched: TC.LookIn.Watched? = nil,
                      ended: [String] = [], rough: Double? = nil) -> TC.LookIn {
        TC.LookIn(t: t, place: "board", movingMps: 9, movingS: 60, roughAcc: rough, ready: ready, watched: watched,
                  justEnded: ended, candidates: cs)
    }

    /// The `startRide` effects of a step: (key, why, flag).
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

    // MARK: evidence

    func test_levels() {
        XCTAssertEqual(TC.Start.level(gps("a", age: 10)), 3)
        XCTAssertEqual(TC.Start.level(gps("a", age: 90)), 3)
        // match-15: its own judgement's age, 140 s: no E3
        XCTAssertEqual(TC.Start.level(gps("a", age: 140)), 2)
        // live-14: an NS position with no age of its own is E2 at most
        XCTAssertEqual(TC.Start.level(gps("a", age: nil, kind: .train)), 2)
        var still = gps("a", age: 10)
        still.movesWithYou = false
        XCTAssertEqual(TC.Start.level(still), 2)
        XCTAssertEqual(TC.Start.level(live("a", line: "305", cost: 10)), 2)
        XCTAssertEqual(TC.Start.level(C(key: "a", line: "305", kind: .bus, evidence: .timetable, onYourRoad: true)), 1)
        XCTAssertEqual(TC.Start.level(C(key: "a", line: "305", kind: .bus, evidence: .timetable)), 0)
        XCTAssertEqual(TC.Start.level(C(key: "a", line: "305", kind: .bus, evidence: .speed, onYourRoad: true)), 0)
    }

    /// match-15: two candidates with GPS ages 10 s and 140 s from their own judgements: only the 10 s one is E3, so it
    /// starts alone (no tie across levels).
    func test_match15_ownAges() {
        var s = TC.State()
        let r = TC.step(&s, .look(look(100, [gps("T-A", age: 140, cost: 5), gps("T-B", line: "157", age: 10, cost: 12)])))
        XCTAssertEqual(r.violations, [])
        XCTAssertEqual(r.frame.start?.best, "T-B")
        XCTAssertEqual(r.frame.start?.level, 3)
        XCTAssertEqual(r.frame.start?.tie, [])
        XCTAssertEqual(starts(r).map { $0.0 }, ["T-B"])
    }

    /// logs-17, match-9: with an E3 the timetable-only candidates are dropped before ranking, however good their cost.
    func test_gpsOverTimetable() {
        let tt = C(key: "T-TT", line: "306", kind: .bus, evidence: .timetable, costS: 1, onYourRoad: true, planned: true)
        let l = look(100, [tt, gps("T-G", age: 20, cost: 40)])
        XCTAssertEqual(TC.Start.filter(l).map(\.key), ["T-G"])
        var s = TC.State()
        let r = TC.step(&s, .look(l))
        XCTAssertEqual(r.violations, [])
        XCTAssertEqual(starts(r).map { $0.0 }, ["T-G"])
    }

    func test_hardRefusals() {
        var s = TC.State()
        // a bus on fixes rougher than 300 m is refused, logged once
        let r1 = TC.step(&s, .look(look(100, [gps("T-B", age: 10)], rough: 1100)))
        XCTAssertEqual(r1.violations, [])
        XCTAssertEqual(starts(r1).count, 0)
        XCTAssertEqual(r1.frame.start?.decision, .refuse)
        XCTAssertEqual(logs(r1), ["ride gate · refuse 305·T-B · a bus on rough fixes ±1100 m"])
        let r2 = TC.step(&s, .look(look(106, [gps("T-B", age: 10)], rough: 1100)))
        XCTAssertEqual(logs(r2), [])
        // rougher still: the same refusal, not another line (its metres are not part of the once-key)
        let r2b = TC.step(&s, .look(look(112, [gps("T-B", age: 10)], rough: 1240)))
        XCTAssertEqual(logs(r2b), [])
        XCTAssertEqual(r2b.frame.start?.why, "a bus on rough fixes ±1240 m")
        // a train on the same rough fixes is not
        var t = TC.State()
        let r3 = TC.step(&t, .look(look(100, [gps("T-IC", line: "IC", age: 10, kind: .train)], rough: 1100)))
        XCTAssertEqual(starts(r3).map { $0.0 }, ["T-IC"])
        // the one a ride just ended on
        var u = TC.State()
        let r4 = TC.step(&u, .look(look(100, [gps("T-B", age: 10)], ended: ["T-B"])))
        XCTAssertEqual(starts(r4).count, 0)
        XCTAssertEqual(r4.violations, [])
    }

    func test_tie() {
        // same kind, same level, 9 s apart: a tie; E3 against E2 never
        let a = live("T-1", line: "157", cost: 12), b = live("T-2", line: "305", cost: 21)
        XCTAssertEqual(TC.Start.tie(TC.Start.ranked([a, b])).map(\.key), ["T-1", "T-2"])
        XCTAssertEqual(TC.Start.tie(TC.Start.ranked([a, live("T-3", line: "306", cost: 41)])).map(\.key), [])
        XCTAssertEqual(TC.Start.tie(TC.Start.ranked([gps("T-4", age: 10, cost: 12), b])).map(\.key), [])
        var train = live("T-5", line: "IC", cost: 13)
        train.kind = .train
        XCTAssertEqual(TC.Start.tie(TC.Start.ranked([a, train])).map(\.key), [])
    }

    /// F13 (logs-4): two same-kind E2 candidates 12 s and 21 s, one docked: "Which one?" on the first two looks, the
    /// docked one started at the 3rd unanswered look (U4), never by trip-id order.
    func test_equalRivalDocked() {
        var s = TC.State()
        let cs: [C] = [live("T-A", line: "157", cost: 12), live("T-Z", line: "305", cost: 21, docked: true)]
        let r1 = TC.step(&s, .look(look(100, cs)))
        XCTAssertEqual(r1.violations, [])
        XCTAssertEqual(starts(r1).count, 0)
        XCTAssertEqual(asks(r1).map(\.rows), [["T-Z", "T-A"]])
        XCTAssertEqual(asks(r1).map(\.loud), [false])
        XCTAssertEqual(logs(r1), ["ride gate · ask 305·T-Z vs 157·T-A · equal fit 9 s"])
        let r2 = TC.step(&s, .look(look(106, cs)))
        XCTAssertEqual(starts(r2).count, 0)
        XCTAssertEqual(logs(r2), [])
        let r3 = TC.step(&s, .look(look(112, cs)))
        XCTAssertEqual(r3.violations, [])
        XCTAssertEqual(starts(r3).map { $0.0 }, ["T-Z"])
        XCTAssertEqual(starts(r3).map { $0.2 }, [false])
        XCTAssertEqual(r3.frame.start?.why, "tie unanswered · the docked ride")
    }

    /// Two bunched runs of the same line that both call at your stop: the first by rule 4's order at the 3rd look.
    func test_equivalentTie() {
        var s = TC.State()
        let cs: [C] = [live("T-2", line: "305", cost: 14, calls: .yes), live("T-1", line: "305", cost: 10, calls: .yes)]
        _ = TC.step(&s, .look(look(100, cs)))
        _ = TC.step(&s, .look(look(106, cs)))
        let r3 = TC.step(&s, .look(look(112, cs)))
        XCTAssertEqual(r3.violations, [])
        XCTAssertEqual(starts(r3).map { $0.0 }, ["T-1"])
        XCTAssertEqual(r3.frame.start?.why, "tie unanswered · all call at your stop")
    }

    /// A tie that goes different ways: a loud ask from the 3rd look on every look, loud at most once a minute; no
    /// start; a pick answers it.
    func test_loudTieAndPick() {
        var s = TC.State()
        let cs: [C] = [live("T-A", line: "157", cost: 12, calls: .no), live("T-B", line: "305", cost: 15, calls: .yes)]
        _ = TC.step(&s, .look(look(100, cs)))
        _ = TC.step(&s, .look(look(106, cs)))
        let r3 = TC.step(&s, .look(look(112, cs)))
        XCTAssertEqual(r3.violations, [])
        XCTAssertEqual(starts(r3).count, 0)
        XCTAssertEqual(asks(r3).map(\.loud), [true])
        XCTAssertEqual(r3.frame.start?.decision, .ask)
        XCTAssertEqual(logs(r3), ["ride gate · ask loud · 2 go different ways"])
        let r4 = TC.step(&s, .look(look(118, cs)))
        XCTAssertEqual(r4.violations, [])
        XCTAssertEqual(asks(r4).map(\.loud), [false], "loud again only after 60 s")
        XCTAssertEqual(r4.frame.start?.ask?.loud, true)
        let r5 = TC.step(&s, .look(look(173, cs)))
        XCTAssertEqual(asks(r5).map(\.loud), [true])
        let p = TC.step(&s, .user(TC.UserIn(t: 175, pick: "T-B")))
        XCTAssertEqual(p.violations, [])
        XCTAssertEqual(starts(p).map { $0.0 }, ["T-B"])
        XCTAssertEqual(starts(p).map { $0.2 }, [false])
        XCTAssertEqual(p.frame.start?.why, "picked")
    }

    /// logs-10: the watched ride still to come, an E2 start may be refused "a long way round" (the flag); refused
    /// twice, the 3rd look in a row starts it by liveness without the flag; one `ride gate ·` line per key and why.
    func test_logs10_longWayLiveness() {
        var s = TC.State()
        let w = TC.LookIn.Watched(rideKey: "T-W", line: "306", verdict: "toCome")
        let v: [C] = [live("T-V", line: "305", cost: 8)]
        let r1 = TC.step(&s, .look(look(100, v, watched: w)))
        XCTAssertEqual(r1.violations, [])
        XCTAssertEqual(starts(r1).map { $0.2 }, [true])
        let x1 = TC.step(&s, .startResult(TC.StartResultIn(t: 101, key: "T-V", refused: "a long way round")))
        XCTAssertEqual(logs(x1), ["ride gate · refused 305·T-V · a long way round"])
        let r2 = TC.step(&s, .look(look(106, v, watched: w)))
        XCTAssertEqual(starts(r2).map { $0.2 }, [true])
        let x2 = TC.step(&s, .startResult(TC.StartResultIn(t: 107, key: "T-V", refused: "a long way round")))
        XCTAssertEqual(logs(x2).count, 0, "a refusal is logged once per (key, why)")
        let r3 = TC.step(&s, .look(look(112, v, watched: w)))
        XCTAssertEqual(r3.violations, [])
        XCTAssertEqual(starts(r3).map { $0.0 }, ["T-V"])
        XCTAssertEqual(starts(r3).map { $0.2 }, [false])
        XCTAssertEqual(r3.frame.start?.why, "liveness 3 looks")
        // the watched ride has left: no long-way flag at all; an E3 start never carries it either
        var t = TC.State()
        let left = TC.LookIn.Watched(rideKey: "T-W", line: "306", verdict: "left")
        XCTAssertEqual(starts(TC.step(&t, .look(look(100, v, watched: left)))).map { $0.2 }, [false])
        var u = TC.State()
        XCTAssertEqual(starts(TC.step(&u, .look(look(100, [gps("T-G", age: 10)], watched: w)))).map { $0.2 }, [false])
    }

    /// Not ready (the place's own rule said no): an E2 waits; an E1 not planned never starts by itself, but liveness
    /// needs ready looks too.
    func test_notReadyWaits() {
        var s = TC.State()
        let v: [C] = [live("T-V", line: "305", cost: 8)]
        for k in 0..<4 {
            let r = TC.step(&s, .look(look(100 + Double(k) * 6, v, ready: false)))
            XCTAssertEqual(r.violations, [])
            XCTAssertEqual(starts(r).count, 0)
            XCTAssertEqual(r.frame.start?.looks, 0)
        }
        var t = TC.State()
        let tt: [C] = [C(key: "T-T", line: "305", kind: .bus, evidence: .timetable, costS: 5, onYourRoad: true)]
        let r1 = TC.step(&t, .look(look(100, tt)))
        XCTAssertEqual(starts(r1).count, 0)
        _ = TC.step(&t, .look(look(106, tt)))
        let r3 = TC.step(&t, .look(look(112, tt)))
        XCTAssertEqual(r3.violations, [])
        XCTAssertEqual(starts(r3).map { $0.1 }, ["liveness 3 looks"])
    }

    /// The place's own pick (S2a fix; the review's blocker): the look's yes counts only for a pick that fits, and a
    /// fitting pick the gate ranks apart from its best is run with it as a tie (bunched buses: the planned one by its live
    /// times 30 s off, another line 1 s off). Before, the yes counted only when the pick was the gate's best: never
    /// ready, never started. TravelGatePickTests has the chains.
    func test_pickJoinsTheBest() {
        func c(_ k: String, _ cost: Double, gps: Double? = nil, planned: Bool = false) -> C {
            C(key: k, line: k, kind: .bus, evidence: gps != nil ? .gps : .live, costS: cost, gpsAgeS: gps,
              movesWithYou: gps != nil, onYourRoad: true, planned: planned)
        }
        var l = TC.LookIn(t: 0, place: "board", ready: true, candidates: [c("370", 1), c("375", 30, planned: true), c("2", 39)])
        l.pick = "375"
        XCTAssertTrue(TC.Start.ready(l))
        XCTAssertEqual(TC.Start.group(l, TC.Start.ranked(TC.Start.filter(l))).map(\.key), ["370", "375"])
        l.pick = "370"
        XCTAssertEqual(TC.Start.tied(l).map(\.key), [], "the pick is the best")
        l.pick = "x"
        XCTAssertFalse(TC.Start.ready(l), "a yes for none of the rows is no yes")
        l.pick = nil
        XCTAssertTrue(TC.Start.ready(l), "no pick: the yes is for the best, as before")
        // a pick tied with the best already: the tie as it is
        var tied = l
        tied.candidates = [c("370", 1), c("375", 15)]
        tied.pick = "375"
        XCTAssertEqual(TC.Start.tied(tied).map(\.key), ["370", "375"])
        // one look: asked about (no start of either), the planned row first
        var s = TC.State()
        var one = l
        one.movingMps = 9
        one.pick = "375"
        let r = TC.step(&s, .look(one))
        XCTAssertEqual(r.violations, [])
        XCTAssertEqual(starts(r).count, 0)
        XCTAssertEqual(asks(r).map(\.rows), [["375", "370"]])
    }
}
