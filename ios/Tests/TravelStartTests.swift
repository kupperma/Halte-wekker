import XCTest

/// S2a (SPEC 4.6 rules 1-6 and 9, SPEC 5 INV-09, 10, 38): the start gate against the shared vectors,
/// docs/travel/tc-start-vectors.json (`evidence`, `filter`, `tie`, `decide`, `liveness`) and the S2a sections of
/// tc-inv-vectors.json, with the same cases as Android's TravelCoreTest. Until tc-claims.json's `current` reaches s2a,
/// `test_scenarios` also runs tc-scenarios-s2a.json and the S2a field cases (TravelScenarioTests runs them from then on).
final class TravelStartTests: XCTestCase {
    private func start() throws -> [String: Any] {
        try TravelFiles.object("tc-start-vectors.json")
    }

    private func cases(_ o: [String: Any], _ section: String) throws -> [[String: Any]] {
        try XCTUnwrap(o[section] as? [[String: Any]], "section " + section)
    }

    /// The five S2a sections and S2b's three, and nothing else.
    func test_sections() throws {
        let o = try start()
        XCTAssertEqual(Set(o.filter { $0.value is [Any] }.keys),
                       ["evidence", "filter", "tie", "decide", "liveness", "boardingVehicle", "byHand", "inRide"])
    }

    // MARK: S2b (rules 7, 8, 10)

    /// Rule 7: the look's boarding vehicle (also on the frame of a look through `TC.step`) and the dock's board.
    func test_boardingVehicle() throws {
        let cs = try cases(try start(), "boardingVehicle")
        XCTAssertGreaterThanOrEqual(cs.count, 10)
        for c in cs {
            let name: String = "boardingVehicle/" + (c["name"] as? String ?? "")
            let input = try XCTUnwrap(c["in"] as? [String: Any], name)
            let l: TC.LookIn = try TravelJSON.lookIn(try XCTUnwrap(input["look"] as? [String: Any], name), name)
            let moving: Bool = input["moving"] as? Bool ?? false
            let w = try XCTUnwrap(c["want"] as? [String: Any], name)
            let bv: TC.Boarding? = TC.Start.boardingVehicle(l)
            var st = TC.StartFrame(place: l.place, best: nil, level: nil, tie: [], looks: 0, decision: .wait, key: nil,
                                   why: "", ask: nil)
            st.boardingVehicle = bv
            let got: String? = TravelJSON.start(st)["boardingVehicle"].map { TravelJSON.canonical($0) }
            let want: String? = (w["boardingVehicle"] as? [String: Any]).map { TravelJSON.canonical($0) }
            XCTAssertEqual(got, want, name + ": boardingVehicle")
            let wantBoard = try XCTUnwrap(w["board"] as? [String: Any], name + ": board")
            XCTAssertEqual(TravelJSON.canonical(TravelJSON.board(TC.Start.board(st, moving: moving))),
                           TravelJSON.canonical(wantBoard), name + ": board")
            var s = TC.State()
            let step = TC.step(&s, .look(l))
            XCTAssertEqual(step.frame.start?.boardingVehicle, bv, name + ": the look's frame")
            XCTAssertEqual(step.violations.filter { $0.inv == "INV-11" }, [], name + ": INV-11")
        }
    }

    /// Rule 8's answer for a row.
    func test_byHand() throws {
        let cs = try cases(try start(), "byHand")
        XCTAssertGreaterThanOrEqual(cs.count, 6)
        for c in cs {
            let name: String = "byHand/" + (c["name"] as? String ?? "")
            let input = try XCTUnwrap(c["in"] as? [String: Any], name)
            let w = try XCTUnwrap(c["want"] as? [String: Any], name)
            let got: TC.Start.ByHand = TC.Start.byHand(near: input["near"] as? Bool ?? false,
                                                       metresToStop: TravelJSON.num(input["metresToStop"]))
            XCTAssertEqual(got.rawValue, w["decision"] as? String, name)
        }
    }

    /// Rules 8 and 10 through `TC.step`: in-ride looks, starts by hand, the far-start ask.
    func test_inRide() throws {
        try gate("inRide", min: 12)
    }

    // MARK: INV-11, INV-12 (tc-inv-vectors.json)

    /// INV-11 on a look's step (with the dock's `shown` board when the case gives one): the violations, the repaired
    /// frame.start, effects and board.
    func test_inv11() throws {
        let w = try TravelFiles.object("tc-inv-vectors.json")
        let list = try XCTUnwrap(w["INV-11"] as? [[String: Any]], "tc-inv-vectors.json section INV-11")
        XCTAssertGreaterThanOrEqual(list.count, 8)
        var fired = false
        var clean = false
        for c in list {
            let name: String = "INV-11/" + (c["name"] as? String ?? "")
            let frame: TC.Frame = try TravelJSON.frameIn(try XCTUnwrap(c["frame"] as? [String: Any], name), name)
            let look: TC.LookIn = try TravelJSON.lookIn(try XCTUnwrap(c["look"] as? [String: Any], name), name,
                                                        t: Double(frame.t))
            let shown: TC.Board? = try (c["shown"] as? [String: Any]).map { try TravelJSON.boardIn($0, name) }
            let effects: [TC.Effect] = try TravelJSON.effectsIn(c["effects"] as? [[String: Any]] ?? [], name)
            let want = try XCTUnwrap(c["want"] as? [String: Any], name)
            let got: [TC.Violation] = TC.Inv.check(frame: frame, effects: effects, look: look, board: shown)
            XCTAssertEqual(got.map(\.inv), TravelFiles.strings(want["violations"]), name + ": violations")
            XCTAssertEqual(got.map(\.key), TravelFiles.strings(want["keys"]), name + ": keys")
            XCTAssertEqual(got.map(\.detail), TravelFiles.strings(want["details"]), name + ": details")
            let rep = try XCTUnwrap(want["repaired"] as? [String: Any], name + ": repaired")
            let fixed: TC.Frame = TC.Inv.repair(frame: frame, violations: got, look: look)
            let wantStart: String? = (rep["start"] as? [String: Any]).map { TravelJSON.canonical($0) }
            XCTAssertEqual(fixed.start.map { TravelJSON.canonical(TravelJSON.start($0)) }, wantStart, name + ": repaired start")
            let wantEffects: [TC.Effect] = try TravelJSON.effectsIn(rep["effects"] as? [[String: Any]] ?? [], name)
            XCTAssertEqual(TC.Inv.repair(effects: effects, violations: got, frame: frame, look: look), wantEffects,
                           name + ": repaired effects")
            if let wb = rep["board"] as? [String: Any] {
                let board: TC.Board = TC.Start.board(fixed.start, moving: TC.Start.atSpeed(look))
                XCTAssertEqual(TravelJSON.canonical(TravelJSON.board(board)), TravelJSON.canonical(wb), name + ": repaired board")
            }
            if got.isEmpty { clean = true } else { fired = true }
        }
        XCTAssertTrue(fired, "INV-11 has a violating case")
        XCTAssertTrue(clean, "INV-11 has a clean case")
    }

    /// INV-12 on a hand step (`askedBefore`: the far-start ask for the key was made before): the violations, the
    /// repaired frame.start and effects.
    func test_inv12() throws {
        let w = try TravelFiles.object("tc-inv-vectors.json")
        let list = try XCTUnwrap(w["INV-12"] as? [[String: Any]], "tc-inv-vectors.json section INV-12")
        XCTAssertGreaterThanOrEqual(list.count, 6)
        var fired = false
        var clean = false
        for c in list {
            let name: String = "INV-12/" + (c["name"] as? String ?? "")
            let frame: TC.Frame = try TravelJSON.frameIn(try XCTUnwrap(c["frame"] as? [String: Any], name), name)
            let hand: TC.UserIn.Hand = try TravelJSON.handIn(try XCTUnwrap(c["hand"] as? [String: Any], name), name)
            let asked: Bool = c["askedBefore"] as? Bool ?? false
            let effects: [TC.Effect] = try TravelJSON.effectsIn(c["effects"] as? [[String: Any]] ?? [], name)
            let want = try XCTUnwrap(c["want"] as? [String: Any], name)
            let got: [TC.Violation] = TC.Inv.check(frame: frame, effects: effects, hand: hand, askedBefore: asked)
            XCTAssertEqual(got.map(\.inv), TravelFiles.strings(want["violations"]), name + ": violations")
            XCTAssertEqual(got.map(\.key), TravelFiles.strings(want["keys"]), name + ": keys")
            XCTAssertEqual(got.map(\.detail), TravelFiles.strings(want["details"]), name + ": details")
            let rep = try XCTUnwrap(want["repaired"] as? [String: Any], name + ": repaired")
            let fixed: TC.Frame = TC.Inv.repair(frame: frame, violations: got)
            let wantStart: String? = (rep["start"] as? [String: Any]).map { TravelJSON.canonical($0) }
            XCTAssertEqual(fixed.start.map { TravelJSON.canonical(TravelJSON.start($0)) }, wantStart, name + ": repaired start")
            let wantEffects: [TC.Effect] = try TravelJSON.effectsIn(rep["effects"] as? [[String: Any]] ?? [], name)
            XCTAssertEqual(TC.Inv.repair(effects: effects, violations: got, frame: frame, hand: hand), wantEffects,
                           name + ": repaired effects")
            if got.isEmpty { clean = true } else { fired = true }
        }
        XCTAssertTrue(fired, "INV-12 has a violating case")
        XCTAssertTrue(clean, "INV-12 has a clean case")
    }

    /// Each candidate's level and hard refusal (rules 1, 9).
    func test_evidence() throws {
        let cs = try cases(try start(), "evidence")
        XCTAssertGreaterThanOrEqual(cs.count, 12)
        for c in cs {
            let name: String = c["name"] as? String ?? ""
            let l: TC.LookIn = try TravelJSON.lookIn(try XCTUnwrap(c["in"] as? [String: Any], name), name)
            let w = try XCTUnwrap(c["want"] as? [String: Any], name)
            var levels: [String: Int] = [:]
            for (k, v) in w["levels"] as? [String: Any] ?? [:] { levels[k] = TravelJSON.int(v) }
            var got: [String: Int] = [:]
            for x in l.candidates { got[x.key] = TC.Start.level(x) }
            XCTAssertEqual(got, levels, name + ": levels")
            var refused: [String: String] = [:]
            for x in l.candidates { if let why = TC.Start.hardRefusal(x, l) { refused[x.key] = why } }
            XCTAssertEqual(refused, w["refused"] as? [String: String] ?? [:], name + ": refused")
        }
    }

    /// The candidates left, best first (rules 1-2, the rank).
    func test_filter() throws {
        let cs = try cases(try start(), "filter")
        XCTAssertGreaterThanOrEqual(cs.count, 5)
        for c in cs {
            let name: String = c["name"] as? String ?? ""
            let l: TC.LookIn = try TravelJSON.lookIn(try XCTUnwrap(c["in"] as? [String: Any], name), name)
            let w = try XCTUnwrap(c["want"] as? [String: Any], name)
            XCTAssertEqual(TC.Start.ranked(TC.Start.filter(l)).map(\.key), TravelFiles.strings(w["left"]), name)
        }
    }

    /// The tie (rule 3), the ask's rows (rule 4) and rule 5.3's case.
    func test_tie() throws {
        let cs = try cases(try start(), "tie")
        XCTAssertGreaterThanOrEqual(cs.count, 8)
        for c in cs {
            let name: String = c["name"] as? String ?? ""
            let l: TC.LookIn = try TravelJSON.lookIn(try XCTUnwrap(c["in"] as? [String: Any], name), name)
            let w = try XCTUnwrap(c["want"] as? [String: Any], name)
            let t: [TC.LookIn.Candidate] = TC.Start.tie(TC.Start.ranked(TC.Start.filter(l)))
            XCTAssertEqual(t.map(\.key), TravelFiles.strings(w["tie"]), name + ": tie")
            XCTAssertEqual(TC.Start.rows(t).map(\.key), TravelFiles.strings(w["rows"]), name + ": rows")
            XCTAssertEqual(TC.Start.loudTie(t), try TravelJSON.bool(w["loudTie"], name + ": loudTie"), name + ": loudTie")
        }
    }

    func test_decide() throws {
        try gate("decide", min: 20)
    }

    func test_liveness() throws {
        try gate("liveness", min: 12)
    }

    /// Events through a fresh `TC.State` with `TC.step`: the last step's frame.start (canonical), its effects other than
    /// log lines, its log lines and its violations.
    private func gate(_ section: String, min: Int) throws {
        let cs = try cases(try start(), section)
        XCTAssertGreaterThanOrEqual(cs.count, min)
        for c in cs {
            let name: String = section + "/" + (c["name"] as? String ?? "")
            let input = try XCTUnwrap(c["in"] as? [String: Any], name)
            var s = TC.State()
            var last: TC.Step?
            var tz: Int = 3600
            for e in input["events"] as? [[String: Any]] ?? [] {
                let ev: TC.Event = try Self.gateEvent(e, tz: tz, name)
                if case .look(let l) = ev { tz = l.tz }
                last = TC.step(&s, ev)
            }
            let step = try XCTUnwrap(last, name + ": no events")
            let w = try XCTUnwrap(c["want"] as? [String: Any], name)
            let want: String? = (w["start"] as? [String: Any]).map { TravelJSON.canonical($0) }
            XCTAssertEqual(step.frame.start.map { TravelJSON.canonical(TravelJSON.start($0)) }, want, name + ": start")
            let effects: [TC.Effect] = try TravelJSON.effectsIn(w["effects"] as? [[String: Any]] ?? [], name)
            XCTAssertEqual(step.effects.filter { !Self.isLog($0) }, effects, name + ": effects")
            XCTAssertEqual(step.effects.compactMap(Self.logLine), TravelFiles.strings(w["logs"]), name + ": logs")
            XCTAssertEqual(step.violations.map(\.inv), TravelFiles.strings(w["violations"]), name + ": violations")
        }
    }

    /// One `{t, look|startResult|user}` event of a vector.
    static func gateEvent(_ e: [String: Any], tz: Int, _ name: String) throws -> TC.Event {
        let t: Double = try XCTUnwrap(TravelJSON.num(e["t"]), name + ": event t")
        if let l = e["look"] as? [String: Any] { return .look(try TravelJSON.lookIn(l, name, t: t, tz: tz)) }
        if let r = e["startResult"] as? [String: Any] {
            return .startResult(TC.StartResultIn(t: t, key: try XCTUnwrap(r["key"] as? String, name + ": startResult key"),
                                                 refused: r["refused"] as? String))
        }
        let u = try XCTUnwrap(e["user"] as? [String: Any], name + ": an event that is no look, startResult or user")
        return .user(try TravelJSON.userIn(u, name, t: t))
    }

    static func isLog(_ e: TC.Effect) -> Bool {
        logLine(e) != nil
    }

    static func logLine(_ e: TC.Effect) -> String? {
        if case .log(_, let line) = e { return line }
        return nil
    }

    // MARK: INV-09, INV-10, INV-38 (tc-inv-vectors.json)

    func test_inv09() throws {
        try startInv("INV-09", min: 8)
    }

    func test_inv10() throws {
        try startInv("INV-10", min: 6)
    }

    func test_inv38() throws {
        try startInv("INV-38", min: 4)
    }

    /// The start invariants on a look's step: the violations (their keys and details), the repaired frame.start and the
    /// repaired effects.
    private func startInv(_ inv: String, min: Int) throws {
        let w = try TravelFiles.object("tc-inv-vectors.json")
        let list = try XCTUnwrap(w[inv] as? [[String: Any]], "tc-inv-vectors.json section " + inv)
        XCTAssertGreaterThanOrEqual(list.count, min)
        var fired = false
        var clean = false
        for c in list {
            let name: String = inv + "/" + (c["name"] as? String ?? "")
            let frame: TC.Frame = try TravelJSON.frameIn(try XCTUnwrap(c["frame"] as? [String: Any], name), name)
            let look: TC.LookIn = try TravelJSON.lookIn(try XCTUnwrap(c["look"] as? [String: Any], name), name,
                                                        t: Double(frame.t))
            let effects: [TC.Effect] = try TravelJSON.effectsIn(c["effects"] as? [[String: Any]] ?? [], name)
            let want = try XCTUnwrap(c["want"] as? [String: Any], name)
            let got: [TC.Violation] = TC.Inv.check(frame: frame, effects: effects, look: look)
            XCTAssertEqual(got.map(\.inv), TravelFiles.strings(want["violations"]), name + ": violations")
            XCTAssertEqual(got.map(\.key), TravelFiles.strings(want["keys"]), name + ": keys")
            XCTAssertEqual(got.map(\.detail), TravelFiles.strings(want["details"]), name + ": details")
            let rep = try XCTUnwrap(want["repaired"] as? [String: Any], name + ": repaired")
            let fixed: TC.Frame = TC.Inv.repair(frame: frame, violations: got, look: look)
            let wantStart: String? = (rep["start"] as? [String: Any]).map { TravelJSON.canonical($0) }
            XCTAssertEqual(fixed.start.map { TravelJSON.canonical(TravelJSON.start($0)) }, wantStart, name + ": repaired start")
            let wantEffects: [TC.Effect] = try TravelJSON.effectsIn(rep["effects"] as? [[String: Any]] ?? [], name)
            XCTAssertEqual(TC.Inv.repair(effects: effects, violations: got, frame: frame, look: look), wantEffects,
                           name + ": repaired effects")
            if got.isEmpty { clean = true } else { fired = true }
        }
        XCTAssertTrue(fired, inv + " has a violating case")
        XCTAssertTrue(clean, inv + " has a clean case")
    }

    /// A repaired start invariant logs `ride guard ·` once per (INV, key) with the vehicle's label, and the memory follows
    /// the repair (Android's `startGuardOnce`).
    func test_startGuardOnce() {
        let v = TC.Violation(inv: "INV-10", key: "T306-0004", detail: "no start by look 3")
        XCTAssertEqual(TC.Log.guardLine(v, label: TC.Log.label(line: "306", key: "T306-0004")),
                       "ride guard · INV-10 306·0004 · no start by look 3 · started")
        XCTAssertEqual(TC.Inv.repairWords("INV-09"), "asks instead")
        XCTAssertEqual(TC.Inv.repairWords("INV-38"), "asks loudly")
        var m = TC.StartMemory()
        m.started = "T306-0004"
        var f = TC.Frame()
        f.start = TC.StartFrame(place: "wait", best: nil, level: nil, tie: [], looks: 0, decision: .wait, key: nil, why: "",
                                ask: TC.AskIn(rows: ["T306-0004"], loud: false, why: "evidence"))
        TC.Inv.repairMemory(&m, violations: [TC.Violation(inv: "INV-09", key: "T306-0004", detail: "a tie")], frame: f)
        XCTAssertNil(m.started)
        XCTAssertEqual(m.ask?.why, "evidence")
        TC.Inv.repairMemory(&m, violations: [TC.Violation(inv: "INV-10", key: "T157-0003", detail: "no start by look 3")],
                            frame: TC.Frame())
        XCTAssertEqual(m.started, "T157-0003")
        XCTAssertFalse(m.startedFlag)
    }

    // MARK: the S2a scenarios before the claims reach s2a

    /// tc-scenarios-s2a.json and the S2a field cases (F5-F7, F13-F15), in each of their modes, through `TC.step` with
    /// every invariant after every event, as TravelScenarioTests.test_all runs a shipped step's. Until tc-claims.json's
    /// `current` reaches s2a the coverage test does not run them, so this does; from then on both do.
    func test_scenarios() throws {
        let file = try TravelFiles.object("tc-scenarios-s2a.json")
        let field = try XCTUnwrap(try TravelFiles.object("tc-field-rides.json")["scenarios"] as? [[String: Any]],
                                  "tc-field-rides.json scenarios")
        let list: [[String: Any]] = (file["scenarios"] as? [[String: Any]] ?? []) + field.filter { $0["step"] as? String == "s2a" }
        XCTAssertGreaterThanOrEqual(list.count, 9 + 6)
        let ids: Set<String> = Set(list.compactMap { $0["id"] as? String })
        for f in ["F5", "F6", "F7", "F13", "F14", "F15"] {
            XCTAssertTrue(ids.contains { $0 == f || $0.hasPrefix(f + "-") }, "the S2a field case " + f)
        }
        let r = TravelScenarioTests.runScenarios(step: "s2a", list)
        XCTAssertGreaterThan(r.ran, 0)
        XCTAssertEqual(r.bad, [], "s2a scenarios:\n" + r.bad.joined(separator: "\n"))
    }
}
